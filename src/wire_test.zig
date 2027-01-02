const std = @import("std");
const shakedown = @import("shakedown");
const wire = @import("wire.zig");

const gpa = std.testing.allocator;

const orders = [_]wire.Order{
    .{
        .program = "/usr/bin/env",
        .argv = &.{ "/usr/bin/env", "", "b c" },
        .links = &.{.{ .at = "/called", .to = "/is" }},
        .cwd = "/work",
        .trial = true,
        .terminal = true,
        .base = "/tmp/base",
        .folders = &.{ .{ .path = "/work", .access = .write }, .{ .path = "/opt", .access = .read } },
        .environ = &.{.{ .name = "A", .value = "1=2" }},
        .network = .{ .door = 8080 },
        .milliseconds = 12,
        .limits = .{ .memory = 1 << 40, .processor_microseconds = 7, .processes = 9 },
    },
    .{ .program = "", .argv = &.{}, .cwd = "", .base = "", .folders = &.{}, .environ = &.{}, .network = .closed },
};

test "an order and a word come out as they went in" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (orders) |order|
        try std.testing.expectEqualDeep(order, try wire.decode(wire.Order, arena, try wire.encode(arena, order)));
    for ([_]wire.Word{ .standing, .{ .refused = .{ .step = "the new root", .code = 13 } }, .{ .over = .time }, .not_shown, .paused, .unpaused, .pause_not_shown, .unpause_not_shown }) |word|
        try std.testing.expectEqualDeep(word, try wire.decode(wire.Word, arena, try wire.encode(arena, word)));
}

test "a message cut short anywhere, or with a byte over, is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (orders) |order| {
        const whole = try wire.encode(arena, order);
        for (0..whole.len) |cut| {
            errdefer std.debug.print("cut at {d} of {d}\n", .{ cut, whole.len });
            try std.testing.expectError(error.Malformed, wire.decode(wire.Order, arena, whole[0..cut]));
        }
        const over = try std.mem.concat(arena, u8, &.{ whole, "\x00" });
        try std.testing.expectError(error.Malformed, wire.decode(wire.Order, arena, over));
    }
}

test "another version of the format is refused as that" {
    const whole = try wire.encode(gpa, orders[0]);
    defer gpa.free(whole);
    std.mem.writeInt(u32, whole[0..4], wire.format_number + 1, .little);
    try std.testing.expectError(error.OtherFormat, wire.decode(wire.Order, gpa, whole));
}

test "a count larger than the message asks for no memory" {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u32, bytes[0..4], wire.format_number, .little);
    std.mem.writeInt(u32, bytes[4..8], std.math.maxInt(u32), .little);
    // The first thing of an order is its list of arguments.
    try std.testing.expectError(error.Malformed, wire.decode(wire.Order, std.testing.failing_allocator, &bytes));
}

/// A message with some of it changed is refused, or is an order that says all that was written:
/// written again it is the same.
fn readsAllOrNothing(_: void, case: *shakedown.Case) !void {
    const arena = case.gpa;
    const examples = [_][]const u8{ try wire.encode(arena, orders[0]), try wire.encode(arena, orders[1]) };
    const bytes = shakedown.gen.mutated(case.source, try arena.alloc(u8, 512), &examples);
    const order = wire.decode(wire.Order, arena, bytes) catch |err| switch (err) {
        error.OtherFormat, error.Malformed => return,
        error.OutOfMemory => return err,
    };
    try std.testing.expectEqualSlices(u8, bytes, try wire.encode(arena, order));
}

test "any bytes are an order or refused" {
    try shakedown.check(gpa, {}, readsAllOrNothing, .{ .cases = 5000 });
}
