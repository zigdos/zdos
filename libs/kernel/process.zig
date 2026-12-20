// PROCESSES' EXTRAS: delay loading, job objects, attribute lists,
// WinExec, sessions, binary types, the execution state, and WOW64's
// answers for a system without it.
const std = @import("std");
const builtin = @import("builtin");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const program = @import("program.zig");
const threads = @import("threads.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const PV = ?*anyopaque;
const CA = ?[*:0]const u8;
const CW = ?[*:0]const u16;
const SA = ?*const k.SECURITY_ATTRIBUTES;

// DELAY LOADING: a module's delay-load descriptor resolved on first
// call (the DLL loaded, the function found, its IAT slot written)

const DelayDescriptor = extern struct {
    attributes: u32, // 1: RVAs (else, old linkers': addresses)
    dll_name: u32,
    module_handle: u32,
    iat: u32,
    int: u32,
    bound_iat: u32,
    unload_iat: u32,
    time_stamp: u32,
};

// DELAYLOAD_INFO, for the failure hooks
const DelayInfo = extern struct {
    size: DWORD,
    descriptor: ?*const DelayDescriptor,
    thunk: ?*usize,
    dll: ?[*:0]const u8,
    by_name: BOOL,
    proc: usize, // the name's address, or the number
    module: HANDLE,
    unused: PV = null,
    last_error: DWORD,
};

const DllHook = *const fn (DWORD, *DelayInfo) callconv(cc) ?*anyopaque;
const SystemHook = *const fn (CA, CA) callconv(cc) ?*anyopaque;

const ordinal_flag: usize = @as(usize, 1) << (@bitSizeOf(usize) - 1);

pub fn ResolveDelayLoadedAPI(base: PV, desc: ?*const anyopaque, dll_hook_p: ?*const anyopaque, system_hook_p: ?*const anyopaque, thunk: ?*usize, _: DWORD) callconv(cc) ?*anyopaque {
    const d: *const DelayDescriptor = @ptrCast(@alignCast(desc orelse return null));
    const slot = thunk orelse return null;
    const dll_hook: ?DllHook = @ptrCast(@alignCast(dll_hook_p));
    const system_hook: ?SystemHook = @ptrCast(@alignCast(system_hook_p));
    const b = @intFromPtr(base);
    const rva = d.attributes & 1 != 0;
    const at = struct {
        fn f(bb: usize, r: bool, x: u32) usize {
            return if (r) bb + x else x;
        }
    }.f;
    const dll: [*:0]const u8 = @ptrFromInt(at(b, rva, d.dll_name));
    const iat = at(b, rva, d.iat);
    const index = (@intFromPtr(slot) - iat) / @sizeOf(usize);
    const entry = @as(*const usize, @ptrFromInt(at(b, rva, d.int) + index * @sizeOf(usize))).*;
    const by_name = entry & ordinal_flag == 0;
    const proc: usize = if (by_name) at(b, rva, @truncate(entry)) + 2 else entry & 0xFFFF;
    // the module, loaded once:
    const hslot: ?*HANDLE = if (d.module_handle != 0) @ptrFromInt(at(b, rva, d.module_handle)) else null;
    var h: HANDLE = if (hslot) |p| p.* else 0;
    if (h == 0) {
        h = program.LoadLibraryA(dll);
        if (h != 0) if (hslot) |p| {
            p.* = h;
        };
    }
    var f: ?*anyopaque = null;
    if (h != 0) f = program.GetProcAddress(h, @ptrFromInt(proc));
    if (f == null) {
        var info: DelayInfo = .{
            .size = @sizeOf(DelayInfo),
            .descriptor = d,
            .thunk = slot,
            .dll = dll,
            .by_name = @intFromBool(by_name),
            .proc = proc,
            .module = h,
            .last_error = if (h == 0) E.MOD_NOT_FOUND else E.PROC_NOT_FOUND,
        };
        // dliFailLoadLib 3, dliFailGetProc 4:
        if (dll_hook) |hook| f = hook(if (h == 0) 3 else 4, &info);
        if (f == null) if (system_hook) |hook| {
            f = hook(dll, @ptrFromInt(proc));
        };
        if (f == null) return null;
    }
    slot.* = @intFromPtr(f.?);
    return f;
}

// The system's answer to a delay load that failed: a function that
// fails with ERROR_PROC_NOT_FOUND (with the callee's argument count
// unknown, x86's stdcall callers find their stack off)
fn failed() callconv(cc) usize {
    kern.setError(E.PROC_NOT_FOUND);
    return 0;
}

pub fn DelayLoadFailureHook(_: CA, _: CA) callconv(cc) ?*anyopaque {
    return @ptrCast(@constCast(&failed));
}

// JOB OBJECTS: the processes put in one, its limits kept and
// accounting all 0; with JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE the
// processes end with the last handle

// The limit structs as zdos_kernel32.h lays them out (64-bit fields
// 4-aligned on x86, as the C compiler does there)
const BasicLimits = extern struct {
    per_process_time: i64,
    per_job_time: i64,
    flags: DWORD,
    min_working_set: usize,
    max_working_set: usize,
    active_processes: DWORD,
    affinity: usize,
    priority_class: DWORD,
    scheduling_class: DWORD,
};
const ExtLimits = extern struct {
    basic: BasicLimits,
    io: [6]u64,
    process_memory: usize,
    job_memory: usize,
    peak_process_memory: usize,
    peak_job_memory: usize,
};
const ext_limits = @sizeOf(ExtLimits);
const basic_limits = @sizeOf(BasicLimits);
comptime {
    // limitFlags reads it there:
    std.debug.assert(@offsetOf(BasicLimits, "flags") == 16);
}
const KILL_ON_JOB_CLOSE: DWORD = 0x2000;

const Job = struct {
    members: std.ArrayListUnmanaged(u32) = .empty,
    limits: [ext_limits]u8 = @splat(0), // JOBOBJECT_EXTENDED_LIMIT_INFORMATION
};

var job_lock: kern.Lock = .{};
var jobs: std.ArrayListUnmanaged(*Job) = .empty; // the open ones

fn flagsOf(j: *const Job) DWORD {
    return std.mem.readInt(u32, j.limits[16..20], .little);
}

fn closeJob(p: *anyopaque) void {
    const j: *Job = @ptrCast(@alignCast(p));
    if (flagsOf(j) & KILL_ON_JOB_CLOSE != 0) {
        const own = threads.GetCurrentProcessId();
        var self = false;
        for (j.members.items) |id| {
            if (id == own) {
                self = true;
                continue;
            }
            const h = threads.OpenProcess(0, 0, id);
            if (h != 0) {
                _ = threads.TerminateProcess(h, 0);
                _ = kern.CloseHandle(h);
            }
        }
        if (self) _ = threads.TerminateProcess(kern.current_process, 0);
    }
    job_lock.take();
    for (jobs.items, 0..) |x, i| if (x == j) {
        _ = jobs.swapRemove(i);
        break;
    };
    job_lock.give();
    j.members.deinit(a);
    a.destroy(j);
}

fn createJob(name: ?[]const u8) HANDLE {
    if (name) |n| if (kern.findNamed(.job, n)) |h| {
        kern.setError(E.ALREADY_EXISTS);
        return h;
    };
    const j = a.create(Job) catch return @intCast(kern.failWith(E.NOT_ENOUGH_MEMORY));
    j.* = .{};
    job_lock.take();
    jobs.append(a, j) catch {
        job_lock.give();
        a.destroy(j);
        return @intCast(kern.failWith(E.NOT_ENOUGH_MEMORY));
    };
    job_lock.give();
    const h = kern.newHandle(.job, j, closeJob);
    if (h != 0) if (name) |n| kern.nameObject(h, n);
    kern.setError(0);
    return h;
}

pub fn CreateJobObjectW(_: SA, name: CW) callconv(cc) HANDLE {
    var buf: [256]u8 = undefined;
    const n: ?[]const u8 = if (name) |p| zdos.win32.fromWide(p, -1, &buf) else null;
    return createJob(if (n != null and n.?.len > 0) n else null);
}

pub fn CreateJobObjectA(_: SA, name: CA) callconv(cc) HANDLE {
    const n: ?[]const u8 = if (name) |p| std.mem.span(p) else null;
    return createJob(if (n != null and n.?.len > 0) n else null);
}

fn pidOf(h: HANDLE) ?u32 {
    if (h == kern.current_process) return threads.GetCurrentProcessId();
    const id = threads.GetProcessId(h);
    return if (id == 0) null else id;
}

pub fn AssignProcessToJobObject(job: HANDLE, process: HANDLE) callconv(cc) BOOL {
    const j = kern.get(Job, job, .job) orelse return 0;
    const id = pidOf(process) orelse return kern.failWith(E.INVALID_HANDLE);
    job_lock.take();
    defer job_lock.give();
    for (j.members.items) |m| if (m == id) return 1;
    j.members.append(a, id) catch return kern.failWith(E.NOT_ENOUGH_MEMORY);
    return 1;
}

// job 0: in any job
pub fn IsProcessInJob(process: HANDLE, job: HANDLE, out: ?*BOOL) callconv(cc) BOOL {
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    const id = pidOf(process) orelse return kern.failWith(E.INVALID_HANDLE);
    const only: ?*Job = if (job != 0) (kern.get(Job, job, .job) orelse return 0) else null;
    o.* = 0;
    job_lock.take();
    defer job_lock.give();
    for (jobs.items) |j| {
        if (only != null and j != only.?) continue;
        for (j.members.items) |m| if (m == id) {
            o.* = 1;
        };
    }
    return 1;
}

pub fn SetInformationJobObject(job: HANDLE, class: i32, info: ?*const anyopaque, len: DWORD) callconv(cc) BOOL {
    const j = kern.get(Job, job, .job) orelse return 0;
    const p: [*]const u8 = @ptrCast(info orelse return kern.failWith(E.INVALID_PARAMETER));
    const n: usize = switch (class) {
        2 => basic_limits, // JobObjectBasicLimitInformation
        9 => ext_limits, // JobObjectExtendedLimitInformation
        // the rest (UI limits, completion ports ...) kept nowhere:
        else => return 1,
    };
    if (len < n) return kern.failWith(E.BAD_LENGTH);
    job_lock.take();
    @memcpy(j.limits[0..n], p[0..n]);
    job_lock.give();
    return 1;
}

pub fn QueryInformationJobObject(job: HANDLE, class: i32, info: ?*anyopaque, len: DWORD, ret: ?*DWORD) callconv(cc) BOOL {
    const j = kern.get(Job, job, .job) orelse return 0;
    const p: [*]u8 = @ptrCast(info orelse return kern.failWith(E.INVALID_PARAMETER));
    job_lock.take();
    defer job_lock.give();
    const count: u32 = @intCast(j.members.items.len);
    var n: usize = 0;
    switch (class) {
        1 => { // JobObjectBasicAccountingInformation: times 0, the counts
            n = 48;
            if (len < n) return kern.failWith(E.BAD_LENGTH);
            @memset(p[0..n], 0);
            std.mem.writeInt(u32, p[36..40], count, .little); // TotalProcesses
            std.mem.writeInt(u32, p[40..44], count, .little); // ActiveProcesses
        },
        2, 9 => {
            n = if (class == 2) basic_limits else ext_limits;
            if (len < n) return kern.failWith(E.BAD_LENGTH);
            @memcpy(p[0..n], j.limits[0..n]);
        },
        3 => { // JobObjectBasicProcessIdList
            const room = if (len >= 8) (len - 8) / @sizeOf(usize) else return kern.failWith(E.BAD_LENGTH);
            const k_n = @min(room, count);
            std.mem.writeInt(u32, p[0..4], count, .little);
            std.mem.writeInt(u32, p[4..8], @intCast(k_n), .little);
            for (j.members.items[0..k_n], 0..) |id, i| {
                const at = 8 + i * @sizeOf(usize);
                std.mem.writeInt(usize, p[at..][0..@sizeOf(usize)], id, .little);
            }
            n = 8 + k_n * @sizeOf(usize);
            if (k_n < count) {
                if (ret) |r| r.* = @intCast(n);
                return kern.failWith(234); // ERROR_MORE_DATA
            }
        },
        else => return kern.failWith(E.INVALID_PARAMETER),
    }
    if (ret) |r| r.* = @intCast(n);
    return 1;
}

// ATTRIBUTE LISTS (STARTUPINFOEX's): kept as given; CreateProcess
// doesn't look at them (no parent switching, handle lists, job lists)

const AttrHeader = extern struct { count: u32, used: u32 };
const Attr = extern struct { attribute: usize, value: ?*anyopaque, size: usize };

pub fn InitializeProcThreadAttributeList(list: ?*anyopaque, count: DWORD, flags: DWORD, size: ?*usize) callconv(cc) BOOL {
    const s = size orelse return kern.failWith(E.INVALID_PARAMETER);
    if (flags != 0) return kern.failWith(E.INVALID_PARAMETER);
    const need = @sizeOf(AttrHeader) + @as(usize, count) * @sizeOf(Attr);
    if (list == null or s.* < need) {
        s.* = need;
        return kern.failWith(E.INSUFFICIENT_BUFFER);
    }
    const h: *align(1) AttrHeader = @ptrCast(list.?);
    h.* = .{ .count = count, .used = 0 };
    return 1;
}

pub fn UpdateProcThreadAttribute(list: ?*anyopaque, _: DWORD, attribute: usize, value: ?*anyopaque, size: usize, _: ?*anyopaque, _: ?*usize) callconv(cc) BOOL {
    const p: [*]u8 = @ptrCast(list orelse return kern.failWith(E.INVALID_PARAMETER));
    const h: *align(1) AttrHeader = @ptrCast(p);
    const attrs: [*]align(1) Attr = @ptrCast(p + @sizeOf(AttrHeader));
    for (attrs[0..h.used]) |*x| if (x.attribute == attribute) {
        x.* = .{ .attribute = attribute, .value = value, .size = size };
        return 1;
    };
    if (h.used >= h.count) return kern.failWith(E.GEN_FAILURE);
    attrs[h.used] = .{ .attribute = attribute, .value = value, .size = size };
    h.used += 1;
    return 1;
}

pub fn DeleteProcThreadAttributeList(_: ?*anyopaque) callconv(cc) void {}

// WINEXEC: the command line started (> 31 on success; 0 out of
// memory, 2 not found, 11 not a program, as Windows)
pub fn WinExec(line: CA, _: u32) callconv(cc) u32 {
    const l = std.mem.span(line orelse return 2);
    var buf: [kern.max_path * 2:0]u8 = undefined;
    if (l.len >= buf.len) return 2;
    @memcpy(buf[0..l.len], l);
    buf[l.len] = 0;
    var si = std.mem.zeroes(k.STARTUPINFOA);
    si.cb = @sizeOf(k.STARTUPINFOA);
    var pi: k.PROCESS_INFORMATION = undefined;
    if (threads.CreateProcessA(null, &buf, null, null, 0, 0, null, null, &si, &pi) == 0) {
        return switch (kern.GetLastError()) {
            E.NOT_ENOUGH_MEMORY => 0,
            193 => 11, // ERROR_BAD_EXE_FORMAT
            else => 2,
        };
    }
    _ = kern.CloseHandle(pi.hProcess);
    _ = kern.CloseHandle(pi.hThread);
    return 33;
}

// One session for everything: 1, the interactive user's on Windows
pub fn ProcessIdToSessionId(_: DWORD, out: ?*DWORD) callconv(cc) BOOL {
    (out orelse return kern.failWith(E.INVALID_PARAMETER)).* = 1;
    return 1;
}

// ES_SYSTEM_REQUIRED, ES_DISPLAY_REQUIRED ... kept: ZDOS doesn't
// sleep on its own; the state before is the answer
var execution_state: DWORD = 0x80000000; // ES_CONTINUOUS

pub fn SetThreadExecutionState(flags: DWORD) callconv(cc) DWORD {
    const was = execution_state;
    if (flags & 0x80000000 != 0) execution_state = flags;
    return was;
}

// BINARY TYPES: Windows' programs by their headers; ZDOS's own
// .APP files are no Windows binaries (ERROR_BAD_EXE_FORMAT)

const SCS_32BIT_BINARY = 0;
const SCS_DOS_BINARY = 1;
const SCS_WOW_BINARY = 2;
const SCS_64BIT_BINARY = 6;

fn binaryType(path: []const u8) ?DWORD {
    const f = zdos.open(path, .read) catch {
        kern.setError(E.FILE_NOT_FOUND);
        return null;
    };
    defer f.close();
    var head: [512]u8 = @splat(0);
    const n = f.read(&head) catch 0;
    if (n < 64 or head[0] != 'M' or head[1] != 'Z') {
        // a .COM file: a DOS program:
        if (std.ascii.endsWithIgnoreCase(path, ".com")) return SCS_DOS_BINARY;
        kern.setError(193); // ERROR_BAD_EXE_FORMAT
        return null;
    }
    const pe = std.mem.readInt(u32, head[0x3C..0x40], .little);
    var sig: [26]u8 = @splat(0);
    f.seek(pe) catch return SCS_DOS_BINARY;
    if ((f.read(&sig) catch 0) < 26) return SCS_DOS_BINARY;
    if (sig[0] == 'N' and sig[1] == 'E') return SCS_WOW_BINARY;
    if (!std.mem.eql(u8, sig[0..4], "PE\x00\x00")) return SCS_DOS_BINARY;
    return switch (std.mem.readInt(u16, sig[24..26], .little)) {
        0x20B => SCS_64BIT_BINARY,
        else => SCS_32BIT_BINARY,
    };
}

pub fn GetBinaryTypeW(name: CW, out: ?*DWORD) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    const p = kern.pathW(name, &buf) orelse return kern.failWith(E.INVALID_PARAMETER);
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    o.* = binaryType(p) orelse return 0;
    return 1;
}

pub fn GetBinaryTypeA(name: CA, out: ?*DWORD) callconv(cc) BOOL {
    var buf: [kern.max_path]u8 = undefined;
    const p = kern.pathA(name, &buf) orelse return kern.failWith(E.INVALID_PARAMETER);
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    o.* = binaryType(p) orelse return 0;
    return 1;
}

// WOW64: none (no 32-bit programs on the 64-bit editions), so
// nothing to redirect

pub fn GetSystemWow64DirectoryW(_: ?[*]u16, _: u32) callconv(cc) u32 {
    return @intCast(kern.failWith(E.CALL_NOT_IMPLEMENTED));
}

pub fn GetSystemWow64DirectoryA(_: ?[*]u8, _: u32) callconv(cc) u32 {
    return @intCast(kern.failWith(E.CALL_NOT_IMPLEMENTED));
}

pub fn Wow64DisableWow64FsRedirection(old: ?*?*anyopaque) callconv(cc) BOOL {
    if (old) |o| o.* = null;
    return 1;
}

pub fn Wow64RevertWow64FsRedirection(_: ?*anyopaque) callconv(cc) BOOL {
    return 1;
}

// The process isn't under WOW64 (UNKNOWN); the machine's own CPU
pub fn IsWow64Process2(_: HANDLE, process: ?*u16, native: ?*u16) callconv(cc) BOOL {
    (process orelse return kern.failWith(E.INVALID_PARAMETER)).* = 0;
    if (native) |n| n.* = switch (builtin.cpu.arch) {
        .x86_64 => 0x8664,
        .aarch64 => 0xAA64,
        .riscv64 => 0x5064,
        else => 0x14C,
    };
    return 1;
}

// Every member ends with code, this process last
pub fn TerminateJobObject(h: HANDLE, code: u32) callconv(cc) BOOL {
    const j = kern.get(Job, h, .job) orelse return 0;
    const own = threads.GetCurrentProcessId();
    job_lock.take();
    const ids = a.dupe(u32, j.members.items) catch {
        job_lock.give();
        return kern.failWith(E.NOT_ENOUGH_MEMORY);
    };
    job_lock.give();
    defer a.free(ids);
    var self = false;
    for (ids) |id| {
        if (id == own) {
            self = true;
            continue;
        }
        const p = threads.OpenProcess(0, 0, id);
        if (p != 0) {
            _ = threads.TerminateProcess(p, code);
            _ = kern.CloseHandle(p);
        }
    }
    if (self) _ = threads.TerminateProcess(kern.current_process, code);
    return 1;
}
