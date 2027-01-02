//! What the tests of real starts share: a folder to give, and what is known of the machine.
const builtin = @import("builtin");
const std = @import("std");
const root = @import("root.zig");
const start_file = @import("start.zig");

const io = std.testing.io;
const gpa = std.testing.allocator;

/// A folder to give, and its whole path.
pub const Given = struct {
    folder: std.testing.TmpDir,
    path: [:0]const u8,

    pub fn make() !Given {
        var folder = std.testing.tmpDir(.{});
        errdefer folder.cleanup();
        return .{ .folder = folder, .path = try folder.dir.realPathFileAlloc(io, ".", gpa) };
    }

    pub fn deinit(given: *Given) void {
        gpa.free(given.path);
        given.folder.cleanup();
    }
};

/// What whoever runs the tests says of the machine, by `-Dwalls`: that it makes them, so a start
/// refused is a failure, or that it is a Linux that lets no namespace be made, so each start is one
/// without. Without it a start refused is a test skipped.
pub const walls = @import("tests_options").walls;

/// What a plan of the tests accepts, so that it can start at all: this system, or this machine, holds
/// `files` but for so much.
pub const accepted: []const root.Accepted = if (builtin.target.os.tag == .windows)
    &.{.{ .partial = .given_to_every_package }}
else if (walls == .lesser)
    without_namespaces ++ &[_]root.Accepted{ .{ .partial = .held_outside }, .{ .partial = .let_go }, .{ .sampled = .processes } }
else
    &.{};

/// What a start without namespaces leaves open.
pub const without_namespaces: []const root.Accepted = &.{ .{ .partial = .mode_outside }, .{ .partial = .others_seen } };

/// As `accepted`, for a limit on the processor time.
pub const accepted_time: []const root.Accepted = accepted ++ switch (builtin.target.os.tag) {
    .macos => &[_]root.Accepted{.{ .partial = .let_go }},
    else => &[_]root.Accepted{.{ .sampled = .processor_time }},
};

/// The program started, or a skip where this machine makes no walls.
pub fn started(plan: root.Plan) !root.Started {
    return startedWith(plan, .{});
}

/// As `started`, with options.
pub fn startedWith(plan: root.Plan, options: root.Options) !root.Started {
    var report: root.Report = .{};
    var accepting: [16]root.Accepted = undefined;
    @memcpy(accepting[0..accepted.len], accepted);
    @memcpy(accepting[accepted.len..][0..plan.accept.len], plan.accept);
    var asked = plan;
    asked.accept = accepting[0 .. accepted.len + plan.accept.len];
    return root.start(gpa, io, asked, options, &report) catch |err| {
        // Also where the test is skipped, so that it says for what.
        std.debug.print("{t}\n{f}", .{ err, report });
        // As it comes, such a machine may have no control group to give either.
        const is_known = walls == .made or (walls == .lesser and report.group == null);
        if (err != error.NotHeld or is_known) return err;
        return error.SkipZigTest;
    };
}

/// The program of `plan` started on Linux with its limits looked at, and without namespaces where
/// `namespaces` is false, whatever else this machine has.
pub fn startedBy(plan: root.Plan, namespaces: bool) !root.Started {
    var report: root.Report = .{};
    var launched = try start_file.launch(gpa, io, plan, .{}, .program, .{ .namespaces = namespaces });
    return start_file.begun(&launched, io, &report) catch |err| {
        std.debug.print("{t}\n{f}", .{ err, report });
        start_file.drop(&launched, io, &report);
        // An older kernel has not what stands for them.
        if (!namespaces and walls == .not_known and err == error.SetupFailed and std.mem.startsWith(u8, report.failed.?.name(), "Landlock")) return error.SkipZigTest;
        return err;
    };
}

/// Waits until the file `name` in `given` is larger than `size`, and gives how large it is then.
pub fn grown(given: Given, name: []const u8, size: u64) !u64 {
    for (0..1000) |_| {
        const now = if (given.folder.dir.statFile(io, name, .{})) |file| file.size else |_| 0;
        if (now > size) return now;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.NotGrown;
}
