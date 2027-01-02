//! Landlock: the same folders once more, held by the kernel for each file opened, whatever the
//! mounts say.
const std = @import("std");
const system = @import("system.zig");
const Steps = @import("steps.zig").Steps;

pub const Rule = struct { path: [:0]const u8, write: bool };

const execute = 1;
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
    const wanted: system.Ruleset = .{ .files = files, .network = 0, .scoped = if (version >= 6) 3 else 0 };
    const size: usize = if (version >= 6) 24 else if (version >= 4) 16 else 8;
    const set = steps.file("a Landlock ruleset", system.landlockRuleset(&wanted, size));
    for (rules) |rule| {
        const at = steps.file(rule.path, system.open(rule.path, .{ .PATH = true, .CLOEXEC = true }, 0));
        const all: u64 = if (isFolder(at)) std.math.maxInt(u64) else file_rights;
        const rights = all & if (rule.write) files else read;
        steps.pass(rule.path, system.landlockAllow(set, at, rights));
        system.close(at);
    }
    steps.pass("Landlock", system.landlockEnter(set));
    system.close(set);
}

/// A folder opens as one, by the descriptor that names it.
pub fn isFolder(at: system.File) bool {
    const opened = system.openFolder(at);
    if (!opened.passed()) return false;
    system.close(opened.file());
    return true;
}
