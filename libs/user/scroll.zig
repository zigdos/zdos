// Scroll bars: the bars of windows with WS_VSCROLL / WS_HSCROLL (right
// of and under the client area) and the SCROLLBAR control. Arrows,
// a track paging, a thumb to drag; WM_VSCROLL / WM_HSCROLL out,
// SetScrollInfo and its family in.
const std = @import("std");
const core = @import("../user.zig");
const zdos = @import("zdos");
const gdi = zdos.gdi;
const w = zdos.win32;
const cc = w.cc;
const Wnd = core.Wnd;
const Rect = core.Rect;
const a = core.a;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;

pub const SB_HORZ = 0;
pub const SB_VERT = 1;
pub const SB_CTL = 2;
pub const SB_BOTH = 3;
const SB_LINEUP = 0;
const SB_LINEDOWN = 1;
const SB_PAGEUP = 2;
const SB_PAGEDOWN = 3;
const SB_THUMBPOSITION = 4;
const SB_THUMBTRACK = 5;
const SB_TOP = 6;
const SB_BOTTOM = 7;
const SB_ENDSCROLL = 8;
pub const WM_HSCROLL = 0x0114;
pub const WM_VSCROLL = 0x0115;
const SIF_RANGE = 1;
const SIF_PAGE = 2;
const SIF_POS = 4;
const SIF_DISABLENOSCROLL = 8;
const SIF_TRACKPOS = 0x10;
const SBS_VERT = 1;
const SBM_SETPOS = 0xE0;
const SBM_GETPOS = 0xE1;
const SBM_SETRANGE = 0xE2;
const SBM_SETRANGEREDRAW = 0xE6;
const SBM_GETRANGE = 0xE3;
const SBM_ENABLE_ARROWS = 0xE4;
const SBM_SETSCROLLINFO = 0xE9;
const SBM_GETSCROLLINFO = 0xEA;

const SCROLLINFO = w.SCROLLINFO;

pub const Scroll = struct {
    min: i32 = 0,
    max: i32 = 100,
    page: u32 = 0,
    pos: i32 = 0,
    track: i32 = 0,
    shown: bool = true,
    enabled: bool = true,
    keep: bool = false, // SIF_DISABLENOSCROLL: shown though not needed

    // Shown (as a window's bar): something to scroll
    pub fn visible(s: *const Scroll) bool {
        if (!s.shown) return false;
        return s.keep or s.room() > 0;
    }

    // How far pos may go above min
    fn room(s: *const Scroll) i32 {
        const span = s.max - s.min + 1;
        const page: i32 = @intCast(@min(s.page, @as(u32, @intCast(@max(span, 0)))));
        return @max(0, span - @max(page, 1));
    }

    fn clamp(s: *Scroll) void {
        s.pos = std.math.clamp(s.pos, s.min, s.min + s.room());
    }
};

pub fn thickness() i32 {
    return sb.thickness(core.scale());
}

// The look and geometry: gdi's (ZDOS's programs draw theirs alike)
const sb = gdi.scrollbar;
pub const Part = sb.Part;
const Geo = sb.Geo;

fn lookOf(s: *const Scroll, pos: i32) sb.Bar {
    return .{ .min = s.min, .max = s.max, .page = s.page, .pos = pos, .enabled = s.enabled };
}

fn geo(r: Rect, vertical: bool, s: *const Scroll) Geo {
    return sb.geo(r, vertical, lookOf(s, s.track), core.scale());
}

pub fn hit(r: Rect, vertical: bool, s: *const Scroll, x: i32, y: i32) Part {
    return sb.hit(r, vertical, lookOf(s, s.track), core.scale(), x, y);
}

// r in the picture's coordinates
pub fn draw(c: *gdi.Canvas, r: Rect, vertical: bool, s: *const Scroll, over: Part, pressed: Part, t: *const gdi.Theme) void {
    sb.draw(c, r, vertical, lookOf(s, if (pressed == .thumb) s.track else s.pos), over, pressed, t, core.scale());
}

// WINDOWS' BARS: right of and under the client area

pub fn barRect(x: *Wnd, vertical: bool) ?Rect {
    const bar = if (vertical) &(x.vbar orelse return null) else &(x.hbar orelse return null);
    if (!bar.visible()) return null;
    const sz = x.clientSize();
    const o = x.origin();
    const t = thickness();
    return if (vertical) Rect.xywh(o[0] + sz[0], o[1], t, sz[1]) else Rect.xywh(o[0], o[1] + sz[1], sz[0], t);
}

// The bars' room off a window area's size
pub fn room(x: *const Wnd) [2]i32 {
    var r: [2]i32 = .{ 0, 0 };
    if (x.vbar) |*b| if (b.visible()) {
        r[0] = thickness();
    };
    if (x.hbar) |*b| if (b.visible()) {
        r[1] = thickness();
    };
    return r;
}

var hot: struct { wnd: ?*Wnd = null, vertical: bool = true, part: Part = .none } = .{};
var drag: struct { wnd: ?*Wnd = null, vertical: bool = true, part: Part = .none, grab: i32 = 0 } = .{};

// A window gone: its bars no longer hovered or dragged
pub fn forget(x: *const Wnd) void {
    if (hot.wnd == x) hot = .{};
    if (drag.wnd == x) drag = .{};
}

// Drawn onto the top-level window's picture, cut to the parents
pub fn drawBars(x: *Wnd) void {
    const t = x.top();
    const z = &(t.zw orelse return);
    for ([_]bool{ true, false }) |vertical| {
        const r = barRect(x, vertical) orelse continue;
        var clip = gdi.Region.init(a);
        defer clip.deinit();
        clip.set(r) catch continue;
        var p: ?*Wnd = x.parent;
        while (p) |n| : (p = n.parent) {
            const po = n.origin();
            clip.intersect(n.clientRect().offset(po[0], po[1]));
        }
        var c = gdi.Canvas.init(&z.surface, &clip);
        const bar = if (vertical) &x.vbar.? else &x.hbar.?;
        const h: Part = if (hot.wnd == x and hot.vertical == vertical) hot.part else .none;
        const d: Part = if (drag.wnd == x and drag.vertical == vertical) drag.part else .none;
        draw(&c, r, vertical, bar, h, d, core.themeOf(x));
        // the corner between both:
        if (vertical) if (barRect(x, false)) |hr| {
            c.fill(Rect.xywh(r.left, hr.top, r.width(), hr.height()), core.themeOf(x).background);
        };
        core.client.present(z, r.intersect(z.surface.bounds())) catch {};
    }
    if (barRect(x, true)) |vr| if (barRect(x, false)) |hr| {
        const corner = Rect.xywh(vr.left, hr.top, vr.width(), hr.height());
        var c = gdi.Canvas.init(&z.surface, null);
        c.fill(corner, core.themeOf(x).background);
        core.client.present(z, corner) catch {};
    };
}

fn notify(x: *Wnd, vertical: bool, code: usize, pos: i32) void {
    const wp: WPARAM = code | (@as(usize, @as(u16, @bitCast(@as(i16, @truncate(pos))))) << 16);
    _ = core.send(x, if (vertical) WM_VSCROLL else WM_HSCROLL, wp, 0);
}

// The mouse over x's bars (picture coordinates); true: taken
pub fn mouse(x: *Wnd, kind: u32, px: i32, py: i32, button: u32) bool {
    const K = zdos.zwin.EventKind;
    if (drag.wnd) |d| {
        const bar = if (drag.vertical) &(d.vbar orelse return false) else &(d.hbar orelse return false);
        const r = barRect(d, drag.vertical) orelse return false;
        if (kind == K.mouse_move and drag.part == .thumb) {
            const g = geo(r, drag.vertical, bar);
            const track_len = if (drag.vertical) g.track.height() else g.track.width();
            const thumb_len = if (drag.vertical) g.thumb.height() else g.thumb.width();
            const at = (if (drag.vertical) py - g.track.top else px - g.track.left) - drag.grab;
            const span = track_len - thumb_len;
            const want = if (span <= 0) bar.min else bar.min + @as(i32, @intCast(@divFloor(@as(i64, std.math.clamp(at, 0, span)) * bar.room() + @divFloor(span, 2), span)));
            if (want != bar.track) {
                bar.track = want;
                notify(d, drag.vertical, SB_THUMBTRACK, want);
                drawBars(d);
            }
        }
        if (kind == K.button_up) {
            if (drag.part == .thumb) notify(d, drag.vertical, SB_THUMBPOSITION, bar.track);
            notify(d, drag.vertical, SB_ENDSCROLL, 0);
            drag = .{};
            if (core.capture == d) core.capture = null;
            drawBars(d);
        }
        return true;
    }
    for ([_]bool{ true, false }) |vertical| {
        const r = barRect(x, vertical) orelse continue;
        const bar = if (vertical) &x.vbar.? else &x.hbar.?;
        const part = hit(r, vertical, bar, px, py);
        if (part == .none) continue;
        if (kind == K.mouse_move) {
            if (hot.wnd != x or hot.part != part or hot.vertical != vertical) {
                const old = hot.wnd;
                hot = .{ .wnd = x, .vertical = vertical, .part = part };
                if (old) |o| if (o != x) drawBars(o);
                drawBars(x);
            }
            return true;
        }
        if (kind == K.button_down and button == 1) {
            bar.track = bar.pos;
            const g = geo(r, vertical, bar);
            drag = .{ .wnd = x, .vertical = vertical, .part = part, .grab = if (vertical) py - g.thumb.top else px - g.thumb.left };
            core.capture = x;
            switch (part) {
                .up => notify(x, vertical, SB_LINEUP, 0),
                .down => notify(x, vertical, SB_LINEDOWN, 0),
                .page_up => notify(x, vertical, SB_PAGEUP, 0),
                .page_down => notify(x, vertical, SB_PAGEDOWN, 0),
                else => {},
            }
            drawBars(x);
        }
        return true;
    }
    if (hot.wnd == x and kind == K.mouse_move) {
        hot = .{};
        drawBars(x);
    }
    return false;
}

pub fn dragging() bool {
    return drag.wnd != null;
}

// THE API (window bars and SB_CTL)

fn barOf(x: *Wnd, which: i32) ?*Scroll {
    return switch (which) {
        SB_VERT => if (x.vbar) |*b| b else null,
        SB_HORZ => if (x.hbar) |*b| b else null,
        else => null,
    };
}

// A bar's visibility changed: the client area's size too
fn resized(x: *Wnd, was: [2]i32) void {
    const now = room(x);
    if (now[0] == was[0] and now[1] == was[1]) return drawBars(x);
    core.invalidateTree(x);
    drawBars(x);
    const sz = x.clientSize();
    _ = core.send(x, w.WM_SIZE, w.SIZE_RESTORED, w.makelparam(sz[0], sz[1]));
}

fn apply(s: *Scroll, si: *const SCROLLINFO) void {
    if (si.fMask & SIF_RANGE != 0) {
        s.min = si.nMin;
        s.max = si.nMax;
    }
    if (si.fMask & SIF_PAGE != 0) s.page = si.nPage;
    if (si.fMask & SIF_POS != 0) s.pos = si.nPos;
    s.keep = si.fMask & SIF_DISABLENOSCROLL != 0;
    s.clamp();
    s.track = s.pos;
}

fn fill(s: *const Scroll, si: *SCROLLINFO) void {
    if (si.fMask & SIF_RANGE != 0) {
        si.nMin = s.min;
        si.nMax = s.max;
    }
    if (si.fMask & SIF_PAGE != 0) si.nPage = s.page;
    if (si.fMask & SIF_POS != 0) si.nPos = s.pos;
    if (si.fMask & SIF_TRACKPOS != 0) si.nTrackPos = s.track;
}

pub fn SetScrollInfo(h: HWND, which: i32, si: *const SCROLLINFO, redraw: w.BOOL) callconv(cc) i32 {
    const x = core.wndOf(h) orelse return 0;
    if (which == SB_CTL) return @intCast(core.send(x, SBM_SETSCROLLINFO, @intCast(redraw), @bitCast(@intFromPtr(si))));
    const was = room(x);
    if (barOf(x, which) == null) {
        // a bar the style didn't ask for: made now:
        if (which == SB_VERT) x.vbar = .{} else if (which == SB_HORZ) x.hbar = .{} else return 0;
    }
    const s = barOf(x, which).?;
    apply(s, si);
    if (redraw != 0 or room(x)[0] != was[0] or room(x)[1] != was[1]) resized(x, was);
    return s.pos;
}

pub fn GetScrollInfo(h: HWND, which: i32, si: *SCROLLINFO) callconv(cc) w.BOOL {
    const x = core.wndOf(h) orelse return 0;
    if (which == SB_CTL) return @intCast(core.send(x, SBM_GETSCROLLINFO, 0, @bitCast(@intFromPtr(si))));
    const s = barOf(x, which) orelse return 0;
    fill(s, si);
    return 1;
}

pub fn SetScrollPos(h: HWND, which: i32, pos: i32, redraw: w.BOOL) callconv(cc) i32 {
    const x = core.wndOf(h) orelse return 0;
    if (which == SB_CTL) return @intCast(core.send(x, SBM_SETPOS, @bitCast(@as(isize, pos)), redraw));
    const s = barOf(x, which) orelse return 0;
    const old = s.pos;
    s.pos = pos;
    s.clamp();
    s.track = s.pos;
    if (redraw != 0) drawBars(x);
    return old;
}

pub fn GetScrollPos(h: HWND, which: i32) callconv(cc) i32 {
    const x = core.wndOf(h) orelse return 0;
    if (which == SB_CTL) return @intCast(core.send(x, SBM_GETPOS, 0, 0));
    const s = barOf(x, which) orelse return 0;
    return s.pos;
}

pub fn SetScrollRange(h: HWND, which: i32, lo: i32, hi: i32, redraw: w.BOOL) callconv(cc) w.BOOL {
    const si: SCROLLINFO = .{ .cbSize = @sizeOf(SCROLLINFO), .fMask = SIF_RANGE, .nMin = lo, .nMax = hi, .nPage = 0, .nPos = 0, .nTrackPos = 0 };
    _ = SetScrollInfo(h, which, &si, redraw);
    return 1;
}

pub fn GetScrollRange(h: HWND, which: i32, lo: *i32, hi: *i32) callconv(cc) w.BOOL {
    var si: SCROLLINFO = .{ .cbSize = @sizeOf(SCROLLINFO), .fMask = SIF_RANGE, .nMin = 0, .nMax = 0, .nPage = 0, .nPos = 0, .nTrackPos = 0 };
    const ok = GetScrollInfo(h, which, &si);
    lo.* = si.nMin;
    hi.* = si.nMax;
    return ok;
}

pub fn ShowScrollBar(h: HWND, which: i32, show: w.BOOL) callconv(cc) w.BOOL {
    const x = core.wndOf(h) orelse return 0;
    if (which == SB_CTL) return core.ShowWindow(h, if (show != 0) w.SW_SHOW else w.SW_HIDE);
    const was = room(x);
    for ([_]i32{ SB_VERT, SB_HORZ }) |b| {
        if (which != b and which != SB_BOTH) continue;
        if (barOf(x, b) == null) {
            if (b == SB_VERT) x.vbar = .{} else x.hbar = .{};
        }
        barOf(x, b).?.shown = show != 0;
        barOf(x, b).?.keep = show != 0;
    }
    resized(x, was);
    return 1;
}

pub fn EnableScrollBar(h: HWND, which: u32, arrows: u32) callconv(cc) w.BOOL {
    const x = core.wndOf(h) orelse return 0;
    for ([_]i32{ SB_VERT, SB_HORZ }) |b| {
        if (which != b and which != SB_BOTH) continue;
        if (barOf(x, b)) |s| s.enabled = arrows != 3; // ESB_DISABLE_BOTH
    }
    drawBars(x);
    return 1;
}

// The client area's pixels move: here, all painted again; children
// move with it (as ScrollWindow with no rectangles)
pub fn ScrollWindow(h: HWND, dx: i32, dy: i32, r: ?*const w.RECT, _: ?*const w.RECT) callconv(cc) w.BOOL {
    const x = core.wndOf(h) orelse return 0;
    if (r == null) {
        for (x.children.items) |c| c.rect = c.rect.offset(dx, dy);
    }
    core.invalidateTree(x);
    return 1;
}

pub fn ScrollWindowEx(h: HWND, dx: i32, dy: i32, r: ?*const w.RECT, clip: ?*const w.RECT, _: w.HANDLE, _: ?*w.RECT, flags: u32) callconv(cc) i32 {
    const x = core.wndOf(h) orelse return 0;
    if (flags & 1 != 0) { // SW_SCROLLCHILDREN
        for (x.children.items) |c| c.rect = c.rect.offset(dx, dy);
    }
    _ = r;
    _ = clip;
    core.invalidateTree(x);
    return 2; // SIMPLEREGION
}

// DefWindowProc: the wheel scrolls a window with a vertical bar
pub fn wheel(x: *Wnd, wp: WPARAM) bool {
    const bar = x.vbar orelse return false;
    if (!bar.visible()) return false;
    const delta: i16 = @bitCast(@as(u16, @truncate(wp >> 16)));
    const code: usize = if (delta > 0) SB_LINEUP else SB_LINEDOWN;
    for (0..3) |_| notify(x, true, code, 0);
    notify(x, true, SB_ENDSCROLL, 0);
    return true;
}

// THE SCROLLBAR CONTROL: its client area is the bar; WM_VSCROLL /
// WM_HSCROLL to the parent with lParam its handle

const Ctl = struct { s: Scroll = .{}, hot: Part = .none, pressed: Part = .none, grab: i32 = 0 };

fn ctlOf(x: *Wnd) ?*Ctl {
    return @ptrCast(@alignCast(x.data orelse return null));
}

fn vert(x: *const Wnd) bool {
    return x.style & SBS_VERT != 0;
}

fn tell(x: *Wnd, code: usize, pos: i32) void {
    const p = x.parent orelse return;
    const wp: WPARAM = code | (@as(usize, @as(u16, @bitCast(@as(i16, @truncate(pos))))) << 16);
    _ = core.send(p, if (vert(x)) WM_VSCROLL else WM_HSCROLL, wp, @bitCast(x.hwnd));
}

fn paintCtl(x: *Wnd, k: *Ctl) void {
    var d: core.Draw = undefined;
    if (!core.beginDraw(x, &d)) return;
    defer core.endDraw(&d);
    draw(&d.canvas, d.r(x.clientRect()), vert(x), &k.s, k.hot, k.pressed, core.themeOf(x));
}

pub fn ctlProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    if (msg == w.WM_NCCREATE) {
        const k = a.create(Ctl) catch return 0;
        k.* = .{};
        x.data = k;
        return 1;
    }
    const k = ctlOf(x) orelse return core.DefWindowProcW(h, msg, wp, lp);
    const mx: i32 = @as(i16, @bitCast(w.loword(@bitCast(lp))));
    const my: i32 = @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp)) >> 16))));
    const r = x.clientRect();
    switch (msg) {
        w.WM_NCDESTROY => {
            a.destroy(k);
            x.data = null;
        },
        w.WM_PAINT => paintCtl(x, k),
        w.WM_ERASEBKGND => return 1,
        w.WM_MOUSEMOVE => {
            if (k.pressed == .thumb) {
                var sc = k.s;
                sc.track = k.s.track;
                const g = geo(r, vert(x), &sc);
                const track_len = if (vert(x)) g.track.height() else g.track.width();
                const thumb_len = if (vert(x)) g.thumb.height() else g.thumb.width();
                const at = (if (vert(x)) my - g.track.top else mx - g.track.left) - k.grab;
                const span = track_len - thumb_len;
                const want = if (span <= 0) k.s.min else k.s.min + @as(i32, @intCast(@divFloor(@as(i64, std.math.clamp(at, 0, span)) * k.s.room() + @divFloor(span, 2), span)));
                if (want != k.s.track) {
                    k.s.track = want;
                    tell(x, SB_THUMBTRACK, want);
                }
            } else {
                const p = hit(r, vert(x), &k.s, mx, my);
                if (p != k.hot) {
                    k.hot = p;
                    x.track_leave = true;
                }
            }
            core.invalidate(x, r, false);
        },
        w.WM_MOUSELEAVE => {
            k.hot = .none;
            core.invalidate(x, r, false);
        },
        w.WM_LBUTTONDOWN, w.WM_LBUTTONDBLCLK => {
            const p = hit(r, vert(x), &k.s, mx, my);
            k.pressed = p;
            k.s.track = k.s.pos;
            const g = geo(r, vert(x), &k.s);
            k.grab = if (vert(x)) my - g.thumb.top else mx - g.thumb.left;
            core.capture = x;
            switch (p) {
                .up => tell(x, SB_LINEUP, 0),
                .down => tell(x, SB_LINEDOWN, 0),
                .page_up => tell(x, SB_PAGEUP, 0),
                .page_down => tell(x, SB_PAGEDOWN, 0),
                else => {},
            }
            core.invalidate(x, r, false);
        },
        w.WM_LBUTTONUP => {
            if (k.pressed == .thumb) tell(x, SB_THUMBPOSITION, k.s.track);
            if (k.pressed != .none) tell(x, SB_ENDSCROLL, 0);
            k.pressed = .none;
            if (core.capture == x) core.capture = null;
            core.invalidate(x, r, false);
        },
        w.WM_KEYDOWN => {
            const code: ?usize = switch (wp) {
                0x26, 0x25 => SB_LINEUP,
                0x28, 0x27 => SB_LINEDOWN,
                0x21 => SB_PAGEUP,
                0x22 => SB_PAGEDOWN,
                0x24 => SB_TOP,
                0x23 => SB_BOTTOM,
                else => null,
            };
            if (code) |c| {
                tell(x, c, 0);
                tell(x, SB_ENDSCROLL, 0);
            }
        },
        w.WM_GETDLGCODE => return w.DLGC_WANTARROWS,
        SBM_SETPOS => {
            const old = k.s.pos;
            k.s.pos = @truncate(@as(isize, @bitCast(wp)));
            k.s.clamp();
            k.s.track = k.s.pos;
            if (lp != 0) core.invalidate(x, r, false);
            return old;
        },
        SBM_GETPOS => return k.s.pos,
        SBM_SETRANGE, SBM_SETRANGEREDRAW => {
            k.s.min = @truncate(@as(isize, @bitCast(wp)));
            k.s.max = @truncate(lp);
            k.s.clamp();
            core.invalidate(x, r, false);
            return k.s.pos;
        },
        SBM_GETRANGE => {
            if (wp != 0) @as(*i32, @ptrFromInt(wp)).* = k.s.min;
            if (lp != 0) @as(*i32, @ptrFromInt(@as(usize, @bitCast(lp)))).* = k.s.max;
        },
        SBM_ENABLE_ARROWS => {
            k.s.enabled = wp != 3;
            core.invalidate(x, r, false);
            return 1;
        },
        SBM_SETSCROLLINFO => {
            apply(&k.s, @ptrFromInt(@as(usize, @bitCast(lp))));
            if (wp != 0) core.invalidate(x, r, false);
            return k.s.pos;
        },
        SBM_GETSCROLLINFO => {
            fill(&k.s, @ptrFromInt(@as(usize, @bitCast(lp))));
            return 1;
        },
        w.WM_ENABLE => {
            k.s.enabled = wp != 0;
            core.invalidate(x, r, false);
        },
        else => return core.DefWindowProcW(h, msg, wp, lp),
    }
    return 0;
}

// A bar's parts on the screen (OBJID_VSCROLL -5, OBJID_HSCROLL -6:
// the window's own; others: none shown)
pub const SCROLLBARINFO = extern struct {
    cbSize: u32,
    rcScrollBar: w.RECT,
    dxyLineButton: i32,
    xyThumbTop: i32,
    xyThumbBottom: i32,
    reserved: i32,
    rgstate: [6]u32,
};

pub fn GetScrollBarInfo(h: HWND, id: i32, out: ?*anyopaque) callconv(cc) w.BOOL {
    const x = core.wndOf(h) orelse return 0;
    const o: *SCROLLBARINFO = @ptrCast(@alignCast(out orelse return 0));
    o.rcScrollBar = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 };
    o.dxyLineButton = 0;
    o.xyThumbTop = 0;
    o.xyThumbBottom = 0;
    o.rgstate = @splat(0);
    const vertical = id == -5;
    if (!vertical and id != -6) {
        o.rgstate[0] = 0x8000; // STATE_SYSTEM_INVISIBLE
        return 1;
    }
    const s = barOf(x, if (vertical) SB_VERT else SB_HORZ) orelse {
        o.rgstate[0] = 0x8000;
        return 1;
    };
    const r = barRect(x, vertical) orelse {
        o.rgstate[0] = 0x8000;
        return 1;
    };
    const g = geo(r, vertical, s);
    const so = core.screenOrigin(x);
    const wo = x.origin();
    const dx = so[0] - wo[0];
    const dy = so[1] - wo[1];
    o.rcScrollBar = .{ .left = r.left + dx, .top = r.top + dy, .right = r.right + dx, .bottom = r.bottom + dy };
    o.dxyLineButton = if (vertical) g.up.height() else g.up.width();
    o.xyThumbTop = if (vertical) g.thumb.top - r.top else g.thumb.left - r.left;
    o.xyThumbBottom = if (vertical) g.thumb.bottom - r.top else g.thumb.right - r.left;
    if (!s.enabled) o.rgstate[0] = 0x1; // STATE_SYSTEM_UNAVAILABLE
    return 1;
}
