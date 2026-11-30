// PENS: a flattened path's outline in device pixels as polygons of
// one orientation, filled together (winding): segments, joins,
// caps and dashes.
// Under a pixel wide: one pixel, GDI+'s hairline.
const std = @import("std");
const zdos = @import("zdos");
const T = zdos.gdiplus_api;
const geom = @import("geom.zig");
const paint = @import("paint.zig");
const a = zdos.allocator;
const PointF = T.PointF;

// LineCap, LineJoin, DashStyle
pub const cap_flat: i32 = 0;
pub const cap_square: i32 = 1;
pub const cap_round: i32 = 2;
pub const cap_triangle: i32 = 3;
pub const cap_square_anchor: i32 = 0x11;
pub const cap_round_anchor: i32 = 0x12;
pub const cap_diamond_anchor: i32 = 0x13;
pub const cap_arrow_anchor: i32 = 0x14;
pub const join_miter: i32 = 0;
pub const join_bevel: i32 = 1;
pub const join_round: i32 = 2;
pub const join_miter_clipped: i32 = 3;
pub const cap_custom: i32 = 0xFF;

// Custom caps: their paths kept, not drawn
pub const Cap = struct {
    arrow: bool = false, // CustomLineCapTypeAdjustableArrow
    fill: ?*geom.Path = null,
    line: ?*geom.Path = null,
    base_cap: i32 = cap_flat,
    base_inset: f32 = 0,
    start_cap: i32 = cap_flat,
    end_cap: i32 = cap_flat,
    join: i32 = join_miter,
    width_scale: f32 = 1,
    height: f32 = 0,
    width: f32 = 0,
    middle_inset: f32 = 0,
    filled: bool = true,

    pub fn destroy(c: *Cap) void {
        inline for (.{ c.fill, c.line }) |q| if (q) |p| {
            p.deinit();
            a.destroy(p);
        };
        a.destroy(c);
    }

    pub fn copy(c: *const Cap) !*Cap {
        const n = try a.create(Cap);
        n.* = c.*;
        n.fill = null;
        n.line = null;
        errdefer n.destroy();
        n.fill = try copyPath(c.fill);
        n.line = try copyPath(c.line);
        return n;
    }
};

pub fn copyPath(p: ?*const geom.Path) !?*geom.Path {
    const q = p orelse return null;
    const n = try a.create(geom.Path);
    errdefer a.destroy(n);
    n.* = try q.clone();
    return n;
}

pub const Pen = struct {
    width: f32 = 1,
    unit: i32 = 2, // UnitPixel's: as the world's
    brush: paint.Brush = .{ .kind = paint.solid },
    start_cap: i32 = cap_flat,
    end_cap: i32 = cap_flat,
    dash_cap: i32 = cap_flat,
    join: i32 = join_miter,
    miter: f32 = 10,
    dash_style: i32 = 0,
    dashes: []f32 = &.{}, // custom (DashStyleCustom), in widths
    dash_offset: f32 = 0,
    alignment: i32 = 0,
    compound: []f32 = &.{},
    xform: geom.Matrix = .{},
    custom_start: ?*Cap = null,
    custom_end: ?*Cap = null,

    pub fn deinit(p: *Pen) void {
        p.brush.deinit();
        a.free(p.dashes);
        a.free(p.compound);
        if (p.custom_start) |c| c.destroy();
        if (p.custom_end) |c| c.destroy();
    }

    pub fn clone(p: *const Pen) !Pen {
        var q = p.*;
        q.brush = try p.brush.clone();
        q.dashes = try a.dupe(f32, p.dashes);
        q.compound = try a.dupe(f32, p.compound);
        q.custom_start = if (p.custom_start) |c| try c.copy() else null;
        q.custom_end = if (p.custom_end) |c| try c.copy() else null;
        return q;
    }

    // A cap as drawn (custom ones: their base or an arrow)
    pub fn capOf(p: *const Pen, start: bool) i32 {
        const cap = if (start) p.start_cap else p.end_cap;
        if (cap != cap_custom) return cap;
        const c = (if (start) p.custom_start else p.custom_end) orelse return cap_flat;
        return if (c.arrow) cap_arrow_anchor else c.base_cap;
    }

    // The pattern in widths (empty: solid)
    pub fn pattern(p: *const Pen) []const f32 {
        return switch (p.dash_style) {
            1 => &.{ 3, 1 },
            2 => &.{ 1, 1 },
            3 => &.{ 3, 1, 1, 1 },
            4 => &.{ 3, 1, 1, 1, 1, 1 },
            5 => p.dashes,
            else => &.{},
        };
    }
};

pub const Polys = std.ArrayListUnmanaged(std.ArrayListUnmanaged(PointF));

pub fn free(out: *Polys) void {
    for (out.items) |*p| p.deinit(a);
    out.deinit(a);
}

fn add(out: *Polys, pts: []const PointF) !void {
    if (pts.len < 3) return;
    var p: std.ArrayListUnmanaged(PointF) = .empty;
    errdefer p.deinit(a);
    try p.appendSlice(a, pts);
    // one orientation for all (positive area in device space):
    var area: f32 = 0;
    for (pts, 0..) |q0, i| {
        const q1 = pts[(i + 1) % pts.len];
        area += q0.X * q1.Y - q1.X * q0.Y;
    }
    if (area < 0) std.mem.reverse(PointF, p.items);
    try out.append(a, p);
}

fn pt(x: f32, y: f32) PointF {
    return .{ .X = x, .Y = y };
}

fn normal(p0: PointF, p1: PointF, hw: f32) ?PointF {
    const dx = p1.X - p0.X;
    const dy = p1.Y - p0.Y;
    const l = @sqrt(dx * dx + dy * dy);
    if (l < 1e-6) return null;
    return pt(-dy / l * hw, dx / l * hw);
}

fn disc(out: *Polys, c: PointF, r: f32) !void {
    var ring: [24]PointF = undefined;
    for (&ring, 0..) |*q, i| {
        const t = @as(f32, @floatFromInt(i)) * 2 * std.math.pi / 24;
        q.* = pt(c.X + r * @cos(t), c.Y + r * @sin(t));
    }
    try add(out, &ring);
}

// The end at p of a segment leaving towards q (dir from q to p)
fn capAt(out: *Polys, p: PointF, q: PointF, hw: f32, cap: i32) !void {
    const n = normal(q, p, hw) orelse return;
    const l = @sqrt(n.X * n.X + n.Y * n.Y);
    const d = pt(n.Y / l * hw, -n.X / l * hw); // along the line, out
    switch (cap) {
        cap_square => try add(out, &.{ pt(p.X + n.X, p.Y + n.Y), pt(p.X + n.X + d.X, p.Y + n.Y + d.Y), pt(p.X - n.X + d.X, p.Y - n.Y + d.Y), pt(p.X - n.X, p.Y - n.Y) }),
        cap_round => try disc(out, p, hw),
        cap_triangle => try add(out, &.{ pt(p.X + n.X, p.Y + n.Y), pt(p.X + d.X, p.Y + d.Y), pt(p.X - n.X, p.Y - n.Y) }),
        cap_round_anchor => try disc(out, p, hw * 2),
        cap_square_anchor => {
            const s = hw * 2;
            try add(out, &.{ pt(p.X - s, p.Y - s), pt(p.X + s, p.Y - s), pt(p.X + s, p.Y + s), pt(p.X - s, p.Y + s) });
        },
        cap_diamond_anchor => {
            const s = hw * 2;
            try add(out, &.{ pt(p.X, p.Y - s), pt(p.X + s, p.Y), pt(p.X, p.Y + s), pt(p.X - s, p.Y) });
        },
        cap_arrow_anchor => {
            const k = 2.0;
            try add(out, &.{ pt(p.X + d.X * k, p.Y + d.Y * k), pt(p.X + n.X * k, p.Y + n.Y * k), pt(p.X - n.X * k, p.Y - n.Y * k) });
        },
        else => {},
    }
}

// The join at v between segments from u and to w, on the outer side
fn joinAt(out: *Polys, u: PointF, v: PointF, w: PointF, hw: f32, kind: i32, limit: f32) !void {
    const n0 = normal(u, v, hw) orelse return;
    const n1 = normal(v, w, hw) orelse return;
    const cross = (v.X - u.X) * (w.Y - v.Y) - (v.Y - u.Y) * (w.X - v.X);
    if (@abs(cross) < 1e-9) return;
    // the outer side: left turn, the right normals:
    const s: f32 = if (cross > 0) -1 else 1;
    const a0 = pt(v.X + n0.X * s, v.Y + n0.Y * s);
    const a1 = pt(v.X + n1.X * s, v.Y + n1.Y * s);
    switch (kind) {
        join_round => try disc(out, v, hw),
        join_bevel => try add(out, &.{ v, a0, a1 }),
        else => {
            // the miter's tip: the offset lines' meeting point:
            const d0 = pt(v.X - u.X, v.Y - u.Y);
            const d1 = pt(w.X - v.X, w.Y - v.Y);
            const den = d0.X * d1.Y - d0.Y * d1.X;
            if (den == 0) return add(out, &.{ v, a0, a1 });
            const t = ((a1.X - a0.X) * d1.Y - (a1.Y - a0.Y) * d1.X) / den;
            const tip = pt(a0.X + d0.X * t, a0.Y + d0.Y * t);
            const mx = tip.X - v.X;
            const my = tip.Y - v.Y;
            if (@sqrt(mx * mx + my * my) <= limit * hw) {
                try add(out, &.{ v, a0, tip, a1 });
            } else if (kind == join_miter_clipped) {
                // cut at the limit:
                const k = limit * hw / @sqrt(mx * mx + my * my);
                const c0 = pt(a0.X + (tip.X - a0.X) * k, a0.Y + (tip.Y - a0.Y) * k);
                const c1 = pt(a1.X + (tip.X - a1.X) * k, a1.Y + (tip.Y - a1.Y) * k);
                try add(out, &.{ v, a0, c0, c1, a1 });
            } else try add(out, &.{ v, a0, a1 });
        },
    }
}

// One solid piece: open (with caps) or closed
fn piece(out: *Polys, pts: []const PointF, closed: bool, hw: f32, pen: *const Pen, start_cap: i32, end_cap: i32) !void {
    if (pts.len < 2) {
        if (pts.len == 1 and (start_cap == cap_round or start_cap == cap_square)) try capAt(out, pts[0], pt(pts[0].X - 1, pts[0].Y), hw, start_cap);
        return;
    }
    const n = pts.len;
    const segs = if (closed) n else n - 1;
    for (0..segs) |i| {
        const p0 = pts[i];
        const p1 = pts[(i + 1) % n];
        const nr = normal(p0, p1, hw) orelse continue;
        try add(out, &.{ pt(p0.X + nr.X, p0.Y + nr.Y), pt(p1.X + nr.X, p1.Y + nr.Y), pt(p1.X - nr.X, p1.Y - nr.Y), pt(p0.X - nr.X, p0.Y - nr.Y) });
    }
    if (closed) {
        for (0..n) |i| try joinAt(out, pts[(i + n - 1) % n], pts[i], pts[(i + 1) % n], hw, pen.join, pen.miter);
    } else {
        for (1..n - 1) |i| try joinAt(out, pts[i - 1], pts[i], pts[i + 1], hw, pen.join, pen.miter);
        try capAt(out, pts[0], pts[1], hw, start_cap);
        try capAt(out, pts[n - 1], pts[n - 2], hw, end_cap);
    }
}

// The dashes of a polyline: on and off by the pattern, from offset
fn dashed(out: *Polys, pts: []const PointF, closed: bool, hw: f32, pen: *const Pen, pat: []const f32) !void {
    const w = hw * 2;
    var total: f32 = 0;
    for (pat) |d| total += d * w;
    if (total <= 0) return piece(out, pts, closed, hw, pen, pen.capOf(true), pen.capOf(false));
    var idx: usize = 0;
    var left = pat[0] * w;
    // the offset (in widths) into the pattern:
    var off = @mod(pen.dash_offset * w, total);
    while (off > 0) {
        if (off >= left) {
            off -= left;
            idx = (idx + 1) % pat.len;
            left = pat[idx] * w;
        } else {
            left -= off;
            off = 0;
        }
    }
    var cur: std.ArrayListUnmanaged(PointF) = .empty;
    defer cur.deinit(a);
    var on = idx % 2 == 0;
    if (on) try cur.append(a, pts[0]);
    const n = pts.len;
    const segs = if (closed) n else n - 1;
    for (0..segs) |i| {
        var pos = pts[i];
        const p1 = pts[(i + 1) % n];
        const len = @sqrt((p1.X - pos.X) * (p1.X - pos.X) + (p1.Y - pos.Y) * (p1.Y - pos.Y));
        if (len == 0) continue;
        const ux = (p1.X - pos.X) / len;
        const uy = (p1.Y - pos.Y) / len;
        var remain = len;
        while (true) {
            if (left >= remain) {
                left -= remain;
                if (on) try cur.append(a, p1);
                break;
            }
            const q = pt(pos.X + ux * left, pos.Y + uy * left);
            remain -= left;
            pos = q;
            // a dash ends at q, or the next starts there:
            if (on) {
                try cur.append(a, q);
                try piece(out, cur.items, false, hw, pen, pen.dash_cap, pen.dash_cap);
            }
            cur.clearRetainingCapacity();
            if (!on) try cur.append(a, q);
            on = !on;
            idx = (idx + 1) % pat.len;
            left = pat[idx] * w;
        }
    }
    if (on and cur.items.len >= 2) try piece(out, cur.items, false, hw, pen, pen.dash_cap, pen.dash_cap);
}

// The outline of a flattened path for pen at scale (world to device)
pub fn outline(flat: *const geom.Flat, pen: *const Pen, scale: f32) !Polys {
    var out: Polys = .empty;
    errdefer free(&out);
    const dev = pen.width * scale;
    const hw = @max(dev, 1) / 2;
    const pat = pen.pattern();
    for (flat.polys.items) |poly| {
        const pts = poly.pts.items;
        if (pat.len >= 2) try dashed(&out, pts, poly.closed, hw, pen, pat) else try piece(&out, pts, poly.closed, hw, pen, pen.capOf(true), pen.capOf(false));
    }
    return out;
}

// Polygons as a Flat for the filler
pub fn asFlat(polys: *const Polys) !geom.Flat {
    var f: geom.Flat = .{};
    errdefer f.deinit();
    for (polys.items) |p| {
        var q: geom.Poly = .{ .closed = true };
        try q.pts.appendSlice(a, p.items);
        try f.polys.append(a, q);
    }
    return f;
}
