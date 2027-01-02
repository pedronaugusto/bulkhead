//! What a plan can ask of the walls, and the words for how far this machine holds it.
const std = @import("std");

/// What a plan can ask of the walls.
pub const Promise = enum {
    /// Only the folders named are read and written.
    files,
    /// Nothing of the network is reached.
    network,
    /// Only the hosts named are reached.
    hosts,
    memory,
    processor,
    processor_time,
    processes,
    time,
    /// Nothing the program started outlives it.
    ending,
};

/// How far a promise is held.
pub const Answer = union(enum) {
    /// The system refuses what goes past it.
    enforced,
    /// Looked at in short steps, and the program ended once it is over: it can be passed for a
    /// moment in between.
    sampled,
    /// Held but for these, one at the least.
    partial: std.EnumSet(Gap),
    unavailable: Cause,

    /// Writes the answer as a sentence for whoever runs the program.
    pub fn format(answer: Answer, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (answer) {
            .enforced => try writer.writeAll("enforced"),
            .sampled => try writer.writeAll("sampled: it can be passed for a moment before the program is ended"),
            .partial => |gaps| {
                try writer.writeAll("partial: ");
                var each = gaps.iterator();
                var first = true;
                while (each.next()) |gap| : (first = false) try writer.print("{s}{s}", .{ if (first) "" else "; and ", gap.words() });
            },
            .unavailable => |cause| try writer.print("unavailable: {s}", .{cause.words()}),
        }
    }
};

/// What a promise held in part leaves open. Each belongs to one promise, so accepting one accepts
/// nothing else.
pub const Gap = enum {
    /// `files`, on Linux without namespaces.
    mode_outside,
    /// `files`, on Linux without namespaces.
    others_seen,
    /// `files`, on Windows.
    given_to_every_package,
    /// `hosts`, on Windows. No answer in this version, which holds no list of hosts.
    names_asked,
    /// `processor_time`, on macOS, and on Linux without a control group.
    let_go,
    /// `memory`, on Linux without a control group.
    held_outside,

    /// The promise that is held but for this.
    pub fn promise(gap: Gap) Promise {
        return switch (gap) {
            .mode_outside, .others_seen, .given_to_every_package => .files,
            .names_asked => .hosts,
            .let_go => .processor_time,
            .held_outside => .memory,
        };
    }

    /// What it leaves open, as a sentence for whoever runs the program.
    pub fn words(gap: Gap) []const u8 {
        return switch (gap) {
            .mode_outside => "the program sees that a file outside is there, how large it is and where a link leads, and can change its mode, its times and which of the user's groups it belongs to, but not read or write it",
            .others_seen => "the program sees what else runs on the machine, each with its arguments, in which there may be a secret, its mounts and its control group, and the machine's connections, but can stop, end and read none of it",
            .given_to_every_package => "the program can read what this machine lets every app package read, as the system's own folders and the installed programs, and write what it lets every one write, though it was not given it",
            .names_asked => "the program can have the system look up any name, and so tell something out by the names it asks for",
            .let_go => "it is looked at in steps. What a process took after the last look at it is not counted where its parent let go of it, and where that parent ended with it, up to as much again of what others took is not. So a program of many short processes can take more",
            .held_outside => "it is looked at in steps, and only what the program's processes hold themselves is counted. Files that are in memory, those of a `/tmp` that is kept there among them, and what the system holds for the program are not",
        };
    }
};

/// Why a promise is not to be had here, and what would change it.
pub const Cause = enum {
    namespaces_refused,
    step_refused,
    landlock_missing,
    sandbox_exec_missing,
    windows_too_old,
    no_room_left,
    system_unknown,
    group_refused,
    share_not_held,
    unwritten,

    /// Why, and what would change it, as a sentence for whoever runs the program.
    pub fn words(cause: Cause) []const u8 {
        return switch (cause) {
            .namespaces_refused => "this system lets no program of the user's make a user namespace, and has no Landlock of Linux 6.12 or later to do without; on Ubuntu an administrator can allow it to one program, an installed helper, by an AppArmor profile with `userns`",
            .step_refused => "this system refused a step of setting the walls up, which the report names",
            .landlock_missing => "this kernel has no Landlock, or it is switched off; it came with Linux 5.13",
            .sandbox_exec_missing => "/usr/bin/sandbox-exec is not there, or starts no program, as where this process is in a sandbox itself",
            .windows_too_old => "it needs Windows 11 24H2 or later, and no edition of Windows Server has it yet",
            .no_room_left => "Windows has no room for more walls: it can keep those of a program that started others until the next restart, which frees them",
            .group_refused => "this system gives the user no control group, which alone holds a share of the processors; it takes a systemd of the user's own, and systemd-run to ask it",
            .share_not_held => "this system holds no share of the processors; what a program takes of them in all, `processor_time`, can be limited instead",
            .unwritten => "this version of the package does not hold it on this system",
            .system_unknown => "this system has no walls this package knows",
        };
    }
};
