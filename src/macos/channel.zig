//! What the helper shares on both sides of the walls: how it reads and writes its channels, and how
//! a process of its own ends at a step.
const system = @import("system.zig");

/// The status of a process that ended at a step.
pub const refused_status = 125;

/// Whether all of `bytes` came from `from` before its end.
pub fn readWhole(from: system.File, bytes: []u8) bool {
    var have: usize = 0;
    while (have < bytes.len) {
        const got = system.read(from, bytes[have..]) orelse return false;
        if (got == 0) return false;
        have += got;
    }
    return true;
}

pub fn writeWhole(to: system.File, bytes: []const u8) bool {
    var done: usize = 0;
    while (done < bytes.len) done += system.write(to, bytes[done..]) orelse return false;
    return true;
}
