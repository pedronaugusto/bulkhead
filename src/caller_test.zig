//! What is left once a program has ended, or its caller was killed: nothing that runs.
const builtin = @import("builtin");
const std = @import("std");
const given_file = @import("given.zig");
const Place = @import("place.zig").Place;
const End = @import("caller.zig").End;
const running = switch (builtin.target.os.tag) {
    .linux => @import("linux/running.zig").running,
    .macos => @import("macos/running.zig").running,
    else => @compileError("no way to see what runs is written for this system"),
};

const io = std.testing.io;
const gpa = std.testing.allocator;

test "a caller that is killed leaves nothing running, however far the start had come" {
    for (std.enums.values(End)) |end| {
        // No other system has a control group.
        if (end == .launched_grouped and builtin.target.os.tag != .linux) continue;
        errdefer std.debug.print("{t}\n", .{end});
        var top = try given_file.Given.make();
        defer top.deinit();
        for ([_][]const u8{ "given", "temporary" }) |name| try top.folder.dir.createDir(io, name, .default_dir);
        try top.folder.dir.writeFile(io, .{ .sub_path = "caller", .data = @embedFile("caller"), .flags = .{ .permissions = .executable_file } });
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const given = try arena.print("{s}/given", .{top.path});

        // Whether there are walls here at all, and the group.
        var probe = try given_file.started(.{
            .argv = &.{ "/bin/sh", "-c", ":" },
            .cwd = given,
            .folders = &.{.{ .path = given, .access = .write }},
            .limits = .{ .processes = if (end == .launched_grouped) 16 else null },
        });
        probe.deinit(io);
        try std.testing.expectEqual(0, try running(top.path, given));

        var caller = try std.process.spawn(io, .{
            .argv = &.{ try arena.print("{s}/caller", .{top.path}), @tagName(end), given, try arena.print("{s}/temporary", .{top.path}) },
            .stdin = .ignore,
        });
        defer caller.kill(io);
        if (end == .started) {
            for (0..1000) |_| {
                if (top.folder.dir.access(io, "given/left", .{})) |_| break else |_| try io.sleep(.fromMilliseconds(10), .awake);
            } else return error.NotStarted;
            // The helper's own and the shell, or what follows would see nothing at all.
            try std.testing.expect(try running(top.path, given) >= if (builtin.target.os.tag == .linux) 4 else 3);
            try std.posix.kill(caller.id.?, .KILL);
        }
        const term = try caller.wait(io);
        try std.testing.expect(term == .signal and term.signal == .KILL);

        for (0..500) |_| {
            if (try running(top.path, given) == 0) break;
            try io.sleep(.fromMilliseconds(10), .awake);
        } else return error.StillRunning;
        // systemd-run may have been about to start the helper.
        const size = sizeOf(top.folder.dir);
        try io.sleep(.fromMilliseconds(1000), .awake);
        try std.testing.expectEqual(0, try running(top.path, given));
        try std.testing.expectEqual(size, sizeOf(top.folder.dir));
    }
}

fn sizeOf(dir: std.Io.Dir) u64 {
    return if (dir.statFile(io, "given/left", .{})) |file| file.size else |_| 0;
}

test "a process that left its parent, its group and its session ends with the program" {
    var place = try Place.make();
    defer place.deinit();
    for ([_][]const u8{ "given/outside", "given/inside" }, 0..) |name, walls| {
        const path = try place.at(name);
        try std.testing.expectEqual(0, if (walls == 0) try place.outside("leave", path) else try place.inside(try place.plan("leave", path)));
        const size = (try place.top.folder.dir.statFile(io, name, .{})).size;
        try std.testing.expect(size != 0);
        try io.sleep(.fromMilliseconds(500), .awake);
        const later = (try place.top.folder.dir.statFile(io, name, .{})).size;
        try std.testing.expect(if (walls == 0) later > size else later == size);
        // It ends once this is gone.
        try place.top.folder.dir.deleteFile(io, name);
    }
}
