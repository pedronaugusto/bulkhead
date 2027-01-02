//! Every call of the system's that the helper makes on macOS, and the one file that makes them.
//! The helper has one thread, and starts others by `fork`. A call takes slices and names, never a
//! length beside a pointer; one that was refused gives null or false, and `lastError` says why.
const std = @import("std");
const c = std.c;
const aegis = @import("aegis");
const assert = aegis.assert;
const units = aegis.units;

pub const File = c.fd_t;
pub const Process = c.pid_t;
pub const Error = c.E;
pub const Signal = c.SIG;
pub const Flags = c.O;
/// A length of time, and what the clock reads: how long it has run.
pub const Span = units.Duration(.nanosecond, i64);
/// What was had of the processors.
pub const Work = units.Duration(.nanosecond, u64);

/// Why the last call was refused, for the calls that say so by it.
pub fn lastError() u32 {
    return @intCast(c._errno().*);
}

fn wasInterrupted() bool {
    return lastError() == @backingInt(Error.INTR);
}

// Files.

pub fn open(path: [:0]const u8, flags: Flags) ?File {
    return opened(c.open(path, flags, @as(c_uint, 0o600)));
}

fn opened(file: c_int) ?File {
    return if (file < 0) null else file;
}

pub fn close(file: File) void {
    // The number is free again whatever it says.
    _ = c.close(file);
}

/// Has `file` close as a program begins.
pub fn closeOnStart(file: File) bool {
    return c.fcntl(file, c.F.SETFD, @as(c_int, c.FD_CLOEXEC)) == 0;
}

/// How many bytes came, 0 at the end.
pub fn read(file: File, into: []u8) ?usize {
    while (true) {
        const got = c.read(file, into.ptr, into.len);
        if (got >= 0) return @intCast(got);
        if (!wasInterrupted()) return null;
    }
}

/// How many bytes went.
pub fn write(file: File, bytes: []const u8) ?usize {
    while (true) {
        const put = c.write(file, bytes.ptr, bytes.len);
        if (put >= 0) return @intCast(put);
        if (!wasInterrupted()) return null;
    }
}

/// A pipe: what is written to the second is read from the first.
pub fn pipe() ?[2]File {
    var ends: [2]File = undefined;
    return if (c.pipe(&ends) == 0) ends else null;
}

/// Two ends of which each is read from what is written to the other.
pub fn channel() ?[2]File {
    var ends: [2]File = undefined;
    return if (c.socketpair(c.AF.UNIX, c.SOCK.STREAM, 0, &ends) == 0) ends else null;
}

pub const path_most = c.PATH_MAX;

/// Where the links at `path` lead.
pub fn follow(path: [:0]const u8, buffer: *[path_most]u8) ?[:0]const u8 {
    return std.mem.span(c.realpath(path, buffer) orelse return null);
}

/// Where the link at `path` itself leads.
pub fn readLink(path: [:0]const u8, buffer: []u8) ?[]const u8 {
    const length = c.readlink(path, buffer.ptr, buffer.len);
    return if (length < 0) null else buffer[0..@intCast(length)];
}

/// The file this process was started from.
pub fn ownPath(buffer: *[path_most]u8) ?[:0]const u8 {
    var length: u32 = buffer.len;
    if (c._NSGetExecutablePath(buffer, &length) != 0) return null;
    const end = std.mem.findScalar(u8, buffer, 0) orelse return null;
    return buffer[0..end :0];
}

pub fn enterFolder(path: [:0]const u8) bool {
    return c.chdir(path) == 0;
}

/// Why the file at `path` cannot be run here, as the system answers, and null where it can.
pub fn whyNotRun(path: [:0]const u8) ?u32 {
    var stat: c.Stat = undefined;
    if (c.fstatat(c.AT.FDCWD, path, &stat, 0) != 0) return lastError();
    // To pass through a folder is a right of the same name.
    if (c.S.ISDIR(stat.mode)) return @backingInt(Error.ACCES);
    return if (c.access(path, c.X_OK) != 0) lastError() else null;
}

/// Whether this process has a variable called `name`.
pub fn hasVariable(name: [:0]const u8) bool {
    return c.getenv(name) != null;
}

// Processes.

pub fn ownProcess() Process {
    return c.getpid();
}

pub fn exit(status: c_int) noreturn {
    c._exit(status);
}

/// Another process as this one is, by whose number it is known here. 0 in the new one.
pub fn fork() ?Process {
    const process = c.fork();
    return if (process < 0) null else process;
}

/// Leaves the terminal and the group this process was started in.
pub fn newSession() void {
    // Refused only to one that leads a group, which has none of its caller's.
    _ = c.setsid();
}

/// `TIOCSCTTY` of <sys/ttycom.h>, which std has for other systems alone.
const take_terminal: c_int = 0x20007461;

/// Gives the terminal this process reads from, which no session has, to the session it leads.
pub fn takeTerminal() bool {
    return c.ioctl(0, take_terminal, @as(c_int, 0)) == 0;
}

/// `TIOCFLUSH` of the same, and what it takes for all that was written and not read.
const throw_away: c_int = @bitCast(@as(u32, 0x80047410));
const written: c_int = 2;

/// Throws away what was written on the terminal this process reads from and was not read yet.
pub fn throwAwayOutput() void {
    _ = c.ioctl(0, throw_away, &written);
}

/// Sends what this process says of its errors nowhere.
pub fn silence() bool {
    const nowhere = open("/dev/null", .{ .ACCMODE = .WRONLY }) orelse return false;
    defer close(nowhere);
    return c.dup2(nowhere, 2) == 2;
}

/// Where the file this process reads from is.
pub fn inputPath(buffer: *[path_most]u8) ?[:0]const u8 {
    return if (c.fcntl(0, c.F.GETPATH, buffer) == 0) std.mem.sliceTo(@as([*:0]u8, @ptrCast(buffer)), 0) else null; // safe: the system ends what it writes with a zero
}

/// The program at `path` in this process's place. Returns only where that was refused.
pub fn become(path: [:0]const u8, argv: [:null]const ?[*:0]const u8, environ: [:null]const ?[*:0]const u8) void {
    _ = c.execve(path, argv.ptr, environ.ptr);
}

/// The same, with its three streams and no other file, whoever left one open. Gives why it was
/// refused.
pub fn becomeWithStreams(path: [:0]const u8, argv: [:null]const ?[*:0]const u8, environ: [:null]const ?[*:0]const u8) u32 {
    var attributes: c.posix_spawnattr_t = undefined;
    var files: c.posix_spawn_file_actions_t = undefined;
    for ([_]c_int{
        c.posix_spawnattr_init(&attributes),
        c.posix_spawnattr_setflags(&attributes, .{ .SETEXEC = true, .CLOEXEC_DEFAULT = true }),
        c.posix_spawn_file_actions_init(&files),
        c.posix_spawn_file_actions_addinherit_np(&files, 0),
        c.posix_spawn_file_actions_addinherit_np(&files, 1),
        c.posix_spawn_file_actions_addinherit_np(&files, 2),
    }) |failed| if (failed != 0) return @intCast(failed);
    var same: Process = undefined;
    return @intCast(c.posix_spawn(&same, path, &files, &attributes, argv.ptr, environ.ptr));
}

/// Whom a signal goes to.
pub const To = union(enum) {
    one: Process,
    /// The group whose first process it is.
    group: Process,
};

pub fn send(signal: Signal, to: To) void {
    // One that has ended takes none, and is found to have.
    _ = c.kill(switch (to) {
        .one => |process| one: {
            // 0 and less are groups, and one of them is everybody.
            assert.invariant(process > 0, "a signal to one process names one");
            break :one process;
        },
        .group => |process| group: {
            assert.invariant(process > 1, "a signal to a group names its first process");
            break :group -process;
        },
    }, signal);
}

/// How `process`, a child of this one, ended: waits for it. Null where it is none to wait for.
pub fn waitFor(process: Process) ?c_int {
    var status: c_int = 0;
    while (true) {
        if (c.waitpid(process, &status, 0) == process) return status;
        if (!wasInterrupted()) return null;
    }
}

/// How `process`, a child of this one, ended, and null where it runs.
pub fn ended(process: Process) ?c_int {
    var status: c_int = 0;
    return if (c.waitpid(process, &status, c.W.NOHANG) == process) status else null;
}

// Signals, and what else a process waits for.

pub const signal_most = 31;

/// Has no signal do anything to this process but be told of on a queue.
pub fn ignoreSignals() void {
    const nothing: c.Sigaction = .{ .handler = .{ .handler = ignore }, .mask = std.mem.zeroes(c.sigset_t), .flags = 0 };
    for (1..signal_most + 1) |number| {
        const signal: Signal = @fromBackingInt(@intCast(number));
        if (signal != .KILL and signal != .STOP) _ = c.sigaction(signal, &nothing, null);
    }
}

fn ignore(_: Signal) callconv(.c) void {}

/// Ends this process as `signal` ends one that does nothing about it, without a dump of its own.
/// Returns where the signal is not one that ends.
pub fn endBy(signal: Signal) void {
    const none: c.rlimit = .{ .cur = 0, .max = 0 };
    _ = c.setrlimit(.CORE, &none);
    const default: c.Sigaction = .{ .handler = .{ .handler = c.SIG.DFL }, .mask = std.mem.zeroes(c.sigset_t), .flags = 0 };
    if (signal != .KILL) _ = c.sigaction(signal, &default, null);
    _ = c.kill(c.getpid(), signal);
}

/// What can be waited for, all on one queue.
pub const Event = union(enum) {
    signal: Signal,
    /// The end of a process.
    end: Process,
    /// Something to read, or the end of it.
    some: File,
};

pub const Queue = struct {
    file: File,

    pub fn open() ?Queue {
        return .{ .file = opened(c.kqueue()) orelse return null };
    }

    /// Whether `event` will be told of. Not the end of a process that has ended.
    pub fn add(queue: Queue, event: Event) bool {
        const what: usize, const filter: i16, const of: u32 = switch (event) {
            .signal => |signal| .{ @backingInt(signal), c.EVFILT.SIGNAL, 0 },
            .end => |process| .{ @intCast(process), c.EVFILT.PROC, c.NOTE.EXIT },
            .some => |file| .{ @intCast(file), c.EVFILT.READ, 0 },
        };
        const change = [_]c.Kevent{.{ .ident = what, .filter = filter, .flags = c.EV.ADD, .fflags = of, .data = 0, .udata = 0 }};
        var none: [1]c.Kevent = undefined;
        return c.kevent(queue.file, &change, change.len, &none, 0, null) == 0;
    }

    /// The next to come, null once `within` has passed.
    pub fn next(queue: Queue, within: ?Span) ?Event {
        const until = if (within) |span| now().saturatingAdd(span) else null;
        while (true) {
            const none: [0]c.Kevent = .{};
            var event: [1]c.Kevent = undefined;
            const span: ?c.timespec = if (until) |end| left: {
                const left = end.saturatingSub(now());
                break :left timeOf(if (left.isPositive()) left else .fromRaw(0));
            } else null;
            switch (c.kevent(queue.file, &none, none.len, &event, event.len, if (span) |*left| left else null)) {
                1 => return switch (event[0].filter) {
                    c.EVFILT.PROC => .{ .end = @intCast(event[0].ident) },
                    c.EVFILT.READ => .{ .some = @intCast(event[0].ident) },
                    else => .{ .signal = @fromBackingInt(@intCast(event[0].ident)) },
                },
                0 => return null,
                // A signal, which is on the queue.
                else => {},
            }
        }
    }
};

/// What the clock reads. It stands still while the machine sleeps.
pub fn now() Span {
    var time: c.timespec = undefined;
    _ = c.clock_gettime(.UPTIME_RAW, &time);
    const seconds: units.Duration(.second, i64) = .fromRaw(time.sec);
    return seconds.convertClamped(.nanosecond, i64, .exact).saturatingAdd(.fromRaw(time.nsec));
}

/// `span` as the system takes it: the longest there is where its seconds do not fit.
fn timeOf(span: Span) c.timespec {
    return span.toTimespec(c.timespec) catch |err| switch (err) {
        error.Overflow => .{ .sec = std.math.maxInt(@FieldType(c.timespec, "sec")), .nsec = 0 },
    };
}

pub fn nap(span: Span) void {
    const time = timeOf(span);
    _ = c.nanosleep(&time, null);
}

// The walls, and who is behind them.

/// Puts this process behind the walls `profile` describes.
pub fn enterSandbox(profile: [:0]const u8) bool {
    return sandbox_init(profile, 0, null) == 0;
}

/// Whether a datagram to this machine could be sent. To say where it would go sends none.
pub fn reachesItself() bool {
    const socket = opened(c.socket(c.AF.INET, c.SOCK.DGRAM, 0)) orelse return false;
    defer close(socket);
    const discard = 9;
    const to: c.sockaddr.in = .{ .port = std.mem.nativeToBig(u16, discard), .addr = @bitCast([4]u8{ 127, 0, 0, 1 }) };
    return c.connect(socket, @ptrCast(&to), @sizeOf(c.sockaddr.in)) == 0 or lastError() != @backingInt(Error.PERM);
}

/// Whether the walls round a process let it look up a service.
pub const Lookup = enum {
    /// It is in no sandbox, or in one that lets this name through.
    allowed,
    refused,
    /// The system does not say.
    untold,
};

const SandboxCheck = fn (process: Process, operation: ?[*:0]const u8, kind: c_int, ...) callconv(.c) c_int;
var sandbox_check: ?*const SandboxCheck = null;

/// Finds the call `mayLookUp` makes, which is exported and in no header: so it is asked for by name.
pub fn findSandboxCheck() bool {
    const default: ?*anyopaque = @ptrFromInt(@as(usize, @bitCast(@as(isize, -2))));
    sandbox_check = @ptrCast(@alignCast(c.dlsym(default, "sandbox_check")));
    return sandbox_check != null;
}

/// Whether `process` may look up the service `name`. `findSandboxCheck` has to have passed.
pub fn mayLookUp(process: Process, name: [:0]const u8) Lookup {
    const by_name_and_no_log = 2 | 0x4000_0000;
    return switch (sandbox_check.?(process, "mach-lookup", by_name_and_no_log, name.ptr)) {
        0 => .allowed,
        1 => .refused,
        else => .untold,
    };
}

/// The processes of this user, null where the system gave no whole list. Of the machine's root it is
/// everybody's: it could have started them as another user.
pub fn processes(into: []Process) ?[]const Process {
    const user = c.getuid();
    const everyone = 1;
    const of_user = 5;
    const size = into.len * @sizeOf(Process);
    const listed = if (user == 0) proc_listpids(everyone, 0, into.ptr, @intCast(size)) else proc_listpids(of_user, user, into.ptr, @intCast(size));
    if (listed <= 0 or listed == size) return null;
    return into[0 .. @as(usize, @intCast(listed)) / @sizeOf(Process)];
}

/// The threads of `process`, null where it has ended or has more.
pub fn threads(process: Process, into: []u64) ?[]const u64 {
    const its_threads = 6;
    const size = into.len * @sizeOf(u64);
    const listed = proc_pidinfo(process, its_threads, 0, into.ptr, @intCast(size));
    if (listed <= 0 or listed == size) return null;
    return into[0 .. @as(usize, @intCast(listed)) / @sizeOf(u64)];
}

pub const Run = enum(i32) { running = 1, stopped = 2, waiting = 3, uninterruptible = 4, halted = 5, _ };

/// What `thread` of `process` does, null where it has ended.
pub fn runOf(process: Process, thread: u64) ?Run {
    // `proc_threadinfo` of sys/proc_info.h.
    const About = extern struct { user: u64, system: u64, share: i32, policy: i32, run: Run, rest: [21]u32 };
    comptime std.debug.assert(@sizeOf(About) == 112);
    const of_thread = 5;
    return (recordOf(About, process, of_thread, thread) orelse return null).run;
}

pub const State = enum(u32) { stopped = 4, ended = 5, _ };

/// How `process` is, null where there is none, or no longer what it was.
pub fn stateOf(process: Process) ?State {
    return (shortOf(process) orelse return null).state;
}

/// Whose child `process` is now, null where there is none, or it has ended.
pub fn parentOf(process: Process) ?Process {
    return std.math.cast(Process, (shortOf(process) orelse return null).parent);
}

const Short = extern struct { process: u32, parent: u32, group: u32, state: State, rest: [48]u8 };

fn shortOf(process: Process) ?Short {
    comptime std.debug.assert(@sizeOf(Short) == 64);
    const short = 13;
    return recordOf(Short, process, short, 0);
}

fn recordOf(comptime Record: type, process: Process, kind: c_int, argument: u64) ?Record {
    var record: Record = undefined;
    return if (proc_pidinfo(process, kind, argument, &record, @sizeOf(Record)) == @sizeOf(Record)) record else null;
}

pub const Usage = struct {
    memory: u64,
    /// By the system's clock, and the same for as long as it runs, whatever program it becomes.
    began: u64,
    work: Work,
    /// Of the children it has waited for, and of theirs.
    children: Work,
};

/// What `process` has taken, null where it has ended and was waited for.
pub fn usageOf(process: Process) ?Usage {
    // `rusage_info_v1` of sys/resource.h. Its times are in units of the system's clock.
    const Info = extern struct {
        image: [16]u8,
        user: u64,
        system: u64,
        unused: [5]u64,
        footprint: u64,
        began: u64,
        ended: u64,
        children_user: u64,
        children_system: u64,
        rest: [4]u64,
    };
    var info: Info = undefined;
    const first_version = 1;
    if (proc_pid_rusage(process, first_version, &info) != 0) return null;
    var scale: c.mach_timebase_info_data = undefined;
    if (c.mach_timebase_info(&scale) != 0) return null;
    return .{
        .memory = info.footprint,
        .began = info.began,
        .work = workOf(info.user +| info.system, scale),
        .children = workOf(info.children_user +| info.children_system, scale),
    };
}

fn workOf(taken: u64, scale: c.mach_timebase_info_data) Work {
    return .fromRaw(std.math.lossyCast(u64, @as(u128, taken) * scale.numer / scale.denom));
}

extern "c" fn sandbox_init(profile: [*:0]const u8, flags: u64, said: ?*[*:0]u8) c_int;
extern "c" fn proc_listpids(kind: u32, of: u32, into: [*]Process, size: c_int) c_int;
extern "c" fn proc_pidinfo(process: Process, kind: c_int, argument: u64, record: *anyopaque, size: c_int) c_int;
extern "c" fn proc_pid_rusage(process: Process, version: c_int, usage: *anyopaque) c_int;
