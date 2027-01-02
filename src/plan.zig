//! What a program is given, and what is asked of the walls round it. Everything here is decided
//! without the system: whether this machine can hold it is the `Report`'s to say.
const builtin = @import("builtin");
const std = @import("std");
const aegis = @import("aegis");
const promise_file = @import("promise.zig");

const Promise = promise_file.Promise;

/// All a program is given. What is not named here it does not have, and no field left out opens
/// anything.
pub const Plan = struct {
    /// The program and its arguments. The program is an absolute path, in a folder that is given
    /// or one of the system's own. Where it is itself a link, what it leads to has to be in one too.
    argv: []const []const u8,
    /// Where it starts: a folder given in `folders`, or one below such a folder.
    cwd: []const u8,
    /// The folders it reaches, each with all below it. One named by a link is reached by that name
    /// and by its own. None is given beside them but the system's
    /// own, to read, and one made for this start.
    folders: []const Folder = &.{},
    network: Network = .closed,
    limits: Limits = .{},
    /// The variables it finds, beside the few that name its own folder and the system's programs.
    /// This process's are not among them: they are where keys are kept.
    environ: []const Variable = &.{},
    /// The lesser answers that will do, each by its name. With none, a promise this machine cannot
    /// enforce is a start refused.
    accept: []const Accepted = &.{},

    /// The promises this plan asks for: files and the end of all always, the rest where it says so.
    pub fn asked(plan: Plan) std.EnumSet(Promise) {
        var set: std.EnumSet(Promise) = .initMany(&.{ .files, .ending });
        switch (plan.network) {
            .closed => set.insert(.network),
            .hosts => set.insert(.hosts),
            .open => {},
        }
        if (plan.limits.memory != null) set.insert(.memory);
        if (plan.limits.processor != null) set.insert(.processor);
        if (plan.limits.processor_time != null) set.insert(.processor_time);
        if (plan.limits.processes != null) set.insert(.processes);
        if (plan.limits.time != null) set.insert(.time);
        return set;
    }

    /// Whether the plan says one thing, and says it whole. Paths are held against each other as
    /// they are written, so a start asks again once links are resolved.
    pub fn check(plan: Plan) PlanError!void {
        if (plan.argv.len == 0) return error.NoProgram;
        if (!isPlain(plan.argv[0])) return error.PathNotPlain;
        for (plan.argv) |argument| if (hasNul(argument)) return error.NulInText;
        if (builtin.target.os.tag == .windows and isBatchFile(plan.argv[0])) return error.BatchFile;

        for (plan.folders, 0..) |folder, at| {
            if (!isPlain(folder.path)) return error.PathNotPlain;
            for (plan.folders[0..at]) |other| try apart(folder, other);
        }
        if (!isPlain(plan.cwd)) return error.PathNotPlain;
        for (plan.folders) |folder| {
            if (isWithin(plan.cwd, folder.path)) break;
        } else return error.WorkingFolderNotGiven;

        for (plan.environ, 0..) |variable, at| {
            if (variable.name.len == 0 or std.mem.findScalar(u8, variable.name, '=') != null) return error.VariableNotNamed;
            if (hasNul(variable.name) or hasNul(variable.value)) return error.NulInText;
            for (plan.environ[0..at]) |other|
                if (isSameName(variable.name, other.name)) return error.VariableTwice;
        }
        switch (plan.network) {
            .hosts => |hosts| for (hosts) |host| if (!host.isNamed()) return error.HostNotNamed,
            .closed, .open => {},
        }
        try plan.limits.check();
    }

    /// Two folders of a plan. One inside a folder that may be written cannot be held to less than
    /// it: what is above it may be renamed, and then it is somewhere else.
    fn apart(a: Folder, b: Folder) PlanError!void {
        if (isSame(a.path, b.path)) return error.FolderTwice;
        const inner, const outer = if (isWithin(a.path, b.path)) .{ a, b } else if (isWithin(b.path, a.path)) .{ b, a } else return;
        if (outer.access == .write and inner.access == .read) return error.ReadInsideWritten;
    }
};

/// Why a plan does not say one thing whole.
pub const PlanError = error{
    /// `argv` is empty.
    NoProgram,
    /// On Windows, the program is a `.bat` or `.cmd`. The system would hand its line to `cmd.exe`,
    /// which reads `&`, `|` and `%` in an argument as its own. To have a line read so, name
    /// `cmd.exe` as the program.
    BatchFile,
    /// A path is relative, or has a part that is `.`, `..` or empty.
    PathNotPlain,
    /// `cwd` is in none of the folders given.
    WorkingFolderNotGiven,
    /// One folder is given twice.
    FolderTwice,
    /// A folder given to read lies in one given to write, where it cannot be kept from being written.
    ReadInsideWritten,
    /// A variable's name is empty or has a `=`.
    VariableNotNamed,
    /// One variable is given twice.
    VariableTwice,
    /// A host is no name, or has a `*` that is not its whole first label.
    HostNotNamed,
    /// A limit of zero, under which nothing runs.
    LimitOfZero,
    /// A text for the system has a zero byte, where the system would end it.
    NulInText,
};

/// A folder with all below it.
pub const Folder = struct {
    path: []const u8,
    access: Access,

    /// What may be done in a folder.
    pub const Access = enum {
        /// To read, and to run what is in it.
        read,
        /// To read, write, make, rename and delete, and to run what is in it.
        /// On macOS a program can leave a file here that runs with this user's rights whoever starts
        /// it (`setattrlist`; `chmod` makes none), so what other users reach is not to be given.
        write,
    };
};

/// What of the network a program reaches.
pub const Network = union(enum) {
    /// Nothing, this machine's own ports and names included.
    closed,
    /// These, and nothing beside them. No system holds it in this version: it is `unwritten`, and
    /// nothing is started.
    hosts: []const Host,
    /// All this process reaches.
    open,
};

/// A host the gate lets through.
pub const Host = struct {
    /// Its name or address as the program asks for it, or `*.` and a name, for all below that
    /// name and not for the name itself.
    name: []const u8,
    port: u16 = 443,

    /// Whether a program that asks for `name` and `port` asks for this host.
    pub fn matches(host: Host, name: []const u8, port: u16) bool {
        if (port != host.port) return false;
        const wanted = if (std.mem.endsWith(u8, name, ".")) name[0 .. name.len - 1] else name;
        if (!std.mem.startsWith(u8, host.name, "*.")) return std.ascii.eqlIgnoreCase(wanted, host.name);
        const below = host.name[1..];
        return wanted.len > below.len and wanted[0] != '.' and std.ascii.endsWithIgnoreCase(wanted, below);
    }

    fn isNamed(host: Host) bool {
        const name = if (std.mem.startsWith(u8, host.name, "*.")) host.name[2..] else host.name;
        if (name.len == 0 or name.len > 253 or host.port == 0) return false;
        // An address of the sixth version has colons for dots.
        if (std.mem.findScalar(u8, name, ':') != null) {
            for (name) |byte| if (!std.ascii.isHex(byte) and byte != ':' and byte != '.') return false;
            return true;
        }
        var labels = std.mem.splitScalar(u8, name, '.');
        while (labels.next()) |label| {
            if (label.len == 0 or label.len > 63) return false;
            for (label) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '-' and byte != '_') return false;
        }
        return true;
    }
};

/// The most the program and all it starts may take together. Where the system has not
/// said for five seconds what they take, so that a limit looked at in steps cannot be kept, all is
/// ended.
///
/// On Linux a control group holds all but `time`, which this package asks of the user's own systemd:
/// `/usr/bin/systemd-run`, control groups of the second version, and a user manager that runs. A
/// login starts one; for a user who has none, as that of a service, `loginctl enable-linger` does.
/// `processor` also needs that manager to have been given the processors' controller. Where one is
/// missing `processor` is `group_refused`, the others are looked at in steps and answered as that, and
/// the report names the step.
pub const Limits = struct {
    memory: ?aegis.units.Bytes(u64) = null,
    /// How much of the machine's processors at once, in hundredths of one: 150 is one and a half.
    processor: ?u32 = null,
    /// How much of them in all, from the start to the end, that of every process together: two
    /// that are busy for a second take two. No system refuses more, so it is `sampled` at best,
    /// and `partial` for `let_go` on macOS, and on Linux without a control group.
    processor_time: ?std.Io.Duration = null,
    /// How many processes at once, the program itself among them. On Linux each thread counts as one.
    processes: ?u32 = null,
    /// From the start to the end of all. A pause does not count.
    time: ?std.Io.Duration = null,

    fn check(limits: Limits) PlanError!void {
        if (limits.memory) |memory| if (memory.eql(.fromRaw(0))) return error.LimitOfZero;
        if (limits.processor) |share| if (share == 0) return error.LimitOfZero;
        if (limits.processor_time) |time| if (!isSome(time)) return error.LimitOfZero;
        if (limits.processes) |count| if (count == 0) return error.LimitOfZero;
        if (limits.time) |time| if (!isSome(time)) return error.LimitOfZero;
    }

    fn isSome(time: std.Io.Duration) bool {
        return aegis.units.Duration(.nanosecond, i96).fromIoDuration(time, .exact).isPositive();
    }
};

/// A variable of the program's environment.
pub const Variable = struct {
    name: []const u8,
    value: []const u8,
};

/// A lesser answer that will do.
pub const Accepted = union(enum) {
    /// This limit looked at in steps, and the program ended once it is over.
    sampled: Promise,
    /// This gap, wherever it is the answer.
    partial: promise_file.Gap,
};

/// Whether `path` is `folder` or below it, both plain.
pub fn isWithin(path: []const u8, folder: []const u8) bool {
    if (path.len < folder.len or !isSame(path[0..folder.len], folder)) return false;
    return path.len == folder.len or std.Io.Dir.path.isSep(folder[folder.len - 1]) or std.Io.Dir.path.isSep(path[folder.len]);
}

/// Whether two paths are written the same. On Windows a letter's case and which of the two
/// separators it is make no difference. Other letters than those of English are held apart by their
/// case there until the links are followed, which gives each path as the system writes it.
fn isSame(a: []const u8, b: []const u8) bool {
    if (builtin.target.os.tag != .windows) return std.mem.eql(u8, a, b);
    if (a.len != b.len) return false;
    for (a, b) |one, other| {
        if (std.Io.Dir.path.isSep(one) and std.Io.Dir.path.isSep(other)) continue;
        if (std.ascii.toLower(one) != std.ascii.toLower(other)) return false;
    }
    return true;
}

/// Whether Windows would run `path` by `cmd.exe`: that goes by the name's end alone, whatever the
/// file holds, and a dot or a space after it is no part of the name. Apart from `check` for the
/// tests.
pub fn isBatchFile(path: []const u8) bool {
    const name = std.mem.trimEnd(u8, path, ". ");
    return std.ascii.endsWithIgnoreCase(name, ".bat") or std.ascii.endsWithIgnoreCase(name, ".cmd");
}

/// Whether `path` is absolute and has no part that leads anywhere but down. On Windows one that
/// names no drive and no share is not: it is where this process happens to be.
fn isPlain(path: []const u8) bool {
    if (hasNul(path)) return false;
    const parsed = std.Io.Dir.path.parsePath(path);
    const root = parsed.root;
    if (builtin.target.os.tag == .windows) {
        if (parsed.kind != .drive_absolute and parsed.kind != .unc_absolute) return false;
    } else if (parsed.kind != .absolute) return false;
    if (path.len == root.len) return true;
    var start = root.len;
    for (path[root.len..], root.len..) |byte, at| if (std.Io.Dir.path.isSep(byte)) {
        if (!leadsDown(path[start..at])) return false;
        start = at + 1;
    };
    return leadsDown(path[start..]);
}

fn leadsDown(part: []const u8) bool {
    return part.len != 0 and !std.mem.eql(u8, part, ".") and !std.mem.eql(u8, part, "..");
}

/// Whether two variables are one: on Windows a letter's case makes no difference.
fn isSameName(a: []const u8, b: []const u8) bool {
    return if (builtin.target.os.tag == .windows) std.ascii.eqlIgnoreCase(a, b) else std.mem.eql(u8, a, b);
}

fn hasNul(text: []const u8) bool {
    return std.mem.findScalar(u8, text, 0) != null;
}
