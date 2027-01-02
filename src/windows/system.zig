//! The calls of Windows' that the helper and its proof make.
const std = @import("std");
const assert = @import("aegis").assert;
const windows = std.os.windows;

pub const Handle = windows.HANDLE;
pub const invalid: Handle = @ptrFromInt(std.math.maxInt(usize));
/// What `GetCurrentProcess` gives, always.
pub const own_process = invalid;
/// What `SuspendThread` and `ResumeThread` give where the system refused.
pub const no_count = std.math.maxInt(u32);
/// The most a path of the system's own folders takes.
pub const path_most = windows.MAX_PATH;

/// The handle of the number `number`, which its caller was given as one.
pub fn handleOf(number: usize) Handle {
    assert.invariant(number != 0, "no handle has the number 0");
    return @ptrFromInt(number);
}

/// Whether the system reads where `thread` left off, which it can only of one that runs none of its
/// own code.
pub fn isLeftOff(thread: Handle) bool {
    var context: windows.CONTEXT = undefined;
    context.ContextFlags = context_control;
    return GetThreadContext(thread, &context) != 0;
}

/// Has a start take place behind `walls`, which has to be there still as it does.
pub fn giveWalls(list: *anyopaque, walls: *const Handle) bool {
    return UpdateProcThreadAttribute(list, 0, attribute.environment, @ptrCast(walls), @sizeOf(Handle), null, null) != 0;
}

/// CONTEXT_CONTROL: where a thread is, and nothing else of it.
const context_control: u32 = switch (@import("builtin").target.cpu.arch) {
    .aarch64 => 0x0040_0001,
    else => 0x0010_0001,
};

/// The calls of the process security environment, which came with Windows 11 24H2. They are in no
/// import library, so they are asked for by name: without them the helper says so.
pub const Environments = struct {
    create: *const fn (specification: [*]const u8, size: u32, flags: u32, environment: *?Handle) callconv(.winapi) i32,
    close: *const fn (environment: Handle) callconv(.winapi) void,

    pub fn load() ?Environments {
        const from_the_system_alone = 0x800;
        const library = LoadLibraryExW(std.unicode.utf8ToUtf16LeStringLiteral("processmodel.dll"), null, from_the_system_alone) orelse return null;
        return .{
            .create = @ptrCast(@alignCast(GetProcAddress(library, "CreateProcessSecurityEnvironment") orelse return null)),
            .close = @ptrCast(@alignCast(GetProcAddress(library, "CloseProcessSecurityEnvironment") orelse return null)),
        };
    }
};

pub const flags = struct {
    pub const suspended = 0x4;
    pub const unicode_environment = 0x400;
    pub const extended_startup = 0x80000;
    pub const no_window = 0x8000000;
    pub const uses_handles = 0x100;
};

pub const attribute = struct {
    pub const handles = 2 | 0x20000;
    pub const environment = 35 | 0x20000;
};

pub const job = struct {
    pub const processes = 0x8;
    pub const memory = 0x200;
    pub const ends_on_close = 0x2000;

    pub const accounting = 1;
    pub const list = 3;
    pub const port = 7;
    pub const extended = 9;
    pub const share = 15;

    /// Told by the job's port: more memory was asked for than all together may have.
    pub const memory_refused = 10;
};

pub const ProcessInformation = extern struct { process: Handle, thread: Handle, numbers: [2]u32 };
pub const StartupEx = extern struct {
    info: windows.STARTUPINFOW,
    attributes: ?*anyopaque,

    /// A start with `streams`, and what the list of `attributes` says.
    pub fn of(streams: [3]Handle, attributes: *anyopaque) StartupEx {
        var info = std.mem.zeroes(windows.STARTUPINFOW);
        info.cb = @sizeOf(StartupEx);
        info.dwFlags = flags.uses_handles;
        info.hStdInput, info.hStdOutput, info.hStdError = streams;
        return .{ .info = info, .attributes = attributes };
    }
};
pub const SecurityAttributes = extern struct { length: u32 = @sizeOf(SecurityAttributes), descriptor: ?*anyopaque = null, inherit: i32 };
pub const Overlapped = extern struct { internal: usize = 0, internal_high: usize = 0, offset: u64 = 0, event: ?Handle = null };

/// JOBOBJECT_BASIC_ACCOUNTING_INFORMATION. The times are in units of 100 ns, of all it ever held.
pub const Accounting = extern struct { user: i64, kernel: i64, period_user: i64, period_kernel: i64, page_faults: u32, total: u32, active: u32, terminated: u32 };
/// JOBOBJECT_EXTENDED_LIMIT_INFORMATION.
pub const ExtendedLimits = extern struct {
    process_time: i64,
    job_time: i64,
    flags: u32,
    least_working_set: usize,
    most_working_set: usize,
    processes: u32,
    affinity: usize,
    priority: u32,
    scheduling: u32,
    counters: [6]u64,
    process_memory: usize,
    job_memory: usize,
    peak_process_memory: usize,
    peak_job_memory: usize,
};
/// JOBOBJECT_CPU_RATE_CONTROL_INFORMATION: `flags` says that `rate`, in hundredths of a percent of
/// all the machine's processors, is not to be passed.
pub const Share = extern struct { flags: u32 = 0x1 | 0x4, rate: u32 };
/// JOBOBJECT_ASSOCIATE_COMPLETION_PORT.
pub const Port = extern struct { key: ?*anyopaque, port: Handle };

pub const Address = extern struct { family: u16 = 2, port: u16, address: [4]u8 = .{ 127, 0, 0, 1 }, zero: [8]u8 = @splat(0) };
pub const Sockets = extern struct { count: u32, all: [64]usize };
pub const Span = extern struct { seconds: i32, microseconds: i32 };
pub const no_socket = std.math.maxInt(usize);
/// FIONBIO.
pub const without_waiting: i32 = @bitCast(@as(u32, 0x8004667e));

pub extern "kernel32" fn GetLastError() callconv(.winapi) u32;
pub extern "kernel32" fn ExitProcess(status: u32) callconv(.winapi) noreturn;
pub extern "kernel32" fn DuplicateHandle(from: Handle, handle: Handle, to: Handle, other: *Handle, access: u32, inherit: i32, options: u32) callconv(.winapi) i32;
pub extern "kernel32" fn CloseHandle(handle: Handle) callconv(.winapi) i32;
pub extern "kernel32" fn LoadLibraryExW(name: [*:0]const u16, file: ?Handle, flags: u32) callconv(.winapi) ?*anyopaque;
pub extern "kernel32" fn GetProcAddress(library: *anyopaque, name: [*:0]const u8) callconv(.winapi) ?*const anyopaque;
pub extern "kernel32" fn GetModuleFileNameW(module: ?*anyopaque, name: [*]u16, size: u32) callconv(.winapi) u32;
pub extern "kernel32" fn GetSystemWindowsDirectoryW(name: [*]u16, size: u32) callconv(.winapi) u32;
pub extern "kernel32" fn GetTempPathW(size: u32, name: [*]u16) callconv(.winapi) u32;
pub extern "kernel32" fn GetStdHandle(which: u32) callconv(.winapi) ?Handle;
pub extern "kernel32" fn SetHandleInformation(handle: Handle, mask: u32, flags: u32) callconv(.winapi) i32;
pub extern "kernel32" fn CreateEventW(security: ?*const SecurityAttributes, manual: i32, set: i32, name: ?[*:0]const u16) callconv(.winapi) ?Handle;
pub extern "kernel32" fn CreateDirectoryW(name: [*:0]const u16, security: ?*const SecurityAttributes) callconv(.winapi) i32;
pub extern "kernel32" fn LocalFree(memory: ?*anyopaque) callconv(.winapi) ?*anyopaque;
pub extern "advapi32" fn ConvertStringSecurityDescriptorToSecurityDescriptorW(text: [*:0]const u16, revision: u32, descriptor: *?*anyopaque, size: ?*u32) callconv(.winapi) i32;
pub extern "kernel32" fn CreateFileW(name: [*:0]const u16, access: u32, share: u32, security: ?*const SecurityAttributes, creation: u32, flags: u32, template: ?Handle) callconv(.winapi) Handle;
pub extern "kernel32" fn ReadFile(file: Handle, buffer: [*]u8, size: u32, read: ?*u32, overlapped: ?*Overlapped) callconv(.winapi) i32;
pub extern "kernel32" fn WriteFile(file: Handle, buffer: [*]const u8, size: u32, written: ?*u32, overlapped: ?*Overlapped) callconv(.winapi) i32;
pub extern "kernel32" fn GetOverlappedResult(file: Handle, overlapped: *Overlapped, moved: *u32, wait: i32) callconv(.winapi) i32;
pub extern "kernel32" fn InitializeProcThreadAttributeList(list: ?*anyopaque, count: u32, flags: u32, size: *usize) callconv(.winapi) i32;
pub extern "kernel32" fn UpdateProcThreadAttribute(list: *anyopaque, flags: u32, attribute: usize, value: *const anyopaque, size: usize, previous: ?*anyopaque, returned: ?*usize) callconv(.winapi) i32;
pub extern "kernel32" fn DeleteProcThreadAttributeList(list: *anyopaque) callconv(.winapi) void;
pub extern "kernel32" fn SetConsoleCtrlHandler(handler: ?*const fn (u32) callconv(.winapi) i32, add: i32) callconv(.winapi) i32;
pub extern "kernel32" fn CreateProcessW(application: ?[*:0]const u16, line: [*:0]u16, process: ?*const SecurityAttributes, thread: ?*const SecurityAttributes, inherit: i32, flags: u32, environment: ?*const anyopaque, cwd: ?[*:0]const u16, startup: *const StartupEx, information: *ProcessInformation) callconv(.winapi) i32;
pub extern "kernel32" fn ResumeThread(thread: Handle) callconv(.winapi) u32;
pub extern "kernel32" fn SetPriorityClass(process: Handle, class: u32) callconv(.winapi) i32;
pub extern "kernel32" fn QueryThreadCycleTime(thread: Handle, cycles: *u64) callconv(.winapi) i32;
pub extern "kernel32" fn SuspendThread(thread: Handle) callconv(.winapi) u32;
extern "kernel32" fn GetThreadContext(thread: Handle, context: *windows.CONTEXT) callconv(.winapi) i32;
pub extern "kernel32" fn OpenThread(access: u32, inherit: i32, thread: u32) callconv(.winapi) ?Handle;
pub extern "kernel32" fn GetProcessIdOfThread(thread: Handle) callconv(.winapi) u32;
pub extern "kernel32" fn TerminateProcess(process: Handle, status: u32) callconv(.winapi) i32;
pub extern "kernel32" fn GetExitCodeProcess(process: Handle, status: *u32) callconv(.winapi) i32;
pub extern "kernel32" fn GetProcessId(process: Handle) callconv(.winapi) u32;
pub extern "kernel32" fn Sleep(milliseconds: u32) callconv(.winapi) void;
pub extern "kernel32" fn OpenProcess(access: u32, inherit: i32, process: u32) callconv(.winapi) ?Handle;
pub extern "kernel32" fn WaitForSingleObject(handle: Handle, milliseconds: u32) callconv(.winapi) u32;
pub extern "kernel32" fn WaitForMultipleObjects(count: u32, handles: [*]const Handle, all: i32, milliseconds: u32) callconv(.winapi) u32;
pub extern "kernel32" fn CreateJobObjectW(security: ?*const SecurityAttributes, name: ?[*:0]const u16) callconv(.winapi) ?Handle;
pub extern "kernel32" fn SetInformationJobObject(job: Handle, class: c_int, information: *const anyopaque, size: u32) callconv(.winapi) i32;
pub extern "kernel32" fn QueryInformationJobObject(job: Handle, class: c_int, information: *anyopaque, size: u32, returned: ?*u32) callconv(.winapi) i32;
pub extern "kernel32" fn AssignProcessToJobObject(job: Handle, process: Handle) callconv(.winapi) i32;
pub extern "kernel32" fn TerminateJobObject(job: Handle, status: u32) callconv(.winapi) i32;
pub extern "kernel32" fn CreateIoCompletionPort(file: Handle, port: ?Handle, key: usize, threads: u32) callconv(.winapi) ?Handle;
pub extern "kernel32" fn GetQueuedCompletionStatus(port: Handle, bytes: *u32, key: *usize, overlapped: *?*anyopaque, milliseconds: u32) callconv(.winapi) i32;
pub extern "kernel32" fn GetActiveProcessorCount(group: u16) callconv(.winapi) u32;
pub extern "kernel32" fn QueryUnbiasedInterruptTime(time: *u64) callconv(.winapi) i32;
/// Gives the records of `class`, and says in `returned` how many bytes they take.
pub extern "ntdll" fn NtQuerySystemInformation(class: u32, information: *anyopaque, size: u32, returned: ?*u32) callconv(.winapi) i32;
pub extern "ws2_32" fn WSAStartup(version: u16, data: *[512]u8) callconv(.winapi) i32;
pub extern "ws2_32" fn WSAGetLastError() callconv(.winapi) i32;
pub extern "ws2_32" fn socket(family: i32, kind: i32, protocol: i32) callconv(.winapi) usize;
pub extern "ws2_32" fn closesocket(socket: usize) callconv(.winapi) i32;
pub extern "ws2_32" fn bind(socket: usize, address: *const Address, size: i32) callconv(.winapi) i32;
pub extern "ws2_32" fn listen(socket: usize, waiting: i32) callconv(.winapi) i32;
pub extern "ws2_32" fn getsockname(socket: usize, address: *Address, size: *i32) callconv(.winapi) i32;
pub extern "ws2_32" fn connect(socket: usize, address: *const Address, size: i32) callconv(.winapi) i32;
pub extern "ws2_32" fn ioctlsocket(socket: usize, command: i32, value: *u32) callconv(.winapi) i32;
pub extern "ws2_32" fn select(count: i32, read: ?*Sockets, write: ?*Sockets, failed: ?*Sockets, span: *const Span) callconv(.winapi) i32;
