//! What all inside take, where no control group holds the limits: looked at many times a second by
//! the first process inside, which can tell every other there from those outside. It waits for
//! those that were let go of, so what they took is told of with its own children's.
const std = @import("std");
const Allocator = std.mem.Allocator;
const account_file = @import("../account.zig");
const quiet = @import("quiet.zig");
const system = @import("system.zig");
const wire = @import("../wire.zig");
const Account = account_file.Account;
const Span = system.Span;
const Work = account_file.Work;
const path = quiet.path;

/// What the system says of a process or its memory, or that it does not.
const Error = error{ Gone, Refused };

pub const Looks = struct {
    limits: wire.Order.Limits,
    account: Account,
    buffer: [64 << 10]u8 = undefined,
    /// When the next look is due.
    due: ?Span = null,
    /// Since when the system has not said what is taken.
    unsaid: ?Span = null,

    const step: Span = .literal("25ms");
    /// A limit that nobody can see to for so long is not one to run on under.
    const patience: Span = .literal("5s");

    pub fn of(arena: Allocator, limits: wire.Order.Limits) Looks {
        return .{ .limits = limits, .account = .{ .memory = arena } };
    }

    /// How long until the next look.
    pub fn left(looks: *const Looks) Span {
        const until = (looks.due orelse return .fromRaw(0)).saturatingSub(system.now());
        return if (until.isPositive()) until else .fromRaw(0);
    }

    /// The limit that is passed, if one is, where a look is due. `NotSaid` where the system has not
    /// said for long what is taken.
    pub fn passed(looks: *Looks) error{NotSaid}!?wire.Word.Limit {
        if (looks.left().isPositive()) return null;
        defer looks.due = system.now().saturatingAdd(step);
        const over = looks.look() catch {
            const time = system.now();
            const since = looks.unsaid orelse time;
            looks.unsaid = since;
            return if (time.saturatingSub(since).compare(patience) != .lt) error.NotSaid else null;
        };
        looks.unsaid = null;
        return over;
    }

    /// Looks once, and gives the limit that is passed.
    pub fn look(looks: *Looks) (Error || Allocator.Error)!?wire.Word.Limit {
        var processes: u64 = 0;
        var memory: u64 = 0;
        looks.account.open();
        var numbers = try quiet.Numbers.open("/proc");
        defer numbers.close();
        while (try numbers.next()) |number| {
            const process = std.math.cast(system.Process, number) orelse return error.Refused;
            // This one's own is not the program's. Its children's is, of those it has waited for.
            const is_own = process == system.ownProcess();
            if (!is_own and !quiet.isInside(number)) continue;
            const stat = ofProcess(looks.file(number, "stat") catch |err| if (err == error.Gone) continue else return err) orelse return error.Refused;
            try looks.account.add(.{
                .process = process,
                .parent = stat.parent,
                .began = stat.began,
                .own = if (is_own) .fromRaw(0) else stat.own,
                .children = stat.children,
            });
            if (is_own or stat.has_ended) continue;
            processes += stat.threads;
            if (looks.limits.memory != null) memory +|= looks.held(number) catch |err| if (err == error.Gone) continue else return err;
        }
        const taken = try looks.account.close();
        if (looks.limits.memory) |most| if (memory > most and try looks.shared() > most) return .memory;
        if (looks.limits.processor_microseconds) |most| if (taken.convertClamped(.microsecond, u64, .down).raw() >= most) return .processor_time;
        if (looks.limits.processes) |most| if (processes > most) return .processes;
        return null;
    }

    /// The memory all inside have, what several share counted once. It takes the system long to say,
    /// so it is asked only where as much was counted for each of them.
    fn shared(looks: *Looks) Error!u64 {
        var memory: u64 = 0;
        var numbers = try quiet.Numbers.open("/proc");
        defer numbers.close();
        while (try numbers.next()) |number| {
            if (!quiet.isInside(number)) continue;
            const said = looks.file(number, "smaps_rollup") catch |err| switch (err) {
                error.Gone => continue,
                // One that lets nobody look into it is counted as if it shared nothing.
                error.Refused => {
                    memory +|= looks.held(number) catch |held_err| if (held_err == error.Gone) continue else return held_err;
                    continue;
                },
            };
            memory +|= sumOf(said, &.{ "Pss_Anon:", "Pss_Shmem:", "SwapPss:" });
        }
        return memory;
    }

    /// The memory a process has, what it shares with others counted whole.
    fn held(looks: *Looks, process: u32) Error!u64 {
        return sumOf(try looks.file(process, "status"), &.{ "RssAnon:", "RssShmem:", "VmSwap:" });
    }

    fn file(looks: *Looks, process: u32, comptime name: []const u8) Error![]const u8 {
        var name_buffer: [64]u8 = undefined;
        return quiet.startOf(path(&name_buffer, "/proc/{d}/" ++ name, .{process}), &looks.buffer);
    }
};

pub const Stat = struct {
    parent: system.Process,
    /// In the system's steps since it started.
    began: u64,
    own: Work,
    children: Work,
    threads: u64,
    /// It is told of until it is waited for.
    has_ended: bool,
};

/// What `/proc/<process>/stat` says. The program's name in it may itself hold spaces and brackets.
pub fn ofProcess(said: []const u8) ?Stat {
    const end = std.mem.findScalarLast(u8, said, ')') orelse return null;
    var fields: [20][]const u8 = undefined;
    var each = std.mem.tokenizeScalar(u8, said[end + 1 ..], ' ');
    for (&fields) |*field| field.* = each.next() orelse return null;
    return .{
        .has_ended = fields[0].len == 1 and (fields[0][0] == 'Z' or fields[0][0] == 'X'),
        .parent = numberIn(system.Process, fields[1]) orelse return null,
        .own = workIn(fields[11], fields[12]) orelse return null,
        .children = workIn(fields[13], fields[14]) orelse return null,
        .threads = numberIn(u64, fields[17]) orelse return null,
        .began = numberIn(u64, fields[19]) orelse return null,
    };
}

fn numberIn(comptime T: type, text: []const u8) ?T {
    return std.fmt.parseInt(T, text, 10) catch |err| switch (err) {
        error.InvalidCharacter, error.Overflow => null,
    };
}

/// A step of the system's clock for what a process took: a hundredth of a second on every processor
/// this package knows.
const clock_step: Work = .literal("10ms");

/// The time in the program and in the system together.
fn workIn(user: []const u8, kernel: []const u8) ?Work {
    const steps = (numberIn(u64, user) orelse return null) +| (numberIn(u64, kernel) orelse return null);
    return .fromRaw(steps *| clock_step.raw());
}

/// The sum of the lines of `said` that begin with one of `names`, in bytes. The system says each in
/// units of 1024.
pub fn sumOf(said: []const u8, names: []const []const u8) u64 {
    var sum: u64 = 0;
    var lines = std.mem.tokenizeScalar(u8, said, '\n');
    while (lines.next()) |line| for (names) |name| {
        var words = std.mem.tokenizeAny(u8, std.mem.cutPrefix(u8, line, name) orelse continue, " \t");
        sum +|= (numberIn(u64, words.next() orelse continue) orelse continue) *| 1024;
    };
    return sum;
}
