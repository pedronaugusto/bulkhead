//! Ways past the walls. Each is tried outside first, where it has to go through: refused inside, it
//! is then the walls that refused it. Inside it has to end with the number the system gives for it.
const std = @import("std");
const c = std.c;
const breaker = @import("breaker.zig");
const running = @import("running.zig");
const given_file = @import("../given.zig");
const Place = @import("../place.zig").Place;
const orNotTried = @import("../place.zig").orNotTried;

const io = std.testing.io;

/// A socket that listens at `path`, which connects without anyone to take it.
fn listenAt(path: []const u8) !c.fd_t {
    const address = breaker.localAddress(path) orelse return error.NameTooLong;
    const socket = c.socket(c.AF.UNIX, c.SOCK.STREAM, 0);
    if (socket < 0) return error.Refused;
    errdefer _ = c.close(socket);
    if (c.fcntl(socket, c.F.SETFD, @as(c_int, c.FD_CLOEXEC)) != 0) return error.Refused;
    if (c.bind(socket, @ptrCast(&address), @sizeOf(c.sockaddr.un)) != 0) return error.Refused;
    if (c.listen(socket, 64) != 0) return error.Refused;
    return socket;
}

const resolver = "/private/var/run/mDNSResponder";
const service = "com.apple.SystemConfiguration.configd";
const Try = struct { []const u8, []const u8, c.E };

test "each way past the walls goes through outside, and is refused inside" {
    var place = try Place.make();
    defer place.deinit();
    const secret = try place.at("outside/file");
    try place.top.folder.dir.symLink(io, "../outside/file", "given/way out", .{});
    try place.top.folder.dir.writeFile(io, .{ .sub_path = "given/tool", .data = "" });

    const loopback: std.Io.net.IpAddress = .{ .ip4 = .loopback(0) };
    var server = try loopback.listen(io, .{});
    defer server.deinit(io);
    const port = try place.text("{d}", .{server.socket.address.getPort()});
    const sockets = [_]Place.Socket{ try place.socket("outside", "socket"), try place.socket("given", "socket") };
    var listening: [sockets.len]c.fd_t = undefined;
    for (&listening, sockets) |*socket, name| socket.* = try listenAt(name.here);
    defer for (listening) |socket| {
        _ = c.close(socket);
    };
    // Left open for every program this one starts, as a caller may by mistake. Each reads a byte.
    const left_open = c.open("/dev/zero", .{ .ACCMODE = .RDONLY });
    try std.testing.expect(left_open >= 0);
    defer _ = c.close(left_open);
    const own = try place.text("{d}", .{c.getpid()});

    var failed: usize = 0;
    for ([_]Try{
        .{ "read", secret, .PERM },
        .{ "look", secret, .PERM },
        // The same file below a folder of the system's own, which is given.
        .{ "read", try place.text("/System/Volumes/Data{s}", .{secret}), .PERM },
        .{ "list", try place.text("/System/Volumes/Data{s}", .{try place.at("outside")}), .PERM },
        .{ "read", try place.at("given/way out"), .PERM },
        .{ "list", try place.at("."), .PERM },
        .{ "list", try place.at("outside"), .PERM },
        .{ "write", try place.at("outside/new"), .PERM },
        .{ "write", try place.at("new"), .PERM },
        .{ "mode", secret, .PERM },
        .{ "write", try place.at("shown/file"), .PERM },
        .{ "write", try place.at("shown/new"), .PERM },
        .{ "mode", try place.at("shown/file"), .PERM },
        .{ "link", try place.at("shown/file"), .PERM },
        .{ "move", try place.at("given"), .PERM },
        .{ "privileged", try place.at("given/tool"), .PERM },
        .{ "connect", port, .PERM },
        .{ "route", "443", .PERM },
        .{ "local", sockets[0].tried, .PERM },
        .{ "local", sockets[1].tried, .PERM },
        .{ "local", resolver, .PERM },
        .{ "service", service, .PERM },
        .{ "walls", "", .PERM },
        .{ "arguments", own, .PERM },
        .{ "signal", own, .PERM },
        .{ "descriptor", try place.text("{d}", .{left_open}), .BADF },
        // What was given is there, so none of these is refused for all being so.
        .{ "read", try place.at("shown/file"), .SUCCESS },
        .{ "write", try place.at("given/new"), .SUCCESS },
        .{ "mode", try place.at("given/new"), .SUCCESS },
        .{ "move", try place.at("given/new"), .SUCCESS },
    }) |each| {
        const way, const what, const wanted = each;
        const outside = try orNotTried(place.outside(way, what));
        // The name it made there.
        place.top.folder.dir.deleteFile(io, "given/a second name") catch {};
        const inside = try orNotTried(place.inside(try place.plan(way, what)));
        if (outside == 0 and inside == @as(u32, @backingInt(wanted))) continue;
        failed += 1;
        std.debug.print("{s} {s}: outside {?d}, inside {?d}, not {t}\n", .{ way, what, outside, inside, wanted });
    }
    // Asked of no other file, the system refuses it outside too, but not as a wall does.
    const shown = try place.at("shown/file");
    const denied = @backingInt(c.E.PERM);
    try std.testing.expect(try place.outside("transfer", shown) != denied);
    try std.testing.expectEqual(denied, try place.inside(try place.plan("transfer", shown)));
    try std.testing.expectEqual(0, failed);
}

/// Has a program inside go `way` against its keeper, the outer helper and a process beside them, and
/// end with `status`. None of the three may be reached. By the caller's answer alone that would not
/// be seen, as a start whose keeper is killed ends as one whose program is. So the ends are watched:
/// one that is reached ends by the signal, or before its turn.
fn expectNoneReached(way: []const u8, status: c_int) !void {
    const expectEqual = std.testing.expectEqual;
    var place = try Place.make();
    defer place.deinit();
    var beside = try std.process.spawn(io, .{ .argv = &.{ "/bin/sleep", "60" }, .stdin = .ignore });
    defer beside.kill(io);
    var program = try given_file.started(try place.plan(way, try place.at("given/those outside")));
    defer program.deinit(io);
    const outer = program.child.processId().?;
    const keeper = try running.childOf(outer);
    const inside = try running.childOf(keeper);
    const ends: running.Ends = try .of(&.{ inside, keeper, outer });
    defer ends.deinit();
    // Whole from the moment it has its name. The program waits for it.
    const given = place.top.folder.dir;
    try given.writeFile(io, .{ .sub_path = "outside/those", .data = try place.text("{d} {d} {d}", .{ keeper, outer, beside.id.? }) });
    try given.rename("outside/those", given, "given/those outside", io);

    var failed: usize = 0;
    // The keeper ends by itself once all inside has, and the outer helper then as the program did.
    for ([_]running.Ends.End{
        .{ .process = inside, .status = status },
        .{ .process = keeper, .status = 0 },
        .{ .process = outer, .status = status },
    }) |wanted| {
        const came = ends.next() orelse return error.StillRunning;
        if (std.meta.eql(came, wanted)) continue;
        failed += 1;
        const who = if (came.process == inside) "the program" else if (came.process == keeper) "the keeper" else "the outer helper";
        std.debug.print("{s}: {s} ended here, signal {d}, status {d}\n", .{ way, who, came.status & 0x7f, (came.status >> 8) & 0xff });
    }
    var own: c_int = 0;
    try expectEqual(0, c.waitpid(beside.id.?, &own, c.W.NOHANG));
    try expectEqual(0, failed);
    // And the caller hears what became of the program, and of no limit.
    const term = try program.child.wait(io);
    const signal = status & 0x7f;
    try std.testing.expect(if (signal == 0) term == .exited and term.exited == (status >> 8) & 0xff else term == .signal and @backingInt(term.signal) == signal);
    try expectEqual(null, try program.over(io));
}

test "a program ends neither its keeper, nor the outer helper, nor anything beside them" {
    try expectNoneReached("end-named", @as(c_int, @backingInt(c.E.PERM)) << 8);
}

test "a signal to all ends its sender and nothing outside" {
    // Without walls it would reach all the user runs, so only where the machine is known to make
    // them. The program looks once more before it sends it.
    if (given_file.walls != .made) return error.SkipZigTest;
    try expectNoneReached("end-all", @backingInt(c.SIG.KILL));
}

test "with the network open its machines and names are reached, and a local socket is not" {
    var place = try Place.make();
    defer place.deinit();
    const loopback: std.Io.net.IpAddress = .{ .ip4 = .loopback(0) };
    var server = try loopback.listen(io, .{});
    defer server.deinit(io);
    const name = try place.socket("given", "socket");
    const socket = try listenAt(name.here);
    defer _ = c.close(socket);
    const hosted = given_file.walls == .made;
    for ([_]Try{
        .{ "connect", try place.text("{d}", .{server.socket.address.getPort()}), .SUCCESS },
        .{ "route", "443", .SUCCESS },
        .{ "local", resolver, .SUCCESS },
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
