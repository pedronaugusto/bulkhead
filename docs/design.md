# bulkhead's design

The design as built: how the walls are made on each system, how they are proven, and why where the
system leaves a choice. What a caller writes is in the README.

The program runs on the machine's own kernel. A fault in the kernel is a way out, and no wall here
changes that.

## What every system has in common

    caller ── conduit ──> helper ──> program

**A helper starts first.** It closes itself in, proves the walls, becomes or starts the program, and
stays to end what is left. The caller does nothing between a fork and an exec, so one with many
threads is safe, and no copy of its memory is inside.

**The module carries the helper**, compiled for the target. Linux runs it from memory, so no folder
has to let programs be run from it. macOS and Windows run nothing from memory: there it is written
to a folder of this start's own. `Options.helper` names an installed one instead, as a
system may give the right to make walls to a path.

**conduit starts the helper**, and the helper ends as the program ended, by the same status or
signal. So what conduit says of `Started.child` is true of the program: its streams, its output and
its end.

**One channel joins caller and helper.** The order goes in whole, its length first. Back come the
step the system refused and its number, or the word that the walls stand. A helper that says nothing
is an error, never a start. The channel's end is a word too: when the caller closes it, or crashes,
the helper ends all inside.

**A plan is held against itself before the system is asked.** Paths are absolute and without `..`.
A folder to read inside one to write is refused, since what is above it can be renamed and then it
is somewhere else. Links are followed first and the plan is checked again, because two names may
lead to one folder. A folder that holds the place where starts keep their own folders is refused.

**Empty means closed.** No list left empty and no field left out opens anything. An open network is
a word in the plan. The program's environment is a small one made here: the caller's is where keys
are kept.

**Each start has a folder of its own**, for the program's home and temporary files, and removes it
at the end. Compilers, git and Python stop at their first cache without one.

## The answer comes from a trial

A version number says little about what a machine allows. Ubuntu lets a program make a user
namespace and refuses the next step; a Windows with the call for walls may have no room for more of
them. So `check` and `start` first run the whole set-up, limits included, with nothing of the
caller's in it. `start` then runs it again with the program.

Each promise the plan asks for gets one answer:

| answer | what it says |
|---|---|
| `enforced` | the system refuses what goes past it |
| `sampled` | looked at in steps, and all is ended once it is over |
| `partial` | held but for a gap, or two, each with a name |
| `unavailable` | not to be had here, with the cause and what would change it |

Nothing is started unless each is `enforced`, or the plan accepts the lesser answer for that promise
by name. There is no switch for "as good as possible": with one, a rule can be lost without a word.

**The walls are proven from inside, at every start.** From where the program will stand the helper
tries what each wall has to refuse: a file outside to read, a file to make in no folder given, and
the machine's network where it is closed. On Linux it also tries a namespace, a local socket and the
machine's settings, or without namespaces a signal to the first process inside and a change of its turn. The file outside is read from outside first, or being refused it would show
nothing. One try that gets through is a start refused.

## Linux

The helper is four processes. The outer one stays with the caller, passes signals on and holds the
time. The middle one makes the namespaces and waits until they are empty. The first inside is the
process namespace's own first, so its end ends all that is left there. The last becomes the program.
What the caller asks reaches the first inside by a pipe that the program cannot open. The signal
beside it says only that there may be something to read, as the program can send that one too.

- **Namespaces** for users, mounts, processes, IPC, host names and control groups, and for the
  network where it is closed. The root is an empty one in memory. The folders given are mounted in
  it, and the system's own to read: `/usr` and its links, the loader's files, the certificates and
  the time zone. The certificates are named one by one, as the machine's private keys lie beside
  them. `/etc/passwd`, `/etc/group` and the like are written new, as the machine's would
  tell of its users. What is not mounted is not there. In `/proc` a process's own files can be
  written and all beside them only read: who may write the machine's settings there is asked by the
  user's number alone, so the machine's root could, with every right dropped.
- **Landlock** holds the same folders a second time, for each file opened, whatever the mounts say.
  Below `/tmp`, which is the program's own inside, a folder given to read is held by the mount alone.
  Landlock's rule for a folder holds for all below it, and no rule takes away what one above gives.
  From its sixth version on it also stops signals and abstract sockets at the walls.
- **seccomp** refuses what neither covers: io_uring, ptrace and the reading of another process's
  memory, keyrings, BPF, performance counters, userfaultfd, every call that mounts, new namespaces,
  and typing into a terminal. Sockets are of the internet's two families alone, as a local socket in
  a folder given may be a program's outside. A pair of local ones is let through as a stream or a
  sequence of packets, which stays with its pair. One of datagrams can be sent from to any name, and
  one of another family is a way to that family, so both are refused. No file is given the bits by
  which it runs with its owner's rights. `clone3` and `openat2` are answered as if they were not
  there: what they ask lies in memory, where no filter reads, and libc then asks `clone` and
  `openat`, whose flags it does.
- **The devices** `/dev/null` and its like are the machine's own. The mount of each is read alone,
  so a caller who is root changes neither their rights nor their times. Writing to one goes on.
- **A control group** holds memory, processes and the share of the processors. A login's or a
  service's own group cannot be divided, so `systemd-run --user --scope` makes one with
  `Delegate=yes`. Memory that runs out ends the whole group: a program with one of its processes
  gone is in no state it knows. No controller refuses processor time in all, so the group's account
  is read every 50 ms.
- **Without a control group** the first process inside looks at all others every 25 ms, in the `/proc`
  of their namespace, by the clock and whatever signals it is sent. What was let go of by its parent
  comes to it to be waited for, so that is counted too; what ends with a parent that takes no word of
  its children is not. Memory is what the processes hold themselves, and where that is over the
  limit it is asked again with what they share counted once. Files kept in memory belong to no
  process, so that answer is partial. Without namespaces that `/proc` is the machine's, and the program's
  processes are those this one may send a signal to. To start no other process at all is refused by seccomp, which
  is a wall. Nothing but a group holds a share of the processors.

All rights in the namespace are dropped, and none can be gained, before the program begins.

### Without namespaces

Where the system refuses a step of this, the trial goes on without namespaces, from Landlock's sixth
version on. If those walls stand, `files` is answered `partial`, as they hold less, and the plan
decides. If they do not, the report says what was refused first.

The helper is the same four processes. The middle one and the first inside each close themselves
into a Landlock ruleset that holds one thing: a signal goes no further than what was started from
there. So a signal to all reaches the program and all it started, in one step of the system's, and
nothing else. That is how all is ended, and paused. Each first tries a signal to its own parent, and
goes on only where that is refused. What is let go of comes to the first inside, as in a namespace.
The program is in a ruleset of its own within those, so it reaches neither by a signal, by ptrace, nor
by their memory. Were the first inside killed from outside, the middle one ends the rest in its
place, and the other way round.

- **Landlock** holds the folders where they are. The machine's own `/etc/passwd` and the like are not
  given. `/proc` is read and not written, as it is the machine's.
- **seccomp** refuses more than it does with namespaces. A closed network is no socket at all.
  What changes another process by its number, its limits, priority, processors and turn at the disk, is
  let through for the caller's own 0 alone, so a program that pins its threads by their number is
  refused too. System V's memory, semaphores and messages, and message queues, go by names of the whole
  machine's. A mark is set on a file by its path, which Landlock does not look at. To watch a folder
  tells what is made in it, given or not. All of these are answered as a system without them would:
  of the tools that can also look by themselves, some go over to it at any error, some at that
  one alone, and some at a limit's alone, which would tell the user of a limit that is not the cause.
  So is a call newer than this package knows, as it may be another way to a file.

Two things stay open, each a gap with a name. A file's mode, times and group are changed by its path: the
path lies in memory, where no filter reads, and Git, tar and compilers need the call. And `/proc` shows
all processes, which programs need to see for themselves: a rule for their own alone cannot be
written, as it would have to name folders that are made later.

The caller is not left to guess which walls it has. `files` is `enforced` with namespaces and `partial`
without, `Report.namespaces` is the step that was refused, and a plan that does not name both gaps is
not started. The stronger walls are always tried first, and no word in a plan asks for the lesser.

In a namespace the system itself ends what is left. Here the helper's processes do, each for the other:
all of them killed from outside in the same moment leave the program running, still behind its walls.

## macOS

`/usr/bin/sandbox-exec` starts the helper inside, with a profile that refuses everything and then
names what is let through. Apple marks the tool as deprecated and calls the language of its profiles
no interface. It is what the system has that needs no right from Apple. The rules are held against
where a file is and not what it is called, so each path is written with its links followed, and as a
parameter, so none can be read as a rule.

- The program sees that the folders above a given one are there, and nothing else of them: to find a
  file, a program asks what each of them is.
- It cannot read the arguments or the environment of processes outside, nor signal them.
- One process and no more is a wall: the profile lets none be started. Memory, processor time and a
  higher number of processes have no wall here. They are looked at every 25 ms.
- The system says of each process what it took of the processors, and of its children once it has
  waited for them. So each one's own is kept and added up, by its number and when it began, and of
  what is told of the children only what was not counted while they ran. What a process let go of by
  its parent took after the last look at it is in nobody's account that can be read. And where the
  parent ended between the same two looks, nothing shows whether it had waited: it is taken to have,
  or whatever a shell starts for a build would count twice. Where it had not, as much of what others
  took unseen is left out, once. The gap has a name, `let_go`.

**No wall of macOS ends what is inside.** A process that leaves its parent, group and session cannot
be found by any of them. So the profile lets one name of a system service through that is made for
this start, and the system says of any process whether its sandbox would let that name pass
(`sandbox_check`, exported and undocumented). The processes that may use this name and are refused
another are this start's, whatever they did. They are ended, and it is looked again, until a look
finds none and lost sight of none.

Each start proves this on the helper's own process inside: it is found, and no other is taken for
it. A process with walls of its own inside these could refuse itself the name, so the trial also
tries to make some, and has to be refused. Where the system does not say of every process of the
user's, nothing is started. If it falls silent on one later, that one is left alone, as it may be
anybody's. After five seconds `finish` says that the end was not shown.

**Two processes outside watch each other**, the one with the caller and the one that holds the
limits. Whichever is ended, the other ends all. Both ended in the same moment leave the program
running, still behind its walls.

## Windows

The walls are Windows 11 24H2's process security environment: an app container that is told which
folders it reaches, with no change to any folder's own permissions and no administrator. The older
kind needs changed permissions, which a crash would leave behind, and is not used. Nothing is
started where the newer kind is missing.

- **Files are held in part.** What the machine lets every app package read or write can be read or
  written without being given: to read, the system's folders and most installed programs. The gap
  has a name, `given_to_every_package`, and a plan accepts it by that.
- **Each start's own folder** is made for this user alone, as the helper is started from it, so
  nobody puts another program there, whoever may write in the folder above.
- **The network is closed whole.** With the system's own list of hosts, a program can have any name
  looked up, and so tell something out by the names it asks for.
- **A path of more than 260 characters** is passed over without a word unless it is written as a
  long one, so it always is.
- **Between the start and the job** the program is suspended. A helper killed just there leaves it so:
  a process that has run nothing and never will.
- **A job** holds memory, processes and the share of the processors, and ends all inside when its
  last handle is closed. The helper has the only one. The program starts suspended, is put into the
  job and then runs: a job named in the call that starts it is passed over behind these walls.
- At each start the helper first starts itself inside, to prove the walls.

- **A `.bat` or `.cmd`** is refused by its name. The system hands its line to `cmd.exe`, and what
  quotes an argument for a program does not for that shell. To quote for it takes knowing how the
  file itself uses what it is given. So whoever wants the shell names it, and writes its line.

A program that renames a file by a handle to its folder is refused, as Zig 0.17's standard library
does. By path it works.

## A terminal

On `Options.stdio = .pty` the program has a terminal as it would without walls. On Linux and macOS the
helper is given it as plain streams and never as its own, so no session has it until the program makes
one and takes it. What is typed then reaches the program and its jobs by the system's own rules, with no word of
the helper's in between, and the terminal's end is told to the program itself.

- **Linux**: of the machine's terminals none is there. The program's own stands at `/dev/console`, so
  that one who asks what it is called finds it, and `/dev/tty` is there too. Typing into it from
  inside is refused.
- **macOS**: the profile names the one terminal and `/dev/tty`, and lets the names in `/dev` be
  read, among which the system looks for what a terminal is called. The system holds a process that
  leads a terminal's session in its end until all that was written there is read. For one that is
  ended, by a limit or by the caller, that is a second at most: then the rest is thrown away.
- **Windows**: a console belongs to the processes on it, and the program can only be put on one by being
  started from it. So the helper is on it too, and nobody else: conduit makes a console for each start.
  The program can read what is typed there, write, rename and resize it, and send its two events to
  all on it. The helper reads and writes nothing there, as its words go by the channel, and passes
  over both events. Ctrl-C is turned on for the program whether or not the caller passes it over, as
  the system hands that on to every process that is started.
- No program inside makes another terminal. On macOS that would be to reach the user's others.
- A trial runs on a terminal made for it. The caller's would end with it on macOS, where a
  session's end takes its terminal from everyone.

## Limits

The time is held from outside on every system, and a pause does not count.

A limit that is looked at in steps can be passed for as long as a step. If the system does not
say for five seconds what is taken, such a limit cannot be kept, and all is ended.

`Started.over` gives the limit a program was ended for. It is null where the program ended by
itself.

## A pause

To tell a process to stop is not to have stopped it: a thread in the middle of a call goes on with
it. `pause` returns once nothing of the program runs, so what it wrote stays as it is.

- A call that is still at work, such as a long write to a disk, is waited for. One that waits for
  something, such as the read of an empty pipe, may never end, and counts as stopped. When it does
  end, it does what it was asked to, and nothing of the program runs after it.
- **Linux**: all are stopped by one signal, and each thread is then asked how it is. One held in the
  system is waited for, unless it is starting another: it may wait there until that one, which is
  stopped too, is a program.
- **macOS**: the same by the mark, and done once two looks in a row found all at rest.
- **Windows**: each thread is suspended, as one can be put into a process whose others are stopped
  already. It is done once two looks in a row found nothing new and all at rest.
- What cannot be shown within five seconds is said to be so, `NotShownToPause`. What is stopped
  stays stopped.

What the program had stopped by itself stays so after `unpause`. On Linux and macOS the first look
of a pause keeps which processes those are. Windows counts for each thread how often it was
suspended, and lets it go on once it was told to as often.

## The end

`finish` ends all inside and returns once none of it is left. A process held in a call to the
system, such as one to a disk of a network that is gone, takes no signal and ends when the call
does. No time is set for that: to return before would be to say that something has ended which runs.
Who will not wait cancels `finish`. All has been told to end by then.

## What is left out

- **On Linux without a control group a share of the processors**, and **Linux without namespaces before
  6.12**, whose Landlock stops no signal. Each is refused by name.
- **A list of hosts.** It takes a door in the network's wall, and a gate outside that looks names up
  itself. It is refused as `unwritten`.
- **A folder to deny inside one to write.** Renames and links get round it. Name the folders one by
  one.
- **Undo and copies of folders.** They are wanted without walls too, and belong to other packages.

## How it is tested

A small program tries one way past the walls and ends with the system's own number. Each try runs
twice: outside, where it has to get through, and inside, where it has to be refused. Without the
first, a broken test looks like a strong wall.

The tries that send a signal to every process, or reach the network, run only with `-Dwalls=made` or
`-Dwalls=lesser`, on a machine that is nobody's. A machine that makes no walls skips the tests that need them, by
name.
