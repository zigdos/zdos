// USER32'S DRAWING HELPERS on GDI.ZDL: the focus rectangle, 3-D edges,
// frame controls (buttons, caption buttons, scroll arrows, check
// marks) in the theme's colours, text with tabs.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../user.zig");
const w = zdos.win32;
const cc = w.cc;
const HDC = w.HDC;
const HANDLE = w.HANDLE;
const BOOL = w.BOOL;
const UINT = w.UINT;
const RECT = w.RECT;

fn G() *const zdos.gdi_api.Api {
    return core.gdi_t;
}

fn fill(dc: HDC, r: RECT, color_index: i32) void {
    _ = G().zdos_gdi_fill_rect(dc, &r, G().zdos_gdi_sys_color_brush(color_index));
}

const DSTINVERT: u32 = 0x00550009;

// Dotted and inverted, as Windows' (every other pixel; twice: gone)
pub fn DrawFocusRect(dc: HDC, r: ?*const RECT) callconv(cc) BOOL {
    const p = (r orelse return 0).*;
    if (p.right <= p.left or p.bottom <= p.top) return 1;
    var x = p.left;
    while (x < p.right) : (x += 1) {
        if (@mod(x + p.top, 2) == 0) _ = G().PatBlt(dc, x, p.top, 1, 1, DSTINVERT);
        if (p.height() > 1 and @mod(x + p.bottom - 1, 2) == 0) _ = G().PatBlt(dc, x, p.bottom - 1, 1, 1, DSTINVERT);
    }
    var y = p.top + 1;
    while (y < p.bottom - 1) : (y += 1) {
        if (@mod(p.left + y, 2) == 0) _ = G().PatBlt(dc, p.left, y, 1, 1, DSTINVERT);
        if (p.width() > 1 and @mod(p.right - 1 + y, 2) == 0) _ = G().PatBlt(dc, p.right - 1, y, 1, 1, DSTINVERT);
    }
    return 1;
}

// EDGES: two lines a side, each raised (light top-left) or sunken

const BDR_RAISEDOUTER = 0x1;
const BDR_SUNKENOUTER = 0x2;
const BDR_RAISEDINNER = 0x4;
const BDR_SUNKENINNER = 0x8;
const BF_LEFT = 0x1;
const BF_TOP = 0x2;
const BF_RIGHT = 0x4;
const BF_BOTTOM = 0x8;
const BF_MIDDLE = 0x800;
const BF_FLAT = 0x4000;
const BF_MONO = 0x8000;
const BF_ADJUST = 0x2000;
const BF_SOFT = 0x1000;

const COLOR_3DDKSHADOW = 21;
const COLOR_3DLIGHT = 22;
const COLOR_BTNSHADOW = 16;
const COLOR_BTNHIGHLIGHT = 20;
const COLOR_WINDOWFRAME = 6;

fn line(dc: HDC, r: *RECT, flags: UINT, top_left: i32, bottom_right: i32) void {
    if (flags & BF_LEFT != 0) fill(dc, .{ .left = r.left, .top = r.top, .right = r.left + 1, .bottom = r.bottom }, top_left);
    if (flags & BF_TOP != 0) fill(dc, .{ .left = r.left, .top = r.top, .right = r.right, .bottom = r.top + 1 }, top_left);
    if (flags & BF_RIGHT != 0) fill(dc, .{ .left = r.right - 1, .top = r.top, .right = r.right, .bottom = r.bottom }, bottom_right);
    if (flags & BF_BOTTOM != 0) fill(dc, .{ .left = r.left, .top = r.bottom - 1, .right = r.right, .bottom = r.bottom }, bottom_right);
    if (flags & BF_LEFT != 0) r.left += 1;
    if (flags & BF_TOP != 0) r.top += 1;
    if (flags & BF_RIGHT != 0) r.right -= 1;
    if (flags & BF_BOTTOM != 0) r.bottom -= 1;
}

pub fn DrawEdge(dc: HDC, rp: ?*RECT, edge: UINT, flags: UINT) callconv(cc) BOOL {
    const out = rp orelse return 0;
    var r = out.*;
    if (flags & (BF_FLAT | BF_MONO) != 0) {
        const c: i32 = if (flags & BF_MONO != 0) COLOR_WINDOWFRAME else COLOR_BTNSHADOW;
        if (edge & (BDR_RAISEDOUTER | BDR_SUNKENOUTER) != 0) line(dc, &r, flags, c, c);
        if (edge & (BDR_RAISEDINNER | BDR_SUNKENINNER) != 0) line(dc, &r, flags, w.COLOR_BTNFACE, w.COLOR_BTNFACE);
    } else {
        // the theme's flat look, not Windows 95's bevels: the outer edge
        // one border line, the inner edge its room only (sizes as
        // Windows', so programs' layouts stay):
        if (edge & (BDR_RAISEDOUTER | BDR_SUNKENOUTER) != 0) {
            line(dc, &r, flags, COLOR_BTNSHADOW, COLOR_BTNSHADOW);
        } else if (edge & (BDR_RAISEDINNER | BDR_SUNKENINNER) != 0) {
            line(dc, &r, flags, COLOR_BTNSHADOW, COLOR_BTNSHADOW);
        }
        if (edge & (BDR_RAISEDOUTER | BDR_SUNKENOUTER) != 0 and edge & (BDR_RAISEDINNER | BDR_SUNKENINNER) != 0)
            line(dc, &r, flags, w.COLOR_BTNFACE, w.COLOR_BTNFACE);
    }
    if (flags & BF_MIDDLE != 0 and r.right > r.left and r.bottom > r.top) fill(dc, r, w.COLOR_BTNFACE);
    if (flags & BF_ADJUST != 0) out.* = r;
    return 1;
}

// FRAME CONTROLS

const DFC_CAPTION = 1;
const DFC_MENU = 2;
const DFC_SCROLL = 3;
const DFC_BUTTON = 4;
const DFCS_BUTTONCHECK = 0x0000;
const DFCS_BUTTONRADIO = 0x0004;
const DFCS_BUTTONPUSH = 0x0010;
const DFCS_CAPTIONCLOSE = 0x0000;
const DFCS_CAPTIONMIN = 0x0001;
const DFCS_CAPTIONMAX = 0x0002;
const DFCS_CAPTIONRESTORE = 0x0003;
const DFCS_SCROLLUP = 0x0000;
const DFCS_SCROLLDOWN = 0x0001;
const DFCS_SCROLLLEFT = 0x0002;
const DFCS_SCROLLRIGHT = 0x0003;
const DFCS_MENUCHECK = 0x0001;
const DFCS_INACTIVE = 0x0100;
const DFCS_PUSHED = 0x0200;
const DFCS_CHECKED = 0x0400;

fn pen(dc: HDC, color_index: i32, width: i32) HANDLE {
    return G().SelectObject(dc, G().CreatePen(0, width, G().zdos_gdi_sys_color(color_index)));
}

fn unpen(dc: HDC, old: HANDLE) void {
    _ = G().DeleteObject(G().SelectObject(dc, old));
}

fn poly(dc: HDC, pts: []const [2]i32) void {
    _ = G().MoveToEx(dc, pts[0][0], pts[0][1], null);
    for (pts[1..]) |p| _ = G().LineTo(dc, p[0], p[1]);
}

// A chevron pointing up, down, left or right in r
fn arrow(dc: HDC, r: RECT, dir: UINT, ink: i32) void {
    const cx = r.left + @divTrunc(r.width(), 2);
    const cy = r.top + @divTrunc(r.height(), 2);
    const s = @max(2, @divTrunc(@min(r.width(), r.height()), 5));
    const old = pen(dc, ink, @max(1, @divTrunc(s, 2)));
    defer unpen(dc, old);
    switch (dir) {
        DFCS_SCROLLUP => poly(dc, &.{ .{ cx - s, cy + s / 2 }, .{ cx, cy - s / 2 }, .{ cx + s, cy + s / 2 } }),
        DFCS_SCROLLDOWN => poly(dc, &.{ .{ cx - s, cy - s / 2 }, .{ cx, cy + s / 2 }, .{ cx + s, cy - s / 2 } }),
        DFCS_SCROLLLEFT => poly(dc, &.{ .{ cx + s / 2, cy - s }, .{ cx - s / 2, cy }, .{ cx + s / 2, cy + s } }),
        else => poly(dc, &.{ .{ cx - s / 2, cy - s }, .{ cx + s / 2, cy }, .{ cx - s / 2, cy + s } }),
    }
}

fn check(dc: HDC, r: RECT, ink: i32) void {
    const s = @max(2, @divTrunc(@min(r.width(), r.height()), 4));
    const cx = r.left + @divTrunc(r.width(), 2);
    const cy = r.top + @divTrunc(r.height(), 2);
    const old = pen(dc, ink, @max(1, @divTrunc(s, 2)));
    defer unpen(dc, old);
    poly(dc, &.{ .{ cx - s, cy }, .{ cx - s / 3, cy + s * 2 / 3 }, .{ cx + s, cy - s * 2 / 3 } });
}

pub fn DrawFrameControl(dc: HDC, rp: ?*RECT, kind: UINT, state: UINT) callconv(cc) BOOL {
    const r = (rp orelse return 0).*;
    const ink: i32 = if (state & DFCS_INACTIVE != 0) w.COLOR_GRAYTEXT else w.COLOR_BTNTEXT;
    const face: i32 = if (state & DFCS_PUSHED != 0) w.COLOR_HIGHLIGHT else w.COLOR_BTNFACE;
    switch (kind) {
        DFC_BUTTON => {
            const part = state & 0x1F;
            if (part == DFCS_BUTTONPUSH) {
                fill(dc, r, face);
                var e = r;
                _ = DrawEdge(dc, &e, if (state & DFCS_PUSHED != 0) BDR_SUNKENOUTER else BDR_RAISEDINNER, BF_LEFT | BF_TOP | BF_RIGHT | BF_BOTTOM);
            } else if (part & DFCS_BUTTONRADIO != 0) {
                const old_b = G().SelectObject(dc, G().zdos_gdi_sys_color_brush(w.COLOR_WINDOW));
                const old_p = pen(dc, w.COLOR_WINDOWFRAME, 1);
                _ = G().Ellipse(dc, r.left, r.top, r.right, r.bottom);
                unpen(dc, old_p);
                _ = G().SelectObject(dc, old_b);
                if (state & DFCS_CHECKED != 0) {
                    const i = @divTrunc(r.width(), 3);
                    const ob = G().SelectObject(dc, G().zdos_gdi_sys_color_brush(ink));
                    const op = pen(dc, ink, 1);
                    _ = G().Ellipse(dc, r.left + i, r.top + i, r.right - i, r.bottom - i);
                    unpen(dc, op);
                    _ = G().SelectObject(dc, ob);
                }
            } else {
                fill(dc, r, w.COLOR_WINDOW);
                _ = G().zdos_gdi_frame_rect(dc, &r, G().zdos_gdi_sys_color_brush(COLOR_WINDOWFRAME));
                if (state & DFCS_CHECKED != 0) check(dc, r, ink);
            }
        },
        DFC_CAPTION => {
            fill(dc, r, face);
            const s = @max(2, @divTrunc(@min(r.width(), r.height()), 4));
            const cx = r.left + @divTrunc(r.width(), 2);
            const cy = r.top + @divTrunc(r.height(), 2);
            const old = pen(dc, ink, 1);
            defer unpen(dc, old);
            switch (state & 0xF) {
                DFCS_CAPTIONCLOSE => {
                    poly(dc, &.{ .{ cx - s, cy - s }, .{ cx + s, cy + s } });
                    poly(dc, &.{ .{ cx + s, cy - s }, .{ cx - s, cy + s } });
                },
                DFCS_CAPTIONMIN => poly(dc, &.{ .{ cx - s, cy + s }, .{ cx + s, cy + s } }),
                else => {
                    const b = RECT{ .left = cx - s, .top = cy - s, .right = cx + s, .bottom = cy + s };
                    _ = G().zdos_gdi_frame_rect(dc, &b, G().zdos_gdi_sys_color_brush(ink));
                },
            }
        },
        DFC_SCROLL => {
            fill(dc, r, face);
            arrow(dc, r, state & 0xF, ink);
        },
        DFC_MENU => if (state & 0xF == DFCS_MENUCHECK) check(dc, r, ink) else arrow(dc, r, DFCS_SCROLLRIGHT, ink),
        else => return 0,
    }
    return 1;
}

// TEXT

const DRAWTEXTPARAMS = zdos.user_api.DRAWTEXTPARAMS;

pub fn DrawTextExW(dc: HDC, text: ?[*]u16, n: i32, rp: ?*RECT, flags: UINT, params: ?*DRAWTEXTPARAMS) callconv(cc) i32 {
    const r = rp orelse return 0;
    var area = r.*;
    if (params) |p| {
        area.left += p.iLeftMargin;
        area.right -= p.iRightMargin;
    }
    const h = G().zdos_gdi_draw_text_w(dc, text orelse return 0, n, &area, flags);
    if (params) |p| p.uiLengthDrawn = if (n < 0) @intCast(std.mem.len(@as([*:0]const u16, @ptrCast(text.?)))) else @intCast(n);
    if (flags & 0x400 != 0) { // DT_CALCRECT
        r.right = area.right + (if (params) |p| p.iRightMargin else 0);
        r.bottom = area.bottom;
    }
    return h;
}

// USER32'S DRAWING, as Windows has it in user32: GDI.ZDL draws

pub fn FillRect(dc: HDC, r: *const RECT, brush: HANDLE) callconv(cc) i32 {
    const g = core.gdiTable() orelse return 0;
    return g.zdos_gdi_fill_rect(dc, r, brush);
}

pub fn FrameRect(dc: HDC, r: *const RECT, brush: HANDLE) callconv(cc) i32 {
    const g = core.gdiTable() orelse return 0;
    return g.zdos_gdi_frame_rect(dc, r, brush);
}

pub fn DrawTextW(dc: HDC, s: [*]const u16, n: i32, r: *RECT, flags: UINT) callconv(cc) i32 {
    const g = core.gdiTable() orelse return 0;
    return g.zdos_gdi_draw_text_w(dc, s, n, r, flags);
}

pub fn DrawTextA(dc: HDC, s: [*]const u8, n: i32, r: *RECT, flags: UINT) callconv(cc) i32 {
    const g = core.gdiTable() orelse return 0;
    return g.zdos_gdi_draw_text_a(dc, s, n, r, flags);
}

pub fn GetSysColor(i: i32) callconv(cc) w.DWORD {
    const g = core.gdiTable() orelse return 0;
    return g.zdos_gdi_sys_color(i);
}

pub fn GetSysColorBrush(i: i32) callconv(cc) HANDLE {
    const g = core.gdiTable() orelse return 0;
    return g.zdos_gdi_sys_color_brush(i);
}

pub fn DrawTextExA(dc: HDC, text: ?[*]u8, n: i32, rp: ?*RECT, flags: UINT, _: ?*DRAWTEXTPARAMS) callconv(cc) i32 {
    return G().zdos_gdi_draw_text_a(dc, text orelse return 0, n, rp orelse return 0, flags);
}

// Tabs every 8 average characters (or at the stops given, the
// last one repeating)
fn tabbed(dc: HDC, x: i32, y: i32, s: []const u16, stops: []const i32, origin: i32, draw: bool) i32 {
    var sz: w.SIZE = .{};
    _ = G().GetTextExtentPoint32W(dc, &[_]u16{'n'}, 1, &sz);
    const avg = @max(1, sz.cx);
    var px = x;
    var start: usize = 0;
    var stop_i: usize = 0;
    var i: usize = 0;
    while (i <= s.len) : (i += 1) {
        if (i < s.len and s[i] != '\t') continue;
        if (i > start) {
            if (draw) _ = G().TextOutW(dc, px, y, s[start..].ptr, @intCast(i - start));
            _ = G().GetTextExtentPoint32W(dc, s[start..].ptr, @intCast(i - start), &sz);
            px += sz.cx;
        }
        if (i < s.len) {
            // the next stop past px:
            const rel = px - origin;
            var next: i32 = 0;
            if (stops.len == 0) {
                next = (@divFloor(rel, avg * 8) + 1) * avg * 8;
            } else {
                while (stop_i < stops.len and stops[stop_i] <= rel) stop_i += 1;
                next = if (stop_i < stops.len) stops[stop_i] else blk: {
                    const step = if (stops.len == 1) stops[0] else stops[stops.len - 1] - stops[stops.len - 2];
                    break :blk (@divFloor(rel, @max(step, 1)) + 1) * @max(step, 1);
                };
            }
            px = origin + next;
        }
        start = i + 1;
    }
    return px - x;
}

pub fn TabbedTextOutW(dc: HDC, x: i32, y: i32, s: ?[*]const u16, n: i32, nstops: i32, stops: ?[*]const i32, origin: i32) callconv(cc) i32 {
    const t = (s orelse return 0)[0..@intCast(@max(n, 0))];
    const st: []const i32 = if (stops) |p| p[0..@intCast(@max(nstops, 0))] else &.{};
    var sz: w.SIZE = .{};
    _ = G().GetTextExtentPoint32W(dc, &[_]u16{'n'}, 1, &sz);
    const width = tabbed(dc, x, y, t, st, origin, true);
    return @bitCast(@as(u32, @intCast(@max(width, 0) & 0xFFFF)) | @as(u32, @intCast(sz.cy & 0xFFFF)) << 16);
}

pub fn GetTabbedTextExtentW(dc: HDC, s: ?[*]const u16, n: i32, nstops: i32, stops: ?[*]const i32) callconv(cc) UINT {
    const t = (s orelse return 0)[0..@intCast(@max(n, 0))];
    const st: []const i32 = if (stops) |p| p[0..@intCast(@max(nstops, 0))] else &.{};
    var sz: w.SIZE = .{};
    _ = G().GetTextExtentPoint32W(dc, &[_]u16{'n'}, 1, &sz);
    const width = tabbed(dc, 0, 0, t, st, 0, false);
    return @as(u32, @intCast(@max(width, 0) & 0xFFFF)) | @as(u32, @intCast(sz.cy & 0xFFFF)) << 16;
}

// Text greyed: in COLOR_GRAYTEXT (the callback's way is not taken)
pub fn GrayStringW(dc: HDC, _: HANDLE, _: ?*const anyopaque, lp: isize, n: i32, x: i32, y: i32, _: i32, _: i32) callconv(cc) BOOL {
    if (lp == 0) return 0;
    const old = G().SetTextColor(dc, G().zdos_gdi_sys_color(w.COLOR_GRAYTEXT));
    defer _ = G().SetTextColor(dc, old);
    const s: [*]const u16 = @ptrFromInt(@as(usize, @bitCast(lp)));
    const len: i32 = if (n > 0) n else @intCast(std.mem.len(@as([*:0]const u16, @ptrCast(s))));
    return G().TextOutW(dc, x, y, s, len);
}

// ICONS: icons.zig

// SetSysColors: on Windows every program's; here the program's own
// (ZDOS's colours are the theme's): GetSysColor and the system
// colours' brushes give them, the windows get WM_SYSCOLORCHANGE and
// paint again
pub fn SetSysColors(n: i32, which: ?[*]const i32, rgb: ?[*]const w.COLORREF) callconv(cc) BOOL {
    const g = core.gdiTable() orelse return 0;
    if (n <= 0) return 1;
    if (g.zdos_gdi_set_sys_colors(n, which orelse return 0, rgb orelse return 0) == 0) return 0;
    core.sysColorsChanged();
    return 1;
}
