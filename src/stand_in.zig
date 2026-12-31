//! A helper with no walls, for the tests alone: it takes the order, says what the first argument of
//! the program tells it to, and answers what it is asked, so that all the caller does runs on
//! every system.
const std = @import("std");
const conduit = @import("conduit");
const wire = @import("wire.zig");

/// What it ends with once its caller is gone.
pub const ended_status = 7;

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    var channel = try conduit.Channel.inherited(io, init.environ_map, wire.channel_variable) orelse return 1;
    defer channel.deinit(io);
    var length: [4]u8 = undefined;
    try read(io, &channel, &length);
    const bytes = try init.arena.allocator().alloc(u8, std.mem.readInt(u32, &length, .little));
    try read(io, &channel, bytes);
    const order = try wire.decode(wire.Order, init.arena.allocator(), bytes);
    // What a start makes has to be there by the time the helper looks for it.
    const base = try std.Io.Dir.openDirAbsolute(io, order.base, .{});
    defer base.close(io);
    for ([_][]const u8{ "home", "root", "outside" }) |name| try base.access(io, name, .{});

    const does = std.meta.stringToEnum(enum { stands, refuses, dies, passes, leaves, refuses_and_leaves, falls_short, goes_on }, order.argv[1]) orelse return 1;
    switch (does) {
        .stands => try say(init, &channel, .standing),
        .leaves, .falls_short, .goes_on => try say(init, &channel, .standing),
        .refuses, .refuses_and_leaves => return refuses: {
            try say(init, &channel, .{ .refused = .{ .step = "a step", .code = 13 } });
            if (does == .refuses_and_leaves) try say(init, &channel, .not_shown);
            break :refuses 125;
        },
        .dies => return 1,
        .passes => {
            try say(init, &channel, .standing);
            try say(init, &channel, .{ .over = .time });
            return 0;
        },
    }
    while (true) {
        var byte: [1]u8 = undefined;
        read(io, &channel, &byte) catch return ended_status;
        try say(init, &channel, switch (std.enums.fromInt(wire.Ask, byte[0]) orelse return 1) {
            .pause => if (does == .falls_short) .pause_not_shown else .paused,
            .unpause => if (does == .falls_short) .unpause_not_shown else .unpaused,
            .end => {
                // Only the caller's going ends this one.
                if (does == .goes_on) continue;
                if (does == .leaves) try say(init, &channel, .not_shown);
                return ended_status;
            },
        });
    }
}

fn read(io: std.Io, channel: *conduit.OwnedFile, bytes: []u8) !void {
    var have: usize = 0;
    while (have < bytes.len) have += try channel.borrow().readStreaming(io, &.{bytes[have..]});
}

fn say(init: std.process.Init, channel: *conduit.OwnedFile, word: wire.Word) !void {
    const bytes = try wire.encode(init.arena.allocator(), word);
    var length: [4]u8 = undefined;
    std.mem.writeInt(u32, &length, @intCast(bytes.len), .little);
    for ([_][]const u8{ &length, bytes }) |part| try channel.borrow().writeStreamingAll(init.io, part);
}
