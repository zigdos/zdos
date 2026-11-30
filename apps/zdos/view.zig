// A SCROLLED, ZOOMED VIEW for ZDOS's programs: a document in the
// program's units at a zoom. The program draws in content() with
// toScreen, maps clicks with toDoc, draws the bars with drawBars and
// passes its window's events to event.
const std = @import("std");
const zdos = @import("zdos.zig");
const gdi = @import("gdi/gdi.zig");
const zwin = @import("zwin.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const sb = gdi.scrollbar;

pub const Result = enum { none, redraw };

const step = 48; // logical pixels an arrow or a wheel click

pub const View = struct {
    rect: Rect = .{}, // the whole area, the bars in it
    doc_w: f64 = 0,
    doc_h: f64 = 0,
    zoom: f64 = 1, // screen pixels a unit
    min_zoom: f64 = 1.0 / 32.0,
    max_zoom: f64 = 64,
    x: f64 = 0, // the unit at the content's top left
    y: f64 = 0,
    pan: ?struct { sx: i32, sy: i32, x: f64, y: f64 } = null,
    thumb: ?struct { vertical: bool, grab: i32 } = null,
    over_v: sb.Part = .none,
    over_h: sb.Part = .none,

    // Which bars it needs: each takes room the other may then need
    fn bars(v: *const View, s: gdi.Scale) [2]bool {
        const t = sb.thickness(s);
        const w: f64 = @floatFromInt(v.rect.width());
        const h: f64 = @floatFromInt(v.rect.height());
        const dw = v.doc_w * v.zoom;
        const dh = v.doc_h * v.zoom;
        var vert = dh > h;
        var horz = dw > w - (if (vert) @as(f64, @floatFromInt(t)) else 0);
        if (horz and !vert) vert = dh > h - @as(f64, @floatFromInt(t));
        if (vert and !horz) horz = dw > w - @as(f64, @floatFromInt(t));
        return .{ vert, horz };
    }

    // Where the document shows, the bars left out
    pub fn content(v: *const View, s: gdi.Scale) Rect {
        const b = v.bars(s);
        const t = sb.thickness(s);
        var r = v.rect;
        if (b[0]) r.right -= t;
        if (b[1]) r.bottom -= t;
        return r;
    }

    pub fn toScreen(v: *const View, s: gdi.Scale, ux: f64, uy: f64) [2]f64 {
        const c = v.content(s);
        return .{ @as(f64, @floatFromInt(c.left)) + (ux - v.x) * v.zoom, @as(f64, @floatFromInt(c.top)) + (uy - v.y) * v.zoom };
    }

    pub fn toDoc(v: *const View, s: gdi.Scale, sx: i32, sy: i32) [2]f64 {
        const c = v.content(s);
        return .{ v.x + @as(f64, @floatFromInt(sx - c.left)) / v.zoom, v.y + @as(f64, @floatFromInt(sy - c.top)) / v.zoom };
    }

    // Within the document (centred where it is smaller than the view)
    pub fn clamp(v: *View, s: gdi.Scale) void {
        const c = v.content(s);
        v.x = axis(v.x, v.doc_w, @as(f64, @floatFromInt(c.width())) / v.zoom);
        v.y = axis(v.y, v.doc_h, @as(f64, @floatFromInt(c.height())) / v.zoom);
    }

    fn axis(at: f64, doc: f64, page: f64) f64 {
        if (doc <= page) return -(page - doc) / 2;
        return std.math.clamp(at, 0, doc - page);
    }

    // The document's size changed (the program's): kept in it
    pub fn setDoc(v: *View, s: gdi.Scale, w: f64, h: f64) void {
        v.doc_w = @max(0, w);
        v.doc_h = @max(0, h);
        v.clamp(s);
    }

    pub fn scrollTo(v: *View, s: gdi.Scale, x: f64, y: f64) void {
        v.x = x;
        v.y = y;
        v.clamp(s);
    }

    // By screen pixels
    pub fn scrollBy(v: *View, s: gdi.Scale, dx: i32, dy: i32) void {
        v.scrollTo(s, v.x + @as(f64, @floatFromInt(dx)) / v.zoom, v.y + @as(f64, @floatFromInt(dy)) / v.zoom);
    }

    // A zoom, the unit under the screen point (ax, ay) staying there
    pub fn setZoom(v: *View, s: gdi.Scale, z: f64, ax: i32, ay: i32) void {
        const keep = v.toDoc(s, ax, ay);
        v.zoom = std.math.clamp(z, v.min_zoom, v.max_zoom);
        const c = v.content(s);
        v.x = keep[0] - @as(f64, @floatFromInt(ax - c.left)) / v.zoom;
        v.y = keep[1] - @as(f64, @floatFromInt(ay - c.top)) / v.zoom;
        v.clamp(s);
    }

    pub fn zoomBy(v: *View, s: gdi.Scale, factor: f64, ax: i32, ay: i32) void {
        v.setZoom(s, v.zoom * factor, ax, ay);
    }

    // At the content's middle (the keys' zoom)
    pub fn zoomMiddle(v: *View, s: gdi.Scale, factor: f64) void {
        const c = v.content(s);
        v.zoomBy(s, factor, c.left + @divFloor(c.width(), 2), c.top + @divFloor(c.height(), 2));
    }

    // All of the document seen
    pub fn fit(v: *View, s: gdi.Scale) void {
        if (v.doc_w <= 0 or v.doc_h <= 0) return;
        const w: f64 = @floatFromInt(@max(1, v.rect.width()));
        const h: f64 = @floatFromInt(@max(1, v.rect.height()));
        v.zoom = std.math.clamp(@min(w / v.doc_w, h / v.doc_h), v.min_zoom, v.max_zoom);
        v.clamp(s);
    }

    // The units x0..x1, y0..y1 brought into sight (a caret, a shape)
    pub fn reveal(v: *View, s: gdi.Scale, x0: f64, y0: f64, x1: f64, y1: f64) void {
        const c = v.content(s);
        const pw = @as(f64, @floatFromInt(c.width())) / v.zoom;
        const ph = @as(f64, @floatFromInt(c.height())) / v.zoom;
        if (x0 < v.x) v.x = x0 else if (x1 > v.x + pw) v.x = x1 - pw;
        if (y0 < v.y) v.y = y0 else if (y1 > v.y + ph) v.y = y1 - ph;
        v.clamp(s);
    }

    // THE BARS: in screen pixels of the document at this zoom

    fn barOf(v: *const View, s: gdi.Scale, vertical: bool) sb.Bar {
        const c = v.content(s);
        const total: i32 = @intFromFloat(@ceil((if (vertical) v.doc_h else v.doc_w) * v.zoom));
        const page = if (vertical) c.height() else c.width();
        const at = if (vertical) v.y else v.x;
        return .{ .min = 0, .max = @max(0, total - 1), .page = @intCast(@max(0, page)), .pos = @intFromFloat(@max(0, @round(at * v.zoom))) };
    }

    fn barRect(v: *const View, s: gdi.Scale, vertical: bool) ?Rect {
        const b = v.bars(s);
        const c = v.content(s);
        if (vertical) return if (b[0]) Rect{ .left = c.right, .top = v.rect.top, .right = v.rect.right, .bottom = c.bottom } else null;
        return if (b[1]) Rect{ .left = v.rect.left, .top = c.bottom, .right = c.right, .bottom = v.rect.bottom } else null;
    }

    pub fn drawBars(v: *const View, c: *gdi.Canvas, t: *const Theme, s: gdi.Scale) void {
        const held: sb.Part = if (v.thumb != null) .thumb else .none;
        if (v.barRect(s, true)) |r| sb.draw(c, r, true, v.barOf(s, true), v.over_v, if (v.thumb) |th| (if (th.vertical) held else .none) else .none, t, s);
        if (v.barRect(s, false)) |r| sb.draw(c, r, false, v.barOf(s, false), v.over_h, if (v.thumb) |th| (if (!th.vertical) held else .none) else .none, t, s);
        // the corner between them:
        const cr = v.content(s);
        if (cr.right < v.rect.right and cr.bottom < v.rect.bottom) c.fill(.{ .left = cr.right, .top = cr.bottom, .right = v.rect.right, .bottom = v.rect.bottom }, t.field);
    }

    // The bar's part pressed: scrolled
    fn press(v: *View, s: gdi.Scale, vertical: bool, part: sb.Part, x: i32, y: i32) void {
        const c = v.content(s);
        const page = if (vertical) c.height() else c.width();
        const d: i32 = switch (part) {
            .up => -s.px(step),
            .down => s.px(step),
            .page_up => -@as(i32, @max(1, page - s.px(step))),
            .page_down => @as(i32, @max(1, page - s.px(step))),
            .thumb => {
                const g = sb.geo(v.barRect(s, vertical).?, vertical, v.barOf(s, vertical), s);
                v.thumb = .{ .vertical = vertical, .grab = if (vertical) y - g.thumb.top else x - g.thumb.left };
                return;
            },
            .none => 0,
        };
        if (vertical) v.scrollBy(s, 0, d) else v.scrollBy(s, d, 0);
    }

    // Taking the mouse now (a pan, a thumb held)
    pub fn holding(v: *const View) bool {
        return v.pan != null or v.thumb != null;
    }

    pub fn event(v: *View, e: zwin.Event, s: gdi.Scale) Result {
        const K = zwin.EventKind;
        const M = zdos.Mod;
        switch (e.kind) {
            K.wheel => {
                if (!v.rect.contains(e.x, e.y)) return .none;
                const clicks: i32 = @bitCast(e.a);
                if (e.b & (M.left_ctrl | M.right_ctrl) != 0) {
                    v.zoomBy(s, std.math.pow(f64, 1.25, @floatFromInt(clicks)), e.x, e.y);
                } else if (e.b & (M.left_shift | M.right_shift) != 0) {
                    v.scrollBy(s, -clicks * s.px(step), 0);
                } else v.scrollBy(s, 0, -clicks * s.px(step));
                return .redraw;
            },
            K.button_down => {
                if (!v.rect.contains(e.x, e.y)) return .none;
                for ([_]bool{ true, false }) |vertical| {
                    const r = v.barRect(s, vertical) orelse continue;
                    if (!r.contains(e.x, e.y) or e.a != 1) continue;
                    v.press(s, vertical, sb.hit(r, vertical, v.barOf(s, vertical), s, e.x, e.y), e.x, e.y);
                    return .redraw;
                }
                if (e.a == 4 and v.content(s).contains(e.x, e.y)) {
                    v.pan = .{ .sx = e.x, .sy = e.y, .x = v.x, .y = v.y };
                    return .none;
                }
                return .none;
            },
            K.mouse_move => {
                if (v.pan) |p| {
                    v.scrollTo(s, p.x - @as(f64, @floatFromInt(e.x - p.sx)) / v.zoom, p.y - @as(f64, @floatFromInt(e.y - p.sy)) / v.zoom);
                    return .redraw;
                }
                if (v.thumb) |th| {
                    const r = v.barRect(s, th.vertical) orelse return .none;
                    const b = v.barOf(s, th.vertical);
                    const g = sb.geo(r, th.vertical, b, s);
                    const at = if (th.vertical) e.y - th.grab - g.track.top else e.x - th.grab - g.track.left;
                    const pos: f64 = @floatFromInt(sb.posAt(r, th.vertical, b, s, at));
                    if (th.vertical) v.scrollTo(s, v.x, pos / v.zoom) else v.scrollTo(s, pos / v.zoom, v.y);
                    return .redraw;
                }
                const ov = if (v.barRect(s, true)) |r| sb.hit(r, true, v.barOf(s, true), s, e.x, e.y) else .none;
                const oh = if (v.barRect(s, false)) |r| sb.hit(r, false, v.barOf(s, false), s, e.x, e.y) else .none;
                if (ov == v.over_v and oh == v.over_h) return .none;
                v.over_v = ov;
                v.over_h = oh;
                return .redraw;
            },
            K.button_up => {
                if (v.pan == null and v.thumb == null) return .none;
                v.pan = null;
                v.thumb = null;
                return .redraw;
            },
            K.mouse_leave => {
                if (v.over_v == .none and v.over_h == .none) return .none;
                v.over_v = .none;
                v.over_h = .none;
                return .redraw;
            },
            else => return .none,
        }
    }
};
