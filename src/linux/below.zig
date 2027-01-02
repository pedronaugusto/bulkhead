//! What the system says of a process and of all below it, for a test that waited in vain: who waits
//! for whom, who is in front on the terminal, and which signals each has pending, passes over or
//! has a word of its own for.
const std = @import("std");

/// The lines of `/proc/<process>/status` that are told.
const told = [_][]const u8{ "SigPnd", "ShdPnd", "SigBlk", "SigIgn", "SigCgt" };

/// Writes it where a test's failure is written. One that ends meanwhile is left out.
pub fn print(io: std.Io, process: std.posix.pid_t) void {
    printAll(io, process) catch |err| std.debug.print(" told no further: {t}\n", .{err});
}

fn printAll(io: std.Io, process: std.posix.pid_t) (std.mem.PrintError || std.fmt.ParseIntError)!void {
    var path: [64]u8 = undefined;
    var line: [512]u8 = undefined;
    var stat: [512]u8 = undefined;
    var status: [4096]u8 = undefined;
    const command = read(io, &path, process, "cmdline", &line) orelse return;
    std.mem.replaceScalar(u8, command, 0, ' ');
    const state = read(io, &path, process, "stat", &stat) orelse return;
    std.debug.print("{d} {s}\n  {s}\n ", .{ process, command, std.mem.trimEnd(u8, state, "\n") });
    var lines = std.mem.splitScalar(u8, read(io, &path, process, "status", &status) orelse "", '\n');
    while (lines.next()) |each| for (told) |name| {
        if (std.mem.startsWith(u8, each, name)) std.debug.print(" {s}", .{each});
    };
    var waits: [64]u8 = undefined;
    std.debug.print(" waits in {s}\n", .{read(io, &path, process, "wchan", &waits) orelse "what it does not say"});

    var task: [32]u8 = undefined;
    const children = try std.mem.print(&task, "task/{d}/children", .{process});
    var numbers: [512]u8 = undefined;
    var below = std.mem.tokenizeScalar(u8, read(io, &path, process, children, &numbers) orelse return, ' ');
    while (below.next()) |number| try printAll(io, try std.fmt.parseInt(std.posix.pid_t, number, 10));
}

fn read(io: std.Io, path: *[64]u8, process: std.posix.pid_t, name: []const u8, buffer: []u8) ?[]u8 {
    const at = std.mem.print(path, "/proc/{d}/{s}", .{ process, name }) catch return null;
    return std.Io.Dir.cwd().readFile(io, at, buffer) catch null;
}
