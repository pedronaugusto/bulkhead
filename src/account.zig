//! What all inside have taken of the processors, the ended among them. The system says it of each
//! process that runs, and adds what one took to its parent's children once that has waited for it.
//! So each process has an entry here, and what was counted of it while it ran is taken off what its
//! parent's children are said to have taken later: nothing is counted twice.
//!
//! What a process let go of by its parent took after the last look at it is told to nobody, and is
//! not counted. And where its parent ended in the same look, nothing shows whether that had waited
//! for it: it is taken to have, as a program's helpers do that start one more and wait. Where it had
//! not, as much of what others take that no look sees is not counted either, once.
const std = @import("std");
const units = @import("aegis").units;
const Allocator = std.mem.Allocator;
const Process = std.posix.pid_t;
/// What was had of the processors.
pub const Work = units.Duration(.nanosecond, u64);

/// What the system says of a process at one look.
pub const Reading = struct {
    process: Process,
    /// Null where the system does not say, as of one that has ended.
    parent: ?Process,
    /// When it began, by which it is told from another that had its number before.
    began: u64,
    /// What it took itself, and what the children it has waited for did, with theirs.
    own: Work,
    children: Work,
};

pub const Account = struct {
    memory: Allocator,
    /// Those found inside that had not ended by the last look.
    entries: std.array_hash_map.Auto(Process, Entry) = .empty,
    /// The look that is under way.
    readings: std.ArrayList(Reading) = .empty,
    spent: Work = nothing,
    /// As `Entry.ended`, where it is not known whose children it will be told of with.
    ended: Work = nothing,

    const nothing: Work = .fromRaw(0);

    const Entry = struct {
        parent: Process,
        began: u64,
        /// What was counted of its own, and of its children's.
        own: Work,
        children: Work = nothing,
        /// What the last look said of its children. It counts from the next on, when the entry of
        /// each of them that had ended by then is closed.
        said: Work,
        /// What was counted of those below it that have ended, and is still to be told of with its
        /// children's.
        ended: Work = nothing,
        /// Whether the look under way found it still there.
        here: bool = true,

        fn all(entry: Entry) Work {
            return entry.own.saturatingAdd(entry.children).saturatingAdd(entry.ended);
        }
    };

    /// Whether `process` was found inside before.
    pub fn has(account: *const Account, process: Process) bool {
        return account.entries.contains(process);
    }

    /// Whether it is that one still, and not another that began at `began`.
    pub fn isSame(account: *const Account, process: Process, began: u64) bool {
        const entry = account.entries.getPtr(process) orelse return false;
        return entry.began == began;
    }

    /// Begins a look. Each process inside is then told of once, by `add`, or by `keep` where the
    /// system does not say what it took, and `close` ends the look.
    pub fn open(account: *Account) void {
        for (account.entries.values()) |*entry| entry.here = false;
        account.readings.clearRetainingCapacity();
    }

    pub fn keep(account: *Account, process: Process) void {
        if (account.entries.getPtr(process)) |entry| entry.here = true;
    }

    pub fn add(account: *Account, reading: Reading) Allocator.Error!void {
        try account.readings.append(account.memory, reading);
        if (account.isSame(reading.process, reading.began)) account.keep(reading.process);
    }

    /// What all have taken since the first look. Where there is no memory, this look counts for
    /// nothing, and the next finds all it would have.
    pub fn close(account: *Account) Allocator.Error!Work {
        try account.entries.ensureUnusedCapacity(account.memory, account.readings.items.len);
        // All entries of the look before are there until each has found who is above it.
        for (account.entries.values()) |entry| if (!entry.here) account.handUp(entry);
        var left = account.entries.count();
        while (left != 0) {
            left -= 1;
            if (!account.entries.values()[left].here) account.entries.swapRemoveAt(left);
        }

        for (account.readings.items) |reading| {
            const entry = account.entries.getPtr(reading.process) orelse {
                account.entries.putAssumeCapacityNoClobber(reading.process, .{ .parent = reading.parent orelse unknown, .began = reading.began, .own = reading.own, .said = reading.children });
                account.count(reading.own);
                continue;
            };
            account.count(reading.own.saturatingSub(entry.own));
            entry.own = larger(entry.own, reading.own);
            entry.parent = reading.parent orelse entry.parent;
            const more = entry.said.saturatingSub(entry.children);
            account.count(takeOff(&account.ended, takeOff(&entry.ended, more)));
            entry.children = larger(entry.children, entry.said);
            entry.said = reading.children;
        }
        return account.spent;
    }

    /// No process's number.
    const unknown: Process = 0;
    /// The system's first, whose children are those that were let go of. Where it is inside itself,
    /// it waits for them, and is told of theirs as any other.
    const first: Process = 1;

    /// Leaves what was counted of one that has ended with the nearest above it that has not: there
    /// it is told of once more, if it was waited for.
    fn handUp(account: *Account, entry: Entry) void {
        var above = entry.parent;
        // Numbers are used again, so those of old entries may lead round.
        for (0..account.entries.count()) |_| {
            const next = account.entries.getPtr(above) orelse break;
            if (next.here) {
                next.ended = next.ended.saturatingAdd(entry.all());
                return;
            }
            above = next.parent;
        }
        if (above != first) account.ended = account.ended.saturatingAdd(entry.all());
    }

    fn count(account: *Account, work: Work) void {
        account.spent = account.spent.saturatingAdd(work);
    }

    /// What is left of `work` without what `counted` has of it, which has that no more.
    fn takeOff(counted: *Work, work: Work) Work {
        const left = work.saturatingSub(counted.*);
        counted.* = counted.saturatingSub(work);
        return left;
    }

    fn larger(a: Work, b: Work) Work {
        return if (a.compare(b) == .lt) b else a;
    }
};
