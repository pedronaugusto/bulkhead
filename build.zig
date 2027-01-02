const std = @import("std");

const name = @tagName(@import("build.zig.zon").name);
const helper_name = name ++ "-helper";

/// What a project that depends on this package builds: its module, with the helper for the target
/// carried in it. The tests, the example and the checks are `dev`'s.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const aegis = b.dependency("aegis", .{ .target = target, .optimize = optimize }).module("aegis");
    const conduit = b.dependency("conduit", .{ .target = target, .optimize = optimize }).module("conduit");
    const module = b.addModule("bulkhead", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "aegis", .module = aegis }, .{ .name = "conduit", .module = conduit } },
    });
    if (!hasWalls(target)) return;
    // A program of its own, small and quick whatever the caller is built as. Installed for who has
    // to give it a path of its own: the module carries it, and needs none beside it.
    const helper = b.addExecutable(.{
        .name = helper_name,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/helper.zig"),
            .target = target,
            .optimize = if (optimize == .debug) .debug else .safe,
            .imports = &.{.{ .name = "aegis", .module = aegis }},
        }),
    });
    b.installArtifact(helper);
    module.addAnonymousImport("helper", .{ .root_source_file = helper.getEmittedBin() });
}

/// Whether the system has walls this package knows, and so a helper.
fn hasWalls(target: std.Build.ResolvedTarget) bool {
    return switch (target.result.os.tag) {
        .linux, .macos, .windows => true,
        else => false,
    };
}

/// The package's development: its tests with the programs they start, the example, and
/// preflight's gate over them. Run through bay.
pub fn dev(b: *std.Build, tools: type) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const package = b.dependency(name, .{ .target = target, .optimize = optimize });
    const p = package.builder;
    const module = package.module(name);
    const imports: []const std.Build.Module.Import = &.{
        .{ .name = "aegis", .module = module.import_table.get("aegis").? },
        .{ .name = "conduit", .module = module.import_table.get("conduit").? },
    };
    const with_imports: std.Build.Module.CreateOptions = .{ .target = target, .optimize = optimize, .imports = imports };
    const alone: std.Build.Module.CreateOptions = .{ .target = target, .optimize = optimize };

    // The tests' own: they carry programs that no other user needs.
    const tested = moduleOf(package, "src/root.zig", with_imports);
    const stand_in = b.addExecutable(.{ .name = "stand-in", .root_module = moduleOf(package, "src/stand_in.zig", with_imports) });
    tested.addImport("shakedown", b.dependency("shakedown", .{ .target = target, .optimize = optimize }).module("shakedown"));
    tested.addAnonymousImport("stand_in", .{ .root_source_file = stand_in.getEmittedBin() });
    const options = b.addOptions();
    options.addOption(Walls, "walls", b.option(Walls, "walls", "What is known of this machine: that it makes the walls, or on Linux the lesser ones without namespaces alone. Not known, a start it refuses is a test skipped") orelse .not_known);
    if (hasWalls(target)) {
        const helper = package.artifact(helper_name).getEmittedBin();
        // One that is killed in the middle of a start, and one that tries the ways past the walls.
        const calling = moduleOf(package, "src/caller.zig", with_imports);
        for ([_]*std.Build.Module{ tested, calling }) |each| each.addAnonymousImport("helper", .{ .root_source_file = helper });
        calling.addOptions("tests_options", options);
        const caller = b.addExecutable(.{ .name = "caller", .root_module = calling });
        tested.addAnonymousImport("caller", .{ .root_source_file = caller.getEmittedBin() });
        const breaker = b.addExecutable(.{ .name = "breaker", .root_module = moduleOf(package, switch (target.result.os.tag) {
            .linux => "src/linux/breaker.zig",
            .macos => "src/macos/breaker.zig",
            else => "src/windows/breaker.zig",
        }, alone) });
        tested.addAnonymousImport("breaker", .{ .root_source_file = breaker.getEmittedBin() });
    }
    tested.addOptions("tests_options", options);
    const filters = b.option([]const []const u8, "test-filter", "Run only the tests whose whole name contains one of these") orelse &.{};
    const tests = b.addTest(.{ .name = name ++ "-tests", .root_module = tested, .filters = filters });
    const unit = b.step("unit", "Run the tests, without the example");
    unit.dependOn(&b.addRunArtifact(tests).step);
    b.step("tests", "Compile the tests, to run on another machine").dependOn(&b.addInstallArtifact(tests, .{}).step);

    const usage = b.addExecutable(.{ .name = "usage", .root_module = moduleOf(package, "examples/usage.zig", .{
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = name, .module = module }},
    }) });
    const examples = b.step("examples", "Build and run the example");
    examples.dependOn(&b.addRunArtifact(usage).step);

    const all = b.step("test", "Run the tests and the example");
    all.dependOn(unit);
    all.dependOn(examples);

    addMachineSetup(b);
    tools.preflight.addConsumerCheck(b, p, .{ .package = name, .program = p.path("ci/consumer.zig"), .modules = &.{name} });
    tools.preflight.addCi(b, p, .{
        .tests = all,
        // Some fill the machine and some take the time: one after another.
        .unsharded = &.{tests},
        .hardened = .{ .fuzz_step = "unit", .tsan_step = "unit" },
    });
}

const Walls = enum { made, lesser, not_known };

/// Has a hosted Linux machine make the walls and hold the limits, as one that a person set up does:
/// user namespaces for every program, and a systemd of the user's own. A system that needs neither
/// is left as it is.
fn addMachineSetup(b: *std.Build) void {
    const setup = b.step("machine-setup", "Let this Linux machine make user namespaces and control groups, through sudo");
    if (b.graph.host.result.os.tag != .linux) return;
    const namespaces = b.addSystemCommand(&.{ "sudo", "-n", "sysctl", "-w", "kernel.apparmor_restrict_unprivileged_userns=0" });
    // It starts the user's systemd as well.
    const groups = b.addSystemCommand(&.{ "sudo", "-n", "loginctl", "enable-linger", b.graph.environ_map.get("USER") orelse "root" });
    for ([_]*std.Build.Step.Run{ namespaces, groups }) |run| {
        run.has_side_effects = true;
        setup.dependOn(&run.step);
    }
}

/// A module of the package's sources that a project does not get.
fn moduleOf(package: *std.Build.Dependency, source: []const u8, given: std.Build.Module.CreateOptions) *std.Build.Module {
    var options = given;
    options.root_source_file = package.path(source);
    return package.builder.createModule(options);
}
