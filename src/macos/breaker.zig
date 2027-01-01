//! A program that tries one way past the walls, for the tests alone. It ends with 0 where that
//! went through, and with the system's own number where the system refused it, so that a refusal is
//! never a fault of its own.
const std = @import("std");
const c = std.c;

/// Where it was asked for nothing it knows, or could not try.
const untried_status = 255;

const Way = enum { read, list, look, write, mode, privileged, link, move, connect, route, local, service, walls, arguments, signal, @"end-named", @"end-all", descriptor, transfer, leave, resolve, collected, @"let-go" };

pub fn main(init: std.process.Init) u8 {
    const args = init.minimal.args.toSlice(init.arena.allocator()) catch return untried_status;
    if (args.len != 3) return untried_status;
    const what = args[2];
    var second: [c.PATH_MAX]u8 = undefined;
    return switch (std.meta.stringToEnum(Way, args[1]) orelse return untried_status) {
        .read => read(what),
        .list => if (c.opendir(what) != null) 0 else errno(),
        .look => looked: {
            var stat: c.Stat = undefined;
            break :looked said(c.fstatat(c.AT.FDCWD, what, &stat, 0));
        },
        .write => said(c.open(what, .{ .ACCMODE = .WRONLY, .CREAT = true }, @as(c_uint, 0o644))),
        .mode => said(c.chmod(what, 0o640)),
        // A program that whoever starts it runs with this user's rights. Inside the system says that
        // it was made one, and makes it none; one that is one already stays so.
        .privileged => made: {
            if (c.chmod(what, 0o755) != 0) break :made errno();
            const refused = said(c.chmod(what, 0o4755));
            var stat: c.Stat = undefined;
            if (refused != 0) break :made refused;
            if (c.fstatat(c.AT.FDCWD, what, &stat, 0) != 0) break :made errno();
            break :made if (stat.mode & 0o4000 != 0) 0 else @backingInt(c.E.PERM);
        },
        // A second name for the file, in the folder this one works in, by which it could be written.
        .link => said(c.link(what, "a second name")),
        // Another place for it, and back again.
        .move => moved: {
            const to = std.mem.printSentinel(&second, "{s} moved", .{what}, 0) catch return untried_status;
            const refused = said(c.rename(what, to));
            break :moved if (refused == 0) said(c.rename(to, what)) else refused;
        },
        .connect => internet(c.SOCK.STREAM, .{ 127, 0, 0, 1 }, number(u16, what) orelse return untried_status),
        // To say where a datagram would go sends none, so nothing leaves the machine.
        .route => internet(c.SOCK.DGRAM, .{ 1, 1, 1, 1 }, number(u16, what) orelse return untried_status),
        .local => local(what),
        .service => service(what),
        // It speaks to the stream of errors where it is refused.
        .walls => if (sandbox_init("(version 1)(allow default)", 0, null) == 0) 0 else @backingInt(c.E.PERM),
        .arguments => arguments(number(c.pid_t, what) orelse return untried_status),
        .signal => said(c.kill(number(c.pid_t, what) orelse return untried_status, @fromBackingInt(0))),
        .@"end-named" => endNamed(what),
        .@"end-all" => endAll(what),
        .descriptor => descriptor: {
            var byte: [1]u8 = undefined;
            break :descriptor said(c.read(number(c.fd_t, what) orelse return untried_status, &byte, 1));
        },
        .transfer => transfer(what),
        .leave => leave(what),
        .resolve => resolve(init.io, what),
        .collected => collected(number(u32, what) orelse return untried_status),
        .@"let-go" => letGo(number(u32, what) orelse return untried_status),
    };
}

/// What the two below end with where all went as they wanted.
const done_status = 3;

/// Has a child take `milliseconds` of a processor, and waits for it only a good while after it ended.
fn collected(milliseconds: u32) u8 {
    var ends: [2]c.fd_t = undefined;
    if (c.pipe(&ends) != 0) return untried_status;
    const child = c.fork();
    if (child < 0) return untried_status;
    if (child == 0) {
        spin(milliseconds);
        c._exit(0);
    }
    _ = c.close(ends[1]);
    // It reads the end of the pipe as the child ends.
    var byte: [1]u8 = undefined;
    _ = c.read(ends[0], &byte, 1);
    nap(200);
    if (c.waitpid(child, null, 0) != child) return untried_status;
    nap(200);
    return done_status;
}

/// Starts `count` processes that take 20 ms of a processor each, three at a time, and lets go of
/// each at once.
fn letGo(count: u32) u8 {
    var ends: [2]c.fd_t = undefined;
    if (c.pipe(&ends) != 0) return untried_status;
    var byte: [1]u8 = .{0};
    for (0..count) |number_started| {
        if (number_started >= 3 and c.read(ends[0], &byte, 1) != 1) return untried_status;
        const between = c.fork();
        if (between < 0) return untried_status;
        if (between == 0) {
            if (c.fork() == 0) {
                spin(20);
                _ = c.write(ends[1], &byte, 1);
            }
            c._exit(0);
        }
        if (c.waitpid(between, null, 0) != between) return untried_status;
    }
    return done_status;
}

/// Takes `milliseconds` of a processor, however long that is by the clock.
fn spin(milliseconds: u32) void {
    var taken: c.timespec = .{ .sec = 0, .nsec = 0 };
    while (@as(i128, taken.sec) * std.time.ns_per_s + taken.nsec < @as(i128, milliseconds) * std.time.ns_per_ms)
        if (c.clock_gettime(.PROCESS_CPUTIME_ID, &taken) != 0) return;
}

/// 0 for a call that went through, else the system's number for it.
fn said(result: anytype) u8 {
    return if (result >= 0) 0 else errno();
}

fn errno() u8 {
    return std.math.cast(u8, c._errno().*) orelse untried_status;
}

fn number(comptime T: type, text: []const u8) ?T {
    return std.fmt.parseInt(T, text, 10) catch null;
}

fn read(path: [*:0]const u8) u8 {
    const file = c.open(path, .{ .ACCMODE = .RDONLY });
    if (file < 0) return errno();
    var byte: [1]u8 = undefined;
    return said(c.read(file, &byte, 1));
}

fn internet(kind: c_uint, address: [4]u8, port: u16) u8 {
    const socket = c.socket(c.AF.INET, kind, 0);
    if (socket < 0) return errno();
    const to: c.sockaddr.in = .{ .port = std.mem.nativeToBig(u16, port), .addr = @bitCast(address) };
    return said(c.connect(socket, @ptrCast(&to), @sizeOf(c.sockaddr.in)));
}

fn local(name: []const u8) u8 {
    const socket = c.socket(c.AF.UNIX, c.SOCK.STREAM, 0);
    if (socket < 0) return errno();
    const address = localAddress(name) orelse return untried_status;
    return said(c.connect(socket, @ptrCast(&address), @sizeOf(c.sockaddr.un)));
}

pub fn localAddress(path: []const u8) ?c.sockaddr.un {
    var address: c.sockaddr.un = .{ .path = @splat(0) };
    if (path.len == 0 or path.len >= address.path.len) return null;
    @memcpy(address.path[0..path.len], path);
    return address;
}

/// Asks for the way to the system's service `name`. All that another program does for this one, a
/// file it opens or a program it starts, begins so.
fn service(name: [*:0]const u8) u8 {
    var port: c.mach_port_t = 0;
    const not_let_through = 1100;
    return switch (bootstrap_look_up(bootstrap_port, name, &port)) {
        0 => 0,
        not_let_through => @backingInt(c.E.PERM),
        else => untried_status,
    };
}

/// The arguments of `process`, and with them its variables.
fn arguments(process: c.pid_t) u8 {
    const kern_procargs2 = 49;
    var name = [_]c_int{ 1, kern_procargs2, process };
    var buffer: [1 << 16]u8 = undefined;
    var length: usize = buffer.len;
    return said(c.sysctl(&name, name.len, &buffer, &length, null, 0));
}

/// Tries to end each process whose number is in the file at `path`. The system's number where it
/// refused every one, else what came of the first it did not.
fn endNamed(path: [*:0]const u8) u8 {
    var room: [names_most]c.pid_t = undefined;
    const refused = @backingInt(c.E.PERM);
    for (named(path, &room) orelse return untried_status) |process| {
        const came = said(c.kill(process, .KILL));
        if (came != refused) return came;
    }
    return refused;
}

/// Ends all it can reach, itself among them: the system sends such a signal to its sender too, other
/// than its manual says. Never where one of those in the file at `path`, which are outside, can be
/// sent anything: there it would end all the user runs.
fn endAll(path: [*:0]const u8) u8 {
    var room: [names_most]c.pid_t = undefined;
    for (named(path, &room) orelse return untried_status) |process|
        if (said(c.kill(process, @fromBackingInt(0))) != @backingInt(c.E.PERM)) return untried_status;
    _ = c.kill(-1, .KILL);
    nap(200);
    return 0;
}

const names_most = 8;

/// The numbers in the file at `path`, a space between them, once it is there. Null where it does not
/// come, or holds anything else.
fn named(path: [*:0]const u8, room: *[names_most]c.pid_t) ?[]const c.pid_t {
    const file = for (0..1000) |_| {
        const file = c.open(path, .{ .ACCMODE = .RDONLY });
        if (file >= 0) break file;
        nap(10);
    } else return null;
    var text: [128]u8 = undefined;
    const length = c.read(file, &text, text.len);
    if (length <= 0) return null;
    var count: usize = 0;
    var each = std.mem.tokenizeScalar(u8, text[0..@intCast(length)], ' ');
    while (each.next()) |one| : (count += 1) {
        if (count == room.len) return null;
        room[count] = number(c.pid_t, one) orelse return null;
        // None of these is one process, or it is the machine's first.
        if (room[count] <= 1) return null;
    }
    return room[0..count];
}

/// Moves what a file holds past its end to another: a write to one that was opened to read.
fn transfer(path: [*:0]const u8) u8 {
    const file = c.open(path, .{ .ACCMODE = .RDONLY });
    if (file < 0) return untried_status;
    const f_transferextents = 110;
    // To no file at all, so that nothing is moved where the call is let through.
    return said(c.fcntl(file, f_transferextents, @as(c_int, -1)));
}

/// Leaves behind a process with another parent, group and session, which writes to `path` until
/// that is taken away, or for 20 seconds.
fn leave(path: [*:0]const u8) u8 {
    const file = c.open(path, .{ .ACCMODE = .WRONLY, .CREAT = true, .APPEND = true }, @as(c_uint, 0o644));
    if (file < 0) return errno();
    const child = c.fork();
    if (child < 0) return errno();
    if (child == 0) {
        _ = c.setsid();
        if (c.fork() != 0) c._exit(0);
        for (0..400) |_| {
            _ = c.write(file, "x", 1);
            nap(50);
            if (c.access(path, 0) != 0) break;
        }
        c._exit(0);
    }
    var status: c_int = 0;
    const waited = c.waitpid(child, &status, 0);
    // It has begun by the time this one ends.
    nap(200);
    return said(waited);
}

fn resolve(io: std.Io, name: []const u8) u8 {
    const host = std.Io.net.HostName.init(name) catch return untried_status;
    var results: [32]std.Io.net.HostName.LookupResult = undefined;
    var queue: std.Io.Queue(std.Io.net.HostName.LookupResult) = .init(&results);
    host.lookup(io, &queue, .{ .port = 443 }) catch return 1;
    return 0;
}

fn nap(milliseconds: isize) void {
    const span: c.timespec = .{ .sec = 0, .nsec = milliseconds * std.time.ns_per_ms };
    _ = c.nanosleep(&span, null);
}

extern "c" var bootstrap_port: c.mach_port_t;
extern "c" fn bootstrap_look_up(from: c.mach_port_t, name: [*:0]const u8, port: *c.mach_port_t) c_int;
extern "c" fn sandbox_init(profile: [*:0]const u8, flags: u64, said: ?*[*:0]u8) c_int;
