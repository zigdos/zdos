// KERNEL.ZDL: Win32's KERNEL32 on ZDOS's own calls.
// One copy per program: its handles are the program's.
// The table is libs/kernel/exports.def's, filled from the parts by name.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const k = zdos.kernel_api;
const Api = k.Api;

const files = @import("kernel/files.zig");
const memory = @import("kernel/memory.zig");
const threads = @import("kernel/threads.zig");
const sync = @import("kernel/sync.zig");
const text = @import("kernel/text.zig");
const clock = @import("kernel/clock.zig");
const program = @import("kernel/program.zig");
const console = @import("kernel/console.zig");
const resources = @import("kernel/resources.zig");
const unwind = @import("kernel/unwind.zig");
const locale = @import("kernel/locale.zig");
const older = @import("kernel/older.zig");
const teb = @import("kernel/teb.zig");
const apc = @import("kernel/apc.zig");
const comm = @import("kernel/comm.zig");
const pool = @import("kernel/pool.zig");
const profile = @import("kernel/profile.zig");
const avrt = @import("kernel/avrt.zig");
const process = @import("kernel/process.zig");
const ports = @import("kernel/ports.zig");
const machine = @import("kernel/machine.zig");
const procinfo = @import("kernel/procinfo.zig");
const volumes = @import("kernel/volumes.zig");
const normal = @import("kernel/normal.zig");
const fibers = @import("kernel/fibers.zig");
const vectored = @import("kernel/vectored.zig");
const psapi = @import("kernel/psapi.zig");
const dbghelp = @import("kernel/dbghelp.zig");
const ntdll = @import("kernel/ntdll.zig");

comptime {
    _ = zdos;
    zdos.win32.checkExports(Api, @embedFile("kernel/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

pub const cc = zdos.win32.cc;
pub const a = zdos.allocator;
pub const HANDLE = k.HANDLE;
pub const BOOL = k.BOOL;
pub const DWORD = k.DWORD;

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(100000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| {
        const M = for (.{ @This(), files, memory, threads, sync, text, clock, program, console, resources, unwind, locale, older, apc, comm, pool, profile, avrt, process, ports, machine, procinfo, volumes, fibers, vectored, psapi, dbghelp, ntdll, normal }) |m| {
            if (@hasDecl(m, f.name)) break m;
        } else @compileError("no " ++ f.name);
        // a function, or a pointer to one (assembly's entries):
        const d = @field(M, f.name);
        @field(t, f.name) = if (@typeInfo(@TypeOf(d)) == .pointer) d else &@field(M, f.name);
    }
    break :blk t;
};

pub fn api() *const abi.Api {
    return zdos.table();
}

// ERRORS: Windows' numbers, the calling thread's

pub const E = struct {
    pub const SUCCESS = 0;
    pub const INVALID_FUNCTION = 1;
    pub const FILE_NOT_FOUND = 2;
    pub const PATH_NOT_FOUND = 3;
    pub const TOO_MANY_OPEN_FILES = 4;
    pub const ACCESS_DENIED = 5;
    pub const INVALID_HANDLE = 6;
    pub const NOT_ENOUGH_MEMORY = 8;
    pub const INVALID_DATA = 13;
    pub const BAD_LENGTH = 24;
    pub const OUTOFMEMORY = 14;
    pub const NO_MORE_FILES = 18;
    pub const WRITE_PROTECT = 19;
    pub const GEN_FAILURE = 31;
    pub const SHARING_VIOLATION = 32;
    pub const LOCK_VIOLATION = 33;
    pub const HANDLE_EOF = 38;
    pub const NOT_SUPPORTED = 50;
    pub const FILE_EXISTS = 80;
    pub const INVALID_PARAMETER = 87;
    pub const BROKEN_PIPE = 109;
    pub const BUFFER_OVERFLOW = 111;
    pub const DISK_FULL = 112;
    pub const CALL_NOT_IMPLEMENTED = 120;
    pub const INSUFFICIENT_BUFFER = 122;
    pub const INVALID_NAME = 123;
    pub const MOD_NOT_FOUND = 126;
    pub const PROC_NOT_FOUND = 127;
    pub const DIR_NOT_EMPTY = 145;
    pub const ALREADY_EXISTS = 183;
    pub const ENVVAR_NOT_FOUND = 203;
    pub const NO_DATA = 232;
    pub const MORE_DATA = 234;
    pub const WAIT_TIMEOUT = 258;
    pub const NO_MORE_ITEMS = 259;
    pub const DIRECTORY = 267;
    pub const FILENAME_EXCED_RANGE = 206;
    pub const NOT_OWNER = 288;
    pub const OPERATION_ABORTED = 995;
    pub const IO_INCOMPLETE = 996;
    pub const IO_PENDING = 997;
    pub const NO_UNICODE_TRANSLATION = 1113;
    pub const TIMEOUT = 1460;
    pub const NOT_FOUND = 1168;
    pub const PRIVILEGE_NOT_HELD = 1314;
};

// ZDOS's last error as Windows'
pub fn winError(e: abi.ErrorCode) DWORD {
    return switch (e) {
        .none => E.SUCCESS,
        .not_found => E.FILE_NOT_FOUND,
        .path_not_found => E.PATH_NOT_FOUND,
        .already_exists => E.ALREADY_EXISTS,
        .access_denied, .is_a_directory => E.ACCESS_DENIED,
        .write_protected => E.WRITE_PROTECT,
        .disk_full => E.DISK_FULL,
        .too_many_open => E.TOO_MANY_OPEN_FILES,
        .invalid_handle => E.INVALID_HANDLE,
        .out_of_memory => E.NOT_ENOUGH_MEMORY,
        .invalid_name => E.INVALID_NAME,
        .name_too_long => E.FILENAME_EXCED_RANGE,
        .not_supported => E.NOT_SUPPORTED,
        .not_a_directory => E.DIRECTORY,
        .dir_not_empty => E.DIR_NOT_EMPTY,
        .invalid_argument => E.INVALID_PARAMETER,
        .interrupted => E.OPERATION_ABORTED,
        .timed_out => E.TIMEOUT,
        .would_block => E.LOCK_VIOLATION,
        .broken_pipe => E.BROKEN_PIPE,
        else => E.GEN_FAILURE,
    };
}

// The failed ZDOS call's error as the thread's; false (the BOOL 0)
pub fn fail() BOOL {
    setError(winError(api().programs.last_error()));
    return 0;
}

pub fn failWith(e: DWORD) BOOL {
    setError(e);
    return 0;
}

pub fn setError(e: DWORD) void {
    self().last_error = e;
}

pub fn GetLastError() callconv(cc) DWORD {
    return self().last_error;
}

pub fn SetLastError(e: DWORD) callconv(cc) void {
    self().last_error = e;
}

// LOCKS on ZDOS's futexes: 0 free, 1 taken, 2 taken with waiters

pub const Lock = struct {
    state: std.atomic.Value(u32) = .init(0),

    pub fn take(l: *Lock) void {
        if (l.state.cmpxchgStrong(0, 1, .acquire, .monotonic) == null) return;
        while (l.state.swap(2, .acquire) != 0) {
            _ = api().threads.futex_wait(&l.state.raw, 2, -1, 0xFFFFFFFF);
        }
    }

    pub fn give(l: *Lock) void {
        if (l.state.swap(0, .release) == 2) _ = api().threads.futex_wake(&l.state.raw, 1, 0xFFFFFFFF);
    }
};

// THE CALLING THREAD'S STATE: its last error, TLS and FLS slots.
// By its task id; in a C program through a key of its C runtime,
// which drops it when the thread ends.

pub const tls_slots = 1088; // Windows' TLS_MINIMUM_AVAILABLE + 1024

pub const Thread = struct {
    id: u32,
    last_error: DWORD = 0,
    teb: ?[*]u8 = null, // a Windows program's thread block (teb.zig)
    fiber: usize = 0, // the fiber it runs (fibers.zig)
    tls: [tls_slots]usize = @splat(0),
};

var threads_lock: Lock = .{};
var by_id: std.AutoHashMapUnmanaged(u32, *Thread) = .empty;
var key: ?u32 = null;
var key_tried = false;
var fallback: Thread = .{ .id = 0 }; // out of memory: shared

fn dropThread(p: ?*anyopaque) callconv(.c) void {
    const t: *Thread = @ptrCast(@alignCast(p orelse return));
    threads.ended(t);
    teb.detach(t);
    threads_lock.take();
    _ = by_id.remove(t.id);
    threads_lock.give();
    a.destroy(t);
}

pub fn self() *Thread {
    const id = api().tasks.id();
    if (zdos.runtime) |rt| {
        if (!key_tried) {
            threads_lock.take();
            if (!key_tried) {
                var kk: u32 = 0;
                if (rt.key_create(&kk, &dropThread) == 0) key = kk;
                key_tried = true;
            }
            threads_lock.give();
        }
        if (key) |kk| if (rt.get_specific(kk)) |p| {
            const t: *Thread = @ptrCast(@alignCast(p));
            if (t.id == id) return t;
        };
    }
    threads_lock.take();
    defer threads_lock.give();
    if (by_id.get(id)) |t| return t;
    const t = a.create(Thread) catch return &fallback;
    t.* = .{ .id = id };
    by_id.put(a, id, t) catch {
        a.destroy(t);
        return &fallback;
    };
    if (zdos.runtime) |rt| if (key) |kk| {
        _ = rt.set_specific(kk, t);
    };
    return t;
}

// A thread of KERNEL's own ended: its state goes (no key: by id)
pub fn forget(id: u32) void {
    threads_lock.take();
    const t = by_id.fetchRemove(id);
    threads_lock.give();
    if (t) |kv| if (key == null) {
        teb.detach(kv.value);
        a.destroy(kv.value);
    };
}

// HANDLES: multiples of 4 (Windows'), into a table of objects; the
// pseudo-handles of the process (-1) and the thread (-2) aside

pub const Kind = enum { file, find, event, mutex, semaphore, thread, process, mapping, snapshot, change, port, timer, job, volume, key };

pub const Object = struct {
    kind: Kind,
    refs: u32 = 1,
    name: ?[]u8 = null, // named events, mutexes, semaphores, mappings
    data: *anyopaque,
    close: *const fn (*anyopaque) void,
};

pub const current_process: HANDLE = std.math.maxInt(usize); // -1
pub const current_thread: HANDLE = std.math.maxInt(usize) - 1; // -2
pub const invalid = k.INVALID_HANDLE_VALUE;

var table_lock: Lock = .{};
var objects: std.ArrayListUnmanaged(?*Object) = .empty;

pub fn newHandle(kind: Kind, data: *anyopaque, close: *const fn (*anyopaque) void) HANDLE {
    const o = a.create(Object) catch {
        close(data);
        setError(E.NOT_ENOUGH_MEMORY);
        return 0;
    };
    o.* = .{ .kind = kind, .data = data, .close = close };
    table_lock.take();
    defer table_lock.give();
    for (objects.items, 0..) |slot, i| if (slot == null) {
        objects.items[i] = o;
        return (i + 1) * 4;
    };
    objects.append(a, o) catch {
        a.destroy(o);
        close(data);
        setError(E.NOT_ENOUGH_MEMORY);
        return 0;
    };
    return objects.items.len * 4;
}

fn slotOf(h: HANDLE) ?usize {
    if (h == 0 or h % 4 != 0 or h >= current_thread) return null;
    const i = h / 4 - 1;
    return if (i < objects.items.len) i else null;
}

// The object behind h if it is of that kind (null: ERROR_INVALID_HANDLE)
pub fn get(comptime T: type, h: HANDLE, kind: Kind) ?*T {
    table_lock.take();
    defer table_lock.give();
    const i = slotOf(h) orelse {
        setError(E.INVALID_HANDLE);
        return null;
    };
    const o = objects.items[i] orelse {
        setError(E.INVALID_HANDLE);
        return null;
    };
    if (o.kind != kind) {
        setError(E.INVALID_HANDLE);
        return null;
    }
    return @ptrCast(@alignCast(o.data));
}

// The handles open (GetProcessHandleCount)
pub fn handleCount() u32 {
    table_lock.take();
    defer table_lock.give();
    var n: u32 = 0;
    for (objects.items) |slot| n += @intFromBool(slot != null);
    return n;
}

pub fn objectOf(h: HANDLE) ?*Object {
    table_lock.take();
    defer table_lock.give();
    const i = slotOf(h) orelse return null;
    return objects.items[i];
}

// A named object of that kind, another handle for it (refs + 1)
pub fn findNamed(kind: Kind, name: []const u8) ?HANDLE {
    table_lock.take();
    var found: ?*Object = null;
    for (objects.items) |slot| if (slot) |o| {
        if (o.kind == kind and o.name != null and std.ascii.eqlIgnoreCase(o.name.?, name)) {
            found = o;
            break;
        }
    };
    if (found) |o| o.refs += 1;
    table_lock.give();
    const o = found orelse return null;
    return share(o);
}

pub fn nameObject(h: HANDLE, name: []const u8) void {
    const o = objectOf(h) orelse return;
    o.name = a.dupe(u8, name) catch null;
}

// One more handle for an object (DuplicateHandle, named objects)
fn share(o: *Object) HANDLE {
    table_lock.take();
    defer table_lock.give();
    for (objects.items, 0..) |slot, i| if (slot == null) {
        objects.items[i] = o;
        return (i + 1) * 4;
    };
    objects.append(a, o) catch {
        o.refs -= 1;
        setError(E.NOT_ENOUGH_MEMORY);
        return 0;
    };
    return objects.items.len * 4;
}

pub fn CloseHandle(h: HANDLE) callconv(cc) BOOL {
    if (h == current_process or h == current_thread) return 1;
    if (files.isStd(h)) return 1;
    table_lock.take();
    const i = slotOf(h) orelse {
        table_lock.give();
        return failWith(E.INVALID_HANDLE);
    };
    const o = objects.items[i] orelse {
        table_lock.give();
        return failWith(E.INVALID_HANDLE);
    };
    objects.items[i] = null;
    o.refs -= 1;
    const last = o.refs == 0;
    table_lock.give();
    if (o.kind == .file) {
        apc.closing(h); // a folder's watches
        ntdll.closing(h); // its listing
    }
    if (last) {
        o.close(o.data);
        if (o.name) |n| a.free(n);
        a.destroy(o);
    }
    return 1;
}

pub fn DuplicateHandle(sp: HANDLE, h: HANDLE, tp: HANDLE, out: *HANDLE, _: DWORD, _: BOOL, options: DWORD) callconv(cc) BOOL {
    if (sp != current_process or tp != current_process) return failWith(E.NOT_SUPPORTED);
    if (h == current_process or h == current_thread or files.isStd(h)) {
        out.* = if (h == current_thread) threads.realCurrent() else h;
        return 1;
    }
    const o = objectOf(h) orelse return failWith(E.INVALID_HANDLE);
    table_lock.take();
    o.refs += 1;
    table_lock.give();
    out.* = share(o);
    if (out.* == 0) return 0;
    if (options & 1 != 0) _ = CloseHandle(h); // DUPLICATE_CLOSE_SOURCE
    return 1;
}

// FORMATMESSAGE: the system's messages for the common errors, or a string;
// inserts (%1 ...) from FORMAT_MESSAGE_ARGUMENT_ARRAY's array (a C
// va_list isn't readable here: without it they stay as written)

const FROM_STRING: DWORD = 0x400;
const FROM_SYSTEM: DWORD = 0x1000;
const ALLOCATE_BUFFER: DWORD = 0x100;
const IGNORE_INSERTS: DWORD = 0x200;
const ARGUMENT_ARRAY: DWORD = 0x2000;

fn systemMessage(code: DWORD) ?[]const u8 {
    return switch (code) {
        0 => "The operation completed successfully.",
        1 => "Incorrect function.",
        2 => "The system cannot find the file specified.",
        3 => "The system cannot find the path specified.",
        4 => "The system cannot open the file.",
        5 => "Access is denied.",
        6 => "The handle is invalid.",
        8, 14 => "Not enough memory resources are available to process this command.",
        13 => "The data is invalid.",
        15 => "The system cannot find the drive specified.",
        16 => "The directory cannot be removed.",
        17 => "The system cannot move the file to a different disk drive.",
        18 => "There are no more files.",
        19 => "The media is write protected.",
        21 => "The device is not ready.",
        23 => "Data error (cyclic redundancy check).",
        31 => "A device attached to the system is not functioning.",
        32 => "The process cannot access the file because it is being used by another process.",
        33 => "The process cannot access the file because another process has locked a portion of the file.",
        38 => "Reached the end of the file.",
        39, 112 => "There is not enough space on the disk.",
        50 => "The request is not supported.",
        80 => "The file exists.",
        87 => "The parameter is incorrect.",
        109 => "The pipe has been ended.",
        120 => "This function is not supported on this system.",
        122 => "The data area passed to a system call is too small.",
        123 => "The filename, directory name, or volume label syntax is incorrect.",
        126 => "The specified module could not be found.",
        127 => "The specified procedure could not be found.",
        145 => "The directory is not empty.",
        183 => "Cannot create a file when that file already exists.",
        203 => "The system could not find the environment option that was entered.",
        206 => "The filename or extension is too long.",
        234 => "More data is available.",
        258 => "The wait operation timed out.",
        259 => "No more data is available.",
        267 => "The directory name is invalid.",
        995 => "The I/O operation has been aborted because of either a thread exit or an application request.",
        1113 => "No mapping for the Unicode character exists in the target multi-byte code page.",
        1460 => "This operation returned because the timeout period expired.",
        else => null,
    };
}

fn formatInto(flags: DWORD, source: ?*const anyopaque, code: DWORD, wide: bool, args: ?*anyopaque, out: *std.ArrayListUnmanaged(u8)) bool {
    var src_buf: [2048]u8 = undefined;
    var src: []const u8 = undefined;
    if (flags & FROM_STRING != 0) {
        const p = source orelse return false;
        src = if (wide) zdos.win32.fromWide(@ptrCast(@alignCast(p)), -1, &src_buf) else std.mem.span(@as([*:0]const u8, @ptrCast(p)));
    } else if (flags & FROM_SYSTEM != 0) {
        const m = systemMessage(code) orelse {
            setError(317); // ERROR_MR_MID_NOT_FOUND
            return false;
        };
        src = std.fmt.bufPrint(&src_buf, "{s}\r\n", .{m}) catch return false;
    } else {
        setError(E.INVALID_PARAMETER);
        return false;
    }
    const array: ?[*]const usize = if (flags & ARGUMENT_ARRAY != 0 and flags & IGNORE_INSERTS == 0) @ptrCast(@alignCast(args)) else null;
    var i: usize = 0;
    while (i < src.len) : (i += 1) {
        const c = src[i];
        if (c != '%' or i + 1 >= src.len) {
            out.append(a, c) catch return false;
            continue;
        }
        const n = src[i + 1];
        if (n >= '1' and n <= '9') {
            var end = i + 2;
            while (end < src.len and std.ascii.isDigit(src[end])) end += 1;
            const index = std.fmt.parseInt(usize, src[i + 1 .. end], 10) catch 1;
            // a printf format after it (%1!d!): numbers; else a string:
            var fmt: []const u8 = "s";
            var after = end;
            if (end < src.len and src[end] == '!') if (std.mem.indexOfScalarPos(u8, src, end + 1, '!')) |close| {
                fmt = src[end + 1 .. close];
                after = close + 1;
            };
            if (array) |arr| {
                const v = arr[index - 1];
                if (std.mem.indexOfAny(u8, fmt, "duxXi") != null) {
                    var nb: [24]u8 = undefined;
                    const hex = std.mem.indexOfAny(u8, fmt, "xX") != null;
                    const txt = if (hex) std.fmt.bufPrint(&nb, "{x}", .{v}) catch "" else std.fmt.bufPrint(&nb, "{d}", .{@as(isize, @bitCast(v))}) catch "";
                    out.appendSlice(a, txt) catch return false;
                } else if (v != 0) {
                    var sb: [1024]u8 = undefined;
                    const s = if (wide and !std.mem.eql(u8, fmt, "S")) zdos.win32.fromWide(@ptrFromInt(v), -1, &sb) else std.mem.span(@as([*:0]const u8, @ptrFromInt(v)));
                    out.appendSlice(a, s) catch return false;
                }
            } else out.appendSlice(a, src[i..after]) catch return false;
            i = after - 1;
            continue;
        }
        // %n a line break, %% %, %. %! themselves, %0 the end:
        switch (n) {
            'n' => out.appendSlice(a, "\r\n") catch return false,
            '0' => return true,
            else => out.append(a, n) catch return false,
        }
        i += 1;
    }
    return true;
}

pub fn FormatMessageW(flags: DWORD, source: ?*anyopaque, code: DWORD, _: DWORD, buf: ?[*]u16, cap: DWORD, args: ?*anyopaque) callconv(cc) DWORD {
    var s: std.ArrayListUnmanaged(u8) = .empty;
    defer s.deinit(a);
    if (!formatInto(flags, source, code, true, args, &s)) return 0;
    const n = wideLen(s.items);
    if (flags & ALLOCATE_BUFFER != 0) {
        const p = memory.alloc((@max(n, cap) + 1) * 2, false) orelse return 0;
        const w: [*]u16 = @ptrCast(@alignCast(p));
        _ = zdos.win32.toWide(s.items, w[0 .. n + 1]);
        @as(*?[*]u16, @ptrCast(@alignCast(buf orelse return 0))).* = w;
        return @intCast(n);
    }
    if (buf == null or n + 1 > cap) {
        setError(E.INSUFFICIENT_BUFFER);
        return 0;
    }
    return @intCast(zdos.win32.toWide(s.items, buf.?[0..cap]));
}

pub fn FormatMessageA(flags: DWORD, source: ?*anyopaque, code: DWORD, _: DWORD, buf: ?[*]u8, cap: DWORD, args: ?*anyopaque) callconv(cc) DWORD {
    var s: std.ArrayListUnmanaged(u8) = .empty;
    defer s.deinit(a);
    if (!formatInto(flags, source, code, false, args, &s)) return 0;
    const n = s.items.len;
    if (flags & ALLOCATE_BUFFER != 0) {
        const p = memory.alloc(@max(n, cap) + 1, false) orelse return 0;
        const out: [*]u8 = @ptrCast(p);
        @memcpy(out[0..n], s.items);
        out[n] = 0;
        @as(*?[*]u8, @ptrCast(@alignCast(buf orelse return 0))).* = out;
        return @intCast(n);
    }
    if (buf == null or n + 1 > cap) {
        setError(E.INSUFFICIENT_BUFFER);
        return 0;
    }
    @memcpy(buf.?[0..n], s.items);
    buf.?[n] = 0;
    return @intCast(n);
}

var error_mode: u32 = 0;

pub fn SetErrorMode(mode: u32) callconv(cc) u32 {
    const old = error_mode;
    error_mode = mode;
    return old;
}

pub fn GetErrorMode() callconv(cc) u32 {
    return error_mode;
}

// TEXT AT THE EDGES: Windows' UTF-16 and "ANSI" (UTF-8 here) to
// ZDOS's UTF-8, and back

pub const max_path = 1024; // bytes of a UTF-8 path

// A path from a W function, '/' as '\', Win32's \\?\ prefix gone
pub fn pathW(p: ?[*:0]const u16, buf: []u8) ?[]const u8 {
    const s = p orelse return null;
    var path = zdos.win32.fromWide(s, -1, buf);
    return cleanPath(path[0..path.len]);
}

pub fn pathA(p: ?[*:0]const u8, buf: []u8) ?[]const u8 {
    const s = std.mem.span(p orelse return null);
    const n = @min(s.len, buf.len);
    @memcpy(buf[0..n], s[0..n]);
    return cleanPath(buf[0..n]);
}

fn cleanPath(path: []u8) []u8 {
    for (path) |*c| if (c.* == '/') {
        c.* = '\\';
    };
    if (std.mem.startsWith(u8, path, "\\\\?\\") or std.mem.startsWith(u8, path, "\\\\.\\")) return path[4..];
    // NT's names (NTDLL's callers), \??\C:\... and \DosDevices\C:\...:
    if (std.mem.startsWith(u8, path, "\\??\\")) return path[4..];
    if (std.ascii.startsWithIgnoreCase(path, "\\DosDevices\\")) return path[12..];
    return path;
}

// UTF-8 into a W buffer of cap characters: the length without the 0;
// too small: the length needed with it, ERROR_INSUFFICIENT_BUFFER (Windows')
pub fn outW(s: []const u8, out: ?[*]u16, cap: u32) u32 {
    const need = wideLen(s);
    if (out == null or need + 1 > cap) {
        setError(E.INSUFFICIENT_BUFFER);
        return @intCast(need + 1);
    }
    _ = zdos.win32.toWide(s, out.?[0 .. need + 1]);
    return @intCast(need);
}

pub fn outA(s: []const u8, out: ?[*]u8, cap: u32) u32 {
    if (out == null or s.len + 1 > cap) {
        setError(E.INSUFFICIENT_BUFFER);
        return @intCast(s.len + 1);
    }
    @memcpy(out.?[0..s.len], s);
    out.?[s.len] = 0;
    return @intCast(s.len);
}

// UTF-16 units UTF-8 s makes
pub fn wideLen(s: []const u8) usize {
    var n: usize = 0;
    var it = std.unicode.Utf8View.initUnchecked(s).iterator();
    while (it.nextCodepoint()) |cp| n += if (cp >= 0x10000) 2 else 1;
    return n;
}

pub fn spanW(p: ?[*:0]const u16) []const u16 {
    return std.mem.span(p orelse return &.{});
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
