//! What a project that depends on bulkhead writes.
const std = @import("std");
const bulkhead = @import("bulkhead");

pub fn main() !void {
    const plan: bulkhead.Plan = .{ .argv = &.{"/program"}, .cwd = "/given", .folders = &.{.{ .path = "/given", .access = .read }} };
    std.debug.assert(plan.asked().contains(.files));
    _ = &bulkhead.start;
}
