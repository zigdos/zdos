// THE IP ADDRESS CONTROL (SysIPAddress32): four parts of 0 to 255
// in one window, drawn here (Windows' has four edit children).
// Digits only; '.', a space or a third digit go to the next part,
// Backspace back across them; a pasted address fills all four.
// WM_SETTEXT and WM_GETTEXT as "a.b.c.d". To the parent: EN_CHANGE,
// EN_SETFOCUS, EN_KILLFOCUS, and IPN_FIELDCHANGED when a changed
// part is left. Colours: the parent's WM_CTLCOLOREDIT, else
// the window's look.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../comctl.zig");
const w = zdos.win32;
const cc = core.cc;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;

const IPM_CLEARADDRESS = 0x0464;
const IPM_SETADDRESS = 0x0465;
const IPM_GETADDRESS = 0x0466;
const IPM_SETRANGE = 0x0467;
const IPM_SETFOCUS = 0x0468;
const IPM_ISBLANK = 0x0469;
const IPN_FIELDCHANGED: i32 = -860;
const WM_NOTIFY = 0x004E;
const WM_SETFONT = 0x0030;
const WM_GETFONT = 0x0031;
const WM_ENABLE = 0x000A;
const WM_CTLCOLOREDIT = 0x0133;
const WM_GETDLGCODE = 0x0087;
const DLGC_WANTARROWS = 0x0001;
const CF_UNICODETEXT = 13;
const WS_BORDER = 0x00800000;
const WS_EX_CLIENTEDGE = 0x200;

const NMIPADDRESS = extern struct {
    hdr: extern struct { hwndFrom: HWND, idFrom: usize, code: i32 },
    iField: i32,
    iValue: i32,
};

const Ip = struct {
    digits: [4][3]u8 = undefined,
    len: [4]u8 = .{ 0, 0, 0, 0 },
    lo: [4]u8 = .{ 0, 0, 0, 0 },
    hi: [4]u8 = .{ 255, 255, 255, 255 },
    part: usize = 0, // the one typed into
    whole: bool = false, // its digits selected (typing replaces them)
    edited: bool = false, // the part changed since entered
    font: usize = 0,

    fn value(ip: *const Ip, k: usize) ?u8 {
        if (ip.len[k] == 0) return null;
        return std.fmt.parseInt(u8, ip.digits[k][0..ip.len[k]], 10) catch 255;
    }

    fn set(ip: *Ip, k: usize, v: ?u8) void {
        const x = v orelse {
            ip.len[k] = 0;
            return;
        };
        ip.len[k] = @intCast((std.fmt.bufPrint(&ip.digits[k], "{d}", .{x}) catch "").len);
    }
};

pub fn register() void {
    core.register("SysIPAddress32", proc);
}

fn ipOf(h: HWND) ?*Ip {
    return core.state(Ip, h);
}

fn parent(h: HWND) HWND {
    return core.user.GetParent(h);
}

fn command(h: HWND, code: usize) void {
    const id: usize = @as(u32, @bitCast(core.user.GetDlgCtrlID(h))) & 0xFFFF;
    _ = core.user.SendMessageW(parent(h), w.WM_COMMAND, code << 16 | id, @bitCast(h));
}

// IPN_FIELDCHANGED: the program may change the value (iValue back)
fn fieldChanged(h: HWND, ip: *Ip, k: usize) void {
    const id: usize = @as(u32, @bitCast(core.user.GetDlgCtrlID(h)));
    var nm: NMIPADDRESS = .{ .hdr = .{ .hwndFrom = h, .idFrom = id, .code = IPN_FIELDCHANGED }, .iField = @intCast(k), .iValue = if (ip.value(k)) |v| v else -1 };
    _ = core.user.SendMessageW(parent(h), WM_NOTIFY, id, @bitCast(@intFromPtr(&nm)));
    const v: ?u8 = if (nm.iValue < 0) null else @intCast(@min(nm.iValue, 255));
    if (v != ip.value(k)) ip.set(k, v);
}

// To part k (its digits selected or the caret at their end)
fn enter(h: HWND, ip: *Ip, k: usize, whole: bool) void {
    if (k != ip.part) {
        // the part left: clamped to its range, the parent told:
        if (ip.value(ip.part)) |v| {
            const c = std.math.clamp(v, ip.lo[ip.part], ip.hi[ip.part]);
            if (c != v) {
                ip.set(ip.part, c);
                ip.edited = true;
            }
        }
        if (ip.edited) fieldChanged(h, ip, ip.part);
        ip.edited = false;
    }
    ip.part = k;
    ip.whole = whole and ip.len[k] > 0;
    _ = core.user.InvalidateRect(h, null, 0);
}

fn changed(h: HWND, ip: *Ip) void {
    ip.edited = true;
    _ = core.user.InvalidateRect(h, null, 0);
    command(h, w.EN_CHANGE);
}

fn typeDigit(h: HWND, ip: *Ip, d: u8) void {
    const k = ip.part;
    if (ip.whole) ip.len[k] = 0;
    ip.whole = false;
    if (ip.len[k] == 3) {
        if (k == 3) return;
        enter(h, ip, k + 1, false);
        return typeDigit(h, ip, d);
    }
    ip.digits[k][ip.len[k]] = d;
    ip.len[k] += 1;
    // above 255: 255, as Windows (it warns in a tip):
    if (ip.value(k)) |v| if (ip.len[k] == 3 and std.fmt.parseInt(u16, ip.digits[k][0..3], 10) catch 256 > 255) ip.set(k, v);
    changed(h, ip);
    if (ip.len[k] == 3 and k < 3) enter(h, ip, k + 1, true);
}

fn backspace(h: HWND, ip: *Ip) void {
    const k = ip.part;
    if (ip.whole or ip.len[k] > 0) {
        if (ip.whole) ip.len[k] = 0 else ip.len[k] -= 1;
        ip.whole = false;
        return changed(h, ip);
    }
    if (k > 0) enter(h, ip, k - 1, false);
}

// "a.b.c.d" (parts may be empty or missing): true if it was one
fn setText(ip: *Ip, t: []const u8) bool {
    var parts = std.mem.splitScalar(u8, std.mem.trim(u8, t, " \t\r\n"), '.');
    var vals: [4]?u8 = .{ null, null, null, null };
    var k: usize = 0;
    while (parts.next()) |p| : (k += 1) {
        if (k == 4) return false;
        if (p.len == 0) continue;
        const v = std.fmt.parseInt(u16, p, 10) catch return false;
        vals[k] = @intCast(@min(v, 255));
    }
    for (vals, 0..) |v, i| ip.set(i, v);
    return true;
}

fn getText(ip: *const Ip, buf: []u8) []const u8 {
    var n: usize = 0;
    for (0..4) |k| {
        const piece = std.fmt.bufPrint(buf[n..], "{d}{s}", .{ ip.value(k) orelse 0, if (k < 3) "." else "" }) catch break;
        n += piece.len;
    }
    return buf[0..n];
}

fn paste(h: HWND, ip: *Ip) void {
    const u = core.user;
    if (u.OpenClipboard(h) == 0) return;
    defer _ = u.CloseClipboard();
    const data = u.GetClipboardData(CF_UNICODETEXT);
    if (data == 0) return;
    var buf: [64]u8 = undefined;
    const t = w.fromWide(@ptrFromInt(data), -1, &buf);
    if (std.mem.indexOfScalar(u8, t, '.') != null) {
        if (setText(ip, t)) {
            ip.part = 0;
            ip.whole = true;
            changed(h, ip);
        }
        return;
    }
    // digits only: typed into the part:
    for (t) |c| if (std.ascii.isDigit(c)) typeDigit(h, ip, c);
}

// Part k's box (client coordinates)
fn partRect(r: w.RECT, k: usize) w.RECT {
    const q = @divFloor(r.right - r.left, 4);
    const left = r.left + @as(i32, @intCast(k)) * q;
    return .{ .left = left, .top = r.top, .right = if (k == 3) r.right else left + q, .bottom = r.bottom };
}

fn paint(h: HWND, ip: *Ip) void {
    const u = core.user;
    const g = core.gdi;
    var ps: w.PAINTSTRUCT = undefined;
    const dc = u.BeginPaint(h, &ps);
    defer _ = u.EndPaint(h, &ps);
    var r: w.RECT = undefined;
    _ = u.GetClientRect(h, &r);
    const t = core.themeOf(h);
    const on = u.IsWindowEnabled(h) != 0;
    // the parent's colours (WM_CTLCOLOREDIT: its brush, text colour):
    const unset: u32 = 0x00010203;
    _ = g.SetTextColor(dc, unset);
    const brush = u.SendMessageW(parent(h), WM_CTLCOLOREDIT, dc, @bitCast(h));
    const asked = g.GetTextColor(dc);
    if (brush != 0) _ = g.zdos_gdi_fill_rect(dc, &r, @bitCast(brush)) else core.fill(dc, r, w.colorref(if (on) t.field else t.background));
    const ink: w.COLORREF = if (!on) w.colorref(t.text_dim) else if (asked != unset) asked else w.colorref(t.text);
    const style: u32 = @bitCast(u.GetWindowLongW(h, -16));
    const ex: u32 = @bitCast(u.GetWindowLongW(h, -20));
    const focused = u.GetFocus() == h;
    if (style & WS_BORDER != 0 or ex & WS_EX_CLIENTEDGE != 0) {
        core.fill(dc, .{ .left = r.left, .top = r.top, .right = r.right, .bottom = r.top + 1 }, w.colorref(if (focused) t.focus else t.border));
        core.fill(dc, .{ .left = r.left, .top = r.bottom - 1, .right = r.right, .bottom = r.bottom }, w.colorref(if (focused) t.focus else t.border));
        core.fill(dc, .{ .left = r.left, .top = r.top, .right = r.left + 1, .bottom = r.bottom }, w.colorref(if (focused) t.focus else t.border));
        core.fill(dc, .{ .left = r.right - 1, .top = r.top, .right = r.right, .bottom = r.bottom }, w.colorref(if (focused) t.focus else t.border));
    }
    const old = g.SelectObject(dc, if (ip.font != 0) ip.font else g.GetStockObject(17)); // DEFAULT_GUI_FONT
    defer _ = g.SelectObject(dc, old);
    _ = g.SetBkMode(dc, 1); // TRANSPARENT
    const inner: w.RECT = .{ .left = r.left + 2, .top = r.top + 1, .right = r.right - 2, .bottom = r.bottom - 1 };
    for (0..4) |k| {
        const box = partRect(inner, k);
        var wide: [4]u16 = undefined;
        const n = ip.len[k];
        for (ip.digits[k][0..n], 0..) |c, i| wide[i] = c;
        var sz: w.SIZE = .{ .cx = 0, .cy = 0 };
        if (n > 0) _ = g.GetTextExtentPoint32W(dc, &wide, n, &sz);
        const tx = box.left + @divFloor(box.right - box.left - sz.cx, 2);
        const here = focused and k == ip.part;
        var tr: w.RECT = .{ .left = tx, .top = box.top, .right = tx + sz.cx, .bottom = box.bottom };
        if (here and ip.whole and n > 0) {
            const sel: w.RECT = .{ .left = tr.left - 1, .top = box.top + 2, .right = tr.right + 1, .bottom = box.bottom - 2 };
            core.fill(dc, sel, w.colorref(t.selection));
            _ = g.SetTextColor(dc, w.colorref(t.selection_text));
        } else _ = g.SetTextColor(dc, ink);
        if (n > 0) _ = g.zdos_gdi_draw_text_w(dc, &wide, n, &tr, w.DT_SINGLELINE | w.DT_VCENTER | w.DT_NOPREFIX | w.DT_NOCLIP);
        // the caret at the part's end:
        if (here and !(ip.whole and n > 0)) {
            const cx = if (n > 0) tr.right else box.left + @divFloor(box.right - box.left, 2);
            core.fill(dc, .{ .left = cx, .top = box.top + 3, .right = cx + core.line(h, 1), .bottom = box.bottom - 3 }, ink);
        }
        // the dots: square, on the baseline (a small font's period
        // is too faint to see):
        if (k < 3) {
            var tm: w.TEXTMETRICW = undefined;
            const d = @max(2, core.px(h, 2));
            const base = if (g.GetTextMetricsW(dc, &tm) != 0) box.top + @divFloor(box.bottom - box.top - tm.tmHeight, 2) + tm.tmAscent else box.bottom - 4;
            core.fill(dc, .{ .left = box.right - @divFloor(d, 2), .top = base - d, .right = box.right - @divFloor(d, 2) + d, .bottom = base }, ink);
        }
    }
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const u = core.user;
    if (msg == w.WM_NCCREATE) return core.make(Ip, h);
    const ip = ipOf(h) orelse return u.DefWindowProcW(h, msg, wp, lp);
    switch (msg) {
        w.WM_NCDESTROY => core.drop(Ip, h),
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => paint(h, ip),
        WM_SETFONT => {
            ip.font = wp;
            if (lp != 0) _ = u.InvalidateRect(h, null, 0);
        },
        WM_GETFONT => return @bitCast(ip.font),
        WM_ENABLE => _ = u.InvalidateRect(h, null, 0),
        WM_GETDLGCODE => return w.DLGC_WANTCHARS | DLGC_WANTARROWS,
        w.WM_SETFOCUS => {
            ip.whole = ip.len[ip.part] > 0;
            _ = u.InvalidateRect(h, null, 0);
            command(h, w.EN_SETFOCUS);
        },
        w.WM_KILLFOCUS => {
            enter(h, ip, ip.part, false);
            if (ip.edited) fieldChanged(h, ip, ip.part);
            ip.edited = false;
            _ = u.InvalidateRect(h, null, 0);
            command(h, w.EN_KILLFOCUS);
        },
        w.WM_LBUTTONDOWN => {
            _ = u.SetFocus(h);
            var r: w.RECT = undefined;
            _ = u.GetClientRect(h, &r);
            const x: i32 = @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp))))));
            const q = @max(1, @divFloor(r.right - r.left, 4));
            enter(h, ip, @intCast(std.math.clamp(@divFloor(x - r.left, q), 0, 3)), false);
        },
        w.WM_CHAR => switch (wp) {
            '0'...'9' => typeDigit(h, ip, @intCast(wp)),
            '.', ' ' => if (ip.len[ip.part] > 0 and ip.part < 3 and !ip.whole) enter(h, ip, ip.part + 1, true),
            0x08 => backspace(h, ip),
            0x16 => paste(h, ip), // Ctrl+V
            else => {},
        },
        w.WM_KEYDOWN => switch (wp) {
            0x25 => if (ip.part > 0) enter(h, ip, ip.part - 1, false), // left
            0x27 => if (ip.part < 3) enter(h, ip, ip.part + 1, false), // right
            0x24 => enter(h, ip, 0, false), // home
            0x23 => enter(h, ip, 3, false), // end
            0x2E => if (ip.len[ip.part] > 0) { // delete
                ip.len[ip.part] = 0;
                ip.whole = false;
                changed(h, ip);
            },
            else => return u.DefWindowProcW(h, msg, wp, lp),
        },
        w.WM_PASTE => paste(h, ip),
        IPM_CLEARADDRESS => {
            ip.len = .{ 0, 0, 0, 0 };
            _ = u.InvalidateRect(h, null, 0);
        },
        // the address as one number: a << 24 | b << 16 | c << 8 | d:
        IPM_SETADDRESS => {
            const v: u32 = @truncate(@as(usize, @bitCast(lp)));
            for (0..4) |k| ip.set(k, @truncate(v >> @intCast(24 - 8 * k)));
            _ = u.InvalidateRect(h, null, 0);
            return 1;
        },
        IPM_GETADDRESS => {
            var v: u32 = 0;
            var filled: LRESULT = 0;
            for (0..4) |k| {
                if (ip.value(k)) |x| {
                    v |= @as(u32, x) << @intCast(24 - 8 * k);
                    filled += 1;
                }
            }
            if (lp != 0) @as(*align(1) u32, @ptrFromInt(@as(usize, @bitCast(lp)))).* = v;
            return filled;
        },
        IPM_ISBLANK => return @intFromBool(ip.len[0] == 0 and ip.len[1] == 0 and ip.len[2] == 0 and ip.len[3] == 0),
        // MAKEIPRANGE(low, high): high << 8 | low:
        IPM_SETRANGE => {
            if (wp > 3) return 0;
            const v: usize = @bitCast(lp);
            ip.lo[wp] = @truncate(v);
            ip.hi[wp] = @truncate(v >> 8);
            if (ip.lo[wp] > ip.hi[wp]) std.mem.swap(u8, &ip.lo[wp], &ip.hi[wp]);
            return 1;
        },
        IPM_SETFOCUS => {
            _ = u.SetFocus(h);
            enter(h, ip, if (wp > 3) 0 else wp, true);
        },
        w.WM_SETTEXT => {
            var buf: [64]u8 = undefined;
            const t = if (lp == 0) "" else w.fromWide(@ptrFromInt(@as(usize, @bitCast(lp))), -1, &buf);
            if (!setText(ip, t)) return 0;
            _ = u.InvalidateRect(h, null, 0);
            return 1;
        },
        w.WM_GETTEXT => {
            if (lp == 0 or wp == 0) return 0;
            var buf: [24]u8 = undefined;
            const t = getText(ip, &buf);
            const out: [*]u16 = @ptrFromInt(@as(usize, @bitCast(lp)));
            const n = w.toWide(t, out[0 .. wp - 1]);
            out[n] = 0;
            return @intCast(n);
        },
        w.WM_GETTEXTLENGTH => {
            var buf: [24]u8 = undefined;
            return @intCast(getText(ip, &buf).len);
        },
        else => return u.DefWindowProcW(h, msg, wp, lp),
    }
    return 0;
}
