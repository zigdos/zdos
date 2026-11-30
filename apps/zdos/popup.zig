// CONTEXT MENUS for ZDOS's programs: a popup window of rows at a point;
// a row chosen calls the handler with its id. Esc, a click elsewhere
// or another window active close it. A program passes its events for
// the menu's window (owns) to event.
const std = @import("std");
const zdos = @import("zdos.zig");
const gdi = @import("gdi/gdi.zig");
const zwin = @import("zwin.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;

pub const Item = struct {
    label: []const u8 = "", // a tab before the keys' text
    id: u32 = 0,
    enabled: bool = true,
    separator: bool = false,
    bold: bool = false, // the default action (Open)
    checked: bool = false, // a dot before it (Sort by's choice)
    sub: []const Item = &.{}, // a submenu, at its right (one level)
};

pub const Handler = *const fn (id: u32) void;

// What it draws with: the program's
pub const Look = struct {
    client: *zwin.Client,
    theme: *const Theme,
    scale: gdi.Scale,
    font: *gdi.Font,
    bold: ?*gdi.Font = null,
    screen_w: i32,
    screen_h: i32,
};

pub const Menu = struct {
    win: ?zwin.Window = null,
    look: Look = undefined,
    items: [24]Item = undefined,
    count: usize = 0,
    hot: ?usize = null,
    handler: ?Handler = null,
    opened_at: u64 = 0,
    // pressed in it: the release of the button that opened it isn't a
    // choice
    pressed: bool = false,
    // SUBMENUS: their items kept here (a caller's may be gone), the
    // open one a window of its own, never active (the keys stay here)
    subs: [48]Item = undefined,
    sub_count: usize = 0,
    child: ?*Menu = null,
    child_of: ?usize = null, // the row it belongs to
    parent: ?*Menu = null,
    // A menu bar's: Left, Right with no submenu to take them (the
    // next menu of the bar)
    side: ?*const fn (right: bool) void = null,

    pub fn owns(m: *const Menu, id: u32) bool {
        if (m.child) |c| if (c.owns(id)) return true;
        return if (m.win) |w| w.id == id else false;
    }

    fn root(m: *Menu) *Menu {
        return if (m.parent) |p| p.root() else m;
    }

    fn closeChild(m: *Menu) void {
        const c = m.child orelse return;
        c.close();
        zdos.allocator.destroy(c);
        m.child = null;
        m.child_of = null;
    }

    // Row i's submenu at its right
    fn openChild(m: *Menu, i: usize) void {
        if (m.child_of == i) return;
        m.closeChild();
        const it = m.items[i];
        if (it.sub.len == 0 or !it.enabled) return;
        const c = zdos.allocator.create(Menu) catch return;
        c.* = .{ .parent = m };
        const w = m.win orelse return;
        const r = m.rowRect(i);
        c.place(m.look, it.sub, w.x + w.surface.width - m.look.scale.px(4), w.y + r.top - m.look.scale.px(4), m.handler.?, w.x);
        if (c.win == null) {
            zdos.allocator.destroy(c);
            return;
        }
        m.child = c;
        m.child_of = i;
    }

    pub fn isOpen(m: *const Menu) bool {
        return m.win != null;
    }

    pub fn close(m: *Menu) void {
        m.closeChild();
        if (m.win) |*w| m.look.client.destroy(w);
        m.win = null;
        m.hot = null;
    }

    fn rowH(m: *const Menu, it: *const Item) i32 {
        return if (it.separator) m.look.scale.px(9) else m.look.scale.px(Theme.row_height + 2);
    }

    // At x, y on the screen (moved to fit)
    pub fn open(m: *Menu, look: Look, list: []const Item, x: i32, y: i32, h: Handler) void {
        m.close();
        m.place(look, list, x, y, h, null);
        if (m.win) |*w| look.client.activate(w) catch {};
    }

    // left: a submenu's parent's left edge (no room at the right: at
    // its left side)
    fn place(m: *Menu, look: Look, list: []const Item, x: i32, y: i32, h: Handler, left: ?i32) void {
        m.look = look;
        m.count = @min(list.len, m.items.len);
        @memcpy(m.items[0..m.count], list[0..m.count]);
        m.sub_count = 0;
        for (m.items[0..m.count]) |*it| {
            const n = @min(it.sub.len, m.subs.len - m.sub_count);
            @memcpy(m.subs[m.sub_count..][0..n], it.sub[0..n]);
            it.sub = m.subs[m.sub_count..][0..n];
            m.sub_count += n;
        }
        m.handler = h;
        m.pressed = false;
        const s = look.scale;
        const f = look.font;
        var w: i32 = s.px(160);
        var height: i32 = s.px(8);
        for (m.items[0..m.count]) |*it| {
            height += m.rowH(it);
            const tab = std.mem.indexOfScalar(u8, it.label, '\t');
            var tw = f.measure(if (tab) |k| it.label[0..k] else it.label) + s.px(48);
            if (tab) |k| tw += f.measure(it.label[k + 1 ..]) + s.px(32);
            w = @max(w, tw);
        }
        var px = x;
        var py = y;
        if (px + w > look.screen_w) px = @max(0, if (left) |l| l - w + s.px(4) else x - w);
        if (py + height > look.screen_h) py = @max(0, if (left != null) look.screen_h - height else y - height);
        m.win = look.client.create("", px, py, w, height, zwin.Flag.popup | zwin.Flag.top) catch return;
        m.opened_at = zdos.millis();
        m.paint();
    }

    fn rowRect(m: *const Menu, i: usize) Rect {
        const s = m.look.scale;
        var y = s.px(4);
        for (m.items[0..i]) |*it| y += m.rowH(it);
        return Rect.xywh(s.px(4), y, m.win.?.surface.width - s.px(8), m.rowH(&m.items[i]));
    }

    fn paint(m: *Menu) void {
        const w = &(m.win orelse return);
        const t = m.look.theme;
        const s = m.look.scale;
        var c = gdi.Canvas.init(&w.surface, null);
        const all = w.surface.bounds();
        c.fill(all, t.field);
        c.frame(all, s.line(1), t.border);
        const f = m.look.font;
        const bf = m.look.bold orelse f;
        for (m.items[0..m.count], 0..) |*it, i| {
            const r = m.rowRect(i);
            if (it.separator) {
                c.fill(.{ .left = r.left + s.px(4), .top = r.top + s.px(4), .right = r.right - s.px(4), .bottom = r.top + s.px(4) + s.line(1) }, t.border);
                continue;
            }
            const is_hot = (m.hot == i or m.child_of == i) and it.enabled;
            if (is_hot) c.fillRound(r, @floatFromInt(s.px(Theme.radius)), t.selection);
            const ink = if (!it.enabled) t.text_dim else if (is_hot) t.selection_text else t.text;
            const tab = std.mem.indexOfScalar(u8, it.label, '\t');
            textIn(&c, if (it.bold) bf else f, r, r.left + s.px(14), if (tab) |k| it.label[0..k] else it.label, ink);
            if (tab) |k| {
                const keys = it.label[k + 1 ..];
                textIn(&c, f, r, r.right - s.px(12) - f.measure(keys), keys, if (is_hot) ink else t.text_dim);
            }
            if (it.checked) {
                const d = s.px(6);
                c.fillRound(Rect.xywh(r.left + s.px(4), r.top + @divFloor(r.height() - d, 2), d, d), @as(f32, @floatFromInt(d)) / 2, ink);
            }
            // a submenu's: a small ">" at the right
            if (it.sub.len > 0) {
                const cx: f32 = @floatFromInt(r.right - s.px(12));
                const cy: f32 = @floatFromInt(r.top + @divFloor(r.height(), 2));
                const k: f32 = @floatFromInt(s.px(3));
                c.polyline(&.{ .{ cx - k, cy - 2 * k }, .{ cx + k, cy }, .{ cx - k, cy + 2 * k } }, @max(1.0, k / 2), ink);
            }
        }
        m.look.client.present(w, all) catch {};
    }

    fn at(m: *const Menu, y: i32) ?usize {
        for (m.items[0..m.count], 0..) |it, i| {
            if (it.separator) continue;
            const r = m.rowRect(i);
            if (y >= r.top and y < r.bottom) return i;
        }
        return null;
    }

    // A row chosen: a submenu's opens, else the whole menu closes and
    // the handler gets its id
    fn choose(m: *Menu, i: usize) void {
        const it = m.items[i];
        if (!it.enabled or it.separator) return;
        if (it.sub.len > 0) {
            m.openChild(i);
            if (m.child) |c| {
                c.hot = c.first();
                c.paint();
            }
            return;
        }
        const top = m.root();
        const h = top.handler;
        top.close();
        if (h) |f| f(it.id);
    }

    fn first(m: *const Menu) ?usize {
        for (m.items[0..m.count], 0..) |it, i| {
            if (!it.separator and it.enabled) return i;
        }
        return null;
    }

    pub fn event(m: *Menu, e: zwin.Event) void {
        const K = zwin.EventKind;
        // the submenu's own window:
        if (m.child) |c| if (c.owns(e.window)) {
            if (e.kind == K.mouse_move) {
                // back on the row it belongs to, as it was
                if (m.hot != m.child_of) {
                    m.hot = m.child_of;
                    m.paint();
                }
            }
            return c.event(e);
        };
        switch (e.kind) {
            K.mouse_move => {
                const h = m.at(e.y);
                if (h != m.hot) {
                    m.hot = h;
                    // on a row with a submenu: open, else none
                    if (h) |i| m.openChild(i) else {}
                    if (h != null and m.items[h.?].sub.len == 0) m.closeChild();
                    m.paint();
                }
            },
            K.mouse_leave => if (m.child == null) {
                m.hot = null;
                m.paint();
            },
            K.button_down => m.pressed = true,
            K.button_up => if (m.pressed or m.parent != null) if (m.at(e.y)) |i| m.choose(i),
            K.key_down => m.key(e.a),
            K.activate => if (e.a == 0 and zdos.millis() - m.opened_at > 300) m.close(),
            else => {},
        }
    }

    // The keys: the open submenu's first (Left or Esc closes it)
    fn key(m: *Menu, code: u32) void {
        if (m.child) |c| if (c.hot != null) {
            if (code == 0x01 or code == 0xE04B) {
                m.closeChild();
                m.paint();
                return;
            }
            return c.key(code);
        };
        switch (code) {
            0x01 => m.root().close(),
            0xE048, 0xE050 => {
                var i: usize = m.hot orelse (if (code == 0xE048) 0 else m.count - 1);
                for (0..m.count) |_| {
                    i = if (code == 0xE048) (if (i == 0) m.count - 1 else i - 1) else (i + 1) % m.count;
                    if (!m.items[i].separator and m.items[i].enabled) break;
                }
                m.hot = i;
                m.closeChild();
                m.paint();
            },
            0xE04D => {
                if (m.hot) |i| if (m.items[i].sub.len > 0) return m.choose(i);
                if (m.root().side) |f| f(true);
            },
            0xE04B => if (m.parent == null) if (m.side) |f| f(false),
            0x1C, 0xE01C => if (m.hot) |i| m.choose(i),
            else => {},
        }
    }
};

// Text centred in r's height at x, cut to r
fn textIn(c: *gdi.Canvas, f: *gdi.Font, r: Rect, x: i32, text: []const u8, color: u32) void {
    var clip = gdi.Region.init(zdos.allocator);
    defer clip.deinit();
    clip.set(r) catch return;
    var sub = gdi.Canvas.init(c.surface, &clip);
    const y = r.top + @divFloor(r.height() - (f.ascent + f.descent), 2) + f.ascent;
    f.draw(&sub, x, y, text, color);
}
