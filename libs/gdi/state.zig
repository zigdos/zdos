// A DC'S STATE: saved and restored (SaveDC), the viewport's and the
// window's origins (MM_TEXT only: one logical unit a pixel), the mix mode
// (R2_), the fill mode, the current position, logical and device points.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../gdi.zig");
const gdi = zdos.gdi;
const w = zdos.win32;
const cc = core.cc;
const a = core.a;
const HDC = w.HDC;
const HGDIOBJ = w.HGDIOBJ;
const BOOL = w.BOOL;
const Dc = core.Dc;

pub const Saved = struct {
    brush: HGDIOBJ,
    pen: HGDIOBJ,
    font: HGDIOBJ,
    bitmap: HGDIOBJ,
    text: u32,
    bk: u32,
    bk_mode: i32,
    x: i32,
    y: i32,
    dc_brush: u32,
    dc_pen: u32,
    vp_x: i32,
    vp_y: i32,
    wo_x: i32,
    wo_y: i32,
    rop2: i32,
    text_align: u32,
    char_extra: i32,
    stretch: i32,
    fill_mode: i32,
    clip: gdi.Region,
};

// ALTERNATE (one for all DCs, the rule polygons fill by)
var fill_modes: i32 = 1;

pub fn SaveDC(hdc: HDC) callconv(cc) i32 {
    const dc = core.dcOf(hdc) orelse return 0;
    var clip = gdi.Region.init(a);
    clip.copyFrom(&dc.clip) catch return 0;
    dc.saved.append(a, .{
        .brush = dc.brush,
        .pen = dc.pen,
        .font = dc.font,
        .bitmap = dc.bitmap,
        .text = dc.text,
        .bk = dc.bk,
        .bk_mode = dc.bk_mode,
        .x = dc.x,
        .y = dc.y,
        .dc_brush = dc.dc_brush,
        .dc_pen = dc.dc_pen,
        .vp_x = dc.vp_x,
        .vp_y = dc.vp_y,
        .wo_x = dc.wo_x,
        .wo_y = dc.wo_y,
        .rop2 = dc.rop2,
        .text_align = dc.text_align,
        .char_extra = dc.char_extra,
        .stretch = dc.stretch,
        .fill_mode = fill_modes,
        .clip = clip,
    }) catch {
        clip.deinit();
        return 0;
    };
    return @intCast(dc.saved.items.len);
}

// n > 0: that save; n < 0: that many back
pub fn RestoreDC(hdc: HDC, n: i32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const count: i32 = @intCast(dc.saved.items.len);
    const want: i32 = if (n < 0) count + n + 1 else n;
    if (want < 1 or want > count) return 0;
    // the later saves go:
    while (@as(i32, @intCast(dc.saved.items.len)) > want) {
        var sv = dc.saved.pop().?;
        sv.clip.deinit();
    }
    var sv = dc.saved.pop().?;
    defer sv.clip.deinit();
    dc.brush = sv.brush;
    dc.pen = sv.pen;
    dc.font = sv.font;
    if (dc.memory and sv.bitmap != dc.bitmap) _ = core.selectBitmap(dc, sv.bitmap);
    dc.text = sv.text;
    dc.bk = sv.bk;
    dc.bk_mode = sv.bk_mode;
    dc.x = sv.x;
    dc.y = sv.y;
    dc.dc_brush = sv.dc_brush;
    dc.dc_pen = sv.dc_pen;
    dc.vp_x = sv.vp_x;
    dc.vp_y = sv.vp_y;
    dc.wo_x = sv.wo_x;
    dc.wo_y = sv.wo_y;
    dc.rop2 = sv.rop2;
    dc.text_align = sv.text_align;
    dc.char_extra = sv.char_extra;
    dc.stretch = sv.stretch;
    fill_modes = sv.fill_mode;
    dc.clip.copyFrom(&sv.clip) catch {};
    dc.place();
    return 1;
}

// ORIGINS

fn out(p: ?*w.POINT, x: i32, y: i32) void {
    if (p) |q| q.* = .{ .x = x, .y = y };
}

pub fn SetViewportOrgEx(hdc: HDC, x: i32, y: i32, old: ?*w.POINT) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    out(old, dc.vp_x, dc.vp_y);
    dc.vp_x = x;
    dc.vp_y = y;
    dc.place();
    return 1;
}

pub fn GetViewportOrgEx(hdc: HDC, p: ?*w.POINT) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    out(p, dc.vp_x, dc.vp_y);
    return 1;
}

pub fn OffsetViewportOrgEx(hdc: HDC, dx: i32, dy: i32, old: ?*w.POINT) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    return SetViewportOrgEx(hdc, dc.vp_x + dx, dc.vp_y + dy, old);
}

pub fn SetWindowOrgEx(hdc: HDC, x: i32, y: i32, old: ?*w.POINT) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    out(old, dc.wo_x, dc.wo_y);
    dc.wo_x = x;
    dc.wo_y = y;
    dc.place();
    return 1;
}

pub fn GetWindowOrgEx(hdc: HDC, p: ?*w.POINT) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    out(p, dc.wo_x, dc.wo_y);
    return 1;
}

pub fn OffsetWindowOrgEx(hdc: HDC, dx: i32, dy: i32, old: ?*w.POINT) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    return SetWindowOrgEx(hdc, dc.wo_x + dx, dc.wo_y + dy, old);
}

// Extents only matter in the scaled mapping modes, which aren't here
pub fn SetViewportExtEx(_: HDC, _: i32, _: i32, old: ?*w.SIZE) callconv(cc) BOOL {
    if (old) |o| o.* = .{ .cx = 1, .cy = 1 };
    return 1;
}

pub fn SetWindowExtEx(_: HDC, _: i32, _: i32, old: ?*w.SIZE) callconv(cc) BOOL {
    if (old) |o| o.* = .{ .cx = 1, .cy = 1 };
    return 1;
}

// MM_TEXT: the extents stay 1, as the Set ones leave them
pub fn ScaleViewportExtEx(_: HDC, _: i32, _: i32, _: i32, _: i32, old: ?*w.SIZE) callconv(cc) BOOL {
    if (old) |o| o.* = .{ .cx = 1, .cy = 1 };
    return 1;
}

pub fn ScaleWindowExtEx(_: HDC, _: i32, _: i32, _: i32, _: i32, old: ?*w.SIZE) callconv(cc) BOOL {
    if (old) |o| o.* = .{ .cx = 1, .cy = 1 };
    return 1;
}

pub fn GetViewportExtEx(_: HDC, p: ?*w.SIZE) callconv(cc) BOOL {
    if (p) |o| o.* = .{ .cx = 1, .cy = 1 };
    return 1;
}

pub fn GetWindowExtEx(_: HDC, p: ?*w.SIZE) callconv(cc) BOOL {
    if (p) |o| o.* = .{ .cx = 1, .cy = 1 };
    return 1;
}

const MM_TEXT = 1;

// MM_TEXT only (0 for the others, as a failure)
pub fn SetMapMode(hdc: HDC, mode: i32) callconv(cc) i32 {
    _ = core.dcOf(hdc) orelse return 0;
    return if (mode == MM_TEXT) MM_TEXT else 0;
}

pub fn GetMapMode(hdc: HDC) callconv(cc) i32 {
    _ = core.dcOf(hdc) orelse return 0;
    return MM_TEXT;
}

pub fn LPtoDP(hdc: HDC, pts: ?[*]w.POINT, n: i32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    if (pts) |p| for (p[0..@intCast(@max(n, 0))]) |*q| {
        q.x += dc.vp_x - dc.wo_x;
        q.y += dc.vp_y - dc.wo_y;
    };
    return 1;
}

pub fn DPtoLP(hdc: HDC, pts: ?[*]w.POINT, n: i32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    if (pts) |p| for (p[0..@intCast(@max(n, 0))]) |*q| {
        q.x -= dc.vp_x - dc.wo_x;
        q.y -= dc.vp_y - dc.wo_y;
    };
    return 1;
}

// The DC's place on the screen: its window's corner in the picture
pub fn GetDCOrgEx(hdc: HDC, p: ?*w.POINT) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    out(p, dc.base_ox, dc.base_oy);
    return 1;
}

// GM_COMPATIBLE only; no world transforms
pub fn SetGraphicsMode(_: HDC, _: i32) callconv(cc) i32 {
    return 1;
}

pub fn GetGraphicsMode(_: HDC) callconv(cc) i32 {
    return 1;
}

pub fn SetWorldTransform(_: HDC, _: ?*const anyopaque) callconv(cc) BOOL {
    return 0;
}

pub fn ModifyWorldTransform(_: HDC, _: ?*const anyopaque, _: u32) callconv(cc) BOOL {
    return 0;
}

const XFORM = extern struct { m11: f32, m12: f32, m21: f32, m22: f32, dx: f32, dy: f32 };

// The identity: no world transforms here
pub fn GetWorldTransform(hdc: HDC, to: ?*anyopaque) callconv(cc) BOOL {
    _ = core.dcOf(hdc) orelse return 0;
    const x: *align(1) XFORM = @ptrCast(to orelse return 0);
    x.* = .{ .m11 = 1, .m12 = 0, .m21 = 0, .m22 = 1, .dx = 0, .dy = 0 };
    return 1;
}

// MIXING AND FILLING

pub fn SetROP2(hdc: HDC, mode: i32) callconv(cc) i32 {
    const dc = core.dcOf(hdc) orelse return 0;
    defer dc.rop2 = mode;
    return dc.rop2;
}

pub fn GetROP2(hdc: HDC) callconv(cc) i32 {
    const dc = core.dcOf(hdc) orelse return 0;
    return dc.rop2;
}

pub fn SetPolyFillMode(_: HDC, mode: i32) callconv(cc) i32 {
    defer fill_modes = mode;
    return fill_modes;
}

pub fn GetPolyFillMode(_: HDC) callconv(cc) i32 {
    return fill_modes;
}

pub fn polyFillMode() i32 {
    return fill_modes;
}

// Kept for GetBrushOrgEx; hatches line up from the DC's corner
pub fn SetBrushOrgEx(hdc: HDC, x: i32, y: i32, old: ?*w.POINT) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    out(old, dc.brush_org[0], dc.brush_org[1]);
    dc.brush_org = .{ x, y };
    return 1;
}

pub fn GetCurrentPositionEx(hdc: HDC, p: ?*w.POINT) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    out(p, dc.x, dc.y);
    return 1;
}

pub fn GetDCBrushColor(hdc: HDC) callconv(cc) u32 {
    const dc = core.dcOf(hdc) orelse return w.CLR_INVALID;
    return w.colorref(dc.dc_brush);
}

pub fn GetDCPenColor(hdc: HDC) callconv(cc) u32 {
    const dc = core.dcOf(hdc) orelse return w.CLR_INVALID;
    return w.colorref(dc.dc_pen);
}

pub fn SetArcDirection(_: HDC, _: i32) callconv(cc) i32 {
    return 1; // AD_COUNTERCLOCKWISE
}

pub fn GetArcDirection(_: HDC) callconv(cc) i32 {
    return 1;
}
