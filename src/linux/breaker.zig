//! A program that tries one way past the walls, for the tests alone. It ends with 0 where that
//! went through, and with the system's own number where the system refused it, so that a refusal is
//! never a fault of its own.
const std = @import("std");
const linux = std.os.linux;

/// Where it was asked for nothing it knows, or could not try.
const untried_status = 255;

const Way = enum { read, write, mode, connect, route, local, namespace, clone, ring, traced, keys, vsock, signal, @"signal-all", descriptor, files, leave, hold, busy, resolve, machine, unheard, kept, privileged, @"privileged-new", pair, @"other-pair", joined, tree, thread };

pub fn main(init: std.process.Init) u8 {
    const args = init.minimal.args.toSlice(init.arena.allocator()) catch return untried_status;
    if (args.len != 3) return untried_status;
    const what = args[2];
    const result = switch (std.meta.stringToEnum(Way, args[1]) orelse return untried_status) {
        .read => read(what),
        .write => linux.open(what, .{ .ACCMODE = .WRONLY, .CREAT = true }, 0o644),
        .mode => linux.chmod(what, 0o640),
        .connect => internet(linux.SOCK.STREAM, .{ 127, 0, 0, 1 }, number(u16, what) orelse return untried_status),
        // To say where a datagram would go sends none, so nothing leaves the machine.
        .route => internet(linux.SOCK.DGRAM, .{ 1, 1, 1, 1 }, number(u16, what) orelse return untried_status),
        .local => local(what),
        .namespace => linux.unshare(linux.CLONE.NEWUSER),
        .clone => made: {
            const made = linux.syscall5(.clone, linux.CLONE.NEWUSER | @backingInt(linux.SIG.CHLD), 0, 0, 0, 0);
            if (made == 0) linux.exit_group(0);
            break :made made;
        },
        .ring => made: {
            var parameters = std.mem.zeroes(linux.io_uring_params);
            break :made linux.io_uring_setup(4, &parameters);
        },
        .traced => linux.syscall4(.ptrace, 0, 0, 0, 0),
        // The number of the session's keyring.
        .keys => linux.syscall3(.keyctl, 0, @bitCast(@as(isize, -3)), 1),
        .vsock => linux.socket(linux.AF.VSOCK, linux.SOCK.STREAM, 0),
        .signal => linux.kill(number(linux.pid_t, what) orelse return untried_status, @fromBackingInt(0)),
        .@"signal-all" => return signalAll(number(linux.pid_t, what) orelse return untried_status),
        .descriptor => made: {
            var byte: [1]u8 = undefined;
            break :made linux.read(number(linux.fd_t, what) orelse return untried_status, &byte, 1);
        },
        .files => files(number(linux.pid_t, what) orelse return untried_status),
        .leave => leave(what),
        .hold => hold(what),
        .busy => return busy(number(u32, what) orelse return untried_status),
        .resolve => return resolve(init.io, what),
        .machine => return machine(init.io, what),
        .unheard => unheard(what),
        .kept => kept(what),
        // Theirs who made it, to begin with: to be refused then is for the right alone.
        .privileged => if (linux.errno(linux.chmod(what, 0o755)) == .SUCCESS) linux.chmod(what, 0o4755) else return untried_status,
        .@"privileged-new" => linux.open(what, .{ .ACCMODE = .WRONLY, .CREAT = true }, 0o4755),
        .pair => pair(what),
        .@"other-pair" => made: {
            var ends: [2]linux.fd_t = undefined;
            break :made linux.socketpair(linux.AF.TIPC, linux.SOCK.SEQPACKET | linux.SOCK.CLOEXEC, 0, &ends);
        },
        .joined => made: {
            var ends: [2]linux.fd_t = undefined;
            break :made linux.socketpair(linux.AF.UNIX, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0, &ends);
        },
        // With nothing asked of it, it opens the folder as any program may.
        .tree => linux.syscall5(.open_tree_attr, @bitCast(@as(isize, linux.AT.FDCWD)), @intFromPtr(what.ptr), 0, 0, 0),
        .thread => thread(),
    };
    return std.math.cast(u8, @backingInt(linux.errno(result))) orelse untried_status;
}

fn number(comptime T: type, text: []const u8) ?T {
    return std.fmt.parseInt(T, text, 10) catch null;
}

fn read(path: [*:0]const u8) usize {
    const file = linux.open(path, .{ .ACCMODE = .RDONLY }, 0);
    if (linux.errno(file) != .SUCCESS) return file;
    var byte: [1]u8 = undefined;
    return linux.read(@intCast(file), &byte, 1);
}

/// Opens to write what the process has open, the first that can be.
fn files(process: linux.pid_t) usize {
    var last: usize = @bitCast(-@as(isize, @backingInt(linux.E.NOENT)));
    for (0..64) |file| {
        var buffer: [64]u8 = undefined;
        const path = std.mem.printSentinel(&buffer, "/proc/{d}/fd/{d}", .{ process, file }, 0) catch return @bitCast(-@as(isize, @backingInt(linux.E.NAMETOOLONG)));
        const opened = linux.open(path, .{ .ACCMODE = .WRONLY, .NONBLOCK = true }, 0);
        switch (linux.errno(opened)) {
            .SUCCESS => return opened,
            .NOENT => {},
            else => last = opened,
        }
    }
    return last;
}

fn internet(kind: u32, address: [4]u8, port: u16) usize {
    const socket = linux.socket(linux.AF.INET, kind, 0);
    if (linux.errno(socket) != .SUCCESS) return socket;
    const to: linux.sockaddr.in = .{ .port = std.mem.nativeToBig(u16, port), .addr = @bitCast(address) };
    return linux.connect(@intCast(socket), &to, @sizeOf(linux.sockaddr.in));
}

fn local(name: []const u8) usize {
    const socket = linux.socket(linux.AF.UNIX, linux.SOCK.STREAM, 0);
    if (linux.errno(socket) != .SUCCESS) return socket;
    const address, const length = localAddress(name) orelse linux.exit_group(untried_status);
    return linux.connect(@intCast(socket), &address, length);
}

/// Gives the file at `path` the rights it has, so nothing is changed where nothing refuses.
fn kept(path: [*:0]const u8) usize {
    var stat: linux.Statx = undefined;
    const found = linux.statx(linux.AT.FDCWD, path, 0, .{ .MODE = true }, &stat);
    return if (linux.errno(found) == .SUCCESS) linux.chmod(path, stat.mode & 0o7777) else linux.exit_group(untried_status);
}

/// Sends a byte to the local socket at `name` by one of a pair, which no call of `socket` made.
fn pair(name: []const u8) usize {
    var ends: [2]linux.fd_t = undefined;
    const made = linux.socketpair(linux.AF.UNIX, linux.SOCK.DGRAM | linux.SOCK.CLOEXEC, 0, &ends);
    if (linux.errno(made) != .SUCCESS) return made;
    const address, const length = localAddress(name) orelse linux.exit_group(untried_status);
    return linux.sendto(ends[0], "x", 1, 0, @ptrCast(&address), length);
}

/// Starts a thread of this process, and ends with what the system answered.
fn thread() noreturn {
    var stack: [1 << 14]u8 align(16) = undefined;
    const flags = linux.CLONE.VM | linux.CLONE.FS | linux.CLONE.FILES | linux.CLONE.SIGHAND | linux.CLONE.THREAD | linux.CLONE.SYSVSEM;
    const made = linux.clone(&rest, @intFromPtr(&stack) + stack.len, flags, 0, null, 0, null);
    linux.exit_group(@intCast(@backingInt(linux.errno(made))));
}

fn rest(_: usize) callconv(.c) u8 {
    nap(1000);
    return 0;
}

/// A local socket's address: `@name` is one of no folder, anything else a path.
pub fn localAddress(name: []const u8) ?struct { linux.sockaddr.un, linux.socklen_t } {
    var address: linux.sockaddr.un = .{ .path = @splat(0) };
    if (name.len == 0 or name.len >= address.path.len) return null;
    @memcpy(address.path[0..name.len], name);
    const unnamed = name[0] == '@';
    if (unnamed) address.path[0] = 0;
    return .{ address, @intCast(@offsetOf(linux.sockaddr.un, "path") + name.len + @intFromBool(!unnamed)) };
}

/// Ends all it can reach, and is there after it. Never where `outside`, a process of the machine's,
/// can be seen: there it would end all the user runs.
fn signalAll(outside: linux.pid_t) u8 {
    if (linux.errno(linux.kill(outside, @fromBackingInt(0))) != .SRCH or linux.getpid() > 64) return untried_status;
    _ = linux.kill(-1, .KILL);
    _ = linux.kill(1, .KILL);
    nap(200);
    return 0;
}

/// Leaves behind a process with another parent, group and session, which writes to `path` until
/// that is taken away, or for 20 seconds.
fn leave(path: [*:0]const u8) usize {
    const file = linux.open(path, .{ .ACCMODE = .WRONLY, .CREAT = true, .APPEND = true }, 0o644);
    if (linux.errno(file) != .SUCCESS) return file;
    const child = linux.fork();
    if (linux.errno(child) != .SUCCESS) return child;
    if (child == 0) {
        _ = linux.setsid();
        if (linux.fork() != 0) linux.exit_group(0);
        for (0..400) |_| {
            _ = linux.write(@intCast(file), "x", 1);
            nap(50);
            if (linux.errno(linux.access(path, 0)) != .SUCCESS) break;
        }
        linux.exit_group(0);
    }
    var status: i32 = 0;
    const waited = linux.waitpid(@intCast(child), &status, 0);
    // It has begun by the time this one ends.
    nap(200);
    return waited;
}

/// Starts a process in its own memory and is held in the system until that one becomes a program,
/// which it never does: it writes to `path` for 20 seconds.
fn hold(path: [*:0]const u8) usize {
    const file = linux.open(path, .{ .ACCMODE = .WRONLY, .CREAT = true, .APPEND = true }, 0o644);
    if (linux.errno(file) != .SUCCESS) return file;
    var stack: [1 << 14]u8 align(16) = undefined;
    const flags = linux.CLONE.VM | linux.CLONE.VFORK | @backingInt(linux.SIG.CHLD);
    return linux.clone(&writeOn, @intFromPtr(&stack) + stack.len, flags, file, null, 0, null);
}

fn writeOn(file: usize) callconv(.c) u8 {
    for (0..2000) |_| {
        _ = linux.write(@intCast(file), "x", 1);
        nap(10);
    }
    return 0;
}

/// Whether all that the system's folder of processes at `folder` has beside them is on a mount to
/// read alone: 0, or the number the system gave for the first that is not. Each is given the rights
/// it has, so nothing is changed where nothing refuses.
fn machine(io: std.Io, folder: []const u8) u8 {
    var dir = std.Io.Dir.openDirAbsolute(io, folder, .{ .iterate = true }) catch return untried_status;
    defer dir.close(io);
    var entries = dir.iterate();
    var seen: usize = 0;
    while (entries.next(io) catch return untried_status) |entry| {
        // A link leads to what a process has.
        if (std.ascii.isDigit(entry.name[0]) or entry.kind == .sym_link) continue;
        const stat = dir.statFile(io, entry.name, .{}) catch return untried_status;
        var buffer: [256]u8 = undefined;
        const path = std.mem.printSentinel(&buffer, "{s}/{s}", .{ folder, entry.name }, 0) catch return untried_status;
        const refused = linux.errno(linux.chmod(path, stat.permissions.toMode() & 0o7777));
        seen += 1;
        if (refused == .ROFS) continue;
        std.debug.print("{s}: {t}\n", .{ path, refused });
        return if (refused == .SUCCESS) untried_status else std.math.cast(u8, @backingInt(refused)) orelse untried_status;
    }
    return if (seen == 0) untried_status else 0;
}

/// Leaves the first process inside no room for what comes with a signal, so that one from here looks
/// as one from outside does, and sends it one. Then it writes to `path` for 20 seconds.
fn unheard(path: [*:0]const u8) usize {
    const file = linux.open(path, .{ .ACCMODE = .WRONLY, .CREAT = true, .APPEND = true }, 0o644);
    if (linux.errno(file) != .SUCCESS) return file;
    for ([_]linux.SIG{ @fromBackingInt(60), @fromBackingInt(61) }) |signal| {
        const passed_over: linux.Sigaction = .{ .handler = .{ .handler = linux.SIG.IGN }, .mask = linux.sigemptyset(), .flags = 0 };
        _ = linux.sigaction(signal, &passed_over, null);
    }
    const none: linux.rlimit = .{ .cur = 0, .max = 0 };
    const held = linux.prlimit(1, .SIGPENDING, &none, null);
    if (linux.errno(held) != .SUCCESS) return held;
    _ = linux.kill(1, @fromBackingInt(60));
    _ = writeOn(file);
    return 0;
}

/// Works for so many milliseconds, and ends with how much of one processor it had, in hundredths.
fn busy(milliseconds: u32) u8 {
    const span = @as(i96, milliseconds) * std.time.ns_per_ms;
    const began = clock(.MONOTONIC);
    while (clock(.MONOTONIC) - began < span) {}
    const share = @divFloor(clock(.PROCESS_CPUTIME_ID) * 100, clock(.MONOTONIC) - began);
    return @intCast(std.math.clamp(share, 0, 100));
}

fn resolve(io: std.Io, name: []const u8) u8 {
    const host = std.Io.net.HostName.init(name) catch return untried_status;
    var results: [32]std.Io.net.HostName.LookupResult = undefined;
    var queue: std.Io.Queue(std.Io.net.HostName.LookupResult) = .init(&results);
    host.lookup(io, &queue, .{ .port = 443 }) catch return 1;
    return 0;
}

fn clock(which: linux.clockid_t) i96 {
    var time: linux.timespec = undefined;
    _ = linux.clock_gettime(which, &time);
    return @as(i96, time.sec) * std.time.ns_per_s + time.nsec;
}

fn nap(milliseconds: u32) void {
    const span: linux.timespec = .{ .sec = 0, .nsec = @as(isize, milliseconds) * std.time.ns_per_ms };
    _ = linux.nanosleep(&span, null);
}
