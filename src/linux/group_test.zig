const std = @import("std");
const expect = std.testing.expect;
const linux_caller = @import("../linux.zig");
const given_file = @import("../given.zig");
const report_file = @import("../report.zig");
const root = @import("../root.zig");
const Place = @import("../place.zig").Place;
const hasSwap = @import("group.zig").hasSwap;

test "a machine has somewhere to put memory where its file names a place beside what the lines hold" {
    const header = "Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n";
    try expect(!hasSwap(""));
    try expect(!hasSwap(header));
    try expect(hasSwap(header ++ "/dev/zram0                              partition\t8388604\t\t0\t\t100\n"));
}

test "a kernel without Landlock is named as what is missing, at either step that asks it" {
    for ([_][]const u8{ "Landlock's version", "Landlock" }) |step| {
        var report: report_file.Report = .{};
        linux_caller.answer(.{ .argv = &.{"/bin/true"}, .cwd = "/" }, step, .{}, &report);
        try std.testing.expectEqual(.landlock_missing, report.answers.get(.files).?.unavailable);
    }
}

test "a caller that is killed while its control group is asked for leaves nothing running" {
    var place = try Place.make();
    defer place.deinit();
    // The caller asks for the group itself, where a start goes on without one.
    var plan = try place.plan("read", try place.at("shown/file"));
    plan.limits.processes = 16;
    const report = try root.check(std.testing.allocator, std.testing.io, plan, .{});
    if (report.group) |step| {
        std.debug.print("this machine gives no control group: {s}: {d}\n", .{ step.name(), step.code });
        return if (given_file.walls == .made) error.NoControlGroup else error.SkipZigTest;
    }
    try @import("../caller_test.zig").killed(.launched_grouped);
}
