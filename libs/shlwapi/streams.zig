// FILE STREAMS (SHCreateStreamOnFileW, SHCreateStreamOnFileEx): an
// IStream on a file, as programs hand one to whatever reads streams
// (GDI+'s images, XML readers). STGM_CREATE makes or empties the
// file; Ex's create flag makes a missing one; else it must be there
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../shlwapi.zig");
const w = zdos.win32;
const cc = core.cc;
const HR = i32;

const S_OK = w.S_OK;
const E_NOINTERFACE = w.E_NOINTERFACE;
const E_NOTIMPL = w.E_NOTIMPL;
const E_INVALIDARG = w.E_INVALIDARG;
const E_OUTOFMEMORY = w.E_OUTOFMEMORY;
const STG_E_FILENOTFOUND: HR = @bitCast(@as(u32, 0x80070002)); // HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND)
const STG_E_FILEALREADYEXISTS: HR = @bitCast(@as(u32, 0x80030050));
const STG_E_ACCESSDENIED: HR = @bitCast(@as(u32, 0x80030005));
const STG_E_SEEKERROR: HR = @bitCast(@as(u32, 0x80030019));
const STG_E_READFAULT: HR = @bitCast(@as(u32, 0x8003001E));
const STG_E_WRITEFAULT: HR = @bitCast(@as(u32, 0x8003001D));
const STG_E_INVALIDFUNCTION: HR = @bitCast(@as(u32, 0x80030001));

const STGM_WRITE = 0x1;
const STGM_READWRITE = 0x2;
const STGM_CREATE = 0x1000;
const STATFLAG_NONAME = 1;
const STGTY_STREAM = 2;

const GUID = w.GUID;
const IID_IUnknown: GUID = .{ .Data1 = 0, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };
const IID_ISequentialStream: GUID = .{ .Data1 = 0x0c733a30, .Data2 = 0x2a1c, .Data3 = 0x11ce, .Data4 = .{ 0xad, 0xe5, 0x00, 0xaa, 0x00, 0x44, 0x77, 0x3d } };
const IID_IStream: GUID = .{ .Data1 = 0x0000000C, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };

// STATSTG: name, type, size, times, mode, locks, class, state bits
const STATSTG = extern struct {
    pwcsName: ?[*:0]u16 = null,
    type: u32 = 0,
    cbSize: u64 = 0,
    mtime: u64 = 0,
    ctime: u64 = 0,
    atime: u64 = 0,
    grfMode: u32 = 0,
    grfLocksSupported: u32 = 0,
    clsid: GUID = std.mem.zeroes(GUID),
    grfStateBits: u32 = 0,
    reserved: u32 = 0,
};

const Vtbl = extern struct {
    QueryInterface: *const fn (*Stream, *const GUID, *?*anyopaque) callconv(cc) HR,
    AddRef: *const fn (*Stream) callconv(cc) u32,
    Release: *const fn (*Stream) callconv(cc) u32,
    Read: *const fn (*Stream, ?[*]u8, u32, ?*u32) callconv(cc) HR,
    Write: *const fn (*Stream, ?[*]const u8, u32, ?*u32) callconv(cc) HR,
    Seek: *const fn (*Stream, i64, u32, ?*u64) callconv(cc) HR,
    SetSize: *const fn (*Stream, u64) callconv(cc) HR,
    CopyTo: *const fn (*Stream, ?*anyopaque, u64, ?*u64, ?*u64) callconv(cc) HR,
    Commit: *const fn (*Stream, u32) callconv(cc) HR,
    Revert: *const fn (*Stream) callconv(cc) HR,
    LockRegion: *const fn (*Stream, u64, u64, u32) callconv(cc) HR,
    UnlockRegion: *const fn (*Stream, u64, u64, u32) callconv(cc) HR,
    Stat: *const fn (*Stream, *STATSTG, u32) callconv(cc) HR,
    Clone: *const fn (*Stream, *?*anyopaque) callconv(cc) HR,
};

const Stream = extern struct {
    vtbl: *const Vtbl = &vtbl,
    refs: u32 = 1,
    handle: i32,
    pos: u64 = 0,
    mode: u32,
};

const vtbl: Vtbl = .{
    .QueryInterface = query,
    .AddRef = addRef,
    .Release = release,
    .Read = read,
    .Write = write,
    .Seek = seek,
    .SetSize = setSize,
    .CopyTo = copyTo,
    .Commit = commit,
    .Revert = revert,
    .LockRegion = lock,
    .UnlockRegion = lock,
    .Stat = stat,
    .Clone = clone,
};

fn file(s: *Stream) zdos.File {
    return .{ .handle = s.handle };
}

fn query(s: *Stream, iid: *const GUID, out: *?*anyopaque) callconv(cc) HR {
    if (std.meta.eql(iid.*, IID_IUnknown) or std.meta.eql(iid.*, IID_IStream) or std.meta.eql(iid.*, IID_ISequentialStream)) {
        s.refs += 1;
        out.* = s;
        return S_OK;
    }
    out.* = null;
    return E_NOINTERFACE;
}

fn addRef(s: *Stream) callconv(cc) u32 {
    s.refs += 1;
    return s.refs;
}

fn release(s: *Stream) callconv(cc) u32 {
    s.refs -= 1;
    if (s.refs > 0) return s.refs;
    file(s).close();
    zdos.allocator.destroy(s);
    return 0;
}

fn read(s: *Stream, buf: ?[*]u8, n: u32, got: ?*u32) callconv(cc) HR {
    const b = buf orelse return E_INVALIDARG;
    file(s).seek(s.pos) catch return STG_E_SEEKERROR;
    const k = file(s).read(b[0..n]) catch return STG_E_READFAULT;
    s.pos += k;
    if (got) |g| g.* = @intCast(k);
    return S_OK;
}

fn write(s: *Stream, data: ?[*]const u8, n: u32, put: ?*u32) callconv(cc) HR {
    const d = data orelse return E_INVALIDARG;
    if (s.mode & (STGM_WRITE | STGM_READWRITE) == 0) return STG_E_ACCESSDENIED;
    file(s).seek(s.pos) catch return STG_E_SEEKERROR;
    file(s).writeAll(d[0..n]) catch return STG_E_WRITEFAULT;
    s.pos += n;
    if (put) |p| p.* = n;
    return S_OK;
}

// STREAM_SEEK_SET, _CUR, _END
fn seek(s: *Stream, move: i64, origin: u32, at: ?*u64) callconv(cc) HR {
    const base: i64 = switch (origin) {
        0 => 0,
        1 => @intCast(s.pos),
        2 => @intCast(file(s).size() catch return STG_E_SEEKERROR),
        else => return STG_E_INVALIDFUNCTION,
    };
    const to = base + move;
    if (to < 0) return STG_E_SEEKERROR;
    s.pos = @intCast(to);
    if (at) |p| p.* = s.pos;
    return S_OK;
}

fn setSize(s: *Stream, n: u64) callconv(cc) HR {
    file(s).setSize(n) catch return STG_E_WRITEFAULT;
    return S_OK;
}

fn copyTo(_: *Stream, _: ?*anyopaque, _: u64, _: ?*u64, _: ?*u64) callconv(cc) HR {
    return E_NOTIMPL;
}

fn commit(s: *Stream, _: u32) callconv(cc) HR {
    file(s).commit() catch {};
    return S_OK;
}

fn revert(_: *Stream) callconv(cc) HR {
    return S_OK;
}

fn lock(_: *Stream, _: u64, _: u64, _: u32) callconv(cc) HR {
    return STG_E_INVALIDFUNCTION;
}

// No name given (it would be COM's memory): pwcsName stays null
fn stat(s: *Stream, out: *STATSTG, _: u32) callconv(cc) HR {
    out.* = .{ .type = STGTY_STREAM, .cbSize = file(s).size() catch 0, .grfMode = s.mode };
    return S_OK;
}

fn clone(_: *Stream, out: *?*anyopaque) callconv(cc) HR {
    out.* = null;
    return E_NOTIMPL;
}

fn make(path: ?[*:0]const u16, mode: u32, create_missing: bool, out: ?*?*anyopaque) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    var pb: [1024]u8 = undefined;
    const p = w.fromWide(path orelse return E_INVALIDARG, -1, &pb);
    const writes = mode & (STGM_WRITE | STGM_READWRITE) != 0;
    const there = if (zdos.stat(p)) |_| true else |_| false;
    if (!there and mode & STGM_CREATE == 0 and !create_missing) return STG_E_FILENOTFOUND;
    if (there and mode & STGM_CREATE == 0 and create_missing and !writes) return STG_E_FILEALREADYEXISTS;
    // made (or emptied) first, then opened as asked:
    if (mode & STGM_CREATE != 0 or !there) {
        const f = zdos.open(p, .write) catch return STG_E_ACCESSDENIED;
        f.close();
    }
    const f = zdos.open(p, if (writes) .update else .read) catch return STG_E_FILENOTFOUND;
    const s = zdos.allocator.create(Stream) catch {
        f.close();
        return E_OUTOFMEMORY;
    };
    s.* = .{ .handle = f.handle, .mode = mode };
    o.* = s;
    return S_OK;
}

pub fn SHCreateStreamOnFileW(path: ?[*:0]const u16, mode: u32, out: ?*?*anyopaque) callconv(cc) HR {
    return make(path, mode, false, out);
}

pub fn SHCreateStreamOnFileEx(path: ?[*:0]const u16, mode: u32, _: u32, create: w.BOOL, _: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HR {
    return make(path, mode, create != 0, out);
}
