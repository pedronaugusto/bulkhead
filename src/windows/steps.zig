//! The steps of the helper's on Windows that say more to its caller than that they were refused.

/// What a Windows without the walls refuses.
pub const walls = "process security environment, which makes the walls";
/// What a Windows with the walls refuses of them for a reason of its own, which the number tells.
pub const policy = "process security environment, as this plan asks for it";
/// What a Windows with the walls refuses once it has no room for more of them.
pub const room = "process security environment, for which no room is left";

/// The step that was refused where the call that makes the walls gave `code`.
pub fn ofWalls(code: u32) []const u8 {
    const no_system_resources = 0x8007_05AA;
    const not_supported = 0x8007_0032;
    return switch (code) {
        no_system_resources => room,
        not_supported => walls,
        else => policy,
    };
}

/// What this version asks no Windows for.
pub const unwritten = struct {
    pub const open_network = "an open network";
    pub const door = "a door through the network's wall";
};
