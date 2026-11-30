// 16-BIT ERA FILES (KERNEL32's OpenFile, _lopen ...) on KERNEL.ZDL's calls;
// an HFILE is the handle as an int (HFILE_ERROR -1)
const std = @import("std");
const zdos = @import("zdos");
const k = zdos.kernel_api;
const cc = zdos.win32.cc;
const HANDLE = k.HANDLE;
const DWORD = k.DWORD;
const CA = ?[*:0]const u8;
const max_path = 1024;

const GENERIC_READ: DWORD = 0x80000000;
const GENERIC_WRITE: DWORD = 0x40000000;
const CREATE_ALWAYS: DWORD = 2;
const OPEN_EXISTING: DWORD = 3;

var kernel: ?*const k.Api = null;

fn K() ?*const k.Api {
    if (kernel == null) kernel = zdos.library(k.Api, "KERNEL") catch return null;
    return kernel;
}

const HFILE_ERROR: i32 = -1;
const OF_READ = 0x0;
const OF_WRITE = 0x1;
const OF_READWRITE = 0x2;
const OF_PARSE = 0x100;
const OF_DELETE = 0x200;
const OF_CREATE = 0x1000;
const OF_EXIST = 0x4000;
const OF_REOPEN = 0x8000;

// OFSTRUCT: its size, fixed disk, error, reserved, the full path
const OFSTRUCT = extern struct {
    cBytes: u8,
    fFixedDisk: u8,
    nErrCode: u16,
    Reserved1: u16,
    Reserved2: u16,
    szPathName: [128]u8,
};

fn accessOf(mode: u32) DWORD {
    return switch (mode & 3) {
        OF_WRITE => GENERIC_WRITE,
        OF_READWRITE => GENERIC_READ | GENERIC_WRITE,
        else => GENERIC_READ,
    };
}

fn hfile(h: HANDLE) i32 {
    if (h == k.INVALID_HANDLE_VALUE or h == 0) return HFILE_ERROR;
    return @intCast(h);
}

fn handleOf(f: i32) HANDLE {
    return @intCast(@as(u32, @bitCast(f)));
}

pub fn OpenFile(name: CA, of: ?*anyopaque, style: u32) callconv(cc) i32 {
    const kt = K() orelse return HFILE_ERROR;
    const o: *align(1) OFSTRUCT = @ptrCast(of orelse return HFILE_ERROR);
    var nb: [max_path:0]u8 = undefined;
    var src: CA = name;
    if (style & OF_REOPEN != 0) src = @ptrCast(&o.szPathName);
    const s = std.mem.span(src orelse return HFILE_ERROR);
    o.cBytes = @sizeOf(OFSTRUCT);
    o.fFixedDisk = 1;
    o.nErrCode = 0;
    var full: [max_path:0]u8 = undefined;
    var sz: [max_path:0]u8 = undefined;
    const sn = @min(s.len, max_path);
    @memcpy(sz[0..sn], s[0..sn]);
    sz[sn] = 0;
    const fl = kt.GetFullPathNameA(&sz, max_path, &full, null);
    const path = if (fl > 0 and fl < max_path) full[0..fl] else s;
    const n = @min(path.len, o.szPathName.len - 1);
    @memcpy(o.szPathName[0..n], path[0..n]);
    o.szPathName[n] = 0;
    @memcpy(nb[0..n], path[0..n]);
    nb[n] = 0;
    const p: CA = @ptrCast(&nb);
    if (style & OF_PARSE != 0) return 0;
    if (style & OF_DELETE != 0) {
        if (kt.DeleteFileA(p) != 0) return 1;
        o.nErrCode = @truncate(kt.GetLastError());
        return HFILE_ERROR;
    }
    const disposition: DWORD = if (style & OF_CREATE != 0) CREATE_ALWAYS else OPEN_EXISTING;
    const h = kt.CreateFileA(p, accessOf(style), 3, null, disposition, 0, 0);
    if (h == k.INVALID_HANDLE_VALUE) {
        o.nErrCode = @truncate(kt.GetLastError());
        return HFILE_ERROR;
    }
    if (style & OF_EXIST != 0) {
        _ = kt.CloseHandle(h);
        return 1;
    }
    return hfile(h);
}

pub fn _lopen(name: CA, mode: i32) callconv(cc) i32 {
    const kt = K() orelse return HFILE_ERROR;
    return hfile(kt.CreateFileA(name, accessOf(@bitCast(mode)), 3, null, OPEN_EXISTING, 0, 0));
}

pub fn _lcreat(name: CA, _: i32) callconv(cc) i32 {
    const kt = K() orelse return HFILE_ERROR;
    return hfile(kt.CreateFileA(name, GENERIC_READ | GENERIC_WRITE, 3, null, CREATE_ALWAYS, 0, 0));
}

pub fn _lclose(f: i32) callconv(cc) i32 {
    const kt = K() orelse return HFILE_ERROR;
    return if (kt.CloseHandle(handleOf(f)) != 0) 0 else HFILE_ERROR;
}

pub fn _llseek(f: i32, offset: i32, origin: i32) callconv(cc) i32 {
    const kt = K() orelse return HFILE_ERROR;
    const r = kt.SetFilePointer(handleOf(f), offset, null, @bitCast(origin));
    return if (r == 0xFFFFFFFF) HFILE_ERROR else @bitCast(r);
}

pub fn _hread(f: i32, buf: ?*anyopaque, n: i32) callconv(cc) i32 {
    const kt = K() orelse return HFILE_ERROR;
    var got: DWORD = 0;
    if (kt.ReadFile(handleOf(f), buf, @bitCast(n), &got, null) == 0) return HFILE_ERROR;
    return @bitCast(got);
}

pub fn _lread(f: i32, buf: ?*anyopaque, n: u32) callconv(cc) u32 {
    return @bitCast(_hread(f, buf, @bitCast(n)));
}

// 0 bytes: the file cut where it is
pub fn _hwrite(f: i32, buf: ?*const anyopaque, n: i32) callconv(cc) i32 {
    const kt = K() orelse return HFILE_ERROR;
    const h = handleOf(f);
    if (n == 0) return if (kt.SetEndOfFile(h) != 0) 0 else HFILE_ERROR;
    var put: DWORD = 0;
    if (kt.WriteFile(h, buf, @bitCast(n), &put, null) == 0) return HFILE_ERROR;
    return @bitCast(put);
}

pub fn _lwrite(f: i32, buf: ?*const anyopaque, n: u32) callconv(cc) u32 {
    return @bitCast(_hwrite(f, buf, @bitCast(n)));
}
