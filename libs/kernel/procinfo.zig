// THE PROCESS: its settings (DLL folders, error and shutdown modes,
// boosts and mitigations, kept and told back), its numbers (handles,
// heaps, stack), waits on addresses (ZDOS's futexes), the computer's
// names, what Windows' packaged programs ask (none here)
const std = @import("std");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const program = @import("program.zig");
const memory = @import("memory.zig");
const threads = @import("threads.zig");
const sync = @import("sync.zig");
const files = @import("files.zig");
const teb = @import("teb.zig");
const older = @import("older.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const UINT = k.UINT;
const CW = ?[*:0]const u16;
const CA = ?[*:0]const u8;
const PV = ?*anyopaque;

// DLL FOLDERS: kept for LoadLibrary's callers to read back (ZDOS
// finds its libraries itself)

var dll_dir: [kern.max_path]u16 = @splat(0);
var dll_dir_set = false;
var dll_flags: DWORD = 0;
var dirs_lock: kern.Lock = .{};
var dirs: std.ArrayListUnmanaged([]u16) = .empty;

pub fn SetDllDirectoryW(path: CW) callconv(cc) BOOL {
    dirs_lock.take();
    defer dirs_lock.give();
    const p = path orelse {
        dll_dir_set = false;
        dll_dir[0] = 0;
        return 1;
    };
    const n = zdos.win32.wideLen(p);
    if (n >= dll_dir.len) return kern.failWith(E.INVALID_PARAMETER);
    @memcpy(dll_dir[0..n], p[0..n]);
    dll_dir[n] = 0;
    dll_dir_set = true;
    return 1;
}

pub fn SetDllDirectoryA(path: CA) callconv(cc) BOOL {
    var b: [4096]u16 = undefined;
    return SetDllDirectoryW(older.wideA(path, &b));
}

pub fn GetDllDirectoryW(cap: DWORD, out: ?[*]u16) callconv(cc) DWORD {
    dirs_lock.take();
    defer dirs_lock.give();
    const n: DWORD = @intCast(zdos.win32.wideLen(&dll_dir));
    if (out == null or cap < n + 1) return n + 1;
    @memcpy(out.?[0 .. n + 1], dll_dir[0 .. n + 1]);
    return n;
}

pub fn SetDefaultDllDirectories(flags: DWORD) callconv(cc) BOOL {
    if (flags == 0) return kern.failWith(E.INVALID_PARAMETER);
    dll_flags = flags;
    return 1;
}

// A cookie: the folder's copy
pub fn AddDllDirectory(path: CW) callconv(cc) PV {
    const p = path orelse {
        kern.setError(E.INVALID_PARAMETER);
        return null;
    };
    const n = zdos.win32.wideLen(p);
    const c = a.alloc(u16, n + 1) catch {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    @memcpy(c[0..n], p[0..n]);
    c[n] = 0;
    dirs_lock.take();
    defer dirs_lock.give();
    dirs.append(a, c) catch {
        a.free(c);
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    return @ptrCast(c.ptr);
}

pub fn RemoveDllDirectory(cookie: PV) callconv(cc) BOOL {
    dirs_lock.take();
    defer dirs_lock.give();
    for (dirs.items, 0..) |d, i| if (@intFromPtr(d.ptr) == @intFromPtr(cookie)) {
        _ = dirs.swapRemove(i);
        a.free(d);
        return 1;
    };
    return kern.failWith(E.INVALID_PARAMETER);
}

// Programs found in the current folder too, unless
// NoDefaultCurrentDirectoryInExePath is set and the name has no folder
pub fn NeedCurrentDirectoryForExePathW(name: CW) callconv(cc) BOOL {
    const n = name orelse return 1;
    var i: usize = 0;
    while (n[i] != 0) : (i += 1) if (n[i] == '\\' or n[i] == '/') return 1;
    const v = std.unicode.utf8ToUtf16LeStringLiteral("NoDefaultCurrentDirectoryInExePath");
    return @intFromBool(program.GetEnvironmentVariableW(v, null, 0) == 0);
}

// THE COMPUTER: its one name for every kind; no DNS domain

const ComputerNameDnsDomain = 2;
const ComputerNamePhysicalDnsDomain = 6;

fn nameEx(kind: i32, buf: []u8) ?[]const u8 {
    if (kind < 0 or kind > 7) return null;
    if (kind == ComputerNameDnsDomain or kind == ComputerNamePhysicalDnsDomain) return "";
    return program.computerName(buf);
}

pub fn GetComputerNameExW(kind: i32, out: ?[*]u16, size: ?*DWORD) callconv(cc) BOOL {
    const s = size orelse return kern.failWith(E.INVALID_PARAMETER);
    var buf: [64]u8 = undefined;
    const name = nameEx(kind, &buf) orelse return kern.failWith(E.INVALID_PARAMETER);
    if (out == null or s.* < name.len + 1) {
        s.* = @intCast(name.len + 1);
        return kern.failWith(E.MORE_DATA);
    }
    s.* = @intCast(zdos.win32.toWide(name, out.?[0 .. name.len + 1]));
    return 1;
}

pub fn GetComputerNameExA(kind: i32, out: ?[*]u8, size: ?*DWORD) callconv(cc) BOOL {
    const s = size orelse return kern.failWith(E.INVALID_PARAMETER);
    var buf: [64]u8 = undefined;
    const name = nameEx(kind, &buf) orelse return kern.failWith(E.INVALID_PARAMETER);
    if (out == null or s.* < name.len + 1) {
        s.* = @intCast(name.len + 1);
        return kern.failWith(E.MORE_DATA);
    }
    @memcpy(out.?[0..name.len], name);
    out.?[name.len] = 0;
    s.* = @intCast(name.len);
    return 1;
}

// One Windows folder for every user
pub fn GetSystemWindowsDirectoryW(out: ?[*]u16, cap: UINT) callconv(cc) UINT {
    return program.GetWindowsDirectoryW(out, cap);
}

pub fn GetSystemWindowsDirectoryA(out: ?[*]u8, cap: UINT) callconv(cc) UINT {
    return program.GetWindowsDirectoryA(out, cap);
}

// MODES AND HINTS: kept, told back

var shutdown_level: DWORD = 0x280;
var shutdown_flags: DWORD = 0;

pub fn SetProcessShutdownParameters(level: DWORD, flags: DWORD) callconv(cc) BOOL {
    if (level > 0x4FF) return kern.failWith(E.INVALID_PARAMETER);
    shutdown_level = level;
    shutdown_flags = flags;
    return 1;
}

pub fn SetThreadErrorMode(mode: DWORD, old: ?*DWORD) callconv(cc) BOOL {
    if (old) |p| p.* = kern.GetErrorMode();
    _ = kern.SetErrorMode(mode);
    return 1;
}

pub fn CheckRemoteDebuggerPresent(h: HANDLE, out: ?*BOOL) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    if (h == 0) return kern.failWith(E.INVALID_HANDLE);
    o.* = 0;
    return 1;
}

var process_boost_off: BOOL = 0;
var thread_boost_off: BOOL = 0;

pub fn SetProcessPriorityBoost(_: HANDLE, off: BOOL) callconv(cc) BOOL {
    process_boost_off = off;
    return 1;
}

pub fn SetThreadPriorityBoost(h: HANDLE, off: BOOL) callconv(cc) BOOL {
    if (threads.GetThreadId(h) == 0) return kern.failWith(E.INVALID_HANDLE);
    thread_boost_off = off;
    return 1;
}

pub fn GetThreadPriorityBoost(h: HANDLE, out: ?*BOOL) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    if (threads.GetThreadId(h) == 0) return kern.failWith(E.INVALID_HANDLE);
    o.* = thread_boost_off;
    return 1;
}

pub fn SetProcessWorkingSetSize(_: HANDLE, _: usize, _: usize) callconv(cc) BOOL {
    return 1;
}

// No mitigation is on: the policy's record all 0
pub fn GetProcessMitigationPolicy(_: HANDLE, kind: i32, buf: PV, len: usize) callconv(cc) BOOL {
    const b: [*]u8 = @ptrCast(buf orelse return kern.failWith(E.INVALID_PARAMETER));
    if (kind < 0 or kind > 20 or len == 0) return kern.failWith(E.INVALID_PARAMETER);
    @memset(b[0..len], 0);
    return 1;
}

pub fn SetProcessMitigationPolicy(kind: i32, buf: PV, len: usize) callconv(cc) BOOL {
    if (kind < 0 or kind > 20 or buf == null or len == 0) return kern.failWith(E.INVALID_PARAMETER);
    return 1;
}

// PROCESS_INFORMATION_CLASS: memory priority (normal: 5), power
// throttling (none), protection (none); others refused
pub fn GetProcessInformation(_: HANDLE, kind: i32, buf: PV, size: DWORD) callconv(cc) BOOL {
    const b: [*]u8 = @ptrCast(buf orelse return kern.failWith(E.INVALID_PARAMETER));
    switch (kind) {
        0, 7 => {
            if (size < 4) return kern.failWith(E.BAD_LENGTH);
            std.mem.writeInt(u32, b[0..4], if (kind == 0) 5 else 0xFFFFFFFE, .little);
        },
        4 => {
            if (size < 12) return kern.failWith(E.BAD_LENGTH);
            @memset(b[4..12], 0);
        },
        else => return kern.failWith(E.INVALID_PARAMETER),
    }
    return 1;
}

pub fn SetProcessInformation(_: HANDLE, kind: i32, buf: PV, _: DWORD) callconv(cc) BOOL {
    if (buf == null) return kern.failWith(E.INVALID_PARAMETER);
    return switch (kind) {
        0, 4, 8 => 1,
        else => kern.failWith(E.INVALID_PARAMETER),
    };
}

pub fn SetThreadInformation(h: HANDLE, kind: i32, buf: PV, _: DWORD) callconv(cc) BOOL {
    if (threads.GetThreadId(h) == 0) return kern.failWith(E.INVALID_HANDLE);
    if (buf == null or kind < 0 or kind > 4) return kern.failWith(E.INVALID_PARAMETER);
    return 1;
}

// THE PROCESS IN NUMBERS

pub fn GetProcessIdOfThread(h: HANDLE) callconv(cc) DWORD {
    if (threads.GetThreadId(h) == 0) return @intCast(kern.failWith(E.INVALID_HANDLE));
    return threads.GetCurrentProcessId();
}

pub fn GetProcessHandleCount(h: HANDLE, out: ?*DWORD) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    if (h != kern.current_process) return kern.failWith(E.ACCESS_DENIED);
    o.* = kern.handleCount();
    return 1;
}

// IO_COUNTERS: ZDOS doesn't count a program's I/O
pub fn GetProcessIoCounters(_: HANDLE, out: ?*[6]u64) callconv(cc) BOOL {
    (out orelse return kern.failWith(E.INVALID_PARAMETER)).* = @splat(0);
    return 1;
}

// The one heap, ZDOS's (locked by itself in every call)
pub fn GetProcessHeaps(n: DWORD, out: ?[*]HANDLE) callconv(cc) DWORD {
    if (n >= 1) if (out) |o| {
        o[0] = memory.GetProcessHeap();
    };
    return 1;
}

pub fn HeapLock(h: HANDLE) callconv(cc) BOOL {
    return @intFromBool(h != 0);
}

pub fn HeapUnlock(h: HANDLE) callconv(cc) BOOL {
    return @intFromBool(h != 0);
}

// The calling thread's stack: its block's base, the default size
// below it
pub fn GetCurrentThreadStackLimits(low: ?*usize, high: ?*usize) callconv(cc) void {
    const size = @max(kern.api().threads.default_stack_size(), 64 * 1024);
    const top = if (teb.stack()) |s| s[0] else std.mem.alignForward(usize, @frameAddress(), 0x1000) + 0x1000;
    if (high) |p| p.* = top;
    if (low) |p| p.* = top -| size;
}

pub fn SetCriticalSectionSpinCount(cs: ?*k.CRITICAL_SECTION, spin: DWORD) callconv(cc) DWORD {
    const c = cs orelse return 0;
    const old: DWORD = @truncate(c.SpinCount);
    c.SpinCount = spin;
    return old;
}

// Handles inherit nothing here: no flag set
pub fn GetHandleInformation(h: HANDLE, out: ?*DWORD) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    if (h != kern.current_process and h != kern.current_thread and kern.objectOf(h) == null and
        !files.isStd(h)) return kern.failWith(E.INVALID_HANDLE);
    o.* = 0;
    return 1;
}

// MEMORY: one address space, the program's; no paging out

// A low-memory notification is signalled when under 1/16 of memory
// is free at its creation; a high one when over half is
pub fn CreateMemoryResourceNotification(kind: i32) callconv(cc) HANDLE {
    if (kind != 0 and kind != 1) {
        kern.setError(E.INVALID_PARAMETER);
        return 0;
    }
    var s: k.MEMORYSTATUSEX = undefined;
    s.dwLength = @sizeOf(k.MEMORYSTATUSEX);
    _ = memory.GlobalMemoryStatusEx(&s);
    const low = s.ullAvailPhys < s.ullTotalPhys / 16;
    const high = s.ullAvailPhys > s.ullTotalPhys / 2;
    return sync.CreateEventW(null, 1, @intFromBool(if (kind == 0) low else high), null);
}

pub fn QueryMemoryResourceNotification(h: HANDLE, out: ?*BOOL) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    _ = kern.get(anyopaque, h, .event) orelse return 0;
    o.* = @intFromBool(sync.WaitForSingleObject(h, 0) == 0);
    return 1;
}

pub fn PrefetchVirtualMemory(_: HANDLE, _: usize, _: PV, _: DWORD) callconv(cc) BOOL {
    return 1;
}

pub fn DiscardVirtualMemory(p: PV, _: usize) callconv(cc) DWORD {
    return if (p == null) E.INVALID_PARAMETER else 0;
}

// Another process's memory is its own (the PE loader's work)
pub fn VirtualQueryEx(h: HANDLE, p: ?*const anyopaque, out: *k.MEMORY_BASIC_INFORMATION, len: usize) callconv(cc) usize {
    if (h != kern.current_process and !ownProcess(h)) return @intCast(kern.failWith(E.ACCESS_DENIED));
    return memory.VirtualQuery(p, out, len);
}

pub fn VirtualProtectEx(h: HANDLE, p: PV, size: usize, protect: DWORD, old: *DWORD) callconv(cc) BOOL {
    if (h != kern.current_process and !ownProcess(h)) return kern.failWith(E.ACCESS_DENIED);
    return memory.VirtualProtect(p, size, protect, old);
}

fn ownProcess(h: HANDLE) bool {
    return threads.GetProcessId(h) == threads.GetCurrentProcessId();
}

// WAITS ON ADDRESSES: a futex on the aligned 32-bit word that
// holds the value; a wake wakes all its waiters (they look again)

fn word(p: *const anyopaque) *const u32 {
    return @ptrFromInt(@intFromPtr(p) & ~@as(usize, 3));
}

fn same(addr: *const anyopaque, cmp: *const anyopaque, size: usize) bool {
    const x: [*]const volatile u8 = @ptrCast(addr);
    const y: [*]const u8 = @ptrCast(cmp);
    for (0..size) |i| if (x[i] != y[i]) return false;
    return true;
}

pub fn WaitOnAddress(addr: ?*const anyopaque, cmp: ?*const anyopaque, size: usize, ms: DWORD) callconv(cc) BOOL {
    const p = addr orelse return kern.failWith(E.INVALID_PARAMETER);
    const c = cmp orelse return kern.failWith(E.INVALID_PARAMETER);
    if (size != 1 and size != 2 and size != 4 and size != 8) return kern.failWith(E.INVALID_PARAMETER);
    if (!same(p, c, size)) return 1;
    const w = word(p);
    const now = @atomicLoad(u32, w, .acquire);
    if (!same(p, c, size)) return 1;
    const limit: i32 = if (ms == 0xFFFFFFFF) -1 else @intCast(@min(ms, std.math.maxInt(i32)));
    const r = kern.api().threads.futex_wait(w, now, limit, 0xFFFFFFFF);
    if (r == .timed_out) return kern.failWith(E.TIMEOUT);
    return 1;
}

pub fn WakeByAddressSingle(addr: ?*anyopaque) callconv(cc) void {
    // one word may hold several waited values: all look again:
    _ = kern.api().threads.futex_wake(word(addr orelse return), std.math.maxInt(u32), 0xFFFFFFFF);
}

pub fn WakeByAddressAll(addr: ?*anyopaque) callconv(cc) void {
    _ = kern.api().threads.futex_wake(word(addr orelse return), std.math.maxInt(u32), 0xFFFFFFFF);
}

// THE END: the message on the error output, then the program ends
pub fn FatalAppExitA(_: UINT, msg: CA) callconv(cc) void {
    if (msg) |m| {
        const s = std.mem.span(m);
        kern.api().console.print_error(s.ptr, s.len);
        kern.api().console.print_error("\n", 1);
    }
    kern.api().programs.exit(255);
}

pub fn FatalAppExitW(action: UINT, msg: CW) callconv(cc) void {
    var b: [1024]u8 = undefined;
    const s = if (msg) |m| zdos.win32.fromWide(m, -1, b[0 .. b.len - 1]) else b[0..0];
    b[s.len] = 0;
    FatalAppExitA(action, if (msg != null) @ptrCast(&b) else null);
}

// PACKAGES (Windows' Store apps): this program is none

const APPMODEL_ERROR_NO_PACKAGE: i32 = 15700;

pub fn GetPackagePathByFullName(_: CW, len: ?*u32, _: ?[*]u16) callconv(cc) i32 {
    if (len) |l| l.* = 0;
    return APPMODEL_ERROR_NO_PACKAGE;
}

pub fn GetPackageFamilyName(_: HANDLE, len: ?*u32, _: ?[*]u16) callconv(cc) i32 {
    if (len) |l| l.* = 0;
    return APPMODEL_ERROR_NO_PACKAGE;
}

pub fn GetPackagesByPackageFamily(_: CW, count: ?*u32, _: ?*anyopaque, len: ?*u32, _: ?[*]u16) callconv(cc) i32 {
    if (count) |c| c.* = 0;
    if (len) |l| l.* = 0;
    return 0;
}

// ERROR REPORTING: no Windows Error Reporting; snapshots of a process
// (for its crash reports) not taken
pub fn WerRegisterRuntimeExceptionModule(_: CW, _: PV) callconv(cc) i32 {
    return 0;
}

pub fn PssCaptureSnapshot(_: HANDLE, _: DWORD, _: DWORD, out: ?*HANDLE) callconv(cc) DWORD {
    if (out) |o| o.* = 0;
    return E.NOT_SUPPORTED;
}

pub fn PssFreeSnapshot(_: HANDLE, _: HANDLE) callconv(cc) DWORD {
    return 0;
}
