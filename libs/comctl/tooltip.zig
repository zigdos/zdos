// TOOLTIPS (tooltips_class32): the program's tools (a window, or a
// rectangle of one) and their text: given, a resource string, or
// asked of the tool's window (TTN_GETDISPINFO). The mouse resting on
// a tool (seen through the tool window's messages: TTF_SUBCLASS, or
// the program's TTM_RELAYEVENT) shows the tip under the pointer after
// the initial delay, until the pointer leaves, a click, or the
// auto-pop delay ends it. Tracking tips (TTF_TRACK) go where the
// program puts them (TTM_TRACKPOSITION, TTM_TRACKACTIVATE). Drawn in
// the system's info colours (or the program's), wrapped at the
// maximum width (TTM_SETMAXTIPWIDTH); balloons as plain tips.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../comctl.zig");
const subclass = @import("subclass.zig");
const w = zdos.win32;
const cc = core.cc;
const a = core.a;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;
const U = w.WM_USER;

const TTM_ACTIVATE = U + 1;
const TTM_SETDELAYTIME = U + 3;
const TTM_ADDTOOLA = U + 4;
const TTM_DELTOOLA = U + 5;
const TTM_NEWTOOLRECTA = U + 6;
const TTM_RELAYEVENT = U + 7;
const TTM_GETTOOLINFOA = U + 8;
const TTM_SETTOOLINFOA = U + 9;
const TTM_HITTESTA = U + 10;
const TTM_GETTEXTA = U + 11;
const TTM_UPDATETIPTEXTA = U + 12;
const TTM_GETTOOLCOUNT = U + 13;
const TTM_ENUMTOOLSA = U + 14;
const TTM_GETCURRENTTOOLA = U + 15;
const TTM_WINDOWFROMPOINT = U + 16;
const TTM_TRACKACTIVATE = U + 17;
const TTM_TRACKPOSITION = U + 18;
const TTM_SETTIPBKCOLOR = U + 19;
const TTM_SETTIPTEXTCOLOR = U + 20;
const TTM_GETDELAYTIME = U + 21;
const TTM_GETTIPBKCOLOR = U + 22;
const TTM_GETTIPTEXTCOLOR = U + 23;
const TTM_SETMAXTIPWIDTH = U + 24;
const TTM_GETMAXTIPWIDTH = U + 25;
const TTM_SETMARGIN = U + 26;
const TTM_GETMARGIN = U + 27;
const TTM_POP = U + 28;
const TTM_UPDATE = U + 29;
const TTM_GETBUBBLESIZE = U + 30;
const TTM_ADJUSTRECT = U + 31;
const TTM_SETTITLEA = U + 32;
const TTM_SETTITLEW = U + 33;
const TTM_POPUP = U + 34;
const TTM_ADDTOOLW = U + 50;
const TTM_DELTOOLW = U + 51;
const TTM_NEWTOOLRECTW = U + 52;
const TTM_GETTOOLINFOW = U + 53;
const TTM_SETTOOLINFOW = U + 54;
const TTM_HITTESTW = U + 55;
const TTM_GETTEXTW = U + 56;
const TTM_UPDATETIPTEXTW = U + 57;
const TTM_ENUMTOOLSW = U + 58;
const TTM_GETCURRENTTOOLW = U + 59;

const TTF_IDISHWND: u32 = 0x0001;
const TTF_SUBCLASS: u32 = 0x0010;
const TTF_TRACK: u32 = 0x0020;
const TTF_ABSOLUTE: u32 = 0x0080;

const TTDT_AUTOMATIC = 0;
const TTDT_RESHOW = 1;
const TTDT_AUTOPOP = 2;
const TTDT_INITIAL = 3;

const TTN_FIRST: i32 = -520;
const TTN_GETDISPINFOW: i32 = TTN_FIRST - 10;
const TTN_SHOW: i32 = TTN_FIRST - 1;
const TTN_POP: i32 = TTN_FIRST - 2;
const WM_NOTIFY = 0x004E;
const text_callback: usize = std.math.maxInt(usize); // LPSTR_TEXTCALLBACK

const show_timer = 1;
const pop_timer = 2;

pub const TOOLINFOW = extern struct {
    cbSize: UINT,
    uFlags: UINT,
    hwnd: HWND,
    uId: usize,
    rect: w.RECT,
    hinst: w.HANDLE,
    lpszText: usize, // a string, LPSTR_TEXTCALLBACK, or a resource id
    lParam: LPARAM,
    lpReserved: usize,
};

const NMHDR = extern struct { hwndFrom: HWND, idFrom: usize, code: i32 };
const NMTTDISPINFOW = extern struct {
    hdr: NMHDR,
    lpszText: ?[*:0]u16,
    szText: [80]u16,
    hinst: w.HANDLE,
    uFlags: UINT,
    lParam: LPARAM,
};

const Tool = struct {
    flags: u32,
    hwnd: HWND,
    id: usize,
    rect: w.RECT,
    hinst: w.HANDLE,
    text: usize, // callback, a resource id, or 0 (own)
    own: std.ArrayListUnmanaged(u16) = .empty,
    lparam: LPARAM,

    fn window(t: *const Tool) HWND {
        return if (t.flags & TTF_IDISHWND != 0) t.id else t.hwnd;
    }
};

const Tip = struct {
    tools: std.ArrayListUnmanaged(Tool) = .empty,
    active: bool = true,
    hover: ?usize = null, // the tool under the pointer
    shown: ?usize = null,
    initial: u32 = 500,
    autopop: u32 = 5000,
    max_width: i32 = -1,
    track: w.POINT = .{ .x = 0, .y = 0 },
    bk: ?u32 = null,
    fg: ?u32 = null,
    margin: w.RECT = .{ .left = 4, .top = 2, .right = 4, .bottom = 2 },
    text: [1024]u16 = undefined,
    text_len: usize = 0,
    font: w.HANDLE = 0,
};

pub fn register() void {
    core.register("tooltips_class32", proc);
}

fn tipOf(h: HWND) ?*Tip {
    return core.state(Tip, h);
}

// THE TOOLS

fn find(t: *Tip, hwnd: HWND, id: usize) ?usize {
    for (t.tools.items, 0..) |tl, i| if (tl.hwnd == hwnd and tl.id == id) return i;
    return null;
}

fn setText(tl: *Tool, text: usize, hinst: w.HANDLE, wide: bool) void {
    tl.own.clearRetainingCapacity();
    tl.hinst = hinst;
    if (text == text_callback or (text != 0 and text < 0x10000)) {
        tl.text = text;
        return;
    }
    tl.text = 0;
    if (text == 0) return;
    if (wide) {
        const p: [*:0]const u16 = @ptrFromInt(text);
        tl.own.appendSlice(a, std.mem.span(p)) catch {};
    } else {
        const p: [*:0]const u8 = @ptrFromInt(text);
        for (std.mem.span(p)) |c| tl.own.append(a, c) catch {};
    }
}

fn watch(tip_h: HWND, tl: *const Tool) void {
    if (tl.flags & TTF_SUBCLASS == 0) return;
    _ = subclass.SetWindowSubclass(tl.window(), relayProc, tip_h, tip_h);
}

fn add(h: HWND, t: *Tip, ti: *const TOOLINFOW, wide: bool) LRESULT {
    var tl: Tool = .{ .flags = ti.uFlags, .hwnd = ti.hwnd, .id = ti.uId, .rect = ti.rect, .hinst = 0, .text = 0, .lparam = if (ti.cbSize >= @offsetOf(TOOLINFOW, "lpReserved")) ti.lParam else 0 };
    setText(&tl, ti.lpszText, ti.hinst, wide);
    t.tools.append(a, tl) catch return 0;
    watch(h, &t.tools.items[t.tools.items.len - 1]);
    return 1;
}

fn remove(h: HWND, t: *Tip, i: usize) void {
    if (t.shown == i or t.hover == i) hide(h, t);
    const tl = &t.tools.items[i];
    // another tool of this tooltip on the window: the subclass stays:
    var others = false;
    for (t.tools.items, 0..) |o, k| {
        if (k != i and o.flags & TTF_SUBCLASS != 0 and o.window() == tl.window()) others = true;
    }
    if (tl.flags & TTF_SUBCLASS != 0 and !others) _ = subclass.RemoveWindowSubclass(tl.window(), relayProc, h);
    tl.own.deinit(a);
    _ = t.tools.orderedRemove(i);
    t.hover = null;
    t.shown = null;
}

// The tool at a point of window src (its client coordinates)
fn toolAt(t: *Tip, src: HWND, x: i32, y: i32) ?usize {
    for (t.tools.items, 0..) |tl, i| {
        if (tl.flags & TTF_TRACK != 0) continue;
        if (tl.flags & TTF_IDISHWND != 0) {
            if (tl.id == src) return i;
        } else if (tl.hwnd == src and x >= tl.rect.left and x < tl.rect.right and y >= tl.rect.top and y < tl.rect.bottom) return i;
    }
    return null;
}

// A tool's text into t.text (asked for if a callback)
fn textOf(h: HWND, t: *Tip, i: usize) void {
    const tl = &t.tools.items[i];
    t.text_len = 0;
    var src: []const u16 = tl.own.items;
    var nm: NMTTDISPINFOW = std.mem.zeroes(NMTTDISPINFOW);
    if (tl.text == text_callback) {
        nm.hdr = .{ .hwndFrom = h, .idFrom = tl.id, .code = TTN_GETDISPINFOW };
        nm.uFlags = tl.flags;
        nm.lParam = tl.lparam;
        _ = core.user.SendMessageW(tl.hwnd, WM_NOTIFY, tl.id, @bitCast(@intFromPtr(&nm)));
        if (nm.lpszText) |p| {
            const v = @intFromPtr(p);
            if (v < 0x10000 and nm.hinst != 0) {
                const n = core.user.LoadStringW(nm.hinst, @intCast(v), &t.text, t.text.len);
                t.text_len = @intCast(@max(n, 0));
                return;
            }
            src = std.mem.span(p);
        } else src = std.mem.sliceTo(&nm.szText, 0);
    } else if (tl.text != 0) {
        const n = core.user.LoadStringW(tl.hinst, @intCast(tl.text), &t.text, t.text.len);
        t.text_len = @intCast(@max(n, 0));
        return;
    }
    const n = @min(src.len, t.text.len);
    @memcpy(t.text[0..n], src[0..n]);
    t.text_len = n;
}

// SHOWN AND HIDDEN

const SWP_NOSIZE = 0x0001;
const SWP_NOACTIVATE = 0x0010;
const SWP_SHOWWINDOW = 0x0040;
const HWND_TOPMOST: HWND = @bitCast(@as(isize, -1));

fn textFlags(t: *const Tip) UINT {
    const DT_NOPREFIX = 0x800;
    const DT_WORDBREAK = 0x10;
    return DT_NOPREFIX | (if (t.max_width > 0) @as(UINT, DT_WORDBREAK) else 0);
}

// The pointer still over tool i (its window's client coordinates)
fn stillOver(t: *Tip, i: usize) bool {
    const tl = t.tools.items[i];
    if (tl.flags & TTF_TRACK != 0) return true;
    var pt: w.POINT = undefined;
    _ = core.user.GetCursorPos(&pt);
    const win = tl.window();
    if (core.user.WindowFromPoint(pt) != win) return false;
    _ = core.user.ScreenToClient(win, &pt);
    return toolAt(t, win, pt.x, pt.y) == i;
}

fn show(h: HWND, t: *Tip, i: usize) void {
    // only for the tool under the pointer (programs ask the window
    // there about it, as on Windows):
    if (!stillOver(t, i)) {
        t.hover = null;
        return;
    }
    textOf(h, t, i);
    if (t.text_len == 0) return;
    const u = core.user;
    const g = core.gdi;
    // its size: the text's, and the margins:
    const dc = u.GetDC(h);
    const old = g.SelectObject(dc, if (t.font != 0) t.font else g.GetStockObject(17)); // DEFAULT_GUI_FONT
    var r: w.RECT = .{ .left = 0, .top = 0, .right = if (t.max_width > 0) t.max_width else 2000, .bottom = 0 };
    _ = g.zdos_gdi_draw_text_w(dc, &t.text, @intCast(t.text_len), &r, textFlags(t) | 0x400); // DT_CALCRECT
    _ = g.SelectObject(dc, old);
    _ = u.ReleaseDC(h, dc);
    const pad = 4;
    const cw = r.right + t.margin.left + t.margin.right + 2 * pad;
    const ch = r.bottom + t.margin.top + t.margin.bottom + pad;
    // where: tracking at its point, else below the pointer (clear
    // of all of it), above when no room:
    const tl = t.tools.items[i];
    // SM_CYCURSOR: the cell, the arrow at most four fifths of it:
    const below = @divTrunc(u.GetSystemMetrics(14) * 4, 5) + 2;
    var x: i32 = 0;
    var y: i32 = 0;
    var at_y: i32 = 0;
    if (tl.flags & TTF_TRACK != 0) {
        x = t.track.x;
        at_y = t.track.y;
        y = at_y + (if (tl.flags & TTF_ABSOLUTE == 0) below else 0);
    } else {
        var pt: w.POINT = undefined;
        _ = u.GetCursorPos(&pt);
        x = pt.x;
        at_y = pt.y;
        y = pt.y + below;
    }
    const sw = u.GetSystemMetrics(0);
    const sh = u.GetSystemMetrics(1);
    if (x + cw > sw) x = @max(0, sw - cw);
    if (y + ch > sh) y = @max(0, at_y - ch - 4);
    _ = u.SetWindowPos(h, HWND_TOPMOST, x, y, cw, ch, SWP_NOACTIVATE | SWP_SHOWWINDOW);
    _ = u.InvalidateRect(h, null, 1);
    t.shown = i;
    notify(h, &tl, TTN_SHOW);
    if (tl.flags & TTF_TRACK == 0) _ = u.SetTimer(h, pop_timer, t.autopop, null);
}

fn hide(h: HWND, t: *Tip) void {
    _ = core.user.KillTimer(h, show_timer);
    _ = core.user.KillTimer(h, pop_timer);
    if (t.shown) |i| {
        _ = core.user.ShowWindow(h, 0);
        t.shown = null;
        if (i < t.tools.items.len) notify(h, &t.tools.items[i], TTN_POP);
    }
}

fn notify(h: HWND, tl: *const Tool, code: i32) void {
    var nm: NMHDR = .{ .hwndFrom = h, .idFrom = tl.id, .code = code };
    _ = core.user.SendMessageW(tl.hwnd, WM_NOTIFY, tl.id, @bitCast(@intFromPtr(&nm)));
}

// THE MOUSE: a tool window's message (relayed or subclassed)
fn relay(h: HWND, t: *Tip, src: HWND, msg: UINT, lp: LPARAM) void {
    const x: i32 = @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp))))));
    const y: i32 = @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp)) >> 16))));
    switch (msg) {
        w.WM_MOUSEMOVE => {
            const at = toolAt(t, src, x, y);
            if (at == t.hover) return;
            hide(h, t);
            t.hover = at;
            if (at != null and t.active) {
                // to hear when the pointer leaves the window:
                var tme: w.TRACKMOUSEEVENT = .{ .cbSize = @sizeOf(w.TRACKMOUSEEVENT), .dwFlags = 2, .hwndTrack = src, .dwHoverTime = 0 };
                _ = core.user.TrackMouseEvent(&tme);
                _ = core.user.SetTimer(h, show_timer, t.initial, null);
            }
        },
        w.WM_LBUTTONDOWN, w.WM_RBUTTONDOWN, w.WM_MBUTTONDOWN, w.WM_MOUSEWHEEL, w.WM_MOUSELEAVE, w.WM_KEYDOWN => {
            hide(h, t);
            if (msg == w.WM_MOUSELEAVE) t.hover = null;
        },
        else => {},
    }
}

fn relayProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM, _: usize, ref: usize) callconv(cc) LRESULT {
    switch (msg) {
        w.WM_MOUSEMOVE, w.WM_LBUTTONDOWN, w.WM_RBUTTONDOWN, w.WM_MBUTTONDOWN, w.WM_MOUSEWHEEL, w.WM_MOUSELEAVE, w.WM_KEYDOWN => {
            if (tipOf(ref)) |t| relay(ref, t, h, msg, lp);
        },
        else => {},
    }
    return subclass.DefSubclassProc(h, msg, wp, lp);
}

fn paint(h: HWND, t: *Tip) void {
    const u = core.user;
    const g = core.gdi;
    var ps: w.PAINTSTRUCT = undefined;
    const dc = u.BeginPaint(h, &ps);
    defer _ = u.EndPaint(h, &ps);
    var r: w.RECT = undefined;
    _ = u.GetClientRect(h, &r);
    // COLOR_INFOBK:
    const bg = g.CreateSolidBrush(t.bk orelse g.zdos_gdi_sys_color(24));
    _ = g.zdos_gdi_fill_rect(dc, &r, bg);
    _ = g.DeleteObject(bg);
    _ = g.zdos_gdi_frame_rect(dc, &r, g.zdos_gdi_sys_color_brush(10)); // COLOR_ACTIVEBORDER
    const old = g.SelectObject(dc, if (t.font != 0) t.font else g.GetStockObject(17));
    _ = g.SetBkMode(dc, 1);
    _ = g.SetTextColor(dc, t.fg orelse g.zdos_gdi_sys_color(23)); // COLOR_INFOTEXT
    var tr: w.RECT = .{ .left = r.left + 4 + t.margin.left, .top = r.top + 2 + t.margin.top, .right = r.right - 4 - t.margin.right, .bottom = r.bottom - t.margin.bottom };
    _ = g.zdos_gdi_draw_text_w(dc, &t.text, @intCast(t.text_len), &tr, textFlags(t));
    _ = g.SelectObject(dc, old);
}

fn toolInfo(lp: LPARAM) ?*TOOLINFOW {
    const p: usize = @bitCast(lp);
    return if (p == 0) null else @ptrFromInt(p);
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const u = core.user;
    if (msg == w.WM_NCCREATE) {
        if (core.make(Tip, h) == 0) return 0;
        return u.DefWindowProcW(h, msg, wp, lp);
    }
    const t = tipOf(h) orelse return u.DefWindowProcW(h, msg, wp, lp);
    switch (msg) {
        w.WM_NCDESTROY => {
            while (t.tools.items.len > 0) remove(h, t, t.tools.items.len - 1);
            t.tools.deinit(a);
            core.drop(Tip, h);
            return u.DefWindowProcW(h, msg, wp, lp);
        },
        w.WM_PAINT => {
            paint(h, t);
            return 0;
        },
        w.WM_ERASEBKGND => return 1,
        w.WM_NCHITTEST => return -1, // HTTRANSPARENT
        w.WM_MOUSEACTIVATE => return 3, // MA_NOACTIVATE
        w.WM_TIMER => {
            if (wp == show_timer) {
                _ = u.KillTimer(h, show_timer);
                if (t.hover) |i| if (t.active) show(h, t, i);
            } else if (wp == pop_timer) hide(h, t);
            return 0;
        },
        w.WM_SETFONT => {
            t.font = wp;
            return 0;
        },
        w.WM_GETFONT => return @bitCast(t.font),
        TTM_ACTIVATE => {
            t.active = wp != 0;
            if (!t.active) hide(h, t);
            return 0;
        },
        TTM_SETDELAYTIME => {
            const ms: u32 = @truncate(@as(usize, @bitCast(lp)) & 0xFFFF);
            switch (wp) {
                TTDT_INITIAL => t.initial = ms,
                TTDT_AUTOPOP => t.autopop = ms,
                TTDT_AUTOMATIC => {
                    t.initial = ms;
                    t.autopop = ms * 10;
                },
                else => {},
            }
            return 0;
        },
        TTM_GETDELAYTIME => return @intCast(switch (wp) {
            TTDT_AUTOPOP => t.autopop,
            TTDT_RESHOW => t.initial / 5,
            else => t.initial,
        }),
        TTM_ADDTOOLW, TTM_ADDTOOLA => return add(h, t, toolInfo(lp) orelse return 0, msg == TTM_ADDTOOLW),
        TTM_DELTOOLW, TTM_DELTOOLA => {
            const ti = toolInfo(lp) orelse return 0;
            if (find(t, ti.hwnd, ti.uId)) |i| remove(h, t, i);
            return 0;
        },
        TTM_NEWTOOLRECTW, TTM_NEWTOOLRECTA => {
            const ti = toolInfo(lp) orelse return 0;
            if (find(t, ti.hwnd, ti.uId)) |i| t.tools.items[i].rect = ti.rect;
            return 0;
        },
        TTM_UPDATETIPTEXTW, TTM_UPDATETIPTEXTA => {
            const ti = toolInfo(lp) orelse return 0;
            if (find(t, ti.hwnd, ti.uId)) |i| {
                setText(&t.tools.items[i], ti.lpszText, ti.hinst, msg == TTM_UPDATETIPTEXTW);
                if (t.shown == i) show(h, t, i);
            }
            return 0;
        },
        TTM_SETTOOLINFOW, TTM_SETTOOLINFOA => {
            const ti = toolInfo(lp) orelse return 0;
            if (find(t, ti.hwnd, ti.uId)) |i| {
                const tl = &t.tools.items[i];
                tl.flags = ti.uFlags;
                tl.rect = ti.rect;
                setText(tl, ti.lpszText, ti.hinst, msg == TTM_SETTOOLINFOW);
            }
            return 0;
        },
        TTM_GETTOOLINFOW, TTM_GETCURRENTTOOLW, TTM_ENUMTOOLSW => {
            const i: ?usize = switch (msg) {
                TTM_GETCURRENTTOOLW => t.shown,
                TTM_ENUMTOOLSW => if (wp < t.tools.items.len) wp else null,
                else => if (toolInfo(lp)) |ti| find(t, ti.hwnd, ti.uId) else null,
            };
            const k = i orelse return 0;
            if (toolInfo(lp)) |ti| {
                const tl = t.tools.items[k];
                ti.uFlags = tl.flags;
                ti.hwnd = tl.hwnd;
                ti.uId = tl.id;
                ti.rect = tl.rect;
                ti.hinst = tl.hinst;
                if (tl.text != 0) ti.lpszText = tl.text;
                if (ti.cbSize >= @offsetOf(TOOLINFOW, "lpReserved")) ti.lParam = tl.lparam;
            }
            return 1;
        },
        TTM_GETTEXTW => {
            const ti = toolInfo(lp) orelse return 0;
            const i = find(t, ti.hwnd, ti.uId) orelse return 0;
            textOf(h, t, i);
            if (ti.lpszText != 0 and ti.lpszText != text_callback) {
                const out: [*]u16 = @ptrFromInt(ti.lpszText);
                const n = @min(t.text_len, if (wp > 0) wp - 1 else 79);
                @memcpy(out[0..n], t.text[0..n]);
                out[n] = 0;
            }
            return 0;
        },
        TTM_GETTOOLCOUNT => return @intCast(t.tools.items.len),
        TTM_RELAYEVENT => {
            const m: *const w.MSG = @ptrFromInt(@as(usize, @bitCast(lp)));
            relay(h, t, m.hwnd, m.message, m.lParam);
            return 0;
        },
        TTM_HITTESTW, TTM_HITTESTA => return 0,
        TTM_WINDOWFROMPOINT => return 0,
        TTM_TRACKACTIVATE => {
            const ti = toolInfo(lp) orelse return 0;
            if (wp != 0) {
                if (find(t, ti.hwnd, ti.uId)) |i| show(h, t, i);
            } else hide(h, t);
            return 0;
        },
        TTM_TRACKPOSITION => {
            const p: usize = @bitCast(lp);
            t.track = .{ .x = @as(i16, @bitCast(@as(u16, @truncate(p)))), .y = @as(i16, @bitCast(@as(u16, @truncate(p >> 16)))) };
            if (t.shown) |i| if (t.tools.items[i].flags & TTF_TRACK != 0) show(h, t, i);
            return 0;
        },
        TTM_SETTIPBKCOLOR => {
            t.bk = @truncate(wp);
            return 0;
        },
        TTM_SETTIPTEXTCOLOR => {
            t.fg = @truncate(wp);
            return 0;
        },
        TTM_GETTIPBKCOLOR => return @intCast(t.bk orelse core.gdi.zdos_gdi_sys_color(24)),
        TTM_GETTIPTEXTCOLOR => return @intCast(t.fg orelse core.gdi.zdos_gdi_sys_color(23)),
        TTM_SETMAXTIPWIDTH => {
            const old = t.max_width;
            t.max_width = @truncate(lp);
            return old;
        },
        TTM_GETMAXTIPWIDTH => return t.max_width,
        TTM_SETMARGIN => {
            if (toolInfo(lp)) |_| t.margin = @as(*const w.RECT, @ptrFromInt(@as(usize, @bitCast(lp)))).*;
            return 0;
        },
        TTM_GETMARGIN => {
            if (toolInfo(lp)) |_| @as(*w.RECT, @ptrFromInt(@as(usize, @bitCast(lp)))).* = t.margin;
            return 0;
        },
        TTM_POP => {
            hide(h, t);
            return 0;
        },
        TTM_POPUP => {
            if (t.hover orelse (if (t.tools.items.len > 0) @as(?usize, 0) else null)) |i| show(h, t, i);
            return 0;
        },
        TTM_UPDATE => {
            if (t.shown) |i| show(h, t, i);
            return 0;
        },
        TTM_SETTITLEW, TTM_SETTITLEA, TTM_ADJUSTRECT, TTM_GETBUBBLESIZE => return 0,
        else => return u.DefWindowProcW(h, msg, wp, lp),
    }
}
