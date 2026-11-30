// Dialogs: the #32770 class, windows made from templates in memory
// (DLGTEMPLATE and DLGTEMPLATEEX), modal loops, the keyboard among
// controls (IsDialogMessage) and MessageBox.
const std = @import("std");
const core = @import("../user.zig");
const controls = @import("controls.zig");
const resources = @import("resources.zig");
const zdos = @import("zdos");
const gdi = zdos.gdi;
const w = zdos.win32;
const cc = w.cc;
const Wnd = core.Wnd;
const Rect = core.Rect;
const Theme = core.Theme;
const a = core.a;
const HWND = w.HWND;
const HANDLE = w.HANDLE;
const BOOL = w.BOOL;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;

// DWLP_MSGRESULT, DWLP_DLGPROC, DWLP_USER: the window's extra bytes
const ptr_size = @sizeOf(usize);
const dwlp_msgresult = 0;
const dwlp_dlgproc = ptr_size;
const dwlp_user = 2 * ptr_size;

const Dlg = struct {
    ended: bool = false,
    result: isize = 0,
    defid: ?i32 = null,
    unit_x: i32 = 8, // the dialog font's base units
    unit_y: i32 = 16,
    font: w.HANDLE = 0, // the template's (DS_SETFONT), ours to delete
};

pub fn register() void {
    core.registerBuiltin("#32770", 0, dialogProc, 3 * ptr_size + 8, w.COLOR_BTNFACE + 1);
    core.registerBuiltin("ZdosMsgIcon", 0, iconProc, 0, 0);
}

fn dlgOf(x: *Wnd) ?*Dlg {
    return @ptrCast(@alignCast(x.data orelse return null));
}

fn userProc(x: *Wnd) ?w.DLGPROC {
    if (x.extra.len < 2 * ptr_size) return null;
    const p = std.mem.readInt(usize, x.extra[dwlp_dlgproc..][0..ptr_size], .little);
    return if (p == 0) null else @ptrFromInt(p);
}

fn dialogProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    if (msg == w.WM_NCCREATE) {
        const d = a.create(Dlg) catch return 0;
        d.* = .{};
        x.data = d;
        return 1;
    }
    if (userProc(x)) |p| {
        const r = p(h, msg, wp, lp);
        if (r != 0) {
            if (msg == w.WM_INITDIALOG or msg == w.WM_GETDLGCODE or (msg >= 0x132 and msg <= 0x138)) return r;
            if (core.wndOf(h) == null) return 0;
            return std.mem.readInt(isize, x.extra[dwlp_msgresult..][0..ptr_size], .little);
        }
    }
    return defDlg(x, msg, wp, lp);
}

fn defDlg(x: *Wnd, msg: UINT, wp: WPARAM, lp: LPARAM) LRESULT {
    switch (msg) {
        w.WM_NCDESTROY => {
            if (dlgOf(x)) |d| {
                if (d.font != 0) _ = core.gdi_t.DeleteObject(d.font);
                a.destroy(d);
            }
            x.data = null;
        },
        w.WM_CLOSE => {
            const cancel = core.GetDlgItem(x.hwnd, w.IDCANCEL);
            _ = core.send(x, w.WM_COMMAND, w.IDCANCEL, @bitCast(cancel));
        },
        w.DM_GETDEFID => {
            if (defaultId(x)) |id| return @as(LRESULT, w.DC_HASDEFID) << 16 | @as(u16, @intCast(id & 0xFFFF));
            return 0;
        },
        w.DM_SETDEFID => setDefault(x, @intCast(wp & 0xFFFF)),
        // the background in the brush the program gives (WM_CTLCOLORDLG,
        // its dark one), else the class's:
        w.WM_ERASEBKGND => {
            // WM_CTLCOLORDLG:
            const brush = core.send(x, 0x0136, wp, @bitCast(x.hwnd));
            if (brush == 0) return core.DefWindowProcW(x.hwnd, msg, wp, lp);
            var r = x.clientRect();
            _ = core.gdi_t.zdos_gdi_fill_rect(wp, &r, @bitCast(brush));
            return 1;
        },
        else => return core.DefWindowProcW(x.hwnd, msg, wp, lp),
    }
    return 0;
}

pub fn DefDlgProcW(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    return defDlg(x, msg, wp, lp);
}

pub fn DefDlgProcA(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    return DefDlgProcW(h, msg, wp, lp);
}

fn isButton(x: *const Wnd) bool {
    return x.data != null and core.send(@constCast(x), w.WM_GETDLGCODE, 0, 0) & w.DLGC_BUTTON != 0;
}

// The default button's id: set (DM_SETDEFID), else the one styled so
fn defaultId(x: *Wnd) ?i32 {
    if (dlgOf(x)) |d| if (d.defid) |id| return id;
    for (x.children.items) |c| {
        if (core.send(c, w.WM_GETDLGCODE, 0, 0) & w.DLGC_DEFPUSHBUTTON != 0) return @truncate(c.id);
    }
    return null;
}

fn setDefault(x: *Wnd, id: i32) void {
    if (dlgOf(x)) |d| d.defid = id;
    for (x.children.items) |c| {
        const code = core.send(c, w.WM_GETDLGCODE, 0, 0);
        if (code & (w.DLGC_DEFPUSHBUTTON | w.DLGC_UNDEFPUSHBUTTON) == 0) continue;
        _ = core.send(c, w.BM_SETSTYLE, if (c.id == id) w.BS_DEFPUSHBUTTON else w.BS_PUSHBUTTON, 1);
    }
}

// THE KEYBOARD AMONG CONTROLS

fn tabbable(c: *const Wnd) bool {
    return c.visible and c.enabled and c.style & w.WS_TABSTOP != 0;
}

// The dialog's controls in Tab's order: creation order, a shown
// child with WS_EX_CONTROLPARENT (a property sheet's page, a child
// dialog) entered in its place, as Windows'
const Order = struct {
    items: [256]*Wnd = undefined,
    len: usize = 0,

    fn walk(o: *Order, parent: *Wnd) void {
        for (parent.children.items) |c| {
            if (!c.visible or !c.enabled) continue;
            if (c.ex & w.WS_EX_CONTROLPARENT != 0 and c.children.items.len > 0) {
                o.walk(c);
                continue;
            }
            if (o.len == o.items.len) return;
            o.items[o.len] = c;
            o.len += 1;
        }
    }
};

// The next control to tab to after (before) from
fn nextTab(dlg: *Wnd, from: ?*Wnd, back: bool) ?*Wnd {
    var o: Order = .{};
    o.walk(dlg);
    const k = o.items[0..o.len];
    if (k.len == 0) return null;
    // from a control's own child (a combo box's edit), the control:
    var i: isize = -1;
    var at = from;
    find: while (at) |f| : (at = f.parent) {
        if (f == dlg) break;
        for (k, 0..) |c, n| if (c == f) {
            i = @intCast(n);
            break :find;
        };
    }
    if (i < 0 and back) i = @intCast(k.len);
    var tries: usize = 0;
    while (tries < k.len) : (tries += 1) {
        i = @mod(i + @as(isize, if (back) -1 else 1), @as(isize, @intCast(k.len)));
        const c = k[@intCast(i)];
        if (tabbable(c)) return checkedOf(c);
    }
    return null;
}

// The dialog whose keys these are: a page's (a child with
// WS_EX_CONTROLPARENT) its parent's, as Windows' IsDialogMessage
fn keysDialog(dlg: *Wnd) *Wnd {
    var d = dlg;
    while (d.style & w.WS_CHILD != 0 and d.ex & w.WS_EX_CONTROLPARENT != 0) d = d.parent orelse break;
    return d;
}

// Tabbing into a group of radio buttons: its checked one
fn checkedOf(c: *Wnd) *Wnd {
    if (core.send(c, w.WM_GETDLGCODE, 0, 0) & w.DLGC_RADIOBUTTON == 0) return c;
    for (controls.group(c)) |o| {
        if (o.visible and o.enabled and core.send(o, w.WM_GETDLGCODE, 0, 0) & w.DLGC_RADIOBUTTON != 0 and core.send(o, w.BM_GETCHECK, 0, 0) != 0) return o;
    }
    return c;
}

pub fn GetNextDlgTabItem(dlg_h: HWND, ctl_h: HWND, prev: BOOL) callconv(cc) HWND {
    const dlg = core.wndOf(dlg_h) orelse return 0;
    const c = nextTab(dlg, core.wndOf(ctl_h), prev != 0) orelse return 0;
    return c.hwnd;
}

// The next (previous) visible, enabled control of ctl's group
// (WS_GROUP to WS_GROUP), round; ctl itself when it's alone
pub fn GetNextDlgGroupItem(_: HWND, ctl_h: HWND, prev: BOOL) callconv(cc) HWND {
    const c = core.wndOf(ctl_h) orelse return 0;
    const g = controls.group(c);
    const i = std.mem.indexOfScalar(*Wnd, g, c) orelse return ctl_h;
    var n: usize = 1;
    while (n < g.len) : (n += 1) {
        const j = if (prev != 0) (i + g.len - n) % g.len else (i + n) % g.len;
        if (g[j].visible and g[j].enabled) return g[j].hwnd;
    }
    return ctl_h;
}

// The focus to c; an edit's text selected, as when tabbing
fn focusTo(c: *Wnd) void {
    _ = core.SetFocus(c.hwnd);
    if (core.send(c, w.WM_GETDLGCODE, 0, 0) & w.DLGC_HASSETSEL != 0) _ = core.send(c, w.EM_SETSEL, 0, -1);
}

fn cuesOn() void {
    if (core.cues) return;
    core.cues = true;
    if (core.focus) |f| core.invalidate(f, f.clientRect(), false);
}

fn press(dlg: *Wnd, id: i32) void {
    const ctl = core.wndOf(core.GetDlgItem(dlg.hwnd, id));
    if (ctl) |c| {
        if (!c.enabled) return;
        if (isButton(c)) {
            _ = core.send(c, w.BM_CLICK, 0, 0);
            return;
        }
    }
    _ = core.send(dlg, w.WM_COMMAND, @as(usize, @bitCast(@as(isize, id))) & 0xFFFF, if (ctl) |c| @bitCast(c.hwnd) else 0);
}

fn dialogMessage(dlg_in: *Wnd, m: *const w.MSG) bool {
    if (m.hwnd != dlg_in.hwnd and core.IsChild(dlg_in.hwnd, m.hwnd) == 0) return false;
    const dlg = keysDialog(dlg_in);
    const target = core.wndOf(m.hwnd) orelse return false;
    const code = core.send(target, w.WM_GETDLGCODE, m.wParam, @bitCast(@intFromPtr(m)));
    if (m.message == w.WM_KEYDOWN) switch (m.wParam) {
        // (a multi-line edit's DLGC_WANTALLKEYS is for Enter):
        0x09 => if (code & w.DLGC_WANTTAB == 0) {
            cuesOn();
            if (nextTab(dlg, core.focus, core.GetKeyState(0x10) < 0)) |c| focusTo(c);
            return true;
        },
        0x25, 0x26, 0x27, 0x28 => if (code & w.DLGC_WANTARROWS == 0 and target != dlg) {
            cuesOn();
            const back = m.wParam == 0x25 or m.wParam == 0x26;
            const grp = controls.group(target);
            var i: usize = for (grp, 0..) |c, n| {
                if (c == target) break n;
            } else 0;
            for (0..grp.len) |_| {
                i = if (back) (if (i == 0) grp.len - 1 else i - 1) else (i + 1) % grp.len;
                const c = grp[i];
                if (!c.visible or !c.enabled) continue;
                focusTo(c);
                if (core.send(c, w.WM_GETDLGCODE, 0, 0) & w.DLGC_RADIOBUTTON != 0 and c.style & 0xF == w.BS_AUTORADIOBUTTON) _ = core.send(c, w.BM_CLICK, 0, 0);
                break;
            }
            return true;
        },
        0x0D => if (code & w.DLGC_WANTALLKEYS == 0) {
            if (code & w.DLGC_DEFPUSHBUTTON != 0 or code & w.DLGC_UNDEFPUSHBUTTON != 0) {
                _ = core.send(target, w.BM_CLICK, 0, 0);
            } else press(dlg, defaultId(dlg) orelse w.IDOK);
            return true;
        },
        0x1B => {
            press(dlg, w.IDCANCEL);
            return true;
        },
        else => {},
    };
    // the characters of those keys go nowhere:
    if (m.message == w.WM_CHAR and (m.wParam == 0x09 or m.wParam == 0x1B or (m.wParam == 0x0D and code & w.DLGC_WANTALLKEYS == 0))) return true;
    _ = core.TranslateMessage(m);
    _ = core.DispatchMessageW(m);
    return true;
}

pub fn IsDialogMessageW(h: HWND, m: *const w.MSG) callconv(cc) BOOL {
    const dlg = core.wndOf(h) orelse return 0;
    return @intFromBool(dialogMessage(dlg, m));
}

pub fn IsDialogMessageA(h: HWND, m: *const w.MSG) callconv(cc) BOOL {
    return IsDialogMessageW(h, m);
}

// TEMPLATES

const Reader = struct {
    p: [*]const u8,
    at: usize = 0,

    fn word(r: *Reader) u16 {
        const v = std.mem.readInt(u16, r.p[r.at..][0..2], .little);
        r.at += 2;
        return v;
    }

    fn dword(r: *Reader) u32 {
        const v = std.mem.readInt(u32, r.p[r.at..][0..4], .little);
        r.at += 4;
        return v;
    }

    fn short(r: *Reader) i16 {
        return @bitCast(r.word());
    }

    fn alignTo(r: *Reader, n: usize) void {
        r.at = std.mem.alignForward(usize, r.at, n);
    }

    // sz_Or_Ord: a string (UTF-8 into buf) or an ordinal:
    const SzOrd = union(enum) { none, ord: u16, text: []const u8 };

    fn szOrOrd(r: *Reader, buf: []u8) SzOrd {
        const first = r.word();
        if (first == 0) return .none;
        if (first == 0xFFFF) return .{ .ord = r.word() };
        r.at -= 2;
        return .{ .text = r.sz(buf) };
    }

    fn sz(r: *Reader, buf: []u8) []const u8 {
        const start: [*]const u16 = @ptrCast(@alignCast(r.p + r.at));
        const n = w.wideLen(start);
        r.at += (n + 1) * 2;
        return w.fromWide(start, @intCast(n), buf);
    }
};

const Header = struct {
    style: u32,
    ex: u32,
    count: u16,
    x: i16,
    y: i16,
    cx: i16,
    cy: i16,
    extended: bool,
};

fn classOf(ord: u16) []const u8 {
    return switch (ord) {
        0x80 => "Button",
        0x81 => "Edit",
        0x82 => "Static",
        0x83 => "ListBox",
        0x84 => "ScrollBar",
        0x85 => "ComboBox",
        else => "Static",
    };
}

fn createChild(dlg: *Wnd, class: []const u8, title: []const u8, style: u32, ex: u32, r: Rect, id: u32) void {
    var cls: [64:0]u8 = undefined;
    const n = @min(class.len, 63);
    @memcpy(cls[0..n], class[0..n]);
    cls[n] = 0;
    _ = core.create(ex, @intFromPtr(&cls), title, style | w.WS_CHILD, r.left, r.top, r.width(), r.height(), dlg.hwnd, id, dlg.instance, 0, true);
}

// Base units, as Windows', from the dialog's font: the template's
// with DS_SETFONT (its controls draw with it, laid out as on
// Windows), else the UI's with Windows' height for the size, so
// templates keep their proportions
fn baseUnits(d: *Dlg) void {
    if (d.font != 0) {
        const f = core.fontOfHandle(d.font, core.theme.text_weight) orelse return;
        d.unit_x = @max(1, @divFloor(f.measure("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz") + 26, 52));
        d.unit_y = @max(1, f.height()); // tmHeight, as Windows'
        return;
    }
    const fs = core.fonts() orelse return;
    const size = core.Win.text_size;
    const f = fs.get(.{ .size = size, .weight = core.theme.text_weight }, core.scale().dpi) catch return;
    d.unit_x = @divFloor(f.measure("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz") + 26, 52);
    // the height as Windows' for the font's size (MS Shell Dlg 8: 13 of
    // 11 px), not the UI's taller line; templates keep their proportions:
    d.unit_y = @intFromFloat(@round(core.scale().size(size) * 13 / 11));
}

// A dialog taller than the work area: its rows closer, by a fifth at
// most (its text still fits its boxes)
fn fitHeight(d: *Dlg, cy: i32, frame: i32) void {
    const room = core.info.work.height() - frame;
    const need = w.mulDiv(cy, d.unit_y, 8);
    if (cy <= 0 or room <= 0 or need <= room) return;
    const least = @divFloor(d.unit_y * 4, 5);
    d.unit_y = @max(least, @divFloor(room * 8, cy));
}

fn mapRect(d: *const Dlg, x: i32, y: i32, cx: i32, cy: i32) Rect {
    const left = w.mulDiv(x, d.unit_x, 4);
    const top = w.mulDiv(y, d.unit_y, 8);
    return .{ .left = left, .top = top, .right = w.mulDiv(x + cx, d.unit_x, 4), .bottom = w.mulDiv(y + cy, d.unit_y, 8) };
}

pub fn MapDialogRect(h: HWND, r: *w.RECT) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    const d = dlgOf(x) orelse return 0;
    r.* = mapRect(d, r.left, r.top, r.right - r.left, r.bottom - r.top);
    return 1;
}

// Centred over its owner, or the work area
fn centre(x: *Wnd, owner: ?*Wnd) void {
    var wr: w.RECT = undefined;
    _ = core.GetWindowRect(x.hwnd, &wr);
    var over = core.info.work;
    if (owner) |o| _ = core.GetWindowRect(o.top().hwnd, &over);
    var px = over.left + @divFloor(over.width() - wr.width(), 2);
    var py = over.top + @divFloor(over.height() - wr.height(), 2);
    px = std.math.clamp(px, core.info.work.left, @max(core.info.work.left, core.info.work.right - wr.width()));
    py = std.math.clamp(py, core.info.work.top, @max(core.info.work.top, core.info.work.bottom - wr.height()));
    moveTo(x, px, py, wr.width(), wr.height());
}

fn moveTo(x: *Wnd, px: i32, py: i32, cx: i32, cy: i32) void {
    _ = core.MoveWindow(x.hwnd, px, py, cx, cy, 1);
}

fn fromTemplate(inst: HANDLE, tpl: [*]const u8, owner_h: HWND, proc: ?w.DLGPROC, param: LPARAM) ?*Wnd {
    if (!core.ensure()) return null;
    var r: Reader = .{ .p = tpl };
    var hd: Header = undefined;
    const ver = r.word();
    const sig = r.word();
    hd.extended = ver == 1 and sig == 0xFFFF;
    if (hd.extended) {
        _ = r.dword(); // help id
        hd.ex = r.dword();
        hd.style = r.dword();
    } else {
        r.at = 0;
        hd.style = r.dword();
        hd.ex = r.dword();
    }
    hd.count = r.word();
    hd.x = r.short();
    hd.y = r.short();
    hd.cx = r.short();
    hd.cy = r.short();
    var buf: [512]u8 = undefined;
    _ = r.szOrOrd(&buf); // the menu: not yet
    var cls_buf: [128]u8 = undefined;
    const cls = r.szOrOrd(&cls_buf);
    var title_buf: [512]u8 = undefined;
    const title = r.sz(&title_buf);
    // the dialog: hidden till its controls are made:
    var d0: Dlg = .{};
    if (hd.style & w.DS_SETFONT != 0) {
        const points = r.word();
        var weight: u16 = 400;
        var italic: u8 = 0;
        if (hd.extended) {
            weight = r.word();
            const ic = r.word(); // italic, charset
            italic = @truncate(ic);
        }
        var face: [128]u8 = undefined;
        const name = r.sz(&face);
        // the template's font (0x7FFF: the system's message font), at
        // its size, as Windows' (the layout in its units):
        if (points > 0 and points < 0x7FFF) {
            var wide: [64]u16 = undefined;
            const n = w.toWide(name[0..@min(name.len, 63)], wide[0..63]);
            wide[n] = 0;
            const height = -w.mulDiv(points, @intCast(core.scale().dpi), 72);
            d0.font = core.gdi_t.CreateFontW(height, 0, 0, 0, if (weight == 0) 400 else weight, italic, 0, 0, 1, 0, 0, 0, 0, @ptrCast(&wide));
        }
    }
    baseUnits(&d0);
    // WS_CHILD with a parent: a dialog inside it (a property sheet's
    // page, a control panel), no frame; else a window of its own:
    const child = hd.style & w.WS_CHILD != 0 and core.wndOf(owner_h) != null;
    var style = hd.style & ~w.WS_VISIBLE & ~w.WS_CHILD;
    if (child) style = (style & ~(w.WS_POPUP | w.WS_CAPTION | w.WS_SYSMENU | w.WS_THICKFRAME | w.DS_MODALFRAME)) | w.WS_CHILD;
    if (!child and style & w.WS_POPUP != 0 and style & w.WS_CAPTION == 0 and style & w.DS_MODALFRAME != 0) style |= w.WS_CAPTION;
    if (child) {
        // a page without a font of its own: its dialog's units
        // (squeezed or not):
        if (d0.font == 0) if (core.wndOf(owner_h)) |p| if (core.classProc(p) == &dialogProc) if (dlgOf(p)) |pd| {
            d0.unit_x = pd.unit_x;
            d0.unit_y = pd.unit_y;
        };
    } else {
        const probe = mapRect(&d0, 0, 0, hd.cx, hd.cy);
        const framed = core.outer(probe, style, core.info.dpi, false);
        fitHeight(&d0, hd.cy, framed.height() - probe.height());
    }
    const client_r = mapRect(&d0, 0, 0, hd.cx, hd.cy);
    const outer = if (child) client_r else core.outer(client_r, style, core.info.dpi, false);
    const name: [*:0]const u8 = switch (cls) {
        .text => |t| blk: {
            const n = @min(t.len, buf.len - 1);
            @memcpy(buf[0..n], t[0..n]);
            buf[n] = 0;
            break :blk @ptrCast(&buf);
        },
        else => "#32770",
    };
    // DS_CONTROL, or a dialog inside another: Tab goes through its
    // controls in the outer one's order (WS_EX_CONTROLPARENT):
    const ex = hd.ex | if (child or hd.style & w.DS_CONTROL != 0) @as(u32, w.WS_EX_CONTROLPARENT) else 0;
    const h = core.create(ex, @intFromPtr(name), title, style, if (child) mapRect(&d0, hd.x, hd.y, 0, 0).left else w.CW_USEDEFAULT, if (child) mapRect(&d0, hd.x, hd.y, 0, 0).top else 0, outer.width(), outer.height(), owner_h, 0, inst, 0, true);
    const x = core.wndOf(h) orelse return null;
    if (x.extra.len >= 3 * ptr_size) std.mem.writeInt(usize, x.extra[dwlp_dlgproc..][0..ptr_size], if (proc) |p| @intFromPtr(p) else 0, .little);
    const d = dlgOf(x) orelse {
        if (d0.font != 0) _ = core.gdi_t.DeleteObject(d0.font);
        return null;
    };
    d.* = d0;
    x.hfont = d.font;
    // the controls:
    var k: u16 = 0;
    while (k < hd.count) : (k += 1) {
        r.alignTo(4);
        var ist: u32 = 0;
        var iex: u32 = 0;
        if (hd.extended) {
            _ = r.dword();
            iex = r.dword();
            ist = r.dword();
        } else {
            ist = r.dword();
            iex = r.dword();
        }
        const ix = r.short();
        const iy = r.short();
        const icx = r.short();
        const icy = r.short();
        const id: u32 = if (hd.extended) r.dword() else r.word();
        var icls_buf: [128]u8 = undefined;
        const icls = r.szOrOrd(&icls_buf);
        var it_buf: [512]u8 = undefined;
        const itext = r.szOrOrd(&it_buf);
        const extra = r.word();
        r.at += extra;
        const class: []const u8 = switch (icls) {
            .ord => |o| classOf(o),
            .text => |t| t,
            .none => "Static",
        };
        // a static's ordinal (ICON's resource id): as "#id":
        var ord_buf: [8]u8 = undefined;
        createChild(x, class, switch (itext) {
            .text => |t| t,
            .ord => |o| if (std.ascii.eqlIgnoreCase(class, "Static")) std.fmt.bufPrint(&ord_buf, "#{d}", .{o}) catch "" else "",
            .none => "",
        }, ist, iex, mapRect(d, ix, iy, icx, icy), id);
        // each control told the dialog's font (as Windows does):
        if (d.font != 0) if (x.children.items.len > 0) {
            const c = x.children.items[x.children.items.len - 1];
            _ = core.send(c, w.WM_SETFONT, d.font, 0);
        };
    }
    if (!child) centre(x, core.wndOf(owner_h));
    // WM_INITDIALOG: the first control to tab to gets the focus
    // unless the procedure set it (returning FALSE); as Windows, the
    // first one after it (it may have disabled or hidden some):
    const first = nextTab(x, null, false);
    const r0 = core.send(x, w.WM_INITDIALOG, if (first) |f| f.hwnd else 0, param);
    if (core.wndOf(h) == null) return null;
    if (r0 != 0) if (nextTab(x, null, false)) |f| focusTo(f);
    x.focus = core.focus;
    if (hd.style & w.WS_VISIBLE != 0) _ = core.ShowWindow(h, w.SW_SHOW);
    return x;
}

pub fn CreateDialogIndirectParamW(inst: HANDLE, tpl: [*]const u8, owner: HWND, proc: ?w.DLGPROC, param: LPARAM) callconv(cc) HWND {
    const x = fromTemplate(inst, tpl, owner, proc, param) orelse return 0;
    return x.hwnd;
}

pub fn CreateDialogIndirectParamA(inst: HANDLE, tpl: [*]const u8, owner: HWND, proc: ?w.DLGPROC, param: LPARAM) callconv(cc) HWND {
    return CreateDialogIndirectParamW(inst, tpl, owner, proc, param);
}

// MODAL: the owner disabled, a loop of its own till EndDialog
fn runModal(x: *Wnd) isize {
    const h = x.hwnd;
    const owner = if (x.owner) |o| o.top() else null;
    const disabled = if (owner) |o| o.enabled else false;
    if (disabled) _ = core.EnableWindow(owner.?.hwnd, 0);
    _ = core.ShowWindow(h, w.SW_SHOW);
    var quit: ?isize = null;
    while (core.wndOf(h)) |dx| {
        const d = dlgOf(dx) orelse break;
        if (d.ended) break;
        var m: w.MSG = undefined;
        if (core.GetMessageW(&m, 0, 0, 0) <= 0) {
            quit = @bitCast(m.wParam);
            break;
        }
        if (!dialogMessage(dx, &m)) {
            _ = core.TranslateMessage(&m);
            _ = core.DispatchMessageW(&m);
        }
    }
    const result: isize = if (core.wndOf(h)) |dx| (if (dlgOf(dx)) |d| d.result else -1) else -1;
    if (disabled) if (owner) |o| if (core.wndOf(o.hwnd) != null) {
        _ = core.EnableWindow(o.hwnd, 1);
        if (o.zw) |*z| core.client.activate(z) catch {};
    };
    if (core.wndOf(h) != null) _ = core.DestroyWindow(h);
    if (quit) |q| core.PostQuitMessage(@truncate(q));
    return result;
}

pub fn DialogBoxIndirectParamW(inst: HANDLE, tpl: [*]const u8, owner: HWND, proc: ?w.DLGPROC, param: LPARAM) callconv(cc) isize {
    const x = fromTemplate(inst, tpl, owner, proc, param) orelse return -1;
    return runModal(x);
}

pub fn DialogBoxIndirectParamA(inst: HANDLE, tpl: [*]const u8, owner: HWND, proc: ?w.DLGPROC, param: LPARAM) callconv(cc) isize {
    return DialogBoxIndirectParamW(inst, tpl, owner, proc, param);
}

pub fn EndDialog(h: HWND, result: isize) callconv(cc) BOOL {
    const x = core.wndOf(h) orelse return 0;
    const d = dlgOf(x) orelse return 0;
    d.ended = true;
    d.result = result;
    // wakes the loop:
    core.post(h, w.WM_NULL, 0, 0);
    return 1;
}

// CONTROLS BY ID

fn item(h: HWND, id: i32) ?*Wnd {
    return core.wndOf(core.GetDlgItem(h, id));
}

pub fn SendDlgItemMessageW(h: HWND, id: i32, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const c = item(h, id) orelse return 0;
    return core.send(c, msg, wp, lp);
}

pub fn SendDlgItemMessageA(h: HWND, id: i32, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    return core.SendMessageA(core.GetDlgItem(h, id), msg, wp, lp);
}

pub fn SetDlgItemTextW(h: HWND, id: i32, t: ?[*:0]const u16) callconv(cc) BOOL {
    return core.SetWindowTextW(core.GetDlgItem(h, id), t);
}

pub fn SetDlgItemTextA(h: HWND, id: i32, t: ?[*:0]const u8) callconv(cc) BOOL {
    return core.SetWindowTextA(core.GetDlgItem(h, id), t);
}

pub fn GetDlgItemTextW(h: HWND, id: i32, buf: [*]u16, n: i32) callconv(cc) UINT {
    return @intCast(@max(0, core.GetWindowTextW(core.GetDlgItem(h, id), buf, n)));
}

pub fn GetDlgItemTextA(h: HWND, id: i32, buf: [*]u8, n: i32) callconv(cc) UINT {
    return @intCast(@max(0, core.GetWindowTextA(core.GetDlgItem(h, id), buf, n)));
}

pub fn GetDlgItemInt(h: HWND, id: i32, ok: ?*BOOL, signed: BOOL) callconv(cc) UINT {
    if (ok) |p| p.* = 0;
    const c = item(h, id) orelse return 0;
    var buf: [64]u8 = undefined;
    const t = std.mem.trim(u8, core.textOf(c, &buf), " ");
    if (signed != 0) {
        const v = std.fmt.parseInt(i32, t, 10) catch return 0;
        if (ok) |p| p.* = 1;
        return @bitCast(v);
    }
    const v = std.fmt.parseInt(u32, t, 10) catch return 0;
    if (ok) |p| p.* = 1;
    return v;
}

pub fn SetDlgItemInt(h: HWND, id: i32, v: UINT, signed: BOOL) callconv(cc) BOOL {
    var buf: [16:0]u8 = undefined;
    const t = if (signed != 0) std.fmt.bufPrintZ(&buf, "{d}", .{@as(i32, @bitCast(v))}) else std.fmt.bufPrintZ(&buf, "{d}", .{v});
    return SetDlgItemTextA(h, id, t catch return 0);
}

pub fn CheckDlgButton(h: HWND, id: i32, check: UINT) callconv(cc) BOOL {
    const c = item(h, id) orelse return 0;
    _ = core.send(c, w.BM_SETCHECK, check, 0);
    return 1;
}

pub fn IsDlgButtonChecked(h: HWND, id: i32) callconv(cc) UINT {
    const c = item(h, id) orelse return 0;
    return @intCast(core.send(c, w.BM_GETCHECK, 0, 0));
}

pub fn CheckRadioButton(h: HWND, first: i32, last: i32, check: i32) callconv(cc) BOOL {
    var id = first;
    while (id <= last) : (id += 1) {
        if (item(h, id)) |c| _ = core.send(c, w.BM_SETCHECK, @intFromBool(id == check), 0);
    }
    return 1;
}

// MESSAGE BOXES: a dialog made here; the icon a class of its own

fn iconProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    if (msg == w.WM_ERASEBKGND) return 1;
    if (msg != w.WM_PAINT) return core.DefWindowProcW(h, msg, wp, lp);
    var d: core.Draw = undefined;
    if (!core.beginDraw(x, &d)) return 0;
    defer core.endDraw(&d);
    const t = core.themeOf(x);
    const cr = x.clientRect();
    d.canvas.fill(d.r(cr), t.background);
    // the kind in the id: MB_ICON* >> 4:
    const kind: u32 = @intCast(x.id);
    const color = switch (kind) {
        1 => t.error_,
        3 => t.warning,
        else => t.focus,
    };
    d.canvas.fillRound(d.r(cr), @as(f32, @floatFromInt(cr.width())) / 2, color);
    const f = d.font(22, 800) orelse return 0;
    const glyph = switch (kind) {
        1 => "×",
        2 => "?",
        3 => "!",
        else => "i",
    };
    const gw = f.measure(glyph);
    const ink: u32 = if (kind == 3) 0x141312 else 0xFFFFFF;
    d.text(f, @divFloor(cr.width() - gw, 2), @divFloor(cr.height() - (f.ascent + f.descent), 2) + f.ascent, glyph, ink, null);
    return 0;
}

fn boxProc(h: HWND, msg: UINT, wp: WPARAM, _: LPARAM) callconv(cc) isize {
    if (msg == w.WM_COMMAND and (wp >> 16) == w.BN_CLICKED) {
        const id: isize = @intCast(wp & 0xFFFF);
        // Esc in a box without Cancel: OK if it is the only button:
        if (id == w.IDCANCEL and core.GetDlgItem(h, w.IDCANCEL) == 0) {
            if (core.GetDlgItem(h, w.IDOK) != 0 and core.GetDlgItem(h, w.IDNO) == 0) _ = EndDialog(h, w.IDOK);
            return 1;
        }
        _ = EndDialog(h, id);
        return 1;
    }
    if (msg == w.WM_INITDIALOG) return 1;
    return 0;
}

fn messageBox(owner_h: HWND, text: []const u8, caption: []const u8, kind: UINT) i32 {
    if (!core.ensure()) return 0;
    const s = core.scale();
    const fs = core.fonts() orelse return 0;
    const f = fs.get(.{ .size = core.Win.text_size, .weight = core.theme.text_weight }, s.dpi) catch return 0;
    const Btn = struct { id: i32, name: []const u8 };
    const sets = [_][]const Btn{
        &.{.{ .id = w.IDOK, .name = "OK" }},
        &.{ .{ .id = w.IDOK, .name = "OK" }, .{ .id = w.IDCANCEL, .name = "Cancel" } },
        &.{ .{ .id = w.IDABORT, .name = "&Abort" }, .{ .id = w.IDRETRY, .name = "&Retry" }, .{ .id = w.IDIGNORE, .name = "&Ignore" } },
        &.{ .{ .id = w.IDYES, .name = "&Yes" }, .{ .id = w.IDNO, .name = "&No" }, .{ .id = w.IDCANCEL, .name = "Cancel" } },
        &.{ .{ .id = w.IDYES, .name = "&Yes" }, .{ .id = w.IDNO, .name = "&No" } },
        &.{ .{ .id = w.IDRETRY, .name = "&Retry" }, .{ .id = w.IDCANCEL, .name = "Cancel" } },
    };
    const btns = sets[@min(kind & 0xF, sets.len - 1)];
    const icon = (kind >> 4) & 0xF;
    const def_i = @min((kind >> 8) & 0xF, btns.len - 1);
    // the layout, in pixels:
    const pad = s.px(20);
    const icon_w: i32 = if (icon != 0) s.px(32) else 0;
    const gap = s.px(16);
    const bw = s.px(88);
    const bh = s.px(26); // Windows' message box buttons: 88 by 26
    var lines: [64][]const u8 = undefined;
    const n = controls.wrap(f, text, s.px(420), &lines);
    var text_w: i32 = 0;
    for (lines[0..n]) |l| text_w = @max(text_w, f.measure(l));
    const text_h = @as(i32, @intCast(n)) * f.line;
    const buttons_w = @as(i32, @intCast(btns.len)) * bw + @as(i32, @intCast(btns.len - 1)) * s.px(8);
    const body_w = icon_w + (if (icon != 0) gap else 0) + text_w;
    const cw = @max(body_w, buttons_w) + 2 * pad;
    const body_h = @max(icon_w, text_h);
    const ch = pad + body_h + pad + bh + pad;
    const style: u32 = w.WS_CAPTION | w.WS_SYSMENU | w.WS_POPUP;
    const outer = core.outer(Rect.xywh(0, 0, cw, ch), style, s.dpi, false);
    const h = core.create(0, @intFromPtr("#32770"), caption, style, w.CW_USEDEFAULT, 0, outer.width(), outer.height(), owner_h, 0, 0, 0, true);
    const x = core.wndOf(h) orelse return 0;
    std.mem.writeInt(usize, x.extra[dwlp_dlgproc..][0..ptr_size], @intFromPtr(&boxProc), .little);
    if (icon != 0) _ = core.create(0, @intFromPtr("ZdosMsgIcon"), "", w.WS_CHILD | w.WS_VISIBLE, pad, pad + @divFloor(body_h - icon_w, 2), icon_w, icon_w, h, icon, 0, 0, true);
    const tx = pad + icon_w + (if (icon != 0) gap else 0);
    _ = core.create(0, @intFromPtr("Static"), text, w.WS_CHILD | w.WS_VISIBLE | w.SS_NOPREFIX, tx, pad + @divFloor(body_h - text_h, 2), text_w + s.px(2), text_h, h, 0xFFFF, 0, 0, true);
    var bx = cw - pad - buttons_w;
    for (btns, 0..) |b, i| {
        const bs: u32 = w.WS_CHILD | w.WS_VISIBLE | w.WS_TABSTOP | (if (i == def_i) @as(u32, w.BS_DEFPUSHBUTTON) else w.BS_PUSHBUTTON);
        _ = core.create(0, @intFromPtr("Button"), b.name, bs, bx, ch - pad - bh, bw, bh, h, @intCast(b.id), 0, 0, true);
        bx += bw + s.px(8);
    }
    centre(x, core.wndOf(owner_h));
    if (core.wndOf(core.GetDlgItem(h, btns[def_i].id))) |c| focusTo(c);
    x.focus = core.focus;
    return @intCast(runModal(x));
}

pub fn MessageBoxW(owner: HWND, text: ?[*:0]const u16, caption: ?[*:0]const u16, kind: UINT) callconv(cc) i32 {
    var tb: [2048]u8 = undefined;
    var cb: [256]u8 = undefined;
    return messageBox(owner, if (text) |t| w.fromWide(t, -1, &tb) else "", if (caption) |c| w.fromWide(c, -1, &cb) else "Error", kind);
}

pub fn MessageBoxA(owner: HWND, text: ?[*:0]const u8, caption: ?[*:0]const u8, kind: UINT) callconv(cc) i32 {
    return messageBox(owner, if (text) |t| std.mem.span(t) else "", if (caption) |c| std.mem.span(c) else "Error", kind);
}

// MESSAGE BOXES FROM MSGBOXPARAMS: text and caption may be
// string resource numbers; a program's own icon (MB_USERICON)
// shows as the information one; help ID and callback unused
const MSGBOXPARAMSW = extern struct {
    cbSize: UINT,
    hwndOwner: HWND,
    hInstance: HANDLE,
    lpszText: usize,
    lpszCaption: usize,
    dwStyle: u32,
    lpszIcon: usize,
    dwContextHelpId: usize,
    lpfnMsgBoxCallback: ?*const anyopaque,
    dwLanguageId: u32,
};
const MB_USERICON: u32 = 0x80;

fn boxKind(style: u32) UINT {
    return if (style & 0xF0 == MB_USERICON) (style & ~@as(u32, 0xF0)) | 0x40 else style;
}

// A string or a string resource's number, as UTF-8
fn resText(inst: HANDLE, p: usize, wide: bool, buf: []u8, dflt: []const u8) []const u8 {
    if (p == 0) return dflt;
    if (p < 0x10000) {
        var wb: [1024]u16 = undefined;
        const n = resources.LoadStringW(inst, @intCast(p), &wb, wb.len);
        return w.fromWide(&wb, n, buf);
    }
    if (wide) return w.fromWide(@ptrFromInt(p), -1, buf);
    return std.mem.span(@as([*:0]const u8, @ptrFromInt(p)));
}

fn boxIndirect(p: ?*const anyopaque, wide: bool) i32 {
    const m: *const MSGBOXPARAMSW = @ptrCast(@alignCast(p orelse return 0));
    var tb: [2048]u8 = undefined;
    var cb: [256]u8 = undefined;
    const text = resText(m.hInstance, m.lpszText, wide, &tb, "");
    const caption = resText(m.hInstance, m.lpszCaption, wide, &cb, "Error");
    return messageBox(m.hwndOwner, text, caption, boxKind(m.dwStyle));
}

pub fn MessageBoxIndirectW(p: ?*const anyopaque) callconv(cc) i32 {
    return boxIndirect(p, true);
}

// MSGBOXPARAMSA: the same layout, narrow strings
pub fn MessageBoxIndirectA(p: ?*const anyopaque) callconv(cc) i32 {
    return boxIndirect(p, false);
}
