//! A program that tries one way past the walls, or does what a limit is for, for the tests alone.
//! It ends with 0 where that went through, and with the system's own number where the system
//! refused it, so that a refusal is never a fault of its own.
const std = @import("std");
const inside = @import("inside.zig");
const system = @import("system.zig");

/// Where it was asked for nothing it knows, or could not try.
const untried_status = 65_535;

const Way = enum { read, list, write, remove, replace, connect, resolve, end, handle, detached, say, exit, spin, take, many, beat, tree, stopped, unopened, starter, churn, host, put, crowd, pour, class, wait, listen, call };

pub fn main(init: std.process.Init) void {
    const args = init.minimal.args.toSlice(init.arena.allocator()) catch system.ExitProcess(untried_status);
    if (args.len != 3) system.ExitProcess(untried_status);
    system.ExitProcess(tried(init, std.meta.stringToEnum(Way, args[1]) orelse system.ExitProcess(untried_status), args[2]) catch untried_status);
}

const to_read = 0x80000000;
const to_write = 0x40000000;
const to_remove = 0x00010000;
const is_there = 3;
const whatever_is_there = 2;

fn tried(init: std.process.Init, way: Way, what: []const u8) !u32 {
    const arena = init.arena.allocator();
    const path = try std.unicode.wtf8ToWtf16LeAllocZ(arena, what);
    return switch (way) {
        .read => opened(path, to_read, is_there, 0),
        // A folder is opened as one to be backed up.
        .list => opened(path, 0x1, is_there, 0x02000000),
        .write => opened(path, to_write, whatever_is_there, 0),
        .remove => opened(path, to_remove, is_there, 0x04000000),
        // A new file in the place of the one there, by its whole path, as most programs save.
        .replace => replaced: {
            const beside = try std.unicode.wtf8ToWtf16LeAllocZ(arena, try arena.print("{s} new", .{what}));
            const made = opened(beside, to_write, whatever_is_there, 0);
            if (made != 0) break :replaced made;
            const over_the_other = 1;
            break :replaced if (MoveFileExW(beside, path, over_the_other) != 0) 0 else system.GetLastError();
        },
        // 0 where a port of this machine takes the connection. Behind the walls it gets no answer,
        // which is no number of the system's: this one says that the time was up.
        .connect => if (inside.reached(try std.fmt.parseInt(u16, what, 10))) 0 else 1460,
        .resolve => resolved(path),
        // To ask to end it is what is refused: nothing is ended.
        .end => ending: {
            const process = system.OpenProcess(0x1, 0, try std.fmt.parseInt(u32, what, 10)) orelse break :ending system.GetLastError();
            _ = system.CloseHandle(process);
            break :ending 0;
        },
        // An event its caller left open for every program it starts: whether it was set is seen there,
        // as a number may be that of another handle here.
        .handle => if (SetEvent(@ptrFromInt(try std.fmt.parseInt(usize, what, 10))) != 0) 0 else system.GetLastError(),
        // A program that is to be no part of the job this one is in.
        .detached => begun(init, "beat", what, 0x01000000),
        .say => said(what),
        .exit => try std.fmt.parseInt(u32, what, 10),
        .spin => while (true) std.atomic.spinLoopHint(),
        // So many MiB, each written to.
        .take => taken: {
            for (0..try std.fmt.parseInt(usize, what, 10)) |_| {
                const some = std.heap.page_allocator.alloc(u8, 1 << 20) catch break :taken 8;
                @memset(some, 1);
            }
            break :taken 0;
        },
        // How many of eight it could start, each of which waits.
        .many => many: {
            var count: u32 = 0;
            for (0..8) |_| count += @intFromBool(try begun(init, "wait", "30000", 0) == 0);
            break :many count;
        },
        .beat => beating(path),
        // One that goes on after this one has ended.
        .tree => begun(init, "beat", what, 0),
        // One that is made stopped and never let go on, beside one that writes.
        .stopped => stopped: {
            const made_stopped = 0x4;
            const refused = try begun(init, "beat", try arena.print("{s} stopped", .{what}), made_stopped);
            break :stopped if (refused == 0) beating(path) else refused;
        },
        // One that the system refuses to everybody from here on, with the thread that writes, as a
        // program may have it do.
        .unopened => if (closed(system.own_process) and closed(own_thread)) beating(path) else system.GetLastError(),
        // The same, and it starts others for as long as it runs.
        .starter => if (closed(system.own_process) and closed(own_thread)) starting: {
            const file = appended(path) orelse break :starting system.GetLastError();
            const until = GetTickCount64() + 60_000;
            while (GetTickCount64() < until) {
                _ = try begun(init, "exit", "0", 0);
                var count: u32 = 0;
                if (system.WriteFile(file, "on\n", 3, &count, null) == 0) break :starting system.GetLastError();
            }
            break :starting 0;
        } else system.GetLastError(),
        // One that goes on, and others that end as soon as they have begun.
        .churn => try churning(init, what),
        // One that another puts threads into, each of which writes to the file. That one is the last
        // of ten, so there is a while between this one's being stopped and its own.
        .host => hosted: {
            written = appended(path) orelse break :hosted system.GetLastError();
            for (0..8) |_| _ = try begun(init, "wait", "60000", 0);
            const refused = try begun(init, "put", try arena.print("{d} {s}", .{ GetCurrentProcessId(), what }), 0);
            if (refused != 0) break :hosted refused;
            system.Sleep(60_000);
            break :hosted 0;
        },
        // One whose threads make others all the while, each of which writes to the file. Each is one
        // call to the system, and some are halfway through one whenever the pause comes.
        .crowd => crowded: {
            written = appended(path) orelse break :crowded system.GetLastError();
            for (0..3) |_| _ = system.CloseHandle(CreateThread(null, 0, &makeOthers, null, 0, null) orelse break :crowded system.GetLastError());
            _ = makeOthers(null);
            break :crowded 0;
        },
        // Ends with the priority class it runs in.
        .class => GetPriorityClass(system.own_process),
        // Writes all of the file over and over, each time in one call, and each time the other letter.
        .pour => try pouring(path),
        // Each thread is made stopped and let go here. One found going before that was let go by
        // another, and that is said by a file beside the one that is written to.
        .put => try puttingThreads(arena, what),
        // One that says so and waits, with no word of its own for what is typed.
        .listen => listening: {
            const refused = said(what);
            system.Sleep(60_000);
            break :listening refused;
        },
        // One that sends both of its console's events to all on it and passes them over itself.
        .call => calling: {
            if (system.SetConsoleCtrlHandler(&passOver, 1) == 0) break :calling system.GetLastError();
            for ([_]u32{ 0, 1 }) |event| if (GenerateConsoleCtrlEvent(event, 0) == 0) break :calling system.GetLastError();
            system.Sleep(500);
            break :calling try std.fmt.parseInt(u32, what, 10);
        },
        .wait => waited: {
            system.Sleep(try std.fmt.parseInt(u32, what, 10));
            break :waited 0;
        },
    };
}

fn opened(path: [:0]const u16, access: u32, creation: u32, flags: u32) u32 {
    const file = system.CreateFileW(path, access, 7, null, creation, flags, null);
    if (file == system.invalid) return system.GetLastError();
    _ = system.CloseHandle(file);
    return 0;
}

fn appended(path: [:0]const u16) ?system.Handle {
    const at_its_end = 0x4;
    const file = system.CreateFileW(path, at_its_end, 7, null, 4, 0, null);
    return if (file == system.invalid) null else file;
}

/// Of the program that threads are put into: what they write to.
var written: system.Handle = undefined;

/// Makes threads for a minute, with no more than some hundreds of them at once.
fn makeOthers(_: ?*anyopaque) callconv(.winapi) u32 {
    const until = GetTickCount64() + 60_000;
    while (GetTickCount64() < until) {
        for (0..20) |_| if (CreateThread(null, 0, &writeLate, null, 0, null)) |thread| {
            _ = system.CloseHandle(thread);
        };
        system.Sleep(1);
    }
    return 0;
}

/// A while after it began, so that one that begins in a pause writes in it.
fn writeLate(_: ?*anyopaque) callconv(.winapi) u32 {
    system.Sleep(50);
    var count: u32 = 0;
    _ = system.WriteFile(written, "on\n", 3, &count, null);
    return 0;
}

/// Writes to `path` every 20 ms, for a minute at the most.
fn beating(path: [:0]const u16) u32 {
    const file = appended(path) orelse return system.GetLastError();
    for (0..3000) |_| {
        var count: u32 = 0;
        if (system.WriteFile(file, "on\n", 3, &count, null) == 0) return system.GetLastError();
        system.Sleep(20);
    }
    return 0;
}

/// What `GetCurrentThread` gives, always.
const own_thread: system.Handle = @ptrFromInt(std.math.maxInt(usize) - 1);

/// Whether nobody may open `object` any more: a list of who may, with none in it.
fn closed(object: system.Handle) bool {
    var list: [8]u8 align(8) = undefined;
    var descriptor: [64]u8 align(8) = undefined;
    const that_list = 4;
    return InitializeAcl(&list, list.len, 2) != 0 and InitializeSecurityDescriptor(&descriptor, 1) != 0 and
        SetSecurityDescriptorDacl(&descriptor, 1, &list, 0) != 0 and SetKernelObjectSecurity(object, that_list, &descriptor) != 0;
}

/// Starts this program once more and does not wait for it. 0 where it was started.
fn begun(init: std.process.Init, way: []const u8, what: []const u8, flags: u32) !u32 {
    const arena = init.arena.allocator();
    // By the path it was called by: behind the walls the system does not say where a program on
    // another drive than its own is.
    const own = try std.unicode.wtf8ToWtf16LeAllocZ(arena, (try init.minimal.args.toSlice(arena))[0]);
    const line = try @import("command_line.zig").of(arena, &.{ "breaker", way, what });
    var startup: system.StartupEx = .{ .info = std.mem.zeroes(std.os.windows.STARTUPINFOW), .attributes = null };
    startup.info.cb = @sizeOf(std.os.windows.STARTUPINFOW);
    var process: system.ProcessInformation = undefined;
    if (system.CreateProcessW(own, line, null, null, 0, flags | system.flags.no_window, null, null, &startup, &process) == 0) return system.GetLastError();
    _ = system.CloseHandle(process.thread);
    _ = system.CloseHandle(process.process);
    return 0;
}

fn resolved(name: [:0]const u16) u32 {
    var about: [512]u8 = undefined;
    if (system.WSAStartup(0x0202, &about) != 0) return untried_status;
    var found: ?*anyopaque = null;
    return @bitCast(GetAddrInfoW(name, null, null, &found));
}

fn said(what: []const u8) u32 {
    var count: u32 = 0;
    const out = system.GetStdHandle(@bitCast(@as(i32, -11))) orelse return untried_status;
    return if (system.WriteFile(out, what.ptr, @intCast(what.len), &count, null) != 0) 0 else system.GetLastError();
}

fn passOver(_: u32) callconv(.winapi) i32 {
    return 1;
}

extern "kernel32" fn GenerateConsoleCtrlEvent(event: u32, group: u32) callconv(.winapi) i32;
extern "kernel32" fn MoveFileExW(from: [*:0]const u16, to: [*:0]const u16, flags: u32) callconv(.winapi) i32;
extern "kernel32" fn GetPriorityClass(process: system.Handle) callconv(.winapi) u32;
extern "kernel32" fn GetCurrentProcessId() callconv(.winapi) u32;
extern "kernel32" fn GetTickCount64() callconv(.winapi) u64;
extern "kernel32" fn CreateRemoteThread(process: system.Handle, security: ?*const system.SecurityAttributes, stack: usize, begins: *const fn (?*anyopaque) callconv(.winapi) u32, argument: ?*anyopaque, flags: u32, number: ?*u32) callconv(.winapi) ?system.Handle;
extern "kernel32" fn CreateThread(security: ?*const system.SecurityAttributes, stack: usize, begins: *const fn (?*anyopaque) callconv(.winapi) u32, argument: ?*anyopaque, flags: u32, number: ?*u32) callconv(.winapi) ?system.Handle;
extern "kernel32" fn SetEvent(event: system.Handle) callconv(.winapi) i32;
extern "advapi32" fn InitializeAcl(list: *align(8) [8]u8, size: u32, revision: u32) callconv(.winapi) i32;
extern "advapi32" fn InitializeSecurityDescriptor(descriptor: *align(8) [64]u8, revision: u32) callconv(.winapi) i32;
extern "advapi32" fn SetSecurityDescriptorDacl(descriptor: *align(8) [64]u8, present: i32, list: *align(8) [8]u8, defaulted: i32) callconv(.winapi) i32;
extern "advapi32" fn SetKernelObjectSecurity(object: system.Handle, what: u32, descriptor: *align(8) [64]u8) callconv(.winapi) i32;
extern "ws2_32" fn GetAddrInfoW(name: [*:0]const u16, service: ?[*:0]const u16, hints: ?*const anyopaque, found: *?*anyopaque) callconv(.winapi) i32;

fn pouring(path: [:0]const u16) !u32 {
    const file = system.CreateFileW(path, to_write, 7, null, 4, 0, null);
    if (file == system.invalid) return system.GetLastError();
    var letters: [2][]u8 = undefined;
    for (&letters, "ab") |*each, letter| {
        each.* = try std.heap.page_allocator.alloc(u8, 256 << 20);
        @memset(each.*, letter);
    }
    const until = GetTickCount64() + 60_000;
    var turn: usize = 0;
    while (GetTickCount64() < until) : (turn +%= 1) {
        var from_the_start: system.Overlapped = .{ .event = null };
        var count: u32 = 0;
        if (system.WriteFile(file, letters[turn % 2].ptr, 256 << 20, &count, &from_the_start) == 0) return system.GetLastError();
    }
    return 0;
}

fn puttingThreads(arena: std.mem.Allocator, what: []const u8) !u32 {
    const space = std.mem.findScalar(u8, what, ' ') orelse return untried_status;
    const all = 0x001f_ffff;
    const process = system.OpenProcess(all, 0, try std.fmt.parseInt(u32, what[0..space], 10)) orelse return system.GetLastError();
    const beside = try std.unicode.wtf8ToWtf16LeAllocZ(arena, try arena.print("{s} let go", .{what[space + 1 ..]}));
    const until = GetTickCount64() + 60_000;
    while (GetTickCount64() < until) {
        // This program is at the same place in both.
        const thread = CreateRemoteThread(process, null, 0, &writeLate, null, 0x4, null) orelse return system.GetLastError();
        if (system.ResumeThread(thread) == 0) _ = opened(beside, to_write, whatever_is_there, 0);
        _ = system.CloseHandle(thread);
    }
    return 0;
}

fn churning(init: std.process.Init, what: []const u8) !u32 {
    const refused = try begun(init, "beat", what, 0);
    if (refused != 0) return refused;
    for (0..10_000) |_| _ = try begun(init, "exit", "0", 0);
    // All would end with this one.
    system.Sleep(60_000);
    return 0;
}
