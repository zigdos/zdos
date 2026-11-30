// FIND AND REPLACE (FindText, ReplaceText): modeless dialogs in
// Windows' layout and control ids. Each button tells the owner by
// the registered message "commdlg_FindReplace" with the FINDREPLACE
// (FR_FINDNEXT, FR_REPLACE, FR_REPLACEALL; FR_DIALOGTERM on closing),
// its text and FR_DOWN / FR_MATCHCASE / FR_WHOLEWORD set as the
// dialog has them. The program's hook (FR_ENABLEHOOK) sees each
// message first; its templates aren't used (this library's is).
// A: the same, the strings UTF-8. Also GetFileTitle.
const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const cc = w.cc;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;

const HOOK = *const fn (HWND, UINT, WPARAM, LPARAM) callconv(cc) usize;

// FINDREPLACEW; FINDREPLACEA has the same layout
const FINDREPLACE = extern struct {
    lStructSize: u32,
    hwndOwner: HWND,
    hInstance: w.HANDLE,
    Flags: u32,
    lpstrFindWhat: ?[*]u8,
    lpstrReplaceWith: ?[*]u8,
    wFindWhatLen: u16,
    wReplaceWithLen: u16,
    lCustData: LPARAM,
    lpfnHook: ?HOOK,
    lpTemplateName: ?*const anyopaque,
};

const FR_DOWN: u32 = 0x1;
const FR_WHOLEWORD: u32 = 0x2;
const FR_MATCHCASE: u32 = 0x4;
const FR_FINDNEXT: u32 = 0x8;
const FR_REPLACE: u32 = 0x10;
const FR_REPLACEALL: u32 = 0x20;
const FR_DIALOGTERM: u32 = 0x40;
const FR_ENABLEHOOK: u32 = 0x100;
const FR_NOUPDOWN: u32 = 0x400;
const FR_NOMATCHCASE: u32 = 0x800;
const FR_NOWHOLEWORD: u32 = 0x1000;
const FR_HIDEUPDOWN: u32 = 0x4000;
const FR_HIDEMATCHCASE: u32 = 0x8000;
const FR_HIDEWHOLEWORD: u32 = 0x10000;

// the controls' ids (Windows' dlgs.h)
const IDOK = 1;
const IDCANCEL = 2;
const psh1 = 0x400;
const psh2 = 0x401;
const chx1 = 0x410;
const chx2 = 0x411;
const rad1 = 0x420;
const rad2 = 0x421;
const grp1 = 0x430;
const stc1 = 0x440;
const stc2 = 0x441;
const edt1 = 0x480;
const edt2 = 0x481;

var user: ?*const zdos.user_api.Api = null;

fn U() ?*const zdos.user_api.Api {
    if (user == null) user = zdos.library(zdos.user_api.Api, "USER") catch null;
    return user;
}

// THE OPEN DIALOGS: a few at once (one find, one replace, as a rule)

const Open = struct { h: HWND = 0, fr: ?*FINDREPLACE = null, wide: bool = true, replace: bool = false };
var open: [4]Open = @splat(.{});
var pending: ?Open = null; // between CreateDialog and WM_INITDIALOG
var message: UINT = 0;

fn find(h: HWND) ?*Open {
    for (&open) |*o| if (o.h == h and o.fr != null) return o;
    return null;
}

// The edit's text into the program's buffer (UTF-16 or UTF-8)
fn take(u: *const zdos.user_api.Api, h: HWND, id: i32, out: ?[*]u8, len: u16, wide: bool) void {
    const o = out orelse return;
    if (len == 0) return;
    var wb: [1024]u16 = undefined;
    const n = u.GetDlgItemTextW(h, id, &wb, wb.len);
    if (wide) {
        const p: [*]u16 = @ptrCast(@alignCast(o));
        const k = @min(n, len - 1);
        @memcpy(p[0..k], wb[0..k]);
        p[k] = 0;
        return;
    }
    var nb: [3072]u8 = undefined;
    const t = w.fromWide(&wb, @intCast(n), &nb);
    const k = @min(t.len, len - 1);
    @memcpy(o[0..k], t[0..k]);
    o[k] = 0;
}

// The program's text into the edit
fn put(u: *const zdos.user_api.Api, h: HWND, id: i32, in: ?[*]u8, wide: bool) void {
    const p = in orelse return;
    if (wide) {
        _ = u.SetDlgItemTextW(h, id, @ptrCast(@alignCast(p)));
        return;
    }
    var wb: [1024]u16 = undefined;
    const t = std.mem.span(@as([*:0]const u8, @ptrCast(p)));
    wb[w.toWide(t, wb[0 .. wb.len - 1])] = 0;
    _ = u.SetDlgItemTextW(h, id, @ptrCast(&wb));
}

fn tell(u: *const zdos.user_api.Api, o: *Open, what: u32) void {
    const fr = o.fr.?;
    take(u, o.h, edt1, fr.lpstrFindWhat, fr.wFindWhatLen, o.wide);
    if (o.replace) take(u, o.h, edt2, fr.lpstrReplaceWith, fr.wReplaceWithLen, o.wide);
    var f = fr.Flags & ~(FR_FINDNEXT | FR_REPLACE | FR_REPLACEALL | FR_DIALOGTERM | FR_DOWN | FR_MATCHCASE | FR_WHOLEWORD);
    f |= what;
    if (u.IsDlgButtonChecked(o.h, chx1) != 0) f |= FR_WHOLEWORD;
    if (u.IsDlgButtonChecked(o.h, chx2) != 0) f |= FR_MATCHCASE;
    if (o.replace or u.IsDlgButtonChecked(o.h, rad2) != 0) f |= FR_DOWN;
    fr.Flags = f;
    _ = u.SendMessageW(fr.hwndOwner, message, 0, @bitCast(@intFromPtr(fr)));
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) isize {
    const u = U() orelse return 0;
    if (msg == w.WM_INITDIALOG) {
        const slot = for (&open) |*o| {
            if (o.fr == null) break o;
        } else return 0;
        slot.* = pending orelse return 0;
        slot.h = h;
        const fr = slot.fr.?;
        put(u, h, edt1, fr.lpstrFindWhat, slot.wide);
        if (slot.replace) put(u, h, edt2, fr.lpstrReplaceWith, slot.wide);
        _ = u.CheckDlgButton(h, chx1, @intFromBool(fr.Flags & FR_WHOLEWORD != 0));
        _ = u.CheckDlgButton(h, chx2, @intFromBool(fr.Flags & FR_MATCHCASE != 0));
        if (!slot.replace) _ = u.CheckDlgButton(h, if (fr.Flags & FR_DOWN != 0) rad2 else rad1, 1);
        for ([_][2]u32{ .{ chx1, FR_NOWHOLEWORD }, .{ chx2, FR_NOMATCHCASE }, .{ rad1, FR_NOUPDOWN }, .{ rad2, FR_NOUPDOWN }, .{ grp1, FR_NOUPDOWN } }) |x| {
            if (fr.Flags & x[1] != 0) _ = u.EnableWindow(u.GetDlgItem(h, @intCast(x[0])), 0);
        }
        for ([_][2]u32{ .{ chx1, FR_HIDEWHOLEWORD }, .{ chx2, FR_HIDEMATCHCASE }, .{ rad1, FR_HIDEUPDOWN }, .{ rad2, FR_HIDEUPDOWN }, .{ grp1, FR_HIDEUPDOWN } }) |x| {
            if (fr.Flags & x[1] != 0) _ = u.ShowWindow(u.GetDlgItem(h, @intCast(x[0])), 0);
        }
        if (fr.Flags & FR_ENABLEHOOK != 0) if (fr.lpfnHook) |f| return @bitCast(f(h, msg, wp, @bitCast(@intFromPtr(fr))));
        return 1;
    }
    const o = find(h) orelse return 0;
    const fr = o.fr.?;
    if (fr.Flags & FR_ENABLEHOOK != 0) if (fr.lpfnHook) |f| {
        if (f(h, msg, wp, lp) != 0) return 1;
    };
    switch (msg) {
        w.WM_COMMAND => {
            const id: i32 = @intCast(wp & 0xFFFF);
            switch (id) {
                IDOK => tell(u, o, FR_FINDNEXT),
                psh1 => if (o.replace) tell(u, o, FR_REPLACE),
                psh2 => if (o.replace) tell(u, o, FR_REPLACEALL),
                IDCANCEL => close(u, o),
                else => return 0,
            }
            return 1;
        },
        w.WM_CLOSE => {
            close(u, o);
            return 1;
        },
        else => {},
    }
    return 0;
}

fn close(u: *const zdos.user_api.Api, o: *Open) void {
    const fr = o.fr.?;
    fr.Flags = (fr.Flags & ~(FR_FINDNEXT | FR_REPLACE | FR_REPLACEALL)) | FR_DIALOGTERM;
    const h = o.h;
    o.* = .{};
    _ = u.SendMessageW(fr.hwndOwner, message, 0, @bitCast(@intFromPtr(fr)));
    _ = u.DestroyWindow(h);
}

// THE TEMPLATES, in memory

const Template = struct {
    buf: [1536]u8 align(4) = undefined,
    len: usize = 0,

    fn u16_(t: *Template, v: u16) void {
        std.mem.writeInt(u16, t.buf[t.len..][0..2], v, .little);
        t.len += 2;
    }

    fn u32_(t: *Template, v: u32) void {
        std.mem.writeInt(u32, t.buf[t.len..][0..4], v, .little);
        t.len += 4;
    }

    fn str(t: *Template, text: []const u8) void {
        for (text) |c| t.u16_(c);
        t.u16_(0);
    }

    // a built-in class: 0x80 button, 0x81 edit, 0x82 static
    fn item(t: *Template, style: u32, x: i16, y: i16, cx: i16, cy: i16, id: u16, class: u16, text: []const u8) void {
        while (t.len % 4 != 0) {
            t.buf[t.len] = 0;
            t.len += 1;
        }
        t.u32_(style | w.WS_CHILD | w.WS_VISIBLE);
        t.u32_(0);
        for ([_]i16{ x, y, cx, cy }) |v| t.u16_(@bitCast(v));
        t.u16_(id);
        t.u16_(0xFFFF);
        t.u16_(class);
        t.str(text);
        t.u16_(0);
    }

    fn head(t: *Template, items: u16, cx: i16, cy: i16, caption: []const u8) void {
        // DS_SETFONT, DS_MODALFRAME, WS_POPUP, WS_CAPTION, WS_SYSMENU,
        // WS_VISIBLE (modeless: shown at once)
        t.u32_(0x40 | 0x80 | 0x80000000 | 0x00C00000 | 0x00080000 | 0x10000000);
        t.u32_(0);
        t.u16_(items);
        for ([_]i16{ 0, 0, cx, cy }) |v| t.u16_(@bitCast(v));
        t.u16_(0); // no menu
        t.u16_(0); // the dialog class
        t.str(caption);
        t.u16_(8);
        t.str("MS Shell Dlg");
    }
};

const WS_TABSTOP = 0x00010000;
const WS_GROUP = 0x00020000;
const WS_BORDER = 0x00800000;
const ES_AUTOHSCROLL = 0x80;
const BS_DEFPUSHBUTTON = 1;
const BS_AUTOCHECKBOX = 3;
const BS_GROUPBOX = 7;
const BS_AUTORADIOBUTTON = 9;

// Windows' layouts (dialog units)
fn findTemplate(t: *Template) void {
    t.head(9, 236, 62, "Find");
    t.item(0, 4, 8, 42, 8, stc1, 0x82, "Fi&nd what:");
    t.item(ES_AUTOHSCROLL | WS_BORDER | WS_TABSTOP | WS_GROUP, 47, 7, 128, 12, edt1, 0x81, "");
    t.item(BS_AUTOCHECKBOX | WS_TABSTOP | WS_GROUP, 4, 26, 100, 12, chx1, 0x80, "Match &whole word only");
    t.item(BS_AUTOCHECKBOX | WS_TABSTOP, 4, 42, 64, 12, chx2, 0x80, "Match &case");
    t.item(BS_GROUPBOX | WS_GROUP, 107, 26, 68, 28, grp1, 0x80, "Direction");
    t.item(BS_AUTORADIOBUTTON | WS_TABSTOP | WS_GROUP, 111, 38, 25, 12, rad1, 0x80, "&Up");
    t.item(BS_AUTORADIOBUTTON, 138, 38, 35, 12, rad2, 0x80, "&Down");
    t.item(BS_DEFPUSHBUTTON | WS_TABSTOP | WS_GROUP, 182, 5, 50, 14, IDOK, 0x80, "&Find Next");
    t.item(WS_TABSTOP, 182, 23, 50, 14, IDCANCEL, 0x80, "Cancel");
}

fn replaceTemplate(t: *Template) void {
    t.head(10, 230, 94, "Replace");
    t.item(0, 4, 9, 48, 8, stc1, 0x82, "Fi&nd what:");
    t.item(ES_AUTOHSCROLL | WS_BORDER | WS_TABSTOP | WS_GROUP, 54, 7, 114, 12, edt1, 0x81, "");
    t.item(0, 4, 26, 48, 8, stc2, 0x82, "Re&place with:");
    t.item(ES_AUTOHSCROLL | WS_BORDER | WS_TABSTOP | WS_GROUP, 54, 24, 114, 12, edt2, 0x81, "");
    t.item(BS_AUTOCHECKBOX | WS_TABSTOP | WS_GROUP, 5, 46, 104, 12, chx1, 0x80, "Match &whole word only");
    t.item(BS_AUTOCHECKBOX | WS_TABSTOP, 5, 62, 59, 12, chx2, 0x80, "Match &case");
    t.item(BS_DEFPUSHBUTTON | WS_TABSTOP | WS_GROUP, 174, 4, 50, 14, IDOK, 0x80, "&Find Next");
    t.item(WS_TABSTOP, 174, 21, 50, 14, psh1, 0x80, "&Replace");
    t.item(WS_TABSTOP, 174, 38, 50, 14, psh2, 0x80, "Replace &All");
    t.item(WS_TABSTOP, 174, 55, 50, 14, IDCANCEL, 0x80, "Cancel");
}

fn start(p: ?*anyopaque, wide: bool, replace: bool) HWND {
    const fr: *FINDREPLACE = @ptrCast(@alignCast(p orelse return 0));
    const u = U() orelse return 0;
    if (fr.hwndOwner == 0 or fr.lpstrFindWhat == null or fr.wFindWhatLen == 0) return 0;
    if (replace and fr.lpstrReplaceWith == null) return 0;
    if (message == 0) message = u.RegisterWindowMessageW(std.unicode.utf8ToUtf16LeStringLiteral("commdlg_FindReplace"));
    var t: Template = .{};
    if (replace) replaceTemplate(&t) else findTemplate(&t);
    pending = .{ .fr = fr, .wide = wide, .replace = replace };
    defer pending = null;
    return u.CreateDialogIndirectParamW(0, &t.buf, fr.hwndOwner, proc, 0);
}

pub fn FindTextW(p: ?*anyopaque) callconv(cc) HWND {
    return start(p, true, false);
}

pub fn FindTextA(p: ?*anyopaque) callconv(cc) HWND {
    return start(p, false, false);
}

pub fn ReplaceTextW(p: ?*anyopaque) callconv(cc) HWND {
    return start(p, true, true);
}

pub fn ReplaceTextA(p: ?*anyopaque) callconv(cc) HWND {
    return start(p, false, true);
}

// GETFILETITLE: the name after the last \ / or :; 0, or the size
// needed with its terminator when cch is short, or -1 for no name
fn title(name: []const u8) ?[]const u8 {
    var i = name.len;
    while (i > 0) : (i -= 1) {
        const c = name[i - 1];
        if (c == '\\' or c == '/' or c == ':') break;
    }
    const t = name[i..];
    if (t.len == 0 or std.mem.indexOfAny(u8, t, "*?\"<>|") != null) return null;
    return t;
}

pub fn GetFileTitleW(file: ?[*:0]const u16, out: ?[*]u16, cch: u16) callconv(cc) i16 {
    var nb: [1024]u8 = undefined;
    const t = title(w.fromWide(file orelse return -1, -1, &nb)) orelse return -1;
    var wb: [1024]u16 = undefined;
    const n = w.toWide(t, &wb);
    if (out == null or cch < n + 1) return @intCast(n + 1);
    @memcpy(out.?[0..n], wb[0..n]);
    out.?[n] = 0;
    return 0;
}

pub fn GetFileTitleA(file: ?[*:0]const u8, out: ?[*]u8, cch: u16) callconv(cc) i16 {
    const t = title(std.mem.span(file orelse return -1)) orelse return -1;
    if (out == null or cch < t.len + 1) return @intCast(t.len + 1);
    @memcpy(out.?[0..t.len], t);
    out.?[t.len] = 0;
    return 0;
}
