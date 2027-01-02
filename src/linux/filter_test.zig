//! The filter's own answers, each found by running its instructions as the system does. Asked of a
//! system, a call it does not have yet is refused by the system itself, with a filter or without.
const std = @import("std");
const filter = @import("filter.zig");
const system = @import("system.zig");
const expectEqual = std.testing.expectEqual;
const verdict = system.verdict;

/// What is said of a call, in the order the system has it: its number, its architecture, where it
/// was made, and its arguments, each in two halves.
const Asked = [16]u32;

fn ask(number: u32, architecture: u32) Asked {
    var asked: Asked = @splat(0);
    asked[0] = number;
    asked[1] = architecture;
    return asked;
}

/// What `instructions` answer to `asked`.
fn answer(instructions: []const system.Instruction, asked: Asked) !u32 {
    var loaded: u32 = 0;
    var at: usize = 0;
    while (at < instructions.len) : (at += 1) {
        const each = instructions[at];
        const holds = switch (each.code) {
            0x06 => return each.k,
            0x20 => {
                loaded = asked[each.k / @sizeOf(u32)];
                continue;
            },
            0x54 => {
                loaded &= each.k;
                continue;
            },
            0x15 => loaded == each.k,
            0x25 => loaded > each.k,
            0x35 => loaded >= each.k,
            0x45 => loaded & each.k != 0,
            else => return error.UnknownInstruction,
        };
        at += if (holds) each.jt else each.jf;
    }
    return error.NoAnswer;
}

test "without namespaces a call newer than the filter is one the system has not" {
    const newer = [_]u32{ filter.last_known + 1, filter.last_known + 2, 0x3fffffff };
    inline for (comptime std.enums.values(filter.Stands)) |stands| inline for (.{ false, true }) |alone| {
        const instructions = &filter.Filter(alone, stands).instructions;
        for (newer) |number| {
            const wanted = if (stands == .namespaces) verdict.allow else verdict.refuse(.NOSYS);
            try expectEqual(wanted, try answer(instructions, ask(number, filter.architecture)));
        }
        // One that every program makes, and the same by another architecture's numbers.
        const read: u32 = @intCast(@backingInt(system.Call.read));
        try expectEqual(verdict.allow, try answer(instructions, ask(read, filter.architecture)));
        try expectEqual(verdict.kill, try answer(instructions, ask(read, filter.architecture ^ 1)));
    };
}
