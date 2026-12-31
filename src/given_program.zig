//! What the program is started with, on every system: its arguments, and the variables it finds.
const std = @import("std");
const wire = @import("wire.zig");
const Allocator = std.mem.Allocator;

/// A list as the system takes it.
pub const List = [:null]const ?[*:0]const u8;

pub fn arguments(arena: Allocator, order: wire.Order) Allocator.Error!List {
    const list = try arena.allocSentinel(?[*:0]const u8, order.argv.len, null);
    for (list, order.argv) |*to, from| to.* = try arena.dupeSentinel(u8, from, 0);
    return list;
}

/// The variables given, and before them those of this package's own that were not. `home` is where
/// the program finds the folder made for it.
pub fn variables(arena: Allocator, order: wire.Order, home: []const u8) Allocator.Error!List {
    var list: std.ArrayList(?[*:0]const u8) = .empty;
    for ([_]@import("plan.zig").Variable{
        .{ .name = "PATH", .value = "/usr/local/bin:/usr/bin:/bin" },
        .{ .name = "HOME", .value = home },
        .{ .name = "TMPDIR", .value = home },
    }) |own| {
        for (order.environ) |given| {
            if (std.mem.eql(u8, given.name, own.name)) break;
        } else try list.append(arena, try arena.printSentinel("{s}={s}", .{ own.name, own.value }, 0));
    }
    for (order.environ) |given| try list.append(arena, try arena.printSentinel("{s}={s}", .{ given.name, given.value }, 0));
    return list.toOwnedSliceSentinel(arena, null);
}
