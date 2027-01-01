const std = @import("std");
const expect = std.testing.expect;
const linux_caller = @import("../linux.zig");
const report_file = @import("../report.zig");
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
        linux_caller.answer(.{ .argv = &.{"/bin/true"}, .cwd = "/" }, step, false, &report);
        try std.testing.expectEqual(.landlock_missing, report.answers.get(.files).?.unavailable);
    }
}
