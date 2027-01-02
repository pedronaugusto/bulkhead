//! A system with no walls this package knows: every promise is unavailable, and nothing is started.
const std = @import("std");
const own = @import("aegis").own;
const plan_file = @import("plan.zig");
const report_file = @import("report.zig");
const wire = @import("wire.zig");

pub const possible = false;
pub const has_groups = false;
pub const can_do_without_namespaces = false;

pub fn makeFolder(_: std.mem.Allocator, _: std.Io, _: []const u8) error{NoFolderOfItsOwn}!void {
    return error.NoFolderOfItsOwn;
}

pub const Program = struct {
    path: []const u8,
    file: ?own.File = null,

    /// None is carried here.
    pub fn open(_: std.mem.Allocator, _: std.Io, _: []const u8, installed: ?[]const u8) error{ HelperFailed, OutOfMemory, Canceled }!Program {
        return .{ .path = installed orelse return error.HelperFailed };
    }
};

pub fn temporary(_: std.mem.Allocator) error{ OutOfMemory, NoFolderOfItsOwn }![]const u8 {
    return error.NoFolderOfItsOwn;
}

pub fn command(arena: std.mem.Allocator, path: []const u8, _: bool) error{OutOfMemory}![]const []const u8 {
    return arena.dupe([]const u8, &.{path});
}

pub fn variables(_: std.mem.Allocator, _: *std.process.Environ.Map, _: bool) error{OutOfMemory}!void {}

pub fn isGroups(_: []const u8) bool {
    return false;
}

pub fn answer(_: plan_file.Plan, _: ?[]const u8, _: wire.Order.By, _: *report_file.Report) void {}
