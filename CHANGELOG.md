# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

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
