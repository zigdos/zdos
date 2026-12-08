// PAINTING: a stroke keeps the tiles it touches as they were and how
// much of each pixel it covers (16 bits); the tiles are drawn from
// those, its opacity over all (so a stroke at half opacity stays half
// where it crosses itself). A brush's dabs, close together, each add
// to what's covered (a + (1 - a) b), so soft edges and crossings blend
// smoothly; the airbrush's add up as it sprays; shapes and fills
// draw their coverage anew, the most of it. The selection limits all
// of them.
const std = @import("std");
const image = @import("image.zig");
const history = @import("history.zig");
const Doc = image.Doc;
const Layer = image.Layer;
const Tile = image.Tile;
const tile = image.tile;

pub const Shape = enum { line, rect, ellipse };

const Work = struct {
    tx: i32,
    ty: i32,
    before: Tile,
    cov: [image.tile_px]u16,
    dirty: bool,
};

pub const Stroke = struct {
    alloc: std.mem.Allocator,
    doc: *Doc,
    layer: *Layer,
    hist: ?*history.History,
    color: u32,
    opacity: u8,
    erase: bool = false,
    // the airbrush's dots' places
    rng: std.Random.DefaultPrng = std.Random.DefaultPrng.init(0x5EED),
    // what's left of the path's spacing before the next puff
    spray_carry: f32 = 0,
    works: std.AutoArrayHashMapUnmanaged(usize, *Work) = .empty,
    last: ?[2]f32 = null,
    // what's left of the spacing after the last dab
    carry: f32 = 0,
    // a brush dab's part of what the line of them makes (spacing
    // over its radius): each adds a depth of share K p^2, the
    // coverage 1 - e^-depth, so overlapping dabs come to the brush's
    // soft profile, never a dab's own peak (no beads along the line);
    // 1 for a dab alone (a click: as dense as a line)
    share: f32 = 1,
    // a brush's first dab, whole, while the pointer hasn't moved:
    // taken back when it does (the line from there, so no bulge)
    alone: bool = false,

    pub fn begin(alloc: std.mem.Allocator, doc: *Doc, layer: *Layer, hist: ?*history.History, label: []const u8, color: u32, opacity: u8) Stroke {
        if (hist) |h| h.begin(label);
        return .{ .alloc = alloc, .doc = doc, .layer = layer, .hist = hist, .color = color, .opacity = opacity };
    }

    fn work(s: *Stroke, tx: i32, ty: i32) ?*Work {
        const i = s.doc.tileIndex(tx, ty);
        if (s.works.get(i)) |w| return w;
        const w = s.alloc.create(Work) catch return null;
        w.* = .{ .tx = tx, .ty = ty, .before = undefined, .cov = undefined, .dirty = false };
        @memset(&w.cov, 0);
        if (s.layer.tiles[i]) |t| w.before = t.* else @memset(&w.before, 0);
        s.works.put(s.alloc, i, w) catch {
            s.alloc.destroy(w);
            return null;
        };
        if (s.hist) |h| h.before(s.doc, s.layer, tx, ty);
        return w;
    }

    const Mode = enum { most, over };

    // Coverage v (0-1) at x, y
    fn cover(s: *Stroke, x: i32, y: i32, v: f32, mode: Mode) void {
        if (v <= 0 or x < 0 or y < 0 or x >= s.doc.width or y >= s.doc.height) return;
        if (s.doc.selection) |sel| if (!sel.contains(x, y)) return;
        const w = s.work(@divFloor(x, tile), @divFloor(y, tile)) orelse return;
        const k: usize = @intCast(@mod(y, tile) * tile + @mod(x, tile));
        const c: f32 = @as(f32, @floatFromInt(w.cov[k])) / 65535;
        const now = switch (mode) {
            .most => @max(c, v),
            .over => c + (1 - c) * v,
        };
        w.cov[k] = @intFromFloat(@round(std.math.clamp(now, 0, 1) * 65535));
        w.dirty = true;
    }

    // A round dab: radius r, hardness 0 (soft) to 1 (hard, its edge
    // smoothed over a pixel); pencil: whole pixels, no smoothing
    pub fn dab(s: *Stroke, cx: f32, cy: f32, r: f32, hardness: f32, pencil: bool) void {
        const mode: Mode = if (pencil) .most else .over;
        if (pencil and r <= 0.75) {
            s.cover(@intFromFloat(@floor(cx)), @intFromFloat(@floor(cy)), 1, mode);
            return;
        }
        const x0: i32 = @intFromFloat(@floor(cx - r - 1));
        const x1: i32 = @intFromFloat(@ceil(cx + r + 1));
        const y0: i32 = @intFromFloat(@floor(cy - r - 1));
        const y1: i32 = @intFromFloat(@ceil(cy + r + 1));
        const h = std.math.clamp(hardness, 0, 1);
        const inner = r * h;
        // the line's depth: a soft one's middle dense, a hard one's
        // solid to its edge
        const depth = 4 + 9 * h * h;
        var y = @max(0, y0);
        while (y <= @min(s.doc.height - 1, y1)) : (y += 1) {
            var x = @max(0, x0);
            while (x <= @min(s.doc.width - 1, x1)) : (x += 1) {
                const dx = @as(f32, @floatFromInt(x)) + 0.5 - cx;
                const dy = @as(f32, @floatFromInt(y)) + 0.5 - cy;
                const d = @sqrt(dx * dx + dy * dy);
                var c: f32 = if (pencil) (if (d <= r) 1 else 0) else profile(d, r, inner);
                if (mode == .over) c = 1 - @exp(-s.share * depth * c * c);
                s.cover(x, y, c, mode);
            }
        }
    }

    // A brush's coverage d from its middle: whole to inner, then
    // easing to nothing at r (an edge of a pixel when hard)
    fn profile(d: f32, r: f32, inner: f32) f32 {
        if (d <= inner) return 1;
        if (r - inner < 1) return std.math.clamp(r + 0.5 - d, 0, 1);
        const t = std.math.clamp((d - inner) / (r - inner), 0, 1);
        return 1 - t * t * (3 - 2 * t);
    }

    // AIRBRUSH: a puff of n dots, scattered in the circle of radius r
    // about cx, cy, more of them near the middle; each a dot of a
    // pixel or two, sharp when hard, a blurred speck when soft. They
    // overlap (the most of each), so spraying on fills in
    pub fn spray(s: *Stroke, cx: f32, cy: f32, r: f32, hardness: f32, n: usize) void {
        const rand = s.rng.random();
        const h = std.math.clamp(hardness, 0, 1);
        const core = @max(0.6, r / 28);
        // the speck's reach: the dot itself when hard, three times it
        // when soft
        const reach = core * (1 + 2 * (1 - h));
        for (0..n) |_| {
            // distance: u^0.75 of r (uniform would be sqrt): denser
            // at the middle
            const dist = r * std.math.pow(f32, rand.float(f32), 0.75);
            const ang = rand.float(f32) * 2 * std.math.pi;
            const px = cx + @cos(ang) * dist;
            const py = cy + @sin(ang) * dist;
            const x0: i32 = @intFromFloat(@floor(px - reach - 1));
            const y0: i32 = @intFromFloat(@floor(py - reach - 1));
            const x1: i32 = @intFromFloat(@ceil(px + reach + 1));
            const y1: i32 = @intFromFloat(@ceil(py + reach + 1));
            var y = y0;
            while (y <= y1) : (y += 1) {
                var x = x0;
                while (x <= x1) : (x += 1) {
                    const dx = @as(f32, @floatFromInt(x)) + 0.5 - px;
                    const dy = @as(f32, @floatFromInt(y)) + 0.5 - py;
                    const d = @sqrt(dx * dx + dy * dy);
                    if (d > reach + 0.5) continue;
                    // fully hard: whole pixels of ink, no shades at all:
                    const c: f32 = if (h >= 0.999) (if (d <= reach) 1 else 0) else profile(d, reach, core * h);
                    s.cover(x, y, c, .most);
                }
            }
        }
    }

    // Dots for a stretch of the airbrush's path, as many as its area
    // swept wants (r: the brush's radius)
    pub fn sprayTo(s: *Stroke, x: f32, y: f32, r: f32, hardness: f32) void {
        const from = s.last orelse .{ x, y };
        s.last = .{ x, y };
        const dx = x - from[0];
        const dy = y - from[1];
        const len = @sqrt(dx * dx + dy * dy);
        const step = @max(1, r * 0.5);
        var t = step - s.spray_carry;
        while (t <= len) : (t += step) s.spray(from[0] + dx * t / len, from[1] + dy * t / len, r, hardness, puffDots(r));
        s.spray_carry = len - (t - step);
    }

    // A puff's dots: a share of the circle's area
    pub fn puffDots(r: f32) usize {
        return @intFromFloat(std.math.clamp(r * r * 0.04, 3, 400));
    }

    // From the last point to x, y: dabs a spacing apart (a brush's a
    // tenth of its width, so they blend into an even line)
    pub fn to(s: *Stroke, x: f32, y: f32, r: f32, hardness: f32, pencil: bool) void {
        const brush = !pencil;
        const from = s.last orelse {
            s.dab(x, y, r, hardness, pencil);
            s.last = .{ x, y };
            s.alone = brush;
            return;
        };
        if (s.alone and (x != from[0] or y != from[1])) {
            // the click's dab gone, the line's first dab at its place:
            for (s.works.values()) |w| {
                @memset(&w.cov, 0);
                w.dirty = true;
            }
            s.alone = false;
            s.carry = @max(0.5, r * 0.2);
        }
        const dx = x - from[0];
        const dy = y - from[1];
        const len = @sqrt(dx * dx + dy * dy);
        const step: f32 = if (pencil) 0.5 else @max(0.5, r * 0.2);
        s.share = @min(1, step / @max(r, 0.5));
        var t = step - s.carry;
        while (t <= len) : (t += step) {
            s.dab(from[0] + dx * t / len, from[1] + dy * t / len, r, hardness, pencil);
        }
        s.carry = len - (t - step);
        s.last = .{ x, y };
    }

    // A shape's coverage anew: the pixels back as they were first
    pub fn shape(s: *Stroke, kind: Shape, x0: f32, y0: f32, x1: f32, y1: f32, width: f32, filled: bool, hardness: f32) void {
        for (s.works.values()) |w| {
            @memset(&w.cov, 0);
            w.dirty = true;
        }
        switch (kind) {
            .line => {
                s.last = null;
                s.carry = 0;
                s.to(x0, y0, width / 2, hardness, false);
                s.to(x1, y1, width / 2, hardness, false);
            },
            .rect => s.rect(@intFromFloat(@round(@min(x0, x1))), @intFromFloat(@round(@min(y0, y1))), @intFromFloat(@round(@max(x0, x1))), @intFromFloat(@round(@max(y0, y1))), @intFromFloat(@max(1, @round(width))), filled),
            .ellipse => s.ellipse(@min(x0, x1), @min(y0, y1), @max(x0, x1), @max(y0, y1), @max(1, width), filled),
        }
    }

    fn rect(s: *Stroke, x0: i32, y0: i32, x1: i32, y1: i32, w: i32, filled: bool) void {
        if (x1 <= x0 or y1 <= y0) return;
        var y = @max(0, y0);
        while (y < @min(s.doc.height, y1)) : (y += 1) {
            var x = @max(0, x0);
            while (x < @min(s.doc.width, x1)) : (x += 1) {
                const edge = x < x0 + w or x >= x1 - w or y < y0 + w or y >= y1 - w;
                if (filled or edge) s.cover(x, y, 1, .most);
            }
        }
    }

    // The distance to the edge along the ray from the middle: close
    // enough for a smooth edge, cheap enough to follow the mouse
    fn ellipse(s: *Stroke, x0: f32, y0: f32, x1: f32, y1: f32, w: f32, filled: bool) void {
        const rx = (x1 - x0) / 2;
        const ry = (y1 - y0) / 2;
        if (rx < 0.5 or ry < 0.5) return;
        const cx = x0 + rx;
        const cy = y0 + ry;
        var y: i32 = @max(0, @as(i32, @intFromFloat(@floor(y0))) - 1);
        while (y <= @min(s.doc.height - 1, @as(i32, @intFromFloat(@ceil(y1))))) : (y += 1) {
            var x: i32 = @max(0, @as(i32, @intFromFloat(@floor(x0))) - 1);
            while (x <= @min(s.doc.width - 1, @as(i32, @intFromFloat(@ceil(x1))))) : (x += 1) {
                const px = @as(f32, @floatFromInt(x)) + 0.5 - cx;
                const py = @as(f32, @floatFromInt(y)) + 0.5 - cy;
                const len = @sqrt(px * px + py * py);
                const edge = if (len < 0.001) @min(rx, ry) else rx * ry * len / @sqrt(ry * ry * px * px + rx * rx * py * py);
                var c = std.math.clamp(edge - len + 0.5, 0, 1);
                if (!filled) c = @min(c, std.math.clamp(len - (edge - w) + 0.5, 0, 1));
                s.cover(x, y, c, .most);
            }
        }
    }

    // The tiles drawn from their first state and the coverage
    pub fn apply(s: *Stroke) void {
        const alpha_of = s.color >> 24;
        for (s.works.values()) |w| {
            if (!w.dirty) continue;
            w.dirty = false;
            const t = s.doc.tileOf(s.layer, w.tx, w.ty) catch continue;
            for (t, w.before[0..], w.cov[0..]) |*o, b, c| {
                if (c == 0) {
                    o.* = b;
                    continue;
                }
                const k = (@as(u32, c) * s.opacity + 32767) / 65535;
                if (s.erase) {
                    const a = b >> 24;
                    const na = (a * (255 - k) + 127) / 255;
                    o.* = if (na == 0) 0 else (na << 24) | (b & 0xFFFFFF);
                } else {
                    const a = (k * alpha_of + 127) / 255;
                    o.* = image.over(b, (s.color & 0xFFFFFF) | (a << 24), 255, .normal);
                }
            }
            s.doc.dirtyTile(w.tx, w.ty);
        }
        s.layer.fx_dirty = true;
        if (s.layer.fx.any()) s.doc.dirtyAll();
    }

    // Done: empty tiles given back, the step written
    pub fn finish(s: *Stroke) void {
        s.apply();
        for (s.works.values()) |w| {
            s.doc.trim(s.layer, w.tx, w.ty);
            s.alloc.destroy(w);
        }
        s.works.deinit(s.alloc);
        if (s.hist) |h| h.commit(s.doc);
    }

    // Thrown away: the tiles as they were
    pub fn cancel(s: *Stroke) void {
        for (s.works.values()) |w| {
            @memset(&w.cov, 0);
            w.dirty = true;
        }
        s.apply();
        for (s.works.values()) |w| {
            s.doc.trim(s.layer, w.tx, w.ty);
            s.alloc.destroy(w);
        }
        s.works.deinit(s.alloc);
        if (s.hist) |h| h.cancel(s.doc);
    }
};

// FILL: the pixels joined to x, y whose color is within tolerance
// of its color (on the layer), or all such pixels (not contiguous)
pub fn fill(alloc: std.mem.Allocator, doc: *Doc, layer: *Layer, hist: ?*history.History, x: i32, y: i32, color: u32, opacity: u8, tolerance: u8, contiguous: bool) !void {
    if (x < 0 or y < 0 or x >= doc.width or y >= doc.height) return;
    var s = Stroke.begin(alloc, doc, layer, hist, "Fill", color, opacity);
    const start = doc.get(layer, x, y);
    const w: usize = @intCast(doc.width);
    const h: usize = @intCast(doc.height);
    const seen = try alloc.alloc(bool, w * h);
    defer alloc.free(seen);
    @memset(seen, false);
    if (!contiguous) {
        var yy: i32 = 0;
        while (yy < doc.height) : (yy += 1) {
            var xx: i32 = 0;
            while (xx < doc.width) : (xx += 1) {
                if (near(doc.get(layer, xx, yy), start, tolerance)) s.cover(xx, yy, 1, .most);
            }
        }
        s.finish();
        return;
    }
    // spans: a row's run, then the rows over and under it:
    var stack: std.ArrayListUnmanaged([2]i32) = .empty;
    defer stack.deinit(alloc);
    try stack.append(alloc, .{ x, y });
    while (stack.pop()) |p| {
        var lx = p[0];
        const py = p[1];
        if (seen[@intCast(py * doc.width + lx)] or !near(doc.get(layer, lx, py), start, tolerance)) continue;
        while (lx > 0 and !seen[@intCast(py * doc.width + lx - 1)] and near(doc.get(layer, lx - 1, py), start, tolerance)) lx -= 1;
        var rx = lx;
        while (rx < doc.width and !seen[@intCast(py * doc.width + rx)] and near(doc.get(layer, rx, py), start, tolerance)) : (rx += 1) {
            seen[@intCast(py * doc.width + rx)] = true;
            s.cover(rx, py, 1, .most);
        }
        for ([_]i32{ py - 1, py + 1 }) |ny| {
            if (ny < 0 or ny >= doc.height) continue;
            var k = lx;
            var inside = false;
            while (k < rx) : (k += 1) {
                const ok = !seen[@intCast(ny * doc.width + k)] and near(doc.get(layer, k, ny), start, tolerance);
                if (ok and !inside) try stack.append(alloc, .{ k, ny });
                inside = ok;
            }
        }
    }
    s.finish();
}

fn near(a: u32, b: u32, tol: u8) bool {
    var shift: u5 = 0;
    while (true) : (shift += 8) {
        const x: i32 = image.chan(a, shift);
        const y: i32 = image.chan(b, shift);
        if (@abs(x - y) > tol) return false;
        if (shift == 24) return true;
    }
}

// GRADIENT: from c0 at x0, y0 to c1 at x1, y1 (radial: c0 at the
// centre, c1 at the distance to x1, y1), over the layer where the
// selection lets
pub const Gradient = enum { linear, radial };

pub fn gradient(doc: *Doc, layer: *Layer, hist: ?*history.History, kind: Gradient, x0: f32, y0: f32, x1: f32, y1: f32, c0: u32, c1: u32, opacity: u8) !void {
    const dx = x1 - x0;
    const dy = y1 - y0;
    const len2 = @max(1e-6, dx * dx + dy * dy);
    const len = @sqrt(len2);
    var b = [4]i32{ 0, 0, doc.width, doc.height };
    if (doc.selection) |sel| b = .{ sel.x0, sel.y0, sel.x1, sel.y1 };
    if (hist) |h| h.begin("Gradient");
    defer if (hist) |h| h.commit(doc);
    var ty = @divFloor(b[1], tile);
    while (ty <= @divFloor(b[3] - 1, tile)) : (ty += 1) {
        var tx = @divFloor(b[0], tile);
        while (tx <= @divFloor(b[2] - 1, tile)) : (tx += 1) {
            if (hist) |h| h.before(doc, layer, tx, ty);
            const t = try doc.tileOf(layer, tx, ty);
            for (t, 0..) |*o, k| {
                const x = tx * tile + @as(i32, @intCast(k % tile));
                const y = ty * tile + @as(i32, @intCast(k / tile));
                if (x < b[0] or y < b[1] or x >= b[2] or y >= b[3]) continue;
                if (doc.selection) |sel| if (!sel.contains(x, y)) continue;
                const px = @as(f32, @floatFromInt(x)) + 0.5 - x0;
                const py = @as(f32, @floatFromInt(y)) + 0.5 - y0;
                const f = switch (kind) {
                    .linear => (px * dx + py * dy) / len2,
                    .radial => @sqrt(px * px + py * py) / len,
                };
                o.* = image.over(o.*, mixColor(c0, c1, std.math.clamp(f, 0, 1)), opacity, .normal);
            }
            doc.trim(layer, tx, ty);
            doc.dirtyTile(tx, ty);
        }
    }
    doc.layerChanged(layer);
}

// Straight colors mixed, their alpha weighing their color
fn mixColor(a: u32, b: u32, f: f32) u32 {
    const aa: f32 = @floatFromInt(a >> 24);
    const ba: f32 = @floatFromInt(b >> 24);
    const al = aa + (ba - aa) * f;
    if (al < 0.5) return 0;
    var out: u32 = @as(u32, image.unit(al / 255)) << 24;
    var shift: u5 = 0;
    while (shift < 24) : (shift += 8) {
        const ca = @as(f32, @floatFromInt(image.chan(a, shift))) * aa;
        const cb = @as(f32, @floatFromInt(image.chan(b, shift))) * ba;
        out |= @as(u32, @intFromFloat(std.math.clamp(@round((ca + (cb - ca) * f) / al), 0, 255))) << shift;
    }
    return out;
}

// SMUDGE: the brush carries the colors it passed over and smears
// them into where it goes; strength 0-1 (how far they carry)
pub const Smudge = struct {
    alloc: std.mem.Allocator,
    doc: *Doc,
    layer: *Layer,
    hist: ?*history.History,
    radius: i32,
    strength: f32,
    hardness: f32,
    carried: [][4]f32, // premultiplied, a square of 2 radius + 1
    touched: std.AutoArrayHashMapUnmanaged(usize, void) = .empty,
    last: ?[2]f32 = null,
    carry: f32 = 0,

    pub fn begin(alloc: std.mem.Allocator, doc: *Doc, layer: *Layer, hist: ?*history.History, r: f32, strength: f32, hardness: f32) !Smudge {
        const ri: i32 = @max(1, @as(i32, @intFromFloat(@round(r))));
        const n: usize = @intCast(2 * ri + 1);
        const c = try alloc.alloc([4]f32, n * n);
        if (hist) |h| h.begin("Smudge");
        return .{ .alloc = alloc, .doc = doc, .layer = layer, .hist = hist, .radius = ri, .strength = std.math.clamp(strength, 0, 1), .hardness = std.math.clamp(hardness, 0, 1), .carried = c };
    }

    fn side(m: *const Smudge) i32 {
        return 2 * m.radius + 1;
    }

    fn premul(v: u32) [4]f32 {
        const al: f32 = @floatFromInt(v >> 24);
        return .{ al, al * @as(f32, @floatFromInt(image.chan(v, 16))) / 255, al * @as(f32, @floatFromInt(image.chan(v, 8))) / 255, al * @as(f32, @floatFromInt(image.chan(v, 0))) / 255 };
    }

    fn straight(p: [4]f32) u32 {
        if (p[0] < 0.5) return 0;
        const k = 255 / p[0];
        return image.argb(@intFromFloat(@min(255, @round(p[0]))), @intFromFloat(std.math.clamp(@round(p[1] * k), 0, 255)), @intFromFloat(std.math.clamp(@round(p[2] * k), 0, 255)), @intFromFloat(std.math.clamp(@round(p[3] * k), 0, 255)));
    }

    // The colors under the brush taken up (its first dab)
    fn pick(m: *Smudge, cx: i32, cy: i32) void {
        const n = m.side();
        var j: i32 = 0;
        while (j < n) : (j += 1) {
            var i: i32 = 0;
            while (i < n) : (i += 1) m.carried[@intCast(j * n + i)] = premul(m.doc.get(m.layer, cx - m.radius + i, cy - m.radius + j));
        }
    }

    fn dab(m: *Smudge, cx: i32, cy: i32) void {
        const n = m.side();
        const r: f32 = @floatFromInt(m.radius);
        const inner = r * m.hardness;
        var j: i32 = 0;
        while (j < n) : (j += 1) {
            var i: i32 = 0;
            while (i < n) : (i += 1) {
                const x = cx - m.radius + i;
                const y = cy - m.radius + j;
                if (x < 0 or y < 0 or x >= m.doc.width or y >= m.doc.height) continue;
                if (m.doc.selection) |sel| if (!sel.contains(x, y)) continue;
                const d = @sqrt(@as(f32, @floatFromInt((i - m.radius) * (i - m.radius) + (j - m.radius) * (j - m.radius))));
                if (d > r) continue;
                const fall = if (d <= inner or r - inner < 1) 1 else blk: {
                    const t = (d - inner) / (r - inner);
                    break :blk 1 - t * t * (3 - 2 * t);
                };
                const w = m.strength * fall;
                const k: usize = @intCast(j * n + i);
                const here = premul(m.doc.get(m.layer, x, y));
                var out: [4]f32 = undefined;
                for (&out, here, m.carried[k]) |*o, h, c| o.* = h + (c - h) * w;
                // what the brush carries on: partly what it left:
                m.carried[k] = out;
                const tx = @divFloor(x, tile);
                const ty = @divFloor(y, tile);
                const ti = m.doc.tileIndex(tx, ty);
                if (!m.touched.contains(ti)) {
                    if (m.hist) |h| h.before(m.doc, m.layer, tx, ty);
                    m.touched.put(m.alloc, ti, {}) catch {};
                }
                const t = m.doc.tileOf(m.layer, tx, ty) catch continue;
                t[@intCast(@mod(y, tile) * tile + @mod(x, tile))] = straight(out);
                m.doc.dirtyTile(tx, ty);
            }
        }
        m.layer.fx_dirty = true;
        if (m.layer.fx.any()) m.doc.dirtyAll();
    }

    pub fn to(m: *Smudge, x: f32, y: f32) void {
        const from = m.last orelse {
            m.pick(@intFromFloat(@floor(x)), @intFromFloat(@floor(y)));
            m.last = .{ x, y };
            return;
        };
        const dx = x - from[0];
        const dy = y - from[1];
        const len = @sqrt(dx * dx + dy * dy);
        const step = @max(1, @as(f32, @floatFromInt(m.radius)) * 0.2);
        var t = step - m.carry;
        while (t <= len) : (t += step) {
            m.dab(@intFromFloat(@floor(from[0] + dx * t / len)), @intFromFloat(@floor(from[1] + dy * t / len)));
        }
        m.carry = len - (t - step);
        m.last = .{ x, y };
    }

    pub fn finish(m: *Smudge) void {
        for (m.touched.keys()) |ti| {
            const tw: usize = @intCast(m.doc.tw);
            m.doc.trim(m.layer, @intCast(ti % tw), @intCast(ti / tw));
        }
        m.touched.deinit(m.alloc);
        m.alloc.free(m.carried);
        m.doc.layerChanged(m.layer);
        if (m.hist) |h| h.commit(m.doc);
    }

    pub fn cancel(m: *Smudge) void {
        m.touched.deinit(m.alloc);
        m.alloc.free(m.carried);
        if (m.hist) |h| h.cancel(m.doc);
        m.doc.layerChanged(m.layer);
    }
};

test "a gradient runs from one color to the other" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 100, 10);
    defer d.deinit();
    const l = try d.newLayer("L");
    try d.insertLayer(0, l);
    try gradient(d, l, null, .linear, 0, 0, 100, 0, 0xFF000000, 0xFFFFFFFF, 255);
    try std.testing.expectEqual(@as(u32, 0xFF010101), d.get(l, 0, 5));
    try std.testing.expectEqual(@as(u32, 0xFFFEFEFE), d.get(l, 99, 5));
}

test "smudge drags a color along" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 64, 64);
    defer d.deinit();
    const l = try d.newLayer("L");
    try d.insertLayer(0, l);
    const t = try d.tileOf(l, 0, 0);
    for (t, 0..) |*p, i| p.* = if (i % 64 < 20) 0xFFFF0000 else 0xFF0000FF;
    var m = try Smudge.begin(a, d, l, null, 4, 0.8, 1);
    m.to(10, 30);
    m.to(40, 30);
    m.finish();
    // red carried past where it was:
    try std.testing.expect(image.chan(d.get(l, 24, 30), 16) > 100);
    try std.testing.expectEqual(@as(u32, 0xFF0000FF), d.get(l, 24, 50));
}

// MOVING A LAYER: its pixels as they were, put down again dx, dy away
pub const Move = struct {
    alloc: std.mem.Allocator,
    doc: *Doc,
    layer: *Layer,
    hist: ?*history.History,
    orig: []?*Tile,

    pub fn begin(alloc: std.mem.Allocator, doc: *Doc, layer: *Layer, hist: ?*history.History) !Move {
        const orig = try alloc.alloc(?*Tile, layer.tiles.len);
        @memset(orig, null);
        errdefer {
            image.freeTiles(alloc, orig);
            alloc.free(orig);
        }
        for (layer.tiles, 0..) |t, i| if (t) |p| {
            const c = try alloc.create(Tile);
            c.* = p.*;
            orig[i] = c;
        };
        if (hist) |h| {
            h.begin("Move");
            // every tile may change:
            var ty: i32 = 0;
            while (ty < doc.th) : (ty += 1) {
                var tx: i32 = 0;
                while (tx < doc.tw) : (tx += 1) h.before(doc, layer, tx, ty);
            }
        }
        return .{ .alloc = alloc, .doc = doc, .layer = layer, .hist = hist, .orig = orig };
    }

    fn origAt(m: *const Move, x: i32, y: i32) u32 {
        if (x < 0 or y < 0 or x >= m.doc.width or y >= m.doc.height) return 0;
        const t = m.orig[m.doc.tileIndex(@divFloor(x, tile), @divFloor(y, tile))] orelse return 0;
        return t[@intCast(@mod(y, tile) * tile + @mod(x, tile))];
    }

    pub fn to(m: *Move, dx: i32, dy: i32) void {
        var ty: i32 = 0;
        while (ty < m.doc.th) : (ty += 1) {
            var tx: i32 = 0;
            while (tx < m.doc.tw) : (tx += 1) {
                var any = false;
                var buf: Tile = undefined;
                for (&buf, 0..) |*o, k| {
                    const x = tx * tile + @as(i32, @intCast(k % tile)) - dx;
                    const y = ty * tile + @as(i32, @intCast(k / tile)) - dy;
                    o.* = m.origAt(x, y);
                    if (o.* >> 24 != 0) any = true;
                }
                const i = m.doc.tileIndex(tx, ty);
                if (any) {
                    const t = m.doc.tileOf(m.layer, tx, ty) catch continue;
                    t.* = buf;
                } else if (m.layer.tiles[i]) |t| {
                    m.alloc.destroy(t);
                    m.layer.tiles[i] = null;
                }
            }
        }
        m.doc.layerChanged(m.layer);
    }

    pub fn finish(m: *Move) void {
        image.freeTiles(m.alloc, m.orig);
        m.alloc.free(m.orig);
        if (m.hist) |h| h.commit(m.doc);
    }
};

test "a soft stroke's edge is even along it (no ripple)" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 200, 60);
    defer d.deinit();
    const l = try d.newLayer("L");
    try d.insertLayer(0, l);
    var s = Stroke.begin(a, d, l, null, "Brush", 0xFF000000, 255);
    s.to(20, 30, 12, 0, false);
    // in short moves, as the mouse gives them:
    var x: f32 = 20;
    while (x < 180) : (x += 7) s.to(x, 30, 12, 0, false);
    s.finish();
    // the same alpha all along a line near the edge, densest inside:
    const edge = image.chan(d.get(l, 60, 38), 24);
    var px: i32 = 40;
    while (px < 160) : (px += 1) try std.testing.expectEqual(edge, image.chan(d.get(l, px, 38), 24));
    try std.testing.expect(image.chan(d.get(l, 100, 30), 24) > edge);
    try std.testing.expect(edge > 0);
}

test "a hard airbrush sprays whole pixels of ink, no shades" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 200, 200);
    defer d.deinit();
    const l = try d.newLayer("L");
    try d.insertLayer(0, l);
    var s = Stroke.begin(a, d, l, null, "Airbrush", 0xFF1060E0, 255);
    for (0..10) |_| s.spray(100, 100, 40, 1, 60);
    s.finish();
    var ink: usize = 0;
    for (0..200) |y| for (0..200) |x| {
        const al = image.chan(d.get(l, @intCast(x), @intCast(y)), 24);
        try std.testing.expect(al == 0 or al == 255);
        ink += @intFromBool(al == 255);
    };
    try std.testing.expect(ink > 500);
}

test "a half-opacity stroke doesn't build up where it crosses" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 200, 200);
    defer d.deinit();
    const l = try d.newLayer("L");
    try d.insertLayer(0, l);
    var s = Stroke.begin(a, d, l, null, "Brush", 0xFF0000FF, 128);
    s.to(10, 50, 5, 1, false);
    s.to(150, 50, 5, 1, false);
    s.to(50, 10, 5, 1, false);
    s.to(50, 150, 5, 1, false);
    s.finish();
    const p = d.get(l, 50, 50);
    try std.testing.expect(image.alphaOf(p) >= 126 and image.alphaOf(p) <= 130);
    try std.testing.expectEqual(@as(u32, 0), d.get(l, 100, 100));
}

test "rect, ellipse, fill, erase" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 100, 100);
    defer d.deinit();
    const l = try d.newLayer("L");
    try d.insertLayer(0, l);
    var s = Stroke.begin(a, d, l, null, "Rectangle", 0xFFFF0000, 255);
    s.shape(.rect, 10, 10, 60, 60, 2, false, 1);
    s.shape(.rect, 10, 10, 50, 50, 2, false, 1);
    s.finish();
    try std.testing.expectEqual(@as(u32, 0xFFFF0000), d.get(l, 10, 30));
    try std.testing.expectEqual(@as(u32, 0), d.get(l, 55, 30)); // the first preview gone
    try std.testing.expectEqual(@as(u32, 0), d.get(l, 30, 30));
    try fill(a, d, l, null, 30, 30, 0xFF00FF00, 255, 0, true);
    try std.testing.expectEqual(@as(u32, 0xFF00FF00), d.get(l, 30, 30));
    try std.testing.expectEqual(@as(u32, 0), d.get(l, 70, 70)); // outside the frame
    var e = Stroke.begin(a, d, l, null, "Ellipse", 0xFF0000FF, 255);
    e.shape(.ellipse, 0, 0, 100, 100, 1, true, 1);
    e.finish();
    try std.testing.expectEqual(@as(u32, 0xFF0000FF), d.get(l, 50, 50));
    try std.testing.expectEqual(@as(u32, 0), d.get(l, 1, 1));
    var r = Stroke.begin(a, d, l, null, "Eraser", 0, 255);
    r.erase = true;
    r.dab(50, 50, 4, 1, false);
    r.finish();
    try std.testing.expectEqual(@as(u32, 0), d.get(l, 50, 50));
}

test "moving a layer" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 130, 70);
    defer d.deinit();
    const l = try d.newLayer("L");
    try d.insertLayer(0, l);
    (try d.tileOf(l, 0, 0))[0] = 0xFFFFFFFF;
    var m = try Move.begin(a, d, l, null);
    m.to(70, 3);
    m.finish();
    try std.testing.expectEqual(@as(u32, 0xFFFFFFFF), d.get(l, 70, 3));
    try std.testing.expect(l.tiles[0] == null);
}
