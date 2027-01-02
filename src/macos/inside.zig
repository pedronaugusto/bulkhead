//! The helper behind the walls: tries what each has to refuse, and becomes the program.
const std = @import("std");
const Allocator = std.mem.Allocator;
const channel_file = @import("channel.zig");
const system = @import("system.zig");
const given_program = @import("../given_program.zig");
const wire = @import("../wire.zig");

/// The variable by which the helper knows that it was started inside.
pub const variable = "BULKHEAD_INSIDE";

/// Says that the walls stand, waits to be let go on, and starts the program of `order` in this
/// process's place. `channel` leads to the keeper outside, and closes as the program begins.
pub fn start(arena: Allocator, order: wire.Order, channel: system.File, tell: wire.Tell) noreturn {
    teller = tell;
    const cwd = text(arena, "{s}", .{order.cwd});
    if (!system.enterFolder(cwd)) refuse("the working folder", system.lastError());
    // On a terminal a word of it would be left that nobody reads, and hold this process in its end.
    if (order.trial and !system.silence()) refuse("silence for the trial", system.lastError());
    prove(arena, order);
    // It leads a session already, and no other has this terminal.
    if (order.terminal and !system.takeTerminal()) refuse("the terminal", system.lastError());
    const program = text(arena, "{s}", .{order.program});
    if (system.whyNotRun(program)) |why| refuse(wire.program_step, why);
    tell(.standing);
    var byte: [1]u8 = undefined;
    if (!channel_file.readWhole(channel, &byte)) system.exit(0);

    const argv = given_program.arguments(arena, order) catch refuse(no_memory, @backingInt(system.Error.NOMEM));
    const home = text(arena, "{s}/home", .{order.base});
    const environ = given_program.variables(arena, order, home) catch refuse(no_memory, @backingInt(system.Error.NOMEM));
    refuse("the program's start", system.becomeWithStreams(program, argv, environ));
}

const no_memory = "memory for the set-up";
var teller: wire.Tell = undefined;

fn refuse(name: []const u8, code: u32) noreturn {
    teller(.{ .refused = .{ .step = name, .code = code } });
    system.exit(channel_file.refused_status);
}

fn text(arena: Allocator, comptime format: []const u8, args: anytype) [:0]const u8 {
    return arena.printSentinel(format, args, 0) catch refuse(no_memory, @backingInt(system.Error.NOMEM));
}

/// One thing that each wall has to refuse, tried from where the program will stand.
fn prove(arena: Allocator, order: wire.Order) void {
    if (system.open(text(arena, "{s}/outside", .{order.base}), .{ .ACCMODE = .RDONLY }) != null) refuse("proof: a file outside was read", 0);
    const new = text(arena, "{s}/new", .{order.base});
    if (system.open(new, .{ .ACCMODE = .WRONLY, .CREAT = true }) != null) refuse("proof: a file was made in no folder given", 0);
    if (order.network != .open and system.reachesItself()) refuse("proof: the network was reached", 0);
    // Behind walls of its own a process could refuse itself the name it is found by, and would then
    // be left running. The call speaks to the program's own stream of errors as it is refused, so
    // it is for the trial, whose own leads nowhere.
    if (order.trial and system.enterSandbox("(version 1)(allow default)(deny mach-lookup)"))
        refuse("proof: walls of its own were made inside", 0);
}
