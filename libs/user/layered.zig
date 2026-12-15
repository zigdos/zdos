// WINDOW SHAPES AND SEE-THROUGH WINDOWS: window regions
// (SetWindowRgn) and layered windows (SetLayeredWindowAttributes,
// UpdateLayeredWindow) of top-level windows, which ZWIN draws and
// hit-tests (Op.shape, Op.layered). A child's region is kept and
// answered, not clipped to.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../user.zig");
const w = zdos.win32;
const gdi = zdos.gdi;
const zwin = zdos.zwin;
const cc = w.cc;
const HWND = w.HWND;
const HDC = w.HDC;
const HANDLE = w.HANDLE;
const BOOL = w.BOOL;
const DWORD = w.DWORD;
const COLORREF = w.COLORREF;
const a = zdos.allocator;

const WS_EX_LAYERED: DWORD = 0x80000;
const RGN_COPY = 5;
const ERROR = 0; // a region's type: none

// REGIONS

// The region's rectangles to ZWIN (none: the whole frame)
fn sendShape(x: *core.Wnd) void {
    const z = &(x.zw orelse return);
    if (x.rgn == 0) {
        core.client.setShape(z, &.{}) catch {};
        return;
    }
    const g = core.gdiTable() orelse return;
    const n = g.GetRegionData(x.rgn, 0, null);
    if (n < 32) return;
    const buf = a.alloc(u8, n) catch return;
    defer a.free(buf);
    if (g.GetRegionData(x.rgn, n, buf.ptr) == 0) return;
    // RGNDATAHEADER: size, type, count, size of the rectangles, bounds:
    const count = std.mem.readInt(u32, buf[8..12], .little);
    const rects = a.alloc(gdi.Rect, count) catch return;
    defer a.free(rects);
    for (rects, 0..) |*r, i| {
        const p = buf[32 + i * 16 ..][0..16];
        r.* = .{
            .left = std.mem.readInt(i32, p[0..4], .little),
            .top = std.mem.readInt(i32, p[4..8], .little),
            .right = std.mem.readInt(i32, p[8..12], .little),
            .bottom = std.mem.readInt(i32, p[12..16], .little),
        };
    }
    // no rectangles: nothing of it shows (an empty region):
    if (count == 0) {
        const none = [1]gdi.Rect{.{}};
        core.client.setShape(z, &none) catch {};
        return;
    }
    core.client.setShape(z, rects) catch {};
}

// The region is the system's from now on (deleted with the window or
// the next region), in the window's coordinates; 0: no region
pub fn SetWindowRgn(h: HWND, rgn: HANDLE, _: BOOL) callconv(cc) i32 {
    const x = core.wndOf(h) orelse return 0;
    if (x.rgn != 0 and x.rgn != rgn) if (core.gdiTable()) |g| {
        _ = g.DeleteObject(x.rgn);
    };
    x.rgn = rgn;
    sendShape(x);
    return 1;
}

// A copy into rgn; its type (ERROR: no region set)
pub fn GetWindowRgn(h: HWND, rgn: HANDLE) callconv(cc) i32 {
    const x = core.wndOf(h) orelse return ERROR;
    if (x.rgn == 0 or rgn == 0) return ERROR;
    const g = core.gdiTable() orelse return ERROR;
    return g.CombineRgn(rgn, x.rgn, 0, RGN_COPY);
}

pub fn GetWindowRgnBox(h: HWND, r: ?*w.RECT) callconv(cc) i32 {
    const x = core.wndOf(h) orelse return ERROR;
    const out = r orelse return ERROR;
    if (x.rgn == 0) return ERROR;
    const g = core.gdiTable() orelse return ERROR;
    return g.GetRgnBox(x.rgn, out);
}

// LAYERED WINDOWS

const LWA_COLORKEY: DWORD = 1;
const LWA_ALPHA: DWORD = 2;
const ULW_COLORKEY: DWORD = 1;
const ULW_ALPHA: DWORD = 2;
const ULW_OPAQUE: DWORD = 4;
const AC_SRC_ALPHA: u8 = 1;

// SetLayeredWindowAttributes' last values, as GetLayered... answers
const Attrs = struct { hwnd: HWND, key: COLORREF, alpha: u8, flags: DWORD };
var attrs: std.ArrayListUnmanaged(Attrs) = .empty;

fn attrsOf(h: HWND) ?*Attrs {
    for (attrs.items) |*x| if (x.hwnd == h) return x;
    return null;
}

pub fn SetLayeredWindowAttributes(h: HWND, key: COLORREF, alpha: u8, flags: DWORD) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    if (x.ex & WS_EX_LAYERED == 0) return 0;
    if (attrsOf(h)) |at| {
        at.* = .{ .hwnd = h, .key = key, .alpha = alpha, .flags = flags };
    } else attrs.append(a, .{ .hwnd = h, .key = key, .alpha = alpha, .flags = flags }) catch return 0;
    x.layered_picture = false;
    if (x.zw) |*z| {
        var f: u32 = 0;
        if (flags & LWA_ALPHA != 0) f |= zwin.Layer.alpha;
        if (flags & LWA_COLORKEY != 0) f |= zwin.Layer.color_key;
        core.client.setLayered(z, f, alpha, w.rgb(key)) catch {};
    }
    return 1;
}

// WS_EX_LAYERED taken away (SetWindowLong): opaque again, its
// attributes forgotten (as Windows: added back, it shows nothing
// until they are set again)
pub fn exChanged(x: *core.Wnd, old: DWORD) void {
    if (old & WS_EX_LAYERED == 0 or x.ex & WS_EX_LAYERED != 0) return;
    for (attrs.items, 0..) |at, i| if (at.hwnd == x.hwnd) {
        _ = attrs.swapRemove(i);
        break;
    };
    x.layered_picture = false;
    if (x.zw) |*z| core.client.setLayered(z, 0, 255, 0) catch {};
}

// Only what SetLayeredWindowAttributes set (Windows: not after
// UpdateLayeredWindow)
pub fn GetLayeredWindowAttributes(h: HWND, key: ?*COLORREF, alpha: ?*u8, flags: ?*DWORD) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    if (x.ex & WS_EX_LAYERED == 0 or x.layered_picture) return 0;
    const at = attrsOf(h) orelse return 0;
    if (key) |k| k.* = at.key;
    if (alpha) |v| v.* = at.alpha;
    if (flags) |f| f.* = at.flags;
    return 1;
}

const OBJ_BITMAP = 7;
const SWP_NOSIZE = 0x1;
const SWP_NOMOVE = 0x2;
const SWP_NOZORDER = 0x4;
const SWP_NOACTIVATE = 0x10;

// The window's place and size, then its picture from src's bitmap at
// src_at (its own alpha with ULW_ALPHA and AC_SRC_ALPHA), shown
// see-through as flags say
pub fn UpdateLayeredWindow(h: HWND, _: HDC, dst_at: ?*const w.POINT, size: ?*const w.SIZE, src: HDC, src_at: ?*const w.POINT, key: COLORREF, blend: ?*const zdos.user_api.BLENDFUNCTION, flags: DWORD) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    if (x.ex & WS_EX_LAYERED == 0 or x.parent != null) return 0;
    if (dst_at != null or size != null) {
        var sw: u32 = SWP_NOZORDER | SWP_NOACTIVATE;
        if (dst_at == null) sw |= SWP_NOMOVE;
        if (size == null) sw |= SWP_NOSIZE;
        const p = if (dst_at) |d| d.* else w.POINT{};
        const sz = if (size) |s| s.* else w.SIZE{};
        _ = core.SetWindowPos(h, 0, p.x, p.y, sz.cx, sz.cy, sw);
    }
    const z = &(x.zw orelse return 0);
    if (src != 0) {
        const g = core.gdiTable() orelse return 0;
        const bmp = g.GetCurrentObject(src, OBJ_BITMAP);
        var from: gdi.Surface = undefined;
        if (bmp == 0 or g.zdos_gdi_bitmap_surface(bmp, &from) == 0) return 0;
        const sp = if (src_at) |q| q.* else w.POINT{};
        const wd = @min(z.surface.width, from.width - sp.x);
        const ht = @min(z.surface.height, from.height - sp.y);
        var y: i32 = 0;
        while (y < ht) : (y += 1) {
            if (sp.y + y < 0) continue;
            const s_row = from.row(sp.y + y);
            const d_row = z.surface.row(y);
            var i: i32 = 0;
            while (i < wd) : (i += 1) {
                if (sp.x + i < 0) continue;
                d_row[@intCast(i)] = s_row[@intCast(sp.x + i)];
            }
        }
    }
    var f: u32 = 0;
    var alpha: u8 = 255;
    if (flags & ULW_ALPHA != 0) if (blend) |b| {
        if (b.AlphaFormat & AC_SRC_ALPHA != 0) f |= zwin.Layer.pixel_alpha;
        if (b.SourceConstantAlpha != 255) {
            f |= zwin.Layer.alpha;
            alpha = b.SourceConstantAlpha;
        }
    };
    if (flags & ULW_COLORKEY != 0) f |= zwin.Layer.color_key;
    if (flags & ULW_OPAQUE != 0) f = 0;
    core.client.setLayered(z, f, alpha, w.rgb(key)) catch {};
    x.layered_picture = true;
    core.client.present(z, z.surface.bounds()) catch {};
    return 1;
}

const UPDATELAYEREDWINDOWINFO = extern struct {
    cbSize: DWORD,
    hdcDst: HDC,
    pptDst: ?*const w.POINT,
    psize: ?*const w.SIZE,
    hdcSrc: HDC,
    pptSrc: ?*const w.POINT,
    crKey: COLORREF,
    pblend: ?*const zdos.user_api.BLENDFUNCTION,
    dwFlags: DWORD,
    prcDirty: ?*const w.RECT,
};

pub fn UpdateLayeredWindowIndirect(h: HWND, info: ?*const anyopaque) callconv(cc) BOOL {
    const u: *align(1) const UPDATELAYEREDWINDOWINFO = @ptrCast(info orelse return 0);
    return UpdateLayeredWindow(h, u.hdcDst, u.pptDst, u.psize, u.hdcSrc, u.pptSrc, u.crKey, u.pblend, u.dwFlags);
}
