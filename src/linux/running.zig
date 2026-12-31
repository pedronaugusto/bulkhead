//! What runs of a start, for the tests.
const std = @import("std");
const linux = std.os.linux;

const io = std.testing.io;

/// How many processes are the helper's, by the file they were started from, or work in `given`.
pub fn running(_: []const u8, given: []const u8) !usize {
    var processes = try std.Io.Dir.cwd().openDir(io, "/proc", .{ .iterate = true });
    defer processes.close(io);
    var each = processes.iterate();
    var count: usize = 0;
    while (try each.next(io)) |entry| {
        _ = std.fmt.parseInt(u32, entry.name, 10) catch continue;
        count += @intFromBool(leads(entry.name, "exe", "/memfd:bulkhead-helper") or leads(entry.name, "cwd", given));
    }
    return count;
}

/// Whether what the process `number` has as `what` begins with `with`. One that has ended has none,
/// and one of another user's does not say.
fn leads(number: []const u8, comptime what: []const u8, with: []const u8) bool {
    var name: [64]u8 = undefined;
    const path = std.mem.printSentinel(&name, "/proc/{s}/" ++ what, .{number}, 0) catch return false;
    var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const length = linux.readlink(path, &buffer, buffer.len);
    return linux.errno(length) == .SUCCESS and std.mem.startsWith(u8, buffer[0..length], with);
}
