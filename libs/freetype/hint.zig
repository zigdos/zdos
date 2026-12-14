// Light auto-hinting: edges across one axis (horizontal ones, or also
// vertical ones for 1-bit drawing) moved onto the pixel grid; the
// points between them follow
const std = @import("std");
const t = @import("types.zig");

// Heights in font units: flat tops or bottoms, and round overshoots
pub const Zone = struct { flat: f32, over: f32, top: bool, xheight: bool = false };

pub const Zones = struct {
    z: [5]Zone = undefined,
    n: usize = 0,

    pub fn add(self: *Zones, z: Zone) void {
        if (self.n < self.z.len) {
            self.z[self.n] = z;
            self.n += 1;
        }
    }
};

const Edge = struct {
    pos: f32,
    lo: f32,
    hi: f32,
    top: bool,
    target: ?f32 = null,
    paired: bool = false,
};

const Anchor = struct { from: f32, to: f32 };

pub const Glyph = struct {
    pts: []t.Vector,
    tags: []const u8,
    ends: []const c_ushort,
    truetype: bool,
    em: f32, // pixels per em, 26.6
};

fn rnd(v: f32) f32 {
    return @round(v / 64) * 64;
}

fn get(p: t.Vector, ax: u1) f32 {
    return @floatFromInt(if (ax == 0) p.x else p.y);
}

// ax: 1 hints y (horizontal edges), 0 hints x; zones scaled by `scale`
// (26.6 per font unit) for y; `advance` kept on the grid for x.
// snap: stem widths rounded to whole pixels (1-bit drawing); without it
// they keep their natural width, as the FreeType light auto-hinting does
// (only the position of a stem is fitted to the grid)
pub fn hint(a: std.mem.Allocator, g: Glyph, ax: u1, zones: ?*const Zones, scale: f32, advance: f32, snap: bool) !void {
    var edges: std.ArrayListUnmanaged(Edge) = .empty;
    defer edges.deinit(a);
    try findEdges(a, g, ax, &edges);
    const e = edges.items;
    if (zones) |zs| snapZones(e, zs, scale, g.em);
    pairStems(e, g.em, snap);
    var anchors: std.ArrayListUnmanaged(Anchor) = .empty;
    defer anchors.deinit(a);
    for (e) |x| if (x.target) |to| try anchors.append(a, .{ .from = x.pos, .to = to });
    if (ax == 0) {
        try anchors.append(a, .{ .from = 0, .to = 0 });
        try anchors.append(a, .{ .from = advance, .to = rnd(advance) });
    }
    if (anchors.items.len == 0) return;
    const an = anchors.items;
    std.mem.sort(Anchor, an, {}, struct {
        fn lt(_: void, x: Anchor, y: Anchor) bool {
            return x.from < y.from;
        }
    }.lt);
    var k: usize = 0;
    for (an) |x| {
        if (k > 0 and (x.from - an[k - 1].from < 1 or x.to < an[k - 1].to)) continue;
        an[k] = x;
        k += 1;
    }
    for (g.pts) |*p| {
        const v = map(an[0..k], get(p.*, ax));
        const r: t.Pos = @intFromFloat(@round(v));
        if (ax == 0) p.x = r else p.y = r;
    }
}

fn map(an: []const Anchor, v: f32) f32 {
    if (v <= an[0].from) return v + an[0].to - an[0].from;
    const last = an[an.len - 1];
    if (v >= last.from) return v + last.to - last.from;
    var lo: usize = 0;
    var hi: usize = an.len - 1;
    while (hi - lo > 1) {
        const mid = (lo + hi) / 2;
        if (an[mid].from <= v) lo = mid else hi = mid;
    }
    const p = an[lo];
    const q = an[hi];
    return p.to + (v - p.from) * (q.to - p.to) / (q.from - p.from);
}

fn findEdges(a: std.mem.Allocator, g: Glyph, ax: u1, out: *std.ArrayListUnmanaged(Edge)) !void {
    const across: u1 = 1 - ax;
    const tol = @max(3, g.em / 256);
    const min_len = g.em * 0.04;
    var first: usize = 0;
    for (g.ends) |end| {
        const last: usize = end;
        if (last >= g.pts.len or last < first) return;
        defer first = last + 1;
        const n = last - first + 1;
        if (n < 3) continue;
        const pts = g.pts[first .. last + 1];
        const tags = g.tags[first .. last + 1];
        const flat = struct {
            fn f(ps: []const t.Vector, x: usize, y: usize, axis: u1, tl: f32) bool {
                return @abs(get(ps[x], axis) - get(ps[y], axis)) <= tl;
            }
        }.f;
        var start: ?usize = null;
        for (0..n) |i| {
            if (!flat(pts, (i + n - 1) % n, i, ax, tol)) {
                start = i;
                break;
            }
        }
        const s = start orelse continue;
        var k: usize = 0;
        while (k < n) {
            const head = (s + k) % n;
            var j = head;
            var count: usize = 1;
            while (count < n and flat(pts, j, (j + 1) % n, ax, tol)) {
                j = (j + 1) % n;
                count += 1;
            }
            k += count;
            var sum: f32 = 0;
            var on: f32 = 0;
            var lo: f32 = std.math.floatMax(f32);
            var hi: f32 = -std.math.floatMax(f32);
            var q = head;
            for (0..count) |_| {
                if (tags[q] & 1 != 0) {
                    sum += get(pts[q], ax);
                    on += 1;
                }
                lo = @min(lo, get(pts[q], across));
                hi = @max(hi, get(pts[q], across));
                q = (q + 1) % n;
            }
            if (on == 0) continue;
            const pos = sum / on;
            const before = pts[(head + n - 1) % n];
            const after = pts[(j + 1) % n];
            const db = get(before, ax) - pos;
            const da = get(after, ax) - pos;
            const extremum = (db > 0 and da > 0) or (db < 0 and da < 0);
            if (!extremum and (count == 1 or hi - lo < min_len)) continue;
            var d = get(pts[j], across) - get(pts[head], across);
            if (d == 0) d = get(after, across) - get(before, across);
            if (d == 0) continue;
            const top = if (ax == 1) (d > 0) == g.truetype else (d < 0) == g.truetype;
            try out.append(a, .{ .pos = pos, .lo = lo, .hi = hi, .top = top });
        }
    }
}

fn snapZones(e: []Edge, zs: *const Zones, scale: f32, em: f32) void {
    const margin = @max(16, em * 0.02);
    for (e) |*x| {
        var best: ?Zone = null;
        var dist: f32 = std.math.floatMax(f32);
        for (zs.z[0..zs.n]) |z| {
            if (z.top != x.top) continue;
            const f = z.flat * scale;
            const o = z.over * scale;
            const lo = @min(f, o) - margin;
            const hi = @max(f, o) + margin;
            if (x.pos < lo or x.pos > hi) continue;
            if (@abs(x.pos - f) < dist) {
                dist = @abs(x.pos - f);
                best = z;
            }
        }
        const z = best orelse continue;
        const f = z.flat * scale;
        var base = rnd(f);
        // x-heights rather up, for legibility:
        if (z.xheight and f - @floor(f / 64) * 64 >= 26) base = @ceil(f / 64) * 64;
        const over = (z.over - z.flat) * scale;
        const beyond = if (z.top) x.pos - f else f - x.pos;
        var to = base;
        if (@abs(over) >= 32 and beyond > 0) to += if (z.top) rnd(beyond) else -rnd(beyond);
        x.target = to;
    }
}

fn pairStems(e: []Edge, em: f32, snap: bool) void {
    const max_stem = em * 0.3;
    for (e) |*b| {
        if (b.top or b.paired) continue;
        var best: ?*Edge = null;
        for (e) |*x| {
            if (!x.top or x.paired or x.pos <= b.pos or x.pos - b.pos > max_stem) continue;
            if (@min(x.hi, b.hi) - @max(x.lo, b.lo) <= 0) continue;
            if (best == null or x.pos < best.?.pos) best = x;
        }
        const tp = best orelse continue;
        b.paired = true;
        tp.paired = true;
        const natural = tp.pos - b.pos;
        // Whole pixels at least one wide for 1-bit; the natural width
        // otherwise (rounding 1.3 px down to 1 px made horizontal strokes
        // look thin and uneven next to FreeType output):
        const w = if (snap) @max(64, rnd(natural)) else natural;
        if (b.target != null and tp.target != null) continue;
        if (tp.target) |v| {
            b.target = v - w;
        } else if (b.target) |v| {
            tp.target = v + w;
        } else {
            const center = (b.pos + tp.pos) / 2;
            var lo: f32 = undefined;
            if (snap) {
                lo = rnd(center - w / 2);
            } else if (w < 96) {
                // af_latin_hint_edges: a narrow stem sits around mid-pixel:
                const u_off: f32 = if (w <= 64) 32 else 38;
                const d_off: f32 = if (w <= 64) 32 else 26;
                const c1 = rnd(center);
                const err_up = @abs(center - (c1 - u_off));
                const err_down = @abs(center - (c1 + d_off));
                lo = (if (err_up < err_down) c1 - u_off else c1 + d_off) - w / 2;
            } else {
                lo = rnd(b.pos);
            }
            b.target = lo;
            tp.target = lo + w;
        }
    }
}
