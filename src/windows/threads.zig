//! What the system says of every thread of the machine at one moment. To be told to stop is not to
//! have stopped: a thread in the middle of a call goes on with it, and is suspended as it comes back
//! from the parts of the system that let nothing in between. This alone tells the two apart.
const std = @import("std");
const system = @import("system.zig");
const Allocator = std.mem.Allocator;

pub const Threads = struct {
    bytes: []align(8) u8,
    /// Where each thread is in `bytes`, by its number: a pause asks for every one of hundreds.
    places: std.AutoHashMapUnmanaged(usize, usize),

    /// SYSTEM_PROCESS_INFORMATION, each followed by its threads.
    const Process = extern struct { next: u32, threads: u32, one: [64]u8, priority: i32, number: usize, rest: [168]u8 };
    /// SYSTEM_THREAD_INFORMATION.
    const Thread = extern struct { times: [3]i64, one: u32, begins: usize, process: usize, number: usize, priority: i32, base: i32, two: u32, state: u32, reason: u32 };
    comptime {
        std.debug.assert(@sizeOf(Process) == 256);
        std.debug.assert(@offsetOf(Process, "number") == 80);
        std.debug.assert(@sizeOf(Thread) == 80);
        std.debug.assert(@offsetOf(Thread, "state") == 68);
    }

    /// Null where the system does not say. Its page says that a later version may not.
    pub fn take(gpa: Allocator) ?Threads {
        var size: usize = 1 << 20;
        while (size <= 1 << 28) : (size *= 2) {
            const bytes = gpa.alignedAlloc(u8, .@"8", size) catch return null;
            const processes_and_threads = 5;
            const status: u32 = @bitCast(system.NtQuerySystemInformation(processes_and_threads, bytes.ptr, @intCast(size), null));
            if (status == 0) {
                var threads: Threads = .{ .bytes = bytes, .places = .empty };
                threads.place(gpa) catch {
                    threads.deinit(gpa);
                    return null;
                };
                return threads;
            }
            gpa.free(bytes);
            const more = 0xC0000004;
            if (status != more) return null;
        }
        return null;
    }

    fn place(threads: *Threads, gpa: Allocator) Allocator.Error!void {
        var at: usize = 0;
        while (true) {
            const entry = threads.record(Process, at);
            for (0..entry.threads) |which| {
                const own = at + @sizeOf(Process) + which * @sizeOf(Thread);
                try threads.places.put(gpa, threads.record(Thread, own).number, own);
            }
            if (entry.next == 0) return;
            at += entry.next;
        }
    }

    fn record(threads: Threads, comptime Record: type, at: usize) Record {
        return std.mem.bytesToValue(Record, threads.bytes[at..][0..@sizeOf(Record)]);
    }

    pub fn deinit(threads: *Threads, gpa: Allocator) void {
        threads.places.deinit(gpa);
        gpa.free(threads.bytes);
    }

    /// Each thread once, in no order.
    pub fn iterator(threads: *const Threads) Iterator {
        return .{ .threads = threads, .places = threads.places.valueIterator() };
    }

    pub const Iterator = struct {
        threads: *const Threads,
        places: std.AutoHashMapUnmanaged(usize, usize).ValueIterator,

        pub fn next(each: *Iterator) ?struct { process: u32, number: u32 } {
            const found = each.threads.record(Thread, (each.places.next() orelse return null).*);
            // The system's numbers of both are of 32 bits, wherever else it takes them.
            return .{ .process = @intCast(found.process), .number = @intCast(found.number) };
        }
    };

    pub const State = enum {
        /// It is suspended, or has ended.
        rests,
        /// It waits in a call: for what it was to read, for one, or for a disk.
        waits,
        /// It runs, or would if it had a processor.
        runs,
    };

    /// Null where it is not among them.
    pub fn of(threads: Threads, process: usize, number: usize) ?State {
        const found = threads.record(Thread, threads.places.get(number) orelse return null);
        return if (found.process == process) stateOf(found) else null;
    }

    fn stateOf(told: Thread) State {
        const terminated = 4;
        const waiting = 5;
        const suspended = 5;
        return switch (told.state) {
            terminated => .rests,
            waiting => if (told.reason == suspended) .rests else .waits,
            else => .runs,
        };
    }
};
