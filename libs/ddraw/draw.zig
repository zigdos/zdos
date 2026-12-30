// THE DIRECTDRAW OBJECT (IDirectDraw, 2, 3, 4, 7): the cooperative
// level and window, the display mode (the game's: its primary
// surface is that size, shown scaled to the whole screen), the
// surfaces it made, capabilities as the emulation layer has them.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../ddraw.zig");
const surface = @import("surface.zig");
const small = @import("small.zig");
const pixels = @import("pixels.zig");
const d = core.d;
const w = zdos.win32;
const cc = core.cc;
const a = core.a;
const HRESULT = core.HRESULT;
const DWORD = core.DWORD;
const BOOL = core.BOOL;
const HWND = core.HWND;
const HDC = core.HDC;
const RECT = core.RECT;
const GUID = core.GUID;
const P = core.P;
const Surface = surface.Surface;

pub const DDSCL_FULLSCREEN = 0x1;
pub const DDSCL_ALLOWREBOOT = 0x2;
pub const DDSCL_NOWINDOWCHANGES = 0x4;
pub const DDSCL_NORMAL = 0x8;
pub const DDSCL_EXCLUSIVE = 0x10;
pub const DDSCL_SETFOCUSWINDOW = 0x80;
pub const DDSCL_SETDEVICEWINDOW = 0x100;
pub const DDSCL_CREATEDEVICEWINDOW = 0x200;

const DDSD_HEIGHT = 0x2;
const DDSD_WIDTH = 0x4;
const DDSD_PITCH = 0x8;
const DDSD_PIXELFORMAT = 0x1000;
const DDSD_REFRESHRATE = 0x40000;
const DDENUMRET_CANCEL = 0;
const DDENUMSURFACES_ALL = 0x1;
const DDENUMSURFACES_DOESEXIST = 0x10;
const DDWAITVB_BLOCKBEGIN = 0x1;
const DDWAITVB_BLOCKBEGINEVENT = 0x2;
const DDWAITVB_BLOCKEND = 0x4;

pub const Mode = struct { w: u32, h: u32, bpp: u32 };

pub const DDraw = struct {
    faces: [5]core.Face(DDraw) = undefined,
    d3d_face: core.Face(DDraw) = undefined, // IDirect3D7, same object
    refs: u32 = 1,
    inited: bool,
    hwnd: HWND = 0,
    coop: DWORD = 0,
    exclusive: bool = false,
    mode: ?Mode = null,
    primary: ?*Surface = null,
    // the window before full screen (its style, place, procedure):
    changed: bool = false,
    style: i32 = 0,
    place: RECT = .{},
    // the device's gamma ramp (null: none):
    gamma: ?d.DDGAMMARAMP = null,
    // the 32-bit picture the primary is shown from:
    dib: usize = 0,
    memdc: HDC = 0,
    bits: ?[*]u32 = null,
    dib_w: i32 = 0,
    dib_h: i32 = 0,
    // bytes its surfaces have, counted against the video memory:
    used: usize = 0,

    pub const vtbls = [6]*const anyopaque{ &vt1, &vt2, &vt3, &vt4, &vt7, &core.d3d7.vt_d3d };

    pub fn face(x: *DDraw, v: u8) P {
        return &x.faces[slot(v)];
    }

    // The display mode (the screen's while the game set none)
    pub fn current(x: *const DDraw) Mode {
        return x.mode orelse desktop();
    }
};

pub fn slot(v: u8) usize {
    return switch (v) {
        1 => 0,
        2 => 1,
        3 => 2,
        4 => 3,
        else => 4,
    };
}

pub fn desktop() Mode {
    const u = core.U() orelse return .{ .w = 640, .h = 480, .bpp = 32 };
    return .{ .w = @intCast(@max(1, u.GetSystemMetrics(w.SM_CXSCREEN))), .h = @intCast(@max(1, u.GetSystemMetrics(w.SM_CYSCREEN))), .bpp = 32 };
}

pub fn create(inited: bool) ?*DDraw {
    const x = a.create(DDraw) catch return null;
    x.* = .{ .inited = inited };
    for (&x.faces, 0..) |*f, i| f.* = .{ .vtbl = DDraw.vtbls[i], .obj = x };
    x.d3d_face = .{ .vtbl = DDraw.vtbls[5], .obj = x };
    return x;
}

pub fn queryInterface(x: *DDraw, iid: ?*const GUID, out: ?*P) HRESULT {
    const o = out orelse return core.E_POINTER;
    o.* = null;
    if (core.eq(iid, core.d3d7.IID_IDirect3D7)) {
        x.refs += 1;
        o.* = &x.d3d_face;
        return core.DD_OK;
    }
    const v: u8 = if (core.eq(iid, core.IID_IUnknown) or core.eq(iid, core.IID_IDirectDraw)) 1 else if (core.eq(iid, core.IID_IDirectDraw2)) 2 else if (core.eq(iid, core.IID_IDirectDraw3)) 3 else if (core.eq(iid, core.IID_IDirectDraw4)) 4 else if (core.eq(iid, core.IID_IDirectDraw7)) 7 else return core.E_NOINTERFACE;
    x.refs += 1;
    o.* = x.face(v);
    return core.DD_OK;
}

pub fn release(x: *DDraw) u32 {
    x.refs -= 1;
    if (x.refs > 0) return x.refs;
    // its surfaces of older versions go with it (DirectX 7's keep it):
    surface.dropAll(x);
    leaveFull(x);
    if (exclusive_owner == x) exclusive_owner = null;
    freeDib(x);
    a.destroy(x);
    return 0;
}

// SHOWING: a DIB section the primary's pixels go to, blitted to
// the window

pub fn dibFor(x: *DDraw, wd: i32, ht: i32) ?[*]u32 {
    if (x.bits != null and x.dib_w == wd and x.dib_h == ht) return x.bits;
    freeDib(x);
    const g = core.G() orelse return null;
    const info: zdos.gdi_api.BITMAPINFOHEADER = .{ .biSize = 40, .biWidth = wd, .biHeight = -ht, .biPlanes = 1, .biBitCount = 32, .biCompression = 0, .biSizeImage = 0, .biXPelsPerMeter = 0, .biYPelsPerMeter = 0, .biClrUsed = 0, .biClrImportant = 0 };
    var bits: ?*anyopaque = null;
    const h = g.CreateDIBSection(0, &info, 0, &bits, null, 0);
    if (h == 0 or bits == null) return null;
    const dc = g.CreateCompatibleDC(0);
    if (dc == 0) {
        _ = g.DeleteObject(h);
        return null;
    }
    _ = g.SelectObject(dc, h);
    x.dib = h;
    x.memdc = dc;
    x.bits = @ptrCast(@alignCast(bits));
    x.dib_w = wd;
    x.dib_h = ht;
    return x.bits;
}

fn freeDib(x: *DDraw) void {
    const g = core.G() orelse return;
    if (x.memdc != 0) _ = g.DeleteDC(x.memdc);
    if (x.dib != 0) _ = g.DeleteObject(x.dib);
    x.memdc = 0;
    x.dib = 0;
    x.bits = null;
}

// FULL SCREEN: the window over the whole screen, on top, frameless;
// mouse messages in the display mode's coordinates

var exclusive_owner: ?*DDraw = null;
var old_proc: isize = 0;
var proc_hwnd: HWND = 0;

const WS_POPUP: u32 = 0x80000000;
const WS_CAPTION: u32 = 0x00C00000;
const WS_THICKFRAME: u32 = 0x00040000;
const WS_SYSMENU: u32 = 0x00080000;
const SWP_FRAMECHANGED = 0x20;
const HWND_TOPMOST: HWND = @bitCast(@as(isize, -1));
const HWND_NOTOPMOST: HWND = @bitCast(@as(isize, -2));

fn enterFull(x: *DDraw) void {
    const u = core.U() orelse return;
    const h = x.hwnd;
    if (h == 0 or u.IsWindow(h) == 0) return;
    if (!x.changed) {
        x.style = u.GetWindowLongW(h, w.GWL_STYLE);
        _ = u.GetWindowRect(h, &x.place);
        x.changed = true;
    }
    const style: u32 = @bitCast(x.style);
    if (style & (WS_CAPTION | WS_THICKFRAME) != 0)
        _ = u.SetWindowLongW(h, w.GWL_STYLE, @bitCast((style & ~(WS_CAPTION | WS_THICKFRAME | WS_SYSMENU)) | WS_POPUP));
    const m = desktop();
    _ = u.SetWindowPos(h, HWND_TOPMOST, 0, 0, @intCast(m.w), @intCast(m.h), w.SWP_SHOWWINDOW | SWP_FRAMECHANGED);
    if (proc_hwnd == 0) {
        old_proc = u.SetWindowLongPtrW(h, w.GWLP_WNDPROC, @bitCast(@intFromPtr(&fullProc)));
        if (old_proc != 0) proc_hwnd = h;
    }
}

fn leaveFull(x: *DDraw) void {
    const u = core.U() orelse return;
    const h = x.hwnd;
    if (proc_hwnd != 0 and proc_hwnd == h) {
        if (u.IsWindow(h) != 0 and u.GetWindowLongPtrW(h, w.GWLP_WNDPROC) == @as(isize, @bitCast(@intFromPtr(&fullProc))))
            _ = u.SetWindowLongPtrW(h, w.GWLP_WNDPROC, old_proc);
        proc_hwnd = 0;
    }
    if (!x.changed) return;
    x.changed = false;
    if (h == 0 or u.IsWindow(h) == 0) return;
    _ = u.SetWindowLongW(h, w.GWL_STYLE, x.style);
    const r = x.place;
    _ = u.SetWindowPos(h, HWND_NOTOPMOST, r.left, r.top, r.width(), r.height(), w.SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

fn fullProc(h: HWND, msg: u32, wp: usize, lp: isize) callconv(cc) isize {
    const u = core.U() orelse return 0;
    var l = lp;
    // client coordinates of the mouse messages (the wheel's: screen):
    if (exclusive_owner) |x| if (h == x.hwnd and msg >= 0x200 and msg <= 0x20D and msg != 0x20A) {
        var cr: RECT = .{};
        _ = u.GetClientRect(h, &cr);
        const m = x.current();
        if (cr.right > 0 and cr.bottom > 0) {
            const px: i32 = @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp))))));
            const py: i32 = @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp)) >> 16))));
            const sx: i32 = @intCast(@divTrunc(@as(i64, px) * m.w, cr.right));
            const sy: i32 = @intCast(@divTrunc(@as(i64, py) * m.h, cr.bottom));
            const lo: u16 = @bitCast(@as(i16, @truncate(sx)));
            const hi: u16 = @bitCast(@as(i16, @truncate(sy)));
            l = @bitCast(@as(usize, lo) | @as(usize, hi) << 16);
        }
    };
    if (old_proc == 0) return 0;
    const p: w.WNDPROC = @ptrFromInt(@as(usize, @bitCast(old_proc)));
    return u.CallWindowProcW(p, h, msg, wp, l);
}

// VERTICAL BLANK: the display's where the GPU tells, else a 60 Hz
// beat from the clock

const period: u64 = 16_666_667;

var beat: zdos.system.Refresh = .{};

// After a flip
pub fn waitTicks(n: u32) void {
    if (beat.waitDisplay(n)) return;
    waitBeat(n);
}

fn waitBeat(n: u32) void {
    const now = zdos.nanos();
    _ = zdos.sleepUntil((now / period + n) * period);
}

fn phase() u64 {
    return zdos.nanos() % period;
}

// CAPABILITIES: the emulation's, the same for "hardware" and it

const DDCAPS_3D = 0x1;
const DDCAPS_BLT = 0x40;
const DDCAPS_BLTSTRETCH = 0x200;
const DDCAPS_GDI = 0x400;
const DDCAPS_PALETTE = 0x8000;
const DDCAPS_COLORKEY = 0x400000;
const DDCAPS_BLTCOLORFILL = 0x4000000;
const DDCAPS_CANCLIP = 0x20000000;
const DDCAPS_CANCLIPSTRETCHED = 0x40000000;
const DDCAPS_CANBLTSYSMEM = 0x80000000;
const DDCAPS2_NOPAGELOCKREQUIRED = 0x800;
const DDCAPS2_WIDESURFACES = 0x1000;
const DDCAPS2_PRIMARYGAMMA = 0x20000;
const DDCAPS2_CANRENDERWINDOWED = 0x80000;
const DDCAPS2_FLIPINTERVAL = 0x200000;
const DDCAPS2_FLIPNOVSYNC = 0x400000;
const DDCKEYCAPS_DESTBLT = 0x1;
const DDCKEYCAPS_DESTBLTCLRSPACE = 0x2;
const DDCKEYCAPS_SRCBLT = 0x200;
const DDCKEYCAPS_SRCBLTCLRSPACE = 0x400;
const DDFXCAPS_BLTMIRRORLEFTRIGHT = 0x40;
const DDFXCAPS_BLTMIRRORUPDOWN = 0x80;
const DDFXCAPS_BLTSHRINKX = 0x400;
const DDFXCAPS_BLTSHRINKXN = 0x800;
const DDFXCAPS_BLTSHRINKY = 0x1000;
const DDFXCAPS_BLTSHRINKYN = 0x2000;
const DDFXCAPS_BLTSTRETCHX = 0x4000;
const DDFXCAPS_BLTSTRETCHXN = 0x8000;
const DDFXCAPS_BLTSTRETCHY = 0x10000;
const DDFXCAPS_BLTSTRETCHYN = 0x20000;
const DDPCAPS_4BIT = 0x1;
const DDPCAPS_8BIT = 0x4;
const DDPCAPS_PRIMARYSURFACE = 0x10;
const DDPCAPS_ALLOW256 = 0x40;

pub const video_memory: usize = 256 << 20;

fn fillCaps(x: *DDraw, out: ?*align(1) d.DDCAPS) HRESULT {
    const o = out orelse return core.DD_OK;
    const size = o.dwSize;
    if (size < 8) return core.DDERR_INVALIDPARAMS;
    var c = std.mem.zeroes(d.DDCAPS);
    const blt = DDCAPS_BLT | DDCAPS_BLTSTRETCH | DDCAPS_COLORKEY | DDCAPS_BLTCOLORFILL | DDCAPS_CANCLIP | DDCAPS_CANCLIPSTRETCHED;
    const three: DWORD = DDCAPS_3D;
    const ck = DDCKEYCAPS_DESTBLT | DDCKEYCAPS_DESTBLTCLRSPACE | DDCKEYCAPS_SRCBLT | DDCKEYCAPS_SRCBLTCLRSPACE;
    const fx = DDFXCAPS_BLTMIRRORLEFTRIGHT | DDFXCAPS_BLTMIRRORUPDOWN | DDFXCAPS_BLTSHRINKX | DDFXCAPS_BLTSHRINKXN | DDFXCAPS_BLTSHRINKY | DDFXCAPS_BLTSHRINKYN | DDFXCAPS_BLTSTRETCHX | DDFXCAPS_BLTSTRETCHXN | DDFXCAPS_BLTSTRETCHY | DDFXCAPS_BLTSTRETCHYN;
    var rops = [_]u32{0} ** 8;
    rops[0xCC / 32] |= @as(u32, 1) << (0xCC % 32); // SRCCOPY
    c.dwCaps = three | blt | DDCAPS_GDI | DDCAPS_PALETTE | DDCAPS_CANBLTSYSMEM;
    c.dwCaps2 = DDCAPS2_NOPAGELOCKREQUIRED | DDCAPS2_WIDESURFACES | DDCAPS2_PRIMARYGAMMA | DDCAPS2_CANRENDERWINDOWED | DDCAPS2_FLIPINTERVAL | DDCAPS2_FLIPNOVSYNC;
    c.dwCKeyCaps = ck;
    c.dwFXCaps = fx;
    c.dwPalCaps = DDPCAPS_4BIT | DDPCAPS_8BIT | DDPCAPS_PRIMARYSURFACE | DDPCAPS_ALLOW256;
    c.dwVidMemTotal = video_memory;
    c.dwVidMemFree = @intCast(video_memory -| x.used);
    c.dwRops = rops;
    const scaps = surface.DDSCAPS_BACKBUFFER | surface.DDSCAPS_COMPLEX | surface.DDSCAPS_FLIP | surface.DDSCAPS_FRONTBUFFER | surface.DDSCAPS_OFFSCREENPLAIN | surface.DDSCAPS_PALETTE | surface.DDSCAPS_PRIMARYSURFACE | surface.DDSCAPS_SYSTEMMEMORY | surface.DDSCAPS_VIDEOMEMORY | surface.DDSCAPS_LOCALVIDMEM | surface.DDSCAPS_VISIBLE | surface.DDSCAPS_TEXTURE | surface.DDSCAPS_3DDEVICE | surface.DDSCAPS_ZBUFFER | surface.DDSCAPS_MIPMAP;
    c.dwZBufferBitDepths = 0x400 | 0x200 | 0x100; // 16, 24, 32
    c.dwNumFourCCCodes = pixels.compressed.len;
    c.ddsOldCaps = scaps;
    c.ddsCaps.dwCaps = scaps;
    // system to video, video to system, system to system:
    c.dwSVBCaps = blt;
    c.dwSVBCKeyCaps = ck;
    c.dwSVBFXCaps = fx;
    c.dwSVBRops = rops;
    c.dwVSBCaps = blt;
    c.dwVSBCKeyCaps = ck;
    c.dwVSBFXCaps = fx;
    c.dwVSBRops = rops;
    c.dwSSBCaps = blt;
    c.dwSSBCKeyCaps = ck;
    c.dwSSBFXCaps = fx;
    c.dwSSBRops = rops;
    c.dwSize = size;
    const n = @min(size, @sizeOf(d.DDCAPS));
    const dst: [*]u8 = @ptrCast(o);
    @memcpy(dst[0..n], std.mem.asBytes(&c)[0..n]);
    return core.DD_OK;
}

// MODES: the classic ones up to the screen's and the screen's, at
// 8, 16 and 32 bits

const sizes = [_][2]u32{ .{ 320, 200 }, .{ 320, 240 }, .{ 512, 384 }, .{ 640, 400 }, .{ 640, 480 }, .{ 800, 600 }, .{ 1024, 768 }, .{ 1152, 864 }, .{ 1280, 720 }, .{ 1280, 960 }, .{ 1280, 1024 }, .{ 1600, 1200 }, .{ 1920, 1080 } };
const depths = [_]u32{ 8, 16, 32 };

pub fn describeMode(out: *align(1) d.DescHead, m: Mode) void {
    const f = pixels.ofDepth(m.bpp).?;
    out.dwFlags = DDSD_WIDTH | DDSD_HEIGHT | DDSD_PITCH | DDSD_PIXELFORMAT | DDSD_REFRESHRATE;
    out.dwWidth = m.w;
    out.dwHeight = m.h;
    out.lPitch = @intCast(m.w * f.bytes());
    out.dwRefreshRate = zdos.system.refreshRate();
    out.ddpfPixelFormat = pixels.toPf(f);
}

fn modeFits(filter: ?*align(1) const d.DescHead, m: Mode) bool {
    const f = filter orelse return true;
    if (f.dwFlags & DDSD_WIDTH != 0 and f.dwWidth != m.w) return false;
    if (f.dwFlags & DDSD_HEIGHT != 0 and f.dwHeight != m.h) return false;
    if (f.dwFlags & DDSD_PIXELFORMAT != 0 and f.ddpfPixelFormat.dwRGBBitCount != m.bpp) return false;
    if (f.dwFlags & DDSD_REFRESHRATE != 0 and f.dwRefreshRate != 0 and f.dwRefreshRate != zdos.system.refreshRate()) return false;
    return true;
}

const ModeCallback = *const fn (*anyopaque, P) callconv(cc) HRESULT;

fn enumModes(comptime Desc: type, filter: ?*align(1) const d.DescHead, ctx: P, cb: ?ModeCallback) HRESULT {
    const f = cb orelse return core.DDERR_INVALIDPARAMS;
    const scr = desktop();
    for (depths) |bpp| {
        var listed_screen = false;
        for (sizes ++ [_][2]u32{.{ 0, 0 }}) |sz| {
            var m: Mode = .{ .w = sz[0], .h = sz[1], .bpp = bpp };
            if (sz[0] == 0) {
                if (listed_screen) continue;
                m.w = scr.w;
                m.h = scr.h;
            } else if (sz[0] > scr.w or sz[1] > scr.h) continue;
            if (m.w == scr.w and m.h == scr.h) listed_screen = true;
            if (!modeFits(filter, m)) continue;
            var desc = std.mem.zeroes(Desc);
            desc.head.dwSize = @sizeOf(Desc);
            describeMode(&desc.head, m);
            if (f(&desc, ctx) == DDENUMRET_CANCEL) return core.DD_OK;
        }
    }
    return core.DD_OK;
}

// THE CALLS (every version's)

const Self = core.Face(DDraw);

const Calls = struct {
    pub fn QueryInterface(f: *Self, iid: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
        return queryInterface(f.obj, iid, out);
    }
    pub fn AddRef(f: *Self) callconv(cc) u32 {
        f.obj.refs += 1;
        return f.obj.refs;
    }
    pub fn Release(f: *Self) callconv(cc) u32 {
        return release(f.obj);
    }
    pub fn Compact(_: *Self) callconv(cc) HRESULT {
        return core.DD_OK;
    }
    pub fn CreateClipper(_: *Self, _: DWORD, out: ?*P, outer: P) callconv(cc) HRESULT {
        const o = out orelse return core.DDERR_INVALIDPARAMS;
        o.* = null;
        if (outer != null) return core.CLASS_E_NOAGGREGATION;
        const c = small.Clipper.create(null) orelse return core.DDERR_OUTOFMEMORY;
        o.* = c.iface();
        return core.DD_OK;
    }
    pub fn CreatePalette(_: *Self, flags: DWORD, entries: ?*const anyopaque, out: ?*P, outer: P) callconv(cc) HRESULT {
        const o = out orelse return core.DDERR_INVALIDPARAMS;
        o.* = null;
        if (outer != null) return core.CLASS_E_NOAGGREGATION;
        const p = small.Palette.create(flags, entries) catch |e| return switch (e) {
            error.OutOfMemory => core.DDERR_OUTOFMEMORY,
            error.Invalid => core.DDERR_INVALIDPARAMS,
        };
        o.* = p.iface();
        return core.DD_OK;
    }
    pub fn FlipToGDISurface(f: *Self) callconv(cc) HRESULT {
        if (f.obj.primary) |s| surface.show(s, null);
        return core.DD_OK;
    }
    pub fn GetCaps(f: *Self, hal: ?*align(1) d.DDCAPS, hel: ?*align(1) d.DDCAPS) callconv(cc) HRESULT {
        if (hal == null and hel == null) return core.DDERR_INVALIDPARAMS;
        const r = fillCaps(f.obj, hal);
        if (r != core.DD_OK) return r;
        return fillCaps(f.obj, hel);
    }
    pub fn GetDisplayMode(f: *Self, out: ?*align(1) d.DescHead) callconv(cc) HRESULT {
        const o = out orelse return core.DDERR_INVALIDPARAMS;
        const size = o.dwSize;
        if (size != @sizeOf(d.DDSURFACEDESC) and size != @sizeOf(d.DDSURFACEDESC2)) return core.DDERR_INVALIDPARAMS;
        const b: [*]u8 = @ptrCast(o);
        @memset(b[0..size], 0);
        o.dwSize = size;
        describeMode(o, f.obj.current());
        return core.DD_OK;
    }
    pub fn GetFourCCCodes(_: *Self, n: ?*DWORD, out: ?[*]DWORD) callconv(cc) HRESULT {
        const c = n orelse return core.DDERR_INVALIDPARAMS;
        if (out) |o| for (pixels.compressed[0..@min(c.*, pixels.compressed.len)], 0..) |x, i| {
            o[i] = x;
        };
        c.* = pixels.compressed.len;
        return core.DD_OK;
    }
    pub fn GetMonitorFrequency(_: *Self, out: ?*DWORD) callconv(cc) HRESULT {
        (out orelse return core.DDERR_INVALIDPARAMS).* = zdos.system.refreshRate();
        return core.DD_OK;
    }
    // The beam's line: the mode's lines and 5% blanking after them
    pub fn GetScanLine(f: *Self, out: ?*DWORD) callconv(cc) HRESULT {
        const o = out orelse return core.DDERR_INVALIDPARAMS;
        const lines: u64 = f.obj.current().h;
        const all = lines + lines / 20 + 1;
        const at = phase() * all / period;
        if (at >= lines) {
            o.* = 0;
            return core.DDERR_VERTICALBLANKINPROGRESS;
        }
        o.* = @intCast(at);
        return core.DD_OK;
    }
    pub fn GetVerticalBlankStatus(_: *Self, out: ?*BOOL) callconv(cc) HRESULT {
        (out orelse return core.DDERR_INVALIDPARAMS).* = @intFromBool(zdos.system.inBlank() orelse (phase() * 20 >= period * 19));
        return core.DD_OK;
    }
    pub fn Initialize(f: *Self, _: ?*const GUID) callconv(cc) HRESULT {
        if (f.obj.inited) return core.DDERR_ALREADYINITIALIZED;
        f.obj.inited = true;
        return core.DD_OK;
    }
    pub fn RestoreDisplayMode(f: *Self) callconv(cc) HRESULT {
        const x = f.obj;
        if (x.mode == null) return core.DD_OK;
        x.mode = null;
        if (x.primary) |s| surface.remode(s);
        return core.DD_OK;
    }
    pub fn SetCooperativeLevel(f: *Self, hwnd: HWND, flags: DWORD) callconv(cc) HRESULT {
        const x = f.obj;
        if (flags & (DDSCL_NORMAL | DDSCL_EXCLUSIVE) == 0) {
            if (flags & (DDSCL_SETFOCUSWINDOW | DDSCL_SETDEVICEWINDOW) == 0) return core.DDERR_INVALIDPARAMS;
            if (hwnd != 0) x.hwnd = hwnd;
            return core.DD_OK;
        }
        if (flags & DDSCL_NORMAL != 0 and flags & DDSCL_EXCLUSIVE != 0) return core.DDERR_INVALIDPARAMS;
        if (flags & DDSCL_EXCLUSIVE != 0) {
            if (flags & DDSCL_FULLSCREEN == 0 or hwnd == 0) return core.DDERR_INVALIDPARAMS;
            if (exclusive_owner) |o| if (o != x) return core.DDERR_EXCLUSIVEMODEALREADYSET;
            if (x.exclusive and x.hwnd != hwnd) leaveFull(x);
            x.hwnd = hwnd;
            x.exclusive = true;
            exclusive_owner = x;
            if (flags & DDSCL_NOWINDOWCHANGES == 0) enterFull(x);
        } else {
            if (x.exclusive) {
                leaveFull(x);
                x.exclusive = false;
                if (exclusive_owner == x) exclusive_owner = null;
            }
            x.hwnd = hwnd;
        }
        x.coop = flags;
        return core.DD_OK;
    }
    pub fn SetDisplayMode(f: *Self, wd: DWORD, ht: DWORD, bpp: DWORD, _: DWORD, _: DWORD) callconv(cc) HRESULT {
        return setMode(f.obj, wd, ht, bpp);
    }
    pub fn WaitForVerticalBlank(_: *Self, flags: DWORD, _: usize) callconv(cc) HRESULT {
        if (flags & DDWAITVB_BLOCKBEGINEVENT != 0) return core.DDERR_UNSUPPORTED;
        if (!zdos.system.waitBlank()) waitBeat(1);
        if (flags & DDWAITVB_BLOCKEND != 0) zdos.sleep(1);
        return core.DD_OK;
    }
    pub fn GetAvailableVidMem(f: *Self, _: ?*const anyopaque, total: ?*DWORD, free: ?*DWORD) callconv(cc) HRESULT {
        if (total == null and free == null) return core.DDERR_INVALIDPARAMS;
        if (total) |t| t.* = video_memory;
        if (free) |r| r.* = @intCast(video_memory -| f.obj.used);
        return core.DD_OK;
    }
    pub fn RestoreAllSurfaces(_: *Self) callconv(cc) HRESULT {
        return core.DD_OK;
    }
    pub fn TestCooperativeLevel(_: *Self) callconv(cc) HRESULT {
        return core.DD_OK;
    }
    pub fn StartModeTest(_: *Self, _: ?*const anyopaque, _: DWORD, _: DWORD) callconv(cc) HRESULT {
        return core.DDERR_TESTFINISHED;
    }
    pub fn EvaluateMode(_: *Self, _: DWORD, timeout: ?*DWORD) callconv(cc) HRESULT {
        if (timeout) |t| t.* = 0;
        return core.DDERR_TESTFINISHED;
    }
};

fn setMode(x: *DDraw, wd: DWORD, ht: DWORD, bpp: DWORD) HRESULT {
    if (pixels.ofDepth(bpp) == null or bpp == 15) return core.DDERR_INVALIDMODE;
    if (wd == 0 or ht == 0 or wd > 8192 or ht > 8192) return core.DDERR_INVALIDMODE;
    if (exclusive_owner) |o| if (o != x) return core.DDERR_NOEXCLUSIVEMODE;
    x.mode = .{ .w = wd, .h = ht, .bpp = bpp };
    if (x.exclusive and x.coop & DDSCL_NOWINDOWCHANGES == 0) enterFull(x);
    if (x.primary) |s| surface.remode(s);
    return core.DD_OK;
}

// The surfaces' version a DirectDraw version makes
fn surfaceVersion(v: u8) u8 {
    return if (v < 4) 1 else v;
}

fn Ver(comptime v: u8) type {
    const sv = surfaceVersion(v);
    const Desc = if (v < 4) d.DDSURFACEDESC else d.DDSURFACEDESC2;
    return struct {
        // IDirectDraw's has no refresh rate or flags
        pub fn SetDisplayMode(f: *Self, wd: DWORD, ht: DWORD, bpp: DWORD) callconv(cc) HRESULT {
            return setMode(f.obj, wd, ht, bpp);
        }
        pub fn CreateSurface(f: *Self, desc: ?*align(1) const d.DescHead, out: ?*P, outer: P) callconv(cc) HRESULT {
            const o = out orelse return core.DDERR_INVALIDPARAMS;
            o.* = null;
            if (outer != null) return core.CLASS_E_NOAGGREGATION;
            const s = surface.create(f.obj, desc orelse return core.DDERR_INVALIDPARAMS, v == 7) catch |e| return surface.errorOf(e);
            o.* = s.face(sv);
            return core.DD_OK;
        }
        pub fn DuplicateSurface(_: *Self, src: P, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return core.DDERR_INVALIDPARAMS;
            o.* = null;
            const s = core.objOf(Surface, src) orelse return core.DDERR_INVALIDOBJECT;
            const n = surface.duplicate(s) catch |e| return surface.errorOf(e);
            o.* = n.face(sv);
            return core.DD_OK;
        }
        pub fn EnumDisplayModes(_: *Self, _: DWORD, filter: ?*align(1) const d.DescHead, ctx: P, cb: ?ModeCallback) callconv(cc) HRESULT {
            return enumModes(Desc, filter, ctx, cb);
        }
        pub fn EnumSurfaces(f: *Self, flags: DWORD, filter: ?*align(1) const d.DescHead, ctx: P, cb: ?surface.EnumCallback) callconv(cc) HRESULT {
            const fun = cb orelse return core.DDERR_INVALIDPARAMS;
            if (flags & DDENUMSURFACES_DOESEXIST == 0) return core.DD_OK;
            return surface.enumOf(f.obj, flags & DDENUMSURFACES_ALL != 0, filter, sv, ctx, fun);
        }
        pub fn GetGDISurface(f: *Self, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return core.DDERR_INVALIDPARAMS;
            o.* = null;
            const s = f.obj.primary orelse return core.DDERR_NOTFOUND;
            _ = surface.addRef(s);
            o.* = s.face(sv);
            return core.DD_OK;
        }
        pub fn GetSurfaceFromDC(_: *Self, hdc: HDC, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return core.DDERR_INVALIDPARAMS;
            o.* = null;
            const s = surface.fromDc(hdc) orelse return core.DDERR_NOTFOUND;
            _ = surface.addRef(s);
            o.* = s.face(sv);
            return core.DD_OK;
        }
        pub fn GetDeviceIdentifier(_: *Self, out: ?*align(1) d.DDDEVICEIDENTIFIER2, _: DWORD) callconv(cc) HRESULT {
            const o = out orelse return core.DDERR_INVALIDPARAMS;
            var id = std.mem.zeroes(d.DDDEVICEIDENTIFIER2);
            @memcpy(id.szDriver[0..7], "display");
            const text = "ZDOS display";
            @memcpy(id.szDescription[0..text.len], text);
            id.liDriverVersion = 0x0001_0000_0000_0000;
            id.guidDeviceIdentifier = core.guid(0x5A444F53, 0x4444, 0x5241, .{ 'W', 0, 'Z', 'D', 'O', 'S', 0, 1 });
            id.dwWHQLLevel = 1;
            // DDDEVICEIDENTIFIER: without the WHQL level:
            const n: usize = if (v == 7) @sizeOf(d.DDDEVICEIDENTIFIER2) else @offsetOf(d.DDDEVICEIDENTIFIER2, "dwWHQLLevel");
            const dst: [*]u8 = @ptrCast(o);
            @memcpy(dst[0..n], std.mem.asBytes(&id)[0..n]);
            return core.DD_OK;
        }
    };
}

// THE VTABLES

const names1 = [_][]const u8{ "QueryInterface", "AddRef", "Release", "Compact", "CreateClipper", "CreatePalette", "CreateSurface", "DuplicateSurface", "EnumDisplayModes", "EnumSurfaces", "FlipToGDISurface", "GetCaps", "GetDisplayMode", "GetFourCCCodes", "GetGDISurface", "GetMonitorFrequency", "GetScanLine", "GetVerticalBlankStatus", "Initialize", "RestoreDisplayMode", "SetCooperativeLevel", "SetDisplayMode", "WaitForVerticalBlank" };
const names2 = names1 ++ [_][]const u8{"GetAvailableVidMem"};
const names3 = names2 ++ [_][]const u8{"GetSurfaceFromDC"};
const names4 = names3 ++ [_][]const u8{ "RestoreAllSurfaces", "TestCooperativeLevel", "GetDeviceIdentifier" };
const names7 = names4 ++ [_][]const u8{ "StartModeTest", "EvaluateMode" };

const vt1 = core.vtable(&names1, .{ Ver(1), Calls });
// IDirectDraw2 on: SetDisplayMode with a refresh rate (Calls')
const vt2 = core.vtable(&names2, .{ V2(2), Calls });
const vt3 = core.vtable(&names3, .{ V2(3), Calls });
const vt4 = core.vtable(&names4, .{ V2(4), Calls });
const vt7 = core.vtable(&names7, .{ V2(7), Calls });

// A version's calls but IDirectDraw's SetDisplayMode
fn V2(comptime v: u8) type {
    const V = Ver(v);
    return struct {
        pub const CreateSurface = V.CreateSurface;
        pub const DuplicateSurface = V.DuplicateSurface;
        pub const EnumDisplayModes = V.EnumDisplayModes;
        pub const EnumSurfaces = V.EnumSurfaces;
        pub const GetGDISurface = V.GetGDISurface;
        pub const GetSurfaceFromDC = V.GetSurfaceFromDC;
        pub const GetDeviceIdentifier = V.GetDeviceIdentifier;
    };
}
