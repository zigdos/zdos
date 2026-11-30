// A window's frame (docs/GUI.md, Look): border, title bar, its
// buttons and title.
const std = @import("std");
const region = @import("region.zig");
const surface = @import("surface.zig");
const Scale = @import("scale.zig").Scale;
const theme = @import("theme.zig");
const fonts = @import("fonts.zig");
const Rect = region.Rect;
const Canvas = surface.Canvas;
const Theme = theme.Theme;

pub const Caption = enum { close, minimize, maximize, restore };
pub const State = enum { normal, hover, pressed };

pub fn border(s: Scale) i32 {
    return s.line(1);
}

pub fn titleHeight(s: Scale) i32 {
    return s.px(Theme.title_height);
}

// Button i (0 close, 1 minimize, 2 maximize) of a title bar whose
// top left is x, y
pub fn captionBox(s: Scale, x: i32, y: i32, i: usize) Rect {
    const left = 6 + @as(i32, @intCast(i)) * (Theme.caption_width + 2);
    const top = @divFloor(Theme.title_height - Theme.caption_height, 2);
    return s.rect(left, top, Theme.caption_width, Theme.caption_height).offset(x, y);
}

// Where n buttons end, for the title's room
pub fn captionEnd(s: Scale, n: usize) i32 {
    return s.px(6 + @as(i32, @intCast(n)) * (Theme.caption_width + 2) + 4);
}

// The buttons a window has, in their order
pub fn buttons(look: Look, out: *[3]Caption) usize {
    var n: usize = 0;
    out[n] = .close;
    n += 1;
    if (look.minimize) {
        out[n] = .minimize;
        n += 1;
    }
    if (look.maximize) {
        out[n] = if (look.maximized) .restore else .maximize;
        n += 1;
    }
    return n;
}

pub fn captionButton(c: *Canvas, s: Scale, t: *const Theme, box: Rect, kind: Caption, active: bool, st: State) void {
    const rad: f32 = @floatFromInt(s.px(Theme.radius));
    const close = kind == .close;
    // as the title's text:
    var ink = if (active) t.text else t.text_dim;
    // the title bar's color moved towards the text's:
    const bar = if (active) t.title_active else t.title_inactive;
    switch (st) {
        .normal => {},
        .hover, .pressed => {
            const deep = st == .pressed;
            const fill = if (close)
                (if (deep) surface.mix(t.error_, 0x000000, 80) else t.error_)
            else
                surface.mix(bar, t.text, if (deep) 72 else 36);
            c.fillRound(box, rad, fill);
            ink = if (close) 0xFFFFFF else t.text;
        },
    }
    // whole pixel widths, centred on pixels, for sharp lines:
    const w = @round(@max(1, s.size(1.25)));
    const odd: f32 = if (@mod(w, 2) == 1) 0.5 else 0;
    const cx = @floor(@as(f32, @floatFromInt(box.left + box.right)) / 2) + odd;
    const cy = @floor(@as(f32, @floatFromInt(box.top + box.bottom)) / 2) + odd;
    const h: f32 = @floatFromInt(s.px(4));
    switch (kind) {
        .close => {
            c.polyline(&.{ .{ cx - h, cy - h }, .{ cx + h, cy + h } }, w, ink);
            c.polyline(&.{ .{ cx - h, cy + h }, .{ cx + h, cy - h } }, w, ink);
        },
        .minimize => c.polyline(&.{ .{ cx - h, cy }, .{ cx + h, cy } }, w, ink),
        .maximize => c.polyline(&.{
            .{ cx - h, cy - h }, .{ cx + h, cy - h }, .{ cx + h, cy + h },
            .{ cx - h, cy + h }, .{ cx - h, cy - h },
        }, w, ink),
        .restore => {
            const k = @round(h / 2);
            c.polyline(&.{
                .{ cx - h, cy - h + k }, .{ cx + h - k, cy - h + k }, .{ cx + h - k, cy + h },
                .{ cx - h, cy + h },     .{ cx - h, cy - h + k },
            }, w, ink);
            c.polyline(&.{ .{ cx - h + k, cy - h + k }, .{ cx - h + k, cy - h }, .{ cx + h, cy - h }, .{ cx + h, cy + h - k }, .{ cx + h - k, cy + h - k } }, w, ink);
        },
    }
}

pub const Look = struct {
    active: bool,
    minimize: bool = true, // the window has the button
    maximize: bool = true,
    maximized: bool = false,
    hover: ?Caption = null, // the button under the pointer
    pressed: bool = false, // held on it
};

// Border, title bar, buttons and the title, centred in the room
// right of the buttons
pub fn draw(c: *Canvas, s: Scale, t: *const Theme, fs: *fonts.Fonts, frame: Rect, title: []const u8, look: Look) void {
    const b = border(s);
    c.frame(frame, b, if (look.active) t.border else t.border_inactive);
    const bar = Rect.xywh(frame.left + b, frame.top + b, frame.width() - 2 * b, titleHeight(s));
    c.fill(bar, if (look.active) t.title_active else t.title_inactive);
    var kinds: [3]Caption = undefined;
    const n = buttons(look, &kinds);
    for (kinds[0..n], 0..) |kind, i| {
        const st: State = if (look.hover) |hv| (if (hv == kind or (hv == .maximize and kind == .restore)) (if (look.pressed) .pressed else .hover) else .normal) else .normal;
        captionButton(c, s, t, captionBox(s, bar.left, bar.top, i), kind, look.active, st);
    }
    const f = fs.get(.{ .size = Theme.text_size, .weight = 600 }, s.dpi) catch return;
    const room = Rect{ .left = bar.left + captionEnd(s, n), .top = bar.top, .right = bar.right - s.px(8), .bottom = bar.bottom };
    if (room.isEmpty()) return;
    const tw = f.measure(title);
    // centred on the bar, moved right if the buttons are in the way:
    var x = bar.left + @divFloor(bar.width() - tw, 2);
    x = @max(x, room.left);
    const y = bar.top + @divFloor(bar.height() - (f.ascent + f.descent), 2) + f.ascent;
    // cut to the room:
    var rects: [16]Rect = undefined;
    var count: usize = 0;
    for (c.clips()) |r| {
        const k = r.intersect(room);
        if (k.isEmpty() or count == rects.len) continue;
        rects[count] = k;
        count += 1;
    }
    for (rects[0..count]) |r| {
        var one = Canvas.init(c.surface, null);
        one.whole = .{r};
        f.draw(&one, x, y, title, if (look.active) t.text else t.text_dim);
    }
}
