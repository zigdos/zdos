// MATRICES AND PATHS: GDI+'s affine matrices (m11 m12 m21 m22 dx dy)
// and paths of points and types, arcs and curves kept as Béziers;
// flattened to polylines in device pixels for filling and stroking
const std = @import("std");
const zdos = @import("zdos");
const T = zdos.gdiplus_api;
const a = zdos.allocator;
const PointF = T.PointF;

pub const Matrix = struct {
    m: [6]f32 = .{ 1, 0, 0, 1, 0, 0 },

    pub fn apply(x: Matrix, p: PointF) PointF {
        const m = x.m;
        return .{ .X = m[0] * p.X + m[2] * p.Y + m[4], .Y = m[1] * p.X + m[3] * p.Y + m[5] };
    }

    // A vector: no translation
    pub fn applyVector(x: Matrix, p: PointF) PointF {
        const m = x.m;
        return .{ .X = m[0] * p.X + m[2] * p.Y, .Y = m[1] * p.X + m[3] * p.Y };
    }

    // x then y
    pub fn then(x: Matrix, y: Matrix) Matrix {
        const p = x.m;
        const q = y.m;
        return .{ .m = .{
            p[0] * q[0] + p[1] * q[2],
            p[0] * q[1] + p[1] * q[3],
            p[2] * q[0] + p[3] * q[2],
            p[2] * q[1] + p[3] * q[3],
            p[4] * q[0] + p[5] * q[2] + q[4],
            p[4] * q[1] + p[5] * q[3] + q[5],
        } };
    }

    // GDI+'s orders: Prepend (0) puts the new one first
    pub fn combine(x: *Matrix, y: Matrix, order: i32) void {
        x.* = if (order == 0) y.then(x.*) else x.then(y);
    }

    pub fn det(x: Matrix) f32 {
        return x.m[0] * x.m[3] - x.m[1] * x.m[2];
    }

    pub fn invert(x: Matrix) ?Matrix {
        const d = x.det();
        if (d == 0 or !std.math.isFinite(d)) return null;
        const m = x.m;
        return .{ .m = .{
            m[3] / d,
            -m[1] / d,
            -m[2] / d,
            m[0] / d,
            (m[2] * m[5] - m[3] * m[4]) / d,
            (m[1] * m[4] - m[0] * m[5]) / d,
        } };
    }

    pub fn isIdentity(x: Matrix) bool {
        return std.mem.eql(f32, &x.m, &.{ 1, 0, 0, 1, 0, 0 });
    }

    // The scale a length gets (for flatness and hairlines)
    pub fn scale(x: Matrix) f32 {
        return @sqrt(@abs(x.det()));
    }

    pub fn translation(dx: f32, dy: f32) Matrix {
        return .{ .m = .{ 1, 0, 0, 1, dx, dy } };
    }

    pub fn scaling(sx: f32, sy: f32) Matrix {
        return .{ .m = .{ sx, 0, 0, sy, 0, 0 } };
    }

    // Degrees, clockwise on the screen (y down)
    pub fn rotation(deg: f32) Matrix {
        const r = deg * std.math.pi / 180;
        const c = @cos(r);
        const s = @sin(r);
        return .{ .m = .{ c, s, -s, c, 0, 0 } };
    }

    pub fn shearing(sx: f32, sy: f32) Matrix {
        return .{ .m = .{ 1, sy, sx, 1, 0, 0 } };
    }
};

// PathPointType
pub const pt_start: u8 = 0;
pub const pt_line: u8 = 1;
pub const pt_bezier: u8 = 3;
pub const pt_mask: u8 = 0x07;
pub const pt_marker: u8 = 0x20;
pub const pt_close: u8 = 0x80;

pub const Path = struct {
    points: std.ArrayListUnmanaged(PointF) = .empty,
    types: std.ArrayListUnmanaged(u8) = .empty,
    winding: bool = false, // FillModeWinding (1), else alternate
    new_figure: bool = true,

    pub fn deinit(p: *Path) void {
        p.points.deinit(a);
        p.types.deinit(a);
    }

    pub fn clone(p: *const Path) !Path {
        var q: Path = .{ .winding = p.winding, .new_figure = p.new_figure };
        try q.points.appendSlice(a, p.points.items);
        try q.types.appendSlice(a, p.types.items);
        return q;
    }

    pub fn reset(p: *Path) void {
        p.points.clearRetainingCapacity();
        p.types.clearRetainingCapacity();
        p.winding = false;
        p.new_figure = true;
    }

    fn put(p: *Path, q: PointF, t: u8) !void {
        try p.points.append(a, q);
        try p.types.append(a, t);
    }

    // The first point of a piece: a new figure's start, else a line
    // from the figure's last point (unless it is that point)
    pub fn moveOrLine(p: *Path, q: PointF) !void {
        if (p.new_figure or p.points.items.len == 0) {
            try p.put(q, pt_start);
            p.new_figure = false;
            return;
        }
        const last = p.points.items[p.points.items.len - 1];
        if (last.X != q.X or last.Y != q.Y) try p.put(q, pt_line);
    }

    pub fn lineTo(p: *Path, q: PointF) !void {
        try p.put(q, pt_line);
    }

    pub fn bezierTo(p: *Path, c1: PointF, c2: PointF, e: PointF) !void {
        try p.put(c1, pt_bezier);
        try p.put(c2, pt_bezier);
        try p.put(e, pt_bezier);
    }

    pub fn startFigure(p: *Path) void {
        p.new_figure = true;
    }

    pub fn closeFigure(p: *Path) void {
        if (p.types.items.len == 0) return;
        p.types.items[p.types.items.len - 1] |= pt_close;
        p.new_figure = true;
    }

    // Every open figure closed
    pub fn closeAll(p: *Path) void {
        const t = p.types.items;
        var i: usize = 0;
        while (i < t.len) : (i += 1) {
            const end = i + 1 == t.len or t[i + 1] & pt_mask == pt_start;
            if (end) t[i] |= pt_close;
        }
        p.new_figure = true;
    }

    pub fn addLines(p: *Path, pts: []const PointF) !void {
        if (pts.len == 0) return;
        try p.moveOrLine(pts[0]);
        for (pts[1..]) |q| try p.lineTo(q);
    }

    pub fn addBeziers(p: *Path, pts: []const PointF) !void {
        if (pts.len < 4) return;
        try p.moveOrLine(pts[0]);
        var i: usize = 1;
        while (i + 2 < pts.len) : (i += 3) try p.bezierTo(pts[i], pts[i + 1], pts[i + 2]);
    }

    pub fn addPolygon(p: *Path, pts: []const PointF) !void {
        if (pts.len < 2) return;
        p.new_figure = true;
        try p.addLines(pts);
        p.closeFigure();
    }

    pub fn addRect(p: *Path, x: f32, y: f32, w: f32, h: f32) !void {
        if (w == 0 or h == 0) return;
        try p.addPolygon(&.{ .{ .X = x, .Y = y }, .{ .X = x + w, .Y = y }, .{ .X = x + w, .Y = y + h }, .{ .X = x, .Y = y + h } });
    }

    // A point of the ellipse in x, y, w, h at an angle (GDI+'s: of the
    // ellipse itself, not its parameter), and that parameter
    fn ellipseParam(w: f32, h: f32, deg: f32) f32 {
        const r = deg * std.math.pi / 180;
        if (w == h) return r;
        const t = std.math.atan2(@sin(r) / h, @cos(r) / w);
        // the same turn as the angle (beyond ±180):
        const k = @round((r - t) / (2 * std.math.pi));
        return t + k * 2 * std.math.pi;
    }

    // An arc of Béziers, 90 degrees at most each; first: its start
    // joined to the figure (moveOrLine)
    pub fn addArc(p: *Path, x: f32, y: f32, w: f32, h: f32, start: f32, sweep_in: f32) !void {
        const rx = w / 2;
        const ry = h / 2;
        const cx = x + rx;
        const cy = y + ry;
        const sweep = std.math.clamp(sweep_in, -360, 360);
        var t0 = ellipseParam(w, h, start);
        const t1 = if (@abs(sweep) >= 360) t0 + std.math.copysign(@as(f32, 2 * std.math.pi), sweep) else ellipseParam(w, h, start + sweep);
        const total = t1 - t0;
        const n: usize = @max(1, @as(usize, @intFromFloat(@ceil(@abs(total) / (std.math.pi / 2.0) - 1e-4))));
        const step = total / @as(f32, @floatFromInt(n));
        const k = 4.0 / 3.0 * @tan(step / 4);
        try p.moveOrLine(.{ .X = cx + rx * @cos(t0), .Y = cy + ry * @sin(t0) });
        for (0..n) |_| {
            const t = t0 + step;
            const c0 = @cos(t0);
            const s0 = @sin(t0);
            const c1 = @cos(t);
            const s1 = @sin(t);
            try p.bezierTo(
                .{ .X = cx + rx * (c0 - k * s0), .Y = cy + ry * (s0 + k * c0) },
                .{ .X = cx + rx * (c1 + k * s1), .Y = cy + ry * (s1 - k * c1) },
                .{ .X = cx + rx * c1, .Y = cy + ry * s1 },
            );
            t0 = t;
        }
    }

    pub fn addEllipse(p: *Path, x: f32, y: f32, w: f32, h: f32) !void {
        p.new_figure = true;
        try p.addArc(x, y, w, h, 0, 360);
        p.closeFigure();
    }

    pub fn addPie(p: *Path, x: f32, y: f32, w: f32, h: f32, start: f32, sweep: f32) !void {
        p.new_figure = true;
        try p.moveOrLine(.{ .X = x + w / 2, .Y = y + h / 2 });
        try p.addArc(x, y, w, h, start, sweep);
        p.closeFigure();
    }

    // Cardinal splines (GDI+'s tension, 0.5 its default) as Béziers
    pub fn addCurve(p: *Path, pts: []const PointF, tension: f32, closed: bool) !void {
        if (!closed) return p.addCurvePart(pts, 0, pts.len -| 1, tension);
        const n = pts.len;
        if (n < 2) return;
        p.new_figure = true;
        try p.moveOrLine(pts[0]);
        const k = tension / 3;
        for (0..n) |i| {
            const p0 = pts[if (i == 0) n - 1 else i - 1];
            const p1 = pts[i];
            const p2 = pts[(i + 1) % n];
            const p3 = pts[(i + 2) % n];
            try p.bezierTo(
                .{ .X = p1.X + k * (p2.X - p0.X), .Y = p1.Y + k * (p2.Y - p0.Y) },
                .{ .X = p2.X - k * (p3.X - p1.X), .Y = p2.Y - k * (p3.Y - p1.Y) },
                p2,
            );
        }
        p.closeFigure();
    }

    // Segments first.. of the open curve through pts; the points
    // beside them still bend its ends
    pub fn addCurvePart(p: *Path, pts: []const PointF, first: usize, segs: usize, tension: f32) !void {
        const n = pts.len;
        if (n < 2 or segs == 0 or first + segs >= n) return;
        try p.moveOrLine(pts[first]);
        const k = tension / 3;
        for (first..first + segs) |i| {
            const p0 = pts[if (i == 0) 0 else i - 1];
            const p1 = pts[i];
            const p2 = pts[i + 1];
            const p3 = pts[if (i + 2 < n) i + 2 else n - 1];
            try p.bezierTo(
                .{ .X = p1.X + k * (p2.X - p0.X), .Y = p1.Y + k * (p2.Y - p0.Y) },
                .{ .X = p2.X - k * (p3.X - p1.X), .Y = p2.Y - k * (p3.Y - p1.Y) },
                p2,
            );
        }
    }

    // Another path's figures; connect: its first joins this figure
    pub fn addPath(p: *Path, q: *const Path, connect: bool) !void {
        for (q.points.items, q.types.items, 0..) |pt, t, i| {
            if (i == 0 and connect and !p.new_figure and p.points.items.len > 0) {
                try p.lineTo(pt);
                continue;
            }
            try p.put(pt, t);
        }
        if (q.points.items.len > 0) p.new_figure = q.new_figure;
    }

    pub fn transform(p: *Path, m: Matrix) void {
        for (p.points.items) |*q| q.* = m.apply(q.*);
    }

    // Bounds of its points (Béziers by their control points)
    pub fn bounds(p: *const Path, m: Matrix) T.RectF {
        if (p.points.items.len == 0) return .{ .X = 0, .Y = 0, .Width = 0, .Height = 0 };
        var lo: PointF = .{ .X = std.math.inf(f32), .Y = std.math.inf(f32) };
        var hi: PointF = .{ .X = -std.math.inf(f32), .Y = -std.math.inf(f32) };
        for (p.points.items) |q0| {
            const q = m.apply(q0);
            lo = .{ .X = @min(lo.X, q.X), .Y = @min(lo.Y, q.Y) };
            hi = .{ .X = @max(hi.X, q.X), .Y = @max(hi.Y, q.Y) };
        }
        return .{ .X = lo.X, .Y = lo.Y, .Width = hi.X - lo.X, .Height = hi.Y - lo.Y };
    }

    // Each figure's points the other way round: a point takes the type
    // of the segment it now ends, the close flag the new end
    pub fn reverse(p: *Path) void {
        const pts = p.points.items;
        const t = p.types.items;
        var i: usize = 0;
        while (i < pts.len) {
            var j = i + 1;
            while (j < pts.len and t[j] & pt_mask != pt_start) j += 1;
            const n = j - i;
            const old = a.dupe(u8, t[i..j]) catch return;
            defer a.free(old);
            const closed = old[n - 1] & pt_close != 0;
            std.mem.reverse(PointF, pts[i..j]);
            t[i] = pt_start;
            for (1..n) |k| t[i + k] = old[n - k] & (pt_mask | pt_marker);
            if (closed) t[j - 1] |= pt_close;
            i = j;
        }
    }
};

// FLATTENED: each figure a polyline in device pixels, closed or not
pub const Poly = struct {
    pts: std.ArrayListUnmanaged(PointF) = .empty,
    closed: bool = false,
};

pub const Flat = struct {
    polys: std.ArrayListUnmanaged(Poly) = .empty,

    pub fn deinit(f: *Flat) void {
        for (f.polys.items) |*p| p.pts.deinit(a);
        f.polys.deinit(a);
    }
};

fn flattenBezier(out: *std.ArrayListUnmanaged(PointF), p0: PointF, p1: PointF, p2: PointF, p3: PointF, tol: f32, depth: u8) !void {
    // flat enough: the controls near the chord
    const dx = p3.X - p0.X;
    const dy = p3.Y - p0.Y;
    const d1 = @abs((p1.X - p3.X) * dy - (p1.Y - p3.Y) * dx);
    const d2 = @abs((p2.X - p3.X) * dy - (p2.Y - p3.Y) * dx);
    const len2 = dx * dx + dy * dy;
    if (depth >= 16 or (d1 + d2) * (d1 + d2) <= tol * tol * @max(len2, 1e-6)) {
        try out.append(a, p3);
        return;
    }
    const m01: PointF = .{ .X = (p0.X + p1.X) / 2, .Y = (p0.Y + p1.Y) / 2 };
    const m12: PointF = .{ .X = (p1.X + p2.X) / 2, .Y = (p1.Y + p2.Y) / 2 };
    const m23: PointF = .{ .X = (p2.X + p3.X) / 2, .Y = (p2.Y + p3.Y) / 2 };
    const ma: PointF = .{ .X = (m01.X + m12.X) / 2, .Y = (m01.Y + m12.Y) / 2 };
    const mb: PointF = .{ .X = (m12.X + m23.X) / 2, .Y = (m12.Y + m23.Y) / 2 };
    const mid: PointF = .{ .X = (ma.X + mb.X) / 2, .Y = (ma.Y + mb.Y) / 2 };
    try flattenBezier(out, p0, m01, ma, mid, tol, depth + 1);
    try flattenBezier(out, mid, mb, m23, p3, tol, depth + 1);
}

// The path through m, Béziers within tol pixels
pub fn flatten(p: *const Path, m: Matrix, tol: f32) !Flat {
    var f: Flat = .{};
    errdefer f.deinit();
    const pts = p.points.items;
    const types = p.types.items;
    var i: usize = 0;
    while (i < pts.len) {
        var poly: Poly = .{};
        try poly.pts.append(a, m.apply(pts[i]));
        if (types[i] & pt_close != 0) poly.closed = true;
        i += 1;
        while (i < pts.len and types[i] & pt_mask != pt_start) {
            const t = types[i];
            if (t & pt_mask == pt_bezier and i + 2 < pts.len) {
                const last = poly.pts.items[poly.pts.items.len - 1];
                try flattenBezier(&poly.pts, last, m.apply(pts[i]), m.apply(pts[i + 1]), m.apply(pts[i + 2]), tol, 0);
                if (types[i + 2] & pt_close != 0) poly.closed = true;
                i += 3;
            } else {
                try poly.pts.append(a, m.apply(pts[i]));
                if (t & pt_close != 0) poly.closed = true;
                i += 1;
            }
        }
        try f.polys.append(a, poly);
    }
    return f;
}
