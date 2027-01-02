//! A caller that is killed, for the tests alone: it starts a program that writes for as long as it
//! runs, and ends itself, or is ended, with all that still there.
const builtin = @import("builtin");
const std = @import("std");
const root = @import("root.zig");
const start = @import("start.zig");

/// How far it comes.
pub const End = enum {
    /// It has started the program, and waits to be killed.
    started,
    /// The helper has been started, and has said nothing yet.
    launched,
    /// The same, with a control group still to be asked for.
    launched_grouped,
};

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const given, const temporary = .{ args[2], args[3] };
    const end = std.meta.stringToEnum(End, args[1]) orelse return error.UnknownWord;
    const is_windows = builtin.target.os.tag == .windows;
    const plan: root.Plan = .{
        // Of the tests' own programs where the system has no shell that is the same everywhere.
        .argv = if (is_windows) &.{ try std.Io.Dir.path.join(init.arena.allocator(), &.{ given, "breaker.exe" }), "beat", "left" } else &.{ "/bin/sh", "-c", "while :; do echo on >> left; sleep 0.02; done" },
        .accept = @import("given.zig").accepted,
        .cwd = given,
        .folders = &.{.{ .path = given, .access = .write }},
        .limits = .{ .processes = if (end == .launched_grouped) 16 else null },
    };
    const options: root.Options = .{ .temporary = temporary };
    var report: root.Report = .{};
    switch (end) {
        .started => {
            _ = try root.start(init.gpa, init.io, plan, options, &report);
            try init.io.sleep(.fromSeconds(60), .awake);
        },
        .launched, .launched_grouped => _ = try start.launch(init.gpa, init.io, plan, options, .program, .{ .group = end == .launched_grouped, .namespaces = @import("given.zig").walls != .lesser }),
    }
    if (is_windows) @import("windows/system.zig").ExitProcess(1);
    try std.posix.kill(std.posix.system.getpid(), .KILL);
    return error.StillHere;
}
