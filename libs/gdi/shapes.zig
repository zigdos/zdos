// MORE SHAPES AND PICTURES: polygons and polylines (filled by the DC's
// fill mode, alternate or winding), Béziers, arcs, pies and chords;
// brushes and pens from their records (hatched and pattern brushes in
// one colour here); MSIMG32's AlphaBlend, GradientFill, TransparentBlt;
// a bitmap's pixels from and to a program's.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../gdi.zig");
const palettes = @import("palettes.zig");
const state = @import("state.zig");
const paths = @import("paths.zig");
const gdi = zdos.gdi;
const w = zdos.win32;
const cc = core.cc;
const a = core.a;
const HDC = w.HDC;
const HGDIOBJ = w.HGDIOBJ;
const BOOL = w.BOOL;
const UINT = w.UINT;
const COLORREF = w.COLORREF;
const Rect = gdi.Rect;
const BIH = zdos.gdi_api.BITMAPINFOHEADER;

const ALTERNATE = 1;

// FILLING A POLYGON (picture coordinates, as floats): each row's
// crossings at its middle, the spans between by the fill rule
fn fillPoly(dc: *core.Dc, pts: []const [2]f32, color: u32) void {
    if (pts.len < 3) return;
    var c = dc.canvas();
    var lo: f32 = pts[0][1];
    var hi: f32 = pts[0][1];
    for (pts) |p| {
        lo = @min(lo, p[1]);
        hi = @max(hi, p[1]);
    }
    const winding = state.polyFillMode() != ALTERNATE;
    const Cross = struct { x: f32, dir: i32 };
    var xs: [512]Cross = undefined;
    var y: i32 = @intFromFloat(@floor(lo));
    const end: i32 = @intFromFloat(@ceil(hi));
    while (y < end) : (y += 1) {
        const sy = @as(f32, @floatFromInt(y)) + 0.5;
        var n: usize = 0;
        for (pts, 0..) |p, i| {
            const q = pts[(i + 1) % pts.len];
            if ((p[1] <= sy) == (q[1] <= sy)) continue;
            if (n == xs.len) break;
            xs[n] = .{ .x = p[0] + (sy - p[1]) * (q[0] - p[0]) / (q[1] - p[1]), .dir = if (q[1] > p[1]) 1 else -1 };
            n += 1;
        }
        std.mem.sort(Cross, xs[0..n], {}, struct {
            fn less(_: void, l: Cross, r: Cross) bool {
                return l.x < r.x;
            }
        }.less);
        var count: i32 = 0;
        for (xs[0..n], 0..) |cr, i| {
            const was_in = if (winding) count != 0 else @mod(count, 2) != 0;
            count += if (winding) cr.dir else 1;
            const now_in = if (winding) count != 0 else @mod(count, 2) != 0;
            if (!was_in and now_in and i + 1 < n) {
                // to the crossing where it's out again:
                var k = i + 1;
                var cnt = count;
                while (k < n) : (k += 1) {
                    cnt += if (winding) xs[k].dir else 1;
                    const in2 = if (winding) cnt != 0 else @mod(cnt, 2) != 0;
                    if (!in2) break;
                }
                if (k >= n) k = n - 1;
                const x0: i32 = @intFromFloat(@round(cr.x));
                const x1: i32 = @intFromFloat(@round(xs[k].x));
                if (x1 > x0) c.fill(Rect.xywh(x0, y, x1 - x0, 1), color);
            }
        }
    }
}

pub fn outline(dc: *core.Dc, pts: []const [2]f32, closed: bool) void {
    const p = core.penOf(dc) orelse return;
    if (pts.len < 2) return;
    var c = dc.canvas();
    // thin pens: pixel lines, as Windows' and LineTo's (a segment's
    // last pixel the next one's first; an open one's end not drawn):
    if (p.width <= 1) {
        const segs = if (closed) pts.len else pts.len - 1;
        for (0..segs) |i| {
            const from = pts[i];
            const to = pts[(i + 1) % pts.len];
            const x0: i32 = @intFromFloat(@round(from[0]));
            const y0: i32 = @intFromFloat(@round(from[1]));
            const x1: i32 = @intFromFloat(@round(to[0]));
            const y1: i32 = @intFromFloat(@round(to[1]));
            const dx = x1 - x0;
            const dy = y1 - y0;
            const len: i32 = @intCast(@max(@abs(dx), @abs(dy)));
            if (len == 0) continue;
            c.line(x0, y0, x0 + @divTrunc(dx * (len - 1), len), y0 + @divTrunc(dy * (len - 1), len), p.color);
        }
        return;
    }
    var buf: [1025][2]f32 = undefined;
    const n = @min(pts.len, buf.len - 1);
    for (pts[0..n], 0..) |q, i| buf[i] = .{ q[0] + 0.5, q[1] + 0.5 };
    var m = n;
    if (closed) {
        buf[m] = buf[0];
        m += 1;
    }
    c.polyline(buf[0..m], @floatFromInt(p.width), p.color);
}

// Logical points into the picture's
fn toPicture(dc: *const core.Dc, pts: []const w.POINT, out: [][2]f32) [][2]f32 {
    const n = @min(pts.len, out.len);
    for (pts[0..n], 0..) |p, i| out[i] = .{ @floatFromInt(p.x + dc.ox), @floatFromInt(p.y + dc.oy) };
    return out[0..n];
}

pub fn Polygon(hdc: HDC, pts: ?[*]const w.POINT, n: i32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    if (n < 2) return 0;
    var buf: [1024][2]f32 = undefined;
    const p = toPicture(dc, (pts orelse return 0)[0..@intCast(n)], &buf);
    if (paths.recording(dc)) return rec(dc, p, true);
    if (core.brushColor(dc, dc.brush)) |col| fillPoly(dc, p, col);
    outline(dc, p, true);
    return 1;
}

pub fn Polyline(hdc: HDC, pts: ?[*]const w.POINT, n: i32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    if (n < 2) return 0;
    var buf: [1024][2]f32 = undefined;
    const p = toPicture(dc, (pts orelse return 0)[0..@intCast(n)], &buf);
    if (paths.recording(dc)) return rec(dc, p, false);
    outline(dc, p, false);
    return 1;
}

// Into the open path instead (paths.zig)
fn rec(dc: *core.Dc, pts: []const [2]f32, closed: bool) BOOL {
    paths.figurePicture(dc, pts, closed);
    return 1;
}

// From the current position, which ends at the last point
pub fn PolylineTo(hdc: HDC, pts: ?[*]const w.POINT, n: u32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const p = pts orelse return 0;
    if (n == 0) return 1;
    if (paths.recording(dc)) {
        for (p[0..n]) |q| paths.lineTo(dc, @floatFromInt(q.x), @floatFromInt(q.y));
        dc.x = p[n - 1].x;
        dc.y = p[n - 1].y;
        return 1;
    }
    var all: [1025]w.POINT = undefined;
    all[0] = .{ .x = dc.x, .y = dc.y };
    const k = @min(n, all.len - 1);
    @memcpy(all[1 .. k + 1], p[0..k]);
    _ = Polyline(hdc, &all, @intCast(k + 1));
    dc.x = all[k].x;
    dc.y = all[k].y;
    return 1;
}

pub fn PolyPolygon(hdc: HDC, pts: ?[*]const w.POINT, counts: ?[*]const i32, n: i32) callconv(cc) BOOL {
    const p = pts orelse return 0;
    const c = counts orelse return 0;
    var at: usize = 0;
    for (c[0..@intCast(@max(n, 0))]) |k| {
        _ = Polygon(hdc, p + at, k);
        at += @intCast(k);
    }
    return 1;
}

pub fn PolyPolyline(hdc: HDC, pts: ?[*]const w.POINT, counts: ?[*]const u32, n: u32) callconv(cc) BOOL {
    const p = pts orelse return 0;
    const c = counts orelse return 0;
    var at: usize = 0;
    for (c[0..n]) |k| {
        _ = Polyline(hdc, p + at, @intCast(k));
        at += k;
    }
    return 1;
}

// Cubic Béziers: a start, then three points a curve, as line pieces
fn bezier(pts: []const w.POINT, out: []w.POINT) usize {
    if (pts.len < 4) return 0;
    var n: usize = 0;
    out[0] = pts[0];
    n = 1;
    var i: usize = 0;
    while (i + 3 < pts.len + 0 and i + 3 <= pts.len - 1) : (i += 3) {
        const p0 = pts[i];
        const p1 = pts[i + 1];
        const p2 = pts[i + 2];
        const p3 = pts[i + 3];
        const steps = 16;
        for (1..steps + 1) |s| {
            if (n == out.len) return n;
            const t: f32 = @as(f32, @floatFromInt(s)) / steps;
            const u = 1 - t;
            const fx = u * u * u * @as(f32, @floatFromInt(p0.x)) + 3 * u * u * t * @as(f32, @floatFromInt(p1.x)) + 3 * u * t * t * @as(f32, @floatFromInt(p2.x)) + t * t * t * @as(f32, @floatFromInt(p3.x));
            const fy = u * u * u * @as(f32, @floatFromInt(p0.y)) + 3 * u * u * t * @as(f32, @floatFromInt(p1.y)) + 3 * u * t * t * @as(f32, @floatFromInt(p2.y)) + t * t * t * @as(f32, @floatFromInt(p3.y));
            out[n] = .{ .x = @intFromFloat(@round(fx)), .y = @intFromFloat(@round(fy)) };
            n += 1;
        }
    }
    return n;
}

pub fn PolyBezier(hdc: HDC, pts: ?[*]const w.POINT, n: u32) callconv(cc) BOOL {
    const p = pts orelse return 0;
    if (core.dcOf(hdc)) |dc| if (paths.recording(dc)) {
        if (n < 4 or (n - 1) % 3 != 0) return 0;
        paths.moveTo(dc, p[0].x, p[0].y);
        var i: usize = 1;
        while (i + 2 < n) : (i += 3) paths.bezierTo(dc, p[i], p[i + 1], p[i + 2]);
        return 1;
    };
    var out: [1024]w.POINT = undefined;
    const k = bezier(p[0..n], &out);
    if (k < 2) return 0;
    return Polyline(hdc, &out, @intCast(k));
}

pub fn PolyBezierTo(hdc: HDC, pts: ?[*]const w.POINT, n: u32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const p = pts orelse return 0;
    if (paths.recording(dc)) {
        if (n == 0 or n % 3 != 0) return 0;
        var i: usize = 0;
        while (i + 2 < n) : (i += 3) paths.bezierTo(dc, p[i], p[i + 1], p[i + 2]);
        dc.x = p[n - 1].x;
        dc.y = p[n - 1].y;
        return 1;
    }
    var all: [1024]w.POINT = undefined;
    all[0] = .{ .x = dc.x, .y = dc.y };
    const k = @min(n, all.len - 1);
    @memcpy(all[1 .. k + 1], p[0..k]);
    _ = PolyBezier(hdc, &all, @intCast(k + 1));
    if (k > 0) {
        dc.x = all[k].x;
        dc.y = all[k].y;
    }
    return 1;
}

// ARCS, PIES, CHORDS: on the box's ellipse, counterclockwise from the
// start radial's angle to the end radial's
fn arcPoints(dc: *const core.Dc, l: i32, t: i32, r: i32, b: i32, x1: i32, y1: i32, x2: i32, y2: i32, out: [][2]f32) [][2]f32 {
    const cx = @as(f32, @floatFromInt(l + r)) / 2;
    const cy = @as(f32, @floatFromInt(t + b)) / 2;
    const rx = @as(f32, @floatFromInt(@abs(r - l))) / 2;
    const ry = @as(f32, @floatFromInt(@abs(b - t))) / 2;
    const a0 = std.math.atan2(-(@as(f32, @floatFromInt(y1)) - cy), @as(f32, @floatFromInt(x1)) - cx);
    var a1 = std.math.atan2(-(@as(f32, @floatFromInt(y2)) - cy), @as(f32, @floatFromInt(x2)) - cx);
    if (a1 <= a0) a1 += 2 * std.math.pi;
    const steps: usize = @min(out.len - 2, @max(8, @as(usize, @intFromFloat((rx + ry) * (a1 - a0) / 4))));
    for (0..steps + 1) |i| {
        const ang = a0 + (a1 - a0) * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(steps));
        out[i] = .{ cx + rx * @cos(ang) + @as(f32, @floatFromInt(dc.ox)), cy - ry * @sin(ang) + @as(f32, @floatFromInt(dc.oy)) };
    }
    return out[0 .. steps + 1];
}

pub fn Arc(hdc: HDC, l: i32, t: i32, r: i32, b: i32, x1: i32, y1: i32, x2: i32, y2: i32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    var buf: [1024][2]f32 = undefined;
    const p = arcPoints(dc, l, t, r, b, x1, y1, x2, y2, &buf);
    if (paths.recording(dc)) return rec(dc, p, false);
    outline(dc, p, false);
    return 1;
}

pub fn ArcTo(hdc: HDC, l: i32, t: i32, r: i32, b: i32, x1: i32, y1: i32, x2: i32, y2: i32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    var buf: [1024][2]f32 = undefined;
    const p = arcPoints(dc, l, t, r, b, x1, y1, x2, y2, &buf);
    if (p.len == 0) return 1;
    if (paths.recording(dc)) {
        const ox: f32 = @floatFromInt(dc.ox);
        const oy: f32 = @floatFromInt(dc.oy);
        for (p) |q| paths.lineTo(dc, q[0] - ox, q[1] - oy);
    } else {
        // a line from the current position to the arc's start:
        const from = [_][2]f32{ .{ @floatFromInt(dc.x + dc.ox), @floatFromInt(dc.y + dc.oy) }, p[0] };
        outline(dc, &from, false);
        outline(dc, p, false);
    }
    dc.x = @as(i32, @intFromFloat(@round(p[p.len - 1][0]))) - dc.ox;
    dc.y = @as(i32, @intFromFloat(@round(p[p.len - 1][1]))) - dc.oy;
    return 1;
}

pub fn Pie(hdc: HDC, l: i32, t: i32, r: i32, b: i32, x1: i32, y1: i32, x2: i32, y2: i32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    var buf: [1025][2]f32 = undefined;
    buf[0] = .{ @as(f32, @floatFromInt(l + r)) / 2 + @as(f32, @floatFromInt(dc.ox)), @as(f32, @floatFromInt(t + b)) / 2 + @as(f32, @floatFromInt(dc.oy)) };
    const p = arcPoints(dc, l, t, r, b, x1, y1, x2, y2, buf[1..]);
    const all = buf[0 .. p.len + 1];
    if (paths.recording(dc)) return rec(dc, all, true);
    if (core.brushColor(dc, dc.brush)) |col| fillPoly(dc, all, col);
    outline(dc, all, true);
    return 1;
}

pub fn Chord(hdc: HDC, l: i32, t: i32, r: i32, b: i32, x1: i32, y1: i32, x2: i32, y2: i32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    var buf: [1024][2]f32 = undefined;
    const p = arcPoints(dc, l, t, r, b, x1, y1, x2, y2, &buf);
    if (paths.recording(dc)) return rec(dc, p, true);
    if (core.brushColor(dc, dc.brush)) |col| fillPoly(dc, p, col);
    outline(dc, p, true);
    return 1;
}

// BRUSHES AND PENS from their records

const LOGBRUSH = zdos.gdi_api.LOGBRUSH;
const LOGPEN = zdos.gdi_api.LOGPEN;
const BS_SOLID = 0;
const BS_NULL = 1;
const BS_HATCHED = 2;
const BS_PATTERN = 3;
const BS_DIBPATTERNPT = 6;

pub fn CreateHatchBrush(style: i32, c: COLORREF) callconv(cc) HGDIOBJ {
    return core.new(.{ .kind = .brush, .color = palettes.rgb(c), .hatch = style });
}

// A picture's brush: its first pixel's colour
pub fn CreatePatternBrush(hbm: HGDIOBJ) callconv(cc) HGDIOBJ {
    const b = core.bitmapOf(hbm) orelse return 0;
    return core.new(.{ .kind = .brush, .color = b.surface.get(0, 0) & 0xFFFFFF });
}

pub fn CreateDIBPatternBrushPt(info: ?*const anyopaque, _: UINT) callconv(cc) HGDIOBJ {
    const h: *align(1) const BIH = @ptrCast(info orelse return 0);
    var one = core.makeBitmap(@intCast(@abs(h.biWidth)), @intCast(@abs(h.biHeight)), false) orelse return 0;
    defer core.freeBitmap(one);
    var colors: usize = 0;
    if (h.biCompression == 3) colors = 12 else if (h.biClrUsed != 0) colors = h.biClrUsed * 4 else if (h.biBitCount <= 8) colors = (@as(usize, 1) << @intCast(h.biBitCount)) * 4;
    const bits: [*]const u8 = @as([*]const u8, @ptrCast(h)) + h.biSize + colors;
    _ = core.decodeDib(h, bits, &one.surface);
    return core.new(.{ .kind = .brush, .color = one.surface.get(0, 0) & 0xFFFFFF });
}

pub fn CreateBrushIndirect(lb: ?*const LOGBRUSH) callconv(cc) HGDIOBJ {
    const b = lb orelse return 0;
    return switch (b.lbStyle) {
        BS_NULL => core.new(.{ .kind = .brush, .none = true }),
        BS_HATCHED => CreateHatchBrush(@intCast(b.lbHatch), b.lbColor),
        BS_PATTERN => CreatePatternBrush(b.lbHatch),
        else => core.new(.{ .kind = .brush, .color = palettes.rgb(b.lbColor) }),
    };
}

pub fn CreatePenIndirect(lp: ?*const LOGPEN) callconv(cc) HGDIOBJ {
    const p = lp orelse return 0;
    return core.new(.{ .kind = .pen, .color = palettes.rgb(p.lopnColor), .width = @max(p.lopnWidth.x, 1), .none = p.lopnStyle == w.PS_NULL });
}

// Geometric and cosmetic pens alike: a width and colour (styles,
// caps and joins not drawn)
pub fn ExtCreatePen(style: u32, width: u32, lb: ?*const LOGBRUSH, _: u32, _: ?*const u32) callconv(cc) HGDIOBJ {
    const b = lb orelse return 0;
    const kind = style & 0xF;
    return core.new(.{ .kind = .pen, .color = palettes.rgb(b.lbColor), .width = @intCast(@max(width, 1)), .none = kind == w.PS_NULL or b.lbStyle == BS_NULL });
}

// PICTURES (MSIMG32)

const BLENDFUNCTION = zdos.gdi_api.BLENDFUNCTION;
const AC_SRC_ALPHA = 1;

fn mixPix(d: u32, s: u32, sa: u32) u32 {
    // s premultiplied: s + d * (255 - sa):
    var out: u32 = 0;
    for (0..3) |k| {
        const sh: u5 = @intCast(k * 8);
        const sc = (s >> sh) & 0xFF;
        const dcol = (d >> sh) & 0xFF;
        out |= @as(u32, @min(255, sc + dcol * (255 - sa) / 255)) << sh;
    }
    return out;
}

// bf_raw: the BLENDFUNCTION's bytes (gdi_api.zig: Zig 0.14 on
// aarch64 loses a struct under 8 bytes taken by value)
pub fn AlphaBlend(hdc: HDC, x: i32, y: i32, cx: i32, cy: i32, hsrc: HDC, sx: i32, sy: i32, sw: i32, sh: i32, bf_raw: u32) callconv(cc) BOOL {
    const bf: BLENDFUNCTION = @bitCast(bf_raw);
    const dc = core.dcOf(hdc) orelse return 0;
    const src = core.dcOf(hsrc) orelse return 0;
    if (cx <= 0 or cy <= 0 or sw <= 0 or sh <= 0) return 0;
    core.syncSource(src);
    dc.drawn = true;
    const ca: u32 = bf.SourceConstantAlpha;
    const per_pixel = bf.AlphaFormat & AC_SRC_ALPHA != 0;
    const target = Rect.xywh(x + dc.ox, y + dc.oy, cx, cy);
    for (dc.clip.items()) |clip| {
        const area = target.intersect(clip).intersect(dc.surface.bounds());
        if (area.isEmpty()) continue;
        var py = area.top;
        while (py < area.bottom) : (py += 1) {
            const row = dc.surface.row(py);
            var px = area.left;
            while (px < area.right) : (px += 1) {
                const fx = sx + src.ox + @divFloor((px - target.left) * sw, cx);
                const fy = sy + src.oy + @divFloor((py - target.top) * sh, cy);
                const s = src.surface.get(fx, fy);
                const d = &row[@intCast(px)];
                if (per_pixel) {
                    // premultiplied, then the constant alpha over all:
                    var sp = s;
                    var sa = s >> 24;
                    if (ca != 255) {
                        var scaled: u32 = 0;
                        for (0..3) |k| {
                            const shf: u5 = @intCast(k * 8);
                            scaled |= (((sp >> shf) & 0xFF) * ca / 255) << shf;
                        }
                        sp = scaled;
                        sa = sa * ca / 255;
                    }
                    // into a bitmap: its alpha kept too, sa over its own,
                    // as Windows' (a drawn icon's edges stay see-through):
                    const da = d.* >> 24;
                    d.* = mixPix(d.*, sp, sa);
                    if (dc.memory) d.* |= @as(u32, @min(255, sa + da * (255 - sa) / 255)) << 24;
                } else {
                    var scaled: u32 = 0;
                    for (0..3) |k| {
                        const shf: u5 = @intCast(k * 8);
                        scaled |= (((s >> shf) & 0xFF) * ca / 255) << shf;
                    }
                    d.* = mixPix(d.*, scaled, ca);
                }
            }
        }
    }
    return 1;
}

pub fn GdiAlphaBlend(hdc: HDC, x: i32, y: i32, cx: i32, cy: i32, hsrc: HDC, sx: i32, sy: i32, sw: i32, sh: i32, bf: u32) callconv(cc) BOOL {
    return AlphaBlend(hdc, x, y, cx, cy, hsrc, sx, sy, sw, sh, bf);
}

// Copied but for one colour (scaled to the nearest pixel)
pub fn TransparentBlt(hdc: HDC, x: i32, y: i32, cx: i32, cy: i32, hsrc: HDC, sx: i32, sy: i32, sw: i32, sh: i32, key: UINT) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const src = core.dcOf(hsrc) orelse return 0;
    if (cx <= 0 or cy <= 0 or sw <= 0 or sh <= 0) return 0;
    core.syncSource(src);
    dc.drawn = true;
    const k = w.rgb(key);
    const target = Rect.xywh(x + dc.ox, y + dc.oy, cx, cy);
    for (dc.clip.items()) |clip| {
        const area = target.intersect(clip).intersect(dc.surface.bounds());
        if (area.isEmpty()) continue;
        var py = area.top;
        while (py < area.bottom) : (py += 1) {
            const row = dc.surface.row(py);
            var px = area.left;
            while (px < area.right) : (px += 1) {
                const s = src.surface.get(sx + src.ox + @divFloor((px - target.left) * sw, cx), sy + src.oy + @divFloor((py - target.top) * sh, cy)) & 0xFFFFFF;
                if (s != k) row[@intCast(px)] = s;
            }
        }
    }
    return 1;
}

pub fn GdiTransparentBlt(hdc: HDC, x: i32, y: i32, cx: i32, cy: i32, hsrc: HDC, sx: i32, sy: i32, sw: i32, sh: i32, key: UINT) callconv(cc) BOOL {
    return TransparentBlt(hdc, x, y, cx, cy, hsrc, sx, sy, sw, sh, key);
}

const TRIVERTEX = zdos.gdi_api.TRIVERTEX;
const GRADIENT_FILL_RECT_H = 0;
const GRADIENT_FILL_RECT_V = 1;
const GRADIENT_FILL_TRIANGLE = 2;

fn lerp(c0: u16, c1: u16, t: i32, n: i32) u32 {
    const v0: i32 = c0 >> 8;
    const v1: i32 = c1 >> 8;
    return @intCast(v0 + @divTrunc((v1 - v0) * t, @max(n, 1)));
}

fn colourAt(v0: TRIVERTEX, v1: TRIVERTEX, t: i32, n: i32) u32 {
    return lerp(v0.Red, v1.Red, t, n) << 16 | lerp(v0.Green, v1.Green, t, n) << 8 | lerp(v0.Blue, v1.Blue, t, n);
}

// Rectangles shaded across or down; triangles in their corners' mean colour
pub fn GradientFill(hdc: HDC, verts: ?[*]const TRIVERTEX, nv: u32, mesh: ?*const anyopaque, nm: u32, mode: u32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const v = (verts orelse return 0)[0..nv];
    const m: [*]const u32 = @ptrCast(@alignCast(mesh orelse return 0));
    var c = dc.canvas();
    switch (mode) {
        GRADIENT_FILL_RECT_H, GRADIENT_FILL_RECT_V => for (0..nm) |i| {
            const ia = m[i * 2];
            const ib = m[i * 2 + 1];
            if (ia >= nv or ib >= nv) continue;
            const p = v[ia];
            const q = v[ib];
            const box = dc.rect(.{ .left = @min(p.x, q.x), .top = @min(p.y, q.y), .right = @max(p.x, q.x), .bottom = @max(p.y, q.y) });
            if (mode == GRADIENT_FILL_RECT_H) {
                var x = box.left;
                while (x < box.right) : (x += 1) c.fill(Rect.xywh(x, box.top, 1, box.height()), colourAt(p, q, x - box.left, box.width() - 1));
            } else {
                var y = box.top;
                while (y < box.bottom) : (y += 1) c.fill(Rect.xywh(box.left, y, box.width(), 1), colourAt(p, q, y - box.top, box.height() - 1));
            }
        },
        GRADIENT_FILL_TRIANGLE => for (0..nm) |i| {
            var pts: [3][2]f32 = undefined;
            var sum = [3]u32{ 0, 0, 0 };
            var ok = true;
            for (0..3) |k| {
                const idx = m[i * 3 + k];
                if (idx >= nv) {
                    ok = false;
                    break;
                }
                const t = v[idx];
                pts[k] = .{ @floatFromInt(t.x + dc.ox), @floatFromInt(t.y + dc.oy) };
                sum[0] += t.Red >> 8;
                sum[1] += t.Green >> 8;
                sum[2] += t.Blue >> 8;
            }
            if (ok) fillPoly(dc, &pts, (sum[0] / 3) << 16 | (sum[1] / 3) << 8 | sum[2] / 3);
        },
        else => return 0,
    }
    return 1;
}

pub fn GdiGradientFill(hdc: HDC, verts: ?[*]const TRIVERTEX, nv: u32, mesh: ?*const anyopaque, nm: u32, mode: u32) callconv(cc) BOOL {
    return GradientFill(hdc, verts, nv, mesh, nm, mode);
}

// A BITMAP'S PIXELS

// lines rows of a DIB into the bitmap from start (the DIB's own order)
pub fn SetDIBits(_: HDC, hbm: HGDIOBJ, start: UINT, lines: UINT, bits: ?*const anyopaque, info: ?*align(1) const BIH, _: UINT) callconv(cc) i32 {
    const b = core.bitmapOf(hbm) orelse return 0;
    const i = info orelse return 0;
    const p = bits orelse return 0;
    const wd: i32 = @intCast(@abs(i.biWidth));
    const ht: i32 = @intCast(@abs(i.biHeight));
    // the bits given are the DIB's rows start .. start + lines:
    var hdr = i.*;
    hdr.biHeight = if (i.biHeight < 0) -@as(i32, @intCast(lines)) else @intCast(lines);
    var part = core.makeBitmap(wd, @intCast(@max(lines, 1)), false) orelse return 0;
    defer core.freeBitmap(part);
    if (!core.decodeDib(&hdr, @ptrCast(p), &part.surface)) return 0;
    var n: u32 = 0;
    var k: u32 = 0;
    while (k < lines) : (k += 1) {
        // the DIB's row start + k from the top (bottom-up: from the end):
        const dib_row: i32 = @intCast(start + k);
        const y: i32 = if (i.biHeight < 0) dib_row else ht - 1 - dib_row;
        const from: i32 = if (i.biHeight < 0) @intCast(k) else @as(i32, @intCast(lines)) - 1 - @as(i32, @intCast(k));
        if (y < 0 or y >= b.surface.height) continue;
        const dst = b.surface.row(y);
        const src = part.surface.row(from);
        const cols: usize = @intCast(@min(wd, b.surface.width));
        @memcpy(dst[0..cols], src[0..cols]);
        n += 1;
    }
    return @intCast(n);
}

// Its pixels as 32-bit rows, top to bottom
pub fn GetBitmapBits(hbm: HGDIOBJ, size: i32, out: ?*anyopaque) callconv(cc) i32 {
    const b = core.bitmapOf(hbm) orelse return 0;
    const o: [*]u8 = @ptrCast(out orelse return 0);
    const row_bytes: usize = @intCast(b.surface.width * 4);
    var n: usize = 0;
    var y: i32 = 0;
    while (y < b.surface.height and n + row_bytes <= size) : (y += 1) {
        const r = b.surface.row(y);
        @memcpy(o[n..][0..row_bytes], std.mem.sliceAsBytes(r[0..@intCast(b.surface.width)]));
        n += row_bytes;
    }
    return @intCast(n);
}

pub fn SetBitmapBits(hbm: HGDIOBJ, size: u32, in: ?*const anyopaque) callconv(cc) i32 {
    const b = core.bitmapOf(hbm) orelse return 0;
    const p: [*]const u8 = @ptrCast(in orelse return 0);
    const row_bytes: usize = @intCast(b.surface.width * 4);
    var n: usize = 0;
    var y: i32 = 0;
    while (y < b.surface.height and n + row_bytes <= size) : (y += 1) {
        const r = b.surface.row(y);
        @memcpy(std.mem.sliceAsBytes(r[0..@intCast(b.surface.width)]), p[n..][0..row_bytes]);
        n += row_bytes;
    }
    return @intCast(n);
}

pub fn GdiFlush() callconv(cc) BOOL {
    return 1;
}
