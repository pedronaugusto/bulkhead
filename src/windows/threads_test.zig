//! What the system says of two threads that are known to be at something.
const std = @import("std");
const aegis = @import("aegis");
const system = @import("system.zig");
const Threads = @import("threads.zig").Threads;

/// The number of a thread, `none` until it has begun.
const Id = enum(u32) { none, _ };
const Number = aegis.Atomic(Id);

extern "kernel32" fn CreatePipe(reads: *system.Handle, writes: *system.Handle, security: ?*const system.SecurityAttributes, size: u32) callconv(.winapi) i32;
extern "kernel32" fn GetCurrentThreadId() callconv(.winapi) u32;
extern "kernel32" fn GetCurrentProcessId() callconv(.winapi) u32;

/// Two threads of this process that are known to be at something.
const Known = struct {
    working: Number = .init(.none),
    reading: Number = .init(.none),
    over: aegis.Atomic(enum(u8) { goes_on, over }) = .init(.goes_on),

    fn work(known: *Known) void {
        known.working.store(@fromBackingInt(GetCurrentThreadId()), .release);
        while (known.over.load(.acquire) == .goes_on) std.atomic.spinLoopHint();
    }

    fn read(known: *Known, pipe: system.Handle) void {
        known.reading.store(@fromBackingInt(GetCurrentThreadId()), .release);
        var byte: [1]u8 = undefined;
        var count: u32 = 0;
        _ = system.ReadFile(pipe, &byte, 1, &count, null);
    }

    /// How the system tells of the thread before it is told to stop, and a while after.
    fn told(of: *Number) ![2]?Threads.State {
        while (of.load(.acquire) == .none) system.Sleep(1);
        const number = @backingInt(of.load(.acquire));
        const to_stop = 0x2;
        const thread = system.OpenThread(to_stop, 0, number) orelse return error.NotOpened;
        defer _ = system.CloseHandle(thread);
        system.Sleep(50);
        const before = state(number);
        if (system.SuspendThread(thread) == system.no_count) return error.NotStopped;
        defer _ = system.ResumeThread(thread);
        system.Sleep(50);
        return .{ before, state(number) };
    }

    fn state(number: u32) ?Threads.State {
        var threads = Threads.take(std.heap.page_allocator) orelse return null;
        defer threads.deinit(std.heap.page_allocator);
        return threads.of(GetCurrentProcessId(), number);
    }
};

test "one that was at work in its own code rests once it is told to stop, and one in a read still waits" {
    var reads: system.Handle = undefined;
    var writes: system.Handle = undefined;
    try std.testing.expect(CreatePipe(&reads, &writes, null, 0) != 0);
    defer _ = system.CloseHandle(reads);
    var known: Known = .{};
    const working = try std.Thread.spawn(.{}, Known.work, .{&known});
    defer working.join();
    defer known.over.store(.over, .release);
    const reading = try std.Thread.spawn(.{}, Known.read, .{ &known, reads });
    defer reading.join();
    // The read ends with its other end.
    defer _ = system.CloseHandle(writes);
    try std.testing.expectEqual([2]?Threads.State{ .runs, .rests }, try Known.told(&known.working));
    try std.testing.expectEqual([2]?Threads.State{ .waits, .waits }, try Known.told(&known.reading));
}
