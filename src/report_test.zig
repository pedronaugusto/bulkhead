const std = @import("std");
const plan_file = @import("plan.zig");
const promise_file = @import("promise.zig");
const report_file = @import("report.zig");

const Plan = plan_file.Plan;
const Report = report_file.Report;
const Promise = promise_file.Promise;
const Gap = promise_file.Gap;
const expectEqual = std.testing.expectEqual;

const plain: Plan = .{
    .argv = &.{"/usr/bin/true"},
    .cwd = "/work",
    .folders = &.{.{ .path = "/work", .access = .write }},
};

/// A report in which every promise `plan` asks for is enforced.
fn whole(plan: Plan) Report {
    var report: Report = .{};
    var asked = plan.asked().iterator();
    while (asked.next()) |promise| report.answers.set(promise, .enforced);
    return report;
}

test "a promise with no answer is not held" {
    for (std.enums.values(Promise)) |promise| {
        if (!plain.asked().contains(promise)) continue;
        var report = whole(plain);
        try expectEqual(null, report.refused(plain));
        report.answers.set(promise, null);
        try expectEqual(promise, report.refused(plain));
    }
}

test "what is not asked for refuses nothing" {
    var report = whole(plain);
    report.answers.set(.memory, .{ .unavailable = .system_unknown });
    try expectEqual(null, report.refused(plain));
}

test "a sampled limit is held only where that limit is accepted so" {
    var plan = plain;
    plan.limits = .{ .memory = .fromRaw(1 << 20), .processes = 4 };
    var report = whole(plan);
    report.answers.set(.memory, .sampled);
    try expectEqual(.memory, report.refused(plan));
    plan.accept = &.{.{ .sampled = .processes }};
    try expectEqual(.memory, report.refused(plan));
    plan.accept = &.{ .{ .sampled = .processes }, .{ .sampled = .memory } };
    try expectEqual(null, report.refused(plan));
}

test "accepting one gap accepts no other, nor a limit that is only sampled" {
    var plan = plain;
    plan.network = .{ .hosts = &.{} };
    plan.limits = .{ .memory = .fromRaw(1 << 20), .processor_time = .fromSeconds(1) };
    for (std.enums.values(Gap)) |gap| for (std.enums.values(Gap)) |accepted| {
        var report = whole(plan);
        report.answers.set(gap.promise(), .{ .partial = gap });
        plan.accept = &.{.{ .partial = accepted }};
        try expectEqual(if (gap == accepted) null else gap.promise(), report.refused(plan));
        report.answers.set(gap.promise(), .sampled);
        try expectEqual(gap.promise(), report.refused(plan));
    };
}

test "what is unavailable is held by no word of the caller's" {
    var plan = plain;
    plan.accept = &.{ .{ .sampled = .files }, .{ .partial = .mode_outside } };
    var report = whole(plan);
    report.answers.set(.files, .{ .unavailable = .landlock_missing });
    try expectEqual(.files, report.refused(plan));
}

test "a report reads as a line for each promise asked for" {
    var report = whole(plain);
    report.answers.set(.files, .{ .partial = .mode_outside });
    report.failed = .of("the mount namespace", 13);
    report.group = .of("control group: the one of memory", 2);
    var buffer: [512]u8 = undefined;
    const text = try std.mem.print(&buffer, "{f}", .{report});
    try std.testing.expectEqualStrings(
        \\files: partial: the program sees that a file outside is there and can change its mode, but not read or write it
        \\network: enforced
        \\ending: enforced
        \\the system refused the mount namespace: 13
        \\the system refused control group: the one of memory: 2
        \\
    , text);
}
