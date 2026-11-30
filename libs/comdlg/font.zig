// THE FONT DIALOG (ChooseFont): a font's face, style and size;
// its effects (CF_EFFECTS: strikeout, underline, one of Windows' 16
// colours), its script (the LOGFONT's character set) and a sample.
// The controls are Windows' (cmb1 faces, cmb2 styles, cmb3 sizes,
// chx1, chx2, cmb4 colours, cmb5 scripts, stc5 the sample's place,
// stc6 the face's description). The template: this library's, or
// the program's with CF_ENABLETEMPLATE or CF_ENABLETEMPLATEHANDLE.
// The program's hook (CF_ENABLEHOOK) sees each message first,
// WM_INITDIALOG with the CHOOSEFONT.
// Faces: GDI's (CF_FIXEDPITCHONLY: one width).
// Sizes in points (CF_LIMITSIZE: nSizeMin to nSizeMax).
const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const cc = w.cc;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;

const CF_ENABLEHOOK: u32 = 0x00000008;
const CF_ENABLETEMPLATE: u32 = 0x00000010;
const CF_ENABLETEMPLATEHANDLE: u32 = 0x00000020;
const CF_INITTOLOGFONTSTRUCT: u32 = 0x00000040;
const CF_EFFECTS: u32 = 0x00000100;
const CF_LIMITSIZE: u32 = 0x00002000;
const CF_FIXEDPITCHONLY: u32 = 0x00004000;
const CF_NOSTYLESEL: u32 = 0x00100000;
const CF_NOSIZESEL: u32 = 0x00200000;
const CF_NOSCRIPTSEL: u32 = 0x00800000;

const BOLD_FONTTYPE: u16 = 0x0100;
const ITALIC_FONTTYPE: u16 = 0x0200;
const REGULAR_FONTTYPE: u16 = 0x0400;
const SCREEN_FONTTYPE: u16 = 0x2000;

const WM_CHOOSEFONT_GETLOGFONT = w.WM_USER + 1;
const WM_CHOOSEFONT_SETLOGFONT = w.WM_USER + 101;
const WM_CHOOSEFONT_SETFLAGS = w.WM_USER + 102;

// the controls' ids (dlgs.h)
const stc1 = 0x440;
const stc2 = 0x441;
const stc3 = 0x442;
const stc4 = 0x443;
const stc5 = 0x444;
const stc6 = 0x445;
const stc7 = 0x446;
const cmb4 = 0x473;
const cmb5 = 0x474;
const cmb1 = 0x470;
const cmb2 = 0x471;
const cmb3 = 0x472;
const grp1 = 0x430;
const grp2 = 0x431;
const chx1 = 0x410;
const chx2 = 0x411;
const IDOK = 1;
const IDCANCEL = 2;

const CB_ADDSTRING = 0x0143;
const CB_GETCURSEL = 0x0147;
const CB_GETLBTEXT = 0x0148;
const CB_RESETCONTENT = 0x014B;
const CB_FINDSTRINGEXACT = 0x0158;
const CB_SETCURSEL = 0x014E;
const CB_GETITEMDATA = 0x0150;
const CB_SETITEMDATA = 0x0151;
const CBN_SELCHANGE = 1;
const CBN_EDITCHANGE = 5;

const HOOK = *const fn (HWND, UINT, WPARAM, LPARAM) callconv(cc) usize;

pub const CHOOSEFONTW = extern struct {
    lStructSize: u32,
    hwndOwner: HWND,
    hDC: w.HDC,
    lpLogFont: ?*w.LOGFONTW,
    iPointSize: i32,
    Flags: u32,
    rgbColors: u32,
    lCustData: LPARAM,
    lpfnHook: ?HOOK,
    lpTemplateName: ?[*:0]const u16,
    hInstance: w.HANDLE,
    lpszStyle: ?[*:0]u16,
    nFontType: u16,
    pad: u16,
    nSizeMin: i32,
    nSizeMax: i32,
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

// THE CHOICE: one dialog at a time (it's modal)

const styles = [_][]const u8{ "Regular", "Italic", "Bold", "Bold Italic" };
const sizes = [_]i32{ 8, 9, 10, 11, 12, 14, 16, 18, 20, 22, 24, 26, 28, 36, 48, 72 };

// Windows' 16 colours (COLORREF: 0x00BBGGRR)
const colors = [_]struct { name: []const u8, ref: u32 }{
    .{ .name = "Black", .ref = 0x000000 },  .{ .name = "Maroon", .ref = 0x000080 },
    .{ .name = "Green", .ref = 0x008000 },  .{ .name = "Olive", .ref = 0x008080 },
    .{ .name = "Navy", .ref = 0x800000 },   .{ .name = "Purple", .ref = 0x800080 },
    .{ .name = "Teal", .ref = 0x808000 },   .{ .name = "Gray", .ref = 0x808080 },
    .{ .name = "Silver", .ref = 0xC0C0C0 }, .{ .name = "Red", .ref = 0x0000FF },
    .{ .name = "Lime", .ref = 0x00FF00 },   .{ .name = "Yellow", .ref = 0x00FFFF },
    .{ .name = "Blue", .ref = 0xFF0000 },   .{ .name = "Fuchsia", .ref = 0xFF00FF },
    .{ .name = "Aqua", .ref = 0xFFFF00 },   .{ .name = "White", .ref = 0xFFFFFF },
};

// Scripts: the character sets the installed fonts cover
const scripts = [_]struct { name: []const u8, charset: u8 }{
    .{ .name = "Western", .charset = 0 },
    .{ .name = "Central European", .charset = 238 },
    .{ .name = "Cyrillic", .charset = 204 },
    .{ .name = "Greek", .charset = 161 },
    .{ .name = "Turkish", .charset = 162 },
    .{ .name = "Baltic", .charset = 186 },
    .{ .name = "Vietnamese", .charset = 163 },
    .{ .name = "Hebrew", .charset = 177 },
};

const State = struct {
    cf: *CHOOSEFONTW,
    dpi: i32,
    sample: HWND = 0, // the sample's window (at stc5's place)
};

var current: ?*State = null;

fn send(h: HWND, id: i32, msg: UINT, wp: WPARAM, lp: LPARAM) isize {
    const u = U() orelse return 0;
    return u.SendDlgItemMessageW(h, id, msg, wp, lp);
}

fn addString(h: HWND, id: i32, text: []const u8) void {
    var wide: [128]u16 = undefined;
    _ = w.toWide(text[0..@min(text.len, 120)], &wide);
    _ = send(h, id, CB_ADDSTRING, 0, @bitCast(@intFromPtr(&wide)));
}

fn selectString(h: HWND, id: i32, text: []const u8) void {
    var wide: [128]u16 = undefined;
    _ = w.toWide(text[0..@min(text.len, 120)], &wide);
    const i = send(h, id, CB_FINDSTRINGEXACT, @bitCast(@as(isize, -1)), @bitCast(@intFromPtr(&wide)));
    if (i >= 0) {
        _ = send(h, id, CB_SETCURSEL, @bitCast(i), 0);
    } else if (U()) |u| {
        _ = u.SetDlgItemTextW(h, id, @ptrCast(&wide));
    }
}

// A combo box's choice: the selected line, else what's typed
fn textOf(h: HWND, id: i32, buf: []u8) []const u8 {
    const u = U() orelse return buf[0..0];
    var wide: [128]u16 = undefined;
    const i = send(h, id, CB_GETCURSEL, 0, 0);
    if (i >= 0) {
        const n = send(h, id, CB_GETLBTEXT, @bitCast(i), @bitCast(@intFromPtr(&wide)));
        if (n > 0) return w.fromWide(@ptrCast(&wide), @intCast(n), buf);
    }
    const n = u.GetDlgItemTextW(h, id, &wide, wide.len);
    return std.mem.trim(u8, w.fromWide(@ptrCast(&wide), @intCast(n), buf), " ");
}

const Faces = struct { h: HWND, fixed_only: bool };

fn eachFace(lf: *const w.LOGFONTW, _: *const w.TEXTMETRICW, _: u32, lp: isize) callconv(cc) i32 {
    const f: *const Faces = @ptrFromInt(@as(usize, @bitCast(lp)));
    if (f.fixed_only and lf.lfPitchAndFamily & 3 != 1) return 1; // FIXED_PITCH
    var buf: [64]u8 = undefined;
    const n = std.mem.indexOfScalar(u16, &lf.lfFaceName, 0) orelse lf.lfFaceName.len;
    addString(f.h, cmb1, w.fromWide(&lf.lfFaceName, @intCast(n), &buf));
    return 1;
}

fn fill(h: HWND, st: *State) void {
    const cf = st.cf;
    const g = G() orelse return;
    _ = send(h, cmb1, CB_RESETCONTENT, 0, 0);
    var faces: Faces = .{ .h = h, .fixed_only = cf.Flags & CF_FIXEDPITCHONLY != 0 };
    var want = std.mem.zeroes(w.LOGFONTW);
    want.lfCharSet = 1; // DEFAULT_CHARSET
    _ = g.EnumFontFamiliesExW(0, &want, eachFace, @bitCast(@intFromPtr(&faces)), 0);
    _ = send(h, cmb2, CB_RESETCONTENT, 0, 0);
    for (styles) |s| addString(h, cmb2, s);
    _ = send(h, cmb3, CB_RESETCONTENT, 0, 0);
    for (sizes) |pt| {
        if (cf.Flags & CF_LIMITSIZE != 0 and (pt < cf.nSizeMin or pt > cf.nSizeMax)) continue;
        var b: [8]u8 = undefined;
        addString(h, cmb3, std.fmt.bufPrint(&b, "{d}", .{pt}) catch continue);
    }
    // where it starts: the LOGFONT given, else Segoe UI 9 (the
    // program's point size, if any):
    var face: []const u8 = "Segoe UI";
    var fb: [64]u8 = undefined;
    var pt: i32 = if (cf.iPointSize > 0) @divTrunc(cf.iPointSize + 5, 10) else 9;
    var bold = false;
    var italic = false;
    if (cf.Flags & CF_INITTOLOGFONTSTRUCT != 0) if (cf.lpLogFont) |lf| {
        const n = std.mem.indexOfScalar(u16, &lf.lfFaceName, 0) orelse lf.lfFaceName.len;
        if (n > 0) face = w.fromWide(&lf.lfFaceName, @intCast(n), &fb);
        if (lf.lfHeight != 0) pt = @divTrunc(@as(i32, @intCast(@abs(lf.lfHeight))) * 72 + @divTrunc(st.dpi, 2), st.dpi);
        bold = lf.lfWeight >= 600;
        italic = lf.lfItalic != 0;
        if (U()) |u| {
            _ = u.CheckDlgButton(h, chx1, lf.lfStrikeOut);
            _ = u.CheckDlgButton(h, chx2, lf.lfUnderline);
        }
    };
    selectString(h, cmb1, face);
    _ = send(h, cmb2, CB_SETCURSEL, @as(usize, @intFromBool(bold)) * 2 + @intFromBool(italic), 0);
    var sb: [8]u8 = undefined;
    selectString(h, cmb3, std.fmt.bufPrint(&sb, "{d}", .{pt}) catch "9");
    if (U()) |u| if (cf.Flags & CF_EFFECTS == 0) {
        for ([_]i32{ chx1, chx2, grp1, stc4, cmb4 }) |id| {
            const c = u.GetDlgItem(h, id);
            if (c != 0) _ = u.ShowWindow(c, 0);
        }
    };
    // the colour: one of the 16, else the program's as "Custom":
    _ = send(h, cmb4, CB_RESETCONTENT, 0, 0);
    var color_at: isize = -1;
    for (colors, 0..) |c, i| {
        addString(h, cmb4, c.name);
        _ = send(h, cmb4, CB_SETITEMDATA, i, @intCast(c.ref));
        if (c.ref == cf.rgbColors & 0xFFFFFF) color_at = @intCast(i);
    }
    if (color_at < 0) {
        addString(h, cmb4, "Custom");
        color_at = colors.len;
        _ = send(h, cmb4, CB_SETITEMDATA, colors.len, @intCast(cf.rgbColors & 0xFFFFFF));
    }
    _ = send(h, cmb4, CB_SETCURSEL, @bitCast(color_at), 0);
    // the script: the LOGFONT's character set (default: Western):
    _ = send(h, cmb5, CB_RESETCONTENT, 0, 0);
    const charset: u8 = if (cf.Flags & CF_INITTOLOGFONTSTRUCT != 0) (if (cf.lpLogFont) |lf| lf.lfCharSet else 0) else 0;
    var script_at: usize = 0;
    for (scripts, 0..) |s, i| {
        addString(h, cmb5, s.name);
        _ = send(h, cmb5, CB_SETITEMDATA, i, s.charset);
        if (s.charset == charset) script_at = i;
    }
    _ = send(h, cmb5, CB_SETCURSEL, script_at, 0);
    if (U()) |u| if (cf.Flags & CF_NOSCRIPTSEL != 0) {
        const c = u.GetDlgItem(h, cmb5);
        if (c != 0) _ = u.EnableWindow(c, 0);
    };
    describe(h);
    sample(h);
}

// stc6: what the face is (all of ZDOS's: TrueType, \SYSTEM\TTF)
fn describe(h: HWND) void {
    const u = U() orelse return;
    var wide: [128]u16 = undefined;
    _ = w.toWide("This is a TrueType font. This same font will be used on both your printer and your screen.", &wide);
    _ = u.SetDlgItemTextW(h, stc6, @ptrCast(&wide));
}

fn itemData(h: HWND, id: i32) ?usize {
    const i = send(h, id, CB_GETCURSEL, 0, 0);
    if (i < 0) return null;
    return @bitCast(send(h, id, CB_GETITEMDATA, @bitCast(i), 0));
}

// The sample's font: the choice's face, style and size (made anew
// each time, the last one deleted)
var sample_font: w.HGDIOBJ = 0;

fn sample(h: HWND) void {
    const u = U() orelse return;
    const st = current orelse return;
    if (G()) |g| {
        var lf: w.LOGFONTW = if (st.cf.lpLogFont) |p| p.* else std.mem.zeroes(w.LOGFONTW);
        if (take(h, st, &lf, false)) {
            const f = g.CreateFontIndirectW(&lf);
            if (f != 0) {
                if (sample_font != 0) _ = g.DeleteObject(sample_font);
                sample_font = f;
            }
        }
    }
    if (st.sample != 0) _ = u.InvalidateRect(st.sample, null, 1);
}

// THE SAMPLE: the font in its colour (CF_EFFECTS), centred, drawn
// here at stc5's place as Windows' dialog does

const sample_class = std.unicode.utf8ToUtf16LeStringLiteral("ZdosFontSample");
var sample_registered = false;

fn sampleProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) w.LRESULT {
    const u = U() orelse return 0;
    switch (msg) {
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => {
            var ps: w.PAINTSTRUCT = undefined;
            const dc = u.BeginPaint(h, &ps);
            defer _ = u.EndPaint(h, &ps);
            const g = G() orelse return 0;
            var r: w.RECT = undefined;
            _ = u.GetClientRect(h, &r);
            _ = g.zdos_gdi_fill_rect(dc, &r, g.zdos_gdi_sys_color_brush(15)); // COLOR_BTNFACE
            const st = current orelse return 0;
            const dlg = u.GetParent(h);
            const ink: u32 = if (st.cf.Flags & CF_EFFECTS != 0) @truncate(itemData(dlg, cmb4) orelse 0) else g.zdos_gdi_sys_color(8);
            // black on the dark theme's face: the theme's text instead:
            const color = if (ink == 0) g.zdos_gdi_sys_color(8) else ink;
            const old = if (sample_font != 0) g.SelectObject(dc, sample_font) else 0;
            _ = g.SetBkMode(dc, 1); // TRANSPARENT
            _ = g.SetTextColor(dc, color);
            var text: [16]u16 = undefined;
            const n = w.toWide("AaBbYyZz", &text);
            // DT_CENTER | DT_VCENTER | DT_SINGLELINE:
            _ = g.zdos_gdi_draw_text_w(dc, &text, @intCast(n), &r, 0x1 | 0x4 | 0x20);
            if (old != 0) _ = g.SelectObject(dc, old);
            return 0;
        },
        else => return u.DefWindowProcW(h, msg, wp, lp),
    }
}

// The sample's window at stc5's place (stc5 hidden)
fn placeSample(h: HWND, st: *State) void {
    const u = U() orelse return;
    const old = u.GetDlgItem(h, stc5);
    if (old == 0) return;
    if (!sample_registered) {
        var wc = std.mem.zeroes(w.WNDCLASSEXW);
        wc.cbSize = @sizeOf(w.WNDCLASSEXW);
        wc.lpfnWndProc = sampleProc;
        wc.lpszClassName = @intFromPtr(sample_class);
        if (u.RegisterClassExW(&wc) != 0) sample_registered = true;
    }
    var r: w.RECT = undefined;
    _ = u.GetWindowRect(old, &r);
    var pts = [2]w.POINT{ .{ .x = r.left, .y = r.top }, .{ .x = r.right, .y = r.bottom } };
    _ = u.MapWindowPoints(0, h, &pts, 2);
    _ = u.ShowWindow(old, 0);
    st.sample = u.CreateWindowExW(0, @intFromPtr(sample_class), null, w.WS_CHILD | w.WS_VISIBLE, pts[0].x, pts[0].y, pts[1].x - pts[0].x, pts[1].y - pts[0].y, h, 0, 0, 0);
}

// The choice into the LOGFONT and the CHOOSEFONT
fn take(h: HWND, st: *State, out: *w.LOGFONTW, apply: bool) bool {
    const cf = st.cf;
    var fb: [64]u8 = undefined;
    const face = textOf(h, cmb1, &fb);
    if (face.len == 0) return false;
    var sb: [32]u8 = undefined;
    const style = textOf(h, cmb2, &sb);
    var zb: [16]u8 = undefined;
    const size_text = textOf(h, cmb3, &zb);
    const pt_f = std.fmt.parseFloat(f32, size_text) catch return false;
    var pt: i32 = @intFromFloat(@round(pt_f * 10));
    if (cf.Flags & CF_LIMITSIZE != 0) pt = std.math.clamp(pt, cf.nSizeMin * 10, cf.nSizeMax * 10);
    if (pt <= 0) return false;
    const bold = std.ascii.indexOfIgnoreCase(style, "bold") != null;
    const italic = std.ascii.indexOfIgnoreCase(style, "italic") != null;
    const u = U() orelse return false;
    var lf = out.*;
    lf.lfHeight = -@divTrunc(pt * st.dpi + 360, 720);
    lf.lfWidth = 0;
    lf.lfWeight = if (bold) 700 else 400;
    lf.lfItalic = @intFromBool(italic);
    if (cf.Flags & CF_EFFECTS != 0) {
        lf.lfUnderline = @intFromBool(u.IsDlgButtonChecked(h, chx2) != 0);
        lf.lfStrikeOut = @intFromBool(u.IsDlgButtonChecked(h, chx1) != 0);
    }
    lf.lfFaceName = @splat(0);
    _ = w.toWide(face[0..@min(face.len, 31)], lf.lfFaceName[0..32]);
    if (itemData(h, cmb5)) |cs| lf.lfCharSet = @truncate(cs);
    out.* = lf;
    if (!apply) return true;
    if (cf.Flags & CF_EFFECTS != 0) if (itemData(h, cmb4)) |c| {
        cf.rgbColors = @truncate(c);
    };
    cf.iPointSize = pt;
    cf.nFontType = SCREEN_FONTTYPE | (if (bold) BOLD_FONTTYPE else REGULAR_FONTTYPE) | (if (italic) ITALIC_FONTTYPE else 0);
    return true;
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) isize {
    const st = current orelse return 0;
    const cf = st.cf;
    const u = U() orelse return 0;
    const hook: ?HOOK = if (cf.Flags & CF_ENABLEHOOK != 0) cf.lpfnHook else null;
    if (msg == w.WM_INITDIALOG) {
        placeSample(h, st);
        fill(h, st);
        if (hook) |f| return @bitCast(f(h, msg, wp, @bitCast(@intFromPtr(cf))));
        return 1;
    }
    // the hook's answer: a colour message's brush (WM_CTLCOLOR*) as it
    // is, else handled:
    if (hook) |f| {
        const r = f(h, msg, wp, lp);
        if (r != 0) return if (msg >= 0x0132 and msg <= 0x0138) @bitCast(r) else 1;
    }
    switch (msg) {
        w.WM_COMMAND => {
            const id: i32 = @intCast(wp & 0xFFFF);
            const code = wp >> 16;
            if (id == IDOK) {
                var lf: w.LOGFONTW = if (cf.lpLogFont) |p| p.* else std.mem.zeroes(w.LOGFONTW);
                if (!take(h, st, &lf, true)) return 1;
                if (cf.lpLogFont) |p| p.* = lf;
                _ = u.EndDialog(h, 1);
                return 1;
            }
            if (id == IDCANCEL) {
                _ = u.EndDialog(h, 0);
                return 1;
            }
            if ((id == cmb1 or id == cmb2 or id == cmb3 or id == cmb4 or id == cmb5) and (code == CBN_SELCHANGE or code == CBN_EDITCHANGE)) sample(h);
            if (id == chx1 or id == chx2) sample(h);
        },
        WM_CHOOSEFONT_GETLOGFONT => {
            const out: *w.LOGFONTW = @ptrFromInt(@as(usize, @bitCast(lp)));
            _ = take(h, st, out, true);
            return 1;
        },
        WM_CHOOSEFONT_SETLOGFONT => {
            if (cf.lpLogFont) |p| p.* = @as(*const w.LOGFONTW, @ptrFromInt(@as(usize, @bitCast(lp)))).*;
            cf.Flags |= CF_INITTOLOGFONTSTRUCT;
            fill(h, st);
            return 1;
        },
        WM_CHOOSEFONT_SETFLAGS => {
            cf.Flags = @truncate(@as(usize, @bitCast(lp)));
            return 1;
        },
        else => {},
    }
    return 0;
}

// THE TEMPLATE (without the program's): built in memory

const Template = struct {
    buf: [2048]u8 align(4) = undefined,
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
        for (wide[0..n]) |c| t.u16_(c);
        t.u16_(0);
    }

    // one of the built-in classes (0x80 button, 0x82 static, 0x85 combo box)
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
const WS_VSCROLL = 0x00200000;
const CBS_SIMPLE = 1;
const CBS_SORT = 0x100;
const CBS_DROPDOWNLIST = 3;
const BS_DEFPUSHBUTTON = 1;
const BS_AUTOCHECKBOX = 3;
const BS_GROUPBOX = 7;
const SS_CENTER = 1;

fn template(t: *Template) void {
    t.u32_(DS_SETFONT | DS_MODALFRAME | WS_POPUP | WS_CAPTION | WS_SYSMENU);
    t.u32_(0);
    t.u16_(18); // items
    for ([_]i16{ 0, 0, 243, 234 }) |v| t.u16_(@bitCast(v));
    t.u16_(0); // no menu
    t.u16_(0); // the dialog class
    t.str("Font");
    t.u16_(8);
    t.str("MS Shell Dlg");
    // Windows' layout: the three lists open, the effects and sample
    // under them, the description, the buttons:
    t.item(0, 7, 7, 98, 9, stc1, 0x82, "&Font:");
    t.item(CBS_SIMPLE | CBS_SORT | WS_VSCROLL | WS_TABSTOP, 7, 16, 98, 76, cmb1, 0x85, "");
    t.item(0, 114, 7, 74, 9, stc2, 0x82, "Font st&yle:");
    t.item(CBS_SIMPLE | WS_VSCROLL | WS_TABSTOP, 114, 16, 74, 76, cmb2, 0x85, "");
    t.item(0, 198, 7, 36, 9, stc3, 0x82, "&Size:");
    t.item(CBS_SIMPLE | WS_VSCROLL | WS_TABSTOP, 198, 16, 36, 76, cmb3, 0x85, "");
    t.item(BS_GROUPBOX, 7, 97, 98, 76, grp1, 0x80, "Effects");
    t.item(BS_AUTOCHECKBOX | WS_TABSTOP, 13, 111, 90, 10, chx1, 0x80, "Stri&keout");
    t.item(BS_AUTOCHECKBOX | WS_TABSTOP, 13, 127, 90, 10, chx2, 0x80, "&Underline");
    t.item(0, 13, 144, 89, 9, stc4, 0x82, "&Color:");
    t.item(CBS_DROPDOWNLIST | WS_VSCROLL | WS_TABSTOP, 13, 155, 85, 100, cmb4, 0x85, "");
    t.item(BS_GROUPBOX, 114, 97, 120, 43, grp2, 0x80, "Sample");
    t.item(SS_CENTER, 116, 106, 117, 33, stc5, 0x82, "AaBbYyZz");
    t.item(0, 7, 178, 227, 20, stc6, 0x82, "");
    t.item(0, 114, 145, 118, 9, stc7, 0x82, "Sc&ript:");
    t.item(CBS_DROPDOWNLIST | WS_VSCROLL | WS_TABSTOP, 114, 155, 120, 30, cmb5, 0x85, "");
    t.item(BS_DEFPUSHBUTTON | WS_TABSTOP, 130, 212, 50, 14, IDOK, 0x80, "OK");
    t.item(WS_TABSTOP, 184, 212, 50, 14, IDCANCEL, 0x80, "Cancel");
}

pub fn ChooseFontW(p: ?*anyopaque) callconv(cc) w.BOOL {
    const cf: *CHOOSEFONTW = @ptrCast(@alignCast(p orelse return 0));
    const u = U() orelse return 0;
    if (current != null) return 0;
    const dpi: i32 = blk: {
        const v = u.GetDpiForWindow(cf.hwndOwner);
        break :blk if (v > 0) @intCast(v) else 96;
    };
    var st: State = .{ .cf = cf, .dpi = dpi };
    current = &st;
    defer {
        current = null;
        if (sample_font != 0) if (G()) |g| {
            _ = g.DeleteObject(sample_font);
        };
        sample_font = 0;
    }
    // the program's template by name (with ENABLETEMPLATEHANDLE too, as
    // programs set both and mean the name), or in memory, else ours:
    const r = if (cf.Flags & CF_ENABLETEMPLATE != 0 and cf.lpTemplateName != null)
        u.DialogBoxParamW(cf.hInstance, cf.lpTemplateName, cf.hwndOwner, proc, 0)
    else if (cf.Flags & CF_ENABLETEMPLATEHANDLE != 0)
        u.DialogBoxIndirectParamW(0, @ptrFromInt(cf.hInstance), cf.hwndOwner, proc, 0)
    else blk: {
        var t: Template = .{};
        template(&t);
        break :blk u.DialogBoxIndirectParamW(0, &t.buf, cf.hwndOwner, proc, 0);
    };
    return @intFromBool(r == 1);
}
