//! What goes between the caller and the helper. The helper may be an installed one of another
//! version, so every message opens with the number of this format, and one that is not whole, or
//! has a byte over, is refused as a whole: a plan read wrong would be a wall in the wrong place.
const std = @import("std");
const plan_file = @import("plan.zig");
const Allocator = std.mem.Allocator;

/// Changed with every change to what is written here.
pub const format_number: u32 = 3;
/// The most a message may hold: a plan is an argument list and an environment, and the systems
/// take no more of those.
pub const max_message = 8 << 20;

/// The variable the helper finds its end of the channel named in.
pub const channel_variable = "BULKHEAD_CHANNEL";

/// A plan as the helper carries it out: checked, its paths resolved, its hosts left with the gate.
pub const Order = struct {
    /// Where the program is, the links of its folder followed. What it is called is in `argv`.
    program: []const u8,
    argv: []const []const u8,
    cwd: []const u8,
    /// Whether this is the trial: all is set up and proven, and no program started.
    trial: bool = false,
    /// Whether the streams are a terminal that is the program's own.
    terminal: bool = false,
    /// The folder made for this start, private to the caller. In it are `home`, given to the
    /// program to write, `root`, an empty folder, and `outside`, a file the walls are proven by.
    base: []const u8,
    folders: []const plan_file.Folder,
    /// What leads to a folder inside as it did outside, where the plan named one by a link.
    links: []const Link = &.{},
    environ: []const plan_file.Variable,
    network: Way,
    milliseconds: ?u64 = null,
    /// Null where none is asked for.
    limits: ?Limits = null,
    by: By = .{},

    /// What a start stands by on Linux. A machine may have less than all of it.
    pub const By = struct {
        /// Whether a control group holds the limits. Without one they are looked at.
        group: bool = false,
        /// Whether the program is in namespaces, with Landlock and seccomp behind them. Without
        /// them those two are all there is.
        namespaces: bool = true,
    };

    pub const Link = struct { at: []const u8, to: []const u8 };

    pub const Limits = struct { memory: ?u64 = null, processor: ?u32 = null, processor_microseconds: ?u64 = null, processes: ?u32 = null };

    pub const Way = union(enum) {
        closed,
        /// A gate outside: this port of the machine, where the helper cannot hand the door out.
        door: u16,
        open,
    };
};

/// The step that is the program itself: whether it is there inside, and may be run.
pub const program_step = "the program";

/// What the caller may ask once the walls stand: a byte each. A pause and its end have an answer
/// each, and `end` has the helper's own end, which closing the channel asks for as well.
pub const Ask = enum(u8) { pause = 1, unpause = 2, end = 3 };

/// Says a word to whoever started this process.
pub const Tell = *const fn (word: Word) void;

/// What the helper says back, one at a time.
pub const Word = union(enum) {
    /// The walls stand and were proven; the program starts.
    standing,
    /// The system refused a step, and nothing was started.
    refused: Refusal,
    /// This limit was passed and all was ended for it, after `standing`.
    over: Limit,
    /// All that is known to be inside was told to end, and the system does not say of a process
    /// whether it is inside, or what runs, or how many are left. After the word of what it was
    /// ended for, if there is one.
    not_shown,
    /// Nothing inside runs any more, after `Ask.pause`.
    paused,
    /// All runs again, after `Ask.unpause`.
    unpaused,
    /// There is still a process that the system does not say of whether it is inside, or that it
    /// refuses to stop, or to have go on, or it does not say what runs. The answer to a pause, and
    /// to its end.
    pause_not_shown,
    unpause_not_shown,

    pub const Limit = enum { memory, processor, processor_time, processes, time };
    pub const Refusal = struct { step: []const u8, code: u32 };
};

pub const DecodeError = error{
    /// The other side writes another version of this format.
    OtherFormat,
    /// The message ends early, has bytes over, or says what cannot be.
    Malformed,
    OutOfMemory,
};

/// The message for `value`, an `Order` or a `Word`, without its length.
pub fn encode(gpa: Allocator, value: anytype) Allocator.Error![]u8 {
    var bytes: std.ArrayList(u8) = .empty;
    errdefer bytes.deinit(gpa);
    try number(gpa, &bytes, u32, format_number);
    try put(gpa, &bytes, value);
    return bytes.toOwnedSlice(gpa);
}

/// The value of a message `encode` made. Its texts are in `bytes`, its lists in `arena`.
pub fn decode(comptime T: type, arena: Allocator, bytes: []const u8) DecodeError!T {
    var left: Left = .{ .bytes = bytes };
    if (try left.number(u32) != format_number) return error.OtherFormat;
    const value = try left.take(T, arena);
    if (left.bytes.len != 0) return error.Malformed;
    return value;
}

fn put(gpa: Allocator, bytes: *std.ArrayList(u8), value: anytype) Allocator.Error!void {
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .void => {},
        .int => try number(gpa, bytes, T, value),
        .bool => try bytes.append(gpa, @intFromBool(value)),
        .@"enum" => try number(gpa, bytes, u8, @intCast(@backingInt(value))),
        .optional => if (value) |given| {
            try bytes.append(gpa, 1);
            try put(gpa, bytes, given);
        } else try bytes.append(gpa, 0),
        .pointer => |pointer| {
            try number(gpa, bytes, u32, @intCast(value.len));
            if (pointer.child == u8) try bytes.appendSlice(gpa, value) else for (value) |item| try put(gpa, bytes, item);
        },
        .@"struct" => inline for (@typeInfo(T).@"struct".field_names) |field| try put(gpa, bytes, @field(value, field)),
        .@"union" => switch (value) {
            inline else => |given, tag| {
                try put(gpa, bytes, tag);
                try put(gpa, bytes, given);
            },
        },
        else => comptime unreachable,
    }
}

fn number(gpa: Allocator, bytes: *std.ArrayList(u8), comptime Int: type, value: Int) Allocator.Error!void {
    var buffer: [@sizeOf(Int)]u8 = undefined;
    std.mem.writeInt(Int, &buffer, value, .little);
    try bytes.appendSlice(gpa, &buffer);
}

/// What of a message is not read yet.
const Left = struct {
    bytes: []const u8,

    fn take(left: *Left, comptime T: type, arena: Allocator) DecodeError!T {
        switch (@typeInfo(T)) {
            .void => return {},
            .int => return left.number(T),
            .bool => return switch (try left.number(u8)) {
                0 => false,
                1 => true,
                else => error.Malformed,
            },
            .@"enum" => return std.enums.fromInt(T, try left.number(u8)) orelse error.Malformed,
            .optional => |optional| return switch (try left.number(u8)) {
                0 => null,
                1 => try left.take(optional.child, arena),
                else => error.Malformed,
            },
            .pointer => |pointer| {
                const count = try left.number(u32);
                if (pointer.child == u8) return left.some(count);
                // An item is a byte at the least, so no count asks for more than the message holds.
                if (count > left.bytes.len) return error.Malformed;
                const items = try arena.alloc(pointer.child, count);
                for (items) |*item| item.* = try left.take(pointer.child, arena);
                return items;
            },
            .@"struct" => {
                var value: T = undefined;
                inline for (@typeInfo(T).@"struct".field_names) |field|
                    @field(value, field) = try left.take(@FieldType(T, field), arena);
                return value;
            },
            .@"union" => |tagged| switch (try left.take(tagged.tag_type.?, arena)) {
                inline else => |tag| return @unionInit(T, @tagName(tag), try left.take(@FieldType(T, @tagName(tag)), arena)),
            },
            else => comptime unreachable,
        }
    }

    fn number(left: *Left, comptime Int: type) DecodeError!Int {
        const bytes = try left.some(@sizeOf(Int));
        return std.mem.readInt(Int, bytes[0..@sizeOf(Int)], .little);
    }

    fn some(left: *Left, count: usize) DecodeError![]const u8 {
        if (count > left.bytes.len) return error.Malformed;
        defer left.bytes = left.bytes[count..];
        return left.bytes[0..count];
    }
};
