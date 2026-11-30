// PROPERTY SHEETS (PropertySheet): a modal dialog of pages in a tab
// control, OK, Cancel, Apply (and Help) below. Each page is the program's
// dialog (its template from the resources, or given), a child of the
// sheet, told PSN_SETACTIVE, PSN_KILLACTIVE, PSN_APPLY and PSN_RESET
// and answering through DWLP_MSGRESULT, as on Windows. A page's
// PSM_CHANGED enables Apply. Not here yet: wizards, modeless sheets,
// page icons and the sheet's callback.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../comctl.zig");
const w = zdos.win32;
const cc = core.cc;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const HANDLE = w.HANDLE;
const a = core.a;
const U = w.WM_USER;

const PSH_PROPTITLE = 0x0001;
const PSH_USEHICON = 0x0002;
const PSH_PROPSHEETPAGE = 0x0008;
const PSH_NOAPPLYNOW = 0x0080;
const PSH_USEPSTARTPAGE = 0x0040;
const PSH_WIZARD = 0x0020;
const PSP_DLGINDIRECT = 0x0001;
const PSP_USETITLE = 0x0008;
const PSP_HASHELP = 0x0020;
const PSH_HASHELP = 0x0200;
const PSN_HELP: i32 = -205;
const IDHELP = 9;

const PSN_SETACTIVE: i32 = -200;
const PSN_KILLACTIVE: i32 = -201;
const PSN_APPLY: i32 = -202;
const PSN_RESET: i32 = -203;
const PSNRET_NOERROR = 0;

const PSM_SETCURSEL = U + 101;
const PSM_REMOVEPAGE = U + 102;
const PSM_ADDPAGE = U + 103;
const PSM_CHANGED = U + 104;
const PSM_RESTARTWINDOWS = U + 105;
const PSM_REBOOTSYSTEM = U + 106;
const PSM_CANCELTOCLOSE = U + 107;
const PSM_QUERYSIBLINGS = U + 108;
const PSM_UNCHANGED = U + 109;
const PSM_APPLY = U + 110;
const PSM_SETTITLEW = U + 120;
const PSM_PRESSBUTTON = U + 113;
const PSM_GETTABCONTROL = U + 116;
const PSM_GETCURRENTPAGEHWND = U + 118;
const PSM_SETCURSELID = U + 114;
const PSM_INDEXTOHWND = U + 130;
const PSM_HWNDTOINDEX = U + 129;

const TCM_INSERTITEMW = 0x133E;
const TCM_GETCURSEL = 0x130B;
const TCM_SETCURSEL = 0x130C;
const TCM_ADJUSTRECT = 0x1328;
const TCN_SELCHANGE: i32 = -551;
const TCN_SELCHANGING: i32 = -552;
const WM_NOTIFY = 0x004E;

const ID_TABS = 0x3020;
const ID_APPLY = 0x3021;
const IDOK = 1;
const IDCANCEL = 2;
const DWLP_MSGRESULT = 0;
const RT_DIALOG = 5;

// Windows' PROPSHEETPAGEW (dwSize says how much of it a program gives)
const PAGE = extern struct {
    dwSize: u32,
    dwFlags: u32,
    hInstance: HANDLE,
    pszTemplate: usize, // or pResource (PSP_DLGINDIRECT)
    hIcon: usize,
    pszTitle: usize,
    pfnDlgProc: ?w.DLGPROC,
    lParam: LPARAM,
    pfnCallback: usize,
    pcRefParent: usize,
    pszHeaderTitle: usize,
    pszHeaderSubTitle: usize,
    hActCtx: usize,
    hbmHeader: usize,
};

const HEADER = extern struct {
    dwSize: u32,
    dwFlags: u32,
    hwndParent: HWND,
    hInstance: HANDLE,
    hIcon: usize,
    pszCaption: ?[*:0]const u16,
    nPages: u32,
    nStartPage: usize, // or pStartPage
    pages: usize, // ppsp (PSH_PROPSHEETPAGE) or phpage
    pfnCallback: usize,
};

const NMHDR = extern struct { hwndFrom: HWND, idFrom: usize, code: i32 };
const PSHNOTIFY = extern struct { hdr: NMHDR, lParam: LPARAM };

const Page = struct {
    info: PAGE, // the program's, whole (zeros past its dwSize)
    hwnd: HWND = 0,
};

const Sheet = struct {
    pages: std.ArrayListUnmanaged(Page) = .empty,
    current: usize = 0,
    start: usize = 0,
    caption: [256]u16 = undefined,
    apply: bool = true,
    help: bool = false, // PSH_HASHELP or a page's PSP_HASHELP: Help shown
    result: isize = 0,
};

var sheet: ?*Sheet = null;

// A page's copy: the program's bytes, as many as its dwSize
fn pageOf(p: [*]const u8) PAGE {
    var out = std.mem.zeroes(PAGE);
    const size = @min(std.mem.readInt(u32, p[0..4], .little), @sizeOf(PAGE));
    @memcpy(std.mem.asBytes(&out)[0..size], p[0..size]);
    return out;
}

fn kernel() ?*const zdos.kernel_api.Api {
    const K = struct {
        var k: ?*const zdos.kernel_api.Api = null;
    };
    if (K.k == null) K.k = zdos.library(zdos.kernel_api.Api, "KERNEL") catch null;
    return K.k;
}

// The page's dialog template: given, or the program's DIALOG resource
fn templateOf(p: *const PAGE) ?[*]const u8 {
    if (p.dwFlags & PSP_DLGINDIRECT != 0) return @ptrFromInt(p.pszTemplate);
    const k = kernel() orelse return null;
    // MAKEINTRESOURCE: a number where a pointer goes (not aligned):
    var kind: usize = RT_DIALOG;
    _ = &kind;
    const r = k.FindResourceW(p.hInstance, @ptrFromInt(p.pszTemplate), @ptrFromInt(kind));
    if (r == 0) return null;
    return @ptrCast(k.LockResource(k.LoadResource(p.hInstance, r)) orelse return null);
}

fn notifyPage(h: HWND, pg: *Page, code: i32, lp: LPARAM) isize {
    if (pg.hwnd == 0) return 0;
    var nm: PSHNOTIFY = .{ .hdr = .{ .hwndFrom = h, .idFrom = 0, .code = code }, .lParam = lp };
    _ = core.user.SetWindowLongPtrW(pg.hwnd, DWLP_MSGRESULT, 0);
    _ = core.user.SendMessageW(pg.hwnd, WM_NOTIFY, 0, @bitCast(@intFromPtr(&nm)));
    return core.user.GetWindowLongPtrW(pg.hwnd, DWLP_MSGRESULT);
}

// The display area of the tab control, in the sheet's client area
fn pageArea(h: HWND) w.RECT {
    const tabs = core.user.GetDlgItem(h, ID_TABS);
    var r: w.RECT = undefined;
    _ = core.user.GetWindowRect(tabs, &r);
    var p: w.POINT = .{ .x = r.left, .y = r.top };
    _ = core.user.ScreenToClient(h, &p);
    var area = w.RECT.xywh(p.x, p.y, r.width(), r.height());
    _ = core.user.SendMessageW(tabs, TCM_ADJUSTRECT, 0, @bitCast(@intFromPtr(&area)));
    return area;
}

fn show(h: HWND, st: *Sheet, i: usize) void {
    if (i >= st.pages.items.len) return;
    const area = pageArea(h);
    for (st.pages.items, 0..) |*pg, k| {
        if (pg.hwnd == 0) continue;
        if (k == i) {
            // on top of the tabs (their WS_CLIPSIBLINGS keeps them off it):
            _ = core.user.SetWindowPos(pg.hwnd, 0, area.left, area.top, area.width(), area.height(), w.SWP_NOACTIVATE);
            _ = core.user.ShowWindow(pg.hwnd, w.SW_SHOW);
        } else _ = core.user.ShowWindow(pg.hwnd, w.SW_HIDE);
    }
    st.current = i;
    _ = core.user.SendDlgItemMessageW(h, ID_TABS, TCM_SETCURSEL, i, 0);
    _ = notifyPage(h, &st.pages.items[i], PSN_SETACTIVE, 0);
    // Help for the page if it has it (PSH_HASHELP alone: for all):
    const page_help = st.pages.items[i].info.dwFlags & PSP_HASHELP != 0;
    _ = core.user.EnableWindow(core.user.GetDlgItem(h, IDHELP), @intFromBool(page_help or !anyPageHelp(st)));
}

fn anyPageHelp(st: *const Sheet) bool {
    for (st.pages.items) |pg| if (pg.info.dwFlags & PSP_HASHELP != 0) return true;
    return false;
}

// The pages made, the tabs named, the sheet sized to the largest page
fn setup(h: HWND, st: *Sheet) void {
    var pw: i32 = core.px(h, 200);
    var ph: i32 = core.px(h, 120);
    const tabs = core.user.GetDlgItem(h, ID_TABS);
    for (st.pages.items, 0..) |*pg, i| {
        const tpl = templateOf(&pg.info) orelse continue;
        pg.hwnd = core.user.CreateDialogIndirectParamW(pg.info.hInstance, tpl, h, pg.info.pfnDlgProc, @bitCast(@intFromPtr(&pg.info)));
        if (pg.hwnd == 0) continue;
        // as Windows' sheet: a page enabled whatever its template says:
        _ = core.user.EnableWindow(pg.hwnd, 1);
        _ = core.user.ShowWindow(pg.hwnd, w.SW_HIDE);
        var r: w.RECT = undefined;
        _ = core.user.GetWindowRect(pg.hwnd, &r);
        pw = @max(pw, r.width());
        ph = @max(ph, r.height());
        // its tab: the title given, else the page dialog's caption:
        var title: [128]u16 = undefined;
        title[0] = 0;
        if (pg.info.dwFlags & PSP_USETITLE != 0 and pg.info.pszTitle >= 0x10000) {
            const t: [*:0]const u16 = @ptrFromInt(pg.info.pszTitle);
            const n = @min(std.mem.len(t), title.len - 1);
            @memcpy(title[0..n], t[0..n]);
            title[n] = 0;
        } else if (pg.info.dwFlags & PSP_USETITLE != 0) {
            _ = core.user.LoadStringW(pg.info.hInstance, @intCast(pg.info.pszTitle), &title, title.len);
        } else _ = core.user.GetWindowTextW(pg.hwnd, &title, title.len);
        var item: extern struct { mask: u32, dwState: u32, dwStateMask: u32, pszText: [*]u16, cchTextMax: i32, iImage: i32, lParam: LPARAM } = .{ .mask = 1, .dwState = 0, .dwStateMask = 0, .pszText = &title, .cchTextMax = 0, .iImage = -1, .lParam = 0 };
        _ = core.user.SendMessageW(tabs, TCM_INSERTITEMW, i, @bitCast(@intFromPtr(&item)));
    }
    // the tab control around the pages, the buttons under it;
    // Windows' sheet: 7 around, buttons 75 by 23, 6 apart:
    const m = core.px(h, 7);
    var tr = w.RECT.xywh(0, 0, pw, ph);
    _ = core.user.SendMessageW(tabs, TCM_ADJUSTRECT, 1, @bitCast(@intFromPtr(&tr)));
    _ = core.user.MoveWindow(tabs, m, m, tr.width(), tr.height(), 1);
    const bw = core.px(h, 75);
    const bh = core.px(h, 23);
    const gap = core.px(h, 6);
    const cw = tr.width() + 2 * m;
    const by = m + tr.height() + m;
    // OK, Cancel, Apply, Help from the right, those shown:
    var ids: [4]i32 = undefined;
    var shown: usize = 0;
    for ([_]i32{ IDOK, IDCANCEL, ID_APPLY, IDHELP }) |id| {
        const on = switch (id) {
            ID_APPLY => st.apply,
            IDHELP => st.help,
            else => true,
        };
        if (on) {
            ids[shown] = id;
            shown += 1;
        } else _ = core.user.ShowWindow(core.user.GetDlgItem(h, id), w.SW_HIDE);
    }
    var bx = cw - m - bw;
    var k: usize = shown;
    while (k > 0) {
        k -= 1;
        _ = core.user.MoveWindow(core.user.GetDlgItem(h, ids[k]), bx, by, bw, bh, 1);
        bx -= bw + gap;
    }
    _ = core.user.EnableWindow(core.user.GetDlgItem(h, ID_APPLY), 0);
    // the window to that client size, centred over its owner:
    var wr = w.RECT.xywh(0, 0, cw, by + bh + m);
    _ = core.user.AdjustWindowRectEx(&wr, @bitCast(core.user.GetWindowLongW(h, w.GWL_STYLE)), 0, 0);
    var over: w.RECT = undefined;
    const owner = core.user.GetParent(h);
    if (owner == 0 or core.user.GetWindowRect(owner, &over) == 0) over = w.RECT.xywh(0, 0, core.user.GetSystemMetrics(0), core.user.GetSystemMetrics(1));
    _ = core.user.MoveWindow(h, over.left + @divTrunc(over.width() - wr.width(), 2), over.top + @divTrunc(over.height() - wr.height(), 2), wr.width(), wr.height(), 1);
    show(h, st, @min(st.start, st.pages.items.len -| 1));
}

// Every page applies (OK: lParam 1); false if one refused
fn applyAll(h: HWND, st: *Sheet, ok: bool) bool {
    if (notifyPage(h, &st.pages.items[st.current], PSN_KILLACTIVE, 0) != 0) return false;
    for (st.pages.items, 0..) |*pg, i| {
        if (notifyPage(h, pg, PSN_APPLY, @intFromBool(ok)) != PSNRET_NOERROR) {
            show(h, st, i);
            return false;
        }
    }
    _ = core.user.EnableWindow(core.user.GetDlgItem(h, ID_APPLY), 0);
    st.result = 1;
    return true;
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) isize {
    const st = sheet orelse return 0;
    switch (msg) {
        w.WM_INITDIALOG => {
            setup(h, st);
            return 0;
        },
        WM_NOTIFY => {
            const nm: *const NMHDR = @ptrFromInt(@as(usize, @bitCast(lp)));
            if (nm.idFrom != ID_TABS) return 0;
            if (nm.code == TCN_SELCHANGING) {
                const refuse = notifyPage(h, &st.pages.items[st.current], PSN_KILLACTIVE, 0) != 0;
                _ = core.user.SetWindowLongPtrW(h, DWLP_MSGRESULT, @intFromBool(refuse));
                return 1;
            }
            if (nm.code == TCN_SELCHANGE) {
                const i = core.user.SendDlgItemMessageW(h, ID_TABS, TCM_GETCURSEL, 0, 0);
                if (i >= 0) show(h, st, @intCast(i));
                return 1;
            }
        },
        w.WM_COMMAND => switch (wp & 0xFFFF) {
            IDOK => {
                if (applyAll(h, st, true)) _ = core.user.EndDialog(h, 1);
                return 1;
            },
            IDCANCEL => {
                for (st.pages.items) |*pg| _ = notifyPage(h, pg, PSN_RESET, 0);
                _ = core.user.EndDialog(h, st.result);
                return 1;
            },
            ID_APPLY => {
                _ = applyAll(h, st, false);
                return 1;
            },
            IDHELP => {
                _ = notifyPage(h, &st.pages.items[st.current], PSN_HELP, 0);
                return 1;
            },
            else => {},
        },
        PSM_CHANGED => {
            _ = core.user.EnableWindow(core.user.GetDlgItem(h, ID_APPLY), 1);
            return 1;
        },
        PSM_UNCHANGED => {
            _ = core.user.EnableWindow(core.user.GetDlgItem(h, ID_APPLY), 0);
            return 1;
        },
        PSM_SETCURSEL => {
            if (lp != 0) {
                for (st.pages.items, 0..) |pg, i| if (pg.hwnd == @as(HWND, @bitCast(lp))) show(h, st, i);
            } else show(h, st, wp);
            return 1;
        },
        PSM_SETCURSELID => return 0,
        PSM_GETTABCONTROL => {
            _ = core.user.SetWindowLongPtrW(h, DWLP_MSGRESULT, @bitCast(core.user.GetDlgItem(h, ID_TABS)));
            return 1;
        },
        PSM_GETCURRENTPAGEHWND => {
            _ = core.user.SetWindowLongPtrW(h, DWLP_MSGRESULT, @bitCast(st.pages.items[st.current].hwnd));
            return 1;
        },
        PSM_INDEXTOHWND => {
            const v: HWND = if (wp < st.pages.items.len) st.pages.items[wp].hwnd else 0;
            _ = core.user.SetWindowLongPtrW(h, DWLP_MSGRESULT, @bitCast(v));
            return 1;
        },
        PSM_QUERYSIBLINGS => {
            for (st.pages.items) |pg| if (pg.hwnd != 0) {
                const r = core.user.SendMessageW(pg.hwnd, PSM_QUERYSIBLINGS, wp, lp);
                if (r != 0) {
                    _ = core.user.SetWindowLongPtrW(h, DWLP_MSGRESULT, r);
                    return 1;
                }
            };
            return 1;
        },
        PSM_PRESSBUTTON => {
            const id: usize = switch (wp) {
                0 => 0, // PSBTN_BACK: none here
                5 => IDOK, // PSBTN_OK
                6 => IDCANCEL,
                7 => ID_APPLY,
                else => 0,
            };
            if (id != 0) _ = core.user.PostMessageW(h, w.WM_COMMAND, id, 0);
            return 1;
        },
        PSM_APPLY => return @intFromBool(applyAll(h, st, false)),
        PSM_CANCELTOCLOSE, PSM_RESTARTWINDOWS, PSM_REBOOTSYSTEM => return 1,
        PSM_SETTITLEW => {
            if (lp >= 0x10000) _ = core.user.SetWindowTextW(h, @ptrFromInt(@as(usize, @bitCast(lp))));
            return 1;
        },
        else => {},
    }
    return 0;
}

// THE SHEET'S TEMPLATE: the tab control and the buttons

const Template = struct {
    buf: [1024]u8 align(4) = undefined,
    len: usize = 0,

    fn put16(t: *Template, v: u16) void {
        std.mem.writeInt(u16, t.buf[t.len..][0..2], v, .little);
        t.len += 2;
    }

    fn put32(t: *Template, v: u32) void {
        std.mem.writeInt(u32, t.buf[t.len..][0..4], v, .little);
        t.len += 4;
    }

    fn wide(t: *Template, s: []const u8) void {
        for (s) |c| t.put16(c);
        t.put16(0);
    }

    fn item(t: *Template, style: u32, id: u16, class: []const u8, atom: u16, text: []const u8) void {
        while (t.len % 4 != 0) {
            t.buf[t.len] = 0;
            t.len += 1;
        }
        t.put32(style | w.WS_CHILD | w.WS_VISIBLE);
        t.put32(0);
        for (0..4) |_| t.put16(0);
        t.put16(id);
        if (atom != 0) {
            t.put16(0xFFFF);
            t.put16(atom);
        } else t.wide(class);
        t.wide(text);
        t.put16(0);
    }
};

fn buildTemplate(t: *Template, caption: []const u16) void {
    // DS_SETFONT, DS_MODALFRAME, WS_POPUP, WS_CAPTION, WS_SYSMENU:
    t.put32(0x40 | 0x80 | 0x80000000 | 0x00C00000 | 0x00080000);
    t.put32(0);
    t.put16(5);
    for ([_]u16{ 0, 0, 300, 200 }) |v| t.put16(v);
    t.put16(0);
    t.put16(0);
    for (caption) |c| t.put16(c);
    t.put16(0);
    t.put16(8);
    t.wide("MS Shell Dlg");
    // WS_TABSTOP, WS_CLIPSIBLINGS (not over the page):
    t.item(0x00010000 | 0x04000000, ID_TABS, "SysTabControl32", 0, "");
    t.item(0x00010000 | 1, IDOK, "", 0x80, "OK"); // BS_DEFPUSHBUTTON
    t.item(0x00010000, IDCANCEL, "", 0x80, "Cancel");
    t.item(0x00010000, ID_APPLY, "", 0x80, "Apply");
    t.item(0x00010000, IDHELP, "", 0x80, "Help");
}

pub fn PropertySheetW(hdr_p: ?*const anyopaque) callconv(cc) isize {
    const p: [*]const u8 = @ptrCast(hdr_p orelse return -1);
    if (!core.setup() or sheet != null) return -1;
    var hdr = std.mem.zeroes(HEADER);
    const size = @min(std.mem.readInt(u32, p[0..4], .little), @sizeOf(HEADER));
    @memcpy(std.mem.asBytes(&hdr)[0..size], p[0..size]);
    if (hdr.dwFlags & PSH_WIZARD != 0) return -1;
    var st: Sheet = .{ .apply = hdr.dwFlags & PSH_NOAPPLYNOW == 0 };
    defer st.pages.deinit(a);
    var at: [*]const u8 = @ptrFromInt(hdr.pages);
    for (0..hdr.nPages) |_| {
        if (hdr.dwFlags & PSH_PROPSHEETPAGE != 0) {
            const pg = pageOf(at);
            st.pages.append(a, .{ .info = pg }) catch return -1;
            at += pg.dwSize;
        } else {
            const handle = std.mem.readInt(usize, at[0..@sizeOf(usize)], .little);
            if (handle != 0) st.pages.append(a, .{ .info = @as(*const PAGE, @ptrFromInt(handle)).* }) catch return -1;
            at += @sizeOf(usize);
        }
    }
    if (st.pages.items.len == 0) return -1;
    st.help = hdr.dwFlags & PSH_HASHELP != 0 or anyPageHelp(&st);
    if (hdr.dwFlags & PSH_USEPSTARTPAGE == 0) st.start = hdr.nStartPage;
    // the caption (PSH_PROPTITLE: "Properties for ..."):
    var cap: [200]u16 = undefined;
    var n: usize = 0;
    if (hdr.dwFlags & PSH_PROPTITLE != 0) {
        for ("Properties for ") |c| {
            cap[n] = c;
            n += 1;
        }
    }
    if (hdr.pszCaption) |c| if (@intFromPtr(c) >= 0x10000) {
        const s = std.mem.span(c);
        const k = @min(s.len, cap.len - n);
        @memcpy(cap[n..][0..k], s[0..k]);
        n += k;
    };
    var t: Template = .{};
    buildTemplate(&t, cap[0..n]);
    sheet = &st;
    defer sheet = null;
    const r = core.user.DialogBoxIndirectParamW(hdr.hInstance, &t.buf, hdr.hwndParent, proc, 0);
    for (st.pages.items) |pg| if (pg.hwnd != 0) {
        _ = core.user.DestroyWindow(pg.hwnd);
    };
    return if (r < 0) -1 else r;
}

// A page made ahead (PSH_PROPSHEETPAGE not set): its copy, freed by
// DestroyPropertySheetPage
pub fn CreatePropertySheetPageW(p: ?*const anyopaque) callconv(cc) usize {
    const src: [*]const u8 = @ptrCast(p orelse return 0);
    const pg = a.create(PAGE) catch return 0;
    pg.* = pageOf(src);
    return @intFromPtr(pg);
}

pub fn DestroyPropertySheetPage(h: usize) callconv(cc) w.BOOL {
    if (h == 0) return 0;
    a.destroy(@as(*PAGE, @ptrFromInt(h)));
    return 1;
}

// A FORMS: the same structures with ANSI (UTF-8) strings, made wide.
// A page made ahead keeps its strings for the program's life

// A string field made wide (a resource ID stays); 0: no memory
fn wideOf(v: usize) usize {
    if (v < 0x10000) return v;
    const s = std.mem.span(@as([*:0]const u8, @ptrFromInt(v)));
    const buf = a.alloc(u16, s.len + 1) catch return 0;
    const n = w.toWide(s, buf);
    buf[n] = 0;
    return @intFromPtr(buf.ptr);
}

fn freeWide(old: usize, v: usize) void {
    if (v < 0x10000 or v == old) return;
    const s = std.mem.span(@as([*:0]u16, @ptrFromInt(v)));
    a.free(s.ptr[0 .. s.len + 1]);
}

// pg's strings made wide in place (its fields past dwSize are 0)
fn widenPage(pg: *PAGE) void {
    if (pg.dwFlags & PSP_DLGINDIRECT == 0) pg.pszTemplate = wideOf(pg.pszTemplate);
    pg.pszTitle = wideOf(pg.pszTitle);
    pg.pszHeaderTitle = wideOf(pg.pszHeaderTitle);
    pg.pszHeaderSubTitle = wideOf(pg.pszHeaderSubTitle);
}

fn freePage(src: *const PAGE, pg: *const PAGE) void {
    if (pg.dwFlags & PSP_DLGINDIRECT == 0) freeWide(src.pszTemplate, pg.pszTemplate);
    freeWide(src.pszTitle, pg.pszTitle);
    freeWide(src.pszHeaderTitle, pg.pszHeaderTitle);
    freeWide(src.pszHeaderSubTitle, pg.pszHeaderSubTitle);
}

pub fn CreatePropertySheetPageA(p: ?*const anyopaque) callconv(cc) usize {
    const src: [*]const u8 = @ptrCast(p orelse return 0);
    const pg = a.create(PAGE) catch return 0;
    pg.* = pageOf(src);
    widenPage(pg);
    return @intFromPtr(pg);
}

// The header and its pages (PSH_PROPSHEETPAGE: each as long as its
// dwSize says) copied wide; pages made ahead are wide already
pub fn PropertySheetA(hdr_p: ?*const anyopaque) callconv(cc) isize {
    const p: [*]const u8 = @ptrCast(hdr_p orelse return -1);
    const size = @min(std.mem.readInt(u32, p[0..4], .little), @sizeOf(HEADER));
    var hdr = std.mem.zeroes(HEADER);
    @memcpy(std.mem.asBytes(&hdr)[0..size], p[0..size]);
    const caption: usize = @intFromPtr(hdr.pszCaption);
    const wcap = wideOf(caption);
    defer freeWide(caption, wcap);
    hdr.pszCaption = @ptrFromInt(wcap);
    if (hdr.dwFlags & PSH_PROPSHEETPAGE == 0 or hdr.nPages == 0) return PropertySheetW(&hdr);
    // the pages, each at its own size, made wide:
    var total: usize = 0;
    var at: [*]const u8 = @ptrFromInt(hdr.pages);
    for (0..hdr.nPages) |_| {
        const n = std.mem.readInt(u32, at[0..4], .little);
        total += n;
        at += n;
    }
    const copy = a.alignedAlloc(u8, @alignOf(PAGE), total) catch return -1;
    defer a.free(copy);
    @memcpy(copy, @as([*]const u8, @ptrFromInt(hdr.pages))[0..total]);
    var off: usize = 0;
    var src: [*]const u8 = @ptrFromInt(hdr.pages);
    for (0..hdr.nPages) |_| {
        const n = std.mem.readInt(u32, src[0..4], .little);
        var pg = pageOf(src);
        widenPage(&pg);
        @memcpy(copy[off..][0..@min(n, @sizeOf(PAGE))], std.mem.asBytes(&pg)[0..@min(n, @sizeOf(PAGE))]);
        off += n;
        src += n;
    }
    const orig = hdr.pages;
    hdr.pages = @intFromPtr(copy.ptr);
    const r = PropertySheetW(&hdr);
    // the strings made wide freed again:
    off = 0;
    src = @ptrFromInt(orig);
    for (0..hdr.nPages) |_| {
        const n = std.mem.readInt(u32, src[0..4], .little);
        const before = pageOf(src);
        const after = pageOf(copy[off..].ptr);
        freePage(&before, &after);
        off += n;
        src += n;
    }
    return r;
}
