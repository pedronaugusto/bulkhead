//! Every call of the kernel's that this package makes on Linux, and the one file that makes them:
//! the helper has one thread and no library of C's, and between a `fork` and the program's start it
//! can use nothing that takes a lock. A call takes slices and names, never a length beside a pointer,
//! and gives a `Result`, which is no number until it has been asked whether the call passed.
const std = @import("std");
const linux = std.os.linux;
const aegis = @import("aegis");
const assert = aegis.assert;
const units = aegis.units;

pub const File = linux.fd_t;
pub const Process = linux.pid_t;
pub const Error = linux.E;
pub const Signal = linux.SIG;
pub const Flags = linux.O;
/// A length of time, and what the clock reads: how long it has run.
pub const Span = units.Duration(.nanosecond, i64);

/// What a call gave.
pub const Result = enum(usize) {
    _,

    pub fn code(result: Result) Error {
        return linux.errno(@backingInt(result));
    }

    pub fn passed(result: Result) bool {
        return result.code() == .SUCCESS;
    }

    /// The number a call that passed gave.
    pub fn count(result: Result) usize {
        assert.invariant(result.passed(), "a number is asked for only of a call that passed");
        return @backingInt(result);
    }

    /// What a call that passed opened.
    pub fn file(result: Result) File {
        return @intCast(result.count());
    }

    /// The process a call that passed names, 0 where it names none.
    pub fn process(result: Result) Process {
        return @intCast(result.count());
    }

    /// A refusal the system did not give itself.
    pub fn refusal(why: Error) Result {
        return @fromBackingInt(@as(usize, @bitCast(-@as(isize, @backingInt(why)))));
    }
};

fn given(result: usize) Result {
    return @fromBackingInt(result);
}

// Files.

pub fn open(path: [:0]const u8, flags: Flags, mode: u32) Result {
    return given(linux.open(path, flags, mode));
}

/// The folder `folder` is itself, opened as one: refused where it is none.
pub fn openFolder(folder: File) Result {
    return given(linux.openat(folder, ".", .{ .PATH = true, .DIRECTORY = true, .CLOEXEC = true }, 0));
}

/// What is at `path`, to name it by: refused where any part of the path is a link.
pub fn openWithoutLinks(path: [:0]const u8) Result {
    const no_links = 0x04;
    const flags: Flags = .{ .PATH = true, .CLOEXEC = true };
    const how: extern struct { flags: u64, mode: u64, resolve: u64 } = .{ .flags = @as(u32, @bitCast(flags)), .mode = 0, .resolve = no_links };
    return given(linux.syscall4(.openat2, here, @intFromPtr(path.ptr), @intFromPtr(&how), @sizeOf(@TypeOf(how))));
}

/// The folder this process works in, as the calls that take a folder take it.
const here: usize = @bitCast(@as(isize, linux.AT.FDCWD));

pub fn close(file: File) void {
    // The number is free again whatever it says.
    _ = linux.close(file);
}

/// Has every file but the three streams close as a program begins.
pub fn closeOthersOnStart() Result {
    return given(linux.close_range(3, std.math.maxInt(File), .{ .UNSHARE = false, .CLOEXEC = true }));
}

pub fn read(file: File, into: []u8) Result {
    return given(linux.read(file, into.ptr, into.len));
}

pub fn write(file: File, bytes: []const u8) Result {
    return given(linux.write(file, bytes.ptr, bytes.len));
}

/// Where the link at `path` leads, in `buffer`.
pub fn readLink(path: [:0]const u8, buffer: []u8) Result {
    return given(linux.readlink(path, buffer.ptr, buffer.len));
}

/// Whether something is at `path`.
pub fn find(path: [:0]const u8) Result {
    return given(linux.access(path, 0));
}

pub fn mayRun(path: [:0]const u8) Result {
    return given(linux.access(path, linux.X_OK));
}

pub fn setMode(path: [:0]const u8, mode: u32) Result {
    return given(linux.chmod(path, mode));
}

pub fn makeFolder(path: [:0]const u8) Result {
    return given(linux.mkdir(path, 0o755));
}

pub fn removeFolder(path: [:0]const u8) Result {
    return given(linux.rmdir(path));
}

pub fn makeLink(to: [:0]const u8, at: [:0]const u8) Result {
    return given(linux.symlink(to, at));
}

pub fn enterFolder(path: [:0]const u8) Result {
    return given(linux.chdir(path));
}

/// A file in memory alone, called `name`.
pub fn memoryFile(name: [:0]const u8) Result {
    return given(linux.memfd_create(name, linux.MFD.CLOEXEC));
}

/// The next entries of `folder`, as `Entries` reads them. None at its end.
pub fn readFolder(folder: File, into: []align(@alignOf(linux.dirent64)) u8) Result {
    return given(linux.getdents64(folder, into.ptr, @intCast(into.len)));
}

/// The names in what `readFolder` gave.
pub const Entries = struct {
    left: []const u8,

    const length_at = @offsetOf(linux.dirent64, "reclen");
    const name_at = @offsetOf(linux.dirent64, "name");

    pub fn next(entries: *Entries) ?[]const u8 {
        if (entries.left.len == 0) return null;
        const length = std.mem.readInt(u16, entries.left[length_at..][0..2], @import("builtin").target.cpu.arch.endian());
        defer entries.left = entries.left[length..];
        return std.mem.sliceTo(entries.left[name_at..length], 0);
    }
};

/// Makes a pipe of `ends`: what is written to the second is read from the first.
pub fn pipe(ends: *[2]File) Result {
    return given(linux.pipe2(ends, .{ .CLOEXEC = true }));
}

pub const Ready = struct {
    /// There is something to read.
    some: bool,
    /// The other end is closed.
    closed: bool,
};

/// How `file` is now, without a wait.
pub fn ready(file: File) Ready {
    var polled = [_]linux.pollfd{.{ .fd = file, .events = linux.POLL.IN, .revents = 0 }};
    if (linux.poll(&polled, polled.len, 0) != polled.len) return .{ .some = false, .closed = false };
    return .{
        .some = polled[0].revents & linux.POLL.IN != 0,
        .closed = polled[0].revents & (linux.POLL.HUP | linux.POLL.ERR | linux.POLL.NVAL) != 0,
    };
}

/// Has `signal` sent to this process whenever something changes at `file`, which is open by `flags`.
pub fn signalOn(file: File, flags: Flags, signal: Signal) Result {
    // By the call that takes a kind too: std has the number of the plain one for the one that only
    // asks who is told, which passes and changes nothing.
    const told: linux.f_owner_ex = .{ .type = .PID, .pid = linux.getpid() };
    var last = given(linux.fcntl(file, linux.F.SETOWN_EX, @intFromPtr(&told)));
    if (last.passed()) last = given(linux.fcntl(file, linux.F.SETSIG, @backingInt(signal)));
    if (last.passed()) last = given(linux.fcntl(file, linux.F.SETFL, @as(u32, @bitCast(flags))));
    return last;
}

// The walls.

/// The kinds of namespace, to be given together.
pub const clone = struct {
    pub const user = linux.CLONE.NEWUSER;
    pub const mounts = linux.CLONE.NEWNS;
    pub const processes = linux.CLONE.NEWPID;
    pub const network = linux.CLONE.NEWNET;
    pub const ipc = linux.CLONE.NEWIPC;
    pub const names = linux.CLONE.NEWUTS;
    pub const groups = linux.CLONE.NEWCGROUP;
};

/// Puts this process in new namespaces of `kinds`, or its next children where it is the processes'.
pub fn leaveNamespaces(kinds: u32) Result {
    return given(linux.unshare(kinds));
}

pub const mounting = struct {
    pub const no_rights_gained = linux.MS.NOSUID;
    pub const no_devices = linux.MS.NODEV;
    pub const no_programs = linux.MS.NOEXEC;
    pub const bind = linux.MS.BIND;
    pub const all_below = linux.MS.REC;
    pub const private = linux.MS.PRIVATE;
};

pub fn mount(what: ?[:0]const u8, at: [:0]const u8, kind: ?[:0]const u8, flags: u32) Result {
    return given(linux.mount(if (what) |name| name.ptr else null, at, if (kind) |name| name.ptr else null, flags, 0));
}

/// What is not allowed at a mount, whatever the files there say.
pub const Denied = struct {
    writing: bool,
    /// With the mounts below it.
    all_below: bool,
    /// What a device's file there leads to.
    devices: bool,
};

/// Allows no right gained at the mount at `path`, and not what `denied` says.
pub fn deny(path: [:0]const u8, denied: Denied) Result {
    const read_only = 1;
    const no_rights_gained = 2;
    const no_devices = 4;
    const recursive = 0x8000;
    const wanted: extern struct { set: u64, clear: u64, propagation: u64, user: u64 } = .{
        .set = no_rights_gained | @as(u64, if (denied.devices) no_devices else 0) | @as(u64, if (denied.writing) read_only else 0),
        .clear = 0,
        .propagation = 0,
        .user = 0,
    };
    return given(linux.syscall5(.mount_setattr, here, @intFromPtr(path.ptr), if (denied.all_below) recursive else 0, @intFromPtr(&wanted), @sizeOf(@TypeOf(wanted))));
}

/// Makes the mount at `root` the root, and the one before it what is at `old` below it.
pub fn changeRoot(root: [:0]const u8, old: [:0]const u8) Result {
    return given(linux.pivot_root(root, old));
}

/// Takes the mount at `path` out of sight now, and away once nothing uses it.
pub fn detach(path: [:0]const u8) Result {
    return given(linux.umount2(path, linux.MNT.DETACH));
}

/// Takes the right of the number `right` from all this process starts. `INVAL` past the last one.
pub fn dropRight(right: usize) Result {
    return given(linux.prctl(@backingInt(linux.PR.CAPBSET_DROP), right, 0, 0, 0));
}

/// Leaves this process no right.
pub fn keepNoRights() Result {
    // The kernel's own two: std's header has a process number of another size, and so a gap where
    // the kernel reads it.
    const header: extern struct { version: u32, process: i32 } = .{ .version = 0x20080522, .process = 0 };
    const none: [2]extern struct { effective: u32, permitted: u32, inheritable: u32 } = @splat(.{ .effective = 0, .permitted = 0, .inheritable = 0 });
    return given(linux.syscall2(.capset, @intFromPtr(&header), @intFromPtr(&none)));
}

/// Has no program this process starts gain a right by its file.
pub fn gainNoRights() Result {
    return given(linux.prctl(@backingInt(linux.PR.SET_NO_NEW_PRIVS), 1, 0, 0, 0));
}

/// What a Landlock ruleset holds: the version this kernel has decides how much of it is read.
pub const Ruleset = extern struct { files: u64, network: u64, scoped: u64 };

pub fn landlockVersion() Result {
    const version = 1;
    return given(linux.syscall3(.landlock_create_ruleset, 0, 0, version));
}

/// A ruleset of the first `size` bytes of `wanted`.
pub fn landlockRuleset(wanted: *const Ruleset, size: usize) Result {
    assert.invariant(size <= @sizeOf(Ruleset), "a ruleset is no longer than it is");
    return given(linux.syscall3(.landlock_create_ruleset, @intFromPtr(wanted), size, 0));
}

/// Allows `rights` at what `at` names, and below it.
pub fn landlockAllow(set: File, at: File, rights: u64) Result {
    const Beneath = extern struct { rights: u64 align(4), at: File };
    comptime std.debug.assert(@sizeOf(Beneath) == 12);
    const beneath: Beneath = .{ .rights = rights, .at = at };
    const path_beneath = 1;
    return given(linux.syscall4(.landlock_add_rule, @as(u32, @bitCast(set)), path_beneath, @intFromPtr(&beneath), 0));
}

/// Holds this process, and all it starts, to `set`.
pub fn landlockEnter(set: File) Result {
    return given(linux.syscall2(.landlock_restrict_self, @as(u32, @bitCast(set)), 0));
}

/// The numbers a filter of calls knows them, and what it answers, by.
pub const Call = linux.SYS;
pub const verdict = struct {
    pub const allow = linux.SECCOMP.RET.ALLOW;
    pub const kill = linux.SECCOMP.RET.KILL_PROCESS;

    pub fn refuse(why: Error) u32 {
        return linux.SECCOMP.RET.ERRNO | @as(u32, @backingInt(why));
    }
};
pub const family = struct {
    pub const internet = linux.AF.INET;
    pub const internet6 = linux.AF.INET6;
    pub const local = linux.AF.UNIX;
};
/// The two kinds of socket that send to the one they were joined to, and to no other.
pub const joined = struct {
    pub const stream = linux.SOCK.STREAM;
    pub const sequenced = linux.SOCK.SEQPACKET;
};

/// One instruction of a filter of calls.
pub const Instruction = extern struct { code: u16, jt: u8, jf: u8, k: u32 };

/// Has `program` decide of every call of this process, and of all it starts. `gainNoRights` has to
/// have passed.
pub fn filterCalls(program: []const Instruction) Result {
    // The most the kernel takes.
    assert.invariant(program.len != 0, "a filter decides something");
    assert.invariant(program.len <= 4096, "a filter is no longer than the kernel takes");
    const whole: extern struct { len: u16, filter: [*]const Instruction } = .{ .len = @intCast(program.len), .filter = program.ptr };
    return given(linux.seccomp(linux.SECCOMP.SET_MODE_FILTER, 0, &whole));
}

/// A socket of the internet's, which is tried only to be refused.
pub fn internetSocket() Result {
    return given(linux.socket(linux.AF.INET, linux.SOCK.DGRAM, 0));
}

/// A local socket, which is tried only to be refused.
pub fn localSocket() Result {
    return given(linux.socket(linux.AF.UNIX, linux.SOCK.STREAM, 0));
}

/// Two joined local sockets that could send to any other, tried only to be refused.
pub fn localPair() Result {
    var pair: [2]i32 = undefined;
    return given(linux.socketpair(linux.AF.UNIX, linux.SOCK.DGRAM, 0, &pair));
}

/// Brings up the network's way from this machine to itself.
pub fn loopbackUp() Result {
    const socket = given(linux.socket(linux.AF.INET, linux.SOCK.DGRAM, 0));
    if (!socket.passed()) return socket;
    defer close(socket.file());
    var request: extern struct { name: [16]u8, flags: i16, rest: [22]u8 } = .{ .name = @splat(0), .flags = 0, .rest = @splat(0) };
    request.name[0..2].* = "lo".*;
    const get_flags = 0x8913;
    const set_flags = 0x8914;
    const has = given(linux.ioctl(socket.file(), get_flags, @intFromPtr(&request)));
    if (!has.passed()) return has;
    const up = 1;
    request.flags |= up;
    return given(linux.ioctl(socket.file(), set_flags, @intFromPtr(&request)));
}

// Processes.

pub fn userId() u32 {
    return linux.getuid();
}

pub fn groupId() u32 {
    return linux.getgid();
}

pub fn ownProcess() Process {
    return linux.getpid();
}

/// Another process as this one is, by whose number it is known here. 0 in the new one.
pub fn fork() Result {
    return given(linux.fork());
}

/// The program at `path` in this process's place. Gives only a refusal.
pub fn become(path: [:0]const u8, argv: [:null]const ?[*:0]const u8, environ: [:null]const ?[*:0]const u8) Result {
    return given(linux.execve(path, argv.ptr, environ.ptr));
}

pub fn exit(status: i32) noreturn {
    linux.exit_group(status);
}

pub fn newSession() Result {
    return given(linux.setsid());
}

/// Gives the terminal this process reads from, which no session has, to the session it leads.
pub fn takeTerminal() Result {
    return given(linux.ioctl(0, linux.T.IOCSCTTY, 0));
}

/// Makes `process` the first of a group of its own. 0 is this one.
pub fn newGroup(process: Process) Result {
    return given(linux.setpgid(process, process));
}

/// Has the system send this process `signal` as soon as its parent ends.
pub fn hearParentsEnd(signal: Signal) Result {
    return given(linux.prctl(@backingInt(linux.PR.SET_PDEATHSIG), @backingInt(signal), 0, 0, 0));
}

/// Has what is started from here, and let go of by its own parent, be this process's child.
pub fn takeOrphans() Result {
    return given(linux.prctl(@backingInt(linux.PR.SET_CHILD_SUBREAPER), 1, 0, 0, 0));
}

pub fn parentProcess() Process {
    return linux.getppid();
}

/// Whom a signal goes to.
pub const To = union(enum) {
    one: Process,
    /// The group whose first process it is.
    group: Process,
    /// Every process this one may send to, but itself.
    all,
};

pub fn send(signal: Signal, to: To) Result {
    return given(linux.kill(switch (to) {
        .one => |process| one: {
            // 0 and less are groups, and one of them is everybody.
            assert.invariant(process > 0, "a signal to one process names one");
            break :one process;
        },
        .group => |process| group: {
            assert.invariant(process > 1, "a signal to a group names its first process");
            break :group -process;
        },
        .all => -1,
    }, signal));
}

/// Whether this process may send `process` a signal, which none is sent for. `SRCH` where there is none.
pub fn maySend(process: Process) Result {
    return send(@fromBackingInt(0), .{ .one = process });
}

/// Gives `process` the turn it has at the processors, tried only to be refused for another's.
pub fn setPriority(process: Process) Result {
    const of_a_process = 0;
    return given(linux.syscall3(.setpriority, of_a_process, @as(u32, @bitCast(process)), 0));
}

/// Waits until this process has no child left.
pub fn outlast() void {
    // Of another kind than the system's own too, as a program may start some.
    const every_kind = 0x40000000;
    var status: i32 = 0;
    while (true) switch (given(linux.waitpid(-1, &status, every_kind)).code()) {
        .SUCCESS, .INTR => {},
        else => return,
    };
}

pub const Ended = struct { process: Process, status: i32 };

/// A child that has ended and was not waited for, without a wait: `process`, or any. Null where there is none.
pub fn ended(process: ?Process) ?Ended {
    var status: i32 = 0;
    const gone = given(linux.waitpid(process orelse -1, &status, linux.W.NOHANG));
    if (!gone.passed() or gone.count() == 0) return null;
    return .{ .process = gone.process(), .status = status };
}

// Signals.

/// Has every signal wait until `nextSignal` asks for it, or none.
pub fn holdSignals(held: enum { every, none }) void {
    const set = if (held == .every) linux.sigfillset() else linux.sigemptyset();
    _ = linux.sigprocmask(linux.SIG.SETMASK, &set, null);
}

/// The next signal for this process, null once `within` has passed.
pub fn nextSignal(within: ?Span) ?Signal {
    const every = linux.sigfillset();
    while (true) {
        const span: ?linux.timespec = if (within) |left| timeOf(left) else null;
        const signal = given(linux.syscall4(.rt_sigtimedwait, @intFromPtr(&every), 0, if (span) |*left| @intFromPtr(left) else 0, @sizeOf(linux.sigset_t)));
        switch (signal.code()) {
            .SUCCESS => return @fromBackingInt(@intCast(signal.count())),
            .AGAIN => return null,
            else => {},
        }
    }
}

/// Ends this process as `signal` ends one that does nothing about it, without a dump of its own.
/// Returns where the signal is not one that ends.
pub fn endBy(signal: Signal) void {
    const none: linux.rlimit = .{ .cur = 0, .max = 0 };
    _ = linux.setrlimit(.CORE, &none);
    const default: linux.Sigaction = .{ .handler = .{ .handler = linux.SIG.DFL }, .mask = linux.sigemptyset(), .flags = 0 };
    if (signal != .KILL) _ = linux.sigaction(signal, &default, null);
    _ = linux.kill(linux.getpid(), signal);
    holdSignals(.none);
}

/// What the clock reads. It stands still while the machine sleeps.
pub fn now() Span {
    var time: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &time);
    const seconds: units.Duration(.second, i64) = .fromRaw(time.sec);
    return seconds.convertClamped(.nanosecond, i64, .exact).saturatingAdd(.fromRaw(time.nsec));
}

/// `span` as the system takes it: the longest there is where its seconds do not fit.
fn timeOf(span: Span) linux.timespec {
    return span.toTimespec(linux.timespec) catch |err| switch (err) {
        error.Overflow => .{ .sec = std.math.maxInt(@FieldType(linux.timespec, "sec")), .nsec = 0 },
    };
}
