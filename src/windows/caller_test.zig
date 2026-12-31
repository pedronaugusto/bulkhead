//! What is left on Windows once a caller was killed: nothing that runs.
const std = @import("std");
const End = @import("../caller.zig").End;
const Place = @import("../place.zig").Place;

const io = std.testing.io;

test "a caller that is killed leaves nothing running, however far the start had come" {
    for (std.enums.values(End)) |end| {
        errdefer std.debug.print("{t}\n", .{end});
        var place = try Place.make();
        defer place.deinit();
        const top = place.top.folder.dir;
        try top.createDir(io, "temporary", .default_dir);
        try top.writeFile(io, .{ .sub_path = "caller.exe", .data = @embedFile("caller") });
        // Whether there are walls here at all.
        try std.testing.expectEqual(0, try place.inside(try place.plan("exit", "0")));

        var caller = try std.process.spawn(io, .{
            .argv = &.{ try place.at("caller.exe"), @tagName(end), try place.at("given"), try place.at("temporary") },
            .stdin = .ignore,
        });
        defer caller.kill(io);
        if (end == .started) {
            for (0..3000) |_| {
                if (sizeOf(top) != 0) break;
                try io.sleep(.fromMilliseconds(10), .awake);
            } else return error.NotStarted;
            caller.kill(io);
        } else _ = try caller.wait(io);

        // The helper runs from a file in there, which nothing can remove for as long as it does.
        for (0..500) |_| {
            if (top.deleteTree(io, "temporary")) |_| break else |_| try io.sleep(.fromMilliseconds(10), .awake);
        } else return error.StillRunning;
        const size = sizeOf(top);
        try io.sleep(.fromMilliseconds(500), .awake);
        try std.testing.expectEqual(size, sizeOf(top));
    }
}

fn sizeOf(dir: std.Io.Dir) u64 {
    return if (dir.statFile(io, "given/left", .{})) |file| file.size else |_| 0;
}
