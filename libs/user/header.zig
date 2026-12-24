// HEADER (SysHeader32): column titles in a row, each with its
// alignment, an image, and a sort arrow (HDF_SORTUP, HDF_SORTDOWN).
// Clicks (HDS_BUTTONS) and divider drags go to the parent as HDN_*;
// with HDS_FULLDRAG the width changes while dragging.
const std = @import("std");
const core = @import("../user.zig");
const common = @import("common.zig");
const zdos = @import("zdos");
const gdi = zdos.gdi;
const w = zdos.win32;
const cc = w.cc;
const Wnd = core.Wnd;
const Rect = core.Rect;
const Draw = core.Draw;
const a = core.a;
const HWND = w.HWND;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;
const NMHDR = common.NMHDR;

const HDM_FIRST = 0x1200;
pub const HDM_GETITEMCOUNT = HDM_FIRST + 0;
const HDM_INSERTITEMA = HDM_FIRST + 1;
pub const HDM_DELETEITEM = HDM_FIRST + 2;
const HDM_GETITEMA = HDM_FIRST + 3;
const HDM_SETITEMA = HDM_FIRST + 4;
const HDM_LAYOUT = HDM_FIRST + 5;
const HDM_HITTEST = HDM_FIRST + 6;
const HDM_GETITEMRECT = HDM_FIRST + 7;
const HDM_SETIMAGELIST = HDM_FIRST + 8;
const HDM_GETIMAGELIST = HDM_FIRST + 9;
pub const HDM_INSERTITEMW = HDM_FIRST + 10;
pub const HDM_GETITEMW = HDM_FIRST + 11;
pub const HDM_SETITEMW = HDM_FIRST + 12;
const HDM_ORDERTOINDEX = HDM_FIRST + 15;
const HDM_GETORDERARRAY = HDM_FIRST + 17;
const HDM_SETORDERARRAY = HDM_FIRST + 18;
const CCM_SETUNICODEFORMAT = 0x2005;
const SWP_NOZORDER = 0x4;
const CCM_SETVERSION = 0x2007;
const CCM_GETVERSION = 0x2008;

pub const HDS_BUTTONS = 0x2;
pub const HDS_HOTTRACK = 0x4;
const HDS_HIDDEN = 0x8;
pub const HDS_FULLDRAG = 0x80;
const HDS_NOSIZING = 0x800;

pub const HDI_WIDTH = 0x1;
pub const HDI_TEXT = 0x2;
pub const HDI_FORMAT = 0x4;
const HDI_LPARAM = 0x8;
const HDI_IMAGE = 0x20;
const HDI_ORDER = 0x80;

pub const HDF_JUSTIFYMASK = 0x3;
const HDF_RIGHT = 0x1;
const HDF_CENTER = 0x2;
const HDF_SORTDOWN = 0x200;
const HDF_SORTUP = 0x400;
const HDF_IMAGE = 0x800;
pub const HDF_STRING = 0x4000;

const HHT_NOWHERE = 0x1;
const HHT_ONHEADER = 0x2;
const HHT_ONDIVIDER = 0x4;
const HHT_TOLEFT = 0x800;
const HHT_TORIGHT = 0x400;

pub const HDN_ITEMCHANGINGW: i32 = -320;
pub const HDN_ITEMCHANGEDW: i32 = -321;
pub const HDN_ITEMCLICKW: i32 = -322;
const HDN_ITEMDBLCLICKW: i32 = -323;
pub const HDN_DIVIDERDBLCLICKW: i32 = -325;
const HDN_BEGINTRACKW: i32 = -326;
pub const HDN_ENDTRACKW: i32 = -327;
const HDN_TRACKW: i32 = -328;
const NM_RCLICK: i32 = -5;
const text_callback = std.math.maxInt(usize); // LPSTR_TEXTCALLBACK

// HDITEMW and HDITEMA: the same layout
pub const HDITEM = extern struct {
    mask: u32 = 0,
    cxy: i32 = 0,
    pszText: usize = 0,
    hbm: usize = 0,
    cchTextMax: i32 = 0,
    fmt: i32 = 0,
    lParam: isize = 0,
    iImage: i32 = 0,
    iOrder: i32 = 0,
    type: u32 = 0,
    pvFilter: usize = 0,
    state: u32 = 0,
};
const NMHEADER = extern struct { hdr: NMHDR, iItem: i32, iButton: i32, pitem: ?*HDITEM };
const HDLAYOUT = extern struct { prc: *w.RECT, pwpos: *w.WINDOWPOS };
const HDHITTESTINFO = extern struct { pt: w.POINT, flags: u32, iItem: i32 };

const Item = struct { text: []u8 = &.{}, width: i32 = 0, fmt: i32 = HDF_STRING, param: isize = 0, image: i32 = 0 };

const Header = struct {
    items: std.ArrayListUnmanaged(Item) = .empty,
    images: usize = 0,
    hot: ?usize = null,
    pressed: ?usize = null,
    // a divider dragged: its item, where the drag began, the width then
    track: ?usize = null,
    track_x: i32 = 0,
    track_w: i32 = 0,

    fn deinit(hd: *Header) void {
        for (hd.items.items) |it| a.free(it.text);
        hd.items.deinit(a);
    }
};

pub fn register() void {
    core.registerBuiltin("SysHeader32", w.CS_DBLCLKS, proc, 0, 0);
}

// Header height for its font (HDM_LAYOUT, the list view)
pub fn heightFor(x: *const Wnd) i32 {
    return core.rowHeightOf(x) + core.scale().px(8);
}

fn itemRect(x: *Wnd, hd: *const Header, i: usize) Rect {
    var left: i32 = 0;
    for (hd.items.items[0..i]) |it| left += it.width;
    return Rect.xywh(left, 0, hd.items.items[i].width, x.clientRect().height());
}

// The item whose right edge is near px (the last of those, as a
// zero-width item hides behind the one before it)
fn dividerAt(hd: *const Header, px: i32) ?usize {
    const slack = core.scale().px(4);
    var right: i32 = 0;
    var found: ?usize = null;
    for (hd.items.items, 0..) |it, i| {
        right += it.width;
        if (px >= right - slack and px <= right + slack) found = i;
    }
    return found;
}

fn itemAt(hd: *const Header, px: i32) ?usize {
    var left: i32 = 0;
    for (hd.items.items, 0..) |it, i| {
        if (px >= left and px < left + it.width) return i;
        left += it.width;
    }
    return null;
}

fn tell(x: *Wnd, code: i32, i: usize, item: ?*HDITEM) LRESULT {
    var nm: NMHEADER = .{ .hdr = undefined, .iItem = @intCast(i), .iButton = 0, .pitem = item };
    return common.notifyCode(x, &nm.hdr, code);
}

fn textIn(p: usize, ansi: bool, buf: []u8) []const u8 {
    if (p == 0 or p == text_callback) return "";
    if (ansi) return std.mem.span(@as([*:0]const u8, @ptrFromInt(p)));
    return w.fromWide(@ptrFromInt(p), -1, buf);
}

fn apply(it: *Item, src: *const HDITEM, ansi: bool) void {
    if (src.mask & HDI_WIDTH != 0) it.width = @max(0, src.cxy);
    if (src.mask & HDI_FORMAT != 0) it.fmt = src.fmt;
    if (src.mask & HDI_LPARAM != 0) it.param = src.lParam;
    if (src.mask & HDI_IMAGE != 0) it.image = src.iImage;
    if (src.mask & HDI_TEXT != 0) {
        var buf: [520]u8 = undefined;
        const copy = a.dupe(u8, textIn(src.pszText, ansi, &buf)) catch return;
        a.free(it.text);
        it.text = copy;
    }
}

// A change the parent may refuse (HDN_ITEMCHANGING), then told
fn change(x: *Wnd, hd: *Header, i: usize, src: *const HDITEM, ansi: bool) bool {
    var ask = src.*;
    if (tell(x, HDN_ITEMCHANGINGW, i, &ask) != 0) return false;
    if (i >= hd.items.items.len) return false;
    apply(&hd.items.items[i], src, ansi);
    common.inval(x);
    ask = src.*;
    _ = tell(x, HDN_ITEMCHANGEDW, i, &ask);
    return true;
}

fn widthItem(width: i32) HDITEM {
    return .{ .mask = HDI_WIDTH, .cxy = width };
}

fn paint(x: *Wnd, hd: *Header) void {
    var d: Draw = undefined;
    if (!core.beginDraw(x, &d)) return;
    defer core.endDraw(&d);
    const th = core.themeOf(x);
    const s = d.s;
    const r = x.clientRect();
    d.canvas.fill(d.r(r), th.background);
    d.canvas.fill(d.r(.{ .left = r.left, .top = r.bottom - s.line(1), .right = r.right, .bottom = r.bottom }), th.border);
    const f = core.fontOf(x, core.theme.text_weight) orelse return;
    const buttons = x.style & HDS_BUTTONS != 0;
    for (hd.items.items, 0..) |it, i| {
        const cr = itemRect(x, hd, i);
        if (cr.left >= r.right) break;
        if (cr.width() == 0) continue;
        if (buttons and hd.pressed == i and hd.hot == i) {
            d.canvas.fill(d.r(cr), th.face_pressed);
        } else if (buttons and hd.hot == i and hd.track == null) d.canvas.fill(d.r(cr), th.face_hover);
        var room = cr.inset(s.px(1));
        room.left += s.px(6);
        room.right -= s.px(6);
        // the sort arrow at the right end:
        const sort = it.fmt & (HDF_SORTUP | HDF_SORTDOWN);
        if (sort != 0) {
            room.right -= s.px(12);
            common.chevron(&d.canvas, d.ox + room.right + s.px(7), d.oy + @divFloor(cr.top + cr.bottom, 2), sort == HDF_SORTUP, th.text_dim);
        }
        if (it.fmt & HDF_IMAGE != 0 and hd.images != 0) {
            var cx: i32 = 0;
            var cy: i32 = 0;
            if (common.comctl()) |c| _ = c.ImageList_GetIconSize(hd.images, &cx, &cy);
            common.drawImage(&d, hd.images, it.image, room.left, cr.top + @divFloor(cr.height() - cy, 2));
            room.left += cx + s.px(4);
        }
        const tw = f.measure(it.text);
        const tx = switch (it.fmt & HDF_JUSTIFYMASK) {
            HDF_RIGHT => room.right - tw,
            HDF_CENTER => room.left + @divFloor(room.width() - tw, 2),
            else => room.left,
        };
        common.textMid(&d, f, room, @max(room.left, tx), it.text, th.text);
        d.canvas.fill(d.r(.{ .left = cr.right - s.line(1), .top = cr.top + s.px(5), .right = cr.right, .bottom = cr.bottom - s.px(5) }), th.border);
    }
}

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    if (msg == w.WM_NCCREATE) return common.make(Header, x);
    const hd = common.state(Header, x) orelse return core.DefWindowProcW(h, msg, wp, lp);
    const n = hd.items.items.len;
    switch (msg) {
        w.WM_NCDESTROY => common.drop(Header, x),
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => paint(x, hd),
        w.WM_LBUTTONDOWN => {
            const px = common.mx(lp);
            if (x.style & HDS_NOSIZING == 0) if (dividerAt(hd, px)) |i| {
                var it = widthItem(hd.items.items[i].width);
                if (tell(x, HDN_BEGINTRACKW, i, &it) != 0) return 0;
                hd.track = i;
                hd.track_x = px;
                hd.track_w = hd.items.items[i].width;
                core.capture = x;
                return 0;
            };
            if (x.style & HDS_BUTTONS == 0) return 0;
            hd.pressed = itemAt(hd, px);
            hd.hot = hd.pressed;
            if (hd.pressed != null) core.capture = x;
            common.inval(x);
        },
        w.WM_LBUTTONDBLCLK => {
            const px = common.mx(lp);
            if (dividerAt(hd, px)) |i| {
                _ = tell(x, HDN_DIVIDERDBLCLICKW, i, null);
            } else if (itemAt(hd, px)) |i| _ = tell(x, HDN_ITEMDBLCLICKW, i, null);
        },
        w.WM_MOUSEMOVE => {
            const px = common.mx(lp);
            if (hd.track) |i| {
                if (i >= n) return 0;
                var it = widthItem(@max(0, hd.track_w + px - hd.track_x));
                if (x.style & HDS_FULLDRAG != 0) {
                    if (it.cxy != hd.items.items[i].width) _ = change(x, hd, i, &it, false);
                } else _ = tell(x, HDN_TRACKW, i, &it);
                return 0;
            }
            const hot = if (x.style & (HDS_BUTTONS | HDS_HOTTRACK) != 0) itemAt(hd, px) else null;
            if (hot != hd.hot) {
                hd.hot = hot;
                x.track_leave = true;
                common.inval(x);
            }
        },
        w.WM_LBUTTONUP => {
            if (core.capture == x) core.capture = null;
            if (hd.track) |i| {
                hd.track = null;
                if (i >= n) return 0;
                var it = widthItem(@max(0, hd.track_w + common.mx(lp) - hd.track_x));
                if (x.style & HDS_FULLDRAG == 0) _ = change(x, hd, i, &it, false);
                it = widthItem(hd.items.items[i].width);
                _ = tell(x, HDN_ENDTRACKW, i, &it);
                common.inval(x);
                return 0;
            }
            const was = hd.pressed;
            hd.pressed = null;
            common.inval(x);
            if (was) |i| if (itemAt(hd, common.mx(lp)) == i and common.my(lp) >= 0 and common.my(lp) < x.clientRect().height()) {
                _ = tell(x, HDN_ITEMCLICKW, i, null);
            };
        },
        w.WM_RBUTTONUP => {
            var nm: NMHDR = undefined;
            _ = common.notifyCode(x, &nm, NM_RCLICK);
        },
        w.WM_MOUSELEAVE => {
            hd.hot = null;
            common.inval(x);
        },
        core.WM_SETCURSOR => {
            const o = core.screenOrigin(x);
            if (hd.track != null or (x.style & HDS_NOSIZING == 0 and dividerAt(hd, core.pointer.x - o[0]) != null)) {
                _ = core.SetCursor(core.systemCursor(32644)); // IDC_SIZEWE
                return 1;
            }
            return core.DefWindowProcW(h, msg, wp, lp);
        },
        HDM_GETITEMCOUNT => return @intCast(n),
        HDM_INSERTITEMW, HDM_INSERTITEMA => {
            if (lp == 0) return -1;
            const src: *const HDITEM = @ptrFromInt(@as(usize, @bitCast(lp)));
            const i = @min(wp, n);
            var it: Item = .{};
            apply(&it, src, msg == HDM_INSERTITEMA);
            hd.items.insert(a, i, it) catch {
                a.free(it.text);
                return -1;
            };
            hd.hot = null;
            common.inval(x);
            return @intCast(i);
        },
        HDM_DELETEITEM => {
            if (wp >= n) return 0;
            const it = hd.items.orderedRemove(wp);
            a.free(it.text);
            hd.hot = null;
            hd.pressed = null;
            hd.track = null;
            common.inval(x);
            return 1;
        },
        HDM_GETITEMW, HDM_GETITEMA => {
            if (wp >= n or lp == 0) return 0;
            const out: *HDITEM = @ptrFromInt(@as(usize, @bitCast(lp)));
            const it = hd.items.items[wp];
            if (out.mask & HDI_WIDTH != 0) out.cxy = it.width;
            if (out.mask & HDI_FORMAT != 0) out.fmt = it.fmt;
            if (out.mask & HDI_LPARAM != 0) out.lParam = it.param;
            if (out.mask & HDI_IMAGE != 0) out.iImage = it.image;
            if (out.mask & HDI_ORDER != 0) out.iOrder = @intCast(wp);
            if (out.mask & HDI_TEXT != 0 and out.pszText != text_callback) common.textOut(it.text, out.pszText, out.cchTextMax, msg == HDM_GETITEMA);
            return 1;
        },
        HDM_SETITEMW, HDM_SETITEMA => {
            if (wp >= n or lp == 0) return 0;
            return @intFromBool(change(x, hd, wp, @ptrFromInt(@as(usize, @bitCast(lp))), msg == HDM_SETITEMA));
        },
        HDM_GETITEMRECT => {
            if (wp >= n or lp == 0) return 0;
            @as(*w.RECT, @ptrFromInt(@as(usize, @bitCast(lp)))).* = itemRect(x, hd, wp);
            return 1;
        },
        // the header at the top of the rectangle, which keeps the rest:
        HDM_LAYOUT => {
            if (lp == 0) return 0;
            const lay: *const HDLAYOUT = @ptrFromInt(@as(usize, @bitCast(lp)));
            const r = lay.prc.*;
            const height: i32 = if (x.style & HDS_HIDDEN != 0) 0 else heightFor(x);
            lay.pwpos.* = .{ .hwnd = h, .hwndInsertAfter = 0, .x = r.left, .y = r.top, .cx = r.right - r.left, .cy = height, .flags = SWP_NOZORDER };
            lay.prc.top += height;
            return 1;
        },
        HDM_HITTEST => {
            if (lp == 0) return -1;
            const ht: *HDHITTESTINFO = @ptrFromInt(@as(usize, @bitCast(lp)));
            const px = ht.pt.x;
            ht.iItem = -1;
            if (ht.pt.y < 0 or ht.pt.y >= x.clientRect().height()) {
                ht.flags = HHT_NOWHERE;
            } else if (px < 0) {
                ht.flags = HHT_TOLEFT;
            } else if (dividerAt(hd, px)) |i| {
                ht.flags = HHT_ONDIVIDER;
                ht.iItem = @intCast(i);
            } else if (itemAt(hd, px)) |i| {
                ht.flags = HHT_ONHEADER;
                ht.iItem = @intCast(i);
            } else ht.flags = if (px >= x.clientRect().width()) HHT_TORIGHT else HHT_NOWHERE;
            return ht.iItem;
        },
        HDM_SETIMAGELIST => {
            const old = hd.images;
            hd.images = @bitCast(lp);
            common.inval(x);
            return @bitCast(old);
        },
        HDM_GETIMAGELIST => return @bitCast(hd.images),
        HDM_ORDERTOINDEX => return @bitCast(wp),
        HDM_GETORDERARRAY => {
            if (lp == 0 or wp < n) return 0;
            const out: [*]i32 = @ptrFromInt(@as(usize, @bitCast(lp)));
            for (0..n) |i| out[i] = @intCast(i);
            return 1;
        },
        HDM_SETORDERARRAY => return 1,
        CCM_SETUNICODEFORMAT => return 1,
        CCM_SETVERSION, CCM_GETVERSION => return 6,
        else => return core.DefWindowProcW(h, msg, wp, lp),
    }
    return 0;
}
