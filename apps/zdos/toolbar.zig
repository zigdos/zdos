// A TOOLBAR for ZDOS's programs: flat buttons (icons, pictures or
// words), toggles, menu buttons, the overflow under ">>". The program
// passes its window's events to event, its timer to tick and the
// overflow menu's events to menu.event.
const std = @import("std");
const zdos = @import("zdos.zig");
const gdi = @import("gdi/gdi.zig");
const zwin = @import("zwin.zig");
const uikit = @import("ui.zig");
const popup = @import("popup.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const a = zdos.allocator;

pub const Kind = enum {
    button,
    toggle, // pressed and released by turns: checked
    dropdown, // a button with a menu: the program's, at menuAnchor
    separator,
    space, // room for the program's widget (width logical)
};

pub const Icon = enum {
    none,
    new,
    open,
    save,
    cut,
    copy,
    paste,
    undo,
    redo,
    find,
    zoom_in,
    zoom_out,
    fit,
    delete,
    plus,
    minus,
    back,
    forward,
    up,
    refresh,
    more,
    menu,
    check,
    close,
    pointer,
    line,
    rect,
    ellipse,
    grid,
    text,
};

pub const Item = struct {
    id: u32 = 0,
    kind: Kind = .button,
    icon: Icon = .none,
    image: ?*const gdi.Surface = null, // the program's, instead of icon
    // shown without an icon or image (kept: the program's)
    label: []const u8 = "",
    tip: []const u8 = "", // kept: the program's
    width: i32 = 0, // a space's, logical
    enabled: bool = true,
    checked: bool = false,
};

pub const Result = union(enum) {
    none,
    redraw,
    pressed: u32, // the item's id (a toggle: checked already flipped)
    dropdown: u32, // a dropdown's: the program opens its menu at menuAnchor
    overflow, // ">>": the program calls openOverflow
};

pub const height = 32; // logical, a toolbar's
const button = 28; // logical, an icon button's
const overflow_id = std.math.maxInt(u32);

pub const Bar = struct {
    rect: Rect = .{},
    items: std.ArrayListUnmanaged(Item) = .empty,
    rects: std.ArrayListUnmanaged(Rect) = .empty, // each item's, after layout
    shown: usize = 0, // items[0..shown] on the strip, the rest in >>
    more: Rect = .{}, // ">>"'s, empty when all fit
    hot: ?usize = null, // an item (items.len: >>)
    pressed: ?usize = null,
    hover_at: u64 = 0,
    tip_on: bool = false,
    menu: popup.Menu = .{}, // >>'s

    pub fn deinit(b: *Bar) void {
        b.menu.close();
        b.items.deinit(a);
        b.rects.deinit(a);
    }

    // Its items, all of them (their texts stay the program's)
    pub fn set(b: *Bar, items: []const Item) void {
        b.items.clearRetainingCapacity();
        b.items.appendSlice(a, items) catch {};
        b.hot = null;
        b.pressed = null;
    }

    pub fn find(b: *Bar, id: u32) ?*Item {
        for (b.items.items) |*it| {
            if (it.id == id and it.kind != .separator) return it;
        }
        return null;
    }

    // True: changed (a redraw due)
    pub fn setEnabled(b: *Bar, id: u32, on: bool) bool {
        const it = b.find(id) orelse return false;
        if (it.enabled == on) return false;
        it.enabled = on;
        return true;
    }

    pub fn setChecked(b: *Bar, id: u32, on: bool) bool {
        const it = b.find(id) orelse return false;
        if (it.checked == on) return false;
        it.checked = on;
        return true;
    }

    fn widthOf(b: *const Bar, u: *uikit.Ui, it: *const Item) i32 {
        _ = b;
        const s = u.s;
        return switch (it.kind) {
            .separator => s.px(9),
            .space => s.px(it.width),
            else => blk: {
                var w: i32 = s.px(button);
                if (it.icon == .none and it.image == null) {
                    const f = u.ui() orelse break :blk w;
                    w = @max(w, f.measure(it.label) + s.px(2 * Theme.button_padding));
                }
                if (it.kind == .dropdown) w += s.px(12);
                break :blk w;
            },
        };
    }

    // Each item's place; those past the end in >>
    pub fn layout(b: *Bar, u: *uikit.Ui) void {
        const s = u.s;
        b.rects.resize(a, b.items.items.len) catch return;
        const top = b.rect.top + @divFloor(b.rect.height() - s.px(button), 2);
        const bh = s.px(button);
        var total: i32 = s.px(4);
        for (b.items.items) |*it| total += b.widthOf(u, it) + s.px(2);
        const fits = b.rect.left + total <= b.rect.right;
        const end = if (fits) b.rect.right else b.rect.right - s.px(button + 4);
        var x = b.rect.left + s.px(4);
        b.shown = b.items.items.len;
        for (b.items.items, 0..) |*it, i| {
            const w = b.widthOf(u, it);
            if (x + w > end) {
                b.shown = i;
                break;
            }
            b.rects.items[i] = Rect.xywh(x, top, w, bh);
            x += w + s.px(2);
        }
        // a separator last: not shown
        while (b.shown > 0 and b.items.items[b.shown - 1].kind == .separator) b.shown -= 1;
        for (b.rects.items[b.shown..]) |*r| r.* = .{};
        b.more = if (b.shown < b.items.items.len) Rect.xywh(b.rect.right - s.px(button + 4), top, s.px(button), bh) else .{};
    }

    // Where the program's widget goes (a space); empty in >>
    pub fn spaceRect(b: *const Bar, id: u32) Rect {
        for (b.items.items[0..b.shown], 0..) |it, i| {
            if (it.kind == .space and it.id == id) return b.rects.items[i];
        }
        return .{};
    }

    // Under a dropdown, in the window: its menu's place (add the
    // window's x, y for popup.Menu.open)
    pub fn menuAnchor(b: *const Bar, id: u32) [2]i32 {
        for (b.items.items[0..b.shown], 0..) |it, i| {
            if (it.id == id) return .{ b.rects.items[i].left, b.rects.items[i].bottom };
        }
        return .{ b.more.left, b.more.bottom };
    }

    fn at(b: *const Bar, x: i32, y: i32) ?usize {
        if (b.more.contains(x, y)) return b.items.items.len;
        for (b.items.items[0..b.shown], 0..) |it, i| {
            if (it.kind == .separator or it.kind == .space) continue;
            if (b.rects.items[i].contains(x, y)) return i;
        }
        return null;
    }

    // DRAWING

    pub fn draw(b: *const Bar, c: *gdi.Canvas, u: *uikit.Ui) void {
        const t = u.t;
        const s = u.s;
        c.fill(b.rect, t.background);
        const rad: f32 = @floatFromInt(s.px(Theme.radius));
        for (b.items.items[0..b.shown], 0..) |*it, i| {
            const r = b.rects.items[i];
            switch (it.kind) {
                .space => continue,
                .separator => {
                    const x = r.left + @divFloor(r.width(), 2);
                    c.fill(.{ .left = x, .top = r.top + s.px(4), .right = x + s.line(1), .bottom = r.bottom - s.px(4) }, t.border);
                    continue;
                },
                else => {},
            }
            const hot = b.hot == i and it.enabled;
            const down = b.pressed == i and hot;
            if (down) c.fillRound(r, rad, t.face_pressed) else if (it.checked) c.fillRound(r, rad, gdi.mix(t.background, t.focus, 60)) else if (hot) c.fillRound(r, rad, uikit.flatHover(t));
            if (it.checked) c.frameRound(r, rad, @floatFromInt(s.line(1)), gdi.mix(t.background, t.focus, 160));
            const ink = if (!it.enabled) gdi.mix(t.background, t.text_dim, 140) else t.text;
            var face = r;
            if (it.kind == .dropdown) {
                face.right -= s.px(12);
                chevron(c, s, face.right + s.px(5), r.top + @divFloor(r.height(), 2), ink);
            }
            if (it.image) |img| {
                const iw = @min(img.width, face.width());
                const ih = @min(img.height, face.height());
                c.copyAlpha(img, 0, 0, Rect.xywh(face.left + @divFloor(face.width() - iw, 2), face.top + @divFloor(face.height() - ih, 2), iw, ih));
            } else if (it.icon != .none) {
                drawIcon(c, s, face, it.icon, ink);
            } else if (u.ui()) |f| {
                u.textMid(c, f, face, face.left + @divFloor(face.width() - f.measure(it.label), 2), it.label, ink);
            }
        }
        if (!b.more.isEmpty()) {
            const hot = b.hot == b.items.items.len;
            if (hot) c.fillRound(b.more, rad, uikit.flatHover(t));
            drawIcon(c, s, b.more, .more, t.text);
        }
    }

    // After everything else: the tooltip
    pub fn drawTip(b: *const Bar, c: *gdi.Canvas, u: *uikit.Ui) void {
        if (!b.tip_on) return;
        const i = b.hot orelse return;
        if (i == b.items.items.len) return u.tipAt(c, b.more, "More");
        const it = &b.items.items[i];
        const tip = if (it.tip.len > 0) it.tip else if (it.icon != .none or it.image != null) it.label else "";
        if (tip.len > 0) u.tipAt(c, b.rects.items[i], tip);
    }

    // The program's timer: true when a tooltip is due
    pub fn tick(b: *Bar, now: u64) bool {
        if (b.tip_on or b.hot == null or b.pressed != null or now -% b.hover_at < 600) return false;
        b.tip_on = true;
        return true;
    }

    // >> pressed: the hidden ones in a menu below it (look: the program's;
    // win: the bar's window, for the screen position)
    pub fn openOverflow(b: *Bar, look: popup.Look, win: *const zwin.Window, handler: popup.Handler) void {
        var list: [24]popup.Item = undefined;
        var n: usize = 0;
        for (b.items.items[b.shown..]) |it| {
            if (n == list.len) break;
            switch (it.kind) {
                .space => continue,
                .separator => {
                    if (n > 0 and !list[n - 1].separator) {
                        list[n] = .{ .separator = true };
                        n += 1;
                    }
                },
                else => {
                    list[n] = .{ .label = if (it.label.len > 0) it.label else it.tip, .id = it.id, .enabled = it.enabled, .checked = it.checked };
                    n += 1;
                },
            }
        }
        if (n > 0 and list[n - 1].separator) n -= 1;
        b.menu.open(look, list[0..n], win.x + b.more.left, win.y + b.more.bottom, handler);
    }

    // EVENTS

    pub fn event(b: *Bar, e: zwin.Event) Result {
        const K = zwin.EventKind;
        switch (e.kind) {
            K.mouse_move => {
                const h = b.at(e.x, e.y);
                if (h == b.hot) return .none;
                b.hot = h;
                b.hover_at = zdos.millis();
                b.tip_on = false;
                return .redraw;
            },
            K.mouse_leave => {
                if (b.hot == null and !b.tip_on) return .none;
                b.hot = null;
                b.tip_on = false;
                return .redraw;
            },
            K.button_down => {
                if (e.a != 1) return .none;
                const i = b.at(e.x, e.y) orelse return .none;
                b.tip_on = false;
                if (i == b.items.items.len) return .overflow;
                const it = &b.items.items[i];
                if (!it.enabled) return .none;
                // a dropdown's menu opens at once
                if (it.kind == .dropdown) return .{ .dropdown = it.id };
                b.pressed = i;
                return .redraw;
            },
            K.button_up => {
                const i = b.pressed orelse return .none;
                b.pressed = null;
                if (b.at(e.x, e.y) != i) return .redraw;
                const it = &b.items.items[i];
                if (it.kind == .toggle) it.checked = !it.checked;
                return .{ .pressed = it.id };
            },
            else => return .none,
        }
    }

    // Taking the mouse now (a button held)
    pub fn holding(b: *const Bar) bool {
        return b.pressed != null;
    }
};

fn chevron(c: *gdi.Canvas, s: gdi.Scale, x: i32, y: i32, ink: u32) void {
    const cx: f32 = @as(f32, @floatFromInt(x)) + 0.5;
    const cy: f32 = @as(f32, @floatFromInt(y)) + 0.5;
    const h: f32 = @floatFromInt(s.px(3));
    c.polyline(&.{ .{ cx - h, cy - h / 2 }, .{ cx, cy + h / 2 }, .{ cx + h, cy - h / 2 } }, @max(1.25, s.size(1.5)), ink);
}

// ICONS: strokes on a 16 x 16 grid in r's middle, as heavy as the
// kit's glyphs

const Pen = struct {
    c: *gdi.Canvas,
    x0: f32,
    y0: f32,
    u: f32, // a grid unit in pixels
    w: f32,
    ink: u32,

    fn p(pen: *const Pen, x: f32, y: f32) [2]f32 {
        return .{ pen.x0 + x * pen.u, pen.y0 + y * pen.u };
    }

    fn line(pen: *const Pen, pts: []const [2]f32) void {
        var buf: [24][2]f32 = undefined;
        const n = @min(pts.len, buf.len);
        for (pts[0..n], 0..) |q, i| buf[i] = pen.p(q[0], q[1]);
        pen.c.polyline(buf[0..n], pen.w, pen.ink);
    }

    // An arc from angle a0 to a1 (degrees, 0 at the right, clockwise
    // as the screen's y grows)
    fn arc(pen: *const Pen, cx: f32, cy: f32, r: f32, a0: f32, a1: f32) void {
        var buf: [24][2]f32 = undefined;
        const n = buf.len;
        for (0..n) |i| {
            const t = a0 + (a1 - a0) * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n - 1));
            const rad = t * std.math.pi / 180.0;
            buf[i] = pen.p(cx + r * @cos(rad), cy + r * @sin(rad));
        }
        pen.c.polyline(&buf, pen.w, pen.ink);
    }

    fn dot(pen: *const Pen, x: f32, y: f32, r: f32) void {
        const q = pen.p(x, y);
        const d: i32 = @intFromFloat(@max(2, @round(2 * r * pen.u)));
        pen.c.fillRound(Rect.xywh(@as(i32, @intFromFloat(@round(q[0]))) - @divFloor(d, 2), @as(i32, @intFromFloat(@round(q[1]))) - @divFloor(d, 2), d, d), @as(f32, @floatFromInt(d)) / 2, pen.ink);
    }
};

pub fn drawIcon(c: *gdi.Canvas, s: gdi.Scale, r: Rect, icon: Icon, ink: u32) void {
    const size: f32 = @floatFromInt(s.px(16));
    const pen: Pen = .{
        .c = c,
        .x0 = @floor(@as(f32, @floatFromInt(r.left)) + (@as(f32, @floatFromInt(r.width())) - size) / 2) + 0.5,
        .y0 = @floor(@as(f32, @floatFromInt(r.top)) + (@as(f32, @floatFromInt(r.height())) - size) / 2) + 0.5,
        .u = size / 16,
        .w = @round(@max(1.25, s.size(1.4)) * 4) / 4,
        .ink = ink,
    };
    switch (icon) {
        .none => {},
        .new => {
            pen.line(&.{ .{ 3, 1 }, .{ 10, 1 }, .{ 13, 4 }, .{ 13, 15 }, .{ 3, 15 }, .{ 3, 1 } });
            pen.line(&.{ .{ 10, 1 }, .{ 10, 4 }, .{ 13, 4 } });
        },
        .open => {
            pen.line(&.{ .{ 1, 13 }, .{ 1, 3 }, .{ 6, 3 }, .{ 7.5, 5 }, .{ 13, 5 }, .{ 13, 7 } });
            pen.line(&.{ .{ 1, 13 }, .{ 3.5, 7 }, .{ 15, 7 }, .{ 12.5, 13 }, .{ 1, 13 } });
        },
        .save => {
            pen.line(&.{ .{ 2, 2 }, .{ 12, 2 }, .{ 14, 4 }, .{ 14, 14 }, .{ 2, 14 }, .{ 2, 2 } });
            pen.line(&.{ .{ 5, 2 }, .{ 5, 6 }, .{ 11, 6 }, .{ 11, 2 } });
            pen.line(&.{ .{ 4.5, 14 }, .{ 4.5, 9.5 }, .{ 11.5, 9.5 }, .{ 11.5, 14 } });
        },
        .cut => {
            pen.arc(4.5, 12, 2.3, 0, 360);
            pen.arc(11.5, 12, 2.3, 0, 360);
            pen.line(&.{ .{ 6.2, 10.3 }, .{ 12, 1.5 } });
            pen.line(&.{ .{ 9.8, 10.3 }, .{ 4, 1.5 } });
        },
        .copy => {
            pen.line(&.{ .{ 5, 4 }, .{ 14, 4 }, .{ 14, 15 }, .{ 5, 15 }, .{ 5, 4 } });
            pen.line(&.{ .{ 11, 4 }, .{ 11, 1 }, .{ 2, 1 }, .{ 2, 12 }, .{ 5, 12 } });
        },
        .paste => {
            pen.line(&.{ .{ 5, 2.5 }, .{ 2.5, 2.5 }, .{ 2.5, 15 }, .{ 13.5, 15 }, .{ 13.5, 2.5 }, .{ 11, 2.5 } });
            pen.line(&.{ .{ 5, 1 }, .{ 11, 1 }, .{ 11, 4 }, .{ 5, 4 }, .{ 5, 1 } });
            pen.line(&.{ .{ 5.5, 8 }, .{ 10.5, 8 } });
            pen.line(&.{ .{ 5.5, 11 }, .{ 10.5, 11 } });
        },
        .undo => {
            pen.arc(8.5, 9, 5, 200, 450);
            pen.line(&.{ .{ 1.5, 3.5 }, .{ 3.8, 7.5 }, .{ 7.8, 5.6 } });
        },
        .redo => {
            pen.arc(7.5, 9, 5, 340, 90);
            pen.line(&.{ .{ 14.5, 3.5 }, .{ 12.2, 7.5 }, .{ 8.2, 5.6 } });
        },
        .find, .zoom_in, .zoom_out => {
            pen.arc(6.5, 6.5, 5, 0, 360);
            pen.line(&.{ .{ 10.2, 10.2 }, .{ 15, 15 } });
            if (icon != .find) pen.line(&.{ .{ 4, 6.5 }, .{ 9, 6.5 } });
            if (icon == .zoom_in) pen.line(&.{ .{ 6.5, 4 }, .{ 6.5, 9 } });
        },
        .fit => {
            pen.line(&.{ .{ 1, 5 }, .{ 1, 1 }, .{ 5, 1 } });
            pen.line(&.{ .{ 11, 1 }, .{ 15, 1 }, .{ 15, 5 } });
            pen.line(&.{ .{ 15, 11 }, .{ 15, 15 }, .{ 11, 15 } });
            pen.line(&.{ .{ 5, 15 }, .{ 1, 15 }, .{ 1, 11 } });
            pen.line(&.{ .{ 5, 5 }, .{ 11, 5 }, .{ 11, 11 }, .{ 5, 11 }, .{ 5, 5 } });
        },
        .delete => {
            pen.line(&.{ .{ 1.5, 3.5 }, .{ 14.5, 3.5 } });
            pen.line(&.{ .{ 6, 3.5 }, .{ 6, 1.5 }, .{ 10, 1.5 }, .{ 10, 3.5 } });
            pen.line(&.{ .{ 3, 3.5 }, .{ 4, 15 }, .{ 12, 15 }, .{ 13, 3.5 } });
            pen.line(&.{ .{ 6.5, 6.5 }, .{ 6.5, 12 } });
            pen.line(&.{ .{ 9.5, 6.5 }, .{ 9.5, 12 } });
        },
        .plus => {
            pen.line(&.{ .{ 8, 2 }, .{ 8, 14 } });
            pen.line(&.{ .{ 2, 8 }, .{ 14, 8 } });
        },
        .minus => pen.line(&.{ .{ 2, 8 }, .{ 14, 8 } }),
        .back => {
            pen.line(&.{ .{ 14, 8 }, .{ 2, 8 } });
            pen.line(&.{ .{ 7, 3 }, .{ 2, 8 }, .{ 7, 13 } });
        },
        .forward => {
            pen.line(&.{ .{ 2, 8 }, .{ 14, 8 } });
            pen.line(&.{ .{ 9, 3 }, .{ 14, 8 }, .{ 9, 13 } });
        },
        .up => {
            pen.line(&.{ .{ 8, 14 }, .{ 8, 2 } });
            pen.line(&.{ .{ 3, 7 }, .{ 8, 2 }, .{ 13, 7 } });
        },
        .refresh => {
            pen.arc(8, 8, 6, 300, 600);
            pen.line(&.{ .{ 14.5, 1.5 }, .{ 11.5, 3.2 }, .{ 13.5, 6 } });
        },
        .more => {
            pen.dot(3, 8, 1.2);
            pen.dot(8, 8, 1.2);
            pen.dot(13, 8, 1.2);
        },
        .menu => {
            pen.line(&.{ .{ 2, 3.5 }, .{ 14, 3.5 } });
            pen.line(&.{ .{ 2, 8 }, .{ 14, 8 } });
            pen.line(&.{ .{ 2, 12.5 }, .{ 14, 12.5 } });
        },
        .check => pen.line(&.{ .{ 2, 8.5 }, .{ 6, 12.5 }, .{ 14, 3.5 } }),
        .close => {
            pen.line(&.{ .{ 3, 3 }, .{ 13, 13 } });
            pen.line(&.{ .{ 13, 3 }, .{ 3, 13 } });
        },
        .pointer => pen.line(&.{ .{ 3, 1 }, .{ 3, 14 }, .{ 6.5, 10.5 }, .{ 9, 15 }, .{ 11, 14 }, .{ 8.5, 9.5 }, .{ 13, 9.5 }, .{ 3, 1 } }),
        .line => {
            pen.line(&.{ .{ 2.5, 13.5 }, .{ 13.5, 2.5 } });
            pen.dot(2.5, 13.5, 1.3);
            pen.dot(13.5, 2.5, 1.3);
        },
        .rect => pen.line(&.{ .{ 1.5, 3.5 }, .{ 14.5, 3.5 }, .{ 14.5, 12.5 }, .{ 1.5, 12.5 }, .{ 1.5, 3.5 } }),
        .ellipse => pen.arc(8, 8, 6.5, 0, 360),
        .grid => {
            for ([_]f32{ 1.5, 6, 10, 14.5 }) |k| {
                pen.line(&.{ .{ k, 1.5 }, .{ k, 14.5 } });
                pen.line(&.{ .{ 1.5, k }, .{ 14.5, k } });
            }
        },
        .text => {
            pen.line(&.{ .{ 2, 3.5 }, .{ 2, 1.5 }, .{ 14, 1.5 }, .{ 14, 3.5 } });
            pen.line(&.{ .{ 8, 1.5 }, .{ 8, 14.5 } });
            pen.line(&.{ .{ 5.5, 14.5 }, .{ 10.5, 14.5 } });
        },
    }
}
