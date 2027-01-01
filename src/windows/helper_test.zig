//! What the helper does where the system refuses it an answer about the job, or a thread of it.
const std = @import("std");
const aegis = @import("aegis");
const helper = @import("helper.zig");
const system = @import("system.zig");
const wire = @import("../wire.zig");
const Hold = helper.Hold;
const Job = helper.Job;
const Watch = helper.Watch;
const units_in_millisecond = helper.units_in_millisecond;

/// A job that holds one process, which waits for a minute.
const Held = struct {
    job: Job,
    process: aegis.own.OwnedIo(std.process.Child, end),

    fn end(process: *std.process.Child, io: std.Io) void {
        process.kill(io);
    }

    fn make() !Held {
        const nobody = struct {
            fn tell(_: wire.Word) void {}
        };
        helper.teller = &nobody.tell;
        const job: Job = .make(.{});
        var process = try std.process.spawn(std.testing.io, .{ .argv = &.{ "ping.exe", "-n", "60", "127.0.0.1" }, .stdin = .ignore, .stdout = .ignore });
        errdefer process.kill(std.testing.io);
        try std.testing.expect(system.AssignProcessToJobObject(job.handle, process.id.?) != 0);
        return .{ .job = job, .process = .init(process) };
    }

    fn deinit(held: *Held) void {
        held.process.deinit(std.testing.io);
        _ = system.CloseHandle(held.job.handle);
    }

    /// The same, by a handle that has the right to `access` alone.
    fn only(handle: system.Handle, access: u32) !system.Handle {
        var other: system.Handle = undefined;
        try std.testing.expect(system.DuplicateHandle(system.own_process, handle, system.own_process, &other, access, 0, 0) != 0);
        return other;
    }
};

test "an end whose count the system refuses is not shown, and a limit it is refused for is not taken for kept" {
    var held: Held = try .make();
    defer held.deinit();
    const to_end = 0x8;
    var job = held.job;
    job.handle = try Held.only(held.job.handle, to_end);
    defer _ = system.CloseHandle(job.handle);
    job.patience = 100 * units_in_millisecond;
    var watch: Watch = .{ .job = job, .hold = .{ .job = job }, .process = held.process.borrow().id.?, .channel = undefined, .limits = .{ .processor_microseconds = 1 << 40 }, .until = null };
    // Once is not for long enough.
    try std.testing.expectEqual(null, try watch.passed());
    system.Sleep(150);
    try std.testing.expectError(error.NotCounted, watch.passed());
    try std.testing.expectEqual(1, held.job.counted().?.active);
    // Nor does a pause end the program for want of a list.
    var hold: Hold = .{ .job = job };
    defer hold.stopped.deinit(Hold.gpa);
    try std.testing.expectEqual(.unfinished, hold.stop());
    system.Sleep(150);
    try std.testing.expectEqual(.not_shown, hold.stop());
    try std.testing.expectEqual(1, held.job.counted().?.active);
    try std.testing.expect(!job.end());
    // It was ended all the same, and who may count sees it.
    try std.testing.expect(held.job.end());
}

test "a pause that still finds others to stop once its time is over is not shown" {
    var held: Held = try .make();
    defer held.deinit();
    var hold: Hold = .{ .job = held.job };
    // The first look finds the threads of the process, and by then the time is over.
    hold.job.patience = 0;
    defer hold.stopped.deinit(Hold.gpa);
    try std.testing.expectEqual(.not_shown, hold.stop());
    try std.testing.expect(hold.stopped.items.len != 0);
    try std.testing.expectEqual(.done, hold.goOn());
}

test "one that is refused to go on is told of, until it has ended" {
    var held: Held = try .make();
    defer held.deinit();
    var hold: Hold = .{ .job = held.job };
    defer hold.stopped.deinit(Hold.gpa);
    // Asked again until it is told, as `settle` does: a look may take longer than the limits are
    // left alone.
    const first = while (true) {
        const outcome = hold.stop();
        if (outcome != .unfinished) break outcome;
    };
    try std.testing.expectEqual(.done, first);
    try std.testing.expect(hold.stopped.items.len != 0);
    hold.refused = .{};
    hold.job.patience = 100 * units_in_millisecond;
    // By this one it may be waited for and no more.
    const whole = hold.stopped.items[0].handle;
    hold.stopped.items[0].handle = try Held.only(whole, 0x0010_0000);
    const last = while (true) : (system.Sleep(1)) {
        const outcome = hold.goOn();
        if (outcome != .unfinished) break outcome;
    };
    try std.testing.expectEqual(.not_shown, last);
    try std.testing.expectEqual(1, hold.stopped.items.len);
    // Told to stop once, so once is enough.
    try std.testing.expectEqual(1, system.ResumeThread(whole));
    _ = system.CloseHandle(whole);
    try std.testing.expect(held.job.end());
    // The job counts a process no longer a moment before its threads are told of as ended. Each
    // time it is asked to go on the wait begins anew.
    hold.refused = .{};
    hold.job.patience = 5000 * units_in_millisecond;
    const after = while (true) : (system.Sleep(1)) {
        const outcome = hold.goOn();
        if (outcome != .unfinished) break outcome;
    };
    try std.testing.expectEqual(.done, after);
}
