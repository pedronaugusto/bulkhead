//! A policy read back as the system's reader does. No start can tell one that is laid out wrong
//! from one that is refused.
const std = @import("std");
const policy = @import("policy.zig");
const expect = std.testing.expect;

const Reader = struct {
    bytes: []const u8,

    fn word(r: Reader, at: usize) usize {
        return std.mem.readInt(u32, r.bytes[at..][0..4], .little);
    }

    fn follow(r: Reader, at: usize) usize {
        return at + r.word(at);
    }

    /// Where the table's field lies, null where it is not set.
    fn field(r: Reader, table: usize, index: usize) ?usize {
        const vtable = table - r.word(table);
        const size = std.mem.readInt(u16, r.bytes[vtable..][0..2], .little);
        if (4 + 2 * index >= size) return null;
        const at = std.mem.readInt(u16, r.bytes[vtable + 4 + 2 * index ..][0..2], .little);
        return if (at == 0) null else table + at;
    }

    fn expectList(r: Reader, at: usize, wanted: []const []const u8) !void {
        const list = r.follow(at);
        try std.testing.expectEqual(wanted.len, r.word(list));
        for (wanted, 0..) |each, index| {
            const text = r.follow(list + 4 + 4 * index);
            try std.testing.expectEqualStrings(each, r.bytes[text + 4 ..][0..r.word(text)]);
            try std.testing.expectEqual(0, r.bytes[text + 4 + each.len]);
        }
    }
};

test "a policy names its folders, each to read or to write, and refuses the network" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const many: [1000]u8 = @splat('l');
    const long = "C:\\" ++ many;
    const written = [_][]const u8{ "C:\\given", "D:\\b", long };
    const read = [_][]const u8{"C:\\shown"};
    const r: Reader = .{ .bytes = try policy.encode(arena.allocator(), .{ .read_write = &written, .read_only = &read }) };
    try std.testing.expectEqualStrings("PSEC", r.bytes[4..8]);
    const root = r.follow(0);
    try std.testing.expectEqualSlices(u8, &.{ 1, 0, 0, 0 }, r.bytes[r.field(root, 0).?..][0..4]);
    for ([_]usize{ 1, 2, 3, 6, 8, 9 }) |unset| try std.testing.expectEqual(null, r.field(root, unset));
    try r.expectList(r.field(root, 4).?, &written);
    try r.expectList(r.field(root, 5).?, &read);
    const network = r.follow(r.field(root, 7).?);
    try std.testing.expectEqual(null, r.field(network, 0));
    // Nothing is set of what goes out, which is to refuse it.
    try std.testing.expectEqual(null, r.field(r.follow(r.field(network, 1).?), 0));

    const none: Reader = .{ .bytes = try policy.encode(arena.allocator(), .{}) };
    try expect(none.field(none.follow(0), 4) == null and none.field(none.follow(0), 5) == null);
    try expect(none.field(none.follow(0), 7) != null);
}

test "a long path says that it is one" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const tail: [250]u8 = @splat('a');
    for ([_][2][]const u8{
        .{ "C:\\short", "C:\\short" },
        .{ "C:\\" ++ tail, "\\\\?\\C:\\" ++ tail },
        .{ "\\\\server\\share\\" ++ tail, "\\\\?\\UNC\\server\\share\\" ++ tail },
        .{ "\\\\?\\C:\\" ++ tail, "\\\\?\\C:\\" ++ tail },
    }) |each| try std.testing.expectEqualStrings(each[1], try policy.named(arena.allocator(), each[0]));
}
