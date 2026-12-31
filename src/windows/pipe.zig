//! The helper's end of its caller's channel on Windows: a pipe opened to be read and written at
//! once, so each of the two is begun and then waited for.
const std = @import("std");
const system = @import("system.zig");

pub const End = system.Handle;

/// The end that `value` names, null where it names none.
pub fn named(value: []const u8) ?End {
    const number = std.fmt.parseInt(usize, value, 10) catch return null;
    return if (number == 0 or number == @intFromPtr(system.invalid)) null else system.handleOf(number);
}

/// How many bytes came, 0 where the caller has closed its end.
pub fn read(end: End, bytes: []u8) ?usize {
    var one = One.make() orelse return null;
    defer one.deinit();
    _ = system.ReadFile(end, bytes.ptr, @intCast(bytes.len), null, &one.overlapped);
    return one.moved(end);
}

pub fn write(end: End, bytes: []const u8) void {
    var one = One.make() orelse return;
    defer one.deinit();
    _ = system.WriteFile(end, bytes.ptr, @intCast(bytes.len), null, &one.overlapped);
    _ = one.moved(end);
}

/// One read or write that is under way.
pub const One = struct {
    overlapped: system.Overlapped,

    pub fn make() ?One {
        return .{ .overlapped = .{ .event = system.CreateEventW(null, 1, 0, null) orelse return null } };
    }

    pub fn deinit(one: *One) void {
        _ = system.CloseHandle(one.overlapped.event.?);
    }

    /// Waits for it. How many bytes went over, 0 where there was no other side.
    pub fn moved(one: *One, end: End) usize {
        var count: u32 = 0;
        return if (system.GetOverlappedResult(end, &one.overlapped, &count, 1) == 0) 0 else count;
    }
};
