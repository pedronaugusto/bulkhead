//! seccomp: refuses the calls that neither the namespaces nor Landlock cover.
const builtin = @import("builtin");
const system = @import("system.zig");
const Steps = @import("steps.zig").Steps;
const Instruction = system.Instruction;
const verdict = system.verdict;

const refused = [_]system.Call{
    .io_uring_setup,    .io_uring_enter, .io_uring_register, .ptrace,      .process_vm_readv,
    .process_vm_writev, .keyctl,         .add_key,           .request_key, .bpf,
    .perf_event_open,   .userfaultfd,    .mount,             .umount2,     .pivot_root,
    .move_mount,        .open_tree,      .fsopen,            .fsconfig,    .fsmount,
    .fspick,            .mount_setattr,  .setns,             .unshare,     .chroot,
};

/// Every kind of namespace, in the flags of `clone`.
const namespaces = 0x00020000 | 0x02000000 | 0x04000000 | 0x08000000 | 0x10000000 | 0x20000000 | 0x40000000;
/// Requests of `ioctl` that type into a terminal, or paste into a console.
const types_into_terminal = [_]u32{ 0x5412, 0x541c };

/// Closes this process, and all it starts, to those calls. `NO_NEW_PRIVS` has to be set.
pub fn close(steps: Steps) void {
    steps.pass("seccomp", system.filterCalls(&program));
}

/// The filter, put together once, by the compiler.
const program = made: {
    @setEvalBranchQuota(10_000);
    var list: []const Instruction = &.{
        load(architecture_at),
        unless(architecture, 1, 0),
        give(verdict.kill),
        load(number_at),
    };
    // x32's calls have this bit, and the same architecture.
    if (builtin.target.cpu.arch == .x86_64) list = list ++ [_]Instruction{
        .{ .code = 0x35, .jt = 0, .jf = 1, .k = 0x40000000 },
        give(verdict.kill),
    };
    for (refused) |call| list = list ++ [_]Instruction{ unless(numberOf(call), 0, 1), give(not_permitted) };
    list = list ++ [_]Instruction{
        // Its flags lie in memory, where no filter reads: libc then asks `clone`, whose do not.
        unless(numberOf(.clone3), 0, 1),
        give(verdict.refuse(.NOSYS)),
        unless(numberOf(.clone), 0, 4),
        load(first_argument_at),
        .{ .code = 0x45, .jt = 0, .jf = 1, .k = namespaces },
        give(not_permitted),
        give(verdict.allow),
        // The internet's two families alone. A local socket is a file, and one in a folder that was
        // given may be a program's outside; pairs of them are made by another call.
        unless(numberOf(.socket), 0, 5),
        load(first_argument_at),
        unless(system.family.internet, 2, 0),
        unless(system.family.internet6, 1, 0),
        give(not_permitted),
        give(verdict.allow),
        unless(numberOf(.ioctl), 0, 5),
        load(second_argument_at),
        unless(types_into_terminal[0], 1, 0),
        unless(types_into_terminal[1], 0, 1),
        give(not_permitted),
        give(verdict.allow),
        give(verdict.allow),
    };
    break :made list[0..list.len].*;
};

const not_permitted = verdict.refuse(.PERM);

/// Where the data of a call has its number, its architecture and the low half of its arguments.
const number_at = 0;
const architecture_at = 4;
const first_argument_at = 16;
const second_argument_at = 24;

/// The architecture a call names itself by, of `linux/audit.h`.
const architecture: u32 = switch (builtin.target.cpu.arch) {
    .x86_64 => 0xc000003e,
    .aarch64 => 0xc00000b7,
    else => @compileError("no filter is written for this processor"),
};

fn numberOf(call: system.Call) u32 {
    return @intCast(@backingInt(call));
}

/// Loads the 32 bits at `offset` of the call's data.
fn load(offset: u32) Instruction {
    return .{ .code = 0x20, .jt = 0, .jf = 0, .k = offset };
}

/// Skips `same` instructions where the loaded value is `value`, `other` where it is not.
fn unless(value: u32, same: u8, other: u8) Instruction {
    return .{ .code = 0x15, .jt = same, .jf = other, .k = value };
}

fn give(answer: u32) Instruction {
    return .{ .code = 0x06, .jt = 0, .jf = 0, .k = answer };
}
