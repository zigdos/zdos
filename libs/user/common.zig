// Common controls drawn by USER.ZDL and registered by
// InitCommonControls in COMCTL.ZDL (zdos_user_common): the trackbar
// (msctls_trackbar32), the up-down (msctls_updown32), the tab control
// (SysTabControl32), the list view (SysListView32: report and list),
// the header (SysHeader32, header.zig) and the tree view (tree.zig).
const std = @import("std");
const core = @import("../user.zig");
const scroll = @import("scroll.zig");
const tree = @import("tree.zig");
const headers = @import("header.zig");
const controls = @import("controls.zig");
const zdos = @import("zdos");
const gdi = zdos.gdi;
const w = zdos.win32;
const cc = w.cc;
const Wnd = core.Wnd;
const Rect = core.Rect;
const Theme = core.Theme;
const Draw = core.Draw;
const a = core.a;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;

const WM_NOTIFY = 0x004E;
const U = w.WM_USER;

var registered = false;

pub fn zdos_user_common() callconv(cc) void {
    if (registered) return;
    registered = true;
    core.registerBuiltin("msctls_trackbar32", 0, trackProc, 0, 0);
    core.registerBuiltin("msctls_updown32", 0, updownProc, 0, 0);
    core.registerBuiltin("SysTabControl32", 0, tabProc, 0, 0);
    core.registerBuiltin("SysListView32", w.CS_DBLCLKS, listProc, 0, 0);
    tree.register();
    headers.register();
}

// HELPERS

pub const NMHDR = extern struct { hwndFrom: HWND, idFrom: usize, code: u32 };

pub fn notifyCode(x: *Wnd, nm: *NMHDR, code: i32) LRESULT {
    const p = x.parent orelse return 0;
    nm.* = .{ .hwndFrom = x.hwnd, .idFrom = @bitCast(x.id), .code = @bitCast(code) };
    return core.send(p, WM_NOTIFY, @bitCast(x.id), @bitCast(@intFromPtr(nm)));
}

pub fn state(comptime T: type, x: *Wnd) ?*T {
    return @ptrCast(@alignCast(x.data orelse return null));
}

pub fn make(comptime T: type, x: *Wnd) LRESULT {
    const st = a.create(T) catch return 0;
    st.* = .{};
    x.data = st;
    return 1;
}

pub fn drop(comptime T: type, x: *Wnd) void {
    const st = state(T, x) orelse return;
    if (@hasDecl(T, "deinit")) st.deinit();
    a.destroy(st);
    x.data = null;
}

pub fn inval(x: *Wnd) void {
    core.invalidate(x, x.clientRect(), false);
}

pub fn mx(lp: LPARAM) i32 {
    return @as(i16, @bitCast(w.loword(@bitCast(lp))));
}

pub fn my(lp: LPARAM) i32 {
    return @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp)) >> 16))));
}

fn shift() bool {
    return core.GetKeyState(0x10) < 0;
}

fn ctrl() bool {
    return core.GetKeyState(0x11) < 0;
}

pub fn textMid(d: *Draw, f: *gdi.Font, r: Rect, x: i32, t: []const u8, color: u32) void {
    const y = r.top + @divFloor(r.height() - (f.ascent + f.descent), 2) + f.ascent;
    d.text(f, x, y, t, color, r);
}

// 0 and LPSTR_TEXTCALLBACK (-1): no text
fn wideIn(p: usize, buf: []u8) []u8 {
    if (p == 0 or p == std.math.maxInt(usize)) return buf[0..0];
    return w.fromWide(@ptrFromInt(p), -1, buf);
}

fn ansiIn(p: usize) []const u8 {
    if (p == 0 or p == std.math.maxInt(usize)) return "";
    return std.mem.span(@as([*:0]const u8, @ptrFromInt(p)));
}

pub fn textOut(t: []const u8, p: usize, room: i32, ansi: bool) void {
    if (p == 0 or room <= 0) return;
    if (ansi) {
        const out: [*]u8 = @ptrFromInt(p);
        const k = @min(t.len, @as(usize, @intCast(room)) - 1);
        @memcpy(out[0..k], t[0..k]);
        out[k] = 0;
        return;
    }
    const out: [*]u16 = @ptrFromInt(p);
    _ = w.toWide(t, out[0..@intCast(room)]);
}

pub fn chevron(c: *gdi.Canvas, cx: i32, cy: i32, up: bool, color: u32) void {
    const s = core.scale();
    const h: f32 = @floatFromInt(s.px(3));
    const fx: f32 = @as(f32, @floatFromInt(cx)) + 0.5;
    const fy: f32 = @as(f32, @floatFromInt(cy)) + 0.5;
    const d: f32 = if (up) h / 2 else -h / 2;
    c.polyline(&.{ .{ fx - h, fy + d }, .{ fx, fy - d }, .{ fx + h, fy + d } }, @round(@max(1, s.size(1.25))), color);
}

// TRACKBAR: a track, a round thumb; WM_HSCROLL / WM_VSCROLL to the
// parent as the thumb goes

const TBM_GETPOS = U;
const TBM_GETRANGEMIN = U + 1;
const TBM_GETRANGEMAX = U + 2;
const TBM_SETPOS = U + 5;
const TBM_SETRANGE = U + 6;
const TBM_SETRANGEMIN = U + 7;
const TBM_SETRANGEMAX = U + 8;
const TBM_SETTICFREQ = U + 20;
const TBM_SETPAGESIZE = U + 21;
const TBM_GETPAGESIZE = U + 22;
const TBM_SETLINESIZE = U + 23;
const TBS_VERT = 2;
const TBS_NOTICKS = 0x10;

const Track = struct {
    min: i32 = 0,
    max: i32 = 100,
    pos: i32 = 0,
    page: i32 = 20,
    line: i32 = 1,
    freq: i32 = 1,
    dragging: bool = false,
    hot: bool = false,
};

fn tvert(x: *const Wnd) bool {
    return x.style & TBS_VERT != 0;
}

fn trackLine(x: *Wnd) Rect {
    const r = x.clientRect();
    const pad = core.scale().px(10);
    return if (tvert(x)) .{ .left = r.left + @divFloor(r.width(), 2), .top = r.top + pad, .right = r.left + @divFloor(r.width(), 2), .bottom = r.bottom - pad } else .{ .left = r.left + pad, .top = r.top + @divFloor(r.height(), 2), .right = r.right - pad, .bottom = r.top + @divFloor(r.height(), 2) };
}

fn thumbAt(x: *Wnd, t: *const Track) [2]i32 {
    const l = trackLine(x);
    const span = @max(1, t.max - t.min);
    if (tvert(x)) return .{ l.left, l.top + @divFloor((l.bottom - l.top) * (t.pos - t.min), span) };
    return .{ l.left + @divFloor((l.right - l.left) * (t.pos - t.min), span), l.top };
}

fn trackTell(x: *Wnd, code: usize, pos: i32) void {
    const p = x.parent orelse return;
    const wp: WPARAM = code | (@as(usize, @as(u16, @bitCast(@as(i16, @truncate(pos))))) << 16);
    _ = core.send(p, if (tvert(x)) scroll.WM_VSCROLL else scroll.WM_HSCROLL, wp, @bitCast(x.hwnd));
}

fn trackSet(x: *Wnd, t: *Track, pos: i32, code: usize) void {
    const v = std.math.clamp(pos, t.min, t.max);
    if (v == t.pos) return;
    t.pos = v;
    inval(x);
    trackTell(x, code, v);
}

fn trackProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    if (msg == w.WM_NCCREATE) return make(Track, x);
    const t = state(Track, x) orelse return core.DefWindowProcW(h, msg, wp, lp);
    switch (msg) {
        w.WM_NCDESTROY => drop(Track, x),
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => {
            var d: Draw = undefined;
            if (!core.beginDraw(x, &d)) return 0;
            defer core.endDraw(&d);
            const bg = controls.parentColors(x, controls.WM_CTLCOLORSTATIC).bg;
            const th = controls.lookOn(bg, core.themeOf(x));
            const s = d.s;
            // the parent's background (WM_CTLCOLORSTATIC, as Windows'):
            d.canvas.fill(d.r(x.clientRect()), bg orelse th.background);
            const l = trackLine(x);
            const k = s.px(2);
            const line_r = if (tvert(x)) Rect{ .left = l.left - k, .top = l.top, .right = l.left + k, .bottom = l.bottom } else Rect{ .left = l.left, .top = l.top - k, .right = l.right, .bottom = l.top + k };
            d.canvas.fillRound(d.r(line_r), @floatFromInt(k), th.face);
            const at = thumbAt(x, t);
            const done = if (tvert(x)) Rect{ .left = line_r.left, .top = l.top, .right = line_r.right, .bottom = at[1] } else Rect{ .left = l.left, .top = line_r.top, .right = at[0], .bottom = line_r.bottom };
            if (x.enabled) d.canvas.fillRound(d.r(done), @floatFromInt(k), th.focus);
            if (x.style & TBS_NOTICKS == 0 and t.freq > 0) {
                const span = @max(1, t.max - t.min);
                var v = t.min;
                var n: u32 = 0;
                while (v <= t.max and n < 200) : ({
                    v += t.freq;
                    n += 1;
                }) {
                    const tx = if (tvert(x)) l.left + s.px(10) else l.left + @divFloor((l.right - l.left) * (v - t.min), span);
                    const ty = if (tvert(x)) l.top + @divFloor((l.bottom - l.top) * (v - t.min), span) else l.top + s.px(10);
                    const tick = if (tvert(x)) Rect.xywh(tx, ty, s.px(4), s.line(1)) else Rect.xywh(tx, ty, s.line(1), s.px(4));
                    d.canvas.fill(d.r(tick), th.border);
                }
            }
            const rad = s.px(7);
            const thumb = Rect.xywh(at[0] - rad, at[1] - rad, 2 * rad, 2 * rad);
            d.canvas.fillRound(d.r(thumb), @floatFromInt(rad), if (!x.enabled) th.face else if (t.dragging) th.text else if (t.hot) gdi.mix(th.text_dim, th.text, 128) else th.text_dim);
            if (core.focus == x and core.cues) d.canvas.frameRound(d.r(thumb.inset(-s.px(3))), @floatFromInt(rad + s.px(3)), @floatFromInt(s.line(1)), th.focus);
        },
        w.WM_LBUTTONDOWN => {
            _ = core.SetFocus(h);
            t.dragging = true;
            core.capture = x;
            trackMouse(x, t, lp);
        },
        w.WM_MOUSEMOVE => {
            if (t.dragging) trackMouse(x, t, lp) else if (!t.hot) {
                t.hot = true;
                x.track_leave = true;
                inval(x);
            }
        },
        w.WM_MOUSELEAVE => {
            t.hot = false;
            inval(x);
        },
        w.WM_LBUTTONUP => if (t.dragging) {
            t.dragging = false;
            if (core.capture == x) core.capture = null;
            trackTell(x, 4, t.pos); // TB_THUMBPOSITION
            trackTell(x, 8, 0); // TB_ENDTRACK
            inval(x);
        },
        w.WM_KEYDOWN => {
            switch (wp) {
                0x25, 0x26 => trackSet(x, t, t.pos - t.line, 0),
                0x27, 0x28 => trackSet(x, t, t.pos + t.line, 1),
                0x21 => trackSet(x, t, t.pos - t.page, 2),
                0x22 => trackSet(x, t, t.pos + t.page, 3),
                0x24 => trackSet(x, t, t.min, 6),
                0x23 => trackSet(x, t, t.max, 7),
                else => return 0,
            }
            trackTell(x, 8, 0);
        },
        w.WM_MOUSEWHEEL => {
            const delta: i16 = @bitCast(@as(u16, @truncate(wp >> 16)));
            trackSet(x, t, t.pos + (if (delta > 0) -t.line else t.line), if (delta > 0) 0 else 1);
        },
        w.WM_SETFOCUS, w.WM_KILLFOCUS, w.WM_ENABLE => inval(x),
        w.WM_GETDLGCODE => return w.DLGC_WANTARROWS,
        TBM_GETPOS => return t.pos,
        TBM_GETRANGEMIN => return t.min,
        TBM_GETRANGEMAX => return t.max,
        TBM_SETPOS => {
            t.pos = std.math.clamp(@as(i32, @truncate(lp)), t.min, t.max);
            inval(x);
        },
        TBM_SETRANGE => {
            const v: usize = @bitCast(lp);
            t.min = @as(i16, @bitCast(@as(u16, @truncate(v))));
            t.max = @as(i16, @bitCast(@as(u16, @truncate(v >> 16))));
            t.pos = std.math.clamp(t.pos, t.min, t.max);
            inval(x);
        },
        TBM_SETRANGEMIN => {
            t.min = @truncate(lp);
            t.pos = @max(t.pos, t.min);
            inval(x);
        },
        TBM_SETRANGEMAX => {
            t.max = @truncate(lp);
            t.pos = @min(t.pos, t.max);
            inval(x);
        },
        TBM_SETTICFREQ => {
            t.freq = @truncate(@as(isize, @bitCast(wp)));
            inval(x);
        },
        TBM_SETPAGESIZE => {
            const old = t.page;
            t.page = @truncate(lp);
            return old;
        },
        TBM_GETPAGESIZE => return t.page,
        TBM_SETLINESIZE => {
            const old = t.line;
            t.line = @truncate(lp);
            return old;
        },
        else => return core.DefWindowProcW(h, msg, wp, lp),
    }
    return 0;
}

fn trackMouse(x: *Wnd, t: *Track, lp: LPARAM) void {
    const l = trackLine(x);
    const span = t.max - t.min;
    const v = if (tvert(x))
        t.min + @divFloor((my(lp) - l.top) * span + @divFloor(l.bottom - l.top, 2), @max(1, l.bottom - l.top))
    else
        t.min + @divFloor((mx(lp) - l.left) * span + @divFloor(l.right - l.left, 2), @max(1, l.right - l.left));
    trackSet(x, t, v, 5); // TB_THUMBTRACK
}

// UP-DOWN: two arrows changing a number, shown in its buddy (the
// window created before it, with UDS_AUTOBUDDY)

const UDM_SETRANGE = U + 101;
const UDM_GETRANGE = U + 102;
const UDM_SETPOS = U + 103;
const UDM_GETPOS = U + 104;
const UDM_SETBUDDY = U + 105;
const UDM_GETBUDDY = U + 106;
const UDM_SETRANGE32 = U + 111;
const UDM_GETRANGE32 = U + 112;
const UDM_SETPOS32 = U + 113;
const UDM_GETPOS32 = U + 114;
const UDS_WRAP = 1;
const UDS_SETBUDDYINT = 2;
const UDS_ALIGNRIGHT = 4;
const UDS_ALIGNLEFT = 8;
const UDS_AUTOBUDDY = 0x10;
const UDS_ARROWKEYS = 0x20;
const UDS_HORZ = 0x40;
const UDN_DELTAPOS: i32 = -722;

const NMUPDOWN = extern struct { hdr: NMHDR, iPos: i32, iDelta: i32 };

const UpDown = struct { lo: i32 = 0, hi: i32 = 100, pos: i32 = 0, buddy: HWND = 0, pressed: i8 = 0, hot: i8 = 0 };

fn setBuddy(x: *Wnd, u: *UpDown, buddy: HWND) void {
    u.buddy = buddy;
    const b = core.wndOf(buddy) orelse return;
    if (x.style & (UDS_ALIGNRIGHT | UDS_ALIGNLEFT) != 0) {
        // inside the buddy's edge, the buddy narrower:
        const bw = core.scale().px(20);
        const br = b.rect;
        b.rect.right -= if (x.style & UDS_ALIGNRIGHT != 0) bw else 0;
        if (x.style & UDS_ALIGNLEFT != 0) b.rect.left += bw;
        x.rect = if (x.style & UDS_ALIGNRIGHT != 0) Rect.xywh(br.right - bw, br.top, bw, br.height()) else Rect.xywh(br.left, br.top, bw, br.height());
        if (x.parent) |p| core.invalidate(p, br, true);
    }
    showPos(x, u);
}

fn showPos(x: *Wnd, u: *UpDown) void {
    if (x.style & UDS_SETBUDDYINT == 0 or u.buddy == 0) return;
    var buf: [16:0]u8 = undefined;
    const t = std.fmt.bufPrintZ(&buf, "{d}", .{u.pos}) catch return;
    _ = core.SetWindowTextA(u.buddy, t.ptr);
}

fn step(x: *Wnd, u: *UpDown, delta: i32) void {
    // the buddy's number, as typed:
    if (x.style & UDS_SETBUDDYINT != 0) if (core.wndOf(u.buddy)) |b| {
        var tb: [32]u8 = undefined;
        if (std.fmt.parseInt(i32, std.mem.trim(u8, core.textOf(b, &tb), " "), 10)) |v| {
            u.pos = v;
        } else |_| {}
    };
    var nm: NMUPDOWN = .{ .hdr = undefined, .iPos = u.pos, .iDelta = delta };
    if (notifyCode(x, &nm.hdr, UDN_DELTAPOS) != 0) return;
    const lo = @min(u.lo, u.hi);
    const hi = @max(u.lo, u.hi);
    var v = u.pos + (if (u.hi < u.lo) -nm.iDelta else nm.iDelta);
    if (v > hi) v = if (x.style & UDS_WRAP != 0) lo else hi;
    if (v < lo) v = if (x.style & UDS_WRAP != 0) hi else lo;
    u.pos = v;
    showPos(x, u);
    if (x.parent) |p| {
        const wp: WPARAM = 4 | (@as(usize, @as(u16, @bitCast(@as(i16, @truncate(v))))) << 16);
        _ = core.send(p, if (x.style & UDS_HORZ != 0) scroll.WM_HSCROLL else scroll.WM_VSCROLL, wp, @bitCast(x.hwnd));
    }
}

fn updownProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    if (msg == w.WM_NCCREATE) return make(UpDown, x);
    const u = state(UpDown, x) orelse return core.DefWindowProcW(h, msg, wp, lp);
    const horz = x.style & UDS_HORZ != 0;
    switch (msg) {
        w.WM_NCDESTROY => drop(UpDown, x),
        w.WM_CREATE => if (x.style & UDS_AUTOBUDDY != 0) if (x.parent) |p| {
            // the sibling made before it:
            const k = p.children.items;
            if (k.len >= 2 and k[k.len - 1] == x) setBuddy(x, u, k[k.len - 2].hwnd);
        },
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => {
            var d: Draw = undefined;
            if (!core.beginDraw(x, &d)) return 0;
            defer core.endDraw(&d);
            const th = core.themeOf(x);
            const r = x.clientRect();
            d.canvas.fill(d.r(r), th.background);
            const halves = if (horz) [2]Rect{ .{ .left = r.left, .top = r.top, .right = r.left + @divFloor(r.width(), 2), .bottom = r.bottom }, .{ .left = r.left + @divFloor(r.width(), 2), .top = r.top, .right = r.right, .bottom = r.bottom } } else [2]Rect{ .{ .left = r.left, .top = r.top, .right = r.right, .bottom = r.top + @divFloor(r.height(), 2) }, .{ .left = r.left, .top = r.top + @divFloor(r.height(), 2), .right = r.right, .bottom = r.bottom } };
            for (halves, 0..) |half, i| {
                const which: i8 = if (i == 0) 1 else -1;
                const face = if (u.pressed == which) th.face_pressed else if (u.hot == which) th.face_hover else th.face;
                d.canvas.fillRound(d.r(half.inset(d.s.line(1))), @floatFromInt(d.s.px(Theme.radius)), face);
                const c = d.r(half);
                chevron(&d.canvas, c.left + @divFloor(c.width(), 2), c.top + @divFloor(c.height(), 2), i == 0, if (x.enabled) th.text else th.text_dim);
            }
        },
        w.WM_LBUTTONDOWN, w.WM_LBUTTONDBLCLK => {
            const r = x.clientRect();
            const first = if (horz) mx(lp) < @divFloor(r.width(), 2) else my(lp) < @divFloor(r.height(), 2);
            u.pressed = if (first) 1 else -1;
            core.capture = x;
            step(x, u, if (first) 1 else -1);
            inval(x);
        },
        w.WM_LBUTTONUP => {
            u.pressed = 0;
            if (core.capture == x) core.capture = null;
            inval(x);
        },
        w.WM_MOUSEMOVE => {
            const r = x.clientRect();
            const first = if (horz) mx(lp) < @divFloor(r.width(), 2) else my(lp) < @divFloor(r.height(), 2);
            const hv: i8 = if (first) 1 else -1;
            if (hv != u.hot) {
                u.hot = hv;
                x.track_leave = true;
                inval(x);
            }
        },
        w.WM_MOUSELEAVE => {
            u.hot = 0;
            inval(x);
        },
        UDM_SETRANGE => {
            const v: usize = @bitCast(lp);
            u.hi = @as(i16, @bitCast(@as(u16, @truncate(v))));
            u.lo = @as(i16, @bitCast(@as(u16, @truncate(v >> 16))));
        },
        UDM_GETRANGE => return @bitCast(@as(usize, @as(u16, @bitCast(@as(i16, @truncate(u.hi))))) | @as(usize, @as(u16, @bitCast(@as(i16, @truncate(u.lo))))) << 16),
        UDM_SETRANGE32 => {
            u.lo = @truncate(@as(isize, @bitCast(wp)));
            u.hi = @truncate(lp);
        },
        UDM_GETRANGE32 => {
            if (wp != 0) @as(*i32, @ptrFromInt(wp)).* = u.lo;
            if (lp != 0) @as(*i32, @ptrFromInt(@as(usize, @bitCast(lp)))).* = u.hi;
        },
        UDM_SETPOS, UDM_SETPOS32 => {
            const old = u.pos;
            u.pos = if (msg == UDM_SETPOS) @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp)))))) else @truncate(lp);
            showPos(x, u);
            return old;
        },
        UDM_GETPOS => return @as(u16, @bitCast(@as(i16, @truncate(u.pos)))),
        UDM_GETPOS32 => {
            // its error flag: the position within the range
            if (lp != 0) @as(*w.BOOL, @ptrFromInt(@as(usize, @bitCast(lp)))).* = @intFromBool(u.pos < @min(u.lo, u.hi) or u.pos > @max(u.lo, u.hi));
            return u.pos;
        },
        UDM_SETBUDDY => {
            const old = u.buddy;
            setBuddy(x, u, wp);
            return @bitCast(old);
        },
        UDM_GETBUDDY => return @bitCast(u.buddy),
        else => return core.DefWindowProcW(h, msg, wp, lp),
    }
    return 0;
}

// The up-down's arrow keys in its buddy (UDS_ARROWKEYS): USER's
// keys to an edit with an up-down beside it
pub fn buddyKey(x: *Wnd, vk: usize) bool {
    if (vk != 0x26 and vk != 0x28) return false;
    const p = x.parent orelse return false;
    for (p.children.items) |c| {
        if (core.classProc(c) != &updownProc or c.style & UDS_ARROWKEYS == 0) continue;
        const u = state(UpDown, c) orelse continue;
        if (u.buddy != x.hwnd) continue;
        step(c, u, if (vk == 0x26) 1 else -1);
        return true;
    }
    return false;
}

// TAB CONTROL: tabs along the top (TCS_VERTICAL: down the left), in
// rows (TCS_MULTILINE) or one row scrolled by an up-down (Windows'
// msctls_updown32, its own window); the program shows each
// one's page (TCM_ADJUSTRECT: the page's rectangle). A tab's width:
// its text's and image's with the padding (TCM_SETPADDING), or the
// size set (TCM_SETITEMSIZE: owner-drawn and TCS_FIXEDWIDTH tabs), at
// least the minimum. TCS_OWNERDRAWFIXED: each tab drawn by the parent
// (WM_DRAWITEM, ODT_TAB), the strip and page frame here. Images: an
// image list's (TCIF_IMAGE), drawn with COMCTL's ImageList_Draw.

const TCM_GETIMAGELIST = 0x1302;
const TCM_SETIMAGELIST = 0x1303;
const TCM_GETITEMCOUNT = 0x1304;
const TCM_GETITEMA = 0x1305;
const TCM_SETITEMA = 0x1306;
const TCM_INSERTITEMA = 0x1307;
const TCM_DELETEITEM = 0x1308;
const TCM_DELETEALLITEMS = 0x1309;
const TCM_GETITEMRECT = 0x130A;
const TCM_GETCURSEL = 0x130B;
const TCM_SETCURSEL = 0x130C;
const TCM_HITTEST = 0x130D;
const TCM_SETITEMEXTRA = 0x130E;
const TCM_ADJUSTRECT = 0x1328;
const TCM_SETITEMSIZE = 0x1329;
const TCM_REMOVEIMAGE = 0x132A;
const TCM_SETPADDING = 0x132B;
const TCM_GETROWCOUNT = 0x132C;
const TCM_GETTOOLTIPS = 0x132D;
const TCM_SETTOOLTIPS = 0x132E;
const TCM_GETCURFOCUS = 0x132F;
const TCM_SETCURFOCUS = 0x1330;
const TCM_SETMINTABWIDTH = 0x1331;
const TCM_DESELECTALL = 0x1332;
const TCM_HIGHLIGHTITEM = 0x1333;
const TCM_SETEXTENDEDSTYLE = 0x1334;
const TCM_GETEXTENDEDSTYLE = 0x1335;
const TCM_GETITEMW = 0x133C;
const TCM_SETITEMW = 0x133D;
const TCM_INSERTITEMW = 0x133E;
const TCN_SELCHANGE: i32 = -551;
const TCN_SELCHANGING: i32 = -552;
const TCIF_TEXT = 0x1;
const TCIF_IMAGE = 0x2;
const TCIF_PARAM = 0x8;
const TCIF_STATE = 0x10;
const TCIS_HIGHLIGHTED = 0x2;
const TCS_VERTICAL = 0x0080;
const TCS_BUTTONS = 0x0100;
const TCS_MULTILINE = 0x0200;
const TCS_FIXEDWIDTH = 0x0400;
const TCS_OWNERDRAWFIXED = 0x2000;
const TCHT_NOWHERE = 1;
const TCHT_ONITEM = 6;
const ODT_TAB = 101;
const ODS_SELECTED = 0x1;
const ODS_FOCUS = 0x10;
const updown_id = 1;

const TCITEM = extern struct { mask: u32, dwState: u32, dwStateMask: u32, pszText: usize, cchTextMax: i32, iImage: i32, lParam: isize };
const TCHITTESTINFO = extern struct { pt: w.POINT, flags: u32 };
const DRAWITEMSTRUCT = extern struct { CtlType: u32, CtlID: u32, itemID: u32, itemAction: u32, itemState: u32, hwndItem: HWND, hDC: w.HDC, rcItem: w.RECT, itemData: usize };

const Tab = struct { text: []u8, param: isize = 0, image: i32 = -1, state: u32 = 0 };

const Tabs = struct {
    list: std.ArrayListUnmanaged(Tab) = .empty,
    // the layout (client coordinates)
    rects: std.ArrayListUnmanaged(Rect) = .empty,
    rows: i32 = 1,
    sel: isize = -1,
    focus: isize = -1,
    hot: isize = -1,
    first: usize = 0, // one row: the first tab shown
    item_w: i32 = 0, // TCM_SETITEMSIZE's (0: from the contents)
    item_h: i32 = 0,
    pad_x: i32 = -1, // TCM_SETPADDING's (-1: the theme's)
    pad_y: i32 = -1,
    min_w: i32 = -1,
    images: usize = 0, // HIMAGELIST
    tips: HWND = 0,
    ex: u32 = 0,
    updown: ?*Wnd = null,
    overflow: bool = false,

    fn deinit(t: *Tabs) void {
        for (t.list.items) |it| a.free(it.text);
        t.list.deinit(a);
        t.rects.deinit(a);
    }
};

// The tab font: the window's (WM_SETFONT), else the UI's
fn tabFont(x: *const Wnd) ?*gdi.Font {
    const fs = core.fonts() orelse return null;
    const s = core.scale();
    if (x.hfont != 0) {
        var desc: zdos.gdi_api.FontDesc = undefined;
        if (core.gdi_t.zdos_gdi_font_desc(x.hfont, &desc) != 0) {
            const dpi: f32 = @floatFromInt(s.dpi);
            const px: f32 = if (desc.height < 0) @floatFromInt(-desc.height) else if (desc.height > 0) @as(f32, @floatFromInt(desc.height)) / 1.21 else core.Win.text_size * dpi / 96;
            const weight: u16 = if (desc.weight == 0 or desc.weight == 400) 500 else desc.weight;
            return fs.get(.{ .size = px * 96 / dpi, .weight = weight, .italic = desc.italic != 0, .family = desc.family }, s.dpi) catch null;
        }
    }
    return fs.get(.{ .size = core.Win.text_size, .weight = 500 }, s.dpi) catch null;
}



fn imageSize(t: *const Tabs) [2]i32 {
    if (t.images == 0) return .{ 0, 0 };
    const c = comctl() orelse return .{ 0, 0 };
    var cx: i32 = 0;
    var cy: i32 = 0;
    _ = c.ImageList_GetIconSize(t.images, &cx, &cy);
    return .{ cx, cy };
}

// Tabs as tight as Windows' (6 by 3 of padding)
fn padX(_: *const Wnd, t: *const Tabs) i32 {
    if (t.pad_x >= 0) return t.pad_x;
    return core.scale().px(6);
}

fn padY(t: *const Tabs) i32 {
    return if (t.pad_y >= 0) t.pad_y else core.scale().px(3);
}

fn rowH(x: *const Wnd, t: *const Tabs) i32 {
    if (t.item_h > 0) return t.item_h;
    const img = imageSize(t);
    const f = tabFont(x);
    const text_h = if (f) |ff| ff.ascent + ff.descent else 16;
    const fits = @max(text_h, img[1]) + 2 * padY(t) + core.scale().px(2);
    return fits;
}

fn tabW(x: *const Wnd, t: *const Tabs, it: Tab) i32 {
    // TCM_SETITEMSIZE's width: TCS_FIXEDWIDTH's; owner-drawn tabs
    // still as wide as their text (as Windows'), that at least:
    const fixed = x.style & TCS_FIXEDWIDTH != 0;
    var wd: i32 = if (fixed and t.item_w > 0) t.item_w else blk: {
        // owner-drawn without a font: measured as Windows does, in its
        // bold System font (wider than the parent draws: room programs
        // fill, Notepad++'s tab buttons):
        const f = if (x.style & TCS_OWNERDRAWFIXED != 0 and x.hfont == 0)
            (if (core.fonts()) |fs| fs.get(.{ .size = 16, .weight = 700 }, core.scale().dpi) catch null else null)
        else
            tabFont(x);
        const img = imageSize(t);
        const tw = if (f) |ff| ff.measure(it.text) else 8 * @as(i32, @intCast(it.text.len));
        break :blk tw + 2 * padX(x, t) + (if (it.image >= 0 and img[0] > 0) img[0] + padX(x, t) else 0);
    };
    const min = if (t.min_w >= 0) t.min_w else core.scale().px(24);
    wd = @max(wd, min);
    if (x.style & TCS_OWNERDRAWFIXED != 0 and !fixed) wd = @max(wd, t.item_w);
    return wd;
}

// The tabs' places: rows wrapped, or one row from the first shown
fn layout(x: *Wnd, t: *Tabs) void {
    t.rects.clearRetainingCapacity();
    const r = x.clientRect();
    const vertical = x.style & TCS_VERTICAL != 0;
    const multi = x.style & TCS_MULTILINE != 0 or vertical;
    const h = rowH(x, t);
    const gap = core.scale().px(2);
    const room = if (vertical) r.height() else r.width();
    var along: i32 = gap;
    var row: i32 = 0;
    // one row: the scrolled ones before the first lie off the strip:
    var total: i32 = gap;
    for (t.list.items) |it| total += tabW(x, t, it) + gap;
    t.overflow = !multi and total > room;
    const ud_w = if (t.overflow) core.scale().px(36) else 0;
    if (!t.overflow) t.first = 0;
    t.first = @min(t.first, t.list.items.len -| 1);
    if (!multi) {
        for (t.list.items[0..t.first]) |it| along -= tabW(x, t, it) + gap;
    }
    for (t.list.items) |it| {
        const wd = tabW(x, t, it);
        if (multi and along > gap and along + wd > room) {
            row += 1;
            along = gap;
        }
        const rc = if (vertical)
            Rect.xywh(stripTop() + row * h, along, h, wd)
        else
            Rect.xywh(along, stripTop() + row * h, wd, h);
        t.rects.append(a, rc) catch return;
        along += wd + gap;
    }
    t.rows = row + 1;
    _ = ud_w;
    placeUpdown(x, t);
}

// The rows 2 px in from the strip's edge, as Windows' (its
// TCM_GETITEMRECT's top 2: programs that place their page under
// the tabs by a tab's height and an edge, Notepad++, meet them)
fn stripTop() i32 {
    return 2 * core.scale().line(1); // SM_CYEDGE: the selected tab's room
}

fn stripEnd(x: *const Wnd, t: *const Tabs) i32 {
    return stripTop() + t.rows * rowH(x, t);
}

// One row too long: the up-down at its right end (its range the tabs)
fn placeUpdown(x: *Wnd, t: *Tabs) void {
    if (!t.overflow) {
        if (t.updown) |u| _ = core.ShowWindow(u.hwnd, 0);
        return;
    }
    const s = core.scale();
    const r = x.clientRect();
    const uw = s.px(36);
    const uh = @min(rowH(x, t), s.px(24));
    if (t.updown == null) {
        const hu = core.create(0, @intFromPtr("msctls_updown32"), "", w.WS_CHILD | UDS_HORZ, 0, 0, uw, uh, x.hwnd, updown_id, x.instance, 0, true);
        t.updown = core.wndOf(hu);
    }
    const u = t.updown orelse return;
    _ = core.MoveWindow(u.hwnd, r.right - uw, stripTop() + @divFloor(rowH(x, t) - uh, 2), uw, uh, 1);
    // UDM_SETRANGE32
    _ = core.send(u, 0x046F, 0, @intCast(t.list.items.len -| 1));
    _ = core.send(u, 0x0471, 0, @intCast(t.first)); // UDM_SETPOS32
    _ = core.ShowWindow(u.hwnd, 5);
}

fn tabAt(t: *const Tabs, px: i32, py: i32) isize {
    for (t.rects.items, 0..) |rc, i| if (rc.contains(px, py)) return @intCast(i);
    return -1;
}

fn tabSelect(x: *Wnd, t: *Tabs, i: isize) void {
    if (i == t.sel or i < 0 or i >= t.list.items.len) return;
    var nm: NMHDR = undefined;
    if (notifyCode(x, &nm, TCN_SELCHANGING) != 0) return;
    t.sel = i;
    t.focus = i;
    reveal(x, t, i);
    inval(x);
    _ = notifyCode(x, &nm, TCN_SELCHANGE);
}

// One row: the tab scrolled into view
fn reveal(x: *Wnd, t: *Tabs, i: isize) void {
    layout(x, t);
    if (!t.overflow or i < 0) return;
    const u: usize = @intCast(i);
    if (u < t.first) {
        t.first = u;
    } else {
        const room = x.clientRect().width() - core.scale().px(36);
        while (t.first < u and t.rects.items[u].right > room) {
            t.first += 1;
            layout(x, t);
        }
    }
    layout(x, t);
}

fn tabItemIn(t: *Tabs, at: usize, it: *const TCITEM, ansi: bool, insert: bool) LRESULT {
    var buf: [512]u8 = undefined;
    const text = if (it.mask & TCIF_TEXT != 0) (if (ansi) ansiIn(it.pszText) else wideIn(it.pszText, &buf)) else "";
    if (insert) {
        const i = @min(at, t.list.items.len);
        const copy = a.dupe(u8, text) catch return -1;
        t.list.insert(a, i, .{
            .text = copy,
            .param = if (it.mask & TCIF_PARAM != 0) it.lParam else 0,
            .image = if (it.mask & TCIF_IMAGE != 0) it.iImage else -1,
            .state = if (it.mask & TCIF_STATE != 0) it.dwState & it.dwStateMask else 0,
        }) catch return -1;
        if (t.sel < 0) t.sel = 0 else if (t.sel >= @as(isize, @intCast(i))) t.sel += 1;
        if (t.focus >= @as(isize, @intCast(i))) t.focus += 1;
        return @intCast(i);
    }
    if (at >= t.list.items.len) return 0;
    const tb = &t.list.items[at];
    if (it.mask & TCIF_TEXT != 0) {
        a.free(tb.text);
        tb.text = a.dupe(u8, text) catch &.{};
    }
    if (it.mask & TCIF_PARAM != 0) tb.param = it.lParam;
    if (it.mask & TCIF_IMAGE != 0) tb.image = it.iImage;
    if (it.mask & TCIF_STATE != 0) tb.state = (tb.state & ~it.dwStateMask) | (it.dwState & it.dwStateMask);
    return 1;
}

// The parent draws each tab (TCS_OWNERDRAWFIXED): WM_DRAWITEM with a DC
fn ownerDraw(x: *Wnd, t: *Tabs) void {
    const p = x.parent orelse return;
    const dc = core.GetDC(x.hwnd);
    if (dc == 0) return;
    defer _ = core.ReleaseDC(x.hwnd, dc);
    const r = x.clientRect();
    const room = r.right - (if (t.overflow) core.scale().px(36) else 0);
    for (t.rects.items, 0..) |rc, i| {
        if (rc.right <= 0 or rc.left >= room) continue;
        const sel = t.sel == @as(isize, @intCast(i));
        var dis: DRAWITEMSTRUCT = .{
            .CtlType = ODT_TAB,
            .CtlID = @truncate(@as(usize, @bitCast(x.id))),
            .itemID = @intCast(i),
            .itemAction = 1, // ODA_DRAWENTIRE
            .itemState = (if (sel) @as(u32, ODS_SELECTED) else 0) | (if (core.focus == x and t.focus == @as(isize, @intCast(i))) @as(u32, ODS_FOCUS) else 0),
            .hwndItem = x.hwnd,
            .hDC = dc,
            .rcItem = .{ .left = rc.left, .top = rc.top, .right = rc.right, .bottom = rc.bottom },
            .itemData = @bitCast(t.list.items[i].param),
        };
        // as Windows': the selected tab's drawing area grown by the
        // edge on every side (up into the margin, down over the
        // page's line), the others' in by it at the sides and bottom;
        // programs shift them back (Notepad++'s TabBarPlus: an
        // inactive tab then ends on the page's line):
        if (x.style & TCS_BUTTONS == 0) {
            const ex = core.GetSystemMetrics(45); // SM_CXEDGE
            const ey = core.GetSystemMetrics(46); // SM_CYEDGE
            dis.rcItem = if (sel)
                .{ .left = rc.left - ex, .top = rc.top - ey, .right = rc.right + ex, .bottom = rc.bottom + ey }
            else
                .{ .left = rc.left + ex, .top = rc.top, .right = rc.right - ex, .bottom = rc.bottom - ey };
        }
        // WM_DRAWITEM:
        _ = core.send(p, 0x002B, @bitCast(x.id), @bitCast(@intFromPtr(&dis)));
    }
}

fn paintTabs(x: *Wnd, t: *Tabs) void {
    layout(x, t);
    const owner = x.style & TCS_OWNERDRAWFIXED != 0;
    {
        var d: Draw = undefined;
        if (!core.beginDraw(x, &d)) return;
        defer core.endDraw(&d);
        const bg = controls.parentColors(x, controls.WM_CTLCOLORSTATIC).bg;
        const th = controls.lookOn(bg, core.themeOf(x));
        const s = d.s;
        const r = x.clientRect();
        // the parent's background (a dark dialog's), else the theme's:
        d.canvas.fill(d.r(r), bg orelse th.background);
        const vertical = x.style & TCS_VERTICAL != 0;
        const edge = stripEnd(x, t);
        const body = if (vertical) Rect{ .left = edge, .top = r.top, .right = r.right, .bottom = r.bottom } else Rect{ .left = r.left, .top = edge, .right = r.right, .bottom = r.bottom };
        // the page square (it fills square windows), the tabs round;
        // owner-drawn tabs' (programs drawn for Windows') Windows'
        // raised 3D edge, Notepad++'s editor's sunken one against it:
        if (x.style & TCS_BUTTONS == 0) {
            if (owner) {
                const e = core.edgeColors(th);
                const one = s.line(1);
                core.sides(&d.canvas, d.r(body), one, e.highlight, e.dark);
                core.sides(&d.canvas, d.r(body.inset(one)), one, e.light, e.shadow);
            } else d.canvas.frame(d.r(body), s.line(1), th.border);
        }
        if (!owner) {
            const f = tabFont(x) orelse return;
            const room = r.right - (if (t.overflow) s.px(36) else 0);
            const clip = Rect{ .left = 0, .top = 0, .right = room, .bottom = r.bottom };
            for (t.rects.items, 0..) |tr, i| {
                if (tr.right <= 0 or tr.left >= room) continue;
                const sel = t.sel == @as(isize, @intCast(i));
                const lit = t.list.items[i].state & TCIS_HIGHLIGHTED != 0;
                if (sel or lit) {
                    d.canvas.fillRound(d.r(tr.intersect(clip)), @floatFromInt(s.px(Theme.radius)), th.face);
                    if (sel) d.canvas.fill(d.r((Rect{ .left = tr.left, .top = tr.bottom - s.px(2), .right = tr.right, .bottom = tr.bottom }).intersect(clip)), th.focus);
                } else if (t.hot == @as(isize, @intCast(i))) d.canvas.fillRound(d.r(tr.intersect(clip)), @floatFromInt(s.px(Theme.radius)), th.face_hover);
                const tw = f.measure(t.list.items[i].text);
                textMid(&d, f, tr.intersect(clip), tr.left + @divFloor(tr.width() - tw, 2), t.list.items[i].text, if (sel) th.text else th.text_dim);
                if (sel and core.focus == x and core.cues) d.canvas.frameRound(d.r(tr.intersect(clip)), @floatFromInt(s.px(Theme.radius)), @floatFromInt(s.line(1)), th.focus);
            }
        }
    }
    if (owner) {
        ownerDraw(x, t);
        if (x.style & TCS_BUTTONS == 0) outlines(x, t);
    }
}

// Owner-drawn tabs' 3D outlines over what the program drew, as Windows':
// the others' (to a pixel short of the next), then the selected
// one's (grown by the edge, down to the page's line)
fn outlines(x: *Wnd, t: *Tabs) void {
    var d: Draw = undefined;
    if (!core.beginDraw(x, &d)) return;
    defer core.endDraw(&d);
    const s = d.s;
    const one = s.line(1);
    const ed = 2 * one;
    const e = core.edgeColors(core.themeOf(x));
    const room = x.clientRect().right - (if (t.overflow) s.px(36) else 0);
    var sel: ?Rect = null;
    for (t.rects.items, 0..) |rc, i| {
        if (rc.right <= 0 or rc.left >= room) continue;
        if (t.sel == @as(isize, @intCast(i))) {
            sel = .{ .left = rc.left - ed, .top = rc.top - ed, .right = rc.right + ed, .bottom = rc.bottom + one };
            continue;
        }
        tabEdge(&d, .{ .left = rc.left, .top = rc.top, .right = rc.right - one, .bottom = rc.bottom }, one, e);
    }
    if (sel) |r| tabEdge(&d, r, one, e);
}

// One tab's: no bottom, its top corners cut a line in
fn tabEdge(d: *Draw, r: Rect, n: i32, e: core.Edges) void {
    const c = &d.canvas;
    c.fill(d.r(.{ .left = r.left + 2 * n, .top = r.top, .right = r.right - 2 * n, .bottom = r.top + n }), e.highlight);
    c.fill(d.r(.{ .left = r.left + n, .top = r.top + n, .right = r.left + 2 * n, .bottom = r.top + 2 * n }), e.highlight);
    c.fill(d.r(.{ .left = r.left + 2 * n, .top = r.top + n, .right = r.right - 2 * n, .bottom = r.top + 2 * n }), e.light);
    c.fill(d.r(.{ .left = r.right - 2 * n, .top = r.top + n, .right = r.right - n, .bottom = r.top + 2 * n }), e.dark);
    const sides_top = r.top + 2 * n;
    c.fill(d.r(.{ .left = r.left, .top = sides_top, .right = r.left + n, .bottom = r.bottom }), e.highlight);
    c.fill(d.r(.{ .left = r.left + n, .top = sides_top, .right = r.left + 2 * n, .bottom = r.bottom }), e.light);
    c.fill(d.r(.{ .left = r.right - 2 * n, .top = sides_top, .right = r.right - n, .bottom = r.bottom }), e.shadow);
    c.fill(d.r(.{ .left = r.right - n, .top = sides_top, .right = r.right, .bottom = r.bottom }), e.dark);
}

fn tabProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    if (msg == w.WM_NCCREATE) return make(Tabs, x);
    const t = state(Tabs, x) orelse return core.DefWindowProcW(h, msg, wp, lp);
    switch (msg) {
        w.WM_NCDESTROY => drop(Tabs, x),
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => paintTabs(x, t),
        w.WM_SIZE => {
            layout(x, t);
            reveal(x, t, t.sel);
            inval(x);
        },
        w.WM_SETFONT => {
            x.hfont = wp;
            layout(x, t);
            if (lp != 0) inval(x);
        },
        w.WM_LBUTTONDOWN => {
            if (x.style & 0x8000 == 0) _ = core.SetFocus(h); // TCS_FOCUSNEVER
            layout(x, t);
            const i = tabAt(t, mx(lp), my(lp));
            if (i >= 0) tabSelect(x, t, i);
        },
        w.WM_MOUSEMOVE => {
            const hv = tabAt(t, mx(lp), my(lp));
            if (hv != t.hot) {
                t.hot = hv;
                x.track_leave = true;
                inval(x);
            }
        },
        w.WM_MOUSELEAVE => {
            t.hot = -1;
            inval(x);
        },
        // the up-down: the first tab shown:
        scroll.WM_HSCROLL => if (t.updown) |u| if (lp == @as(LPARAM, @bitCast(u.hwnd))) {
            const pos = core.send(u, 0x0472, 0, 0); // UDM_GETPOS32
            t.first = @intCast(std.math.clamp(pos, 0, @as(isize, @intCast(t.list.items.len -| 1))));
            layout(x, t);
            inval(x);
        },
        w.WM_KEYDOWN => switch (wp) {
            0x25, 0x26 => tabSelect(x, t, t.sel - 1),
            0x27, 0x28 => tabSelect(x, t, t.sel + 1),
            0x24 => tabSelect(x, t, 0),
            0x23 => tabSelect(x, t, @as(isize, @intCast(t.list.items.len)) - 1),
            else => {},
        },
        w.WM_SETFOCUS, w.WM_KILLFOCUS => inval(x),
        w.WM_GETDLGCODE => return w.DLGC_WANTARROWS,
        TCM_GETITEMCOUNT => return @intCast(t.list.items.len),
        TCM_INSERTITEMW, TCM_INSERTITEMA => {
            const r = tabItemIn(t, wp, @ptrFromInt(@as(usize, @bitCast(lp))), msg == TCM_INSERTITEMA, true);
            layout(x, t);
            inval(x);
            return r;
        },
        TCM_SETITEMW, TCM_SETITEMA => {
            const r = tabItemIn(t, wp, @ptrFromInt(@as(usize, @bitCast(lp))), msg == TCM_SETITEMA, false);
            layout(x, t);
            inval(x);
            return r;
        },
        TCM_GETITEMW, TCM_GETITEMA => {
            if (wp >= t.list.items.len) return 0;
            const it: *TCITEM = @ptrFromInt(@as(usize, @bitCast(lp)));
            const tb = t.list.items[wp];
            if (it.mask & TCIF_TEXT != 0) textOut(tb.text, it.pszText, it.cchTextMax, msg == TCM_GETITEMA);
            if (it.mask & TCIF_PARAM != 0) it.lParam = tb.param;
            if (it.mask & TCIF_IMAGE != 0) it.iImage = tb.image;
            if (it.mask & TCIF_STATE != 0) it.dwState = tb.state & it.dwStateMask;
            return 1;
        },
        TCM_DELETEITEM => {
            if (wp >= t.list.items.len) return 0;
            a.free(t.list.orderedRemove(wp).text);
            const n: isize = @intCast(t.list.items.len);
            const i: isize = @intCast(wp);
            if (t.sel > i or t.sel >= n) t.sel -= 1;
            if (t.focus > i or t.focus >= n) t.focus -= 1;
            if (t.hot >= n) t.hot = -1;
            layout(x, t);
            inval(x);
            return 1;
        },
        TCM_DELETEALLITEMS => {
            for (t.list.items) |it| a.free(it.text);
            t.list.clearRetainingCapacity();
            t.sel = -1;
            t.focus = -1;
            t.hot = -1;
            t.first = 0;
            layout(x, t);
            inval(x);
            return 1;
        },
        TCM_GETITEMRECT => {
            layout(x, t);
            if (wp >= t.rects.items.len or lp == 0) return 0;
            const out: *w.RECT = @ptrFromInt(@as(usize, @bitCast(lp)));
            const rc = t.rects.items[wp];
            out.* = .{ .left = rc.left, .top = rc.top, .right = rc.right, .bottom = rc.bottom };
            return 1;
        },
        TCM_HITTEST => {
            layout(x, t);
            const hi: *TCHITTESTINFO = @ptrFromInt(@as(usize, @bitCast(lp)));
            const i = tabAt(t, hi.pt.x, hi.pt.y);
            hi.flags = if (i >= 0) TCHT_ONITEM else TCHT_NOWHERE;
            return i;
        },
        TCM_GETCURSEL => return t.sel,
        TCM_SETCURSEL => {
            const old = t.sel;
            const i: isize = @bitCast(wp);
            if (i >= 0 and i < t.list.items.len) {
                t.sel = i;
                t.focus = i;
                reveal(x, t, i);
            }
            inval(x);
            return old;
        },
        TCM_GETCURFOCUS => return if (t.focus >= 0) t.focus else t.sel,
        TCM_SETCURFOCUS => {
            const i: isize = @bitCast(wp);
            if (x.style & TCS_BUTTONS != 0) {
                t.focus = i;
                inval(x);
            } else tabSelect(x, t, i);
        },
        TCM_GETROWCOUNT => {
            layout(x, t);
            return t.rows;
        },
        TCM_SETITEMSIZE => {
            const old: LRESULT = @as(LRESULT, @intCast(@as(u16, @truncate(@as(u32, @bitCast(t.item_w)))))) | (@as(LRESULT, @intCast(@as(u16, @truncate(@as(u32, @bitCast(t.item_h)))))) << 16);
            const v: usize = @bitCast(lp);
            t.item_w = @as(i16, @bitCast(@as(u16, @truncate(v))));
            t.item_h = @as(i16, @bitCast(@as(u16, @truncate(v >> 16))));
            layout(x, t);
            inval(x);
            return old;
        },
        TCM_SETPADDING => {
            const v: usize = @bitCast(lp);
            t.pad_x = @as(i16, @bitCast(@as(u16, @truncate(v))));
            t.pad_y = @as(i16, @bitCast(@as(u16, @truncate(v >> 16))));
            layout(x, t);
            inval(x);
        },
        TCM_SETMINTABWIDTH => {
            const old = t.min_w;
            t.min_w = @truncate(lp);
            layout(x, t);
            inval(x);
            return old;
        },
        TCM_SETIMAGELIST => {
            const old = t.images;
            t.images = @bitCast(lp);
            layout(x, t);
            inval(x);
            return @bitCast(old);
        },
        TCM_GETIMAGELIST => return @bitCast(t.images),
        TCM_REMOVEIMAGE => {
            const gone: i32 = @truncate(@as(isize, @bitCast(wp)));
            for (t.list.items) |*it| {
                if (it.image == gone) it.image = -1 else if (it.image > gone) it.image -= 1;
            }
            inval(x);
        },
        TCM_SETTOOLTIPS => t.tips = wp,
        TCM_GETTOOLTIPS => return @bitCast(t.tips),
        TCM_SETITEMEXTRA => return 1,
        TCM_HIGHLIGHTITEM => {
            if (wp >= t.list.items.len) return 0;
            const on = @as(usize, @bitCast(lp)) & 0xFFFF != 0;
            const it = &t.list.items[wp];
            it.state = if (on) it.state | TCIS_HIGHLIGHTED else it.state & ~@as(u32, TCIS_HIGHLIGHTED);
            inval(x);
            return 1;
        },
        TCM_DESELECTALL => {
            for (t.list.items) |*it| it.state &= ~@as(u32, TCIS_HIGHLIGHTED);
            inval(x);
        },
        TCM_SETEXTENDEDSTYLE => {
            const old = t.ex;
            t.ex = if (wp != 0) (t.ex & ~@as(u32, @truncate(wp))) | (@as(u32, @truncate(@as(usize, @bitCast(lp)))) & @as(u32, @truncate(wp))) else @truncate(@as(usize, @bitCast(lp)));
            return @intCast(old);
        },
        TCM_GETEXTENDEDSTYLE => return @intCast(t.ex),
        TCM_ADJUSTRECT => {
            layout(x, t);
            const r: *w.RECT = @ptrFromInt(@as(usize, @bitCast(lp)));
            // as Windows': 2 edges in from the frame, 1 under the tabs:
            const m = 2 * stripTop();
            const edge = stripEnd(x, t) + stripTop();
            const vertical = x.style & TCS_VERTICAL != 0;
            const sign: i32 = if (wp != 0) -1 else 1;
            if (vertical) r.left += sign * edge else r.top += sign * edge;
            if (!vertical) r.left += sign * m else r.top += sign * m;
            r.right -= sign * m;
            r.bottom -= sign * m;
        },
        else => return core.DefWindowProcW(h, msg, wp, lp),
    }
    return 0;
}

// LIST VIEW: report (columns under a header, SysHeader32) and list
// (names in columns); selection by click, Ctrl, Shift and keys
// (one with LVS_SINGLESEL), the wheel scrolls; LVN_ITEMCHANGED,
// NM_CLICK, NM_DBLCLK, NM_RETURN, LVN_COLUMNCLICK, NM_CUSTOMDRAW.
// Extended styles: grid lines, check boxes (state images 1 and 2),
// full row selection, hot items (underlined, selected by hovering:
// LVS_EX_TRACKSELECT) and activation by one or two clicks. Owner data
// lists (LVS_OWNERDATA) keep no items: their selection as ranges

const LVS_REPORT = 1;
const LVS_SMALLICON = 2;
const LVS_LIST = 3;
const LVS_TYPEMASK = 3;
const LVS_SINGLESEL = 4;
const LVS_SHOWSELALWAYS = 8;
const LVS_OWNERDATA = 0x1000;
const LVS_NOCOLUMNHEADER = 0x4000;
const LVS_NOSORTHEADER = 0x8000;
const LVM_GETBKCOLOR = 0x1000;
const LVM_SETIMAGELIST = 0x1003;
const LVM_GETITEMRECT = 0x100E;
const LVM_HITTEST = 0x1012;
const LVM_SCROLL = 0x1014;
const LVM_REDRAWITEMS = 0x1015;
const LVM_GETEDITCONTROL = 0x1018;
const LVM_DELETECOLUMN = 0x101C;
const LVM_GETHEADER = 0x101F;
const LVM_GETCOUNTPERPAGE = 0x1028;
const LVM_GETORIGIN = 0x1029;
const LVM_SETITEMCOUNT = 0x102F;
const LVM_GETSUBITEMRECT = 0x1038;
const LVM_SUBITEMHITTEST = 0x1039;
const LVM_SETCOLUMNORDERARRAY = 0x103A;
const LVM_GETCOLUMNORDERARRAY = 0x103B;
const LVM_GETSELECTIONMARK = 0x1042;
const LVM_SETSELECTIONMARK = 0x1043;
const LVM_GETCOLUMNW = 0x105F;
const LVM_SETCOLUMNW = 0x1060;
const LVM_EDITLABELW = 0x1076;
const CCM_SETUNICODEFORMAT = 0x2005;
const LVN_GETDISPINFOW: i32 = -177;
const LVN_GETDISPINFOA: i32 = -150;
const text_callback = std.math.maxInt(usize); // LPSTR_TEXTCALLBACK
const LVM_GETITEMCOUNT = 0x1004;
const LVM_DELETEITEM = 0x1008;
const LVM_DELETEALLITEMS = 0x1009;
const LVM_GETNEXTITEM = 0x100C;
const LVM_FINDITEMA = 0x100D;
const LVM_FINDITEMW = 0x1053;
const LVFI_PARAM = 0x1;
const LVFI_SUBSTRING = 0x4;
const LVFI_PARTIAL = 0x8;
const LVFI_WRAP = 0x20;
// LVFINDINFO: what to find, its text or lParam (the place and
// direction of LVFI_NEARESTXY not used)
const LVFINDINFO = extern struct { flags: u32, psz: usize, lParam: isize, pt: w.POINT, vkDirection: u32 };
const LVM_ENSUREVISIBLE = 0x1013;
const LVM_GETCOLUMNWIDTH = 0x101D;
const LVM_SETCOLUMNWIDTH = 0x101E;
const LVM_SETITEMSTATE = 0x102B;
const LVM_GETITEMSTATE = 0x102C;
const LVM_GETITEMTEXTA = 0x102D;
const LVM_SETITEMTEXTA = 0x102E;
const LVM_SORTITEMS = 0x1030;
const LVM_GETSELECTEDCOUNT = 0x1032;
const LVM_SETEXTENDEDLISTVIEWSTYLE = 0x1036;
const LVM_GETEXTENDEDLISTVIEWSTYLE = 0x1037;
const LVM_GETITEMA = 0x1005;
const LVM_SETITEMA = 0x1006;
const LVM_INSERTITEMA = 0x1007;
const LVM_INSERTCOLUMNA = 0x101B;
const LVM_GETITEMW = 0x104B;
const LVM_SETITEMW = 0x104C;
const LVM_INSERTITEMW = 0x104D;
const LVM_INSERTCOLUMNW = 0x1061;
const LVM_GETITEMTEXTW = 0x1073;
const LVM_SETITEMTEXTW = 0x1074;
const LVM_GETTOPINDEX = 0x1027;
const LVM_SETHOTITEM = 0x103C;
const LVM_GETHOTITEM = 0x103D;
const LVM_SETHOVERTIME = 0x1047;
const LVM_GETHOVERTIME = 0x1048;
const LVS_EX_GRIDLINES: u32 = 0x1;
const LVS_EX_CHECKBOXES: u32 = 0x4;
const LVS_EX_TRACKSELECT: u32 = 0x8;
const LVS_EX_FULLROWSELECT: u32 = 0x20;
const LVS_EX_ONECLICKACTIVATE: u32 = 0x40;
const LVS_EX_TWOCLICKACTIVATE: u32 = 0x80;
const LVS_EX_UNDERLINEHOT: u32 = 0x800;
const LVS_EX_UNDERLINECOLD: u32 = 0x1000;
const LVIS_STATEIMAGEMASK: u32 = 0xF000;
const LVSIL_STATE = 2;
const LVN_HOTTRACK: i32 = -121;
const hover_timer = 0x4C56;
const LVS_ICON = 0;
const LVIF_TEXT = 1;
const LVIF_IMAGE = 2;
const LVIF_PARAM = 4;
const LVSIL_NORMAL = 0;
const LVSIL_SMALL = 1;
const I_IMAGECALLBACK = -1;
const WM_STYLECHANGED = 0x007D;
const LVIF_STATE = 8;
const LVIS_FOCUSED = 1;
const LVIS_SELECTED = 2;
const LVNI_FOCUSED = 1;
const LVNI_SELECTED = 2;
const LVCF_FMT = 1;
const LVCF_WIDTH = 2;
const LVCF_TEXT = 4;
const LVCFMT_RIGHT = 1;
const LVCFMT_CENTER = 2;
const LVIR_BOUNDS = 0;
const LVIR_ICON = 1;
const LVIR_LABEL = 2;
const LVIR_SELECTBOUNDS = 3;
const LVHT_NOWHERE = 0x1;
const LVHT_ONITEMICON = 0x2;
const LVHT_ONITEMLABEL = 0x4;
const LVHT_ONITEMSTATEICON = 0x8;
const LVN_ITEMCHANGED: i32 = -101;
const LVN_DELETEITEM: i32 = -103;
const LVN_DELETEALLITEMS: i32 = -104;
const LVN_BEGINDRAG: i32 = -109;
const LVN_BEGINRDRAG: i32 = -111;
const LVN_COLUMNCLICK: i32 = -108;
const LVN_ODSTATECHANGED: i32 = -115;
const LVN_ODFINDITEMW: i32 = -179;
const NM_CLICK: i32 = -2;
const NM_DBLCLK: i32 = -3;
const NM_RETURN: i32 = -4;
const LVN_ITEMACTIVATE: i32 = -114;
const LVN_KEYDOWN: i32 = -155;
// Windows packs it (pshpack1)
const NMLVKEYDOWN = extern struct { hdr: NMHDR, wVKey: u16 align(1), flags: u32 align(1) };

const LVCOLUMN = extern struct { mask: u32, fmt: i32, cx: i32, pszText: usize, cchTextMax: i32, iSubItem: i32, iImage: i32, iOrder: i32 };
const LVITEM = extern struct { mask: u32, iItem: i32, iSubItem: i32, state: u32, stateMask: u32, pszText: usize, cchTextMax: i32, iImage: i32, lParam: isize };
// Windows' whole LVITEMW, for programs that answer LVN_GETDISPINFO
const LVITEMFULL = extern struct { mask: u32, iItem: i32, iSubItem: i32, state: u32, stateMask: u32, pszText: usize, cchTextMax: i32, iImage: i32, lParam: isize, iIndent: i32 = 0, iGroupId: i32 = 0, cColumns: u32 = 0, puColumns: usize = 0, piColFmt: usize = 0, iGroup: i32 = 0 };
const NMLVDISPINFO = extern struct { hdr: NMHDR, item: LVITEMFULL };
const NMLISTVIEW = extern struct { hdr: NMHDR, iItem: i32, iSubItem: i32, uNewState: u32, uOldState: u32, uChanged: u32, ptAction: w.POINT, lParam: isize };
const NMITEMACTIVATE = extern struct { hdr: NMHDR, iItem: i32, iSubItem: i32, uNewState: u32, uOldState: u32, uChanged: u32, ptAction: w.POINT, lParam: isize, uKeyFlags: u32 };
const NMLVODSTATECHANGE = extern struct { hdr: NMHDR, iFrom: i32, iTo: i32, uNewState: u32, uOldState: u32 };
const NMLVFINDITEM = extern struct { hdr: NMHDR, iStart: i32, lvfi: LVFINDINFO };
const LVHITTESTINFO = extern struct { pt: w.POINT, flags: u32, iItem: i32, iSubItem: i32, iGroup: i32 };
const PFNLVCOMPARE = *const fn (isize, isize, isize) callconv(cc) i32;

const Column = struct { text: []u8, width: i32, fmt: i32 };
const Row = struct {
    texts: std.ArrayListUnmanaged([]u8) = .empty, // by column
    param: isize = 0,
    state: u32 = 0,
    // the columns whose text the program gives (LVN_GETDISPINFO)
    callback: u32 = 0,
    // the columns given a text; the others' asked for, as Windows'
    given: u32 = 1,
    // its picture in the image lists (I_IMAGECALLBACK: asked for)
    image: i32 = 0,

    fn text(r: *const Row, sub: usize) []const u8 {
        return if (sub < r.texts.items.len) r.texts.items[sub] else "";
    }

    fn free(r: *Row) void {
        for (r.texts.items) |t| a.free(t);
        r.texts.deinit(a);
    }
};

// Owner data selection: sorted ranges [from, to) with gaps between
const Ranges = struct {
    list: std.ArrayListUnmanaged([2]usize) = .empty,

    fn has(r: *const Ranges, i: usize) bool {
        var lo: usize = 0;
        var hi = r.list.items.len;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            const g = r.list.items[mid];
            if (i < g[0]) hi = mid else if (i >= g[1]) lo = mid + 1 else return true;
        }
        return false;
    }

    fn total(r: *const Ranges) usize {
        var n: usize = 0;
        for (r.list.items) |g| n += g[1] - g[0];
        return n;
    }

    // The first one at or after i
    fn next(r: *const Ranges, i: usize) ?usize {
        for (r.list.items) |g| if (g[1] > i) return @max(g[0], i);
        return null;
    }

    fn set(r: *Ranges, from: usize, to: usize, on: bool) void {
        if (from >= to) return;
        var out: std.ArrayListUnmanaged([2]usize) = .empty;
        // the parts outside from..to kept (those before it first),
        // from..to put after the ones before it:
        var before: usize = 0;
        for (r.list.items) |g| {
            if (g[0] < from) {
                out.append(a, .{ g[0], @min(g[1], from) }) catch {};
                before = out.items.len;
            }
            if (g[1] > to) out.append(a, .{ @max(g[0], to), g[1] }) catch {};
        }
        if (on) out.insert(a, before, .{ from, to }) catch {};
        r.list.deinit(a);
        r.list = out;
        r.merge();
    }

    // Neighbors that touch become one
    fn merge(r: *Ranges) void {
        var k: usize = 0;
        for (r.list.items) |g| {
            if (g[0] >= g[1]) continue;
            if (k > 0 and r.list.items[k - 1][1] >= g[0]) {
                r.list.items[k - 1][1] = @max(r.list.items[k - 1][1], g[1]);
            } else {
                r.list.items[k] = g;
                k += 1;
            }
        }
        r.list.shrinkRetainingCapacity(k);
    }

    // Item i gone: the ones after it a place back
    fn remove(r: *Ranges, i: usize) void {
        for (r.list.items) |*g| {
            if (g[0] > i) g[0] -= 1;
            if (g[1] > i) g[1] -= 1;
        }
        r.merge();
    }

    fn clamp(r: *Ranges, n: usize) void {
        for (r.list.items) |*g| g[1] = @min(g[1], n);
        r.merge();
    }
};

const List = struct {
    cols: std.ArrayListUnmanaged(Column) = .empty,
    rows: std.ArrayListUnmanaged(Row) = .empty,
    top: usize = 0,
    anchor: usize = 0,
    images: [3]usize = .{ 0, 0, 0 }, // LVM_SETIMAGELIST's: normal, small, state
    ex: u32 = 0, // LVM_SETEXTENDEDLISTVIEWSTYLE's
    hot: ?usize = null, // the item under the mouse (hot tracking)
    hover: i32 = -1, // LVM_SETHOVERTIME's (-1: the default)
    // an item pressed (left or right button): a drag once the mouse
    // goes far enough (LVN_BEGINDRAG, LVN_BEGINRDRAG)
    press: ?struct { item: usize, x: i32, y: i32, right: bool } = null,
    hdr: HWND = 0, // the header (report view)
    // owner data: the count, the selection, and the focus
    count: usize = 0,
    sel: Ranges = .{},
    focus: ?usize = null,

    fn deinit(l: *List) void {
        for (l.cols.items) |c| a.free(c.text);
        l.cols.deinit(a);
        for (l.rows.items) |*r| r.free();
        l.rows.deinit(a);
        l.sel.list.deinit(a);
    }
};

fn mode(x: *const Wnd) u32 {
    return x.style & LVS_TYPEMASK;
}

fn ownerData(x: *const Wnd) bool {
    return x.style & LVS_OWNERDATA != 0;
}

fn itemCount(x: *const Wnd, l: *const List) usize {
    return if (ownerData(x)) l.count else l.rows.items.len;
}

fn stateOf(x: *const Wnd, l: *const List, i: usize) u32 {
    if (!ownerData(x)) return l.rows.items[i].state;
    var s: u32 = 0;
    if (l.sel.has(i)) s |= LVIS_SELECTED;
    if (l.focus == i) s |= LVIS_FOCUSED;
    return s;
}

fn paramOf(x: *const Wnd, l: *const List, i: usize) isize {
    return if (ownerData(x)) 0 else l.rows.items[i].param;
}

fn headerShown(x: *const Wnd) bool {
    return mode(x) == LVS_REPORT and x.style & LVS_NOCOLUMNHEADER == 0;
}

fn header(x: *const Wnd) i32 {
    return if (headerShown(x)) core.rowHeightOf(x) + core.scale().px(8) else 0;
}

// The frame (WS_BORDER, WS_EX_CLIENTEDGE) inside the client area
fn edgeW(x: *const Wnd) i32 {
    return if (x.style & w.WS_BORDER != 0 or x.ex & 0x200 != 0) core.scale().line(1) else 0;
}

// Report view: the columns start inside the frame, as the header
fn colLeft(x: *const Wnd) i32 {
    return edgeW(x);
}

fn lrow(x: *const Wnd) i32 {
    return core.rowHeightOf(x) + core.scale().px(2);
}

// List mode: a column's width
fn listColW(x: *Wnd, l: *List) i32 {
    const f = core.fontOf(x, core.theme.text_weight) orelse return core.scale().px(120);
    var m: i32 = core.scale().px(80);
    if (l.images[LVSIL_SMALL] != 0) m += iconSize(l, false) + core.scale().px(4);
    m += stateW(l);
    var buf: [512]u8 = undefined;
    // the first rows' (a long owner data list isn't asked whole):
    for (0..@min(itemCount(x, l), 2000)) |i| m = @max(m, f.measure(textOf(x, l, i, 0, &buf)));
    return m + core.scale().px(24);
}

fn rowsShown(x: *Wnd) usize {
    const h = x.clientRect().height() - header(x);
    return @intCast(@max(1, @divFloor(h, lrow(x))));
}

// THE HEADER: a SysHeader32 child at the top, its items the columns;
// its notifications go on to the parent

fn placeHeader(x: *Wnd, l: *List) void {
    if (l.hdr == 0) return;
    const e = edgeW(x);
    if (headerShown(x)) {
        _ = core.MoveWindow(l.hdr, e, e, x.clientRect().width() - 2 * e, header(x) - e, 1);
        _ = core.ShowWindow(l.hdr, w.SW_SHOW);
    } else _ = core.ShowWindow(l.hdr, w.SW_HIDE);
}

fn makeHeader(x: *Wnd, l: *List) void {
    var st: u32 = w.WS_CHILD | headers.HDS_FULLDRAG | headers.HDS_HOTTRACK;
    if (x.style & LVS_NOSORTHEADER == 0) st |= headers.HDS_BUTTONS;
    l.hdr = core.create(0, @intFromPtr("SysHeader32"), "", st, 0, 0, 0, 0, x.hwnd, 0, 0, 0, true);
    if (l.hdr != 0 and x.hfont != 0) _ = core.SendMessageW(l.hdr, w.WM_SETFONT, x.hfont, 0);
    placeHeader(x, l);
}

fn hdrSend(l: *List, msg: UINT, wp: WPARAM, item: *headers.HDITEM) LRESULT {
    if (l.hdr == 0) return 0;
    return core.SendMessageW(l.hdr, msg, wp, @bitCast(@intFromPtr(item)));
}

// Column width i from the header
fn syncWidth(l: *List, i: usize) void {
    if (l.hdr == 0 or i >= l.cols.items.len) return;
    var it: headers.HDITEM = .{ .mask = headers.HDI_WIDTH };
    if (hdrSend(l, headers.HDM_GETITEMW, i, &it) != 0) l.cols.items[i].width = it.cxy;
}

fn setWidth(x: *Wnd, l: *List, i: usize, width: i32) void {
    l.cols.items[i].width = width;
    var it: headers.HDITEM = .{ .mask = headers.HDI_WIDTH, .cxy = width };
    _ = hdrSend(l, headers.HDM_SETITEMW, i, &it);
    syncWidth(l, i);
    inval(x);
}

// A header notification: the list part, then the parent
fn fromHeader(x: *Wnd, l: *List, wp: WPARAM, lp: LPARAM) LRESULT {
    const nm: *const extern struct { hdr: NMHDR, iItem: i32 } = @ptrFromInt(@as(usize, @bitCast(lp)));
    const code: i32 = @bitCast(nm.hdr.code);
    const i: usize = @intCast(@max(0, nm.iItem));
    switch (code) {
        headers.HDN_ITEMCLICKW => notifyItem(x, LVN_COLUMNCLICK, -1, nm.iItem, 0, 0),
        headers.HDN_DIVIDERDBLCLICKW => if (i < l.cols.items.len) setWidth(x, l, i, autoWidth(x, l, i, false)),
        else => {},
    }
    if (core.wndOf(x.hwnd) == null) return 0;
    const r = if (x.parent) |p| core.send(p, WM_NOTIFY, wp, lp) else 0;
    if (code == headers.HDN_ITEMCHANGEDW or code == headers.HDN_ENDTRACKW) {
        syncWidth(l, i);
        inval(x);
    }
    return r;
}

// EXTENDED STYLES

fn activates(l: *const List) bool {
    return l.ex & (LVS_EX_ONECLICKACTIVATE | LVS_EX_TWOCLICKACTIVATE) != 0;
}

fn tracksHot(l: *const List) bool {
    return activates(l) or l.ex & LVS_EX_TRACKSELECT != 0;
}

fn checkIndex(st: u32) u32 {
    return (st & LVIS_STATEIMAGEMASK) >> 12;
}

// The state picture's room before the item's own (check boxes, or
// the state image list's)
fn stateW(l: *const List) i32 {
    const s = core.scale();
    if (l.ex & LVS_EX_CHECKBOXES != 0) return s.px(core.Win.check_size) + s.px(2);
    if (l.images[LVSIL_STATE] == 0) return 0;
    var cx: i32 = 0;
    var cy: i32 = 0;
    if (comctl()) |c| _ = c.ImageList_GetIconSize(l.images[LVSIL_STATE], &cx, &cy);
    return if (cx > 0) cx + s.px(2) else 0;
}

// Item i's state picture (client coordinates)
fn stateRect(x: *Wnd, l: *List, i: usize) ?Rect {
    if (stateW(l) == 0) return null;
    const ir = itemRect(x, l, i) orelse return null;
    const s = core.scale();
    const size = stateW(l) - s.px(2);
    if (mode(x) == LVS_ICON) return Rect.xywh(ir.left + s.px(2), ir.top + s.px(2), size, size);
    return Rect.xywh(ir.left + s.px(6), ir.top + @divFloor(ir.height() - size, 2), size, size);
}

// A check box as BUTTON's, or the state image list's picture
fn drawState(d: *Draw, x: *Wnd, l: *List, i: usize, box: Rect, clip: Rect) void {
    const th = core.themeOf(x);
    const s = d.s;
    const k = checkIndex(stateOf(x, l, i));
    if (l.ex & LVS_EX_CHECKBOXES == 0) {
        if (k > 0) drawClipped(d, clip, l.images[LVSIL_STATE], @intCast(k - 1), box.left, box.top);
        return;
    }
    if (ownerData(x)) return;
    const rad: f32 = @floatFromInt(s.px(3));
    d.canvas.fillRound(d.r(box), rad, th.face);
    d.canvas.frameRound(d.r(box), rad, @floatFromInt(s.line(1)), th.border);
    if (k != 2) return;
    const fx: f32 = @floatFromInt(box.left + d.ox);
    const fy: f32 = @floatFromInt(box.top + d.oy);
    const side: f32 = @floatFromInt(box.width());
    d.canvas.polyline(&.{
        .{ fx + side * 0.24, fy + side * 0.52 },
        .{ fx + side * 0.43, fy + side * 0.70 },
        .{ fx + side * 0.77, fy + side * 0.32 },
    }, @max(1.5, side * 0.14), th.text);
}

// Checked and unchecked swapped (LVN_ITEMCHANGED told)
fn toggleCheck(x: *Wnd, l: *List, i: usize, on: bool) void {
    setState(x, l, i, (if (on) @as(u32, 2) else 1) << 12, LVIS_STATEIMAGEMASK);
    inval(x);
}

// Report view without LVS_EX_FULLROWSELECT: the first column's cell
// stands for the item
fn rowPart(x: *Wnd, l: *List, ir: Rect) Rect {
    if (mode(x) != LVS_REPORT or l.ex & LVS_EX_FULLROWSELECT != 0 or l.cols.items.len == 0) return ir;
    var r = ir;
    r.right = @min(r.right, colLeft(x) + l.cols.items[0].width);
    return r;
}

fn setHot(x: *Wnd, l: *List, i: ?usize, px_: i32, py_: i32) void {
    if (i == l.hot) return;
    var nm: NMLISTVIEW = .{ .hdr = undefined, .iItem = if (i) |k| @intCast(k) else -1, .iSubItem = 0, .uNewState = 0, .uOldState = 0, .uChanged = 0, .ptAction = .{ .x = px_, .y = py_ }, .lParam = 0 };
    // the program's no:
    if (i != null and notifyCode(x, &nm.hdr, LVN_HOTTRACK) != 0) return;
    l.hot = i;
    x.track_leave = true;
    inval(x);
    if (i != null and l.ex & LVS_EX_TRACKSELECT != 0) {
        _ = core.SetTimer(x.hwnd, hover_timer, if (l.hover > 0) @intCast(l.hover) else 400, null);
    } else _ = core.KillTimer(x.hwnd, hover_timer);
}

// A new extended style: check boxes given to (or taken from) the items
fn setExStyle(x: *Wnd, l: *List, mask: u32, style: u32) u32 {
    const old = l.ex;
    const m = if (mask == 0) 0xFFFFFFFF else mask;
    l.ex = (old & ~m) | (style & m);
    const checks = l.ex & LVS_EX_CHECKBOXES != 0;
    if (checks != (old & LVS_EX_CHECKBOXES != 0)) {
        for (l.rows.items) |*r| {
            r.state &= ~LVIS_STATEIMAGEMASK;
            if (checks) r.state |= 1 << 12;
        }
    }
    if (!tracksHot(l)) {
        l.hot = null;
        _ = core.KillTimer(x.hwnd, hover_timer);
    }
    syncBar(x, l);
    inval(x);
    return old;
}

// THE ICON VIEWS: items in rows of cells, left to right, scrolled by
// rows (large icons: the picture over its name; small: beside it)

const Grid = struct { cw: i32, ch: i32, per: usize };

fn iconSize(l: *const List, large: bool) i32 {
    var cx: i32 = 0;
    var cy: i32 = 0;
    if (comctl()) |c| _ = c.ImageList_GetIconSize(l.images[if (large) LVSIL_NORMAL else LVSIL_SMALL], &cx, &cy);
    return if (cx > 0) cx else core.scale().px(if (large) 32 else 16);
}

fn grid(x: *Wnd, l: *List) ?Grid {
    const m = mode(x);
    if (m != LVS_ICON and m != LVS_SMALLICON) return null;
    const s = core.scale();
    const width = @max(1, x.clientRect().width());
    const g: Grid = if (m == LVS_ICON)
        .{ .cw = @max(s.px(84), iconSize(l, true) + s.px(20)), .ch = iconSize(l, true) + s.px(46), .per = 1 }
    else
        .{ .cw = @min(listColW(x, l), s.px(240)), .ch = lrow(x), .per = 1 };
    return .{ .cw = g.cw, .ch = g.ch, .per = @intCast(@max(1, @divFloor(width, g.cw))) };
}

// Rows of cells that fit
fn gridRows(x: *Wnd, g: Grid) usize {
    return @intCast(@max(1, @divFloor(x.clientRect().height(), g.ch)));
}

fn colsShown(x: *Wnd, l: *List) usize {
    return @intCast(@max(1, @divFloor(x.clientRect().width(), listColW(x, l))));
}

// The items that may be shown: from the top, as many as fit
fn shownRange(x: *Wnd, l: *List) [2]usize {
    const n = itemCount(x, l);
    const first = @min(l.top, n);
    const room: usize = if (grid(x, l)) |g|
        g.per * (gridRows(x, g) + 1)
    else if (mode(x) == LVS_REPORT)
        rowsShown(x) + 1
    else
        rowsShown(x) * (colsShown(x, l) + 1);
    return .{ first, @min(n, first + room) };
}

// Report view: the row of item i, shown or not
fn reportRow(x: *Wnd, l: *List, i: usize) Rect {
    const r = x.clientRect();
    const k = @as(i64, @intCast(i)) - @as(i64, @intCast(l.top));
    return Rect.xywh(r.left, r.top + header(x) + @as(i32, @intCast(std.math.clamp(k, -0x10000, 0x10000))) * lrow(x), r.width(), lrow(x));
}

// Where item i is (client coordinates), if shown
fn itemRect(x: *Wnd, l: *List, i: usize) ?Rect {
    const r = x.clientRect();
    if (grid(x, l)) |g| {
        const row = i / g.per;
        const first = l.top / g.per;
        if (row < first) return null;
        const y = r.top + @as(i32, @intCast(row - first)) * g.ch;
        if (y >= r.bottom) return null;
        return Rect.xywh(r.left + @as(i32, @intCast(i % g.per)) * g.cw, y, g.cw, g.ch);
    }
    const per = rowsShown(x);
    if (mode(x) == LVS_LIST or mode(x) == LVS_SMALLICON or mode(x) == 0) {
        const cw = listColW(x, l);
        const col = i / per;
        const first = l.top / per;
        if (col < first) return null;
        const xx = r.left + @as(i32, @intCast(col - first)) * cw;
        if (xx >= r.right) return null;
        return Rect.xywh(xx, r.top + @as(i32, @intCast(i % per)) * lrow(x), cw, lrow(x));
    }
    if (i < l.top or i >= l.top + per) return null;
    return reportRow(x, l, i);
}

fn listHit(x: *Wnd, l: *List, px_: i32, py_: i32) ?usize {
    const range = shownRange(x, l);
    for (range[0]..range[1]) |i| {
        if (itemRect(x, l, i)) |r| if (r.contains(px_, py_)) return i;
    }
    return null;
}

// REPORT VIEW PARTS: columns, cells, and item pieces

fn colX(x: *const Wnd, l: *const List, k: usize) i32 {
    var cx = colLeft(x);
    for (l.cols.items[0..@min(k, l.cols.items.len)]) |c| cx += c.width;
    return cx;
}

fn colAt(x: *const Wnd, l: *const List, px_: i32) ?usize {
    var cx = colLeft(x);
    for (l.cols.items, 0..) |c, i| {
        if (px_ >= cx and px_ < cx + c.width) return i;
        cx += c.width;
    }
    return null;
}

// Cell k in the row (k 0: with the icon and state picture)
fn cellRect(x: *const Wnd, l: *const List, row: Rect, k: usize) Rect {
    const left = colX(x, l, k);
    const width = if (k < l.cols.items.len) l.cols.items[k].width else 0;
    return .{ .left = left, .top = row.top, .right = left + width, .bottom = row.bottom };
}

// Pieces for LVM_GETITEMRECT and LVM_GETSUBITEMRECT (LVIR_*)
fn partRect(x: *Wnd, l: *List, i: usize, sub: usize, code: i32) ?Rect {
    if (mode(x) != LVS_REPORT) {
        const ir = itemRect(x, l, i) orelse return null;
        return ir;
    }
    const row = reportRow(x, l, i);
    const s = core.scale();
    const small = l.images[LVSIL_SMALL] != 0;
    const isz: i32 = if (small) iconSize(l, false) else 0;
    if (sub > 0) {
        if (sub >= l.cols.items.len) return null;
        const cell = cellRect(x, l, row, sub);
        return switch (code) {
            LVIR_ICON => .{ .left = cell.left, .top = cell.top, .right = cell.left, .bottom = cell.bottom },
            else => cell,
        };
    }
    var bounds = row;
    bounds.left = colLeft(x);
    bounds.right = colX(x, l, l.cols.items.len);
    const first = cellRect(x, l, row, 0);
    const icon_l = first.left + stateW(l) + (if (small) s.px(6) else 0);
    const icon = Rect{ .left = icon_l, .top = row.top, .right = icon_l + isz, .bottom = row.bottom };
    const label = Rect{ .left = if (small) icon.right + s.px(4) else icon.right, .top = row.top, .right = @max(icon.right, first.right), .bottom = row.bottom };
    return switch (code) {
        LVIR_ICON => icon,
        LVIR_LABEL => label,
        LVIR_SELECTBOUNDS => if (l.ex & LVS_EX_FULLROWSELECT != 0) bounds else .{ .left = icon.left, .top = row.top, .right = label.right, .bottom = row.bottom },
        else => bounds,
    };
}

// SELECTION AND FOCUS

fn notifyChanged(x: *Wnd, i: i32, new: u32, old: u32, param: isize) void {
    var nm: NMLISTVIEW = .{ .hdr = undefined, .iItem = i, .iSubItem = 0, .uNewState = new, .uOldState = old, .uChanged = LVIF_STATE, .ptAction = .{}, .lParam = param };
    _ = notifyCode(x, &nm.hdr, LVN_ITEMCHANGED);
}

fn setState(x: *Wnd, l: *List, i: usize, new: u32, mask: u32) void {
    const old = stateOf(x, l, i);
    const now = (old & ~mask) | (new & mask);
    if (now == old) return;
    if (ownerData(x)) {
        if ((now ^ old) & LVIS_SELECTED != 0) l.sel.set(i, i + 1, now & LVIS_SELECTED != 0);
        if ((now ^ old) & LVIS_FOCUSED != 0) l.focus = if (now & LVIS_FOCUSED != 0) i else null;
    } else l.rows.items[i].state = now;
    notifyChanged(x, @intCast(i), now, old, paramOf(x, l, i));
}

// All items selected or none (owner data: one notification, item -1)
fn selectAll(x: *Wnd, l: *List, on: bool) void {
    const n = itemCount(x, l);
    if (!ownerData(x)) {
        for (0..n) |k| setState(x, l, k, if (on) LVIS_SELECTED else 0, LVIS_SELECTED);
        return;
    }
    const had = l.sel.total();
    if ((on and had == n) or (!on and had == 0)) return;
    l.sel.list.clearRetainingCapacity();
    if (on) l.sel.set(0, n, true);
    notifyChanged(x, -1, if (on) LVIS_SELECTED else 0, if (on) 0 else LVIS_SELECTED, 0);
}

fn clickRow(x: *Wnd, l: *List, i: usize, ct: bool, sh: bool) void {
    const single = x.style & LVS_SINGLESEL != 0;
    const n = itemCount(x, l);
    if (focused(x, l)) |f| if (f != i) setState(x, l, f, 0, LVIS_FOCUSED);
    if (!single and sh) {
        const lo = @min(l.anchor, i);
        const hi = @max(l.anchor, i);
        if (ownerData(x)) {
            if (!ct) selectAll(x, l, false);
            l.sel.set(lo, hi + 1, true);
            var nm: NMLVODSTATECHANGE = .{ .hdr = undefined, .iFrom = @intCast(lo), .iTo = @intCast(hi), .uNewState = LVIS_SELECTED, .uOldState = 0 };
            _ = notifyCode(x, &nm.hdr, LVN_ODSTATECHANGED);
        } else for (0..n) |k| {
            const inside = k >= lo and k <= hi;
            if (!ct or inside) setState(x, l, k, if (inside) LVIS_SELECTED else 0, LVIS_SELECTED);
        }
    } else if (!single and ct) {
        setState(x, l, i, stateOf(x, l, i) ^ LVIS_SELECTED, LVIS_SELECTED);
        l.anchor = i;
    } else {
        if (ownerData(x)) {
            if (l.sel.total() != @intFromBool(l.sel.has(i))) selectAll(x, l, false);
        } else for (0..n) |k| {
            if (k != i) setState(x, l, k, 0, LVIS_SELECTED);
        }
        setState(x, l, i, LVIS_SELECTED, LVIS_SELECTED);
        l.anchor = i;
    }
    setState(x, l, i, LVIS_FOCUSED, LVIS_FOCUSED);
    ensureVisible(x, l, i);
    syncBar(x, l);
    inval(x);
}

fn ensureVisible(x: *Wnd, l: *List, i: usize) void {
    if (grid(x, l)) |g| {
        const row = i / g.per;
        const first = l.top / g.per;
        const shown = gridRows(x, g);
        if (row < first) l.top = row * g.per;
        if (row >= first + shown) l.top = (row + 1 - shown) * g.per;
        return;
    }
    const per = rowsShown(x);
    if (mode(x) == LVS_REPORT) {
        if (i < l.top) l.top = i;
        if (i >= l.top + per) l.top = i + 1 - per;
    } else {
        const cols_shown = colsShown(x, l);
        const col = i / per;
        const first = l.top / per;
        if (col < first) l.top = col * per;
        if (col >= first + cols_shown) l.top = (col + 1 - cols_shown) * per;
    }
}

// The window's bar as the list scrolls: rows (report), else columns
fn syncBar(x: *Wnd, l: *List) void {
    const n = itemCount(x, l);
    const per = rowsShown(x);
    var si: w.SCROLLINFO = .{ .cbSize = @sizeOf(w.SCROLLINFO), .fMask = 1 | 2 | 4, .nMin = 0, .nMax = 0, .nPage = 0, .nPos = 0, .nTrackPos = 0 };
    // the bar the view doesn't use: nothing to scroll:
    const none: w.SCROLLINFO = .{ .cbSize = @sizeOf(w.SCROLLINFO), .fMask = 1 | 2 | 4, .nMin = 0, .nMax = 0, .nPage = 1, .nPos = 0, .nTrackPos = 0 };
    if (grid(x, l)) |g| {
        const rows = (n + g.per - 1) / g.per;
        const shown = gridRows(x, g);
        l.top = @min(l.top / g.per, rows -| shown) * g.per;
        si.nMax = @as(i32, @intCast(rows)) - 1;
        si.nPage = @intCast(shown);
        si.nPos = @intCast(l.top / g.per);
        _ = scroll.SetScrollInfo(x.hwnd, scroll.SB_VERT, &si, 1);
        _ = scroll.SetScrollInfo(x.hwnd, scroll.SB_HORZ, &none, 1);
        return;
    }
    if (mode(x) == LVS_REPORT) {
        l.top = @min(l.top, n -| per);
        si.nMax = @as(i32, @intCast(n)) - 1;
        si.nPage = @intCast(per);
        si.nPos = @intCast(l.top);
        _ = scroll.SetScrollInfo(x.hwnd, scroll.SB_VERT, &si, 1);
        _ = scroll.SetScrollInfo(x.hwnd, scroll.SB_HORZ, &none, 1);
    } else {
        _ = scroll.SetScrollInfo(x.hwnd, scroll.SB_VERT, &none, 1);
        const cols = (n + per - 1) / per;
        si.nMax = @as(i32, @intCast(cols)) - 1;
        si.nPage = @intCast(colsShown(x, l));
        si.nPos = @intCast(l.top / per);
        _ = scroll.SetScrollInfo(x.hwnd, scroll.SB_HORZ, &si, 1);
    }
}

fn listScroll(x: *Wnd, l: *List, code: usize, track: i32) void {
    const n = itemCount(x, l);
    if (grid(x, l)) |g| {
        const rows = (n + g.per - 1) / g.per;
        const shown = gridRows(x, g);
        var row = l.top / g.per;
        switch (code) {
            0 => row -|= 1,
            1 => row += 1,
            2 => row -|= shown,
            3 => row += shown,
            5 => row = @intCast(@max(0, track)),
            6 => row = 0,
            7 => row = rows,
            else => return,
        }
        l.top = @min(row, rows -| shown) * g.per;
        syncBar(x, l);
        inval(x);
        return;
    }
    const per = rowsShown(x);
    const report = mode(x) == LVS_REPORT;
    // in rows (report) or columns:
    const unit: usize = if (report) 1 else per;
    const page: usize = if (report) per else per * colsShown(x, l);
    switch (code) {
        0 => l.top -|= unit,
        1 => l.top += unit,
        2 => l.top -|= page,
        3 => l.top += page,
        5 => l.top = @as(usize, @intCast(@max(0, track))) * unit,
        6 => l.top = 0,
        7 => l.top = n,
        else => return,
    }
    if (report) l.top = @min(l.top, n -| per) else l.top = @min(l.top, (n -| 1) / per * per);
    syncBar(x, l);
    inval(x);
}

fn focused(x: *const Wnd, l: *const List) ?usize {
    if (ownerData(x)) return l.focus;
    for (l.rows.items, 0..) |r, i| {
        if (r.state & LVIS_FOCUSED != 0) return i;
    }
    return null;
}

// CUSTOM DRAW (NM_CUSTOMDRAW): parent colors and font for the
// whole list, an item or (report view) a cell, or its own drawing

const NM_CUSTOMDRAW: i32 = -12;
const CDDS_PREPAINT: u32 = 0x1;
const CDDS_POSTPAINT: u32 = 0x2;
const CDDS_ITEM: u32 = 0x10000;
const CDDS_SUBITEM: u32 = 0x20000;
const CDRF_NEWFONT: LRESULT = 0x2;
const CDRF_SKIPDEFAULT: LRESULT = 0x4;
const CDRF_NOTIFYPOSTPAINT: LRESULT = 0x10;
const CDRF_NOTIFYITEMDRAW: LRESULT = 0x20;
const CDIS_SELECTED: u32 = 0x1;
const CDIS_FOCUS: u32 = 0x10;
const CDIS_HOT: u32 = 0x40;
const CLR_NONE: u32 = 0xFFFFFFFF;
const CLR_DEFAULT: u32 = 0xFF000000;

const NMCUSTOMDRAW = extern struct { hdr: NMHDR, dwDrawStage: u32, hdc: w.HDC, rc: w.RECT, dwItemSpec: usize, uItemState: u32, lItemlParam: isize };
const NMLVCUSTOMDRAW = extern struct {
    nmcd: NMCUSTOMDRAW,
    clrText: u32,
    clrTextBk: u32,
    iSubItem: i32 = 0,
    dwItemType: u32 = 0,
    clrFace: u32 = 0,
    iIconEffect: i32 = 0,
    iIconPhase: i32 = 0,
    iPartId: i32 = 0,
    iStateId: i32 = 0,
    rcText: w.RECT = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 },
    uAlign: u32 = 0,
};

// What the parent asked for an item or cell: its font and colors
const Look = struct {
    font: *gdi.Font,
    text: ?u32 = null,
    back: ?u32 = null,
    selected: bool,
    skip: bool = false,
    asked: LRESULT = 0,
};

const Custom = struct {
    dc: w.HDC,
    font: w.HANDLE, // the list font, selected before each question
    asked: LRESULT = 0,

    fn ask(cd: *const Custom, x: *Wnd, stage: u32, i: usize, sub: i32, r: Rect, st: u32, param: isize, look: *Look, dflt_text: u32, dflt_back: u32) void {
        _ = core.gdi_t.SelectObject(cd.dc, cd.font);
        var nm: NMLVCUSTOMDRAW = .{
            .nmcd = .{ .hdr = undefined, .dwDrawStage = stage, .hdc = cd.dc, .rc = r, .dwItemSpec = i, .uItemState = st, .lItemlParam = param },
            .clrText = w.colorref(dflt_text),
            .clrTextBk = w.colorref(dflt_back),
            .iSubItem = sub,
        };
        look.asked = notifyCode(x, &nm.nmcd.hdr, NM_CUSTOMDRAW);
        look.skip = look.asked & CDRF_SKIPDEFAULT != 0;
        if (look.asked & CDRF_NEWFONT != 0) {
            const hf = core.gdi_t.GetCurrentObject(cd.dc, 6); // OBJ_FONT
            if (core.fontOfHandle(hf, core.theme.text_weight)) |f| look.font = f;
        }
        look.selected = nm.nmcd.uItemState & CDIS_SELECTED != 0;
        if (nm.clrText != w.colorref(dflt_text) and nm.clrText != CLR_DEFAULT) look.text = rgbOf(nm.clrText);
        if (nm.clrTextBk != w.colorref(dflt_back) and nm.clrTextBk != CLR_NONE and nm.clrTextBk != CLR_DEFAULT) look.back = rgbOf(nm.clrTextBk);
    }

    fn post(cd: *const Custom, x: *Wnd, stage: u32, i: usize, r: Rect, param: isize) void {
        var nm: NMLVCUSTOMDRAW = .{
            .nmcd = .{ .hdr = undefined, .dwDrawStage = stage, .hdc = cd.dc, .rc = r, .dwItemSpec = i, .uItemState = 0, .lItemlParam = param },
            .clrText = 0,
            .clrTextBk = 0,
        };
        _ = notifyCode(x, &nm.nmcd.hdr, NM_CUSTOMDRAW);
    }
};

fn rgbOf(c: u32) u32 {
    return (c & 0xFF) << 16 | (c & 0xFF00) | (c >> 16 & 0xFF);
}

fn paintList(x: *Wnd, l: *List) void {
    var d: Draw = undefined;
    if (!core.beginDraw(x, &d)) return;
    defer core.endDraw(&d);
    const th = core.themeOf(x);
    const s = d.s;
    const r = x.clientRect();
    const hh = header(x);
    // under the header: the header child's:
    d.canvas.fill(d.r(.{ .left = r.left, .top = r.top + hh, .right = r.right, .bottom = r.bottom }), th.list);
    // WS_BORDER, WS_EX_CLIENTEDGE: a frame, over the rows (last):
    defer if (edgeW(x) > 0) d.canvas.frame(d.r(r), s.line(1), th.border);
    const f = core.fontOf(x, core.theme.text_weight) orelse return;
    const has_focus = core.focus == x;
    const dc = core.drawDc(x, &d);
    defer if (dc != 0) {
        _ = core.ReleaseDC(x.hwnd, dc);
    };
    const cd: Custom = .{ .dc = dc, .font = if (x.hfont != 0) x.hfont else core.gdi_t.GetStockObject(w.DEFAULT_GUI_FONT) };
    var whole: Look = .{ .font = f, .selected = false };
    if (dc != 0) cd.ask(x, CDDS_PREPAINT, 0, 0, r, 0, 0, &whole, th.text, th.list);
    if (whole.skip) return;
    const sw = stateW(l);
    const range = shownRange(x, l);
    for (range[0]..range[1]) |i| {
        const ir = itemRect(x, l, i) orelse continue;
        const st = stateOf(x, l, i);
        const param = paramOf(x, l, i);
        const hot = l.hot == i and tracksHot(l);
        const item_st = (if (st & LVIS_SELECTED != 0) CDIS_SELECTED else 0) | (if (st & LVIS_FOCUSED != 0 and has_focus) CDIS_FOCUS else 0) | (if (hot) CDIS_HOT else 0);
        var look: Look = .{ .font = f, .selected = st & LVIS_SELECTED != 0 };
        if (dc != 0 and whole.asked & CDRF_NOTIFYITEMDRAW != 0) {
            const br = if (mode(x) == LVS_REPORT) partRect(x, l, i, 0, LVIR_BOUNDS).? else ir;
            cd.ask(x, CDDS_ITEM | CDDS_PREPAINT, i, 0, br, item_st, param, &look, th.text, th.list);
            if (look.skip) continue;
        }
        const sel = look.selected;
        const show_sel = sel and (has_focus or x.style & LVS_SHOWSELALWAYS != 0);
        // hot items in the link color, underlined as asked:
        const under = activates(l) and l.ex & (if (hot) LVS_EX_UNDERLINEHOT else LVS_EX_UNDERLINECOLD) != 0;
        const ink = if (show_sel and has_focus) th.selection_text else if (hot and activates(l)) th.focus else look.text orelse th.text;
        const ink_sel = if (has_focus) th.selection_text else th.text;
        const part = rowPart(x, l, ir).inset(s.px(1));
        const rad: f32 = @floatFromInt(s.px(Theme.radius));
        if (!show_sel) if (look.back) |b| d.canvas.fill(d.r(rowPart(x, l, ir)), b);
        if (show_sel) {
            d.canvas.fillRound(d.r(part), rad, if (has_focus) th.selection else gdi.mix(th.list, th.text, 40));
        } else if (hot) d.canvas.fillRound(d.r(part), rad, gdi.mix(th.list, th.text, 20));
        if (st & LVIS_FOCUSED != 0 and has_focus and core.cues) d.canvas.frameRound(d.r(part), rad, @floatFromInt(s.line(1)), th.focus);
        if (stateRect(x, l, i)) |box| drawState(&d, x, l, i, box, if (mode(x) == LVS_REPORT and l.cols.items.len > 0) cellRect(x, l, ir, 0) else ir);
        const small = l.images[LVSIL_SMALL];
        const isz: i32 = if (small != 0) iconSize(l, false) else 0;
        if (mode(x) == LVS_REPORT) {
            for (l.cols.items, 0..) |c, k| {
                const full = cellRect(x, l, ir, k);
                var cr = full;
                cr.right = @min(cr.right, r.right);
                if (cr.left >= r.right) break;
                // a cell asked of the parent (CDRF_NOTIFYSUBITEMDRAW), its
                // default ink as drawn (later columns dimmed):
                var cell = look;
                if (dc != 0 and look.asked & CDRF_NOTIFYITEMDRAW != 0) {
                    cd.ask(x, CDDS_ITEM | CDDS_SUBITEM | CDDS_PREPAINT, i, @intCast(k), full, item_st, param, &cell, look.text orelse if (k == 0) th.text else th.text_dim, look.back orelse th.list);
                    if (cell.skip) continue;
                    if (cell.text == null) cell.text = look.text;
                    if (cell.back == null) cell.back = look.back;
                }
                if (!show_sel) if (cell.back) |b| d.canvas.fill(d.r(cr), b);
                if (k == 0) cr.left += sw;
                // the first column's picture, before its text:
                if (k == 0 and small != 0) {
                    drawClipped(&d, cr, small, imageOf(x, l, i), cr.left + s.px(6), ir.top + @divFloor(ir.height() - isz, 2));
                    cr.left += isz + s.px(4);
                }
                var tb: [512]u8 = undefined;
                const t = textOf(x, l, i, k, &tb);
                const cf = cell.font;
                const tw = cf.measure(t);
                const tx = switch (c.fmt & 3) {
                    LVCFMT_RIGHT => cr.right - s.px(6) - tw,
                    LVCFMT_CENTER => cr.left + @divFloor(cr.width() - tw, 2),
                    else => cr.left + s.px(6),
                };
                const lit = show_sel and (k == 0 or l.ex & LVS_EX_FULLROWSELECT != 0);
                const tink = if (lit) ink_sel else cell.text orelse if (k == 0) ink else th.text_dim;
                textMid(&d, cf, cr.inset(s.px(1)), tx, t, tink);
                if (k == 0 and under) underline(&d, cf, cr.inset(s.px(1)), tx, tw, tink);
            }
        } else if (mode(x) == LVS_ICON) {
            // the picture over its name, both centered:
            const big = l.images[LVSIL_NORMAL];
            const bsz = iconSize(l, true);
            drawClipped(&d, ir, big, imageOf(x, l, i), ir.left + @divFloor(ir.width() - bsz, 2), ir.top + s.px(4));
            var tb: [512]u8 = undefined;
            const t = textOf(x, l, i, 0, &tb);
            const lf = look.font;
            const tr = Rect{ .left = ir.left + s.px(2), .top = ir.top + bsz + s.px(8), .right = ir.right - s.px(2), .bottom = ir.bottom };
            const tw = @min(lf.measure(t), tr.width());
            d.text(lf, tr.left + @divFloor(tr.width() - tw, 2), tr.top + lf.ascent, t, ink, tr);
            if (under) d.canvas.fill(d.r(Rect.xywh(tr.left + @divFloor(tr.width() - tw, 2), tr.top + lf.ascent + s.line(1), tw, s.line(1))), ink);
        } else {
            var tl = ir.left + s.px(8) + sw;
            if (small != 0) {
                drawClipped(&d, ir, small, imageOf(x, l, i), ir.left + s.px(6) + sw, ir.top + @divFloor(ir.height() - isz, 2));
                tl += isz + s.px(4);
            }
            var tb: [512]u8 = undefined;
            const t = textOf(x, l, i, 0, &tb);
            textMid(&d, look.font, ir, tl, t, ink);
            if (under) underline(&d, look.font, ir, tl, @min(look.font.measure(t), ir.right - tl), ink);
        }
        if (dc != 0 and look.asked & CDRF_NOTIFYPOSTPAINT != 0) cd.post(x, CDDS_ITEM | CDDS_POSTPAINT, i, ir, param);
    }
    // LVS_EX_GRIDLINES: under every row's place and at the columns'
    // edges, down to the bottom:
    if (mode(x) == LVS_REPORT and l.ex & LVS_EX_GRIDLINES != 0) {
        const one = s.line(1);
        const top = r.top + hh;
        var y = top + lrow(x) - one;
        while (y < r.bottom) : (y += lrow(x)) d.canvas.fill(d.r(Rect.xywh(r.left, y, r.width(), one)), th.border);
        var cx = colLeft(x);
        for (l.cols.items) |c| {
            cx += c.width;
            if (cx > r.right) break;
            d.canvas.fill(d.r(Rect.xywh(cx - one, top, one, r.bottom - top)), th.border);
        }
    }
    if (dc != 0 and whole.asked & CDRF_NOTIFYPOSTPAINT != 0) cd.post(x, CDDS_POSTPAINT, 0, r, 0);
}

// A line under text at tx (as textMid placed it in r)
fn underline(d: *Draw, f: *gdi.Font, r: Rect, tx: i32, tw: i32, color: u32) void {
    const base = r.top + @divFloor(r.height() - (f.ascent + f.descent), 2) + f.ascent;
    const one = d.s.line(1);
    d.canvas.fill(d.r(Rect.xywh(tx, base + one, @max(0, tw), one).intersect(r)), color);
}

// A picture, within r only
fn drawClipped(d: *Draw, r: Rect, list: usize, i: i32, px_: i32, py_: i32) void {
    var sub = gdi.Region.init(a);
    defer sub.deinit();
    for (d.canvas.clips()) |c| sub.add(c.intersect(d.r(r))) catch {};
    const saved = d.canvas;
    d.canvas = gdi.Canvas.init(saved.surface, &sub);
    defer d.canvas = saved;
    drawImage(d, list, i, px_, py_);
}

fn notifyItem(x: *Wnd, code: i32, item: isize, sub: i32, px_: i32, py_: i32) void {
    // LVKF_ALT, LVKF_CONTROL, LVKF_SHIFT:
    const keys: u32 = @as(u32, @intFromBool(core.GetKeyState(0x12) < 0)) | @as(u32, @intFromBool(ctrl())) << 1 | @as(u32, @intFromBool(shift())) << 2;
    var nm: NMITEMACTIVATE = .{ .hdr = undefined, .iItem = @intCast(item), .iSubItem = sub, .uNewState = 0, .uOldState = 0, .uChanged = 0, .ptAction = .{ .x = px_, .y = py_ }, .lParam = 0, .uKeyFlags = keys };
    _ = notifyCode(x, &nm.hdr, code);
}

// PICTURES: from COMCTL.ZDL's image lists (the program's copy)

var comctl_t: ?*const zdos.comctl_api.Api = null;

pub fn comctl() ?*const zdos.comctl_api.Api {
    if (comctl_t == null) comctl_t = zdos.library(zdos.comctl_api.Api, "COMCTL") catch null;
    return comctl_t;
}

// Item i's picture: kept, or asked of the program
// (I_IMAGECALLBACK, owner data)
fn imageOf(x: *Wnd, l: *List, i: usize) i32 {
    if (!ownerData(x) and l.rows.items[i].image != I_IMAGECALLBACK) return l.rows.items[i].image;
    var nm: NMLVDISPINFO = .{ .hdr = undefined, .item = .{ .mask = LVIF_IMAGE, .iItem = @intCast(i), .iSubItem = 0, .state = 0, .stateMask = 0, .pszText = 0, .cchTextMax = 0, .iImage = 0, .lParam = paramOf(x, l, i) } };
    _ = notifyCode(x, &nm.hdr, LVN_GETDISPINFOW);
    return nm.item.iImage;
}

// Picture i of an image list at x, y (client coordinates): its pixels
// where its mask is black
pub fn drawImage(d: *Draw, list: usize, i: i32, px_: i32, py_: i32) void {
    if (list == 0 or i < 0) return;
    const c = comctl() orelse return;
    var info: zdos.comctl_api.IMAGEINFO = undefined;
    if (c.ImageList_GetImageInfo(list, i, &info) == 0) return;
    var pic: gdi.Surface = undefined;
    var msk: gdi.Surface = undefined;
    if (core.gdi_t.zdos_gdi_bitmap_surface(info.hbmImage, &pic) == 0) return;
    const masked = info.hbmMask != 0 and core.gdi_t.zdos_gdi_bitmap_surface(info.hbmMask, &msk) != 0;
    const src = info.rcImage;
    const at = d.r(Rect.xywh(px_, py_, src.width(), src.height()));
    for (d.canvas.clips()) |clip| {
        const area = at.intersect(clip).intersect(d.canvas.surface.bounds());
        if (area.isEmpty()) continue;
        var y = area.top;
        while (y < area.bottom) : (y += 1) {
            const dst = d.canvas.surface.row(y);
            const sy = src.top + (y - at.top);
            var xx = area.left;
            while (xx < area.right) : (xx += 1) {
                const sx = src.left + (xx - at.left);
                if (masked and msk.get(sx, sy) & 0xFFFFFF != 0) continue;
                dst[@intCast(xx)] = pic.get(sx, sy);
            }
        }
    }
}

const LVSCW_AUTOSIZE = -1;
const LVSCW_AUTOSIZE_USEHEADER = -2;

// LVSCW_AUTOSIZE: the widest text of the column (the first's
// with its picture; owner data: of the rows shown); USEHEADER: the
// header text too, and the last column fills the width left
fn autoWidth(x: *Wnd, l: *List, col: usize, use_header: bool) i32 {
    const s = core.scale();
    const f = core.fontOf(x, core.theme.text_weight) orelse return s.px(100);
    var widest: i32 = 0;
    const range: [2]usize = if (ownerData(x)) shownRange(x, l) else .{ 0, l.rows.items.len };
    for (range[0]..range[1]) |i| {
        var tb: [512]u8 = undefined;
        widest = @max(widest, f.measure(textOf(x, l, i, col, &tb)));
    }
    if (col == 0 and l.images[LVSIL_SMALL] != 0) widest += iconSize(l, false) + s.px(4);
    if (col == 0) widest += stateW(l);
    var wd = widest + s.px(16);
    if (use_header) {
        const fs = core.fonts() orelse return wd;
        const dim = fs.get(.{ .size = Theme.small_size, .weight = core.theme.text_weight }, s.dpi) catch f;
        wd = @max(wd, dim.measure(l.cols.items[col].text) + s.px(16));
        if (col + 1 == l.cols.items.len) {
            var used: i32 = 0;
            for (l.cols.items[0..col]) |c| used += c.width;
            wd = @max(wd, x.clientRect().width() - 2 * edgeW(x) - used);
        }
    }
    return wd;
}

// Text of item i in column sub: kept, or asked of the program
// (LVN_GETDISPINFOW, for LPSTR_TEXTCALLBACK and owner data lists)
fn textOf(x: *Wnd, l: *List, i: usize, sub: usize, buf: []u8) []const u8 {
    const own = ownerData(x);
    if (!own) {
        const row = &l.rows.items[i];
        const bit: u32 = if (sub < 32) @as(u32, 1) << @intCast(sub) else 0;
        if (row.callback & bit == 0 and row.given & bit != 0) return row.text(sub);
    }
    var wide: [260]u16 = undefined;
    wide[0] = 0;
    var nm: NMLVDISPINFO = .{ .hdr = undefined, .item = .{ .mask = LVIF_TEXT, .iItem = @intCast(i), .iSubItem = @intCast(sub), .state = 0, .stateMask = 0, .pszText = @intFromPtr(&wide), .cchTextMax = wide.len, .iImage = 0, .lParam = paramOf(x, l, i) } };
    _ = notifyCode(x, &nm.hdr, LVN_GETDISPINFOW);
    // the program's own string, or the buffer it filled:
    const p = nm.item.pszText;
    if (p == 0 or p == text_callback) return "";
    return w.fromWide(@ptrFromInt(p), -1, buf);
}

fn itemIn(x: *Wnd, l: *List, it: *const LVITEM, ansi: bool, insert: bool) LRESULT {
    // owner data: a place more (inserted), else only the state:
    if (ownerData(x)) {
        if (insert) {
            l.count += 1;
            return @intCast(l.count - 1);
        }
        if (it.iItem < 0 or it.iItem >= l.count) return 0;
        if (it.mask & LVIF_STATE != 0) setState(x, l, @intCast(it.iItem), it.state, it.stateMask);
        return 1;
    }
    var buf: [512]u8 = undefined;
    var i: usize = @intCast(@max(0, it.iItem));
    if (insert) {
        i = @min(i, l.rows.items.len);
        l.rows.insert(a, i, .{}) catch return -1;
    } else if (i >= l.rows.items.len) return 0;
    const row = &l.rows.items[i];
    if (it.mask & LVIF_TEXT != 0) {
        const sub: usize = @intCast(@max(0, if (insert) 0 else it.iSubItem));
        const cb = it.pszText == text_callback;
        if (sub < 32) {
            const bit = @as(u32, 1) << @intCast(sub);
            if (cb) row.callback |= bit else row.callback &= ~bit;
            row.given |= bit;
        }
        const t = if (cb or it.pszText == 0) "" else if (ansi) ansiIn(it.pszText) else wideIn(it.pszText, &buf);
        while (row.texts.items.len <= sub) row.texts.append(a, &.{}) catch return -1;
        a.free(row.texts.items[sub]);
        row.texts.items[sub] = a.dupe(u8, t) catch &.{};
    }
    if (it.mask & LVIF_PARAM != 0) row.param = it.lParam;
    if (it.mask & LVIF_IMAGE != 0) row.image = it.iImage;
    if (it.mask & LVIF_STATE != 0) row.state = (row.state & ~it.stateMask) | (it.state & it.stateMask);
    return if (insert) @intCast(i) else 1;
}

fn listProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    if (msg == w.WM_NCCREATE) return make(List, x);
    const l = state(List, x) orelse return core.DefWindowProcW(h, msg, wp, lp);
    const n = itemCount(x, l);
    switch (msg) {
        w.WM_NCDESTROY => drop(List, x),
        w.WM_CREATE => makeHeader(x, l),
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => paintList(x, l),
        w.WM_SETFOCUS, w.WM_KILLFOCUS => inval(x),
        w.WM_SIZE => {
            placeHeader(x, l);
            syncBar(x, l);
            inval(x);
        },
        w.WM_SETFONT => {
            if (l.hdr != 0) _ = core.SendMessageW(l.hdr, msg, wp, lp);
            _ = core.DefWindowProcW(h, msg, wp, lp);
            placeHeader(x, l);
            syncBar(x, l);
            inval(x);
        },
        WM_NOTIFY => if (lp != 0 and l.hdr != 0 and @as(*const NMHDR, @ptrFromInt(@as(usize, @bitCast(lp)))).hwndFrom == l.hdr) {
            return fromHeader(x, l, wp, lp);
        } else return core.DefWindowProcW(h, msg, wp, lp),
        scroll.WM_VSCROLL, scroll.WM_HSCROLL => {
            var si: w.SCROLLINFO = .{ .cbSize = @sizeOf(w.SCROLLINFO), .fMask = 0x10, .nMin = 0, .nMax = 0, .nPage = 0, .nPos = 0, .nTrackPos = 0 };
            _ = scroll.GetScrollInfo(h, if (msg == scroll.WM_VSCROLL) scroll.SB_VERT else scroll.SB_HORZ, &si);
            listScroll(x, l, wp & 0xFFFF, si.nTrackPos);
        },
        w.WM_GETDLGCODE => return w.DLGC_WANTARROWS | w.DLGC_WANTCHARS,
        w.WM_LBUTTONDOWN, w.WM_LBUTTONDBLCLK, w.WM_RBUTTONDOWN => {
            _ = core.SetFocus(h);
            core.cues = false;
            if (my(lp) < header(x)) return 0;
            var hit = listHit(x, l, mx(lp), my(lp));
            // without full row selection: only the first column's part:
            if (hit) |i| if (!rowPart(x, l, itemRect(x, l, i).?).contains(mx(lp), my(lp))) {
                hit = null;
            };
            const code: i32 = if (msg == w.WM_LBUTTONDBLCLK) NM_DBLCLK else if (msg == w.WM_RBUTTONDOWN) -5 else NM_CLICK;
            const sub: i32 = if (hit != null and mode(x) == LVS_REPORT) (if (colAt(x, l, mx(lp))) |c| @intCast(c) else 0) else 0;
            // a click on the check box: it toggles, the selection stays:
            if (hit) |i| if (msg != w.WM_RBUTTONDOWN and l.ex & LVS_EX_CHECKBOXES != 0 and !ownerData(x)) if (stateRect(x, l, i)) |b| if (b.inset(-core.scale().px(2)).contains(mx(lp), my(lp))) {
                toggleCheck(x, l, i, checkIndex(stateOf(x, l, i)) != 2);
                notifyItem(x, code, @intCast(i), 0, mx(lp), my(lp));
                return 0;
            };
            const was_sel = if (hit) |i| stateOf(x, l, i) & LVIS_SELECTED != 0 else false;
            l.press = if (hit != null and msg != w.WM_LBUTTONDBLCLK) .{ .item = hit.?, .x = mx(lp), .y = my(lp), .right = msg == w.WM_RBUTTONDOWN } else null;
            if (hit) |i| {
                if (msg != w.WM_RBUTTONDOWN or stateOf(x, l, i) & LVIS_SELECTED == 0) clickRow(x, l, i, ctrl(), shift());
            } else if (!ctrl() and msg != w.WM_RBUTTONDOWN) {
                selectAll(x, l, false);
                inval(x);
            }
            const item: isize = if (hit) |i| @intCast(i) else -1;
            notifyItem(x, code, item, sub, mx(lp), my(lp));
            // activated by a double click, else (one click, or a click
            // on the selected item) as the extended style says:
            const plain = !ctrl() and !shift();
            const act = hit != null and switch (msg) {
                w.WM_LBUTTONDBLCLK => l.ex & LVS_EX_ONECLICKACTIVATE == 0,
                w.WM_LBUTTONDOWN => plain and (l.ex & LVS_EX_ONECLICKACTIVATE != 0 or (l.ex & LVS_EX_TWOCLICKACTIVATE != 0 and was_sel)),
                else => false,
            };
            if (act) notifyItem(x, LVN_ITEMACTIVATE, item, sub, mx(lp), my(lp));
        },
        w.WM_LBUTTONUP, w.WM_RBUTTONUP => {
            l.press = null;
            if (msg == w.WM_RBUTTONUP) return core.DefWindowProcW(h, msg, wp, lp);
        },
        w.WM_MOUSEMOVE => {
            // an item pressed and the mouse gone past the drag distance
            // (SM_CXDRAG) with the button held: the program's drag:
            if (l.press) |pr| {
                // MK_RBUTTON, MK_LBUTTON:
                const held = wp & (if (pr.right) @as(usize, 2) else 1) != 0;
                if (!held) l.press = null else if (@abs(mx(lp) - pr.x) > 4 or @abs(my(lp) - pr.y) > 4) {
                    l.press = null;
                    if (pr.item < n) {
                        var nm: NMLISTVIEW = .{ .hdr = undefined, .iItem = @intCast(pr.item), .iSubItem = 0, .uNewState = 0, .uOldState = 0, .uChanged = 0, .ptAction = .{ .x = pr.x, .y = pr.y }, .lParam = paramOf(x, l, pr.item) };
                        _ = notifyCode(x, &nm.hdr, if (pr.right) LVN_BEGINRDRAG else LVN_BEGINDRAG);
                        return 0;
                    }
                }
            }
            if (tracksHot(l)) {
                var hot = if (my(lp) >= header(x)) listHit(x, l, mx(lp), my(lp)) else null;
                if (hot) |i| if (!rowPart(x, l, itemRect(x, l, i).?).contains(mx(lp), my(lp))) {
                    hot = null;
                };
                setHot(x, l, hot, mx(lp), my(lp));
            }
        },
        w.WM_MOUSELEAVE => {
            l.hot = null;
            _ = core.KillTimer(h, hover_timer);
            inval(x);
        },
        // hovered long enough (LVS_EX_TRACKSELECT): selected, the
        // view not scrolled:
        w.WM_TIMER => if (wp == hover_timer) {
            _ = core.KillTimer(h, hover_timer);
            const i = l.hot orelse return 0;
            if (i >= n or core.capture == x or ctrl() or shift()) return 0;
            const top = l.top;
            clickRow(x, l, i, false, false);
            l.top = top;
            syncBar(x, l);
        } else return core.DefWindowProcW(h, msg, wp, lp),
        w.WM_MOUSEWHEEL => {
            const delta: i16 = @bitCast(@as(u16, @truncate(wp >> 16)));
            const times: usize = if (mode(x) == LVS_REPORT) 3 else 1;
            for (0..times) |_| listScroll(x, l, if (delta > 0) 0 else 1, 0);
        },
        w.WM_KEYDOWN => {
            core.cues = true;
            var kd: NMLVKEYDOWN = .{ .hdr = undefined, .wVKey = @truncate(wp), .flags = 0 };
            _ = notifyCode(x, &kd.hdr, LVN_KEYDOWN);
            const cur = focused(x, l);
            const per = rowsShown(x);
            const g = grid(x, l);
            const per_row: usize = if (g) |gg| gg.per else 1;
            const to: ?usize = if (g) |gg| switch (wp) {
                // the icon views: up and down a row, left and right one:
                0x26 => if (cur) |c| c -| per_row else 0,
                0x28 => if (cur) |c| @min(c + per_row, n -| 1) else 0,
                0x25 => if (cur) |c| c -| 1 else 0,
                0x27 => if (cur) |c| @min(c + 1, n -| 1) else 0,
                0x21 => if (cur) |c| c -| per_row * gridRows(x, gg) else 0,
                0x22 => if (cur) |c| @min(c + per_row * gridRows(x, gg), n -| 1) else 0,
                0x24 => 0,
                0x23 => n -| 1,
                else => null,
            } else switch (wp) {
                0x26 => if (cur) |c| c -| 1 else 0,
                0x28 => if (cur) |c| @min(c + 1, n -| 1) else 0,
                // a column left, right (list mode):
                0x25 => if (mode(x) != LVS_REPORT) (if (cur) |c| c -| per else 0) else null,
                0x27 => if (mode(x) != LVS_REPORT) (if (cur) |c| @min(c + per, n -| 1) else 0) else null,
                0x21 => if (cur) |c| c -| per else 0,
                0x22 => if (cur) |c| @min(c + per, n -| 1) else 0,
                0x24 => 0,
                0x23 => n -| 1,
                else => null,
            };
            if (to) |i| if (n > 0) clickRow(x, l, i, false, shift());
            // Space: the check box of the focused item (and of the
            // other selected ones with it):
            if (wp == 0x20 and l.ex & LVS_EX_CHECKBOXES != 0 and !ownerData(x)) if (cur) |c| {
                const on = checkIndex(stateOf(x, l, c)) != 2;
                const all = stateOf(x, l, c) & LVIS_SELECTED != 0;
                for (0..n) |k| {
                    if (k == c or (all and stateOf(x, l, k) & LVIS_SELECTED != 0)) toggleCheck(x, l, k, on);
                }
            };
            if (wp == 0x0D) {
                notifyItem(x, NM_RETURN, if (cur) |c| @intCast(c) else -1, 0, 0, 0);
                if (cur) |c| notifyItem(x, LVN_ITEMACTIVATE, @intCast(c), 0, 0, 0);
            }
            if (wp == 'A' and ctrl() and x.style & LVS_SINGLESEL == 0) {
                selectAll(x, l, true);
                inval(x);
            }
        },
        LVM_INSERTCOLUMNW, LVM_INSERTCOLUMNA => {
            const c: *const LVCOLUMN = @ptrFromInt(@as(usize, @bitCast(lp)));
            var buf: [256]u8 = undefined;
            const t = if (c.mask & LVCF_TEXT != 0) (if (msg == LVM_INSERTCOLUMNA) ansiIn(c.pszText) else wideIn(c.pszText, &buf)) else "";
            const i = @min(wp, l.cols.items.len);
            const copy = a.dupe(u8, t) catch return -1;
            const col: Column = .{ .text = copy, .width = if (c.mask & LVCF_WIDTH != 0) c.cx else core.scale().px(100), .fmt = if (c.mask & LVCF_FMT != 0) c.fmt else 0 };
            l.cols.insert(a, i, col) catch return -1;
            var wide: [256]u16 = undefined;
            _ = w.toWide(copy, &wide);
            var it: headers.HDITEM = .{ .mask = headers.HDI_TEXT | headers.HDI_WIDTH | headers.HDI_FORMAT, .cxy = col.width, .pszText = @intFromPtr(&wide), .fmt = headers.HDF_STRING | (col.fmt & headers.HDF_JUSTIFYMASK) };
            _ = hdrSend(l, headers.HDM_INSERTITEMW, i, &it);
            inval(x);
            return @intCast(i);
        },
        LVM_SETCOLUMNWIDTH => {
            if (wp >= l.cols.items.len) return 0;
            // MAKELPARAM(cx, 0): the low word, signed (-1, -2: automatic):
            const want: i32 = @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp))))));
            setWidth(x, l, wp, switch (want) {
                LVSCW_AUTOSIZE, LVSCW_AUTOSIZE_USEHEADER => autoWidth(x, l, wp, want == LVSCW_AUTOSIZE_USEHEADER),
                else => @max(want, 0),
            });
            return 1;
        },
        LVM_GETCOLUMNWIDTH => return if (wp < l.cols.items.len) l.cols.items[wp].width else 0,
        LVM_INSERTITEMW, LVM_INSERTITEMA => {
            const r = itemIn(x, l, @ptrFromInt(@as(usize, @bitCast(lp))), msg == LVM_INSERTITEMA, true);
            // with check boxes: unchecked unless given:
            if (r >= 0 and l.ex & LVS_EX_CHECKBOXES != 0 and !ownerData(x)) {
                const row = &l.rows.items[@intCast(r)];
                if (row.state & LVIS_STATEIMAGEMASK == 0) row.state |= 1 << 12;
            }
            if (r >= 0) if (l.hot) |k| if (k >= r) {
                l.hot = null;
            };
            syncBar(x, l);
            inval(x);
            return r;
        },
        LVM_SETITEMW, LVM_SETITEMA => {
            const r = itemIn(x, l, @ptrFromInt(@as(usize, @bitCast(lp))), msg == LVM_SETITEMA, false);
            inval(x);
            return r;
        },
        LVM_SETITEMTEXTW, LVM_SETITEMTEXTA => {
            if (ownerData(x)) return 0;
            var it = @as(*const LVITEM, @ptrFromInt(@as(usize, @bitCast(lp)))).*;
            it.iItem = @intCast(wp);
            it.mask = LVIF_TEXT;
            const r = itemIn(x, l, &it, msg == LVM_SETITEMTEXTA, false);
            inval(x);
            return r;
        },
        LVM_GETITEMTEXTW, LVM_GETITEMTEXTA => {
            if (wp >= n) return 0;
            const it: *LVITEM = @ptrFromInt(@as(usize, @bitCast(lp)));
            var tb: [512]u8 = undefined;
            const t = textOf(x, l, wp, @intCast(@max(0, it.iSubItem)), &tb);
            textOut(t, it.pszText, it.cchTextMax, msg == LVM_GETITEMTEXTA);
            return @intCast(t.len);
        },
        LVM_GETITEMW, LVM_GETITEMA => {
            const it: *LVITEM = @ptrFromInt(@as(usize, @bitCast(lp)));
            if (it.iItem < 0 or it.iItem >= n) return 0;
            const i: usize = @intCast(it.iItem);
            var tb: [512]u8 = undefined;
            if (it.mask & LVIF_TEXT != 0) textOut(textOf(x, l, i, @intCast(@max(0, it.iSubItem)), &tb), it.pszText, it.cchTextMax, msg == LVM_GETITEMA);
            if (it.mask & LVIF_PARAM != 0) it.lParam = paramOf(x, l, i);
            if (it.mask & LVIF_STATE != 0) it.state = stateOf(x, l, i) & it.stateMask;
            return 1;
        },
        LVM_GETITEMCOUNT => return @intCast(n),
        // LVN_DELETEITEM first (programs free the item's lParam there)
        LVM_DELETEITEM => {
            if (wp >= n) return 0;
            var nm: NMLISTVIEW = .{ .hdr = undefined, .iItem = @intCast(wp), .iSubItem = 0, .uNewState = 0, .uOldState = 0, .uChanged = 0, .ptAction = .{}, .lParam = paramOf(x, l, wp) };
            _ = notifyCode(x, &nm.hdr, LVN_DELETEITEM);
            if (core.wndOf(x.hwnd) == null or wp >= itemCount(x, l)) return 1;
            if (ownerData(x)) {
                l.count -= 1;
                l.sel.remove(wp);
                if (l.focus) |f| l.focus = if (f == wp) null else if (f > wp) f - 1 else f;
            } else {
                var r = l.rows.orderedRemove(wp);
                r.free();
            }
            l.hot = null;
            syncBar(x, l);
            inval(x);
            return 1;
        },
        // LVN_DELETEALLITEMS, then LVN_DELETEITEM for each unless the
        // parent said no more (TRUE)
        LVM_DELETEALLITEMS => {
            var all: NMLISTVIEW = .{ .hdr = undefined, .iItem = -1, .iSubItem = 0, .uNewState = 0, .uOldState = 0, .uChanged = 0, .ptAction = .{}, .lParam = 0 };
            const quiet = notifyCode(x, &all.hdr, LVN_DELETEALLITEMS) != 0 or ownerData(x);
            if (!quiet) for (l.rows.items, 0..) |r, i| {
                var nm: NMLISTVIEW = .{ .hdr = undefined, .iItem = @intCast(i), .iSubItem = 0, .uNewState = 0, .uOldState = 0, .uChanged = 0, .ptAction = .{}, .lParam = r.param };
                _ = notifyCode(x, &nm.hdr, LVN_DELETEITEM);
            };
            for (l.rows.items) |*r| r.free();
            l.rows.clearRetainingCapacity();
            l.count = 0;
            l.sel.list.clearRetainingCapacity();
            l.focus = null;
            l.top = 0;
            l.hot = null;
            syncBar(x, l);
            inval(x);
            return 1;
        },
        LVM_SETITEMSTATE => {
            const it: *const LVITEM = @ptrFromInt(@as(usize, @bitCast(lp)));
            const i: isize = @bitCast(wp);
            if (i == -1) {
                if (ownerData(x)) {
                    if (it.stateMask & LVIS_SELECTED != 0) selectAll(x, l, it.state & LVIS_SELECTED != 0);
                    if (it.stateMask & LVIS_FOCUSED != 0 and it.state & LVIS_FOCUSED == 0) if (l.focus) |f| setState(x, l, f, 0, LVIS_FOCUSED);
                } else for (0..n) |k| setState(x, l, k, it.state, it.stateMask);
            } else if (i >= 0 and i < n) {
                // the focus is one item's:
                if (it.stateMask & it.state & LVIS_FOCUSED != 0) if (focused(x, l)) |f| if (f != i) setState(x, l, f, 0, LVIS_FOCUSED);
                setState(x, l, @intCast(i), it.state, it.stateMask);
            }
            inval(x);
            return 1;
        },
        LVM_GETITEMSTATE => return if (wp < n) @intCast(stateOf(x, l, wp) & @as(u32, @truncate(@as(usize, @bitCast(lp))))) else 0,
        LVM_GETNEXTITEM => {
            const from: isize = @bitCast(wp);
            const flags: u32 = @truncate(@as(usize, @bitCast(lp)));
            const start: usize = @intCast(@max(0, from + 1));
            if (ownerData(x)) {
                if (flags & LVNI_FOCUSED != 0) {
                    const f = l.focus orelse return -1;
                    return if (f >= start and (flags & LVNI_SELECTED == 0 or l.sel.has(f))) @intCast(f) else -1;
                }
                if (flags & LVNI_SELECTED != 0) return if (l.sel.next(start)) |k| (if (k < n) @intCast(k) else -1) else -1;
                return if (start < n) @intCast(start) else -1;
            }
            var i = start;
            while (i < n) : (i += 1) {
                const st_ = l.rows.items[i].state;
                if (flags & LVNI_SELECTED != 0 and st_ & LVIS_SELECTED == 0) continue;
                if (flags & LVNI_FOCUSED != 0 and st_ & LVIS_FOCUSED == 0) continue;
                return @intCast(i);
            }
            return -1;
        },
        // by lParam, else the item's text (any case; LVFI_PARTIAL: its
        // start), from the item after wp, round again with LVFI_WRAP;
        // owner data: the parent finds it (LVN_ODFINDITEM)
        LVM_FINDITEMW, LVM_FINDITEMA => {
            const fi: *align(1) const LVFINDINFO = @ptrFromInt(@as(usize, @bitCast(lp)));
            const start: usize = @intCast(@max(0, @as(isize, @bitCast(wp)) + 1));
            if (ownerData(x)) {
                var nm: NMLVFINDITEM = .{ .hdr = undefined, .iStart = @intCast(start), .lvfi = fi.* };
                return notifyCode(x, &nm.hdr, LVN_ODFINDITEMW);
            }
            var wb: [520]u8 = undefined;
            const want: []const u8 = if (fi.flags & LVFI_PARAM != 0 or fi.psz == 0) "" else if (msg == LVM_FINDITEMW) w.fromWide(@ptrFromInt(fi.psz), -1, &wb) else std.mem.span(@as([*:0]const u8, @ptrFromInt(fi.psz)));
            const partial = fi.flags & (LVFI_PARTIAL | LVFI_SUBSTRING) != 0;
            var k: usize = 0;
            while (k < n) : (k += 1) {
                var i = start + k;
                if (i >= n) {
                    if (fi.flags & LVFI_WRAP == 0) break;
                    i -= n;
                }
                if (fi.flags & LVFI_PARAM != 0) {
                    if (l.rows.items[i].param == fi.lParam) return @intCast(i);
                    continue;
                }
                var tb: [520]u8 = undefined;
                const t = textOf(x, l, i, 0, &tb);
                if (if (partial) std.ascii.startsWithIgnoreCase(t, want) else std.ascii.eqlIgnoreCase(t, want)) return @intCast(i);
            }
            return -1;
        },
        LVM_GETSELECTEDCOUNT => {
            if (ownerData(x)) return @intCast(l.sel.total());
            var c: isize = 0;
            for (l.rows.items) |r| c += @intFromBool(r.state & LVIS_SELECTED != 0);
            return c;
        },
        LVM_ENSUREVISIBLE => {
            if (wp < n) ensureVisible(x, l, wp);
            syncBar(x, l);
            inval(x);
            return 1;
        },
        LVM_GETTOPINDEX => return @intCast(l.top),
        LVM_SORTITEMS => {
            if (ownerData(x)) return 0;
            const cmp: PFNLVCOMPARE = @ptrFromInt(@as(usize, @bitCast(lp)));
            const sort_param: isize = @bitCast(wp);
            // insertion sort, stable, by the program's compare:
            var i: usize = 1;
            while (i < n) : (i += 1) {
                var k = i;
                while (k > 0 and cmp(l.rows.items[k - 1].param, l.rows.items[k].param, sort_param) > 0) : (k -= 1) {
                    std.mem.swap(Row, &l.rows.items[k - 1], &l.rows.items[k]);
                }
            }
            inval(x);
            return 1;
        },
        LVM_SETEXTENDEDLISTVIEWSTYLE => return @bitCast(@as(usize, setExStyle(x, l, @truncate(wp), @truncate(@as(usize, @bitCast(lp)))))),
        LVM_GETEXTENDEDLISTVIEWSTYLE => return @bitCast(@as(usize, l.ex)),
        LVM_GETHOTITEM => return if (l.hot) |i| @intCast(i) else -1,
        LVM_SETHOTITEM => {
            const old: LRESULT = if (l.hot) |i| @intCast(i) else -1;
            const i: isize = @bitCast(wp);
            l.hot = if (i >= 0 and i < n) @intCast(i) else null;
            inval(x);
            return old;
        },
        LVM_SETHOVERTIME => {
            const old = l.hover;
            l.hover = @truncate(lp);
            return old;
        },
        LVM_GETHOVERTIME => return l.hover,
        // owner data: that many items, no room kept for them; else
        // room (nothing to do):
        LVM_SETITEMCOUNT => {
            if (!ownerData(x)) return 1;
            l.count = wp;
            l.sel.clamp(wp);
            if (l.focus) |f| if (f >= wp) {
                l.focus = null;
            };
            l.anchor = @min(l.anchor, wp -| 1);
            l.hot = null;
            syncBar(x, l);
            inval(x);
            return 1;
        },
        LVM_SETIMAGELIST => {
            if (wp > 2) return 0;
            const old = l.images[wp];
            l.images[wp] = @bitCast(lp);
            syncBar(x, l);
            inval(x);
            return @bitCast(old);
        },
        // LVM_GETIMAGELIST:
        0x1002 => return if (wp <= 2) @bitCast(l.images[wp]) else 0,
        WM_STYLECHANGED => {
            // another view: from the top, laid out again:
            l.top = 0;
            placeHeader(x, l);
            syncBar(x, l);
            inval(x);
        },
        LVM_GETBKCOLOR => return @bitCast(@as(usize, w.colorref(core.themeOf(x).list))),
        // the part asked in rect.left (LVIR_*):
        LVM_GETITEMRECT => {
            if (wp >= n or lp == 0) return 0;
            const out: *w.RECT = @ptrFromInt(@as(usize, @bitCast(lp)));
            out.* = partRect(x, l, wp, 0, out.left) orelse return 0;
            return 1;
        },
        // the column in its top, the part in its left:
        LVM_GETSUBITEMRECT => {
            if (wp >= n or lp == 0) return 0;
            const out: *w.RECT = @ptrFromInt(@as(usize, @bitCast(lp)));
            if (out.top < 0) return 0;
            out.* = partRect(x, l, wp, @intCast(out.top), out.left) orelse return 0;
            return 1;
        },
        LVM_HITTEST, LVM_SUBITEMHITTEST => {
            if (lp == 0) return -1;
            const info: *LVHITTESTINFO = @ptrFromInt(@as(usize, @bitCast(lp)));
            const px_ = info.pt.x;
            const py_ = info.pt.y;
            const hit = if (py_ >= header(x)) listHit(x, l, px_, py_) else null;
            info.iItem = if (hit) |i| @intCast(i) else -1;
            if (msg == LVM_SUBITEMHITTEST) info.iSubItem = 0;
            const i = hit orelse {
                info.flags = LVHT_NOWHERE;
                return -1;
            };
            const sub = if (mode(x) == LVS_REPORT) colAt(x, l, px_) else 0;
            if (msg == LVM_SUBITEMHITTEST) {
                info.iSubItem = if (sub) |k| @intCast(k) else -1;
                if (sub == null) {
                    info.flags = LVHT_NOWHERE;
                    info.iItem = -1;
                    return -1;
                }
            }
            const on_box = if (stateRect(x, l, i)) |b| b.contains(px_, py_) else false;
            const on_icon = if (mode(x) == LVS_REPORT and (sub orelse 1) == 0) partRect(x, l, i, 0, LVIR_ICON).?.contains(px_, py_) else false;
            info.flags = if (on_box) LVHT_ONITEMSTATEICON else if (on_icon) LVHT_ONITEMICON else LVHT_ONITEMLABEL;
            return info.iItem;
        },
        // report and list views: none (FALSE); the icon views: the
        // place of the top row
        LVM_GETORIGIN => {
            if (lp == 0) return 0;
            const out: *w.POINT = @ptrFromInt(@as(usize, @bitCast(lp)));
            out.* = .{};
            const g = grid(x, l) orelse return 0;
            out.y = @as(i32, @intCast(l.top / g.per)) * g.ch;
            return 1;
        },
        LVM_SCROLL => {
            const dy: i32 = @truncate(lp);
            const rows = @divTrunc(dy, lrow(x));
            var k: i32 = 0;
            while (k < @abs(rows)) : (k += 1) listScroll(x, l, if (rows < 0) 0 else 1, 0);
            return 1;
        },
        LVM_REDRAWITEMS => {
            inval(x);
            return 1;
        },
        LVM_GETHEADER => return @bitCast(l.hdr),
        LVM_GETEDITCONTROL, LVM_EDITLABELW => return 0,
        LVM_DELETECOLUMN => {
            if (wp >= l.cols.items.len) return 0;
            const c = l.cols.orderedRemove(wp);
            a.free(c.text);
            if (l.hdr != 0) _ = core.SendMessageW(l.hdr, headers.HDM_DELETEITEM, wp, 0);
            inval(x);
            return 1;
        },
        LVM_GETCOUNTPERPAGE => return @intCast(rowsShown(x)),
        LVM_SETCOLUMNORDERARRAY => return 1,
        LVM_GETCOLUMNORDERARRAY => {
            if (lp == 0) return 0;
            const out: [*]i32 = @ptrFromInt(@as(usize, @bitCast(lp)));
            for (0..@min(wp, l.cols.items.len)) |i| out[i] = @intCast(i);
            return 1;
        },
        LVM_GETSELECTIONMARK => return if (n > 0) @intCast(l.anchor) else -1,
        LVM_SETSELECTIONMARK => {
            const old: LRESULT = if (n > 0) @intCast(l.anchor) else -1;
            const i: isize = lp;
            if (i >= 0 and i < n) l.anchor = @intCast(i);
            return old;
        },
        LVM_GETCOLUMNW => {
            if (wp >= l.cols.items.len or lp == 0) return 0;
            const c: *LVCOLUMN = @ptrFromInt(@as(usize, @bitCast(lp)));
            const col = l.cols.items[wp];
            if (c.mask & LVCF_WIDTH != 0) c.cx = col.width;
            if (c.mask & LVCF_FMT != 0) c.fmt = col.fmt;
            if (c.mask & LVCF_TEXT != 0) textOut(col.text, c.pszText, c.cchTextMax, false);
            return 1;
        },
        // the header item too, its other format bits kept:
        LVM_SETCOLUMNW => {
            if (wp >= l.cols.items.len or lp == 0) return 0;
            const c: *const LVCOLUMN = @ptrFromInt(@as(usize, @bitCast(lp)));
            const col = &l.cols.items[wp];
            var it: headers.HDITEM = .{ .mask = headers.HDI_FORMAT };
            if (hdrSend(l, headers.HDM_GETITEMW, wp, &it) == 0) it.fmt = headers.HDF_STRING;
            it.mask = 0;
            var wide: [256]u16 = undefined;
            if (c.mask & LVCF_WIDTH != 0) {
                col.width = c.cx;
                it.mask |= headers.HDI_WIDTH;
                it.cxy = c.cx;
            }
            if (c.mask & LVCF_FMT != 0) {
                col.fmt = c.fmt;
                it.mask |= headers.HDI_FORMAT;
                it.fmt = (it.fmt & ~@as(i32, headers.HDF_JUSTIFYMASK)) | (c.fmt & headers.HDF_JUSTIFYMASK);
            }
            if (c.mask & LVCF_TEXT != 0) {
                var buf: [256]u8 = undefined;
                const copy = a.dupe(u8, wideIn(c.pszText, &buf)) catch return 0;
                a.free(col.text);
                col.text = copy;
                _ = w.toWide(copy, &wide);
                it.mask |= headers.HDI_TEXT;
                it.pszText = @intFromPtr(&wide);
            }
            if (it.mask != 0) _ = hdrSend(l, headers.HDM_SETITEMW, wp, &it);
            syncWidth(l, wp);
            inval(x);
            return 1;
        },
        CCM_SETUNICODEFORMAT => return 1,
        else => return core.DefWindowProcW(h, msg, wp, lp),
    }
    return 0;
}
