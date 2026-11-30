// COMBOBOXEX (ComboBoxEx32): a COMBOBOX inside, items given as
// COMBOBOXEXITEM (text and lParam; no images or indents yet).
// Its CBN_ notifications go to the parent as the ComboBoxEx's; its
// edit field tells CBEN_BEGINEDIT (focus) and CBEN_ENDEDITW (Enter,
// Escape, focus lost).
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
const a = core.a;
const U = w.WM_USER;

const CBEM_INSERTITEMA = U + 1;
const CBEM_SETIMAGELIST = U + 2;
const CBEM_GETIMAGELIST = U + 3;
const CBEM_GETITEMA = U + 4;
const CBEM_SETITEMA = U + 5;
const CBEM_GETCOMBOCONTROL = U + 6;
const CBEM_GETEDITCONTROL = U + 7;
const CBEM_SETEXSTYLE = U + 8;
const CBEM_GETEXTENDEDSTYLE = U + 9;
const CBEM_HASEDITCHANGED = U + 10;
const CBEM_INSERTITEMW = U + 11;
const CBEM_SETITEMW = U + 12;
const CBEM_GETITEMW = U + 13;
const CBEM_SETEXTENDEDSTYLE = U + 14;
const CCM_SETUNICODEFORMAT = 0x2005;
const CBEIF_TEXT = 0x01;
const CBEIF_LPARAM = 0x20;
const CBEN_FIRST: i32 = -800;
const CBEN_BEGINEDIT = CBEN_FIRST - 4;
const CBEN_ENDEDITW = CBEN_FIRST - 6;
const CBENF_KILLFOCUS = 1;
const CBENF_RETURN = 2;
const CBENF_ESCAPE = 3;
const WM_NOTIFY = 0x004E;
const GWLP_WNDPROC = -4;
const VK_RETURN = 0x0D;
const VK_ESCAPE = 0x1B;

const COMBOBOXEXITEMW = extern struct {
    mask: UINT,
    iItem: isize,
    pszText: ?[*]u16,
    cchTextMax: i32,
    iImage: i32,
    iSelectedImage: i32,
    iOverlay: i32,
    iIndent: i32,
    lParam: LPARAM,
};

const NMHDR = extern struct { hwndFrom: HWND, idFrom: usize, code: i32 };
const NMCBEENDEDITW = extern struct { hdr: NMHDR, fChanged: w.BOOL, iNewSelection: i32, szText: [260]u16, iWhy: i32 };

const Ex = struct {
    combo: HWND = 0,
    edit: HWND = 0,
    edit_proc: usize = 0, // the edit's own window procedure
    list: usize = 0,
    ex: u32 = 0,
    changed: bool = false,
    editing: bool = false,
};

pub fn register() void {
    core.register("ComboBoxEx32", proc);
}

// The ComboBoxEx whose edit field h is: edit -> combo -> ComboBoxEx
fn ownerOfEdit(h: HWND) ?struct { h: HWND, ex: *Ex } {
    const combo = core.user.GetParent(h);
    const box = core.user.GetParent(combo);
    const ex = core.state(Ex, box) orelse return null;
    if (ex.edit != h) return null;
    return .{ .h = box, .ex = ex };
}

fn notify(box: HWND, nm: *NMHDR, code: i32) LRESULT {
    nm.hwndFrom = box;
    nm.idFrom = @intCast(core.user.GetDlgCtrlID(box));
    nm.code = code;
    return core.user.SendMessageW(core.user.GetParent(box), WM_NOTIFY, nm.idFrom, @bitCast(@intFromPtr(nm)));
}

fn endEdit(box: HWND, ex: *Ex, why: i32) bool {
    if (!ex.editing and why == CBENF_KILLFOCUS) return false;
    ex.editing = false;
    var nm: NMCBEENDEDITW = std.mem.zeroes(NMCBEENDEDITW);
    nm.fChanged = @intFromBool(ex.changed);
    nm.iNewSelection = @truncate(core.user.SendMessageW(ex.combo, w.CB_GETCURSEL, 0, 0));
    _ = core.user.GetWindowTextW(ex.edit, &nm.szText, nm.szText.len);
    nm.iWhy = why;
    ex.changed = false;
    // a nonzero answer: the edit keeps its text:
    return notify(box, &nm.hdr, CBEN_ENDEDITW) != 0;
}

fn editProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const o = ownerOfEdit(h) orelse return core.user.DefWindowProcW(h, msg, wp, lp);
    const old: w.WNDPROC = @ptrFromInt(o.ex.edit_proc);
    switch (msg) {
        w.WM_SETFOCUS => if (!o.ex.editing) {
            o.ex.editing = true;
            var nm: NMHDR = undefined;
            _ = notify(o.h, &nm, CBEN_BEGINEDIT);
        },
        w.WM_KILLFOCUS => _ = endEdit(o.h, o.ex, CBENF_KILLFOCUS),
        w.WM_KEYDOWN => if (wp == VK_RETURN or wp == VK_ESCAPE) {
            o.ex.editing = true;
            _ = endEdit(o.h, o.ex, if (wp == VK_RETURN) CBENF_RETURN else CBENF_ESCAPE);
            return 0;
        },
        w.WM_CHAR => if (wp == '\r' or wp == 0x1B) return 0,
        else => {},
    }
    return core.user.CallWindowProcW(old, h, msg, wp, lp);
}

// As tall as the combo box's field (the height asked for is the
// list's), the combo as wide as we are
fn fit(h: HWND, ex: *Ex) void {
    var r: w.RECT = undefined;
    _ = core.user.GetClientRect(h, &r);
    var cr: w.RECT = undefined;
    _ = core.user.GetWindowRect(ex.combo, &cr);
    if (cr.width() != r.right) _ = core.user.MoveWindow(ex.combo, 0, 0, r.right, cr.height(), 1);
    if (r.bottom == cr.height()) return;
    var wr: w.RECT = undefined;
    _ = core.user.GetWindowRect(h, &wr);
    var p: w.POINT = .{ .x = wr.left, .y = wr.top };
    const parent = core.user.GetParent(h);
    if (parent != 0) _ = core.user.ScreenToClient(parent, &p);
    _ = core.user.MoveWindow(h, p.x, p.y, wr.width(), wr.height() - r.bottom + cr.height(), 1);
}

fn textIn(it: *const COMBOBOXEXITEMW, buf: []u8) ?[]const u8 {
    if (it.mask & CBEIF_TEXT == 0) return null;
    const p = it.pszText orelse return "";
    // LPSTR_TEXTCALLBACK:
    if (@intFromPtr(p) == std.math.maxInt(usize)) return "";
    return w.fromWide(@ptrCast(p), -1, buf);
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    if (msg == w.WM_NCCREATE) {
        // no WS_BORDER, as Windows' (7-Zip's address bar asks for one):
        // the combo box's own frame is the only one:
        const GWL_STYLE = -16;
        const st = core.user.GetWindowLongW(h, GWL_STYLE);
        _ = core.user.SetWindowLongW(h, GWL_STYLE, st & ~@as(i32, w.WS_BORDER));
        return core.make(Ex, h);
    }
    const ex = core.state(Ex, h) orelse return core.user.DefWindowProcW(h, msg, wp, lp);
    switch (msg) {
        w.WM_NCDESTROY => {
            core.drop(Ex, h);
            return 0;
        },
        w.WM_CREATE => {
            const cs: *const w.CREATESTRUCTW = @ptrFromInt(@as(usize, @bitCast(lp)));
            // CBS_ type, AUTOHSCROLL, OEMCONVERT, NOINTEGRALHEIGHT, LOWERCASE:
            const keep: u32 = 0x0003 | 0x0040 | 0x0100 | 0x0400 | 0x4000;
            var name: [10]u16 = undefined;
            _ = w.toWide("COMBOBOX", &name);
            ex.combo = core.user.CreateWindowExW(0, @intFromPtr(&name), null, w.WS_CHILD | w.WS_VISIBLE | w.WS_VSCROLL | (@as(u32, @bitCast(cs.style)) & keep), 0, 0, cs.cx, cs.cy, h, 1001, cs.hInstance, 0);
            if (ex.combo == 0) return -1;
            _ = core.user.SendMessageW(ex.combo, w.WM_SETFONT, @bitCast(core.user.SendMessageW(h, w.WM_GETFONT, 0, 0)), 0);
            ex.edit = core.user.GetWindow(ex.combo, 5); // GW_CHILD
            if (ex.edit != 0) ex.edit_proc = @bitCast(core.user.SetWindowLongPtrW(ex.edit, GWLP_WNDPROC, @bitCast(@intFromPtr(&editProc))));
            fit(h, ex);
            return 0;
        },
        w.WM_SIZE => {
            fit(h, ex);
            return 0;
        },
        w.WM_SETFOCUS => _ = core.user.SetFocus(if (ex.edit != 0) ex.edit else ex.combo),
        w.WM_ENABLE => _ = core.user.EnableWindow(ex.combo, @intCast(wp)),
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => {
            var ps: w.PAINTSTRUCT = undefined;
            _ = core.user.BeginPaint(h, &ps);
            _ = core.user.EndPaint(h, &ps);
            return 0;
        },
        // the combo's: passed on as ours:
        w.WM_COMMAND => if (lp == @as(LPARAM, @bitCast(ex.combo))) {
            const code = wp >> 16;
            if (code == w.CBN_EDITCHANGE) ex.changed = true;
            if (code == w.CBN_SELCHANGE) ex.changed = false;
            const id: usize = @intCast(core.user.GetDlgCtrlID(h));
            return core.user.SendMessageW(core.user.GetParent(h), w.WM_COMMAND, code << 16 | (id & 0xFFFF), @bitCast(h));
        },
        WM_NOTIFY => return core.user.SendMessageW(core.user.GetParent(h), msg, wp, lp),
        w.WM_SETTEXT, w.WM_GETTEXT, w.WM_GETTEXTLENGTH, w.WM_SETFONT, w.WM_GETFONT => return core.user.SendMessageW(ex.combo, msg, wp, lp),
        CBEM_INSERTITEMW => {
            if (lp == 0) return -1;
            const it: *const COMBOBOXEXITEMW = @ptrFromInt(@as(usize, @bitCast(lp)));
            var buf: [1024]u8 = undefined;
            var wide: [1025]u16 = undefined;
            _ = w.toWide(textIn(it, &buf) orelse "", &wide);
            const at = core.user.SendMessageW(ex.combo, w.CB_INSERTSTRING, @bitCast(it.iItem), @bitCast(@intFromPtr(&wide)));
            if (at >= 0 and it.mask & CBEIF_LPARAM != 0) _ = core.user.SendMessageW(ex.combo, w.CB_SETITEMDATA, @bitCast(at), it.lParam);
            return at;
        },
        CBEM_SETITEMW => {
            if (lp == 0) return 0;
            const it: *const COMBOBOXEXITEMW = @ptrFromInt(@as(usize, @bitCast(lp)));
            var buf: [1024]u8 = undefined;
            var wide: [1025]u16 = undefined;
            if (it.iItem < 0) {
                // the edit field's (the selection's) text:
                if (textIn(it, &buf)) |t| {
                    _ = w.toWide(t, &wide);
                    _ = core.user.SetWindowTextW(ex.combo, @ptrCast(&wide));
                    ex.changed = false;
                }
                return 1;
            }
            const i: usize = @bitCast(it.iItem);
            if (textIn(it, &buf)) |t| {
                const data = core.user.SendMessageW(ex.combo, w.CB_GETITEMDATA, i, 0);
                const sel = core.user.SendMessageW(ex.combo, w.CB_GETCURSEL, 0, 0);
                _ = core.user.SendMessageW(ex.combo, w.CB_DELETESTRING, i, 0);
                _ = w.toWide(t, &wide);
                _ = core.user.SendMessageW(ex.combo, w.CB_INSERTSTRING, i, @bitCast(@intFromPtr(&wide)));
                _ = core.user.SendMessageW(ex.combo, w.CB_SETITEMDATA, i, data);
                if (sel == @as(isize, @bitCast(i))) _ = core.user.SendMessageW(ex.combo, w.CB_SETCURSEL, i, 0);
            }
            if (it.mask & CBEIF_LPARAM != 0) _ = core.user.SendMessageW(ex.combo, w.CB_SETITEMDATA, i, it.lParam);
            return 1;
        },
        CBEM_GETITEMW => {
            if (lp == 0) return 0;
            const it: *COMBOBOXEXITEMW = @ptrFromInt(@as(usize, @bitCast(lp)));
            if (it.mask & CBEIF_TEXT != 0) if (it.pszText) |out| if (it.cchTextMax > 0) {
                var wide: [1025]u16 = undefined;
                var n: usize = 0;
                if (it.iItem < 0) {
                    n = @intCast(@max(0, core.user.GetWindowTextW(ex.combo, &wide, wide.len)));
                } else {
                    const len = core.user.SendMessageW(ex.combo, w.CB_GETLBTEXTLEN, @bitCast(it.iItem), 0);
                    if (len < 0 or len >= wide.len) return 0;
                    _ = core.user.SendMessageW(ex.combo, w.CB_GETLBTEXT, @bitCast(it.iItem), @bitCast(@intFromPtr(&wide)));
                    n = @intCast(len);
                }
                n = @min(n, @as(usize, @intCast(it.cchTextMax - 1)));
                @memcpy(out[0..n], wide[0..n]);
                out[n] = 0;
            };
            if (it.mask & CBEIF_LPARAM != 0 and it.iItem >= 0) it.lParam = core.user.SendMessageW(ex.combo, w.CB_GETITEMDATA, @bitCast(it.iItem), 0);
            return 1;
        },
        CBEM_INSERTITEMA, CBEM_SETITEMA, CBEM_GETITEMA => return 0,
        CBEM_SETIMAGELIST => {
            const old = ex.list;
            ex.list = @bitCast(lp);
            return @bitCast(old);
        },
        CBEM_GETIMAGELIST => return @bitCast(ex.list),
        CBEM_GETCOMBOCONTROL => return @bitCast(ex.combo),
        CBEM_GETEDITCONTROL => return @bitCast(ex.edit),
        CBEM_SETEXTENDEDSTYLE, CBEM_SETEXSTYLE => {
            const old = ex.ex;
            const mask: u32 = if (msg == CBEM_SETEXSTYLE or wp == 0) 0xFFFFFFFF else @truncate(wp);
            ex.ex = (ex.ex & ~mask) | (@as(u32, @truncate(@as(usize, @bitCast(lp)))) & mask);
            return @bitCast(@as(usize, old));
        },
        CBEM_GETEXTENDEDSTYLE => return @bitCast(@as(usize, ex.ex)),
        CBEM_HASEDITCHANGED => return @intFromBool(ex.changed),
        CCM_SETUNICODEFORMAT => return 1,
        else => {
            // the combo box's own messages:
            if (msg >= 0x0140 and msg <= 0x0165) return core.user.SendMessageW(ex.combo, msg, wp, lp);
            return core.user.DefWindowProcW(h, msg, wp, lp);
        },
    }
    return 0;
}
