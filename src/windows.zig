//! What is Windows' of the caller's side: the helper run from a file of this start's own, and what
//! each refused step means for a plan.
const std = @import("std");
const own = @import("aegis").own;
const plan_file = @import("plan.zig");
const promise_file = @import("promise.zig");
const report_file = @import("report.zig");
const steps = @import("windows/steps.zig");
const system = @import("windows/system.zig");

pub const possible = true;
pub const has_groups = false;
/// Where the job gives no count of what is left.
pub const tells_of_end = true;
/// Who may reach a folder is in the one it is made in, and the temporary one is this user's alone.
pub const own_folder: std.Io.File.Permissions = .default_dir;

/// The helper, as a path to start.
pub const Program = struct {
    path: []const u8,
    file: ?own.File = null,

    /// The one at `installed`, or the one carried here, in a folder of `base` with nothing beside
    /// it: this system runs nothing from memory, and the program may read that folder.
    pub fn open(arena: std.mem.Allocator, io: std.Io, base: []const u8, installed: ?[]const u8) !Program {
        if (installed) |path| return .{ .path = path };
        const path = try arena.print("{s}\\root\\helper.exe", .{base});
        const file = try std.Io.Dir.createFileAbsolute(io, path, .{ .exclusive = true });
        defer file.close(io);
        try file.writeStreamingAll(io, @embedFile("helper"));
        return .{ .path = path };
    }
};

/// The folder this user has for what is not to stay.
pub fn temporary(arena: std.mem.Allocator) error{ OutOfMemory, NoFolderOfItsOwn }![]const u8 {
    var path: [system.path_most + 1]u16 = undefined;
    const length = system.GetTempPathW(path.len, &path);
    if (length == 0 or length > path.len) return error.NoFolderOfItsOwn;
    return std.unicode.wtf16LeToWtf8Alloc(arena, path[0..length]);
}

pub fn command(arena: std.mem.Allocator, path: []const u8, _: bool) ![]const []const u8 {
    return arena.dupe([]const u8, &.{path});
}

/// The one variable without which the system's network calls do not start.
pub fn variables(arena: std.mem.Allocator, into: *std.process.Environ.Map, _: bool) !void {
    var path: [system.path_most]u16 = undefined;
    const length = system.GetSystemWindowsDirectoryW(&path, path.len);
    if (length == 0 or length >= path.len) return;
    try into.put("SystemRoot", std.unicode.wtf16LeToWtf8Alloc(arena, path[0..length]) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
    });
}

pub fn isGroups(_: []const u8) bool {
    return false;
}

/// Puts the answer to each promise of `plan` in `report`. `refused` is the step of the trial that
/// the system refused, null where all stood.
pub fn answer(plan: plan_file.Plan, refused: ?[]const u8, _: bool, report: *report_file.Report) void {
    var asked = plan.asked().iterator();
    while (asked.next()) |promise| report.answers.set(promise, if (refused) |step| .{ .unavailable = cause(step) } else switch (promise) {
        .files => .{ .partial = .given_to_every_package },
        .processor_time => .sampled,
        // The helper refuses it.
        .hosts => .{ .unavailable = .unwritten },
        else => .enforced,
    });
}

fn cause(step: []const u8) promise_file.Cause {
    if (std.mem.eql(u8, step, steps.walls)) return .windows_too_old;
    if (std.mem.eql(u8, step, steps.room)) return .no_room_left;
    for ([_][]const u8{ steps.unwritten.open_network, steps.unwritten.door }) |unwritten| if (std.mem.eql(u8, step, unwritten)) return .unwritten;
    return .step_refused;
}
