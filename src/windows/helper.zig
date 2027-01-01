//! The helper on Windows: it stays outside the walls and starts the program behind them, holds its
//! limits and ends as it ended. All inside is in a job that this process alone has a handle of, so
//! the system ends all of it with this process, however that is ended.
const std = @import("std");
const aegis = @import("aegis");
const Allocator = std.mem.Allocator;
const command_line = @import("command_line.zig");
const inside = @import("inside.zig");
const pipe = @import("pipe.zig");
const policy = @import("policy.zig");
const steps = @import("steps.zig");
const system = @import("system.zig");
const Threads = @import("threads.zig").Threads;
const wire = @import("../wire.zig");
const wide = std.unicode.wtf8ToWtf16LeAllocZ;

/// The status of a process that ended at a step.
pub const refused_status = 125;
/// The status all inside is ended with.
const ended_status = 1;

const no_memory = "memory for the set-up";
var teller: wire.Tell = undefined;

/// Carries `order` out, and ends this process as the program ends. Once the caller has closed
/// `channel`, or has ended, all inside is ended.
pub fn run(arena: Allocator, order: wire.Order, channel: pipe.End, tell: wire.Tell) noreturn {
    teller = tell;
    const began = now();
    carry(arena, order, channel, began) catch |err| switch (err) {
        error.OutOfMemory => refuse(no_memory, 0),
        // The system takes no text that is not its own.
        error.InvalidWtf8 => refuse("the texts of the plan", 0),
    };
}

/// Says that the system refused a step before the program was started, and ends with nothing left:
/// what was started is in a job that ends with this process.
fn refuse(name: []const u8, code: u32) noreturn {
    teller(.{ .refused = .{ .step = name, .code = code } });
    system.ExitProcess(refused_status);
}

fn failed(name: []const u8) noreturn {
    refuse(name, system.GetLastError());
}

fn carry(arena: Allocator, order: wire.Order, channel: pipe.End, began: u64) error{ OutOfMemory, InvalidWtf8 }!noreturn {
    switch (order.network) {
        .closed => {},
        .open => refuse(steps.unwritten.open_network, 0),
        .door => refuse(steps.unwritten.door, 0),
    }
    const self = try ownPath(arena);
    const environments = system.Environments.load() orelse failed(steps.walls);
    const specification = try specify(arena, order, self);
    var environment: ?system.Handle = null;
    const made = environments.create(specification.ptr, @intCast(specification.len), 0, &environment);
    if (made < 0) refuse(steps.ofWalls(@bitCast(made)), @bitCast(made));
    const walls = environment orelse refuse(steps.policy, 0);

    const cwd = try wide(arena, order.cwd);
    const variables = try variablesOf(arena, order);
    try prove(arena, order, .{ .walls = walls, .cwd = cwd, .variables = variables, .streams = @splat(openNul()) }, self);
    // The limits are asked for in the trial too, or it would promise what a start is refused.
    const held: Job = .make(order.limits orelse .{});
    if (order.trial) {
        teller(.standing);
        system.ExitProcess(0);
    }

    // No end where it is further off than the system counts.
    const until = if (order.milliseconds) |milliseconds| began +| milliseconds *| units_in_millisecond else null;
    const process = start(try wide(arena, order.program), try command_line.of(arena, order.argv), .{ .walls = walls, .cwd = cwd, .variables = variables, .streams = ownStreams() }, held.handle, "the program's start");
    // This process holds the limits, so it is not to wait for a processor behind all that the
    // program starts. Only now, as the program takes over the class of a caller that runs behind
    // others. No wall rests on it.
    const high = 0x80;
    _ = system.SetPriorityClass(system.own_process, high);
    var watch: Watch = .{ .job = held, .hold = .{ .job = held }, .process = process, .channel = channel, .limits = order.limits orelse .{}, .until = until };
    teller(.standing);
    watch.run();
}

/// The folders given, and of this start's own the program's home and the folder of this helper,
/// which has to run inside once.
fn specify(arena: Allocator, order: wire.Order, self: []const u8) ![]const u8 {
    var written: std.ArrayList([]const u8) = .empty;
    var read: std.ArrayList([]const u8) = .empty;
    try written.append(arena, try policy.named(arena, try arena.print("{s}\\home", .{order.base})));
    for (order.folders) |folder| try (if (folder.access == .write) &written else &read).append(arena, try policy.named(arena, folder.path));
    try read.append(arena, try policy.named(arena, std.Io.Dir.path.dirname(self) orelse self));
    return policy.encode(arena, .{ .read_write = written.items, .read_only = read.items });
}

/// Starts this helper once more, behind the walls, to try what each has to refuse.
fn prove(arena: Allocator, order: wire.Order, how: How, self: []const u8) !void {
    // Refused here too, being refused it inside would prove nothing.
    const outside = system.CreateFileW(try wide(arena, try arena.print("{s}\\outside", .{order.base})), 0x80000000, 7, null, 3, 0, null);
    if (outside == system.invalid) failed("a file outside, to prove the walls by");
    _ = system.CloseHandle(outside);
    const port = listen();
    if (!inside.reached(port)) refuse("a port outside, to prove the walls by", 0);

    const job: Job = .make(.{});
    const arguments = try inside.arguments(arena, self, order.base, order.program, port);
    const process = start(try wide(arena, self), try command_line.of(arena, arguments), how, job.handle, "a start behind the walls");
    const milliseconds_most = 30_000;
    if (system.WaitForSingleObject(process, milliseconds_most) != 0) refuse("proof: no answer from inside", 0);
    var status: u32 = 0;
    if (system.GetExitCodeProcess(process, &status) == 0) failed("proof: the answer from inside");
    const found = inside.Found.of(status) orelse refuse("proof: the process inside ended by itself", status);
    switch (found.what) {
        .all_stands => {},
        .program_missing => refuse(wire.program_step, found.code),
        .read_outside => refuse("proof: a file outside was read", 0),
        .made_outside => refuse("proof: a file was made in no folder given", 0),
        .network_reached => refuse("proof: the network was reached", 0),
        .untried, _ => refuse("proof: not all was tried inside", 0),
    }
    // So the job of the program ends all that is in it.
    if (!job.end()) {
        teller(.{ .refused = .{ .step = "proof: that all inside has ended", .code = 0 } });
        teller(.not_shown);
        system.ExitProcess(refused_status);
    }
    _ = system.CloseHandle(job.handle);
}

/// A port of this machine that takes connections, for as long as this process runs.
fn listen() u16 {
    var about: [512]u8 = undefined;
    if (system.WSAStartup(0x0202, &about) != 0) refuse("the network's own calls", 0);
    const socket = system.socket(2, 1, 6);
    var at: system.Address = .{ .port = 0 };
    var size: i32 = @sizeOf(system.Address);
    if (socket == system.no_socket or system.bind(socket, &at, size) != 0 or system.listen(socket, 8) != 0 or system.getsockname(socket, &at, &size) != 0)
        refuse("a port outside, to prove the walls by", @bitCast(system.WSAGetLastError()));
    return std.mem.bigToNative(u16, at.port);
}

const How = struct { walls: system.Handle, cwd: [:0]const u16, variables: [:0]const u16, streams: [3]system.Handle };

/// Starts `program` behind the walls and in `job`. It is started suspended and put into the job
/// before it runs: a job named in the call itself is passed over behind the walls.
fn start(program: [:0]const u16, line: [:0]u16, how: How, job: system.Handle, step: []const u8) system.Handle {
    // One that is in the list twice is refused.
    var inherited: [3]system.Handle = undefined;
    var count: usize = 0;
    for (how.streams) |stream| {
        if (std.mem.findScalar(system.Handle, inherited[0..count], stream) != null) continue;
        if (system.SetHandleInformation(stream, 1, 1) == 0) failed("the program's streams");
        inherited[count] = stream;
        count += 1;
    }
    var storage: [1024]u8 align(16) = undefined;
    var size: usize = storage.len;
    if (system.InitializeProcThreadAttributeList(&storage, 2, 0, &size) == 0) failed(step);
    defer system.DeleteProcThreadAttributeList(&storage);
    if (system.UpdateProcThreadAttribute(&storage, 0, system.attribute.handles, &inherited, count * @sizeOf(system.Handle), null, null) == 0) failed(step);
    if (!system.giveWalls(&storage, &how.walls)) failed(step);

    const startup: system.StartupEx = .of(how.streams, &storage);
    const flags = system.flags.suspended | system.flags.unicode_environment | system.flags.extended_startup | system.flags.no_window;
    var process: system.ProcessInformation = undefined;
    if (system.CreateProcessW(program, line, null, null, 1, flags, how.variables.ptr, how.cwd, &startup, &process) == 0) failed(step);
    // Until it is in the job nothing would end it with this process.
    if (system.AssignProcessToJobObject(job, process.process) == 0) {
        const code = system.GetLastError();
        _ = system.TerminateProcess(process.process, ended_status);
        refuse("job, which holds all that runs inside", code);
    }
    if (system.ResumeThread(process.thread) == std.math.maxInt(u32)) failed(step);
    _ = system.CloseHandle(process.thread);
    return process.process;
}

fn openNul() system.Handle {
    const nul = system.CreateFileW(std.unicode.utf8ToUtf16LeStringLiteral("NUL"), 0xc0000000, 7, null, 3, 0, null);
    if (nul == system.invalid) failed("no streams");
    return nul;
}

/// The streams this process was given, which are the program's.
fn ownStreams() [3]system.Handle {
    var streams: [3]system.Handle = undefined;
    for (&streams, [_]i32{ -10, -11, -12 }) |*stream, which| {
        const given = system.GetStdHandle(@bitCast(which));
        stream.* = if (given == null or given.? == system.invalid) openNul() else given.?;
    }
    return streams;
}

/// All that runs behind the walls of one start.
const Job = struct {
    handle: system.Handle,
    /// Says that memory was refused.
    port: system.Handle,
    /// How long there is a wait for an answer that the system refuses.
    patience: u64 = 5000 * units_in_millisecond,

    fn make(limits: wire.Order.Limits) Job {
        const step = "job, which holds all that runs inside";
        const handle = system.CreateJobObjectW(null, null) orelse failed(step);
        var given = std.mem.zeroes(system.ExtendedLimits);
        given.flags = system.job.ends_on_close;
        if (limits.processes) |most| {
            given.flags |= system.job.processes;
            given.processes = most;
        }
        if (limits.memory) |most| {
            given.flags |= system.job.memory;
            given.job_memory = std.math.cast(usize, most) orelse std.math.maxInt(usize);
        }
        if (system.SetInformationJobObject(handle, system.job.extended, &given, @sizeOf(system.ExtendedLimits)) == 0) failed(step);
        if (limits.processor) |share| {
            // From hundredths of one processor to ten thousandths of all.
            const wanted = @as(u64, share) * 100 / @max(1, system.GetActiveProcessorCount(0xffff));
            const rate: system.Share = .{ .rate = @intCast(std.math.clamp(wanted, 1, 10_000)) };
            if (system.SetInformationJobObject(handle, system.job.share, &rate, @sizeOf(system.Share)) == 0) failed("job, for the share of the processors");
        }
        const port = system.CreateIoCompletionPort(system.invalid, null, 0, 1) orelse failed(step);
        const heard: system.Port = .{ .key = null, .port = port };
        if (system.SetInformationJobObject(handle, system.job.port, &heard, @sizeOf(system.Port)) == 0) failed(step);
        return .{ .handle = handle, .port = port };
    }

    /// What all inside has taken, and how many it is. Null where the system did not say.
    fn counted(job: Job) ?system.Accounting {
        var count: system.Accounting = undefined;
        return if (system.QueryInformationJobObject(job.handle, system.job.accounting, &count, @sizeOf(system.Accounting), null) != 0) count else null;
    }

    /// Whether memory was refused since it was last asked.
    fn wantedMemory(job: Job) bool {
        var message: u32 = 0;
        var key: usize = 0;
        var process: ?*anyopaque = null;
        var refused = false;
        while (system.GetQueuedCompletionStatus(job.port, &message, &key, &process, 0) != 0) refused = refused or message == system.job.memory_refused;
        return refused;
    }

    /// Ends all inside, and returns once none is left. False where the system gave no count of what
    /// is left for as long as `patience`.
    ///
    /// There is no such bound for one that does not end though it was told to. The count leaves out
    /// nothing that is inside, so what it says is there is there, held in a call to the system: to
    /// return before it is gone would be to say of something that runs that it has ended. Who will
    /// not wait for it cancels the wait on the caller's side.
    fn end(job: Job) bool {
        var refused: Refused = .{};
        while (true) : (system.Sleep(1)) {
            // Each time, for one that was being started as the last one went out.
            _ = system.TerminateJobObject(job.handle, ended_status);
            const count = job.counted() orelse {
                if (refused.isOver(job.patience)) return false;
                continue;
            };
            if (count.active == 0) return true;
            refused = .{};
        }
    }

    /// The numbers of all inside, null where the system did not say.
    fn list(job: Job, gpa: Allocator) ?[]usize {
        var most: usize = 64;
        while (most < 1 << 20) : (most *= 4) {
            // JOBOBJECT_BASIC_PROCESS_ID_LIST: how many there are, how many are listed, and these.
            const words = gpa.alloc(usize, 1 + most) catch return null;
            defer gpa.free(words);
            const bytes = std.mem.sliceAsBytes(words);
            if (system.QueryInformationJobObject(job.handle, system.job.list, bytes.ptr, @intCast(bytes.len), null) == 0) {
                const more = 234;
                if (system.GetLastError() == more) continue;
                return null;
            }
            const all = std.mem.readInt(u32, bytes[0..4], .little);
            const listed = std.mem.readInt(u32, bytes[4..8], .little);
            if (listed < all) continue;
            const first = 8 / @sizeOf(usize);
            return gpa.dupe(usize, words[first..][0..listed]) catch null;
        }
        return null;
    }
};

/// Since when something was tried that is not done yet.
const Refused = struct {
    since: ?u64 = null,

    fn isOver(refused: *Refused, patience: u64) bool {
        const time = now();
        if (refused.since == null) refused.since = time;
        return time - refused.since.? >= patience;
    }
};

/// What is stopped of all inside, for a pause: threads, as one can be put into a process whose
/// others are stopped already.
const Hold = struct {
    job: Job,
    stopped: std.ArrayList(Stopped) = .empty,
    /// How many looks in a row found nothing to do.
    quiet: usize = 0,
    refused: Refused = .{},
    /// Since when each that does not rest has waited in a call, and done nothing.
    waiting: ?u64 = null,

    /// Open for as long as it is stopped, so neither its number nor that of its process is
    /// another's meanwhile.
    const Stopped = struct {
        number: u32,
        process: u32 = 0,
        handle: system.Handle,
        /// Whether the system has shown that it runs none of the program any more. To be told to
        /// stop is not yet to have stopped.
        shown: bool = false,
        /// How many cycles of a processor it had had at the last look.
        cycles: u64 = 0,

        /// The system reads what a thread left off at only once it runs none of its own code. It
        /// may still be in a call, and `isAtRest` sees to that. One that has ended is not asked of.
        fn show(thread: *Stopped) bool {
            thread.shown = thread.shown or system.isLeftOff(thread.handle) or thread.hasEnded();
            return thread.shown;
        }

        /// Whether it had a processor since this was asked last, or may have had: the system does
        /// not say.
        fn hasMoved(thread: *Stopped) bool {
            const before = thread.cycles;
            return system.QueryThreadCycleTime(thread.handle, &thread.cycles) == 0 or thread.cycles != before;
        }

        fn hasEnded(thread: Stopped) bool {
            return system.WaitForSingleObject(thread.handle, 0) == 0;
        }
    };

    const gpa = std.heap.page_allocator;

    /// What came of a try to have all inside stopped, or go on.
    const Outcome = enum {
        /// There is more to do.
        unfinished,
        done,
        /// One that the job lists was not to be stopped, or to go on, for as long as `patience`.
        not_shown,
    };

    const Error = error{ NoList, OutOfMemory };

    /// Stops all inside. A thread at rest makes no other, so it is `done` once two looks in a row
    /// found none that is new and all at rest: two, as the last of them may have made another just
    /// before, after the system's list was made.
    fn stop(hold: *Hold) Outcome {
        const began = now();
        // Not for ever: the limits of one that starts others as fast are seen to in between.
        while (true) {
            // Once without a list may be for want of memory, and is no reason to end a program.
            const look = hold.stopNew() catch Look{ .some = false, .refused = true };
            const rests = !look.some and !look.refused and hold.isAtRest();
            hold.quiet = if (rests) hold.quiet + 1 else 0;
            if (hold.quiet == 2) return .done;
            // From the first look on, whatever it is that keeps it: one that is not to be stopped, or
            // is still at work in a call, or new ones each time.
            if (hold.refused.isOver(hold.job.patience)) return .not_shown;
            if (!look.some or now() - began >= limits_step) return .unfinished;
        }
    }

    /// Whether none of those told to stop does anything any more. One in a call goes on with it,
    /// with what it writes and with the thread or the process it makes. One that waits there, as
    /// the read of an empty pipe does, may stay for ever, and is taken for at rest after a while
    /// without a cycle of a processor. That call can still end, and then does what it was asked
    /// to, but nothing of the program runs after it. One the system says nothing of does not rest.
    fn isAtRest(hold: *Hold) bool {
        var threads = Threads.take(gpa) orelse return false;
        defer threads.deinit(gpa);
        var some_wait = false;
        var some_move = false;
        for (hold.stopped.items) |*thread| {
            const unknown: Threads.State = if (thread.hasEnded()) .rests else .runs;
            switch (threads.of(thread.process, thread.number) orelse unknown) {
                .rests => {},
                .waits => {
                    some_wait = true;
                    some_move = thread.hasMoved() or some_move;
                },
                .runs => some_move = true,
            }
        }
        const time = now();
        if (some_move or !some_wait) hold.waiting = null;
        if (some_move) return false;
        if (!some_wait) return true;
        if (hold.waiting == null) hold.waiting = time;
        const held_most = 200 * units_in_millisecond;
        return time - hold.waiting.? >= held_most;
    }

    /// What a look for threads that are not stopped yet found: whether there were some, and are
    /// stopped now, and whether one was not to be stopped. That one may have ended meanwhile, and
    /// then the next look finds it gone. Else it still runs: a program can have the system refuse
    /// everybody a thread of its own.
    const Look = struct { some: bool, refused: bool };

    fn stopNew(hold: *Hold) Error!Look {
        var refused = false;
        const first_new = hold.stopped.items.len;
        // Only those that are known to be inside and stopped stay.
        var kept = first_new;
        defer hold.stopped.shrinkRetainingCapacity(kept);
        errdefer for (hold.stopped.items[kept..]) |thread| {
            _ = system.CloseHandle(thread.handle);
        };
        try hold.openNew(&refused);
        // Asked again now that they are open: a number read before may have been given anew.
        var inside_now = try hold.processes();
        defer inside_now.deinit(gpa);
        for (hold.stopped.items[first_new..]) |*new| {
            new.process = system.GetProcessIdOfThread(new.handle);
            const thread = new.*;
            const is_inside = inside_now.contains(thread.process);
            if (is_inside and system.SuspendThread(thread.handle) != system.no_count) {
                hold.stopped.items[kept] = thread;
                kept += 1;
            } else {
                _ = system.CloseHandle(thread.handle);
                refused = refused or is_inside;
            }
        }
        // All were told to stop before any is waited for.
        for (hold.stopped.items[0..kept]) |*thread| refused = !thread.show() or refused;
        return .{ .some = kept != first_new, .refused = refused };
    }

    /// The numbers of all processes inside, to be asked for each thread of the machine.
    fn processes(hold: *Hold) Error!std.AutoHashMapUnmanaged(usize, void) {
        const listed = hold.job.list(gpa) orelse return error.NoList;
        defer gpa.free(listed);
        var numbers: std.AutoHashMapUnmanaged(usize, void) = .empty;
        errdefer numbers.deinit(gpa);
        for (listed) |number| try numbers.put(gpa, number, {});
        return numbers;
    }

    /// Opens each thread inside that is not stopped yet, after those that are.
    fn openNew(hold: *Hold, refused: *bool) Error!void {
        var threads = Threads.take(gpa) orelse return error.NoList;
        defer threads.deinit(gpa);
        // After the threads, so that the process of each that is inside is among them.
        var inside_now = try hold.processes();
        defer inside_now.deinit(gpa);
        var stopped: std.AutoHashMapUnmanaged(u32, void) = .empty;
        defer stopped.deinit(gpa);
        for (hold.stopped.items) |thread| try stopped.put(gpa, thread.number, {});
        var each = threads.iterator();
        while (each.next()) |thread| {
            if (!inside_now.contains(thread.process) or stopped.contains(thread.number)) continue;
            try hold.stopped.ensureUnusedCapacity(gpa, 1);
            const to_stop_to_read_to_ask_and_to_wait_for = 0x0002 | 0x0008 | 0x0800 | 0x0010_0000;
            if (system.OpenThread(to_stop_to_read_to_ask_and_to_wait_for, 0, thread.number)) |handle|
                hold.stopped.appendAssumeCapacity(.{ .number = thread.number, .handle = handle })
            else
                refused.* = true;
        }
    }

    /// Has each thread that was stopped go on, once: what the program stopped itself stays so.
    fn goOn(hold: *Hold) Outcome {
        hold.quiet = 0;
        hold.waiting = null;
        var at: usize = 0;
        while (at < hold.stopped.items.len) {
            const thread = hold.stopped.items[at];
            // One that has ended goes on no more.
            if (system.ResumeThread(thread.handle) == system.no_count and !thread.hasEnded()) {
                at += 1;
                continue;
            }
            _ = system.CloseHandle(thread.handle);
            _ = hold.stopped.swapRemove(at);
        }
        if (hold.stopped.items.len == 0) return .done;
        return if (hold.refused.isOver(hold.job.patience)) .not_shown else .unfinished;
    }
};

/// What the helper waits on once the program runs.
const Watch = struct {
    job: Job,
    process: system.Handle,
    channel: pipe.End,
    limits: wire.Order.Limits,
    until: ?u64,
    hold: Hold,
    /// How many wait to hear that nothing runs any more, and how many that all goes on.
    pausing: usize = 0,
    resuming: usize = 0,
    /// Since when nothing runs. The time stands still with it.
    paused: ?u64 = null,
    /// Since when the system has not said what was taken.
    uncounted: Refused = .{},

    fn run(watch: *Watch) noreturn {
        var byte: [1]u8 = undefined;
        var asked = pipe.One.make() orelse refuse("word of what is asked", system.GetLastError());
        while (true) {
            asked.overlapped = .{ .event = asked.overlapped.event };
            const under_way = 997;
            // Else the caller has closed its end already, or has ended.
            if (system.ReadFile(watch.channel, &byte, byte.len, null, &asked.overlapped) == 0 and system.GetLastError() != under_way) watch.finish(null, null);
            watch.wait(asked.overlapped.event.?);
            if (asked.moved(watch.channel) != 1) watch.finish(null, null);
            switch (std.enums.fromInt(wire.Ask, byte[0]) orelse continue) {
                .pause => watch.pause(),
                .unpause => watch.unpause(),
                .end => watch.finish(null, null),
            }
        }
    }

    /// Until `asked` is set. The end of the program and each limit are seen to meanwhile.
    fn wait(watch: *Watch, asked: system.Handle) void {
        while (true) {
            const milliseconds: u32 = if (watch.look()) |span| @intCast(@min(span / units_in_millisecond + 1, 1 << 30)) else std.math.maxInt(u32);
            const waiting = [_]system.Handle{ watch.process, asked };
            const which = system.WaitForMultipleObjects(waiting.len, &waiting, 0, milliseconds);
            if (which == 0) {
                var status: u32 = ended_status;
                _ = system.GetExitCodeProcess(watch.process, &status);
                // One that was refused memory mostly ends by itself before it is ended for it.
                const limit: ?wire.Word.Limit = if (status != 0 and watch.job.wantedMemory()) .memory else null;
                watch.finish(status, limit);
            }
            // A limit nobody can see to any more is not one to run on under.
            if (watch.passed() catch watch.finish(null, null)) |limit| watch.finish(null, limit);
            if (which == 1) return;
            watch.settle();
        }
    }

    /// How long until the next look, null where there is nothing to look at.
    fn look(watch: Watch) ?u64 {
        if (watch.pausing != 0 or watch.resuming != 0) return units_in_millisecond;
        if (watch.paused != null) return null;
        const counted = watch.limits.memory != null or watch.limits.processor_microseconds != null;
        const left = (watch.until orelse return if (counted) limits_step else null) -| now();
        return if (counted) @min(left, limits_step) else left;
    }

    /// The limit that is passed, if one is. The system refuses more processes and more memory by
    /// itself: a program goes on with fewer of the first, and is ended for the second. `NotCounted`
    /// where the system has not said what was taken for as long as `job.patience`: once alone may
    /// be for want of memory, and is no reason to end a program.
    fn passed(watch: *Watch) error{NotCounted}!?wire.Word.Limit {
        if (watch.paused != null) {
            watch.uncounted = .{};
            return null;
        }
        if (watch.until) |end| if (now() >= end) return .time;
        if (watch.limits.memory != null and watch.job.wantedMemory()) return .memory;
        if (watch.limits.processor_microseconds) |most| {
            const taken = watch.job.counted() orelse return if (watch.uncounted.isOver(watch.job.patience)) error.NotCounted else null;
            watch.uncounted = .{};
            if (@as(u64, @intCast(taken.user + taken.kernel)) / units_in_microsecond >= most) return .processor_time;
        }
        return null;
    }

    /// Ends all that is left, says for which limit if it was one, and ends as the program did.
    fn finish(watch: *Watch, status: ?u32, over: ?wire.Word.Limit) noreturn {
        const shown = watch.job.end();
        if (over) |limit| teller(.{ .over = limit });
        if (!shown) teller(.not_shown);
        system.ExitProcess(status orelse ended_status);
    }

    /// Stops all inside, and answers once nothing runs, or that this could not be shown.
    fn pause(watch: *Watch) void {
        if (watch.paused != null) return teller(.paused);
        // One that nobody waits for any more.
        answer(&watch.resuming, .unpaused);
        if (watch.pausing == 0) watch.hold.refused = .{};
        watch.pausing += 1;
        watch.settle();
    }

    fn unpause(watch: *Watch) void {
        // One that nobody waits for any more.
        answer(&watch.pausing, .paused);
        if (watch.paused) |since| if (watch.until) |*until| {
            until.* +|= now() - since;
        };
        watch.paused = null;
        if (watch.resuming == 0) watch.hold.refused = .{};
        watch.resuming += 1;
        watch.settle();
    }

    /// Stops what still runs of a program that is to pause, or has go on what is still stopped of
    /// one that is to go on, and answers once that is done, or cannot be shown to be. The time
    /// stands still only for a pause that is whole.
    fn settle(watch: *Watch) void {
        if (watch.pausing != 0) switch (watch.hold.stop()) {
            .unfinished => {},
            .done => {
                watch.paused = now();
                answer(&watch.pausing, .paused);
            },
            .not_shown => answer(&watch.pausing, .pause_not_shown),
        } else if (watch.resuming != 0) switch (watch.hold.goOn()) {
            .unfinished => {},
            .done => answer(&watch.resuming, .unpaused),
            .not_shown => answer(&watch.resuming, .unpause_not_shown),
        };
    }

    fn answer(waiting: *usize, word: wire.Word) void {
        while (waiting.* != 0) : (waiting.* -= 1) teller(word);
    }
};

/// Where this helper is.
fn ownPath(arena: Allocator) ![]const u8 {
    var path: [32 << 10]u16 = undefined;
    const length = system.GetModuleFileNameW(null, &path, path.len);
    if (length == 0 or length == path.len) failed("the helper's own path");
    return std.unicode.wtf16LeToWtf8Alloc(arena, path[0..length]);
}

/// The variables given, and before them those of this package's own that were not.
fn variablesOf(arena: Allocator, order: wire.Order) ![:0]const u16 {
    var buffer: [system.path_most]u16 = undefined;
    const length = system.GetSystemWindowsDirectoryW(&buffer, buffer.len);
    if (length == 0 or length >= buffer.len) failed("the system's own folder");
    const root = try std.unicode.wtf16LeToWtf8Alloc(arena, buffer[0..length]);
    const home = try arena.print("{s}\\home", .{order.base});
    var all: std.process.Environ.Map = .init(arena);
    for ([_][2][]const u8{
        .{ "SystemRoot", root },
        .{ "windir", root },
        .{ "SystemDrive", root[0..2] },
        .{ "ComSpec", try arena.print("{s}\\System32\\cmd.exe", .{root}) },
        .{ "PATH", try arena.print("{0s}\\System32;{0s};{0s}\\System32\\Wbem;{0s}\\System32\\WindowsPowerShell\\v1.0", .{root}) },
        .{ "PATHEXT", ".COM;.EXE;.BAT;.CMD" },
        .{ "OS", "Windows_NT" },
        .{ "TEMP", home },
        .{ "TMP", home },
        .{ "USERPROFILE", home },
        .{ "APPDATA", home },
        .{ "LOCALAPPDATA", home },
    }) |own| try all.put(own[0], own[1]);
    // A name in any case is the same one.
    for (order.environ) |given| try all.put(given.name, given.value);
    return (try all.createWindowsBlock(arena, .{})).slice;
}

const units_in_microsecond = 10;
const units_in_millisecond = 1000 * units_in_microsecond;
/// How long the limits are not looked at, at the most.
const limits_step = 25 * units_in_millisecond;

/// In units of 100 ns. It stands still while the machine sleeps, as on the other systems.
fn now() u64 {
    var time: u64 = 0;
    _ = system.QueryUnbiasedInterruptTime(&time);
    return time;
}

/// For the tests below: a job that holds one process, which waits for a minute.
const Held = struct {
    job: Job,
    process: aegis.own.OwnedIo(std.process.Child, end),

    fn end(process: *std.process.Child, io: std.Io) void {
        process.kill(io);
    }

    fn make() !Held {
        const nobody = struct {
            fn tell(_: wire.Word) void {}
        };
        teller = &nobody.tell;
        const job: Job = .make(.{});
        var process = try std.process.spawn(std.testing.io, .{ .argv = &.{ "ping.exe", "-n", "60", "127.0.0.1" }, .stdin = .ignore, .stdout = .ignore });
        errdefer process.kill(std.testing.io);
        try std.testing.expect(system.AssignProcessToJobObject(job.handle, process.id.?) != 0);
        return .{ .job = job, .process = .init(process) };
    }

    fn deinit(held: *Held) void {
        held.process.deinit(std.testing.io);
        _ = system.CloseHandle(held.job.handle);
    }

    /// The same, by a handle that has the right to `access` alone.
    fn only(handle: system.Handle, access: u32) !system.Handle {
        var other: system.Handle = undefined;
        try std.testing.expect(system.DuplicateHandle(system.own_process, handle, system.own_process, &other, access, 0, 0) != 0);
        return other;
    }
};

test "an end whose count the system refuses is not shown, and a limit it is refused for is not taken for kept" {
    var held: Held = try .make();
    defer held.deinit();
    const to_end = 0x8;
    var job = held.job;
    job.handle = try Held.only(held.job.handle, to_end);
    defer _ = system.CloseHandle(job.handle);
    job.patience = 100 * units_in_millisecond;
    var watch: Watch = .{ .job = job, .hold = .{ .job = job }, .process = held.process.borrow().id.?, .channel = undefined, .limits = .{ .processor_microseconds = 1 << 40 }, .until = null };
    // Once is not for long enough.
    try std.testing.expectEqual(null, try watch.passed());
    system.Sleep(150);
    try std.testing.expectError(error.NotCounted, watch.passed());
    try std.testing.expectEqual(1, held.job.counted().?.active);
    // Nor does a pause end the program for want of a list.
    var hold: Hold = .{ .job = job };
    defer hold.stopped.deinit(Hold.gpa);
    try std.testing.expectEqual(.unfinished, hold.stop());
    system.Sleep(150);
    try std.testing.expectEqual(.not_shown, hold.stop());
    try std.testing.expectEqual(1, held.job.counted().?.active);
    try std.testing.expect(!job.end());
    // It was ended all the same, and who may count sees it.
    try std.testing.expect(held.job.end());
}

test "a pause that still finds others to stop once its time is over is not shown" {
    var held: Held = try .make();
    defer held.deinit();
    var hold: Hold = .{ .job = held.job };
    // The first look finds the threads of the process, and by then the time is over.
    hold.job.patience = 0;
    defer hold.stopped.deinit(Hold.gpa);
    try std.testing.expectEqual(.not_shown, hold.stop());
    try std.testing.expect(hold.stopped.items.len != 0);
    try std.testing.expectEqual(.done, hold.goOn());
}

test "one that is refused to go on is told of, until it has ended" {
    var held: Held = try .make();
    defer held.deinit();
    var hold: Hold = .{ .job = held.job };
    defer hold.stopped.deinit(Hold.gpa);
    // Asked again until it is told, as `settle` does: a look may take longer than the limits are
    // left alone.
    const first = while (true) {
        const outcome = hold.stop();
        if (outcome != .unfinished) break outcome;
    };
    try std.testing.expectEqual(.done, first);
    try std.testing.expect(hold.stopped.items.len != 0);
    hold.refused = .{};
    hold.job.patience = 100 * units_in_millisecond;
    // By this one it may be waited for and no more.
    const whole = hold.stopped.items[0].handle;
    hold.stopped.items[0].handle = try Held.only(whole, 0x0010_0000);
    const last = while (true) : (system.Sleep(1)) {
        const outcome = hold.goOn();
        if (outcome != .unfinished) break outcome;
    };
    try std.testing.expectEqual(.not_shown, last);
    try std.testing.expectEqual(1, hold.stopped.items.len);
    // Told to stop once, so once is enough.
    try std.testing.expectEqual(1, system.ResumeThread(whole));
    _ = system.CloseHandle(whole);
    try std.testing.expect(held.job.end());
    // The job counts a process no longer a moment before its threads are told of as ended. Each
    // time it is asked to go on the wait begins anew.
    hold.refused = .{};
    hold.job.patience = 5000 * units_in_millisecond;
    const after = while (true) : (system.Sleep(1)) {
        const outcome = hold.goOn();
        if (outcome != .unfinished) break outcome;
    };
    try std.testing.expectEqual(.done, after);
}
