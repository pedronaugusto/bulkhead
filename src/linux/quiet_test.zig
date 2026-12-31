const std = @import("std");
const linux = std.os.linux;
const quiet = @import("quiet.zig");
const stateIn = quiet.stateIn;

test "a thread's state is what follows its program's name, whatever that holds" {
    try std.testing.expectEqual('T', stateIn("12 (sh) T 1 12"));
    try std.testing.expectEqual('R', stateIn("12 (a) T (b) R 1 12"));
    for ([_][]const u8{ "", "12", "12 (sh", "12 (sh)", "12 (sh) " }) |short| try std.testing.expectEqual(null, stateIn(short));
}

test "a thread is starting another in the calls that do, and in no other nor where it is not said" {
    var buffer: [64]u8 = undefined;
    for ([_]struct { linux.SYS, bool }{ .{ .clone, true }, .{ .clone3, true }, .{ .write, false }, .{ .fsync, false } }) |each| {
        const call, const starts = each;
        try std.testing.expectEqual(starts, quiet.startsAnother(try std.mem.print(&buffer, "{d} 0x4111 0x0 0x0", .{@backingInt(call)})));
    }
    for ([_][]const u8{ "", "running\n", "-1 0x7ffc 0x7f12", " ", "99999999999999999999999 0x0" }) |said| try std.testing.expect(!quiet.startsAnother(said));
}
