// The built-in control classes: BUTTON (push, check box, radio,
// group box), STATIC, EDIT (one line or several), LISTBOX and
// COMBOBOX (a list that drops down, with an edit field or not),
// drawn in ZDOS's look.
const std = @import("std");
const core = @import("../user.zig");
const scroll = @import("scroll.zig");
const menus = @import("menus.zig");
const clipboard = @import("clipboard.zig");
const common = @import("common.zig");
const richedit = @import("richedit.zig");
const icons = @import("icons.zig");
const screen = @import("screen.zig");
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

pub fn register() void {
    core.registerBuiltin("Button", w.CS_DBLCLKS, buttonProc, 0, 0);
    core.registerBuiltin("Static", 0, staticProc, 0, 0);
    core.registerBuiltin("Edit", w.CS_DBLCLKS, editProc, 0, 0);
    richedit.register();
    core.registerBuiltin("ListBox", w.CS_DBLCLKS, listProc, 0, 0);
    core.registerBuiltin("ComboBox", w.CS_DBLCLKS, comboProc, 0, 0);
}

// HELPERS

fn def(x: *Wnd, msg: UINT, wp: WPARAM, lp: LPARAM) LRESULT {
    return core.DefWindowProcW(x.hwnd, msg, wp, lp);
}

fn state(comptime T: type, x: *Wnd) ?*T {
    return @ptrCast(@alignCast(x.data orelse return null));
}

fn make(comptime T: type, x: *Wnd) LRESULT {
    const st = a.create(T) catch return 0;
    st.* = .{};
    x.data = st;
    return 1;
}

fn drop(comptime T: type, x: *Wnd) void {
    const st = state(T, x) orelse return;
    if (@hasDecl(T, "deinit")) st.deinit();
    a.destroy(st);
    x.data = null;
}

// WM_COMMAND to the parent
pub fn notify(x: *Wnd, code: u16) void {
    const p = x.parent orelse x.owner orelse return;
    const id: usize = @as(usize, @bitCast(x.id)) & 0xFFFF;
    _ = core.send(p, w.WM_COMMAND, @as(usize, code) << 16 | id, @bitCast(x.hwnd));
}

fn inval(x: *Wnd) void {
    core.invalidate(x, x.clientRect(), false);
}

fn ptr(lp: LPARAM) usize {
    return @bitCast(lp);
}

// A W message's string as UTF-8
fn wideArg(lp: LPARAM, buf: []u8) []u8 {
    if (lp == 0) return buf[0..0];
    return w.fromWide(@ptrFromInt(ptr(lp)), -1, buf);
}

// Text out as UTF-16 into lp, room n units (0: no limit known)
fn wideOut(t: []const u8, n: usize, lp: LPARAM) LRESULT {
    if (lp == 0) return 0;
    const out: [*]u16 = @ptrFromInt(ptr(lp));
    return @intCast(w.toWide(t, out[0..if (n == 0) 65536 else n]));
}

// An item's data as its "text" (data only lists): the value
fn dataOut(v: LPARAM, lp: LPARAM) LRESULT {
    if (lp == 0) return @sizeOf(usize);
    std.mem.writeInt(usize, @as(*[@sizeOf(usize)]u8, @ptrFromInt(ptr(lp))), @bitCast(v), .little);
    return @sizeOf(usize);
}

// Owner-drawn without LBS_HASSTRINGS / CBS_HASSTRINGS: items are
// data, the string messages' lp the data (SendMessageA too)
pub fn listData(x: *const Wnd) bool {
    return x.style & (LBS_OWNERDRAWFIXED | LBS_OWNERDRAWVARIABLE) != 0 and x.style & 0x40 == 0;
}

pub fn comboData(x: *const Wnd) bool {
    return x.style & 0x30 != 0 and x.style & 0x200 == 0;
}

fn wideLen(t: []const u8) LRESULT {
    var n: usize = 0;
    var it = std.unicode.Utf8View.initUnchecked(t).iterator();
    while (it.nextCodepoint()) |cp| n += if (cp >= 0x10000) 2 else 1;
    return @intCast(n);
}

// A label without its & marks (&& is &)
fn label(src: []const u8, buf: []u8) []u8 {
    var n: usize = 0;
    var i: usize = 0;
    while (i < src.len and n < buf.len) : (i += 1) {
        if (src[i] == '&') {
            if (i + 1 < src.len and src[i + 1] == '&') i += 1 else continue;
        }
        buf[n] = src[i];
        n += 1;
    }
    return buf[0..n];
}

fn shift() bool {
    return core.GetKeyState(0x10) < 0;
}

fn ctrl() bool {
    return core.GetKeyState(0x11) < 0;
}

fn focused(x: *Wnd) bool {
    return core.focus == x;
}

fn mouseX(lp: LPARAM) i32 {
    return @as(i16, @bitCast(w.loword(@bitCast(lp))));
}

fn mouseY(lp: LPARAM) i32 {
    return @as(i16, @bitCast(@as(u16, @truncate(ptr(lp) >> 16))));
}

// A field's edge on its own colour: the theme's border, else (a
// program's colour close to it: Notepad++'s dark mode) a shade of
// the text over it, as Windows' dark fields have
fn edgeOn(t: *const Theme, field: u32) u32 {
    return if (lightDiff(t.border, field) >= 28) t.border else gdi.mix(field, t.text, 64);
}

fn lightOf(c: u32) i32 {
    return @intCast(((c >> 16 & 0xFF) * 3 + (c >> 8 & 0xFF) * 6 + (c & 0xFF)) / 10);
}

fn lightDiff(c1: u32, c2: u32) u32 {
    return @abs(lightOf(c1) - lightOf(c2));
}

fn ring(d: *Draw, r: Rect, radius: f32) void {
    const k = d.s.line(1);
    d.canvas.frameRound(d.r(r), radius, @floatFromInt(k), core.theme.focus);
}

// Text centred in r's height at x (client coordinates)
fn textMid(d: *Draw, f: *gdi.Font, r: Rect, x: i32, t: []const u8, color: u32, clip: ?Rect) void {
    const y = r.top + @divFloor(r.height() - (f.ascent + f.descent), 2) + f.ascent;
    d.text(f, x, y, t, color, clip);
}

// A text's lines, as Windows breaks them: at \r\n, \n or \r alone
const Lines = struct {
    text: []const u8,
    at: usize = 0,
    done: bool = false,

    fn next(it: *Lines) ?[]const u8 {
        if (it.done) return null;
        const t = it.text;
        var k = it.at;
        while (k < t.len and t[k] != '\n' and t[k] != '\r') k += 1;
        const line = t[it.at..k];
        if (k >= t.len) {
            it.done = true;
        } else {
            k += if (t[k] == '\r' and k + 1 < t.len and t[k + 1] == '\n') 2 else 1;
        }
        it.at = k;
        return line;
    }
};

// Lines of at most width px, broken at spaces and at line ends
pub fn wrap(f: *gdi.Font, text: []const u8, width: i32, out: [][]const u8) usize {
    var n: usize = 0;
    var paras: Lines = .{ .text = text };
    while (paras.next()) |p_| {
        var para = p_;
        while (n < out.len) {
            var line = para;
            if (f.measure(para) > width) {
                var cut: ?usize = null;
                for (para, 0..) |ch, k| {
                    if (ch == ' ' and f.measure(para[0..k]) <= width) cut = k;
                }
                if (cut) |k| line = para[0..k];
            }
            out[n] = line;
            n += 1;
            if (line.len == para.len) break;
            para = para[line.len + 1 ..];
        }
    }
    return n;
}

// A text's lines, not wrapped
fn splitLines(text: []const u8, out: [][]const u8) usize {
    var n: usize = 0;
    var it: Lines = .{ .text = text };
    while (it.next()) |l| {
        if (n == out.len) break;
        out[n] = l;
        n += 1;
    }
    return n;
}

fn chevron(d: *Draw, cx: i32, cy: i32, color: u32) void {
    const h: f32 = @floatFromInt(d.s.px(4));
    const lw = @round(@max(1, d.s.size(1.25)));
    const x: f32 = @as(f32, @floatFromInt(cx + d.ox)) + 0.5;
    const y: f32 = @as(f32, @floatFromInt(cy + d.oy)) + 0.5;
    d.canvas.polyline(&.{ .{ x - h, y - h / 2 }, .{ x, y + h / 2 }, .{ x + h, y - h / 2 } }, lw, color);
}

// BUTTON

const Button = struct {
    check: u32 = 0,
    pressed: bool = false,
    hot: bool = false,
    tracking: bool = false,
    space: bool = false,
    // a picture: an image list's first (BCM_SETIMAGELIST: aligned,
    // with a margin) or a bitmap (BM_SETIMAGE)
    images: usize = 0,
    image_align: u32 = 0,
    margin: w.RECT = .{},
    bitmap: usize = 0,
};

const BCM_SETIMAGELIST = 0x1602;
const BCM_GETIMAGELIST = 0x1603;
const BM_SETIMAGE = 0x00F7;
const BM_GETIMAGE = 0x00F6;
const BUTTON_IMAGELIST = extern struct { himl: usize, margin: w.RECT, uAlign: u32 };

fn kind(x: *const Wnd) u32 {
    return x.style & w.BS_TYPEMASK;
}

// OWNER-DRAWN CONTROLS: the parent draws them (WM_DRAWITEM with a DC
// on the control), as on Windows

const DRAWITEMSTRUCT = extern struct { CtlType: u32, CtlID: u32, itemID: u32, itemAction: u32, itemState: u32, hwndItem: HWND, hDC: w.HDC, rcItem: w.RECT, itemData: usize };
const MEASUREITEMSTRUCT = extern struct { CtlType: u32, CtlID: u32, itemID: u32, itemWidth: u32, itemHeight: u32, itemData: usize };
const WM_DRAWITEM = 0x002B;
const WM_MEASUREITEM = 0x002C;
const ODT_LISTBOX = 2;
const ODT_BUTTON = 4;
const ODT_STATIC = 5;
const ODS_SELECTED = 0x1;
const ODS_DISABLED = 0x4;
const ODS_FOCUS = 0x10;
const BS_OWNERDRAW = 0xB;
const BS_MULTILINE = 0x2000;
const SS_OWNERDRAW = 0xD;

// The update taken (as BeginPaint would), a DC on the control for its
// parent's drawing (0: not on screen)
fn ownerDc(x: *Wnd) w.HDC {
    var d: Draw = undefined;
    if (core.beginDraw(x, &d)) core.endDraw(&d);
    return core.GetDC(x.hwnd);
}

fn drawItem(x: *Wnd, dc: w.HDC, ctl: u32, item: u32, st: u32, r: Rect, data: usize) void {
    const p = x.parent orelse return;
    var dis: DRAWITEMSTRUCT = .{
        .CtlType = ctl,
        .CtlID = @truncate(@as(usize, @bitCast(x.id))),
        .itemID = item,
        .itemAction = 1, // ODA_DRAWENTIRE
        .itemState = st | (if (!x.enabled) @as(u32, ODS_DISABLED) else 0),
        .hwndItem = x.hwnd,
        .hDC = dc,
        .rcItem = .{ .left = r.left, .top = r.top, .right = r.right, .bottom = r.bottom },
        .itemData = data,
    };
    _ = core.send(p, WM_DRAWITEM, @bitCast(x.id), @bitCast(@intFromPtr(&dis)));
}

// THE PARENT'S COLOURS (WM_CTLCOLORSTATIC ...): the brush it gives
// for the background, the text colour it sets; null: the theme's
// (as Windows' controls: programs' dark dialogs colour them so)
pub const Colors = struct { bg: ?u32 = null, fg: ?u32 = null };
const WM_CTLCOLOREDIT = 0x0133;
const WM_CTLCOLORLISTBOX = 0x0134;
const WM_CTLCOLORBTN = 0x0135;
pub const WM_CTLCOLORSTATIC = 0x0138;
const WS_EX_CLIENTEDGE = 0x200;

fn rgbOf(c: u32) u32 {
    return (c & 0xFF) << 16 | (c & 0xFF00) | (c >> 16 & 0xFF);
}

// The look that goes with a background the parent gave: a control's
// parts drawn in it match the program's colors (its own dark or light
// dialog, whatever the window's look says)
pub fn lookOn(bg: ?u32, t: *const Theme) *const Theme {
    const c = bg orelse return t;
    const lum = (c >> 16 & 0xFF) * 299 + (c >> 8 & 0xFF) * 587 + (c & 0xFF) * 114;
    return if (lum < 128 * 1000) &gdi.dark else &gdi.light;
}

pub fn parentColors(x: *Wnd, msg: UINT) Colors {
    const p = x.parent orelse return .{};
    const g = core.gdi_t;
    const dc = core.GetDC(x.hwnd);
    if (dc == 0) return .{};
    defer _ = core.ReleaseDC(x.hwnd, dc);
    const unset: u32 = 0x00010203; // a colour no one sets
    _ = g.SetTextColor(dc, unset);
    const brush = core.send(p, msg, dc, @bitCast(x.hwnd));
    var c: Colors = .{};
    if (brush != 0) {
        var lb: zdos.gdi_api.LOGBRUSH = undefined;
        if (g.GetObjectW(@bitCast(brush), @sizeOf(zdos.gdi_api.LOGBRUSH), &lb) != 0 and lb.lbStyle == 0) c.bg = rgbOf(lb.lbColor); // BS_SOLID
    }
    const tc = g.GetTextColor(dc);
    if (tc != unset) c.fg = rgbOf(tc);
    return c;
}

// A button or static drawn whole by its parent
fn paintOwner(x: *Wnd, ctl: u32, st: u32) void {
    const dc = ownerDc(x);
    if (dc == 0) return;
    defer _ = core.ReleaseDC(x.hwnd, dc);
    drawItem(x, dc, ctl, 0, st, x.clientRect(), 0);
}

// Push buttons: plain, split (BS_SPLITBUTTON 0xC: an arrow on the
// right opening the program's menu, BCN_DROPDOWN) and command links
// (0xE), each also as the default one
const BS_SPLITBUTTON = 0xC;
const BS_DEFSPLITBUTTON = 0xD;
const BS_COMMANDLINK = 0xE;
const BS_DEFCOMMANDLINK = 0xF;
const BCN_DROPDOWN: i32 = -1250 + 2;

fn isPush(x: *const Wnd) bool {
    return switch (kind(x)) {
        w.BS_PUSHBUTTON, w.BS_DEFPUSHBUTTON, BS_SPLITBUTTON, BS_DEFSPLITBUTTON, BS_COMMANDLINK, BS_DEFCOMMANDLINK => true,
        else => false,
    };
}

fn isDefault(x: *const Wnd) bool {
    return kind(x) == w.BS_DEFPUSHBUTTON or kind(x) == BS_DEFSPLITBUTTON or kind(x) == BS_DEFCOMMANDLINK;
}

fn isSplit(x: *const Wnd) bool {
    return kind(x) == BS_SPLITBUTTON or kind(x) == BS_DEFSPLITBUTTON;
}

// A split button's arrow part (client coordinates)
fn arrowPart(x: *const Wnd) Rect {
    const cr = x.clientRect();
    const aw = core.scale().px(18);
    return .{ .left = cr.right - aw, .top = cr.top, .right = cr.right, .bottom = cr.bottom };
}

// Its arrow clicked: the parent's menu (NMBCDROPDOWN:
// the arrow's rectangle)
fn splitDropDown(x: *Wnd) void {
    const p = x.parent orelse return;
    const NMBCDROPDOWN = extern struct { hdr: extern struct { hwndFrom: HWND, idFrom: usize, code: u32 }, rcButton: w.RECT };
    var nm: NMBCDROPDOWN = .{ .hdr = .{ .hwndFrom = x.hwnd, .idFrom = @bitCast(x.id), .code = @bitCast(BCN_DROPDOWN) }, .rcButton = arrowPart(x) };
    // WM_NOTIFY
    _ = core.send(p, 0x004E, @bitCast(x.id), @bitCast(@intFromPtr(&nm)));
}

// The parent painted under it (Windows' group box shows its parent
// inside the frame; WS_EX_TRANSPARENT windows)
pub fn paintsThrough(x: *const Wnd) bool {
    if (x.ex & 0x20 != 0) return true; // WS_EX_TRANSPARENT
    return core.classProc(x) == &buttonProc and kind(x) == w.BS_GROUPBOX;
}

// The mouse through it to what's under (childAt): group boxes and
// statics without SS_NOTIFY, as Windows' HTTRANSPARENT
pub fn mouseThrough(x: *const Wnd) bool {
    if (core.classProc(x) == &buttonProc) return kind(x) == w.BS_GROUPBOX;
    // SS_NOTIFY
    if (core.classProc(x) == &staticProc) return x.style & 0x100 == 0;
    return false;
}

fn isRadio(x: *const Wnd) bool {
    return kind(x) == w.BS_RADIOBUTTON or kind(x) == w.BS_AUTORADIOBUTTON;
}

// x's group among its siblings: from one with WS_GROUP to the next
pub fn group(x: *Wnd) []*Wnd {
    const p = x.parent orelse return &.{};
    const k = p.children.items;
    const i = for (k, 0..) |c, n| {
        if (c == x) break n;
    } else return k[0..0];
    var lo = i;
    while (lo > 0 and k[lo].style & w.WS_GROUP == 0) lo -= 1;
    var hi = i + 1;
    while (hi < k.len and k[hi].style & w.WS_GROUP == 0) hi += 1;
    return k[lo..hi];
}

fn click(x: *Wnd) void {
    const b = state(Button, x) orelse return;
    switch (kind(x)) {
        w.BS_AUTOCHECKBOX => b.check = if (b.check == 0) 1 else 0,
        w.BS_AUTO3STATE => b.check = (b.check + 1) % 3,
        w.BS_AUTORADIOBUTTON => {
            for (group(x)) |o| {
                if (o == x or core.classProc(o) != core.classProc(x) or kind(o) != w.BS_AUTORADIOBUTTON) continue;
                if (state(Button, o)) |ob| if (ob.check != 0) {
                    ob.check = 0;
                    inval(o);
                };
            }
            b.check = 1;
        },
        else => {},
    }
    inval(x);
    notify(x, w.BN_CLICKED);
}

fn buttonProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    if (msg == w.WM_NCCREATE) return make(Button, x);
    const b = state(Button, x) orelse return def(x, msg, wp, lp);
    switch (msg) {
        w.WM_NCDESTROY => drop(Button, x),
        w.WM_PAINT => paintButton(x, b),
        w.WM_ERASEBKGND => return 1,
        w.WM_LBUTTONDOWN, w.WM_LBUTTONDBLCLK => {
            if (kind(x) == w.BS_GROUPBOX) return 0;
            if (isSplit(x) and x.enabled and arrowPart(x).contains(mouseX(lp), mouseY(lp))) {
                _ = core.SetFocus(h);
                splitDropDown(x);
                return 0;
            }
            _ = core.SetFocus(h);
            core.capture = x;
            b.tracking = true;
            b.pressed = true;
            inval(x);
        },
        w.WM_MOUSEMOVE => {
            if (kind(x) == w.BS_GROUPBOX) return 0;
            if (!b.hot) {
                b.hot = true;
                x.track_leave = true;
                inval(x);
            }
            if (b.tracking) {
                const in = x.clientRect().contains(mouseX(lp), mouseY(lp));
                if (in != b.pressed) {
                    b.pressed = in;
                    inval(x);
                }
            }
        },
        w.WM_MOUSELEAVE => {
            b.hot = false;
            inval(x);
        },
        w.WM_LBUTTONUP => if (b.tracking) {
            b.tracking = false;
            if (core.capture == x) core.capture = null;
            const was = b.pressed;
            b.pressed = false;
            inval(x);
            if (was) click(x);
        },
        w.WM_KEYDOWN => if (wp == 0x20 and !b.space) {
            b.space = true;
            b.pressed = true;
            inval(x);
        },
        w.WM_KEYUP => if (wp == 0x20 and b.space) {
            b.space = false;
            b.pressed = false;
            click(x);
        },
        w.WM_SETFOCUS => inval(x),
        w.WM_KILLFOCUS => {
            b.pressed = false;
            b.space = false;
            inval(x);
        },
        w.WM_ENABLE => inval(x),
        w.WM_GETDLGCODE => return switch (kind(x)) {
            w.BS_DEFPUSHBUTTON, BS_DEFSPLITBUTTON, BS_DEFCOMMANDLINK => w.DLGC_BUTTON | w.DLGC_DEFPUSHBUTTON,
            w.BS_PUSHBUTTON, BS_SPLITBUTTON, BS_COMMANDLINK => w.DLGC_BUTTON | w.DLGC_UNDEFPUSHBUTTON,
            w.BS_RADIOBUTTON, w.BS_AUTORADIOBUTTON => w.DLGC_BUTTON | w.DLGC_RADIOBUTTON,
            w.BS_GROUPBOX => w.DLGC_STATIC,
            else => w.DLGC_BUTTON,
        },
        w.BM_GETCHECK => return @intCast(b.check),
        w.BM_SETCHECK => {
            b.check = @intCast(wp & 3);
            inval(x);
        },
        w.BM_GETSTATE => return @intCast(b.check | (if (b.pressed) @as(u32, w.BST_PUSHED) else 0) | (if (focused(x)) @as(u32, w.BST_FOCUS) else 0)),
        w.BM_SETSTATE => {
            b.pressed = wp != 0;
            inval(x);
        },
        w.BM_SETSTYLE => {
            var new: u32 = @truncate(wp & 0xFFFF);
            // the dialog's default moved (BS_DEFPUSHBUTTON / BS_PUSHBUTTON):
            // a split button or command link stays one:
            const t = new & w.BS_TYPEMASK;
            if ((isSplit(x) or kind(x) >= BS_COMMANDLINK) and (t == w.BS_DEFPUSHBUTTON or t == w.BS_PUSHBUTTON)) {
                const base: u32 = if (isSplit(x)) BS_SPLITBUTTON else BS_COMMANDLINK;
                new = (new & ~@as(u32, w.BS_TYPEMASK)) | base | @intFromBool(t == w.BS_DEFPUSHBUTTON);
            }
            // the type only, as Windows' (BS_MULTILINE and such kept):
            x.style = (x.style & ~@as(u32, w.BS_TYPEMASK)) | (new & w.BS_TYPEMASK);
            if (lp != 0) inval(x);
        },
        w.BM_CLICK => click(x),
        BCM_SETIMAGELIST => {
            const bi: *const BUTTON_IMAGELIST = @ptrFromInt(@as(usize, @bitCast(lp)));
            b.images = bi.himl;
            b.margin = bi.margin;
            b.image_align = bi.uAlign;
            inval(x);
            return 1;
        },
        BCM_GETIMAGELIST => {
            const bi: *BUTTON_IMAGELIST = @ptrFromInt(@as(usize, @bitCast(lp)));
            bi.* = .{ .himl = b.images, .margin = b.margin, .uAlign = b.image_align };
            return 1;
        },
        BM_SETIMAGE => {
            const old = b.bitmap;
            if (wp == 0) b.bitmap = @bitCast(lp); // IMAGE_BITMAP
            inval(x);
            return @bitCast(old);
        },
        BM_GETIMAGE => return @bitCast(b.bitmap),
        else => return def(x, msg, wp, lp),
    }
    return 0;
}

// A button's picture: its size, drawn at x, y (client coordinates)
fn picture(b: *const Button) struct { w: i32, h: i32 } {
    if (b.images != 0) if (common.comctl()) |c| {
        var cx: i32 = 0;
        var cy: i32 = 0;
        if (c.ImageList_GetIconSize(b.images, &cx, &cy) != 0) return .{ .w = cx, .h = cy };
    };
    if (b.bitmap != 0) {
        var bm: gdi.Surface = undefined;
        if (core.gdi_t.zdos_gdi_bitmap_surface(b.bitmap, &bm) != 0) return .{ .w = @intCast(bm.width), .h = @intCast(bm.height) };
    }
    return .{ .w = 0, .h = 0 };
}

fn drawPicture(d: *Draw, b: *const Button, px_: i32, py_: i32) void {
    if (b.images != 0) return common.drawImage(d, b.images, 0, px_, py_);
    var bm: gdi.Surface = undefined;
    if (core.gdi_t.zdos_gdi_bitmap_surface(b.bitmap, &bm) == 0) return;
    const at = d.r(Rect.xywh(px_, py_, @intCast(bm.width), @intCast(bm.height)));
    for (d.canvas.clips()) |clip| {
        const area = at.intersect(clip).intersect(d.canvas.surface.bounds());
        var y = area.top;
        while (y < area.bottom) : (y += 1) {
            const dst = d.canvas.surface.row(y);
            var xx = area.left;
            while (xx < area.right) : (xx += 1) dst[@intCast(xx)] = bm.get(xx - at.left, y - at.top);
        }
    }
}

fn paintButton(x: *Wnd, b: *Button) void {
    if (kind(x) == BS_OWNERDRAW) return paintOwner(x, ODT_BUTTON, (if (b.pressed) @as(u32, ODS_SELECTED) else 0) | (if (focused(x)) @as(u32, ODS_FOCUS) else 0));
    var d: Draw = undefined;
    if (!core.beginDraw(x, &d)) return;
    defer core.endDraw(&d);
    // check boxes, radio buttons, group boxes: the parent's colours;
    // push buttons: its background around the face (WM_CTLCOLORBTN, else
    // the static one: a dark dialog's), the face and text the look of
    // that background:
    const pc: Colors = if (isPush(x)) .{ .bg = parentColors(x, WM_CTLCOLORBTN).bg orelse parentColors(x, WM_CTLCOLORSTATIC).bg } else parentColors(x, WM_CTLCOLORSTATIC);
    const t = lookOn(pc.bg, core.themeOf(x));
    const bg = pc.bg orelse t.background;
    const s = d.s;
    const cr = x.clientRect();
    if (kind(x) != w.BS_GROUPBOX) d.canvas.fill(d.r(cr), bg);
    var lbuf: [256]u8 = undefined;
    const text = label(x.title[0..x.title_len], &lbuf);
    const on = x.enabled;
    const ink = if (on) (pc.fg orelse t.text) else t.text_dim;
    const rad: f32 = @floatFromInt(s.px(Theme.radius));
    const show_ring = focused(x) and core.cues;
    if (isPush(x)) {
        // the face the whole rectangle, as Windows' (as tall as the
        // combo boxes beside it); the focus ring inside it:
        const room: i32 = 0;
        const face_r = cr;
        const default = isDefault(x);
        var face = if (default) t.default_face else if (b.pressed) t.button_pressed else if (b.hot) t.button_hover else t.face;
        if (default and b.pressed) face = gdi.mix(t.default_face, 0x000000, 60);
        if (default and b.hot and !b.pressed) face = gdi.mix(t.default_face, 0xFFFFFF, 24);
        if (!on) face = t.face;
        d.canvas.fillRound(d.r(face_r), rad, face);
        // a plain button's edge (white on the dialog's grey):
        if (!default or !on) d.canvas.frameRound(d.r(face_r), rad, @floatFromInt(s.line(1)), if (b.hot and on) t.focus else gdi.mix(t.border, face, 100));
        if (show_ring) ring(&d, cr.inset(s.px(3)), @max(1, rad - @as(f32, @floatFromInt(s.px(2)))));
        const f = core.fontOf(x, if (default) 600 else 500) orelse return;
        const tw = f.measure(text);
        // the picture: left or right of the text, else in the middle:
        var text_r = cr;
        // a split button: its arrow part on the right, a line before it:
        if (isSplit(x)) {
            const ar = arrowPart(x);
            text_r.right = ar.left;
            d.canvas.fill(d.r(.{ .left = ar.left, .top = ar.top + s.px(5), .right = ar.left + s.line(1), .bottom = ar.bottom - s.px(5) }), if (default and on) t.default_text else t.border);
            chevron(&d, ar.left + @divFloor(ar.width(), 2), ar.top + @divFloor(ar.height(), 2), if (default and on) t.default_text else ink);
        }
        const pic = picture(b);
        if (pic.w > 0) {
            const iy = cr.top + @divFloor(cr.height() - pic.h, 2);
            const ix = switch (b.image_align) {
                // BUTTON_IMAGELIST_ALIGN_LEFT:
                0 => cr.left + room + b.margin.left + s.px(4),
                // RIGHT:
                1 => cr.right - room - b.margin.right - s.px(4) - pic.w,
                else => cr.left + @divFloor(cr.width() - pic.w, 2),
            };
            drawPicture(&d, b, ix, iy);
            if (b.image_align == 0) text_r.left = ix + pic.w;
            if (b.image_align == 1) text_r.right = ix;
        }
        const text_ink = if (default and on) t.default_text else ink;
        // BS_MULTILINE: wrapped at words when too wide,
        // the lines centred:
        const room_w = text_r.width() - 2 * s.px(8);
        if (x.style & BS_MULTILINE != 0 and tw > room_w) {
            var lines: [8][]const u8 = undefined;
            const n = wrap(f, text, room_w, &lines);
            const lh = f.line;
            var y = cr.top + @divFloor(cr.height() - @as(i32, @intCast(n)) * lh, 2) + f.ascent;
            for (lines[0..n]) |l| {
                d.text(f, text_r.left + @divFloor(text_r.width() - f.measure(l), 2), y, l, text_ink, cr);
                y += lh;
            }
            return;
        }
        if (text.len > 0) textMid(&d, f, text_r, text_r.left + @divFloor(text_r.width() - tw, 2), text, text_ink, cr);
        return;
    }
    const f = core.fontOf(x, core.theme.text_weight) orelse return;
    if (kind(x) == w.BS_GROUPBOX) {
        const top = @divFloor(f.ascent + f.descent, 2);
        const frame_r = Rect{ .left = cr.left, .top = cr.top + top, .right = cr.right, .bottom = cr.bottom };
        // the edges only (the controls inside are siblings):
        const band = s.px(Theme.radius) + s.line(1);
        d.canvas.fill(d.r(.{ .left = cr.left, .top = cr.top, .right = cr.right, .bottom = frame_r.top + band }), bg);
        d.canvas.fill(d.r(.{ .left = cr.left, .top = cr.bottom - band, .right = cr.right, .bottom = cr.bottom }), bg);
        d.canvas.fill(d.r(.{ .left = cr.left, .top = cr.top, .right = cr.left + band, .bottom = cr.bottom }), bg);
        d.canvas.fill(d.r(.{ .left = cr.right - band, .top = cr.top, .right = cr.right, .bottom = cr.bottom }), bg);
        d.canvas.frameRound(d.r(frame_r), rad, @floatFromInt(s.line(1)), t.border);
        if (text.len > 0) {
            const tw = f.measure(text);
            // BS_CENTER, BS_RIGHT (BS_LEFT and none: the left):
            const tx = switch (x.style & 0x300) {
                0x300 => @divFloor(cr.width() - tw, 2),
                0x200 => cr.right - s.px(8) - tw,
                else => s.px(8),
            };
            d.canvas.fill(d.r(Rect.xywh(tx - s.px(2), cr.top, tw + s.px(4), f.ascent + f.descent)), bg);
            d.text(f, tx, cr.top + f.ascent, text, ink, null);
        }
        return;
    }
    // check box or radio: the box, then the text:
    const size = s.px(core.Win.check_size);
    const box = Rect.xywh(cr.left + s.line(1), cr.top + @divFloor(cr.height() - size, 2), size, size);
    const radio = isRadio(x);
    const box_rad: f32 = if (radio) @as(f32, @floatFromInt(size)) / 2 else @floatFromInt(s.px(3));
    const fill = if (b.pressed) t.button_pressed else if (b.hot and on) t.button_hover else t.face;
    d.canvas.fillRound(d.r(box), box_rad, fill);
    d.canvas.frameRound(d.r(box), box_rad, @floatFromInt(s.line(1)), if (show_ring) t.focus else t.border);
    if (b.check == 1 and radio) {
        const dot = box.inset(s.px(3));
        d.canvas.fillRound(d.r(dot), @as(f32, @floatFromInt(dot.width())) / 2, ink);
    } else if (b.check == 1) {
        const fx: f32 = @floatFromInt(box.left + d.ox);
        const fy: f32 = @floatFromInt(box.top + d.oy);
        const side: f32 = @floatFromInt(size);
        d.canvas.polyline(&.{
            .{ fx + side * 0.24, fy + side * 0.52 },
            .{ fx + side * 0.43, fy + side * 0.70 },
            .{ fx + side * 0.77, fy + side * 0.32 },
        }, @max(1.5, side * 0.14), ink);
    } else if (b.check == 2) {
        const bar = Rect.xywh(box.left + s.px(4), box.top + @divFloor(size - s.px(2), 2), size - s.px(8), s.px(2));
        d.canvas.fill(d.r(bar), ink);
    }
    textMid(&d, f, cr, box.right + s.px(core.Win.check_gap), text, ink, cr);
}

// STATIC: text, a picture (SS_ICON, SS_BITMAP: from the program's
// resources by the title, "#id" or a name, or STM_SETIMAGE's), filled
// and framed rectangles, etched lines and frames, SS_SUNKEN's edge

const SS_ICON = 3;
const SS_BLACKRECT = 4;
const SS_GRAYRECT = 5;
const SS_WHITERECT = 6;
const SS_BLACKFRAME = 7;
const SS_GRAYFRAME = 8;
const SS_WHITEFRAME = 9;
const SS_BITMAP = 0xE;
const SS_ETCHEDVERT = 0x11;
const SS_ETCHEDFRAME = 0x12;
const SS_SUNKEN = 0x1000;
const STM_SETICON = 0x0170;
const STM_GETICON = 0x0171;
const STM_SETIMAGE = 0x0172;
const STM_GETIMAGE = 0x0173;
const IMAGE_BITMAP = 0;
const IMAGE_ICON = 1;
const IMAGE_CURSOR = 2;

const Picture = struct {
    icon: w.HANDLE = 0,
    bitmap: w.HANDLE = 0,
    own: w.HANDLE = 0, // the icon loaded here: destroyed with it
};

fn isPicture(x: *const Wnd) bool {
    const k = x.style & w.SS_TYPEMASK;
    return k == SS_ICON or k == SS_BITMAP;
}

// The title's resource: "#123" an id, else a name
fn loadPicture(x: *Wnd, p: *Picture) void {
    const t = x.title[0..x.title_len];
    if (t.len == 0 or x.instance == 0) return;
    var wide: [256]u16 = undefined;
    var name: usize = 0;
    if (t[0] == '#') {
        name = std.fmt.parseInt(u16, t[1..], 10) catch return;
    } else {
        _ = w.toWide(t[0..@min(t.len, 250)], &wide);
        name = @intFromPtr(&wide);
    }
    const bitmap = x.style & w.SS_TYPEMASK == SS_BITMAP;
    // icons at the system's size, SS_REALSIZEIMAGE their own:
    const real = x.style & 0x800 != 0;
    const h = screen.LoadImageW(x.instance, name, if (bitmap) IMAGE_BITMAP else IMAGE_ICON, 0, 0, if (real or bitmap) 0 else 0x40);
    if (bitmap) p.bitmap = h else {
        p.icon = h;
        p.own = h;
    }
    fitPicture(x, p);
}

// As Windows: the control sized to its picture, unless SS_CENTERIMAGE
// (centred in it) or SS_REALSIZECONTROL (the picture scaled to it)
fn fitPicture(x: *Wnd, p: *const Picture) void {
    if (x.style & (w.SS_CENTERIMAGE | 0x40) != 0) return;
    var pw: i32 = 0;
    var ph: i32 = 0;
    if (icons.iconOf(p.icon)) |ic| {
        pw = ic.w;
        ph = ic.h;
    } else {
        var bm: gdi.Surface = undefined;
        if (p.bitmap == 0 or core.gdi_t.zdos_gdi_bitmap_surface(p.bitmap, &bm) == 0) return;
        pw = @intCast(bm.width);
        ph = @intCast(bm.height);
    }
    if (pw <= 0 or ph <= 0) return;
    _ = core.MoveWindow(x.hwnd, x.rect.left, x.rect.top, pw, ph, 1);
}

fn staticProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    switch (msg) {
        w.WM_NCCREATE => {
            _ = make(Picture, x);
            return def(x, msg, wp, lp);
        },
        w.WM_CREATE => if (state(Picture, x)) |p| if (isPicture(x)) loadPicture(x, p),
        w.WM_NCDESTROY => {
            if (state(Picture, x)) |p| if (p.own != 0) icons.destroy(p.own);
            drop(Picture, x);
            return def(x, msg, wp, lp);
        },
        w.WM_PAINT => paintStatic(x),
        w.WM_ERASEBKGND => return 1,
        w.WM_GETDLGCODE => return w.DLGC_STATIC,
        w.WM_ENABLE => inval(x),
        w.WM_LBUTTONDOWN => if (x.style & w.SS_NOTIFY != 0) notify(x, 0),
        STM_SETICON, STM_SETIMAGE => {
            const p = state(Picture, x) orelse return 0;
            const kind_: usize = if (msg == STM_SETICON) IMAGE_ICON else wp;
            const new: w.HANDLE = @bitCast(if (msg == STM_SETICON) @as(isize, @bitCast(wp)) else lp);
            var old: w.HANDLE = undefined;
            switch (kind_) {
                IMAGE_BITMAP => {
                    old = p.bitmap;
                    p.bitmap = new;
                },
                IMAGE_ICON, IMAGE_CURSOR => {
                    old = p.icon;
                    p.icon = new;
                },
                else => return 0,
            }
            fitPicture(x, p);
            inval(x);
            return @bitCast(old);
        },
        STM_GETICON => return if (state(Picture, x)) |p| @bitCast(p.icon) else 0,
        STM_GETIMAGE => {
            const p = state(Picture, x) orelse return 0;
            return @bitCast(if (wp == IMAGE_BITMAP) p.bitmap else if (wp == IMAGE_ICON or wp == IMAGE_CURSOR) p.icon else 0);
        },
        else => return def(x, msg, wp, lp),
    }
    return 0;
}

// The picture at the top left, or centred (SS_CENTERIMAGE)
fn paintPicture(d: *Draw, x: *Wnd, cr: Rect) void {
    const p = state(Picture, x) orelse return;
    const centre = x.style & w.SS_CENTERIMAGE != 0;
    // SS_REALSIZECONTROL: scaled to the control:
    const stretch = x.style & 0x40 != 0;
    if (icons.iconOf(p.icon)) |ic| {
        const src: gdi.Surface = .{ .pixels = ic.px.ptr, .width = ic.w, .height = ic.h, .stride = ic.w };
        if (stretch) return d.canvas.stretch(&src, Rect.xywh(0, 0, ic.w, ic.h), d.r(cr));
        d.canvas.copyAlpha(&src, 0, 0, d.r(place(cr, ic.w, ic.h, centre)));
        return;
    }
    var bm: gdi.Surface = undefined;
    if (p.bitmap == 0 or core.gdi_t.zdos_gdi_bitmap_surface(p.bitmap, &bm) == 0) return;
    if (stretch) return d.canvas.stretch(&bm, Rect.xywh(0, 0, @intCast(bm.width), @intCast(bm.height)), d.r(cr));
    const at = d.r(place(cr, bm.width, bm.height, centre));
    if (!hasAlpha(&bm)) return d.canvas.copy(&bm, 0, 0, at);
    // a 32-bit one with alpha (premultiplied, AlphaBlend's): over the
    // background, as Windows' comctl draws it:
    for (d.canvas.clips()) |clip| {
        const area = at.intersect(clip).intersect(d.canvas.surface.bounds());
        var y = area.top;
        while (y < area.bottom) : (y += 1) {
            const row = d.canvas.surface.row(y);
            var px_ = area.left;
            while (px_ < area.right) : (px_ += 1) {
                const s = bm.get(px_ - at.left, y - at.top);
                const sa = s >> 24;
                const dp = row[@intCast(px_)];
                var out: u32 = 0;
                for (0..3) |k| {
                    const sh: u5 = @intCast(k * 8);
                    out |= @as(u32, @min(255, (s >> sh & 0xFF) + (dp >> sh & 0xFF) * (255 - sa) / 255)) << sh;
                }
                row[@intCast(px_)] = out;
            }
        }
    }
}

// Any pixel's top byte set: a bitmap with alpha
fn hasAlpha(bm: *const gdi.Surface) bool {
    var y: i32 = 0;
    while (y < bm.height) : (y += 1) {
        var x: i32 = 0;
        while (x < bm.width) : (x += 1) if (bm.get(x, y) >> 24 != 0) return true;
    }
    return false;
}

fn place(cr: Rect, pw: i32, ph: i32, centre: bool) Rect {
    if (!centre) return Rect.xywh(cr.left, cr.top, pw, ph);
    return Rect.xywh(cr.left + @divFloor(cr.width() - pw, 2), cr.top + @divFloor(cr.height() - ph, 2), pw, ph);
}

fn paintStatic(x: *Wnd) void {
    if (x.style & w.SS_TYPEMASK == SS_OWNERDRAW) return paintOwner(x, ODT_STATIC, 0);
    var d: Draw = undefined;
    if (!core.beginDraw(x, &d)) return;
    defer core.endDraw(&d);
    const pc = parentColors(x, WM_CTLCOLORSTATIC);
    const t = lookOn(pc.bg, core.themeOf(x));
    const cr = x.clientRect();
    d.canvas.fill(d.r(cr), pc.bg orelse t.background);
    const k = x.style & w.SS_TYPEMASK;
    // SS_SUNKEN: an edge around whatever it shows:
    defer if (x.style & SS_SUNKEN != 0) d.canvas.frame(d.r(cr), d.s.line(1), t.border);
    const one = d.s.line(1);
    switch (k) {
        SS_ICON, SS_BITMAP => return paintPicture(&d, x, cr),
        // the rectangles: COLOR_WINDOWFRAME, BTNSHADOW, WINDOW's roles:
        SS_BLACKRECT => return d.canvas.fill(d.r(cr), t.text),
        SS_GRAYRECT => return d.canvas.fill(d.r(cr), t.border),
        SS_WHITERECT => return d.canvas.fill(d.r(cr), t.field),
        SS_BLACKFRAME => return d.canvas.frame(d.r(cr), one, t.text),
        SS_GRAYFRAME, SS_ETCHEDFRAME => return d.canvas.frame(d.r(cr), one, t.border),
        SS_WHITEFRAME => return d.canvas.frame(d.r(cr), one, t.field),
        w.SS_ETCHEDHORZ => return d.canvas.fill(d.r(Rect.xywh(cr.left, cr.top + @divFloor(cr.height(), 2), cr.width(), one)), t.border),
        SS_ETCHEDVERT => return d.canvas.fill(d.r(Rect.xywh(cr.left + @divFloor(cr.width(), 2), cr.top, one, cr.height())), t.border),
        else => {},
    }
    if (k > w.SS_RIGHT and k != 0xB and k != 0xC) return;
    const f = d.wndFont(x) orelse return;
    var lbuf: [1024]u8 = undefined;
    const raw = if (x.style & w.SS_NOPREFIX != 0) x.title[0..x.title_len] else label(x.title[0..x.title_len], &lbuf);
    // tabs as spaces (Windows' DT_EXPANDTABS: to the next 8th place):
    var tbuf: [2048]u8 = undefined;
    var tn: usize = 0;
    var col: usize = 0;
    for (raw) |ch| {
        if (tn + 8 > tbuf.len) break;
        if (ch == '\t') {
            const spaces = 8 - col % 8;
            @memset(tbuf[tn..][0..spaces], ' ');
            tn += spaces;
            col += spaces;
            continue;
        }
        tbuf[tn] = ch;
        tn += 1;
        col = if (ch == '\n') 0 else col + 1;
    }
    const text = tbuf[0..tn];
    var lines: [64][]const u8 = undefined;
    // SS_SIMPLE: one line; SS_LEFTNOWORDWRAP: its lines, not wrapped:
    const n = switch (k) {
        0xB => 1,
        0xC => splitLines(text, &lines),
        else => wrap(f, text, cr.width(), &lines),
    };
    if (k == 0xB) lines[0] = text;
    var y = cr.top + f.ascent;
    if (x.style & w.SS_CENTERIMAGE != 0 and n == 1) y = cr.top + @divFloor(cr.height() - (f.ascent + f.descent), 2) + f.ascent;
    const ink = if (x.enabled) (pc.fg orelse t.text) else t.text_dim;
    for (lines[0..n]) |line| {
        const lw = f.measure(line);
        const lx = switch (k) {
            w.SS_CENTER => @divFloor(cr.width() - lw, 2),
            w.SS_RIGHT => cr.width() - lw,
            else => 0,
        };
        d.text(f, lx, y, line, ink, cr);
        y += f.line;
    }
}

// EDIT

const caret_timer = 0x5A01;

const Edit = struct {
    buf: std.ArrayListUnmanaged(u8) = .empty, // UTF-8, lines by \n
    caret: usize = 0, // bytes
    anchor: usize = 0, // the selection's other end
    scroll_x: i32 = 0,
    top_line: usize = 0,
    reveal: bool = true, // the caret moved: brought into view
    // RichEdit: wrapped unless EM_SETTARGETDEVICE says not
    rich: bool = false,
    rich_wrap: bool = true,
    // the rows shown: each one's first byte, for the text and width
    // they were made for (its hash)
    starts: std.ArrayListUnmanaged(usize) = .empty,
    starts_key: u64 = 0,
    limit: usize = 0x7FFFFFFE,
    blink: bool = true,
    dragging: bool = false,
    high: u16 = 0, // a UTF-16 high surrogate typed
    // UNDO, one step as Windows': the text before the last change
    // (typing one run of it); undone, the change comes back
    undo: std.ArrayListUnmanaged(u8) = .empty,
    undo_caret: usize = 0,
    undo_anchor: usize = 0,
    can_undo: bool = false,
    typing: bool = false, // the last change was typed
    // RichEdit character formats: a style per text byte (none until
    // the first EM_SETCHARFORMAT), the styles (0: the default)
    styles: std.ArrayListUnmanaged(CharStyle) = .empty,
    marks: std.ArrayListUnmanaged(u8) = .empty,
    undo_marks: std.ArrayListUnmanaged(u8) = .empty,
    next_style: ?u8 = null, // at the caret (SCF_SELECTION, none selected)
    format_gen: u64 = 0, // counts the format changes
    widest: i32 = 0, // the longest line in pixels (WS_HSCROLL)
    widest_key: u64 = 0,

    fn deinit(e: *Edit) void {
        e.buf.deinit(a);
        e.starts.deinit(a);
        e.undo.deinit(a);
        e.styles.deinit(a);
        e.marks.deinit(a);
        e.undo_marks.deinit(a);
    }

    fn text(e: *const Edit) []const u8 {
        return e.buf.items;
    }

    fn selLo(e: *const Edit) usize {
        return @min(e.caret, e.anchor);
    }

    fn selHi(e: *const Edit) usize {
        return @max(e.caret, e.anchor);
    }
};

fn multi(x: *const Wnd) bool {
    return x.style & w.ES_MULTILINE != 0;
}

fn prevCp(t: []const u8, i: usize) usize {
    if (i == 0) return 0;
    var k = i - 1;
    while (k > 0 and t[k] & 0xC0 == 0x80) k -= 1;
    return k;
}

fn nextCp(t: []const u8, i: usize) usize {
    if (i >= t.len) return t.len;
    var k = i + 1;
    while (k < t.len and t[k] & 0xC0 == 0x80) k += 1;
    return k;
}

fn lineStart(t: []const u8, i: usize) usize {
    var k = i;
    while (k > 0 and t[k - 1] != '\n') k -= 1;
    return k;
}

fn lineEnd(t: []const u8, i: usize) usize {
    return std.mem.indexOfScalarPos(u8, t, i, '\n') orelse t.len;
}

fn cpCount(t: []const u8) usize {
    return std.unicode.utf8CountCodepoints(t) catch t.len;
}

fn byteOfCp(t: []const u8, n: usize) usize {
    var k: usize = 0;
    var i: usize = 0;
    while (i < n and k < t.len) : (i += 1) k = nextCp(t, k);
    return k;
}

fn wordEdge(t: []const u8, i: usize, forward: bool) usize {
    var k = i;
    if (forward) {
        while (k < t.len and std.ascii.isAlphanumeric(t[k])) k += 1;
        while (k < t.len and !std.ascii.isAlphanumeric(t[k]) and t[k] != '\n') k += 1;
    } else {
        while (k > 0 and !std.ascii.isAlphanumeric(t[k - 1])) k -= 1;
        while (k > 0 and std.ascii.isAlphanumeric(t[k - 1])) k -= 1;
    }
    return k;
}

const bullet = "\u{2022}";

// What is shown of t (password: a bullet a character)
fn shown(x: *const Wnd, t: []const u8, buf: []u8) []const u8 {
    if (x.style & w.ES_PASSWORD == 0) return t;
    const n = @min(cpCount(t), buf.len / bullet.len);
    for (0..n) |i| @memcpy(buf[i * bullet.len ..][0..bullet.len], bullet);
    return buf[0 .. n * bullet.len];
}

// The width of t[start..i] as shown, its tabs to their stops
fn widthTo(x: *const Wnd, f: *gdi.Font, t: []const u8, start: usize, i: usize) i32 {
    if (state(Edit, @constCast(x))) |e| if (styled(e) and t.ptr == e.buf.items.ptr) return styledRow(e, f, t, start, i, .{});
    var buf: [4096]u8 = undefined;
    return tabbed(f, shown(x, t[start..i], &buf), null);
}

// TABS: to the next stop, 8 average characters apart (Windows'
// 32 dialog units; RichEdit's half inch near enough)

fn tabStop(f: *gdi.Font) i32 {
    return @max(1, @divFloor(f.measure("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz") * 8 + 26, 52));
}

// A line's width, each part between tabs drawn if `to` is given
const TabDraw = struct { d: *Draw, x: i32, y: i32, color: u32, clip: ?Rect };

fn tabbed(f: *gdi.Font, line: []const u8, to: ?TabDraw) i32 {
    if (std.mem.indexOfScalar(u8, line, '\t') == null) {
        if (to) |o| o.d.text(f, o.x, o.y, line, o.color, o.clip);
        return f.measure(line);
    }
    const stop = tabStop(f);
    var at: i32 = 0;
    var it = std.mem.splitScalar(u8, line, '\t');
    var first = true;
    while (it.next()) |part| {
        if (!first) at = (@divFloor(at, stop) + 1) * stop;
        first = false;
        if (part.len == 0) continue;
        if (to) |o| o.d.text(f, o.x + at, o.y, part, o.color, o.clip);
        at += f.measure(part);
    }
    return at;
}

// The byte in the line start..end nearest px from its start
fn posAt(x: *const Wnd, f: *gdi.Font, t: []const u8, start: usize, end: usize, px: i32) usize {
    var k = start;
    var prev: i32 = 0;
    while (k < end) {
        const n = nextCp(t, k);
        const wd = widthTo(x, f, t, start, n);
        if (px < @divFloor(prev + wd, 2)) return k;
        prev = wd;
        k = n;
    }
    return end;
}

const Geo = struct { pad: i32, top: i32, line: i32, inner: Rect };

fn geo(x: *Wnd, f: *gdi.Font) Geo {
    const s = core.scale();
    const cr = x.clientRect();
    const pad = s.px(3);
    const top = if (multi(x)) s.px(2) else @divFloor(cr.height() - (f.ascent + f.descent), 2);
    return .{ .pad = pad, .top = top, .line = f.line, .inner = cr.inset(s.line(1)) };
}

fn editFont(x: *const Wnd) ?*gdi.Font {
    return core.fontOf(x, core.theme.text_weight);
}

// ROWS: many lines' rows shown, wrapped at words (as Windows: an edit
// without ES_AUTOHSCROLL and WS_HSCROLL, RichEdit by default; a word
// too long cut where it fills the row), else its lines

fn wraps(x: *const Wnd, e: *const Edit) bool {
    if (!multi(x)) return false;
    if (e.rich) return e.rich_wrap;
    return x.style & (w.ES_AUTOHSCROLL | w.WS_HSCROLL) == 0;
}

fn wrapWidth(x: *Wnd, g: Geo) i32 {
    return @max(1, x.clientRect().width() - 2 * g.pad);
}

fn editRowStarts(x: *Wnd, e: *Edit) []const usize {
    const t = e.text();
    const f = editFont(x) orelse return &.{0};
    const width: i32 = if (wraps(x, e)) wrapWidth(x, geo(x, f)) else 0;
    // the formats too (their fonts' widths):
    const key = std.hash.Wyhash.hash(@bitCast(@as(i64, width)), t) ^ (if (styled(e)) std.hash.Wyhash.hash(e.format_gen, e.marks.items) else 0);
    if (e.starts.items.len > 0 and e.starts_key == key) return e.starts.items;
    e.starts.clearRetainingCapacity();
    e.starts_key = key;
    var ps: usize = 0;
    while (true) {
        const pe = lineEnd(t, ps);
        var start = ps;
        while (true) {
            e.starts.append(a, start) catch return &.{0};
            if (width == 0 or widthTo(x, f, t, start, pe) <= width) break;
            // the last space that fits, else as much as fits:
            var cut: ?usize = null;
            var k = start;
            while (k < pe) : (k = nextCp(t, k)) {
                if (t[k] == ' ' and k > start) {
                    if (widthTo(x, f, t, start, k) > width) break;
                    cut = k + 1;
                }
            }
            if (cut == null) {
                var n = nextCp(t, start);
                while (n < pe and widthTo(x, f, t, start, nextCp(t, n)) <= width) n = nextCp(t, n);
                cut = n;
            }
            start = cut.?;
            if (start >= pe) break;
        }
        if (pe >= t.len) break;
        ps = pe + 1;
    }
    return e.starts.items;
}

// The row holding byte i (a wrapped row's end: the next row's start)
fn rowOf(r: []const usize, i: usize) usize {
    var lo: usize = 0;
    var hi: usize = r.len;
    while (hi - lo > 1) {
        const mid = (lo + hi) / 2;
        if (r[mid] <= i) lo = mid else hi = mid;
    }
    return lo;
}

// A row's end: before its \n, else the next row's start
fn rowEnd(t: []const u8, r: []const usize, n: usize) usize {
    if (n + 1 >= r.len) return t.len;
    const next = r[n + 1];
    return if (next > 0 and t[next - 1] == '\n') next - 1 else next;
}

// The byte at client point px, py
fn hitEdit(x: *Wnd, e: *Edit, px: i32, py: i32) usize {
    const f = editFont(x) orelse return e.caret;
    const g = geo(x, f);
    const t = e.text();
    if (!multi(x)) return posAt(x, f, t, 0, t.len, px - g.pad + e.scroll_x);
    const r = editRowStarts(x, e);
    const row = @min(e.top_line + @as(usize, @intCast(@max(0, @divFloor(py - g.top, g.line)))), r.len - 1);
    return posAt(x, f, t, r[row], rowEnd(t, r, row), px - g.pad + e.scroll_x);
}

fn deleteSel(e: *Edit) bool {
    const lo = e.selLo();
    const hi = e.selHi();
    if (lo == hi) return false;
    e.buf.replaceRange(a, lo, hi - lo, &.{}) catch return false;
    cutMarks(e, lo, hi - lo);
    e.caret = lo;
    e.anchor = lo;
    return true;
}

// Typed or pasted text in place of the selection
fn insert(x: *Wnd, e: *Edit, raw: []const u8) void {
    if (x.style & w.ES_READONLY != 0) return;
    var clean: [4096]u8 = undefined;
    var n: usize = 0;
    for (raw) |ch| {
        if (n == clean.len) break;
        if (ch == '\r') continue;
        if (ch == '\n' and !multi(x)) continue;
        if (x.style & w.ES_NUMBER != 0 and !std.ascii.isDigit(ch)) continue;
        clean[n] = ch;
        n += 1;
    }
    var changed = deleteSel(e);
    const room = e.limit -| cpCount(e.text());
    var take = clean[0..n];
    if (cpCount(take) > room) take = take[0..byteOfCp(take, room)];
    if (take.len > 0) {
        e.buf.insertSlice(a, e.caret, take) catch return;
        growMarks(e, e.caret, take.len);
        e.caret += take.len;
        e.anchor = e.caret;
        changed = true;
    }
    if (changed) edited(x, e);
}

fn edited(x: *Wnd, e: *Edit) void {
    e.blink = true;
    e.reveal = true;
    inval(x);
    notify(x, w.EN_CHANGE);
}

// The text before a change, for Undo; typed: one run of typing
// keeps the text before its first character
fn remember(e: *Edit, typed: bool) void {
    if (typed and e.typing and e.can_undo) return;
    e.undo.clearRetainingCapacity();
    e.undo.appendSlice(a, e.text()) catch {
        e.can_undo = false;
        return;
    };
    e.undo_caret = e.caret;
    e.undo_anchor = e.anchor;
    e.can_undo = true;
    if (e.styles.items.len > 0) {
        e.undo_marks.clearRetainingCapacity();
        e.undo_marks.appendSlice(a, e.marks.items) catch {};
    }
    e.typing = typed;
}

// The text before the last change back; the change kept for
// the next Undo
fn undo(x: *Wnd, e: *Edit) bool {
    if (!e.can_undo or x.style & w.ES_READONLY != 0) return false;
    std.mem.swap(std.ArrayListUnmanaged(u8), &e.buf, &e.undo);
    std.mem.swap(std.ArrayListUnmanaged(u8), &e.marks, &e.undo_marks);
    fitMarks(e);
    const c = e.caret;
    const n = e.anchor;
    e.caret = @min(e.undo_caret, e.text().len);
    e.anchor = @min(e.undo_anchor, e.text().len);
    e.undo_caret = c;
    e.undo_anchor = n;
    e.typing = false;
    edited(x, e);
    return true;
}

// THE CONTEXT MENU, as Windows': Undo, Cut, Copy, Paste, Delete,
// Select All, each enabled when it can act
const edit_menu = struct {
    const undo = 0x301;
    const cut = 0x302;
    const copy = 0x303;
    const paste = 0x304;
    const delete = 0x305;
    const all = 0x306;
};

fn editMenu(x: *Wnd, e: *Edit, lp: LPARAM) void {
    _ = core.SetFocus(x.hwnd);
    const lpu: usize = @bitCast(lp);
    var px: i32 = @as(i16, @bitCast(@as(u16, @truncate(lpu))));
    var py: i32 = @as(i16, @bitCast(@as(u16, @truncate(lpu >> 16))));
    // from the keyboard (-1), at the field's top left:
    if (lp == -1) {
        const o = core.screenOrigin(x);
        px = o[0] + 4;
        py = o[1] + 4;
    }
    const m = menus.CreatePopupMenu();
    if (m == 0) return;
    defer _ = menus.DestroyMenu(m);
    const ro = x.style & w.ES_READONLY != 0;
    const sel = e.selLo() != e.selHi();
    const pw = x.style & w.ES_PASSWORD != 0;
    var cb: [16]u8 = undefined;
    const has_clip = clipboard.getText(&cb).len > 0;
    const S = w.MF_STRING;
    const G = w.MF_GRAYED;
    _ = menus.AppendMenuA(m, if (e.can_undo and !ro) S else G, edit_menu.undo, "&Undo");
    _ = menus.AppendMenuA(m, w.MF_SEPARATOR, 0, null);
    _ = menus.AppendMenuA(m, if (sel and !ro and !pw) S else G, edit_menu.cut, "Cu&t");
    _ = menus.AppendMenuA(m, if (sel and !pw) S else G, edit_menu.copy, "&Copy");
    _ = menus.AppendMenuA(m, if (has_clip and !ro) S else G, edit_menu.paste, "&Paste");
    _ = menus.AppendMenuA(m, if (sel and !ro) S else G, edit_menu.delete, "&Delete");
    _ = menus.AppendMenuA(m, w.MF_SEPARATOR, 0, null);
    _ = menus.AppendMenuA(m, if (e.text().len > 0) S else G, edit_menu.all, "Select &All");
    const id = menus.TrackPopupMenu(m, w.TPM_RETURNCMD | w.TPM_NONOTIFY, px, py, 0, x.hwnd, null);
    switch (id) {
        edit_menu.undo => _ = undo(x, e),
        edit_menu.cut => _ = editMessage(x.hwnd, w.WM_CUT, 0, 0),
        edit_menu.copy => _ = editMessage(x.hwnd, w.WM_COPY, 0, 0),
        edit_menu.paste => _ = editMessage(x.hwnd, w.WM_PASTE, 0, 0),
        edit_menu.delete => _ = editMessage(x.hwnd, w.WM_CLEAR, 0, 0),
        edit_menu.all => {
            e.anchor = 0;
            e.caret = e.text().len;
            moved(x, e, true);
        },
        else => {},
    }
}

fn moved(x: *Wnd, e: *Edit, keep: bool) void {
    if (!keep) e.anchor = e.caret;
    e.next_style = null;
    e.typing = false;
    e.blink = true;
    e.reveal = true;
    inval(x);
}

// MANY LINES' VIEW: the wheel, WS_VSCROLL's bar and
// EM_LINESCROLL move it; the caret's moves bring the caret into it

const EM_SCROLL = 0x00B5;
const EM_LINESCROLL = 0x00B6;
const EM_GETFIRSTVISIBLELINE = 0x00CE;
const EM_CANUNDO = 0x00C6;
const EM_UNDO = 0x00C7;
const EM_EMPTYUNDOBUFFER = 0x00CD;
const WM_CONTEXTMENU = 0x007B;

fn editRows(x: *Wnd) usize {
    const f = editFont(x) orelse return 1;
    const g = geo(x, f);
    return @intCast(@max(1, @divFloor(x.clientRect().height() - 2 * g.top, g.line)));
}

fn editLines(x: *Wnd, e: *Edit) usize {
    return editRowStarts(x, e).len;
}

fn editScroll(x: *Wnd, e: *Edit, by: isize) void {
    const most: isize = @intCast(editLines(x, e) -| editRows(x));
    const to: usize = @intCast(std.math.clamp(@as(isize, @intCast(e.top_line)) + by, 0, most));
    if (to == e.top_line) return;
    e.top_line = to;
    e.reveal = false;
    inval(x);
}

fn editBar(x: *Wnd, e: *Edit) void {
    if (!multi(x)) return;
    editHBar(x, e);
    if (x.style & w.WS_VSCROLL == 0) return;
    const n: i32 = @intCast(editLines(x, e));
    const rows: u32 = @intCast(editRows(x));
    const top: i32 = @intCast(e.top_line);
    if (x.vbar) |b| if (b.min == 0 and b.max == n - 1 and b.page == rows and b.pos == top) return;
    var si = std.mem.zeroes(w.SCROLLINFO);
    si.cbSize = @sizeOf(w.SCROLLINFO);
    si.fMask = 1 | 2 | 4; // SIF_RANGE | SIF_PAGE | SIF_POS
    si.nMax = n - 1;
    si.nPage = rows;
    si.nPos = top;
    _ = scroll.SetScrollInfo(x.hwnd, scroll.SB_VERT, &si, 1);
}

// WS_HSCROLL, lines not wrapped: a bar over the longest line
fn editHBar(x: *Wnd, e: *Edit) void {
    if (x.style & w.WS_HSCROLL == 0 or wraps(x, e)) return;
    const f = editFont(x) orelse return;
    const g = geo(x, f);
    const room = g.inner.inset(g.pad - core.scale().line(1)).width();
    const t = e.text();
    const key = std.hash.Wyhash.hash(@intFromPtr(f) ^ e.format_gen, t);
    if (key != e.widest_key) {
        const r = editRowStarts(x, e);
        var widest: i32 = 0;
        for (r, 0..) |start, k| widest = @max(widest, widthTo(x, f, t, start, rowEnd(t, r, k)));
        e.widest = widest;
        e.widest_key = key;
    }
    const page: u32 = @intCast(@max(1, room));
    if (x.hbar) |b| if (b.min == 0 and b.max == e.widest and b.page == page and b.pos == e.scroll_x) return;
    var si = std.mem.zeroes(w.SCROLLINFO);
    si.cbSize = @sizeOf(w.SCROLLINFO);
    si.fMask = 1 | 2 | 4; // SIF_RANGE | SIF_PAGE | SIF_POS
    si.nMax = e.widest;
    si.nPage = page;
    si.nPos = e.scroll_x;
    _ = scroll.SetScrollInfo(x.hwnd, scroll.SB_HORZ, &si, 1);
}

// RichEdit's: wrapped by default; EM_SETTARGETDEVICE's width 1: not
pub fn editRich(h: HWND, wrap_on: bool) void {
    const x = core.wndOf(h) orelse return;
    const e = state(Edit, x) orelse return;
    e.rich = true;
    e.rich_wrap = wrap_on;
    e.reveal = true;
    inval(x);
    editBar(x, e);
}

// The whole text set (RichEdit's stream: any length)
pub fn editSetAll(h: HWND, t: []const u8) void {
    const x = core.wndOf(h) orelse return;
    const e = state(Edit, x) orelse return;
    e.buf.clearRetainingCapacity();
    e.marks.clearRetainingCapacity();
    e.caret = 0;
    e.anchor = 0;
    e.scroll_x = 0;
    e.top_line = 0;
    e.reveal = true;
    insertRaw(x, e, t);
    inval(x);
    editBar(x, e);
    notify(x, w.EN_CHANGE);
}

fn copySel(e: *Edit) void {
    if (e.selLo() == e.selHi()) return;
    clipboard.setText(e.text()[e.selLo()..e.selHi()]);
}

fn editKey(x: *Wnd, e: *Edit, vk: usize) void {
    if (comboOf(x)) |cb| if (vk == 0x26 or vk == 0x28 or vk == 0x73) {
        _ = core.send(cb, w.WM_KEYDOWN, vk, 0);
        return;
    };
    if (common.buddyKey(x, vk)) return;
    const t = e.text();
    const ext = shift();
    const c = ctrl();
    switch (vk) {
        0x25 => { // left
            if (!ext and e.caret != e.anchor) e.caret = e.selLo() else e.caret = if (c) wordEdge(t, e.caret, false) else prevCp(t, e.caret);
            moved(x, e, ext);
        },
        0x27 => { // right
            if (!ext and e.caret != e.anchor) e.caret = e.selHi() else e.caret = if (c) wordEdge(t, e.caret, true) else nextCp(t, e.caret);
            moved(x, e, ext);
        },
        0x24 => { // home: the row's start
            if (c or !multi(x)) e.caret = if (c) 0 else lineStart(t, e.caret) else {
                const r = editRowStarts(x, e);
                e.caret = r[rowOf(r, e.caret)];
            }
            moved(x, e, ext);
        },
        0x23 => { // end: the row's
            if (c or !multi(x)) e.caret = if (c) t.len else lineEnd(t, e.caret) else {
                const r = editRowStarts(x, e);
                e.caret = rowEnd(t, r, rowOf(r, e.caret));
            }
            moved(x, e, ext);
        },
        // up, down, page up, page down:
        0x26, 0x28, 0x21, 0x22 => if (multi(x)) {
            const f = editFont(x) orelse return;
            const r = editRowStarts(x, e);
            const row = rowOf(r, e.caret);
            const col = widthTo(x, f, t, r[row], e.caret);
            const by: usize = if (vk == 0x21 or vk == 0x22) editRows(x) else 1;
            const back = vk == 0x26 or vk == 0x21;
            if (back and row == 0) {
                e.caret = 0;
            } else if (!back and row + 1 >= r.len) {
                e.caret = t.len;
            } else {
                const to = if (back) row -| by else @min(row + by, r.len - 1);
                e.caret = posAt(x, f, t, r[to], rowEnd(t, r, to), col);
            }
            moved(x, e, ext);
        },
        0x2E => { // delete (Shift: cut)
            if (x.style & w.ES_READONLY != 0) return;
            if (ext) copySel(e);
            if (e.selLo() == e.selHi() and e.caret >= t.len) return;
            remember(e, false);
            if (!deleteSel(e)) {
                const k = nextCp(t, e.caret) - e.caret;
                e.buf.replaceRange(a, e.caret, k, &.{}) catch return;
                cutMarks(e, e.caret, k);
            }
            edited(x, e);
        },
        0x08 => { // backspace
            if (x.style & w.ES_READONLY != 0) return;
            if (e.selLo() == e.selHi() and e.caret == 0) return;
            remember(e, true);
            if (!deleteSel(e)) {
                const p = if (c) wordEdge(t, e.caret, false) else prevCp(t, e.caret);
                e.buf.replaceRange(a, p, e.caret - p, &.{}) catch return;
                cutMarks(e, p, e.caret - p);
                e.caret = p;
                e.anchor = p;
            }
            edited(x, e);
        },
        0x0D => if (multi(x) and x.style & w.ES_READONLY == 0) {
            remember(e, true);
            insert(x, e, "\n");
        },
        0x2D => { // insert: Ctrl copy, Shift paste
            if (c) copySel(e);
            if (ext) paste(x, e);
        },
        else => if (c) switch (vk) {
            'A' => {
                e.anchor = 0;
                e.caret = t.len;
                moved(x, e, true);
            },
            'C' => copySel(e),
            'X' => if (x.style & w.ES_READONLY == 0 and e.selLo() != e.selHi()) {
                copySel(e);
                remember(e, false);
                if (deleteSel(e)) edited(x, e);
            },
            'V' => paste(x, e),
            'Z' => _ = undo(x, e),
            else => {},
        },
    }
}

fn paste(x: *Wnd, e: *Edit) void {
    var buf: [16384]u8 = undefined;
    const t = clipboard.getText(&buf);
    if (t.len == 0 or x.style & w.ES_READONLY != 0) return;
    remember(e, false);
    insert(x, e, t);
}

pub fn editProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const r = editMessage(h, msg, wp, lp);
    if (msg != w.WM_PAINT and msg != w.WM_NCDESTROY and msg != w.WM_NCCREATE) {
        if (core.wndOf(h)) |x| if (state(Edit, x)) |e| editBar(x, e);
    }
    return r;
}

fn editMessage(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    if (msg == w.WM_NCCREATE) {
        const r = make(Edit, x);
        if (r != 0) {
            insertRaw(x, state(Edit, x).?, x.title[0..x.title_len]);
        }
        return r;
    }
    const e = state(Edit, x) orelse return def(x, msg, wp, lp);
    switch (msg) {
        w.WM_NCDESTROY => drop(Edit, x),
        w.WM_PAINT => paintEdit(x, e),
        w.WM_ERASEBKGND => return 1,
        w.WM_SETFOCUS => {
            e.blink = true;
            _ = core.SetTimer(h, caret_timer, 530, null);
            inval(x);
            notify(x, w.EN_SETFOCUS);
        },
        w.WM_KILLFOCUS => {
            _ = core.KillTimer(h, caret_timer);
            inval(x);
            notify(x, w.EN_KILLFOCUS);
        },
        w.WM_TIMER => if (wp == caret_timer) {
            e.blink = !e.blink;
            inval(x);
        },
        w.WM_KEYDOWN => editKey(x, e, wp),
        w.WM_CHAR => {
            if (ctrl()) return 0;
            const u: u16 = @truncate(wp);
            if (u >= 0xD800 and u < 0xDC00) {
                e.high = u;
                return 0;
            }
            var cp: u21 = u;
            if (u >= 0xDC00 and u < 0xE000) {
                if (e.high == 0) return 0;
                cp = 0x10000 + (@as(u21, e.high - 0xD800) << 10) + (u - 0xDC00);
                e.high = 0;
            }
            if (cp < 0x20 or cp == 0x7F) return 0;
            var buf: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(cp, &buf) catch return 0;
            if (x.style & w.ES_READONLY == 0) remember(e, true);
            insert(x, e, buf[0..n]);
        },
        w.WM_LBUTTONDOWN => {
            _ = core.SetFocus(h);
            e.caret = hitEdit(x, e, mouseX(lp), mouseY(lp));
            if (!shift()) e.anchor = e.caret;
            e.dragging = true;
            core.capture = x;
            moved(x, e, true);
        },
        w.WM_LBUTTONDBLCLK => {
            const t = e.text();
            const at = hitEdit(x, e, mouseX(lp), mouseY(lp));
            var lo = at;
            while (lo > 0 and std.ascii.isAlphanumeric(t[lo - 1])) lo -= 1;
            var hi = at;
            while (hi < t.len and std.ascii.isAlphanumeric(t[hi])) hi += 1;
            e.anchor = lo;
            e.caret = hi;
            moved(x, e, true);
        },
        w.WM_MOUSEMOVE => if (e.dragging) {
            const at = hitEdit(x, e, mouseX(lp), mouseY(lp));
            if (at != e.caret) {
                e.caret = at;
                moved(x, e, true);
            }
        },
        w.WM_LBUTTONUP => if (e.dragging) {
            e.dragging = false;
            if (core.capture == x) core.capture = null;
        },
        w.WM_GETDLGCODE => {
            var code: LRESULT = w.DLGC_WANTCHARS | w.DLGC_HASSETSEL | w.DLGC_WANTARROWS;
            if (multi(x) and x.style & w.ES_WANTRETURN != 0) code |= w.DLGC_WANTALLKEYS;
            return code;
        },
        w.WM_SETTEXT => {
            e.buf.clearRetainingCapacity();
            e.marks.clearRetainingCapacity();
            e.caret = 0;
            e.anchor = 0;
            e.scroll_x = 0;
            e.top_line = 0;
            e.can_undo = false;
            if (lp != 0) insertWide(x, e, @ptrFromInt(ptr(lp)));
            inval(x);
            // not by a plain edit of many lines, as Windows:
            if (!multi(x) or e.rich) notify(x, w.EN_CHANGE);
            return 1;
        },
        w.WM_GETTEXT => {
            if (lp == 0 or wp == 0) return 0;
            const out: [*]u16 = @ptrFromInt(ptr(lp));
            return @intCast(editWide(e.text(), multi(x), out[0..wp]));
        },
        w.WM_GETTEXTLENGTH => return @intCast(wideCount(e.text(), multi(x))),
        w.EM_GETSEL => {
            const lo: u32 = @intCast(cpCount(e.text()[0..e.selLo()]));
            const hi: u32 = @intCast(cpCount(e.text()[0..e.selHi()]));
            if (wp != 0) @as(*u32, @ptrFromInt(wp)).* = lo;
            if (lp != 0) @as(*u32, @ptrFromInt(ptr(lp))).* = hi;
            const packed_sel: usize = @as(usize, @min(lo, 0xFFFF)) | @as(usize, @min(hi, 0xFFFF)) << 16;
            return @bitCast(packed_sel);
        },
        w.EM_SETSEL => {
            const t = e.text();
            const start: isize = @bitCast(wp);
            const end: isize = lp;
            if (start < 0) {
                e.anchor = e.caret;
            } else {
                e.anchor = byteOfCp(t, @intCast(start));
                e.caret = if (end < 0) t.len else byteOfCp(t, @intCast(end));
            }
            moved(x, e, true);
        },
        w.EM_REPLACESEL => {
            var buf: [8192]u8 = undefined;
            if (wp != 0) remember(e, false); // it can be undone
            const saved = x.style;
            x.style &= ~@as(u32, w.ES_READONLY);
            insert(x, e, wideArg(lp, &buf));
            x.style = saved;
        },
        w.EM_LIMITTEXT => e.limit = if (wp == 0) 0x7FFFFFFE else wp,
        w.EM_SETREADONLY => {
            if (wp != 0) x.style |= w.ES_READONLY else x.style &= ~@as(u32, w.ES_READONLY);
            inval(x);
            return 1;
        },
        w.EM_GETLINECOUNT => return @intCast(editLines(x, e)),
        EM_GETFIRSTVISIBLELINE => return @intCast(e.top_line),
        EM_LINESCROLL => {
            if (multi(x)) editScroll(x, e, @truncate(@as(isize, @bitCast(@as(usize, @bitCast(lp))))));
            return 1;
        },
        EM_SCROLL => if (multi(x)) {
            const rows: isize = @intCast(editRows(x));
            switch (wp & 0xFFFF) {
                0 => editScroll(x, e, -1),
                1 => editScroll(x, e, 1),
                2 => editScroll(x, e, -rows),
                3 => editScroll(x, e, rows),
                else => {},
            }
            return 1;
        },
        w.WM_MOUSEWHEEL => if (multi(x)) {
            const delta: i16 = @bitCast(@as(u16, @truncate(wp >> 16)));
            editScroll(x, e, if (delta > 0) -3 else 3);
        } else return def(x, msg, wp, lp),
        scroll.WM_VSCROLL => if (multi(x)) {
            const rows: isize = @intCast(editRows(x));
            const top: isize = @intCast(e.top_line);
            switch (wp & 0xFFFF) {
                0 => editScroll(x, e, -1), // SB_LINEUP
                1 => editScroll(x, e, 1),
                2 => editScroll(x, e, -rows), // SB_PAGEUP
                3 => editScroll(x, e, rows),
                4, 5 => { // SB_THUMBPOSITION, SB_THUMBTRACK
                    const at: isize = if (x.vbar) |b| b.track else @intCast(wp >> 16);
                    editScroll(x, e, at - top);
                },
                6 => editScroll(x, e, -top), // SB_TOP
                7 => editScroll(x, e, @intCast(editLines(x, e))),
                else => {},
            }
        },
        scroll.WM_HSCROLL => if (multi(x) and !wraps(x, e)) {
            const b = x.hbar orelse return 0;
            const page: i32 = @intCast(b.page);
            const step = if (editFont(x)) |f| f.line else 16;
            const to: i32 = switch (wp & 0xFFFF) {
                0 => e.scroll_x - step, // SB_LINELEFT
                1 => e.scroll_x + step,
                2 => e.scroll_x - page, // SB_PAGELEFT
                3 => e.scroll_x + page,
                4, 5 => b.track, // SB_THUMBPOSITION, SB_THUMBTRACK
                6 => 0, // SB_LEFT
                7 => b.max,
                else => return 0,
            };
            e.scroll_x = std.math.clamp(to, 0, @max(0, b.max - page + 1));
            e.reveal = false;
            inval(x);
        },
        w.WM_COPY => copySel(e),
        w.WM_CUT => if (x.style & w.ES_READONLY == 0 and e.selLo() != e.selHi()) {
            copySel(e);
            remember(e, false);
            if (deleteSel(e)) edited(x, e);
        },
        w.WM_PASTE => paste(x, e),
        w.WM_CLEAR => if (x.style & w.ES_READONLY == 0 and e.selLo() != e.selHi()) {
            remember(e, false);
            if (deleteSel(e)) edited(x, e);
        },
        w.WM_UNDO, EM_UNDO => return @intFromBool(undo(x, e)),
        EM_CANUNDO => return @intFromBool(e.can_undo),
        EM_EMPTYUNDOBUFFER => e.can_undo = false,
        WM_CONTEXTMENU => editMenu(x, e, lp),
        w.WM_ENABLE => inval(x),
        else => return def(x, msg, wp, lp),
    }
    return 0;
}

fn insertRaw(x: *Wnd, e: *Edit, t: []const u8) void {
    defer fitMarks(e);
    for (t) |ch| {
        if (ch == '\r') continue;
        if (ch == '\n' and !multi(x)) continue;
        e.buf.append(a, ch) catch return;
    }
}

// A W string appended, any length (\r dropped; one line: \n too)
fn insertWide(x: *Wnd, e: *Edit, p: [*:0]const u16) void {
    defer fitMarks(e);
    var i: usize = 0;
    while (p[i] != 0) : (i += 1) {
        var cp: u21 = p[i];
        if (cp >= 0xD800 and cp < 0xDC00 and p[i + 1] >= 0xDC00 and p[i + 1] < 0xE000) {
            cp = 0x10000 + ((cp - 0xD800) << 10) + (p[i + 1] - 0xDC00);
            i += 1;
        } else if (cp >= 0xD800 and cp < 0xE000) cp = 0xFFFD;
        if (cp == '\r' or (cp == '\n' and !multi(x))) continue;
        var b: [4]u8 = undefined;
        const k = std.unicode.utf8Encode(cp, &b) catch continue;
        e.buf.appendSlice(a, b[0..k]) catch return;
    }
}

// The text as UTF-16 into out (its last unit the 0), lines ended
// \r\n (else, eol given, by it alone); the units written
fn editWideEol(t: []const u8, eol: []const u16, out: []u16) usize {
    if (out.len == 0) return 0;
    var n: usize = 0;
    var it = std.unicode.Utf8View.initUnchecked(t).iterator();
    while (it.nextCodepoint()) |cp| {
        var units: [2]u16 = undefined;
        const part: []const u16 = if (cp == '\n') eol else if (cp >= 0x10000) blk: {
            units = .{ @intCast(0xD800 + ((cp - 0x10000) >> 10)), @intCast(0xDC00 + ((cp - 0x10000) & 0x3FF)) };
            break :blk &units;
        } else blk: {
            units[0] = @intCast(cp);
            break :blk units[0..1];
        };
        if (n + part.len >= out.len) break;
        @memcpy(out[n..][0..part.len], part);
        n += part.len;
    }
    out[n] = 0;
    return n;
}

fn editWide(t: []const u8, crlf_: bool, out: []u16) usize {
    return editWideEol(t, if (crlf_) &.{ '\r', '\n' } else &.{'\n'}, out);
}

// Its UTF-16 length, \n as \r\n when crlf_
fn wideCount(t: []const u8, crlf_: bool) usize {
    var n: usize = 0;
    var it = std.unicode.Utf8View.initUnchecked(t).iterator();
    while (it.nextCodepoint()) |cp| n += if (cp >= 0x10000) 2 else if (cp == '\n' and crlf_) 2 else 1;
    return n;
}

fn paintEdit(x: *Wnd, e: *Edit) void {
    var d: Draw = undefined;
    if (!core.beginDraw(x, &d)) return;
    defer core.endDraw(&d);
    const s = d.s;
    const cr = x.clientRect();
    const f = core.fontOf(x, core.theme.text_weight) orelse return;
    const g = geo(x, f);
    const has_focus = focused(x);
    const ro = x.style & w.ES_READONLY != 0;
    // the parent's colours, as Windows: read-only and disabled ones
    // the static ones (a dialog's background), others the edit ones:
    const pc = parentColors(x, if (ro or !x.enabled) WM_CTLCOLORSTATIC else WM_CTLCOLOREDIT);
    const t = lookOn(pc.bg, core.themeOf(x));
    const field = pc.bg orelse if (ro or !x.enabled) t.background else t.field;
    if (comboOf(x) != null) {
        // the combo box draws the frame:
        d.canvas.fill(d.r(cr), pc.bg orelse if (x.enabled) t.field else t.background);
    } else if (x.style & w.WS_BORDER != 0 or x.ex & WS_EX_CLIENTEDGE != 0) {
        // square, as Windows' (and its combo boxes here):
        d.canvas.fill(d.r(cr), field);
        d.canvas.frame(d.r(cr), s.line(1), if (has_focus) t.focus else edgeOn(t, field));
    } else d.canvas.fill(d.r(cr), field);
    const text = e.text();
    const room = g.inner.inset(g.pad - s.line(1));
    const content = Rect{ .left = g.inner.left + s.px(2), .top = g.inner.top, .right = g.inner.right - s.px(2), .bottom = g.inner.bottom };
    // the caret in view (wrapped: no sideways scrolling; with a
    // WS_HSCROLL bar only once the caret moved):
    const r = if (multi(x)) editRowStarts(x, e) else &[_]usize{0};
    const cs = if (multi(x)) r[rowOf(r, e.caret)] else 0;
    const caret_x = widthTo(x, f, text, cs, e.caret);
    if (!multi(x) or x.hbar == null or e.reveal) {
        if (caret_x - e.scroll_x > room.width()) e.scroll_x = caret_x - room.width();
        if (caret_x < e.scroll_x) e.scroll_x = caret_x;
    }
    if (wraps(x, e)) e.scroll_x = 0;
    if (!multi(x)) {
        var sbuf: [4096]u8 = undefined;
        const total = tabbed(f, shown(x, text, &sbuf), null);
        if (e.scroll_x > 0 and total - e.scroll_x < room.width()) e.scroll_x = @max(0, total - room.width());
    }
    var shown_rows: usize = 1;
    if (multi(x)) {
        shown_rows = @intCast(@max(1, @divFloor(cr.height() - 2 * g.top, g.line)));
        if (e.reveal) {
            const cl = rowOf(r, e.caret);
            if (cl < e.top_line) e.top_line = cl;
            if (cl >= e.top_line + shown_rows) e.top_line = cl + 1 - shown_rows;
            e.reveal = false;
        }
        e.top_line = @min(e.top_line, r.len -| shown_rows);
    }
    const ink = if (x.enabled) (pc.fg orelse t.text) else t.text_dim;
    const sel_bg = if (has_focus) t.selection else gdi.mix(field, ink, 50);
    const sel_ink = if (has_focus) t.selection_text else t.text;
    var row: usize = 0;
    while (row < shown_rows) : (row += 1) {
        const n = e.top_line + row;
        if (n >= r.len) break;
        const start = r[n];
        const end = if (multi(x)) rowEnd(text, r, n) else text.len;
        const ly = g.top + @as(i32, @intCast(row)) * g.line;
        const base = ly + f.ascent;
        const x0 = g.pad - e.scroll_x;
        var sbuf: [4096]u8 = undefined;
        const line_shown = shown(x, text[start..end], &sbuf);
        const lo = @max(e.selLo(), start);
        const hi = @min(e.selHi(), end);
        // the selection hidden without the focus, as Windows:
        if (has_focus and lo < hi or has_focus and (e.selHi() > end and e.selLo() <= end and multi(x) and end < text.len and e.selLo() != e.selHi())) {
            const sx = x0 + widthTo(x, f, text, start, @max(lo, start));
            var ex = x0 + widthTo(x, f, text, start, @min(hi, end));
            if (e.selHi() > end) ex += s.px(4); // the line's end selected
            const sel = Rect{ .left = sx, .top = ly, .right = ex, .bottom = ly + g.line };
            d.canvas.fill(d.r(sel.intersect(content)), sel_bg);
            rowText(&d, e, f, text[0..end], start, line_shown, .{ x0, base, ly, g.line }, ink, null, (Rect{ .left = content.left, .top = content.top, .right = sel.left, .bottom = content.bottom }).intersect(content));
            rowText(&d, e, f, text[0..end], start, line_shown, .{ x0, base, ly, g.line }, ink, null, (Rect{ .left = sel.right, .top = content.top, .right = content.right, .bottom = content.bottom }).intersect(content));
            rowText(&d, e, f, text[0..end], start, line_shown, .{ x0, base, ly, g.line }, ink, sel_ink, sel.intersect(content));
        } else rowText(&d, e, f, text[0..end], start, line_shown, .{ x0, base, ly, g.line }, ink, null, content);
        if (has_focus and e.blink and e.caret >= start and e.caret <= end and (e.caret != end or end == text.len or text[end] == '\n')) {
            const cx = x0 + widthTo(x, f, text, start, e.caret);
            const caret = Rect.xywh(cx, ly + s.px(1), s.line(1), g.line - s.px(2));
            d.canvas.fill(d.r(caret.intersect(content)), t.text);
        }
        if (end >= text.len) break;
    }
}

// RICH TEXT: RichEdit character formats (EM_SETCHARFORMAT), each run
// drawn in its font and colors

pub const CharStyle = struct { color: ?u32 = null, back: ?u32 = null, bold: bool = false, italic: bool = false, underline: bool = false };
pub const fmt_color: u8 = 1;
pub const fmt_back: u8 = 2;
pub const fmt_bold: u8 = 4;
pub const fmt_italic: u8 = 8;
pub const fmt_underline: u8 = 16;
pub const fmt_all: u8 = 31;
pub const FormatRange = enum { default, selection, all };

fn styled(e: *const Edit) bool {
    return e.styles.items.len > 0 and e.marks.items.len == e.buf.items.len and e.marks.items.len > 0;
}

// A style per byte again after the text changed whole (new ones:
// the default)
fn fitMarks(e: *Edit) void {
    if (e.styles.items.len == 0) return;
    const had = e.marks.items.len;
    e.marks.resize(a, e.buf.items.len) catch return dropFormats(e);
    if (e.marks.items.len > had) @memset(e.marks.items[had..], 0);
}

fn dropFormats(e: *Edit) void {
    e.styles.clearRetainingCapacity();
    e.marks.clearRetainingCapacity();
    e.undo_marks.clearRetainingCapacity();
    e.next_style = null;
}

fn cutMarks(e: *Edit, at: usize, n: usize) void {
    if (e.styles.items.len == 0 or at + n > e.marks.items.len) return;
    e.marks.replaceRange(a, at, n, &.{}) catch dropFormats(e);
}

// Inserted text: the caret style, else the style before it
fn growMarks(e: *Edit, at: usize, n: usize) void {
    if (e.styles.items.len == 0) return;
    const k = e.next_style orelse styleBefore(e, at);
    const room = e.marks.addManyAt(a, @min(at, e.marks.items.len), n) catch return dropFormats(e);
    @memset(room, k);
}

fn styleBefore(e: *const Edit, at: usize) u8 {
    if (e.marks.items.len == 0) return 0;
    return e.marks.items[if (at > 0) @min(at, e.marks.items.len) - 1 else 0];
}

fn merged(st: CharStyle, set: CharStyle, fields: u8) CharStyle {
    var r = st;
    if (fields & fmt_color != 0) r.color = set.color;
    if (fields & fmt_back != 0) r.back = set.back;
    if (fields & fmt_bold != 0) r.bold = set.bold;
    if (fields & fmt_italic != 0) r.italic = set.italic;
    if (fields & fmt_underline != 0) r.underline = set.underline;
    return r;
}

// The index of a style (added; when all 256 are taken, unused ones
// are dropped first)
fn styleIndex(e: *Edit, st: CharStyle) u8 {
    for (e.styles.items, 0..) |o, i| if (std.meta.eql(o, st)) return @intCast(i);
    if (e.styles.items.len == 256) compact(e);
    if (e.styles.items.len == 256) return 0;
    e.styles.append(a, st) catch return 0;
    return @intCast(e.styles.items.len - 1);
}

fn compact(e: *Edit) void {
    var used: [256]bool = @splat(false);
    used[0] = true;
    for (e.marks.items) |m| used[m] = true;
    for (e.undo_marks.items) |m| used[m] = true;
    if (e.next_style) |m| used[m] = true;
    var to: [256]u8 = undefined;
    var k: usize = 0;
    for (0..e.styles.items.len) |i| if (used[i]) {
        e.styles.items[k] = e.styles.items[i];
        to[i] = @intCast(k);
        k += 1;
    };
    e.styles.shrinkRetainingCapacity(k);
    for (e.marks.items) |*m| m.* = to[m.*];
    for (e.undo_marks.items) |*m| m.* = to[m.*];
    if (e.next_style) |m| e.next_style = to[m];
}

// The fields of set (fmt_*) given to the default, the selection or
// all the text; no selection: the caret style, for what is typed
pub fn editFormat(h: HWND, range: FormatRange, set: CharStyle, fields: u8) bool {
    const x = core.wndOf(h) orelse return false;
    const e = state(Edit, x) orelse return false;
    if (e.styles.items.len == 0) {
        e.styles.append(a, .{}) catch return false;
        fitMarks(e);
        if (e.styles.items.len == 0) return false;
    }
    e.format_gen +%= 1;
    defer inval(x);
    if (range == .default) {
        e.styles.items[0] = merged(e.styles.items[0], set, fields);
        return true;
    }
    const lo = if (range == .all) 0 else e.selLo();
    const hi = if (range == .all) e.buf.items.len else e.selHi();
    if (lo == hi) {
        const old = e.next_style orelse styleBefore(e, e.caret);
        e.next_style = styleIndex(e, merged(e.styles.items[old], set, fields));
        return true;
    }
    // each style there once to its new one:
    var map: [256]?u8 = @splat(null);
    for (e.marks.items[lo..hi]) |*m| {
        if (map[m.*] == null) map[m.*] = styleIndex(e, merged(e.styles.items[m.*], set, fields));
        m.* = map[m.*].?;
    }
    return true;
}

// The selection style (none selected: the caret style), else the default;
// same: the fields (fmt_*) alike in all of it
pub fn editStyle(h: HWND, selection: bool) struct { style: CharStyle, same: u8 } {
    const x = core.wndOf(h) orelse return .{ .style = .{}, .same = fmt_all };
    const e = state(Edit, x) orelse return .{ .style = .{}, .same = fmt_all };
    if (e.styles.items.len == 0) return .{ .style = .{}, .same = fmt_all };
    if (!selection or !styled(e)) return .{ .style = e.styles.items[if (selection) e.next_style orelse 0 else 0], .same = fmt_all };
    const lo = e.selLo();
    const hi = e.selHi();
    if (lo == hi) return .{ .style = e.styles.items[e.next_style orelse styleBefore(e, lo)], .same = fmt_all };
    const first = e.styles.items[e.marks.items[lo]];
    var same = fmt_all;
    for (e.marks.items[lo..hi]) |m| {
        const o = e.styles.items[m];
        if (!std.meta.eql(o.color, first.color)) same &= ~fmt_color;
        if (!std.meta.eql(o.back, first.back)) same &= ~fmt_back;
        if (o.bold != first.bold) same &= ~fmt_bold;
        if (o.italic != first.italic) same &= ~fmt_italic;
        if (o.underline != first.underline) same &= ~fmt_underline;
    }
    return .{ .style = first, .same = same };
}

fn styledFont(f: *gdi.Font, st: CharStyle) *gdi.Font {
    if (!st.bold and !st.italic) return f;
    var sp = f.spec;
    if (st.bold) sp.weight = @max(sp.weight, 700);
    if (st.italic) sp.italic = true;
    return f.fonts.get(sp, f.dpi) catch f;
}

// Where a run goes: x, baseline, row top, and height; over: the
// selection ink in place of the run colors
const RunDraw = struct { d: ?*Draw = null, x: i32 = 0, base: i32 = 0, top: i32 = 0, height: i32 = 0, ink: u32 = 0, over: ?u32 = null, clip: Rect = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 } };

// Width of t[start..end] in the run fonts (tabs to their stops),
// drawn if o.d is given
fn styledRow(e: *const Edit, f: *gdi.Font, t: []const u8, start: usize, end: usize, o: RunDraw) i32 {
    const stop = tabStop(f);
    var at: i32 = 0;
    var k = start;
    while (k < end) {
        if (t[k] == '\t') {
            at = (@divFloor(at, stop) + 1) * stop;
            k += 1;
            continue;
        }
        var r = k + 1;
        while (r < end and e.marks.items[r] == e.marks.items[k] and t[r] != '\t') r += 1;
        const st = e.styles.items[e.marks.items[k]];
        const rf = styledFont(f, st);
        const wd = rf.measure(t[k..r]);
        if (o.d) |d| {
            const px = o.x + at;
            if (o.over == null) if (st.back) |b| d.canvas.fill(d.r((Rect{ .left = px, .top = o.top, .right = px + wd, .bottom = o.top + o.height }).intersect(o.clip)), b);
            const color = o.over orelse st.color orelse o.ink;
            d.text(rf, px, o.base, t[k..r], color, o.clip);
            if (st.underline) d.canvas.fill(d.r(Rect.xywh(px, o.base + d.s.line(1), wd, d.s.line(1)).intersect(o.clip)), color);
        }
        at += wd;
        k = r;
    }
    return at;
}

// Row text from at (x, baseline, top, height): its runs, or the
// plain text shown
fn rowText(d: *Draw, e: *const Edit, f: *gdi.Font, text: []const u8, start: usize, line_shown: []const u8, at: [4]i32, ink: u32, over: ?u32, clip: Rect) void {
    if (styled(e)) {
        _ = styledRow(e, f, text, start, text.len, .{ .d = d, .x = at[0], .base = at[1], .top = at[2], .height = at[3], .ink = ink, .over = over, .clip = clip });
    } else _ = tabbed(f, line_shown, .{ .d = d, .x = at[0], .y = at[1], .color = over orelse ink, .clip = clip });
}

// RichEdit text (UTF-8, lines by \n) and selection (bytes)
pub fn richText(h: HWND) []const u8 {
    const x = core.wndOf(h) orelse return "";
    const e = state(Edit, x) orelse return "";
    return e.text();
}

pub fn richSelection(h: HWND) [2]usize {
    const x = core.wndOf(h) orelse return .{ 0, 0 };
    const e = state(Edit, x) orelse return .{ 0, 0 };
    return .{ e.selLo(), e.selHi() };
}

pub fn editToWide(t: []const u8, eol: []const u16, out: []u16) usize {
    return editWideEol(t, eol, out);
}

pub fn editWideCount(t: []const u8, crlf_: bool) usize {
    return wideCount(t, crlf_);
}

// The view position in pixels (EM_GETSCROLLPOS); set: moved there
// (EM_SETSCROLLPOS)
pub fn editScrollPos(h: HWND, set: ?w.POINT) w.POINT {
    const x = core.wndOf(h) orelse return .{};
    const e = state(Edit, x) orelse return .{};
    const f = editFont(x) orelse return .{};
    const line = @max(1, f.line);
    if (set) |p| {
        e.top_line = @min(@as(usize, @intCast(@max(0, @divFloor(p.y, line)))), editLines(x, e) -| editRows(x));
        e.scroll_x = if (wraps(x, e)) 0 else @max(0, p.x);
        e.reveal = false;
        inval(x);
        editBar(x, e);
    }
    return .{ .x = e.scroll_x, .y = @as(i32, @intCast(e.top_line)) * line };
}

// LIST BOX (and the combo box's items)

const Item = struct { text: []u8, data: isize = 0 };

pub const Items = struct {
    list: std.ArrayListUnmanaged(Item) = .empty,
    sel: isize = -1,
    top: usize = 0,
    item_h: i32 = 0, // owner-drawn's (WM_MEASUREITEM), LB_SETITEMHEIGHT's
    col_w: i32 = 0, // LBS_MULTICOLUMN's (LB_SETCOLUMNWIDTH)

    fn deinit(l: *Items) void {
        l.clear();
        l.list.deinit(a);
    }

    fn clear(l: *Items) void {
        for (l.list.items) |it| a.free(it.text);
        l.list.clearRetainingCapacity();
        l.sel = -1;
        l.top = 0;
    }

    fn count(l: *const Items) usize {
        return l.list.items.len;
    }

    // At index (null: the end, or sorted), its index
    fn add(l: *Items, text: []const u8, at: ?usize, sorted: bool) isize {
        var i = at orelse l.count();
        if (at == null and sorted) {
            i = 0;
            while (i < l.count() and std.ascii.lessThanIgnoreCase(l.list.items[i].text, text)) i += 1;
        }
        if (i > l.count()) return w.LB_ERR;
        const copy = a.dupe(u8, text) catch return w.LB_ERR;
        l.list.insert(a, i, .{ .text = copy }) catch {
            a.free(copy);
            return w.LB_ERR;
        };
        if (l.sel >= @as(isize, @intCast(i))) l.sel += 1;
        return @intCast(i);
    }

    fn remove(l: *Items, i: usize) isize {
        if (i >= l.count()) return w.LB_ERR;
        a.free(l.list.orderedRemove(i).text);
        if (l.sel == @as(isize, @intCast(i))) l.sel = -1 else if (l.sel > @as(isize, @intCast(i))) l.sel -= 1;
        return @intCast(l.count());
    }

    fn find(l: *const Items, start: isize, prefix: []const u8) isize {
        const n = l.count();
        if (n == 0) return w.LB_ERR;
        var k: usize = 0;
        while (k < n) : (k += 1) {
            const i: usize = @intCast(@mod(start + 1 + @as(isize, @intCast(k)), @as(isize, @intCast(n))));
            const t = l.list.items[i].text;
            if (t.len >= prefix.len and std.ascii.eqlIgnoreCase(t[0..prefix.len], prefix)) return @intCast(i);
        }
        return w.LB_ERR;
    }

    fn findExact(l: *const Items, start: isize, t: []const u8) isize {
        const n = l.count();
        var k: usize = 0;
        while (k < n) : (k += 1) {
            const i: usize = @intCast(@mod(start + 1 + @as(isize, @intCast(k)), @as(isize, @intCast(n))));
            if (std.ascii.eqlIgnoreCase(l.list.items[i].text, t)) return @intCast(i);
        }
        return w.LB_ERR;
    }

    // The item holding data v (data only: LB_FINDSTRING and such)
    fn findData(l: *const Items, start: isize, v: LPARAM) isize {
        const n = l.count();
        var k: usize = 0;
        while (k < n) : (k += 1) {
            const i: usize = @intCast(@mod(start + 1 + @as(isize, @intCast(k)), @as(isize, @intCast(n))));
            if (l.list.items[i].data == v) return @intCast(i);
        }
        return w.LB_ERR;
    }

    fn addData(l: *Items, v: LPARAM, at: ?usize) isize {
        const i = l.add("", at, false);
        if (i >= 0) l.list.items[@intCast(i)].data = v;
        return i;
    }

    fn texts(l: *const Items, out: [][]const u8) [][]const u8 {
        const n = @min(out.len, l.count());
        for (l.list.items[0..n], 0..) |it, i| out[i] = it.text;
        return out[0..n];
    }

    // The messages both answer (LB_ and CB_ alike); null: not one.
    // Data only (owner-drawn without HASSTRINGS): lp is the item's
    // data, not text, as Windows'
    fn message(l: *Items, x: *Wnd, m: UINT, wp: WPARAM, lp: LPARAM, sorted: bool, data_only: bool) ?LRESULT {
        var buf: [1024]u8 = undefined;
        const idx: isize = @bitCast(wp);
        const valid = idx >= 0 and idx < @as(isize, @intCast(l.count()));
        const at: ?usize = if (idx < 0) l.count() else @intCast(idx);
        const r: LRESULT = switch (m) {
            0 => if (data_only) l.addData(lp, null) else l.add(wideArg(lp, &buf), null, sorted), // add
            1 => if (data_only) l.addData(lp, at) else l.add(wideArg(lp, &buf), at, false), // insert
            2 => if (valid) l.remove(@intCast(idx)) else w.LB_ERR, // delete
            3 => blk: { // reset
                l.clear();
                break :blk 0;
            },
            4 => blk: { // set the selection
                if (!valid) {
                    l.sel = -1;
                    break :blk if (idx == -1) 0 else w.LB_ERR;
                }
                l.sel = idx;
                break :blk idx;
            },
            5 => l.sel,
            6 => if (!valid) w.LB_ERR else if (data_only) dataOut(l.list.items[@intCast(idx)].data, lp) else wideOut(l.list.items[@intCast(idx)].text, 0, lp),
            7 => if (!valid) w.LB_ERR else if (data_only) @sizeOf(usize) else wideLen(l.list.items[@intCast(idx)].text),
            8 => @intCast(l.count()),
            9 => if (data_only) l.findData(idx, lp) else l.find(idx, wideArg(lp, &buf)),
            10 => if (valid) l.list.items[@intCast(idx)].data else w.LB_ERR,
            11 => blk: {
                if (!valid) break :blk w.LB_ERR;
                l.list.items[@intCast(idx)].data = lp;
                break :blk 1;
            },
            else => return null,
        };
        // only changes repaint (programs ask the selection and
        // texts while painting: Notepad++'s dark combo boxes):
        if (m <= 4) inval(x);
        return r;
    }
};

fn listOp(msg: UINT) ?UINT {
    return switch (msg) {
        w.LB_ADDSTRING => 0,
        w.LB_INSERTSTRING => 1,
        w.LB_DELETESTRING => 2,
        w.LB_RESETCONTENT => 3,
        w.LB_SETCURSEL => 4,
        w.LB_GETCURSEL => 5,
        w.LB_GETTEXT => 6,
        w.LB_GETTEXTLEN => 7,
        w.LB_GETCOUNT => 8,
        w.LB_FINDSTRING => 9,
        w.LB_GETITEMDATA => 10,
        w.LB_SETITEMDATA => 11,
        else => null,
    };
}

fn comboOp(msg: UINT) ?UINT {
    return switch (msg) {
        w.CB_ADDSTRING => 0,
        w.CB_INSERTSTRING => 1,
        w.CB_DELETESTRING => 2,
        w.CB_RESETCONTENT => 3,
        w.CB_SETCURSEL => 4,
        w.CB_GETCURSEL => 5,
        w.CB_GETLBTEXT => 6,
        w.CB_GETLBTEXTLEN => 7,
        w.CB_GETCOUNT => 8,
        w.CB_FINDSTRING => 9,
        w.CB_GETITEMDATA => 10,
        w.CB_SETITEMDATA => 11,
        else => null,
    };
}

fn rowHeight(x: *const Wnd) i32 {
    if (core.classProc(x) == &listProc) if (state(Items, @constCast(x))) |l| if (l.item_h > 0) return l.item_h;
    return core.rowHeightOf(x);
}

const LBS_OWNERDRAWFIXED = 0x10;
const LBS_OWNERDRAWVARIABLE = 0x20;
const LBS_MULTICOLUMN = 0x200;
const LB_SETCOLUMNWIDTH = 0x195;
const LB_GETITEMRECT = 0x198;
const LB_SETITEMHEIGHT = 0x1A0;
const LB_GETITEMHEIGHT = 0x1A1;
const LB_ITEMFROMPOINT = 0x1A9;
const LB_SELECTSTRING = 0x18C;
const LB_FINDSTRINGEXACT = 0x1A2;

fn ownerList(x: *const Wnd) bool {
    return x.style & (LBS_OWNERDRAWFIXED | LBS_OWNERDRAWVARIABLE) != 0;
}

// A frame only with WS_BORDER or WS_EX_CLIENTEDGE, as Windows'
fn listFramed(x: *const Wnd) bool {
    return x.style & w.WS_BORDER != 0 or x.ex & WS_EX_CLIENTEDGE != 0;
}

// The rows' area: in the frame, if any
fn listInner(x: *const Wnd) Rect {
    const cr = x.clientRect();
    if (!listFramed(x)) return cr;
    return cr.inset(core.scale().line(1));
}

fn rowsShown(x: *Wnd) usize {
    return @intCast(@max(1, @divFloor(listInner(x).height(), rowHeight(x))));
}

fn colWidth(l: *const Items) i32 {
    return if (l.col_w > 0) l.col_w else core.scale().px(120);
}

// Item i's place in the client area (null: not shown); multi-column
// lists fill each column top down
fn itemRect(x: *Wnd, l: *const Items, i: usize, right: i32) ?Rect {
    const inner = listInner(x);
    const rh = rowHeight(x);
    const rows = rowsShown(x);
    if (x.style & LBS_MULTICOLUMN != 0) {
        const cw = colWidth(l);
        const col: i32 = @intCast(i / rows);
        return Rect.xywh(inner.left + col * cw, inner.top + @as(i32, @intCast(i % rows)) * rh, cw, rh);
    }
    if (i < l.top or i > l.top + rows) return null;
    const y = inner.top + @as(i32, @intCast(i - l.top)) * rh;
    return .{ .left = inner.left, .top = y, .right = right, .bottom = y + rh };
}

fn itemAt(x: *Wnd, l: *const Items, px: i32, py: i32) ?usize {
    const inner = listInner(x);
    if (!inner.contains(px, py)) return null;
    for (0..l.count()) |i| {
        const r = itemRect(x, l, i, inner.right) orelse continue;
        if (r.contains(px, py)) return i;
    }
    return null;
}

// An owner-drawn list's item height (and column width) from its
// parent, at its creation
fn measureList(x: *Wnd, l: *Items) void {
    const p = x.parent orelse return;
    var mis: MEASUREITEMSTRUCT = .{ .CtlType = ODT_LISTBOX, .CtlID = @truncate(@as(usize, @bitCast(x.id))), .itemID = 0, .itemWidth = 0, .itemHeight = @intCast(core.rowHeightOf(x)), .itemData = 0 };
    _ = core.send(p, WM_MEASUREITEM, @bitCast(x.id), @bitCast(@intFromPtr(&mis)));
    if (mis.itemHeight > 0) l.item_h = @intCast(mis.itemHeight);
    if (mis.itemWidth > 0 and l.col_w == 0) l.col_w = @intCast(mis.itemWidth);
}

// The parent draws each item shown
fn paintOwnerList(x: *Wnd, l: *Items) void {
    {
        var d: Draw = undefined;
        if (!core.beginDraw(x, &d)) return;
        const bg = parentColors(x, WM_CTLCOLORLISTBOX).bg;
        const t = lookOn(bg, core.themeOf(x));
        d.canvas.fill(d.r(x.clientRect()), bg orelse t.field);
        if (listFramed(x)) d.canvas.frame(d.r(x.clientRect()), d.s.line(1), if (focused(x) and core.cues) t.focus else t.border);
        core.endDraw(&d);
    }
    const dc = core.GetDC(x.hwnd);
    if (dc == 0) return;
    defer _ = core.ReleaseDC(x.hwnd, dc);
    const inner = listInner(x);
    for (0..l.count()) |i| {
        const r = itemRect(x, l, i, inner.right) orelse continue;
        if (r.top >= inner.bottom or r.left >= inner.right) continue;
        const sel = @as(isize, @intCast(i)) == l.sel;
        const st = (if (sel) @as(u32, ODS_SELECTED) else 0) | (if (sel and focused(x)) @as(u32, ODS_FOCUS) else 0);
        drawItem(x, dc, ODT_LISTBOX, @intCast(i), st, r, @bitCast(l.list.items[i].data));
    }
}

fn listSelect(x: *Wnd, l: *Items, i: isize) void {
    const n: isize = @intCast(l.count());
    if (n == 0) return;
    const to = std.math.clamp(i, 0, n - 1);
    const u: usize = @intCast(to);
    const rows = rowsShown(x);
    if (u < l.top) l.top = u;
    if (u >= l.top + rows) l.top = u + 1 - rows;
    inval(x);
    if (to == l.sel) return;
    l.sel = to;
    if (x.style & w.LBS_NOTIFY != 0) notify(x, w.LBN_SELCHANGE);
}

fn listScroll(x: *Wnd, l: *Items, by: isize) void {
    const rows = rowsShown(x);
    const most: isize = @intCast(l.count() -| rows);
    l.top = @intCast(std.math.clamp(@as(isize, @intCast(l.top)) + by, 0, most));
    inval(x);
}

// WS_VSCROLL: the window's own bar (scroll.zig's: arrows, a thumb to
// drag) shows the rows: range the items, page the rows shown
fn syncBar(x: *Wnd, l: *const Items) void {
    if (x.style & w.WS_VSCROLL == 0) return;
    const n: i32 = @intCast(l.count());
    const rows: u32 = @intCast(rowsShown(x));
    const top: i32 = @intCast(l.top);
    if (x.vbar) |b| if (b.min == 0 and b.max == n - 1 and b.page == rows and b.pos == top) return;
    var si = std.mem.zeroes(w.SCROLLINFO);
    si.cbSize = @sizeOf(w.SCROLLINFO);
    si.fMask = 1 | 2 | 4; // SIF_RANGE | SIF_PAGE | SIF_POS
    si.nMax = n - 1;
    si.nPage = rows;
    si.nPos = top;
    _ = scroll.SetScrollInfo(x.hwnd, scroll.SB_VERT, &si, 1);
}

fn listProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const r = listMessage(h, msg, wp, lp);
    if (msg != w.WM_PAINT and msg != w.WM_NCDESTROY and msg != w.WM_NCCREATE) {
        if (core.wndOf(h)) |x| if (state(Items, x)) |l| syncBar(x, l);
    }
    return r;
}

fn listMessage(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    if (msg == w.WM_NCCREATE) return make(Items, x);
    const l = state(Items, x) orelse return def(x, msg, wp, lp);
    if (listOp(msg)) |op| {
        const r = l.message(x, op, wp, lp, x.style & w.LBS_SORT != 0, listData(x)).?;
        if (op == 4 and l.sel >= 0) listSelect(x, l, l.sel);
        return r;
    }
    switch (msg) {
        w.WM_NCDESTROY => drop(Items, x),
        w.WM_CREATE => if (ownerList(x)) measureList(x, l),
        w.WM_PAINT => paintList(x, l),
        // the whole text (case ignored), after wp, round; LB_ERR: none:
        LB_FINDSTRINGEXACT => {
            var buf: [1024]u8 = undefined;
            if (listData(x)) return l.findData(@bitCast(wp), lp);
            return l.findExact(@bitCast(wp), wideArg(lp, &buf));
        },
        // the first starting so, selected:
        LB_SELECTSTRING => {
            var buf: [1024]u8 = undefined;
            const i = if (listData(x)) l.findData(@bitCast(wp), lp) else l.find(@bitCast(wp), wideArg(lp, &buf));
            if (i >= 0) {
                l.sel = i;
                listSelect(x, l, i);
                inval(x);
            }
            return i;
        },
        LB_SETCOLUMNWIDTH => {
            l.col_w = @intCast(wp & 0xFFFF);
            inval(x);
        },
        LB_SETITEMHEIGHT => {
            l.item_h = @intCast(lp & 0xFFFF);
            inval(x);
        },
        LB_GETITEMHEIGHT => return rowHeight(x),
        LB_GETITEMRECT => {
            if (wp >= l.count() or lp == 0) return w.LB_ERR;
            const r = itemRect(x, l, wp, listInner(x).right) orelse Rect{};
            const out: *w.RECT = @ptrFromInt(@as(usize, @bitCast(lp)));
            out.* = .{ .left = r.left, .top = r.top, .right = r.right, .bottom = r.bottom };
            return 1;
        },
        LB_ITEMFROMPOINT => {
            const i = itemAt(x, l, mouseX(lp), mouseY(lp));
            return if (i) |k| @intCast(k) else 0x10000;
        },
        w.WM_ERASEBKGND => return 1,
        w.WM_SETFOCUS, w.WM_KILLFOCUS, w.WM_ENABLE => inval(x),
        w.WM_GETDLGCODE => return w.DLGC_WANTARROWS | w.DLGC_WANTCHARS,
        w.WM_LBUTTONDOWN, w.WM_LBUTTONDBLCLK => {
            _ = core.SetFocus(h);
            if (itemAt(x, l, mouseX(lp), mouseY(lp))) |k| {
                const i: isize = @intCast(k);
                listSelect(x, l, i);
                if (msg == w.WM_LBUTTONDBLCLK and x.style & w.LBS_NOTIFY != 0) notify(x, w.LBN_DBLCLK);
            }
        },
        w.WM_MOUSEWHEEL => {
            const delta: i16 = @bitCast(@as(u16, @truncate(wp >> 16)));
            listScroll(x, l, if (delta > 0) -3 else 3);
        },
        scroll.WM_VSCROLL => {
            const rows: isize = @intCast(rowsShown(x));
            const top: isize = @intCast(l.top);
            switch (wp & 0xFFFF) {
                0 => listScroll(x, l, -1), // SB_LINEUP
                1 => listScroll(x, l, 1),
                2 => listScroll(x, l, -rows), // SB_PAGEUP
                3 => listScroll(x, l, rows),
                4, 5 => { // SB_THUMBPOSITION, SB_THUMBTRACK: where the thumb is
                    const at: isize = if (x.vbar) |b| b.track else @intCast(wp >> 16);
                    listScroll(x, l, at - top);
                },
                6 => listScroll(x, l, -top), // SB_TOP
                7 => listScroll(x, l, @intCast(l.count())),
                else => {},
            }
        },
        w.WM_KEYDOWN => {
            const rows: isize = @intCast(rowsShown(x));
            switch (wp) {
                0x26 => listSelect(x, l, l.sel - 1),
                0x28 => listSelect(x, l, l.sel + 1),
                0x24 => listSelect(x, l, 0),
                0x23 => listSelect(x, l, @intCast(l.count())),
                0x21 => listSelect(x, l, l.sel - rows + 1),
                0x22 => listSelect(x, l, l.sel + rows - 1),
                else => {},
            }
        },
        w.WM_CHAR => if (wp >= 0x20 and wp < 0x80) {
            const ch = [1]u8{@intCast(wp)};
            const i = l.find(l.sel, &ch);
            if (i >= 0) listSelect(x, l, i);
        },
        w.LB_GETTOPINDEX => return @intCast(l.top),
        w.LB_SETTOPINDEX => {
            listScroll(x, l, @as(isize, @bitCast(wp)) - @as(isize, @intCast(l.top)));
            return 0;
        },
        else => return def(x, msg, wp, lp),
    }
    return 0;
}

fn paintList(x: *Wnd, l: *Items) void {
    if (ownerList(x)) return paintOwnerList(x, l);
    var d: Draw = undefined;
    if (!core.beginDraw(x, &d)) return;
    defer core.endDraw(&d);
    const s = d.s;
    const cr = x.clientRect();
    const f = core.fontOf(x, core.theme.text_weight) orelse return;
    const has_focus = focused(x);
    // the parent's colours (WM_CTLCOLORLISTBOX), else the theme's:
    const pc = parentColors(x, WM_CTLCOLORLISTBOX);
    const t = lookOn(pc.bg, core.themeOf(x));
    const field = pc.bg orelse t.field;
    d.canvas.fill(d.r(cr), field);
    if (listFramed(x)) d.canvas.frame(d.r(cr), s.line(1), if (has_focus and core.cues) t.focus else t.border);
    const inner = listInner(x);
    const rh = rowHeight(x);
    const rows = rowsShown(x);
    // without WS_VSCROLL's bar: a thin mark of where the rows are:
    const mark = l.count() > rows and x.style & w.WS_VSCROLL == 0;
    const bar_w = if (mark) s.px(8) else 0;
    var i = l.top;
    while (i < l.count() and i < l.top + rows + 1) : (i += 1) {
        const y = inner.top + @as(i32, @intCast(i - l.top)) * rh;
        const row = Rect{ .left = inner.left, .top = y, .right = inner.right - bar_w, .bottom = y + rh };
        const selected = @as(isize, @intCast(i)) == l.sel;
        if (selected) d.canvas.fill(d.r(row.intersect(inner)), if (has_focus) t.selection else gdi.mix(field, t.text, 40));
        const ink = if (!x.enabled) t.text_dim else if (selected and has_focus) t.selection_text else pc.fg orelse t.text;
        textMid(&d, f, row, row.left + s.px(2), l.list.items[i].text, ink, row.intersect(inner));
    }
    if (mark) {
        const track = Rect{ .left = inner.right - bar_w + s.px(2), .top = inner.top + s.px(2), .right = inner.right - s.px(2), .bottom = inner.bottom - s.px(2) };
        const n: i32 = @intCast(l.count());
        const thumb_h = @max(s.px(16), @divFloor(track.height() * @as(i32, @intCast(rows)), n));
        const thumb_y = track.top + @divFloor((track.height() - thumb_h) * @as(i32, @intCast(l.top)), @max(1, n - @as(i32, @intCast(rows))));
        const thumb = Rect{ .left = track.left, .top = thumb_y, .right = track.right, .bottom = thumb_y + thumb_h };
        d.canvas.fillRound(d.r(thumb), @as(f32, @floatFromInt(thumb.width())) / 2, t.text_dim);
    }
}

// COMBO BOX: a field showing the selection, or (CBS_DROPDOWN,
// CBS_SIMPLE) an edit field to type in; its list drops down, or
// (CBS_SIMPLE) is a list box under the field, always shown, its items
// the combo's (copied at each change)

const Combo = struct {
    items: Items = .{},
    edit: ?*Wnd = null,
    list: ?*Wnd = null, // CBS_SIMPLE's
    syncing: bool = false, // the list being set: its notices ignored
    hot: bool = false,
    dropped: bool = false,
    quiet: bool = false, // the edit's text set by a choice

    fn deinit(c: *Combo) void {
        c.items.deinit();
    }
};

const combo_edit_id = 1001;
const combo_list_id = 1000;

fn simple(x: *const Wnd) bool {
    return x.style & 3 == 1; // CBS_SIMPLE
}

fn fieldH(x: *const Wnd) i32 {
    return core.fieldHeightOf(x);
}

// CBS_SIMPLE's list: the combo's items and selection
fn syncList(c: *Combo) void {
    const l = c.list orelse return;
    c.syncing = true;
    defer c.syncing = false;
    _ = core.send(l, w.LB_RESETCONTENT, 0, 0);
    var wide: [512]u16 = undefined;
    for (c.items.list.items) |it| {
        const n = w.toWide(it.text[0..@min(it.text.len, 500)], wide[0 .. wide.len - 1]);
        wide[n] = 0;
        _ = core.send(l, w.LB_ADDSTRING, 0, @bitCast(@intFromPtr(&wide)));
    }
    _ = core.send(l, w.LB_SETCURSEL, @bitCast(c.items.sel), 0);
}

fn syncListSel(c: *Combo, i: isize) void {
    const l = c.list orelse return;
    c.syncing = true;
    defer c.syncing = false;
    _ = core.send(l, w.LB_SETCURSEL, @bitCast(i), 0);
}

// A combo box's button: as wide as a scroll bar (Windows' 17)
fn arrowW() i32 {
    return core.scale().px(17);
}

// Its parts: the field, the arrow, the edit (if any); no list window
// apart (the list drops down as a menu)
pub fn GetComboBoxInfo(h: HWND, out: ?*w.COMBOBOXINFO) callconv(cc) w.BOOL {
    const x = core.wndOf(h) orelse return 0;
    const o = out orelse return 0;
    if (core.classProc(x) != &comboProc) return 0;
    const c = state(Combo, x) orelse return 0;
    const r = x.clientRect();
    const aw = arrowW();
    o.rcItem = .{ .left = 0, .top = 0, .right = r.width() - aw, .bottom = r.height() };
    o.rcButton = .{ .left = r.width() - aw, .top = 0, .right = r.width(), .bottom = r.height() };
    o.stateButton = if (c.dropped) 0x0008 else 0; // STATE_SYSTEM_PRESSED
    o.hwndCombo = h;
    o.hwndItem = if (c.edit) |e| e.hwnd else h;
    o.hwndList = if (c.list) |l| l.hwnd else 0;
    return 1;
}

// The combo box an edit field belongs to
fn comboOf(x: *Wnd) ?*Wnd {
    const p = x.parent orelse return null;
    if (core.classProc(p) != &comboProc) return null;
    const c = state(Combo, p) orelse return null;
    return if (c.edit == x) p else null;
}

fn setEditText(c: *Combo, t: []const u8) void {
    const e = c.edit orelse return;
    var wide: [512]u16 = undefined;
    _ = w.toWide(t, &wide);
    c.quiet = true;
    _ = core.send(e, w.WM_SETTEXT, 0, @bitCast(@intFromPtr(&wide)));
    c.quiet = false;
    _ = core.send(e, w.EM_SETSEL, 0, -1);
}

fn comboSelect(x: *Wnd, c: *Combo, i: isize) void {
    const n: isize = @intCast(c.items.count());
    if (n == 0) return;
    const to = std.math.clamp(i, 0, n - 1);
    if (to == c.items.sel and c.edit == null) return;
    c.items.sel = to;
    setEditText(c, c.items.list.items[@intCast(to)].text);
    syncListSel(c, to);
    inval(x);
    notify(x, w.CBN_SELCHANGE);
}

fn editText(c: *Combo, buf: []u8) []u8 {
    const e = c.edit orelse return buf[0..0];
    return core.textOf(e, buf);
}

fn dropDown(x: *Wnd, c: *Combo) void {
    if (c.dropped or c.list != null) return;
    c.dropped = true;
    notify(x, w.CBN_DROPDOWN);
    inval(x);
    var buf: [256][]const u8 = undefined;
    const texts = c.items.texts(&buf);
    const o = core.screenOrigin(x);
    const at = x.clientRect().offset(o[0], o[1]);
    var sel: ?usize = if (c.items.sel >= 0) @intCast(c.items.sel) else null;
    if (c.edit != null) {
        // the item typed:
        var tb: [256]u8 = undefined;
        const i = c.items.findExact(-1, editText(c, &tb));
        sel = if (i >= 0) @intCast(i) else null;
    }
    const picked = menus.popupList(x, texts, sel, at, fieldH(x));
    c.dropped = false;
    if (picked) |p| comboSelect(x, c, @intCast(p));
    notify(x, w.CBN_CLOSEUP);
    if (c.edit) |e| _ = core.SetFocus(e.hwnd);
    inval(x);
}

fn comboProc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    if (msg == w.WM_NCCREATE) {
        // the height asked for is the list's; the field's own (but
        // CBS_SIMPLE's list is in it):
        if (!simple(x)) x.rect.bottom = x.rect.top + core.fieldHeightOf(x);
        return make(Combo, x);
    }
    const c = state(Combo, x) orelse return def(x, msg, wp, lp);
    if (comboOp(msg)) |op| {
        const r = c.items.message(x, op, wp, lp, x.style & w.CBS_SORT != 0, comboData(x)).?;
        if (op == 3) setEditText(c, "");
        if (op == 4) setEditText(c, if (c.items.sel >= 0) c.items.list.items[@intCast(c.items.sel)].text else "");
        if (c.list != null and op <= 4) syncList(c);
        return r;
    }
    switch (msg) {
        // its edit's and list's colours: its parent's (as Windows):
        WM_CTLCOLOREDIT...WM_CTLCOLORSTATIC => {
            const p = x.parent orelse x.owner orelse return 0;
            return core.send(p, msg, wp, lp);
        },
        w.WM_CREATE => if (simple(x)) {
            const s = core.scale();
            const r = x.clientRect();
            const inset = 2 * s.line(1); // the frame and a line, as Windows'
            const fh = fieldH(x);
            const eh = core.create(0, @intFromPtr("Edit"), "", w.WS_CHILD | w.WS_VISIBLE | w.ES_AUTOHSCROLL, inset, s.line(1), r.width() - 2 * inset, fh - 2 * s.line(1), h, combo_edit_id, x.instance, 0, true);
            c.edit = core.wndOf(eh);
            const gap = s.px(2);
            const lh = core.create(0, @intFromPtr("ListBox"), "", w.WS_CHILD | w.WS_VISIBLE | w.WS_VSCROLL | w.LBS_NOTIFY | w.WS_BORDER, 0, fh + gap, r.width(), @max(0, r.height() - fh - gap), h, combo_list_id, x.instance, 0, true);
            c.list = core.wndOf(lh);
        } else if (x.style & 3 == w.CBS_DROPDOWN) {
            const s = core.scale();
            const r = x.clientRect();
            const inset = 2 * s.line(1);
            const style = w.WS_CHILD | w.WS_VISIBLE | w.ES_AUTOHSCROLL;
            const eh = core.create(0, @intFromPtr("Edit"), "", style, inset, s.line(1), r.width() - inset - arrowW(), r.height() - 2 * s.line(1), h, combo_edit_id, x.instance, 0, true);
            c.edit = core.wndOf(eh);
        },
        // the edit field follows the box's width (its left kept):
        w.WM_SIZE => if (c.list) |l| {
            const r = x.clientRect();
            const s = core.scale();
            const fh = fieldH(x);
            if (c.edit) |e| _ = core.MoveWindow(e.hwnd, e.rect.left, s.line(1), @max(0, r.width() - 2 * e.rect.left), fh - 2 * s.line(1), 1);
            _ = core.MoveWindow(l.hwnd, 0, fh + s.px(2), r.width(), @max(0, r.height() - fh - s.px(2)), 1);
        } else if (c.edit) |e| {
            const r = x.clientRect();
            const s = core.scale();
            const left = e.rect.left;
            _ = core.MoveWindow(e.hwnd, left, s.line(1), @max(0, r.width() - left - arrowW()), @max(0, r.height() - 2 * s.line(1)), 1);
        },
        w.WM_NCDESTROY => drop(Combo, x),
        // a font: the field and list too; the field's height for it:
        w.WM_SETFONT => {
            x.hfont = wp;
            if (c.edit) |e| _ = core.send(e, w.WM_SETFONT, wp, 0);
            if (c.list) |l| _ = core.send(l, w.WM_SETFONT, wp, 0);
            if (!simple(x)) _ = core.MoveWindow(h, x.rect.left, x.rect.top, x.rect.width(), fieldH(x), 1) else {
                const r = x.clientRect();
                _ = core.send(x, w.WM_SIZE, 0, @intCast(@as(u32, @intCast(r.width())) | @as(u32, @intCast(r.height())) << 16));
            }
            if (lp != 0) inval(x);
        },
        w.WM_PAINT => paintCombo(x, c),
        w.WM_ERASEBKGND => return 1,
        w.WM_SETFOCUS => if (c.edit) |e| {
            _ = core.SetFocus(e.hwnd);
            _ = core.send(e, w.EM_SETSEL, 0, -1);
        } else inval(x),
        w.WM_KILLFOCUS => inval(x),
        w.WM_ENABLE => {
            if (c.edit) |e| _ = core.EnableWindow(e.hwnd, @intCast(wp));
            inval(x);
        },
        w.WM_COMMAND => if (c.list != null and lp == @as(LPARAM, @bitCast(c.list.?.hwnd))) {
            // CBS_SIMPLE's list: a click chooses, a double click too:
            if (c.syncing) return 0;
            switch (w.hiword(wp)) {
                w.LBN_SELCHANGE => comboSelect(x, c, core.send(c.list.?, w.LB_GETCURSEL, 0, 0)),
                w.LBN_DBLCLK => notify(x, 2), // CBN_DBLCLK
                else => {},
            }
        } else if (c.edit) |e| if (lp == @as(LPARAM, @bitCast(e.hwnd))) {
            switch (w.hiword(wp)) {
                w.EN_CHANGE => if (!c.quiet) {
                    // typed text: no item chosen (CB_GETCURSEL -1), but
                    // CBS_SIMPLE lists the first item typed so:
                    c.items.sel = -1;
                    if (c.list != null) {
                        var tb: [256]u8 = undefined;
                        const typed = editText(c, &tb);
                        if (typed.len > 0) {
                            const i = c.items.find(-1, typed);
                            if (i >= 0) {
                                syncListSel(c, i);
                                c.items.sel = i;
                            }
                        }
                    }
                    notify(x, w.CBN_EDITUPDATE);
                    notify(x, w.CBN_EDITCHANGE);
                },
                w.EN_SETFOCUS => {
                    inval(x);
                    notify(x, w.CBN_SETFOCUS);
                },
                w.EN_KILLFOCUS => {
                    inval(x);
                    notify(x, w.CBN_KILLFOCUS);
                },
                else => {},
            }
        },
        w.WM_GETDLGCODE => return w.DLGC_WANTARROWS | w.DLGC_WANTCHARS,
        w.WM_LBUTTONDOWN, w.WM_LBUTTONDBLCLK => {
            _ = core.SetFocus(h);
            dropDown(x, c);
        },
        w.WM_MOUSEMOVE => if (!c.hot and c.list == null) {
            c.hot = true;
            x.track_leave = true;
            inval(x);
        },
        w.WM_MOUSELEAVE => {
            c.hot = false;
            inval(x);
        },
        w.WM_KEYDOWN => switch (wp) {
            0x26 => comboSelect(x, c, c.items.sel - 1),
            0x28 => if (core.GetKeyState(0x12) < 0) dropDown(x, c) else comboSelect(x, c, c.items.sel + 1),
            0x24 => if (c.edit == null) comboSelect(x, c, 0),
            0x23 => if (c.edit == null) comboSelect(x, c, @intCast(c.items.count())),
            0x73 => dropDown(x, c), // F4
            else => {},
        },
        w.WM_SYSKEYDOWN => if (wp == 0x28) dropDown(x, c) else return def(x, msg, wp, lp),
        w.WM_CHAR => if (c.edit == null and wp >= 0x20 and wp < 0x80) {
            const ch = [1]u8{@intCast(wp)};
            const i = c.items.find(c.items.sel, &ch);
            if (i >= 0) comboSelect(x, c, i);
        },
        w.CB_SHOWDROPDOWN => if (wp != 0) dropDown(x, c),
        w.CB_GETDROPPEDSTATE => return @intFromBool(c.dropped),
        w.CB_FINDSTRINGEXACT => {
            var buf: [1024]u8 = undefined;
            if (comboData(x)) return c.items.findData(@bitCast(wp), lp);
            return c.items.findExact(@bitCast(wp), wideArg(lp, &buf));
        },
        w.CB_SELECTSTRING => {
            var buf: [1024]u8 = undefined;
            const i = if (comboData(x)) c.items.findData(@bitCast(wp), lp) else c.items.find(@bitCast(wp), wideArg(lp, &buf));
            if (i >= 0) {
                c.items.sel = i;
                setEditText(c, c.items.list.items[@intCast(i)].text);
                inval(x);
            }
            return i;
        },
        w.CB_GETEDITSEL => return if (c.edit) |e| core.send(e, w.EM_GETSEL, wp, lp) else w.CB_ERR,
        w.CB_SETEDITSEL => {
            const e = c.edit orelse return w.CB_ERR;
            const v: usize = @bitCast(lp);
            const lo: i16 = @bitCast(@as(u16, @truncate(v)));
            const hi: i16 = @bitCast(@as(u16, @truncate(v >> 16)));
            _ = core.send(e, w.EM_SETSEL, @bitCast(@as(isize, lo)), hi);
            return 1;
        },
        w.CB_LIMITTEXT => {
            if (c.edit) |e| _ = core.send(e, w.EM_LIMITTEXT, wp, 0);
            return 1;
        },
        w.WM_SETTEXT => {
            const e = c.edit orelse return w.CB_ERR;
            c.quiet = true;
            defer c.quiet = false;
            return core.send(e, msg, wp, lp);
        },
        w.WM_GETTEXT, w.WM_GETTEXTLENGTH => {
            if (c.edit) |e| return core.send(e, msg, wp, lp);
            const t = if (c.items.sel < 0) "" else c.items.list.items[@intCast(c.items.sel)].text;
            return if (msg == w.WM_GETTEXT) wideOut(t, wp, lp) else wideLen(t);
        },
        else => return def(x, msg, wp, lp),
    }
    return 0;
}

// The field's colour: its edit's (as the parent colours it for the
// edit), else the combo box's own
fn editField(x: *Wnd, c: *Combo, t: *const Theme) u32 {
    const msg: UINT = if (x.enabled) WM_CTLCOLOREDIT else WM_CTLCOLORSTATIC;
    const asked = if (c.edit) |e| parentColors(e, msg).bg else null;
    return asked orelse parentColors(x, msg).bg orelse if (x.enabled) t.field else t.background;
}

// A drop-down combo box's height, whatever is asked (the height asked
// is its list's, as Windows'): its field's
pub fn placed(x: *Wnd, r: Rect) Rect {
    if (core.classProc(x) != &comboProc or simple(x)) return r;
    return .{ .left = r.left, .top = r.top, .right = r.right, .bottom = r.top + fieldH(x) };
}

fn paintCombo(x: *Wnd, c: *Combo) void {
    var d: Draw = undefined;
    if (!core.beginDraw(x, &d)) return;
    defer core.endDraw(&d);
    const t = core.themeOf(x);
    const s = d.s;
    const whole = x.clientRect();
    const f = core.fontOf(x, core.theme.text_weight) orelse return;
    const ink = if (x.enabled) t.text else t.text_dim;
    const line = s.line(1);
    // square, as Windows' (a line's frame):
    if (c.list != null) {
        // CBS_SIMPLE: the field alone (the list under it its own):
        d.canvas.fill(d.r(whole), t.background);
        const fr = Rect{ .left = whole.left, .top = whole.top, .right = whole.right, .bottom = whole.top + fieldH(x) };
        const field = editField(x, c, t);
        d.canvas.fill(d.r(fr), field);
        const focus_in = if (c.edit) |e| core.focus == e else false;
        d.canvas.frame(d.r(fr), line, if (focus_in) t.focus else edgeOn(t, field));
        return;
    }
    const cr = whole;
    const arrow_w = arrowW();
    const arrow_r = Rect{ .left = cr.right - arrow_w, .top = cr.top, .right = cr.right, .bottom = cr.bottom };
    if (c.edit) |e| {
        // a field in its edit's colours (the parent's WM_CTLCOLOREDIT
        // for the edit: Notepad3's coloured find field, no plain strip
        // at its start), the arrow a button at its end, its hover
        // filling the field's end inside the frame:
        const field = editField(x, c, t);
        d.canvas.fill(d.r(cr), field);
        const inner = Rect{ .left = arrow_r.left, .top = cr.top + line, .right = cr.right - line, .bottom = cr.bottom - line };
        if (c.dropped or c.hot) d.canvas.fill(d.r(inner), if (c.dropped) t.face_pressed else t.face_hover);
        d.canvas.frame(d.r(cr), line, if (core.focus == e or c.dropped) t.focus else edgeOn(t, field));
    } else {
        const face = if (!x.enabled) t.face else if (c.dropped) t.button_pressed else if (c.hot) t.button_hover else t.face;
        d.canvas.fill(d.r(cr), face);
        // always framed, as Windows' (a push button's edge), the
        // focus colour when focused, dropped or under the pointer:
        const lit = (focused(x) and (core.cues or c.dropped)) or (c.hot and x.enabled);
        d.canvas.frame(d.r(cr), line, if (lit) t.focus else edgeOn(t, face));
        const text_r = Rect{ .left = cr.left, .top = cr.top, .right = cr.right - arrow_w, .bottom = cr.bottom };
        if (c.items.sel >= 0) textMid(&d, f, cr, s.px(4), c.items.list.items[@intCast(c.items.sel)].text, ink, text_r);
    }
    chevron(&d, cr.right - @divFloor(arrow_w, 2) - s.px(2), cr.top + @divFloor(cr.height(), 2), ink);
}
