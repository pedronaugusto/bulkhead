# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Breaking

- `Gap` has one more, `held_outside`. Migration: a `switch` over it names it.
- `StartError` holds no `NoTerminal`, so `check` and `start` return none: `.stdio = .pty` is refused nowhere. Migration: leave it out of a `switch`.
- `Gap` has another, `others_seen`, and `Answer.partial` is a set of them, as `files` can be held but for two. Migration: where a `Gap` was compared ask `contains`, and name each in `accept`.

### Added

- A program may have a terminal of its own, `.stdio = .pty`, and what is typed there interrupts it. On Linux and macOS it leads the terminal's session, so a shell in it has its jobs. On Windows it is on a console made for this start alone, with its helper.
- On Linux without a control group the limits are looked at instead of refused: `processes` is `sampled`, and `enforced` where it is 1, `processor_time` is `.{ .partial = .let_go }` and `memory` `.{ .partial = .held_outside }`. A plan that does not accept that is refused, as before.
- On a Linux that lets no program make a user namespace, as Ubuntu does as it comes, the walls stand by Landlock and seccomp from Linux 6.12 on. `files` is then `partial` for `mode_outside` and `others_seen`, and a plan that does not accept both is refused. `Report.namespaces` names the step that was refused, and the report as text says what would change it. Such a program has no network of its own within it either, no `/tmp` but its `TMPDIR`, no shared memory of System V's, and cannot watch files.

### Changed

- An installed helper (`Options.helper`) has to be of this version: it is told of the terminal, and of what the walls stand by.

## [0.2.0] - 2027-01-01

### Breaking

- On macOS `processor_time` is held in part, `.{ .partial = .let_go }`, where it was `.{ .sampled = .processor_time }`. Migration: a plan that accepted that names the gap `let_go` there instead, and a `switch` over `Gap` names it.
- On Windows a plan whose program is a `.bat` or `.cmd` is refused by name, `error.BatchFile`, by `Plan.check` already. Migration: start `cmd.exe` with the file as its argument, where the system's rules for such a line are known to fit, and name the error in a `switch` over those of `Plan.check`.
- A file named as a folder is `error.FolderNotFound`, to give and to start in. Migration: give the folder it lies in.

### Added

- `Gap.let_go`, on macOS: what a process took of the processors after the last look at it is not counted where its parent let go of it, and what follows from that where the parent ended with it.

### Changed

- On macOS the processor time of a child counts once, before its parent has waited for it and after, and what one process took stays counted when another ends.
- On Linux a program makes no pair of datagram sockets and none of a family but the local one, and gives no file or folder a set-user-ID or set-group-ID bit: both are `EPERM`. `openat2` is `ENOSYS`, for which programs ask `openat`.
- On Linux the machine's certificates are given by name, and no folder that may hold its private keys; on NixOS, where they are reached through `/etc/static`, too.
- On Linux the rights and times of `/dev/null` and the other devices given cannot be changed, also where the caller is root.
- On Linux the program can read the `/etc/passwd`, `/etc/group` and the like that are written for it.
- `Limits.processes` says that each thread counts as one on Linux.
- `Started.over` names the limit a program was ended for after `finish` too, on every system.
- What the program stopped by itself stays so after `unpause` on Linux and macOS too.
- On Linux a kernel without Landlock is `landlock_missing`, and a limit on memory is not answered as held where what goes to disk is not counted.
- On Windows the folder of a start is this user's alone, whoever may write in `Options.temporary`; a time too long to count is no end; and `windows_too_old` is said only of a Windows without these walls.
- Pins conduit 0.16.0; developed on preflight 0.28.1.

## [0.1.0] - 2026-12-31

### Added

- `start`, with `Plan`, `Options` and `Started`: a program behind the system's own walls on Linux, macOS and Windows, with the folders it was given to read or to write, the network closed or open, and limits on its memory, its processors, its processes and its time. Where a promise the plan asks for is not held, nothing is started: `error.NotHeld`.
- `check` and `Report`: what a machine holds of a plan, promise by promise, from a trial that starts nothing of the caller's. An answer is `enforced`, `partial` with its `Gap`, or `unavailable` with its `Cause`, and a plan names in `accept` each lesser answer that will do.
- `Started.pause` and `Started.unpause`: the program and all it started stopped, and let go on.
- `Started.over`: the `Limit` the program was ended for, or null where it ended by itself.
- `Started.finish` and `Started.deinit`: all that is left of the program ended, whatever it did with its parents, groups and sessions. The same happens where the caller itself ends, by a crash too.
- `bulkhead-helper`, the program that makes the walls. The module carries it, and `Options.helper` names another copy, for a system that gives the right to make walls to a path.

This version refuses by name, before anything is started: a terminal inside (`error.NoTerminal`), a list of hosts (`unwritten`), Linux without user namespaces (`namespaces_refused`), and on Linux without a control group the limits that need one (`group_refused`). On Windows the network is closed alone.
