// STREAMS: IStream and ILockBytes on an HGLOBAL (clones share the
// block), ILockBytes on a file (compound files on disk), class IDs
// and objects in streams.
const std = @import("std");
const zdos = @import("zdos");
const b = @import("base.zig");
const cc = b.cc;
const GUID = b.GUID;
const HRESULT = b.HRESULT;

const STG_E_INVALIDFUNCTION = b.hr(0x80030001);
const STG_E_SEEKERROR = b.hr(0x80030019);
const STG_E_READFAULT = b.hr(0x8003001E);
const STG_E_WRITEFAULT = b.hr(0x8003001D);
pub const STG_E_MEDIUMFULL = b.hr(0x80030070);
const STG_E_INVALIDPOINTER = b.hr(0x80030009);

// STATSTG: name, type, size, times, mode, locks, class, state bits
pub const STATSTG = extern struct {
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
pub const STGTY_STORAGE = 1;
pub const STGTY_STREAM = 2;
pub const STGTY_LOCKBYTES = 3;
pub const STATFLAG_NONAME = 1;

// THE SHARED BLOCK of HGLOBAL streams and lock bytes
const Shared = struct {
    refs: u32 = 1,
    h: ?*anyopaque,
    size: u64,
    owned: bool, // freed with the last user (fDeleteOnRelease)

    fn release(s: *Shared) void {
        if (b.decr(&s.refs) != 0) return;
        if (s.owned) b.free(s.h);
        zdos.allocator.destroy(s);
    }

    fn bytes(s: *Shared) [*]u8 {
        return @ptrCast(s.h.?);
    }

    // The block exactly n bytes, as Windows reallocates it (programs
    // take GlobalSize of the handle); the handle may change
    // (GetHGlobalFrom* tell)
    fn setSize(s: *Shared, n: u64) bool {
        const cap = if (s.h) |h| b.sizeOf(h) else 0;
        if (n != cap) s.h = b.resize(s.h, @intCast(n)) orelse return false;
        s.size = n;
        return true;
    }
};

fn newShared(h: ?*anyopaque, owned: bool) ?*Shared {
    const s = zdos.allocator.create(Shared) catch return null;
    var hh = h;
    if (hh == null) hh = b.alloc(0) orelse {
        zdos.allocator.destroy(s);
        return null;
    };
    s.* = .{ .h = hh, .size = if (h) |x| b.sizeOf(x) else 0, .owned = owned or h == null };
    return s;
}

// IStream ON AN HGLOBAL

pub const StreamVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    Read: *const fn (*anyopaque, ?*anyopaque, u32, ?*u32) callconv(cc) HRESULT,
    Write: *const fn (*anyopaque, ?*const anyopaque, u32, ?*u32) callconv(cc) HRESULT,
    Seek: *const fn (*anyopaque, i64, u32, ?*u64) callconv(cc) HRESULT,
    SetSize: *const fn (*anyopaque, u64) callconv(cc) HRESULT,
    CopyTo: *const fn (*anyopaque, ?*anyopaque, u64, ?*u64, ?*u64) callconv(cc) HRESULT,
    Commit: *const fn (*anyopaque, u32) callconv(cc) HRESULT,
    Revert: *const fn (*anyopaque) callconv(cc) HRESULT,
    LockRegion: *const fn (*anyopaque, u64, u64, u32) callconv(cc) HRESULT,
    UnlockRegion: *const fn (*anyopaque, u64, u64, u32) callconv(cc) HRESULT,
    Stat: *const fn (*anyopaque, *STATSTG, u32) callconv(cc) HRESULT,
    Clone: *const fn (*anyopaque, *?*anyopaque) callconv(cc) HRESULT,
};

const HStream = extern struct {
    vtbl: *const StreamVtbl = &hstream_vtbl,
    refs: u32 = 1,
    shared: *Shared,
    pos: u64 = 0,

    fn of(p: *anyopaque) *HStream {
        return @ptrCast(@alignCast(p));
    }
};

const hstream_vtbl: StreamVtbl = .{
    .QueryInterface = hsQuery,
    .AddRef = hsAddRef,
    .Release = hsRelease,
    .Read = hsRead,
    .Write = hsWrite,
    .Seek = hsSeek,
    .SetSize = hsSetSize,
    .CopyTo = streamCopyTo,
    .Commit = noCommit,
    .Revert = noRevert,
    .LockRegion = noLock,
    .UnlockRegion = noLock,
    .Stat = hsStat,
    .Clone = hsClone,
};

fn hsQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, b.IID_IStream) or b.eq(id, b.IID_ISequentialStream)) {
        _ = hsAddRef(p);
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn hsAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&HStream.of(p).refs);
}

fn hsRelease(p: *anyopaque) callconv(cc) u32 {
    const s = HStream.of(p);
    const n = b.decr(&s.refs);
    if (n == 0) {
        s.shared.release();
        zdos.allocator.destroy(s);
    }
    return n;
}

fn hsRead(p: *anyopaque, out: ?*anyopaque, n: u32, got: ?*u32) callconv(cc) HRESULT {
    const s = HStream.of(p);
    const dst: [*]u8 = @ptrCast(out orelse return STG_E_INVALIDPOINTER);
    const left = s.shared.size -| s.pos;
    const k: usize = @intCast(@min(left, n));
    @memcpy(dst[0..k], s.shared.bytes()[@intCast(s.pos)..][0..k]);
    s.pos += k;
    if (got) |g| g.* = @intCast(k);
    return b.S_OK;
}

fn hsWrite(p: *anyopaque, data: ?*const anyopaque, n: u32, put: ?*u32) callconv(cc) HRESULT {
    const s = HStream.of(p);
    if (put) |x| x.* = 0;
    if (n == 0) return b.S_OK;
    const src: [*]const u8 = @ptrCast(data orelse return STG_E_INVALIDPOINTER);
    const end = s.pos + n;
    if (end > s.shared.size and !s.shared.setSize(end)) return STG_E_MEDIUMFULL;
    @memcpy(s.shared.bytes()[@intCast(s.pos)..][0..n], src[0..n]);
    s.pos = end;
    if (put) |x| x.* = n;
    return b.S_OK;
}

// STREAM_SEEK_SET 0, CUR 1, END 2
fn seekTo(pos: *u64, size: u64, move: i64, origin: u32, out: ?*u64) HRESULT {
    const base: i64 = switch (origin) {
        0 => 0,
        1 => @intCast(pos.*),
        2 => @intCast(size),
        else => return STG_E_INVALIDFUNCTION,
    };
    const at = base + move;
    if (at < 0) return STG_E_SEEKERROR;
    pos.* = @intCast(at);
    if (out) |o| o.* = pos.*;
    return b.S_OK;
}

fn hsSeek(p: *anyopaque, move: i64, origin: u32, out: ?*u64) callconv(cc) HRESULT {
    const s = HStream.of(p);
    return seekTo(&s.pos, s.shared.size, move, origin, out);
}

fn hsSetSize(p: *anyopaque, n: u64) callconv(cc) HRESULT {
    const s = HStream.of(p);
    return if (s.shared.setSize(n)) b.S_OK else STG_E_MEDIUMFULL;
}

fn noCommit(_: *anyopaque, _: u32) callconv(cc) HRESULT {
    return b.S_OK;
}

fn noRevert(_: *anyopaque) callconv(cc) HRESULT {
    return b.S_OK;
}

// Locking regions isn't supported (Windows' HGLOBAL streams neither)
fn noLock(_: *anyopaque, _: u64, _: u64, _: u32) callconv(cc) HRESULT {
    return STG_E_INVALIDFUNCTION;
}

fn hsStat(p: *anyopaque, st: *STATSTG, _: u32) callconv(cc) HRESULT {
    st.* = .{ .type = STGTY_STREAM, .cbSize = HStream.of(p).shared.size };
    return b.S_OK;
}

fn hsClone(p: *anyopaque, out: *?*anyopaque) callconv(cc) HRESULT {
    const s = HStream.of(p);
    const c = zdos.allocator.create(HStream) catch return b.E_OUTOFMEMORY;
    _ = b.incr(&s.shared.refs);
    c.* = .{ .shared = s.shared, .pos = s.pos };
    out.* = c;
    return b.S_OK;
}

// Every stream's CopyTo, into any other stream through a buffer;
// read and written: the bytes each way
pub fn streamCopyTo(p: *anyopaque, dst: ?*anyopaque, n: u64, read: ?*u64, written: ?*u64) callconv(cc) HRESULT {
    const d = dst orelse return STG_E_INVALIDPOINTER;
    const rd = b.method(*const fn (*anyopaque, ?*anyopaque, u32, ?*u32) callconv(cc) HRESULT, p, 3);
    const wr = b.method(*const fn (*anyopaque, ?*const anyopaque, u32, ?*u32) callconv(cc) HRESULT, d, 4);
    var buf: [4096]u8 = undefined;
    var left = n;
    var r_total: u64 = 0;
    var w_total: u64 = 0;
    while (left > 0) {
        var got: u32 = 0;
        const r = rd(p, &buf, @intCast(@min(left, buf.len)), &got);
        if (r < 0) return r;
        if (got == 0) break;
        r_total += got;
        var put: u32 = 0;
        const w = wr(d, &buf, got, &put);
        w_total += put;
        if (w < 0) return w;
        left -= got;
    }
    if (read) |x| x.* = r_total;
    if (written) |x| x.* = w_total;
    return b.S_OK;
}

pub fn CreateStreamOnHGlobal(h: ?*anyopaque, delete_on_release: i32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    const shared = newShared(h, delete_on_release != 0) orelse return b.E_OUTOFMEMORY;
    const s = zdos.allocator.create(HStream) catch {
        shared.release();
        return b.E_OUTOFMEMORY;
    };
    s.* = .{ .shared = shared };
    o.* = s;
    return b.S_OK;
}

pub fn GetHGlobalFromStream(p: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    const s = p orelse return b.E_INVALIDARG;
    if (@intFromPtr(b.vtbl(s)) != @intFromPtr(&hstream_vtbl)) return b.E_INVALIDARG;
    o.* = HStream.of(s).shared.h;
    return b.S_OK;
}

// ILockBytes

pub const LockBytesVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    ReadAt: *const fn (*anyopaque, u64, ?*anyopaque, u32, ?*u32) callconv(cc) HRESULT,
    WriteAt: *const fn (*anyopaque, u64, ?*const anyopaque, u32, ?*u32) callconv(cc) HRESULT,
    Flush: *const fn (*anyopaque) callconv(cc) HRESULT,
    SetSize: *const fn (*anyopaque, u64) callconv(cc) HRESULT,
    LockRegion: *const fn (*anyopaque, u64, u64, u32) callconv(cc) HRESULT,
    UnlockRegion: *const fn (*anyopaque, u64, u64, u32) callconv(cc) HRESULT,
    Stat: *const fn (*anyopaque, *STATSTG, u32) callconv(cc) HRESULT,
};

const HBytes = extern struct {
    vtbl: *const LockBytesVtbl = &hbytes_vtbl,
    refs: u32 = 1,
    shared: *Shared,

    fn of(p: *anyopaque) *HBytes {
        return @ptrCast(@alignCast(p));
    }
};

const hbytes_vtbl: LockBytesVtbl = .{
    .QueryInterface = lbQuery,
    .AddRef = hbAddRef,
    .Release = hbRelease,
    .ReadAt = hbReadAt,
    .WriteAt = hbWriteAt,
    .Flush = lbFlush,
    .SetSize = hbSetSize,
    .LockRegion = noLock,
    .UnlockRegion = noLock,
    .Stat = hbStat,
};

fn lbQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, b.IID_ILockBytes)) {
        _ = b.addRef(p);
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn hbAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&HBytes.of(p).refs);
}

fn hbRelease(p: *anyopaque) callconv(cc) u32 {
    const s = HBytes.of(p);
    const n = b.decr(&s.refs);
    if (n == 0) {
        s.shared.release();
        zdos.allocator.destroy(s);
    }
    return n;
}

fn hbReadAt(p: *anyopaque, at: u64, out: ?*anyopaque, n: u32, got: ?*u32) callconv(cc) HRESULT {
    const s = HBytes.of(p).shared;
    const dst: [*]u8 = @ptrCast(out orelse return STG_E_INVALIDPOINTER);
    const k: usize = @intCast(@min(s.size -| at, n));
    if (k > 0) @memcpy(dst[0..k], s.bytes()[@intCast(at)..][0..k]);
    if (got) |g| g.* = @intCast(k);
    return b.S_OK;
}

fn hbWriteAt(p: *anyopaque, at: u64, data: ?*const anyopaque, n: u32, put: ?*u32) callconv(cc) HRESULT {
    const s = HBytes.of(p).shared;
    const src: [*]const u8 = @ptrCast(data orelse return STG_E_INVALIDPOINTER);
    if (at + n > s.size and !s.setSize(at + n)) return STG_E_MEDIUMFULL;
    @memcpy(s.bytes()[@intCast(at)..][0..n], src[0..n]);
    if (put) |x| x.* = n;
    return b.S_OK;
}

fn lbFlush(_: *anyopaque) callconv(cc) HRESULT {
    return b.S_OK;
}

fn hbSetSize(p: *anyopaque, n: u64) callconv(cc) HRESULT {
    return if (HBytes.of(p).shared.setSize(n)) b.S_OK else STG_E_MEDIUMFULL;
}

fn hbStat(p: *anyopaque, st: *STATSTG, _: u32) callconv(cc) HRESULT {
    st.* = .{ .type = STGTY_LOCKBYTES, .cbSize = HBytes.of(p).shared.size };
    return b.S_OK;
}

pub fn CreateILockBytesOnHGlobal(h: ?*anyopaque, delete_on_release: i32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    const shared = newShared(h, delete_on_release != 0) orelse return b.E_OUTOFMEMORY;
    const s = zdos.allocator.create(HBytes) catch {
        shared.release();
        return b.E_OUTOFMEMORY;
    };
    s.* = .{ .shared = shared };
    o.* = s;
    return b.S_OK;
}

pub fn GetHGlobalFromILockBytes(p: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    const s = p orelse return b.E_INVALIDARG;
    if (@intFromPtr(b.vtbl(s)) != @intFromPtr(&hbytes_vtbl)) return b.E_INVALIDARG;
    o.* = HBytes.of(s).shared.h;
    return b.S_OK;
}

// ILockBytes ON A FILE (KERNEL's file calls)

const FBytes = extern struct {
    vtbl: *const LockBytesVtbl = &fbytes_vtbl,
    refs: u32 = 1,
    file: usize,
    name: ?[*:0]u16,

    fn of(p: *anyopaque) *FBytes {
        return @ptrCast(@alignCast(p));
    }
};

const fbytes_vtbl: LockBytesVtbl = .{
    .QueryInterface = lbQuery,
    .AddRef = fbAddRef,
    .Release = fbRelease,
    .ReadAt = fbReadAt,
    .WriteAt = fbWriteAt,
    .Flush = fbFlush,
    .SetSize = fbSetSize,
    .LockRegion = noLock,
    .UnlockRegion = noLock,
    .Stat = fbStat,
};

fn fbAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&FBytes.of(p).refs);
}

fn fbRelease(p: *anyopaque) callconv(cc) u32 {
    const s = FBytes.of(p);
    const n = b.decr(&s.refs);
    if (n == 0) {
        if (b.K()) |k| _ = k.CloseHandle(s.file);
        b.free(s.name);
        zdos.allocator.destroy(s);
    }
    return n;
}

fn fbReadAt(p: *anyopaque, at: u64, out: ?*anyopaque, n: u32, got: ?*u32) callconv(cc) HRESULT {
    const s = FBytes.of(p);
    const k = b.K() orelse return STG_E_READFAULT;
    if (got) |g| g.* = 0;
    if (k.SetFilePointerEx(s.file, @intCast(at), null, 0) == 0) return STG_E_SEEKERROR;
    var r: u32 = 0;
    if (k.ReadFile(s.file, out, n, &r, null) == 0) return STG_E_READFAULT;
    if (got) |g| g.* = r;
    return b.S_OK;
}

fn fbWriteAt(p: *anyopaque, at: u64, data: ?*const anyopaque, n: u32, put: ?*u32) callconv(cc) HRESULT {
    const s = FBytes.of(p);
    const k = b.K() orelse return STG_E_WRITEFAULT;
    if (put) |x| x.* = 0;
    if (k.SetFilePointerEx(s.file, @intCast(at), null, 0) == 0) return STG_E_SEEKERROR;
    var w: u32 = 0;
    if (k.WriteFile(s.file, data, n, &w, null) == 0) return STG_E_WRITEFAULT;
    if (put) |x| x.* = w;
    return b.S_OK;
}

fn fbFlush(p: *anyopaque) callconv(cc) HRESULT {
    if (b.K()) |k| _ = k.FlushFileBuffers(FBytes.of(p).file);
    return b.S_OK;
}

fn fbSetSize(p: *anyopaque, n: u64) callconv(cc) HRESULT {
    const s = FBytes.of(p);
    const k = b.K() orelse return STG_E_WRITEFAULT;
    if (k.SetFilePointerEx(s.file, @intCast(n), null, 0) == 0 or k.SetEndOfFile(s.file) == 0) return STG_E_MEDIUMFULL;
    return b.S_OK;
}

fn fbStat(p: *anyopaque, st: *STATSTG, flag: u32) callconv(cc) HRESULT {
    const s = FBytes.of(p);
    var size: i64 = 0;
    if (b.K()) |k| _ = k.GetFileSizeEx(s.file, &size);
    st.* = .{ .type = STGTY_LOCKBYTES, .cbSize = @intCast(@max(size, 0)) };
    if (flag & STATFLAG_NONAME == 0) if (s.name) |nm| {
        st.pwcsName = b.dupWide(std.mem.span(nm));
    };
    return b.S_OK;
}

const GENERIC_READ: u32 = 0x80000000;
const GENERIC_WRITE: u32 = 0x40000000;

// A file's lock bytes; create: CREATE_ALWAYS (else OPEN_EXISTING);
// write: read and write access
pub fn fileBytes(name: [*:0]const u16, create: bool, write: bool, out: *?*anyopaque) HRESULT {
    const k = b.K() orelse return b.E_FAIL;
    const access = GENERIC_READ | (if (write or create) GENERIC_WRITE else 0);
    const h = k.CreateFileW(name, access, 1, null, if (create) 2 else 3, 0x80, 0);
    if (h == zdos.kernel_api.INVALID_HANDLE_VALUE) {
        return b.hr(0x80070000 | (k.GetLastError() & 0xFFFF));
    }
    const s = zdos.allocator.create(FBytes) catch {
        _ = k.CloseHandle(h);
        return b.E_OUTOFMEMORY;
    };
    s.* = .{ .file = h, .name = b.dupWide(std.mem.span(name)) };
    out.* = s;
    return b.S_OK;
}

// CLASS IDs IN STREAMS (16 bytes)

fn streamRead(s: *anyopaque, buf: []u8) HRESULT {
    const rd = b.method(*const fn (*anyopaque, ?*anyopaque, u32, ?*u32) callconv(cc) HRESULT, s, 3);
    var got: u32 = 0;
    const r = rd(s, buf.ptr, @intCast(buf.len), &got);
    if (r < 0) return r;
    return if (got == buf.len) b.S_OK else b.hr(0x80030026); // STG_E_READFAULT-like: short
}

fn streamWrite(s: *anyopaque, buf: []const u8) HRESULT {
    const wr = b.method(*const fn (*anyopaque, ?*const anyopaque, u32, ?*u32) callconv(cc) HRESULT, s, 4);
    var put: u32 = 0;
    return wr(s, buf.ptr, @intCast(buf.len), &put);
}

pub fn WriteClassStm(s: ?*anyopaque, clsid: ?*const GUID) callconv(cc) HRESULT {
    const st = s orelse return b.E_INVALIDARG;
    const c = clsid orelse return b.E_INVALIDARG;
    return streamWrite(st, std.mem.asBytes(c));
}

pub fn ReadClassStm(s: ?*anyopaque, out: ?*GUID) callconv(cc) HRESULT {
    const st = s orelse return b.E_INVALIDARG;
    const o = out orelse return b.E_INVALIDARG;
    var g: GUID = undefined;
    const r = streamRead(st, std.mem.asBytes(&g));
    if (r != b.S_OK) return b.hr(0x80030026); // STG_E_READFAULT
    o.* = g;
    return b.S_OK;
}

// An object saved into a stream: its class, then IPersistStream::Save
pub fn OleSaveToStream(obj: ?*anyopaque, s: ?*anyopaque) callconv(cc) HRESULT {
    const st = s orelse return b.E_INVALIDARG;
    const p = obj orelse return WriteClassStm(st, &std.mem.zeroes(GUID));
    var clsid: GUID = undefined;
    const get_class = b.method(*const fn (*anyopaque, *GUID) callconv(cc) HRESULT, p, 3);
    var r = get_class(p, &clsid);
    if (r < 0) return r;
    r = WriteClassStm(st, &clsid);
    if (r < 0) return r;
    const save = b.method(*const fn (*anyopaque, *anyopaque, i32) callconv(cc) HRESULT, p, 6);
    return save(p, st, 1);
}

// Its class read, the object made (CoCreateInstance), Load called
pub fn OleLoadFromStream(s: ?*anyopaque, id: ?*const GUID, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const st = s orelse return b.E_INVALIDARG;
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    var clsid: GUID = undefined;
    var r = ReadClassStm(st, &clsid);
    if (r < 0) return r;
    const ole = @import("../ole.zig");
    var obj: ?*anyopaque = null;
    r = ole.CoCreateInstance(&clsid, null, 1 | 4, &b.IID_IPersistStream, &obj);
    if (r < 0) return r;
    const load = b.method(*const fn (*anyopaque, *anyopaque) callconv(cc) HRESULT, obj.?, 5);
    r = load(obj.?, st);
    if (r < 0) {
        _ = b.release(obj.?);
        return r;
    }
    r = b.query(obj.?, (id orelse &b.IID_IUnknown).*, o);
    _ = b.release(obj.?);
    return r;
}
