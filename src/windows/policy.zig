//! What a process security environment is told: the folders named, and no network. It is a
//! FlatBuffer with the identifier `PSEC`, laid out by the schema in Microsoft's MXC
//! (external/windows-sdk/ProcessSecurityEnvironment.fbs, MIT). Only the fields set here are written.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Policy = struct {
    read_write: []const []const u8 = &.{},
    read_only: []const []const u8 = &.{},
};

/// The bytes of `policy`: every program refused the network, and the folders named.
pub fn encode(arena: Allocator, policy: Policy) Allocator.Error![]const u8 {
    var size: usize = 256;
    for ([_][]const []const u8{ policy.read_write, policy.read_only }) |list| for (list) |path| {
        size += path.len + 16;
    };
    const buffer = try arena.alloc(u8, size);
    @memset(buffer, 0);
    var w: Writer = .{ .bytes = buffer };
    // The root's offset and the identifier.
    const root = w.take(4);
    @memcpy(buffer[w.take(4)..][0..4], "PSEC");

    // A table's vtable: its own size, the table's, then each field's place in the table, in the
    // schema's order. The root's fields: version 0, read_write 4, read_only 5, network_policy 7.
    const vtable = w.take(4 + 2 * 8);
    const table = w.take(4 + 4 + 4 * 3);
    w.short(vtable, 4 + 2 * 8);
    w.short(vtable + 2, @intCast(w.at - table));
    w.short(vtable + 4 + 2 * 0, 4);
    if (policy.read_write.len != 0) w.short(vtable + 4 + 2 * 4, 8);
    if (policy.read_only.len != 0) w.short(vtable + 4 + 2 * 5, 12);
    w.short(vtable + 4 + 2 * 7, 16);
    w.back(table, vtable);
    w.to(root, table);
    // Version 1.0 of the schema.
    w.short(table + 4, 1);
    if (policy.read_write.len != 0) w.to(table + 8, w.strings(policy.read_write));
    if (policy.read_only.len != 0) w.to(table + 12, w.strings(policy.read_only));

    // NetworkPolicy, of which `egress` 1 is an EndpointPolicy with nothing set, whose default
    // action is to deny.
    const network_vtable = w.take(4 + 2 * 2);
    const network = w.take(4 + 4);
    w.short(network_vtable, 4 + 2 * 2);
    w.short(network_vtable + 2, 4 + 4);
    w.short(network_vtable + 4 + 2 * 1, 4);
    w.back(network, network_vtable);
    w.to(table + 16, network);
    const egress_vtable = w.take(4);
    const egress = w.take(4);
    w.short(egress_vtable, 4);
    w.short(egress_vtable + 2, 4);
    w.back(egress, egress_vtable);
    w.to(network + 4, egress);
    return buffer[0..w.at];
}

/// `path` as a policy has to name it: one of more than 260 characters is passed over without a word
/// unless it says that it is long.
pub fn named(arena: Allocator, path: []const u8) Allocator.Error![]const u8 {
    const characters = std.unicode.calcWtf16LeLen(path) catch path.len;
    if (characters < 248 or std.mem.startsWith(u8, path, "\\\\?\\")) return path;
    return if (std.mem.startsWith(u8, path, "\\\\")) arena.print("\\\\?\\UNC\\{s}", .{path[2..]}) else arena.print("\\\\?\\{s}", .{path});
}

const Writer = struct {
    bytes: []u8,
    at: usize = 0,

    /// `length` bytes at the next multiple of four.
    fn take(w: *Writer, length: usize) usize {
        const start = std.mem.alignForward(usize, w.at, 4);
        w.at = start + std.mem.alignForward(usize, length, 4);
        return start;
    }

    fn short(w: *Writer, at: usize, value: u16) void {
        std.mem.writeInt(u16, w.bytes[at..][0..2], value, .little);
    }

    /// An offset at `at` forward to `target`.
    fn to(w: *Writer, at: usize, target: usize) void {
        std.mem.writeInt(u32, w.bytes[at..][0..4], @intCast(target - at), .little);
    }

    /// A table's first word: how far before it its vtable lies.
    fn back(w: *Writer, table: usize, vtable: usize) void {
        std.mem.writeInt(i32, w.bytes[table..][0..4], @intCast(table - vtable), .little);
    }

    fn strings(w: *Writer, values: []const []const u8) usize {
        const list = w.take(4 + 4 * values.len);
        std.mem.writeInt(u32, w.bytes[list..][0..4], @intCast(values.len), .little);
        for (values, 0..) |value, i| w.to(list + 4 + 4 * i, w.string(value));
        return list;
    }

    /// Its length, its bytes and a zero.
    fn string(w: *Writer, value: []const u8) usize {
        const text = w.take(4 + value.len + 1);
        std.mem.writeInt(u32, w.bytes[text..][0..4], @intCast(value.len), .little);
        @memcpy(w.bytes[text + 4 ..][0..value.len], value);
        return text;
    }
};
