//! The program that closes itself in and starts another in its place. It is started by this
//! package alone, which gives it a channel in a variable and an order through it.
const builtin = @import("builtin");
const std = @import("std");
const assert = @import("aegis").assert;
const wire = @import("wire.zig");

const system = switch (builtin.target.os.tag) {
    .linux => @import("linux/helper.zig"),
    .macos => @import("macos/helper.zig"),
    .windows => @import("windows/helper.zig"),
    else => @compileError("no helper is written for this system"),
};

const pipe = if (builtin.target.os.tag == .windows) @import("windows/pipe.zig") else @import("pipe.zig");

/// The status where there was nothing to carry out.
const unasked_status = 64;

var channel: pipe.End = undefined;

pub fn main(init: std.process.Init) u8 {
    const arena = init.arena.allocator();
    // Started once more behind the walls, with no channel: what it is to try is in its arguments.
    if (builtin.target.os.tag == .windows) @import("windows/inside.zig").proveIfAsked(init);
    const value = init.environ_map.get(wire.channel_variable) orelse return unasked_status;
    channel = pipe.named(value) orelse return unasked_status;
    const order = read(arena) catch return unasked_status;
    system.run(arena, order, channel, tell);
}

fn read(arena: std.mem.Allocator) !wire.Order {
    var length: [4]u8 = undefined;
    try readWhole(&length);
    const count = std.mem.readInt(u32, &length, .little);
    if (count > wire.max_message) return error.Malformed;
    const bytes = try arena.alloc(u8, count);
    try readWhole(bytes);
    return wire.decode(wire.Order, arena, bytes);
}

fn readWhole(bytes: []u8) !void {
    var have: usize = 0;
    while (have < bytes.len) {
        const got = pipe.read(channel, bytes[have..]) orelse return error.ReadFailed;
        if (got == 0) return error.EndOfStream;
        have += got;
    }
}

/// Says `word` to the caller. Nothing hears of a failure here: a caller that is gone, or that
/// reads no whole word, takes the start for refused.
fn tell(word: wire.Word) void {
    var buffer: [512]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&buffer);
    const bytes = wire.encode(fixed.allocator(), word) catch assert.never("a word and the name of a step fit");
    var length: [4]u8 = undefined;
    std.mem.writeInt(u32, &length, @intCast(bytes.len), .little);
    for ([_][]const u8{ &length, bytes }) |part| pipe.write(channel, part);
}
