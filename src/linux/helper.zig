//! The helper on Linux, four processes. The outer one stays with the caller and ends as the
//! program ended. The middle one makes the namespaces and waits until all in them have ended. The
//! first one inside is the process namespace's own first: its end ends all that is left there. The
//! last becomes the program.
//!
//! Without namespaces the same four stand by Landlock. What is let go of comes to the first one inside
//! all the same, and that one ends all by a signal to all, which goes no further than what it started:
//! Landlock holds it to that, and the program from reaching it. Were it killed, the middle one does the
//! same in its place, and it in the middle one's.
const std = @import("std");
const assert = @import("aegis").assert;
const Allocator = std.mem.Allocator;
const filter = @import("filter.zig");
const given_program = @import("../given_program.zig");
const Group = @import("group.zig").Group;
const landlock = @import("landlock.zig");
const quiet = @import("quiet.zig");
const root = @import("root.zig");
const step = @import("steps.zig");
const system = @import("system.zig");
const Looks = @import("taken.zig").Looks;
const units = @import("aegis").units;
const wire = @import("../wire.zig");
const Signal = system.Signal;
const Span = system.Span;
const Steps = step.Steps;
const print = step.print;

/// Carries `order` out in this process, which has one thread, and ends it as the program ends.
/// Once the caller has closed `channel`, or has ended, all inside is ended.
pub fn run(arena: Allocator, order: wire.Order, channel: system.File, tell: wire.Tell) noreturn {
    teller = tell;
    var began: [2]system.File = undefined;
    var ended: [2]system.File = undefined;
    var alive: [2]system.File = undefined;
    var asks: [2]system.File = undefined;
    var answers: [2]system.File = undefined;
    for ([_]*[2]system.File{ &began, &ended, &alive, &asks, &answers }) |pipe| pass("a pipe", system.pipe(pipe));
    // Every signal waits until it is asked for: none may end the helper with the program running.
    system.holdSignals(.every);
    // What the caller asks, its end, and what is answered from inside are signals too, so one
    // wait serves for all.
    const word_step = "word of what is asked and answered";
    pass(word_step, system.signalOn(channel, .{ .ACCMODE = .RDWR, .ASYNC = true }, changed));
    pass(word_step, system.signalOn(answers[0], .{ .ACCMODE = .RDONLY, .ASYNC = true, .NONBLOCK = true }, changed));
    const group: ?Group = if (order.limits) |limits| if (order.by.group) .make(arena, limits, refused) else null else null;
    // Where the middle one is killed, what it has left is this one's.
    if (!order.by.namespaces) pass("what is left behind", system.takeOrphans());
    const outer: Outer = .{ .began = began[0], .ended = ended[0], .asks = asks[1], .answers = answers[0], .channel = channel, .group = group, .arena = arena };

    const steps: Steps = .{ .to = began[1] };
    const first = system.fork();
    pass("a process", first);
    if (first.process() == 0) {
        for ([_]system.File{ alive[1], began[0], ended[0], asks[1], answers[0] }) |others| system.close(others);
        dieWith(alive[0], order);
        // Before the namespaces, from inside which the group is out of sight.
        if (group) |made| made.join(steps, arena);
        middle(steps, arena, order, .{ .ended = ended[1], .asks = asks[0], .answers = answers[1] }, alive[0]);
    }
    for ([_]system.File{ began[1], ended[1], asks[0], answers[1], alive[0] }) |others| system.close(others);
    outer.stay(first.process(), order);
}

var teller: wire.Tell = undefined;

/// Goes on only where the step `name` passed.
fn pass(name: []const u8, result: system.Result) void {
    if (!result.passed()) refused(name, @backingInt(result.code()));
}

/// Says that the system refused a step before anything was started, and ends.
fn refused(name: []const u8, code: u32) noreturn {
    teller(.{ .refused = .{ .step = name, .code = code } });
    system.exit(step.refused_status);
}

const Outer = struct {
    began: system.File,
    ended: system.File,
    asks: system.File,
    answers: system.File,
    channel: system.File,
    group: ?Group,
    arena: Allocator,

    /// Tells the caller how the start went, then waits for the end, passes signals on and holds
    /// the time and what is taken of the processors.
    fn stay(outer: Outer, middle_one: system.Process, order: wire.Order) noreturn {
        const until: ?Span = if (order.milliseconds) |milliseconds| until: {
            const span: units.Duration(.millisecond, u64) = .fromRaw(milliseconds);
            break :until system.now().saturatingAdd(span.convertClamped(.nanosecond, i64, .exact));
        } else null;
        var proven = false;
        var word: step.Word = undefined;
        while (readWhole(outer.began, std.mem.asBytes(&word))) switch (word.kind) {
            .proven => proven = true,
            else => refused(word.text(), word.code),
        };
        if (!proven) refused("the first process inside", 0);
        var bounds: Bounds = .{ .until = until, .group = outer.group, .spent = outer.mostSpent(order) };
        teller(.standing);

        var over: ?wire.Word.Limit = null;
        // What was asked and not yet answered. The next is read only then.
        var asked: ?wire.Ask = null;
        // It may have ended before there was anyone to signal.
        if (system.ready(outer.channel).closed) _ = system.send(end_all, .{ .one = middle_one });
        while (true) {
            // A signal that waits comes first, so a program that has ended is never over.
            const signal = system.nextSignal(if (over == null) bounds.look() else null) orelse {
                over = bounds.passed();
                if (over != null) _ = system.send(end_all, .{ .one = middle_one });
                continue;
            };
            switch (signal) {
                // The second is the system's own word for the first, where no more of that fit.
                changed, .IO => {
                    if (system.ready(outer.channel).closed) _ = system.send(end_all, .{ .one = middle_one });
                    var byte: [1]u8 = undefined;
                    while (readOne(outer.answers, &byte)) {
                        if (std.enums.fromInt(Passed, byte[0])) |limit| {
                            if (over == null) over = limit.of();
                            _ = system.send(end_all, .{ .one = middle_one });
                            continue;
                        }
                        // One that nobody asked for says nothing, and a byte that is no answer
                        // shows nothing.
                        if (asked == null) continue;
                        bounds.answer(std.enums.fromInt(Answer, byte[0]) orelse .pause_not_shown);
                        asked = null;
                    }
                    if (asked == null) asked = outer.passOn(middle_one, bounds);
                    continue;
                },
                // From anyone else they are no word of this process's, and go no further.
                end_all => continue,
                else => {},
            }
            if (signal != .CHLD) {
                _ = system.send(signal, .{ .one = middle_one });
                continue;
            }
            if (system.ended(middle_one) == null) continue;
            if (!order.by.namespaces) system.outlast();
            if (over) |limit| teller(.{ .over = limit }) else if (outer.group) |group| {
                if (group.ranOut(outer.arena)) teller(.{ .over = .memory });
            }
            // What the program ended with; where nobody said, all was ended from outside.
            var own: i32 = 9;
            _ = readWhole(outer.ended, std.mem.asBytes(&own));
            endAs(own);
        }
    }

    /// What the group's account of the processors may come to, the walls' own making left out.
    fn mostSpent(outer: Outer, order: wire.Order) ?u64 {
        const limits = order.limits orelse return null;
        const group = outer.group orelse return null;
        return (group.spent() orelse 0) +| (limits.processor_microseconds orelse return null);
    }

    /// Sends in what the caller asks next, null where it asks nothing.
    fn passOn(outer: Outer, middle_one: system.Process, bounds: Bounds) ?wire.Ask {
        while (true) {
            if (!system.ready(outer.channel).some) return null;
            var byte: [1]u8 = undefined;
            if (!readOne(outer.channel, &byte)) return null;
            const ask = std.enums.fromInt(wire.Ask, byte[0]) orelse continue;
            if (ask == .end) {
                _ = system.send(end_all, .{ .one = middle_one });
                continue;
            }
            // What the program itself has stopped stays so.
            if (ask == .unpause and !bounds.held) {
                teller(.unpaused);
                continue;
            }
            _ = system.write(outer.asks, &byte);
            return ask;
        }
    }
};

/// The limits that no wall of the system's holds, looked at from outside.
const Bounds = struct {
    until: ?Span,
    group: ?Group,
    spent: ?u64,
    /// Since when nothing runs. The time stands still with it.
    paused: ?Span = null,
    /// Whether all was told to stop since it was last told to go on.
    held: bool = false,

    /// How long until the next look, null where there is nothing to look at. What is taken of the
    /// processors is over by no more than this on each of them.
    fn look(bounds: Bounds) ?Span {
        if (bounds.paused != null) return null;
        const step_most: Span = .literal("50ms");
        const until = bounds.until orelse return if (bounds.spent == null) null else step_most;
        const left = until.saturatingSub(system.now());
        if (!left.isPositive()) return .fromRaw(0);
        return if (bounds.spent == null or left.compare(step_most) == .lt) left else step_most;
    }

    /// Tells the caller what came of what it asked, and stops the time or has it go on. It stands
    /// still only for a pause that is whole.
    fn answer(bounds: *Bounds, what: Answer) void {
        switch (what) {
            .paused => {
                if (bounds.paused == null) bounds.paused = system.now();
                bounds.held = true;
                teller(.paused);
            },
            .pause_not_shown => {
                bounds.held = true;
                teller(.pause_not_shown);
            },
            .unpaused => {
                if (bounds.until) |*until| if (bounds.paused) |since| {
                    until.* = until.saturatingAdd(system.now().saturatingSub(since));
                };
                bounds.paused = null;
                bounds.held = false;
                teller(.unpaused);
            },
        }
    }

    fn passed(bounds: Bounds) ?wire.Word.Limit {
        if (bounds.until) |end| if (system.now().compare(end) != .lt) return .time;
        const most = bounds.spent orelse return null;
        // What cannot be counted any more is not held, so it ends too.
        const taken = bounds.group.?.spent() orelse return .processor_time;
        return if (taken >= most) .processor_time else null;
    }
};

/// What the outer one hears when the caller asks or is gone and when there is an answer from
/// inside, and the first process inside when it is asked something. It says only that there may be
/// something to read: the program can send it too, and the system leaves out who sent a signal
/// where too many wait.
const changed: Signal = @fromBackingInt(63);

/// What the outer one sends to have all inside ended.
const end_all: Signal = @fromBackingInt(64);

/// Ends this process as a wait for the program said it ended.
fn endAs(status: i32) noreturn {
    const signal = status & 0x7f;
    if (signal == 0) system.exit((status >> 8) & 0xff);
    // Its own dump, if it made one, is enough.
    system.endBy(@fromBackingInt(@intCast(signal)));
    // Not reached for any signal that ends a process.
    system.exit(128 + signal);
}

/// What the first process inside and the outer one have between them. The program can open none of
/// it: the first process inside has rights that the program has not.
const Line = struct {
    /// Written as the program ended: how.
    ended: system.File,
    /// Read: what the caller asks, a `wire.Ask` each.
    asks: system.File,
    /// Written: an `Answer` for each thing asked, once it is done.
    answers: system.File,

    fn answer(line: Line, what: Answer) void {
        _ = system.write(line.answers, &.{@backingInt(what)});
    }
};

/// What the first process inside says of what was asked, a byte each.
const Answer = enum(u8) { paused, pause_not_shown, unpaused };

/// A limit the first process inside saw passed, said unasked among its answers.
const Passed = enum(u8) {
    memory = 101,
    processor_time,
    processes,

    fn of(limit: Passed) wire.Word.Limit {
        return switch (limit) {
            .memory => .memory,
            .processor_time => .processor_time,
            .processes => .processes,
        };
    }

    fn by(limit: wire.Word.Limit) ?Passed {
        return switch (limit) {
            .memory => .memory,
            .processor_time => .processor_time,
            .processes => .processes,
            // No look of its is for these.
            .processor, .time => null,
        };
    }
};

/// Makes the namespaces, or what stands for them, and the process that is the first inside, and ends
/// with it.
fn middle(steps: Steps, arena: Allocator, order: wire.Order, line: Line, alive: system.File) noreturn {
    const outside = readable(steps, arena, order, "a file outside, to prove the walls by");
    const network = networkName(steps, arena);
    if (order.network == .door) steps.refuse("a door through the network's wall", @backingInt(system.Error.NOSYS));
    if (order.by.namespaces) makeNamespaces(steps, arena, order) else fence(steps);
    // New rights may have taken it back.
    dieWith(alive, order);
    // Held by this process alone, so that the one it starts sees this one's end and not another's.
    var own: [2]system.File = undefined;
    steps.pass("a pipe of the middle one's", system.pipe(&own));
    const forked = system.fork();
    steps.pass("the first process inside", forked);
    const first = forked.process();
    if (first == 0) {
        for ([_]system.File{ own[1], alive }) |others| system.close(others);
        inside(steps, arena, order, .{ .file = outside, .network = network }, line, own[0]);
    }
    for ([_]system.File{ steps.to, line.ended, line.asks, line.answers, own[0] }) |others| system.close(others);
    while (true) {
        const signal = system.nextSignal(null).?;
        if (signal != .CHLD) {
            // Not this process: it stays until all inside has ended.
            _ = system.send(if (signal == end_all) .KILL else signal, .{ .one = first });
            continue;
        }
        // A namespace's first ends only once all in it have.
        if (system.ended(first) != null) leave(order);
    }
}

/// Ends this process, and before it all that was started from here. In a namespace the system does
/// that, as its first process ends.
fn leave(order: wire.Order) noreturn {
    if (!order.by.namespaces) {
        // To those alone: `fence` stands, or this was not reached.
        _ = system.send(.KILL, .all);
        system.outlast();
    }
    system.exit(0);
}

/// What stands for a namespace of processes: what is let go of comes here, and a signal goes no further
/// than what is started from here.
fn fence(steps: Steps) void {
    steps.pass("no new privileges", system.gainNoRights());
    steps.pass("what is left behind", system.takeOrphans());
    landlock.fence(steps, system.parentProcess());
}

fn makeNamespaces(steps: Steps, arena: Allocator, order: wire.Order) void {
    const user = system.userId();
    const group = system.groupId();
    steps.pass("namespace: the user's", system.leaveNamespaces(system.clone.user));
    steps.pass("namespace: no setgroups", step.put("/proc/self/setgroups", "deny"));
    steps.pass("namespace: the user's map", step.put("/proc/self/uid_map", print(steps, arena, "{d} {d} 1\n", .{ user, user })));
    steps.pass("namespace: the group's map", step.put("/proc/self/gid_map", print(steps, arena, "{d} {d} 1\n", .{ group, group })));
    steps.pass("namespace: the mounts'", system.leaveNamespaces(system.clone.mounts));
    steps.pass("namespace: the processes'", system.leaveNamespaces(system.clone.processes));
    if (order.network == .closed) steps.pass("namespace: the network's", system.leaveNamespaces(system.clone.network));
    steps.pass("namespace: IPC's, the names' and the cgroups'", system.leaveNamespaces(system.clone.ipc | system.clone.names | system.clone.groups));
}

/// What the walls are proven against: things of outside, looked at while they were in reach.
const Outside = struct {
    /// A file that was read.
    file: [:0]const u8,
    /// The machine's network.
    network: []const u8,
};

/// The first process inside: builds the root where it can, starts the program and stays to its end. `alive`
/// closes as the middle one ends.
fn inside(steps: Steps, arena: Allocator, order: wire.Order, outside: Outside, line: Line, alive: system.File) noreturn {
    dieWith(alive, order);
    steps.pass("word of what is asked, inside", system.signalOn(line.asks, .{ .ACCMODE = .RDONLY, .ASYNC = true, .NONBLOCK = true }, changed));
    steps.pass("a session of its own", system.newSession());
    const rules = if (order.by.namespaces) enter(steps, arena, order) else stay: {
        fence(steps);
        dieWith(alive, order);
        // Where the system hides processes from their own user, one inside could hide from this.
        system.close(steps.file("the machine's processes, to tell those inside by", system.open("/proc/1/stat", .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0)));
        break :stay root.stay(steps, arena, order);
    };
    steps.pass("the working folder", system.enterFolder(print(steps, arena, "{s}", .{order.cwd})));
    var looks: ?Looks = if (order.limits) |limits| if (order.by.group) null else .of(arena, limits) else null;
    if (looks) |*its| {
        // Seen from here once before the program is there to take anything.
        _ = its.look() catch steps.refuse("a look at what is taken", 0);
    }

    const forked = system.fork();
    steps.pass("the program's process", forked);
    const program = forked.process();
    // By both, as either may be the first to need it. On a terminal it leads a session instead, which
    // one that leads a group already may not make.
    if (!order.terminal) _ = system.newGroup(program);
    if (program == 0) start(steps, arena, order, rules, outside);
    system.close(steps.to);
    // Since when all has been asked to stop, until all has.
    var stopping: ?Span = null;
    // Whether all was told to stop since it was last told to go on.
    var held = false;
    var kept: quiet.Kept = .{};
    while (true) {
        // By the clock and before any signal, as the program can send those without end. What is
        // stopped takes nothing.
        if (looks) |*its| if (!held) if (its.passed() catch leave(order)) |limit| {
            if (Passed.by(limit)) |passed| _ = system.write(line.answers, &.{@backingInt(passed)});
            looks = null;
        };
        const within: ?Span = if (stopping != null) .literal("1ms") else if (held) null else if (looks) |*its| its.left() else null;
        const signal = system.nextSignal(within) orelse {
            if (stopping == null) continue;
            const waited = system.now().saturatingSub(stopping.?);
            const whole = quiet.isQuiet();
            if (whole or waited.compare(.literal("5s")) != .lt) {
                stopping = null;
                line.answer(if (whole) .paused else .pause_not_shown);
            }
            continue;
        };
        if (signal == changed or signal == .IO) {
            var byte: [1]u8 = undefined;
            while (readOne(line.asks, &byte)) switch (std.enums.fromInt(wire.Ask, byte[0]) orelse continue) {
                .pause => {
                    if (!held) kept.look(arena);
                    held = true;
                    // To all but this one, in one step no new process slips through.
                    _ = system.send(.STOP, .all);
                    stopping = system.now();
                },
                .unpause => {
                    kept.goOn(arena);
                    held = false;
                    line.answer(.unpaused);
                },
                // Asked of the middle one, which can end this one.
                .end => {},
            };
            continue;
        }
        // The middle one's end, which ends this one where there is a namespace. From anyone else it is no
        // word of this process's.
        if (signal == end_all) {
            if (system.ready(alive).closed) leave(order);
            continue;
        }
        if (signal != .CHLD) {
            _ = system.send(signal, .{ .group = program });
            continue;
        }
        while (system.ended(null)) |gone| if (gone.process == program) {
            _ = system.write(line.ended, std.mem.asBytes(&gone.status));
            leave(order);
        };
    }
}

/// The root, and what the namespaces still need from inside.
fn enter(steps: Steps, arena: Allocator, order: wire.Order) []const landlock.Rule {
    const rules = root.enter(steps, arena, order);
    if (order.network == .closed) steps.pass("this machine inside", system.loopbackUp());
    steps.pass("no more namespaces", step.put("/proc/sys/user/max_user_namespaces", "0"));
    root.closeMachine(steps, arena);
    return rules;
}

/// The last walls, the proof of them all, and the program in this process's place.
fn start(steps: Steps, arena: Allocator, order: wire.Order, rules: []const landlock.Rule, outside: Outside) noreturn {
    if (order.terminal) {
        steps.pass("the terminal: a session of its own", system.newSession());
        steps.pass("the terminal", system.takeTerminal());
    }
    dropRights(steps, order);
    landlock.close(steps, rules);
    filter.close(steps, if (order.limits) |limits| limits.processes == 1 and !order.by.group else false, if (order.by.namespaces) .namespaces else if (order.network == .open) .alone_open else .alone_closed);
    prove(steps, arena, order, outside);
    const program = print(steps, arena, "{s}", .{order.program});
    steps.pass(wire.program_step, runnable(program));
    if (!order.by.namespaces and !root.isGiven(steps, arena, rules, program)) steps.refuse(wire.program_step, @backingInt(system.Error.ACCES));
    steps.say(.{ .kind = .proven });
    if (order.trial) system.exit(0);

    const argv = given_program.arguments(arena, order) catch steps.outOfMemory();
    const environ = given_program.variables(arena, order, root.homeOf(steps, arena, order)) catch steps.outOfMemory();

    steps.pass("no file of the helper's", system.closeOthersOnStart());
    system.holdSignals(.none);
    // The pipe closes as the program begins, which is how the outer one knows that it did.
    steps.pass("the program's start", system.become(program, argv, environ));
    assert.never("a start that passed is the program's");
}

/// Whether there is a file at `path` that this process may run, as the system answers.
fn runnable(path: [:0]const u8) system.Result {
    const opened = system.open(path, .{ .PATH = true, .CLOEXEC = true }, 0);
    if (!opened.passed()) return opened;
    defer system.close(opened.file());
    // To pass through a folder is a right of the same name.
    return if (landlock.isFolder(opened.file())) .refusal(.ACCES) else system.mayRun(path);
}

/// Leaves this process no right in the namespace, nor a way to one by a program it starts. As the
/// machine's root it would keep them all through the start.
fn dropRights(steps: Steps, order: wire.Order) void {
    for (0..64) |right| {
        const dropped = system.dropRight(right);
        if (dropped.code() == .INVAL) break;
        // A plain user has not the right to drop any, and has none: none is gained after this.
        if (!order.by.namespaces and dropped.code() == .PERM) break;
        steps.pass("no rights to gain", dropped);
    }
    steps.pass("no rights kept", system.keepNoRights());
    steps.pass("no new privileges", system.gainNoRights());
}

/// One thing that each wall has to refuse, tried from where the program will stand.
fn prove(steps: Steps, arena: Allocator, order: wire.Order, outside: Outside) void {
    if (system.open(outside.file, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0).passed()) steps.refuse("proof: a file outside was read", 0);
    // Without a root of its own the program is refused the machine's by who it is, which proves nothing.
    const new = if (order.by.namespaces) "/new" else print(steps, arena, "{s}/new", .{order.base});
    if (system.open(new, .{ .ACCMODE = .WRONLY, .CREAT = true, .CLOEXEC = true }, 0o600).passed()) steps.refuse("proof: a file was made in no folder given", 0);
    if (order.by.namespaces and order.network != .open and std.mem.eql(u8, outside.network, networkName(steps, arena)))
        steps.refuse("proof: the network is the machine's", 0);
    if (system.leaveNamespaces(system.clone.user).code() != .PERM) steps.refuse("proof: a namespace was made inside", 0);
    if (system.localSocket().code() != .PERM) steps.refuse("proof: a local socket was made", 0);
    if (system.localPair().code() != .PERM) steps.refuse("proof: a pair of local sockets was made that reaches any other", 0);
    if (!order.by.namespaces) {
        if (order.network != .open and system.internetSocket().code() != .PERM) steps.refuse("proof: a socket of the network was made", 0);
        const first = system.parentProcess();
        if (system.maySend(first).code() != .PERM) steps.refuse("proof: the first process inside was sent a signal", 0);
        if (system.setPriority(first).code() != .PERM) steps.refuse("proof: another process was given another turn", 0);
        return;
    }
    // The mode it has. Whether the mount lets it is asked before who asks.
    if (system.setMode("/proc/sys", 0o555).code() != .ROFS) steps.refuse("proof: the machine's settings are open", 0);
    if (system.setMode("/dev/null", 0o666).code() != .ROFS) steps.refuse("proof: the machine's devices are open", 0);
}

/// The file in `order.base` the walls are proven by. It has to be read here, or being refused it
/// inside proves nothing.
fn readable(steps: Steps, arena: Allocator, order: wire.Order, name: []const u8) [:0]const u8 {
    const path = print(steps, arena, "{s}/outside", .{order.base});
    system.close(steps.file(name, system.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0)));
    return path;
}

/// The network namespace this process is in, by the name the kernel gives it.
fn networkName(steps: Steps, arena: Allocator) []const u8 {
    var buffer: [64]u8 = undefined;
    const length = steps.take("the network's name", system.readLink("/proc/self/ns/net", &buffer));
    return print(steps, arena, "{s}", .{buffer[0..length]});
}

/// Ends this process when its parent ends, also where that was before it asked. Without namespaces it is
/// told of it instead, as it has to end the others first.
fn dieWith(alive: system.File, order: wire.Order) void {
    _ = system.hearParentsEnd(if (order.by.namespaces) .KILL else end_all);
    if (system.ready(alive).closed) system.exit(step.refused_status);
}

/// Whether all of `bytes` came from `from` before its end.
fn readWhole(from: system.File, bytes: []u8) bool {
    var have: usize = 0;
    while (have < bytes.len) {
        const got = system.read(from, bytes[have..]);
        switch (got.code()) {
            .SUCCESS => if (got.count() == 0) return false,
            .INTR => continue,
            else => return false,
        }
        have += got.count();
    }
    return true;
}

/// Whether there was a byte to read.
fn readOne(from: system.File, byte: *[1]u8) bool {
    const got = system.read(from, byte);
    return got.passed() and got.count() == 1;
}
