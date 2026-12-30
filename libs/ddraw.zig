// DDRAW.ZDL: DirectDraw as the hardware emulation layer: surfaces
// in memory (video memory too), blits, colour keys, palettes,
// clippers and flipping, the primary surface shown in the
// cooperative window through GDI, scaled to it in full-screen mode
// (the display mode is the game's, the screen's stays).
// IDirectDraw 1-7 and Direct3D 7 (ddraw/d3d7.zig, drawn by
// libs/d3d), no overlays. One copy per program.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
pub const d = zdos.ddraw_api;
const Api = d.Api;
const draw = @import("ddraw/draw.zig");
const surface = @import("ddraw/surface.zig");
const small = @import("ddraw/small.zig");
pub const d3d7 = @import("ddraw/d3d7.zig");

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("ddraw/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 3, 3, 0 };
pub const zdos_optimize = .fast;

pub const cc = w.cc;
pub const a = zdos.allocator;
pub const GUID = zdos.ole_api.GUID;
pub const HRESULT = i32;
pub const DWORD = u32;
pub const BOOL = w.BOOL;
pub const HWND = w.HWND;
pub const HDC = w.HDC;
pub const RECT = w.RECT;
pub const P = ?*anyopaque;

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(20000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| @field(t, f.name) = &@field(@This(), f.name);
    break :blk t;
};

// THE LIBRARIES IT CALLS: USER (windows), GDI (showing)

var user_t: ?*const zdos.user_api.Api = null;
var gdi_t: ?*const zdos.gdi_api.Api = null;

pub fn U() ?*const zdos.user_api.Api {
    if (user_t == null) user_t = zdos.library(zdos.user_api.Api, "USER") catch return null;
    return user_t;
}

pub fn G() ?*const zdos.gdi_api.Api {
    if (gdi_t == null) gdi_t = zdos.library(zdos.gdi_api.Api, "GDI") catch return null;
    return gdi_t;
}

// Draws queued Direct3D work before a surface is read or written
pub fn finish() void {
    d3d7.finishAll();
}

// RESULTS: COM's, DirectDraw's (MAKE_DDHRESULT: 0x8876 and a code)

pub fn hr(x: u32) HRESULT {
    return @bitCast(x);
}
pub fn dd(code: u32) HRESULT {
    return hr(0x88760000 | code);
}
pub const DD_OK: HRESULT = 0;
pub const S_FALSE = w.S_FALSE;
pub const E_NOINTERFACE = w.E_NOINTERFACE;
pub const E_POINTER = w.E_POINTER;
pub const CLASS_E_NOAGGREGATION = w.CLASS_E_NOAGGREGATION;
pub const CLASS_E_CLASSNOTAVAILABLE = w.CLASS_E_CLASSNOTAVAILABLE;
pub const DDERR_GENERIC = hr(0x80004005);
pub const DDERR_INVALIDPARAMS = hr(0x80070057);
pub const DDERR_OUTOFMEMORY = hr(0x8007000E);
pub const DDERR_UNSUPPORTED = hr(0x80004001);
pub const DDERR_ALREADYINITIALIZED = dd(5);
pub const DDERR_CANNOTATTACHSURFACE = dd(10);
pub const DDERR_CANNOTDETACHSURFACE = dd(20);
pub const DDERR_INVALIDCAPS = dd(100);
pub const DDERR_INVALIDCLIPLIST = dd(110);
pub const DDERR_INVALIDMODE = dd(120);
pub const DDERR_INVALIDOBJECT = dd(130);
pub const DDERR_INVALIDPIXELFORMAT = dd(145);
pub const DDERR_INVALIDRECT = dd(150);
pub const DDERR_NOCLIPLIST = dd(205);
pub const DDERR_NOCOOPERATIVELEVELSET = dd(212);
pub const DDERR_NOCOLORKEY = dd(215);
pub const DDERR_NOEXCLUSIVEMODE = dd(225);
pub const DDERR_NOTFOUND = dd(255);
pub const DDERR_NOOVERLAYHW = dd(260);
pub const DDERR_OUTOFVIDEOMEMORY = dd(380);
pub const DDERR_SURFACEALREADYATTACHED = dd(410);
pub const DDERR_SURFACEBUSY = dd(430);
pub const DDERR_SURFACENOTATTACHED = dd(460);
pub const DDERR_TOOBIGSIZE = dd(480);
pub const DDERR_VERTICALBLANKINPROGRESS = dd(537);
pub const DDERR_INVALIDDIRECTDRAWGUID = dd(561);
pub const DDERR_PRIMARYSURFACEALREADYEXISTS = dd(564);
pub const DDERR_NOCLIPPERATTACHED = dd(568);
pub const DDERR_HWNDALREADYSET = dd(571);
pub const DDERR_NOPALETTEATTACHED = dd(572);
pub const DDERR_BLTFASTCANTCLIP = dd(574);
pub const DDERR_EXCLUSIVEMODEALREADYSET = dd(581);
pub const DDERR_NOTFLIPPABLE = dd(582);
pub const DDERR_CANTDUPLICATE = dd(583);
pub const DDERR_NOTLOCKED = dd(584);
pub const DDERR_NODC = dd(586);
pub const DDERR_NOTPALETTIZED = dd(589);
pub const DDERR_DCALREADYCREATED = dd(620);
pub const DDERR_MOREDATA = dd(690);
pub const DDERR_TESTFINISHED = dd(696);

// GUIDS

pub const guid = w.guid;
pub const eq = w.sameGuid;

pub const IID_IUnknown = guid(0, 0, 0, .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 });
pub const IID_IClassFactory = guid(1, 0, 0, .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 });
pub const CLSID_DirectDraw = guid(0xD7B70EE0, 0x4340, 0x11CF, .{ 0xB0, 0x63, 0x00, 0x20, 0xAF, 0xC2, 0xCD, 0x35 });
pub const CLSID_DirectDraw7 = guid(0x3C305196, 0x50DB, 0x11D3, .{ 0x9C, 0xFE, 0x00, 0xC0, 0x4F, 0xD9, 0x30, 0xC5 });
pub const CLSID_DirectDrawClipper = guid(0x593817A0, 0x7DB3, 0x11CF, .{ 0xA2, 0xDE, 0x00, 0xAA, 0x00, 0xB9, 0x33, 0x56 });
pub const IID_IDirectDraw = guid(0x6C14DB80, 0xA733, 0x11CE, .{ 0xA5, 0x21, 0x00, 0x20, 0xAF, 0x0B, 0xE5, 0x60 });
pub const IID_IDirectDraw2 = guid(0xB3A6F3E0, 0x2B43, 0x11CF, .{ 0xA2, 0xDE, 0x00, 0xAA, 0x00, 0xB9, 0x33, 0x56 });
pub const IID_IDirectDraw3 = guid(0x618F8AD4, 0x8B7A, 0x11D0, .{ 0x8F, 0xCC, 0x00, 0xC0, 0x4F, 0xD9, 0x18, 0x9D });
pub const IID_IDirectDraw4 = guid(0x9C59509A, 0x39BD, 0x11D1, .{ 0x8C, 0x4A, 0x00, 0xC0, 0x4F, 0xD9, 0x30, 0xC5 });
pub const IID_IDirectDraw7 = guid(0x15E65EC0, 0x3B9C, 0x11D2, .{ 0xB9, 0x2F, 0x00, 0x60, 0x97, 0x97, 0xEA, 0x5B });
pub const IID_IDirectDrawSurface = guid(0x6C14DB81, 0xA733, 0x11CE, .{ 0xA5, 0x21, 0x00, 0x20, 0xAF, 0x0B, 0xE5, 0x60 });
pub const IID_IDirectDrawSurface2 = guid(0x57805885, 0x6EEC, 0x11CF, .{ 0x94, 0x41, 0xA8, 0x23, 0x03, 0xC1, 0x0E, 0x27 });
pub const IID_IDirectDrawSurface3 = guid(0xDA044E00, 0x69B2, 0x11D0, .{ 0xA1, 0xD5, 0x00, 0xAA, 0x00, 0xB8, 0xDF, 0xBB });
pub const IID_IDirectDrawSurface4 = guid(0x0B2B8630, 0xAD35, 0x11D0, .{ 0x8E, 0xA6, 0x00, 0x60, 0x97, 0x97, 0xEA, 0x5B });
pub const IID_IDirectDrawSurface7 = guid(0x06675A80, 0x3B9B, 0x11D2, .{ 0xB9, 0x2F, 0x00, 0x60, 0x97, 0x97, 0xEA, 0x5B });
pub const IID_IDirectDrawPalette = guid(0x6C14DB84, 0xA733, 0x11CE, .{ 0xA5, 0x21, 0x00, 0x20, 0xAF, 0x0B, 0xE5, 0x60 });
pub const IID_IDirectDrawClipper = guid(0x6C14DB85, 0xA733, 0x11CE, .{ 0xA5, 0x21, 0x00, 0x20, 0xAF, 0x0B, 0xE5, 0x60 });
pub const IID_IDirectDrawGammaControl = guid(0x69C11C3E, 0xB46B, 0x11D1, .{ 0xAD, 0x7A, 0x00, 0xC0, 0x4F, 0xC2, 0x9B, 0x4E });

// INTERFACES: an object has a face per version it is seen as (its
// vtable, the object), each face a COM pointer; the object counts
// references for all of them

pub fn Face(comptime T: type) type {
    return extern struct { vtbl: *const anyopaque, obj: *T };
}

// A vtable: each name's function from the first namespace that has it
pub fn Vtbl(comptime n: usize) type {
    return extern struct { m: [n]*const anyopaque };
}

pub fn vtable(comptime names: []const []const u8, comptime spaces: anytype) Vtbl(names.len) {
    comptime {
        @setEvalBranchQuota(20000);
        var t: [names.len]*const anyopaque = undefined;
        for (names, 0..) |n, i| {
            var found = false;
            for (spaces) |S| {
                if (!found and @hasDecl(S, n)) {
                    t[i] = @ptrCast(&@field(S, n));
                    found = true;
                }
            }
            if (!found) @compileError("no method " ++ n);
        }
        return .{ .m = t };
    }
}

// The object behind a COM pointer of ours (null: not one)
pub fn objOf(comptime T: type, p: ?*const anyopaque) ?*T {
    const f: *const Face(T) = @ptrCast(@alignCast(p orelse return null));
    for (T.vtbls) |v| if (f.vtbl == v) return f.obj;
    return null;
}

pub fn put(out: ?*P, v: P) HRESULT {
    const o = out orelse return DDERR_INVALIDPARAMS;
    o.* = v;
    return DD_OK;
}

// DIRECTDRAW OBJECTS

// The device: null (the primary display), DDCREATE_EMULATIONONLY
// or _HARDWAREONLY (1, 2), the GUID the enumeration gave (none)
fn device(g: ?*const GUID) bool {
    const v = @intFromPtr(g);
    return v <= 2;
}

fn DirectDrawCreate(g: ?*const GUID, out: ?*P, outer: P) callconv(cc) HRESULT {
    const o = out orelse return DDERR_INVALIDPARAMS;
    o.* = null;
    if (outer != null) return CLASS_E_NOAGGREGATION;
    if (!device(g)) return DDERR_INVALIDDIRECTDRAWGUID;
    const x = draw.create(true) orelse return DDERR_OUTOFMEMORY;
    o.* = x.face(1);
    return DD_OK;
}

fn DirectDrawCreateEx(g: ?*const GUID, out: ?*P, iid: ?*const GUID, outer: P) callconv(cc) HRESULT {
    const o = out orelse return DDERR_INVALIDPARAMS;
    o.* = null;
    if (outer != null) return CLASS_E_NOAGGREGATION;
    if (!eq(iid, IID_IDirectDraw7)) return DDERR_INVALIDPARAMS;
    if (!device(g)) return DDERR_INVALIDDIRECTDRAWGUID;
    const x = draw.create(true) orelse return DDERR_OUTOFMEMORY;
    o.* = x.face(7);
    return DD_OK;
}

fn DirectDrawCreateClipper(_: DWORD, out: ?*P, outer: P) callconv(cc) HRESULT {
    const o = out orelse return DDERR_INVALIDPARAMS;
    o.* = null;
    if (outer != null) return CLASS_E_NOAGGREGATION;
    const c = small.Clipper.create(null) orelse return DDERR_OUTOFMEMORY;
    o.* = c.iface();
    return DD_OK;
}

// ENUMERATING: one device, the primary display driver (its GUID null)

const desc_a = "Primary Display Driver";
const name_a = "display";
const desc_w = std.unicode.utf8ToUtf16LeStringLiteral(desc_a);
const name_w = std.unicode.utf8ToUtf16LeStringLiteral(name_a);

fn DirectDrawEnumerateA(cb: ?d.ENUMA, ctx: P) callconv(cc) HRESULT {
    const f = cb orelse return DDERR_INVALIDPARAMS;
    _ = f(null, desc_a, name_a, ctx);
    return DD_OK;
}

fn DirectDrawEnumerateW(cb: ?d.ENUMW, ctx: P) callconv(cc) HRESULT {
    const f = cb orelse return DDERR_INVALIDPARAMS;
    _ = f(null, desc_w, name_w, ctx);
    return DD_OK;
}

fn DirectDrawEnumerateExA(cb: ?d.ENUMEXA, ctx: P, _: DWORD) callconv(cc) HRESULT {
    const f = cb orelse return DDERR_INVALIDPARAMS;
    _ = f(null, desc_a, name_a, ctx, 0);
    return DD_OK;
}

fn DirectDrawEnumerateExW(cb: ?d.ENUMEXW, ctx: P, _: DWORD) callconv(cc) HRESULT {
    const f = cb orelse return DDERR_INVALIDPARAMS;
    _ = f(null, desc_w, name_w, ctx, 0);
    return DD_OK;
}

// CLASS OBJECTS: DirectDraw (initialized by its Initialize, as
// CoCreateInstance's are), DirectDraw7, the clipper

const Factory = extern struct { vtbl: *const anyopaque, kind: u8 };

const factory_vtbl = vtable(&.{ "QueryInterface", "AddRef", "Release", "CreateInstance", "LockServer" }, .{FactoryCalls});
var factories = [3]Factory{
    .{ .vtbl = &factory_vtbl, .kind = 1 },
    .{ .vtbl = &factory_vtbl, .kind = 7 },
    .{ .vtbl = &factory_vtbl, .kind = 0 },
};

const FactoryCalls = struct {
    pub fn QueryInterface(f: *Factory, iid: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
        const o = out orelse return E_POINTER;
        o.* = null;
        if (!eq(iid, IID_IUnknown) and !eq(iid, IID_IClassFactory)) return E_NOINTERFACE;
        o.* = f;
        return DD_OK;
    }
    pub fn AddRef(_: *Factory) callconv(cc) u32 {
        return 2;
    }
    pub fn Release(_: *Factory) callconv(cc) u32 {
        return 1;
    }
    pub fn CreateInstance(f: *Factory, outer: P, iid: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
        const o = out orelse return E_POINTER;
        o.* = null;
        if (outer != null) return CLASS_E_NOAGGREGATION;
        if (f.kind == 0) {
            const c = small.Clipper.create(null) orelse return DDERR_OUTOFMEMORY;
            const r = small.Clipper.calls.QueryInterface(@ptrCast(@alignCast(c.iface())), iid, out);
            _ = small.Clipper.calls.Release(@ptrCast(@alignCast(c.iface())));
            return r;
        }
        const x = draw.create(false) orelse return DDERR_OUTOFMEMORY;
        const r = draw.queryInterface(x, iid, out);
        _ = draw.release(x);
        return r;
    }
    pub fn LockServer(_: *Factory, _: BOOL) callconv(cc) HRESULT {
        return DD_OK;
    }
};

fn DllGetClassObject(clsid: ?*const GUID, iid: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
    const o = out orelse return E_POINTER;
    o.* = null;
    const f: *Factory = if (eq(clsid, CLSID_DirectDraw)) &factories[0] else if (eq(clsid, CLSID_DirectDraw7)) &factories[1] else if (eq(clsid, CLSID_DirectDrawClipper)) &factories[2] else return CLASS_E_CLASSNOTAVAILABLE;
    return FactoryCalls.QueryInterface(f, iid, out);
}

fn DllCanUnloadNow() callconv(cc) HRESULT {
    return S_FALSE;
}

// DirectDraw's own (DirectSound's, Direct3D's, the shell's): the
// surface a DC of GetDC is on, the rest without effect

fn GetSurfaceFromDC(hdc: HDC, out: ?*P, out_dc: ?*HDC) callconv(cc) HRESULT {
    if (out_dc) |p| p.* = 0;
    const s = surface.fromDc(hdc) orelse {
        _ = put(out, null);
        return DDERR_NOTFOUND;
    };
    _ = surface.addRef(s);
    if (out_dc) |p| p.* = hdc;
    return put(out, s.face(7));
}

// DirectDraw's lock: a critical section of KERNEL's
const kapi = zdos.kernel_api;
var kernel_t: ?*const kapi.Api = null;
var section: kapi.CRITICAL_SECTION = undefined;

fn kernel() ?*const kapi.Api {
    if (kernel_t == null) {
        const k = zdos.library(kapi.Api, "KERNEL") catch return null;
        k.InitializeCriticalSection(&section);
        kernel_t = k;
    }
    return kernel_t;
}

fn AcquireDDThreadLock() callconv(cc) void {
    if (kernel()) |k| k.EnterCriticalSection(&section);
}

fn ReleaseDDThreadLock() callconv(cc) void {
    if (kernel()) |k| k.LeaveCriticalSection(&section);
}

fn CompleteCreateSysmemSurface(_: P) callconv(cc) DWORD {
    return 0;
}

fn D3DParseUnknownCommand(_: P, next: ?*P) callconv(cc) HRESULT {
    if (next) |n| n.* = null;
    return DDERR_UNSUPPORTED;
}

fn DDGetAttachedSurfaceLcl(_: P, _: P, out: ?*P) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return DDERR_UNSUPPORTED;
}

fn DDInternalLock(_: P, out: ?*P) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return DDERR_UNSUPPORTED;
}

fn DDInternalUnlock(_: P) callconv(cc) HRESULT {
    return DDERR_UNSUPPORTED;
}

fn DSoundHelp(_: usize, _: P, _: DWORD) callconv(cc) HRESULT {
    return DD_OK;
}

fn GetDDSurfaceLocal(_: P, _: P, out: ?*P) callconv(cc) HRESULT {
    if (out) |o| o.* = null;
    return DDERR_UNSUPPORTED;
}

fn GetOLEThunkData(_: DWORD) callconv(cc) usize {
    return 0;
}

fn RegisterSpecialCase(_: DWORD, _: DWORD, _: DWORD, _: DWORD) callconv(cc) HRESULT {
    return DD_OK;
}

fn SetAppCompatData(_: DWORD, _: DWORD) callconv(cc) HRESULT {
    return DD_OK;
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
