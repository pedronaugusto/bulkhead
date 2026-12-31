//! The steps that close a process in, each of which has to pass. The process has one thread and
//! no allocator to give back to: at the first step the system refuses it says which, and ends.
const std = @import("std");
const system = @import("system.zig");

/// What a process inside says to the helper before the program starts.
pub const Word = extern struct {
    kind: Kind,
    /// The system's number, where a step was refused.
    code: u32 = 0,
    name: [112]u8 = @splat(0),

    pub const Kind = enum(u32) { refused, proven, _ };

    pub fn text(word: *const Word) []const u8 {
        return std.mem.sliceTo(&word.name, 0);
    }
};

/// Told a step the system refused, and why, by a process that then ends.
pub const Refused = *const fn (name: []const u8, code: u32) noreturn;

/// The status of a process that ended at a step.
pub const refused_status = 125;

pub const Steps = struct {
    /// Where the helper reads what was refused.
    to: system.File,

    /// What the system gave for the step `name`.
    pub fn take(steps: Steps, name: []const u8, result: system.Result) usize {
        if (!result.passed()) steps.refuse(name, @backingInt(result.code()));
        return result.count();
    }

    pub fn pass(steps: Steps, name: []const u8, result: system.Result) void {
        _ = steps.take(name, result);
    }

    pub fn file(steps: Steps, name: []const u8, result: system.Result) system.File {
        steps.pass(name, result);
        return result.file();
    }

    pub fn refuse(steps: Steps, name: []const u8, code: u32) noreturn {
        var word: Word = .{ .kind = .refused, .code = code };
        const length = @min(name.len, word.name.len - 1);
        @memcpy(word.name[0..length], name[0..length]);
        steps.say(word);
        system.exit(refused_status);
    }

    pub fn outOfMemory(steps: Steps) noreturn {
        steps.refuse("memory for the set-up", @backingInt(system.Error.NOMEM));
    }

    /// Less than the system writes whole, so no word is cut or mixed with another's.
    pub fn say(steps: Steps, word: Word) void {
        _ = system.write(steps.to, std.mem.asBytes(&word));
    }
};

/// Text for the system, in the memory of a process that ends soon.
pub fn print(steps: Steps, arena: std.mem.Allocator, comptime format: []const u8, args: anytype) [:0]const u8 {
    return arena.printSentinel(format, args, 0) catch steps.outOfMemory();
}

/// Writes `value` to the file at `path`, which is there.
pub fn put(path: [:0]const u8, value: []const u8) system.Result {
    const opened = system.open(path, .{ .ACCMODE = .WRONLY, .CLOEXEC = true }, 0);
    if (!opened.passed()) return opened;
    defer system.close(opened.file());
    return system.write(opened.file(), value);
}
