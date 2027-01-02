//! The helper on macOS, three processes. The outer one stays with the caller and ends as the
//! program ended. The keeper, outside the walls too, starts the program behind them, holds its
//! limits and ends all that is left of it. The third is inside, proves the walls, and becomes the
//! program. No wall of this system's ends what is inside with its helper, so the outer one and the
//! keeper watch each other: whichever is ended, the one that is left ends all.
const std = @import("std");
const units = @import("aegis").units;
const Allocator = std.mem.Allocator;
const channel_file = @import("channel.zig");
const inside = @import("inside.zig");
const mark_file = @import("mark.zig");
const profile = @import("profile.zig");
const system = @import("system.zig");
const wire = @import("../wire.zig");
const readWhole = channel_file.readWhole;
const refused_status = channel_file.refused_status;
const writeWhole = channel_file.writeWhole;
const Mark = mark_file.Mark;
const Queue = system.Queue;
const Span = system.Span;
const now = system.now;

const no_memory = "memory for the set-up";

/// Carries `order` out, and ends this process, which has one thread, as the program ends. Once the
/// caller has closed `channel`, or has ended, all inside is ended.
pub fn run(arena: Allocator, order: wire.Order, channel: system.File, tell: wire.Tell) noreturn {
    if (system.hasVariable(inside.variable)) inside.start(arena, order, channel, tell);
    teller = tell;
    closeOnStart(channel);
    // A signal is heard on the queue. That it does nothing else has to be said, or it ends this.
    system.ignoreSignals();
    const mark = Mark.make(arena, order.base) catch |err| switch (err) {
        error.OutOfMemory => outOfMemory(),
        error.NoCall => refuse("sandbox_check, by which the processes inside are found", 0),
    };
    const ended = pipe();
    const armed = pipe();
    const outer = system.ownProcess();
    const keeper = system.fork() orelse refuse("a process", system.lastError());
    if (keeper == 0) {
        system.close(ended[0]);
        system.close(armed[1]);
        keep(arena, order, channel, mark, outer, .{ .ended = ended[1], .armed = armed[0] });
    }
    // The keeper alone speaks from here on, for as long as it is there.
    system.close(ended[1]);
    system.close(armed[0]);
    const queue = queueOfSignals();
    // Watched before it starts anything: it waits for this byte. One that has ended by now cannot
    // be watched, and has started nothing.
    if (queue.add(.{ .end = keeper })) _ = system.write(armed[1], "a");
    while (queue.next(null)) |event| switch (event) {
        .end, .some => break,
        .signal => |signal| if (signal != .CHLD) system.send(signal, .{ .one = keeper }),
    };
    var status: c_int = 0;
    if (readWhole(ended[0], std.mem.asBytes(&status))) endAs(status);
    // It refused a step, and has ended all, or it was ended from outside.
    if (system.waitFor(keeper)) |how| if (how & 0x7f == 0) system.exit((how >> 8) & 0xff);
    if (mark.end() == .not_shown) teller(.not_shown);
    endAs(killed);
}

var teller: wire.Tell = undefined;
/// The process inside, as far as there is one that was not waited for.
var program: ?system.Process = null;
/// Whether its streams are a terminal of its own.
var on_terminal = false;
/// By which all inside is ended where a step is refused.
var marked: ?Mark = null;

/// What a wait says of one that was ended.
const killed: c_int = @backingInt(system.Signal.KILL);

fn outOfMemory() noreturn {
    refuse(no_memory, @backingInt(system.Error.NOMEM));
}

/// Says that the system refused a step before the program was started, and ends with nothing left.
fn refuse(name: []const u8, code: u32) noreturn {
    say(name, code, endAll().shown);
}

fn say(name: []const u8, code: u32, shown: bool) noreturn {
    teller(.{ .refused = .{ .step = name, .code = code } });
    if (!shown) teller(.not_shown);
    system.exit(refused_status);
}

/// Ends all inside, and gives how the program ended, and whether nothing else is left was shown.
fn endAll() struct { status: c_int, shown: bool } {
    var status = killed;
    if (program) |process| {
        system.send(.KILL, .{ .one = process });
        status = waitForKilled(process) orelse status;
        program = null;
    }
    return .{ .status = status, .shown = if (marked) |mark| mark.end() == .done else true };
}

/// How `process`, which was told to end, did. The system holds one that leads a terminal's session
/// in its end until all that was written there is read. Whoever reads it has a second for that, and
/// then it is thrown away: nobody may be reading, and a limit holds all the same. Again and again,
/// as others inside may be writing still.
fn waitForKilled(process: system.Process) ?c_int {
    if (!on_terminal) return system.waitFor(process);
    const until = now().saturatingAdd(.literal("1s"));
    while (true) {
        if (system.ended(process)) |status| return status;
        if (now().compare(until) != .lt) system.throwAwayOutput();
        system.nap(.literal("2ms"));
    }
}

/// A look is not sure where a process ended meanwhile, as many do on a busy machine.
const looks_most = 1000;

const Out = struct {
    /// Where the outer one hears how the program ended.
    ended: system.File,
    /// A byte comes from here once the outer one watches this one.
    armed: system.File,
};

/// The keeper: from the walls to the end of all.
fn keep(arena: Allocator, order: wire.Order, channel: system.File, mark: Mark, outer: system.Process, out: Out) noreturn {
    const began = now();
    // What is sent to the caller's group is not for this one.
    system.newSession();
    const queue = queueOfSignals();
    var byte: [1]u8 = undefined;
    if (!queue.add(.{ .end = outer }) or !readWhole(out.armed, &byte)) system.exit(refused_status);

    const outside = arena.printSentinel("{s}/outside", .{order.base}, 0) catch outOfMemory();
    // Refused here too, being refused it inside would prove nothing.
    system.close(system.open(outside, .{ .ACCMODE = .RDONLY }) orelse refuse("a file outside, to prove the walls by", system.lastError()));
    switch (order.network) {
        .door => refuse("a door through the network's wall", @backingInt(system.Error.NOSYS)),
        .closed, .open => {},
    }

    marked = mark;
    on_terminal = order.terminal;
    const started = begin(arena, order, mark);
    program = started.process;
    switch (hear(arena, started.channel) orelse gone: {
        // It is waited for here, so it is not to be ended once more.
        const status = system.waitFor(started.process) orelse 0;
        program = null;
        break :gone wire.Word{ .refused = .{ .step = "sandbox-exec, which makes the walls", .code = @intCast(if (status & 0x7f == 0) (status >> 8) & 0xff else status & 0x7f) } };
    }) {
        .standing => {},
        .refused => |refusal| refuse(refusal.step, refusal.code),
        .over, .not_shown, .paused, .unpaused, .pause_not_shown, .unpause_not_shown => refuse("the first word from inside", 0),
    }
    // One process is inside, it is found, and none is taken for one of its kind. The system speaks
    // of every other, or the end would wait for one it never speaks of.
    const seen = for (0..looks_most) |_| {
        const seen = mark.look();
        if (seen.sure) break seen;
    } else refuse("proof: the system does not say of each process whether it is inside", 0);
    if (seen.inside.len != 1 or seen.inside[0] != started.process or mark.holds(system.ownProcess()))
        refuse("proof: the processes inside are not told from others", @intCast(seen.inside.len));
    if (order.trial) {
        if (!endAll().shown) say("proof: that all inside has ended", 0, false);
        teller(.standing);
        system.exit(0);
    }

    var bounds: Bounds = .of(order, mark, began);
    // It goes on, and closes its end as it becomes the program.
    _ = system.write(started.channel, "g");
    if (hear(arena, started.channel)) |word| switch (word) {
        .refused => |refusal| refuse(refusal.step, refusal.code),
        else => refuse("the program's start", 0),
    };
    if (!queue.add(.{ .some = channel })) refuse("word of what is asked", system.lastError());
    teller(.standing);
    // It may have ended before there was anyone to hear of it.
    if (hasEnded(started.process)) |status| finish(out.ended, status, null);

    while (true) {
        const event = queue.next(bounds.look()) orelse {
            // A limit nobody can see to any more is not one to run on under.
            if (bounds.passed(mark) catch finish(out.ended, null, null)) |limit| finish(out.ended, null, limit);
            bounds.settle(mark);
            continue;
        };
        switch (event) {
            // The outer one was ended, and the caller will hear nothing more of this start.
            .end => finish(out.ended, null, null),
            .some => {
                if (!readWhole(channel, &byte)) finish(out.ended, null, null);
                switch (std.enums.fromInt(wire.Ask, byte[0]) orelse continue) {
                    .pause => bounds.pause(),
                    .unpause => bounds.unpause(mark),
                    .end => finish(out.ended, null, null),
                }
            },
            // It leads a group of its own.
            .signal => |signal| if (signal != .CHLD) system.send(signal, .{ .group = started.process }) else if (hasEnded(started.process)) |status| finish(out.ended, status, null),
        }
    }
}

/// Ends all that is left, says for which limit if it was one, and how the program ended.
fn finish(to: system.File, status: ?c_int, over: ?wire.Word.Limit) noreturn {
    const own = endAll();
    if (over) |limit| teller(.{ .over = limit });
    if (!own.shown) teller(.not_shown);
    const how = status orelse own.status;
    _ = system.write(to, std.mem.asBytes(&how));
    system.exit(0);
}

/// Starts this helper once more, behind the walls, and gives it the order.
fn begin(arena: Allocator, order: wire.Order, mark: Mark) struct { process: system.Process, channel: system.File } {
    var path: [system.path_most]u8 = undefined;
    var real: [system.path_most]u8 = undefined;
    const called = system.ownPath(&path) orelse refuse("the helper's own path", 0);
    const self = system.follow(called, &real) orelse refuse("the helper's own path", system.lastError());
    var terminal: [system.path_most]u8 = undefined;
    const given: profile.Given = .{ .helper = self, .own = mark.own, .terminal = if (order.terminal) system.inputPath(&terminal) orelse refuse("the terminal's name", system.lastError()) else null };
    const argv = profile.command(arena, order, given) catch outOfMemory();
    const message = wire.encode(arena, order) catch outOfMemory();

    const ends = system.channel() orelse refuse("a channel inside", system.lastError());
    closeOnStart(ends[0]);
    const environ = [_:null]?[*:0]const u8{
        arena.printSentinel("{s}={d}", .{ wire.channel_variable, ends[1] }, 0) catch outOfMemory(),
        inside.variable ++ "=1",
    };
    const process = system.fork() orelse refuse("a process", system.lastError());
    if (process == 0) {
        // No terminal of the caller's is this one's, and it leads a group of its own.
        system.newSession();
        system.become(profile.program, argv, &environ);
        system.exit(127);
    }
    system.close(ends[1]);
    var size: [4]u8 = undefined;
    std.mem.writeInt(u32, &size, @intCast(message.len), .little);
    // Where it has ended meanwhile, that is heard next.
    for ([_][]const u8{ &size, message }) |part| if (!writeWhole(ends[0], part)) break;
    return .{ .process = process, .channel = ends[0] };
}

/// The next word from inside, null where it closed its end.
fn hear(arena: Allocator, from: system.File) ?wire.Word {
    var size: [4]u8 = undefined;
    if (!readWhole(from, &size)) return null;
    const count = std.mem.readInt(u32, &size, .little);
    if (count > 512) return null;
    const bytes = arena.alloc(u8, count) catch return null;
    if (!readWhole(from, bytes)) return null;
    return wire.decode(wire.Word, arena, bytes) catch null;
}

/// The limits, none of which a wall of the system's holds but that of one process, and the pause.
const Bounds = struct {
    until: ?Span,
    limits: wire.Order.Limits,
    /// Whether what is inside has to be counted.
    counted: bool,
    /// What was taken before the program started.
    before: system.Work = .fromRaw(0),
    /// Since when the system has not said what runs.
    uncounted: ?Span = null,
    /// How many wait to hear that nothing runs any more, and how many that all goes on.
    pausing: usize = 0,
    resuming: usize = 0,
    /// Whether there may be one inside that was stopped for a pause and was not told to go on.
    held: bool = false,
    wait: Mark.Wait = .{},
    /// Since when nothing runs. The time stands still with it.
    paused: ?Span = null,

    fn of(order: wire.Order, mark: Mark, began: Span) Bounds {
        const limits: wire.Order.Limits = order.limits orelse .{};
        const several = limits.processes != null and limits.processes.? > 1;
        var bounds: Bounds = .{
            .until = if (order.milliseconds) |milliseconds| began.saturatingAdd(units.Duration(.millisecond, u64).fromRaw(milliseconds).convertClamped(.nanosecond, i64, .exact)) else null,
            .limits = limits,
            .counted = limits.memory != null or limits.processor_microseconds != null or several,
        };
        if (bounds.counted) {
            bounds.before = if (mark.taken()) |taken| taken.processor else .fromRaw(0);
        }
        return bounds;
    }

    /// How long until the next look, null where there is nothing to look at.
    fn look(bounds: Bounds) ?Span {
        if (bounds.pausing != 0 or bounds.resuming != 0) return .literal("1ms");
        if (bounds.paused != null) return null;
        const step: Span = .literal("25ms");
        const left = (bounds.until orelse return if (bounds.counted) step else null).saturatingSub(now());
        return if (bounds.counted and left.compare(step) == .gt) step else left;
    }

    /// The limit that is passed, if one is. `NotCounted` where the system has not said what runs
    /// for as long as `mark.patience`: once alone may be for want of memory, and is no reason to
    /// end a program.
    fn passed(bounds: *Bounds, mark: Mark) error{NotCounted}!?wire.Word.Limit {
        if (bounds.paused != null) {
            bounds.uncounted = null;
            return null;
        }
        if (bounds.until) |end| if (now().compare(end) != .lt) return .time;
        if (!bounds.counted) return null;
        const taken = mark.taken() orelse {
            const time = now();
            if (bounds.uncounted == null) bounds.uncounted = time;
            return if (time.saturatingSub(bounds.uncounted.?).compare(mark.patience) != .lt) error.NotCounted else null;
        };
        bounds.uncounted = null;
        if (bounds.limits.memory) |most| if (taken.memory > most) return .memory;
        if (bounds.limits.processor_microseconds) |most| if (taken.processor.saturatingSub(bounds.before).convertClamped(.microsecond, u64, .down).raw() >= most) return .processor_time;
        if (bounds.limits.processes) |most| if (taken.processes > most) return .processes;
        return null;
    }

    fn pause(bounds: *Bounds) void {
        if (bounds.paused != null) return teller(.paused);
        // One that nobody waits for any more.
        bounds.answer(&bounds.resuming, .unpaused);
        if (bounds.pausing == 0) bounds.wait = .{ .fresh = !bounds.held };
        bounds.pausing += 1;
        bounds.held = true;
    }

    fn unpause(bounds: *Bounds, mark: Mark) void {
        // What the program itself has stopped stays so where nothing was paused.
        if (!bounds.held) return teller(.unpaused);
        // One that nobody waits for any more.
        bounds.answer(&bounds.pausing, .paused);
        if (bounds.paused) |since| if (bounds.until) |*until| {
            until.* = until.saturatingAdd(now().saturatingSub(since));
        };
        bounds.paused = null;
        if (bounds.resuming == 0) bounds.wait = .{};
        bounds.resuming += 1;
        bounds.settle(mark);
    }

    /// Stops what still runs of a program that is to pause, or has go on what is still stopped of
    /// one that is to go on, and answers once that is done, or cannot be shown to be. The time
    /// stands still only for a pause that is whole.
    fn settle(bounds: *Bounds, mark: Mark) void {
        if (bounds.pausing != 0) switch (mark.stop(&bounds.wait)) {
            .unfinished => {},
            .done => {
                bounds.paused = now();
                bounds.answer(&bounds.pausing, .paused);
            },
            .not_shown => bounds.answer(&bounds.pausing, .pause_not_shown),
        } else if (bounds.resuming != 0) switch (mark.goOn(&bounds.wait)) {
            .unfinished => {},
            .done => {
                bounds.held = false;
                bounds.answer(&bounds.resuming, .unpaused);
            },
            .not_shown => bounds.answer(&bounds.resuming, .unpause_not_shown),
        };
    }

    fn answer(_: *Bounds, waiting: *usize, word: wire.Word) void {
        while (waiting.* != 0) : (waiting.* -= 1) teller(word);
    }
};

/// A queue on which every signal to this process is told of.
fn queueOfSignals() Queue {
    const queue = Queue.open() orelse refuse("a queue of the system's", system.lastError());
    for (1..system.signal_most + 1) |number| switch (@as(system.Signal, @fromBackingInt(@intCast(number)))) {
        .KILL, .STOP => {},
        else => |signal| if (!queue.add(.{ .signal = signal })) refuse("word of signals", system.lastError()),
    };
    return queue;
}

/// How `process` ended, null where it runs.
fn hasEnded(process: system.Process) ?c_int {
    const status = system.ended(process) orelse return null;
    program = null;
    return status;
}

/// Ends this process as a wait for the program said it ended.
fn endAs(status: c_int) noreturn {
    const number = status & 0x7f;
    if (number == 0) system.exit((status >> 8) & 0xff);
    // Its own dump, if it made one, is enough.
    system.endBy(@fromBackingInt(@intCast(number)));
    // Not reached for any signal that ends a process.
    system.exit(128 + number);
}

fn pipe() [2]system.File {
    const ends = system.pipe() orelse refuse("a pipe", system.lastError());
    for (ends) |end| closeOnStart(end);
    return ends;
}

fn closeOnStart(file: system.File) void {
    if (!system.closeOnStart(file)) refuse("a file closed to the program", system.lastError());
}

/// For the test below: the system's answers where all are outside but one, of which it says nothing
/// the first times it is asked.
const Late = struct {
    var late: system.Process = 0;
    /// One inside that it speaks of from the first.
    var known: system.Process = 0;
    var silent: usize = 0;
    var words: system.File = 0;

    fn ask(process: system.Process, name: [:0]const u8) system.Lookup {
        if (process != late and process != known) return .allowed;
        if (process == late and silent != 0) {
            silent -= 1;
            return .untold;
        }
        return if (std.mem.endsWith(u8, name, ".inside")) .allowed else .refused;
    }

    fn tell(word: wire.Word) void {
        _ = system.write(words, &.{@backingInt(std.meta.activeTag(word))});
    }
};

test "an end or a refusal ends one the system speaks of late, and says of one it never speaks of that the end is not shown" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for ([_]enum { refuses, finishes }{ .refuses, .finishes }) |way| for ([_]bool{ true, false }) |told| {
        errdefer std.debug.print("{t}, told of late: {}\n", .{ way, told });
        var late = try std.process.spawn(std.testing.io, .{ .argv = &.{ "/bin/sleep", "60" }, .stdin = .ignore });
        defer late.kill(std.testing.io);
        var mark: Mark = try .make(arena.allocator(), "/tmp/bulkhead-of-no-start");
        mark.ask = &Late.ask;
        mark.patience = if (told) .literal("30s") else .literal("100ms");
        Late.late = late.id.?;
        Late.known = 0;
        Late.silent = if (told) 20 else std.math.maxInt(usize);
        const ends = system.pipe().?;
        const how = system.pipe().?;
        defer for ([_]system.File{ ends[0], how[0] }) |file| system.close(file);
        // Both end the process they are called in.
        const process = system.fork().?;
        if (process == 0) {
            Late.words = ends[1];
            teller = &Late.tell;
            marked = mark;
            switch (way) {
                .refuses => refuse("a step", 1),
                .finishes => finish(how[1], null, .time),
            }
        }
        for ([_]system.File{ ends[1], how[1] }) |file| system.close(file);
        var said: [8]u8 = undefined;
        var count: usize = 0;
        while (count < said.len and readWhole(ends[0], said[count..][0..1])) count += 1;
        const first: std.meta.Tag(wire.Word) = if (way == .refuses) .refused else .over;
        const both = [_]u8{ @backingInt(first), @backingInt(std.meta.Tag(wire.Word).not_shown) };
        try std.testing.expectEqualSlices(u8, both[0..if (told) 1 else 2], said[0..count]);
        const status = system.waitFor(process).?;
        try std.testing.expectEqual(@as(c_int, if (way == .refuses) refused_status else 0), (status >> 8) & 0xff);
        // Told of, it was ended. One never spoken of runs on.
        try std.testing.expectEqual(told, system.ended(Late.late) != null);
        if (told) late.id = null;
    };
}

test "a pause and its end reach one the system speaks of late, and say of one it never speaks of that they are not shown" {
    const expectEqual = std.testing.expectEqual;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const words = system.pipe().?;
    defer for (words) |file| system.close(file);
    Late.words = words[1];
    teller = &Late.tell;
    for ([_]bool{ true, false }) |told| {
        errdefer std.debug.print("told of late: {}\n", .{told});
        var sleeps: [2]std.process.Child = undefined;
        for (&sleeps) |*sleep| sleep.* = try std.process.spawn(std.testing.io, .{ .argv = &.{ "/bin/sleep", "60" }, .stdin = .ignore });
        defer for (&sleeps) |*sleep| sleep.kill(std.testing.io);
        Late.known = sleeps[0].id.?;
        Late.late = sleeps[1].id.?;
        var mark: Mark = try .make(arena.allocator(), "/tmp/bulkhead-of-no-start");
        mark.ask = &Late.ask;
        mark.patience = if (told) .literal("30s") else .literal("100ms");
        var bounds: Bounds = .{ .until = null, .limits = .{}, .counted = false };

        const paused: std.meta.Tag(wire.Word) = if (told) .paused else .pause_not_shown;
        const unpaused: std.meta.Tag(wire.Word) = if (told) .unpaused else .unpause_not_shown;

        Late.silent = if (told) 20 else std.math.maxInt(usize);
        bounds.pause();
        try expectEqual(paused, try answered(&bounds, mark, words[0]));
        try expectEqual(told, bounds.paused != null);
        try expectEqual(.stopped, mark_file.state(Late.known));
        try expectEqual(told, mark_file.state(Late.late) == .stopped);

        // What was stopped goes on after either.
        Late.silent = if (told) 20 else std.math.maxInt(usize);
        bounds.unpause(mark);
        try expectEqual(unpaused, try answered(&bounds, mark, words[0]));
        for ([_]system.Process{ Late.known, Late.late }) |process| try std.testing.expect(mark_file.state(process) != .stopped);

        // Asked again once the system speaks of all, it is whole.
        Late.silent = 0;
        bounds.unpause(mark);
        try expectEqual(.unpaused, try answered(&bounds, mark, words[0]));
        try std.testing.expect(!bounds.held and bounds.paused == null);
    }
}

test "where the system does not say what runs, an end and a pause are not shown, and no limit is taken for kept" {
    const expectEqual = std.testing.expectEqual;
    const silent = struct {
        fn list(_: []system.Process) ?[]const system.Process {
            return null;
        }
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const words = system.pipe().?;
    defer for (words) |file| system.close(file);
    Late.words = words[1];
    teller = &Late.tell;
    var mark: Mark = try .make(arena.allocator(), "/tmp/bulkhead-of-no-start");
    const speaks = mark.ask_all;
    mark.ask_all = &silent.list;
    mark.patience = .literal("100ms");

    var limited: Bounds = .{ .until = null, .limits = .{ .memory = 1 }, .counted = true };
    // Once is not for long enough, and a list in between begins the wait anew.
    try expectEqual(null, try limited.passed(mark));
    system.nap(.literal("150ms"));
    limited.limits.memory = null;
    mark.ask_all = speaks;
    try expectEqual(null, try limited.passed(mark));
    mark.ask_all = &silent.list;
    try expectEqual(null, try limited.passed(mark));
    system.nap(.literal("150ms"));
    try std.testing.expectError(error.NotCounted, limited.passed(mark));
    // The time needs no list.
    var timed: Bounds = .{ .until = now().saturatingAdd(.literal("1h")), .limits = .{}, .counted = false };
    try expectEqual(null, try timed.passed(mark));

    var bounds: Bounds = .{ .until = null, .limits = .{}, .counted = false };
    bounds.pause();
    try expectEqual(.pause_not_shown, try answered(&bounds, mark, words[0]));
    try expectEqual(null, bounds.paused);
    bounds.unpause(mark);
    try expectEqual(.unpause_not_shown, try answered(&bounds, mark, words[0]));
    try expectEqual(.not_shown, mark.end());

    // Nothing was, so with a list again all of it is done.
    mark.ask_all = speaks;
    bounds.pause();
    try expectEqual(.paused, try answered(&bounds, mark, words[0]));
    bounds.unpause(mark);
    try expectEqual(.unpaused, try answered(&bounds, mark, words[0]));
    try expectEqual(.done, mark.end());
}

/// For the tests above: the one answer that `bounds` gives.
fn answered(bounds: *Bounds, mark: Mark, words: system.File) !std.meta.Tag(wire.Word) {
    while (bounds.pausing != 0 or bounds.resuming != 0) {
        bounds.settle(mark);
        system.nap(.literal("1ms"));
    }
    var word: [1]u8 = undefined;
    if (!readWhole(words, &word)) return error.NothingSaid;
    return @fromBackingInt(@intCast(word[0]));
}
