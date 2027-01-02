//! Start a program that can touch only what it was given: the folders named, no network unless it is
//! opened, and no more of the machine than its limits. This is a sandbox for programs, held by
//! the operating system's own walls, and not the pattern of the same name that keeps the calls of a
//! service apart. It says before the start what of that this machine can hold, and starts nothing
//! where a promise asked for is not held.
//!
//! On macOS it is tested on 15 and 26. On Windows it needs Windows 11 24H2 or later, and its starts are
//! tested on arm64 alone: the call that makes these walls is in no edition of Windows Server yet, and
//! there nothing is started.
const builtin = @import("builtin");
const plan = @import("plan.zig");
const promise = @import("promise.zig");
const report = @import("report.zig");
const start_file = @import("start.zig");

/// What this machine holds of a plan, from a trial that starts nothing of the caller's.
pub const check = start_file.check;
/// Starts a program behind its walls, or nothing.
pub const start = start_file.start;
/// How the program is started, beside what it is given.
pub const Options = start_file.Options;
/// A program behind its walls.
pub const Started = start_file.Started;
/// Why nothing was started, and no answer given.
pub const StartError = start_file.StartError;
/// What a program was ended for, as `Started.over` says it.
pub const Limit = start_file.Limit;

/// All a program is given.
pub const Plan = plan.Plan;
/// Why a plan does not say one thing whole.
pub const PlanError = plan.PlanError;
/// A folder given, to read or to write.
pub const Folder = plan.Folder;
/// Nothing, or all. The hosts named are refused as `unwritten` in this version.
pub const Network = plan.Network;
/// A host the gate lets through.
pub const Host = plan.Host;
/// The most the program and all it starts may take together.
pub const Limits = plan.Limits;
/// A variable of the program's environment.
pub const Variable = plan.Variable;
/// A lesser answer that will do.
pub const Accepted = plan.Accepted;
/// What this machine can hold of a plan, and what came of it.
pub const Report = report.Report;
/// What a plan can ask of the walls.
pub const Promise = promise.Promise;
/// How far a promise is held.
pub const Answer = promise.Answer;
/// What a promise held in part leaves open.
pub const Gap = promise.Gap;
/// Why a promise is not to be had here.
pub const Cause = promise.Cause;

test {
    _ = @import("linux/quiet_test.zig");
    _ = @import("linux/filter_test.zig");
    _ = @import("begun_test.zig");
    _ = @import("plan_test.zig");
    _ = @import("report_test.zig");
    // Its programs are the shell's, which Windows has not: its own are beside its helper.
    if (builtin.target.os.tag != .windows) {
        _ = @import("start_test.zig");
        _ = @import("terminal_test.zig");
    }
    _ = @import("wire_test.zig");
    // A line is made the same on every system.
    _ = @import("windows/command_line.zig");
    switch (builtin.target.os.tag) {
        .linux => {
            _ = @import("place_test.zig");
            _ = @import("caller_test.zig");
            _ = @import("linux/breaker_test.zig");
            _ = @import("account_test.zig");
            _ = @import("linux/group_test.zig");
            _ = @import("linux/taken_test.zig");
        },
        .macos => {
            _ = @import("place_test.zig");
            _ = @import("caller_test.zig");
            _ = @import("account_test.zig");
            _ = @import("macos/breaker_test.zig");
            _ = @import("macos/helper.zig");
            _ = @import("macos/start_test.zig");
        },
        .windows => {
            _ = @import("place_test.zig");
            _ = @import("windows/breaker_test.zig");
            _ = @import("windows/caller_test.zig");
            _ = @import("windows/helper_test.zig");
            _ = @import("windows/policy_test.zig");
            _ = @import("windows/start_test.zig");
            _ = @import("windows/terminal_test.zig");
            _ = @import("windows/threads_test.zig");
        },
        else => {},
    }
}
