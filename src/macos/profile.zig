//! What `/usr/bin/sandbox-exec` is told: everything is refused, then what is named here is let
//! through. Rules are held against where a file is and not what it is called, so each path is one
//! with its links followed. No path stands in the text of the profile: each is a parameter of it,
//! so none can be read as a rule.
const std = @import("std");
const system = @import("system.zig");
const Allocator = std.mem.Allocator;
const List = @import("../given_program.zig").List;
const wire = @import("../wire.zig");

pub const program = "/usr/bin/sandbox-exec";

/// What a program needs of the system to start at all, to read and to run. What is not there is
/// named all the same, and is still not there.
const system_files = [_][]const u8{
    "/usr",                                                   "/bin",                                          "/sbin",                             "/System",
    "/Library/Apple",                                         "/Library/Developer",                            "/Library/Frameworks",               "/private/etc/ssl",
    "/private/etc/localtime",                                 "/private/etc/passwd",                           "/private/etc/group",                "/private/etc/shells",
    "/private/etc/services",                                  "/private/etc/protocols",                        "/private/etc/paths",                "/private/etc/paths.d",
    "/private/etc/profile",                                   "/private/etc/bashrc",                           "/private/etc/zshenv",               "/private/etc/zprofile",
    "/private/etc/zshrc",                                     "/private/var/select",                           "/private/var/db/xcode_select_link", "/private/var/db/timezone",
    "/private/var/db/DarwinDirectory/local/recordStore.data",
    // Without it the developer's tools ask to have their license agreed to.
    "/Library/Preferences/com.apple.dt.Xcode.plist",
};
/// And these where the network is open: how this machine finds a name.
const names = [_][]const u8{ "/private/etc/hosts", "/private/etc/resolv.conf", "/private/var/run/resolv.conf" };
/// Links of the system's own that programs go by.
const links = [_][]const u8{ "/tmp", "/var", "/etc" };

/// What is given beside the order.
pub const Given = struct {
    /// The program that is started behind the walls.
    helper: []const u8,
    /// The name its processes are found by.
    own: []const u8,
    /// Where the program's own terminal is, if it has one.
    terminal: ?[]const u8,
};

/// The whole command that starts `given.helper` behind the walls of `order`.
pub fn command(arena: Allocator, order: wire.Order, given: Given) Allocator.Error!List {
    var profile: Profile = .{ .arena = arena };
    var read: std.ArrayList([]const u8) = .empty;
    try read.appendSlice(arena, &system_files);
    try read.append(arena, given.helper);
    if (try developer(arena)) |folder| try read.append(arena, folder);
    var written: std.ArrayList([]const u8) = .empty;
    try written.append(arena, try arena.print("{s}/home", .{order.base}));
    for (order.folders) |folder| try (if (folder.access == .write) &written else &read).append(arena, folder.path);

    try profile.say(
        \\(version 1)
        \\(deny default)
        // Refused in so many words: by the default alone the system lets it through.
        \\(deny process-info*)
        \\(allow process-info* (target same-sandbox))
        \\(allow signal (target same-sandbox))
        \\(allow file-read* (literal "/"))
        \\(allow file-read* file-write-data file-ioctl (literal "/dev/null") (literal "/dev/zero")
        \\  (literal "/dev/random") (literal "/dev/urandom") (literal "/dev/dtracehelper"))
        \\(allow file-read* file-write-data (subpath "/dev/fd") (literal "/dev/stdin")
        \\  (literal "/dev/stdout") (literal "/dev/stderr"))
        // The user's other processes are among what a program may ask of the kernel. Of one at a
        // time, its arguments with it, it is let through where either this or the above lets it.
        \\(allow sysctl-read)
        \\(deny sysctl-read (sysctl-name-prefix "kern.proc"))
        \\
    );
    // One process and no more is a wall: it may become another program and start none.
    const alone = if (order.limits) |limits| limits.processes == 1 else false;
    if (!alone) try profile.say("(allow process-fork)\n");
    try profile.rule("(allow file-read* file-map-executable process-exec*", "subpath", read.items);
    try profile.rule("(allow file-read* file-write* file-map-executable process-exec*", "subpath", written.items);
    // Its own, and the name by which a program finds the one it was started on.
    // The system tells a program what its terminal is called by looking for it among all there are.
    if (given.terminal) |path| {
        try profile.rule("(allow file-read* file-write-data file-ioctl", "literal", &.{ path, "/dev/tty" });
        try profile.say("(allow file-read-data file-read-metadata (literal \"/dev\"))\n");
    }
    // The folder itself stays: another in its place, or a link, would lead who comes after to
    // somewhere else.
    try profile.rule("(deny file-write-unlink", "literal", written.items);
    // Two ways to change a file that was opened to read.
    try profile.say(
        \\(deny system-fcntl (fcntl-command 80 110))
        \\
    );

    var seen: std.array_hash_map.String(void) = .empty;
    for ([_][]const []const u8{ read.items, written.items, &links, &.{ order.cwd, order.program } }) |paths|
        for (paths) |path| try walk(arena, path, &seen);
    for (order.links) |link| try walk(arena, link.at, &seen);

    switch (order.network) {
        .closed => {},
        .open => {
            try profile.say(
                \\(allow network-outbound (remote ip "*:*") (literal "/private/var/run/mDNSResponder"))
                \\(allow network-bind (local ip "*:*"))
                \\(allow network-inbound (local ip "*:*"))
                \\(allow system-socket)
                \\(allow mach-lookup (global-name "com.apple.SystemConfiguration.DNSConfiguration")
                \\  (global-name "com.apple.SystemConfiguration.configd")
                \\  (global-name "com.apple.trustd") (global-name "com.apple.trustd.agent"))
                \\
            );
            try profile.rule("(allow file-read*", "literal", &names);
            for (names) |path| try walk(arena, path, &seen);
        },
        // The helper refuses it before it comes here.
        .door => {},
    }
    // To find a file a program asks what each folder above it is. It learns no more of them.
    try profile.rule("(allow file-read-metadata", "literal", seen.keys());
    try profile.rule("(allow mach-lookup", "global-name", &.{given.own});

    var argv: std.ArrayList(?[*:0]const u8) = .empty;
    try argv.appendSlice(arena, &.{ program, "-p", try arena.dupeSentinel(u8, profile.text.items, 0) });
    for (profile.values.items, 0..) |value, at| try argv.appendSlice(arena, &.{ "-D", try arena.printSentinel("V{d}={s}", .{ at, value }, 0) });
    try argv.append(arena, try arena.dupeSentinel(u8, given.helper, 0));
    return argv.toOwnedSliceSentinel(arena, null);
}

const Profile = struct {
    arena: Allocator,
    text: std.ArrayList(u8) = .empty,
    values: std.ArrayList([]const u8) = .empty,

    fn say(profile: *Profile, text: []const u8) Allocator.Error!void {
        try profile.text.appendSlice(profile.arena, text);
    }

    /// `begins` for each of `values`, and nothing at all for none: a rule that names nothing would
    /// be one for everything.
    fn rule(profile: *Profile, begins: []const u8, filter: []const u8, values: []const []const u8) Allocator.Error!void {
        if (values.len == 0) return;
        try profile.say(begins);
        for (values) |value| {
            try profile.text.print(profile.arena, " ({s} (param \"V{d}\"))", .{ filter, profile.values.items.len });
            try profile.values.append(profile.arena, value);
        }
        try profile.say(")\n");
    }
};

/// The folder of the developer's tools this machine uses, by which `/usr/bin/cc` and `git` find
/// theirs: a whole application where they are in one.
fn developer(arena: Allocator) Allocator.Error!?[]const u8 {
    var buffer: [system.path_most]u8 = undefined;
    const path = system.follow("/private/var/db/xcode_select_link", &buffer) orelse
        system.follow("/Applications/Xcode.app/Contents/Developer", &buffer) orelse return null;
    const end = if (std.mem.find(u8, path, ".app/")) |at| at + ".app".len else path.len;
    return try arena.dupe(u8, path[0..end]);
}

/// Puts into `seen` all that is gone through on the way to `path`: each folder and each link, those
/// the links lead through too.
pub fn walk(arena: Allocator, path: []const u8, seen: *std.array_hash_map.String(void)) Allocator.Error!void {
    var here: []const u8 = "/";
    var left = path;
    // The system follows no more than these.
    var links_left: usize = 32;
    while (true) {
        try seen.put(arena, here, {});
        left = std.mem.trimStart(u8, left, "/");
        if (left.len == 0) return;
        const end = std.mem.findScalar(u8, left, '/') orelse left.len;
        const part = left[0..end];
        left = left[end..];
        if (std.mem.eql(u8, part, ".")) continue;
        if (std.mem.eql(u8, part, "..")) {
            here = std.Io.Dir.path.dirname(here) orelse "/";
            continue;
        }
        const next = try std.Io.Dir.path.joinZ(arena, &.{ here, part });
        var buffer: [system.path_most]u8 = undefined;
        const target = system.readLink(next, &buffer) orelse "";
        if (target.len == 0 or links_left == 0) {
            here = next;
            continue;
        }
        links_left -= 1;
        try seen.put(arena, next, {});
        left = try arena.print("{s}{s}", .{ target, left });
        if (std.Io.Dir.path.isAbsolute(target)) here = "/";
    }
}
