// THE OLE CLIPBOARD on USER's: a data object's HGLOBAL formats put on
// it at once (as OleFlushClipboard would; no delayed rendering), the
// object kept as the current one until the clipboard changes; the
// clipboard read back as a data object (its standard formats and
// those OLE registered).
const std = @import("std");
const zdos = @import("zdos");
const b = @import("base.zig");
const cc = b.cc;
const GUID = b.GUID;
const HRESULT = b.HRESULT;
const a = zdos.allocator;
const STGMEDIUM = zdos.ole_api.STGMEDIUM;

const CLIPBRD_E_CANT_OPEN = b.hr(0x800401D0);
const CLIPBRD_E_CANT_SET = b.hr(0x800401D2);
const DV_E_FORMATETC = b.hr(0x80040064);
const DV_E_TYMED = b.hr(0x80040069);
const OLE_E_ADVISENOTSUPPORTED = b.hr(0x80040003);
const TYMED_HGLOBAL: u32 = 1;
const IID_IEnumFORMATETC = b.ole(0x00000103);

const FORMATETC = extern struct { cfFormat: u16, ptd: ?*anyopaque = null, dwAspect: u32 = 1, lindex: i32 = -1, tymed: u32 = TYMED_HGLOBAL };

var current: ?*anyopaque = null;
var current_seq: u32 = 0;

fn copyBlock(h: usize) usize {
    if (h == 0) return 0;
    const src: *anyopaque = @ptrFromInt(h);
    const n = b.sizeOf(src);
    const d = b.alloc(n) orelse return 0;
    @memcpy(d[0..n], @as([*]const u8, @ptrCast(src))[0..n]);
    return @intFromPtr(d);
}

// The object's HGLOBAL formats (IEnumFORMATETC from EnumFormatEtc,
// slot 8) onto the open clipboard
fn render(obj: *anyopaque, u: *const zdos.user_api.Api) void {
    var en: ?*anyopaque = null;
    const enum_fmt = b.method(*const fn (*anyopaque, u32, *?*anyopaque) callconv(cc) HRESULT, obj, 8);
    if (enum_fmt(obj, 1, &en) != b.S_OK or en == null) return;
    defer _ = b.release(en.?);
    const next = b.method(*const fn (*anyopaque, u32, [*]FORMATETC, ?*u32) callconv(cc) HRESULT, en.?, 3);
    const get = b.method(*const fn (*anyopaque, *const FORMATETC, *STGMEDIUM) callconv(cc) HRESULT, obj, 3);
    var guard: u32 = 0;
    while (guard < 256) : (guard += 1) {
        var f: [1]FORMATETC = undefined;
        var got: u32 = 0;
        if (next(en.?, 1, &f, &got) != b.S_OK or got == 0) break;
        if (f[0].tymed & TYMED_HGLOBAL == 0) continue;
        var want = f[0];
        want.tymed = TYMED_HGLOBAL;
        var m: STGMEDIUM = .{ .tymed = 0, .data = 0, .pUnkForRelease = null };
        if (get(obj, &want, &m) != b.S_OK) continue;
        if (m.tymed == TYMED_HGLOBAL and m.data != 0) {
            // the clipboard takes a block of its own:
            const h = if (m.pUnkForRelease == null) m.data else copyBlock(m.data);
            if (h != 0) _ = u.SetClipboardData(want.cfFormat, h);
            if (m.pUnkForRelease) |r| _ = b.release(r);
        } else @import("../ole.zig").ReleaseStgMedium(&m);
    }
}

pub fn OleSetClipboard(obj: ?*anyopaque) callconv(cc) HRESULT {
    const u = b.U() orelse return CLIPBRD_E_CANT_OPEN;
    if (u.OpenClipboard(0) == 0) return CLIPBRD_E_CANT_OPEN;
    const old = current;
    current = null;
    if (obj == null and old != null and u.GetClipboardSequenceNumber() != current_seq) {
        // someone else's data on it now, left alone:
        _ = u.CloseClipboard();
        _ = b.release(old.?);
        return b.S_OK;
    }
    _ = u.EmptyClipboard();
    if (obj) |o| render(o, u);
    _ = u.CloseClipboard();
    if (old) |x| _ = b.release(x);
    if (obj) |o| {
        _ = b.addRef(o);
        current = o;
        current_seq = u.GetClipboardSequenceNumber();
    }
    return b.S_OK;
}

// The data is on the clipboard already: the object let go
pub fn OleFlushClipboard() callconv(cc) HRESULT {
    const old = current orelse return b.S_OK;
    current = null;
    _ = b.release(old);
    return b.S_OK;
}

fn stillCurrent() ?*anyopaque {
    const c = current orelse return null;
    const u = b.U() orelse return null;
    return if (u.GetClipboardSequenceNumber() == current_seq) c else null;
}

pub fn OleIsCurrentClipboard(obj: ?*anyopaque) callconv(cc) HRESULT {
    const o = obj orelse return b.S_FALSE;
    return if (stillCurrent() == o) b.S_OK else b.S_FALSE;
}

pub fn OleGetClipboard(out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    if (stillCurrent()) |c| {
        _ = b.addRef(c);
        o.* = c;
        return b.S_OK;
    }
    _ = b.U() orelse return CLIPBRD_E_CANT_OPEN;
    const d = a.create(Clip) catch return b.E_OUTOFMEMORY;
    d.* = .{};
    o.* = d;
    return b.S_OK;
}

// CF_BITMAP and CF_PALETTE are GDI objects, a bitmap copied by
// USER's CopyImage, the rest HGLOBAL blocks, copied
pub fn OleDuplicateData(h: usize, cf: u16, _: u32) callconv(cc) usize {
    if (h == 0) return 0;
    switch (cf) {
        2 => {
            const u = b.U() orelse return 0;
            return u.CopyImage(h, 0, 0, 0, 0);
        },
        3, 9, 14 => return 0, // metafiles and palettes: not duplicated here
        else => return copyBlock(h),
    }
}

// THE CLIPBOARD AS A DATA OBJECT

const DataVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    GetData: *const fn (*anyopaque, ?*const FORMATETC, ?*STGMEDIUM) callconv(cc) HRESULT,
    GetDataHere: *const fn (*anyopaque, ?*const FORMATETC, ?*STGMEDIUM) callconv(cc) HRESULT,
    QueryGetData: *const fn (*anyopaque, ?*const FORMATETC) callconv(cc) HRESULT,
    GetCanonicalFormatEtc: *const fn (*anyopaque, ?*const FORMATETC, ?*FORMATETC) callconv(cc) HRESULT,
    SetData: *const fn (*anyopaque, ?*const FORMATETC, ?*STGMEDIUM, i32) callconv(cc) HRESULT,
    EnumFormatEtc: *const fn (*anyopaque, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    DAdvise: *const fn (*anyopaque, ?*const FORMATETC, u32, ?*anyopaque, ?*u32) callconv(cc) HRESULT,
    DUnadvise: *const fn (*anyopaque, u32) callconv(cc) HRESULT,
    EnumDAdvise: *const fn (*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
};

const Clip = extern struct {
    vtbl: *const DataVtbl = &clip_vtbl,
    refs: u32 = 1,

    fn of(p: *anyopaque) *Clip {
        return @ptrCast(@alignCast(p));
    }
};

const clip_vtbl: DataVtbl = .{
    .QueryInterface = clQuery,
    .AddRef = clAddRef,
    .Release = clRelease,
    .GetData = clGet,
    .GetDataHere = clGetHere,
    .QueryGetData = clQueryGet,
    .GetCanonicalFormatEtc = clCanonical,
    .SetData = clSet,
    .EnumFormatEtc = clEnum,
    .DAdvise = clAdvise,
    .DUnadvise = clUnadvise,
    .EnumDAdvise = clEnumAdvise,
};

fn clQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, b.IID_IDataObject)) {
        _ = clAddRef(p);
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn clAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&Clip.of(p).refs);
}

fn clRelease(p: *anyopaque) callconv(cc) u32 {
    const c = Clip.of(p);
    const n = b.decr(&c.refs);
    if (n == 0) a.destroy(c);
    return n;
}

fn clGet(_: *anyopaque, fmt: ?*const FORMATETC, m: ?*STGMEDIUM) callconv(cc) HRESULT {
    const f = fmt orelse return b.E_INVALIDARG;
    const out = m orelse return b.E_INVALIDARG;
    out.* = .{ .tymed = 0, .data = 0, .pUnkForRelease = null };
    if (f.tymed & TYMED_HGLOBAL == 0) return DV_E_TYMED;
    const u = b.U() orelse return CLIPBRD_E_CANT_OPEN;
    if (u.OpenClipboard(0) == 0) return CLIPBRD_E_CANT_OPEN;
    defer _ = u.CloseClipboard();
    const h = u.GetClipboardData(f.cfFormat);
    if (h == 0) return DV_E_FORMATETC;
    const copy = copyBlock(h);
    if (copy == 0) return b.E_OUTOFMEMORY;
    out.* = .{ .tymed = TYMED_HGLOBAL, .data = copy, .pUnkForRelease = null };
    return b.S_OK;
}

fn clGetHere(_: *anyopaque, _: ?*const FORMATETC, _: ?*STGMEDIUM) callconv(cc) HRESULT {
    return b.E_NOTIMPL;
}

fn clQueryGet(_: *anyopaque, fmt: ?*const FORMATETC) callconv(cc) HRESULT {
    const f = fmt orelse return b.E_INVALIDARG;
    if (f.tymed & TYMED_HGLOBAL == 0) return DV_E_TYMED;
    const u = b.U() orelse return DV_E_FORMATETC;
    return if (u.IsClipboardFormatAvailable(f.cfFormat) != 0) b.S_OK else DV_E_FORMATETC;
}

fn clCanonical(_: *anyopaque, _: ?*const FORMATETC, out: ?*FORMATETC) callconv(cc) HRESULT {
    if (out) |o| o.ptd = null;
    return b.hr(0x00040130); // DATA_S_SAMEFORMATETC
}

fn clSet(_: *anyopaque, _: ?*const FORMATETC, _: ?*STGMEDIUM, _: i32) callconv(cc) HRESULT {
    return b.E_NOTIMPL;
}

fn clAdvise(_: *anyopaque, _: ?*const FORMATETC, _: u32, _: ?*anyopaque, _: ?*u32) callconv(cc) HRESULT {
    return OLE_E_ADVISENOTSUPPORTED;
}

fn clUnadvise(_: *anyopaque, _: u32) callconv(cc) HRESULT {
    return OLE_E_ADVISENOTSUPPORTED;
}

fn clEnumAdvise(_: *anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return OLE_E_ADVISENOTSUPPORTED;
}

// The formats now on it: the standard ones (1 to 17), then OLE's
// registered names
const ole_formats = [_][]const u8{ "Embedded Object", "Embed Source", "Link Source", "Object Descriptor", "Link Source Descriptor", "Ole Private Data", "Rich Text Format", "HTML Format", "FileNameW", "FileName", "Shell IDList Array", "Preferred DropEffect" };

const FmtEnumVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    Next: *const fn (*anyopaque, u32, [*]FORMATETC, ?*u32) callconv(cc) HRESULT,
    Skip: *const fn (*anyopaque, u32) callconv(cc) HRESULT,
    Reset: *const fn (*anyopaque) callconv(cc) HRESULT,
    Clone: *const fn (*anyopaque, *?*anyopaque) callconv(cc) HRESULT,
};

const FmtEnum = extern struct {
    vtbl: *const FmtEnumVtbl = &fmt_enum_vtbl,
    refs: u32 = 1,
    formats: [32]u16 = undefined,
    count: usize = 0,
    at: usize = 0,

    fn of(p: *anyopaque) *FmtEnum {
        return @ptrCast(@alignCast(p));
    }
};

const fmt_enum_vtbl: FmtEnumVtbl = .{
    .QueryInterface = feQuery,
    .AddRef = feAddRef,
    .Release = feRelease,
    .Next = feNext,
    .Skip = feSkip,
    .Reset = feReset,
    .Clone = feClone,
};

fn clEnum(_: *anyopaque, dir: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const o = out orelse return b.E_INVALIDARG;
    o.* = null;
    if (dir != 1) return b.E_NOTIMPL;
    const u = b.U() orelse return CLIPBRD_E_CANT_OPEN;
    const e = a.create(FmtEnum) catch return b.E_OUTOFMEMORY;
    e.* = .{};
    var cf: u16 = 1;
    while (cf <= 17) : (cf += 1) {
        if (u.IsClipboardFormatAvailable(cf) != 0) {
            e.formats[e.count] = cf;
            e.count += 1;
        }
    }
    for (ole_formats) |name| {
        var w: [32:0]u16 = undefined;
        const n = zdos.win32.toWide(name, w[0..31]);
        w[n] = 0;
        const id = u.RegisterClipboardFormatW(&w);
        if (id != 0 and u.IsClipboardFormatAvailable(id) != 0 and e.count < e.formats.len) {
            e.formats[e.count] = @intCast(id);
            e.count += 1;
        }
    }
    o.* = e;
    return b.S_OK;
}

fn feQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (b.eq(id, b.IID_IUnknown) or b.eq(id, IID_IEnumFORMATETC)) {
        _ = feAddRef(p);
        out.* = p;
        return b.S_OK;
    }
    out.* = null;
    return b.E_NOINTERFACE;
}

fn feAddRef(p: *anyopaque) callconv(cc) u32 {
    return b.incr(&FmtEnum.of(p).refs);
}

fn feRelease(p: *anyopaque) callconv(cc) u32 {
    const e = FmtEnum.of(p);
    const n = b.decr(&e.refs);
    if (n == 0) a.destroy(e);
    return n;
}

fn feNext(p: *anyopaque, n: u32, out: [*]FORMATETC, got: ?*u32) callconv(cc) HRESULT {
    const e = FmtEnum.of(p);
    var k: u32 = 0;
    while (k < n and e.at < e.count) : (k += 1) {
        out[k] = .{ .cfFormat = e.formats[e.at] };
        e.at += 1;
    }
    if (got) |g| g.* = k;
    return if (k == n) b.S_OK else b.S_FALSE;
}

fn feSkip(p: *anyopaque, n: u32) callconv(cc) HRESULT {
    const e = FmtEnum.of(p);
    e.at = @min(e.at + n, e.count);
    return if (e.at < e.count) b.S_OK else b.S_FALSE;
}

fn feReset(p: *anyopaque) callconv(cc) HRESULT {
    FmtEnum.of(p).at = 0;
    return b.S_OK;
}

fn feClone(p: *anyopaque, out: *?*anyopaque) callconv(cc) HRESULT {
    const e = FmtEnum.of(p);
    const c = a.create(FmtEnum) catch return b.E_OUTOFMEMORY;
    c.* = e.*;
    c.refs = 1;
    out.* = c;
    return b.S_OK;
}

// Whether an object could be made from the data: OLE's own formats
// (S_OK), a picture only (OLE_S_STATIC), else S_FALSE
fn hasFormat(data: *anyopaque, cf: u16) bool {
    const q = b.method(*const fn (*anyopaque, *const FORMATETC) callconv(cc) HRESULT, data, 5);
    var f: FORMATETC = .{ .cfFormat = cf, .tymed = 0xFF };
    return q(data, &f) == b.S_OK;
}

fn registeredFormat(name: []const u8) u16 {
    const u = b.U() orelse return 0;
    var w: [32:0]u16 = undefined;
    const n = zdos.win32.toWide(name, w[0..31]);
    w[n] = 0;
    return @intCast(u.RegisterClipboardFormatW(&w));
}

pub fn OleQueryCreateFromData(data: ?*anyopaque) callconv(cc) HRESULT {
    const d = data orelse return b.E_INVALIDARG;
    for ([_][]const u8{ "Embedded Object", "Embed Source", "FileName", "FileNameW" }) |name| {
        const cf = registeredFormat(name);
        if (cf != 0 and hasFormat(d, cf)) return b.S_OK;
    }
    for ([_]u16{ 2, 3, 8, 14 }) |cf| if (hasFormat(d, cf)) return b.hr(0x00040001);
    return b.S_FALSE;
}

pub fn OleQueryLinkFromData(data: ?*anyopaque) callconv(cc) HRESULT {
    const d = data orelse return b.E_INVALIDARG;
    const cf = registeredFormat("Link Source");
    return if (cf != 0 and hasFormat(d, cf)) b.S_OK else b.S_FALSE;
}
