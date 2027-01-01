//! Starts of real programs on Windows, each the tests' own: a program's end, its limits, its pause,
//! and that nothing outlives it.
const std = @import("std");
const root = @import("../root.zig");
const given_file = @import("../given.zig");
const Place = @import("../place.zig").Place;
const system = @import("system.zig");
const steps = @import("steps.zig");
const Threads = @import("threads.zig").Threads;

const io = std.testing.io;
const expect = std.testing.expect;

/// How large the file is that a program writes on to. It has to be there within a while.
fn sizeOf(place: *Place, name: []const u8) !u64 {
    for (0..500) |_| {
        if (place.top.folder.dir.statFile(io, name, .{})) |file| {
            if (file.size != 0) return file.size;
        } else |_| {}
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.NothingWritten;
}

/// Fails where `name` still grows.
fn expectStill(place: *Place, name: []const u8) !void {
    const size = try sizeOf(place, name);
    try io.sleep(.fromMilliseconds(300), .awake);
    try std.testing.expectEqual(size, try sizeOf(place, name));
}

/// Fails where `name` does not grow past `size` within ten seconds, far longer than a busy machine
/// keeps a program from its next write.
fn expectGrows(place: *Place, name: []const u8, size: u64) !void {
    for (0..1000) |_| {
        if (try sizeOf(place, name) > size) return;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    std.debug.print("{s} is still of {d} bytes\n", .{ name, size });
    try tellThreads(place.arena.allocator());
    return error.StillStopped;
}

/// Says of each thread of the tests' program how often it was told to stop, and not to go on yet:
/// with 0 it is only slow.
fn tellThreads(arena: std.mem.Allocator) !void {
    var threads = Threads.take(arena) orelse return error.NoList;
    defer threads.deinit(arena);
    var seen: usize = 0;
    var stopped: usize = 0;
    var each = threads.iterator();
    while (each.next()) |entry| {
        const name = try nameOf(arena, entry.process) orelse continue;
        if (!std.ascii.endsWithIgnoreCase(name, "breaker.exe")) continue;
        const to_stop = 0x2;
        const thread = system.OpenThread(to_stop, 0, entry.number) orelse {
            std.debug.print("process {d}, thread {d}: not to be opened, {d}\n", .{ entry.process, entry.number, system.GetLastError() });
            continue;
        };
        defer _ = system.CloseHandle(thread);
        const count = system.SuspendThread(thread);
        if (count != system.no_count) _ = system.ResumeThread(thread);
        seen += 1;
        if (count == 0) continue;
        stopped += 1;
        if (stopped <= 40) std.debug.print("process {d}, thread {d}: told to stop {d} times more than to go on\n", .{ entry.process, entry.number, count });
    }
    std.debug.print("{d} threads of the program, {d} of them stopped\n", .{ seen, stopped });
}

fn nameOf(arena: std.mem.Allocator, number: u32) !?[]const u8 {
    const to_ask = 0x1000;
    const process = system.OpenProcess(to_ask, 0, number) orelse return null;
    defer _ = system.CloseHandle(process);
    var path: [std.os.windows.MAX_PATH * 4]u16 = undefined;
    var length: u32 = path.len;
    if (QueryFullProcessImageNameW(process, 0, &path, &length) == 0) return null;
    return try std.unicode.wtf16LeToWtf8Alloc(arena, path[0..length]);
}

extern "kernel32" fn QueryFullProcessImageNameW(process: system.Handle, flags: u32, path: [*]u16, length: *u32) callconv(.winapi) i32;

test "a program ends with its own status, all of it" {
    var place = try Place.make();
    defer place.deinit();
    for ([_][]const u8{ "0", "7", "70000" }) |status|
        try std.testing.expectEqual(try std.fmt.parseInt(u32, status, 10), try place.inside(try place.plan("exit", status)));
}

test "a program runs behind others where its caller does, though its helper does not" {
    const normal = 0x20;
    const below_normal = 0x4000;
    defer _ = system.SetPriorityClass(system.own_process, normal);
    var place = try Place.make();
    defer place.deinit();
    for ([_]u32{ below_normal, normal }) |class| {
        try expect(system.SetPriorityClass(system.own_process, class) != 0);
        try std.testing.expectEqual(class, try place.inside(try place.plan("class", "")));
    }
}

test "what a program says goes to the stream it was given" {
    var place = try Place.make();
    defer place.deinit();
    var report: root.Report = .{};
    var program = root.start(std.testing.allocator, io, try place.plan("say", "from inside"), .{ .stdio = .{ .streams = .{ .stdin = .ignore, .stdout = .pipe, .stderr = .ignore } } }, &report) catch |err| switch (err) {
        error.NotHeld => {
            std.debug.print("{t}\n{f}", .{ err, report });
            return if (given_file.walls == .made) err else error.SkipZigTest;
        },
        else => |e| return e,
    };
    defer program.deinit(io);
    var buffer: [64]u8 = undefined;
    var reader = program.child.stdoutReader(io, &buffer) orelse return error.NoStream;
    try std.testing.expectEqualStrings("from inside", try reader.interface.take("from inside".len));
}

test "a program that is no program, or is not there, is named before anything is started" {
    var place = try Place.make();
    defer place.deinit();
    try place.top.folder.dir.writeFile(io, .{ .sub_path = "given/script", .data = "@exit 0\r\n" });
    // Its walls are there to be had, or the rest says nothing.
    try std.testing.expectEqual(0, try place.inside(try place.plan("exit", "0")));
    for ([_][]const u8{ "given/none.exe", "given/script", "given" }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        var plan = try place.plan("exit", "0");
        plan.argv = &.{try place.at(name)};
        var report: root.Report = .{};
        try std.testing.expectError(error.ProgramNotFound, root.start(std.testing.allocator, io, plan, .{}, &report));
    }
}

test "a file for the system's shell is refused by its name, also where it begins as a program does" {
    var place = try Place.make();
    defer place.deinit();
    // Its walls are there to be had, or the rest says nothing.
    try std.testing.expectEqual(0, try place.inside(try place.plan("exit", "0")));
    try place.top.folder.dir.writeFile(io, .{ .sub_path = "given/script.cmd", .data = "MZ 2>nul\r\n@echo ran> \"%~dp0ran\"\r\n" });
    var plan = try place.plan("exit", "0");
    plan.argv = &.{ try place.at("given/script.cmd"), "a & b" };
    var report: root.Report = .{};
    try std.testing.expectError(error.BatchFile, root.start(std.testing.allocator, io, plan, .{}, &report));
    try std.testing.expectError(error.FileNotFound, place.top.folder.dir.access(io, "given/ran", .{}));
}

test "what a program left running ends with it" {
    var place = try Place.make();
    defer place.deinit();
    const path = try place.at("given/left");
    var plan = try place.plan("tree", path);
    plan.limits.time = .fromSeconds(20);
    try std.testing.expectEqual(0, try place.inside(plan));
    // It may have been ended before it wrote anything.
    const size = if (place.top.folder.dir.statFile(io, "given/left", .{})) |file| file.size else |_| 0;
    try io.sleep(.fromMilliseconds(300), .awake);
    try std.testing.expectEqual(size, if (place.top.folder.dir.statFile(io, "given/left", .{})) |file| file.size else |_| 0);
}

test "a program that asks to be no part of the job is refused" {
    var place = try Place.make();
    defer place.deinit();
    try expect(try place.inside(try place.plan("detached", try place.at("given/left"))) != 0);
}

test "the time ends a program and all it started, and is named" {
    var place = try Place.make();
    defer place.deinit();
    var plan = try place.plan("beat", try place.at("given/left"));
    plan.limits.time = .fromMilliseconds(1500);
    var program = try given_file.started(plan);
    defer program.deinit(io);
    _ = try program.child.wait(io);
    try std.testing.expectEqual(.time, try program.over(io));
    try expectStill(&place, "given/left");
}

test "a program over its memory is ended, and the limit is named" {
    var place = try Place.make();
    defer place.deinit();
    try std.testing.expectEqual(0, try place.outside("take", "300"));
    for ([_]struct { u64, ?root.Promise }{ .{ 64 << 20, .memory }, .{ 1 << 30, null } }) |each| {
        var plan = try place.plan("take", "300");
        plan.limits.memory = .fromRaw(each[0]);
        var program = try given_file.started(plan);
        defer program.deinit(io);
        const term = try program.child.wait(io);
        const over = try program.over(io);
        if (each[1] == null) try expect(over == null and term == .exited and term.exited == 0) else try std.testing.expectEqual(.memory, over);
    }
}

test "the processor time of a program ends it, and waiting takes none of it" {
    var place = try Place.make();
    defer place.deinit();
    for ([_]struct { []const u8, []const u8, bool }{ .{ "spin", "on", true }, .{ "wait", "1000", false } }) |each| {
        var plan = try place.plan(each[0], each[1]);
        plan.limits.processor_time = .fromMilliseconds(400);
        plan.limits.time = .fromSeconds(60);
        plan.accept = given_file.accepted_time;
        var program = try given_file.started(plan);
        defer program.deinit(io);
        _ = try program.child.wait(io);
        const over = try program.over(io);
        if (each[2]) try std.testing.expectEqual(.processor_time, over) else try std.testing.expectEqual(null, over);
    }
}

test "a program has no more of the processors than its share" {
    var place = try Place.make();
    defer place.deinit();
    var plan = try place.plan("spin", "on");
    // A tenth of one, for two seconds.
    plan.limits.processor = 10;
    plan.limits.time = .fromSeconds(2);
    plan.limits.processor_time = .fromMilliseconds(1000);
    plan.accept = given_file.accepted_time;
    var program = try given_file.started(plan);
    defer program.deinit(io);
    _ = try program.child.wait(io);
    // Free of it, the program would be ended for the time it took of a processor.
    try std.testing.expectEqual(.time, try program.over(io));
}

test "no more processes than the limit run at once, the program among them" {
    var place = try Place.make();
    defer place.deinit();
    var plan = try place.plan("many", "8");
    try std.testing.expectEqual(8, try place.inside(plan));
    plan.limits.processes = 4;
    try std.testing.expectEqual(3, try place.inside(plan));
    plan.limits.processes = 1;
    try std.testing.expectEqual(0, try place.inside(plan));
}

test "a paused program and all it starts write nothing, its time stands still, and it goes on" {
    var place = try Place.make();
    defer place.deinit();
    var plan = try place.plan("beat", try place.at("given/left"));
    plan.limits.time = .fromSeconds(4);
    var program = try given_file.started(plan);
    defer program.deinit(io);
    _ = try sizeOf(&place, "given/left");
    // Longer than it has in all.
    try program.pause(io);
    try expectStill(&place, "given/left");
    try io.sleep(.fromSeconds(4), .awake);
    try expectStill(&place, "given/left");
    const size = try sizeOf(&place, "given/left");
    try program.unpause(io);
    try expectGrows(&place, "given/left", size);
    try program.pause(io);
    try program.finish(io);
    try expectStill(&place, "given/left");
}

test "a program that starts one after another is paused whole, each time" {
    var place = try Place.make();
    defer place.deinit();
    var program = try given_file.started(try place.plan("churn", try place.at("given/left")));
    defer program.deinit(io);
    _ = try sizeOf(&place, "given/left");
    for (0..5) |round| {
        errdefer std.debug.print("round {d}\n", .{round});
        try program.pause(io);
        try expectStill(&place, "given/left");
        const size = try sizeOf(&place, "given/left");
        try program.unpause(io);
        try expectGrows(&place, "given/left", size);
    }
}

test "a thread put into a process that is stopped already is stopped too, and one that was made stopped stays so" {
    var place = try Place.make();
    defer place.deinit();
    var program = try given_file.started(try place.plan("host", try place.at("given/left")));
    defer program.deinit(io);
    for (0..10) |round| {
        errdefer std.debug.print("round {d}\n", .{round});
        const before = try sizeOf(&place, "given/left");
        try expectGrows(&place, "given/left", before);
        try program.pause(io);
        try expectStill(&place, "given/left");
        const size = try sizeOf(&place, "given/left");
        try program.unpause(io);
        try expectGrows(&place, "given/left", size);
    }
    // Before the end: the system lets go of the threads it ends, and the one that puts them there may see that.
    try std.testing.expectError(error.FileNotFound, place.top.folder.dir.access(io, "given/left let go", .{}));
}

test "what a program has made stopped stays so, paused before it is let go on or not" {
    var place = try Place.make();
    defer place.deinit();
    var program = try given_file.started(try place.plan("stopped", try place.at("given/left")));
    defer program.deinit(io);
    for (0..4) |round| {
        errdefer std.debug.print("round {d}\n", .{round});
        // The first time all is let go on with no pause before it.
        if (round != 0) try program.pause(io);
        const size = try sizeOf(&place, "given/left");
        try program.unpause(io);
        try expectGrows(&place, "given/left", size);
        try io.sleep(.fromMilliseconds(100), .awake);
        try std.testing.expectError(error.FileNotFound, place.top.folder.dir.access(io, "given/left stopped", .{}));
    }
}

test "a pause is told of only once a write that was under way has ended" {
    var place = try Place.make();
    defer place.deinit();
    var program = try given_file.started(try place.plan("pour", try place.at("given/left")));
    defer program.deinit(io);
    const whole = 256 << 20;
    for (0..1000) |_| {
        if (try sizeOf(&place, "given/left") == whole) break;
        try io.sleep(.fromMilliseconds(10), .awake);
    } else return error.NothingWritten;
    // Seen as memory: a read of the file would wait for the write that is under way.
    const file = try place.top.folder.dir.openFile(io, "given/left", .{});
    defer file.close(io);
    const to_read_alone = 2;
    const mapping = CreateFileMappingW(file.handle, null, to_read_alone, 0, 0, null) orelse return error.NotMapped;
    defer _ = system.CloseHandle(mapping);
    const to_read = 4;
    const written = MapViewOfFile(mapping, to_read, 0, 0, whole) orelse return error.NotMapped;
    defer _ = UnmapViewOfFile(written);

    const step = 1 << 20;
    var landed: usize = 0;
    for (0..20) |_| {
        try program.pause(io);
        var held: [whole / step]u8 = undefined;
        for (&held, 0..) |*each, at| each.* = @atomicLoad(u8, &written[at * step], .monotonic);
        try io.sleep(.fromMilliseconds(100), .awake);
        var changed: usize = 0;
        for (held, 0..) |each, at| changed += @intFromBool(each != @atomicLoad(u8, &written[at * step], .monotonic));
        if (changed != 0) std.debug.print("{d} of {d} MB written in a pause\n", .{ changed, held.len });
        landed += @intFromBool(changed != 0);
        try program.unpause(io);
        try io.sleep(.fromMilliseconds(15), .awake);
    }
    try std.testing.expectEqual(0, landed);
}

extern "kernel32" fn CreateFileMappingW(file: system.Handle, security: ?*const system.SecurityAttributes, protection: u32, high: u32, low: u32, name: ?[*:0]const u16) callconv(.winapi) ?system.Handle;
extern "kernel32" fn MapViewOfFile(mapping: system.Handle, access: u32, high: u32, low: u32, size: usize) callconv(.winapi) ?[*]const u8;
extern "kernel32" fn UnmapViewOfFile(view: [*]const u8) callconv(.winapi) i32;

test "a thread that was being made on a busy machine as its maker was stopped is stopped too" {
    var place = try Place.make();
    defer place.deinit();
    // Two for each processor, outside: they take it from a thread in the middle of a call.
    var busy: std.atomic.Value(bool) = .init(true);
    const spin = struct {
        fn run(on: *std.atomic.Value(bool)) void {
            while (on.load(.monotonic)) std.atomic.spinLoopHint();
        }
    };
    var spinning: [16]std.Thread = undefined;
    const count = @min(spinning.len, 2 * try std.Thread.getCpuCount());
    for (spinning[0..count]) |*thread| thread.* = try std.Thread.spawn(.{}, spin.run, .{&busy});
    defer for (spinning[0..count]) |thread| thread.join();
    defer busy.store(false, .monotonic);

    var program = try given_file.started(try place.plan("crowd", try place.at("given/left")));
    defer program.deinit(io);
    var slipped: usize = 0;
    for (0..40) |_| {
        try expectGrows(&place, "given/left", try sizeOf(&place, "given/left"));
        try program.pause(io);
        const held = try sizeOf(&place, "given/left");
        // Longer than one that begins sleeps before it writes.
        try io.sleep(.fromMilliseconds(120), .awake);
        const after = try sizeOf(&place, "given/left");
        if (after != held) std.debug.print("{d} bytes in a pause\n", .{after - held});
        slipped += @intFromBool(after != held);
        try program.unpause(io);
    }
    try std.testing.expectEqual(0, slipped);
}

test "a program the system refuses to stop is not told of as paused, and is ended like any other" {
    try withoutDebugRight();
    // The second starts others all the while, each of which is new.
    for ([_][]const u8{ "unopened", "starter" }) |way| {
        errdefer std.debug.print("{s}\n", .{way});
        try expectNotPaused(way);
    }
}

fn expectNotPaused(way: []const u8) !void {
    var place = try Place.make();
    defer place.deinit();
    var program = try given_file.started(try place.plan(way, try place.at("given/left")));
    defer program.deinit(io);
    // It writes only once its thread is closed to others.
    _ = try sizeOf(&place, "given/left");
    try std.testing.expectError(error.NotShownToPause, program.pause(io));
    // The thread that writes was not stopped, and goes on through the pause.
    try expectGrows(&place, "given/left", try sizeOf(&place, "given/left"));
    try program.unpause(io);
    try program.finish(io);
    try expectStill(&place, "given/left");
}

/// An administrator's process may have the right to open every other, whatever that one says. This
/// one and all it starts are without it from here on.
fn withoutDebugRight() !void {
    const to_change = 0x20;
    var token: system.Handle = undefined;
    try expect(OpenProcessToken(system.own_process, to_change, &token) != 0);
    defer _ = system.CloseHandle(token);
    try expect(AdjustTokenPrivileges(token, 0, &.{}, 0, null, null) != 0);
}

test "an open network is not to be had here, and nothing is started" {
    var place = try Place.make();
    defer place.deinit();
    var plan = try place.plan("exit", "0");
    plan.network = .open;
    var report: root.Report = .{};
    try std.testing.expectError(error.NotHeld, root.start(std.testing.allocator, io, plan, .{}, &report));
    try expect(report.answer(.files).? == .unavailable);
}

test "a folder whose path is long is given like any other" {
    var place = try Place.make();
    defer place.deinit();
    const part: [100]u8 = @splat('l');
    const long = "given/" ++ part ++ "/" ++ part ++ "/" ++ part;
    try place.top.folder.dir.createDirPath(io, long);
    try place.top.folder.dir.writeFile(io, .{ .sub_path = long ++ "/file", .data = "there" });
    const folder = try std.Io.Dir.realPathFileAbsoluteAlloc(io, try place.at(long), place.arena.allocator());
    var plan = try place.plan("read", try place.text("\\\\?\\{s}\\file", .{folder}));
    // The program from one folder, the long one beside it.
    plan.folders = &.{ .{ .path = try place.at("shown"), .access = .read }, .{ .path = folder, .access = .read } };
    try place.top.folder.dir.writeFile(io, .{ .sub_path = "shown/breaker.exe", .data = @embedFile("breaker") });
    plan.argv = &.{ try place.at("shown/breaker.exe"), "read", plan.argv[2] };
    plan.cwd = plan.folders[0].path;
    try std.testing.expectEqual(0, try place.inside(plan));
    // Not given, it is refused.
    plan.folders = plan.folders[0..1];
    try expect(try place.inside(plan) != 0);
}

test "a name alone is one in the folder a program starts in, by a call of its own and by the system's shell" {
    var place = try Place.make();
    defer place.deinit();
    const folder = place.top.folder.dir;
    try std.testing.expectEqual(0, try place.inside(try place.plan("write", "by a call")));
    try folder.access(io, "given/by a call", .{});
    try expect(try place.inside(try place.plan("write", "..\\by a call")) != 0);
    try std.testing.expectError(error.FileNotFound, folder.access(io, "by a call", .{}));

    var plan = try place.plan("write", "");
    plan.argv = &.{ "C:\\Windows\\System32\\cmd.exe", "/c", "echo inside> shell & echo outside> ..\\shell" };
    // The shell ends with what came of its last command, which is refused.
    try expect(try place.inside(plan) != 0);
    try folder.access(io, "given/shell", .{});
    try std.testing.expectError(error.FileNotFound, folder.access(io, "shell", .{}));
}

test "hosts are not to be had here, and nothing is started" {
    var place = try Place.make();
    defer place.deinit();
    var plan = try place.plan("beat", try place.at("given/left"));
    plan.network = .{ .hosts = &.{.{ .name = "example.com" }} };
    var report: root.Report = .{};
    try std.testing.expectError(error.NotHeld, root.start(std.testing.allocator, io, plan, .{}, &report));
    try expect(report.answer(.hosts).? == .unavailable);
    try std.testing.expectError(error.FileNotFound, place.top.folder.dir.access(io, "given/left", .{}));
}

test "a folder that is not there, or that holds the temporary one, is said before anything is made" {
    var place = try Place.make();
    defer place.deinit();
    var plan = try place.plan("exit", "0");
    var report: root.Report = .{};
    try std.testing.expectError(error.TemporaryGiven, root.start(std.testing.allocator, io, plan, .{ .temporary = try place.at("given") }, &report));
    plan.folders = &.{ plan.folders[0], .{ .path = try place.at("none"), .access = .read } };
    try std.testing.expectError(error.FolderNotFound, root.start(std.testing.allocator, io, plan, .{}, &report));
}

test "the end of a start ends a program that would run on, and its folder is gone" {
    var place = try Place.make();
    defer place.deinit();
    var program = try given_file.started(try place.plan("beat", try place.at("given/left")));
    defer program.deinit(io);
    _ = try sizeOf(&place, "given/left");
    try program.finish(io);
    try expectStill(&place, "given/left");
    try std.testing.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, program.base, .{}));
}

/// TOKEN_PRIVILEGES with the one to open every process, not held.
const Rights = extern struct { count: u32 = 1, low: u32 = 20, high: i32 = 0, held: u32 = 0 };
extern "advapi32" fn OpenProcessToken(process: system.Handle, access: u32, token: *system.Handle) callconv(.winapi) i32;
extern "advapi32" fn AdjustTokenPrivileges(token: system.Handle, none: i32, rights: *const Rights, size: u32, before: ?*Rights, length: ?*u32) callconv(.winapi) i32;

test "the folder of a start, and all in it, is this user's alone also where others may write in the one above" {
    var place = try Place.make();
    defer place.deinit();
    const arena = place.arena.allocator();
    const everybody = "*S-1-1-0:(OI)(CI)F";
    try place.top.folder.dir.createDir(io, "shared", .default_dir);
    const shared = try place.at("shared");
    const granted = try std.process.run(arena, io, .{ .argv = &.{ "icacls.exe", shared, "/grant", everybody } });
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, granted.term);
    try expect(try isEverybodys(&place, shared));

    var report: root.Report = .{};
    var program = root.start(std.testing.allocator, io, try place.plan("wait", "1000"), .{ .temporary = shared }, &report) catch |err| {
        std.debug.print("{t}\n{f}", .{ err, report });
        if (err != error.NotHeld or given_file.walls == .made) return err;
        return error.SkipZigTest;
    };
    defer program.deinit(io);
    for ([_][]const u8{ "", "\\home", "\\root", "\\root\\helper.exe", "\\outside" }) |name|
        try expect(!try isEverybodys(&place, try arena.print("{s}{s}", .{ program.base, name })));
}

/// Whether the rights to what is at `path` name everybody.
fn isEverybodys(place: *Place, path: []const u8) !bool {
    const arena = place.arena.allocator();
    const saved = try place.at("rights");
    const ran = try std.process.run(arena, io, .{ .argv = &.{ "icacls.exe", path, "/save", saved } });
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, ran.term);
    const rights = try place.top.folder.dir.readFileAlloc(io, "rights", arena, .limited(1 << 16));
    // Written in the system's own notation, two bytes to a character.
    return std.mem.find(u8, rights, std.mem.sliceAsBytes(std.unicode.utf8ToUtf16LeStringLiteral(";WD)"))) != null;
}

test "a time longer than the system can count is no end, and the program runs" {
    var place = try Place.make();
    defer place.deinit();
    var plan = try place.plan("exit", "3");
    plan.limits.time = .fromSeconds(std.math.maxInt(i64));
    var program = try given_file.started(plan);
    defer program.deinit(io);
    const term = try program.child.wait(io);
    try std.testing.expect(term == .exited and term.exited == 3);
    try std.testing.expectEqual(null, try program.over(io));
}

test "what a Windows refuses of the walls is told of as what it is, and as too old only where it is" {
    const plan: root.Plan = .{ .argv = &.{}, .cwd = "" };
    for ([_]struct { u32, root.Cause }{ .{ 0x8007_05AA, .no_room_left }, .{ 0x8007_0032, .windows_too_old }, .{ 0x8007_0005, .step_refused }, .{ 0x8007_000E, .step_refused } }) |known| {
        var report: root.Report = .{};
        @import("../windows.zig").answer(plan, steps.ofWalls(known[0]), false, &report);
        try std.testing.expectEqual(root.Answer{ .unavailable = known[1] }, report.answer(.files).?);
    }
}
