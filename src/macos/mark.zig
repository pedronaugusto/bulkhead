//! Which processes are behind the walls of one start. Its profile lets the name of one system
//! service through that no other profile has, and the system says of any process whether that name
//! would be. So they are found whatever they have done with their parents, groups and sessions.
const std = @import("std");
const system = @import("system.zig");
const Account = @import("../account.zig").Account;
const Allocator = std.mem.Allocator;
const Process = system.Process;
const Span = system.Span;
const now = system.now;

/// The names of a start are made of the name of its folder, which is random.
pub fn ownName(arena: Allocator, base: []const u8) Allocator.Error![:0]const u8 {
    return arena.printSentinel("{s}.inside", .{std.Io.Dir.path.basename(base)}, 0);
}

pub const Mark = struct {
    own: [:0]const u8,
    /// One that no profile lets through. A process in no sandbox is refused nothing.
    other: [:0]const u8,
    ask: *const fn (process: Process, name: [:0]const u8) system.Lookup = &system.mayLookUp,
    ask_all: *const fn (into: []Process) ?[]const Process = &system.processes,
    /// The processes of the user, and those of them found inside.
    all: []Process,
    found: []Process,
    /// The threads of one of them.
    threads: []u64,
    /// Those that were seen to have ended, and still have their number.
    ended: *Numbers,
    /// Those that the last look for the limits found outside.
    outside: *Numbers,
    /// Those that were told to go on since the last pause.
    going: *Numbers,
    /// Those the program itself had stopped as a pause began. They are not told to go on after it.
    kept: *Numbers,
    /// What those that the looks for the limits found inside have taken of the processors.
    account: *Account,
    /// How long there is a wait where all that is left is a process the system
    /// says nothing of, or where it does not say what runs at all.
    patience: Span = .literal("5s"),

    /// The system gives none higher than 99999.
    const number_most = 100_000;
    const Numbers = std.bit_set.Static(number_most);

    pub fn make(arena: Allocator, base: []const u8) error{ OutOfMemory, NoCall }!Mark {
        if (!system.findSandboxCheck()) return error.NoCall;
        const sets = try arena.create([4]Numbers);
        sets.* = @splat(.empty);
        const account = try arena.create(Account);
        account.* = .{ .memory = arena };
        return .{
            .own = try ownName(arena, base),
            .other = try arena.printSentinel("{s}.nowhere", .{std.Io.Dir.path.basename(base)}, 0),
            .all = try arena.alloc(Process, number_most),
            .found = try arena.alloc(Process, number_most),
            .threads = try arena.alloc(u64, 1 << 14),
            .ended = &sets[0],
            .outside = &sets[1],
            .going = &sets[2],
            .kept = &sets[3],
            .account = account,
        };
    }

    const Where = enum {
        inside,
        outside,
        /// The system did not say. It has said it of every process so far, of each as it started too.
        untold,
    };

    /// Whether `process` is one of this start's.
    pub fn holds(mark: Mark, process: Process) bool {
        return mark.where(process) == .inside;
    }

    /// Of one that has ended, or never was, this is `outside`.
    fn where(mark: Mark, process: Process) Where {
        // In this order. A process that goes into a sandbox of its own between the two, as each page
        // of a browser does, is let through by the first and is none of ours. The other way about
        // it would be let through as one in none, then refused as one in its own, and be ended.
        switch (mark.ask(process, mark.other)) {
            .allowed => return .outside,
            .refused => {},
            .untold => return .untold,
        }
        return switch (mark.ask(process, mark.own)) {
            .allowed => .inside,
            .refused => .outside,
            .untold => .untold,
        };
    }

    pub const Look = struct {
        inside: []const Process,
        /// Whether none was lost sight of: one that ended between the list and the question may
        /// have been one of them, and have started the next, and one the system said nothing of
        /// may be one.
        sure: bool,
        /// Whether there was one the system said nothing of, or no list, so there may be any.
        untold: bool = false,
    };

    /// Whether `process` can be one of a start's at all.
    fn isOther(process: Process) bool {
        return process > 1 and process < number_most and process != system.ownProcess();
    }

    /// All that run inside now.
    pub fn look(mark: Mark) Look {
        var count: usize = 0;
        var sure = true;
        var untold = false;
        for (mark.ask_all(mark.all) orelse return .{ .inside = &.{}, .sure = false, .untold = true }) |process| {
            if (!isOther(process)) continue;
            const place = mark.where(process);
            const number: usize = @intCast(process);
            if (state(process) != null) {
                mark.ended.unset(number);
                switch (place) {
                    .inside => {
                        mark.found[count] = process;
                        count += 1;
                    },
                    .outside => {},
                    .untold => {
                        sure = false;
                        untold = true;
                    },
                }
            } else if (!mark.ended.isSet(number)) {
                mark.ended.set(number);
                sure = false;
            }
        }
        return .{ .inside = mark.found[0..count], .sure = sure, .untold = untold };
    }

    /// What came of a look for something that all inside are to be: ended, stopped, or going on.
    pub const Outcome = enum {
        /// There is more to do, or to look for.
        unfinished,
        done,
        /// All known to be inside are, and there is still one the system says nothing of. Nothing is
        /// done to that one, as it may be anybody's. Or the system does not say what runs, or one
        /// that was stopped is still in a call that does not end, or there are others to stop each
        /// time.
        not_shown,
    };

    /// How long there has been nothing to do but to wait for the system to speak of a process, or to
    /// end a call one of them made.
    pub const Wait = struct {
        since: ?Span = null,
        /// When all inside were first told to stop.
        began: ?Span = null,
        /// Whether it is for a pause before which nothing was held, so that what is stopped already
        /// was stopped by the program.
        fresh: bool = false,
        /// Whether the look before found all at rest.
        quiet: bool = false,

        /// What came of `seen`, `idle` where it had nothing to do to any of those inside.
        fn outcome(wait: *Wait, mark: Mark, seen: Look, idle: bool) Outcome {
            if (idle and seen.sure) return .done;
            if (!idle or !seen.untold) {
                wait.since = null;
                return .unfinished;
            }
            const time = now();
            if (wait.since == null) wait.since = time;
            return if (time.saturatingSub(wait.since.?).compare(mark.patience) != .lt) .not_shown else .unfinished;
        }
    };

    /// Ends all inside, and returns once none is left: `done`, or `not_shown`. One that starts
    /// others faster than they are ended holds it for as long as it can.
    pub fn end(mark: Mark) Outcome {
        var looks: usize = 0;
        var wait: Wait = .{};
        while (true) : (looks += 1) {
            const seen = mark.look();
            for (seen.inside) |process| system.send(.KILL, .{ .one = process });
            const outcome = wait.outcome(mark, seen, seen.inside.len == 0);
            if (outcome != .unfinished) return outcome;
            // At once again, to be ahead of one that starts the next. One that does not end
            // though it was told to is held by the system, and is waited for.
            if (looks > 200) system.nap(.literal("10ms"));
        }
    }

    /// Stops all inside. It is `done` once two looks in a row found all of them at rest: a process
    /// that is stopped still ends the call it is in, and where that is to start another, the other
    /// runs. Once the first look has seen the last such call ended, the second finds what it left.
    ///
    /// A call that no signal wakes, as a long write to a disk, is waited for as any other.
    /// `not_shown` also where there were others to stop all the while.
    pub fn stop(mark: Mark, wait: *Wait) Outcome {
        const is_first = wait.began == null;
        if (is_first) wait.began = now();
        var seen = mark.look();
        if (is_first and wait.fresh) {
            mark.kept.* = .empty;
            for (seen.inside) |process| if (state(process) == .stopped) mark.kept.set(@intCast(process));
        }
        var idle = true;
        for (seen.inside) |process| {
            if (state(process) != .stopped) {
                // Stopped by the program before, and let go on by it since.
                mark.kept.unset(@intCast(process));
                system.send(.STOP, .{ .one = process });
                idle = false;
                continue;
            }
            if (!mark.isAtWork(process)) continue;
            seen.sure = false;
            seen.untold = true;
        }
        mark.going.* = .empty;
        const outcome = wait.outcome(mark, seen, idle);
        const was_quiet = wait.quiet;
        wait.quiet = outcome == .done;
        if (outcome == .not_shown or (outcome == .done and was_quiet)) return outcome;
        return if (now().saturatingSub(wait.began.?).compare(mark.patience) != .lt) .not_shown else .unfinished;
    }

    /// Whether a thread of `process`, which was told to stop, still does something in the system. One
    /// that has stopped is told of as waiting, and so is one in a call that waits, as a sleep or the
    /// read of an empty pipe. That one stays in the system until what it waits for comes. The call
    /// then ends, and what it was to write is written, but nothing of the program runs after it.
    fn isAtWork(mark: Mark, process: Process) bool {
        // One that has ended has none, and the next look finds it gone.
        const threads = system.threads(process, mark.threads) orelse return true;
        for (threads) |thread| switch (system.runOf(process, thread) orelse return true) {
            // One that has ended since is not at work, and its process is asked of again.
            .running, .uninterruptible => return true,
            else => {},
        };
        return false;
    }

    /// Has all inside go on, each once: what one of them stops after that is its own, and so is what
    /// was stopped before the pause. It is `done` once a look was sure, as a stopped process starts
    /// no other.
    pub fn goOn(mark: Mark, wait: *Wait) Outcome {
        const seen = mark.look();
        for (seen.inside) |process| {
            const number: usize = @intCast(process);
            if (mark.going.isSet(number) or mark.kept.isSet(number)) continue;
            mark.going.set(number);
            system.send(.CONT, .{ .one = process });
        }
        return wait.outcome(mark, seen, true);
    }

    pub const Taken = struct {
        memory: u64 = 0,
        /// From the first look on, with that of those that have ended since.
        processor: system.Work = .fromRaw(0),
        processes: usize = 0,
    };

    /// What all inside have taken by now, null where the system did not say what runs, or there is no
    /// memory to keep it in. Asked many times a second, so it costs nothing for a process it found
    /// outside before: none comes inside but by being started there. `look` takes nothing from before, as what it finds is ended.
    pub fn taken(mark: Mark) ?Taken {
        const listed = mark.ask_all(mark.all) orelse return null;
        var sum: Taken = .{};
        var outside: Numbers = .empty;
        defer mark.outside.* = outside;
        mark.account.open();
        for (listed) |process| {
            if (!isOther(process)) continue;
            const number: usize = @intCast(process);
            if (mark.outside.isSet(number)) {
                outside.set(number);
                continue;
            }
            const usage = system.usageOf(process);
            const runs = state(process) != null;
            // Nobody leaves, so one that was inside is asked nothing more. Also once it has ended:
            // what it took is told of until it is waited for, and its name then says nothing.
            const is_known = if (usage) |its| mark.account.isSame(process, its.began) else mark.account.has(process);
            if (!is_known) {
                const place = mark.where(process);
                // Kept only of one that runs and that the system spoke of.
                if (place == .outside and runs) outside.set(number);
                if (place != .inside or !runs) continue;
            }
            const its = usage orelse {
                mark.account.keep(process);
                continue;
            };
            mark.account.add(.{ .process = process, .parent = system.parentOf(process), .began = its.began, .own = its.work, .children = its.children }) catch return null;
            if (!runs) continue;
            sum.processes += 1;
            sum.memory += its.memory;
        }
        sum.processor = mark.account.close() catch return null;
        return sum;
    }
};

/// How `process` is, null where it has ended.
pub fn state(process: Process) ?system.State {
    const is = system.stateOf(process) orelse return null;
    return if (is == .ended) null else is;
}
