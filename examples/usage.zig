//! Runs a shell that may write in one folder, has it try the folder above, and says what came of it.
//!
//! The region between the usage markers is README.md's Usage block, so what a reader copies is code
//! that was run.
const builtin = @import("builtin");
const std = @import("std");
const bulkhead = @import("bulkhead");

/// Writes in the folder it starts in, and then tries to write above it.
const command: []const []const u8 = if (builtin.target.os.tag == .windows)
    &.{ "C:\\Windows\\System32\\cmd.exe", "/c", "echo inside> made & echo outside> ..\\made" }
else
    &.{ "/bin/sh", "-c", "echo inside > made; echo outside > ../made" };

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    const out = &stdout.interface;
    defer out.flush() catch |err| std.log.warn("not all was said: {t}", .{err});
    // A folder to give, in one that is not given.
    const above = ".zig-cache/bulkhead-usage";
    const cwd = std.Io.Dir.cwd();
    try cwd.deleteTree(io, above);
    try cwd.createDirPath(io, above ++ "/given");
    defer cwd.deleteTree(io, above) catch |err| std.log.warn("{s} is left: {t}", .{ above, err });
    const folder = try cwd.realPathFileAlloc(io, above ++ "/given", gpa);
    defer gpa.free(folder);

    // --- README:usage ---

    // One folder to write in, no network, a minute at the most. What is not named is not given.
    const plan: bulkhead.Plan = .{
        .argv = command,
        .cwd = folder,
        .folders = &.{.{ .path = folder, .access = .write }},
        .limits = .{ .time = .fromSeconds(60) },
        // On Windows a program can read what the machine lets every app package read. Without this
        // line nothing is started there; elsewhere it changes nothing.
        .accept = &.{.{ .partial = .given_to_every_package }},
    };
    var report: bulkhead.Report = .{};
    var program = bulkhead.start(gpa, io, plan, .{}, &report) catch |err| {
        // Nothing was started. The report says what this machine does not hold, and why.
        try out.print("{t}\n{f}", .{ err, report });
        return if (err == error.NotHeld) {} else err;
    };
    defer program.deinit(io);
    const ended = try program.child.wait(io);
    // The limit it was ended for, or null where it ended by itself.
    const over = try program.over(io);
    // Ends what it left running.
    try program.finish(io);

    // --- README:usage ---

    try out.print("ended: {any}, over: {any}\n{f}", .{ ended, over, report });
    var given = try cwd.openDir(io, above, .{});
    defer given.close(io);
    try given.access(io, "given/made", .{});
    if (given.access(io, "made", .{})) |_| return error.WroteOutside else |err| if (err != error.FileNotFound) return err;
}
