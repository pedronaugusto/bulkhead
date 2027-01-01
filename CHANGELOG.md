# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `Gap.let_go`, on macOS: what a process took of the processors after the last look at it is not counted where its parent let go of it.

### Changed

- On macOS `processor_time` is held in part, `.{ .partial = .let_go }`. A plan that accepted `.{ .sampled = .processor_time }` names the gap there instead.
- On macOS the processor time of a child counts once, before its parent has waited for it and after, and what one process took stays counted when another ends.
- On Linux a program makes no pair of datagram sockets, and gives no file or folder a set-user-ID or set-group-ID bit: both are `EPERM`. `openat2` is `ENOSYS`, for which programs ask `openat`.
- On Linux the machine's certificates are given by name, and no folder that may hold its private keys.
- On Linux the rights and times of `/dev/null` and the other devices given cannot be changed, also where the caller is root.
- On Linux the program can read the `/etc/passwd`, `/etc/group` and the like that are written for it.
- `Limits.processes` says that each thread counts as one on Linux.
- `Started.over` names the limit a program was ended for after `finish` too, on every system.
- What the program stopped by itself stays so after `unpause` on Linux and macOS too.
- A file named as a folder is `error.FolderNotFound`, to give and to start in.
- On Linux a kernel without Landlock is `landlock_missing`, and a limit on memory is not answered as held where what goes to disk is not counted.
- On Windows the folder of a start is this user's alone, whoever may write in `Options.temporary`; a time too long to count is no end; and `windows_too_old` is said only of a Windows without these walls.
- On Windows a plan whose program is a `.bat` or `.cmd` is refused by name, `error.BatchFile`, by `Plan.check` already. The start went by the file's first two bytes alone, so an ordinary one was `error.ProgramNotFound`, and one that begins as a program does was handed to the system.

## [0.1.0] - 2026-12-31

### Added

- `start`, with `Plan`, `Options` and `Started`: a program behind the system's own walls on Linux, macOS and Windows, with the folders it was given to read or to write, the network closed or open, and limits on its memory, its processors, its processes and its time. Where a promise the plan asks for is not held, nothing is started: `error.NotHeld`.
- `check` and `Report`: what a machine holds of a plan, promise by promise, from a trial that starts nothing of the caller's. An answer is `enforced`, `partial` with its `Gap`, or `unavailable` with its `Cause`, and a plan names in `accept` each lesser answer that will do.
- `Started.pause` and `Started.unpause`: the program and all it started stopped, and let go on.
- `Started.over`: the `Limit` the program was ended for, or null where it ended by itself.
- `Started.finish` and `Started.deinit`: all that is left of the program ended, whatever it did with its parents, groups and sessions. The same happens where the caller itself ends, by a crash too.
- `bulkhead-helper`, the program that makes the walls. The module carries it, and `Options.helper` names another copy, for a system that gives the right to make walls to a path.

This version refuses by name, before anything is started: a terminal inside (`error.NoTerminal`), a list of hosts (`unwritten`), Linux without user namespaces (`namespaces_refused`), and on Linux without a control group the limits that need one (`group_refused`). On Windows the network is closed alone.
