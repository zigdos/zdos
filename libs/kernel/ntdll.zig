// NTDLL: NT's calls beside Win32's, on KERNEL's own.
// Files by NT names (\??\C:\...).
// Registry keys by theirs: \Registry\Machine for ADVAPI's HKLM,
// \Registry\User\<SID> for HKCU.
// What the system and objects tell; statuses for Windows' errors.
// No object directories to list.
const std = @import("std");
const builtin = @import("builtin");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const files = @import("files.zig");
const memory = @import("memory.zig");
const program = @import("program.zig");
const threads = @import("threads.zig");
const sync = @import("sync.zig");
const clock = @import("clock.zig");
const psapi = @import("psapi.zig");
const teb = @import("teb.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const PV = ?*anyopaque;
const CW = ?[*:0]const u16;

const ptr = @sizeOf(usize);

// STATUSES

const S = struct {
    const SUCCESS: u32 = 0;
    const PENDING: u32 = 0x103;
    const BUFFER_OVERFLOW: u32 = 0x80000005;
    const NO_MORE_FILES: u32 = 0x80000006;
    const NO_MORE_ENTRIES: u32 = 0x8000001A;
    const UNSUCCESSFUL: u32 = 0xC0000001;
    const NOT_IMPLEMENTED: u32 = 0xC0000002;
    const INVALID_INFO_CLASS: u32 = 0xC0000003;
    const INFO_LENGTH_MISMATCH: u32 = 0xC0000004;
    const ACCESS_VIOLATION: u32 = 0xC0000005;
    const INVALID_HANDLE: u32 = 0xC0000008;
    const INVALID_PARAMETER: u32 = 0xC000000D;
    const NO_SUCH_FILE: u32 = 0xC000000F;
    const INVALID_DEVICE_REQUEST: u32 = 0xC0000010;
    const END_OF_FILE: u32 = 0xC0000011;
    const NO_MEMORY: u32 = 0xC0000017;
    const ACCESS_DENIED: u32 = 0xC0000022;
    const BUFFER_TOO_SMALL: u32 = 0xC0000023;
    const OBJECT_TYPE_MISMATCH: u32 = 0xC0000024;
    const OBJECT_NAME_INVALID: u32 = 0xC0000033;
    const OBJECT_NAME_NOT_FOUND: u32 = 0xC0000034;
    const OBJECT_NAME_COLLISION: u32 = 0xC0000035;
    const OBJECT_PATH_NOT_FOUND: u32 = 0xC000003A;
    const SHARING_VIOLATION: u32 = 0xC0000043;
    const PRIVILEGE_NOT_HELD: u32 = 0xC0000061;
    const DISK_FULL: u32 = 0xC000007F;
    const INSUFFICIENT_RESOURCES: u32 = 0xC000009A;
    const FILE_IS_A_DIRECTORY: u32 = 0xC00000BA;
    const NOT_SUPPORTED: u32 = 0xC00000BB;
    const DIRECTORY_NOT_EMPTY: u32 = 0xC0000101;
    const NOT_A_DIRECTORY: u32 = 0xC0000103;
    const CANCELLED: u32 = 0xC0000120;
    const DLL_NOT_FOUND: u32 = 0xC0000135;
    const ENTRYPOINT_NOT_FOUND: u32 = 0xC0000139;
    const PIPE_BROKEN: u32 = 0xC000014B;
    const NOT_FOUND: u32 = 0xC0000225;
    const TIMEOUT: u32 = 0x102;
};

const Pair = struct { s: u32, e: u32 };
const pairs = [_]Pair{
    .{ .s = S.SUCCESS, .e = 0 },
    .{ .s = S.PENDING, .e = E.IO_PENDING },
    .{ .s = S.TIMEOUT, .e = E.WAIT_TIMEOUT },
    .{ .s = S.BUFFER_OVERFLOW, .e = E.MORE_DATA },
    .{ .s = S.NO_MORE_FILES, .e = E.NO_MORE_FILES },
    .{ .s = S.NO_MORE_ENTRIES, .e = E.NO_MORE_ITEMS },
    .{ .s = S.UNSUCCESSFUL, .e = E.GEN_FAILURE },
    .{ .s = S.NOT_IMPLEMENTED, .e = E.INVALID_FUNCTION },
    .{ .s = S.INVALID_INFO_CLASS, .e = E.INVALID_PARAMETER },
    .{ .s = S.INFO_LENGTH_MISMATCH, .e = E.BAD_LENGTH },
    .{ .s = S.ACCESS_VIOLATION, .e = 998 }, // ERROR_NOACCESS
    .{ .s = S.INVALID_HANDLE, .e = E.INVALID_HANDLE },
    .{ .s = S.INVALID_PARAMETER, .e = E.INVALID_PARAMETER },
    .{ .s = S.NO_SUCH_FILE, .e = E.FILE_NOT_FOUND },
    .{ .s = S.INVALID_DEVICE_REQUEST, .e = E.INVALID_FUNCTION },
    .{ .s = S.END_OF_FILE, .e = E.HANDLE_EOF },
    .{ .s = S.NO_MEMORY, .e = E.NOT_ENOUGH_MEMORY },
    .{ .s = S.ACCESS_DENIED, .e = E.ACCESS_DENIED },
    .{ .s = S.BUFFER_TOO_SMALL, .e = E.INSUFFICIENT_BUFFER },
    .{ .s = S.OBJECT_TYPE_MISMATCH, .e = E.INVALID_HANDLE },
    .{ .s = S.OBJECT_NAME_INVALID, .e = E.INVALID_NAME },
    .{ .s = S.OBJECT_NAME_NOT_FOUND, .e = E.FILE_NOT_FOUND },
    .{ .s = S.OBJECT_NAME_COLLISION, .e = E.ALREADY_EXISTS },
    .{ .s = S.OBJECT_PATH_NOT_FOUND, .e = E.PATH_NOT_FOUND },
    .{ .s = S.SHARING_VIOLATION, .e = E.SHARING_VIOLATION },
    .{ .s = S.PRIVILEGE_NOT_HELD, .e = E.PRIVILEGE_NOT_HELD },
    .{ .s = S.DISK_FULL, .e = E.DISK_FULL },
    .{ .s = S.INSUFFICIENT_RESOURCES, .e = 1450 }, // ERROR_NO_SYSTEM_RESOURCES
    .{ .s = S.FILE_IS_A_DIRECTORY, .e = E.ACCESS_DENIED },
    .{ .s = S.NOT_SUPPORTED, .e = E.NOT_SUPPORTED },
    .{ .s = S.DIRECTORY_NOT_EMPTY, .e = E.DIR_NOT_EMPTY },
    .{ .s = S.NOT_A_DIRECTORY, .e = E.DIRECTORY },
    .{ .s = S.CANCELLED, .e = E.OPERATION_ABORTED },
    .{ .s = S.DLL_NOT_FOUND, .e = E.MOD_NOT_FOUND },
    .{ .s = S.ENTRYPOINT_NOT_FOUND, .e = E.PROC_NOT_FOUND },
    .{ .s = S.PIPE_BROKEN, .e = E.BROKEN_PIPE },
    .{ .s = S.NOT_FOUND, .e = E.NOT_FOUND },
};

pub fn RtlNtStatusToDosError(status: u32) callconv(cc) DWORD {
    for (pairs) |p| if (p.s == status) return p.e;
    // HRESULT_FROM_WIN32's, and NT's Win32 facility:
    if (status & 0xFFFF0000 == 0x80070000 or status & 0xFFFF0000 == 0xC0070000) return status & 0xFFFF;
    return 317; // ERROR_MR_MID_NOT_FOUND
}

fn statusOf(e: DWORD) u32 {
    for (pairs) |p| if (p.e == e) return p.s;
    return if (e == 0) 0 else 0xC0070000 | (e & 0xFFFF);
}

// The calling thread's last error, as a status
pub fn RtlGetLastNtStatus() callconv(cc) u32 {
    return statusOf(kern.self().last_error);
}

// A Win32 call's result as a status (its error)
fn result(ok: bool) u32 {
    return if (ok) S.SUCCESS else statusOf(kern.self().last_error);
}

// VERSIONS: Windows' own, not the one shown to old programs
pub fn RtlGetVersion(out: ?*k.OSVERSIONINFOEXW) callconv(cc) u32 {
    const o = out orelse return S.INVALID_PARAMETER;
    if (o.dwOSVersionInfoSize != 276 and o.dwOSVersionInfoSize != 284) return S.INVALID_PARAMETER;
    return result(program.GetVersionExW(o) != 0);
}

// STRINGS

pub const UNICODE_STRING = k.UNICODE_STRING;

pub fn RtlInitUnicodeString(us: ?*UNICODE_STRING, src: CW) callconv(cc) void {
    const u = us orelse return;
    const s = src orelse {
        u.* = .{ .len = 0, .max = 0, .buf = null };
        return;
    };
    const n: u16 = @intCast(@min(zdos.win32.wideLen(s) * 2, 0xFFFC));
    u.* = .{ .len = n, .max = n + 2, .buf = @constCast(@ptrCast(s)) };
}

pub fn RtlFreeUnicodeString(us: ?*UNICODE_STRING) callconv(cc) void {
    const u = us orelse return;
    if (u.buf) |b| memory.free(@ptrCast(b));
    u.* = .{ .len = 0, .max = 0, .buf = null };
}

// A string made for the caller (freed by RtlFreeUnicodeString)
fn newString(s: []const u8, out: *UNICODE_STRING) u32 {
    const n = kern.wideLen(s);
    const p: [*]u16 = @ptrCast(@alignCast(memory.alloc((n + 1) * 2, false) orelse return S.NO_MEMORY));
    _ = zdos.win32.toWide(s, p[0 .. n + 1]);
    out.* = .{ .len = @intCast(n * 2), .max = @intCast(n * 2 + 2), .buf = p };
    return S.SUCCESS;
}

// The user's SID (ADVAPI's one user)
const user_sid = "S-1-5-21-0-0-0-1000";

pub fn RtlFormatCurrentUserKeyPath(out: ?*UNICODE_STRING) callconv(cc) u32 {
    return newString("\\REGISTRY\\USER\\" ++ user_sid, out orelse return S.INVALID_PARAMETER);
}

// SIDS: revision, count, authority (6 bytes), the subauthorities

pub fn RtlInitializeSid(sid: PV, auth: ?*const [6]u8, count: u8) callconv(cc) u32 {
    const s: [*]u8 = @ptrCast(sid orelse return S.INVALID_PARAMETER);
    const au = auth orelse return S.INVALID_PARAMETER;
    if (count > 15) return S.INVALID_PARAMETER;
    s[0] = 1;
    s[1] = count;
    @memcpy(s[2..8], au);
    return S.SUCCESS;
}

pub fn RtlSubAuthoritySid(sid: PV, i: u32) callconv(cc) ?*u32 {
    const s: [*]u8 = @ptrCast(sid orelse return null);
    return @ptrCast(@alignCast(s + 8 + 4 * @as(usize, i)));
}

pub fn RtlEqualSid(x: PV, y: PV) callconv(cc) u8 {
    const p: [*]const u8 = @ptrCast(x orelse return 0);
    const q: [*]const u8 = @ptrCast(y orelse return 0);
    if (p[0] != q[0] or p[1] != q[1]) return 0;
    const n = 8 + 4 * @as(usize, @min(p[1], 15));
    return @intFromBool(std.mem.eql(u8, p[0..n], q[0..n]));
}

// HANDLES AND OBJECTS

pub fn NtClose(h: HANDLE) callconv(cc) u32 {
    return if (kern.CloseHandle(h) != 0) S.SUCCESS else S.INVALID_HANDLE;
}

pub const OBJECT_ATTRIBUTES = k.OBJECT_ATTRIBUTES;
pub const IO_STATUS_BLOCK = k.IO_STATUS_BLOCK;

fn done(io: ?*IO_STATUS_BLOCK, status: u32, info: usize) u32 {
    if (io) |b| b.* = .{ .status = status, .info = info };
    return status;
}

// The object's name as UTF-8 (after its root's path, a root given)
fn nameOf(oa: ?*const OBJECT_ATTRIBUTES, buf: []u8) ?[]const u8 {
    const o = oa orelse return null;
    const us = o.name orelse return null;
    const units = us.len / 2;
    var at: usize = 0;
    if (o.root != 0) {
        if (files.fileOf(o.root)) |f| {
            if (f.path.len + 1 >= buf.len) return null;
            @memcpy(buf[0..f.path.len], f.path);
            at = f.path.len;
            if (units > 0 and at > 0 and buf[at - 1] != '\\') {
                buf[at] = '\\';
                at += 1;
            }
        } else return null;
    }
    const b = us.buf orelse return buf[0..at];
    const s = zdos.win32.fromWide(b, @intCast(units), buf[at..]);
    return buf[0 .. at + s.len];
}

// FILES BY NT NAMES

const FILE_DIRECTORY_FILE: u32 = 0x1;
const FILE_NON_DIRECTORY_FILE: u32 = 0x40;
const FILE_DELETE_ON_CLOSE: u32 = 0x1000;
const FILE_FLAG_BACKUP_SEMANTICS: u32 = 0x02000000;
const FILE_FLAG_DELETE_ON_CLOSE: u32 = 0x04000000;

// NT's access (FILE_READ_DATA ... and GENERIC_*) as Win32's GENERIC_*
fn access(x: u32) u32 {
    var r: u32 = x & 0xF0000000;
    // reading:
    if (x & (0x1 | 0x8 | 0x80 | 0x80000000 | 0x10000000) != 0) r |= 0x80000000;
    // writing:
    if (x & (0x2 | 0x4 | 0x10 | 0x100 | 0x40000000 | 0x10000000 | 0x10000) != 0) r |= 0x40000000;
    return r;
}

pub fn NtCreateFile(out: ?*HANDLE, want: u32, oa: ?*const OBJECT_ATTRIBUTES, io: ?*IO_STATUS_BLOCK, _: ?*const i64, attrs: u32, share: u32, disposition: u32, options: u32, _: PV, _: u32) callconv(cc) u32 {
    const o = out orelse return S.INVALID_PARAMETER;
    o.* = 0;
    var nb: [kern.max_path]u8 = undefined;
    const name = nameOf(oa, &nb) orelse return done(io, S.OBJECT_NAME_INVALID, 0);
    var w: [kern.max_path]u16 = undefined;
    _ = zdos.win32.toWide(name, &w);
    // SUPERSEDE, OPEN, CREATE, OPEN_IF, OVERWRITE, OVERWRITE_IF:
    const win = [6]u32{ 2, 3, 1, 4, 5, 2 };
    if (disposition > 5) return done(io, S.INVALID_PARAMETER, 0);
    var flags = attrs & 0xFFFF;
    if (options & FILE_DIRECTORY_FILE != 0) {
        flags |= FILE_FLAG_BACKUP_SEMANTICS;
        // a folder made where asked:
        if (disposition == 2 or disposition == 3) {
            const made = files.CreateDirectoryW(@ptrCast(&w), null) != 0;
            if (!made and (disposition == 2 or kern.self().last_error != E.ALREADY_EXISTS)) return done(io, result(false), 0);
        }
    }
    if (options & FILE_DELETE_ON_CLOSE != 0) flags |= FILE_FLAG_DELETE_ON_CLOSE;
    kern.setError(0);
    const dir_disp: u32 = if (options & FILE_DIRECTORY_FILE != 0) 3 else win[disposition];
    const h = files.CreateFileW(@ptrCast(&w), access(want), share, null, dir_disp, flags, 0);
    if (h == kern.invalid) return done(io, result(false), 0);
    const existed = kern.self().last_error == E.ALREADY_EXISTS;
    // FILE_SUPERSEDED 0, FILE_OPENED 1, FILE_CREATED 2, FILE_OVERWRITTEN 3:
    const info: usize = switch (disposition) {
        1 => 1,
        2 => 2,
        3 => if (existed) 1 else 2,
        4 => 3,
        else => if (existed) 3 else 2,
    };
    o.* = h;
    return done(io, S.SUCCESS, info);
}

pub fn NtOpenFile(out: ?*HANDLE, want: u32, oa: ?*const OBJECT_ATTRIBUTES, io: ?*IO_STATUS_BLOCK, share: u32, options: u32) callconv(cc) u32 {
    return NtCreateFile(out, want, oa, io, null, 0, share, 1, options, null, 0);
}

fn rw(h: HANDLE, event: HANDLE, io: ?*IO_STATUS_BLOCK, buf: PV, len: u32, offset: ?*const i64, write: bool) u32 {
    var ov: k.OVERLAPPED = .{ .Internal = 0, .InternalHigh = 0, .Offset = 0, .OffsetHigh = 0, .hEvent = 0 };
    const at: ?*k.OVERLAPPED = if (offset) |p| blk: {
        // FILE_USE_FILE_POINTER_POSITION: the file's own place:
        if (p.* == -2) break :blk null;
        const v: u64 = @bitCast(p.*);
        ov.Offset = @truncate(v);
        ov.OffsetHigh = @truncate(v >> 32);
        break :blk &ov;
    } else null;
    var n: DWORD = 0;
    const ok = if (write) files.WriteFile(h, buf, len, &n, at) != 0 else files.ReadFile(h, buf, len, &n, at) != 0;
    if (event != 0) _ = sync.SetEvent(event);
    if (!ok) return done(io, result(false), n);
    if (!write and n == 0 and len > 0) return done(io, S.END_OF_FILE, 0);
    return done(io, S.SUCCESS, n);
}

pub fn NtReadFile(h: HANDLE, event: HANDLE, _: PV, _: PV, io: ?*IO_STATUS_BLOCK, buf: PV, len: u32, offset: ?*const i64, _: ?*const u32) callconv(cc) u32 {
    return rw(h, event, io, buf, len, offset, false);
}

pub fn NtWriteFile(h: HANDLE, event: HANDLE, _: PV, _: PV, io: ?*IO_STATUS_BLOCK, buf: PV, len: u32, offset: ?*const i64, _: ?*const u32) callconv(cc) u32 {
    return rw(h, event, io, buf, len, offset, true);
}

pub fn NtDeviceIoControlFile(h: HANDLE, event: HANDLE, _: PV, _: PV, io: ?*IO_STATUS_BLOCK, code: u32, in: PV, in_len: u32, out: PV, out_len: u32) callconv(cc) u32 {
    var n: DWORD = 0;
    const ok = files.DeviceIoControl(h, code, in, in_len, out, out_len, &n, null) != 0;
    if (event != 0) _ = sync.SetEvent(event);
    return done(io, result(ok), n);
}

// Nothing is ever pending
pub fn NtCancelIoFileEx(h: HANDLE, _: ?*IO_STATUS_BLOCK, io: ?*IO_STATUS_BLOCK) callconv(cc) u32 {
    _ = files.fileOf(h) orelse return S.INVALID_HANDLE;
    return done(io, S.NOT_FOUND, 0);
}

pub fn NtCreateNamedPipeFile(out: ?*HANDLE, _: u32, _: ?*const OBJECT_ATTRIBUTES, io: ?*IO_STATUS_BLOCK, _: u32, _: u32, _: u32, _: u32, _: u32, _: u32, _: u32, _: u32, _: u32, _: ?*const i64) callconv(cc) u32 {
    if (out) |o| o.* = 0;
    return done(io, S.NOT_SUPPORTED, 0);
}

// FILE_INFORMATION_CLASS as FILE_INFO_BY_HANDLE_CLASS where their
// records are one: basic, standard, name, attribute tag
fn byHandleClass(c: u32) ?u32 {
    return switch (c) {
        4 => 0,
        5 => 1,
        9 => 2,
        35 => 9,
        else => null,
    };
}

pub fn NtQueryInformationFile(h: HANDLE, io: ?*IO_STATUS_BLOCK, out: PV, len: u32, class: u32) callconv(cc) u32 {
    const f = files.fileOf(h) orelse return done(io, S.INVALID_HANDLE, 0);
    const o: [*]u8 = @ptrCast(out orelse return done(io, S.INVALID_PARAMETER, 0));
    if (class == 14) { // FilePositionInformation
        if (len < 8) return done(io, S.INFO_LENGTH_MISMATCH, 0);
        std.mem.writeInt(u64, o[0..8], f.pos, .little);
        return done(io, S.SUCCESS, 8);
    }
    if (class == 16) { // FileModeInformation
        if (len < 4) return done(io, S.INFO_LENGTH_MISMATCH, 0);
        // FILE_SYNCHRONOUS_IO_NONALERT:
        std.mem.writeInt(u32, o[0..4], 0x20, .little);
        return done(io, S.SUCCESS, 4);
    }
    const c = byHandleClass(class) orelse return done(io, S.INVALID_INFO_CLASS, 0);
    if (files.GetFileInformationByHandleEx(h, c, out, len) == 0) {
        const e = kern.self().last_error;
        return done(io, if (e == E.MORE_DATA) S.BUFFER_OVERFLOW else if (e == E.BAD_LENGTH or e == E.INSUFFICIENT_BUFFER) S.INFO_LENGTH_MISMATCH else statusOf(e), 0);
    }
    const n: usize = switch (class) {
        4 => 40,
        5 => 24,
        35 => 8,
        else => 4 + std.mem.readInt(u32, o[0..4], .little),
    };
    return done(io, S.SUCCESS, n);
}

pub fn NtSetInformationFile(h: HANDLE, io: ?*IO_STATUS_BLOCK, in: PV, len: u32, class: u32) callconv(cc) u32 {
    const f = files.fileOf(h) orelse return done(io, S.INVALID_HANDLE, 0);
    const p: [*]const u8 = @ptrCast(in orelse return done(io, S.INVALID_PARAMETER, 0));
    const ok = switch (class) {
        4 => files.SetFileInformationByHandle(h, 0, in, len) != 0, // basic
        10 => files.SetFileInformationByHandle(h, 3, in, len) != 0, // rename
        // disposition:
        13 => files.SetFileInformationByHandle(h, 4, in, len) != 0,
        14 => blk: { // position
            if (len < 8) return done(io, S.INFO_LENGTH_MISMATCH, 0);
            f.pos = std.mem.readInt(u64, p[0..8], .little);
            break :blk true;
        },
        19 => true, // allocation: ZDOS allocates as files grow
        // end of file:
        20 => files.SetFileInformationByHandle(h, 6, in, len) != 0,
        else => return done(io, S.INVALID_INFO_CLASS, 0),
    };
    return done(io, result(ok), 0);
}

// VOLUMES: the file's drive

fn rootOf(f: *const files.File, buf: *[4]u16) ?[*:0]const u16 {
    if (f.path.len < 2 or f.path[1] != ':') return null;
    buf.* = .{ f.path[0], ':', '\\', 0 };
    return @ptrCast(buf);
}

pub fn NtQueryVolumeInformationFile(h: HANDLE, io: ?*IO_STATUS_BLOCK, out: PV, len: u32, class: u32) callconv(cc) u32 {
    const f = files.fileOf(h) orelse return done(io, S.INVALID_HANDLE, 0);
    const o: [*]u8 = @ptrCast(out orelse return done(io, S.INVALID_PARAMETER, 0));
    var rb: [4]u16 = undefined;
    const root = rootOf(f, &rb);
    switch (class) {
        1 => { // FileFsVolumeInformation
            if (len < 24) return done(io, S.INFO_LENGTH_MISMATCH, 0);
            var label: [64]u16 = @splat(0);
            var serial: DWORD = 0;
            if (root) |r| _ = files.GetVolumeInformationW(r, &label, label.len, &serial, null, null, null, 0);
            const ln = zdos.win32.wideLen(&label);
            @memset(o[0..24], 0);
            std.mem.writeInt(u32, o[8..12], serial, .little);
            const fit = @min(ln, (len - 18) / 2);
            std.mem.writeInt(u32, o[12..16], @intCast(fit * 2), .little);
            for (0..fit) |i| std.mem.writeInt(u16, o[18 + 2 * i ..][0..2], label[i], .little);
            return done(io, if (fit < ln) S.BUFFER_OVERFLOW else S.SUCCESS, 18 + fit * 2);
        },
        3, 7 => { // FileFsSizeInformation, FileFsFullSizeInformation
            const need: u32 = if (class == 3) 24 else 32;
            if (len < need) return done(io, S.INFO_LENGTH_MISMATCH, 0);
            var avail: u64 = 0;
            var total: u64 = 0;
            var free: u64 = 0;
            if (root) |r| _ = files.GetDiskFreeSpaceExW(r, &avail, &total, &free);
            const unit = 4096;
            std.mem.writeInt(u64, o[0..8], total / unit, .little);
            std.mem.writeInt(u64, o[8..16], avail / unit, .little);
            var at: usize = 16;
            if (class == 7) {
                std.mem.writeInt(u64, o[16..24], free / unit, .little);
                at = 24;
            }
            // sectors per unit:
            std.mem.writeInt(u32, o[at..][0..4], 8, .little);
            std.mem.writeInt(u32, o[at + 4 ..][0..4], 512, .little);
            return done(io, S.SUCCESS, need);
        },
        4 => { // FileFsDeviceInformation: a disk
            if (len < 8) return done(io, S.INFO_LENGTH_MISMATCH, 0);
            std.mem.writeInt(u32, o[0..4], 7, .little);
            std.mem.writeInt(u32, o[4..8], 0, .little);
            return done(io, S.SUCCESS, 8);
        },
        5 => { // FileFsAttributeInformation
            if (len < 12) return done(io, S.INFO_LENGTH_MISMATCH, 0);
            var name: [16]u16 = @splat(0);
            var flags: DWORD = 0;
            var max: DWORD = 255;
            if (root) |r| _ = files.GetVolumeInformationW(r, null, 0, null, &max, &flags, &name, name.len);
            const ln = zdos.win32.wideLen(&name);
            std.mem.writeInt(u32, o[0..4], flags, .little);
            std.mem.writeInt(u32, o[4..8], max, .little);
            const fit = @min(ln, (len - 12) / 2);
            std.mem.writeInt(u32, o[8..12], @intCast(fit * 2), .little);
            for (0..fit) |i| std.mem.writeInt(u16, o[12 + 2 * i ..][0..2], name[i], .little);
            return done(io, if (fit < ln) S.BUFFER_OVERFLOW else S.SUCCESS, 12 + fit * 2);
        },
        else => return done(io, S.INVALID_INFO_CLASS, 0),
    }
}

// FOLDERS LISTED: a folder handle's search, kept until it closes
// (FindFirstFile's, the mask the first call gave)

const Listing = struct { dir: HANDLE, find: HANDLE, ahead: ?k.WIN32_FIND_DATAW };
var listings: std.ArrayListUnmanaged(Listing) = .empty;
var listings_lock: kern.Lock = .{};

fn listingOf(dir: HANDLE) ?*Listing {
    for (listings.items) |*l| if (l.dir == dir) return l;
    return null;
}

fn dropListing(dir: HANDLE) void {
    for (listings.items, 0..) |l, i| if (l.dir == dir) {
        _ = files.FindClose(l.find);
        _ = listings.swapRemove(i);
        return;
    };
}

// A record of class for d at o (room bytes): its size, 0 if no room
fn dirRecord(class: u32, d: *const k.WIN32_FIND_DATAW, o: [*]u8, room: usize) usize {
    const name_len = zdos.win32.wideLen(&d.cFileName);
    const at: usize = switch (class) {
        1 => 64,
        2 => 68,
        3 => 94,
        12 => 12,
        37 => 104,
        38 => 80,
        else => return 0,
    };
    const size = at + 2 * name_len;
    if (size > room) return 0;
    @memset(o[0..at], 0);
    if (class == 12) {
        std.mem.writeInt(u32, o[8..12], @intCast(2 * name_len), .little);
    } else {
        const t = [3]k.FILETIME{ d.ftCreationTime, d.ftLastAccessTime, d.ftLastWriteTime };
        for (t, 0..) |ft, i| std.mem.writeInt(u64, o[8 + 8 * i ..][0..8], clock.join(ft), .little);
        std.mem.writeInt(u64, o[32..40], clock.join(d.ftLastWriteTime), .little);
        const sz = @as(u64, d.nFileSizeHigh) << 32 | d.nFileSizeLow;
        std.mem.writeInt(u64, o[40..48], sz, .little);
        std.mem.writeInt(u64, o[48..56], std.mem.alignForward(u64, sz, 4096), .little);
        std.mem.writeInt(u32, o[56..60], d.dwFileAttributes, .little);
        std.mem.writeInt(u32, o[60..64], @intCast(2 * name_len), .little);
    }
    for (0..name_len) |i| std.mem.writeInt(u16, o[at + 2 * i ..][0..2], d.cFileName[i], .little);
    return size;
}

pub fn NtQueryDirectoryFile(h: HANDLE, event: HANDLE, _: PV, _: PV, io: ?*IO_STATUS_BLOCK, out: PV, len: u32, class: u32, single: u8, mask: ?*const UNICODE_STRING, restart: u8) callconv(cc) u32 {
    const f = files.fileOf(h) orelse return done(io, S.INVALID_HANDLE, 0);
    const o: [*]u8 = @ptrCast(out orelse return done(io, S.INVALID_PARAMETER, 0));
    switch (class) {
        1, 2, 3, 12, 37, 38 => {},
        else => return done(io, S.INVALID_INFO_CLASS, 0),
    }
    listings_lock.take();
    defer listings_lock.give();
    if (restart != 0) dropListing(h);
    const l = listingOf(h) orelse blk: {
        // path\mask (* without one):
        var pb: [kern.max_path]u8 = undefined;
        var mb: [kern.max_path]u8 = undefined;
        const m: []const u8 = if (mask) |u| if (u.buf) |b| zdos.win32.fromWide(b, @intCast(u.len / 2), &mb) else "*" else "*";
        const q = std.fmt.bufPrint(&pb, "{s}{s}{s}", .{ f.path, if (std.mem.endsWith(u8, f.path, "\\")) "" else "\\", m }) catch return done(io, S.OBJECT_NAME_INVALID, 0);
        var w: [kern.max_path]u16 = undefined;
        _ = zdos.win32.toWide(q, &w);
        var d: k.WIN32_FIND_DATAW = undefined;
        const fh = files.FindFirstFileW(@ptrCast(&w), &d);
        if (fh == kern.invalid) return done(io, S.NO_SUCH_FILE, 0);
        listings.append(a, .{ .dir = h, .find = fh, .ahead = d }) catch {
            _ = files.FindClose(fh);
            return done(io, S.NO_MEMORY, 0);
        };
        break :blk &listings.items[listings.items.len - 1];
    };
    var at: usize = 0;
    var last: ?usize = null;
    while (true) {
        if (l.ahead == null) {
            var d: k.WIN32_FIND_DATAW = undefined;
            if (files.FindNextFileW(l.find, &d) == 0) break;
            l.ahead = d;
        }
        const room = if (len > at) len - at else 0;
        const n = dirRecord(class, &l.ahead.?, o + at, room);
        if (n == 0) {
            if (last == null) return done(io, S.BUFFER_OVERFLOW, 0);
            break;
        }
        if (last) |p| std.mem.writeInt(u32, o[p..][0..4], @intCast(at - p), .little);
        last = at;
        l.ahead = null;
        at = std.mem.alignForward(usize, at + n, 8);
        if (single != 0) break;
    }
    if (event != 0) _ = sync.SetEvent(event);
    if (last == null) return done(io, S.NO_MORE_FILES, 0);
    return done(io, S.SUCCESS, at);
}

// The handle closes: its listing goes (kernel.zig's CloseHandle)
pub fn closing(h: HANDLE) void {
    listings_lock.take();
    defer listings_lock.give();
    dropListing(h);
}

// THE REGISTRY: ADVAPI's keys, each behind a handle of KERNEL's

const advapi = zdos.advapi_api;
var reg: ?*const advapi.Api = null;

fn R() ?*const advapi.Api {
    if (reg == null) reg = zdos.library(advapi.Api, "ADVAPI") catch null;
    return reg;
}

const Key = struct { hkey: advapi.HKEY };

fn closeKey(p: *anyopaque) void {
    const key: *Key = @ptrCast(@alignCast(p));
    if (R()) |r| _ = r.RegCloseKey(key.hkey);
    a.destroy(key);
}

fn regStatus(e: i32) u32 {
    return switch (e) {
        0 => S.SUCCESS,
        234 => S.BUFFER_OVERFLOW,
        259 => S.NO_MORE_ENTRIES,
        else => statusOf(@intCast(e)),
    };
}

// \Registry\Machine\x, \Registry\User\<SID>\x, or x under a key:
// the root key and x
fn keyPath(oa: ?*const OBJECT_ATTRIBUTES, buf: []u16) ?struct { root: advapi.HKEY, rest: [*:0]const u16 } {
    const o = oa orelse return null;
    const us = o.name orelse return null;
    const n = @min(us.len / 2, buf.len - 1);
    if (n > 0) @memcpy(buf[0..n], (us.buf orelse return null)[0..n]);
    buf[n] = 0;
    if (o.root != 0) {
        const key = kern.get(Key, o.root, .key) orelse return null;
        return .{ .root = key.hkey, .rest = @ptrCast(buf.ptr) };
    }
    var u: [kern.max_path]u8 = undefined;
    const s = zdos.win32.fromWide(buf.ptr, @intCast(n), &u);
    const skip = struct {
        fn f(path: []const u8, pre: []const u8) ?usize {
            if (!std.ascii.startsWithIgnoreCase(path, pre)) return null;
            if (path.len == pre.len) return pre.len;
            if (path[pre.len] != '\\') return null;
            return pre.len + 1;
        }
    }.f;
    if (skip(s, "\\Registry\\Machine")) |i| return .{ .root = advapi.HKEY_LOCAL_MACHINE, .rest = @ptrCast(buf.ptr + kern.wideLen(s[0..i])) };
    if (skip(s, "\\Registry\\User")) |i| {
        if (i == s.len) return .{ .root = advapi.HKEY_USERS, .rest = @ptrCast(buf.ptr + n) };
        // the SID: the one user's keys:
        const end = std.mem.indexOfScalarPos(u8, s, i, '\\') orelse s.len;
        const j = if (end < s.len) end + 1 else end;
        return .{ .root = advapi.HKEY_CURRENT_USER, .rest = @ptrCast(buf.ptr + kern.wideLen(s[0..j])) };
    }
    return null;
}

fn keyHandle(hk: advapi.HKEY, out: *HANDLE) u32 {
    const key = a.create(Key) catch {
        if (R()) |r| _ = r.RegCloseKey(hk);
        return S.NO_MEMORY;
    };
    key.* = .{ .hkey = hk };
    const h = kern.newHandle(.key, key, closeKey);
    if (h == 0) return S.NO_MEMORY;
    out.* = h;
    return S.SUCCESS;
}

pub fn NtOpenKeyEx(out: ?*HANDLE, want: u32, oa: ?*const OBJECT_ATTRIBUTES, _: u32) callconv(cc) u32 {
    const o = out orelse return S.INVALID_PARAMETER;
    o.* = 0;
    const r = R() orelse return S.DLL_NOT_FOUND;
    var b: [kern.max_path]u16 = undefined;
    const p = keyPath(oa, &b) orelse return S.OBJECT_PATH_NOT_FOUND;
    var hk: advapi.HKEY = 0;
    const e = r.RegOpenKeyExW(p.root, p.rest, 0, want, &hk);
    if (e != 0) return if (e == 2) S.OBJECT_NAME_NOT_FOUND else regStatus(e);
    return keyHandle(hk, o);
}

pub fn NtCreateKey(out: ?*HANDLE, want: u32, oa: ?*const OBJECT_ATTRIBUTES, _: u32, _: ?*const UNICODE_STRING, options: u32, disposition: ?*u32) callconv(cc) u32 {
    const o = out orelse return S.INVALID_PARAMETER;
    o.* = 0;
    const r = R() orelse return S.DLL_NOT_FOUND;
    var b: [kern.max_path]u16 = undefined;
    const p = keyPath(oa, &b) orelse return S.OBJECT_PATH_NOT_FOUND;
    var hk: advapi.HKEY = 0;
    var disp: u32 = 0;
    const e = r.RegCreateKeyExW(p.root, p.rest, 0, null, options, want, null, &hk, &disp);
    if (e != 0) return regStatus(e);
    if (disposition) |d| d.* = disp;
    return keyHandle(hk, o);
}

pub fn NtDeleteKey(h: HANDLE) callconv(cc) u32 {
    const key = kern.get(Key, h, .key) orelse return S.INVALID_HANDLE;
    const r = R() orelse return S.DLL_NOT_FOUND;
    const none = [_:0]u16{};
    return regStatus(r.RegDeleteKeyW(key.hkey, &none));
}

fn valueName(us: ?*const UNICODE_STRING, buf: []u16) [*:0]const u16 {
    const n: usize = if (us) |u| @min(u.len / 2, buf.len - 1) else 0;
    if (n > 0) @memcpy(buf[0..n], us.?.buf.?[0..n]);
    buf[n] = 0;
    return @ptrCast(buf.ptr);
}

// KEY_VALUE_INFORMATION_CLASS: basic (0), full (1), partial (2)
pub fn NtQueryValueKey(h: HANDLE, name: ?*const UNICODE_STRING, class: u32, out: PV, len: u32, got: ?*u32) callconv(cc) u32 {
    const key = kern.get(Key, h, .key) orelse return S.INVALID_HANDLE;
    const r = R() orelse return S.DLL_NOT_FOUND;
    if (class > 2) return S.INVALID_INFO_CLASS;
    var nb: [256]u16 = undefined;
    const vn = valueName(name, &nb);
    const name_bytes: u32 = @intCast(zdos.win32.wideLen(vn) * 2);
    var kind: u32 = 0;
    var size: u32 = 0;
    const e = r.RegQueryValueExW(key.hkey, vn, null, &kind, null, &size);
    if (e != 0) return if (e == 2) S.OBJECT_NAME_NOT_FOUND else regStatus(e);
    const head: u32 = switch (class) {
        0 => 12,
        1 => 20,
        else => 12,
    };
    const data_at: u32 = switch (class) {
        0 => 0,
        1 => std.mem.alignForward(u32, head + name_bytes, 8),
        else => head,
    };
    const need: u32 = switch (class) {
        0 => head + name_bytes,
        else => data_at + size,
    };
    if (got) |g| g.* = need;
    const o: [*]u8 = @ptrCast(out orelse return S.BUFFER_TOO_SMALL);
    if (len < head) return S.BUFFER_TOO_SMALL;
    @memset(o[0..head], 0);
    std.mem.writeInt(u32, o[4..8], kind, .little);
    switch (class) {
        0 => std.mem.writeInt(u32, o[8..12], name_bytes, .little),
        1 => {
            std.mem.writeInt(u32, o[8..12], data_at, .little);
            std.mem.writeInt(u32, o[12..16], size, .little);
            std.mem.writeInt(u32, o[16..20], name_bytes, .little);
        },
        else => std.mem.writeInt(u32, o[8..12], size, .little),
    }
    if (len < need) return S.BUFFER_OVERFLOW;
    if (class != 2) for (0..name_bytes / 2) |i| std.mem.writeInt(u16, o[head + 2 * i ..][0..2], vn[i], .little);
    if (class != 0) {
        var n = size;
        const e2 = r.RegQueryValueExW(key.hkey, vn, null, &kind, o + data_at, &n);
        if (e2 != 0) return regStatus(e2);
    }
    return S.SUCCESS;
}

pub fn NtSetValueKey(h: HANDLE, name: ?*const UNICODE_STRING, _: u32, kind: u32, data: ?*const anyopaque, size: u32) callconv(cc) u32 {
    const key = kern.get(Key, h, .key) orelse return S.INVALID_HANDLE;
    const r = R() orelse return S.DLL_NOT_FOUND;
    var nb: [256]u16 = undefined;
    return regStatus(r.RegSetValueExW(key.hkey, valueName(name, &nb), 0, kind, @ptrCast(data), size));
}

// THE SYSTEM

pub fn NtQuerySystemInformation(class: u32, out: PV, len: u32, got: ?*u32) callconv(cc) u32 {
    const o: [*]u8 = @ptrCast(out orelse return S.INVALID_PARAMETER);
    const cores = @max(1, kern.api().cores.count());
    switch (class) {
        0 => { // SystemBasicInformation
            // seven ULONGs, three ULONG_PTRs, the processors' count:
            const at = std.mem.alignForward(u32, 28, ptr);
            const need: u32 = at + 4 * ptr;
            if (got) |g| g.* = need;
            if (len < need) return S.INFO_LENGTH_MISMATCH;
            @memset(o[0..need], 0);
            var s: k.MEMORYSTATUSEX = undefined;
            s.dwLength = @sizeOf(k.MEMORYSTATUSEX);
            _ = memory.GlobalMemoryStatusEx(&s);
            const words = [7]u32{ 0, 156250, 4096, @intCast(@min(s.ullTotalPhys / 4096, 0xFFFFFFFF)), 1, @intCast(@min(s.ullTotalPhys / 4096, 0xFFFFFFFF)), 65536 };
            for (words, 0..) |v, i| std.mem.writeInt(u32, o[4 * i ..][0..4], v, .little);
            const m: usize = if (cores >= @bitSizeOf(usize)) std.math.maxInt(usize) else (@as(usize, 1) << @intCast(cores)) - 1;
            const ws = [3]usize{ 0x10000, std.math.maxInt(usize) >> 1, m };
            for (ws, 0..) |v, i| std.mem.writeInt(usize, o[at + ptr * i ..][0..ptr], v, .little);
            o[at + 3 * ptr] = @intCast(@min(cores, 127));
            return S.SUCCESS;
        },
        3 => { // SystemTimeOfDayInformation
            if (got) |g| g.* = 48;
            if (len < 48) return S.INFO_LENGTH_MISMATCH;
            @memset(o[0..48], 0);
            var now: k.FILETIME = .{};
            clock.GetSystemTimeAsFileTime(&now);
            const up = kern.api().time.nanos() / 100;
            std.mem.writeInt(u64, o[0..8], clock.join(now) -| up, .little);
            std.mem.writeInt(u64, o[8..16], clock.join(now), .little);
            return S.SUCCESS;
        },
        8 => { // SystemProcessorPerformanceInformation, each core
            const need: u32 = 48 * cores;
            if (got) |g| g.* = need;
            if (len < 48) return S.INFO_LENGTH_MISMATCH;
            var t: @import("abi").CpuTimes = .{ .total_ms = 0, .idle_ms = 0 };
            kern.api().tasks.times(&t);
            const n = @min(cores, len / 48);
            for (0..n) |i| {
                const r = o + 48 * i;
                @memset(r[0..48], 0);
                std.mem.writeInt(u64, r[0..8], t.idle_ms * 10_000, .little);
                std.mem.writeInt(u64, r[8..16], t.idle_ms * 10_000, .little);
                std.mem.writeInt(u64, r[16..24], (t.total_ms -| t.idle_ms) * 10_000, .little);
            }
            if (got) |g| g.* = 48 * n;
            return S.SUCCESS;
        },
        35 => { // SystemKernelDebuggerInformation: none
            if (got) |g| g.* = 2;
            if (len < 2) return S.INFO_LENGTH_MISMATCH;
            o[0] = 0;
            o[1] = 1;
            return S.SUCCESS;
        },
        103 => { // SystemCodeIntegrityInformation
            if (len < 8) return S.INFO_LENGTH_MISMATCH;
            // CODEINTEGRITY_OPTION_ENABLED:
            std.mem.writeInt(u32, o[4..8], 1, .little);
            if (got) |g| g.* = 8;
            return S.SUCCESS;
        },
        else => return S.INVALID_INFO_CLASS,
    }
}

// The timer: a millisecond now, ZDOS's finest at best, Windows' 15.6
// ms at worst (100 ns units)
pub fn NtQueryTimerResolution(coarsest: ?*u32, finest: ?*u32, now: ?*u32) callconv(cc) u32 {
    const res = @max(1, kern.api().time.resolution() / 100);
    if (coarsest) |p| p.* = 156250;
    if (finest) |p| p.* = @intCast(@min(res, 10000));
    if (now) |p| p.* = 10000;
    return S.SUCCESS;
}

// OBJECTS: their basic record, name, kind

fn typeName(h: HANDLE) []const u8 {
    if (files.isStd(h)) return "File";
    const o = kern.objectOf(h) orelse return "";
    return switch (o.kind) {
        .file, .change => "File",
        .event => "Event",
        .mutex => "Mutant",
        .semaphore => "Semaphore",
        .thread => "Thread",
        .process => "Process",
        .mapping => "Section",
        .port => "IoCompletion",
        .timer => "Timer",
        .job => "Job",
        .key => "Key",
        else => "Unknown",
    };
}

// A UNICODE_STRING at o and its text after it: the bytes used
fn putString(o: [*]u8, len: u32, s: []const u8, got: ?*u32, at: usize) u32 {
    const units = kern.wideLen(s);
    const need: u32 = @intCast(at + @sizeOf(UNICODE_STRING) + 2 * units + 2);
    if (got) |g| g.* = need;
    if (len < need) return S.INFO_LENGTH_MISMATCH;
    const text: [*]u16 = @ptrCast(@alignCast(o + at + @sizeOf(UNICODE_STRING)));
    _ = zdos.win32.toWide(s, text[0 .. units + 1]);
    const us: *UNICODE_STRING = @ptrCast(@alignCast(o + at));
    us.* = .{ .len = @intCast(2 * units), .max = @intCast(2 * units + 2), .buf = text };
    return S.SUCCESS;
}

pub fn NtQueryObject(h: HANDLE, class: u32, out: PV, len: u32, got: ?*u32) callconv(cc) u32 {
    const valid = h == kern.current_process or h == kern.current_thread or files.isStd(h) or kern.objectOf(h) != null;
    if (!valid) return S.INVALID_HANDLE;
    const o: [*]u8 = @ptrCast(out orelse return S.INVALID_PARAMETER);
    switch (class) {
        0 => { // ObjectBasicInformation: 56 bytes
            if (got) |g| g.* = 56;
            if (len < 56) return S.INFO_LENGTH_MISMATCH;
            @memset(o[0..56], 0);
            // GrantedAccess: all:
            std.mem.writeInt(u32, o[4..8], 0x1F01FF, .little);
            std.mem.writeInt(u32, o[8..12], 1, .little); // HandleCount
            std.mem.writeInt(u32, o[12..16], 1, .little); // PointerCount
            return S.SUCCESS;
        },
        1 => { // ObjectNameInformation: a file's NT path
            var nb: [kern.max_path + 32]u8 = undefined;
            const name: []const u8 = if (files.fileOf(h)) |f| blk: {
                const p = if (f.path.len > 2 and f.path[1] == ':') f.path[2..] else f.path;
                if (p.len == 0) break :blk "";
                break :blk std.fmt.bufPrint(&nb, "\\Device\\HarddiskVolume1{s}", .{p}) catch "";
            } else if (kern.objectOf(h)) |obj| (obj.name orelse "") else "";
            return putString(o, len, name, got, 0);
        },
        2 => { // ObjectTypeInformation: the name, the rest 0
            const rest = if (ptr == 8) 0x68 else 0x60;
            const need: u32 = @intCast(rest + 2 * typeName(h).len + 2);
            if (got) |g| g.* = need;
            if (len < need) return S.INFO_LENGTH_MISMATCH;
            @memset(o[0..rest], 0);
            const s = typeName(h);
            const text: [*]u16 = @ptrCast(@alignCast(o + rest));
            _ = zdos.win32.toWide(s, text[0 .. s.len + 1]);
            const us: *UNICODE_STRING = @ptrCast(@alignCast(o));
            us.* = .{ .len = @intCast(2 * s.len), .max = @intCast(2 * s.len + 2), .buf = text };
            return S.SUCCESS;
        },
        else => return S.INVALID_INFO_CLASS,
    }
}

// A self-relative descriptor with no DACL: everyone's access
pub fn NtQuerySecurityObject(h: HANDLE, _: u32, sd: PV, len: u32, need: ?*u32) callconv(cc) u32 {
    if (kern.objectOf(h) == null and !files.isStd(h) and h != kern.current_process and h != kern.current_thread) return S.INVALID_HANDLE;
    if (need) |n| n.* = 20;
    if (len < 20) return S.BUFFER_TOO_SMALL;
    const o: [*]u8 = @ptrCast(sd orelse return S.INVALID_PARAMETER);
    @memset(o[0..20], 0);
    o[0] = 1; // SECURITY_DESCRIPTOR_REVISION
    std.mem.writeInt(u16, o[2..4], 0x8000, .little); // SE_SELF_RELATIVE
    return S.SUCCESS;
}

pub fn NtSetSecurityObject(h: HANDLE, _: u32, sd: PV) callconv(cc) u32 {
    if (sd == null) return S.INVALID_PARAMETER;
    if (kern.objectOf(h) == null and !files.isStd(h)) return S.INVALID_HANDLE;
    return S.SUCCESS;
}

// Object directories: one may be opened, none lists anything
pub fn NtOpenDirectoryObject(out: ?*HANDLE, _: u32, oa: ?*const OBJECT_ATTRIBUTES) callconv(cc) u32 {
    const o = out orelse return S.INVALID_PARAMETER;
    if (oa == null) return S.INVALID_PARAMETER;
    const h = files.nulHandle();
    if (h == kern.invalid) return S.NO_MEMORY;
    o.* = h;
    return S.SUCCESS;
}

pub fn NtQueryDirectoryObject(h: HANDLE, _: PV, _: u32, _: u8, _: u8, ctx: ?*u32, got: ?*u32) callconv(cc) u32 {
    _ = files.fileOf(h) orelse return S.INVALID_HANDLE;
    if (ctx) |c| c.* = 0;
    if (got) |g| g.* = 0;
    return S.NO_MORE_ENTRIES;
}

// EVENTS: NotificationEvent (0) manual, SynchronizationEvent (1) not;
// a name's \BaseNamedObjects\ left out
pub fn NtCreateEvent(out: ?*HANDLE, _: u32, oa: ?*const OBJECT_ATTRIBUTES, kind: u32, initial: u8) callconv(cc) u32 {
    const o = out orelse return S.INVALID_PARAMETER;
    if (kind > 1) return S.INVALID_PARAMETER;
    var nb: [kern.max_path]u8 = undefined;
    var w: [kern.max_path]u16 = undefined;
    const name: ?[*:0]const u16 = if (nameOf(oa, &nb)) |n| blk: {
        const pre = "\\BaseNamedObjects\\";
        const s = if (std.ascii.startsWithIgnoreCase(n, pre)) n[pre.len..] else n;
        if (s.len == 0) break :blk null;
        _ = zdos.win32.toWide(s, &w);
        break :blk @ptrCast(&w);
    } else null;
    const h = sync.CreateEventW(null, @intFromBool(kind == 0), initial, name);
    if (h == 0) return result(false);
    o.* = h;
    return S.SUCCESS;
}

// THREADS

pub fn NtQueryInformationThread(h: HANDLE, class: u32, out: PV, len: u32, got: ?*u32) callconv(cc) u32 {
    const tid = threads.GetThreadId(h);
    if (tid == 0) return S.INVALID_HANDLE;
    const o: [*]u8 = @ptrCast(out orelse return S.INVALID_PARAMETER);
    switch (class) {
        0 => { // ThreadBasicInformation
            const need: u32 = 4 * ptr + 2 * ptr + 8;
            const n = std.mem.alignForward(u32, need, ptr);
            if (got) |g| g.* = n;
            if (len < n) return S.INFO_LENGTH_MISMATCH;
            @memset(o[0..n], 0);
            std.mem.writeInt(u32, o[0..4], 0x103, .little); // STILL_ACTIVE
            const tb: usize = if (tid == threads.GetCurrentThreadId()) @intFromPtr(teb.current()) else 0;
            std.mem.writeInt(usize, o[ptr..][0..ptr], tb, .little);
            std.mem.writeInt(usize, o[2 * ptr ..][0..ptr], threads.GetCurrentProcessId(), .little);
            std.mem.writeInt(usize, o[3 * ptr ..][0..ptr], tid, .little);
            var mask: usize = 0;
            var sys: usize = 0;
            _ = threads.GetProcessAffinityMask(kern.current_process, &mask, &sys);
            std.mem.writeInt(usize, o[4 * ptr ..][0..ptr], mask, .little);
            std.mem.writeInt(i32, o[5 * ptr ..][0..4], 8, .little);
            std.mem.writeInt(i32, o[5 * ptr + 4 ..][0..4], 8, .little);
            return S.SUCCESS;
        },
        9 => { // ThreadQuerySetWin32StartAddress: not kept
            if (got) |g| g.* = ptr;
            if (len < ptr) return S.INFO_LENGTH_MISMATCH;
            std.mem.writeInt(usize, o[0..ptr], 0, .little);
            return S.SUCCESS;
        },
        17 => { // ThreadHideFromDebugger: no debugger
            if (got) |g| g.* = 1;
            if (len < 1) return S.INFO_LENGTH_MISMATCH;
            o[0] = 0;
            return S.SUCCESS;
        },
        20 => { // ThreadIsTerminated
            if (got) |g| g.* = 4;
            if (len < 4) return S.INFO_LENGTH_MISMATCH;
            var code: DWORD = 0;
            _ = threads.GetExitCodeThread(h, &code);
            std.mem.writeInt(u32, o[0..4], @intFromBool(code != 0x103), .little);
            return S.SUCCESS;
        },
        else => return S.INVALID_INFO_CLASS,
    }
}

// Priorities, names, hiding from debuggers: taken, nothing to change
pub fn NtSetInformationThread(h: HANDLE, class: u32, _: PV, _: u32) callconv(cc) u32 {
    if (threads.GetThreadId(h) == 0) return S.INVALID_HANDLE;
    return if (class <= 40) S.SUCCESS else S.INVALID_INFO_CLASS;
}

// MEMORY: this process's (basic records, a module's file name)
pub fn NtQueryVirtualMemory(h: HANDLE, at: ?*const anyopaque, class: u32, out: PV, len: usize, got: ?*usize) callconv(cc) u32 {
    if (h != kern.current_process and threads.GetProcessId(h) != threads.GetCurrentProcessId()) return S.ACCESS_DENIED;
    switch (class) {
        0 => {
            const n = memory.VirtualQuery(at, @ptrCast(@alignCast(out orelse return S.INVALID_PARAMETER)), len);
            if (got) |g| g.* = n;
            return if (n == 0) S.INFO_LENGTH_MISMATCH else S.SUCCESS;
        },
        2 => { // MemoryMappedFilenameInformation
            const o: [*]u8 = @ptrCast(out orelse return S.INVALID_PARAMETER);
            var w: [kern.max_path]u16 = undefined;
            const n = psapi.K32GetMappedFileNameW(h, @constCast(at), &w, w.len);
            if (n == 0) return S.INVALID_PARAMETER;
            var u: [3 * kern.max_path]u8 = undefined;
            var g32: u32 = 0;
            const r = putString(o, @intCast(@min(len, 0xFFFFFFFF)), zdos.win32.fromWide(&w, @intCast(n), &u), &g32, 0);
            if (got) |g| g.* = g32;
            return r;
        },
        else => return S.INVALID_INFO_CLASS,
    }
}
