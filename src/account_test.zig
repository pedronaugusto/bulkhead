//! Looks that are made up, in milliseconds.
const std = @import("std");
const account_file = @import("account.zig");
const Account = account_file.Account;
const Reading = account_file.Reading;

const expectEqual = std.testing.expectEqual;

/// One process at a look: its number, its parent's, what it took and what its children did.
const Seen = struct { c_int, c_int, u32, u32 };

const Looks = struct {
    account: Account,

    /// What all have taken by a look that shows `seen`.
    fn look(looks: *Looks, seen: []const Seen) !u64 {
        looks.account.open();
        for (seen) |each| try looks.account.add(reading(each, 7));
        return looks.closed();
    }

    fn closed(looks: *Looks) !u64 {
        return (try looks.account.close()).raw() / std.time.ns_per_ms;
    }

    fn reading(seen: Seen, began: u64) Reading {
        const process, const parent, const own, const children = seen;
        return .{
            .process = process,
            .parent = parent,
            .began = began,
            .own = .fromRaw(@as(u64, own) * std.time.ns_per_ms),
            .children = .fromRaw(@as(u64, children) * std.time.ns_per_ms),
        };
    }
};

test "what a child took is counted once, whether its parent has waited for it or not yet" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var looks: Looks = .{ .account = .{ .memory = arena.allocator() } };
    try expectEqual(0, try looks.look(&.{.{ 10, 5, 0, 0 }}));
    try expectEqual(300, try looks.look(&.{ .{ 10, 5, 0, 0 }, .{ 11, 10, 300, 0 } }));
    // Ended and not waited for, as the system tells of it or not.
    try expectEqual(300, try looks.look(&.{ .{ 10, 5, 0, 0 }, .{ 11, 10, 300, 0 } }));
    try expectEqual(300, try looks.look(&.{.{ 10, 5, 0, 0 }}));
    for (0..4) |_| try expectEqual(300, try looks.look(&.{.{ 10, 5, 0, 300 }}));
}

test "what a child took after the last look at it is counted once its parent has waited for it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var looks: Looks = .{ .account = .{ .memory = arena.allocator() } };
    _ = try looks.look(&.{ .{ 10, 5, 0, 0 }, .{ 11, 10, 100, 0 } });
    _ = try looks.look(&.{.{ 10, 5, 0, 120 }});
    try expectEqual(120, try looks.look(&.{.{ 10, 5, 0, 120 }}));
}

test "children too short for any look are counted once they were waited for" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var looks: Looks = .{ .account = .{ .memory = arena.allocator() } };
    _ = try looks.look(&.{.{ 10, 5, 0, 0 }});
    _ = try looks.look(&.{.{ 10, 5, 1, 50 }});
    _ = try looks.look(&.{.{ 10, 5, 2, 90 }});
    try expectEqual(93, try looks.look(&.{.{ 10, 5, 3, 90 }}));
}

test "a parent asked after its child ended in the same look does not have it counted twice" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var looks: Looks = .{ .account = .{ .memory = arena.allocator() } };
    _ = try looks.look(&.{ .{ 11, 10, 80, 0 }, .{ 10, 5, 0, 0 } });
    // The child was read first, then ended and was waited for, then the parent was read.
    try expectEqual(100, try looks.look(&.{ .{ 11, 10, 100, 0 }, .{ 10, 5, 0, 101 } }));
    try expectEqual(101, try looks.look(&.{.{ 10, 5, 0, 101 }}));
    try expectEqual(101, try looks.look(&.{.{ 10, 5, 0, 101 }}));
}

test "what one took that was let go of stays counted, and takes nothing off another's" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var looks: Looks = .{ .account = .{ .memory = arena.allocator() } };
    // The system's first has it now.
    _ = try looks.look(&.{ .{ 10, 5, 0, 0 }, .{ 11, 1, 20, 0 } });
    _ = try looks.look(&.{.{ 10, 5, 0, 0 }});
    _ = try looks.look(&.{.{ 10, 5, 0, 30 }});
    try expectEqual(50, try looks.look(&.{.{ 10, 5, 0, 30 }}));
}

test "one below another that ends with it is counted once where the one above both has waited" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var looks: Looks = .{ .account = .{ .memory = arena.allocator() } };
    _ = try looks.look(&.{ .{ 10, 5, 0, 0 }, .{ 11, 10, 5, 0 }, .{ 12, 11, 40, 0 } });
    _ = try looks.look(&.{.{ 10, 5, 0, 45 }});
    for (0..3) |_| try expectEqual(45, try looks.look(&.{.{ 10, 5, 0, 45 }}));
}

test "where one ends with its child and had not waited for it, as much of others' that no look saw is left out, once" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var looks: Looks = .{ .account = .{ .memory = arena.allocator() } };
    try expectEqual(300, try looks.look(&.{ .{ 10, 5, 0, 0 }, .{ 11, 10, 0, 0 }, .{ 12, 11, 300, 0 } }));
    // Nothing of the 300 is told of with the children of the one above.
    _ = try looks.look(&.{.{ 10, 5, 0, 0 }});
    // What children no look saw took: 300 that are left out, and then all.
    _ = try looks.look(&.{.{ 10, 5, 0, 300 }});
    try expectEqual(300, try looks.look(&.{.{ 10, 5, 0, 300 }}));
    _ = try looks.look(&.{.{ 10, 5, 0, 700 }});
    try expectEqual(700, try looks.look(&.{.{ 10, 5, 0, 700 }}));
    // What a look saw is never left out.
    try expectEqual(750, try looks.look(&.{ .{ 10, 5, 0, 700 }, .{ 13, 10, 50, 0 } }));
}

test "another process with a number that was used before is counted from its own beginning" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var looks: Looks = .{ .account = .{ .memory = arena.allocator() } };
    _ = try looks.look(&.{ .{ 10, 5, 0, 0 }, .{ 11, 10, 40, 0 } });
    looks.account.open();
    try looks.account.add(Looks.reading(.{ 10, 5, 0, 40 }, 7));
    try looks.account.add(Looks.reading(.{ 11, 10, 3, 0 }, 8));
    try expectEqual(43, try looks.closed());
    looks.account.open();
    try looks.account.add(Looks.reading(.{ 10, 5, 0, 40 }, 7));
    try looks.account.add(Looks.reading(.{ 11, 10, 4, 0 }, 8));
    try expectEqual(44, try looks.closed());
}

test "one the system says nothing of for a look has not ended" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var looks: Looks = .{ .account = .{ .memory = arena.allocator() } };
    _ = try looks.look(&.{ .{ 10, 5, 0, 0 }, .{ 11, 10, 40, 0 } });
    looks.account.open();
    try looks.account.add(Looks.reading(.{ 10, 5, 0, 0 }, 7));
    looks.account.keep(11);
    _ = try looks.closed();
    try expectEqual(50, try looks.look(&.{ .{ 10, 5, 0, 0 }, .{ 11, 10, 50, 0 } }));
}

test "what was counted of one whose parent was never found is not counted again with another's children" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var looks: Looks = .{ .account = .{ .memory = arena.allocator() } };
    _ = try looks.look(&.{.{ 12, 11, 40, 0 }});
    _ = try looks.look(&.{.{ 11, 5, 0, 40 }});
    try expectEqual(40, try looks.look(&.{.{ 11, 5, 0, 40 }}));
}
