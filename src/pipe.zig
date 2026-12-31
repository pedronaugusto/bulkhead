//! The helper's end of its caller's channel, where it is a descriptor.
const builtin = @import("builtin");
const std = @import("std");
const system = if (builtin.target.os.tag == .linux) @import("linux/system.zig") else @import("macos/system.zig");

pub const End = system.File;

/// The end that `value` names, null where it names none.
pub fn named(value: []const u8) ?End {
    const end = std.fmt.parseInt(End, value, 10) catch return null;
    return if (end < 3) null else end;
}

/// How many bytes came: 0 at the end, null where the system refused it.
pub fn read(end: End, bytes: []u8) ?usize {
    if (builtin.target.os.tag != .linux) return system.read(end, bytes);
    while (true) {
        const got = system.read(end, bytes);
        switch (got.code()) {
            .SUCCESS => return got.count(),
            .INTR => {},
            else => return null,
        }
    }
}

pub fn write(end: End, bytes: []const u8) void {
    _ = system.write(end, bytes);
}
