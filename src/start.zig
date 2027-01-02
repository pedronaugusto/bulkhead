//! The caller's side: what this machine holds of a plan, the program behind its walls, and the
//! end of it all.
const builtin = @import("builtin");
const std = @import("std");
const conduit = @import("conduit");
const units = @import("aegis").units;
const plan_file = @import("plan.zig");
const report_file = @import("report.zig");
const wire = @import("wire.zig");

const log = std.log.scoped(.bulkhead);
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Plan = plan_file.Plan;
const Report = report_file.Report;
const By = wire.Order.By;

/// Apart from the rest for the tests.
pub const system = switch (builtin.target.os.tag) {
    .linux => @import("linux.zig"),
    .macos => @import("macos.zig"),
    .windows => @import("windows.zig"),
    else => @import("unknown.zig"),
};

/// How the program is started, beside what it is given.
pub const Options = struct {
    /// The program's streams. This process's own only where that is said: a terminal of the
    /// caller's can be typed into. On `.pty` the program has a terminal of its own, as it would
    /// without walls: it leads the terminal's session, so what is typed there interrupts it, and it
    /// is told of a new size and of the terminal's end. `conduit.Pty.releaseSlave` comes after the
    /// start, as conduit says.
    stdio: conduit.Child.Stdio = .ignore,
    /// An installed helper to start in place of the one carried here, by its whole path. A system
    /// that gives the right to make walls to a path needs one. On Windows the helper runs in the
    /// high priority class, also for a caller that runs behind others on purpose: it sleeps but for
    /// the limits and a pause. The program itself then runs behind others as its caller does.
    helper: ?[]const u8 = null,
    /// Where the folder of this start is made: `/tmp` unless it is said, and on Windows the
    /// temporary folder of this user.
    temporary: ?[]const u8 = null,
};

/// What a program was ended for, as `Started.over` says it.
pub const Limit = wire.Word.Limit;

/// Why nothing was started, and no answer given.
pub const StartError = error{
    /// A promise the plan asks for is held less than it accepts: the report says which and why.
    NotHeld,
    /// The system refused a step that had passed in the trial: the report names it.
    SetupFailed,
    /// A folder, or the working folder, is not there or is no folder.
    FolderNotFound,
    /// The program is not there inside, or may not be run: the report has the system's number.
    ProgramNotFound,
    /// A folder given holds `Options.temporary`, where the folder of this start is made: the
    /// program would reach what it is to be kept from. Another `temporary` will do.
    TemporaryGiven,
    /// The folder of this start was not made.
    NoFolderOfItsOwn,
    /// The helper was not started, or ended with no word.
    HelperFailed,
} || plan_file.PlanError || Allocator.Error || Io.Cancelable;

/// What this machine holds of `plan`. All is set up and proven as for a start, and nothing of the
/// caller's is started.
pub fn check(gpa: Allocator, io: Io, plan: Plan, options: Options) StartError!Report {
    var report: Report = .{};
    _ = try trial(gpa, io, plan, options, &report);
    return report;
}

/// Starts the program of `plan` behind its walls, or nothing. `report` says what is held, on an
/// error too.
///
/// Windows can keep what a start took of its room for walls until the next restart, where the
/// program had started another. That is reported of build 26300 (microsoft/mxc issue 1840), whose
/// room was used up after some 3,300 of them, and was not seen on build 26200. With no room left
/// the report says `no_room_left`.
pub fn start(gpa: Allocator, io: Io, plan: Plan, options: Options, report: *Report) StartError!Started {
    report.* = .{};
    const by = try trial(gpa, io, plan, options, report);
    if (report.refused(plan) != null) return error.NotHeld;

    var started = try launch(gpa, io, plan, options, .program, by);
    errdefer drop(&started, io, report);
    return begun(&started, io, report);
}

/// `started` handed on once its helper has said that the walls stand. On an error it is still the
/// caller's. Apart from `start` for the tests.
pub fn begun(started: *Started, io: Io, report: *Report) StartError!Started {
    const word = try started.hear(io);
    started.letHelperGo(io);
    switch (word) {
        .standing => {
            // It was read from here, and is read from there next.
            started.channel = started.channel.?.move();
            return started.*;
        },
        .refused => |refusal| {
            report.failed = .of(refusal.step, refusal.code);
            try started.hearOut(io);
            report.not_shown = started.not_shown;
            return error.SetupFailed;
        },
        .over, .not_shown, .paused, .unpaused, .pause_not_shown, .unpause_not_shown => return error.HelperFailed,
    }
}

/// As `deinit`, for a start its caller never had: that its end was not shown is in `report`. Apart
/// from `start` for the tests.
pub fn drop(started: *Started, io: Io, report: *Report) void {
    started.endUnheard(io) catch |err| switch (err) {
        error.NotShownToEnd => report.not_shown = true,
        else => |e| started.warn(e),
    };
    started.release(io);
}

/// What this machine holds of `plan`, in `report`, and what it is held by.
fn trial(gpa: Allocator, io: Io, plan: Plan, options: Options, report: *Report) StartError!By {
    try plan.check();
    if (!system.possible) {
        var asked = plan.asked().iterator();
        while (asked.next()) |promise| report.answers.set(promise, .{ .unavailable = .system_unknown });
        return .{};
    }
    const by = try tryWith(gpa, io, plan, options, true, report);
    const refused = report.failed orelse return by;
    if (!system.can_do_without_namespaces) return by;
    // The system refused the walls a step. By fewer means they may stand all the same, and hold less.
    var lesser: Report = .{};
    const fewer = tryWith(gpa, io, plan, options, false, &lesser) catch |err| {
        // They stand, and the program is not there inside.
        if (err == error.ProgramNotFound) report.* = lesser;
        return err;
    };
    const not_shown = report.not_shown or lesser.not_shown;
    defer report.not_shown = not_shown;
    // Where neither stands, the first is what this machine lacks.
    if (lesser.failed != null) return by;
    report.* = lesser;
    report.namespaces = refused;
    return fewer;
}

/// A trial with `namespaces` or without, and with a control group where one is to hold the limits
/// and is to be had.
fn tryWith(gpa: Allocator, io: Io, plan: Plan, options: Options, namespaces: bool, report: *Report) StartError!By {
    // Without a control group to be had, the walls may stand all the same, and the limits be looked
    // at.
    for ([_]bool{ needsGroup(plan.limits), false }) |group| {
        const by: By = .{ .group = group, .namespaces = namespaces };
        if (try tryOnce(gpa, io, plan, options, by, report)) return by;
    }
    return error.HelperFailed;
}

/// Whether there is a limit beside the time.
fn isLimited(limits: plan_file.Limits) bool {
    return limits.memory != null or limits.processor != null or limits.processor_time != null or limits.processes != null;
}

/// Whether the limits are a control group's to hold.
fn needsGroup(limits: plan_file.Limits) bool {
    return system.has_groups and isLimited(limits);
}

/// One trial of `plan`, its answers in `report`. False where the control group was not to be had.
fn tryOnce(gpa: Allocator, io: Io, plan: Plan, options: Options, by: By, report: *Report) StartError!bool {
    // What asks for the group may not be there, or may end with no word.
    const asking = "control group: systemd-run, which asks for it";
    var tried = launch(gpa, io, plan, options, .trial, by) catch |err| {
        if (err != error.HelperFailed or !by.group) return err;
        report.group = .of(asking, 0);
        return false;
    };
    defer drop(&tried, io, report);
    const word = tried.hear(io) catch |err| {
        if (err != error.HelperFailed or !by.group) return err;
        tried.close(io);
        const code: u32 = if (tried.child.wait(io)) |term| (if (term == .exited) term.exited else 0) else |failure| switch (failure) {
            error.Canceled => |e| return e,
            else => 0,
        };
        report.group = .of(asking, code);
        return false;
    };
    switch (word) {
        .standing => system.answer(plan, null, by, report),
        .refused => |refusal| {
            if (system.isGroups(refusal.step)) {
                report.group = .of(refusal.step, refusal.code);
                return false;
            }
            report.failed = .of(refusal.step, refusal.code);
            // What it said is good until the next word.
            const missing = std.mem.eql(u8, refusal.step, wire.program_step);
            try tried.hearOut(io);
            report.not_shown = tried.not_shown;
            // The program is looked for once the walls stand.
            system.answer(plan, if (missing) null else report.failed.?.name(), by, report);
            if (missing) return error.ProgramNotFound;
        },
        .over, .not_shown, .paused, .unpaused, .pause_not_shown, .unpause_not_shown => return error.HelperFailed,
    }
    return true;
}

/// A program behind its walls. It may be handed on as `start` gave it, and stays where it is from
/// its first use on.
pub const Started = struct {
    /// Ends as the program ended, so what conduit says of it is true of the program.
    child: conduit.Child,
    /// Private: closed, it has the helper end all.
    channel: ?conduit.OwnedFile,
    /// Private: the helper's own file, until its first word: what asks for a control group starts
    /// it from there well after this process has gone on.
    helper: ?conduit.OwnedFile,
    /// Private: the folder of this start.
    base: []const u8,
    /// Private.
    gpa: Allocator,
    /// Private: the helper's next word, as far as it has come. A wait for it may be canceled in
    /// the middle, and the next goes on from there.
    incoming: [4 + word_most]u8 = undefined,
    incoming_len: usize = 0,
    /// Private: how often a pause or its end was asked for, and how often that was answered.
    asked: usize = 0,
    answered: usize = 0,
    /// Private: whether the last of those answers was that it could not be shown.
    fell_short: bool = false,
    /// Private.
    passed: ?Limit = null,
    /// Private: whether the helper could not show that all inside has ended.
    not_shown: bool = false,
    /// Private: whether a wait for the end was canceled, and is not to be made again.
    left_to_end: bool = false,
    /// Private: whether `finish` has said all it has to.
    finished: bool = false,
    /// Private: a trial's own terminal, in place of the caller's.
    terminal: ?*conduit.Pty = null,

    /// The limit all was ended for, or null where the program ended by itself. For after its
    /// end: until then it waits for it.
    pub fn over(started: *Started, io: Io) HearError!?Limit {
        while (started.passed == null) started.listen(io) catch |err| switch (err) {
            error.HelperFailed => return null,
            else => |e| return e,
        };
        return started.passed;
    }

    /// Why `pause` did not show all to be stopped.
    pub const PauseError = error{
        /// The program and all it started have ended.
        Ended,
        /// Not all was shown to have stopped within five seconds. One that is stopped may still be at
        /// work in a call, or the system did not say how it is. On macOS and on Windows a program
        /// may also have started others all the while, faster than they were stopped. On macOS the
        /// system may not say of a process whether it is inside, and it is let be, as it may be
        /// anybody's, or not say what runs at all. On Windows a program can have the system refuse
        /// everybody to stop it. What is stopped stays so, the time goes on, and `unpause` and
        /// `finish` do what they do after any pause.
        NotShownToPause,
    } || Io.Cancelable;

    /// Why `unpause` did not show all to go on.
    pub const UnpauseError = error{
        /// The program and all it started have ended.
        Ended,
        /// One may still be stopped: the system does not say of it whether it is inside, on
        /// macOS, or refused to have it go on, on Windows. All others go on. Where macOS does not
        /// say what runs at all, any may be stopped. It can be asked for again. Never on Linux.
        NotShownToUnpause,
    } || Io.Cancelable;

    /// Stops the program and all it started, and returns once none of it runs: what it has
    /// written stays as it is until `unpause`. A call to the system that was waiting may still end
    /// after that, and does then what it was asked to: a write to a full pipe goes on as the other
    /// end reads. The time of a pause does not count for `Limits.time`, signals sent meanwhile come
    /// after it, and `finish` ends a paused program as any other. One call at a time, of this,
    /// `unpause` and `over`. Canceled, it may have paused all the same.
    ///
    /// On Windows it reads the list of every thread of the machine, five times at least: 4 to 7 ms
    /// each with up to a thousand threads inside, 34 ms with six thousand. A program of some 300
    /// threads was paused in 55 ms, and one that starts others all the while in up to a second, most
    /// of it until its last thread had a processor to stop on. It takes 200 ms on top where a thread
    /// waits in a call that lets nothing in between, as the read of an empty pipe. On macOS it asks
    /// of every process of the user's, three times at least: 12 to 15 ms in all in the middle of a
    /// hundred on a busy machine, and 40 ms at the most.
    pub fn pause(started: *Started, io: Io) PauseError!void {
        if (try started.ask(io, .pause)) return error.NotShownToPause;
    }

    /// Has a paused program go on. What it had stopped by itself before the pause stays so; on Linux
    /// and macOS only where the system said which processes those were as the pause was asked for,
    /// and else they go on with the others. On Linux one that the program itself lets go on in the
    /// moment between that look and the stop of all stays stopped too, until the program lets it go
    /// on again. Where nothing is paused it does nothing.
    pub fn unpause(started: *Started, io: Io) UnpauseError!void {
        if (try started.ask(io, .unpause)) return error.NotShownToUnpause;
    }

    /// Whether it could not be shown that it was done.
    fn ask(started: *Started, io: Io, what: wire.Ask) (error{Ended} || Io.Cancelable)!bool {
        const channel = if (started.channel) |*channel| channel else return error.Ended;
        channel.borrow().writeStreamingAll(io, &.{@backingInt(what)}) catch |err| switch (err) {
            error.Canceled => |e| return e,
            else => return error.Ended,
        };
        started.asked += 1;
        // An earlier one that was canceled has its answer first.
        while (started.answered != started.asked) {
            started.listen(io) catch |err| switch (err) {
                error.HelperFailed => return error.Ended,
                else => |e| return e,
            };
            if (started.passed != null or started.not_shown) return error.Ended;
        }
        return started.fell_short;
    }

    /// Takes in the helper's next word.
    fn listen(started: *Started, io: Io) HearError!void {
        const word = try started.hear(io);
        switch (word) {
            .over => |limit| started.passed = limit,
            .not_shown => started.not_shown = true,
            .paused, .unpaused, .pause_not_shown, .unpause_not_shown => {
                started.answered += 1;
                started.fell_short = word == .pause_not_shown or word == .unpause_not_shown;
            },
            .standing, .refused => return error.HelperFailed,
        }
    }

    /// What `finish` met. All was told to end whatever it was.
    pub const FinishError = error{
        /// All was ended, and the folder of this start is still there.
        FolderLeft,
        /// All was told to end, and it could not be shown that all has. For five seconds the system
        /// did not say of a process whether it is inside, on macOS, and it was not ended, as it may
        /// be anybody's, or did not say what runs at all; or it gave no count of what is left, on
        /// Windows. Never on Linux.
        NotShownToEnd,
    } || conduit.Child.WaitError;

    /// Ends all that is left of the program and what it started, and removes the folder of this
    /// start. It returns once none of it runs. `deinit` is still owed.
    ///
    /// A process held in a call to the system, as one to a disk of a network that is gone, ends
    /// only when that call does, on every system. Who will not wait for it cancels this, or gives
    /// it a time by canceling it then: all has been told to end by then and goes on ending without
    /// this process, the folder stays, and `deinit` does not wait again. The same goes for a
    /// program on macOS that starts others faster than they are found and ended there.
    pub fn finish(started: *Started, io: Io) FinishError!void {
        if (started.channel) |*channel| {
            // Closed, it could say nothing more: not what all was ended for, nor that it could not
            // show the end. One that has ended takes nothing, and is heard out.
            channel.borrow().writeStreamingAll(io, &.{@backingInt(wire.Ask.end)}) catch |err| if (err == error.Canceled) return started.leave(io);
            started.hearOut(io) catch return started.leave(io);
        }
        started.close(io);
        // The helper ends last of all.
        _ = started.child.wait(io) catch |err| {
            if (err == error.Canceled) started.left_to_end = true;
            return err;
        };
        started.finished = true;
        const removed = started.remove(io);
        if (started.not_shown) return error.NotShownToEnd;
        return removed;
    }

    /// Has all end without this process waiting for it.
    fn leave(started: *Started, io: Io) error{Canceled} {
        started.left_to_end = true;
        started.close(io);
        return error.Canceled;
    }

    /// Takes in all the helper says until it has ended, where it may have more to say.
    fn hearOut(started: *Started, io: Io) Io.Cancelable!void {
        while (true) started.listen(io) catch |err| switch (err) {
            error.HelperFailed => return,
            error.Canceled => |e| return e,
        };
    }

    /// Ends all, whatever is left, and waits for that as `finish` does. Who wants to hear what that met calls `finish` first.
    pub fn deinit(started: *Started, io: Io) void {
        started.endUnheard(io) catch |err| started.warn(err);
        started.release(io);
    }

    /// Ends all where no `finish` has, and cannot be canceled.
    fn endUnheard(started: *Started, io: Io) FinishError!void {
        const before = io.swapCancelProtection(.blocked);
        defer _ = io.swapCancelProtection(before);
        if (started.left_to_end or started.finished) started.close(io) else try started.finish(io);
    }

    /// Its channel is closed, so the helper has ended all the same, or will.
    fn warn(started: *const Started, err: FinishError) void {
        log.warn("a start was let go before `finish` was heard, which says {t}: its folder is {s}", .{ err, started.base });
    }

    fn release(started: *Started, io: Io) void {
        started.child.deinit(io);
        if (started.terminal) |terminal| closeTerminal(started.gpa, io, terminal);
        started.gpa.free(started.base);
        started.* = undefined;
    }

    fn close(started: *Started, io: Io) void {
        if (started.channel) |*channel| channel.deinit(io);
        started.channel = null;
        started.letHelperGo(io);
    }

    fn letHelperGo(started: *Started, io: Io) void {
        if (started.helper) |*helper| helper.deinit(io);
        started.helper = null;
    }

    fn remove(started: *Started, io: Io) error{FolderLeft}!void {
        Io.Dir.cwd().deleteTree(io, started.base) catch return error.FolderLeft;
    }

    /// The most a word of the helper's holds.
    const word_most = 512;

    /// The helper's next word. Its text is good until the one after.
    fn hear(started: *Started, io: Io) HearError!wire.Word {
        try started.read(io, 4);
        const count = std.mem.readInt(u32, started.incoming[0..4], .little);
        if (count > word_most) return error.HelperFailed;
        try started.read(io, 4 + count);
        started.incoming_len = 0;
        // A word has no list, so nothing is asked for.
        var none: std.heap.FixedBufferAllocator = .init(&.{});
        return wire.decode(wire.Word, none.allocator(), started.incoming[4..][0..count]) catch error.HelperFailed;
    }

    const HearError = error{HelperFailed} || Io.Cancelable;

    /// Reads on until `count` bytes of the word are there, and none after them.
    fn read(started: *Started, io: Io, count: usize) HearError!void {
        const channel = if (started.channel) |*channel| channel else return error.HelperFailed;
        while (started.incoming_len < count) started.incoming_len += channel.borrow().readStreaming(io, &.{started.incoming[started.incoming_len..count]}) catch |err| switch (err) {
            error.Canceled => |e| return e,
            else => return error.HelperFailed,
        };
    }
};

/// The helper with its order, all it needs made beside it. Apart from `start` for the tests.
pub fn launch(gpa: Allocator, io: Io, plan: Plan, options: Options, what: enum { trial, program }, by: By) StartError!Started {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const resolved = try resolve(arena, io, plan);
    // Links may have led two folders to one, or one into another.
    try resolved.check();

    const temporary = try follow(arena, io, options.temporary orelse try system.temporary(arena));
    for (resolved.folders) |folder| if (plan_file.isWithin(temporary, folder.path)) return error.TemporaryGiven;
    const base = try makeBase(gpa, arena, io, temporary);
    errdefer {
        removeAfter(io, base);
        gpa.free(base);
    }
    var links: std.ArrayList(wire.Order.Link) = .empty;
    for (plan.folders, resolved.folders) |called, folder|
        if (!std.mem.eql(u8, called.path, folder.path)) try links.append(arena, .{ .at = called.path, .to = folder.path });
    const order: wire.Order = .{
        .program = try findProgram(arena, io, plan.argv[0]),
        .argv = resolved.argv,
        .cwd = resolved.cwd,
        .trial = what == .trial,
        .terminal = options.stdio == .pty,
        .base = base,
        .folders = resolved.folders,
        .links = links.items,
        .environ = resolved.environ,
        .network = switch (resolved.network) {
            .closed => .closed,
            .open => .open,
            .hosts => .{ .door = 0 },
        },
        .milliseconds = if (resolved.limits.time) |time| countOf(.millisecond, time) else null,
        .limits = if (isLimited(plan.limits)) .{
            .memory = if (resolved.limits.memory) |memory| memory.raw() else null,
            .processor = resolved.limits.processor,
            .processor_microseconds = if (resolved.limits.processor_time) |time| countOf(.microsecond, time) else null,
            .processes = resolved.limits.processes,
        } else null,
        .by = by,
    };
    const message = try wire.encode(arena, order);

    var program = system.Program.open(arena, io, base, options.helper) catch |err| switch (err) {
        error.OutOfMemory, error.Canceled => |e| return e,
        else => return error.HelperFailed,
    };
    errdefer if (program.file) |*file| file.deinit(io);
    // A trial starts nothing of the caller's, so it has none of the caller's streams.
    const terminal = if (what == .trial and options.stdio == .pty) try openTerminal(gpa, io) else null;
    errdefer if (terminal) |own| closeTerminal(gpa, io, own);
    const channel = conduit.Channel.open(io) catch return error.HelperFailed;
    var ours = channel.parent;
    errdefer ours.deinit(io);
    var theirs = channel.child;
    // The helper has none of this process's variables either.
    var environ: std.process.Environ.Map = .init(arena);
    try system.variables(arena, &environ, by.group);
    var child = spawned: {
        defer theirs.deinit(io);
        break :spawned conduit.Child.spawn(gpa, io, .{
            .argv = try system.command(arena, program.path, by.group),
            .environ = &environ,
            .stdio = if (what == .program) options.stdio else if (terminal) |own| .{ .pty = own } else .ignore,
            .channel = .{ .file = .of(theirs.borrow().*), .variable = wire.channel_variable },
        }) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => return error.HelperFailed,
        };
    };
    errdefer child.deinit(io);
    var length: [4]u8 = undefined;
    std.mem.writeInt(u32, &length, @intCast(message.len), .little);
    for ([_][]const u8{ &length, message }) |part| ours.borrow().writeStreamingAll(io, part) catch |err| switch (err) {
        error.Canceled => |e| return e,
        else => return error.HelperFailed,
    };
    return .{ .child = child, .channel = ours.move(), .helper = program.file, .base = base, .gpa = gpa, .terminal = terminal };
}

/// A terminal for a trial. It stays where it is, as the child on it goes by its place.
fn openTerminal(gpa: Allocator, io: Io) StartError!*conduit.Pty {
    const terminal = try gpa.create(conduit.Pty);
    errdefer gpa.destroy(terminal);
    terminal.* = conduit.Pty.open(gpa, io, .{}) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.HelperFailed;
    return terminal;
}

fn closeTerminal(gpa: Allocator, io: Io, terminal: *conduit.Pty) void {
    terminal.close(io);
    gpa.destroy(terminal);
}

/// How many of `unit` there are in `time`, and one where it is less: no limit goes over as none.
fn countOf(comptime unit: units.Unit, time: Io.Duration) u64 {
    const span: units.Duration(.nanosecond, i96) = .fromIoDuration(time, .exact);
    return @max(1, span.convertClamped(unit, u64, .down).raw());
}

/// `plan` with every link of its folders followed: the walls stand where a folder is, and not
/// where it is called.
fn resolve(arena: Allocator, io: Io, plan: Plan) StartError!Plan {
    var resolved = plan;
    const folders = try arena.dupe(plan_file.Folder, plan.folders);
    for (folders) |*folder| folder.path = try followFolder(arena, io, folder.path);
    resolved.folders = folders;
    resolved.cwd = try followFolder(arena, io, plan.cwd);
    return resolved;
}

/// Where the program at `path` is: the links of its folder followed, and not its own, by which some
/// programs know what they are to be.
fn findProgram(arena: Allocator, io: Io, path: []const u8) StartError![]const u8 {
    const folder = follow(arena, io, std.Io.Dir.path.dirname(path) orelse return error.ProgramNotFound) catch |err| switch (err) {
        error.FolderNotFound => return error.ProgramNotFound,
        else => |e| return e,
    };
    return std.Io.Dir.path.join(arena, &.{ folder, std.Io.Dir.path.basename(path) });
}

/// Where the links at `path` lead, which is a folder.
fn followFolder(arena: Allocator, io: Io, path: []const u8) StartError![]const u8 {
    const led_to = try follow(arena, io, path);
    const stat = Io.Dir.cwd().statFile(io, led_to, .{}) catch |err| return if (err == error.Canceled) error.Canceled else error.FolderNotFound;
    return if (stat.kind == .directory) led_to else error.FolderNotFound;
}

fn follow(arena: Allocator, io: Io, path: []const u8) StartError![]const u8 {
    return Io.Dir.realPathFileAbsoluteAlloc(io, path, arena) catch |err| switch (err) {
        error.OutOfMemory, error.Canceled => |e| e,
        else => error.FolderNotFound,
    };
}

/// A new folder in `temporary` that only this user reaches, with what the helper looks for in it.
/// The path is `gpa`'s.
fn makeBase(gpa: Allocator, arena: Allocator, io: Io, temporary: []const u8) StartError![]const u8 {
    var random: [12]u8 = undefined;
    io.random(&random);
    const base = try std.Io.Dir.path.join(gpa, &.{ temporary, try arena.print("bulkhead-{x}", .{&random}) });
    errdefer gpa.free(base);
    fill(arena, io, base) catch |err| switch (err) {
        error.OutOfMemory, error.Canceled => |e| return e,
        else => return error.NoFolderOfItsOwn,
    };
    return base;
}

/// Removes the folder of a start that did not come about.
fn removeAfter(io: Io, base: []const u8) void {
    Io.Dir.cwd().deleteTree(io, base) catch |err| log.warn("the folder of a start that did not come about is left ({t}): {s}", .{ err, base });
}

fn fill(arena: Allocator, io: Io, base: []const u8) !void {
    // A name that is there already is somebody's: made anew or not at all.
    try system.makeFolder(arena, io, base);
    errdefer removeAfter(io, base);
    for ([_][]const u8{ "home", "root" }) |name| try system.makeFolder(arena, io, try std.Io.Dir.path.join(arena, &.{ base, name }));
    const outside = try Io.Dir.createFileAbsolute(io, try std.Io.Dir.path.join(arena, &.{ base, "outside" }), .{ .exclusive = true });
    outside.close(io);
}
