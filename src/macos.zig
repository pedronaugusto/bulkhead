//! What is macOS's of the caller's side: the helper run from a file of this start's own, and what
//! each refused step means for a plan.
const std = @import("std");
const own = @import("aegis").own;
const plan_file = @import("plan.zig");
const promise_file = @import("promise.zig");
const report_file = @import("report.zig");
const wire = @import("wire.zig");

pub const possible = true;
pub const has_groups = false;
pub const can_do_without_namespaces = false;

/// Makes a folder that is this user's alone.
pub fn makeFolder(_: std.mem.Allocator, io: std.Io, path: []const u8) !void {
    try std.Io.Dir.createDirAbsolute(io, path, .fromMode(0o700));
}

/// The helper, as a path to start.
pub const Program = struct {
    path: []const u8,
    file: ?own.File = null,

    /// The one at `installed`, or the one carried here, written to `base`, which only this user
    /// reaches: this system runs nothing from memory.
    pub fn open(arena: std.mem.Allocator, io: std.Io, base: []const u8, installed: ?[]const u8) !Program {
        if (installed) |path| return .{ .path = path };
        const path = try arena.print("{s}/helper", .{base});
        const file = try std.Io.Dir.createFileAbsolute(io, path, .{ .exclusive = true, .permissions = .fromMode(0o500) });
        defer file.close(io);
        try file.writeStreamingAll(io, @embedFile("helper"));
        return .{ .path = path };
    }
};

pub fn temporary(_: std.mem.Allocator) error{ OutOfMemory, NoFolderOfItsOwn }![]const u8 {
    return "/tmp";
}

pub fn command(arena: std.mem.Allocator, path: []const u8, _: bool) ![]const []const u8 {
    return arena.dupe([]const u8, &.{path});
}

pub fn variables(_: std.mem.Allocator, _: *std.process.Environ.Map, _: bool) !void {}

pub fn isGroups(_: []const u8) bool {
    return false;
}

/// Puts the answer to each promise of `plan` in `report`. `refused` is the step of the trial that
/// the system refused, null where all stood.
pub fn answer(plan: plan_file.Plan, refused: ?[]const u8, _: wire.Order.By, report: *report_file.Report) void {
    var asked = plan.asked().iterator();
    while (asked.next()) |promise| report.answers.set(promise, switch (promise) {
        // Said whatever came of the trial: no other machine with this system would hold them.
        .processor => .{ .unavailable = .share_not_held },
        .hosts => .{ .unavailable = .unwritten },
        else => if (refused) |step| .{ .unavailable = cause(step) } else switch (promise) {
            .memory => .sampled,
            .processor_time => .{ .partial = .initOne(.let_go) },
            // To start no other at all is a wall. To start so many is counted.
            .processes => if (plan.limits.processes == 1) .enforced else .sampled,
            else => .enforced,
        },
    });
}

fn cause(step: []const u8) promise_file.Cause {
    return if (std.mem.startsWith(u8, step, "sandbox-exec")) .sandbox_exec_missing else .step_refused;
}
