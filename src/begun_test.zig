//! All the caller does, with a helper that makes no walls: the order sent, the words heard, what
//! is asked and answered, and the ends. It needs nothing of the system's, so it runs on every one.
const std = @import("std");
const conduit = @import("conduit");
const root = @import("root.zig");
const start = @import("start.zig");

const io = std.testing.io;
const gpa = std.testing.allocator;
const expect = std.testing.expect;

/// A folder with the helper in it, and one for what a start makes.
const Place = struct {
    folder: std.testing.TmpDir,
    path: [:0]const u8,
    helper: []const u8,
    temporary: []const u8,

    fn make() !Place {
        var folder = std.testing.tmpDir(.{});
        errdefer folder.cleanup();
        try folder.dir.writeFile(io, .{ .sub_path = "helper.exe", .data = @embedFile("stand_in"), .flags = .{ .permissions = .executable_file } });
        try folder.dir.createDir(io, "temporary", .default_dir);
        try folder.dir.createDir(io, "given", .default_dir);
        const path = try folder.dir.realPathFileAlloc(io, ".", gpa);
        errdefer gpa.free(path);
        const helper = try std.Io.Dir.path.join(gpa, &.{ path, "helper.exe" });
        errdefer gpa.free(helper);
        return .{ .folder = folder, .path = path, .helper = helper, .temporary = try std.Io.Dir.path.join(gpa, &.{ path, "temporary" }) };
    }

    fn deinit(place: *Place) void {
        gpa.free(place.temporary);
        gpa.free(place.helper);
        gpa.free(place.path);
        place.folder.cleanup();
    }

    /// A start whose helper does what `does` says, as far as its first word.
    fn begin(place: Place, does: []const u8, report: *root.Report) !root.Started {
        const given = try std.Io.Dir.path.join(gpa, &.{ place.path, "given" });
        defer gpa.free(given);
        var first = try start.launch(gpa, io, .{
            .argv = &.{ place.helper, does },
            .cwd = given,
            .folders = &.{.{ .path = given, .access = .write }},
        }, .{ .helper = place.helper, .temporary = place.temporary }, .program);
        errdefer start.drop(&first, io, report);
        return start.begun(&first, io, report);
    }

    /// Whether nothing a start made is left.
    fn isClear(place: Place) !bool {
        var folder = try place.folder.dir.openDir(io, "temporary", .{ .iterate = true });
        defer folder.close(io);
        var each = folder.iterate();
        return try each.next(io) == null;
    }
};

test "a start is handed on, is asked and answers, ends with its caller, and leaves no folder" {
    var place = try Place.make();
    defer place.deinit();
    var report: root.Report = .{};
    var program = try place.begin("stands", &report);
    defer program.deinit(io);
    try expect(!try place.isClear());
    for (0..3) |_| {
        try program.pause(io);
        try program.unpause(io);
    }
    try program.finish(io);
    const term = try program.child.wait(io);
    try expect(term == .exited and term.exited == 7);
    try expect(try place.isClear());
    try std.testing.expectError(error.Ended, program.pause(io));
    try std.testing.expectEqual(null, try program.over(io));
}

test "the limit a program was ended for is heard, before its end or after" {
    var place = try Place.make();
    defer place.deinit();
    var report: root.Report = .{};
    var program = try place.begin("passes", &report);
    defer program.deinit(io);
    _ = try program.child.wait(io);
    try std.testing.expectEqual(.time, try program.over(io));
    try std.testing.expectEqual(.time, try program.over(io));
    try std.testing.expectError(error.Ended, program.pause(io));
}

test "a start refused names the step, one with no word is a helper that failed, and neither leaves a folder" {
    var place = try Place.make();
    defer place.deinit();
    var report: root.Report = .{};
    try std.testing.expectError(error.SetupFailed, place.begin("refuses", &report));
    try std.testing.expectEqualStrings("a step", report.failed.?.name());
    try std.testing.expectEqual(13, report.failed.?.code);
    try std.testing.expectError(error.HelperFailed, place.begin("dies", &report));
    try expect(try place.isClear());
}

test "a helper that could not show that all has ended is heard, at the end of a start and at a refusal" {
    if (!start.system.tells_of_end) return error.SkipZigTest;
    var place = try Place.make();
    defer place.deinit();
    var report: root.Report = .{};
    {
        var program = try place.begin("leaves", &report);
        defer program.deinit(io);
        try std.testing.expectError(error.NotShownToEnd, program.finish(io));
        // The rest of an end is done all the same.
        try expect(try place.isClear());
        try std.testing.expectError(error.Ended, program.pause(io));
        try expect(!report.not_shown);
    }
    try std.testing.expectError(error.SetupFailed, place.begin("refuses_and_leaves", &report));
    try std.testing.expectEqualStrings("a step", report.failed.?.name());
    try expect(report.not_shown);
    report = .{};
    try std.testing.expectError(error.SetupFailed, place.begin("refuses", &report));
    try expect(!report.not_shown);
}

test "a pause or its end that could not be shown is told as that, each time, and the program is ended as any other" {
    var place = try Place.make();
    defer place.deinit();
    var report: root.Report = .{};
    var program = try place.begin("falls_short", &report);
    defer program.deinit(io);
    for (0..2) |_| {
        try std.testing.expectError(error.NotShownToPause, program.pause(io));
        try std.testing.expectError(error.NotShownToUnpause, program.unpause(io));
    }
    try program.finish(io);
    try expect(try place.isClear());
}

test "a wait for an end that does not come can be canceled, and is not made again" {
    if (!start.system.tells_of_end) return error.SkipZigTest;
    var place = try Place.make();
    defer place.deinit();
    var report: root.Report = .{};
    var program = try place.begin("goes_on", &report);
    defer program.deinit(io);
    var ending = try io.concurrent(root.Started.finish, .{ &program, io });
    try io.sleep(.fromMilliseconds(100), .awake);
    try std.testing.expectError(error.Canceled, ending.cancel(io));
}

test "a folder to read that a link leads into one to write is refused, as if it were named itself" {
    var place = try Place.make();
    defer place.deinit();
    try place.folder.dir.createDirPath(io, "given/kept");
    // It takes a right that not every user of Windows has.
    place.folder.dir.symLink(io, "given/kept", "beside", .{ .is_directory = true }) catch return error.SkipZigTest;
    const given = try std.Io.Dir.path.join(gpa, &.{ place.path, "given" });
    defer gpa.free(given);
    const beside = try std.Io.Dir.path.join(gpa, &.{ place.path, "beside" });
    defer gpa.free(beside);
    // Whoever may write above it could rename it, and make another in its place.
    const plan: root.Plan = .{ .argv = &.{ place.helper, "stands" }, .cwd = given, .folders = &.{ .{ .path = given, .access = .write }, .{ .path = beside, .access = .read } } };
    try plan.check();
    try std.testing.expectError(error.ReadInsideWritten, start.launch(gpa, io, plan, .{ .helper = place.helper, .temporary = place.temporary }, .program));
    try expect(try place.isClear());
}

test "a terminal is refused by name, before anything is made" {
    // Not opened, as it is never looked at.
    var terminal: conduit.Pty = undefined;
    const plan: root.Plan = .{ .argv = &.{"/bin/sh"}, .cwd = "/", .folders = &.{} };
    const options: root.Options = .{ .stdio = .{ .pty = &terminal } };
    var report: root.Report = .{};
    try std.testing.expectError(error.NoTerminal, root.start(gpa, io, plan, options, &report));
    try std.testing.expectError(error.NoTerminal, root.check(gpa, io, plan, options));
}
