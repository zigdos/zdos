// SAFE ARRAYS: a descriptor (dimensions, element size, locks, the
// data, the bounds) with 16 bytes before it for the element type
// and the interface.
// Bounds kept right-most first, indexes given left-most first; the
// left-most dimension varies fastest.
// Descriptors and data are COM's task memory (KERNEL's blocks).
const std = @import("std");
const zdos = @import("zdos");
const ole = @import("../oleaut.zig");
const o = zdos.ole_api;
const cc = zdos.win32.cc;
const VARIANT = o.VARIANT;
const HRESULT = o.HRESULT;
const GUID = o.GUID;
const BSTR = o.BSTR;

pub const SAFEARRAYBOUND = o.SAFEARRAYBOUND;
pub const SAFEARRAY = o.SAFEARRAY;

fn hr(x: u32) HRESULT {
    return @bitCast(x);
}
const S_OK = zdos.win32.S_OK;
const E_INVALIDARG = zdos.win32.E_INVALIDARG;
const E_OUTOFMEMORY = zdos.win32.E_OUTOFMEMORY;
const E_UNEXPECTED = zdos.win32.E_UNEXPECTED;
const DISP_E_BADINDEX = hr(0x8002000B);
const DISP_E_ARRAYISLOCKED = hr(0x8002000D);
const DISP_E_BADVARTYPE = hr(0x80020008);

const FADF_AUTO = 0x1;
const FADF_STATIC = 0x2;
const FADF_EMBEDDED = 0x4;
const FADF_FIXEDSIZE = 0x10;
const FADF_RECORD = 0x20;
const FADF_HAVEIID = 0x40;
const FADF_HAVEVARTYPE = 0x80;
const FADF_BSTR = 0x100;
const FADF_UNKNOWN = 0x200;
const FADF_DISPATCH = 0x400;
const FADF_VARIANT = 0x800;
const FADF_CREATEVECTOR = 0x2000;

const before = 16; // the type and IID before the descriptor

const IID_IUnknown = GUID{ .Data1 = 0, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };
const IID_IDispatch = GUID{ .Data1 = 0x20400, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };

// An element's size, 0 for types arrays can't hold
pub fn elemSize(vt: u16) u32 {
    return switch (vt) {
        o.VT_I1, o.VT_UI1 => 1,
        o.VT_I2, o.VT_UI2, o.VT_BOOL => 2,
        o.VT_I4, o.VT_UI4, o.VT_R4, o.VT_ERROR, o.VT_INT, o.VT_UINT => 4,
        o.VT_I8, o.VT_UI8, o.VT_R8, o.VT_CY, o.VT_DATE => 8,
        o.VT_BSTR, o.VT_UNKNOWN, o.VT_DISPATCH => @sizeOf(usize),
        o.VT_VARIANT => @sizeOf(VARIANT),
        o.VT_DECIMAL => 16,
        else => 0,
    };
}

fn descSize(dims: u32) usize {
    return @sizeOf(SAFEARRAY) + @as(usize, dims) * @sizeOf(SAFEARRAYBOUND);
}

pub fn bounds(psa: *SAFEARRAY) []SAFEARRAYBOUND {
    const p: [*]SAFEARRAYBOUND = @ptrCast(@alignCast(@as([*]u8, @ptrCast(psa)) + @sizeOf(SAFEARRAY)));
    return p[0..psa.cDims];
}

fn extra(psa: *SAFEARRAY) [*]u8 {
    return @as([*]u8, @ptrCast(psa)) - before;
}

fn count(psa: *SAFEARRAY) usize {
    var n: usize = 1;
    for (bounds(psa)) |bd| n *= bd.cElements;
    return n;
}

pub fn SafeArrayAllocDescriptor(dims: u32, out: ?*?*SAFEARRAY) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    r.* = null;
    if (dims == 0 or dims > 65535) return E_INVALIDARG;
    const raw = ole.alloc(before + descSize(dims)) orelse return E_OUTOFMEMORY;
    @memset(raw[0 .. before + descSize(dims)], 0);
    const psa: *SAFEARRAY = @ptrCast(@alignCast(raw + before));
    psa.cDims = @intCast(dims);
    r.* = psa;
    return S_OK;
}

fn setType(psa: *SAFEARRAY, vt: u16) void {
    const e = extra(psa);
    std.mem.writeInt(u32, e[12..16], vt, .little);
    psa.fFeatures |= FADF_HAVEVARTYPE;
    switch (vt) {
        o.VT_BSTR => psa.fFeatures |= FADF_BSTR,
        o.VT_VARIANT => psa.fFeatures |= FADF_VARIANT,
        o.VT_UNKNOWN, o.VT_DISPATCH => {
            psa.fFeatures |= @as(u16, if (vt == o.VT_UNKNOWN) FADF_UNKNOWN else FADF_DISPATCH) | FADF_HAVEIID;
            psa.fFeatures &= ~@as(u16, FADF_HAVEVARTYPE);
            const iid = if (vt == o.VT_UNKNOWN) IID_IUnknown else IID_IDispatch;
            @memcpy(e[0..16], std.mem.asBytes(&iid));
        },
        else => {},
    }
}

pub fn SafeArrayAllocDescriptorEx(vt: u16, dims: u32, out: ?*?*SAFEARRAY) callconv(cc) HRESULT {
    const size = elemSize(vt);
    if (size == 0) return DISP_E_BADVARTYPE;
    const r = SafeArrayAllocDescriptor(dims, out);
    if (r != S_OK) return r;
    out.?.*.?.cbElements = size;
    setType(out.?.*.?, vt);
    return S_OK;
}

pub fn SafeArrayAllocData(sa: ?*SAFEARRAY) callconv(cc) HRESULT {
    const psa = sa orelse return E_INVALIDARG;
    const n = count(psa) * psa.cbElements;
    const p = ole.alloc(n) orelse return E_OUTOFMEMORY;
    @memset(p[0..n], 0);
    psa.pvData = p;
    return S_OK;
}

fn create(vt: u16, dims: u32, given: ?[*]const SAFEARRAYBOUND) ?*SAFEARRAY {
    const bd = given orelse return null;
    var psa: ?*SAFEARRAY = null;
    if (SafeArrayAllocDescriptorEx(vt, dims, &psa) != S_OK) return null;
    const s = psa.?;
    // stored the other way round:
    for (bounds(s), 0..) |*x, i| x.* = bd[dims - 1 - i];
    if (SafeArrayAllocData(s) != S_OK) {
        _ = SafeArrayDestroyDescriptor(s);
        return null;
    }
    return s;
}

pub fn SafeArrayCreate(vt: u16, dims: u32, bd: ?[*]const SAFEARRAYBOUND) callconv(cc) ?*SAFEARRAY {
    if (dims == 0) return null;
    return create(vt, dims, bd);
}

pub fn SafeArrayCreateEx(vt: u16, dims: u32, bd: ?[*]const SAFEARRAYBOUND, ex: ?*anyopaque) callconv(cc) ?*SAFEARRAY {
    const s = SafeArrayCreate(vt, dims, bd) orelse return null;
    if (ex) |e| if (vt == o.VT_UNKNOWN or vt == o.VT_DISPATCH) {
        @memcpy(extra(s)[0..16], @as([*]const u8, @ptrCast(e))[0..16]);
    };
    return s;
}

pub fn SafeArrayCreateVector(vt: u16, lbound: i32, n: u32) callconv(cc) ?*SAFEARRAY {
    const bd = [1]SAFEARRAYBOUND{.{ .cElements = n, .lLbound = lbound }};
    const s = create(vt, 1, &bd) orelse return null;
    s.fFeatures |= FADF_CREATEVECTOR;
    return s;
}

pub fn SafeArrayCreateVectorEx(vt: u16, lbound: i32, n: u32, ex: ?*anyopaque) callconv(cc) ?*SAFEARRAY {
    const s = SafeArrayCreateVector(vt, lbound, n) orelse return null;
    if (ex) |e| if (vt == o.VT_UNKNOWN or vt == o.VT_DISPATCH) {
        @memcpy(extra(s)[0..16], @as([*]const u8, @ptrCast(e))[0..16]);
    };
    return s;
}

fn vcall(p: *anyopaque, slot: usize) u32 {
    const vt: [*]const usize = @as(*const [*]const usize, @ptrCast(@alignCast(p))).*;
    const f: *const fn (*anyopaque) callconv(cc) u32 = @ptrFromInt(vt[slot]);
    return f(p);
}

// The elements' own memory released (strings, objects, variants)
fn clearElements(psa: *SAFEARRAY) void {
    const data: [*]u8 = @ptrCast(psa.pvData orelse return);
    const n = count(psa);
    const f = psa.fFeatures;
    if (f & FADF_BSTR != 0) {
        const p: [*]BSTR = @ptrCast(@alignCast(data));
        for (p[0..n]) |*s| {
            ole.SysFreeString(s.*);
            s.* = null;
        }
    } else if (f & (FADF_UNKNOWN | FADF_DISPATCH) != 0) {
        const p: [*]?*anyopaque = @ptrCast(@alignCast(data));
        for (p[0..n]) |*x| {
            if (x.*) |q| _ = vcall(q, 2);
            x.* = null;
        }
    } else if (f & FADF_VARIANT != 0) {
        const p: [*]VARIANT = @ptrCast(@alignCast(data));
        for (p[0..n]) |*v| _ = ole.VariantClear(v);
    }
}

pub fn SafeArrayDestroyData(sa: ?*SAFEARRAY) callconv(cc) HRESULT {
    const psa = sa orelse return E_INVALIDARG;
    if (psa.cLocks > 0) return DISP_E_ARRAYISLOCKED;
    clearElements(psa);
    if (psa.fFeatures & (FADF_STATIC | FADF_AUTO | FADF_EMBEDDED) == 0) {
        ole.free(psa.pvData);
        psa.pvData = null;
    }
    return S_OK;
}

pub fn SafeArrayDestroyDescriptor(sa: ?*SAFEARRAY) callconv(cc) HRESULT {
    const psa = sa orelse return E_INVALIDARG;
    if (psa.cLocks > 0) return DISP_E_ARRAYISLOCKED;
    if (psa.fFeatures & (FADF_STATIC | FADF_AUTO | FADF_EMBEDDED) == 0) ole.free(extra(psa));
    return S_OK;
}

pub fn SafeArrayDestroy(sa: ?*SAFEARRAY) callconv(cc) HRESULT {
    const psa = sa orelse return S_OK;
    if (psa.cLocks > 0) return DISP_E_ARRAYISLOCKED;
    const r = SafeArrayDestroyData(psa);
    if (r != S_OK) return r;
    return SafeArrayDestroyDescriptor(psa);
}

pub fn SafeArrayGetDim(sa: ?*SAFEARRAY) callconv(cc) u32 {
    return if (sa) |s| s.cDims else 0;
}

pub fn SafeArrayGetElemsize(sa: ?*SAFEARRAY) callconv(cc) u32 {
    return if (sa) |s| s.cbElements else 0;
}

// Dimension n (1: the left-most)
fn bound(sa: ?*SAFEARRAY, n: u32) ?*SAFEARRAYBOUND {
    const s = sa orelse return null;
    if (n == 0 or n > s.cDims) return null;
    return &bounds(s)[s.cDims - n];
}

pub fn SafeArrayGetLBound(sa: ?*SAFEARRAY, n: u32, out: ?*i32) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    if (sa == null) return E_INVALIDARG;
    const bd = bound(sa, n) orelse return DISP_E_BADINDEX;
    r.* = bd.lLbound;
    return S_OK;
}

pub fn SafeArrayGetUBound(sa: ?*SAFEARRAY, n: u32, out: ?*i32) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    if (sa == null) return E_INVALIDARG;
    const bd = bound(sa, n) orelse return DISP_E_BADINDEX;
    r.* = bd.lLbound +% @as(i32, @bitCast(bd.cElements)) -% 1;
    return S_OK;
}

pub fn SafeArrayLock(sa: ?*SAFEARRAY) callconv(cc) HRESULT {
    const psa = sa orelse return E_INVALIDARG;
    if (psa.cLocks == 0xFFFF) return E_UNEXPECTED;
    psa.cLocks += 1;
    return S_OK;
}

pub fn SafeArrayUnlock(sa: ?*SAFEARRAY) callconv(cc) HRESULT {
    const psa = sa orelse return E_INVALIDARG;
    if (psa.cLocks == 0) return E_UNEXPECTED;
    psa.cLocks -= 1;
    return S_OK;
}

pub fn SafeArrayAccessData(sa: ?*SAFEARRAY, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    const l = SafeArrayLock(sa);
    if (l != S_OK) {
        r.* = null;
        return l;
    }
    r.* = sa.?.pvData;
    return S_OK;
}

pub fn SafeArrayUnaccessData(sa: ?*SAFEARRAY) callconv(cc) HRESULT {
    return SafeArrayUnlock(sa);
}

// The element at the indexes (left-most dimension first)
fn offsetOf(psa: *SAFEARRAY, idx: [*]const i32) ?usize {
    const bd = bounds(psa);
    var at: usize = 0;
    var stride: usize = 1;
    var d: usize = 0;
    while (d < psa.cDims) : (d += 1) {
        const b = bd[psa.cDims - 1 - d];
        const i = @as(i64, idx[d]) - b.lLbound;
        if (i < 0 or i >= b.cElements) return null;
        at += @as(usize, @intCast(i)) * stride;
        stride *= b.cElements;
    }
    return at * psa.cbElements;
}

pub fn SafeArrayPtrOfIndex(sa: ?*SAFEARRAY, idx: ?[*]const i32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const psa = sa orelse return E_INVALIDARG;
    const ix = idx orelse return E_INVALIDARG;
    const r = out orelse return E_INVALIDARG;
    if (psa.cDims == 0) return E_INVALIDARG;
    const at = offsetOf(psa, ix) orelse return DISP_E_BADINDEX;
    r.* = @as([*]u8, @ptrCast(psa.pvData orelse return E_UNEXPECTED)) + at;
    return S_OK;
}

pub fn SafeArrayGetElement(sa: ?*SAFEARRAY, idx: ?[*]const i32, out: ?*anyopaque) callconv(cc) HRESULT {
    const psa = sa orelse return E_INVALIDARG;
    const dst = out orelse return E_INVALIDARG;
    var p: ?*anyopaque = null;
    const r = SafeArrayPtrOfIndex(psa, idx, &p);
    if (r != S_OK) return r;
    const f = psa.fFeatures;
    if (f & FADF_BSTR != 0) {
        const s: *const BSTR = @ptrCast(@alignCast(p.?));
        const d: *BSTR = @ptrCast(@alignCast(dst));
        d.* = null;
        if (s.*) |b| d.* = ole.SysAllocStringByteLen(@ptrCast(b), ole.SysStringByteLen(b)) orelse return E_OUTOFMEMORY;
    } else if (f & (FADF_UNKNOWN | FADF_DISPATCH) != 0) {
        const s: *const ?*anyopaque = @ptrCast(@alignCast(p.?));
        @as(*?*anyopaque, @ptrCast(@alignCast(dst))).* = s.*;
        if (s.*) |q| _ = vcall(q, 1);
    } else if (f & FADF_VARIANT != 0) {
        const d: *VARIANT = @ptrCast(@alignCast(dst));
        ole.VariantInit(d);
        return ole.VariantCopy(d, @ptrCast(@alignCast(p.?)));
    } else {
        @memcpy(@as([*]u8, @ptrCast(dst))[0..psa.cbElements], @as([*]const u8, @ptrCast(p.?))[0..psa.cbElements]);
    }
    return S_OK;
}

// Strings and objects are given as themselves, variants and the
// rest by address
pub fn SafeArrayPutElement(sa: ?*SAFEARRAY, idx: ?[*]const i32, value: ?*anyopaque) callconv(cc) HRESULT {
    const psa = sa orelse return E_INVALIDARG;
    var p: ?*anyopaque = null;
    const r = SafeArrayPtrOfIndex(psa, idx, &p);
    if (r != S_OK) return r;
    const f = psa.fFeatures;
    if (f & FADF_BSTR != 0) {
        const d: *BSTR = @ptrCast(@alignCast(p.?));
        const src: BSTR = @ptrCast(@alignCast(value));
        const n: BSTR = if (src) |b| ole.SysAllocStringByteLen(@ptrCast(b), ole.SysStringByteLen(b)) orelse return E_OUTOFMEMORY else null;
        ole.SysFreeString(d.*);
        d.* = n;
    } else if (f & (FADF_UNKNOWN | FADF_DISPATCH) != 0) {
        const d: *?*anyopaque = @ptrCast(@alignCast(p.?));
        if (value) |q| _ = vcall(q, 1);
        if (d.*) |old| _ = vcall(old, 2);
        d.* = value;
    } else if (f & FADF_VARIANT != 0) {
        return ole.VariantCopy(@ptrCast(@alignCast(p.?)), @ptrCast(@alignCast(value orelse return E_INVALIDARG)));
    } else {
        const src: [*]const u8 = @ptrCast(value orelse return E_INVALIDARG);
        @memcpy(@as([*]u8, @ptrCast(p.?))[0..psa.cbElements], src[0..psa.cbElements]);
    }
    return S_OK;
}

// The elements copied into another array of the same shape
pub fn SafeArrayCopyData(sa: ?*SAFEARRAY, out: ?*SAFEARRAY) callconv(cc) HRESULT {
    const src = sa orelse return E_INVALIDARG;
    const dst = out orelse return E_INVALIDARG;
    if (src.cDims != dst.cDims or src.cbElements != dst.cbElements) return E_INVALIDARG;
    for (bounds(src), bounds(dst)) |x, y| if (x.cElements != y.cElements) return E_INVALIDARG;
    const n = count(src);
    if (n == 0) return S_OK;
    const s: [*]u8 = @ptrCast(src.pvData orelse return E_INVALIDARG);
    const d: [*]u8 = @ptrCast(dst.pvData orelse return E_INVALIDARG);
    clearElements(dst);
    const f = src.fFeatures;
    if (f & FADF_BSTR != 0) {
        const sp: [*]const BSTR = @ptrCast(@alignCast(s));
        const dp: [*]BSTR = @ptrCast(@alignCast(d));
        for (0..n) |i| dp[i] = if (sp[i]) |b| ole.SysAllocStringByteLen(@ptrCast(b), ole.SysStringByteLen(b)) else null;
    } else if (f & FADF_VARIANT != 0) {
        const sp: [*]const VARIANT = @ptrCast(@alignCast(s));
        const dp: [*]VARIANT = @ptrCast(@alignCast(d));
        for (0..n) |i| {
            ole.VariantInit(&dp[i]);
            const r = ole.VariantCopy(&dp[i], &sp[i]);
            if (r != S_OK) return r;
        }
    } else {
        @memcpy(d[0 .. n * src.cbElements], s[0 .. n * src.cbElements]);
        if (f & (FADF_UNKNOWN | FADF_DISPATCH) != 0) {
            const dp: [*]?*anyopaque = @ptrCast(@alignCast(d));
            for (dp[0..n]) |x| if (x) |q| {
                _ = vcall(q, 1);
            };
        }
    }
    return S_OK;
}

pub fn SafeArrayCopy(sa: ?*SAFEARRAY, out: ?*?*SAFEARRAY) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    r.* = null;
    const src = sa orelse return S_OK;
    var dst: ?*SAFEARRAY = null;
    var res = SafeArrayAllocDescriptor(src.cDims, &dst);
    if (res != S_OK) return res;
    const d = dst.?;
    @memcpy(extra(d)[0..before], extra(src)[0..before]);
    d.fFeatures = src.fFeatures & ~@as(u16, FADF_STATIC | FADF_AUTO | FADF_EMBEDDED | FADF_FIXEDSIZE);
    d.cbElements = src.cbElements;
    @memcpy(bounds(d), bounds(src));
    res = SafeArrayAllocData(d);
    if (res == S_OK and src.pvData != null) res = SafeArrayCopyData(src, d);
    if (res != S_OK) {
        _ = SafeArrayDestroy(d);
        return res;
    }
    r.* = d;
    return S_OK;
}

// The right-most dimension's bound changed (the data kept, new
// elements zero, those cut off released)
pub fn SafeArrayRedim(sa: ?*SAFEARRAY, nb: ?*const SAFEARRAYBOUND) callconv(cc) HRESULT {
    const psa = sa orelse return E_INVALIDARG;
    const b = nb orelse return E_INVALIDARG;
    if (psa.cLocks > 0) return DISP_E_ARRAYISLOCKED;
    if (psa.fFeatures & FADF_FIXEDSIZE != 0) return DISP_E_ARRAYISLOCKED;
    const bd = bounds(psa);
    const old_n = count(psa);
    const inner = if (bd[0].cElements == 0) 0 else old_n / bd[0].cElements;
    const new_n = inner * b.cElements;
    if (new_n < old_n) {
        // the elements cut off released:
        const cut: *SAFEARRAY = psa;
        const keep = bd[0];
        const data: [*]u8 = @ptrCast(psa.pvData orelse return E_UNEXPECTED);
        const saved = psa.pvData;
        psa.pvData = data + new_n * psa.cbElements;
        bd[0].cElements = @intCast((old_n - new_n) / @max(inner, 1));
        clearElements(cut);
        psa.pvData = saved;
        bd[0] = keep;
    }
    const size = new_n * psa.cbElements;
    const p = ole.alloc(size) orelse return E_OUTOFMEMORY;
    @memset(p[0..size], 0);
    if (psa.pvData) |old| {
        const k = @min(old_n, new_n) * psa.cbElements;
        @memcpy(p[0..k], @as([*]const u8, @ptrCast(old))[0..k]);
        ole.free(old);
    }
    psa.pvData = p;
    bd[0] = b.*;
    return S_OK;
}

pub fn SafeArrayGetVartype(sa: ?*SAFEARRAY, out: ?*u16) callconv(cc) HRESULT {
    const psa = sa orelse return E_INVALIDARG;
    const r = out orelse return E_INVALIDARG;
    const f = psa.fFeatures;
    if (f & FADF_HAVEVARTYPE != 0) {
        r.* = @truncate(std.mem.readInt(u32, extra(psa)[12..16], .little));
    } else if (f & FADF_RECORD != 0) {
        r.* = o.VT_RECORD;
    } else if (f & FADF_BSTR != 0) {
        r.* = o.VT_BSTR;
    } else if (f & FADF_UNKNOWN != 0) {
        r.* = o.VT_UNKNOWN;
    } else if (f & FADF_DISPATCH != 0) {
        r.* = o.VT_DISPATCH;
    } else if (f & FADF_VARIANT != 0) {
        r.* = o.VT_VARIANT;
    } else return E_INVALIDARG;
    return S_OK;
}

pub fn SafeArraySetIID(sa: ?*SAFEARRAY, iid: ?*const GUID) callconv(cc) HRESULT {
    const psa = sa orelse return E_INVALIDARG;
    const g = iid orelse return E_INVALIDARG;
    if (psa.fFeatures & FADF_HAVEIID == 0) return E_INVALIDARG;
    @memcpy(extra(psa)[0..16], std.mem.asBytes(g));
    return S_OK;
}

pub fn SafeArrayGetIID(sa: ?*SAFEARRAY, out: ?*GUID) callconv(cc) HRESULT {
    const psa = sa orelse return E_INVALIDARG;
    const g = out orelse return E_INVALIDARG;
    if (psa.fFeatures & FADF_HAVEIID == 0) return E_INVALIDARG;
    @memcpy(std.mem.asBytes(g), extra(psa)[0..16]);
    return S_OK;
}
