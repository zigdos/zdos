// TOOLBAR (ToolbarWindow32): a row of buttons with images (an image
// list's, or TB_ADDBITMAP's) and text below (TBSTYLE_LIST: beside),
// separators, check buttons and groups. A click sends WM_COMMAND with
// the button's command to the parent. Tooltips (TBSTYLE_TOOLTIPS):
// a tool per button, its text asked of the parent (TTN_GETDISPINFO,
// the command its id). Drop-down buttons (TBN_DROPDOWN). Not here yet:
// customizing, wrapping into rows.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../comctl.zig");
const images = @import("images.zig");
const w = zdos.win32;
const cc = core.cc;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;
const HANDLE = w.HANDLE;
const BOOL = w.BOOL;
const a = core.a;
const U = w.WM_USER;

const TB_ENABLEBUTTON = U + 1;
const TB_CHECKBUTTON = U + 2;
const TB_PRESSBUTTON = U + 3;
const TB_HIDEBUTTON = U + 4;
const TB_INDETERMINATE = U + 5;
const TB_ISBUTTONENABLED = U + 9;
const TB_ISBUTTONCHECKED = U + 10;
const TB_ISBUTTONPRESSED = U + 11;
const TB_ISBUTTONHIDDEN = U + 12;
const TB_SETSTATE = U + 17;
const TB_GETSTATE = U + 18;
const TB_ADDBITMAP = U + 19;
const TB_ADDBUTTONSA = U + 20;
const TB_INSERTBUTTONA = U + 21;
const TB_DELETEBUTTON = U + 22;
const TB_GETBUTTON = U + 23;
const TB_BUTTONCOUNT = U + 24;
const TB_COMMANDTOINDEX = U + 25;
const TB_ADDSTRINGA = U + 28;
const TB_GETITEMRECT = U + 29;
const TB_BUTTONSTRUCTSIZE = U + 30;
const TB_SETBUTTONSIZE = U + 31;
const TB_SETBITMAPSIZE = U + 32;
const TB_AUTOSIZE = U + 33;
const TB_GETTOOLTIPS = U + 35;
const TB_SETTOOLTIPS = U + 36;
const TB_SETPARENT = U + 37;
const TB_SETROWS = U + 39;
const TB_GETROWS = U + 40;
const TB_SETCMDID = U + 42;
const TB_GETBITMAP = U + 44;
const TB_SETINDENT = U + 47;
const TB_SETIMAGELIST = U + 48;
const TB_GETIMAGELIST = U + 49;
const TB_GETRECT = U + 51;
const TB_SETHOTIMAGELIST = U + 52;
const TB_GETHOTIMAGELIST = U + 53;
const TB_SETDISABLEDIMAGELIST = U + 54;
const TB_GETDISABLEDIMAGELIST = U + 55;
const TB_SETSTYLE = U + 56;
const TB_GETSTYLE = U + 57;
const TB_GETBUTTONSIZE = U + 58;
const TB_SETBUTTONWIDTH = U + 59;
const TB_SETMAXTEXTROWS = U + 60;
const TB_GETTEXTROWS = U + 61;
const TB_GETBUTTONINFOW = U + 63;
const TB_SETBUTTONINFOW = U + 64;
const TB_INSERTBUTTONW = U + 67;
const TB_ADDBUTTONSW = U + 68;
const TB_HITTEST = U + 69;
const TB_SETDRAWTEXTFLAGS = U + 70;
const TB_GETHOTITEM = U + 71;
const TB_SETHOTITEM = U + 72;
const TB_GETBUTTONTEXTW = U + 75;
const TB_ADDSTRINGW = U + 77;
const TB_GETMAXSIZE = U + 83;
const TB_SETEXTENDEDSTYLE = U + 84;
const TB_GETEXTENDEDSTYLE = U + 85;
const TB_GETPADDING = U + 86;
const TB_SETPADDING = U + 87;
const TB_GETIDEALSIZE = U + 99;
const TB_GETITEMDROPDOWNRECT = U + 103;
const CCM_SETVERSION = 0x2007;
const CCM_GETVERSION = 0x2008;
const CCM_SETUNICODEFORMAT = 0x2005;

const TBSTATE_CHECKED = 0x01;
const TBSTATE_PRESSED = 0x02;
const TBSTATE_ENABLED = 0x04;
const TBSTATE_HIDDEN = 0x08;
const BTNS_SEP = 0x01;
const BTNS_CHECK = 0x02;
const BTNS_GROUP = 0x04;
const BTNS_DROPDOWN = 0x08;
const BTNS_AUTOSIZE = 0x10;
const BTNS_SHOWTEXT = 0x40;
const BTNS_WHOLEDROPDOWN = 0x80;
const TBSTYLE_FLAT = 0x0800;
const TBSTYLE_LIST = 0x1000;
const TBSTYLE_EX_DRAWDDARROWS = 0x01;
const TBSTYLE_EX_MIXEDBUTTONS = 0x08;
const TBSTYLE_EX_HIDECLIPPEDBUTTONS = 0x10;
const TBN_DROPDOWN: i32 = -710;
const TBDDRET_TREATPRESSED = 2;
const CCS_TOP = 0x01;
const CCS_NORESIZE = 0x04;
const CCS_NOPARENTALIGN = 0x08;
const CCS_BOTTOM = 0x03;
const TBIF_IMAGE = 0x01;
const TBIF_TEXT = 0x02;
const TBIF_STATE = 0x04;
const TBIF_STYLE = 0x08;
const TBIF_LPARAM = 0x10;
const TBIF_COMMAND = 0x20;
const TBIF_SIZE = 0x40;
const TBIF_BYINDEX = 0x80000000;
const HINST_COMMCTRL: usize = std.math.maxInt(usize);
const I_IMAGENONE = -2;

// Windows' TBBUTTON: the reserved bytes are the alignment's
pub const TBBUTTON = extern struct {
    iBitmap: i32,
    idCommand: i32,
    fsState: u8,
    fsStyle: u8,
    dwData: usize,
    iString: isize,
};

const TBBUTTONINFOW = extern struct {
    cbSize: UINT,
    dwMask: u32,
    idCommand: i32,
    iImage: i32,
    fsState: u8,
    fsStyle: u8,
    cx: u16,
    lParam: usize,
    pszText: ?[*]u16,
    cchText: i32,
};

const NMTOOLBARW = extern struct {
    hdr: extern struct { hwndFrom: HWND, idFrom: usize, code: i32 },
    iItem: i32,
    tbButton: TBBUTTON,
    cchText: i32 = 0,
    pszText: usize = 0,
    rcButton: w.RECT,
};

const TBADDBITMAP = extern struct { hInst: HANDLE, nID: usize };

const Button = struct {
    image: i32,
    cmd: i32,
    state: u8,
    style: u8,
    data: usize,
    text: [80]u8 = undefined,
    text_len: usize = 0,
    cx: u16 = 0, // TBIF_SIZE's width, 0: from the contents
};

const Bar = struct {
    buttons: std.ArrayListUnmanaged(Button) = .empty,
    strings: std.ArrayListUnmanaged([]u8) = .empty,
    list: usize = 0, // the image list
    // TB_SETDISABLEDIMAGELIST's (none: the image half blended)
    disabled_list: usize = 0,
    hot_list: usize = 0,
    own: usize = 0, // TB_ADDBITMAP's, ours
    bmp_cx: i32 = 16,
    bmp_cy: i32 = 15,
    btn_cx: i32 = 0, // TB_SETBUTTONSIZE's, 0: from the contents
    btn_cy: i32 = 0,
    pad: ?[2]i32 = null, // TB_SETPADDING's
    stride: usize = @sizeOf(TBBUTTON),
    notify: HWND = 0, // TB_SETPARENT's
    ex: u32 = 0,
    rows: i32 = 1,
    text_rows: i32 = 1,
    hot: ?usize = null,
    down: ?usize = null,
    tracking: bool = false,
    indent: i32 = 0,
    tips: HWND = 0, // the tooltip (TBSTYLE_TOOLTIPS's, or TB_SETTOOLTIPS')
    own_tips: bool = false,
    tip_ids: std.ArrayListUnmanaged(usize) = .empty, // its tools: commands
};

const TBSTYLE_TOOLTIPS = 0x0100;
const TTM_ADDTOOLW = U + 50;
const TTM_DELTOOLW = U + 51;
const TTM_NEWTOOLRECTW = U + 52;
const TTN_FIRST: i32 = -520;
const TTN_GETDISPINFOW: i32 = TTN_FIRST - 10;
const TTN_GETDISPINFOA: i32 = TTN_FIRST;
const tip_class = std.unicode.utf8ToUtf16LeStringLiteral("tooltips_class32");

const TOOLINFOW = extern struct {
    cbSize: UINT,
    uFlags: UINT,
    hwnd: HWND,
    uId: usize,
    rect: w.RECT,
    hinst: w.HANDLE,
    lpszText: usize,
    lParam: LPARAM,
    lpReserved: usize,
};

// The tooltip's tools as the buttons are now: each's rectangle
fn syncTips(h: HWND, b: *Bar) void {
    if (b.tips == 0) return;
    var now: std.ArrayListUnmanaged(usize) = .empty;
    defer now.deinit(a);
    for (b.buttons.items, 0..) |btn, i| {
        if (btn.state & TBSTATE_HIDDEN != 0 or btn.style & BTNS_SEP != 0) continue;
        const id: usize = @as(u32, @bitCast(btn.cmd));
        now.append(a, id) catch return;
        var ti: TOOLINFOW = .{ .cbSize = @sizeOf(TOOLINFOW), .uFlags = 0x10, .hwnd = h, .uId = id, .rect = rectOf(h, b, i), .hinst = 0, .lpszText = std.math.maxInt(usize), .lParam = 0, .lpReserved = 0 };
        const had = std.mem.indexOfScalar(usize, b.tip_ids.items, id) != null;
        _ = core.user.SendMessageW(b.tips, if (had) TTM_NEWTOOLRECTW else TTM_ADDTOOLW, 0, @bitCast(@intFromPtr(&ti)));
    }
    for (b.tip_ids.items) |id| {
        if (std.mem.indexOfScalar(usize, now.items, id) != null) continue;
        var ti: TOOLINFOW = std.mem.zeroes(TOOLINFOW);
        ti.cbSize = @sizeOf(TOOLINFOW);
        ti.hwnd = h;
        ti.uId = id;
        _ = core.user.SendMessageW(b.tips, TTM_DELTOOLW, 0, @bitCast(@intFromPtr(&ti)));
    }
    b.tip_ids.clearRetainingCapacity();
    b.tip_ids.appendSlice(a, now.items) catch {};
}

pub fn register() void {
    core.register("ToolbarWindow32", proc);
}

fn barOf(h: HWND) ?*Bar {
    return core.state(Bar, h);
}

fn style(h: HWND) u32 {
    return @bitCast(core.user.GetWindowLongW(h, w.GWL_STYLE));
}

fn parentOf(h: HWND, b: *Bar) HWND {
    return if (b.notify != 0) b.notify else core.user.GetParent(h);
}

// SIZES

fn textOf(b: *const Button) []const u8 {
    return b.text[0..b.text_len];
}

fn showsText(h: HWND, b: *const Bar, btn: *const Button) bool {
    if (btn.text_len == 0 or b.text_rows == 0) return false;
    if (b.ex & TBSTYLE_EX_MIXEDBUTTONS != 0) return btn.style & BTNS_SHOWTEXT != 0;
    _ = h;
    return true;
}

fn textWidth(h: HWND, t: []const u8) i32 {
    if (t.len == 0) return 0;
    const dc = core.user.GetDC(h);
    defer _ = core.user.ReleaseDC(h, dc);
    _ = core.gdi.SelectObject(dc, core.gdi.GetStockObject(w.DEFAULT_GUI_FONT));
    var sz: w.SIZE = .{};
    _ = core.gdi.GetTextExtentPoint32A(dc, t.ptr, @intCast(t.len), &sz);
    return sz.cx;
}

fn textHeight(h: HWND) i32 {
    const dc = core.user.GetDC(h);
    defer _ = core.user.ReleaseDC(h, dc);
    _ = core.gdi.SelectObject(dc, core.gdi.GetStockObject(w.DEFAULT_GUI_FONT));
    var sz: w.SIZE = .{};
    _ = core.gdi.GetTextExtentPoint32A(dc, "Ag", 2, &sz);
    return sz.cy;
}

fn imageSize(b: *const Bar) [2]i32 {
    if (images.listOf(b.list)) |l| return .{ l.cx, l.cy };
    return .{ b.bmp_cx, b.bmp_cy };
}

// Around a button's image, both sides together: Windows' 7 x 6 pixels
// at every DPI
fn padding(b: *const Bar) [2]i32 {
    return b.pad orelse .{ 7, 6 };
}

// The arrow's part of a drop-down button, at its right
fn arrowWidth(h: HWND, b: *const Bar, btn: *const Button) i32 {
    if (btn.style & BTNS_SEP != 0) return 0;
    const split = btn.style & BTNS_DROPDOWN != 0 and b.ex & TBSTYLE_EX_DRAWDDARROWS != 0;
    return if (split or btn.style & BTNS_WHOLEDROPDOWN != 0) core.px(h, 17) else 0;
}

fn anyText(h: HWND, b: *const Bar) bool {
    for (b.buttons.items) |*btn| if (showsText(h, b, btn)) return true;
    return false;
}

fn buttonHeight(h: HWND, b: *const Bar) i32 {
    const img = imageSize(b);
    // TB_SETBUTTONSIZE's, never less than the image needs:
    const least = img[1] + padding(b)[1];
    if (b.btn_cy > 0) return @max(b.btn_cy, least);
    const pad = core.px(h, 6);
    if (!anyText(h, b)) return least;
    if (style(h) & TBSTYLE_LIST != 0) return @max(img[1], textHeight(h)) + pad * 2;
    return img[1] + textHeight(h) + pad * 2 + core.px(h, 2);
}

fn width(h: HWND, b: *const Bar, btn: *const Button) i32 {
    if (btn.style & BTNS_SEP != 0) return if (btn.image > 0) btn.image else 8;
    if (btn.cx != 0) return btn.cx;
    const img = imageSize(b);
    const pad = core.px(h, 6);
    const has_img = btn.image != I_IMAGENONE;
    const iw: i32 = if (has_img) img[0] else 0;
    var cw = iw + padding(b)[0];
    if (showsText(h, b, btn)) {
        const tw = textWidth(h, textOf(btn));
        cw = if (style(h) & TBSTYLE_LIST != 0) iw + (if (has_img) pad else 0) + tw + pad * 2 else @max(iw, tw) + pad * 2;
    }
    if (b.btn_cx > 0 and btn.style & BTNS_AUTOSIZE == 0) cw = @max(cw, b.btn_cx);
    return cw + arrowWidth(h, b, btn);
}

fn rectOf(h: HWND, b: *const Bar, i: usize) w.RECT {
    var x: i32 = b.indent;
    const bh = buttonHeight(h, b);
    for (b.buttons.items[0..i]) |*btn| {
        if (btn.state & TBSTATE_HIDDEN == 0) x += width(h, b, btn);
    }
    const btn = &b.buttons.items[i];
    const cw = if (btn.state & TBSTATE_HIDDEN != 0) 0 else width(h, b, btn);
    return w.RECT.xywh(x, 0, cw, bh);
}

// Not drawn and not clicked: hidden, or past the bar's end
// (TBSTYLE_EX_HIDECLIPPEDBUTTONS)
fn unseen(b: *const Bar, btn: *const Button, r: w.RECT, bar_width: i32) bool {
    if (btn.state & TBSTATE_HIDDEN != 0) return true;
    return b.ex & TBSTYLE_EX_HIDECLIPPEDBUTTONS != 0 and r.right > bar_width;
}

fn totalWidth(h: HWND, b: *const Bar) i32 {
    var x: i32 = b.indent;
    for (b.buttons.items) |*btn| if (btn.state & TBSTATE_HIDDEN == 0) {
        x += width(h, b, btn);
    };
    return x;
}

// Along the parent's top (CCS_BOTTOM: bottom) unless CCS_NORESIZE;
// CCS_NOPARENTALIGN: where it is, only its height set
fn autosize(h: HWND, b: *Bar) void {
    const s = style(h);
    if (s & CCS_NORESIZE != 0) return;
    const parent = core.user.GetParent(h);
    var pr: w.RECT = .{};
    _ = core.user.GetClientRect(parent, &pr);
    const bh = buttonHeight(h, b) + core.px(h, 2);
    if (s & CCS_NOPARENTALIGN != 0) {
        var r: w.RECT = .{};
        _ = core.user.GetWindowRect(h, &r);
        var p: w.POINT = .{ .x = r.left, .y = r.top };
        _ = core.user.ScreenToClient(parent, &p);
        _ = core.user.MoveWindow(h, p.x, p.y, pr.right, bh, 1);
        return;
    }
    const y = if (s & CCS_BOTTOM == CCS_BOTTOM) pr.bottom - bh else 0;
    _ = core.user.MoveWindow(h, 0, y, pr.right, bh, 1);
}

// BUTTONS

fn setText(btn: *Button, t: []const u8) void {
    var n = @min(t.len, btn.text.len);
    // whole UTF-8 sequences only:
    while (n > 0 and n < t.len and t[n] & 0xC0 == 0x80) n -= 1;
    @memcpy(btn.text[0..n], t[0..n]);
    btn.text_len = n;
}

// iString: an index of TB_ADDSTRING's, a string (W or A), or -1
fn stringOf(b: *Bar, s: isize, ansi: bool, out: *Button) void {
    out.text_len = 0;
    if (s == -1) return;
    const u: usize = @bitCast(s);
    if (u < 0x10000) {
        if (u < b.strings.items.len) setText(out, b.strings.items[u]);
        return;
    }
    if (ansi) {
        setText(out, std.mem.span(@as([*:0]const u8, @ptrFromInt(u))));
    } else {
        var buf: [240]u8 = undefined;
        setText(out, w.fromWide(@ptrFromInt(u), -1, &buf));
    }
}

fn insert(h: HWND, b: *Bar, at: usize, p: usize, n: usize, ansi: bool) bool {
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const tb: *align(1) const TBBUTTON = @ptrFromInt(p + i * b.stride);
        var btn: Button = .{ .image = tb.iBitmap, .cmd = tb.idCommand, .state = tb.fsState, .style = tb.fsStyle, .data = if (b.stride >= @sizeOf(TBBUTTON)) tb.dwData else 0 };
        if (b.stride >= @sizeOf(TBBUTTON)) stringOf(b, tb.iString, ansi, &btn);
        b.buttons.insert(a, @min(at + i, b.buttons.items.len), btn) catch return false;
    }
    autosize(h, b);
    _ = core.user.InvalidateRect(h, null, 1);
    return true;
}

fn indexOf(b: *const Bar, cmd: usize) ?usize {
    const c: i32 = @truncate(@as(isize, @bitCast(cmd)));
    for (b.buttons.items, 0..) |btn, i| if (btn.cmd == c) return i;
    return null;
}

fn setState(h: HWND, b: *Bar, cmd: WPARAM, bit: u8, on: bool) LRESULT {
    const i = indexOf(b, cmd) orelse return 0;
    const btn = &b.buttons.items[i];
    if (on) btn.state |= bit else btn.state &= ~bit;
    if (bit == TBSTATE_HIDDEN) autosize(h, b);
    _ = core.user.InvalidateRect(h, null, 1);
    return 1;
}

// TB_ADDBITMAP: the program's bitmap (images of the bitmap size,
// light gray transparent), or COMCTL's standard ones: blank but the
// parent folder's arrow
fn addBitmap(h: HWND, b: *Bar, n: usize, ab: *const TBADDBITMAP) LRESULT {
    if (b.own == 0) {
        b.own = images.ImageList_Create(b.bmp_cx, b.bmp_cy, 0x21, 16, 16);
        if (b.list == 0) b.list = b.own;
    }
    const l = images.listOf(b.own) orelse return -1;
    const first: i32 = @intCast(l.count);
    if (ab.hInst == HINST_COMMCTRL) {
        const count: usize = switch (ab.nID) {
            0, 1 => 15, // IDB_STD_*
            4, 5 => 13, // IDB_VIEW_*
            8, 9 => 5, // IDB_HIST_*
            else => 0,
        };
        _ = images.ImageList_SetImageCount(b.own, @intCast(l.count + count));
        if (ab.nID == 4 or ab.nID == 5) upArrow(l, @intCast(first + 8));
        return first;
    }
    const hbm: HANDLE = if (ab.hInst == 0) ab.nID else core.user.LoadBitmapW(ab.hInst, ab.nID);
    if (hbm == 0) return -1;
    defer if (ab.hInst != 0) {
        _ = core.gdi.DeleteObject(hbm);
    };
    // or the button face's, light gray mapped (LR_LOADMAP3DCOLORS):
    const face = core.gdi.zdos_gdi_sys_color(w.COLOR_BTNFACE);
    const mapped = if (images.topLeft(hbm)) |c| c == w.rgb(face) else false;
    const at = images.ImageList_AddMasked(b.own, hbm, if (mapped) face else 0xC0C0C0);
    _ = n;
    _ = h;
    return at;
}

// VIEW_PARENTFOLDER: an arrow up, in the text color
fn upArrow(l: *images.List, i: usize) void {
    const cx: usize = @intCast(l.cx);
    const cy: usize = @intCast(l.cy);
    const base = i * cx * cy;
    const color = w.rgb(core.gdi.zdos_gdi_sys_color(w.COLOR_BTNTEXT));
    const mid = cx / 2;
    for (0..cy) |y| for (0..cx) |x| {
        const head = y >= 2 and y < 2 + mid and x + y + 1 >= mid + 2 and x <= mid + y - 2 and (x + y == mid + 1 or x + y == mid + 2 or x == mid + y - 2 or x == mid + y - 3);
        const shaft = y >= 3 and y + 2 < cy and (x == mid or x + 1 == mid);
        const on = head or shaft;
        // opaque: the list's pixels are drawn by their alpha:
        l.image.bits[base + y * cx + x] = if (on) color | 0xFF000000 else 0;
        l.mask.bits[base + y * cx + x] = if (on) 0 else 0xFFFFFF;
    };
}

// PAINTING

// CUSTOM DRAW (NM_CUSTOMDRAW to the parent): after the background, then
// for each button if asked; its colors used with TBCDRF_USECDCOLORS,
// its background left with TBCDRF_NOBACKGROUND (programs' dark modes)
pub const NMCUSTOMDRAW = extern struct {
    hwndFrom: HWND,
    idFrom: usize,
    code: i32,
    // after a whole NMHDR (its end padded in 64 bits):
    dwDrawStage: u32 align(@alignOf(usize)),
    hdc: w.HDC,
    rc: w.RECT,
    dwItemSpec: usize,
    uItemState: u32,
    lItemlParam: isize,
};

comptime {
    std.debug.assert(@offsetOf(NMCUSTOMDRAW, "dwDrawStage") == 3 * @sizeOf(usize));
    std.debug.assert(@offsetOf(NMCUSTOMDRAW, "hdc") == 4 * @sizeOf(usize));
}

const NMTBCUSTOMDRAW = extern struct {
    nmcd: NMCUSTOMDRAW,
    hbrMonoDither: w.HANDLE = 0,
    hbrLines: w.HANDLE = 0,
    hpenLines: w.HANDLE = 0,
    clrText: u32 = 0,
    clrMark: u32 = 0,
    clrTextHighlight: u32 = 0,
    clrBtnFace: u32 = 0,
    clrBtnHighlight: u32 = 0,
    clrHighlightHotTrack: u32 = 0,
    rcText: w.RECT = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 },
    nStringBkMode: i32 = 0,
    nHLStringBkMode: i32 = 0,
    iListGap: i32 = 0,
};

pub const NM_CUSTOMDRAW: i32 = -12;
pub const CDDS_PREPAINT = 0x1;
pub const CDDS_ITEMPREPAINT = 0x10001;
pub const CDRF_SKIPDEFAULT = 0x4;
pub const CDRF_NOTIFYITEMDRAW = 0x20;
const CDIS_SELECTED = 0x1;
const CDIS_DISABLED = 0x4;
const CDIS_CHECKED = 0x8;
const CDIS_HOT = 0x40;
const TBCDRF_NOBACKGROUND = 0x400000;
const TBCDRF_USECDCOLORS = 0x800000;

fn customDraw(h: HWND, b: *Bar, cd: *NMCUSTOMDRAW) LRESULT {
    cd.hwndFrom = h;
    cd.idFrom = @intCast(@as(u32, @bitCast(core.user.GetDlgCtrlID(h))));
    cd.code = NM_CUSTOMDRAW;
    return core.user.SendMessageW(parentOf(h, b), w.WM_NOTIFY, cd.idFrom, @bitCast(@intFromPtr(cd)));
}

fn paint(h: HWND, b: *Bar) void {
    var ps: w.PAINTSTRUCT = undefined;
    const dc = core.user.BeginPaint(h, &ps);
    defer _ = core.user.EndPaint(h, &ps);
    var r: w.RECT = undefined;
    _ = core.user.GetClientRect(h, &r);
    // the window's look (a program's dark mode, else the system's):
    const t = core.themeOf(h);
    core.fill(dc, r, w.colorref(t.panel));
    var pre: NMCUSTOMDRAW = .{ .hwndFrom = h, .idFrom = 0, .code = 0, .dwDrawStage = CDDS_PREPAINT, .hdc = dc, .rc = r, .dwItemSpec = 0, .uItemState = 0, .lItemlParam = 0 };
    const asked = customDraw(h, b, &pre);
    if (asked & CDRF_SKIPDEFAULT != 0) return;
    _ = core.gdi.SelectObject(dc, core.gdi.GetStockObject(w.DEFAULT_GUI_FONT));
    _ = core.gdi.SetBkMode(dc, w.TRANSPARENT);
    const img = imageSize(b);
    const pad = core.px(h, 6);
    const list_style = style(h) & TBSTYLE_LIST != 0;
    for (b.buttons.items, 0..) |*btn, i| {
        const br = rectOf(h, b, i);
        if (unseen(b, btn, br, r.right)) continue;
        if (btn.style & BTNS_SEP != 0) {
            // nearly as high as the buttons:
            const x = br.left + @divTrunc(br.width() - core.line(h, 1), 2);
            core.fill(dc, .{ .left = x, .top = br.top + 2, .right = x + core.line(h, 1), .bottom = br.bottom - 2 }, w.colorref(t.border));
            continue;
        }
        const enabled = btn.state & TBSTATE_ENABLED != 0;
        var pressed = b.down == i and b.hot == i;
        var checked = btn.state & (TBSTATE_CHECKED | TBSTATE_PRESSED) != 0;
        var hot_now = b.hot == i;
        // the parent's say on this button (it may draw its face itself):
        var item: NMTBCUSTOMDRAW = .{ .nmcd = .{ .hwndFrom = h, .idFrom = 0, .code = 0, .dwDrawStage = CDDS_ITEMPREPAINT, .hdc = dc, .rc = br, .dwItemSpec = @intCast(@as(u32, @bitCast(btn.cmd))), .uItemState = (if (pressed) @as(u32, CDIS_SELECTED) else 0) | (if (!enabled) @as(u32, CDIS_DISABLED) else 0) | (if (checked) @as(u32, CDIS_CHECKED) else 0) | (if (hot_now and enabled) @as(u32, CDIS_HOT) else 0), .lItemlParam = @bitCast(btn.data) }, .clrText = w.colorref(t.text) };
        var item_r: LRESULT = 0;
        if (asked & CDRF_NOTIFYITEMDRAW != 0) {
            item_r = customDraw(h, b, &item.nmcd);
            if (item_r & CDRF_SKIPDEFAULT != 0) continue;
            pressed = item.nmcd.uItemState & CDIS_SELECTED != 0;
            checked = item.nmcd.uItemState & CDIS_CHECKED != 0;
            hot_now = item.nmcd.uItemState & CDIS_HOT != 0;
        }
        const own_colors = item_r & TBCDRF_USECDCOLORS != 0;
        if (enabled and item_r & TBCDRF_NOBACKGROUND == 0 and (pressed or checked or hot_now)) {
            const rad = core.px(h, 4);
            const on = pressed or checked;
            // a tint of the selection's color, framed, so images stay
            // readable on it:
            const pen = core.gdi.CreatePen(0, core.line(h, 1), w.colorref(if (on) core.mix(t.selection, t.panel, 160) else t.border));
            const old_pen = core.gdi.SelectObject(dc, pen);
            _ = core.gdi.SelectObject(dc, core.gdi.GetStockObject(w.DC_BRUSH));
            _ = core.gdi.SetDCBrushColor(dc, w.colorref(if (pressed) core.mix(t.selection, t.panel, 110) else if (checked) core.mix(t.selection, t.panel, 70) else t.face));
            _ = core.gdi.RoundRect(dc, br.left, br.top, br.right, br.bottom, rad, rad);
            _ = core.gdi.SelectObject(dc, old_pen);
            _ = core.gdi.DeleteObject(pen);
        }
        const shows = showsText(h, b, btn);
        const arrow = arrowWidth(h, b, btn);
        if (arrow > 0) {
            // a triangle down:
            const rows = core.px(h, 4);
            const mid = br.right - @divTrunc(arrow, 2);
            const top = br.top + @divTrunc(br.height() - rows, 2);
            var k: i32 = 0;
            while (k < rows) : (k += 1) core.fill(dc, .{ .left = mid - (rows - 1 - k), .top = top + k, .right = mid + (rows - k), .bottom = top + k + 1 }, if (own_colors and enabled) item.clrText else w.colorref(if (enabled) t.text else t.text_dim));
        }
        var ix = br.left + @divTrunc(br.width() - arrow - img[0], 2);
        var iy = br.top + pad;
        if (list_style) {
            ix = br.left + pad;
            iy = br.top + @divTrunc(br.height() - img[1], 2);
        } else if (!shows) {
            iy = br.top + @divTrunc(br.height() - img[1], 2);
        }
        if (btn.image >= 0) {
            const hot = b.hot == i and enabled;
            if (!enabled and b.disabled_list != 0) {
                _ = images.ImageList_Draw(b.disabled_list, btn.image, dc, ix, iy, 0);
            } else if (hot and b.hot_list != 0) {
                _ = images.ImageList_Draw(b.hot_list, btn.image, dc, ix, iy, 0);
            } else _ = images.ImageList_Draw(b.list, btn.image, dc, ix, iy, if (enabled) 0 else 0x4); // ILD_BLEND50
        }
        if (shows) {
            _ = core.gdi.SetTextColor(dc, if (own_colors and enabled) item.clrText else w.colorref(if (enabled) t.text else t.text_dim));
            var tr = if (list_style)
                w.RECT{ .left = ix + (if (btn.image != I_IMAGENONE) img[0] + pad else 0), .top = br.top, .right = br.right - arrow - pad, .bottom = br.bottom }
            else
                w.RECT{ .left = br.left + core.px(h, 2), .top = iy + img[1] + core.px(h, 2), .right = br.right - arrow - core.px(h, 2), .bottom = br.bottom };
            const flags: UINT = if (list_style) w.DT_SINGLELINE | w.DT_VCENTER | w.DT_NOPREFIX else w.DT_SINGLELINE | w.DT_CENTER | w.DT_NOPREFIX;
            _ = core.gdi.zdos_gdi_draw_text_a(dc, &btn.text, @intCast(btn.text_len), &tr, flags);
        }
    }
}

// THE MOUSE

fn hit(h: HWND, b: *Bar, lp: LPARAM) ?usize {
    const x: i32 = @as(i16, @truncate(lp));
    const y: i32 = @as(i16, @truncate(lp >> 16));
    var bar: w.RECT = .{};
    _ = core.user.GetClientRect(h, &bar);
    for (b.buttons.items, 0..) |*btn, i| {
        if (btn.style & BTNS_SEP != 0) continue;
        const r = rectOf(h, b, i);
        if (!unseen(b, btn, r, bar.right) and r.contains(x, y)) return i;
    }
    return null;
}

fn setHot(h: HWND, b: *Bar, i: ?usize) void {
    if (b.hot == i) return;
    b.hot = i;
    _ = core.user.InvalidateRect(h, null, 0);
}

// A click's end: a check button flips (a group's: on, the others off),
// then the parent hears of it
fn clicked(h: HWND, b: *Bar, i: usize) void {
    const btn = &b.buttons.items[i];
    if (btn.style & BTNS_CHECK != 0) {
        if (btn.style & BTNS_GROUP != 0) {
            var s = i;
            while (s > 0 and b.buttons.items[s - 1].style & BTNS_GROUP != 0) s -= 1;
            var e = i;
            while (e + 1 < b.buttons.items.len and b.buttons.items[e + 1].style & BTNS_GROUP != 0) e += 1;
            for (b.buttons.items[s .. e + 1]) |*o| o.state &= ~@as(u8, TBSTATE_CHECKED);
            btn.state |= TBSTATE_CHECKED;
        } else btn.state ^= TBSTATE_CHECKED;
    }
    const cmd: usize = @as(u32, @bitCast(btn.cmd)) & 0xFFFF;
    _ = core.user.SendMessageW(parentOf(h, b), w.WM_COMMAND, cmd, @bitCast(h));
}

// A press on a drop-down button: on its arrow, or anywhere without one
// apart (TBSTYLE_EX_DRAWDDARROWS); the parent shows the menu. False:
// a plain press
fn dropped(h: HWND, b: *Bar, i: usize, lp: LPARAM) bool {
    const btn = &b.buttons.items[i];
    const whole = btn.style & BTNS_WHOLEDROPDOWN != 0;
    if (!whole and btn.style & BTNS_DROPDOWN == 0) return false;
    const r = rectOf(h, b, i);
    const x: i32 = @as(i16, @truncate(lp));
    const split = !whole and b.ex & TBSTYLE_EX_DRAWDDARROWS != 0;
    if (split and x < r.right - arrowWidth(h, b, btn)) return false;
    const id: usize = @as(u32, @bitCast(core.user.GetDlgCtrlID(h)));
    var nm: NMTOOLBARW = .{
        .hdr = .{ .hwndFrom = h, .idFrom = id, .code = TBN_DROPDOWN },
        .iItem = btn.cmd,
        .tbButton = .{ .iBitmap = btn.image, .idCommand = btn.cmd, .fsState = btn.state, .fsStyle = btn.style, .dwData = btn.data, .iString = -1 },
        .rcButton = r,
    };
    return core.user.SendMessageW(parentOf(h, b), w.WM_NOTIFY, id, @bitCast(@intFromPtr(&nm))) != TBDDRET_TREATPRESSED;
}

// A 32-bit value as an LRESULT, its bits kept
fn lr(v: u32) LRESULT {
    return @bitCast(@as(usize, v));
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    if (msg == w.WM_NCCREATE) return core.make(Bar, h);
    const b = barOf(h) orelse return core.user.DefWindowProcW(h, msg, wp, lp);
    switch (msg) {
        w.WM_NCDESTROY => {
            if (b.own_tips and b.tips != 0) _ = core.user.DestroyWindow(b.tips);
            b.tip_ids.deinit(a);
            b.buttons.deinit(a);
            for (b.strings.items) |s| a.free(s);
            b.strings.deinit(a);
            if (b.own != 0) _ = images.ImageList_Destroy(b.own);
            core.drop(Bar, h);
            return 0;
        },
        w.WM_CREATE => {
            if (style(h) & TBSTYLE_TOOLTIPS != 0) {
                b.tips = core.user.CreateWindowExW(0x8, @intFromPtr(tip_class), null, 0x80000000 | 0x1, 0, 0, 0, 0, h, 0, 0, 0); // WS_EX_TOPMOST, WS_POPUP | TTS_ALWAYSTIP
                b.own_tips = b.tips != 0;
            }
            autosize(h, b);
        },
        // the tooltip's question: the parent answers (by the command):
        w.WM_NOTIFY => if (lp != 0) {
            const nm: *const extern struct { from: HWND, id: usize, code: i32 } = @ptrFromInt(@as(usize, @bitCast(lp)));
            if (nm.from == b.tips and (nm.code == TTN_GETDISPINFOW or nm.code == TTN_GETDISPINFOA))
                return core.user.SendMessageW(parentOf(h, b), w.WM_NOTIFY, wp, lp);
            return 0;
        },
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => {
            paint(h, b);
            syncTips(h, b);
        },
        w.WM_MOUSEMOVE => {
            if (!b.tracking) {
                var t: w.TRACKMOUSEEVENT = .{ .cbSize = @sizeOf(w.TRACKMOUSEEVENT), .dwFlags = w.TME_LEAVE, .hwndTrack = h, .dwHoverTime = 0 };
                _ = core.user.TrackMouseEvent(&t);
                b.tracking = true;
            }
            const i = hit(h, b, lp);
            setHot(h, b, if (i) |n| (if (b.buttons.items[n].state & TBSTATE_ENABLED != 0) n else null) else null);
        },
        w.WM_MOUSELEAVE => {
            b.tracking = false;
            if (b.down == null) setHot(h, b, null);
        },
        w.WM_LBUTTONDOWN, w.WM_LBUTTONDBLCLK => {
            const i = hit(h, b, lp) orelse return 0;
            if (b.buttons.items[i].state & TBSTATE_ENABLED == 0) return 0;
            if (dropped(h, b, i, lp)) {
                // the parent may have closed the bar meanwhile:
                if (barOf(h) == b) setHot(h, b, null);
                return 0;
            }
            b.down = i;
            b.hot = i;
            _ = core.user.SetCapture(h);
            _ = core.user.InvalidateRect(h, null, 0);
        },
        w.WM_LBUTTONUP => {
            const d = b.down orelse return 0;
            b.down = null;
            _ = core.user.ReleaseCapture();
            const i = hit(h, b, lp);
            _ = core.user.InvalidateRect(h, null, 0);
            if (i == d) clicked(h, b, d);
        },
        TB_BUTTONSTRUCTSIZE => b.stride = if (wp >= 20) wp else @sizeOf(TBBUTTON),
        TB_ADDBITMAP => return if (lp != 0) addBitmap(h, b, wp, @ptrFromInt(@as(usize, @bitCast(lp)))) else -1,
        TB_ADDBUTTONSW, TB_ADDBUTTONSA => return @intFromBool(lp != 0 and insert(h, b, b.buttons.items.len, @bitCast(lp), wp, msg == TB_ADDBUTTONSA)),
        TB_INSERTBUTTONW, TB_INSERTBUTTONA => {
            const at: usize = if (@as(isize, @bitCast(wp)) < 0) b.buttons.items.len else wp;
            return @intFromBool(lp != 0 and insert(h, b, at, @bitCast(lp), 1, msg == TB_INSERTBUTTONA));
        },
        TB_DELETEBUTTON => {
            if (wp >= b.buttons.items.len) return 0;
            _ = b.buttons.orderedRemove(wp);
            b.hot = null;
            b.down = null;
            autosize(h, b);
            _ = core.user.InvalidateRect(h, null, 1);
            return 1;
        },
        TB_BUTTONCOUNT => return @intCast(b.buttons.items.len),
        TB_GETBUTTON => {
            if (wp >= b.buttons.items.len or lp == 0) return 0;
            const btn = &b.buttons.items[wp];
            const out: *align(1) TBBUTTON = @ptrFromInt(@as(usize, @bitCast(lp)));
            out.* = .{ .iBitmap = btn.image, .idCommand = btn.cmd, .fsState = btn.state, .fsStyle = btn.style, .dwData = btn.data, .iString = -1 };
            return 1;
        },
        TB_COMMANDTOINDEX => return if (indexOf(b, wp)) |i| @intCast(i) else -1,
        TB_ENABLEBUTTON => return setState(h, b, wp, TBSTATE_ENABLED, lp & 0xFFFF != 0),
        TB_CHECKBUTTON => return setState(h, b, wp, TBSTATE_CHECKED, lp & 0xFFFF != 0),
        TB_PRESSBUTTON => return setState(h, b, wp, TBSTATE_PRESSED, lp & 0xFFFF != 0),
        TB_HIDEBUTTON => return setState(h, b, wp, TBSTATE_HIDDEN, lp & 0xFFFF != 0),
        TB_INDETERMINATE => return 1,
        TB_ISBUTTONENABLED, TB_ISBUTTONCHECKED, TB_ISBUTTONPRESSED, TB_ISBUTTONHIDDEN => {
            const i = indexOf(b, wp) orelse return 0;
            const bit: u8 = switch (msg) {
                TB_ISBUTTONENABLED => TBSTATE_ENABLED,
                TB_ISBUTTONCHECKED => TBSTATE_CHECKED,
                TB_ISBUTTONPRESSED => TBSTATE_PRESSED,
                else => TBSTATE_HIDDEN,
            };
            return @intFromBool(b.buttons.items[i].state & bit != 0);
        },
        TB_SETSTATE => {
            const i = indexOf(b, wp) orelse return 0;
            b.buttons.items[i].state = @truncate(@as(usize, @bitCast(lp)));
            autosize(h, b);
            _ = core.user.InvalidateRect(h, null, 1);
            return 1;
        },
        TB_GETSTATE => return if (indexOf(b, wp)) |i| b.buttons.items[i].state else -1,
        TB_ADDSTRINGW, TB_ADDSTRINGA => {
            // 0-ended strings, the last one followed by another 0 (a
            // resource string, wParam an instance: not here):
            if (wp != 0 or lp == 0) return -1;
            const first: LRESULT = @intCast(b.strings.items.len);
            const base: usize = @bitCast(lp);
            if (msg == TB_ADDSTRINGA) {
                var p: [*]const u8 = @ptrFromInt(base);
                while (p[0] != 0) {
                    const s = std.mem.span(@as([*:0]const u8, @ptrCast(p)));
                    b.strings.append(a, a.dupe(u8, s) catch return -1) catch return -1;
                    p += s.len + 1;
                }
            } else {
                var p: [*]const u16 = @ptrFromInt(base);
                while (p[0] != 0) {
                    const s = std.mem.span(@as([*:0]const u16, @ptrCast(p)));
                    var buf: [480]u8 = undefined;
                    b.strings.append(a, a.dupe(u8, w.fromWide(@ptrCast(p), @intCast(s.len), &buf)) catch return -1) catch return -1;
                    p += s.len + 1;
                }
            }
            return first;
        },
        TB_GETITEMRECT => {
            if (wp >= b.buttons.items.len or lp == 0) return 0;
            @as(*w.RECT, @ptrFromInt(@as(usize, @bitCast(lp)))).* = rectOf(h, b, wp);
            return 1;
        },
        TB_GETITEMDROPDOWNRECT => {
            if (wp >= b.buttons.items.len or lp == 0) return 0;
            var r = rectOf(h, b, wp);
            r.left = r.right - arrowWidth(h, b, &b.buttons.items[wp]);
            @as(*w.RECT, @ptrFromInt(@as(usize, @bitCast(lp)))).* = r;
            return 1;
        },
        TB_GETRECT => {
            const i = indexOf(b, wp) orelse return 0;
            if (lp != 0) @as(*w.RECT, @ptrFromInt(@as(usize, @bitCast(lp)))).* = rectOf(h, b, i);
            return 1;
        },
        TB_SETBUTTONSIZE => {
            b.btn_cx = @intCast(lp & 0xFFFF);
            b.btn_cy = @intCast((lp >> 16) & 0xFFFF);
            return 1;
        },
        TB_SETBUTTONWIDTH => {
            b.btn_cx = @intCast(lp & 0xFFFF);
            return 1;
        },
        TB_GETBUTTONSIZE => {
            const bw: i32 = if (b.buttons.items.len > 0) width(h, b, &b.buttons.items[0]) else imageSize(b)[0] + padding(b)[0];
            return w.makelparam(bw, buttonHeight(h, b));
        },
        TB_SETBITMAPSIZE => {
            b.bmp_cx = @intCast(lp & 0xFFFF);
            b.bmp_cy = @intCast((lp >> 16) & 0xFFFF);
            return 1;
        },
        TB_AUTOSIZE => autosize(h, b),
        TB_GETMAXSIZE, TB_GETIDEALSIZE => {
            if (lp == 0) return 0;
            const sz: *w.SIZE = @ptrFromInt(@as(usize, @bitCast(lp)));
            if (msg == TB_GETIDEALSIZE) {
                if (wp != 0) sz.cy = buttonHeight(h, b) else sz.cx = totalWidth(h, b);
            } else sz.* = .{ .cx = totalWidth(h, b), .cy = buttonHeight(h, b) };
            return 1;
        },
        TB_SETIMAGELIST => {
            const old = b.list;
            b.list = @bitCast(lp);
            autosize(h, b);
            _ = core.user.InvalidateRect(h, null, 1);
            return @bitCast(old);
        },
        TB_GETIMAGELIST => return @bitCast(b.list),
        TB_SETDISABLEDIMAGELIST => {
            const old = b.disabled_list;
            b.disabled_list = @bitCast(lp);
            _ = core.user.InvalidateRect(h, null, 0);
            return @bitCast(old);
        },
        TB_SETHOTIMAGELIST => {
            const old = b.hot_list;
            b.hot_list = @bitCast(lp);
            return @bitCast(old);
        },
        TB_GETDISABLEDIMAGELIST => return @bitCast(b.disabled_list),
        TB_GETHOTIMAGELIST => return @bitCast(b.hot_list),
        TB_SETPARENT => {
            const old = parentOf(h, b);
            b.notify = wp;
            return @bitCast(old);
        },
        TB_SETEXTENDEDSTYLE => {
            const old = b.ex;
            b.ex = @truncate(@as(usize, @bitCast(lp)));
            _ = core.user.InvalidateRect(h, null, 1);
            return lr(old);
        },
        TB_GETEXTENDEDSTYLE => return lr(b.ex),
        TB_SETSTYLE => _ = core.user.SetWindowLongW(h, w.GWL_STYLE, @bitCast(@as(u32, @truncate(@as(usize, @bitCast(lp)))))),
        TB_GETSTYLE => return lr(style(h)),
        TB_SETMAXTEXTROWS => {
            b.text_rows = @intCast(@min(wp, 2));
            return 1;
        },
        TB_GETTEXTROWS => return b.text_rows,
        TB_SETROWS => b.rows = @intCast(@max(1, wp & 0xFFFF)),
        TB_GETROWS => return b.rows,
        TB_GETHOTITEM => return if (b.hot) |i| @intCast(i) else -1,
        TB_SETHOTITEM => {
            const old: LRESULT = if (b.hot) |i| @intCast(i) else -1;
            setHot(h, b, if (@as(isize, @bitCast(wp)) < 0 or wp >= b.buttons.items.len) null else wp);
            return old;
        },
        TB_SETINDENT => {
            b.indent = @intCast(wp);
            return 1;
        },
        TB_SETCMDID => {
            if (wp >= b.buttons.items.len) return 0;
            b.buttons.items[wp].cmd = @truncate(@as(isize, @bitCast(lp)));
            return 1;
        },
        TB_GETBITMAP => return if (indexOf(b, wp)) |i| b.buttons.items[i].image else 0,
        TB_GETBUTTONTEXTW => {
            const i = indexOf(b, wp) orelse return -1;
            const t = textOf(&b.buttons.items[i]);
            var wide: [100]u16 = undefined;
            const n = w.toWide(t, &wide);
            if (lp != 0) {
                const out: [*]u16 = @ptrFromInt(@as(usize, @bitCast(lp)));
                @memcpy(out[0 .. n + 1], wide[0 .. n + 1]);
            }
            return @intCast(n);
        },
        TB_GETBUTTONINFOW, TB_SETBUTTONINFOW => {
            if (lp == 0) return -1;
            const bi: *TBBUTTONINFOW = @ptrFromInt(@as(usize, @bitCast(lp)));
            const i = if (bi.dwMask & TBIF_BYINDEX != 0) (if (wp < b.buttons.items.len) wp else return -1) else indexOf(b, wp) orelse return -1;
            const btn = &b.buttons.items[i];
            if (msg == TB_GETBUTTONINFOW) {
                if (bi.dwMask & TBIF_COMMAND != 0) bi.idCommand = btn.cmd;
                if (bi.dwMask & TBIF_IMAGE != 0) bi.iImage = btn.image;
                if (bi.dwMask & TBIF_STATE != 0) bi.fsState = btn.state;
                if (bi.dwMask & TBIF_STYLE != 0) bi.fsStyle = btn.style;
                if (bi.dwMask & TBIF_LPARAM != 0) bi.lParam = btn.data;
                if (bi.dwMask & TBIF_SIZE != 0) bi.cx = @intCast(width(h, b, btn));
                if (bi.dwMask & TBIF_TEXT != 0) if (bi.pszText) |out| if (bi.cchText > 0) {
                    var wide: [100]u16 = undefined;
                    const n = @min(w.toWide(textOf(btn), &wide), @as(usize, @intCast(bi.cchText - 1)));
                    @memcpy(out[0..n], wide[0..n]);
                    out[n] = 0;
                };
                return @intCast(i);
            }
            if (bi.dwMask & TBIF_COMMAND != 0) btn.cmd = bi.idCommand;
            if (bi.dwMask & TBIF_IMAGE != 0) btn.image = bi.iImage;
            if (bi.dwMask & TBIF_STATE != 0) btn.state = bi.fsState;
            if (bi.dwMask & TBIF_STYLE != 0) btn.style = bi.fsStyle;
            if (bi.dwMask & TBIF_LPARAM != 0) btn.data = bi.lParam;
            if (bi.dwMask & TBIF_SIZE != 0) btn.cx = bi.cx;
            if (bi.dwMask & TBIF_TEXT != 0) {
                var buf: [240]u8 = undefined;
                setText(btn, if (bi.pszText) |p| w.fromWide(@ptrCast(p), -1, &buf) else "");
            }
            autosize(h, b);
            _ = core.user.InvalidateRect(h, null, 1);
            return 1;
        },
        TB_HITTEST => {
            if (lp == 0) return -1;
            const p: *const w.POINT = @ptrFromInt(@as(usize, @bitCast(lp)));
            return if (hit(h, b, w.makelparam(p.x, p.y))) |i| @intCast(i) else -1;
        },
        TB_GETTOOLTIPS => return @bitCast(b.tips),
        TB_SETTOOLTIPS => {
            if (b.own_tips and b.tips != 0 and b.tips != wp) _ = core.user.DestroyWindow(b.tips);
            b.tips = wp;
            b.own_tips = false;
            b.tip_ids.clearRetainingCapacity();
            syncTips(h, b);
            return 0;
        },
        TB_SETDRAWTEXTFLAGS => return 0,
        TB_GETPADDING => return w.makelparam(padding(b)[0], padding(b)[1]),
        TB_SETPADDING => {
            const old = padding(b);
            b.pad = .{ @intCast(lp & 0xFFFF), @intCast((lp >> 16) & 0xFFFF) };
            _ = core.user.InvalidateRect(h, null, 1);
            return w.makelparam(old[0], old[1]);
        },
        CCM_SETVERSION, CCM_GETVERSION => return 6,
        CCM_SETUNICODEFORMAT => return 1,
        else => return core.user.DefWindowProcW(h, msg, wp, lp),
    }
    return 0;
}

// The window, its bitmap and buttons in one call
pub fn CreateToolbarEx(parent: HWND, st: u32, id: UINT, nbitmaps: i32, inst: HANDLE, bmp: usize, buttons: ?*const anyopaque, n: i32, dx_button: i32, dy_button: i32, dx_bitmap: i32, dy_bitmap: i32, size: UINT) callconv(cc) HWND {
    if (!core.setup()) return 0;
    var name: [16]u16 = undefined;
    _ = w.toWide("ToolbarWindow32", &name);
    const h = core.user.CreateWindowExW(0, @intFromPtr(&name), null, st, 0, 0, 100, 30, parent, id, inst, 0);
    if (h == 0) return 0;
    _ = core.user.SendMessageW(h, TB_BUTTONSTRUCTSIZE, size, 0);
    if (dx_bitmap > 0 or dy_bitmap > 0) _ = core.user.SendMessageW(h, TB_SETBITMAPSIZE, 0, w.makelparam(if (dx_bitmap > 0) dx_bitmap else 16, if (dy_bitmap > 0) dy_bitmap else 15));
    if (dx_button > 0 or dy_button > 0) _ = core.user.SendMessageW(h, TB_SETBUTTONSIZE, 0, w.makelparam(dx_button, dy_button));
    if (inst != 0 or bmp != 0) {
        var ab: TBADDBITMAP = .{ .hInst = inst, .nID = bmp };
        _ = core.user.SendMessageW(h, TB_ADDBITMAP, @intCast(@max(nbitmaps, 0)), @bitCast(@intFromPtr(&ab)));
    }
    if (buttons) |p| if (n > 0) {
        _ = core.user.SendMessageW(h, TB_ADDBUTTONSW, @intCast(n), @bitCast(@intFromPtr(p)));
    };
    return h;
}
