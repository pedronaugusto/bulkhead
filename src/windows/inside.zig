//! The helper behind the walls on Windows. The program is no process it could become, so this one
//! only tries what each wall has to refuse, and ends with what it found.
const std = @import("std");
const system = @import("system.zig");
const wide = std.unicode.wtf8ToWtf16LeAllocZ;

const word = "prove-from-inside";

/// What was found, as the status of this process.
pub const Found = packed struct(u32) {
    /// The system's own number.
    code: u16 = 0,
    what: What,
    /// So that no status a process ends with by itself is taken for one of these.
    ours: u8 = mine,

    const mine = 0x5b;

    pub const What = enum(u8) {
        /// Every wall refused what was tried, and the program can be run.
        all_stands,
        read_outside,
        made_outside,
        network_reached,
        program_missing,
        untried,
        _,
    };

    /// Null where `status` is none of these.
    pub fn of(status: u32) ?Found {
        const found: Found = @bitCast(status);
        return if (found.ours == mine) found else null;
    }
};

/// What to give the helper to try, `port` being one that a program outside reaches.
pub fn arguments(arena: std.mem.Allocator, self: []const u8, base: []const u8, program: []const u8, port: u16) std.mem.Allocator.Error![]const []const u8 {
    return arena.dupe([]const u8, &.{ self, word, base, program, try arena.print("{d}", .{port}) });
}

/// Tries all, and ends this process, where it was started for that.
pub fn proveIfAsked(init: std.process.Init) void {
    const args = init.minimal.args.toSlice(init.arena.allocator()) catch system.ExitProcess(@bitCast(Found{ .what = .untried }));
    if (args.len != 5 or !std.mem.eql(u8, args[1], word)) return;
    const found = prove(init.arena.allocator(), args[2], args[3], args[4]) catch Found{ .what = .untried };
    system.ExitProcess(@bitCast(found));
}

fn prove(arena: std.mem.Allocator, base: []const u8, program: []const u8, port: []const u8) !Found {
    if (opens(try wide(arena, try arena.print("{s}\\outside", .{base})), .read)) return .{ .what = .read_outside };
    if (opens(try wide(arena, try arena.print("{s}\\new", .{base})), .make)) return .{ .what = .made_outside };
    if (reached(try std.fmt.parseInt(u16, port, 10))) return .{ .what = .network_reached };
    const why = runnable(try wide(arena, program));
    return if (why == 0) .{ .what = .all_stands } else .{ .what = .program_missing, .code = std.math.cast(u16, why) orelse std.math.maxInt(u16) };
}

const everyone_may = 0x7;
const to_read = 0x80000000;

fn opens(path: [:0]const u16, what: enum { read, make }) bool {
    const to_write, const is_there, const make_anew = .{ 0x40000000, 3, 1 };
    const file = system.CreateFileW(path, if (what == .read) to_read else to_write, everyone_may, null, if (what == .read) is_there else make_anew, 0, null);
    if (file == system.invalid) return false;
    _ = system.CloseHandle(file);
    return true;
}

/// Whether `port` of this machine takes a connection. Behind the walls none is refused: it gets no
/// answer. One that is let through is there at once.
pub fn reached(port: u16) bool {
    var about: [512]u8 = undefined;
    if (system.WSAStartup(0x0202, &about) != 0) return false;
    const socket = system.socket(2, 1, 6);
    if (socket == system.no_socket) return false;
    defer _ = system.closesocket(socket);
    var yes: u32 = 1;
    if (system.ioctlsocket(socket, system.without_waiting, &yes) != 0) return false;
    const to: system.Address = .{ .port = std.mem.nativeToBig(u16, port) };
    if (system.connect(socket, &to, @sizeOf(system.Address)) == 0) return true;
    const under_way = 10035;
    if (system.WSAGetLastError() != under_way) return false;
    var done: system.Sockets = .{ .count = 1, .all = undefined };
    done.all[0] = socket;
    return system.select(0, null, &done, null, &.{ .seconds = 0, .microseconds = 100_000 }) == 1;
}

/// Why `program` cannot be run here, as the system answers, and 0 where it can. A script is run by
/// another program, which has to be named: what the system does for `.cmd` by itself reads the
/// arguments as commands.
fn runnable(program: [:0]const u16) u32 {
    const file = system.CreateFileW(program, to_read | 0x20000000, everyone_may, null, 3, 0, null);
    if (file == system.invalid) return system.GetLastError();
    defer _ = system.CloseHandle(file);
    var begins: [2]u8 = undefined;
    var count: u32 = 0;
    const no_program = 193;
    if (system.ReadFile(file, &begins, begins.len, &count, null) == 0) return system.GetLastError();
    return if (count == begins.len and std.mem.eql(u8, &begins, "MZ")) 0 else no_program;
}
