// SCROLL BARS as ZDOS draws them, for USER's windows and controls
// and ZDOS's programs: arrows at the ends, the track between, a round
// thumb its size the page's share
const std = @import("std");
const Rect = @import("region.zig").Rect;
const surface = @import("surface.zig");
const Canvas = surface.Canvas;
const Scale = @import("scale.zig").Scale;
const Theme = @import("theme.zig").Theme;

// What it scrolls: min..max, a page of it seen from pos
pub const Bar = struct {
    min: i32 = 0,
    max: i32 = 0,
    page: u32 = 0,
    pos: i32 = 0,
    enabled: bool = true,

    // How far pos may go above min
    pub fn room(b: Bar) i32 {
        const span = b.max - b.min + 1;
        const page: i32 = @intCast(@min(b.page, @as(u32, @intCast(@max(span, 0)))));
        return @max(0, span - @max(page, 1));
    }
};

pub const Part = enum { none, up, down, page_up, page_down, thumb };

pub const Geo = struct { up: Rect, down: Rect, track: Rect, thumb: Rect };

pub fn thickness(s: Scale) i32 {
    return s.px(14);
}

pub fn geo(r: Rect, vertical: bool, b: Bar, s: Scale) Geo {
    const t = if (vertical) r.width() else r.height();
    const len = if (vertical) r.height() else r.width();
    const side = @min(t, @divFloor(len, 2));
    var g: Geo = undefined;
    if (vertical) {
        g.up = Rect.xywh(r.left, r.top, r.width(), side);
        g.down = Rect.xywh(r.left, r.bottom - side, r.width(), side);
        g.track = .{ .left = r.left, .top = g.up.bottom, .right = r.right, .bottom = g.down.top };
    } else {
        g.up = Rect.xywh(r.left, r.top, side, r.height());
        g.down = Rect.xywh(r.right - side, r.top, side, r.height());
        g.track = .{ .left = g.up.right, .top = r.top, .right = g.down.left, .bottom = r.bottom };
    }
    const track_len = if (vertical) g.track.height() else g.track.width();
    const span = @max(1, b.max - b.min + 1);
    var thumb_len: i32 = if (b.page == 0) t else @intCast(@divFloor(@as(i64, track_len) * @min(b.page, @as(u32, @intCast(span))), span));
    thumb_len = std.math.clamp(thumb_len, @min(s.px(16), track_len), track_len);
    const free = b.room();
    const at: i32 = if (free == 0) 0 else @intCast(@divFloor(@as(i64, track_len - thumb_len) * (b.pos - b.min), free));
    g.thumb = if (vertical) Rect.xywh(g.track.left, g.track.top + at, g.track.width(), thumb_len) else Rect.xywh(g.track.left + at, g.track.top, thumb_len, g.track.height());
    return g;
}

pub fn hit(r: Rect, vertical: bool, b: Bar, s: Scale, x: i32, y: i32) Part {
    if (!r.contains(x, y) or !b.enabled) return .none;
    const g = geo(r, vertical, b, s);
    if (g.up.contains(x, y)) return .up;
    if (g.down.contains(x, y)) return .down;
    if (g.thumb.contains(x, y)) return .thumb;
    const before = if (vertical) y < g.thumb.top else x < g.thumb.left;
    return if (before) .page_up else .page_down;
}

// The pos for the thumb's leading edge at track offset at (dragging)
pub fn posAt(r: Rect, vertical: bool, b: Bar, s: Scale, at: i32) i32 {
    const g = geo(r, vertical, b, s);
    const track_len = if (vertical) g.track.height() else g.track.width();
    const thumb_len = if (vertical) g.thumb.height() else g.thumb.width();
    const span = track_len - thumb_len;
    if (span <= 0) return b.min;
    const k = std.math.clamp(at, 0, span);
    return b.min + @as(i32, @intCast(@divFloor(@as(i64, k) * b.room() + @divFloor(span, 2), span)));
}

fn arrow(c: *Canvas, r: Rect, vertical: bool, up: bool, color: u32, s: Scale) void {
    const h: f32 = @floatFromInt(@max(2, s.px(3)));
    const lw = @round(@max(1, s.size(1.25)));
    const cx: f32 = @as(f32, @floatFromInt(r.left + @divFloor(r.width(), 2))) + 0.5;
    const cy: f32 = @as(f32, @floatFromInt(r.top + @divFloor(r.height(), 2))) + 0.5;
    const d: f32 = if (up) -h / 2 else h / 2;
    if (vertical) {
        c.polyline(&.{ .{ cx - h, cy - d }, .{ cx, cy + d }, .{ cx + h, cy - d } }, lw, color);
    } else c.polyline(&.{ .{ cx - d, cy - h }, .{ cx + d, cy }, .{ cx - d, cy + h } }, lw, color);
}

// r in the canvas's coordinates; over: the part under the pointer;
// pressed: the one held
pub fn draw(c: *Canvas, r: Rect, vertical: bool, b: Bar, over: Part, pressed: Part, t: *const Theme, s: Scale) void {
    c.fill(r, t.field);
    if (r.isEmpty()) return;
    const g = geo(r, vertical, b, s);
    const ink = if (b.enabled) t.text_dim else t.border;
    for ([_]Part{ .up, .down }) |p| {
        const ar = if (p == .up) g.up else g.down;
        if (pressed == p) c.fill(ar, t.face_pressed) else if (over == p) c.fill(ar, t.face_hover);
        arrow(c, ar, vertical, p == .up, if (over == p) t.text else ink, s);
    }
    if (!b.enabled or b.room() == 0) return;
    const inset = @max(1, @divFloor(if (vertical) g.thumb.width() else g.thumb.height(), 4));
    const thumb = if (vertical) Rect{ .left = g.thumb.left + inset, .top = g.thumb.top + 1, .right = g.thumb.right - inset, .bottom = g.thumb.bottom - 1 } else Rect{ .left = g.thumb.left + 1, .top = g.thumb.top + inset, .right = g.thumb.right - 1, .bottom = g.thumb.bottom - inset };
    const rad = @as(f32, @floatFromInt(if (vertical) thumb.width() else thumb.height())) / 2;
    c.fillRound(thumb, rad, if (pressed == .thumb) t.text else if (over == .thumb) surface.mix(t.text_dim, t.text, 128) else t.text_dim);
}
