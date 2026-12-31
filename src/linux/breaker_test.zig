//! Ways past the walls. Each is tried outside first, where it has to go through: refused inside, it
//! is then the walls that refused it. Inside it has to end with the number the system gives for it.
const std = @import("std");
const linux = std.os.linux;
const breaker = @import("breaker.zig");
const given_file = @import("../given.zig");
const Place = @import("../place.zig").Place;

const io = std.testing.io;
const expect = std.testing.expect;

/// A socket that listens at `name`, which connects without anyone to take it.
fn listenAt(name: []const u8) !linux.fd_t {
    const address, const length = breaker.localAddress(name) orelse return error.NameTooLong;
    const socket: linux.fd_t = @intCast(try done(linux.socket(linux.AF.UNIX, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0)));
    errdefer _ = linux.close(socket);
    _ = try done(linux.bind(socket, @ptrCast(&address), length));
    _ = try done(linux.listen(socket, 64));
    return socket;
}

fn done(result: usize) !usize {
    return if (linux.errno(result) == .SUCCESS) result else error.Refused;
}

const Try = struct { []const u8, []const u8, linux.E };

test "each way past the walls goes through outside, and is refused inside" {
    var place = try Place.make();
    defer place.deinit();
    const secret = try place.at("outside/file");
    try place.top.folder.dir.symLink(io, "../outside/file", "given/way out", .{});

    const loopback: std.Io.net.IpAddress = .{ .ip4 = .loopback(0) };
    var server = try loopback.listen(io, .{});
    defer server.deinit(io);
    const port = try place.text("{d}", .{server.socket.address.getPort()});
    const unnamed = try place.text("@bulkhead-{d}", .{linux.getpid()});
    const sockets = [_][:0]const u8{ unnamed, try place.at("outside/socket"), try place.at("given/socket") };
    var listening: [sockets.len]linux.fd_t = undefined;
    for (&listening, sockets) |*socket, name| socket.* = try listenAt(name);
    defer for (listening) |socket| {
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
        .{ "write", try place.at("shown/file"), .ROFS },
        .{ "write", try place.at("shown/new"), .ROFS },
        .{ "mode", try place.at("shown/file"), .ROFS },
        .{ "connect", port, .CONNREFUSED },
        .{ "route", "443", .NETUNREACH },
        .{ "local", sockets[0], .PERM },
        .{ "local", sockets[1], .PERM },
        .{ "local", sockets[2], .PERM },
        .{ "vsock", "", .PERM },
        .{ "namespace", "", .PERM },
        .{ "clone", "", .PERM },
        .{ "ring", "", .PERM },
        .{ "traced", "", .PERM },
        .{ "keys", "", .PERM },
        .{ "signal", try place.text("{d}", .{own}), .SRCH },
        .{ "descriptor", try place.text("{d}", .{left_open}), .BADF },
        // What was given is there, so none of these is refused for all being so.
        .{ "read", try place.at("shown/file"), .SUCCESS },
        .{ "write", try place.at("given/new"), .SUCCESS },
        .{ "mode", try place.at("given/new"), .SUCCESS },
    }) |each| {
        const way, const what, const wanted = each;
        const outside = try place.outside(way, what);
        const inside = try place.inside(try place.plan(way, what));
        if (outside == 0 and inside == @backingInt(wanted)) continue;
        failed += 1;
        std.debug.print("{s} {s}: outside {d}, inside {d}, not {t}\n", .{ way, what, outside, inside, wanted });
    }
    try std.testing.expectEqual(0, failed);
}

test "what the first process inside has open, the program does not open" {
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
    if (given_file.walls != .made) return error.SkipZigTest;
    var place = try Place.make();
    defer place.deinit();
    var beside = try std.process.spawn(io, .{ .argv = &.{ "/bin/sleep", "60" }, .stdin = .ignore });
    defer beside.kill(io);
    try std.testing.expectEqual(0, try place.inside(try place.plan("signal-all", try place.text("{d}", .{beside.id.?}))));
    // Asleep still. One that has ended is there to be waited for, but reads as that.
    var buffer: [512]u8 = undefined;
    const stat = try std.Io.Dir.cwd().readFile(io, try place.text("/proc/{d}/stat", .{beside.id.?}), &buffer);
    try std.testing.expectEqual('S', @import("quiet.zig").stateIn(stat).?);
}

test "of what the system shows with the processes, a program writes a process's own alone" {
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
    const socket_path = try place.at("given/socket");
    const socket = try listenAt(socket_path);
    defer _ = linux.close(socket);
    const hosted = given_file.walls == .made;
    for ([_]Try{
        .{ "connect", try place.text("{d}", .{server.socket.address.getPort()}), .SUCCESS },
        .{ "route", "443", .SUCCESS },
        .{ "read", "/etc/resolv.conf", .SUCCESS },
        .{ "local", socket_path, .PERM },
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
