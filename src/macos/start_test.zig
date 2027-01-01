//! Starts of real programs, as far as macOS has them otherwise than the rest: who ends what is
//! inside, processes that are counted, and the developer's tools.
const std = @import("std");
const c = std.c;
const root = @import("../root.zig");
const given_file = @import("../given.zig");
const running_file = @import("running.zig");
const Given = given_file.Given;
const Place = @import("../place.zig").Place;
const mark_file = @import("mark.zig");
const Mark = mark_file.Mark;
const system = @import("system.zig");
const started = given_file.started;

const io = std.testing.io;
const gpa = std.testing.allocator;
const expect = std.testing.expect;

test "the mark is on none of the processes that were started without it" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const mark: Mark = try .make(arena.allocator(), "/tmp/bulkhead-of-no-start");
    // Whatever walls the others have, no profile lets this name through.
    try std.testing.expectEqual(0, mark.look().inside.len);
    try expect(!mark.holds(c.getpid()));
}

/// The system's answers of a process in no sandbox that goes into one of its own once it was asked of.
fn goesIn(_: c.pid_t, _: [:0]const u8) system.Lookup {
    defer times_asked += 1;
    return if (times_asked == 0) .allowed else .refused;
}
var times_asked: usize = 0;

test "a process that goes into a sandbox of its own as it is asked of is none of a start's" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var mark: Mark = try .make(arena.allocator(), "/tmp/bulkhead-of-no-start");
    mark.ask = &goesIn;
    times_asked = 0;
    try expect(!mark.holds(1));
}

/// The system's answers where all are outside but one, of which it says nothing at first.
const Late = struct {
    var late: c.pid_t = 0;
    var told = false;

    fn tell() !void {
        try io.sleep(.fromMilliseconds(100), .awake);
        @atomicStore(bool, &told, true, .release);
    }

    fn ask(process: c.pid_t, name: [:0]const u8) system.Lookup {
        if (process != late) return .allowed;
        if (!@atomicLoad(bool, &told, .acquire)) return .untold;
        return if (std.mem.endsWith(u8, name, ".inside")) .allowed else .refused;
    }
};

test "a process the system says nothing of yet is not taken for one outside, and is counted once it is told of" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var mark: Mark = try .make(arena.allocator(), "/tmp/bulkhead-of-no-start");
    var late = try std.process.spawn(io, .{ .argv = &.{ "/bin/sleep", "60" }, .stdin = .ignore });
    defer late.kill(io);
    mark.ask = &Late.ask;
    Late.late = late.id.?;
    Late.told = false;
    for (0..2) |_| {
        try std.testing.expectEqual(0, mark.taken().?.processes);
        const seen = mark.look();
        try expect(seen.inside.len == 0 and !seen.sure);
    }
    Late.told = true;
    try std.testing.expectEqual(1, mark.taken().?.processes);
    try std.testing.expectEqualSlices(c.pid_t, &.{Late.late}, mark.look().inside);
}

test "the end waits for a process until the system speaks of it, not for ever, and ends none it never spoke of" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var mark: Mark = try .make(arena.allocator(), "/tmp/bulkhead-of-no-start");
    var late = try std.process.spawn(io, .{ .argv = &.{ "/bin/sleep", "60" }, .stdin = .ignore });
    defer late.kill(io);
    mark.ask = &Late.ask;
    Late.late = late.id.?;
    Late.told = false;
    mark.patience = .literal("100ms");
    try std.testing.expectEqual(.not_shown, mark.end());
    // It runs on.
    try std.testing.expectEqual(0, c.waitpid(Late.late, null, c.W.NOHANG));

    // Told of while it is waited for, it is ended.
    mark.patience = .literal("30s");
    var telling = try io.concurrent(Late.tell, .{});
    try std.testing.expectEqual(.done, mark.end());
    try telling.await(io);
    const term = try late.wait(io);
    try expect(term == .signal and term.signal == .KILL);
}

/// The system's answers where one group is inside, and nothing else.
const Group = struct {
    var leader: c.pid_t = 0;

    fn ask(process: c.pid_t, name: [:0]const u8) system.Lookup {
        if (getpgid(process) != leader) return .allowed;
        return if (std.mem.endsWith(u8, name, ".inside")) .allowed else .refused;
    }

    extern "c" fn getpgid(process: c.pid_t) c.pid_t;
};

test "a process that was being made as its parent was stopped is stopped too, and all go on after" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var mark: Mark = try .make(arena.allocator(), "/tmp/bulkhead-of-no-start");
    mark.ask = &Group.ask;
    // One process after another, each made while the last look may just have been.
    var shell = try std.process.spawn(io, .{ .argv = &.{ "/bin/sh", "-c", "while :; do (:); done" }, .stdin = .ignore, .pgid = 0 });
    Group.leader = shell.id.?;
    defer {
        _ = c.kill(-Group.leader, .KILL);
        shell.kill(io);
    }
    try io.sleep(.fromMilliseconds(100), .awake);
    // The first look finds those that run, and by then the time is over.
    const patience = mark.patience;
    mark.patience = .fromRaw(0);
    var short: Mark.Wait = .{};
    try std.testing.expectEqual(.not_shown, mark.stop(&short));
    mark.patience = patience;
    var slipped: usize = 0;
    for (0..300) |_| {
        var stopping: Mark.Wait = .{};
        while (true) switch (mark.stop(&stopping)) {
            .unfinished => {},
            .done => break,
            .not_shown => return error.NotShown,
        };
        for (0..3) |_| {
            const seen = mark.look();
            try expect(seen.inside.len != 0);
            for (seen.inside) |process| {
                const state = mark_file.state(process) orelse continue;
                slipped += @intFromBool(state != .stopped);
            }
        }
        var going: Mark.Wait = .{};
        while (mark.goOn(&going) != .done) {}
        try io.sleep(.fromMilliseconds(2), .awake);
    }
    try std.testing.expectEqual(0, slipped);
}

test "one the program had stopped, and let go on as all was being stopped, goes on after" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var mark: Mark = try .make(arena.allocator(), "/tmp/bulkhead-of-no-start");
    mark.ask = &Group.ask;
    var child = try std.process.spawn(io, .{ .argv = &.{ "/bin/sleep", "60" }, .stdin = .ignore, .pgid = 0 });
    const process = child.id.?;
    Group.leader = process;
    defer child.kill(io);
    for ([_]bool{ true, false }) |is_let_go_on| {
        errdefer std.debug.print("let go on: {}\n", .{is_let_go_on});
        try std.posix.kill(process, .STOP);
        try reaches(process, true);
        var stopping: Mark.Wait = .{ .fresh = true };
        // The first look finds it stopped, and another that still runs lets it go on.
        try std.testing.expectEqual(.unfinished, mark.stop(&stopping));
        if (is_let_go_on) try std.posix.kill(process, .CONT);
        if (is_let_go_on) try reaches(process, false);
        while (true) switch (mark.stop(&stopping)) {
            .unfinished => {},
            .done => break,
            .not_shown => return error.NotShown,
        };
        try reaches(process, true);
        var going: Mark.Wait = .{};
        while (mark.goOn(&going) != .done) {}
        try reaches(process, !is_let_go_on);
    }
}

fn reaches(process: c.pid_t, is_stopped: bool) !void {
    for (0..500) |_| {
        if ((mark_file.state(process) == .stopped) == is_stopped) return;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.NotReached;
}

test "whichever of the two outside is killed, all inside ends" {
    for ([_]enum { outer, keeper }{ .outer, .keeper }) |killed| {
        errdefer std.debug.print("{t}\n", .{killed});
        var given = try Given.make();
        defer given.deinit();
        const folders = [_]root.Folder{.{ .path = given.path, .access = .write }};
        var program = try started(.{
            .argv = &.{ "/bin/sh", "-c", "trap '' TERM HUP INT; (while :; do echo on >> left; sleep 0.02; done) & while :; do sleep 0.05; done" },
            .cwd = given.path,
            .folders = &folders,
        });
        defer program.deinit(io);
        for (0..1000) |_| {
            if (given.folder.dir.access(io, "left", .{})) |_| break else |_| try io.sleep(.fromMilliseconds(10), .awake);
        } else return error.NotStarted;
        try expect(try running_file.running(given.path, given.path) >= 2);
        const outer = program.child.processId().?;
        try std.posix.kill(if (killed == .outer) outer else try running_file.childOf(outer), .KILL);
        const term = try program.child.wait(io);
        try expect(term == .signal and term.signal == .KILL);
        // The one that is left may still be at it where the outer one was killed.
        for (0..500) |_| {
            if (try running_file.running(given.path, given.path) == 0) break;
            try io.sleep(.fromMilliseconds(10), .awake);
        } else return error.StillRunning;
    }
}

test "a program that may start no other starts none" {
    var given = try Given.make();
    defer given.deinit();
    var program = try started(.{
        .argv = &.{ "/bin/sh", "-c", "echo one > one; (echo two > two); echo three > three" },
        .cwd = given.path,
        .folders = &.{.{ .path = given.path, .access = .write }},
        .limits = .{ .processes = 1, .time = .fromSeconds(20) },
    });
    defer program.deinit(io);
    _ = try program.child.wait(io);
    try std.testing.expectEqual(null, try program.over(io));
    try given.folder.dir.access(io, "one", .{});
    try std.testing.expectError(error.FileNotFound, given.folder.dir.access(io, "two", .{}));
}

test "one process too many ends all, and the limit is named" {
    var given = try Given.make();
    defer given.deinit();
    var program = try started(.{
        .argv = &.{ "/bin/sh", "-c", "for n in 1 2 3 4 5 6 7 8; do sleep 30 & done; wait" },
        .cwd = given.path,
        .folders = &.{.{ .path = given.path, .access = .write }},
        .limits = .{ .processes = 4, .time = .fromSeconds(20) },
        .accept = &.{.{ .sampled = .processes }},
    });
    defer program.deinit(io);
    const term = try program.child.wait(io);
    try expect(term == .signal and term.signal == .KILL);
    try std.testing.expectEqual(.processes, try program.over(io));
    try std.testing.expectEqual(0, try running_file.running(given.path, given.path));
}

test "what a child took of the processors is counted once, before its parent has waited for it and after" {
    var place = try Place.make();
    defer place.deinit();
    var plan = try place.plan("collected", "300");
    plan.limits.processor_time = .fromMilliseconds(500);
    plan.accept = given_file.accepted_time;
    var program = try started(plan);
    defer program.deinit(io);
    const term = try program.child.wait(io);
    try std.testing.expect(term == .exited and term.exited == 3);
    try std.testing.expectEqual(null, try program.over(io));
}

test "the processor time of processes their parent let go of counts as long as they run, whatever ends beside them" {
    var place = try Place.make();
    defer place.deinit();
    // Eighty of 20 ms. Of each there is counted what it took by the last look at it.
    var plan = try place.plan("let-go", "80");
    plan.limits.processor_time = .fromMilliseconds(300);
    plan.accept = given_file.accepted_time;
    var program = try started(plan);
    defer program.deinit(io);
    _ = try program.child.wait(io);
    try std.testing.expectEqual(.processor_time, try program.over(io));
}

test "the developer's tools compile, run what they made and keep a repository" {
    // Without them the system's own names for them ask to have them installed.
    for ([_][]const u8{ "/private/var/db/xcode_select_link", "/Applications/Xcode.app/Contents/Developer" }) |path| {
        if (std.Io.Dir.cwd().access(io, path, .{})) |_| break else |_| {}
    } else return error.SkipZigTest;
    var given = try Given.make();
    defer given.deinit();
    try given.folder.dir.writeFile(io, .{ .sub_path = "made.c", .data = "#include <stdio.h>\nint main(void) { return puts(\"made\") < 0; }\n" });
    var program = try started(.{
        .argv = &.{ "/bin/sh", "-ec", "exec 2> errors; /usr/bin/cc -o made made.c; ./made > said; /usr/bin/git init -q kept; /usr/bin/git -C kept -c user.name=a -c user.email=a@example.com commit -q --allow-empty -m first" },
        .cwd = given.path,
        .folders = &.{.{ .path = given.path, .access = .write }},
        .limits = .{ .time = .fromSeconds(120) },
    });
    defer program.deinit(io);
    const term = try program.child.wait(io);
    var errors: [4096]u8 = undefined;
    errdefer std.debug.print("{any}\n{s}\n", .{ term, given.folder.dir.readFile(io, "errors", &errors) catch "" });
    try expect(term == .exited and term.exited == 0);
    var buffer: [16]u8 = undefined;
    try std.testing.expectEqualStrings("made\n", try given.folder.dir.readFile(io, "said", &buffer));
}
