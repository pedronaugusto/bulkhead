//! What runs of a start, for the tests: by where each process is and where its program was started
//! from, and never by the mark, which is among what they test.
const std = @import("std");
const c = std.c;

/// How many processes were started from a file in `top`, or work in `given`.
pub fn running(top: []const u8, given: []const u8) !usize {
    var of: Processes = try .now();
    var count: usize = 0;
    while (of.next()) |process| {
        var path: [4096]u8 = undefined;
        const length = proc_pidpath(process, &path, path.len);
        const from_top = length > 0 and std.mem.startsWith(u8, path[0..@intCast(length)], top);
        count += @intFromBool(from_top or worksIn(process, given));
    }
    return count;
}

/// The one process whose parent is `parent`.
pub fn childOf(parent: c.pid_t) !c.pid_t {
    var of: Processes = try .now();
    var found: ?c.pid_t = null;
    while (of.next()) |process| {
        var record: extern struct { process: u32, parent: u32, rest: [56]u8 } = undefined;
        if (proc_pidinfo(process, 13, 0, &record, @sizeOf(@TypeOf(record))) != @sizeOf(@TypeOf(record)) or record.parent != @as(u32, @intCast(parent))) continue;
        if (found != null) return error.Several;
        found = process;
    }
    return found orelse error.NoChild;
}

/// The ends of some processes, in the order they came to them. Whoever watches need not have started
/// them.
pub const Ends = struct {
    queue: c.fd_t,

    /// `status` is what a wait for it gives.
    pub const End = struct { process: c.pid_t, status: c_int };

    pub fn of(processes: []const c.pid_t) !Ends {
        const queue = c.kqueue();
        if (queue < 0) return error.NoQueue;
        errdefer _ = c.close(queue);
        for (processes) |process| {
            const change = [_]c.Kevent{.{ .ident = @intCast(process), .filter = c.EVFILT.PROC, .flags = c.EV.ADD, .fflags = c.NOTE.EXIT | c.NOTE.EXITSTATUS, .data = 0, .udata = 0 }};
            var none: [1]c.Kevent = undefined;
            if (c.kevent(queue, &change, 1, &none, 0, null) != 0) return error.NotWatched;
        }
        return .{ .queue = queue };
    }

    pub fn deinit(ends: Ends) void {
        _ = c.close(ends.queue);
    }

    /// The next, null where none comes within 20 seconds.
    pub fn next(ends: Ends) ?End {
        const none: [0]c.Kevent = .{};
        var event: [1]c.Kevent = undefined;
        const most: c.timespec = .{ .sec = 20, .nsec = 0 };
        if (c.kevent(ends.queue, &none, 0, &event, 1, &most) != 1) return null;
        return .{ .process = @intCast(event[0].ident), .status = @intCast(event[0].data) };
    }
};

/// Those of this user.
const Processes = struct {
    all: [100_000]c.pid_t,
    count: usize,
    at: usize,

    fn now() !Processes {
        var of: Processes = undefined;
        const listed = proc_listpids(5, c.getuid(), &of.all, @sizeOf(@TypeOf(of.all)));
        if (listed <= 0) return error.NoList;
        of.count = @as(usize, @intCast(listed)) / @sizeOf(c.pid_t);
        of.at = 0;
        return of;
    }

    fn next(of: *Processes) ?c.pid_t {
        if (of.at == of.count) return null;
        defer of.at += 1;
        return of.all[of.at];
    }
};

/// One of another user's, or one that has ended, does not say.
fn worksIn(process: c.pid_t, given: []const u8) bool {
    const Folder = extern struct { rest: [152]u8, path: [1024]u8 };
    var folders: extern struct { working: Folder, root: Folder } = undefined;
    if (proc_pidinfo(process, 9, 0, &folders, @sizeOf(@TypeOf(folders))) != @sizeOf(@TypeOf(folders))) return false;
    return std.mem.startsWith(u8, std.mem.sliceTo(&folders.working.path, 0), given);
}

extern "c" fn proc_listpids(kind: u32, of: u32, processes: [*]c.pid_t, size: c_int) c_int;
extern "c" fn proc_pidinfo(process: c.pid_t, kind: c_int, argument: u64, record: *anyopaque, size: c_int) c_int;
extern "c" fn proc_pidpath(process: c.pid_t, path: [*]u8, size: u32) c_int;
