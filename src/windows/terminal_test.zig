//! Programs on a console of their own.
const std = @import("std");
const conduit = @import("conduit");
const given_file = @import("../given.zig");
const Given = given_file.Given;
const Place = @import("../place.zig").Place;
const system = @import("system.zig");

const io = std.testing.io;
const gpa = std.testing.allocator;
const expect = std.testing.expect;

const patience: std.Io.Timeout = .{ .duration = .{ .raw = .fromSeconds(60), .clock = .awake } };

fn hears(talk: *conduit.Expect, what: []const u8) !void {
    _ = talk.until(io, what, patience) catch |err| {
        std.debug.print("{t}, waiting for \"{s}\" after \"{f}\"\n", .{ err, what, std.zig.fmtString(talk.pending(io)) });
        return err;
    };
}

/// The system's shell with `line`, on a console: what is said has to be heard, then `typed` is typed.
fn ended(line: []const u8, said: []const []const u8, typed: []const u8, then: ?[]const u8) !conduit.Child.Term {
    var given = try Given.make();
    defer given.deinit();
    var terminal: conduit.Pty = try .open(gpa, io, .{ .rows = 31, .cols = 97 });
    defer terminal.close(io);
    var program = try given_file.startedWith(.{
        .argv = &.{ "C:\\Windows\\System32\\cmd.exe", "/d", "/q", "/v:on", "/c", line },
        .cwd = given.path,
        .folders = &.{.{ .path = given.path, .access = .write }},
        .accept = given_file.accepted,
    }, .{ .stdio = .{ .pty = &terminal } });
    defer program.deinit(io);
    terminal.releaseSlave(io);
    var buffer: [16 << 10]u8 = undefined;
    var talk = program.child.expect(&buffer).?;
    try talk.start(io);
    defer talk.deinit(io);
    for (said) |each| try hears(&talk, each);
    try talk.send(io, typed);
    if (then) |answer| try hears(&talk, answer);
    return (try program.child.waitTimeout(io, patience)) orelse error.StillRunning;
}

test "a program writes to its console and reads from it, by its streams and by the console's names" {
    const term = try ended("echo by-stream& echo by-name> CON& set /p x=ask:& echo got-!x!& exit 7", &.{ "by-stream", "by-name", "ask:" }, "typed\r", "got-typed");
    try expect(term == .exited and term.exited == 7);
}

test "a console is as wide and as high as it was asked for" {
    const term = try ended("mode con& set /p x=ask:", &.{ "31", "97", "ask:" }, "\r", null);
    try expect(term == .exited);
}

/// How a program of the tests' own ends on a console where `key` is typed once it has said `said`.
fn typedTo(way: []const u8, what: []const u8, said: ?[]const u8, key: []const u8) !conduit.Child.Term {
    var place = try Place.make();
    defer place.deinit();
    var terminal: conduit.Pty = try .open(gpa, io, .{});
    defer terminal.close(io);
    var program = try given_file.startedWith(try place.plan(way, what), .{ .stdio = .{ .pty = &terminal } });
    defer program.deinit(io);
    terminal.releaseSlave(io);
    var buffer: [16 << 10]u8 = undefined;
    var talk = program.child.expect(&buffer).?;
    try talk.start(io);
    defer talk.deinit(io);
    if (said) |word| try hears(&talk, word);
    if (key.len != 0) try talk.send(io, key);
    return (try program.child.waitTimeout(io, .{ .duration = .{ .raw = .fromSeconds(30), .clock = .awake } })) orelse {
        std.debug.print("{s} still runs, after \"{f}\"\n", .{ way, std.zig.fmtString(talk.pending(io)) });
        return error.StillRunning;
    };
}

test "Ctrl-C typed on its console ends a program, whether its caller passes that over or not" {
    defer _ = system.SetConsoleCtrlHandler(null, 0);
    for ([_]i32{ 0, 1 }) |passed_over| {
        errdefer std.debug.print("the caller passes it over: {d}\n", .{passed_over});
        try expect(system.SetConsoleCtrlHandler(null, passed_over) != 0);
        const term = try typedTo("listen", "begun", "begun", "\x03");
        try expect(term == .exited and term.exited == 0xC000013A);
    }
}

test "the events a program sends to all on its console end nothing but itself" {
    const term = try typedTo("call", "7", null, "");
    try expect(term == .exited and term.exited == 7);
}
