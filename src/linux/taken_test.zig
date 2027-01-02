//! The limits where no control group holds them, on a machine that may have one all the same.
const std = @import("std");
const given_file = @import("../given.zig");
const linux_caller = @import("../linux.zig");
const root = @import("../root.zig");
const taken = @import("taken.zig");
const Given = given_file.Given;

const io = std.testing.io;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

test "a process is read as the system tells of it, whatever it is called" {
    const stat = taken.ofProcess("7 (a) b) R 3 7 7 0 -1 4194304 90 0 0 0 12 30 5 1 20 0 4 0 5678 9000 300 1844 1 1\n").?;
    try expectEqual(3, stat.parent);
    try expectEqual(420, stat.own.raw() / std.time.ns_per_ms);
    try expectEqual(60, stat.children.raw() / std.time.ns_per_ms);
    try expectEqual(4, stat.threads);
    try expectEqual(5678, stat.began);
    try expect(!stat.has_ended);
    try expectEqual(null, taken.ofProcess("7 (a) R 3"));
    try expectEqual(null, taken.ofProcess(""));
    const said = "VmRSS:\t    900 kB\nRssAnon:\t     10 kB\nRssFile:\t    700 kB\nRssShmem:\t      2 kB\n";
    try expectEqual(12 * 1024, taken.sumOf(said, &.{ "RssAnon:", "RssShmem:", "VmSwap:" }));
}

test "without a control group the answers say how far each limit is held" {
    var report: root.Report = .{};
    var plan: root.Plan = .{ .argv = &.{"/bin/true"}, .cwd = "/", .limits = .{ .memory = .fromRaw(1), .processor = 1, .processor_time = .fromSeconds(1), .processes = 2 } };
    linux_caller.answer(plan, null, .{}, &report);
    try expect(report.answer(.memory).?.partial.eql(.initOne(.held_outside)));
    try expect(report.answer(.processor_time).?.partial.eql(.initOne(.let_go)));
    try expectEqual(.group_refused, report.answer(.processor).?.unavailable);
    try expect(report.answer(.processes).? == .sampled);
    plan.limits.processes = 1;
    linux_caller.answer(plan, null, .{}, &report);
    try expect(report.answer(.processes).? == .enforced);
}

/// With namespaces where this machine lets them be made, and without.
const ways: []const bool = if (given_file.walls == .lesser) &.{false} else &.{ true, false };

/// How the shell with `script` ended behind walls that stand, its limits looked at, and for which.
fn ended(namespaces: bool, limits: root.Limits, script: []const u8) !struct { over: ?root.Limit, status: ?u8 } {
    var given = try Given.make();
    defer given.deinit();
    const plan: root.Plan = .{
        .argv = &.{ "/bin/sh", "-c", script },
        .cwd = given.path,
        .folders = &.{.{ .path = given.path, .access = .write }},
        .limits = limits,
    };
    var unlimited = plan;
    unlimited.limits = .{};
    // Skips where the machine makes no walls at all.
    var first = try given_file.started(unlimited);
    first.deinit(io);

    var program = try given_file.startedBy(plan, namespaces);
    defer program.deinit(io);
    const term = try program.child.wait(io);
    const over = try program.over(io);
    try program.finish(io);
    return .{ .over = over, .status = if (term == .exited) std.math.cast(u8, term.exited) else null };
}

/// No limit that is meant: a test that waits for one ends by it.
const long: std.Io.Duration = .fromSeconds(60);

test "what goes past a limit is ended for it where no control group holds it" {
    const Case = struct { root.Limits, []const u8, root.Limit };
    for ([_]Case{
        // `tail` keeps a line that does not end.
        .{ .{ .time = long, .memory = .fromRaw(48 << 20) }, "head -c 400000000 /dev/zero | tail -n 1 > /dev/null; sleep 60", .memory },
        .{ .{ .time = long, .processes = 6 }, "for i in 1 2 3 4 5 6 7 8 9; do sleep 60 & done; wait", .processes },
        .{ .{ .time = long, .processor_time = .fromMilliseconds(300) }, "while :; do :; done", .processor_time },
        // Each too short for a look, or nearly.
        .{ .{ .time = long, .processor_time = .fromMilliseconds(300) }, "while :; do /bin/sh -c :; done", .processor_time },
        // In one the shell has let go of.
        .{ .{ .time = long, .processor_time = .fromMilliseconds(300) }, "(sh -c 'while :; do :; done' &); sleep 60", .processor_time },
    }) |case| {
        const limits, const script, const limit = case;
        errdefer std.debug.print("{t}: {s}\n", .{ limit, script });
        for (ways) |namespaces| try expectEqual(limit, (try ended(namespaces, limits, script)).over);
    }
}

test "what stays within its limits ends by itself where no control group holds them" {
    for (ways) |namespaces| {
        const within = try ended(namespaces, .{ .time = long, .memory = .fromRaw(256 << 20), .processes = 8, .processor_time = .fromSeconds(30) }, "sleep 0.3 | sleep 0.3; exit 7");
        try expectEqual(null, within.over);
        try expectEqual(7, within.status);
    }
}

test "a program that is to be alone starts no other where no control group holds it" {
    for (ways) |namespaces| {
        const alone = try ended(namespaces, .{ .time = long, .processes = 1 }, "echo here; (exit 0) || exit 1; exit 9");
        try expectEqual(null, alone.over);
        // The shell gives up where it cannot start one: with what number is its own affair.
        try expect(alone.status != null and alone.status.? != 9);
        try expectEqual(5, (try ended(namespaces, .{ .time = long, .processes = 1 }, "exit 5")).status);
    }
}
