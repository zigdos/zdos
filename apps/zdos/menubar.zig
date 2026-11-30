// A MENU BAR for ZDOS's programs, with Windows' keys (Alt, F10,
// Alt+letter). The program passes its window's events to event and
// the open menu's to popup.event; a row chosen calls its handler.
const std = @import("std");
const zdos = @import("zdos.zig");
const gdi = @import("gdi/gdi.zig");
const zwin = @import("zwin.zig");
const uikit = @import("ui.zig");
const popup = @import("popup.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;

pub const Menu = struct {
    label: []const u8, // "&File": F its key with Alt
    items: []const popup.Item,
};

pub const Result = enum { none, redraw };

pub const height = Theme.row_height + 6; // logical
const max_menus = 16;

// The one whose menu is open (popup's side has no context)
var current: ?*MenuBar = null;

pub const MenuBar = struct {
    rect: Rect = .{},
    menus: []const Menu = &.{}, // the program's, kept
    rects: [max_menus]Rect = undefined,
    count: usize = 0,
    hot: ?usize = null,
    open: ?usize = null,
    keys: bool = false, // Alt or F10: the keys its, the letters marked
    alt_alone: bool = false, // Alt down, nothing since
    popup: popup.Menu = .{},
    // what opening needs, the program's (setup):
    look: ?popup.Look = null,
    win: ?*const zwin.Window = null,
    handler: ?popup.Handler = null,

    pub fn setup(mb: *MenuBar, look: popup.Look, win: *const zwin.Window, handler: popup.Handler) void {
        mb.look = look;
        mb.win = win;
        mb.handler = handler;
    }

    pub fn deinit(mb: *MenuBar) void {
        mb.popup.close();
        if (current == mb) current = null;
    }

    pub fn owns(mb: *const MenuBar, id: u32) bool {
        return mb.popup.owns(id);
    }

    // "&File": "File", the key 'F'
    fn plain(label: []const u8, buf: []u8) struct { text: []const u8, key: u8, at: ?usize } {
        var n: usize = 0;
        var key: u8 = 0;
        var mark: ?usize = null;
        var i: usize = 0;
        while (i < label.len and n < buf.len) : (i += 1) {
            if (label[i] == '&' and i + 1 < label.len and label[i + 1] != '&') {
                key = std.ascii.toUpper(label[i + 1]);
                mark = n;
                continue;
            }
            if (label[i] == '&') i += 1;
            buf[n] = label[i];
            n += 1;
        }
        return .{ .text = buf[0..n], .key = key, .at = mark };
    }

    pub fn layout(mb: *MenuBar, u: *uikit.Ui) void {
        const s = u.s;
        const f = u.ui() orelse return;
        mb.count = @min(mb.menus.len, max_menus);
        var x = mb.rect.left + s.px(4);
        for (mb.menus[0..mb.count], 0..) |m, i| {
            var b: [64]u8 = undefined;
            const w = f.measure(plain(m.label, &b).text) + s.px(2 * Theme.button_padding);
            mb.rects[i] = .{ .left = x, .top = mb.rect.top + s.px(2), .right = x + w, .bottom = mb.rect.bottom - s.px(2) };
            x += w;
        }
    }

    fn at(mb: *const MenuBar, x: i32, y: i32) ?usize {
        for (mb.rects[0..mb.count], 0..) |r, i| {
            if (r.contains(x, y)) return i;
        }
        return null;
    }

    // The menu closed on its own (a choice, Esc, a click elsewhere)
    fn sync(mb: *MenuBar) bool {
        if (mb.open == null or mb.popup.isOpen()) return false;
        mb.open = null;
        mb.keys = false;
        if (current == mb) current = null;
        return true;
    }

    pub fn draw(mb: *MenuBar, c: *gdi.Canvas, u: *uikit.Ui) void {
        _ = mb.sync();
        const t = u.t;
        const s = u.s;
        c.fill(mb.rect, t.background);
        const f = u.ui() orelse return;
        const rad: f32 = @floatFromInt(s.px(Theme.radius));
        for (mb.menus[0..mb.count], 0..) |m, i| {
            const r = mb.rects[i];
            if (mb.open == i) c.fillRound(r, rad, t.face_pressed) else if (mb.hot == i) c.fillRound(r, rad, uikit.flatHover(t));
            var b: [64]u8 = undefined;
            const p = plain(m.label, &b);
            const x = r.left + s.px(Theme.button_padding);
            u.textMid(c, f, r, x, p.text, t.text);
            // the key's letter underlined while the keys are the bar's
            if ((mb.keys or mb.alt_alone) and p.at != null) {
                const k = p.at.?;
                const x0 = x + f.measure(p.text[0..k]);
                const x1 = x + f.measure(p.text[0 .. k + 1]);
                const y = r.top + @divFloor(r.height() - (f.ascent + f.descent), 2) + f.ascent + s.px(2);
                c.fill(.{ .left = x0, .top = y, .right = x1, .bottom = y + s.line(1) }, t.text);
            }
        }
    }

    pub fn openMenu(mb: *MenuBar, i: usize) void {
        const look = mb.look orelse return;
        const win = mb.win orelse return;
        const h = mb.handler orelse return;
        if (i >= mb.count) return;
        const r = mb.rects[i];
        mb.popup.open(look, mb.menus[i].items, win.x + r.left, win.y + r.bottom, h);
        mb.popup.side = &side;
        mb.popup.hot = if (mb.keys) firstRow(mb.menus[i].items) else null;
        mb.open = i;
        mb.hot = i;
        current = mb;
    }

    pub fn close(mb: *MenuBar) void {
        mb.popup.close();
        mb.open = null;
        mb.keys = false;
        if (current == mb) current = null;
    }

    fn firstRow(items: []const popup.Item) ?usize {
        for (items, 0..) |it, i| {
            if (!it.separator and it.enabled) return i;
        }
        return null;
    }

    fn side(right: bool) void {
        const mb = current orelse return;
        const i = mb.open orelse return;
        if (mb.count == 0) return;
        mb.keys = true;
        mb.openMenu(if (right) (i + 1) % mb.count else (i + mb.count - 1) % mb.count);
    }

    fn step(mb: *MenuBar, d: isize) void {
        if (mb.count == 0) return;
        const cur: isize = @intCast(mb.hot orelse 0);
        const n: isize = @intCast(mb.count);
        mb.hot = @intCast(@mod(cur + d, n));
    }

    pub fn event(mb: *MenuBar, e: zwin.Event) Result {
        const K = zwin.EventKind;
        const M = zdos.Mod;
        var changed = mb.sync();
        switch (e.kind) {
            K.mouse_move => {
                const h = mb.at(e.x, e.y);
                // a menu open: the one under the pointer instead
                if (mb.open) |o| if (h) |k| if (k != o) {
                    mb.openMenu(k);
                    return .redraw;
                };
                if (h == mb.hot or mb.open != null) return if (changed) .redraw else .none;
                mb.hot = h;
                return .redraw;
            },
            K.mouse_leave => {
                if (mb.open != null or mb.keys or mb.hot == null) return if (changed) .redraw else .none;
                mb.hot = null;
                return .redraw;
            },
            K.button_down => {
                const k = mb.at(e.x, e.y) orelse {
                    if (mb.keys) {
                        mb.keys = false;
                        changed = true;
                    }
                    return if (changed) .redraw else .none;
                };
                if (e.a != 1) return .none;
                if (mb.open == k) mb.close() else mb.openMenu(k);
                return .redraw;
            },
            K.key_down => {
                mb.alt_alone = false;
                const alt = e.b & (M.left_alt | M.right_alt) != 0;
                if (e.a == 0x38 or e.a == 0xE038) {
                    mb.alt_alone = true;
                    return .redraw;
                }
                // F10: the keys the bar's, or not
                if (e.a == 0x44) {
                    mb.keys = !mb.keys;
                    mb.hot = if (mb.keys) 0 else null;
                    return .redraw;
                }
                // Alt and a menu's letter:
                if (alt) {
                    const vk = zdos.win32.virtualKey(@truncate(e.a));
                    for (mb.menus[0..mb.count], 0..) |m, i| {
                        var b: [64]u8 = undefined;
                        const p = plain(m.label, &b);
                        if (p.key != 0 and p.key == vk) {
                            mb.keys = true;
                            mb.openMenu(i);
                            return .redraw;
                        }
                    }
                    return if (changed) .redraw else .none;
                }
                if (!mb.keys) return if (changed) .redraw else .none;
                switch (e.a) {
                    0xE04B => mb.step(-1),
                    0xE04D => mb.step(1),
                    0xE050, 0x1C, 0xE01C => if (mb.hot) |h| mb.openMenu(h),
                    0x01 => {
                        mb.keys = false;
                        mb.hot = null;
                    },
                    else => {
                        // any other key: back to the window's
                        mb.keys = false;
                        mb.hot = null;
                        return .redraw;
                    },
                }
                return .redraw;
            },
            K.key_up => {
                if ((e.a == 0x38 or e.a == 0xE038) and mb.alt_alone) {
                    mb.alt_alone = false;
                    mb.keys = !mb.keys;
                    mb.hot = if (mb.keys) 0 else null;
                    return .redraw;
                }
                if (mb.alt_alone and (e.a == 0x38 or e.a == 0xE038)) mb.alt_alone = false;
                return if (changed) .redraw else .none;
            },
            K.activate => {
                if (e.a == 0 and mb.open == null and (mb.keys or mb.alt_alone)) {
                    mb.keys = false;
                    mb.alt_alone = false;
                    mb.hot = null;
                    return .redraw;
                }
                return if (changed) .redraw else .none;
            },
            else => return if (changed) .redraw else .none,
        }
    }

    // The keys the bar's now: the program's keys wait
    pub fn hasKeys(mb: *const MenuBar) bool {
        return mb.keys or mb.open != null;
    }
};
