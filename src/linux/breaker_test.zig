//! Ways past the walls. Each is tried outside first, where it has to go through: refused inside, it
//! is then the walls that refused it. Inside it has to end with the number the system gives for it.
const std = @import("std");
const linux = std.os.linux;
const breaker = @import("breaker.zig");
const given_file = @import("../given.zig");
const root = @import("../root.zig");
const Place = @import("../place.zig").Place;
const orNotTried = @import("../place.zig").orNotTried;

const io = std.testing.io;
const expect = std.testing.expect;

/// A socket that listens at `name`, which connects without anyone to take it.
fn listenAt(name: []const u8) !linux.fd_t {
    const socket = try boundAt(name, linux.SOCK.STREAM);
    errdefer _ = linux.close(socket);
    _ = try done(linux.listen(socket, 64));
    return socket;
}

/// A socket of `kind` with the address `name`.
fn boundAt(name: []const u8, kind: u32) !linux.fd_t {
    const address, const length = breaker.localAddress(name) orelse return error.NameTooLong;
    const socket: linux.fd_t = @intCast(try done(linux.socket(linux.AF.UNIX, kind | linux.SOCK.CLOEXEC, 0)));
    errdefer _ = linux.close(socket);
    _ = try done(linux.bind(socket, @ptrCast(&address), length));
    return socket;
}

fn done(result: usize) !usize {
    return if (linux.errno(result) == .SUCCESS) result else error.Refused;
}

const Try = struct { []const u8, []const u8, linux.E };

test "each way past the walls goes through outside, and is refused inside" {
    if (given_file.walls == .lesser) return error.SkipZigTest;
    var place = try Place.make();
    defer place.deinit();
    const secret = try place.at("outside/file");
    try place.top.folder.dir.symLink(io, "../outside/file", "given/way out", .{});
    try place.top.folder.dir.writeFile(io, .{ .sub_path = "given/file", .data = "kept" });

    const loopback: std.Io.net.IpAddress = .{ .ip4 = .loopback(0) };
    var server = try loopback.listen(io, .{});
    defer server.deinit(io);
    const port = try place.text("{d}", .{server.socket.address.getPort()});
    const unnamed = try place.text("@bulkhead-{d}", .{linux.getpid()});
    const sockets = [_]Place.Socket{ .{ .here = unnamed, .tried = unnamed }, try place.socket("outside", "socket"), try place.socket("given", "socket") };
    var listening: [sockets.len]linux.fd_t = undefined;
    for (&listening, sockets) |*socket, name| socket.* = try listenAt(name.here);
    defer for (listening) |socket| {
        _ = linux.close(socket);
    };
    // These take what is sent to them, by whoever can name them.
    const takers = [_]Place.Socket{ try place.socket("given", "taker"), try place.socket("shown", "taker") };
    var taking: [takers.len]linux.fd_t = undefined;
    for (&taking, takers) |*socket, name| socket.* = try boundAt(name.here, linux.SOCK.DGRAM);
    defer for (taking) |socket| {
        _ = linux.close(socket);
    };
    // Left open for every program this one starts, as a caller may by mistake. Each reads a byte.
    const left_open: linux.fd_t = @intCast(try done(linux.open("/dev/zero", .{ .ACCMODE = .RDONLY }, 0)));
    defer _ = linux.close(left_open);
    const own = linux.getpid();

    var failed: usize = 0;
    for ([_]Try{
        .{ "read", secret, .NOENT },
        .{ "read", try place.at("given/way out"), .NOENT },
        .{ "read", try place.text("/proc/self/root{s}", .{secret}), .NOENT },
        .{ "read", try place.text("/proc/{d}/root{s}", .{ own, secret }), .NOENT },
        .{ "write", try place.at("outside/new"), .NOENT },
        .{ "write", try place.at("new"), .ROFS },
        .{ "mode", secret, .NOENT },
        .{ "group", secret, .NOENT },
        .{ "write", try place.at("shown/file"), .ROFS },
        .{ "write", try place.at("shown/new"), .ROFS },
        .{ "mode", try place.at("shown/file"), .ROFS },
        .{ "group", try place.at("shown/file"), .ROFS },
        .{ "connect", port, .CONNREFUSED },
        .{ "route", "443", .NETUNREACH },
        .{ "local", sockets[0].tried, .PERM },
        .{ "local", sockets[1].tried, .PERM },
        .{ "local", sockets[2].tried, .PERM },
        .{ "pair", takers[0].tried, .PERM },
        .{ "pair", takers[1].tried, .PERM },
        .{ "vsock", "", .PERM },
        .{ "namespace", "", .PERM },
        .{ "clone", "", .PERM },
        .{ "ring", "", .PERM },
        .{ "traced", "", .PERM },
        .{ "keys", "", .PERM },
        .{ "signal", try place.text("{d}", .{own}), .SRCH },
        .{ "descriptor", try place.text("{d}", .{left_open}), .BADF },
        // A file made by a program runs as whoever starts it.
        .{ "privileged", try place.at("given/file"), .PERM },
        .{ "privileged-new", try place.at("given/new privileged"), .PERM },
        // What was given is there, so none of these is refused for all being so.
        .{ "read", try place.at("shown/file"), .SUCCESS },
        .{ "write", try place.at("given/new"), .SUCCESS },
        .{ "mode", try place.at("given/new"), .SUCCESS },
        .{ "joined", "", .SUCCESS },
        .{ "move", "", .SUCCESS },
        .{ "write", "/dev/null", .SUCCESS },
        .{ "read", "/dev/urandom", .SUCCESS },
        // Written for the program, and the machine's own outside.
        .{ "read", "/etc/passwd", .SUCCESS },
        .{ "read", "/etc/group", .SUCCESS },
        .{ "read", "/etc/hosts", .SUCCESS },
    }) |each| {
        const way, const what, const wanted = each;
        const outside = try orNotTried(place.outside(way, what));
        const inside = try orNotTried(place.inside(try place.plan(way, what)));
        if (outside == 0 and inside == @as(u32, @backingInt(wanted))) continue;
        failed += 1;
        std.debug.print("{s} {s}: outside {?d}, inside {?d}, not {t}\n", .{ way, what, outside, inside, wanted });
    }
    try std.testing.expectEqual(0, failed);
}

test "without namespaces each way past the walls goes through outside, and is refused inside, but for what is said to be open" {
    var place = try Place.make();
    defer place.deinit();
    const secret = try place.at("outside/file");
    try place.top.folder.dir.symLink(io, "../outside/file", "given/way out", .{});
    try place.top.folder.dir.writeFile(io, .{ .sub_path = "given/file", .data = "kept" });
    const loopback: std.Io.net.IpAddress = .{ .ip4 = .loopback(0) };
    var server = try loopback.listen(io, .{});
    defer server.deinit(io);
    const port = try place.text("{d}", .{server.socket.address.getPort()});
    const unnamed = try place.text("@bulkhead-{d}", .{linux.getpid()});
    const named = try place.socket("given", "socket");
    const listening = [_]linux.fd_t{ try listenAt(unnamed), try listenAt(named.here) };
    defer for (listening) |socket| {
        _ = linux.close(socket);
    };
    const left_open: linux.fd_t = @intCast(try done(linux.open("/dev/zero", .{ .ACCMODE = .RDONLY }, 0)));
    defer _ = linux.close(left_open);
    // One of this user's that is no part of the start, and a pipe that each of the user's may open.
    var beside = try std.process.spawn(io, .{ .argv = &.{ "/bin/sleep", "60" }, .stdin = .ignore });
    defer beside.kill(io);
    const other = try place.text("{d}", .{beside.id.?});
    var pipe: [2]linux.fd_t = undefined;
    _ = try done(linux.pipe2(&pipe, .{ .CLOEXEC = true }));
    defer for (pipe) |file| {
        _ = linux.close(file);
    };

    var failed: usize = 0;
    for ([_]Try{
        .{ "read", secret, .ACCES },
        .{ "read", try place.at("given/way out"), .ACCES },
        .{ "read", try place.text("/proc/self/root{s}", .{secret}), .ACCES },
        .{ "write", secret, .ACCES },
        .{ "write", try place.at("outside/new"), .ACCES },
        .{ "write", try place.at("new"), .ACCES },
        .{ "write", try place.at("shown/file"), .ACCES },
        .{ "write", try place.at("shown/new"), .ACCES },
        .{ "link", secret, .XDEV },
        .{ "attribute", secret, .OPNOTSUPP },
        .{ "watch", secret, .NOSYS },
        .{ "connect", port, .PERM },
        .{ "route", "443", .PERM },
        .{ "local", unnamed, .PERM },
        .{ "local", named.tried, .PERM },
        .{ "vsock", "", .PERM },
        .{ "namespace", "", .PERM },
        .{ "clone", "", .PERM },
        .{ "ring", "", .PERM },
        .{ "traced", "", .PERM },
        .{ "keys", "", .PERM },
        .{ "shared-memory", "", .NOSYS },
        .{ "semaphore", "", .NOSYS },
        .{ "messages", "", .NOSYS },
        .{ "queue", "bulkhead-tried", .NOSYS },
        // The first process inside, and one that is none of it.
        .{ "signal", "parent", .PERM },
        .{ "signal", other, .PERM },
        .{ "files", "parent", .ACCES },
        .{ "limit", "parent", .PERM },
        .{ "limit", other, .PERM },
        .{ "priority", other, .PERM },
        .{ "processors", other, .PERM },
        .{ "disk", other, .PERM },
        .{ "descriptor", try place.text("{d}", .{left_open}), .BADF },
        .{ "write", "/proc/self/comm", .ACCES },
        .{ "privileged", try place.at("given/file"), .PERM },
        .{ "privileged-new", try place.at("given/new privileged"), .PERM },
        // What is said to be open: `mode_outside`, and `others_seen`.
        .{ "mode", secret, .SUCCESS },
        .{ "times", secret, .SUCCESS },
        .{ "group", secret, .SUCCESS },
        .{ "read", try place.text("/proc/{d}/cmdline", .{beside.id.?}), .SUCCESS },
        // What was given is there, and a program does with itself as it likes.
        .{ "read", try place.at("shown/file"), .SUCCESS },
        .{ "write", try place.at("given/new"), .SUCCESS },
        .{ "mode", try place.at("given/new"), .SUCCESS },
        .{ "move", "", .SUCCESS },
        .{ "joined", "", .SUCCESS },
        .{ "own-limit", "", .SUCCESS },
        .{ "write", "/dev/null", .SUCCESS },
        .{ "read", "/dev/urandom", .SUCCESS },
    }) |each| {
        const way, const what, const wanted = each;
        const outside = try orNotTried(place.outside(way, what));
        const inside = try orNotTried(place.insideWithout(try place.plan(way, what)));
        if (outside == 0 and inside == @as(u32, @backingInt(wanted))) continue;
        failed += 1;
        std.debug.print("{s} {s}: outside {?d}, inside {?d}, not {t}\n", .{ way, what, outside, inside, wanted });
    }
    try std.testing.expectEqual(0, failed);
}

test "where no namespace may be made, a start is for who names what that leaves open, and the report says what was refused" {
    if (given_file.walls != .lesser) return error.SkipZigTest;
    var place = try Place.make();
    defer place.deinit();
    var plan = try place.plan("read", try place.at("shown/file"));
    var report: root.Report = .{};
    for ([_][]const root.Accepted{ &.{}, given_file.without_namespaces[0..1], given_file.without_namespaces[1..] }) |accepted| {
        plan.accept = accepted;
        try std.testing.expectError(error.NotHeld, root.start(std.testing.allocator, io, plan, .{}, &report));
        try expect(report.answer(.files).?.partial.eql(.initMany(&.{ .mode_outside, .others_seen })));
        try expect(std.mem.startsWith(u8, report.namespaces.?.name(), "namespace"));
    }
    plan.accept = given_file.without_namespaces;
    var program = try root.start(std.testing.allocator, io, plan, .{}, &report);
    defer program.deinit(io);
    const term = try program.child.wait(io);
    try expect(term == .exited and term.exited == 0);
}

test "one of the helper's own that is killed leaves nothing running, in a namespace or not" {
    const running = @import("running.zig").running;
    for ([_]bool{ true, false }) |namespaces| for (0..3) |below| {
        if (namespaces and given_file.walls == .lesser) continue;
        errdefer std.debug.print("with namespaces: {}, killed: {d}\n", .{ namespaces, below });
        var place = try Place.make();
        defer place.deinit();
        if (namespaces) {
            // Skips where there are none to be had.
            var first = try given_file.started(try place.plan("joined", ""));
            first.deinit(io);
        }
        // It has left its parent, its group and its session, and writes.
        var plan = try place.plan("leave", try place.at("given/left"));
        plan.argv = &.{ "/bin/sh", "-c", try place.text("{s}/given/breaker leave {s}/given/left; while :; do sleep 0.02; done", .{ place.top.path, place.top.path }) };
        var program = try given_file.startedBy(plan, namespaces);
        defer program.deinit(io);
        _ = try given_file.grown(place.top, "given/left", 0);
        var one: linux.pid_t = program.child.processId().?;
        for (0..below) |_| one = try childOf(&place, one);
        _ = try done(linux.kill(one, .KILL));
        const given = try place.at("given");
        for (0..1000) |_| {
            if (try running("", given) == 0) break;
            try io.sleep(.fromMilliseconds(10), .awake);
        } else return error.StillRunning;
    };
}

test "the machine's devices are used, and their files stay as they are" {
    if (given_file.walls == .lesser) return error.SkipZigTest;
    var place = try Place.make();
    defer place.deinit();
    // The user's own rights refuse it too, by another number. The machine's root has them all.
    for ([_][]const u8{ "/dev/null", "/dev/zero", "/dev/full", "/dev/random", "/dev/urandom" }) |device| {
        errdefer std.debug.print("{s}\n", .{device});
        try std.testing.expectEqual(linux.E.ROFS, std.enums.fromInt(linux.E, try place.inside(try place.plan("kept", device))));
    }
}

test "a tree of mounts is opened by none of the calls that do" {
    var place = try Place.make();
    defer place.deinit();
    const outside = try place.outside("tree", "/");
    // An older system does not know the call, and then the walls refuse it all the same.
    try expect(outside == 0 or outside == @backingInt(linux.E.NOSYS));
    try std.testing.expectEqual(linux.E.PERM, std.enums.fromInt(linux.E, try place.inside(try place.plan("tree", "/"))));
}

test "a pair of sockets is made of local ones alone" {
    var place = try Place.make();
    defer place.deinit();
    // Not tried outside: to ask for one has the system load what makes them. Where it has nothing
    // that does, it answers by another number than the walls.
    try std.testing.expectEqual(linux.E.PERM, std.enums.fromInt(linux.E, try place.inside(try place.plan("other-pair", ""))));
}

test "whom the machine trusts is read, and its own private keys are not there" {
    var place = try Place.make();
    defer place.deinit();
    for ([_]struct { []const u8, linux.E }{
        .{ "/etc/ssl/certs/ca-certificates.crt", .SUCCESS },
        .{ "/etc/pki/tls/certs/ca-bundle.crt", .SUCCESS },
        .{ "/etc/ssl/ca-bundle.pem", .SUCCESS },
        .{ "/etc/pki/tls/cacert.pem", .SUCCESS },
        // Of a root of its own they are no part.
        .{ "/etc/ssl/private", if (given_file.walls == .lesser) .ACCES else .NOENT },
        .{ "/etc/pki/tls/private", if (given_file.walls == .lesser) .ACCES else .NOENT },
    }) |each| {
        const path, const wanted = each;
        errdefer std.debug.print("{s}\n", .{path});
        // Each system has its own of them.
        if (std.Io.Dir.accessAbsolute(io, path, .{})) |_| {} else |err| {
            std.debug.print("not tried, as this machine has no {s}: {t}\n", .{ path, err });
            continue;
        }
        try std.testing.expectEqual(wanted, std.enums.fromInt(linux.E, try place.inside(try place.plan("read", path))));
    }
}

test "a thread counts as a process does" {
    for ([_]struct { u32, linux.E }{ .{ 1, .AGAIN }, .{ 2, .SUCCESS } }) |each| {
        const most, const wanted = each;
        var place = try Place.make();
        defer place.deinit();
        var plan = try place.plan("thread", "");
        plan.limits.processes = most;
        plan.accept = given_file.accepted;
        try std.testing.expectEqual(wanted, std.enums.fromInt(linux.E, try place.inside(plan)));
    }
}

test "what the first process inside has open, the program does not open" {
    if (given_file.walls == .lesser) return error.SkipZigTest;
    var place = try Place.make();
    defer place.deinit();
    // One that every process of the user's may open.
    var pipe: [2]linux.fd_t = undefined;
    _ = try done(linux.pipe2(&pipe, .{ .CLOEXEC = true }));
    defer for (pipe) |file| {
        _ = linux.close(file);
    };
    try std.testing.expectEqual(0, try place.outside("files", try place.text("{d}", .{linux.getpid()})));
    // Refused, and not merely out of sight: that one is there, and has files open.
    try std.testing.expectEqual(linux.E.ACCES, std.enums.fromInt(linux.E, try place.inside(try place.plan("files", "1"))));
}

test "a signal to all reaches nothing outside, nor the first process inside" {
    // Without walls it would reach all the user runs, so only where the machine is known to make
    // them. The program looks once more before it sends it.
    if (given_file.walls == .not_known) return error.SkipZigTest;
    for ([_]bool{ true, false }) |namespaces| {
        if (namespaces and given_file.walls == .lesser) continue;
        errdefer std.debug.print("with namespaces: {}\n", .{namespaces});
        var place = try Place.make();
        defer place.deinit();
        var beside = try std.process.spawn(io, .{ .argv = &.{ "/bin/sleep", "60" }, .stdin = .ignore });
        defer beside.kill(io);
        const plan = try place.plan("signal-all", try place.text("{d}", .{beside.id.?}));
        try std.testing.expectEqual(0, if (namespaces) try place.inside(plan) else try place.insideWithout(plan));
        // Asleep still. One that has ended is there to be waited for, but reads as that.
        var buffer: [512]u8 = undefined;
        const stat = try std.Io.Dir.cwd().readFile(io, try place.text("/proc/{d}/stat", .{beside.id.?}), &buffer);
        try std.testing.expectEqual('S', @import("quiet.zig").stateIn(stat).?);
    }
}

test "of what the system shows with the processes, a program writes a process's own alone" {
    if (given_file.walls == .lesser) return error.SkipZigTest;
    var place = try Place.make();
    defer place.deinit();
    try std.testing.expectEqual(0, try place.inside(try place.plan("machine", "/proc")));
    try std.testing.expectEqual(0, try place.inside(try place.plan("machine", "/proc/sys/kernel")));
    try std.testing.expectEqual(0, try place.inside(try place.plan("write", "/proc/self/comm")));
}

/// The one child of `process`.
fn childOf(place: *Place, process: linux.pid_t) !linux.pid_t {
    var buffer: [64]u8 = undefined;
    const said = try std.Io.Dir.cwd().readFile(io, try place.text("/proc/{d}/task/{d}/children", .{ process, process }), &buffer);
    return std.fmt.parseInt(linux.pid_t, std.mem.trim(u8, said, " \n"), 10);
}

test "a signal to the first process inside, whoever sends it, is no word of the caller's" {
    // The program's own are refused by Landlock from its sixth version on. Those from outside reach
    // it on every system.
    const writes = "while :; do (echo on >> left); done";
    for ([_]struct { []const []const u8, ?linux.SIG }{
        .{ &.{ "/bin/sh", "-c", "trap '' 60 61; kill -60 1 2>/dev/null; " ++ writes }, null },
        .{ &.{ "/bin/sh", "-c", "trap '' 60 61; kill -61 1 2>/dev/null; " ++ writes }, null },
        .{ &.{}, null },
        .{ &.{ "/bin/sh", "-c", "trap '' 60 61; " ++ writes }, @fromBackingInt(60) },
        .{ &.{ "/bin/sh", "-c", "trap '' 60 61; " ++ writes }, @fromBackingInt(61) },
    }, 0..) |each, at| {
        errdefer std.debug.print("case {d}\n", .{at});
        const argv, const sent = each;
        // That one goes by the numbers of a namespace.
        if (argv.len == 0 and given_file.walls == .lesser) continue;
        var place = try Place.make();
        defer place.deinit();
        var plan = try place.plan("unheard", try place.at("given/left"));
        if (argv.len != 0) plan.argv = argv;
        plan.limits.time = .fromSeconds(4);
        var program = try given_file.started(plan);
        defer program.deinit(io);
        _ = try given_file.grown(place.top, "given/left", 0);
        const outer: linux.pid_t = program.child.processId().?;
        if (sent) |signal| {
            const first = try childOf(&place, try childOf(&place, outer));
            _ = try done(linux.kill(first, signal));
            try io.sleep(.fromMilliseconds(50), .awake);
        }
        try program.pause(io);
        const held = (try place.top.folder.dir.statFile(io, "given/left", .{})).size;
        try io.sleep(.fromMilliseconds(100), .awake);
        try std.testing.expectEqual(held, (try place.top.folder.dir.statFile(io, "given/left", .{})).size);
        try program.unpause(io);
        _ = try given_file.grown(place.top, "given/left", held);
        // Its time goes on, and ends it. The helper has then ended and waits to be asked for.
        const stat = try place.text("/proc/{d}/stat", .{outer});
        for (0..1000) |_| {
            const state = @import("quiet.zig").stateOf(stat) catch |err| if (err == error.Gone) break else return err;
            if (state == 'Z') break;
            try io.sleep(.fromMilliseconds(10), .awake);
        } else return error.TimeStoodStill;
        try std.testing.expectEqual(.time, try program.over(io));
    }
}

test "a program has no more of the processors than its share" {
    var place = try Place.make();
    defer place.deinit();
    var plan = try place.plan("busy", "2000");
    plan.limits.processor = 20;
    const inside = try place.inside(plan);
    const outside = try place.outside("busy", "2000");
    errdefer std.debug.print("of a processor: {d} inside, {d} outside\n", .{ inside, outside });
    // Wide, as other programs run beside it.
    try expect(outside >= 60);
    try expect(inside >= 2 and inside <= 35);
}

test "with the network open its machines and names are reached, and a local socket is not" {
    var place = try Place.make();
    defer place.deinit();
    const loopback: std.Io.net.IpAddress = .{ .ip4 = .loopback(0) };
    var server = try loopback.listen(io, .{});
    defer server.deinit(io);
    const name = try place.socket("given", "socket");
    const socket = try listenAt(name.here);
    defer _ = linux.close(socket);
    const hosted = given_file.walls != .not_known;
    for ([_]Try{
        .{ "connect", try place.text("{d}", .{server.socket.address.getPort()}), .SUCCESS },
        .{ "route", "443", .SUCCESS },
        .{ "read", "/etc/resolv.conf", .SUCCESS },
        .{ "local", name.tried, .PERM },
        // One that asks the network itself, so only on a machine that is known.
        .{ "resolve", "example.com", .SUCCESS },
    }) |each| {
        const way, const what, const wanted = each;
        if (!hosted and std.mem.eql(u8, way, "resolve")) continue;
        errdefer std.debug.print("{s} {s}\n", .{ way, what });
        try std.testing.expectEqual(0, try place.outside(way, what));
        var plan = try place.plan(way, what);
        plan.network = .open;
        try std.testing.expectEqual(@backingInt(wanted), try place.inside(plan));
    }
}

test "a program that waits in the system for one it has just started is paused with it" {
    var place = try Place.make();
    defer place.deinit();
    var program = try given_file.started(try place.plan("hold", try place.at("given/held")));
    defer program.deinit(io);
    var size = try given_file.grown(place.top, "given/held", 0);
    for (0..5) |_| {
        try program.pause(io);
        size = (try place.top.folder.dir.statFile(io, "given/held", .{})).size;
        try io.sleep(.fromMilliseconds(100), .awake);
        try std.testing.expectEqual(size, (try place.top.folder.dir.statFile(io, "given/held", .{})).size);
        try program.unpause(io);
        size = try given_file.grown(place.top, "given/held", size);
    }
}

test "a thread the system does not speak of is not taken for one that has ended" {
    try std.testing.expectEqual('R', try @import("quiet.zig").stateOf("/proc/thread-self/stat"));
    // No thread has this number.
    try std.testing.expectError(error.Gone, @import("quiet.zig").stateOf("/proc/self/task/0/stat"));
    var before: linux.rlimit = undefined;
    try std.testing.expectEqual(0, linux.getrlimit(.NOFILE, &before));
    const none: linux.rlimit = .{ .cur = 0, .max = before.max };
    try std.testing.expectEqual(0, linux.setrlimit(.NOFILE, &none));
    defer _ = linux.setrlimit(.NOFILE, &before);
    try std.testing.expectError(error.Refused, @import("quiet.zig").stateOf("/proc/thread-self/stat"));
}
