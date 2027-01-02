//! Whether all inside, but the first process there, has stopped. A stop is asked of all at once,
//! and each thread stops when it next comes back from the system: only then does nothing run. And
//! which of them the program had stopped itself, for those stay so.
const std = @import("std");
const Allocator = std.mem.Allocator;
const assert = @import("aegis").assert;
const system = @import("system.zig");

/// Whether every thread inside, but this process's, has stopped or ended. One held in the
/// system may still write, however long it takes, and is waited for. But one held in the call that
/// starts another counts as stopped: it may wait there until that one, stopped too, is a program.
/// The call writes nothing, and starts none in a process that was told to stop.
pub fn isQuiet() bool {
    var processes = Numbers.open("/proc") catch return false;
    defer processes.close();
    while (processes.next() catch return false) |process| {
        if (!isInside(process)) continue;
        var buffer: [64]u8 = undefined;
        // One that is gone by now has ended. Of any other nothing is known.
        var threads = Numbers.open(path(&buffer, "/proc/{d}/task", .{process})) catch |err| switch (err) {
            error.Gone => continue,
            error.Refused => return false,
        };
        defer threads.close();
        while (threads.next() catch |err| switch (err) {
            error.Gone => null,
            error.Refused => return false,
        }) |thread| {
            const state = stateOf(path(&buffer, "/proc/{d}/task/{d}/stat", .{ process, thread })) catch |err| switch (err) {
                error.Gone => continue,
                error.Refused => return false,
            };
            switch (state) {
                'T', 't', 'Z', 'X' => {},
                'D' => if (!isStarting(path(&buffer, "/proc/{d}/task/{d}/syscall", .{ process, thread }))) return false,
                else => return false,
            }
        }
    }
    return true;
}

/// Whether the process `number` of those `/proc` shows is the program or was started by it, asked by the
/// first process inside. Those are all it can send a signal to but itself: in a namespace there are no
/// others, and without one Landlock refuses it those. One that is gone is not.
pub fn isInside(number: u32) bool {
    const process = std.math.cast(system.Process, number) orelse return false;
    return process > 0 and process != system.ownProcess() and system.maySend(process).passed();
}

/// The processes the program itself had stopped when all was told to stop. They are told nothing when
/// all else is told to go on. Where the system does not say, or there is no memory to keep it in,
/// all go on. One the program lets go on after the look and before all is stopped is taken for
/// stopped by it: after that nothing tells the two apart.
pub const Kept = struct {
    stopped: std.ArrayList(system.Process) = .empty,
    others: std.ArrayList(system.Process) = .empty,

    /// Looks who is stopped now, before all is.
    pub fn look(kept: *Kept, arena: Allocator) void {
        kept.stopped.clearRetainingCapacity();
        kept.findStopped(arena) catch kept.stopped.clearRetainingCapacity();
    }

    /// Has all go on but those.
    pub fn goOn(kept: *Kept, arena: Allocator) void {
        defer kept.stopped.clearRetainingCapacity();
        kept.others.clearRetainingCapacity();
        // All of them are known before the first goes on, which may then start and stop its own.
        const known = if (kept.stopped.items.len == 0) false else if (kept.findOthers(arena)) |_| true else |_| false;
        if (!known) {
            _ = system.send(.CONT, .all);
            return;
        }
        for (kept.others.items) |process| _ = system.send(.CONT, .{ .one = process });
    }

    fn findStopped(kept: *Kept, arena: Allocator) error{ Gone, Refused, OutOfMemory }!void {
        var processes = try Numbers.open("/proc");
        defer processes.close();
        while (try processes.next()) |process| {
            if (!isInside(process)) continue;
            var buffer: [64]u8 = undefined;
            const state = stateOf(path(&buffer, "/proc/{d}/stat", .{process})) catch |err| if (err == error.Gone) continue else return err;
            if (state == 'T') try kept.stopped.append(arena, std.math.cast(system.Process, process) orelse return error.Refused);
        }
    }

    fn findOthers(kept: *Kept, arena: Allocator) error{ Gone, Refused, OutOfMemory }!void {
        var processes = try Numbers.open("/proc");
        defer processes.close();
        while (try processes.next()) |number| {
            const process = std.math.cast(system.Process, number) orelse return error.Refused;
            if (!isInside(number) or std.mem.findScalar(system.Process, kept.stopped.items, process) != null) continue;
            try kept.others.append(arena, process);
        }
    }
};

pub fn path(buffer: *[64]u8, comptime format: []const u8, args: anytype) [:0]const u8 {
    return std.mem.printSentinel(buffer, format, args, 0) catch assert.never("two numbers of 32 bits and a path of the system's fit");
}

/// Whether what a call was about has ended meanwhile, or the system does not say.
fn passed(result: system.Result) error{ Gone, Refused }!void {
    return switch (result.code()) {
        .SUCCESS => {},
        .NOENT, .SRCH => error.Gone,
        else => error.Refused,
    };
}

/// The letter the system has for how a thread is.
pub fn stateOf(file: [:0]const u8) error{ Gone, Refused }!u8 {
    var buffer: [128]u8 = undefined;
    return stateIn(try startOf(file, &buffer)) orelse error.Refused;
}

/// What `file` begins with.
pub fn startOf(file: [:0]const u8, buffer: []u8) error{ Gone, Refused }![]const u8 {
    const opened = system.open(file, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    try passed(opened);
    defer system.close(opened.file());
    const length = system.read(opened.file(), buffer);
    try passed(length);
    return buffer[0..length.count()];
}

/// Whether the call a thread is in, by its file of the system's, is one that starts another. Not
/// where the system does not say.
fn isStarting(file: [:0]const u8) bool {
    var buffer: [128]u8 = undefined;
    return startsAnother(startOf(file, &buffer) catch return false);
}

/// Whether the number `said` begins with, before the call's arguments, is that of a call that
/// starts a process or a thread. It begins with a word where the thread runs.
pub fn startsAnother(said: []const u8) bool {
    const end = std.mem.findScalar(u8, said, ' ') orelse return false;
    const number = std.fmt.parseInt(usize, said[0..end], 10) catch |err| switch (err) {
        error.InvalidCharacter, error.Overflow => return false,
    };
    // Not every processor has them all.
    inline for (.{ "clone", "clone3", "vfork" }) |name| {
        if (@hasField(system.Call, name) and number == @backingInt(@field(system.Call, name))) return true;
    }
    return false;
}

/// The letter after the program's name, which may itself hold spaces and brackets.
pub fn stateIn(stat: []const u8) ?u8 {
    const end = std.mem.findScalarLast(u8, stat, ')') orelse return null;
    return if (end + 2 < stat.len) stat[end + 2] else null;
}

/// The names in a folder that are numbers.
pub const Numbers = struct {
    folder: system.File,
    buffer: [2048]u8 align(8) = undefined,
    entries: system.Entries = .{ .left = &.{} },

    pub fn open(folder: [:0]const u8) error{ Gone, Refused }!Numbers {
        const opened = system.open(folder, .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0);
        try passed(opened);
        return .{ .folder = opened.file() };
    }

    pub fn close(numbers: *Numbers) void {
        system.close(numbers.folder);
    }

    pub fn next(numbers: *Numbers) error{ Gone, Refused }!?u32 {
        while (true) {
            const name = numbers.entries.next() orelse {
                const length = system.readFolder(numbers.folder, &numbers.buffer);
                try passed(length);
                if (length.count() == 0) return null;
                numbers.entries = .{ .left = numbers.buffer[0..length.count()] };
                continue;
            };
            // The rest of what is there: no process and no thread.
            if (name.len == 0 or !std.ascii.isDigit(name[0])) continue;
            return std.fmt.parseInt(u32, name, 10) catch |err| switch (err) {
                error.InvalidCharacter, error.Overflow => error.Refused,
            };
        }
    }
};
