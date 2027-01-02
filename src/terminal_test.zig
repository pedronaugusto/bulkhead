//! Programs on a terminal of their own: what is there for one without walls is there inside.
const std = @import("std");
const conduit = @import("conduit");
const root = @import("root.zig");
const given_file = @import("given.zig");
const Given = given_file.Given;

const io = std.testing.io;
const gpa = std.testing.allocator;
const expect = std.testing.expect;

/// Long enough for the busiest machine, as nothing that goes well waits for it.
const patience: std.Io.Timeout = .{ .duration = .{ .raw = .fromSeconds(60), .clock = .awake } };

/// The shell on a terminal, and what is said on it.
const Spoken = struct {
    given: Given,
    terminal: conduit.Pty,
    program: root.Started,
    buffer: [4096]u8 = undefined,
    talk: conduit.Expect = undefined,

    /// It stays where it is until `end`.
    fn begin(spoken: *Spoken, script: []const u8) !void {
        try spoken.beginUnread(script, .{});
        errdefer spoken.end();
        try spoken.talk.start(io);
    }

    /// As `begin`, with nobody reading the terminal yet.
    fn beginUnread(spoken: *Spoken, script: []const u8, limits: root.Limits) !void {
        var given = try Given.make();
        errdefer given.deinit();
        var terminal: conduit.Pty = try .open(gpa, io, .{ .rows = 31, .cols = 97 });
        errdefer terminal.close(io);
        spoken.* = .{ .given = given, .terminal = terminal, .program = undefined };
        spoken.program = try given_file.startedWith(.{
            .argv = &.{ "/bin/sh", "-c", script },
            .cwd = given.path,
            .folders = &.{.{ .path = given.path, .access = .write }},
            .limits = limits,
        }, .{ .stdio = .{ .pty = &spoken.terminal } });
        spoken.terminal.releaseSlave(io);
        spoken.talk = spoken.program.child.expect(&spoken.buffer).?;
    }

    fn hears(spoken: *Spoken, what: []const u8) !void {
        _ = spoken.talk.until(io, what, patience) catch |err| {
            std.debug.print("{t}, waiting for \"{s}\" after \"{s}\"\n", .{ err, what, spoken.talk.pending(io) });
            return err;
        };
    }

    fn ends(spoken: *Spoken) !conduit.Child.Term {
        return (try spoken.program.child.waitTimeout(io, patience)) orelse error.StillRunning;
    }

    fn end(spoken: *Spoken) void {
        spoken.talk.deinit(io);
        spoken.program.deinit(io);
        spoken.terminal.close(io);
        spoken.given.deinit();
    }
};

test "a program has a terminal: it is one, has a name, a size and its changes, and is read and written by every name" {
    var spoken: Spoken = undefined;
    try spoken.begin(
        \\test -t 0 && test -t 1 && test -t 2 && echo three
        \\test -c "$(tty)" && echo named
        \\echo by-name > "$(tty)"; echo by-tty > /dev/tty; echo by-stream > /dev/stderr
        \\stty size
        \\trap 'stty size; exit 7' WINCH
        \\read line < /dev/tty; echo "read $line"
        \\while :; do sleep 0.05; done
    );
    defer spoken.end();
    for ([_][]const u8{ "three", "named", "by-name", "by-tty", "by-stream", "31 97" }) |said| try spoken.hears(said);
    try spoken.talk.send(io, "typed\n");
    try spoken.hears("read typed");
    try spoken.terminal.resize(io, .{ .rows = 12, .cols = 34 });
    try spoken.hears("12 34");
    const term = try spoken.ends();
    try expect(term == .exited and term.exited == 7);
    try std.testing.expectError(error.EndOfStream, spoken.talk.until(io, "more", patience));
}

test "what is typed interrupts a program on a terminal" {
    var spoken: Spoken = undefined;
    try spoken.begin("echo begun; exec sleep 600");
    defer spoken.end();
    try spoken.hears("begun");
    try spoken.talk.send(io, "\x03");
    const term = try spoken.ends();
    try expect(term == .signal and term.signal == .INT);
}

test "what is typed interrupts and stops the jobs of a shell on a terminal, and not the shell" {
    var spoken: Spoken = undefined;
    try spoken.begin("echo begun; exec /bin/sh -i");
    defer spoken.end();
    try spoken.hears("begun");
    // What is typed is shown as well, so no word waited for is typed as it is.
    try spoken.talk.send(io, "sh -c 'echo fir\"\"st; sleep 600'\n");
    try spoken.hears("first");
    try spoken.talk.send(io, "\x03");
    try spoken.talk.send(io, "echo interrup\"\"ted $?\n");
    try spoken.hears("interrupted 130");
    try spoken.talk.send(io, "sh -c 'echo sec\"\"ond; sleep 600'\n");
    try spoken.hears("second");
    try spoken.talk.send(io, "\x1a");
    try spoken.hears("topped");
    try spoken.talk.send(io, "echo go\"\"es on\n");
    try spoken.hears("goes on");
    try spoken.talk.send(io, "kill %1; kill -CONT %1; wait; exit 5\n");
    const term = try spoken.ends();
    try expect(term == .exited and term.exited == 5);
}

test "a program whose terminal is closed hears of it and ends, and one that is paused on it goes on" {
    var spoken: Spoken = undefined;
    try spoken.begin("while :; do echo on; sleep 0.02; done");
    var closed = false;
    defer if (closed) {
        spoken.program.deinit(io);
        spoken.given.deinit();
    } else spoken.end();
    try spoken.hears("on");
    try spoken.program.pause(io);
    // What it wrote before is read, and nothing comes after it.
    try io.sleep(.fromMilliseconds(200), .awake);
    spoken.talk.discard(io);
    try std.testing.expectError(error.Timeout, spoken.talk.until(io, "on", .{ .duration = .{ .raw = .fromMilliseconds(200), .clock = .awake } }));
    try spoken.program.unpause(io);
    try spoken.hears("on");
    spoken.talk.deinit(io);
    spoken.terminal.close(io);
    closed = true;
    const term = try spoken.ends();
    try expect(term == .signal and term.signal == .HUP);
}

test "what a program wrote on its terminal and nobody read keeps it neither past its time nor from being ended" {
    var timed: Spoken = undefined;
    try timed.beginUnread("echo unread; sleep 600", .{ .time = .fromMilliseconds(300) });
    defer timed.end();
    _ = try timed.ends();
    try std.testing.expectEqual(root.Limit.time, try timed.program.over(io));

    var ended: Spoken = undefined;
    try ended.beginUnread("echo unread; echo > begun; sleep 600", .{});
    defer ended.end();
    _ = try given_file.grown(ended.given, "begun", 0);
}

test "a check tries a terminal of its own, and leaves the caller's alone" {
    var given = try Given.make();
    defer given.deinit();
    var terminal: conduit.Pty = try .open(gpa, io, .{});
    defer terminal.close(io);
    const plan: root.Plan = .{ .argv = &.{"/bin/sh"}, .cwd = given.path, .folders = &.{.{ .path = given.path, .access = .write }} };
    const with = try root.check(gpa, io, plan, .{ .stdio = .{ .pty = &terminal } });
    const without = try root.check(gpa, io, plan, .{});
    try expect(std.meta.eql(with.answers, without.answers));
    try expect(terminal.slaveHandle() != null);
}
