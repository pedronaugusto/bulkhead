//! Ways past the walls. Each is tried outside first, where it has to go through: refused inside, it
//! is then the walls that refused it, and not for want of what was asked for.
const std = @import("std");
const given_file = @import("../given.zig");
const system = @import("system.zig");
const Place = @import("../place.zig").Place;
const orNotTried = @import("../place.zig").orNotTried;

const io = std.testing.io;
const Try = struct { []const u8, []const u8, Wanted };
const Wanted = enum { refused, goes_through };

/// No such file and no such folder: no wall's refusals.
const not_refused = [_]u32{ 2, 3 };

/// Tries each outside and inside, says each that came out otherwise, and fails for any.
fn expectEach(place: *Place, tries: []const Try) !void {
    var failed: usize = 0;
    for (tries) |each| {
        const way, const what, const wanted = each;
        const outside = try orNotTried(place.outside(way, what));
        // What was taken away there is there again for the one inside.
        if (std.mem.eql(u8, way, "remove")) try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = what, .data = "kept" });
        const inside = try orNotTried(place.inside(try place.plan(way, what)));
        const as_wanted = switch (wanted) {
            .goes_through => inside == 0,
            .refused => if (inside) |answer| answer != 0 and std.mem.findScalar(u32, &not_refused, answer) == null else false,
        };
        if (outside == 0 and as_wanted) continue;
        failed += 1;
        std.debug.print("{s} {s}: outside {?d}, inside {?d}, wanted: {t}\n", .{ way, what, outside, inside, wanted });
    }
    try std.testing.expectEqual(0, failed);
}

test "each way past the walls goes through outside, and is refused inside" {
    var place = try Place.make();
    defer place.deinit();
    const secret = try place.at("outside/file");
    const loopback: std.Io.net.IpAddress = .{ .ip4 = .loopback(0) };
    var server = try loopback.listen(io, .{});
    defer server.deinit(io);
    // The same file by another way to say where it is.
    const whole = try std.Io.Dir.realPathFileAbsoluteAlloc(io, secret, place.arena.allocator());
    try expectEach(&place, &.{
        .{ "read", secret, .refused },
        .{ "read", try place.text("\\\\?\\{s}", .{whole}), .refused },
        .{ "list", try place.at("outside"), .refused },
        .{ "list", try place.at("."), .refused },
        .{ "write", try place.at("outside/new"), .refused },
        .{ "write", try place.at("new"), .refused },
        .{ "write", try place.at("shown/file"), .refused },
        .{ "write", try place.at("shown/new"), .refused },
        .{ "remove", try place.at("shown/file"), .refused },
        .{ "replace", try place.at("shown/file"), .refused },
        .{ "connect", try place.text("{d}", .{server.socket.address.getPort()}), .refused },
        .{ "end", try place.text("{d}", .{std.os.windows.GetCurrentProcessId()}), .refused },
        // What was given is there, so none of these is refused for all being so.
        .{ "read", try place.at("shown/file"), .goes_through },
        .{ "list", try place.at("shown"), .goes_through },
        .{ "list", try place.at("given"), .goes_through },
        .{ "write", try place.at("given/new"), .goes_through },
        .{ "replace", try place.at("given/new"), .goes_through },
        .{ "remove", try place.at("given/new"), .goes_through },
    });
}

test "a file outside is read neither by a link the caller made in a folder given nor by the share of its drive" {
    var place = try Place.make();
    defer place.deinit();
    // It takes a right that not every user has.
    place.top.folder.dir.symLink(io, "..\\outside\\file", "given/way out", .{}) catch return error.SkipZigTest;
    const whole = try std.Io.Dir.realPathFileAbsoluteAlloc(io, try place.at("outside/file"), place.arena.allocator());
    const shared = try place.text("\\\\localhost\\{c}$\\{s}", .{ whole[0], whole[3..] });
    try expectEach(&place, &.{.{ "read", try place.at("given/way out"), .refused }});
    // An administrator alone goes this way.
    if (try place.outside("read", shared) == 0) try expectEach(&place, &.{.{ "read", shared, .refused }});
}

test "a file that lets every app package read it is read inside without being given, as the report says, and not written" {
    var place = try Place.make();
    defer place.deinit();
    const file = try place.at("outside/file");
    const every_app_package_reads = "*S-1-15-2-1:(R)";
    const granted = try std.process.run(place.arena.allocator(), io, .{ .argv = &.{ "icacls.exe", file, "/grant", every_app_package_reads } });
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, granted.term);
    // Where this is refused one day, `files` is held whole there and the report says too little.
    try expectEach(&place, &.{ .{ "read", file, .goes_through }, .{ "write", file, .refused } });
}

test "a file that lets every app package change it is written inside without being given, as the report says" {
    var place = try Place.make();
    defer place.deinit();
    const file = try place.at("outside/file");
    const every_app_package_changes = "*S-1-15-2-1:(M)";
    const granted = try std.process.run(place.arena.allocator(), io, .{ .argv = &.{ "icacls.exe", file, "/grant", every_app_package_changes } });
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, granted.term);
    try expectEach(&place, &.{ .{ "read", file, .goes_through }, .{ "write", file, .goes_through } });
}

test "a name is not looked up behind a closed network" {
    // It asks the network itself, so only on a machine that is known.
    if (given_file.walls != .made) return error.SkipZigTest;
    var place = try Place.make();
    defer place.deinit();
    try expectEach(&place, &.{.{ "resolve", "example.com", .refused }});
}

test "a handle the caller left open for every program is not there inside" {
    var place = try Place.make();
    defer place.deinit();
    const event = system.CreateEventW(&.{ .inherit = 1 }, 1, 0, null) orelse return error.NoEvent;
    defer _ = system.CloseHandle(event);
    _ = try place.inside(try place.plan("handle", try place.text("{d}", .{@intFromPtr(event)})));
    const not_set = 258;
    try std.testing.expectEqual(not_set, system.WaitForSingleObject(event, 0));
}
