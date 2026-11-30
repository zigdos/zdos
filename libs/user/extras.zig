// MORE OF USER32: OEM text, messages between threads (one thread's
// queue here), DrawState and ScrollDC, menu and help details kept,
// and Windows' answers for what ZDOS has none of: device and power
// notifications, touch, WinEvent hooks, an IME.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../user.zig");
const menus = @import("menus.zig");
const wins = @import("wins.zig");
const icons = @import("icons.zig");
const w = zdos.win32;
const gdi = zdos.gdi;
const cc = w.cc;
const HWND = w.HWND;
const HDC = w.HDC;
const HANDLE = w.HANDLE;
const BOOL = w.BOOL;
const UINT = w.UINT;
const DWORD = w.DWORD;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;
const COLORREF = w.COLORREF;
const a = core.a;

// OEM TEXT: code page 437 (DOS's, the console's) to and from "ANSI"
// (UTF-8 here) and UTF-16. ANSI being UTF-8, OEM text grows: what
// does not fit the source's length is cut (Windows' destination is
// as long as the source), the rest of a buffer NUL

// Unicode of the bytes 0x80-0xFF (src/drivers/cp437.zig's)
const oem_high = [128]u16{
    0x00C7, 0x00FC, 0x00E9, 0x00E2, 0x00E4, 0x00E0, 0x00E5, 0x00E7,
    0x00EA, 0x00EB, 0x00E8, 0x00EF, 0x00EE, 0x00EC, 0x00C4, 0x00C5,
    0x00C9, 0x00E6, 0x00C6, 0x00F4, 0x00F6, 0x00F2, 0x00FB, 0x00F9,
    0x00FF, 0x00D6, 0x00DC, 0x00A2, 0x00A3, 0x00A5, 0x20A7, 0x0192,
    0x00E1, 0x00ED, 0x00F3, 0x00FA, 0x00F1, 0x00D1, 0x00AA, 0x00BA,
    0x00BF, 0x2310, 0x00AC, 0x00BD, 0x00BC, 0x00A1, 0x00AB, 0x00BB,
    0x2591, 0x2592, 0x2593, 0x2502, 0x2524, 0x2561, 0x2562, 0x2556,
    0x2555, 0x2563, 0x2551, 0x2557, 0x255D, 0x255C, 0x255B, 0x2510,
    0x2514, 0x2534, 0x252C, 0x251C, 0x2500, 0x253C, 0x255E, 0x255F,
    0x255A, 0x2554, 0x2569, 0x2566, 0x2560, 0x2550, 0x256C, 0x2567,
    0x2568, 0x2564, 0x2565, 0x2559, 0x2558, 0x2552, 0x2553, 0x256B,
    0x256A, 0x2518, 0x250C, 0x2588, 0x2584, 0x258C, 0x2590, 0x2580,
    0x03B1, 0x00DF, 0x0393, 0x03C0, 0x03A3, 0x03C3, 0x00B5, 0x03C4,
    0x03A6, 0x0398, 0x03A9, 0x03B4, 0x221E, 0x03C6, 0x03B5, 0x2229,
    0x2261, 0x00B1, 0x2265, 0x2264, 0x2320, 0x2321, 0x00F7, 0x2248,
    0x00B0, 0x2219, 0x00B7, 0x221A, 0x207F, 0x00B2, 0x25A0, 0x00A0,
};

fn oemToUnit(b: u8) u16 {
    return if (b < 0x80) b else oem_high[b - 0x80];
}

// '?': none in 437
fn unitToOem(u: u21) u8 {
    if (u < 0x80) return @intCast(u);
    for (oem_high, 0..) |v, i| if (v == u) return @intCast(0x80 + i);
    return '?';
}

// UTF-8 to OEM: never longer, so in place too
fn toOem(src: []const u8, dst: [*]u8) usize {
    var i: usize = 0;
    var n: usize = 0;
    while (i < src.len) {
        const len = std.unicode.utf8ByteSequenceLength(src[i]) catch {
            dst[n] = '?';
            n += 1;
            i += 1;
            continue;
        };
        const c: u21 = if (i + len > src.len) '?' else std.unicode.utf8Decode(src[i .. i + len]) catch '?';
        dst[n] = unitToOem(c);
        n += 1;
        i += if (i + len > src.len) 1 else len;
    }
    return n;
}

// OEM to UTF-8 within room bytes (whole characters); its length
fn fromOem(src: []const u8, dst: [*]u8, room: usize) usize {
    const tmp = a.alloc(u8, src.len * 3) catch return 0;
    defer a.free(tmp);
    var n: usize = 0;
    for (src) |b| {
        var e: [4]u8 = undefined;
        const k = std.unicode.utf8Encode(oemToUnit(b), &e) catch 1;
        if (n + k > room) break;
        @memcpy(tmp[n .. n + k], e[0..k]);
        n += k;
    }
    @memcpy(dst[0..n], tmp[0..n]);
    return n;
}

pub fn CharToOemA(src: ?[*:0]const u8, dst: ?[*]u8) callconv(cc) BOOL {
    const s = std.mem.span(src orelse return 0);
    const d = dst orelse return 0;
    d[toOem(s, d)] = 0;
    return 1;
}

pub fn CharToOemBuffA(src: ?[*]const u8, dst: ?[*]u8, len: DWORD) callconv(cc) BOOL {
    const s = (src orelse return 0)[0..len];
    const d = dst orelse return 0;
    const n = toOem(s, d);
    @memset(d[n..len], 0);
    return 1;
}

pub fn CharToOemW(src: ?[*:0]const u16, dst: ?[*]u8) callconv(cc) BOOL {
    const s = std.mem.span(src orelse return 0);
    const d = dst orelse return 0;
    for (s, 0..) |u, i| d[i] = unitToOem(u);
    d[s.len] = 0;
    return 1;
}

pub fn CharToOemBuffW(src: ?[*]const u16, dst: ?[*]u8, len: DWORD) callconv(cc) BOOL {
    const s = src orelse return 0;
    const d = dst orelse return 0;
    for (0..len) |i| d[i] = unitToOem(s[i]);
    return 1;
}

pub fn OemToCharA(src: ?[*:0]const u8, dst: ?[*]u8) callconv(cc) BOOL {
    const s = std.mem.span(src orelse return 0);
    const d = dst orelse return 0;
    d[fromOem(s, d, s.len)] = 0;
    return 1;
}

pub fn OemToCharBuffA(src: ?[*]const u8, dst: ?[*]u8, len: DWORD) callconv(cc) BOOL {
    const s = (src orelse return 0)[0..len];
    const d = dst orelse return 0;
    const n = fromOem(s, d, len);
    @memset(d[n..len], 0);
    return 1;
}

pub fn OemToCharW(src: ?[*:0]const u8, dst: ?[*]u16) callconv(cc) BOOL {
    const s = std.mem.span(src orelse return 0);
    const d = dst orelse return 0;
    // backwards, the same buffer may be both:
    var i = s.len;
    d[i] = 0;
    while (i > 0) {
        i -= 1;
        d[i] = oemToUnit(s[i]);
    }
    return 1;
}

pub fn OemToCharBuffW(src: ?[*]const u8, dst: ?[*]u16, len: DWORD) callconv(cc) BOOL {
    const s = src orelse return 0;
    const d = dst orelse return 0;
    var i: usize = len;
    while (i > 0) {
        i -= 1;
        d[i] = oemToUnit(s[i]);
    }
    return 1;
}

// MESSAGES BETWEEN THREADS: a program's windows share one thread's
// queue here, so no message is ever sent from another thread

var extra_info: LPARAM = 0;

pub fn GetMessageExtraInfo() callconv(cc) LPARAM {
    return extra_info;
}

pub fn SetMessageExtraInfo(v: LPARAM) callconv(cc) LPARAM {
    const old = extra_info;
    extra_info = v;
    return old;
}

pub fn InSendMessage() callconv(cc) BOOL {
    return 0;
}

pub fn InSendMessageEx(_: ?*anyopaque) callconv(cc) DWORD {
    return 0; // ISMEX_NOSEND
}

// FALSE: not answering another thread's message
pub fn ReplyMessage(_: LRESULT) callconv(cc) BOOL {
    return 0;
}

// TRUE: one input queue per program here already
pub fn AttachThreadInput(_: DWORD, _: DWORD, _: BOOL) callconv(cc) BOOL {
    return 1;
}

pub fn SendNotifyMessageA(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) BOOL {
    _ = core.SendMessageA(h, msg, wp, lp);
    return 1;
}

pub fn IsHungAppWindow(_: HWND) callconv(cc) BOOL {
    return 0;
}

// DRAWSTATE: text, an icon, a bitmap or the program's drawing, as it
// is, in one colour (DSS_MONO) or embossed (DSS_DISABLED); the last
// two drawn in a bitmap first, its marks then put down in colour

const DST_COMPLEX = 0;
const DST_TEXT = 1;
const DST_PREFIXTEXT = 2;
const DST_ICON = 3;
const DST_BITMAP = 4;
const DSS_UNION = 0x10;
const DSS_DISABLED = 0x20;
const DSS_MONO = 0x80;
const DSS_HIDEPREFIX = 0x200;
const DSS_PREFIXONLY = 0x400;
const DSS_RIGHT = 0x8000;
const OBJ_FONT = 6;
const OBJ_BITMAP = 7;
const SRCCOPY = 0x00CC0020;
const WHITENESS = 0x00FF0062;

const DrawStateProc = *const fn (HDC, LPARAM, WPARAM, i32, i32) callconv(cc) BOOL;
const LOGBRUSH = extern struct { lbStyle: UINT, lbColor: COLORREF, lbHatch: usize };
const BITMAP = extern struct { bmType: i32, bmWidth: i32, bmHeight: i32, bmWidthBytes: i32, bmPlanes: u16, bmBitsPixel: u16, bmBits: ?*anyopaque };

const What = struct {
    kind: UINT,
    flags: UINT,
    proc: ?DrawStateProc,
    data: LPARAM,
    wdata: WPARAM,
    text: []const u16 = &.{},
};

// It drawn at x, y, cx by cy
fn content(g: *const zdos.gdi_api.Api, dc: HDC, it: *const What, x: i32, y: i32, cx: i32, cy: i32) BOOL {
    switch (it.kind) {
        DST_TEXT, DST_PREFIXTEXT => {
            var f: UINT = 0x20 | 0x100; // DT_SINGLELINE, DT_NOCLIP
            if (it.kind == DST_TEXT) f |= 0x800; // DT_NOPREFIX
            if (it.flags & DSS_HIDEPREFIX != 0) f |= 0x100000;
            if (it.flags & DSS_PREFIXONLY != 0) f |= 0x200000;
            if (it.flags & DSS_RIGHT != 0) f |= 0x2; // DT_RIGHT
            var r: w.RECT = .{ .left = x, .top = y, .right = x + cx, .bottom = y + cy };
            if (it.text.len == 0) return 1;
            return @intFromBool(g.zdos_gdi_draw_text_w(dc, it.text.ptr, @intCast(it.text.len), &r, f) != 0);
        },
        DST_ICON => return icons.DrawIconEx(dc, x, y, @bitCast(it.data), cx, cy, 0, 0, 3),
        DST_BITMAP => {
            const mem = g.CreateCompatibleDC(dc);
            if (mem == 0) return 0;
            defer _ = g.DeleteDC(mem);
            const old = g.SelectObject(mem, @bitCast(it.data));
            defer _ = g.SelectObject(mem, old);
            return g.BitBlt(dc, x, y, cx, cy, mem, 0, 0, SRCCOPY);
        },
        DST_COMPLEX => {
            const p = it.proc orelse return 0;
            var was: w.POINT = .{};
            _ = g.OffsetViewportOrgEx(dc, x, y, &was);
            defer _ = g.SetViewportOrgEx(dc, was.x, was.y, null);
            return p(dc, it.data, it.wdata, cx, cy);
        },
        else => return 0,
    }
}

// The marks (pixels not white) of mem's bitmap in colour c (0xRRGGBB),
// the rest key; key: 0xFF00FF, or near if c is it
fn recolour(s: *gdi.Surface, c: u32, first: bool, key: u32) void {
    var y: i32 = 0;
    while (y < s.height) : (y += 1) {
        const row = s.row(y);
        for (row[0..@intCast(s.width)]) |*p| {
            const mark = if (first) p.* & 0xFFFFFF != 0xFFFFFF else p.* & 0xFFFFFF != key;
            p.* = if (mark) c else key;
        }
    }
}

fn drawState(dc: HDC, fore: HANDLE, proc: ?*const anyopaque, data: LPARAM, wdata: WPARAM, x: i32, y: i32, cx_: i32, cy_: i32, flags: UINT, ansi: bool) BOOL {
    const g = core.gdiTable() orelse return 0;
    var it: What = .{ .kind = flags & 0xF, .flags = flags, .proc = @ptrCast(@alignCast(proc)), .data = data, .wdata = wdata };
    var wide: [1024]u16 = undefined;
    if (it.kind == DST_TEXT or it.kind == DST_PREFIXTEXT) {
        if (data == 0) return 0;
        if (ansi) {
            const p: [*:0]const u8 = @ptrFromInt(@as(usize, @bitCast(data)));
            const s = if (wdata != 0) p[0..wdata] else std.mem.span(p);
            it.text = wide[0..w.toWide(s, &wide)];
        } else {
            const p: [*:0]const u16 = @ptrFromInt(@as(usize, @bitCast(data)));
            it.text = if (wdata != 0) p[0..wdata] else std.mem.span(p);
        }
    }
    // no size given, the content's own:
    var cx = cx_;
    var cy = cy_;
    if (cx == 0 or cy == 0) switch (it.kind) {
        DST_TEXT, DST_PREFIXTEXT => {
            var sz: w.SIZE = .{};
            if (it.text.len > 0) _ = g.GetTextExtentPoint32W(dc, it.text.ptr, @intCast(it.text.len), &sz);
            if (cx == 0) cx = sz.cx;
            if (cy == 0) cy = sz.cy;
        },
        DST_ICON => {
            if (cx == 0) cx = core.GetSystemMetrics(11); // SM_CXICON
            if (cy == 0) cy = core.GetSystemMetrics(12);
        },
        DST_BITMAP => {
            var bm: BITMAP = undefined;
            if (g.GetObjectW(@bitCast(data), @sizeOf(BITMAP), &bm) == 0) return 0;
            if (cx == 0) cx = bm.bmWidth;
            if (cy == 0) cy = @intCast(@abs(bm.bmHeight));
        },
        else => {},
    };
    if (flags & (DSS_DISABLED | DSS_MONO | DSS_UNION) == 0) return content(g, dc, &it, x, y, cx, cy);
    if (cx <= 0 or cy <= 0) return 1;
    // drawn black on white in a bitmap of its own:
    const mem = g.CreateCompatibleDC(dc);
    if (mem == 0) return 0;
    defer _ = g.DeleteDC(mem);
    const bmp = g.CreateCompatibleBitmap(dc, cx, cy);
    if (bmp == 0) return 0;
    defer _ = g.DeleteObject(bmp);
    const old = g.SelectObject(mem, bmp);
    defer _ = g.SelectObject(mem, old);
    const old_font = g.SelectObject(mem, g.GetCurrentObject(dc, OBJ_FONT));
    defer _ = g.SelectObject(mem, old_font);
    _ = g.PatBlt(mem, 0, 0, cx, cy, WHITENESS);
    _ = g.SetTextColor(mem, 0);
    _ = g.SetBkMode(mem, 1); // TRANSPARENT
    _ = content(g, mem, &it, 0, 0, cx, cy);
    var s: gdi.Surface = undefined;
    if (g.zdos_gdi_bitmap_surface(bmp, &s) == 0) return 0;
    const key_ref: COLORREF = 0xFF00FF;
    if (flags & DSS_MONO != 0) {
        var c = w.rgb(g.GetTextColor(dc));
        var lb: LOGBRUSH = undefined;
        if (fore != 0 and g.GetObjectW(fore, @sizeOf(LOGBRUSH), &lb) != 0) c = w.rgb(lb.lbColor);
        const key: u32 = if (c == 0xFF00FF) 0xFE00FE else 0xFF00FF;
        recolour(&s, c, true, key);
        return g.TransparentBlt(dc, x, y, cx, cy, mem, 0, 0, cx, cy, if (key == 0xFF00FF) key_ref else 0xFE00FE);
    }
    // embossed: the light colour a pixel down and right, then the
    // shadow on top:
    const light = g.zdos_gdi_sys_color(20) & 0xFFFFFF; // COLOR_3DHILIGHT
    const shadow = g.zdos_gdi_sys_color(16) & 0xFFFFFF; // COLOR_3DSHADOW
    const key: u32 = if (light == 0xFF00FF or shadow == 0xFF00FF) 0xFE00FE else 0xFF00FF;
    const kref: COLORREF = key;
    recolour(&s, w.rgb(light), true, key);
    _ = g.TransparentBlt(dc, x + 1, y + 1, cx, cy, mem, 0, 0, cx, cy, kref);
    recolour(&s, w.rgb(shadow), false, key);
    return g.TransparentBlt(dc, x, y, cx, cy, mem, 0, 0, cx, cy, kref);
}

pub fn DrawStateW(dc: HDC, fore: HANDLE, proc: ?*const anyopaque, data: LPARAM, wdata: WPARAM, x: i32, y: i32, cx: i32, cy: i32, flags: UINT) callconv(cc) BOOL {
    return drawState(dc, fore, proc, data, wdata, x, y, cx, cy, flags, false);
}

pub fn DrawStateA(dc: HDC, fore: HANDLE, proc: ?*const anyopaque, data: LPARAM, wdata: WPARAM, x: i32, y: i32, cx: i32, cy: i32, flags: UINT) callconv(cc) BOOL {
    return drawState(dc, fore, proc, data, wdata, x, y, cx, cy, flags, true);
}

// SCROLLDC: the DC's scroll rectangle moved by dx, dy within clip
// (GDI's BitBlt in the same picture); the part left behind out

const RGN_DIFF = 4;

pub fn ScrollDC(dc: HDC, dx: i32, dy: i32, scroll: ?*const w.RECT, clip: ?*const w.RECT, update_rgn: HANDLE, update: ?*w.RECT) callconv(cc) BOOL {
    const g = core.gdiTable() orelse return 0;
    var box: w.RECT = .{};
    if (g.GetClipBox(dc, &box) == 0) return 0;
    const src = if (scroll) |r| r.* else box;
    const cl = if (clip) |r| r.* else box;
    const from = src.intersect(cl);
    const to = from.offset(dx, dy).intersect(cl);
    if (!to.isEmpty()) _ = g.BitBlt(dc, to.left, to.top, to.width(), to.height(), dc, to.left - dx, to.top - dy, SRCCOPY);
    // what the move uncovered, from without to:
    const left = g.CreateRectRgn(from.left, from.top, from.right, from.bottom);
    if (left == 0) return 1;
    defer _ = g.DeleteObject(left);
    const moved = g.CreateRectRgn(to.left, to.top, to.right, to.bottom);
    if (moved != 0) {
        _ = g.CombineRgn(left, left, moved, RGN_DIFF);
        _ = g.DeleteObject(moved);
    }
    if (update_rgn != 0) _ = g.CombineRgn(update_rgn, left, 0, 5); // RGN_COPY
    if (update) |u| _ = g.GetRgnBox(left, u);
    return 1;
}

// MENUS' MENUINFO: kept and answered (USER's menus keep their look)

const MENUINFO = zdos.user_api.MENUINFO;
const MIM_MAXHEIGHT = 0x1;
const MIM_BACKGROUND = 0x2;
const MIM_HELPID = 0x4;
const MIM_MENUDATA = 0x8;
const MIM_STYLE = 0x10;
const MIM_APPLYTOSUBMENUS = 0x80000000;

const Info = struct { menu: HANDLE, info: MENUINFO };
var infos: std.ArrayListUnmanaged(Info) = .empty;

fn infoOf(h: HANDLE, make: bool) ?*MENUINFO {
    for (infos.items) |*x| if (x.menu == h) return &x.info;
    if (!make) return null;
    infos.append(a, .{ .menu = h, .info = std.mem.zeroes(MENUINFO) }) catch return null;
    return &infos.items[infos.items.len - 1].info;
}

fn setInfo(h: HANDLE, mi: *const MENUINFO, depth: u32) void {
    const k = infoOf(h, true) orelse return;
    if (mi.fMask & MIM_MAXHEIGHT != 0) k.cyMax = mi.cyMax;
    if (mi.fMask & MIM_BACKGROUND != 0) k.hbrBack = mi.hbrBack;
    if (mi.fMask & MIM_HELPID != 0) k.dwContextHelpID = mi.dwContextHelpID;
    if (mi.fMask & MIM_MENUDATA != 0) k.dwMenuData = mi.dwMenuData;
    if (mi.fMask & MIM_STYLE != 0) k.dwStyle = mi.dwStyle;
    if (mi.fMask & MIM_APPLYTOSUBMENUS == 0 or depth > 16) return;
    const n = menus.GetMenuItemCount(h);
    var i: i32 = 0;
    while (i < n) : (i += 1) {
        const sub = menus.GetSubMenu(h, i);
        if (sub != 0) setInfo(sub, mi, depth + 1);
    }
}

pub fn SetMenuInfo(h: HANDLE, mi: ?*const MENUINFO) callconv(cc) BOOL {
    const m = mi orelse return 0;
    if (menus.IsMenu(h) == 0 or m.cbSize != @sizeOf(MENUINFO)) return 0;
    setInfo(h, m, 0);
    return 1;
}

pub fn GetMenuInfo(h: HANDLE, mi: ?*MENUINFO) callconv(cc) BOOL {
    const m = mi orelse return 0;
    if (menus.IsMenu(h) == 0 or m.cbSize != @sizeOf(MENUINFO)) return 0;
    const k = infoOf(h, false);
    const z = std.mem.zeroes(MENUINFO);
    const v = if (k) |p| p.* else z;
    if (m.fMask & MIM_MAXHEIGHT != 0) m.cyMax = v.cyMax;
    if (m.fMask & MIM_BACKGROUND != 0) m.hbrBack = v.hbrBack;
    if (m.fMask & MIM_HELPID != 0) m.dwContextHelpID = v.dwContextHelpID;
    if (m.fMask & MIM_MENUDATA != 0) m.dwMenuData = v.dwMenuData;
    if (m.fMask & MIM_STYLE != 0) m.dwStyle = v.dwStyle;
    return 1;
}

// WINDOWS' DETAILS: help IDs kept, the class's name, class longs

pub fn SetWindowContextHelpId(h: HWND, id: DWORD) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    x.help_id = id;
    return 1;
}

pub fn GetWindowContextHelpId(h: HWND) callconv(cc) DWORD {
    const x = core.wndOf(h) orelse return 0;
    return x.help_id;
}

// The class it was made of (its own here: no superclasses kept)
pub fn RealGetWindowClassW(h: HWND, out: ?[*]u16, max: UINT) callconv(cc) UINT {
    return @intCast(@max(0, wins.GetClassNameW(h, out, @intCast(@min(max, 0x7FFFFFFF)))));
}

pub fn RealGetWindowClassA(h: HWND, out: ?[*]u8, max: UINT) callconv(cc) UINT {
    return @intCast(@max(0, wins.GetClassNameA(h, out, @intCast(@min(max, 0x7FFFFFFF)))));
}

// The A forms: a class is the same for both
pub fn GetClassLongPtrA(h: HWND, i: i32) callconv(cc) usize {
    return wins.GetClassLongPtrW(h, i);
}

pub fn SetClassLongPtrA(h: HWND, i: i32, v: usize) callconv(cc) usize {
    return wins.SetClassLongPtrW(h, i, v);
}

// THE GUI THREAD: the program's one

const GUITHREADINFO = zdos.user_api.GUITHREADINFO;

pub fn GetGUIThreadInfo(_: DWORD, p: ?*GUITHREADINFO) callconv(cc) BOOL {
    const o = p orelse return 0;
    if (o.cbSize != @sizeOf(GUITHREADINFO)) return 0;
    o.* = std.mem.zeroes(GUITHREADINFO);
    o.cbSize = @sizeOf(GUITHREADINFO);
    if (core.active) |x| o.hwndActive = x.hwnd;
    if (core.focus) |x| o.hwndFocus = x.hwnd;
    if (core.capture) |x| o.hwndCapture = x.hwnd;
    return 1;
}

pub fn IsGUIThread(_: BOOL) callconv(cc) BOOL {
    return 1;
}

// The window's picture into dc: its client area (PW_CLIENTONLY) or
// placed as in the window (ZWIN draws the frame: none here)
pub fn PrintWindow(h: HWND, dc: HDC, flags: UINT) callconv(cc) BOOL {
    const g = core.gdiTable() orelse return 0;
    _ = core.wndOf(h) orelse return 0;
    _ = core.UpdateWindow(h);
    var cr: w.RECT = .{};
    _ = core.GetClientRect(h, &cr);
    var at: [2]i32 = .{ 0, 0 };
    if (flags & 1 == 0) {
        var wr: w.RECT = .{};
        _ = core.GetWindowRect(h, &wr);
        var p: w.POINT = .{};
        _ = core.ClientToScreen(h, &p);
        at = .{ p.x - wr.left, p.y - wr.top };
    }
    const from = core.GetDC(h);
    if (from == 0) return 0;
    defer _ = core.ReleaseDC(h, from);
    return g.BitBlt(dc, at[0], at[1], cr.width(), cr.height(), from, 0, 0, SRCCOPY);
}

// NOTIFICATIONS NEVER SENT: no devices come or go and no power
// settings change here; the handles are real, never told

var notify_count: usize = 0;
const notify_tag: usize = 0x444E0000; // "DN"

fn notifyHandle() HANDLE {
    notify_count +%= 1;
    return notify_tag | (notify_count & 0xFFFF);
}

pub fn RegisterDeviceNotificationW(to: HANDLE, filter: ?*const anyopaque, _: DWORD) callconv(cc) HANDLE {
    if (to == 0 or filter == null) return 0;
    return notifyHandle();
}

pub fn RegisterDeviceNotificationA(to: HANDLE, filter: ?*const anyopaque, flags: DWORD) callconv(cc) HANDLE {
    return RegisterDeviceNotificationW(to, filter, flags);
}

pub fn UnregisterDeviceNotification(h: HANDLE) callconv(cc) BOOL {
    return @intFromBool(h & 0xFFFF0000 == notify_tag);
}

pub fn RegisterPowerSettingNotification(to: HANDLE, guid: ?*const anyopaque, _: DWORD) callconv(cc) HANDLE {
    if (to == 0 or guid == null) return 0;
    return notifyHandle();
}

pub fn UnregisterPowerSettingNotification(h: HANDLE) callconv(cc) BOOL {
    return @intFromBool(h & 0xFFFF0000 == notify_tag);
}

// TOUCH: windows registered as asked; no touch input ever comes

var touch: std.ArrayListUnmanaged(struct { h: HWND, flags: UINT }) = .empty;

pub fn RegisterTouchWindow(h: HWND, flags: UINT) callconv(cc) BOOL {
    if (core.wndOf(h) == null) return 0;
    for (touch.items) |*t| if (t.h == h) {
        t.flags = flags;
        return 1;
    };
    touch.append(a, .{ .h = h, .flags = flags }) catch return 0;
    return 1;
}

pub fn UnregisterTouchWindow(h: HWND) callconv(cc) BOOL {
    for (touch.items, 0..) |t, i| if (t.h == h) {
        _ = touch.swapRemove(i);
        return 1;
    };
    return 0;
}

pub fn IsTouchWindow(h: HWND, flags: ?*UINT) callconv(cc) BOOL {
    for (touch.items) |t| if (t.h == h and core.wndOf(h) != null) {
        if (flags) |f| f.* = t.flags;
        return 1;
    };
    return 0;
}

// No WM_TOUCH: never a handle to read
pub fn GetTouchInputInfo(_: HANDLE, _: UINT, _: ?*anyopaque, _: i32) callconv(cc) BOOL {
    return 0;
}

pub fn CloseTouchInputHandle(_: HANDLE) callconv(cc) BOOL {
    return 0;
}

// WINEVENT HOOKS: a handle, never called (as SetWindowsHookEx's)
pub fn SetWinEventHook(_: DWORD, _: DWORD, _: HANDLE, proc: ?*const anyopaque, _: DWORD, _: DWORD, _: DWORD) callconv(cc) HANDLE {
    if (proc == null) return 0;
    return 0x5745; // "WE"
}

pub fn UnhookWinEvent(h: HANDLE) callconv(cc) BOOL {
    return @intFromBool(h == 0x5745);
}

// A job's handles: no jobs limit USER's here
pub fn UserHandleGrantAccess(_: HANDLE, _: HANDLE, _: BOOL) callconv(cc) BOOL {
    return 1;
}

// THE IME: none (ImmGetContext's 0), as Windows without one

pub fn ImmGetVirtualKey(_: HWND) callconv(cc) UINT {
    return 0xE5; // VK_PROCESSKEY: nothing held back
}

pub fn ImmGetCandidateListW(_: HANDLE, _: DWORD, _: ?*anyopaque, _: DWORD) callconv(cc) DWORD {
    return 0;
}

pub fn ImmGetIMEFileNameA(_: usize, _: ?[*]u8, _: UINT) callconv(cc) UINT {
    return 0;
}

// Alphanumeric, no sentence mode (for a context a program has)
pub fn ImmGetConversionStatus(imc: HANDLE, conv: ?*DWORD, sentence: ?*DWORD) callconv(cc) BOOL {
    if (imc == 0) return 0;
    if (conv) |c| c.* = 0;
    if (sentence) |s| s.* = 0;
    return 1;
}

pub fn ImmSetConversionStatus(imc: HANDLE, _: DWORD, _: DWORD) callconv(cc) BOOL {
    return @intFromBool(imc != 0);
}

// ANIMATION: AnimateWindow shows or hides at once (no slide, fade or
// roll), as Windows does where animations are off
const AW_HIDE = 0x10000;
const AW_ACTIVATE = 0x20000;

pub fn AnimateWindow(h: HWND, _: DWORD, flags: DWORD) callconv(cc) BOOL {
    if (core.IsWindow(h) == 0) return 0;
    const visible = core.IsWindowVisible(h) != 0;
    if (flags & AW_HIDE != 0) {
        if (!visible) return 0;
        _ = core.ShowWindow(h, 0); // SW_HIDE
        return 1;
    }
    if (visible) return 0;
    _ = core.ShowWindow(h, if (flags & AW_ACTIVATE != 0) 5 else 8); // SW_SHOW, SW_SHOWNA
    return 1;
}

// GESTURES: no touch screen, so no WM_GESTURE and no gesture info
pub fn GetGestureInfo(_: usize, _: ?*anyopaque) callconv(cc) BOOL {
    return 0;
}

pub fn CloseGestureInfoHandle(_: usize) callconv(cc) BOOL {
    return 0;
}

pub fn GetGestureExtraArgs(_: usize, _: UINT, _: ?*u8) callconv(cc) BOOL {
    return 0;
}

// The settings are taken; none ever applies
pub fn SetGestureConfig(h: HWND, _: DWORD, _: UINT, _: ?*const anyopaque, _: UINT) callconv(cc) BOOL {
    return core.IsWindow(h);
}

pub fn GetGestureConfig(h: HWND, _: DWORD, _: DWORD, n: ?*UINT, _: ?*anyopaque, _: UINT) callconv(cc) BOOL {
    if (n) |p| p.* = 0;
    return core.IsWindow(h);
}

// THE PROCESS'S DEFAULT LAYOUT (LAYOUT_RTL for new windows): kept,
// windows are not mirrored
var default_layout: DWORD = 0;

pub fn GetProcessDefaultLayout(out: ?*DWORD) callconv(cc) BOOL {
    (out orelse return 0).* = default_layout;
    return 1;
}

pub fn SetProcessDefaultLayout(layout: DWORD) callconv(cc) BOOL {
    if (layout & ~@as(DWORD, 1) != 0) return 0;
    default_layout = layout;
    return 1;
}
