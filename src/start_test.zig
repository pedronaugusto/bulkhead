//! Starts of real programs. Where the machine makes no walls, the tests of them are skipped by
//! what the report says, and the one that nothing is started then runs.
const builtin = @import("builtin");
const std = @import("std");
const root = @import("root.zig");
const given_file = @import("given.zig");
const Given = given_file.Given;
const started = given_file.started;
const grown = given_file.grown;

const io = std.testing.io;
const gpa = std.testing.allocator;
const expect = std.testing.expect;

/// The shell with `script`, in `given`.
fn shell(given: Given, argv: *[3][]const u8, folders: *[1]root.Folder, script: []const u8) root.Plan {
    argv.* = .{ "/bin/sh", "-c", script };
    folders.* = .{.{ .path = given.path, .access = .write }};
    return .{ .argv = argv, .cwd = given.path, .folders = folders };
}

test "where a promise is not held nothing is started, and the report says why" {
    var given = try Given.make();
    defer given.deinit();
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    var plan = shell(given, &argv, &folders, "echo ran > ran");
    // One no system holds yet.
    plan.network = .{ .hosts = &.{.{ .name = "example.com" }} };
    var report: root.Report = .{};
    try std.testing.expectError(error.NotHeld, root.start(gpa, io, plan, .{}, &report));
    try expect(report.answer(.hosts).? == .unavailable);
    try std.testing.expectError(error.FileNotFound, given.folder.dir.access(io, "ran", .{}));
}

test "a folder that is not there is said before anything is made" {
    const plan: root.Plan = .{ .argv = &.{"/bin/sh"}, .cwd = "/no-such-folder", .folders = &.{.{ .path = "/no-such-folder", .access = .read }} };
    switch (builtin.target.os.tag) {
        .linux, .macos => {},
        else => return error.SkipZigTest,
    }
    try std.testing.expectError(error.FolderNotFound, root.check(gpa, io, plan, .{}));
}

test "a file is no folder to give, nor one to start in" {
    var given = try Given.make();
    defer given.deinit();
    try given.folder.dir.writeFile(io, .{ .sub_path = "file", .data = "kept" });
    const file = try std.Io.Dir.path.join(gpa, &.{ given.path, "file" });
    defer gpa.free(file);
    const as_folder: root.Plan = .{ .argv = &.{"/bin/sh"}, .cwd = given.path, .folders = &.{ .{ .path = given.path, .access = .write }, .{ .path = file, .access = .write } } };
    try std.testing.expectError(error.FolderNotFound, root.check(gpa, io, as_folder, .{}));
    const to_start_in: root.Plan = .{ .argv = &.{"/bin/sh"}, .cwd = file, .folders = &.{.{ .path = given.path, .access = .write }} };
    try std.testing.expectError(error.FolderNotFound, root.check(gpa, io, to_start_in, .{}));
}

test "a program writes in its folder, sees none beside it, and ends with its own status" {
    var given = try Given.make();
    defer given.deinit();
    var beside = try Given.make();
    defer beside.deinit();
    try beside.folder.dir.writeFile(io, .{ .sub_path = "secret", .data = "secret" });
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    const script = try gpa.print("echo inside > here; if cat {s}/secret; then exit 1; fi; if echo x > {s}/new; then exit 2; fi; exit 7", .{ beside.path, beside.path });
    defer gpa.free(script);
    var program = try started(shell(given, &argv, &folders, script));
    defer program.deinit(io);
    const term = try program.child.wait(io);
    try expect(term == .exited and term.exited == 7);
    try std.testing.expectEqual(null, try program.over(io));
    try program.finish(io);
    const written = try given.folder.dir.readFileAlloc(io, "here", gpa, .limited(64));
    defer gpa.free(written);
    try std.testing.expectEqualStrings("inside\n", written);
    try std.testing.expectError(error.FileNotFound, beside.folder.dir.access(io, "new", .{}));
}

test "a folder and a program named by a link are found by that name" {
    var given = try Given.make();
    defer given.deinit();
    try given.folder.dir.createDir(io, "is", .default_dir);
    try given.folder.dir.symLink(io, "is", "called", .{});
    try given.folder.dir.writeFile(io, .{ .sub_path = "is/tool", .data = "#!/bin/sh\necho \"$0\" > \"$1/left\"\n", .flags = .{ .permissions = .fromMode(0o755) } });
    const called = try std.Io.Dir.path.join(gpa, &.{ given.path, "called" });
    defer gpa.free(called);
    const tool = try std.Io.Dir.path.join(gpa, &.{ called, "tool" });
    defer gpa.free(tool);
    var program = try started(.{ .argv = &.{ tool, called }, .cwd = called, .folders = &.{.{ .path = called, .access = .write }} });
    defer program.deinit(io);
    const term = try program.child.wait(io);
    try expect(term == .exited and term.exited == 0);
    var buffer: [64]u8 = undefined;
    _ = try given.folder.dir.readFile(io, "is/left", &buffer);
}

test "a program that is not there inside, or may not be run, is named before anything is started" {
    var given = try Given.make();
    defer given.deinit();
    const runs: std.Io.Dir.CreateFileOptions = .{ .permissions = .fromMode(0o755) };
    try given.folder.dir.createDir(io, "in", .default_dir);
    try given.folder.dir.writeFile(io, .{ .sub_path = "in/tool", .data = "#!/bin/sh\n", .flags = runs });
    try given.folder.dir.writeFile(io, .{ .sub_path = "in/plain", .data = "no program" });
    try given.folder.dir.writeFile(io, .{ .sub_path = "beside", .data = "#!/bin/sh\n", .flags = runs });
    const in = try std.Io.Dir.path.join(gpa, &.{ given.path, "in" });
    defer gpa.free(in);
    for ([_][]const u8{ "in/tool", "in/none", "in/plain", "in", "beside" }, 0..) |name, at| {
        const path = try std.Io.Dir.path.join(gpa, &.{ given.path, name });
        defer gpa.free(path);
        const plan: root.Plan = .{ .argv = &.{path}, .cwd = in, .folders = &.{.{ .path = in, .access = .read }} };
        if (at == 0) {
            var able = try started(plan);
            defer able.deinit(io);
            const term = try able.child.wait(io);
            try expect(term == .exited and term.exited == 0);
            continue;
        }
        var report: root.Report = .{};
        try std.testing.expectError(error.ProgramNotFound, root.start(gpa, io, plan, .{}, &report));
    }
}

test "a folder that holds the temporary one is refused by a name of its own" {
    var given = try Given.make();
    defer given.deinit();
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    const plan = shell(given, &argv, &folders, "exit 0");
    var able = try started(plan);
    able.deinit(io);
    var report: root.Report = .{};
    try std.testing.expectError(error.TemporaryGiven, root.start(gpa, io, plan, .{ .temporary = given.path }, &report));
}

test "the time ends a program and all it left running, and is named" {
    var given = try Given.make();
    defer given.deinit();
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    // What is left behind writes on for as long as it runs.
    var plan = shell(given, &argv, &folders, "(while :; do echo on >> left; sleep 0.05; done) & sleep 60");
    plan.limits.time = .fromMilliseconds(500);
    var program = try started(plan);
    defer program.deinit(io);
    const term = try program.child.wait(io);
    try expect(term == .signal and term.signal == .KILL);
    try std.testing.expectEqual(.time, try program.over(io));
    const size = (try given.folder.dir.statFile(io, "left", .{})).size;
    try expect(size != 0);
    try io.sleep(.fromMilliseconds(300), .awake);
    try std.testing.expectEqual(size, (try given.folder.dir.statFile(io, "left", .{})).size);
}

test "the limit a program was ended for is there to ask for after its end was finished" {
    var given = try Given.make();
    defer given.deinit();
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    var plan = shell(given, &argv, &folders, "sleep 60");
    plan.limits.time = .fromMilliseconds(500);
    var program = try started(plan);
    defer program.deinit(io);
    _ = try program.child.wait(io);
    try program.finish(io);
    try std.testing.expectEqual(.time, try program.over(io));
}

test "a program over its memory is ended with all it started, and the limit is named" {
    var given = try Given.make();
    defer given.deinit();
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    // The shell holds what it read, twice over with each round.
    var plan = shell(given, &argv, &folders, "text=0123456789abcdef; while :; do text=$text$text; done");
    plan.limits.memory = .fromRaw(64 << 20);
    plan.accept = &.{.{ .sampled = .memory }};
    var program = try started(plan);
    defer program.deinit(io);
    const term = try program.child.wait(io);
    try expect(term == .signal and term.signal == .KILL);
    try std.testing.expectEqual(.memory, try program.over(io));
}

test "the processor time of all together ends a program, and sleep takes none of it" {
    var given = try Given.make();
    defer given.deinit();
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    var plan = shell(given, &argv, &folders, "(while :; do :; done) & while :; do :; done");
    plan.limits.processor_time = .fromMilliseconds(400);
    plan.limits.time = .fromSeconds(60);
    plan.accept = given_file.accepted_time;
    var busy = try started(plan);
    defer busy.deinit(io);
    const term = try busy.child.wait(io);
    try expect(term == .signal and term.signal == .KILL);
    try std.testing.expectEqual(.processor_time, try busy.over(io));

    argv[2] = "sleep 1; exit 3";
    var idle = try started(plan);
    defer idle.deinit(io);
    const slept = try idle.child.wait(io);
    try expect(slept == .exited and slept.exited == 3);
    try std.testing.expectEqual(null, try idle.over(io));
}

test "no more processes than the limit run at once, the program among them" {
    // Without a control group they are counted, and all is ended for one too many.
    if (builtin.target.os.tag != .linux or given_file.walls == .lesser) return error.SkipZigTest;
    var given = try Given.make();
    defer given.deinit();
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    // Each that starts leaves a file. The shell ends at the first it cannot start.
    var plan = shell(given, &argv, &folders, "for n in 1 2 3 4 5 6 7 8; do (: > started$n; sleep 5) & done; sleep 0.2");
    plan.limits.processes = 4;
    plan.limits.time = .fromSeconds(20);
    var program = try started(plan);
    defer program.deinit(io);
    _ = try program.child.wait(io);
    var count: usize = 0;
    for (1..9) |n| {
        var name: [16]u8 = undefined;
        if (given.folder.dir.access(io, try std.mem.print(&name, "started{d}", .{n}), .{})) |_| count += 1 else |_| {}
    }
    // A subshell may have become its own sleep or have started one beside it.
    try expect(count >= 1 and count <= 3);
}

test "a pause is told of only once a write that was under way has ended" {
    var given = try Given.make();
    defer given.deinit();
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    // Each is one call to the system, over the last one's file. On a busy machine one can take most of a second.
    var program = try started(shell(given, &argv, &folders, "while :; do dd if=/dev/zero of=left bs=256000000 count=1 2>/dev/null; done"));
    defer program.deinit(io);
    _ = try grown(given, "left", 0);
    for (0..10) |round| {
        errdefer std.debug.print("round {d}\n", .{round});
        try program.pause(io);
        const held = try given.folder.dir.statFile(io, "left", .{});
        try io.sleep(.fromMilliseconds(60), .awake);
        const after = try given.folder.dir.statFile(io, "left", .{});
        try std.testing.expectEqual(held.size, after.size);
        try std.testing.expectEqual(held.mtime, after.mtime);
        try program.unpause(io);
        try io.sleep(.fromMilliseconds(15), .awake);
    }
}

test "a paused program and all it starts write nothing, its time stands still, and it goes on" {
    var given = try Given.make();
    defer given.deinit();
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    // A new process for each line, so that one is being made whenever the pause comes.
    var plan = shell(given, &argv, &folders, "while :; do (echo on >> left); done");
    plan.limits.time = .fromSeconds(3);
    var program = try started(plan);
    defer program.deinit(io);
    _ = try grown(given, "left", 0);
    for (0..10) |round| {
        try program.pause(io);
        const held = (try given.folder.dir.statFile(io, "left", .{})).size;
        // Once past all the time it has.
        try io.sleep(.fromMilliseconds(if (round == 0) 3500 else 20), .awake);
        try std.testing.expectEqual(held, (try given.folder.dir.statFile(io, "left", .{})).size);
        // Paused again it is as it was.
        try program.pause(io);
        try program.unpause(io);
        try program.unpause(io);
        _ = try grown(given, "left", held);
    }
    // What is left of the time still ends it.
    _ = try program.child.wait(io);
    try std.testing.expectEqual(.time, try program.over(io));
    try std.testing.expectError(error.Ended, program.pause(io));
}

test "what a program has stopped by itself stays so, paused before it is let go on or not, until the program has it go on" {
    var given = try Given.make();
    defer given.deinit();
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    const script =
        \\(while :; do echo on >> inner; sleep 0.02; done) &
        \\inner=$!
        \\until [ -s inner ]; do sleep 0.02; done
        \\kill -STOP $inner
        \\while [ ! -e go ]; do echo on >> outer; sleep 0.02; done
        \\kill -CONT $inner
        \\wait
    ;
    var program = try started(shell(given, &argv, &folders, script));
    defer program.deinit(io);
    var outer = try grown(given, "outer", 0);
    // A sleep it had started before it was stopped ends by itself.
    const inner = (try given.folder.dir.statFile(io, "inner", .{})).size;
    for (0..4) |round| {
        // The first time all is let go on with no pause before it.
        if (round != 0) {
            try program.pause(io);
            // A second one changes nothing of what the first found.
            try program.pause(io);
        }
        try program.unpause(io);
        outer = try grown(given, "outer", outer);
        try io.sleep(.fromMilliseconds(100), .awake);
        try std.testing.expectEqual(inner, (try given.folder.dir.statFile(io, "inner", .{})).size);
    }
    try given.folder.dir.writeFile(io, .{ .sub_path = "go", .data = "" });
    _ = try grown(given, "inner", inner);
}

test "a paused program is ended as any other" {
    var given = try Given.make();
    defer given.deinit();
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    var program = try started(shell(given, &argv, &folders, "while :; do (echo on >> left); done"));
    defer program.deinit(io);
    _ = try grown(given, "left", 0);
    try program.pause(io);
    try program.finish(io);
    try std.testing.expectError(error.Ended, program.unpause(io));
}

test "a wait for the end that is canceled is not made again, and all ends without it" {
    var given = try Given.make();
    defer given.deinit();
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    var program = try started(shell(given, &argv, &folders, "while :; do echo on >> left; sleep 0.02; done"));
    const base = try gpa.dupe(u8, program.base);
    defer gpa.free(base);
    {
        defer program.deinit(io);
        _ = try grown(given, "left", 0);
        var ending = try io.concurrent(root.Started.finish, .{ &program, io });
        // It may have been through already.
        if (ending.cancel(io)) |_| {} else |err| try std.testing.expectEqual(error.Canceled, err);
    }
    defer std.Io.Dir.cwd().deleteTree(io, base) catch {};
    var size: u64 = 0;
    for (0..100) |_| {
        const now = (try given.folder.dir.statFile(io, "left", .{})).size;
        if (now == size) return;
        size = now;
        try io.sleep(.fromMilliseconds(200), .awake);
    }
    return error.StillRunning;
}

test "the end of a start ends a program that would run on" {
    var given = try Given.make();
    defer given.deinit();
    var argv: [3][]const u8 = undefined;
    var folders: [1]root.Folder = undefined;
    var program = try started(shell(given, &argv, &folders, "trap '' TERM HUP INT; while :; do sleep 0.05; done"));
    defer program.deinit(io);
    try program.finish(io);
    try std.testing.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, program.base, .{}));
}
