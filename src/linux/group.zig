//! The control group that holds the limits. The helper is started in one of its own, given over to
//! it by the user's systemd, and makes two below it: one for itself, as a group with processes of
//! its own gives no controllers down, and one with the limits, for all that is inside.
const std = @import("std");
const Allocator = std.mem.Allocator;
const step = @import("steps.zig");
const system = @import("system.zig");
const wire = @import("../wire.zig");

pub const Group = struct {
    /// The one with the limits.
    path: []const u8,
    /// Its file of what it has taken of the processors.
    account: [:0]const u8,

    /// The two of ours that are inside with the program.
    const own_processes = 2;

    /// The group with `limits`, and this process in the one beside it. `refused` is told the step
    /// the system would not do.
    pub fn make(arena: Allocator, limits: wire.Order.Limits, refused: step.Refused) Group {
        var buffer: [4096]u8 = undefined;
        const held = readFile("/proc/self/cgroup", &buffer) orelse refused("control group: this process's own", 0);
        // The one line of the second version of them.
        const at = std.mem.find(u8, held, "0::/") orelse refused("control group: the second version of them", 0);
        const line = held[at + "0::".len ..];
        const own = line[0 .. std.mem.findScalar(u8, line, '\n') orelse line.len];
        const top = text(arena, refused, "/sys/fs/cgroup{s}", .{own});
        const path = text(arena, refused, "{s}/inside", .{top});

        const beside = text(arena, refused, "{s}/helper", .{top});
        pass(refused, "control group: one for the helper", system.makeFolder(beside));
        pass(refused, "control group: one for the program", system.makeFolder(path));
        pass(refused, "control group: the helper's move", step.put(text(arena, refused, "{s}/cgroup.procs", .{beside}), "0"));
        // Only those that are needed: a system may give the user some and not others. What is taken
        // of the processors is counted without any.
        const control = text(arena, refused, "{s}/cgroup.subtree_control", .{top});
        if (limits.memory != null) pass(refused, "control group: the one of memory", step.put(control, "+memory"));
        if (limits.processes != null) pass(refused, "control group: the one of processes", step.put(control, "+pids"));
        if (limits.processor != null) pass(refused, "control group: the one of the processors", step.put(control, "+cpu"));
        const group: Group = .{ .path = path, .account = text(arena, refused, "{s}/cpu.stat", .{path}) };
        if (limits.processor_microseconds != null and group.spent() == null) refused("control group: cpu.stat", 0);
        if (limits.memory) |most| {
            group.set(arena, refused, "memory.max", text(arena, refused, "{d}", .{most}));
            // What went to disk would be memory taken all the same. A kernel that does not count it
            // has no file, and then the machine must have nowhere to put it.
            const swap = step.put(text(arena, refused, "{s}/memory.swap.max", .{path}), "0").code();
            var said: [1024]u8 = undefined;
            const nowhere = swap == .NOENT and !hasSwap(readFile("/proc/swaps", &said) orelse "");
            if (swap != .SUCCESS and !nowhere) refused("control group: memory.swap.max", @backingInt(swap));
            // All or none: a program with one of its processes gone is in no state it knows.
            group.set(arena, refused, "memory.oom.group", "1");
        }
        if (limits.processes) |most| group.set(arena, refused, "pids.max", text(arena, refused, "{d}", .{@as(u64, most) + own_processes}));
        if (limits.processor) |hundredths| {
            const period = 100_000;
            group.set(arena, refused, "cpu.max", text(arena, refused, "{d} {d}", .{ @as(u64, hundredths) * (period / 100), period }));
        }
        return group;
    }

    fn set(group: Group, arena: Allocator, refused: step.Refused, comptime file: []const u8, value: []const u8) void {
        pass(refused, "control group: " ++ file, step.put(text(arena, refused, "{s}/" ++ file, .{group.path}), value));
    }

    /// Puts this process, and all it starts from now on, under the limits.
    pub fn join(group: Group, steps: step.Steps, arena: Allocator) void {
        steps.pass("control group: the way in", step.put(step.print(steps, arena, "{s}/cgroup.procs", .{group.path}), "0"));
    }

    /// The microseconds of processor time all inside have taken, those that ended among them. Null
    /// where the system does not say.
    pub fn spent(group: Group) ?u64 {
        var buffer: [1024]u8 = undefined;
        var lines = std.mem.tokenizeScalar(u8, readFile(group.account, &buffer) orelse return null, '\n');
        while (lines.next()) |line| if (std.mem.cutPrefix(u8, line, "usage_usec ")) |count| return std.fmt.parseInt(u64, count, 10) catch null;
        return null;
    }

    /// Whether the system ended what was inside for its memory.
    pub fn ranOut(group: Group, arena: Allocator) bool {
        var buffer: [1024]u8 = undefined;
        const path = arena.printSentinel("{s}/memory.events", .{group.path}, 0) catch return false;
        const events = readFile(path, &buffer) orelse return false;
        var lines = std.mem.tokenizeScalar(u8, events, '\n');
        while (lines.next()) |line| if (std.mem.startsWith(u8, line, "oom_kill ")) return !std.mem.eql(u8, line, "oom_kill 0");
        return false;
    }
};

/// Whether the machine has somewhere to put memory, by what its file `/proc/swaps` says: a line
/// that names what the others hold, and one for each place. A kernel that puts none has no file.
pub fn hasSwap(said: []const u8) bool {
    var lines = std.mem.tokenizeScalar(u8, said, '\n');
    return lines.next() != null and lines.next() != null;
}

fn pass(refused: step.Refused, name: []const u8, result: system.Result) void {
    if (!result.passed()) refused(name, @backingInt(result.code()));
}

fn text(arena: Allocator, refused: step.Refused, comptime format: []const u8, args: anytype) [:0]const u8 {
    return arena.printSentinel(format, args, 0) catch refused("memory for the set-up", @backingInt(system.Error.NOMEM));
}

/// What a file of the system's says, null where it cannot be read.
fn readFile(path: [:0]const u8, buffer: []u8) ?[]const u8 {
    const opened = system.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (!opened.passed()) return null;
    defer system.close(opened.file());
    const length = system.read(opened.file(), buffer);
    return if (length.passed()) buffer[0..length.count()] else null;
}
