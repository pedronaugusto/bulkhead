//! seccomp: refuses the calls that neither the namespaces nor Landlock cover. Without namespaces
//! those are more: what goes by another process's number, by a name of the whole machine's, or by the
//! path of a file that is not opened.
const builtin = @import("builtin");
const std = @import("std");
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
    .open_tree_attr,
};

/// Without namespaces: memory, semaphores and messages by a name of the whole machine's, and watching,
/// which tells of what is done in a folder that was not given. As on a system that has them not.
const not_had = [_]system.Call{
    .shmget,     .shmat,     .shmdt,         .shmctl,        .semget,       .semop,
    .semtimedop, .semctl,    .msgget,        .msgsnd,        .msgrcv,       .msgctl,
    .mq_open,    .mq_unlink, .inotify_init1, .fanotify_init, .file_setattr,
};
/// Without namespaces: a mark on a file, by its path. As on a folder that keeps none.
const marking = [_]system.Call{ .setxattr, .lsetxattr, .removexattr, .lremovexattr, .setxattrat, .removexattrat };
/// Without namespaces: what of a process may be changed by its number, the first argument. By 0 it is
/// the one that asks.
const changing = [_]system.Call{ .prlimit64, .sched_setaffinity, .sched_setscheduler, .sched_setparam, .sched_setattr };
/// The same, where the first argument says what the second is the number of: this, for a process.
const changing_second = [_]struct { system.Call, u32 }{ .{ .setpriority, 0 }, .{ .ioprio_set, 1 } };

/// Where a call that gives a file its rights has them, and the flags without which it makes none.
const Giving = struct { call: system.Call, rights_at: u32, flags_at: ?u32 = null };

const giving = [_]Giving{
    .{ .call = .fchmod, .rights_at = second_argument_at },
    .{ .call = .fchmodat, .rights_at = third_argument_at },
    .{ .call = .fchmodat2, .rights_at = third_argument_at },
    .{ .call = .mknodat, .rights_at = third_argument_at },
    .{ .call = .openat, .rights_at = fourth_argument_at, .flags_at = third_argument_at },
};
/// The older calls of x86-64, which Arm64 has none of.
fn olderGiving() []const Giving {
    return if (builtin.target.cpu.arch == .x86_64) &.{
        .{ .call = .chmod, .rights_at = second_argument_at },
        .{ .call = .mknod, .rights_at = second_argument_at },
        .{ .call = .creat, .rights_at = second_argument_at },
        .{ .call = .open, .rights_at = third_argument_at, .flags_at = second_argument_at },
    } else &.{};
}
/// The older call of x86-64 to watch by, which Arm64 has not.
fn olderWatching() []const system.Call {
    return if (builtin.target.cpu.arch == .x86_64) &.{.inotify_init} else &.{};
}
/// The rights that have a program run as its file's user or group, whoever starts it.
const as_its_owner = 0o6000;
/// Of the flags of `open`: a file is made, with a name or without.
const makes_a_file = 0o100 | 0o20000000;

/// Every kind of namespace, in the flags of `clone`.
const namespaces = 0x00020000 | 0x02000000 | 0x04000000 | 0x08000000 | 0x10000000 | 0x20000000 | 0x40000000;
/// Requests of `ioctl` that type into a terminal, or paste into a console.
const types_into_terminal = [_]u32{ 0x5412, 0x541c };

/// Closes this process, and all it starts, to those calls. `NO_NEW_PRIVS` has to be set. One that is
/// to stay `alone` starts no other, and no thread.
pub fn close(steps: Steps, alone: bool, stands: Stands) void {
    steps.pass("seccomp", system.filterCalls(switch (stands) {
        inline else => |by| if (alone) &Filter(true, by).instructions else &Filter(false, by).instructions,
    }));
}

/// What the filter stands beside.
pub const Stands = enum {
    namespaces,
    /// Landlock alone, and the network is open.
    alone_open,
    /// Landlock alone, and the network is closed: by this filter.
    alone_closed,
};

/// The calls of x86-64 that start a process and have no flags. Arm64 has none of them.
const starting: []const system.Call = if (builtin.target.cpu.arch == .x86_64) &.{ .fork, .vfork } else &.{};

/// A filter, put together once, by the compiler.
pub fn Filter(comptime alone: bool, comptime stands: Stands) type {
    return struct {
        pub const instructions = made(alone, stands)[0..made(alone, stands).len].*;
    };
}

/// The highest number of a call this was written for.
pub const last_known = last: {
    @setEvalBranchQuota(10_000);
    var last: u32 = 0;
    for (std.enums.values(system.Call)) |call| last = @max(last, numberOf(call));
    break :last last;
};

fn made(comptime alone: bool, comptime stands: Stands) []const Instruction {
    @setEvalBranchQuota(20_000);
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
    if (stands != .namespaces) list = list ++ withoutNamespaces();
    if (stands == .alone_closed) list = list ++ [_]Instruction{ unless(numberOf(.socket), 0, 1), give(not_permitted) };
    // As a control group refuses one more.
    if (alone) for (starting ++ &[_]system.Call{.clone}) |call| {
        list = list ++ [_]Instruction{ unless(numberOf(call), 0, 1), give(verdict.refuse(.AGAIN)) };
    };
    list = list ++ [_]Instruction{
        // What these two are asked lies in memory, where no filter reads: libc then asks `clone`
        // and `openat`, whose does not.
        unless(numberOf(.clone3), 1, 0),
        unless(numberOf(.openat2), 0, 1),
        give(verdict.refuse(.NOSYS)),
        unless(numberOf(.clone), 0, 4),
        load(first_argument_at),
        whereAny(namespaces, 0, 1),
        give(not_permitted),
        give(verdict.allow),
        // The internet's two families alone. A local socket is a file, and one in a folder that was
        // given may be a program's outside.
        unless(numberOf(.socket), 0, 5),
        load(first_argument_at),
        unless(system.family.internet, 2, 0),
        unless(system.family.internet6, 1, 0),
        give(not_permitted),
        give(verdict.allow),
        // Of pairs, the local ones alone, as another family makes them too, and of those the two kinds
        // that stay joined: a datagram's takes the address of any other.
        unless(numberOf(.socketpair), 0, 8),
        load(first_argument_at),
        unless(system.family.local, 0, 4),
        load(second_argument_at),
        .{ .code = 0x54, .jt = 0, .jf = 0, .k = kind_of_socket },
        unless(system.joined.stream, 2, 0),
        unless(system.joined.sequenced, 1, 0),
        give(not_permitted),
        give(verdict.allow),
        unless(numberOf(.ioctl), 0, 5),
        load(second_argument_at),
        unless(types_into_terminal[0], 1, 0),
        unless(types_into_terminal[1], 0, 1),
        give(not_permitted),
        give(verdict.allow),
    };
    for (giving ++ olderGiving()) |each| list = list ++ refuseOwnersRights(each);
    list = list ++ [_]Instruction{give(verdict.allow)};
    return list;
}

/// What a namespace would have kept to the program's own.
fn withoutNamespaces() []const Instruction {
    var list: []const Instruction = &.{
        // A newer one may be another way to a file or a process: which, nobody knows yet.
        .{ .code = 0x25, .jt = 0, .jf = 1, .k = last_known },
        give(verdict.refuse(.NOSYS)),
    };
    for (not_had ++ olderWatching()) |call| list = list ++ [_]Instruction{ unless(numberOf(call), 0, 1), give(verdict.refuse(.NOSYS)) };
    for (marking) |call| list = list ++ [_]Instruction{ unless(numberOf(call), 0, 1), give(verdict.refuse(.OPNOTSUPP)) };
    for (changing) |call| list = list ++ [_]Instruction{
        unless(numberOf(call), 0, 4),
        load(first_argument_at),
        unless(0, 1, 0),
        give(not_permitted),
        give(verdict.allow),
    };
    for (changing_second) |each| {
        const call, const a_process = each;
        list = list ++ [_]Instruction{
            unless(numberOf(call), 0, 6),
            load(first_argument_at),
            unless(a_process, 0, 2),
            load(second_argument_at),
            unless(0, 1, 0),
            give(not_permitted),
            give(verdict.allow),
        };
    }
    return list;
}

/// A file made or changed by `each` runs as whoever starts it, and as nobody else.
fn refuseOwnersRights(each: Giving) []const Instruction {
    const answer = [_]Instruction{
        load(each.rights_at),
        whereAny(as_its_owner, 0, 1),
        give(not_permitted),
        give(verdict.allow),
    };
    const flags_at = each.flags_at orelse return &[_]Instruction{unless(numberOf(each.call), 0, answer.len)} ++ answer;
    return &[_]Instruction{
        unless(numberOf(each.call), 0, 2 + answer.len),
        load(flags_at),
        whereAny(makes_a_file, 0, answer.len - 1),
    } ++ answer;
}

const not_permitted = verdict.refuse(.PERM);

/// Where the data of a call has its number, its architecture and the low half of its arguments.
const number_at = 0;
const architecture_at = 4;
const first_argument_at = 16;
const second_argument_at = 24;
const third_argument_at = 32;
const fourth_argument_at = 40;
/// The part of a socket's kind that is not its flags.
const kind_of_socket = 0xf;

/// The architecture a call names itself by, of `linux/audit.h`.
pub const architecture: u32 = switch (builtin.target.cpu.arch) {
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

/// Skips `some` instructions where the loaded value has any bit of `bits`, `none` where it has none.
fn whereAny(bits: u32, some: u8, none: u8) Instruction {
    return .{ .code = 0x45, .jt = some, .jf = none, .k = bits };
}

fn give(answer: u32) Instruction {
    return .{ .code = 0x06, .jt = 0, .jf = 0, .k = answer };
}
