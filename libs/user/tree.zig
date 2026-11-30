// TREE VIEW (SysTreeView32): items under items, indented a level each;
// an arrow to open or close one with children (TVS_HASBUTTONS, at
// the root too with TVS_LINESATROOT), its picture (from the normal
// image list, the selected one when selected), its text (or, with
// LPSTR_TEXTCALLBACK, the program's). One selected (the caret); the
// mouse, the keys (arrows, Home, End, + and -, Enter), the wheel and
// the window's bar move about. TVN_SELCHANGING / TVN_SELCHANGED,
// TVN_ITEMEXPANDING / TVN_ITEMEXPANDED, TVN_GETDISPINFO,
// TVN_DELETEITEM, TVN_KEYDOWN, NM_CLICK, NM_DBLCLK, NM_RETURN,
// NM_RCLICK to the parent. No label editing, no drag pictures.
const std = @import("std");
const core = @import("../user.zig");
const common = @import("common.zig");
const scroll = @import("scroll.zig");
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
const NMHDR = common.NMHDR;

const TV_FIRST = 0x1100;
const TVM_INSERTITEMA = TV_FIRST + 0;
const TVM_DELETEITEM = TV_FIRST + 1;
const TVM_EXPAND = TV_FIRST + 2;
const TVM_GETITEMRECT = TV_FIRST + 4;
const TVM_GETCOUNT = TV_FIRST + 5;
const TVM_GETINDENT = TV_FIRST + 6;
const TVM_SETINDENT = TV_FIRST + 7;
const TVM_GETIMAGELIST = TV_FIRST + 8;
const TVM_SETIMAGELIST = TV_FIRST + 9;
const TVM_GETNEXTITEM = TV_FIRST + 10;
const TVM_SELECTITEM = TV_FIRST + 11;
const TVM_GETITEMA = TV_FIRST + 12;
const TVM_SETITEMA = TV_FIRST + 13;
const TVM_EDITLABELA = TV_FIRST + 14;
const TVM_GETEDITCONTROL = TV_FIRST + 15;
const TVM_GETVISIBLECOUNT = TV_FIRST + 16;
const TVM_HITTEST = TV_FIRST + 17;
const TVM_CREATEDRAGIMAGE = TV_FIRST + 18;
const TVM_SORTCHILDREN = TV_FIRST + 19;
const TVM_ENSUREVISIBLE = TV_FIRST + 20;
const TVM_SORTCHILDRENCB = TV_FIRST + 21;
const TVM_ENDEDITLABELNOW = TV_FIRST + 22;
const TVM_SETITEMHEIGHT = TV_FIRST + 27;
const TVM_GETITEMHEIGHT = TV_FIRST + 28;
const TVM_SETBKCOLOR = TV_FIRST + 29;
const TVM_SETTEXTCOLOR = TV_FIRST + 30;
const TVM_GETBKCOLOR = TV_FIRST + 31;
const TVM_GETTEXTCOLOR = TV_FIRST + 32;
const TVM_GETITEMSTATE = TV_FIRST + 39;
const TVM_SETEXTENDEDSTYLE = TV_FIRST + 44;
const TVM_GETEXTENDEDSTYLE = TV_FIRST + 45;
const TVM_INSERTITEMW = TV_FIRST + 50;
const TVM_GETITEMW = TV_FIRST + 62;
const TVM_SETITEMW = TV_FIRST + 63;
const TVM_EDITLABELW = TV_FIRST + 65;

const TVS_HASBUTTONS = 0x0001;
const TVS_LINESATROOT = 0x0004;
const TVS_SHOWSELALWAYS = 0x0020;
const TVS_SINGLEEXPAND = 0x0400;
const TVS_FULLROWSELECT = 0x1000;

const TVIF_TEXT = 0x0001;
const TVIF_IMAGE = 0x0002;
const TVIF_PARAM = 0x0004;
const TVIF_STATE = 0x0008;
const TVIF_HANDLE = 0x0010;
const TVIF_SELECTEDIMAGE = 0x0020;
const TVIF_CHILDREN = 0x0040;

const TVIS_SELECTED = 0x0002;
const TVIS_DROPHILITED = 0x0008;
const TVIS_BOLD = 0x0010;
const TVIS_EXPANDED = 0x0020;
const TVIS_EXPANDEDONCE = 0x0040;

const TVI_ROOT: usize = @bitCast(@as(isize, -0x10000));
const TVI_FIRST: usize = @bitCast(@as(isize, -0x0FFFF));
const TVI_LAST: usize = @bitCast(@as(isize, -0x0FFFE));
const TVI_SORT: usize = @bitCast(@as(isize, -0x0FFFD));

const TVGN_ROOT = 0;
const TVGN_NEXT = 1;
const TVGN_PREVIOUS = 2;
const TVGN_PARENT = 3;
const TVGN_CHILD = 4;
const TVGN_FIRSTVISIBLE = 5;
const TVGN_NEXTVISIBLE = 6;
const TVGN_PREVIOUSVISIBLE = 7;
const TVGN_DROPHILITE = 8;
const TVGN_CARET = 9;
const TVGN_LASTVISIBLE = 0xA;

const TVE_COLLAPSE = 1;
const TVE_EXPAND = 2;
const TVE_TOGGLE = 3;
const TVE_COLLAPSERESET = 0x8000;

const TVC_UNKNOWN = 0;
const TVC_BYMOUSE = 1;
const TVC_BYKEYBOARD = 2;

const TVHT_NOWHERE = 0x0001;
const TVHT_ONITEMICON = 0x0002;
const TVHT_ONITEMLABEL = 0x0004;
const TVHT_ONITEMBUTTON = 0x0010;
const TVHT_ONITEMRIGHT = 0x0020;

const TVN_SELCHANGINGW: i32 = -450;
const TVN_SELCHANGEDW: i32 = -451;
const TVN_GETDISPINFOW: i32 = -452;
const TVN_ITEMEXPANDINGW: i32 = -454;
const TVN_ITEMEXPANDEDW: i32 = -455;
const TVN_BEGINDRAGW: i32 = -456;
const TVN_DELETEITEMW: i32 = -458;
const TVN_KEYDOWN: i32 = -412;
const NM_CLICK: i32 = -2;
const NM_DBLCLK: i32 = -3;
const NM_RETURN: i32 = -4;
const NM_RCLICK: i32 = -5;

const text_callback = std.math.maxInt(usize); // LPSTR_TEXTCALLBACK
const children_callback: i32 = -1; // I_CHILDRENCALLBACK

const TVITEM = extern struct { mask: u32, hItem: usize, state: u32, stateMask: u32, pszText: usize, cchTextMax: i32, iImage: i32, iSelectedImage: i32, cChildren: i32, lParam: isize };
const TVINSERTSTRUCT = extern struct { hParent: usize, hInsertAfter: usize, item: TVITEM };
const NMTREEVIEW = extern struct { hdr: NMHDR, action: u32, itemOld: TVITEM, itemNew: TVITEM, ptDrag: w.POINT };
const NMTVDISPINFO = extern struct { hdr: NMHDR, item: TVITEM };
// Windows packs it (pshpack1)
const NMTVKEYDOWN = extern struct { hdr: NMHDR, wVKey: u16 align(1), flags: u32 align(1) };
const TVHITTESTINFO = extern struct { pt: w.POINT, flags: u32, hItem: usize };
const PFNTVCOMPARE = *const fn (isize, isize, isize) callconv(cc) i32;
const TVSORTCB = extern struct { hParent: usize, lpfnCompare: ?PFNTVCOMPARE, lParam: isize };

// AN ITEM: its handle is its address
const Node = struct {
    parent: ?*Node,
    children: std.ArrayListUnmanaged(*Node) = .empty,
    text: []u8 = &.{},
    callback: bool = false, // LPSTR_TEXTCALLBACK: the program's
    image: i32 = 0,
    sel_image: i32 = 0,
    kids: i32 = 0, // cChildren: 0, 1, I_CHILDRENCALLBACK (children told)
    param: isize = 0,
    state: u32 = 0,
    magic: u32 = 0x54524545,

    fn free(n: *Node) void {
        for (n.children.items) |c| c.free();
        n.children.deinit(a);
        a.free(n.text);
        a.destroy(n);
    }

    fn hasChildren(n: *const Node) bool {
        return n.children.items.len > 0 or n.kids != 0;
    }

    fn expanded(n: *const Node) bool {
        return n.state & TVIS_EXPANDED != 0;
    }

    fn handle(n: *const Node) usize {
        return @intFromPtr(n);
    }
};

const Tree = struct {
    root: Node = .{ .parent = null, .state = TVIS_EXPANDED },
    caret: ?*Node = null,
    drop: ?*Node = null,
    top: usize = 0, // the first row shown
    images: [3]usize = @splat(0), // TVSIL_NORMAL 0, TVSIL_STATE 2
    indent: i32 = 0, // 0: the theme's
    item_h: i32 = 0, // 0: the theme's
    ex_style: u32 = 0,
    bk: ?u32 = null,
    fg: ?u32 = null,
    count: usize = 0,

    fn deinit(t: *Tree) void {
        for (t.root.children.items) |c| c.free();
        t.root.children.deinit(a);
    }
};

pub fn register() void {
    core.registerBuiltin("SysTreeView32", w.CS_DBLCLKS, proc, 0, 0);
}

fn nodeOf(t: *Tree, h: usize) ?*Node {
    if (h == 0 or h == TVI_ROOT) return null;
    if (h % @alignOf(Node) != 0) return null;
    const n: *Node = @ptrFromInt(h);
    _ = t;
    return if (n.magic == 0x54524545) n else null;
}

// THE ROWS: the items shown, in order (a parent's children while it's
// open), each at its level

const Row = struct { node: *Node, level: i32 };

fn rows(t: *Tree, out: *std.ArrayListUnmanaged(Row)) void {
    out.clearRetainingCapacity();
    walk(&t.root, -1, out);
}

fn walk(n: *Node, level: i32, out: *std.ArrayListUnmanaged(Row)) void {
    if (level >= 0) out.append(a, .{ .node = n, .level = level }) catch return;
    if (level >= 0 and !n.expanded()) return;
    for (n.children.items) |c| walk(c, level + 1, out);
}

fn rowIndex(list: []const Row, n: *const Node) ?usize {
    for (list, 0..) |r, i| if (r.node == n) return i;
    return null;
}

// TVM_SETITEMHEIGHT's, else the text's, at least the images' and
// a little (as Windows': rows grow to the image list's icons)
fn rowHeight(x: *const Wnd, t: *const Tree) i32 {
    if (t.item_h > 0) return t.item_h;
    const text = core.rowHeightOf(x) + core.scale().px(3);
    const isz = imageSize(t);
    return if (isz > 0) @max(text, isz + core.scale().px(2)) else text;
}

fn indentOf(t: *const Tree) i32 {
    return if (t.indent > 0) t.indent else core.scale().px(18);
}

fn rowsShown(x: *Wnd, t: *const Tree) usize {
    return @intCast(@max(1, @divFloor(x.clientRect().height(), rowHeight(x, t))));
}

// Where the level's arrow, picture and text start
fn levelLeft(x: *Wnd, t: *const Tree, level: i32) i32 {
    const buttons_at_root = x.style & TVS_LINESATROOT != 0 and x.style & TVS_HASBUTTONS != 0;
    const l = level + @as(i32, @intFromBool(buttons_at_root));
    return core.scale().px(4) + l * indentOf(t);
}

fn imageSize(t: *const Tree) i32 {
    const list = t.images[0];
    if (list == 0) return 0;
    const c = common.comctl() orelse return 0;
    var cx: i32 = 0;
    var cy: i32 = 0;
    _ = c.ImageList_GetIconSize(list, &cx, &cy);
    return cx;
}

// THE TEXT: kept, or the program's (TVN_GETDISPINFO)
fn textOf(x: *Wnd, n: *Node, buf: []u8) []const u8 {
    if (!n.callback) return n.text;
    var wide: [260]u16 = undefined;
    wide[0] = 0;
    var nm: NMTVDISPINFO = .{ .hdr = undefined, .item = .{ .mask = TVIF_TEXT, .hItem = n.handle(), .state = n.state, .stateMask = 0, .pszText = @intFromPtr(&wide), .cchTextMax = wide.len, .iImage = n.image, .iSelectedImage = n.sel_image, .cChildren = n.kids, .lParam = n.param } };
    _ = common.notifyCode(x, &nm.hdr, TVN_GETDISPINFOW);
    if (nm.item.pszText == 0) return buf[0..0];
    return w.fromWide(@ptrFromInt(nm.item.pszText), -1, buf);
}

fn itemOf(n: *Node) TVITEM {
    return .{ .mask = TVIF_HANDLE | TVIF_STATE | TVIF_PARAM | TVIF_IMAGE | TVIF_SELECTEDIMAGE, .hItem = n.handle(), .state = n.state, .stateMask = 0xFFFF, .pszText = 0, .cchTextMax = 0, .iImage = n.image, .iSelectedImage = n.sel_image, .cChildren = if (n.hasChildren()) 1 else 0, .lParam = n.param };
}

fn notifyTree(x: *Wnd, code: i32, action: u32, old: ?*Node, new: ?*Node) LRESULT {
    var nm: NMTREEVIEW = .{ .hdr = undefined, .action = action, .itemOld = std.mem.zeroes(TVITEM), .itemNew = std.mem.zeroes(TVITEM), .ptDrag = .{ .x = 0, .y = 0 } };
    if (old) |o| nm.itemOld = itemOf(o);
    if (new) |n| nm.itemNew = itemOf(n);
    return common.notifyCode(x, &nm.hdr, code);
}

fn notifyPlain(x: *Wnd, code: i32) LRESULT {
    var nm: NMHDR = undefined;
    return common.notifyCode(x, &nm, code);
}

// SELECTING AND OPENING

fn select(x: *Wnd, t: *Tree, to: ?*Node, action: u32) void {
    if (to == t.caret) return;
    if (notifyTree(x, TVN_SELCHANGINGW, action, t.caret, to) != 0) return;
    const old = t.caret;
    if (old) |o| o.state &= ~@as(u32, TVIS_SELECTED);
    t.caret = to;
    if (to) |n| {
        n.state |= TVIS_SELECTED;
        // its parents open, it in view:
        var p = n.parent;
        while (p) |q| : (p = q.parent) if (q != &t.root and !q.expanded()) {
            _ = expand(x, t, q, TVE_EXPAND);
        };
        ensureVisible(x, t, n);
    }
    _ = notifyTree(x, TVN_SELCHANGEDW, action, old, to);
    common.inval(x);
}

fn expand(x: *Wnd, t: *Tree, n: *Node, code: usize) bool {
    const want_open = switch (code & 0xF) {
        TVE_EXPAND => true,
        TVE_COLLAPSE => false,
        TVE_TOGGLE => !n.expanded(),
        else => return false,
    };
    if (want_open == n.expanded()) return false;
    if (want_open and !n.hasChildren()) return false;
    if (notifyTree(x, TVN_ITEMEXPANDINGW, if (want_open) TVE_EXPAND else TVE_COLLAPSE, null, n) != 0) return false;
    if (want_open) {
        n.state |= TVIS_EXPANDED | TVIS_EXPANDEDONCE;
        // TVS_SINGLEEXPAND: its siblings close:
        if (x.style & TVS_SINGLEEXPAND != 0) if (n.parent) |p| for (p.children.items) |c| {
            if (c != n) c.state &= ~@as(u32, TVIS_EXPANDED);
        };
    } else {
        n.state &= ~@as(u32, TVIS_EXPANDED);
        if (code & TVE_COLLAPSERESET != 0) {
            for (n.children.items) |c| c.free();
            n.children.clearRetainingCapacity();
            n.state &= ~@as(u32, TVIS_EXPANDEDONCE);
        }
        // the caret inside it: onto it:
        if (t.caret) |c| {
            var p = c.parent;
            while (p) |q| : (p = q.parent) if (q == n) {
                c.state &= ~@as(u32, TVIS_SELECTED);
                t.caret = n;
                n.state |= TVIS_SELECTED;
                break;
            };
        }
    }
    _ = notifyTree(x, TVN_ITEMEXPANDEDW, if (want_open) TVE_EXPAND else TVE_COLLAPSE, null, n);
    sync(x, t);
    common.inval(x);
    return true;
}

fn ensureVisible(x: *Wnd, t: *Tree, n: *Node) void {
    var list: std.ArrayListUnmanaged(Row) = .empty;
    defer list.deinit(a);
    rows(t, &list);
    const i = rowIndex(list.items, n) orelse return;
    const shown = rowsShown(x, t);
    if (i < t.top) t.top = i;
    if (i >= t.top + shown) t.top = i + 1 - shown;
    sync(x, t);
}

// The window's bar: range the rows, page those shown
fn sync(x: *Wnd, t: *Tree) void {
    var list: std.ArrayListUnmanaged(Row) = .empty;
    defer list.deinit(a);
    rows(t, &list);
    const n = list.items.len;
    const shown = rowsShown(x, t);
    t.top = @min(t.top, n -| shown);
    var si = std.mem.zeroes(w.SCROLLINFO);
    si.cbSize = @sizeOf(w.SCROLLINFO);
    si.fMask = 1 | 2 | 4;
    si.nMax = @as(i32, @intCast(n)) - 1;
    si.nPage = @intCast(shown);
    si.nPos = @intCast(t.top);
    if (x.vbar) |b| if (b.max == si.nMax and b.page == si.nPage and b.pos == si.nPos) return;
    _ = scroll.SetScrollInfo(x.hwnd, scroll.SB_VERT, &si, 1);
}

fn scrollBy(x: *Wnd, t: *Tree, by: isize) void {
    const top: isize = @intCast(t.top);
    t.top = @intCast(@max(0, top + by));
    sync(x, t);
    common.inval(x);
}

// INSERTING AND DELETING

fn insert(x: *Wnd, t: *Tree, is: *const TVINSERTSTRUCT, wide: bool) usize {
    const parent: *Node = if (is.hParent == 0 or is.hParent == TVI_ROOT) &t.root else nodeOf(t, is.hParent) orelse return 0;
    const n = a.create(Node) catch return 0;
    n.* = .{ .parent = parent };
    setItem(x, t, n, &is.item, wide);
    const list = &parent.children;
    var at: usize = list.items.len;
    if (is.hInsertAfter == TVI_FIRST) {
        at = 0;
    } else if (is.hInsertAfter == TVI_SORT) {
        at = 0;
        var tb: [260]u8 = undefined;
        var ob: [260]u8 = undefined;
        const mine = textOf(x, n, &tb);
        while (at < list.items.len and std.ascii.lessThanIgnoreCase(textOf(x, list.items[at], &ob), mine)) at += 1;
    } else if (is.hInsertAfter != TVI_LAST and is.hInsertAfter != 0) {
        if (nodeOf(t, is.hInsertAfter)) |after| {
            if (std.mem.indexOfScalar(*Node, list.items, after)) |i| at = i + 1;
        }
    }
    list.insert(a, at, n) catch {
        n.free();
        return 0;
    };
    t.count += 1;
    sync(x, t);
    common.inval(x);
    return n.handle();
}

fn countOf(n: *const Node) usize {
    var k: usize = 1;
    for (n.children.items) |c| k += countOf(c);
    return k;
}

fn tellDeleted(x: *Wnd, n: *Node) void {
    for (n.children.items) |c| tellDeleted(x, c);
    _ = notifyTree(x, TVN_DELETEITEMW, 0, n, null);
}

fn delete(x: *Wnd, t: *Tree, h: usize) bool {
    if (h == 0 or h == TVI_ROOT) {
        for (t.root.children.items) |c| tellDeleted(x, c);
        for (t.root.children.items) |c| c.free();
        t.root.children.clearRetainingCapacity();
        t.caret = null;
        t.drop = null;
        t.top = 0;
        t.count = 0;
    } else {
        const n = nodeOf(t, h) orelse return false;
        const p = n.parent orelse return false;
        // the caret or drop target inside it: gone too:
        var c: ?*Node = t.caret;
        while (c) |q| : (c = q.parent) if (q == n) {
            t.caret = null;
            break;
        };
        c = t.drop;
        while (c) |q| : (c = q.parent) if (q == n) {
            t.drop = null;
            break;
        };
        tellDeleted(x, n);
        if (std.mem.indexOfScalar(*Node, p.children.items, n)) |i| _ = p.children.orderedRemove(i);
        t.count -|= countOf(n);
        n.free();
    }
    sync(x, t);
    common.inval(x);
    return true;
}

// ITEMS' FIELDS (TVITEM, as the mask asks)

fn setItem(x: *Wnd, t: *Tree, n: *Node, it: *const TVITEM, wide: bool) void {
    _ = t;
    if (it.mask & TVIF_TEXT != 0) {
        a.free(n.text);
        n.text = &.{};
        n.callback = it.pszText == text_callback;
        if (!n.callback and it.pszText != 0) {
            var buf: [1024]u8 = undefined;
            const s = if (wide) w.fromWide(@ptrFromInt(it.pszText), -1, &buf) else std.mem.span(@as([*:0]const u8, @ptrFromInt(it.pszText)));
            n.text = a.dupe(u8, s) catch &.{};
        }
    }
    if (it.mask & TVIF_IMAGE != 0) n.image = it.iImage;
    if (it.mask & TVIF_SELECTEDIMAGE != 0) n.sel_image = it.iSelectedImage;
    if (it.mask & TVIF_PARAM != 0) n.param = it.lParam;
    if (it.mask & TVIF_CHILDREN != 0) n.kids = it.cChildren;
    if (it.mask & TVIF_STATE != 0) {
        const keep = TVIS_SELECTED; // the caret's own (TVM_SELECTITEM)
        const m = it.stateMask & ~@as(u32, keep);
        n.state = (n.state & ~m) | (it.state & m);
    }
    common.inval(x);
}

fn getItem(x: *Wnd, n: *Node, it: *TVITEM, wide: bool) void {
    if (it.mask & TVIF_TEXT != 0 and it.pszText != 0 and it.cchTextMax > 0) {
        var buf: [1024]u8 = undefined;
        common.textOut(textOf(x, n, &buf), it.pszText, it.cchTextMax, !wide);
    }
    if (it.mask & TVIF_IMAGE != 0) it.iImage = n.image;
    if (it.mask & TVIF_SELECTEDIMAGE != 0) it.iSelectedImage = n.sel_image;
    if (it.mask & TVIF_PARAM != 0) it.lParam = n.param;
    if (it.mask & TVIF_CHILDREN != 0) it.cChildren = if (n.children.items.len > 0) 1 else n.kids;
    if (it.mask & TVIF_STATE != 0) it.state = n.state & it.stateMask;
}

// TVM_GETNEXTITEM
fn next(x: *Wnd, t: *Tree, code: usize, from: ?*Node) ?*Node {
    switch (code) {
        TVGN_ROOT => return if (t.root.children.items.len > 0) t.root.children.items[0] else null,
        TVGN_CARET => return t.caret,
        TVGN_DROPHILITE => return t.drop,
        TVGN_CHILD => {
            const n: *Node = from orelse &t.root;
            return if (n.children.items.len > 0) n.children.items[0] else null;
        },
        TVGN_PARENT => {
            const n = from orelse return null;
            const p = n.parent orelse return null;
            return if (p == &t.root) null else p;
        },
        TVGN_NEXT, TVGN_PREVIOUS => {
            const n = from orelse return null;
            const p = n.parent orelse return null;
            const i = std.mem.indexOfScalar(*Node, p.children.items, n) orelse return null;
            if (code == TVGN_NEXT) return if (i + 1 < p.children.items.len) p.children.items[i + 1] else null;
            return if (i > 0) p.children.items[i - 1] else null;
        },
        TVGN_FIRSTVISIBLE, TVGN_NEXTVISIBLE, TVGN_PREVIOUSVISIBLE, TVGN_LASTVISIBLE => {
            var list: std.ArrayListUnmanaged(Row) = .empty;
            defer list.deinit(a);
            rows(t, &list);
            if (list.items.len == 0) return null;
            switch (code) {
                TVGN_FIRSTVISIBLE => return if (t.top < list.items.len) list.items[t.top].node else null,
                TVGN_LASTVISIBLE => return list.items[@min(list.items.len, t.top + rowsShown(x, t)) - 1].node,
                else => {
                    const n = from orelse return null;
                    const i = rowIndex(list.items, n) orelse return null;
                    if (code == TVGN_NEXTVISIBLE) return if (i + 1 < list.items.len) list.items[i + 1].node else null;
                    return if (i > 0) list.items[i - 1].node else null;
                },
            }
        },
        else => return null,
    }
}

// WHERE: an item's row, what's at a point

fn rowRect(x: *Wnd, t: *Tree, i: usize) Rect {
    const r = x.clientRect();
    const rh = rowHeight(x, t);
    const y = r.top + (@as(i32, @intCast(i)) - @as(i32, @intCast(t.top))) * rh;
    return .{ .left = r.left, .top = y, .right = r.right, .bottom = y + rh };
}

fn textLeft(x: *Wnd, t: *const Tree, level: i32) i32 {
    const isz = imageSize(t);
    return levelLeft(x, t, level) + (if (isz > 0) isz + core.scale().px(4) else 0);
}

const Hit = struct { node: ?*Node, flags: u32 };

fn hitAt(x: *Wnd, t: *Tree, px_: i32, py_: i32) Hit {
    var list: std.ArrayListUnmanaged(Row) = .empty;
    defer list.deinit(a);
    rows(t, &list);
    const rh = rowHeight(x, t);
    if (py_ < 0) return .{ .node = null, .flags = TVHT_NOWHERE };
    const i = t.top + @as(usize, @intCast(@divFloor(py_, rh)));
    if (i >= list.items.len) return .{ .node = null, .flags = TVHT_NOWHERE };
    const row = list.items[i];
    const left = levelLeft(x, t, row.level);
    const ind = indentOf(t);
    var flags: u32 = TVHT_ONITEMRIGHT;
    if (x.style & TVS_HASBUTTONS != 0 and row.node.hasChildren() and px_ >= left - ind and px_ < left) {
        flags = TVHT_ONITEMBUTTON;
    } else if (px_ >= left and px_ < textLeft(x, t, row.level)) {
        flags = TVHT_ONITEMICON;
    } else if (px_ >= textLeft(x, t, row.level)) {
        flags = TVHT_ONITEMLABEL;
    }
    return .{ .node = row.node, .flags = flags };
}

// DRAWING

fn arrow(c: *gdi.Canvas, cx: i32, cy: i32, open: bool, color: u32) void {
    const s = core.scale();
    const h: f32 = @floatFromInt(s.px(3));
    const fx: f32 = @as(f32, @floatFromInt(cx)) + 0.5;
    const fy: f32 = @as(f32, @floatFromInt(cy)) + 0.5;
    const width = @round(@max(1, s.size(1.25)));
    if (open) {
        c.polyline(&.{ .{ fx - h, fy - h / 2 }, .{ fx, fy + h / 2 }, .{ fx + h, fy - h / 2 } }, width, color);
    } else {
        c.polyline(&.{ .{ fx - h / 2, fy - h }, .{ fx + h / 2, fy }, .{ fx - h / 2, fy + h } }, width, color);
    }
}

fn paint(x: *Wnd, t: *Tree) void {
    var d: Draw = undefined;
    if (!core.beginDraw(x, &d)) return;
    defer core.endDraw(&d);
    const th = core.themeOf(x);
    const s = d.s;
    const r = x.clientRect();
    const bk = t.bk orelse th.field;
    d.canvas.fill(d.r(r), bk);
    // WS_BORDER, WS_EX_CLIENTEDGE: a frame, over the items (last):
    defer if (x.style & w.WS_BORDER != 0 or x.ex & 0x200 != 0) d.canvas.frame(d.r(r), s.line(1), th.border);
    const f = core.fontOf(x, core.theme.text_weight) orelse return;
    const bold = core.fontOf(x, 700) orelse f;
    const has_focus = core.focus == x;
    var list: std.ArrayListUnmanaged(Row) = .empty;
    defer list.deinit(a);
    rows(t, &list);
    const shown = rowsShown(x, t) + 1;
    const isz = imageSize(t);
    var i = t.top;
    while (i < list.items.len and i < t.top + shown) : (i += 1) {
        const row = list.items[i];
        const n = row.node;
        const rr = rowRect(x, t, i);
        const left = levelLeft(x, t, row.level);
        const tl = textLeft(x, t, row.level);
        var tb: [512]u8 = undefined;
        const text = textOf(x, n, &tb);
        const font = if (n.state & TVIS_BOLD != 0) bold else f;
        const tw = font.measure(text);
        const sel = n == t.caret and (has_focus or x.style & TVS_SHOWSELALWAYS != 0);
        const hilite = n == t.drop or n.state & TVIS_DROPHILITED != 0;
        // the selection: the row (TVS_FULLROWSELECT) or the label:
        const sr: Rect = if (x.style & TVS_FULLROWSELECT != 0) rr.inset(s.px(1)) else .{ .left = tl - s.px(4), .top = rr.top + s.px(1), .right = @min(r.right, tl + tw + s.px(6)), .bottom = rr.bottom - s.px(1) };
        if (sel or hilite) d.canvas.fillRound(d.r(sr), @floatFromInt(s.px(Theme.radius)), if (has_focus or hilite) th.selection else gdi.mix(bk, th.text, 40));
        if (x.style & TVS_HASBUTTONS != 0 and n.hasChildren() and (row.level > 0 or x.style & TVS_LINESATROOT != 0)) {
            const at = d.r(Rect.xywh(left - @divFloor(indentOf(t), 2), rr.top + @divFloor(rr.height(), 2), 0, 0));
            arrow(&d.canvas, at.left, at.top, n.expanded(), th.text_dim);
        }
        if (isz > 0) {
            const img = if (n == t.caret) n.sel_image else n.image;
            common.drawImage(&d, t.images[0], img, left, rr.top + @divFloor(rr.height() - isz, 2));
        }
        const ink = if ((sel and has_focus) or hilite) th.selection_text else (t.fg orelse th.text);
        common.textMid(&d, font, rr, tl, text, ink);
        if (n == t.caret and has_focus and core.cues) d.canvas.frameRound(d.r(sr), @floatFromInt(s.px(Theme.radius)), @floatFromInt(s.line(1)), th.focus);
    }
}

// THE WINDOW

fn proc(h: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(cc) LRESULT {
    const x = core.wndOf(h) orelse return 0;
    if (msg == w.WM_NCCREATE) return common.make(Tree, x);
    const t = common.state(Tree, x) orelse return core.DefWindowProcW(h, msg, wp, lp);
    switch (msg) {
        w.WM_NCDESTROY => common.drop(Tree, x),
        w.WM_CREATE => sync(x, t),
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => paint(x, t),
        w.WM_SETFOCUS, w.WM_KILLFOCUS => common.inval(x),
        w.WM_SIZE => {
            sync(x, t);
            common.inval(x);
        },
        w.WM_GETDLGCODE => return w.DLGC_WANTARROWS | w.DLGC_WANTCHARS,
        scroll.WM_VSCROLL => {
            const shown: isize = @intCast(rowsShown(x, t));
            const top: isize = @intCast(t.top);
            switch (wp & 0xFFFF) {
                0 => scrollBy(x, t, -1),
                1 => scrollBy(x, t, 1),
                2 => scrollBy(x, t, -shown),
                3 => scrollBy(x, t, shown),
                4, 5 => {
                    const at: isize = if (x.vbar) |b| b.track else @intCast(wp >> 16);
                    scrollBy(x, t, at - top);
                },
                6 => scrollBy(x, t, -top),
                7 => scrollBy(x, t, std.math.maxInt(i32)),
                else => {},
            }
        },
        w.WM_MOUSEWHEEL => {
            const delta: i16 = @bitCast(@as(u16, @truncate(wp >> 16)));
            scrollBy(x, t, if (delta > 0) -3 else 3);
        },
        w.WM_LBUTTONDOWN, w.WM_LBUTTONDBLCLK, w.WM_RBUTTONDOWN => {
            _ = core.SetFocus(h);
            core.cues = false;
            const hit = hitAt(x, t, common.mx(lp), common.my(lp));
            if (hit.node) |n| {
                if (hit.flags == TVHT_ONITEMBUTTON and msg != w.WM_RBUTTONDOWN) {
                    _ = expand(x, t, n, TVE_TOGGLE);
                    return 0;
                }
                if (msg != w.WM_RBUTTONDOWN) select(x, t, n, TVC_BYMOUSE);
            }
            if (msg == w.WM_RBUTTONDOWN) {
                _ = notifyPlain(x, NM_RCLICK);
            } else if (msg == w.WM_LBUTTONDBLCLK) {
                if (notifyPlain(x, NM_DBLCLK) == 0) if (hit.node) |n| {
                    _ = expand(x, t, n, TVE_TOGGLE);
                };
            } else {
                _ = notifyPlain(x, NM_CLICK);
            }
        },
        w.WM_KEYDOWN => {
            core.cues = true;
            var kd: NMTVKEYDOWN = .{ .hdr = undefined, .wVKey = @truncate(wp), .flags = 0 };
            _ = common.notifyCode(x, &kd.hdr, TVN_KEYDOWN);
            var list: std.ArrayListUnmanaged(Row) = .empty;
            defer list.deinit(a);
            rows(t, &list);
            if (list.items.len == 0) return 0;
            const cur: usize = if (t.caret) |c| rowIndex(list.items, c) orelse 0 else 0;
            const per = rowsShown(x, t);
            switch (wp) {
                0x26 => select(x, t, list.items[cur -| 1].node, TVC_BYKEYBOARD),
                0x28 => select(x, t, list.items[@min(cur + 1, list.items.len - 1)].node, TVC_BYKEYBOARD),
                0x21 => select(x, t, list.items[cur -| per].node, TVC_BYKEYBOARD),
                0x22 => select(x, t, list.items[@min(cur + per, list.items.len - 1)].node, TVC_BYKEYBOARD),
                0x24 => select(x, t, list.items[0].node, TVC_BYKEYBOARD),
                0x23 => select(x, t, list.items[list.items.len - 1].node, TVC_BYKEYBOARD),
                0x25 => if (t.caret) |c| {
                    // left: closes it, else to its parent:
                    if (!expand(x, t, c, TVE_COLLAPSE)) if (c.parent) |p| if (p != &t.root) select(x, t, p, TVC_BYKEYBOARD);
                },
                0x27 => if (t.caret) |c| {
                    // right: opens it, else to its first child:
                    if (!expand(x, t, c, TVE_EXPAND) and c.expanded() and c.children.items.len > 0) select(x, t, c.children.items[0], TVC_BYKEYBOARD);
                },
                0x6B, 0xBB => if (t.caret) |c| { // + (keypad, main)
                    _ = expand(x, t, c, TVE_EXPAND);
                },
                0x6D, 0xBD => if (t.caret) |c| { // -
                    _ = expand(x, t, c, TVE_COLLAPSE);
                },
                0x0D => _ = notifyPlain(x, NM_RETURN),
                else => {},
            }
        },
        TVM_INSERTITEMW, TVM_INSERTITEMA => {
            const is: *const TVINSERTSTRUCT = @ptrFromInt(@as(usize, @bitCast(lp)));
            return @bitCast(insert(x, t, is, msg == TVM_INSERTITEMW));
        },
        TVM_DELETEITEM => return @intFromBool(delete(x, t, @bitCast(lp))),
        TVM_EXPAND => {
            const n = nodeOf(t, @bitCast(lp)) orelse return 0;
            _ = expand(x, t, n, wp);
            return 1;
        },
        TVM_GETITEMRECT => {
            const out: *w.RECT = @ptrFromInt(@as(usize, @bitCast(lp)));
            const n = nodeOf(t, @as(*const usize, @ptrCast(@alignCast(out))).*) orelse return 0;
            var list: std.ArrayListUnmanaged(Row) = .empty;
            defer list.deinit(a);
            rows(t, &list);
            const i = rowIndex(list.items, n) orelse return 0;
            var rr = rowRect(x, t, i);
            if (wp != 0) {
                var tb: [512]u8 = undefined;
                const f = core.fonts() orelse return 0;
                const font = f.get(.{ .size = core.Win.text_size, .weight = core.theme.text_weight }, core.scale().dpi) catch return 0;
                rr.left = textLeft(x, t, list.items[i].level) - core.scale().px(4);
                rr.right = rr.left + font.measure(textOf(x, n, &tb)) + core.scale().px(10);
            }
            out.* = rr;
            return 1;
        },
        TVM_GETCOUNT => return @intCast(t.count),
        TVM_GETINDENT => return indentOf(t),
        TVM_SETINDENT => {
            t.indent = @intCast(wp);
            common.inval(x);
        },
        TVM_GETIMAGELIST => return if (wp < t.images.len) @bitCast(t.images[wp]) else 0,
        TVM_SETIMAGELIST => {
            if (wp >= t.images.len) return 0;
            const old = t.images[wp];
            t.images[wp] = @bitCast(lp);
            common.inval(x);
            return @bitCast(old);
        },
        TVM_GETNEXTITEM => return @bitCast(if (next(x, t, wp, nodeOf(t, @bitCast(lp)))) |n| n.handle() else 0),
        TVM_SELECTITEM => {
            const n = nodeOf(t, @bitCast(lp));
            switch (wp & 0xFF) {
                TVGN_CARET => select(x, t, n, TVC_UNKNOWN),
                TVGN_DROPHILITE => {
                    t.drop = n;
                    common.inval(x);
                },
                TVGN_FIRSTVISIBLE => if (n) |nn| {
                    var list: std.ArrayListUnmanaged(Row) = .empty;
                    defer list.deinit(a);
                    rows(t, &list);
                    if (rowIndex(list.items, nn)) |i| t.top = i;
                    sync(x, t);
                    common.inval(x);
                },
                else => return 0,
            }
            return 1;
        },
        TVM_GETITEMW, TVM_GETITEMA => {
            const it: *TVITEM = @ptrFromInt(@as(usize, @bitCast(lp)));
            const n = nodeOf(t, it.hItem) orelse return 0;
            getItem(x, n, it, msg == TVM_GETITEMW);
            return 1;
        },
        TVM_SETITEMW, TVM_SETITEMA => {
            const it: *const TVITEM = @ptrFromInt(@as(usize, @bitCast(lp)));
            const n = nodeOf(t, it.hItem) orelse return 0;
            setItem(x, t, n, it, msg == TVM_SETITEMW);
            return 1;
        },
        TVM_GETITEMSTATE => {
            const n = nodeOf(t, wp) orelse return 0;
            return @intCast(n.state & @as(u32, @truncate(@as(usize, @bitCast(lp)))));
        },
        TVM_EDITLABELW, TVM_EDITLABELA, TVM_GETEDITCONTROL, TVM_CREATEDRAGIMAGE => return 0,
        TVM_ENDEDITLABELNOW => return 0,
        TVM_GETVISIBLECOUNT => return @intCast(rowsShown(x, t)),
        TVM_HITTEST => {
            const info: *TVHITTESTINFO = @ptrFromInt(@as(usize, @bitCast(lp)));
            const hit = hitAt(x, t, info.pt.x, info.pt.y);
            info.flags = hit.flags;
            info.hItem = if (hit.node) |n| n.handle() else 0;
            return @bitCast(info.hItem);
        },
        TVM_SORTCHILDREN, TVM_SORTCHILDRENCB => {
            const parent: *Node = if (msg == TVM_SORTCHILDREN)
                (if (lp == 0 or @as(usize, @bitCast(lp)) == TVI_ROOT) &t.root else nodeOf(t, @bitCast(lp)) orelse return 0)
            else blk: {
                const sc: *const TVSORTCB = @ptrFromInt(@as(usize, @bitCast(lp)));
                break :blk if (sc.hParent == 0 or sc.hParent == TVI_ROOT) &t.root else nodeOf(t, sc.hParent) orelse return 0;
            };
            const Ctx = struct {
                x: *Wnd,
                cb: ?*const TVSORTCB,
                fn less(c: @This(), p: *Node, q: *Node) bool {
                    if (c.cb) |s| if (s.lpfnCompare) |f| return f(p.param, q.param, s.lParam) < 0;
                    var pb: [260]u8 = undefined;
                    var qb: [260]u8 = undefined;
                    return std.ascii.lessThanIgnoreCase(textOf(c.x, p, &pb), textOf(c.x, q, &qb));
                }
            };
            const cb: ?*const TVSORTCB = if (msg == TVM_SORTCHILDRENCB) @ptrFromInt(@as(usize, @bitCast(lp))) else null;
            std.sort.insertion(*Node, parent.children.items, Ctx{ .x = x, .cb = cb }, Ctx.less);
            common.inval(x);
            return 1;
        },
        TVM_ENSUREVISIBLE => {
            const n = nodeOf(t, @bitCast(lp)) orelse return 0;
            var p = n.parent;
            while (p) |q| : (p = q.parent) if (q != &t.root and !q.expanded()) {
                _ = expand(x, t, q, TVE_EXPAND);
            };
            ensureVisible(x, t, n);
            common.inval(x);
            return 1;
        },
        TVM_SETITEMHEIGHT => {
            const old = rowHeight(x, t);
            t.item_h = if (@as(isize, @bitCast(wp)) <= 0) 0 else @intCast(wp);
            sync(x, t);
            common.inval(x);
            return old;
        },
        TVM_GETITEMHEIGHT => return rowHeight(x, t),
        TVM_SETBKCOLOR, TVM_SETTEXTCOLOR => {
            const c: u32 = @truncate(@as(usize, @bitCast(lp)));
            const slot = if (msg == TVM_SETBKCOLOR) &t.bk else &t.fg;
            const old: isize = if (slot.*) |v| @intCast(w.rgb(v)) else -1;
            slot.* = if (c == 0xFFFFFFFF) null else w.rgb(c);
            common.inval(x);
            return old;
        },
        TVM_GETBKCOLOR => return if (t.bk) |v| @intCast(w.rgb(v)) else -1,
        TVM_GETTEXTCOLOR => return if (t.fg) |v| @intCast(w.rgb(v)) else -1,
        TVM_SETEXTENDEDSTYLE => {
            const old = t.ex_style;
            const mask: u32 = if (wp == 0) 0xFFFFFFFF else @truncate(wp);
            t.ex_style = (t.ex_style & ~mask) | (@as(u32, @truncate(@as(usize, @bitCast(lp)))) & mask);
            return @intCast(old);
        },
        TVM_GETEXTENDEDSTYLE => return @intCast(t.ex_style),
        else => return core.DefWindowProcW(h, msg, wp, lp),
    }
    return 0;
}
