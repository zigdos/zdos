// THE COLOR DIALOG (ChooseColor): Windows' basic colours, the 16
// custom ones, the spectrum, the luminosity bar, the HSL and RGB
// fields, Add to Custom Colors. The template's placeholders
// (COLOR_BOX1, COLOR_CUSTOM1, COLOR_RAINBOW, COLOR_LUMSCROLL and
// COLOR_CURRENT) become parts drawn here, in this library's
// template or the program's (CC_ENABLETEMPLATE, CC_ENABLETEMPLATEHANDLE).
// The program's hook (CC_ENABLEHOOK) sees each message first.
// HSL on Windows' scales: hue 0-239, saturation and luminosity 0-240.
const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const cc = w.cc;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;

const CC_RGBINIT: u32 = 0x01;
const CC_ENABLEHOOK: u32 = 0x10;
const CC_ENABLETEMPLATE: u32 = 0x20;
const CC_ENABLETEMPLATEHANDLE: u32 = 0x40;

// the controls' ids (Windows' colordlg.h)
const COLOR_LUMSCROLL = 702;
const COLOR_HUE = 703;
const COLOR_SAT = 704;
const COLOR_LUM = 705;
const COLOR_RED = 706;
const COLOR_GREEN = 707;
const COLOR_BLUE = 708;
const COLOR_CURRENT = 709;
const COLOR_RAINBOW = 710;
const COLOR_ADD = 712;
const COLOR_SOLID = 713;
const COLOR_MIX = 719;
const COLOR_BOX1 = 720;
const COLOR_CUSTOM1 = 721;
const IDOK = 1;
const IDCANCEL = 2;
const EN_CHANGE = 0x0300;

const HOOK = *const fn (HWND, UINT, WPARAM, LPARAM) callconv(cc) usize;

pub const CHOOSECOLORW = extern struct {
    lStructSize: u32,
    hwndOwner: HWND,
    hInstance: w.HANDLE,
    rgbResult: u32, // COLORREF: 0x00BBGGRR
    lpCustColors: ?*[16]u32,
    Flags: u32,
    lCustData: LPARAM,
    lpfnHook: ?HOOK,
    lpTemplateName: ?[*:0]const u16,
};

var user: ?*const zdos.user_api.Api = null;
var gdi: ?*const zdos.gdi_api.Api = null;

fn U() ?*const zdos.user_api.Api {
    if (user == null) user = zdos.library(zdos.user_api.Api, "USER") catch null;
    return user;
}

fn G() ?*const zdos.gdi_api.Api {
    if (gdi == null) gdi = zdos.library(zdos.gdi_api.Api, "GDI") catch null;
    return gdi;
}

// Windows' 48 basic colours (0xRRGGBB), 8 a row
const basic = [48]u32{
    0xFF8080, 0xFFFF80, 0x80FF80, 0x00FF80, 0x80FFFF, 0x0080FF, 0xFF80C0, 0xFF80FF,
    0xFF0000, 0xFFFF00, 0x80FF00, 0x00FF40, 0x00FFFF, 0x0080C0, 0x8080C0, 0xFF00FF,
    0x804040, 0xFF8040, 0x00FF00, 0x008080, 0x004080, 0x8080FF, 0x800040, 0xFF0080,
    0x800000, 0xFF8000, 0x008000, 0x008040, 0x0000FF, 0x0000A0, 0x800080, 0x8000FF,
    0x400000, 0x804000, 0x004000, 0x004040, 0x000080, 0x000040, 0x400040, 0x400080,
    0x000000, 0x808000, 0x808040, 0x808080, 0x408080, 0xC0C0C0, 0x400040, 0xFFFFFF,
};

// COLORREF (0x00BBGGRR) and 0xRRGGBB: the same swap either way
fn swap(c: u32) u32 {
    return (c & 0xFF) << 16 | (c & 0xFF00) | (c >> 16 & 0xFF);
}

// HSL, Windows' scales
const Hsl = struct { h: i32, s: i32, l: i32 };

fn toHsl(rgb: u32) Hsl {
    const r: f32 = @floatFromInt(rgb >> 16 & 0xFF);
    const g: f32 = @floatFromInt(rgb >> 8 & 0xFF);
    const b: f32 = @floatFromInt(rgb & 0xFF);
    const mx = @max(r, @max(g, b)) / 255;
    const mn = @min(r, @min(g, b)) / 255;
    const l = (mx + mn) / 2;
    var h: f32 = 0;
    var s: f32 = 0;
    if (mx != mn) {
        const d = mx - mn;
        s = if (l > 0.5) d / (2 - mx - mn) else d / (mx + mn);
        const rr = r / 255;
        const gg = g / 255;
        const bb = b / 255;
        h = if (mx == rr) (gg - bb) / d + (if (gg < bb) @as(f32, 6) else 0) else if (mx == gg) (bb - rr) / d + 2 else (rr - gg) / d + 4;
        h /= 6;
    }
    const hh: i32 = @intFromFloat(@round(h * 240));
    return .{ .h = @mod(hh, 240), .s = @intFromFloat(@round(s * 240)), .l = @intFromFloat(@round(l * 240)) };
}

fn hue(p: f32, q: f32, t_in: f32) f32 {
    var t = t_in;
    if (t < 0) t += 1;
    if (t > 1) t -= 1;
    if (t < 1.0 / 6.0) return p + (q - p) * 6 * t;
    if (t < 0.5) return q;
    if (t < 2.0 / 3.0) return p + (q - p) * (2.0 / 3.0 - t) * 6;
    return p;
}

fn fromHsl(c: Hsl) u32 {
    const h = @as(f32, @floatFromInt(std.math.clamp(c.h, 0, 239))) / 240;
    const s = @as(f32, @floatFromInt(std.math.clamp(c.s, 0, 240))) / 240;
    const l = @as(f32, @floatFromInt(std.math.clamp(c.l, 0, 240))) / 240;
    var r = l;
    var g = l;
    var b = l;
    if (s != 0) {
        const q = if (l < 0.5) l * (1 + s) else l + s - l * s;
        const p = 2 * l - q;
        r = hue(p, q, h + 1.0 / 3.0);
        g = hue(p, q, h);
        b = hue(p, q, h - 1.0 / 3.0);
    }
    const R: u32 = @intFromFloat(@round(r * 255));
    const G_: u32 = @intFromFloat(@round(g * 255));
    const B: u32 = @intFromFloat(@round(b * 255));
    return R << 16 | G_ << 8 | B;
}

// THE CHOICE: one dialog at a time (it's modal)

const State = struct {
    cc: *CHOOSECOLORW,
    rgb: u32, // 0xRRGGBB
    hsl: Hsl,
    custom: [16]u32, // 0xRRGGBB
    custom_at: usize = 0, // the next Add's place
    updating: bool = false, // the fields being set (their EN_CHANGE ignored)
    dlg: HWND = 0,
};

var current: ?*State = null;

fn setRgb(st: *State, rgb: u32, keep_hsl: bool) void {
    st.rgb = rgb;
    if (!keep_hsl) st.hsl = toHsl(rgb);
    fields(st);
    redraw(st);
}

fn fields(st: *State) void {
    const u = U() orelse return;
    st.updating = true;
    defer st.updating = false;
    const vals = [_]struct { id: i32, v: u32 }{
        .{ .id = COLOR_RED, .v = st.rgb >> 16 & 0xFF },
        .{ .id = COLOR_GREEN, .v = st.rgb >> 8 & 0xFF },
        .{ .id = COLOR_BLUE, .v = st.rgb & 0xFF },
        .{ .id = COLOR_HUE, .v = @intCast(st.hsl.h) },
        .{ .id = COLOR_SAT, .v = @intCast(st.hsl.s) },
        .{ .id = COLOR_LUM, .v = @intCast(st.hsl.l) },
    };
    for (vals) |f| _ = u.SetDlgItemInt(st.dlg, f.id, f.v, 0);
}

fn redraw(st: *State) void {
    const u = U() orelse return;
    for ([_]i32{ COLOR_BOX1, COLOR_CUSTOM1, COLOR_CURRENT, COLOR_RAINBOW, COLOR_LUMSCROLL }) |id| {
        const c = u.GetDlgItem(st.dlg, id);
        if (c != 0) _ = u.InvalidateRect(c, null, 0);
    }
}

// A field typed in: the colour from RGB's or HSL's three
fn typed(st: *State, id: i32) void {
    const u = U() orelse return;
    var ok: w.BOOL = 0;
    const get = struct {
        fn f(uu: *const zdos.user_api.Api, h: HWND, i: i32, max: u32, okp: *w.BOOL) u32 {
            return @min(uu.GetDlgItemInt(h, i, okp, 0), max);
        }
    }.f;
    if (id == COLOR_RED or id == COLOR_GREEN or id == COLOR_BLUE) {
        const r = get(u, st.dlg, COLOR_RED, 255, &ok);
        const g = get(u, st.dlg, COLOR_GREEN, 255, &ok);
        const b = get(u, st.dlg, COLOR_BLUE, 255, &ok);
        st.rgb = r << 16 | g << 8 | b;
        st.hsl = toHsl(st.rgb);
    } else {
        st.hsl = .{ .h = @intCast(get(u, st.dlg, COLOR_HUE, 239, &ok)), .s = @intCast(get(u, st.dlg, COLOR_SAT, 240, &ok)), .l = @intCast(get(u, st.dlg, COLOR_LUM, 240, &ok)) };
        st.rgb = fromHsl(st.hsl);
    }
    // the other three follow:
    st.updating = true;
    defer st.updating = false;
    if (id == COLOR_RED or id == COLOR_GREEN or id == COLOR_BLUE) {
        _ = u.SetDlgItemInt(st.dlg, COLOR_HUE, @intCast(st.hsl.h), 0);
        _ = u.SetDlgItemInt(st.dlg, COLOR_SAT, @intCast(st.hsl.s), 0);
        _ = u.SetDlgItemInt(st.dlg, COLOR_LUM, @intCast(st.hsl.l), 0);
    } else {
        _ = u.SetDlgItemInt(st.dlg, COLOR_RED, st.rgb >> 16 & 0xFF, 0);
        _ = u.SetDlgItemInt(st.dlg, COLOR_GREEN, st.rgb >> 8 & 0xFF, 0);
        _ = u.SetDlgItemInt(st.dlg, COLOR_BLUE, st.rgb & 0xFF, 0);
    }
    redraw(st);
}

// THE PARTS: drawn and clicked (their id says which)

const class_name = std.unicode.utf8ToUtf16LeStringLiteral("ZdosColorPart");
var registered = false;

fn fillRgb(dc: w.HDC, r: w.RECT, rgb: u32) void {
    const g = G() orelse return;
    const b = g.CreateSolidBrush(swap(rgb));
    if (b == 0) return;
    _ = g.zdos_gdi_fill_rect(dc, &r, b);
    _ = g.DeleteObject(b);
}

fn frameRgb(dc: w.HDC, r: w.RECT, rgb: u32, width: i32) void {
    var k: i32 = 0;
    while (k < width) : (k += 1) {
        const rr: w.RECT = .{ .left = r.left + k, .top = r.top + k, .right = r.right - k, .bottom = r.bottom - k };
        fillRgb(dc, .{ .left = rr.left, .top = rr.top, .right = rr.right, .bottom = rr.top + 1 }, rgb);
        fillRgb(dc, .{ .left = rr.left, .top = rr.bottom - 1, .right = rr.right, .bottom = rr.bottom }, rgb);
        fillRgb(dc, .{ .left = rr.left, .top = rr.top, .right = rr.left + 1, .bottom = rr.bottom }, rgb);
        fillRgb(dc, .{ .left = rr.right - 1, .top = rr.top, .right = rr.right, .bottom = rr.bottom }, rgb);
    }
}

// A grid's cell (cols x rows over the client area)
fn cell(r: w.RECT, cols: i32, rows: i32, i: usize) w.RECT {
    const cw = @divFloor(r.right - r.left, cols);
    const ch = @divFloor(r.bottom - r.top, rows);
    const x: i32 = @intCast(i % @as(usize, @intCast(cols)));
    const y: i32 = @intCast(i / @as(usize, @intCast(cols)));
    return .{ .left = r.left + x * cw + 2, .top = r.top + y * ch + 2, .right = r.left + (x + 1) * cw - 2, .bottom = r.top + (y + 1) * ch - 2 };
}

fn cellAt(r: w.RECT, cols: i32, rows: i32, px_: i32, py_: i32) ?usize {
    const cw = @divFloor(r.right - r.left, cols);
    const ch = @divFloor(r.bottom - r.top, rows);
    if (cw <= 0 or ch <= 0 or px_ < 0 or py_ < 0) return null;
    const x = @divFloor(px_, cw);
    const y = @divFloor(py_, ch);
    if (x >= cols or y >= rows) return null;
    return @intCast(y * cols + x);
}

fn paintPart(h: HWND, st: *State) void {
    const u = U() orelse return;
    var ps: w.PAINTSTRUCT = undefined;
    const dc = u.BeginPaint(h, &ps);
    defer _ = u.EndPaint(h, &ps);
    var r: w.RECT = undefined;
    _ = u.GetClientRect(h, &r);
    const id = u.GetDlgCtrlID(h);
    const bg = swap(G().?.zdos_gdi_sys_color(15)); // COLOR_BTNFACE
    const ink = swap(G().?.zdos_gdi_sys_color(8)); // COLOR_WINDOWTEXT
    switch (id) {
        COLOR_BOX1, COLOR_CUSTOM1 => {
            fillRgb(dc, r, bg);
            const list: []const u32 = if (id == COLOR_BOX1) &basic else &st.custom;
            const rows: i32 = if (id == COLOR_BOX1) 6 else 2;
            for (list, 0..) |c, i| {
                const cr = cell(r, 8, rows, i);
                fillRgb(dc, cr, c);
                const chosen = (id == COLOR_BOX1 and c == st.rgb) or (id == COLOR_CUSTOM1 and i == st.custom_at);
                frameRgb(dc, .{ .left = cr.left - 1, .top = cr.top - 1, .right = cr.right + 1, .bottom = cr.bottom + 1 }, if (chosen) ink else 0x808080, if (chosen) 2 else 1);
            }
        },
        COLOR_CURRENT => {
            fillRgb(dc, r, st.rgb);
            frameRgb(dc, r, ink, 1);
        },
        COLOR_RAINBOW => {
            // hue across, saturation up (at half luminosity), in blocks:
            const bw: i32 = 4;
            var y: i32 = r.top;
            while (y < r.bottom) : (y += bw) {
                var x: i32 = r.left;
                while (x < r.right) : (x += bw) {
                    const hh = @divFloor((x - r.left) * 239, @max(1, r.right - r.left));
                    const ss = 240 - @divFloor((y - r.top) * 240, @max(1, r.bottom - r.top));
                    fillRgb(dc, .{ .left = x, .top = y, .right = @min(x + bw, r.right), .bottom = @min(y + bw, r.bottom) }, fromHsl(.{ .h = hh, .s = ss, .l = 120 }));
                }
            }
            // the choice: a cross:
            const cx = r.left + @divFloor(st.hsl.h * (r.right - r.left), 239);
            const cy = r.top + @divFloor((240 - st.hsl.s) * (r.bottom - r.top), 240);
            fillRgb(dc, .{ .left = cx - 6, .top = cy - 1, .right = cx + 7, .bottom = cy + 1 }, 0x000000);
            fillRgb(dc, .{ .left = cx - 1, .top = cy - 6, .right = cx + 1, .bottom = cy + 7 }, 0x000000);
        },
        COLOR_LUMSCROLL => {
            var y: i32 = r.top;
            const bh: i32 = 2;
            while (y < r.bottom) : (y += bh) {
                const ll = 240 - @divFloor((y - r.top) * 240, @max(1, r.bottom - r.top));
                fillRgb(dc, .{ .left = r.left, .top = y, .right = r.right, .bottom = @min(y + bh, r.bottom) }, fromHsl(.{ .h = st.hsl.h, .s = st.hsl.s, .l = ll }));
            }
            const my = r.top + @divFloor((240 - st.hsl.l) * (r.bottom - r.top), 240);
            fillRgb(dc, .{ .left = r.left, .top = my - 1, .right = r.right, .bottom = my + 1 }, ink);
        },
        else => fillRgb(dc, r, bg),
    }
}

fn mouse(h: HWND, st: *State, px_: i32, py_: i32, down: bool) void {
    const u = U() orelse return;
    var r: w.RECT = undefined;
    _ = u.GetClientRect(h, &r);
    switch (u.GetDlgCtrlID(h)) {
        COLOR_BOX1 => if (down) if (cellAt(r, 8, 6, px_, py_)) |i| setRgb(st, basic[i], false),
        COLOR_CUSTOM1 => if (down) if (cellAt(r, 8, 2, px_, py_)) |i| {
            st.custom_at = i;
            setRgb(st, st.custom[i], false);
        },
        COLOR_RAINBOW => {
            const x = std.math.clamp(px_, 0, r.right - 1);
            const y = std.math.clamp(py_, 0, r.bottom - 1);
            st.hsl.h = @divFloor(x * 239, @max(1, r.right - 1));
            st.hsl.s = 240 - @divFloor(y * 240, @max(1, r.bottom - 1));
            if (st.hsl.l == 0 or st.hsl.l == 240) st.hsl.l = 120;
            setRgb(st, fromHsl(st.hsl), true);
        },
        COLOR_LUMSCROLL => {
            const y = std.math.clamp(py_, 0, r.bottom - 1);
            st.hsl.l = 240 - @divFloor(y * 240, @max(1, r.bottom - 1));
            setRgb(st, fromHsl(st.hsl), true);
        },
        else => {},
    }
}

fn partProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const u = U() orelse return 0;
    const st = current orelse return u.DefWindowProcW(h, msg, wp, lp);
    const px_: i32 = @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp))))));
    const py_: i32 = @as(i16, @bitCast(@as(u16, @truncate(@as(usize, @bitCast(lp)) >> 16))));
    switch (msg) {
        w.WM_PAINT => {
            paintPart(h, st);
            return 0;
        },
        w.WM_ERASEBKGND => return 1,
        w.WM_LBUTTONDOWN => {
            _ = u.SetCapture(h);
            mouse(h, st, px_, py_, true);
            return 0;
        },
        w.WM_MOUSEMOVE => {
            // MK_LBUTTON: dragging:
            if (wp & 1 != 0) mouse(h, st, px_, py_, false);
            return 0;
        },
        w.WM_LBUTTONUP => {
            _ = u.ReleaseCapture();
            return 0;
        },
        w.WM_LBUTTONDBLCLK => {
            // a basic or custom colour: chosen and done (as Windows'):
            mouse(h, st, px_, py_, true);
            return 0;
        },
        else => return u.DefWindowProcW(h, msg, wp, lp),
    }
}

// The template's placeholders swapped for the parts, same places and ids
fn placeParts(dlg: HWND) void {
    const u = U() orelse return;
    if (!registered) {
        var wc = std.mem.zeroes(w.WNDCLASSEXW);
        wc.cbSize = @sizeOf(w.WNDCLASSEXW);
        wc.style = 0x0008; // CS_DBLCLKS
        wc.lpfnWndProc = partProc;
        wc.lpszClassName = @intFromPtr(class_name);
        if (u.RegisterClassExW(&wc) != 0) registered = true;
    }
    for ([_]i32{ COLOR_BOX1, COLOR_CUSTOM1, COLOR_CURRENT, COLOR_RAINBOW, COLOR_LUMSCROLL }) |id| {
        const old = u.GetDlgItem(dlg, id);
        if (old == 0) continue;
        var r: w.RECT = undefined;
        _ = u.GetWindowRect(old, &r);
        var pts = [2]w.POINT{ .{ .x = r.left, .y = r.top }, .{ .x = r.right, .y = r.bottom } };
        _ = u.MapWindowPoints(0, dlg, &pts, 2);
        _ = u.DestroyWindow(old);
        _ = u.CreateWindowExW(0, @intFromPtr(class_name), null, w.WS_CHILD | w.WS_VISIBLE, pts[0].x, pts[0].y, pts[1].x - pts[0].x, pts[1].y - pts[0].y, dlg, @intCast(id), 0, 0);
    }
    // Windows' "solid colour" button: not shown:
    const solid = u.GetDlgItem(dlg, COLOR_SOLID);
    if (solid != 0) _ = u.ShowWindow(solid, 0);
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) isize {
    const st = current orelse return 0;
    const c = st.cc;
    const u = U() orelse return 0;
    const hook: ?HOOK = if (c.Flags & CC_ENABLEHOOK != 0) c.lpfnHook else null;
    if (msg == w.WM_INITDIALOG) {
        st.dlg = h;
        placeParts(h);
        fields(st);
        if (hook) |f| return @bitCast(f(h, msg, wp, @bitCast(@intFromPtr(c))));
        return 1;
    }
    // the hook's answer: a colour message's brush (WM_CTLCOLOR*) as it
    // is, else handled:
    if (hook) |f| {
        const r = f(h, msg, wp, lp);
        if (r != 0) return if (msg >= 0x0132 and msg <= 0x0138) @bitCast(r) else 1;
    }
    if (msg != w.WM_COMMAND) return 0;
    const id: i32 = @intCast(wp & 0xFFFF);
    const code = wp >> 16;
    switch (id) {
        IDOK => {
            c.rgbResult = swap(st.rgb);
            if (c.lpCustColors) |cust| for (st.custom, 0..) |v, i| {
                cust[i] = swap(v);
            };
            _ = u.EndDialog(h, 1);
        },
        IDCANCEL => _ = u.EndDialog(h, 0),
        COLOR_ADD => {
            st.custom[st.custom_at] = st.rgb;
            st.custom_at = (st.custom_at + 1) % 16;
            redraw(st);
        },
        COLOR_MIX => {}, // always open in full
        COLOR_RED, COLOR_GREEN, COLOR_BLUE, COLOR_HUE, COLOR_SAT, COLOR_LUM => if (code == EN_CHANGE and !st.updating) typed(st, id),
        else => return 0,
    }
    return 1;
}

// THE TEMPLATE (without the program's): built in memory

const Template = struct {
    buf: [3072]u8 align(4) = undefined,
    len: usize = 0,

    fn align4(t: *Template) void {
        while (t.len % 4 != 0) t.u8_(0);
    }

    fn u8_(t: *Template, v: u8) void {
        t.buf[t.len] = v;
        t.len += 1;
    }

    fn u16_(t: *Template, v: u16) void {
        std.mem.writeInt(u16, t.buf[t.len..][0..2], v, .little);
        t.len += 2;
    }

    fn u32_(t: *Template, v: u32) void {
        std.mem.writeInt(u32, t.buf[t.len..][0..4], v, .little);
        t.len += 4;
    }

    fn str(t: *Template, text: []const u8) void {
        var wide: [64]u16 = undefined;
        const n = w.toWide(text, &wide);
        for (wide[0..n]) |ch| t.u16_(ch);
        t.u16_(0);
    }

    fn item(t: *Template, style: u32, x: i16, y: i16, cx: i16, cy: i16, id: u16, class: u16, text: []const u8) void {
        t.align4();
        t.u32_(style | w.WS_CHILD | w.WS_VISIBLE);
        t.u32_(0);
        for ([_]i16{ x, y, cx, cy }) |v| t.u16_(@bitCast(v));
        t.u16_(id);
        t.u16_(0xFFFF);
        t.u16_(class);
        t.str(text);
        t.u16_(0);
    }
};

const DS_SETFONT = 0x40;
const DS_MODALFRAME = 0x80;
const WS_CAPTION = 0x00C00000;
const WS_SYSMENU = 0x00080000;
const WS_POPUP = 0x80000000;
const WS_TABSTOP = 0x00010000;
const WS_BORDER = 0x00800000;
const BS_DEFPUSHBUTTON = 1;
const SS_RIGHT = 2;
const ES_NUMBER = 0x2000;

fn template(t: *Template) void {
    t.u32_(DS_SETFONT | DS_MODALFRAME | WS_POPUP | WS_CAPTION | WS_SYSMENU);
    t.u32_(0);
    t.u16_(22); // items
    for ([_]i16{ 0, 0, 298, 184 }) |v| t.u16_(@bitCast(v));
    t.u16_(0);
    t.u16_(0);
    t.str("Color");
    t.u16_(8);
    t.str("MS Shell Dlg");
    t.item(0, 4, 4, 140, 9, 0xFFFF, 0x82, "&Basic colors:");
    t.item(0, 4, 14, 140, 86, COLOR_BOX1, 0x82, "");
    t.item(0, 4, 106, 140, 9, 0xFFFF, 0x82, "&Custom colors:");
    t.item(0, 4, 116, 140, 28, COLOR_CUSTOM1, 0x82, "");
    t.item(0, 152, 4, 118, 116, COLOR_RAINBOW, 0x82, "");
    t.item(0, 280, 4, 8, 116, COLOR_LUMSCROLL, 0x82, "");
    t.item(0, 152, 124, 40, 26, COLOR_CURRENT, 0x82, "");
    t.item(SS_RIGHT, 194, 126, 20, 9, 0xFFFF, 0x82, "Hu&e:");
    t.item(WS_BORDER | WS_TABSTOP | ES_NUMBER, 216, 124, 22, 12, COLOR_HUE, 0x81, "");
    t.item(SS_RIGHT, 194, 140, 20, 9, 0xFFFF, 0x82, "&Sat:");
    t.item(WS_BORDER | WS_TABSTOP | ES_NUMBER, 216, 138, 22, 12, COLOR_SAT, 0x81, "");
    t.item(SS_RIGHT, 194, 154, 20, 9, 0xFFFF, 0x82, "&Lum:");
    t.item(WS_BORDER | WS_TABSTOP | ES_NUMBER, 216, 152, 22, 12, COLOR_LUM, 0x81, "");
    t.item(SS_RIGHT, 243, 126, 24, 9, 0xFFFF, 0x82, "&Red:");
    t.item(WS_BORDER | WS_TABSTOP | ES_NUMBER, 269, 124, 22, 12, COLOR_RED, 0x81, "");
    t.item(SS_RIGHT, 243, 140, 24, 9, 0xFFFF, 0x82, "&Green:");
    t.item(WS_BORDER | WS_TABSTOP | ES_NUMBER, 269, 138, 22, 12, COLOR_GREEN, 0x81, "");
    t.item(SS_RIGHT, 243, 154, 24, 9, 0xFFFF, 0x82, "Bl&ue:");
    t.item(WS_BORDER | WS_TABSTOP | ES_NUMBER, 269, 152, 22, 12, COLOR_BLUE, 0x81, "");
    t.item(WS_TABSTOP, 152, 166, 142, 14, COLOR_ADD, 0x80, "&Add to Custom Colors");
    t.item(BS_DEFPUSHBUTTON | WS_TABSTOP, 4, 166, 44, 14, IDOK, 0x80, "OK");
    t.item(WS_TABSTOP, 52, 166, 44, 14, IDCANCEL, 0x80, "Cancel");
}

pub fn ChooseColorW(p: ?*anyopaque) callconv(cc) w.BOOL {
    const c: *CHOOSECOLORW = @ptrCast(@alignCast(p orelse return 0));
    const u = U() orelse return 0;
    if (current != null) return 0;
    var st: State = .{ .cc = c, .rgb = if (c.Flags & CC_RGBINIT != 0) swap(c.rgbResult) else 0, .hsl = undefined, .custom = @splat(0xFFFFFF) };
    st.hsl = toHsl(st.rgb);
    if (c.lpCustColors) |cust| for (cust, 0..) |v, i| {
        st.custom[i] = swap(v);
    };
    current = &st;
    defer current = null;
    // the program's template by name (with ENABLETEMPLATEHANDLE too, as
    // programs set both and mean the name), or in memory, else ours:
    const r = if (c.Flags & CC_ENABLETEMPLATE != 0 and c.lpTemplateName != null)
        u.DialogBoxParamW(c.hInstance, c.lpTemplateName, c.hwndOwner, proc, 0)
    else if (c.Flags & CC_ENABLETEMPLATEHANDLE != 0)
        u.DialogBoxIndirectParamW(0, @ptrFromInt(c.hInstance), c.hwndOwner, proc, 0)
    else blk: {
        var t: Template = .{};
        template(&t);
        break :blk u.DialogBoxIndirectParamW(0, &t.buf, c.hwndOwner, proc, 0);
    };
    return @intFromBool(r == 1);
}
