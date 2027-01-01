const builtin = @import("builtin");
const std = @import("std");
const plan_file = @import("plan.zig");

const Plan = plan_file.Plan;
const Host = plan_file.Host;
const expect = std.testing.expect;
/// A path is one of a drive on Windows.
const top = if (builtin.target.os.tag == .windows) "C:" else "";

const sound: Plan = .{
    .argv = &.{ top ++ "/usr/bin/env", "true" },
    .cwd = top ++ "/work/project",
    .folders = &.{.{ .path = top ++ "/work", .access = .write }},
};

/// `sound` with the fields of `changes` in place of its own.
fn with(changes: anytype) Plan {
    var plan = sound;
    inline for (@typeInfo(@TypeOf(changes)).@"struct".field_names) |field| @field(plan, field) = @field(changes, field);
    return plan;
}

test "a plan with no more than it needs is sound, and closed" {
    try sound.check();
    const asked = sound.asked();
    try expect(asked.eql(.initMany(&.{ .files, .network, .ending })));
}

test "each thing asked for is asked of the walls" {
    var plan = sound;
    plan.network = .{ .hosts = &.{} };
    plan.limits = .{ .memory = .fromRaw(1), .processor = 1, .processor_time = .fromSeconds(1), .processes = 1, .time = .fromSeconds(1) };
    try plan.check();
    try expect(plan.asked().eql(.initMany(&.{ .files, .hosts, .memory, .processor, .processor_time, .processes, .time, .ending })));
    // Only the word itself opens the network.
    plan.network = .open;
    try expect(!plan.asked().contains(.network) and !plan.asked().contains(.hosts));
}

test "a plan that does not say one thing whole is refused by name" {
    const Case = struct { plan_file.PlanError, Plan };
    const folder = plan_file.Folder;
    const cases = [_]Case{
        .{ error.NoProgram, with(.{ .argv = @as([]const []const u8, &.{}) }) },
        .{ error.PathNotPlain, with(.{ .argv = @as([]const []const u8, &.{"env"}) }) },
        .{ error.NulInText, with(.{ .argv = @as([]const []const u8, &.{ top ++ "/usr/bin/env", "a\x00b" }) }) },
        .{ error.PathNotPlain, with(.{ .cwd = "work/project" }) },
        .{ error.PathNotPlain, with(.{ .cwd = top ++ "/work/../etc" }) },
        .{ error.PathNotPlain, with(.{ .cwd = top ++ "/work//project" }) },
        .{ error.PathNotPlain, with(.{ .cwd = top ++ "/work/" }) },
        .{ error.WorkingFolderNotGiven, with(.{ .cwd = top ++ "/workshop" }) },
        .{ error.WorkingFolderNotGiven, with(.{ .folders = @as([]const folder, &.{}) }) },
        .{ error.PathNotPlain, with(.{ .folders = @as([]const folder, &.{.{ .path = top ++ "/work/.", .access = .read }}) }) },
        .{ error.FolderTwice, with(.{ .folders = @as([]const folder, &.{
            .{ .path = top ++ "/work", .access = .read },
            .{ .path = top ++ "/work", .access = .write },
        }) }) },
        .{ error.VariableNotNamed, with(.{ .environ = @as([]const plan_file.Variable, &.{.{ .name = "", .value = "x" }}) }) },
        .{ error.VariableNotNamed, with(.{ .environ = @as([]const plan_file.Variable, &.{.{ .name = "A=B", .value = "x" }}) }) },
        .{ error.NulInText, with(.{ .environ = @as([]const plan_file.Variable, &.{.{ .name = "A", .value = "x\x00" }}) }) },
        .{ error.VariableTwice, with(.{ .environ = @as([]const plan_file.Variable, &.{
            .{ .name = "A", .value = "x" },
            .{ .name = "A", .value = "y" },
        }) }) },
        .{ error.LimitOfZero, with(.{ .limits = plan_file.Limits{ .memory = .fromRaw(0) } }) },
        .{ error.LimitOfZero, with(.{ .limits = plan_file.Limits{ .processor = 0 } }) },
        .{ error.LimitOfZero, with(.{ .limits = plan_file.Limits{ .processor_time = .zero } }) },
        .{ error.LimitOfZero, with(.{ .limits = plan_file.Limits{ .processes = 0 } }) },
        .{ error.LimitOfZero, with(.{ .limits = plan_file.Limits{ .time = .zero } }) },
    };
    for (cases, 0..) |case, at| {
        errdefer std.debug.print("case {d}\n", .{at});
        try std.testing.expectError(case[0], case[1].check());
    }
}

test "a program that Windows would hand to its shell is refused there, and is any other name elsewhere" {
    for ([_][]const u8{ "/work/make.bat", "/work/MAKE.Cmd", "/work/make.cmd.", "/work/make.bat ", "/work/make.cmd. ." }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        try expect(plan_file.isBatchFile(name));
    }
    for ([_][]const u8{ "/work/make.exe", "/work/make", "/work/bat", "/work/cmd", "/work/make.cmd.exe", "/work.cmd/make" }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        try expect(!plan_file.isBatchFile(name));
    }
    const plan = with(.{ .argv = @as([]const []const u8, &.{ top ++ "/work/make.cmd", "a & b" }) });
    if (builtin.target.os.tag == .windows) try std.testing.expectError(error.BatchFile, plan.check()) else try plan.check();
}

test "a folder to read is refused inside one to write, and not the other way round" {
    const outer: plan_file.Folder = .{ .path = top ++ "/work", .access = .write };
    const inner: plan_file.Folder = .{ .path = top ++ "/work/project", .access = .read };
    for ([_][2]plan_file.Folder{ .{ outer, inner }, .{ inner, outer } }) |both| {
        const plan = with(.{ .folders = @as([]const plan_file.Folder, &both) });
        try std.testing.expectError(error.ReadInsideWritten, plan.check());
    }
    const read_round_written = [_]plan_file.Folder{
        .{ .path = top ++ "/work", .access = .read },
        .{ .path = top ++ "/work/project", .access = .write },
    };
    try with(.{ .folders = @as([]const plan_file.Folder, &read_round_written) }).check();
}

test "a folder's name at the start of another's does not make one hold the other" {
    try expect(plan_file.isWithin(top ++ "/work", top ++ "/work"));
    try expect(plan_file.isWithin(top ++ "/work/a", top ++ "/work"));
    try expect(plan_file.isWithin(top ++ "/work", top ++ "/"));
    try expect(!plan_file.isWithin(top ++ "/workshop", top ++ "/work"));
    try expect(!plan_file.isWithin(top ++ "/", top ++ "/work"));
}

test "a host is matched whole, or by a star for what is below it" {
    const one: Host = .{ .name = "example.com" };
    try expect(one.matches("example.com", 443));
    try expect(one.matches("EXAMPLE.com.", 443));
    try expect(!one.matches("example.com", 80));
    try expect(!one.matches("www.example.com", 443));
    try expect(!one.matches("example.com.evil.net", 443));
    const below: Host = .{ .name = "*.example.com" };
    try expect(below.matches("www.example.com", 443));
    try expect(below.matches("a.b.example.com", 443));
    try expect(!below.matches("example.com", 443));
    try expect(!below.matches(".example.com", 443));
    try expect(!below.matches("badexample.com", 443));
}

test "a host that is no name is refused" {
    for ([_][]const u8{ "example.com", "*.example.com", "127.0.0.1", "::1", "a_b.example" }) |name|
        try with(.{ .network = plan_file.Network{ .hosts = &.{.{ .name = name }} } }).check();
    for ([_][]const u8{ "", "*", "*.", "a*.example.com", "www.*.com", "example..com", "example.com.", "http://example.com", "example.com:443", "a b" }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        const plan = with(.{ .network = plan_file.Network{ .hosts = &.{.{ .name = name }} } });
        try std.testing.expectError(error.HostNotNamed, plan.check());
    }
    const no_port = with(.{ .network = plan_file.Network{ .hosts = &.{.{ .name = "example.com", .port = 0 }} } });
    try std.testing.expectError(error.HostNotNamed, no_port.check());
}
