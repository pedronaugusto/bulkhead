//! What is Linux's of the caller's side: the helper run from memory, and what each refused step
//! means for a plan.
const std = @import("std");
const own = @import("aegis").own;
const plan_file = @import("plan.zig");
const promise_file = @import("promise.zig");
const report_file = @import("report.zig");
const wire = @import("wire.zig");
const system = @import("linux/system.zig");

pub const possible = true;
/// A control group holds all limits but the time. Without one most are looked at.
pub const has_groups = true;
/// Where no namespace may be made, Landlock and seccomp hold most of it.
pub const can_do_without_namespaces = true;

/// Makes a folder that is this user's alone.
pub fn makeFolder(_: std.mem.Allocator, io: std.Io, path: []const u8) !void {
    try std.Io.Dir.createDirAbsolute(io, path, .fromMode(0o700));
}

/// The helper, as a path to start.
pub const Program = struct {
    path: []const u8,
    /// Where the one at `path` is in memory: open until what is there has been started.
    file: ?own.File,

    /// The one at `installed`, or the one carried here, written to memory: no folder of the
    /// machine has to let programs be run from it.
    pub fn open(arena: std.mem.Allocator, io: std.Io, _: []const u8, installed: ?[]const u8) !Program {
        if (installed) |path| return .{ .path = path, .file = null };
        const made = system.memoryFile("bulkhead-helper");
        if (!made.passed()) return error.HelperFailed;
        const memory: std.Io.File = .{ .handle = made.file(), .flags = .{ .nonblocking = false } };
        errdefer memory.close(io);
        try memory.writeStreamingAll(io, @embedFile("helper"));
        // By this process's number: the child that opens it has no such file of its own any more.
        return .{ .path = try arena.print("/proc/{d}/fd/{d}", .{ system.ownProcess(), memory.handle }), .file = .init(memory) };
    }
};

pub fn temporary(_: std.mem.Allocator) error{ OutOfMemory, NoFolderOfItsOwn }![]const u8 {
    return "/tmp";
}

/// What starts the helper at `path`: itself, or, where it needs a control group, the user's
/// systemd, which makes one and becomes it. A group a login or a service is in cannot be divided.
pub fn command(arena: std.mem.Allocator, path: []const u8, grouped: bool) ![]const []const u8 {
    const asked = [_][]const u8{ "/usr/bin/systemd-run", "--user", "--scope", "--quiet", "--collect", "-p", "Delegate=yes", "--" };
    return std.mem.concat(arena, []const u8, &.{ if (grouped) &asked else &.{}, &.{path} });
}

/// The variables `command` needs, none of which goes on to the program.
pub fn variables(arena: std.mem.Allocator, into: *std.process.Environ.Map, grouped: bool) !void {
    if (!grouped) return;
    try into.put("XDG_RUNTIME_DIR", try arena.print("/run/user/{d}", .{system.userId()}));
}

/// Whether the step that was refused is the control group's.
pub fn isGroups(step: []const u8) bool {
    return std.mem.startsWith(u8, step, "control group");
}

/// Puts the answer to each promise of `plan` in `report`. `refused` is the step of the trial that
/// the system refused, null where all stood, and `by` what it stood by.
pub fn answer(plan: plan_file.Plan, refused: ?[]const u8, by: wire.Order.By, report: *report_file.Report) void {
    var asked = plan.asked().iterator();
    while (asked.next()) |promise| report.answers.set(promise, switch (promise) {
        // Said whatever came of the trial: no other wall holds it.
        .processor => if (!by.group) .{ .unavailable = .group_refused } else if (refused) |step| .{ .unavailable = cause(step) } else .enforced,
        .memory => if (refused) |step| .{ .unavailable = cause(step) } else if (by.group) .enforced else .{ .partial = .initOne(.held_outside) },
        // To start no other at all is a wall without a group too.
        .processes => if (refused) |step| .{ .unavailable = cause(step) } else if (by.group or plan.limits.processes == 1) .enforced else .sampled,
        .processor_time => if (refused) |step| .{ .unavailable = cause(step) } else if (by.group) .sampled else .{ .partial = .initOne(.let_go) },
        // One wall refused, and nothing is started: what the others would have held is not said.
        .files => if (refused) |step| .{ .unavailable = cause(step) } else if (by.namespaces) .enforced else .{ .partial = .initMany(&.{ .mode_outside, .others_seen }) },
        .network, .ending, .time => if (refused) |step| .{ .unavailable = cause(step) } else .enforced,
        .hosts => .{ .unavailable = .unwritten },
    });
}

fn cause(step: []const u8) promise_file.Cause {
    // Its own two steps: a kernel without it refuses to say which version it has.
    if (std.mem.startsWith(u8, step, "Landlock")) return .landlock_missing;
    return if (std.mem.startsWith(u8, step, "namespace")) .namespaces_refused else .step_refused;
}
