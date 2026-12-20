// Menus: bars above a window's client area, popup menus (also
// submenus) and the combo box's list, in ZWIN windows of their own
// over the others; a loop of its own tracks them, as Windows' does.
const std = @import("std");
const core = @import("../user.zig");
const zdos = @import("zdos");
const gdi = zdos.gdi;
const zwin = zdos.zwin;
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

pub const bar_height = 24; // logical
const bar_row = 20; // each more row of it
const bar_pad = 7; // an item's text in from its edges

const Item = struct {
    text: []u8, // UTF-8, & marks kept; a tab before the shortcut's text
    id: usize,
    flags: u32,
    sub: HANDLE, // a submenu
    data: usize = 0, // MENUITEMINFO's dwItemData
};

const Menu = struct {
    items: std.ArrayListUnmanaged(Item) = .empty,
    gen: u16 = 0,
    alive: bool = false,
};

var menus: std.ArrayListUnmanaged(*Menu) = .empty;

fn menuOf(h: HANDLE) ?*Menu {
    const i = h & 0xFFFFF;
    if (i == 0 or i > menus.items.len) return null;
    const m = menus.items[i - 1];
    if (!m.alive or handleOf(i - 1) != h) return null;
    return m;
}

fn handleOf(i: usize) HANDLE {
    return @as(usize, 0x40 | (menus.items[i].gen & 0x3F)) << 20 | (i + 1);
}

fn new() HANDLE {
    for (menus.items, 0..) |m, i| {
        if (m.alive) continue;
        m.gen +%= 1;
        m.alive = true;
        return handleOf(i);
    }
    const m = a.create(Menu) catch return 0;
    m.* = .{ .alive = true };
    menus.append(a, m) catch {
        a.destroy(m);
        return 0;
    };
    return handleOf(menus.items.len - 1);
}

pub fn CreateMenu() callconv(cc) HANDLE {
    return new();
}

pub fn CreatePopupMenu() callconv(cc) HANDLE {
    return new();
}

pub fn DestroyMenu(h: HANDLE) callconv(cc) BOOL {
    const m = menuOf(h) orelse return 0;
    for (m.items.items) |it| {
        if (it.sub != 0) _ = DestroyMenu(it.sub);
        a.free(it.text);
    }
    m.items.clearRetainingCapacity();
    m.alive = false;
    return 1;
}

fn append(h: HANDLE, flags: UINT, id: usize, text: []const u8) BOOL {
    const m = menuOf(h) orelse return 0;
    const copy = a.dupe(u8, if (flags & w.MF_SEPARATOR != 0) "" else text) catch return 0;
    const popup = flags & w.MF_POPUP != 0;
    m.items.append(a, .{ .text = copy, .id = if (popup) 0 else id, .flags = flags, .sub = if (popup) id else 0 }) catch {
        a.free(copy);
        return 0;
    };
    return 1;
}

// A string item without its string: a separator (as Windows')
fn kindOf(flags: UINT, has_text: bool) UINT {
    // MF_BITMAP, MF_OWNERDRAW:
    const not_string: UINT = 0x4 | 0x100 | w.MF_POPUP;
    if (has_text or flags & not_string != 0) return flags;
    return flags | w.MF_SEPARATOR;
}

pub fn AppendMenuW(h: HANDLE, flags: UINT, id: usize, text: ?[*:0]const u16) callconv(cc) BOOL {
    var buf: [512]u8 = undefined;
    return append(h, kindOf(flags, text != null), id, if (text) |t| w.fromWide(t, -1, &buf) else "");
}

pub fn AppendMenuA(h: HANDLE, flags: UINT, id: usize, text: ?[*:0]const u8) callconv(cc) BOOL {
    return append(h, kindOf(flags, text != null), id, if (text) |t| std.mem.span(t) else "");
}

// The item by its command (searched in submenus too) or position
fn itemOf(h: HANDLE, which: UINT, flags: UINT) ?*Item {
    const m = menuOf(h) orelse return null;
    if (flags & w.MF_BYPOSITION != 0) {
        if (which >= m.items.items.len) return null;
        return &m.items.items[which];
    }
    for (m.items.items) |*it| {
        if (it.sub == 0 and it.id == which and it.flags & w.MF_SEPARATOR == 0) return it;
        if (it.sub != 0) if (itemOf(it.sub, which, 0)) |found| return found;
    }
    return null;
}

pub fn EnableMenuItem(h: HANDLE, which: UINT, flags: UINT) callconv(cc) BOOL {
    const it = itemOf(h, which, flags) orelse return -1;
    const old: BOOL = @intCast(it.flags & (w.MF_GRAYED | w.MF_DISABLED));
    it.flags = (it.flags & ~@as(u32, w.MF_GRAYED | w.MF_DISABLED)) | (flags & (w.MF_GRAYED | w.MF_DISABLED));
    return old;
}

pub fn CheckMenuItem(h: HANDLE, which: UINT, flags: UINT) callconv(cc) u32 {
    const it = itemOf(h, which, flags) orelse return 0xFFFFFFFF;
    const old = it.flags & w.MF_CHECKED;
    it.flags = (it.flags & ~@as(u32, w.MF_CHECKED)) | (flags & w.MF_CHECKED);
    return old;
}

pub fn GetMenuItemCount(h: HANDLE) callconv(cc) i32 {
    const m = menuOf(h) orelse return -1;
    return @intCast(m.items.items.len);
}

pub fn GetSubMenu(h: HANDLE, pos: i32) callconv(cc) HANDLE {
    const m = menuOf(h) orelse return 0;
    if (pos < 0 or pos >= m.items.items.len) return 0;
    return m.items.items[@intCast(pos)].sub;
}

pub fn GetMenu(hwnd: HWND) callconv(cc) HANDLE {
    const x = core.wndOf(hwnd) orelse return 0;
    return x.menu;
}

// The bar takes its height off the client area: WM_SIZE
pub fn SetMenu(hwnd: HWND, h: HANDLE) callconv(cc) BOOL {
    const x = core.wndOf(hwnd) orelse return 0;
    if (x.parent != null or (h != 0 and menuOf(h) == null)) return 0;
    x.menu = h;
    _ = fitBar(x);
    barChanged(x);
    return 1;
}

// The bar's height is another: the client area too
fn barChanged(x: *Wnd) void {
    core.invalidateTree(x);
    drawBar(x);
    const sz = x.clientSize();
    _ = core.send(x, w.WM_SIZE, w.SIZE_RESTORED, w.makelparam(sz[0], sz[1]));
    // the client area changed, its frame (SWP_FRAMECHANGED):
    core.posChanged(x, w.SWP_NOMOVE | w.SWP_NOSIZE | 0x0020);
}

pub fn DrawMenuBar(hwnd: HWND) callconv(cc) BOOL {
    const x = core.wndOf(hwnd) orelse return 0;
    if (fitBar(x)) barChanged(x) else drawBar(x);
    return 1;
}

// DRAWING

fn font() ?*gdi.Font {
    const fs = core.fonts() orelse return null;
    return fs.get(.{ .size = core.Win.text_size, .weight = core.theme.text_weight }, core.scale().dpi) catch null;
}

// Without its & marks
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

fn textAt(c: *gdi.Canvas, f: *gdi.Font, r: Rect, x: i32, t: []const u8, color: u32) void {
    var clip = gdi.Region.init(a);
    defer clip.deinit();
    clip.set(r) catch return;
    var sub = gdi.Canvas.init(c.surface, &clip);
    const y = r.top + @divFloor(r.height() - (f.ascent + f.descent), 2) + f.ascent;
    f.draw(&sub, x, y, t, color);
}

// THE BAR

var bar_hot: ?struct { win: *Wnd, i: usize } = null;
var bar_open: ?struct { win: *Wnd, i: usize } = null;

// MF_HELP: from this item on, at the bar's right end
const MFT_RIGHTJUSTIFY = 0x4000;

// Item i's place in the bar (the picture's coordinates)
fn barItem(x: *const Wnd, i: usize) ?Rect {
    const at = barWalk(x, i) orelse return null;
    return at.rect;
}

// The rows the bar needs at the window's width; true: not as before
pub fn fitBar(x: *Wnd) bool {
    const was = x.menu_rows;
    x.menu_rows = 1;
    if (x.parent == null) if (menuOf(x.menu)) |m| if (m.items.items.len > 0) {
        if (barWalk(x, m.items.items.len - 1)) |last| x.menu_rows = last.row + 1;
    };
    return x.menu_rows != was;
}

pub fn barHeight(s: gdi.Scale, rows: i32) i32 {
    return s.px(bar_height) + (rows - 1) * s.px(bar_row);
}

// The items placed up to i: rows as wide as the window (as Windows
// wraps its bar), the right-justified ones at their rows' ends
fn barWalk(x: *const Wnd, i: usize) ?struct { rect: Rect, row: i32 } {
    const m = menuOf(x.menu) orelse return null;
    const f = font() orelse return null;
    const s = core.scale();
    const items = m.items.items;
    const start = s.px(2);
    const end = if (x.zw) |z| z.surface.width - start else std.math.maxInt(i32) / 2;
    var left = start;
    var row: i32 = 0;
    var first = true; // in its row
    var right = false;
    for (items, 0..) |it, k| {
        const wd = barWidth(f, s, it.text);
        if (!first and left + wd > end) {
            row += 1;
            left = start;
            first = true;
        }
        const turns = !right and it.flags & MFT_RIGHTJUSTIFY != 0;
        if (turns) right = true;
        if (turns or (right and first)) {
            // those that fit in this row:
            var rest = wd;
            for (items[k + 1 ..]) |r| {
                const rw = barWidth(f, s, r.text);
                if (left + rest + rw > end) break;
                rest += rw;
            }
            left = @max(left, end - rest);
        }
        if (k == i) {
            const top = row * s.px(bar_row);
            return .{ .rect = .{ .left = left, .top = top + s.px(2), .right = left + wd, .bottom = top + s.px(bar_height) - s.px(3) }, .row = row };
        }
        left += wd;
        first = false;
    }
    return null;
}

// An item's width: as Windows' bar, 7 each side of the text
fn barWidth(f: *gdi.Font, s: gdi.Scale, text: []const u8) i32 {
    var buf: [256]u8 = undefined;
    return f.measure(label(text, &buf)) + 2 * s.px(bar_pad);
}

fn barAt(x: *Wnd, px: i32, py: i32) ?usize {
    const m = menuOf(x.menu) orelse return null;
    for (0..m.items.items.len) |i| {
        if (barItem(x, i)) |r| if (r.contains(px, if (r.top == core.scale().px(2)) @max(py, r.top) else py)) return i;
    }
    return null;
}

pub fn drawBar(x: *Wnd) void {
    if (x.parent != null) return;
    const m = menuOf(x.menu) orelse return;
    const z = &(x.zw orelse return);
    const f = font() orelse return;
    const t = core.themeOf(x);
    const s = core.scale();
    const h = x.menuHeight();
    const bar = Rect{ .right = z.surface.width, .bottom = h };
    var c = gdi.Canvas.init(&z.surface, null);
    c.fill(bar, t.background);
    c.fill(.{ .top = h - s.line(1), .right = z.surface.width, .bottom = h }, t.border);
    for (m.items.items, 0..) |it, i| {
        const r = barItem(x, i) orelse break;
        const open = if (bar_open) |o| o.win == x and o.i == i else false;
        const hot = if (bar_hot) |o| o.win == x and o.i == i else false;
        if (open or hot) c.fillRound(r, @floatFromInt(s.px(Theme.radius)), if (open) t.face_pressed else t.face_hover);
        var buf: [256]u8 = undefined;
        const disabled = it.flags & (w.MF_GRAYED | w.MF_DISABLED) != 0;
        textAt(&c, f, r, r.left + s.px(bar_pad), label(it.text, &buf), if (disabled) t.text_dim else t.text);
    }
    core.client.present(z, bar) catch {};
}

// The bar (item 0) or an item (from 1), on the screen; OBJID_MENU only
pub fn GetMenuBarInfo(h: HWND, object: i32, item: i32, out: ?*w.MENUBARINFO) callconv(cc) w.BOOL {
    const x = core.wndOf(h) orelse return 0;
    const o = out orelse return 0;
    if (object != -3 or x.parent != null) return 0; // OBJID_MENU
    const m = menuOf(x.menu) orelse return 0;
    var wr: w.RECT = undefined;
    if (core.GetWindowRect(h, &wr) == 0) return 0;
    var r: Rect = .{ .right = wr.right - wr.left, .bottom = x.menuHeight() };
    if (item > 0) {
        if (@as(usize, @intCast(item)) > m.items.items.len) return 0;
        r = barItem(x, @intCast(item - 1)) orelse return 0;
    }
    o.rcBar = r.offset(wr.left, wr.top);
    o.hMenu = x.menu;
    o.hwndMenu = 0;
    o.focus = 0;
    return 1;
}

// The mouse over the bar (core.event)
pub fn barMouse(x: *Wnd, e: zwin.Event) void {
    const i = barAt(x, e.x, e.y);
    if (e.kind == zwin.EventKind.mouse_move) {
        const same = if (bar_hot) |o| (i != null and o.win == x and o.i == i.?) else i == null;
        if (same) return;
        bar_hot = if (i) |k| .{ .win = x, .i = k } else null;
        drawBar(x);
        return;
    }
    if (e.kind == zwin.EventKind.button_down and e.a == 1) if (i) |k| trackBar(x, k);
}

pub fn barLeave(x: *Wnd) void {
    const o = bar_hot orelse return;
    if (o.win != x) return;
    bar_hot = null;
    drawBar(x);
}

fn trackBar(x: *Wnd, i: usize) void {
    // a command on the bar itself: no menu, sent:
    if (menuOf(x.menu)) |m| if (i < m.items.items.len) {
        const it = m.items.items[i];
        if (it.sub == 0) {
            if (it.flags & (w.MF_GRAYED | w.MF_DISABLED | w.MF_SEPARATOR) == 0) core.post(x.hwnd, w.WM_COMMAND, it.id & 0xFFFF, 0);
            return;
        }
    };
    var tr: Tracker = .{ .owner = x, .bar = x };
    tr.openBar(i);
    const id = tr.run();
    bar_hot = null;
    drawBar(x);
    if (id) |cmd| core.post(x.hwnd, w.WM_COMMAND, cmd & 0xFFFF, 0);
}

// POPUPS

const Popup = struct {
    win: zwin.Window,
    menu: HANDLE = 0, // a menu's; 0: a list's
    dark: bool = false, // its owner's look dark (core.themeOf)
    texts: []const []const u8 = &.{},
    hot: ?usize = null,
    top: usize = 0, // the first row shown (a list's, a menu's scrolled)
    rows: usize = 0,
    scroll: bool = false, // a menu taller than the screen: arrows
    row_h: i32 = 0, // a list's rows: its combo box's field's height

    fn count(p: *const Popup) usize {
        if (menuOf(p.menu)) |m| return m.items.items.len;
        return p.texts.len;
    }

    fn item(p: *const Popup, i: usize) ?*Item {
        const m = menuOf(p.menu) orelse return null;
        return &m.items.items[i];
    }

    fn usable(p: *const Popup, i: usize) bool {
        const it = p.item(i) orelse return i < p.texts.len;
        return it.flags & (w.MF_SEPARATOR | w.MF_GRAYED | w.MF_DISABLED) == 0;
    }

    fn screen(p: *const Popup) Rect {
        return Rect.xywh(p.win.x, p.win.y, p.win.surface.width, p.win.surface.height);
    }
};

fn sepHeight() i32 {
    return core.scale().px(9);
}

fn rowH() i32 {
    return core.scale().px(core.Win.menu_row);
}

fn edge() i32 {
    return core.scale().px(4);
}

fn heightOf(p: *const Popup, i: usize) i32 {
    return if (p.item(i).?.flags & w.MF_SEPARATOR != 0) sepHeight() else rowH();
}

// A scrolled menu's arrow strips, above and below its rows
fn arrowH(p: *const Popup) i32 {
    return if (p.scroll) core.scale().px(16) else 0;
}

// Where a menu's rows end (the down arrow below)
fn rowsEnd(p: *const Popup) i32 {
    return p.win.surface.height - edge() - arrowH(p);
}

// Row i's rectangle in the popup
fn rowRect(p: *const Popup, i: usize) Rect {
    const s = core.scale();
    const wd = p.win.surface.width;
    var y = edge();
    if (p.menu == 0) {
        // a list's as Windows': square, edge to edge in a line's frame
        // (less its scroll bar):
        const b = s.line(1);
        const bar = if (p.count() > p.rows) s.px(10) else 0;
        const ly = b + @as(i32, @intCast(i -| p.top)) * p.row_h;
        return .{ .left = b, .top = ly, .right = wd - b - bar, .bottom = ly + p.row_h };
    }
    y += arrowH(p);
    if (i >= p.top) {
        for (p.top..i) |k| y += heightOf(p, k);
    } else for (i..p.top) |k| y -= heightOf(p, k);
    return .{ .left = s.px(4), .top = y, .right = wd - s.px(4), .bottom = y + heightOf(p, i) };
}

// Row i of a menu wholly in view
fn inView(p: *const Popup, i: usize) bool {
    return i >= p.top and rowRect(p, i).bottom <= rowsEnd(p);
}

fn rowAt(p: *const Popup, py: i32) ?usize {
    const n = p.count();
    if (p.menu == 0) {
        const b = core.scale().line(1);
        if (py < b or p.row_h <= 0) return null;
        const i = p.top + @as(usize, @intCast(@divFloor(py - b, p.row_h)));
        return if (i < n and i < p.top + p.rows) i else null;
    }
    if (py < edge() + arrowH(p) or py >= rowsEnd(p)) return null;
    for (p.top..n) |i| {
        const r = rowRect(p, i);
        if (py >= r.top and py < r.bottom) return i;
    }
    return null;
}

// A scrolled menu's arrow at py: -1 up, 1 down
fn arrowAt(p: *const Popup, py: i32) ?i32 {
    if (!p.scroll) return null;
    if (py < edge() + arrowH(p)) return -1;
    if (py >= rowsEnd(p)) return 1;
    return null;
}

// A scrolled menu by a row; false: at its end
fn scrollMenu(p: *Popup, by: i32) bool {
    const n = p.count();
    if (by < 0) {
        if (p.top == 0) return false;
        p.top -= 1;
    } else {
        if (n == 0 or inView(p, n - 1)) return false;
        p.top += 1;
    }
    return true;
}

fn drawPopup(p: *Popup) void {
    const f = font() orelse return;
    const t: *const gdi.Theme = if (p.dark) &gdi.dark else &gdi.light;
    const s = core.scale();
    var c = gdi.Canvas.init(&p.win.surface, null);
    const all = p.win.surface.bounds();
    c.fill(all, t.field);
    c.frame(all, s.line(1), t.border);
    const n = p.count();
    var i: usize = p.top;
    const end = if (p.menu == 0) @min(n, p.top + p.rows) else n;
    if (p.scroll) {
        const ah = arrowH(p);
        const mid = @divFloor(all.width(), 2);
        const up_on = p.top > 0;
        const down_on = n > 0 and !inView(p, n - 1);
        chevron(&c, mid, edge() + @divFloor(ah, 2), true, if (up_on) t.text else t.text_dim);
        chevron(&c, mid, rowsEnd(p) + @divFloor(ah, 2), false, if (down_on) t.text else t.text_dim);
    }
    while (i < end) : (i += 1) {
        const r = rowRect(p, i);
        if (p.menu != 0 and r.bottom > rowsEnd(p)) break;
        if (p.item(i)) |it| if (it.flags & w.MF_SEPARATOR != 0) {
            c.fill(.{ .left = r.left + s.px(4), .top = r.top + @divFloor(r.height(), 2), .right = r.right - s.px(4), .bottom = r.top + @divFloor(r.height(), 2) + s.line(1) }, t.border);
            continue;
        };
        const hot = p.hot == i;
        const usable = p.usable(i);
        if (hot and usable) {
            if (p.menu == 0) c.fill(r, t.selection) else c.fillRound(r, @floatFromInt(s.px(Theme.radius)), t.selection);
        }
        const ink = if (!usable) t.text_dim else if (hot) t.selection_text else t.text;
        if (p.item(i)) |it| {
            var buf: [256]u8 = undefined;
            const tab = std.mem.indexOfScalar(u8, it.text, '\t');
            const main_text = label(if (tab) |k| it.text[0..k] else it.text, &buf);
            textAt(&c, f, r, r.left + s.px(28), main_text, ink);
            if (tab) |k| {
                const keys = it.text[k + 1 ..];
                textAt(&c, f, r, r.right - s.px(12) - f.measure(keys), keys, if (hot and usable) t.selection_text else t.text_dim);
            }
            const fx: f32 = @floatFromInt(r.left + s.px(8));
            const fy: f32 = @floatFromInt(r.top + @divFloor(r.height() - s.px(14), 2));
            const side: f32 = @floatFromInt(s.px(14));
            if (it.flags & w.MF_CHECKED != 0) c.polyline(&.{
                .{ fx + side * 0.2, fy + side * 0.52 },
                .{ fx + side * 0.42, fy + side * 0.74 },
                .{ fx + side * 0.82, fy + side * 0.28 },
            }, @max(1.5, side * 0.13), ink);
            if (it.sub != 0) {
                const hgt: f32 = @floatFromInt(s.px(4));
                const ax: f32 = @as(f32, @floatFromInt(r.right - s.px(12))) + 0.5;
                const ay: f32 = @as(f32, @floatFromInt(r.top + @divFloor(r.height(), 2))) + 0.5;
                c.polyline(&.{ .{ ax - hgt / 2, ay - hgt }, .{ ax + hgt / 2, ay }, .{ ax - hgt / 2, ay + hgt } }, @round(@max(1, s.size(1.25))), ink);
            }
        } else {
            textAt(&c, f, r, r.left + s.px(4), p.texts[i], ink);
        }
    }
    if (p.menu == 0 and n > p.rows) {
        const track = Rect{ .left = all.right - s.px(8), .top = edge(), .right = all.right - s.px(3), .bottom = all.bottom - edge() };
        const thumb_h = @max(s.px(16), @divFloor(track.height() * @as(i32, @intCast(p.rows)), @as(i32, @intCast(n))));
        const thumb_y = track.top + @divFloor((track.height() - thumb_h) * @as(i32, @intCast(p.top)), @max(1, @as(i32, @intCast(n - p.rows))));
        c.fillRound(.{ .left = track.left, .top = thumb_y, .right = track.right, .bottom = thumb_y + thumb_h }, @as(f32, @floatFromInt(track.width())) / 2, t.text_dim);
    }
    core.client.present(&p.win, all) catch {};
}

// A scrolled menu's arrow: up or down, centred at x, y
fn chevron(c: *gdi.Canvas, x: i32, y: i32, up: bool, color: u32) void {
    const s = core.scale();
    const h: f32 = @floatFromInt(s.px(4));
    const fx: f32 = @as(f32, @floatFromInt(x)) + 0.5;
    const fy: f32 = @as(f32, @floatFromInt(y)) + 0.5;
    const k: f32 = if (up) -1 else 1;
    c.polyline(&.{ .{ fx - h, fy - k * h / 2 }, .{ fx, fy + k * h / 2 }, .{ fx + h, fy - k * h / 2 } }, @round(@max(1, s.size(1.25))), color);
}

// A popup's size for a menu or texts
fn measure(menu: HANDLE, texts: []const []const u8, rows: usize, row_h: i32) [2]i32 {
    const f = font() orelse return .{ 100, 100 };
    const s = core.scale();
    var width: i32 = 0;
    var height: i32 = 2 * edge();
    if (menuOf(menu)) |m| {
        for (m.items.items) |it| {
            if (it.flags & w.MF_SEPARATOR != 0) {
                height += sepHeight();
                continue;
            }
            height += rowH();
            var buf: [256]u8 = undefined;
            const tab = std.mem.indexOfScalar(u8, it.text, '\t');
            var wd = f.measure(label(if (tab) |k| it.text[0..k] else it.text, &buf));
            if (tab) |k| wd += s.px(32) + f.measure(it.text[k + 1 ..]);
            width = @max(width, wd);
        }
        return .{ width + s.px(28 + 36 + 8), height };
    }
    for (texts) |t_| width = @max(width, f.measure(t_));
    height = 2 * s.line(1) + @as(i32, @intCast(rows)) * row_h;
    return .{ width + s.px(4 + 8) + (if (texts.len > rows) s.px(10) else 0), height };
}

// A popup in its owner's look (its top-level window's dark)
fn darkened(p: ?Popup, owner: *Wnd) ?Popup {
    var q = p orelse return null;
    q.dark = core.themeOf(owner) == &gdi.dark;
    drawPopup(&q);
    return q;
}

// A popup at x, y on the screen (or above / left of it, if
// it doesn't fit: flip_y over the row it hangs from)
fn openPopup(menu: HANDLE, texts: []const []const u8, x: i32, y: i32, min_w: i32, flip_x: i32, flip_y: i32, row_h: i32) ?Popup {
    const rows: usize = if (menu == 0) @min(texts.len, 10) else 0;
    var size = measure(menu, texts, rows, row_h);
    size[0] = @max(size[0], min_w);
    const scr = core.info;
    var px = x;
    var py = y;
    // a menu taller than the screen: as tall, scrolled by arrows:
    const scrolled = menu != 0 and size[1] > scr.height;
    if (scrolled) size[1] = scr.height;
    if (px + size[0] > scr.width) px = @max(0, flip_x - size[0]);
    if (py + size[1] > scr.height) py = @max(0, flip_y - size[1]);
    if (scrolled) py = 0;
    const win = core.client.create("", px, py, size[0], size[1], zwin.Flag.popup | zwin.Flag.top) catch return null;
    var p: Popup = .{ .win = win, .menu = menu, .texts = texts, .rows = rows, .scroll = scrolled, .row_h = row_h };
    drawPopup(&p);
    return p;
}

// TRACKING: the popups open, from the outermost; the bar's window
// when they hang from a bar

const Tracker = struct {
    owner: *Wnd,
    bar: ?*Wnd = null,
    bar_i: usize = 0,
    stack: [8]Popup = undefined,
    depth: usize = 0,
    done: bool = false,
    result: ?usize = null,
    // a window's close (its frame's button) while open: the menu ends,
    // then the close goes on (run's caller's window gets it as ever)
    pending: ?zwin.Event = null,
    // the mouse on a scrolled menu's arrow: its level and way
    arrow: ?struct { level: usize, by: i32 } = null,
    // opened with a button still down (a double click): where; its
    // release there picks nothing
    press: ?w.POINT = null,

    fn closeFrom(tr: *Tracker, from: usize) void {
        while (tr.depth > from) {
            tr.depth -= 1;
            core.client.destroy(&tr.stack[tr.depth].win);
        }
    }

    fn push(tr: *Tracker, p: ?Popup) void {
        const pp = p orelse return;
        if (tr.depth == tr.stack.len) {
            var q = pp;
            core.client.destroy(&q.win);
            return;
        }
        tr.stack[tr.depth] = pp;
        tr.depth += 1;
    }

    fn openMenu(tr: *Tracker, menu: HANDLE, index: usize, x: i32, y: i32, flip_x: i32, flip_y: i32) void {
        _ = core.send(tr.owner, w.WM_INITMENUPOPUP, menu, @intCast(index));
        tr.push(darkened(openPopup(menu, &.{}, x, y, 0, flip_x, flip_y, 0), tr.owner));
    }

    fn openBar(tr: *Tracker, i: usize) void {
        const x = tr.bar.?;
        const m = menuOf(x.menu) orelse return;
        if (i >= m.items.items.len) return;
        tr.closeFrom(0);
        tr.bar_i = i;
        bar_open = .{ .win = x, .i = i };
        bar_hot = null;
        drawBar(x);
        const it = m.items.items[i];
        if (it.sub == 0 or it.flags & (w.MF_GRAYED | w.MF_DISABLED) != 0) return;
        const r = barItem(x, i) orelse return;
        const z = x.zw.?;
        const s = core.scale();
        tr.openMenu(it.sub, i, z.x + r.left, z.y + r.bottom + s.px(3), z.x + r.right, z.y + r.top - s.px(2));
    }

    // The submenu of the deepest popup's hot row, if it has one
    fn openSub(tr: *Tracker, select_first: bool) bool {
        if (tr.depth == 0) return false;
        const p = &tr.stack[tr.depth - 1];
        const i = p.hot orelse return false;
        const it = p.item(i) orelse return false;
        if (it.sub == 0 or !p.usable(i)) return false;
        const r = rowRect(p, i);
        const scr = p.screen();
        tr.openMenu(it.sub, i, scr.right - core.scale().px(4), scr.top + r.top - edge(), scr.left + core.scale().px(4), scr.top + r.bottom + edge());
        if (select_first and tr.depth > 0) tr.step(&tr.stack[tr.depth - 1], 1, true);
        return true;
    }

    // The hot row by n usable rows
    fn step(tr: *Tracker, p: *Popup, n: isize, from_start: bool) void {
        _ = tr;
        const count = p.count();
        if (count == 0) return;
        var i: isize = if (from_start) -1 else if (p.hot) |h| @intCast(h) else -1;
        var tries: usize = 0;
        while (tries < count) : (tries += 1) {
            i = @mod(i + n, @as(isize, @intCast(count)));
            if (p.usable(@intCast(i))) break;
        }
        const u: usize = @intCast(i);
        p.hot = u;
        if (p.menu == 0) {
            if (u < p.top) p.top = u;
            if (u >= p.top + p.rows) p.top = u + 1 - p.rows;
        } else if (p.scroll) {
            if (u < p.top) p.top = u;
            while (!inView(p, u) and p.top < u) p.top += 1;
        }
        drawPopup(p);
    }

    fn choose(tr: *Tracker, p: *Popup, i: usize) void {
        if (!p.usable(i)) return;
        if (p.item(i)) |it| {
            if (it.sub != 0) return;
            tr.result = it.id;
        } else tr.result = i;
        tr.done = true;
    }

    fn levelOf(tr: *Tracker, id: u32) ?usize {
        for (tr.stack[0..tr.depth], 0..) |p, i| {
            if (p.win.id == id) return i;
        }
        return null;
    }

    fn handle(tr: *Tracker, e: zwin.Event) void {
        const K = zwin.EventKind;
        if (tr.levelOf(e.window)) |lv| {
            const p = &tr.stack[lv];
            switch (e.kind) {
                K.mouse_move => {
                    tr.arrow = if (arrowAt(p, e.y)) |by| .{ .level = lv, .by = by } else null;
                    const row = rowAt(p, e.y);
                    if (row == p.hot) return;
                    p.hot = row;
                    drawPopup(p);
                    tr.closeFrom(lv + 1);
                    _ = tr.openSub(false);
                },
                K.button_up => {
                    core.buttons &= ~e.a;
                    const from = tr.press;
                    tr.press = null;
                    if (from) |f| if (@abs(p.win.x + e.x - f.x) <= 4 and @abs(p.win.y + e.y - f.y) <= 4) return;
                    if (e.a == 1) if (rowAt(p, e.y)) |row| tr.choose(p, row);
                },
                K.wheel => if (p.menu == 0) {
                    const d: i32 = @bitCast(e.a);
                    const most = p.count() -| p.rows;
                    p.top = @intCast(std.math.clamp(@as(isize, @intCast(p.top)) - 3 * @as(isize, d), 0, @as(isize, @intCast(most))));
                    drawPopup(p);
                } else if (p.scroll) {
                    const d: i32 = @bitCast(e.a);
                    for (0..3) |_| _ = scrollMenu(p, if (d > 0) -1 else 1);
                    tr.closeFrom(lv + 1);
                    drawPopup(p);
                },
                else => {},
            }
            return;
        }
        switch (e.kind) {
            K.key_down => tr.key(w.virtualKey(@truncate(e.a))),
            K.key_up, K.char => {},
            K.mouse_move, K.button_down => {
                tr.arrow = null;
                // over the bar: another of its menus:
                if (tr.bar) |x| if (x.zw.?.id == e.window and e.y < x.menuHeight()) {
                    const i = barAt(x, e.x, e.y);
                    if (e.kind == K.mouse_move) {
                        if (i) |k| if (k != tr.bar_i) tr.openBar(k);
                        return;
                    }
                    if (i) |k| {
                        if (k == tr.bar_i) tr.done = true else tr.openBar(k);
                        return;
                    }
                };
                if (e.kind == K.button_down) tr.done = true else core.event(e);
            },
            K.activate => {
                if (e.a == 0) tr.done = true;
                core.event(e);
            },
            K.close => {
                tr.done = true;
                tr.pending = e;
            },
            // its window moved or resized: closed (as Windows', where
            // the click that would move it closes it), not left behind:
            K.moved, K.size => {
                tr.done = true;
                core.event(e);
            },
            else => {
                if (e.kind == K.button_up) tr.press = null;
                core.event(e);
            },
        }
    }

    fn key(tr: *Tracker, vk: u8) void {
        if (tr.depth == 0) {
            if (vk == 0x1B) tr.done = true;
            if (tr.bar != null and (vk == 0x25 or vk == 0x27)) tr.openBar(tr.nextBar(if (vk == 0x27) 1 else -1));
            return;
        }
        const p = &tr.stack[tr.depth - 1];
        switch (vk) {
            0x1B => if (tr.depth > 1) tr.closeFrom(tr.depth - 1) else {
                tr.done = true;
            },
            0x26 => tr.step(p, -1, false),
            0x28 => tr.step(p, 1, false),
            0x24 => tr.step(p, 1, true),
            0x23 => {
                p.hot = 0;
                tr.step(p, -1, false);
            },
            0x27 => if (!tr.openSub(true) and tr.bar != null) tr.openBar(tr.nextBar(1)),
            0x25 => if (tr.depth > 1) tr.closeFrom(tr.depth - 1) else if (tr.bar != null) tr.openBar(tr.nextBar(-1)),
            0x0D, 0x20 => if (p.hot) |i| {
                if (!tr.openSub(true)) tr.choose(p, i);
            },
            else => {},
        }
    }

    fn nextBar(tr: *Tracker, by: isize) usize {
        const m = menuOf(tr.bar.?.menu) orelse return 0;
        const n: isize = @intCast(m.items.items.len);
        return @intCast(@mod(@as(isize, @intCast(tr.bar_i)) + by, n));
    }

    fn run(tr: *Tracker) ?usize {
        const outer = tracking;
        tracking = tr;
        defer tracking = outer;
        while (!tr.done) {
            if (tr.depth == 0 and tr.bar == null) break;
            const e = core.client.nextEvent() orelse {
                // on a scrolled menu's arrow: a row every 50 ms:
                const came = core.client.waitAny(if (tr.arrow != null) 50 else null) catch break;
                if (!came) if (tr.arrow) |ar| if (ar.level < tr.depth) {
                    const p = &tr.stack[ar.level];
                    if (scrollMenu(p, ar.by)) {
                        tr.closeFrom(ar.level + 1);
                        drawPopup(p);
                    }
                };
                continue;
            };
            tr.handle(e);
        }
        tr.closeFrom(0);
        bar_open = null;
        if (tr.pending) |e| {
            tr.pending = null;
            core.event(e);
        }
        return tr.result;
    }
};

// The menu being tracked (EndMenu's)
var tracking: ?*Tracker = null;

// The menu open closed, nothing chosen
pub fn EndMenu() callconv(cc) BOOL {
    if (tracking) |tr| {
        tr.done = true;
        tr.result = null;
    }
    return 1;
}

pub fn TrackPopupMenu(h: HANDLE, flags: UINT, x: i32, y: i32, _: i32, hwnd: HWND, _: ?*const w.RECT) callconv(cc) BOOL {
    const owner = core.wndOf(hwnd) orelse return 0;
    if (menuOf(h) == null) return 0;
    var tr: Tracker = .{ .owner = owner, .press = if (core.buttons != 0) core.pointer else null };
    const size = measure(h, &.{}, 0, 0);
    const px = if (flags & w.TPM_RIGHTALIGN != 0) x - size[0] else x;
    const py = if (flags & w.TPM_BOTTOMALIGN != 0) y - size[1] else y;
    tr.openMenu(h, 0, px, py, x, y);
    const id = tr.run() orelse return 0;
    if (flags & w.TPM_RETURNCMD != 0) return @intCast(id);
    if (flags & w.TPM_NONOTIFY == 0) core.post(hwnd, w.WM_COMMAND, id & 0xFFFF, 0);
    return 1;
}

// The combo box's list right under the field at (screen rectangle),
// as wide, its rows row_h tall; the row picked
pub fn popupList(owner: *Wnd, texts: []const []const u8, sel: ?usize, at: Rect, row_h: i32) ?usize {
    if (texts.len == 0) return null;
    var tr: Tracker = .{ .owner = owner };
    tr.push(darkened(openPopup(0, texts, at.left, at.bottom, at.width(), at.right, at.top, @max(1, row_h)), tr.owner));
    if (tr.depth == 0) return null;
    const p = &tr.stack[0];
    if (sel) |i| {
        p.hot = i;
        if (i >= p.rows) p.top = i + 1 - p.rows;
        drawPopup(p);
    }
    return tr.run();
}

// MORE OF THE MENU CALLS: inserting, changing, removing, reading; items
// keep MENUITEMINFO's type and state in their MF_ flags (the same bits)

pub const MENUITEMINFOW = w.MENUITEMINFOW;

const MIIM_STATE = 0x01;
const MIIM_ID = 0x02;
const MIIM_SUBMENU = 0x04;
const MIIM_TYPE = 0x10;
const MIIM_DATA = 0x20;
const MIIM_STRING = 0x40;
const MIIM_FTYPE = 0x100;
const type_bits: u32 = 0x800 | 0x200 | 0x100 | 0x4 | 0x20 | 0x40 | 0x4000 | 0x2000; // separator, radio, owner-draw, bitmap, breaks, right
// grayed, checked, hilite, default
const state_bits: u32 = 0x3 | 0x8 | 0x80 | 0x1000;

// Where an item is in its menu: by position, or its command's (submenus too)
fn placeOf(h: HANDLE, which: UINT, by_pos: bool) ?struct { menu: *Menu, i: usize } {
    const m = menuOf(h) orelse return null;
    if (by_pos) return if (which < m.items.items.len) .{ .menu = m, .i = which } else null;
    for (m.items.items, 0..) |it, i| {
        if (it.sub == 0 and it.id == which and it.flags & w.MF_SEPARATOR == 0) return .{ .menu = m, .i = i };
        if (it.sub != 0 and it.sub == which) return .{ .menu = m, .i = i };
        if (it.sub != 0) if (placeOf(it.sub, which, false)) |p| return p;
    }
    return null;
}

fn insertAt(h: HANDLE, at: ?usize, flags: UINT, id: usize, text: []const u8) BOOL {
    const m = menuOf(h) orelse return 0;
    const copy = a.dupe(u8, if (flags & w.MF_SEPARATOR != 0) "" else text) catch return 0;
    const popup = flags & w.MF_POPUP != 0;
    const item: Item = .{ .text = copy, .id = if (popup) 0 else id, .flags = flags & ~@as(u32, w.MF_BYPOSITION), .sub = if (popup) id else 0 };
    const i = @min(at orelse m.items.items.len, m.items.items.len);
    m.items.insert(a, i, item) catch {
        a.free(copy);
        return 0;
    };
    return 1;
}

fn insertBefore(h: HANDLE, pos: UINT, flags: UINT, id: usize, text: []const u8) BOOL {
    if (pos == 0xFFFFFFFF) return insertAt(h, null, flags, id, text);
    if (flags & w.MF_BYPOSITION != 0) return insertAt(h, pos, flags, id, text);
    const p = placeOf(h, pos, false) orelse return insertAt(h, null, flags, id, text);
    for (menus.items, 0..) |mm, i| if (mm == p.menu) return insertAt(handleOf(i), p.i, flags, id, text);
    return 0;
}

pub fn InsertMenuW(h: HANDLE, pos: UINT, flags: UINT, id: usize, text: ?[*:0]const u16) callconv(cc) BOOL {
    var buf: [512]u8 = undefined;
    return insertBefore(h, pos, kindOf(flags, text != null), id, if (text) |t| w.fromWide(t, -1, &buf) else "");
}

pub fn InsertMenuA(h: HANDLE, pos: UINT, flags: UINT, id: usize, text: ?[*:0]const u8) callconv(cc) BOOL {
    return insertBefore(h, pos, kindOf(flags, text != null), id, if (text) |t| std.mem.span(t) else "");
}

pub fn ModifyMenuW(h: HANDLE, pos: UINT, flags: UINT, id: usize, text: ?[*:0]const u16) callconv(cc) BOOL {
    const p = placeOf(h, pos, flags & w.MF_BYPOSITION != 0) orelse return 0;
    var buf: [512]u8 = undefined;
    const t = if (text) |s| w.fromWide(s, -1, &buf) else "";
    const it = &p.menu.items.items[p.i];
    const kind = kindOf(flags, text != null);
    const copy = a.dupe(u8, if (kind & w.MF_SEPARATOR != 0) "" else t) catch return 0;
    a.free(it.text);
    it.text = copy;
    const popup = flags & w.MF_POPUP != 0;
    it.flags = kind & ~@as(u32, w.MF_BYPOSITION);
    it.id = if (popup) 0 else id;
    if (popup) it.sub = id; // else it keeps its submenu, as Windows'
    return 1;
}

fn remove(h: HANDLE, pos: UINT, flags: UINT, destroy: bool) BOOL {
    const p = placeOf(h, pos, flags & w.MF_BYPOSITION != 0) orelse return 0;
    const it = p.menu.items.orderedRemove(p.i);
    if (destroy and it.sub != 0) _ = DestroyMenu(it.sub);
    a.free(it.text);
    return 1;
}

pub fn RemoveMenu(h: HANDLE, pos: UINT, flags: UINT) callconv(cc) BOOL {
    return remove(h, pos, flags, false);
}

pub fn DeleteMenu(h: HANDLE, pos: UINT, flags: UINT) callconv(cc) BOOL {
    return remove(h, pos, flags, true);
}

// The flags, a popup's item count in the high byte; -1 if none
pub fn GetMenuState(h: HANDLE, which: UINT, flags: UINT) callconv(cc) UINT {
    const p = placeOf(h, which, flags & w.MF_BYPOSITION != 0) orelse return 0xFFFFFFFF;
    const it = p.menu.items.items[p.i];
    if (it.sub != 0) {
        const n: UINT = @intCast(@max(GetMenuItemCount(it.sub), 0));
        return (n << 8) | (it.flags & 0xFF) | w.MF_POPUP;
    }
    return it.flags & 0xFFFF;
}

pub fn GetMenuItemID(h: HANDLE, pos: i32) callconv(cc) UINT {
    const m = menuOf(h) orelse return 0xFFFFFFFF;
    if (pos < 0 or pos >= m.items.items.len) return 0xFFFFFFFF;
    const it = m.items.items[@intCast(pos)];
    return if (it.sub != 0) 0xFFFFFFFF else @intCast(it.id);
}

pub fn GetMenuStringW(h: HANDLE, which: UINT, out: ?[*]u16, max: i32, flags: UINT) callconv(cc) i32 {
    const p = placeOf(h, which, flags & w.MF_BYPOSITION != 0) orelse return 0;
    const t = p.menu.items.items[p.i].text;
    var tmp: [512]u16 = undefined;
    const n = w.toWide(t, &tmp);
    const o = out orelse return @intCast(n);
    if (max <= 0) return @intCast(n);
    const k = @min(n, @as(usize, @intCast(max)) - 1);
    @memcpy(o[0..k], tmp[0..k]);
    o[k] = 0;
    return @intCast(k);
}

pub fn CheckMenuRadioItem(h: HANDLE, first: UINT, last: UINT, check: UINT, flags: UINT) callconv(cc) BOOL {
    const by_pos = flags & w.MF_BYPOSITION != 0;
    var done = false;
    var i = first;
    while (i <= last) : (i += 1) {
        const p = placeOf(h, i, by_pos) orelse continue;
        const it = &p.menu.items.items[p.i];
        it.flags &= ~@as(u32, w.MF_CHECKED);
        if (i == check) {
            it.flags |= w.MF_CHECKED | 0x200; // MFT_RADIOCHECK
            done = true;
        }
        if (i == 0xFFFFFFFF) break;
    }
    return @intFromBool(done);
}

pub fn GetMenuItemInfoW(h: HANDLE, which: UINT, by_pos: BOOL, info: *MENUITEMINFOW) callconv(cc) BOOL {
    const p = placeOf(h, which, by_pos != 0) orelse return 0;
    const it = p.menu.items.items[p.i];
    const mask = info.fMask;
    if (mask & (MIIM_FTYPE | MIIM_TYPE) != 0) info.fType = it.flags & type_bits;
    if (mask & MIIM_STATE != 0) info.fState = it.flags & state_bits;
    if (mask & MIIM_ID != 0) info.wID = @intCast(it.id & 0xFFFFFFFF);
    if (mask & MIIM_SUBMENU != 0) info.hSubMenu = it.sub;
    if (mask & MIIM_DATA != 0) info.dwItemData = it.data;
    if (mask & (MIIM_STRING | MIIM_TYPE) != 0 and it.flags & w.MF_SEPARATOR == 0) {
        var tmp: [512]u16 = undefined;
        const n = w.toWide(it.text, &tmp);
        if (info.dwTypeData) |o| if (info.cch > 0) {
            const k = @min(n, info.cch - 1);
            @memcpy(o[0..k], tmp[0..k]);
            o[k] = 0;
        };
        info.cch = @intCast(n);
    }
    return 1;
}

fn applyInfo(it: *Item, info: *const MENUITEMINFOW) void {
    const mask = info.fMask;
    if (mask & (MIIM_FTYPE | MIIM_TYPE) != 0) it.flags = (it.flags & ~type_bits) | (info.fType & type_bits);
    if (mask & MIIM_STATE != 0) it.flags = (it.flags & ~state_bits) | (info.fState & state_bits);
    if (mask & MIIM_ID != 0) it.id = info.wID;
    if (mask & MIIM_SUBMENU != 0) {
        it.sub = info.hSubMenu;
        if (it.sub != 0) it.flags |= w.MF_POPUP else it.flags &= ~@as(u32, w.MF_POPUP);
    }
    if (mask & MIIM_DATA != 0) it.data = info.dwItemData;
    if (mask & (MIIM_STRING | MIIM_TYPE) != 0 and info.fType & w.MF_SEPARATOR == 0) if (info.dwTypeData) |t| {
        var buf: [512]u8 = undefined;
        if (a.dupe(u8, w.fromWide(@ptrCast(t), -1, &buf))) |copy| {
            a.free(it.text);
            it.text = copy;
        } else |_| {}
    };
}

pub fn SetMenuItemInfoW(h: HANDLE, which: UINT, by_pos: BOOL, info: *const MENUITEMINFOW) callconv(cc) BOOL {
    const p = placeOf(h, which, by_pos != 0) orelse return 0;
    applyInfo(&p.menu.items.items[p.i], info);
    return 1;
}

// The A form: its text (UTF-8, ZDOS's code page) made wide
pub fn InsertMenuItemA(h: HANDLE, which: UINT, by_pos: BOOL, info: *const MENUITEMINFOW) callconv(cc) BOOL {
    var copy = info.*;
    var wide: [512]u16 = undefined;
    // MFT_BITMAP, MFT_OWNERDRAW, MFT_SEPARATOR:
    const not_text = 0x4 | 0x100 | 0x800;
    const has_text = info.fMask & MIIM_STRING != 0 or (info.fMask & MIIM_TYPE != 0 and info.fType & not_text == 0);
    if (has_text) if (info.dwTypeData) |p| {
        const t = std.mem.span(@as([*:0]const u8, @ptrCast(p)));
        const n = w.toWide(t, wide[0 .. wide.len - 1]);
        wide[n] = 0;
        copy.dwTypeData = &wide;
        copy.cch = @intCast(n);
    };
    return InsertMenuItemW(h, which, by_pos, &copy);
}

pub fn InsertMenuItemW(h: HANDLE, which: UINT, by_pos: BOOL, info: *const MENUITEMINFOW) callconv(cc) BOOL {
    const m = menuOf(h) orelse return 0;
    var at: usize = m.items.items.len;
    var target = m;
    if (by_pos != 0) {
        if (which < m.items.items.len) at = which;
    } else if (placeOf(h, which, false)) |p| {
        target = p.menu;
        at = p.i;
    }
    const copy = a.dupe(u8, "") catch return 0;
    var it: Item = .{ .text = copy, .id = 0, .flags = 0, .sub = 0 };
    applyInfo(&it, info);
    target.items.insert(a, at, it) catch {
        a.free(it.text);
        return 0;
    };
    return 1;
}

pub fn SetMenuDefaultItem(h: HANDLE, which: UINT, by_pos: UINT) callconv(cc) BOOL {
    const m = menuOf(h) orelse return 0;
    for (m.items.items) |*it| it.flags &= ~@as(u32, 0x1000);
    if (which == 0xFFFFFFFF) return 1;
    const p = placeOf(h, which, by_pos != 0) orelse return 0;
    p.menu.items.items[p.i].flags |= 0x1000;
    return 1;
}

pub fn GetMenuDefaultItem(h: HANDLE, by_pos: UINT, _: UINT) callconv(cc) UINT {
    const m = menuOf(h) orelse return 0xFFFFFFFF;
    for (m.items.items, 0..) |it, i| if (it.flags & 0x1000 != 0) return if (by_pos != 0) @intCast(i) else @intCast(it.id);
    return 0xFFFFFFFF;
}

// A window's system menu: Restore ... Close, made the first time asked
var system_menus: std.AutoHashMapUnmanaged(HWND, HANDLE) = .empty;

pub fn GetSystemMenu(hwnd: HWND, revert: BOOL) callconv(cc) HANDLE {
    if (revert != 0) {
        if (system_menus.fetchRemove(hwnd)) |kv| _ = DestroyMenu(kv.value);
        return 0;
    }
    if (system_menus.get(hwnd)) |m| return m;
    const m = CreatePopupMenu();
    _ = append(m, 0, w.SC_RESTORE, "&Restore");
    _ = append(m, 0, w.SC_MOVE, "&Move");
    _ = append(m, 0, w.SC_SIZE, "&Size");
    _ = append(m, 0, w.SC_MINIMIZE, "Mi&nimize");
    _ = append(m, 0, w.SC_MAXIMIZE, "Ma&ximize");
    _ = append(m, w.MF_SEPARATOR, 0, "");
    _ = append(m, 0, w.SC_CLOSE, "&Close\tAlt+F4");
    system_menus.put(a, hwnd, m) catch {};
    return m;
}

pub fn TrackPopupMenuEx(h: HANDLE, flags: UINT, x: i32, y: i32, hwnd: HWND, _: ?*const anyopaque) callconv(cc) BOOL {
    return TrackPopupMenu(h, flags, x, y, 0, hwnd, null);
}

// An item's own check marks (bitmaps): taken, the theme's drawn
pub fn SetMenuItemBitmaps(h: HANDLE, _: UINT, _: UINT, _: HANDLE, _: HANDLE) callconv(cc) BOOL {
    return @intFromBool(h != 0);
}

// A FORMS (UTF-8, ZDOS's code page) AND IsMenu

pub fn IsMenu(h: HANDLE) callconv(cc) BOOL {
    return @intFromBool(menuOf(h) != null);
}

pub fn ModifyMenuA(h: HANDLE, pos: UINT, flags: UINT, id: usize, text: ?[*:0]const u8) callconv(cc) BOOL {
    // MF_BITMAP, MF_OWNERDRAW: no text, a handle or data:
    if (flags & (0x4 | 0x100) != 0 or text == null) return ModifyMenuW(h, pos, flags, id, null);
    var wide: [512]u16 = undefined;
    const n = w.toWide(std.mem.span(text.?), wide[0 .. wide.len - 1]);
    wide[n] = 0;
    return ModifyMenuW(h, pos, flags, id, @ptrCast(&wide));
}

pub fn GetMenuStringA(h: HANDLE, which: UINT, out: ?[*]u8, max: i32, flags: UINT) callconv(cc) i32 {
    const p = placeOf(h, which, flags & w.MF_BYPOSITION != 0) orelse return 0;
    const t = p.menu.items.items[p.i].text;
    const o = out orelse return @intCast(t.len);
    if (max <= 0) return @intCast(t.len);
    const k = @min(t.len, @as(usize, @intCast(max)) - 1);
    @memcpy(o[0..k], t[0..k]);
    o[k] = 0;
    return @intCast(k);
}

pub fn GetMenuItemInfoA(h: HANDLE, which: UINT, by_pos: BOOL, info: *MENUITEMINFOW) callconv(cc) BOOL {
    const wants_text = info.fMask & (MIIM_STRING | MIIM_TYPE) != 0;
    const out: ?[*]u8 = @ptrCast(info.dwTypeData);
    const cap = info.cch;
    info.dwTypeData = null;
    if (GetMenuItemInfoW(h, which, by_pos, info) == 0) {
        info.dwTypeData = @ptrCast(@alignCast(out));
        return 0;
    }
    info.dwTypeData = @ptrCast(@alignCast(out));
    if (!wants_text) return 1;
    const p = placeOf(h, which, by_pos != 0) orelse return 1;
    const it = p.menu.items.items[p.i];
    if (it.flags & w.MF_SEPARATOR != 0) return 1;
    // the text in bytes, as the A form counts:
    if (out) |o| if (cap > 0) {
        const k = @min(it.text.len, cap - 1);
        @memcpy(o[0..k], it.text[0..k]);
        o[k] = 0;
    };
    info.cch = @intCast(it.text.len);
    return 1;
}

pub fn SetMenuItemInfoA(h: HANDLE, which: UINT, by_pos: BOOL, info: *const MENUITEMINFOW) callconv(cc) BOOL {
    var copy = info.*;
    var wide: [512]u16 = undefined;
    // MFT_BITMAP, MFT_OWNERDRAW, MFT_SEPARATOR:
    const not_text = 0x4 | 0x100 | 0x800;
    const has_text = info.fMask & MIIM_STRING != 0 or (info.fMask & MIIM_TYPE != 0 and info.fType & not_text == 0);
    if (has_text) if (info.dwTypeData) |p| {
        const t = std.mem.span(@as([*:0]const u8, @ptrCast(p)));
        const n = w.toWide(t, wide[0 .. wide.len - 1]);
        wide[n] = 0;
        copy.dwTypeData = &wide;
        copy.cch = @intCast(n);
    };
    return SetMenuItemInfoW(h, which, by_pos, &copy);
}
