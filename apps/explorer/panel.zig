// The panel, a top window along the screen's edge: ZWIN takes its
// height off the work area
const std = @import("std");
const ex = @import("../explorer.zig");
const menu = @import("menu.zig");
const zdos = @import("../zdos/zdos.zig");
const sys = zdos.system;
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");
const popup = @import("popup.zig");
const desktop = @import("desktop.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;

pub const height = 32; // logical

var win: zwin.Window = undefined;

// The windows in the order first seen (activating keeps it)
var list: [64]zwin.WinInfo = undefined;
var count: usize = 0;

var buttons: [64]Rect = undefined;
var menu_button: Rect = .{};

// OVERFLOW: buttons that don't fit at their narrowest: a menu behind »
var more_button: Rect = .{};
var more_from: usize = 0; // the first window not shown
const more_hot = list.len + 2; // hot and pressed: »'s
var more_ids: [64]u32 = undefined; // the menu's windows, by row
var more_titles: [64][64]u8 = undefined;

var hot: ?usize = null; // a window's button; list.len: the menu's
var pressed: ?usize = null;

// THE KEYBOARD, as Windows' taskbar: Tab from the desktop to the
// menu button, the windows' buttons, the tray (layout, clock) and
// back; arrows within a part, Enter or Space presses
pub const Part = enum { menu, windows, tray };
var focus: ?Part = null;
var focus_window: usize = 0;
var focus_tray: usize = 0; // 0 the layout (when shown), 1 the clock
var clock_button: Rect = .{};

// KEYBOARD LAYOUT: the active one's name, empty with one loaded
var keyb: [8]u8 = undefined;
var keyb_len: usize = 0;
var keyb_button: Rect = .{};
const keyb_hot = list.len + 1; // hot and pressed: the layout's

fn keybNow(buf: *[8]u8) usize {
    var lb: [64]u8 = undefined;
    const loaded = sys.keybLoaded(&lb) catch return 0;
    if (std.mem.indexOfScalar(u8, loaded, ',') == null) return 0;
    const n = sys.keybName(sys.keybActive(), buf) orelse return 0;
    return n.len;
}

pub fn keybShown() bool {
    return keyb_len > 0;
}

// From the main loop: a switch (Ctrl+Space) repaints
pub fn keybTick() void {
    var b: [8]u8 = undefined;
    const n = keybNow(&b);
    if (n == keyb_len and std.mem.eql(u8, b[0..n], keyb[0..n])) return;
    if ((n > 0) != (keyb_len > 0)) return paint(); // the buttons' room
    paintRect(status());
}

// The loaded one after the active, as Ctrl+Space
fn keybNext() void {
    var lb: [64]u8 = undefined;
    const loaded = sys.keybLoaded(&lb) catch return;
    var nb: [8]u8 = undefined;
    const cur = sys.keybName(sys.keybActive(), &nb) orelse return;
    var it = std.mem.splitScalar(u8, loaded, ',');
    var first: ?[]const u8 = null;
    var next: ?[]const u8 = null;
    var seen = false;
    while (it.next()) |w| {
        if (first == null) first = w;
        if (seen) {
            next = w;
            break;
        }
        seen = std.ascii.eqlIgnoreCase(w, cur);
    }
    const want = next orelse first orelse return;
    var i: u32 = 0;
    while (i < sys.keybCount()) : (i += 1) {
        var b: [8]u8 = undefined;
        const n = sys.keybName(i, &b) orelse continue;
        if (std.ascii.eqlIgnoreCase(n, want)) {
            sys.keybSetActive(i) catch {};
            return paintRect(status());
        }
    }
}

// Its place: the screen's bottom, or top (Settings)
fn top() i32 {
    return if (ex.config.panel_top) 0 else ex.info.height - ex.s.px(height);
}

// The edge toward the windows, for its line and the buttons'
// marks (along the screen's edge they'd go unseen)
fn inner(r: Rect, thick: i32) Rect {
    if (ex.config.panel_top) return .{ .left = r.left, .top = r.bottom - thick, .right = r.right, .bottom = r.bottom };
    return .{ .left = r.left, .top = r.top, .right = r.right, .bottom = r.top + thick };
}

pub fn owns(id: u32) bool {
    return id == win.id;
}

pub fn menuButton() Rect {
    return menu_button;
}

pub fn create() !void {
    win = try ex.client.create(
        "",
        0,
        top(),
        ex.info.width,
        ex.s.px(height),
        zwin.Flag.popup | zwin.Flag.top,
    );

    windowsChanged();
}

pub fn relayout() void {
    ex.client.move(
        &win,
        0,
        top(),
        ex.info.width,
        ex.s.px(height),
    ) catch {};

    windowsChanged();
}

// A window with a button: shown or minimized, not hidden
fn isPanelWindow(w: zwin.WinInfo) bool {
    return w.state & (zwin.WinState.normal | zwin.WinState.tab) != 0 and w.state & (zwin.WinState.visible | zwin.WinState.minimized) != 0;
}

// By id, not by title or place in the list
fn sameWindow(a: zwin.WinInfo, b: zwin.WinInfo) bool {
    return a.id == b.id;
}

// old in ZWIN's list now, if it still has a button
fn findWindow(
    got: []const zwin.WinInfo,
    old: zwin.WinInfo,
) ?zwin.WinInfo {
    for (got) |w| {
        if (sameWindow(old, w) and isPanelWindow(w)) {
            return w;
        }
    }

    return null;
}

pub fn focusPart(p: Part) void {
    focus = p;
    if (p == .windows and count == 0) focus = .tray;
    focus_window = 0;
    focus_tray = if (keyb_len > 0) 0 else 1;
    ex.client.activate(&win) catch {};
    paint();
}

fn stepPart(back: bool) void {
    const f = focus orelse return;
    const next: ?Part = if (back) switch (f) {
        .menu => null,
        .windows => .menu,
        .tray => if (count > 0) .windows else .menu,
    } else switch (f) {
        .menu => if (count > 0) .windows else .tray,
        .windows => .tray,
        .tray => null,
    };
    if (next) |n| return focusPart(n);
    toDesktop(); // past either end
}

fn toDesktop() void {
    focus = null;
    paint();
    desktop.focusIn();
}

// The focused thing's rectangle
fn focusRect() Rect {
    const f = focus orelse return .{};
    return switch (f) {
        .menu => menu_button,
        .windows => if (focus_window < count and !buttons[focus_window].isEmpty()) buttons[focus_window] else more_button,
        .tray => if (focus_tray == 0) keyb_button else clock_button,
    };
}

fn press(i: usize) void {
    const w = list[i];
    // the active window's button minimizes it, as on Windows:
    if (w.state & zwin.WinState.active != 0 and
        w.state & zwin.WinState.tab == 0)
    {
        ex.client.minimizeWindow(w.id) catch {};
    } else {
        ex.client.focusWindow(w.id) catch {};
    }
}

fn keys(code: u32, mods: u32) void {
    const f = focus orelse return;
    const shift = mods & (zdos.Mod.left_shift | zdos.Mod.right_shift) != 0;
    switch (code) {
        0x0F => stepPart(shift),
        0xE04B, 0xE048, 0xE04D, 0xE050 => {
            const fwd = code == 0xE04D or code == 0xE050;
            switch (f) {
                .windows => focus_window = if (fwd) @min(focus_window + 1, count - 1) else focus_window -| 1,
                .tray => if (keyb_len > 0) {
                    focus_tray = if (fwd) 1 else 0;
                },
                .menu => {},
            }
            paint();
        },
        0x1C, 0xE01C, 0x39 => switch (f) {
            .menu => {
                menu.toggle();
                paintMenu();
            },
            .windows => if (focus_window < count) {
                if (focus_window >= more_from) openMore() else press(focus_window);
            },
            .tray => if (focus_tray == 0) keybNext(),
        },
        0x01 => toDesktop(), // Esc
        else => {},
    }
}

// The panel's buttons: framed windows of the middle layer and spaces
pub fn windowsChanged() void {
    var all: [96]zwin.WinInfo = undefined;
    const got = ex.client.windows(&all) catch return;

    // those still there kept in their place, the others dropped:
    var i: usize = 0;

    while (i < count) {
        if (findWindow(got, list[i])) |w| {
            list[i] = w;
            i += 1;
        } else {
            var j = i;

            while (j + 1 < count) : (j += 1) {
                list[j] = list[j + 1];
            }

            count -= 1;
        }
    }

    if (focus_window >= count) focus_window = count -| 1;
    if (focus == .windows and count == 0) focus = .tray;

    // the new ones after them (not in ZWIN's order):
    for (got) |w| {
        if (!isPanelWindow(w)) continue;

        var exists = false;

        for (list[0..count]) |old| {
            if (sameWindow(old, w)) {
                exists = true;
                break;
            }
        }

        if (!exists and count < list.len) {
            list[count] = w;
            count += 1;
        }
    }

    paint();
}

fn layout() void {
    const s = ex.s;
    const f = ex.ui() orelse return;

    // under the top line, the panel's height: logo, gap, "Menu":
    const mf = ex.font(Theme.text_size, 600) orelse f;
    menu_button = .{
        .top = if (ex.config.panel_top) 0 else s.line(1),
        .right = s.px(12 + 14 + 8 + 14) + mf.measure("Menu"),
        .bottom = s.px(height) - if (ex.config.panel_top) s.line(1) else 0,
    };

    // the line after the menu button in the middle of a gap, as
    // between two buttons:
    const gap = s.px(2);
    var x = separatorX() + s.line(1) + gap;
    keyb_len = keybNow(&keyb);
    const clock_room = clockRoom();

    // no button's old place kept:
    for (&buttons) |*b| {
        b.* = .{};
    }
    more_button = .{};
    more_from = count;

    // As Windows: each its title's width while all fit, else all
    // narrower alike (titles cut); below the narrowest, the rest
    // behind » at the end:
    const room = win.surface.width - clock_room - x;
    const narrowest = s.px(48);
    var natural: [64]i32 = undefined;
    var total: i32 = 0;
    for (list[0..count], 0..) |w, i| {
        natural[i] = @min(f.measure(w.title[0..w.title_len]), s.px(160)) +
            s.px(2 * Theme.button_padding) +
            (if (w.state & zwin.WinState.tab != 0) s.px(14) else 0);
        total += natural[i] + gap;
    }
    var shown = count;
    var each: ?i32 = null; // all alike, when shrunk
    if (total > room and count > 0) {
        const n: i32 = @intCast(count);
        if (@divFloor(room, n) - gap >= narrowest) {
            each = @divFloor(room, n) - gap;
        } else {
            // as many as fit beside »:
            const more_w = s.px(32);
            shown = @intCast(@max(0, @divFloor(room - more_w - gap, narrowest + gap)));
            each = narrowest;
            more_from = shown;
            more_button = Rect.xywh(x + @as(i32, @intCast(shown)) * (narrowest + gap), menu_button.top, more_w, menu_button.height());
        }
    }
    for (list[0..shown], 0..) |_, i| {
        const bw = each orelse natural[i];
        buttons[i] = Rect.xywh(x, menu_button.top, bw, menu_button.height());
        x += bw + gap;
    }
}

// The line between the menu button and the windows' buttons
fn separatorX() i32 {
    return menu_button.right + ex.s.px(2);
}

// The windows behind », a menu over the panel
fn openMore() void {
    var items: [64]popup.Item = undefined;
    var n: usize = 0;
    for (list[more_from..count]) |w| {
        if (n == items.len) break;
        const k = @min(w.title_len, more_titles[n].len);
        @memcpy(more_titles[n][0..k], w.title[0..k]);
        more_ids[n] = w.id;
        items[n] = .{ .label = if (k > 0) more_titles[n][0..k] else "(untitled)", .id = @intCast(n), .bold = w.state & zwin.WinState.active != 0 };
        n += 1;
    }
    if (n == 0) return;
    const y = if (ex.config.panel_top) ex.s.px(height) else top();
    popup.open(items[0..n], more_button.left, y, chosen);
}

fn chosen(id: u32) void {
    if (id >= more_ids.len) return;
    ex.client.focusWindow(more_ids[id]) catch {};
}

pub fn paint() void {
    paintIn(null);
}

// PARTS: only what changed, the rest as it was

// The clock's minute
pub fn paintClock() void {
    paintRect(.{ .left = @max(keyb_button.right, status().left), .top = 0, .right = win.surface.width, .bottom = win.surface.height });
}

// The menu opened or closed
pub fn paintMenu() void {
    paintRect(menu_button);
}

// The layout and the clock: right of the windows' buttons
fn status() Rect {
    return .{ .left = win.surface.width - clockRoom(), .top = 0, .right = win.surface.width, .bottom = win.surface.height };
}

fn clockRoom() i32 {
    return ex.s.px(80) + if (keyb_len > 0) ex.s.px(40) else 0;
}

// A hot or pressed thing's button
fn hotRect(h: ?usize) Rect {
    const i = h orelse return .{};
    if (i == list.len) return menu_button;
    if (i == keyb_hot) return keyb_button;
    if (i == more_hot) return more_button;
    return if (i < count) buttons[i] else .{};
}

fn paintRect(r: Rect) void {
    paintTwo(r, .{});
}

fn paintTwo(r1: Rect, r2: Rect) void {
    var only = gdi.Region.init(ex.a);
    defer only.deinit();
    only.add(r1) catch return paint();
    only.add(r2) catch return paint();
    if (only.rects.items.len > 0) paintIn(&only);
}

fn paintIn(part: ?*const gdi.Region) void {
    layout();

    const t = ex.t;
    const s = ex.s;

    var c = gdi.Canvas.init(&win.surface, part);

    const all = win.surface.bounds();

    c.fill(all, t.panel);

    // the line toward the windows:
    c.fill(inner(all, s.line(1)), t.border);

    const f = ex.ui() orelse return;

    const rad: f32 = @floatFromInt(s.px(Theme.radius));

    // the menu button, a piece of the panel: flat, its full
    // height, lit as the windows' buttons, open marked as active:
    const mf = ex.font(Theme.text_size, 600) orelse f;
    const open = menu.isOpen();
    // the face behind it, for the disk's hole:
    const face = if (open) t.face_hover else if (hot == list.len) gdi.mix(t.panel, t.face_hover, 128) else t.panel;
    c.fill(menu_button, face);
    if (open) c.fill(inner(menu_button, s.px(2)), t.focus);
    const lx = menu_button.left + s.px(12);
    disk(&c, lx, menu_button.top + @divFloor(menu_button.height() - s.px(14), 2), s.px(14), face, ex.t == &gdi.light);
    ex.textIn(&c, mf, menu_button, lx + s.px(14 + 8), "Menu", t.text);
    // and a line after it:
    c.fill(.{ .left = separatorX(), .top = s.px(7), .right = separatorX() + s.line(1), .bottom = all.bottom - s.px(6) }, t.border);

    if (!more_button.isEmpty()) {
        if (hot == more_hot) c.fill(more_button, gdi.mix(t.panel, t.face_hover, 128));
        ex.textIn(&c, f, more_button, more_button.left + @divFloor(more_button.width() - f.measure("\u{BB}"), 2), "\u{BB}", t.text);
    }

    for (list[0..count], 0..) |w, i| {
        const r = buttons[i];

        if (r.isEmpty()) continue;

        const active =
            w.state & zwin.WinState.active != 0;

        if (active) {
            c.fill(r, t.face_hover);
        } else if (hot == i) {
            c.fill(
                r,
                gdi.mix(t.panel, t.face_hover, 128),
            );
        }

        if (active) c.fill(inner(r, s.px(2)), t.focus);

        var x = r.left + s.px(Theme.button_padding);

        if (w.state & zwin.WinState.tab != 0) {
            // a space: a small screen mark:
            const m = Rect.xywh(
                x,
                r.top + @divFloor(
                    r.height() - s.px(8),
                    2,
                ),
                s.px(10),
                s.px(8),
            );

            c.frame(m, s.line(1), t.text_dim);

            x += s.px(14);
        }

        ex.textIn(
            &c,
            f,
            .{
                .left = x,
                .top = r.top,
                .right = r.right - s.px(Theme.button_padding),
                .bottom = r.bottom,
            },
            x,
            w.title[0..w.title_len],
            // inactive ones (minimized too) as inactive titles:
            if (active) t.text else t.text_dim,
        );
    }

    // the clock, right:
    const now = zdos.getTime();

    var tb: [16]u8 = undefined;

    const time = std.fmt.bufPrint(
        &tb,
        "{d:0>2}:{d:0>2}",
        .{ now.hour, now.minute },
    ) catch "";

    const cf = ex.fonts.get(
        .{
            .size = Theme.text_size,
            .weight = 500,
            .tabular = true,
        },
        s.dpi,
    ) catch f;

    const cw = cf.measure(time);

    ex.textIn(
        &c,
        cf,
        all,
        all.right - s.px(12) - cw,
        time,
        t.text,
    );
    clock_button = Rect.xywh(all.right - s.px(18) - cw, s.px(4), cw + s.px(12), s.px(height - 8));

    // the layout, before the clock:
    const right = all.right - s.px(28) - cw;
    keyb_button = .{};
    if (keyb_len > 0) {
        const name = keyb[0..keyb_len];
        const kw = mf.measure(name) + s.px(12);
        keyb_button = Rect.xywh(right + s.px(8) - kw, s.px(4), kw, s.px(height - 8));
        if (hot == keyb_hot) c.fillRound(keyb_button, rad, t.face_hover);
        ex.textIn(&c, mf, keyb_button, keyb_button.left + s.px(6), name, t.text);
    }

    // the keyboard's place:
    const fr = focusRect();
    if (!fr.isEmpty()) c.frameRound(fr, rad, @floatFromInt(s.line(2)), t.focus);

    if (part) |p| {
        for (p.rects.items) |r| ex.client.present(&win, r.intersect(all)) catch {};
    } else ex.client.present(&win, all) catch {};
}

// ZDOS's disk, size wide: a filled circle, a small hole in the face;
// on the light theme deeper, toward red (the yellow fades there)
fn disk(c: *gdi.Canvas, x: i32, y: i32, size: i32, face: u32, light: bool) void {
    const r = Rect.xywh(x, y, size, size);
    c.fillRound(r, @as(f32, @floatFromInt(size)) / 2, if (light) 0xE8590C else 0xFFC000);
    var hole: i32 = @max(2, @divFloor(size, 4));
    if (@mod(size - hole, 2) != 0) hole += 1; // centred on whole pixels
    const off = @divFloor(size - hole, 2);
    c.fillRound(Rect.xywh(x + off, y + off, hole, hole), @as(f32, @floatFromInt(hole)) / 2, face);
}

fn at(x: i32, y: i32) ?usize {
    if (menu_button.contains(x, y)) {
        return list.len;
    }

    if (keyb_button.contains(x, y)) {
        return keyb_hot;
    }

    if (more_button.contains(x, y)) {
        return more_hot;
    }

    for (list[0..count], 0..) |_, i| {
        if (buttons[i].contains(x, y)) {
            return i;
        }
    }

    return null;
}

pub fn event(e: zwin.Event) void {
    const K = zwin.EventKind;

    switch (e.kind) {
        K.mouse_move => {
            const h = at(e.x, e.y);

            if (h != hot) {
                const was = hot;
                hot = h;
                paintTwo(hotRect(was), hotRect(h));
            }
        },

        K.mouse_leave => {
            const was = hot;
            hot = null;
            paintRect(hotRect(was));
        },

        K.button_down => if (e.a == 1) {
            pressed = at(e.x, e.y);
        },

        K.button_up => if (e.a == 1) {
            const p = pressed orelse return;

            pressed = null;

            if (at(e.x, e.y) != p) return;

            if (p == list.len) {
                menu.toggle();
                paintMenu();
                return;
            }

            if (p == keyb_hot) return keybNext();
            if (p == more_hot) return openMore();
            press(p);
        },

        K.key_down => keys(e.a, e.b),

        // another window active: no focus shown here
        K.activate => if (e.a == 0 and focus != null) {
            focus = null;
            paint();
        },

        else => {},
    }
}
