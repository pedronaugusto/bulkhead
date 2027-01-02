//! The file system a program finds inside. Where namespaces may be made: an empty root in memory, the
//! folders it was given, the system's own to read, and nothing else, so what is not mounted is not
//! there to be reached. Where none may: the machine's own, and the rules that keep it to the same.
const std = @import("std");
const Allocator = std.mem.Allocator;
const landlock = @import("landlock.zig");
const step = @import("steps.zig");
const system = @import("system.zig");
const wire = @import("../wire.zig");
const plan_file = @import("../plan.zig");
const Steps = step.Steps;
const print = step.print;
const Rule = landlock.Rule;
const isFolder = landlock.isFolder;

/// Where the folder made for the program is in a root of its own.
const home = "/tmp";

/// What a program needs of the system to start at all, to read. Those that are not there are left
/// out, and those that are links are links inside too.
const system_folders = [_][:0]const u8{
    "/usr",                     "/bin",                      "/sbin",             "/lib",                 "/lib32",          "/lib64",
    "/libx32",                  "/nix/store",                "/gnu/store",        "/etc/ld.so.cache",     "/etc/ld.so.conf", "/etc/ld.so.conf.d",
    "/etc/ld-musl-x86_64.path", "/etc/ld-musl-aarch64.path", "/etc/alternatives", "/etc/ca-certificates", "/etc/localtime",
};
/// Where a system's `/etc` leads to the files it was built with, which lie in `/nix/store`.
const built = "/etc/static";
/// Whom this machine trusts, and how it speaks to them. By name, as a machine's own private keys lie
/// beside them. What they hold is given, also where they are links to places that are not.
const certificates = [_][:0]const u8{
    "/etc/ssl/certs",
    "/etc/ssl/cert.pem",
    "/etc/ssl/ca-bundle.pem",
    "/etc/ssl/openssl.cnf",
    "/etc/pki/tls/certs",
    "/etc/pki/tls/cert.pem",
    "/etc/pki/tls/cacert.pem",
    "/etc/pki/tls/openssl.cnf",
    "/etc/pki/tls/openssl.d",
    "/etc/pki/ca-trust",
    "/etc/pki/java/cacerts",
};
/// And these where the network is open: how this machine finds a name. Given as the certificates are.
const names = [_][:0]const u8{ "/etc/resolv.conf", "/etc/hosts", "/etc/nsswitch.conf", "/etc/gai.conf" };
const devices = [_][:0]const u8{ "/dev/null", "/dev/zero", "/dev/full", "/dev/random", "/dev/urandom" };

/// Where the program's own terminal stands inside, so that one who asks what it is called finds it: of
/// the machine's others there is none.
const terminal = "/dev/console";

const plain = system.mounting.no_rights_gained | system.mounting.no_devices;

/// Builds the root in `order.base` and moves this process, alone in a mount namespace of its own,
/// into it. Gives the same folders as the rules Landlock holds.
pub fn enter(steps: Steps, arena: Allocator, order: wire.Order) []const Rule {
    var rules: std.ArrayList(Rule) = .empty;
    const root = print(steps, arena, "{s}/root", .{order.base});
    steps.pass("mounts of its own", system.mount(null, "/", null, system.mounting.all_below | system.mounting.private));
    steps.pass("an empty root", system.mount("tmpfs", root, "tmpfs", plain));

    for (system_folders) |path| give(steps, arena, &rules, root, path);
    _ = giveLink(steps, arena, root, built);
    for (certificates) |path| giveHeld(steps, arena, &rules, root, path);
    if (order.network == .open) for (names) |path| giveHeld(steps, arena, &rules, root, path);
    write(steps, arena, &rules, root, order.network);

    // Its own folder first: one that was given may lie in the machine's /tmp.
    bind(steps, arena, root, print(steps, arena, "{s}/home", .{order.base}), home, .write);
    add(steps, arena, &rules, home, true);
    // The outer before the inner, so each keeps its own rights.
    const folders = arena.dupe(plan_file.Folder, order.folders) catch steps.outOfMemory();
    std.mem.sort(plan_file.Folder, folders, {}, struct {
        fn shorter(_: void, a: plan_file.Folder, b: plan_file.Folder) bool {
            return a.path.len < b.path.len;
        }
    }.shorter);
    for (folders) |folder| {
        const path = print(steps, arena, "{s}", .{folder.path});
        bind(steps, arena, root, path, path, folder.access);
        add(steps, arena, &rules, path, folder.access == .write);
    }

    for (devices) |path| device(steps, arena, root, path, path);
    if (order.terminal) {
        // By this name a program finds the terminal it was started on, and no other.
        device(steps, arena, root, "/dev/tty", "/dev/tty");
        var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
        const length = steps.take("the terminal's name", system.readLink("/proc/self/fd/0", &buffer));
        device(steps, arena, root, print(steps, arena, "{s}", .{buffer[0..length]}), terminal);
        // It is opened by `/dev/stdin` and its like too, which lead to where it is outside.
        add(steps, arena, &rules, terminal, true);
    }
    for ([_][2][:0]const u8{
        .{ "/proc/self/fd", "/dev/fd" },
        .{ "/proc/self/fd/0", "/dev/stdin" },
        .{ "/proc/self/fd/1", "/dev/stdout" },
        .{ "/proc/self/fd/2", "/dev/stderr" },
    }) |link| steps.pass(link[1], system.makeLink(link[0], print(steps, arena, "{s}{s}", .{ root, link[1] })));
    const processes = print(steps, arena, "{s}/proc", .{root});
    folderAt(steps, arena, processes);
    steps.pass("the processes' own files", system.mount("proc", processes, "proc", plain | system.mounting.no_programs));
    add(steps, arena, &rules, "/dev", true);
    add(steps, arena, &rules, "/proc", true);

    const old = print(steps, arena, "{s}/old", .{root});
    folderAt(steps, arena, old);
    steps.pass("the new root", system.changeRoot(root, old));
    steps.pass("into it", system.enterFolder("/"));
    steps.pass("the old root gone", system.detach("/old"));
    _ = system.removeFolder("/old");
    for (order.links) |link| {
        const at = print(steps, arena, "{s}", .{link.at});
        // A link in a folder that was given is there already.
        if (system.find(at).passed()) continue;
        folderAt(steps, arena, print(steps, arena, "{s}", .{std.Io.Dir.path.dirnamePosix(at).?}));
        steps.pass(at, system.makeLink(print(steps, arena, "{s}", .{link.to}), at));
    }
    steps.pass("the root itself to read", system.deny("/", .{ .writing = true, .all_below = false, .devices = true }));
    return rules.items;
}

/// The rules for the same folders where they are, for a program in no namespace: the machine's root is
/// its own, and Landlock alone keeps it to these. What `enter` writes for it is not there, and of
/// `/proc`, which shows the machine's, nothing is written.
pub fn stay(steps: Steps, arena: Allocator, order: wire.Order) []const Rule {
    var rules: std.ArrayList(Rule) = .empty;
    for (system_folders) |path| {
        var to: [1]u8 = undefined;
        // Where a link leads is given by its own name, or is not.
        if (system.find(path).passed() and !system.readLink(path, &to).passed()) add(steps, arena, &rules, path, false);
    }
    for (certificates) |path| if (followed(steps, arena, path) != null) add(steps, arena, &rules, path, false);
    if (order.network == .open) for (names) |path| if (followed(steps, arena, path) != null) add(steps, arena, &rules, path, false);
    for (devices) |path| add(steps, arena, &rules, path, true);
    add(steps, arena, &rules, "/proc", false);
    if (order.terminal) {
        var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
        const length = steps.take("the terminal's name", system.readLink("/proc/self/fd/0", &buffer));
        add(steps, arena, &rules, print(steps, arena, "{s}", .{buffer[0..length]}), true);
        add(steps, arena, &rules, "/dev/tty", true);
    }
    rules.append(arena, .{ .path = homeOf(steps, arena, order), .write = true, .followed = true }) catch steps.outOfMemory();
    for (order.folders) |folder|
        rules.append(arena, .{ .path = print(steps, arena, "{s}", .{folder.path}), .write = folder.access == .write, .followed = true }) catch steps.outOfMemory();
    return rules.items;
}

/// Whether `path`, and where it leads if it is a link, is in what `rules` give. To ask the system whether
/// it may be run is to ask who the user is, and not Landlock.
pub fn isGiven(steps: Steps, arena: Allocator, rules: []const Rule, path: [:0]const u8) bool {
    const real = followed(steps, arena, path) orelse return false;
    return for (rules) |rule| {
        if (plan_file.isWithin(real, followed(steps, arena, rule.path) orelse continue)) break true;
    } else false;
}

/// Where the program finds the folder made for it.
pub fn homeOf(steps: Steps, arena: Allocator, order: wire.Order) [:0]const u8 {
    return if (order.by.namespaces) home else print(steps, arena, "{s}/home", .{order.base});
}

/// Leaves what `/proc` shows beside the processes to be read alone: the machine's settings, and what
/// asks something of the machine by a write. There the system asks who the user is and not what
/// rights they have, and the one who started this may be the machine's root. By what is there, as
/// every system has others. Called once all that is set there is set.
pub fn closeMachine(steps: Steps, arena: Allocator) void {
    const name = "the machine's settings to read";
    const folder = steps.file(name, system.open("/proc", .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0));
    defer system.close(folder);
    var buffer: [2048]u8 align(8) = undefined;
    while (true) {
        const length = steps.take(name, system.readFolder(folder, &buffer));
        if (length == 0) return;
        var entries: system.Entries = .{ .left = buffer[0..length] };
        while (entries.next()) |entry| {
            if (std.ascii.isDigit(entry[0]) or std.mem.eql(u8, entry, ".") or std.mem.eql(u8, entry, "..")) continue;
            const path = print(steps, arena, "/proc/{s}", .{entry});
            var to: [1]u8 = undefined;
            // A link there leads to what a process has.
            if (system.readLink(path, &to).passed()) continue;
            steps.pass(path, system.mount(path, path, null, system.mounting.bind));
            steps.pass(path, system.deny(path, .{ .writing = true, .all_below = false, .devices = true }));
        }
    }
}

/// One of the system's own, where this machine has it.
fn give(steps: Steps, arena: Allocator, rules: *std.ArrayList(Rule), root: []const u8, path: [:0]const u8) void {
    if (giveLink(steps, arena, root, path)) return;
    if (!system.find(path).passed()) return;
    bind(steps, arena, root, path, path, .read);
    add(steps, arena, rules, path, false);
}

/// The same link inside, where `path` is one. Where it leads is reached by the same path inside, or
/// is not there.
fn giveLink(steps: Steps, arena: Allocator, root: []const u8, path: [:0]const u8) bool {
    var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const length = system.readLink(path, &buffer);
    if (!length.passed()) return false;
    const to = print(steps, arena, "{s}{s}", .{ root, path });
    folderAt(steps, arena, print(steps, arena, "{s}", .{std.Io.Dir.path.dirnamePosix(to).?}));
    steps.pass(path, system.makeLink(print(steps, arena, "{s}", .{buffer[0..length.count()]}), to));
    return true;
}

/// What `path` holds, where this machine has it, and where no link leads on from it.
fn giveHeld(steps: Steps, arena: Allocator, rules: *std.ArrayList(Rule), root: []const u8, path: [:0]const u8) void {
    const real = followed(steps, arena, path) orelse return;
    bind(steps, arena, root, real, path, .read);
    add(steps, arena, rules, path, false);
}

/// Where the links at `path` lead, null where nothing is there.
fn followed(steps: Steps, arena: Allocator, path: [:0]const u8) ?[:0]const u8 {
    const opened = system.open(path, .{ .PATH = true, .CLOEXEC = true }, 0);
    if (!opened.passed()) return null;
    defer system.close(opened.file());
    var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const length = steps.take(path, system.readLink(print(steps, arena, "/proc/self/fd/{d}", .{opened.file()}), &buffer));
    return print(steps, arena, "{s}", .{buffer[0..length]});
}

/// The machine's device at `from`, at `to` below the root.
fn device(steps: Steps, arena: Allocator, root: []const u8, from: [:0]const u8, to: [:0]const u8) void {
    const target = print(steps, arena, "{s}{s}", .{ root, to });
    empty(steps, arena, target);
    steps.pass(to, system.mount(from, target, null, system.mounting.bind));
    // Written to all the same, as a device is no file: its mode and owner are what is kept. The
    // one who started this may be the machine's root, whose device it is.
    steps.pass(to, system.deny(target, .{ .writing = true, .all_below = false, .devices = false }));
}

/// Mounts what is at `from` at `to` below the root. No part of `from` may be a link: the caller
/// resolved it, and one that is there now was put there since.
fn bind(steps: Steps, arena: Allocator, root: []const u8, from: [:0]const u8, to: []const u8, access: plan_file.Folder.Access) void {
    const source = steps.file(from, system.openWithoutLinks(from));
    const target = print(steps, arena, "{s}{s}", .{ root, to });
    if (isFolder(source)) folderAt(steps, arena, target) else empty(steps, arena, target);
    steps.pass(from, system.mount(print(steps, arena, "/proc/self/fd/{d}", .{source}), target, null, system.mounting.bind | system.mounting.all_below));
    steps.pass(from, system.deny(target, .{ .writing = access == .read, .all_below = true, .devices = true }));
    system.close(source);
}

/// The few files programs ask for that would tell of the machine: written here instead.
fn write(steps: Steps, arena: Allocator, rules: *std.ArrayList(Rule), root: []const u8, network: wire.Order.Way) void {
    const user = system.userId();
    const group = system.groupId();
    const files = [_]struct { [:0]const u8, []const u8 }{
        .{ "/etc/passwd", print(steps, arena, "program:x:{d}:{d}::{s}:/bin/sh\nnobody:x:65534:65534::/:/bin/false\n", .{ user, group, home }) },
        .{ "/etc/group", print(steps, arena, "program:x:{d}:\nnogroup:x:65534:\n", .{group}) },
        .{ "/etc/hosts", "127.0.0.1 localhost\n::1 localhost\n" },
        .{ "/etc/nsswitch.conf", "passwd: files\ngroup: files\nhosts: files\n" },
    };
    for (files[0..if (network == .open) 2 else files.len]) |file| {
        const to = print(steps, arena, "{s}{s}", .{ root, file[0] });
        empty(steps, arena, to);
        steps.pass(file[0], step.put(to, file[1]));
        add(steps, arena, rules, file[0], false);
    }
}

fn add(steps: Steps, arena: Allocator, rules: *std.ArrayList(Rule), path: [:0]const u8, may_write: bool) void {
    rules.append(arena, .{ .path = path, .write = may_write }) catch steps.outOfMemory();
}

/// A folder at `path`, and those above it.
fn folderAt(steps: Steps, arena: Allocator, path: [:0]const u8) void {
    for (path[1..], 1..) |byte, at| if (byte == '/') {
        _ = system.makeFolder(print(steps, arena, "{s}", .{path[0..at]}));
    };
    _ = system.makeFolder(path);
}

/// A file with nothing in it at `path`, to write or to mount over.
fn empty(steps: Steps, arena: Allocator, path: [:0]const u8) void {
    folderAt(steps, arena, print(steps, arena, "{s}", .{std.Io.Dir.path.dirnamePosix(path).?}));
    system.close(steps.file(path, system.open(path, .{ .ACCMODE = .WRONLY, .CREAT = true, .CLOEXEC = true }, 0o644)));
}
