//! What the tests of real starts share: a folder to give, and what is known of the machine.
const builtin = @import("builtin");
const std = @import("std");
const root = @import("root.zig");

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
/// refused is a failure, or that it refuses them, so a start that goes through is one. Without it
/// a start refused is a test skipped.
pub const walls = @import("tests_options").walls;

/// What a plan of the tests accepts, so that it can start at all: this system holds `files` but for
/// one gap.
pub const accepted: []const root.Accepted = if (builtin.target.os.tag == .windows) &.{.{ .partial = .given_to_every_package }} else &.{};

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
    var program = root.start(gpa, io, plan, options, &report) catch |err| {
        // Also where the test is skipped, so that it says for what.
        std.debug.print("{t}\n{f}", .{ err, report });
        if (err != error.NotHeld or walls == .made) return err;
        return error.SkipZigTest;
    };
    if (walls == .refused) {
        program.deinit(io);
        return error.StartedAllTheSame;
    }
    return program;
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
