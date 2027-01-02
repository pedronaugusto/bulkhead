//! Programs on a console of their own.
const std = @import("std");
const conduit = @import("conduit");
const root = @import("../root.zig");
const given_file = @import("../given.zig");
const Given = given_file.Given;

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

test "what is typed interrupts a program on a console, and not its helper" {
    const term = try ended("set /p x=ask:& set /p y=again:", &.{"ask:"}, "\x03", null);
    try expect(term == .exited and term.exited == 0xC000013A);
}
