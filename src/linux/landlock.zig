//! Landlock: the same folders once more, held by the kernel for each file opened, whatever the
//! mounts say. Where there are no mounts of a start's own, it is what holds them.
const std = @import("std");
const system = @import("system.zig");
const Steps = @import("steps.zig").Steps;

pub const Rule = struct {
    path: [:0]const u8,
    write: bool,
    /// Whether no part of `path` may be a link: one that is there now was put there since the caller
    /// followed them.
    followed: bool = false,
};

const execute = 1;
/// To move or link a file from one folder to another.
const move: u64 = 1 << 13;
/// To read, and to run: what a file may be given for.
const read_file: u64 = execute | 4;
/// With the reading of a folder, which is a folder's alone.
const read: u64 = read_file | 8;
/// What there is to do with a file, to write, to make it shorter and to ask a device among it: the
/// rest is a folder's alone, and refused for a file.
const file_rights: u64 = read_file | 2 | (1 << 14) | (1 << 15);

/// Closes this process, and all it starts, to every file but what `rules` name.
pub fn close(steps: Steps, rules: []const Rule) void {
    const version = steps.take("Landlock's version", system.landlockVersion());
    const files: u64 = if (version >= 5) 0xffff else if (version >= 3) 0x7fff else if (version >= 2) 0x3fff else 0x1fff;
    // From the sixth version on, abstract sockets and signals stop at the walls as well.
    const wanted: system.Ruleset = .{ .files = files, .network = 0, .scoped = if (version >= fenced) abstract_sockets | signals else 0 };
    const size: usize = if (version >= fenced) 24 else if (version >= 4) 16 else 8;
    const set = steps.file("a Landlock ruleset", system.landlockRuleset(&wanted, size));
    for (rules) |rule| {
        const at = steps.file(rule.path, if (rule.followed) system.openWithoutLinks(rule.path) else system.open(rule.path, .{ .PATH = true, .CLOEXEC = true }, 0));
        const all: u64 = if (isFolder(at)) std.math.maxInt(u64) else file_rights;
        const rights = all & if (rule.write) files else read;
        steps.pass(rule.path, system.landlockAllow(set, at, rights));
        system.close(at);
    }
    steps.pass("Landlock", system.landlockEnter(set));
    system.close(set);
}

/// From this version on signals stop at the walls.
const fenced = 6;
const abstract_sockets = 1;
const signals = 2;

/// Holds this process to sending signals, and to looking into the memory of, what it starts from here
/// on and nothing else, `outside` among the rest. So a signal to all is one to those, in one step of
/// the system's: what a namespace of processes would hold. Nothing else of it is refused.
pub fn fence(steps: Steps, outside: system.Process) void {
    if (steps.take("Landlock's version", system.landlockVersion()) < fenced) steps.refuse("Landlock's sixth version, of Linux 6.12", 0);
    // To move a file from one folder to another is refused by a ruleset that says nothing of it, so
    // this one says that it may be done everywhere.
    const wanted: system.Ruleset = .{ .files = move, .network = 0, .scoped = signals };
    const set = steps.file("a Landlock ruleset for signals", system.landlockRuleset(&wanted, @sizeOf(system.Ruleset)));
    const everywhere = steps.file("/", system.open("/", .{ .PATH = true, .CLOEXEC = true }, 0));
    steps.pass("/", system.landlockAllow(set, everywhere, move));
    system.close(everywhere);
    steps.pass("Landlock", system.landlockEnter(set));
    system.close(set);
    if (system.maySend(outside).code() != .PERM) steps.refuse("proof: a signal goes past Landlock", 0);
}

/// A folder opens as one, by the descriptor that names it.
pub fn isFolder(at: system.File) bool {
    const opened = system.openFolder(at);
    if (!opened.passed()) return false;
    system.close(opened.file());
    return true;
}
