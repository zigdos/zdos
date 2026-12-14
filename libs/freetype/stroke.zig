// Strokes: outlines widened into borders (ftstroke.h)
const std = @import("std");
const t = @import("types.zig");
const mem = @import("mem.zig");
const outline = @import("outline.zig");
const path = @import("path.zig");
const glyph = @import("glyph.zig");

const List = std.ArrayListUnmanaged;
const pi = std.math.pi;
// flattening tolerance, 26.6 units:
const tol = 5.0;

const cap_butt = 0;
const cap_round = 1;
const cap_square = 2;
const join_round = 0;
const join_bevel = 1;
const join_miter_variable = 2;
const join_miter_fixed = 3;
const left = 0;
const right = 1;

// GEOMETRY

const P = struct {
    x: f64,
    y: f64,

    fn of(v: t.Vector) P {
        return .{ .x = @floatFromInt(v.x), .y = @floatFromInt(v.y) };
    }
    fn add(a: P, b: P) P {
        return .{ .x = a.x + b.x, .y = a.y + b.y };
    }
    fn sub(a: P, b: P) P {
        return .{ .x = a.x - b.x, .y = a.y - b.y };
    }
    fn mul(a: P, k: f64) P {
        return .{ .x = a.x * k, .y = a.y * k };
    }
    fn dot(a: P, b: P) f64 {
        return a.x * b.x + a.y * b.y;
    }
    fn cross(a: P, b: P) f64 {
        return a.x * b.y - a.y * b.x;
    }
    fn len(a: P) f64 {
        return @sqrt(a.dot(a));
    }
    // left normal:
    fn perp(a: P) P {
        return .{ .x = -a.y, .y = a.x };
    }
    fn rot(a: P, c: f64, s: f64) P {
        return .{ .x = a.x * c - a.y * s, .y = a.x * s + a.y * c };
    }
};

fn dir(a: P, b: P) P {
    const d = b.sub(a);
    return d.mul(1 / d.len());
}

fn near(a: P, b: P) bool {
    const d = b.sub(a);
    return d.dot(d) < 0.25;
}

fn f(i: usize) f64 {
    return @floatFromInt(i);
}

fn clampSteps(n: f64, max: f64) usize {
    if (!(n >= 1)) return 1;
    return @intFromFloat(@min(n, max));
}

// Segments of an arc of radius r turning by angle:
fn arcSteps(angle: f64, r: f64) usize {
    const step = if (r > tol) 2 * std.math.acos(1 - tol / r) else pi / 2.0;
    return clampSteps(@ceil(@abs(angle) / step), 64);
}

fn rnd(x: f64) t.Pos {
    if (x != x) return 0;
    return @intFromFloat(@round(@max(-1e9, @min(1e9, x))));
}

// STROKER

const Border = struct {
    pts: List(t.Vector) = .empty,
    ends: List(u32) = .empty,
};

pub const Stroker = struct {
    lib: *mem.Library,
    radius: f64 = 0,
    cap: c_uint = cap_butt,
    join: c_uint = join_round,
    miter: f64 = 1,
    open: bool = false,
    active: bool = false,
    path: List(P) = .empty,
    side: [2]List(P) = .{ .empty, .empty },
    borders: [2]Border = .{ .{}, .{} },

    fn gpa(s: *Stroker) std.mem.Allocator {
        return s.lib.gpa();
    }

    fn last(s: *Stroker) P {
        return s.path.items[s.path.items.len - 1];
    }

    fn push(s: *Stroker, p: P) !void {
        if (s.path.items.len > 0 and near(s.last(), p)) return;
        try s.path.append(s.gpa(), p);
    }

    fn begin(s: *Stroker, p: P, open: bool) !void {
        if (s.active) try s.finish();
        s.path.clearRetainingCapacity();
        s.open = open;
        s.active = true;
        try s.push(p);
    }

    fn conicTo(s: *Stroker, c: P, to: P) !void {
        const p0 = s.last();
        const d = p0.sub(c.mul(2)).add(to).len() / 4;
        const n = clampSteps(@ceil(@sqrt(d / tol)), 128);
        for (1..n + 1) |i| {
            const k = f(i) / f(n);
            const u = 1 - k;
            try s.push(p0.mul(u * u).add(c.mul(2 * u * k)).add(to.mul(k * k)));
        }
    }

    fn cubicTo(s: *Stroker, c1: P, c2: P, to: P) !void {
        const p0 = s.last();
        const d1 = p0.sub(c1.mul(2)).add(c2).len();
        const d2 = c1.sub(c2.mul(2)).add(to).len();
        const n = clampSteps(@ceil(@sqrt(0.75 * @max(d1, d2) / tol)), 128);
        for (1..n + 1) |i| {
            const k = f(i) / f(n);
            const u = 1 - k;
            const a = p0.mul(u * u * u).add(c1.mul(3 * u * u * k));
            try s.push(a.add(c2.mul(3 * u * k * k)).add(to.mul(k * k * k)));
        }
    }

    fn put(s: *Stroker, which: usize, p: P) !void {
        try s.side[which].append(s.gpa(), p);
    }

    // Intermediate points of an arc around v starting at v + r*n0:
    fn arc(s: *Stroker, which: usize, v: P, n0: P, angle: f64) !void {
        const k = arcSteps(angle, s.radius);
        const a = angle / f(k);
        const c = @cos(a);
        const sn = @sin(a);
        var n = n0;
        for (1..k) |_| {
            n = n.rot(c, sn);
            try s.put(which, v.add(n.mul(s.radius)));
        }
    }

    // From e + r*perp(u) to e - r*perp(u), around the front:
    fn capAt(s: *Stroker, e: P, u: P) !void {
        const n = u.perp().mul(s.radius);
        const ur = u.mul(s.radius);
        switch (s.cap) {
            cap_square => {
                try s.put(left, e.add(n).add(ur));
                try s.put(left, e.sub(n).add(ur));
            },
            cap_round => try s.arc(left, e, u.perp(), -pi),
            else => {},
        }
    }

    fn dotAt(s: *Stroker, c: P) !void {
        const r = s.radius;
        switch (s.cap) {
            cap_round => {
                try s.put(left, c.add(.{ .x = r, .y = 0 }));
                try s.arc(left, c, .{ .x = 1, .y = 0 }, -2 * pi);
            },
            cap_square => {
                try s.put(left, c.add(.{ .x = r, .y = r }));
                try s.put(left, c.add(.{ .x = r, .y = -r }));
                try s.put(left, c.add(.{ .x = -r, .y = -r }));
                try s.put(left, c.add(.{ .x = -r, .y = r }));
            },
            else => {},
        }
    }

    fn joinAt(s: *Stroker, a: P, v: P, b: P) !void {
        const r = s.radius;
        const ua = dir(a, v);
        const ub = dir(v, b);
        const la = v.sub(a).len();
        const lb = b.sub(v).len();
        const cr = ua.cross(ub);
        const dt = ua.dot(ub);
        const turn = if (cr == 0 and dt < 0) pi else std.math.atan2(cr, dt);
        const c = 1 + dt;
        for ([2]usize{ left, right }) |which| {
            const sg: f64 = if (which == left) 1 else -1;
            const na = ua.perp().mul(sg);
            const nb = ub.perp().mul(sg);
            const outer = sg * turn < 0;
            const pa = v.add(na.mul(r));
            const pb = v.add(nb.mul(r));
            const ratio = if (c > 1e-12) @sqrt(2 / c) else std.math.inf(f64);
            const miter = s.join == join_miter_variable or
                s.join == join_miter_fixed;
            // nearly straight, a short inner overlap, or a miter: one point
            if (c > 1e-9) {
                const mp = v.add(na.add(nb).mul(r / c));
                const short = r * @abs(cr) / c <= 0.5 * @min(la, lb);
                const sharp = r * (ratio - 1) > tol and
                    !(miter and ratio <= s.miter);
                if ((outer and !sharp) or (!outer and short)) {
                    try s.put(which, mp);
                    continue;
                }
            }
            try s.put(which, pa);
            if (!outer) {
                try s.put(which, v);
            } else switch (s.join) {
                join_bevel => {},
                join_miter_variable, join_miter_fixed => {
                    if (s.join == join_miter_variable) {
                        // clip perpendicular to the bisector:
                        const bi = na.add(nb);
                        const bl = bi.len();
                        const bu = if (bl > 1e-9) bi.mul(1 / bl) else ua;
                        const ud = ua.dot(bu);
                        if (ud > 1e-9) {
                            const k = r * (s.miter - na.dot(bu)) / ud;
                            try s.put(which, pa.add(ua.mul(k)));
                            try s.put(which, pb.sub(ub.mul(k)));
                        }
                    }
                },
                else => try s.arc(which, v, na, turn),
            }
            try s.put(which, pb);
        }
    }

    fn emit(s: *Stroker, b: *Border, src: []const P) !void {
        const base = b.pts.items.len;
        try b.pts.ensureUnusedCapacity(s.gpa(), src.len);
        try b.ends.ensureUnusedCapacity(s.gpa(), 1);
        for (src) |p| {
            const v: t.Vector = .{ .x = rnd(p.x), .y = rnd(p.y) };
            const items = b.pts.items;
            if (items.len > base) {
                const q = items[items.len - 1];
                if (q.x == v.x and q.y == v.y) continue;
            }
            b.pts.appendAssumeCapacity(v);
        }
        while (b.pts.items.len > base + 1) {
            const q = b.pts.items[b.pts.items.len - 1];
            const z = b.pts.items[base];
            if (q.x != z.x or q.y != z.y) break;
            b.pts.items.len -= 1;
        }
        if (b.pts.items.len < base + 3) {
            b.pts.shrinkRetainingCapacity(base);
            return;
        }
        b.ends.appendAssumeCapacity(@intCast(b.pts.items.len - 1));
    }

    fn finish(s: *Stroker) !void {
        s.active = false;
        var pts = s.path.items;
        if (pts.len == 0) return;
        if (!s.open) {
            while (pts.len > 1 and near(pts[pts.len - 1], pts[0])) pts.len -= 1;
        }
        const r = s.radius;
        const L = &s.side[left];
        const R = &s.side[right];
        L.clearRetainingCapacity();
        R.clearRetainingCapacity();
        if (pts.len == 1) {
            if (!s.open) return;
            try s.dotAt(pts[0]);
            return s.emit(&s.borders[left], L.items);
        }
        if (s.open) {
            const m = pts.len - 1;
            const us = dir(pts[0], pts[1]);
            const ue = dir(pts[m - 1], pts[m]);
            try s.put(left, pts[0].add(us.perp().mul(r)));
            try s.put(right, pts[0].sub(us.perp().mul(r)));
            for (1..m) |k| try s.joinAt(pts[k - 1], pts[k], pts[k + 1]);
            try s.put(left, pts[m].add(ue.perp().mul(r)));
            try s.put(right, pts[m].sub(ue.perp().mul(r)));
            // left side, end cap, right side backwards, start cap:
            try s.capAt(pts[m], ue);
            std.mem.reverse(P, R.items);
            try L.appendSlice(s.gpa(), R.items);
            try s.capAt(pts[0], us.mul(-1));
            return s.emit(&s.borders[left], L.items);
        }
        const m = pts.len;
        for (0..m) |k| try s.joinAt(pts[(k + m - 1) % m], pts[k], pts[(k + 1) % m]);
        try s.emit(&s.borders[left], L.items);
        std.mem.reverse(P, R.items);
        try s.emit(&s.borders[right], R.items);
    }

    fn rewind(s: *Stroker) void {
        s.active = false;
        s.path.clearRetainingCapacity();
        for (&s.borders) |*b| {
            b.pts.clearRetainingCapacity();
            b.ends.clearRetainingCapacity();
        }
    }

    fn counts(s: *Stroker, which: usize) [2]usize {
        const b = &s.borders[which];
        return .{ b.pts.items.len, b.ends.items.len };
    }

    fn exportTo(s: *Stroker, which: usize, o: *t.Outline) void {
        const b = &s.borders[which];
        if (b.ends.items.len == 0) return;
        const pts = o.points orelse return;
        const tags = o.tags orelse return;
        const ends = o.contours orelse return;
        const np: usize = o.n_points;
        const nc: usize = o.n_contours;
        for (b.pts.items, 0..) |v, i| {
            pts[np + i] = v;
            tags[np + i] = t.tag_on;
        }
        for (b.ends.items, 0..) |e, i| ends[nc + i] = @truncate(np + e);
        o.n_points = @truncate(np + b.pts.items.len);
        o.n_contours = @truncate(nc + b.ends.items.len);
    }
};

fn code(e: anyerror) t.Err {
    if (e == error.OutOfMemory) return t.err_out_of_memory;
    if (e == error.InvalidOutline) return t.err_invalid_outline;
    return t.err_invalid_argument;
}

// Outline walker; drops the closing line of opened contours:
const Walker = struct {
    s: *Stroker,
    opened: bool,
    start: t.Vector = .{},
    pending: bool = false,

    fn flush(w: *Walker) !void {
        if (!w.pending) return;
        w.pending = false;
        try w.s.push(P.of(w.start));
    }
    pub fn move(w: *Walker, v: t.Vector) !void {
        w.pending = false;
        w.start = v;
        try w.s.begin(P.of(v), w.opened);
    }
    pub fn line(w: *Walker, v: t.Vector) !void {
        try w.flush();
        if (w.opened and v.x == w.start.x and v.y == w.start.y) {
            w.pending = true;
        } else try w.s.push(P.of(v));
    }
    pub fn conic(w: *Walker, c: t.Vector, v: t.Vector) !void {
        try w.flush();
        try w.s.conicTo(P.of(c), P.of(v));
    }
    pub fn cubic(w: *Walker, c1: t.Vector, c2: t.Vector, v: t.Vector) !void {
        try w.flush();
        try w.s.cubicTo(P.of(c1), P.of(c2), P.of(v));
    }
};

// BORDERS

pub fn FT_Outline_GetInsideBorder(o: ?*t.Outline) callconv(.c) c_uint {
    const x = o orelse return right;
    return if (outline.orientation(x) == t.orientation_postscript) left else right;
}

pub fn FT_Outline_GetOutsideBorder(o: ?*t.Outline) callconv(.c) c_uint {
    const x = o orelse return left;
    return if (outline.orientation(x) == t.orientation_postscript) right else left;
}

// API

pub fn FT_Stroker_New(l: ?*anyopaque, out: ?*?*Stroker) callconv(.c) t.Err {
    const o = out orelse return t.err_invalid_argument;
    o.* = null;
    const x = mem.lib(l orelse return t.err_invalid_library);
    const s = mem.create(x.memory, Stroker) orelse return t.err_out_of_memory;
    s.* = .{ .lib = x };
    o.* = s;
    return 0;
}

pub fn FT_Stroker_Set(sp: ?*Stroker, radius: t.Fixed, line_cap: c_uint, line_join: c_uint, miter_limit: t.Fixed) callconv(.c) void {
    const s = sp orelse return;
    s.radius = @abs(@as(f64, @floatFromInt(radius)));
    s.cap = line_cap;
    s.join = line_join;
    s.miter = @max(1, @as(f64, @floatFromInt(miter_limit)) / 65536);
    s.rewind();
}

pub fn FT_Stroker_Rewind(sp: ?*Stroker) callconv(.c) void {
    if (sp) |s| s.rewind();
}

pub fn FT_Stroker_ParseOutline(sp: ?*Stroker, o: ?*t.Outline, opened: u8) callconv(.c) t.Err {
    const s = sp orelse return t.err_invalid_argument;
    const x = o orelse return t.err_invalid_argument;
    s.rewind();
    var w: Walker = .{ .s = s, .opened = opened != 0 };
    path.walk(x, &w) catch |e| return code(e);
    if (s.active) s.finish() catch |e| return code(e);
    return 0;
}

pub fn FT_Stroker_BeginSubPath(sp: ?*Stroker, to: ?*t.Vector, open: u8) callconv(.c) t.Err {
    const s = sp orelse return t.err_invalid_argument;
    const v = to orelse return t.err_invalid_argument;
    s.begin(P.of(v.*), open != 0) catch |e| return code(e);
    return 0;
}

pub fn FT_Stroker_EndSubPath(sp: ?*Stroker) callconv(.c) t.Err {
    const s = sp orelse return t.err_invalid_argument;
    if (s.active) s.finish() catch |e| return code(e);
    return 0;
}

pub fn FT_Stroker_LineTo(sp: ?*Stroker, to: ?*t.Vector) callconv(.c) t.Err {
    const s = sp orelse return t.err_invalid_argument;
    const v = to orelse return t.err_invalid_argument;
    if (!s.active) return t.err_invalid_argument;
    s.push(P.of(v.*)) catch |e| return code(e);
    return 0;
}

pub fn FT_Stroker_ConicTo(sp: ?*Stroker, control: ?*t.Vector, to: ?*t.Vector) callconv(.c) t.Err {
    const s = sp orelse return t.err_invalid_argument;
    const c = control orelse return t.err_invalid_argument;
    const v = to orelse return t.err_invalid_argument;
    if (!s.active) return t.err_invalid_argument;
    s.conicTo(P.of(c.*), P.of(v.*)) catch |e| return code(e);
    return 0;
}

pub fn FT_Stroker_CubicTo(sp: ?*Stroker, control1: ?*t.Vector, control2: ?*t.Vector, to: ?*t.Vector) callconv(.c) t.Err {
    const s = sp orelse return t.err_invalid_argument;
    const c1 = control1 orelse return t.err_invalid_argument;
    const c2 = control2 orelse return t.err_invalid_argument;
    const v = to orelse return t.err_invalid_argument;
    if (!s.active) return t.err_invalid_argument;
    s.cubicTo(P.of(c1.*), P.of(c2.*), P.of(v.*)) catch |e| return code(e);
    return 0;
}

fn putCounts(n: [2]usize, anp: ?*c_uint, anc: ?*c_uint) t.Err {
    if (anp) |p| p.* = @intCast(n[0]);
    if (anc) |c| c.* = @intCast(n[1]);
    return if (n[0] > 0xFFFF or n[1] > 0xFFFF) t.err_invalid_argument else 0;
}

pub fn FT_Stroker_GetBorderCounts(sp: ?*Stroker, border: c_uint, anp: ?*c_uint, anc: ?*c_uint) callconv(.c) t.Err {
    const s = sp orelse return t.err_invalid_argument;
    if (border > right) return t.err_invalid_argument;
    return putCounts(s.counts(border), anp, anc);
}

pub fn FT_Stroker_ExportBorder(sp: ?*Stroker, border: c_uint, o: ?*t.Outline) callconv(.c) void {
    const s = sp orelse return;
    const x = o orelse return;
    if (border <= right) s.exportTo(border, x);
}

pub fn FT_Stroker_GetCounts(sp: ?*Stroker, anp: ?*c_uint, anc: ?*c_uint) callconv(.c) t.Err {
    const s = sp orelse return t.err_invalid_argument;
    const a = s.counts(left);
    const b = s.counts(right);
    return putCounts(.{ a[0] + b[0], a[1] + b[1] }, anp, anc);
}

pub fn FT_Stroker_Export(sp: ?*Stroker, o: ?*t.Outline) callconv(.c) void {
    FT_Stroker_ExportBorder(sp, left, o);
    FT_Stroker_ExportBorder(sp, right, o);
}

pub fn FT_Stroker_Done(sp: ?*Stroker) callconv(.c) void {
    const s = sp orelse return;
    const a = s.gpa();
    s.path.deinit(a);
    for (&s.side) |*l| l.deinit(a);
    for (&s.borders) |*b| {
        b.pts.deinit(a);
        b.ends.deinit(a);
    }
    mem.free(s.lib.memory, s);
}

// GLYPHS

// which: a border, or null for both
fn strokeGlyph(pg: ?*?*t.GlyphRec, sp: ?*Stroker, which: ?c_uint, destroy: u8) t.Err {
    const pp = pg orelse return t.err_invalid_argument;
    const g = pp.* orelse return t.err_invalid_argument;
    const s = sp orelse return t.err_invalid_argument;
    if (g.format != t.format_outline) return t.err_invalid_glyph_format;
    const src = &glyph.asOutline(g).outline;
    const e = FT_Stroker_ParseOutline(s, src, 0);
    if (e != 0) return e;
    var n: [2]usize = undefined;
    if (which) |w| {
        n = s.counts(w);
    } else {
        const a = s.counts(left);
        const b = s.counts(right);
        n = .{ a[0] + b[0], a[1] + b[1] };
    }
    const l = mem.lib(g.library);
    const ng = glyph.newOutlineGlyph(l) orelse return t.err_out_of_memory;
    ng.outline = outline.new(l.memory, n[0], n[1]) catch |err| {
        glyph.done(&ng.root);
        return code(err);
    };
    ng.outline.n_points = 0;
    ng.outline.n_contours = 0;
    if (which) |w| s.exportTo(w, &ng.outline) else {
        s.exportTo(left, &ng.outline);
        s.exportTo(right, &ng.outline);
    }
    ng.root.advance = g.advance;
    if (destroy != 0) glyph.done(g);
    pp.* = &ng.root;
    return 0;
}

pub fn FT_Glyph_Stroke(pg: ?*?*t.GlyphRec, sp: ?*Stroker, destroy: u8) callconv(.c) t.Err {
    return strokeGlyph(pg, sp, null, destroy);
}

pub fn FT_Glyph_StrokeBorder(pg: ?*?*t.GlyphRec, sp: ?*Stroker, inside: u8, destroy: u8) callconv(.c) t.Err {
    const g = (pg orelse return t.err_invalid_argument).* orelse
        return t.err_invalid_argument;
    if (g.format != t.format_outline) return t.err_invalid_glyph_format;
    const src = &glyph.asOutline(g).outline;
    const w = if (inside != 0) FT_Outline_GetInsideBorder(src) else FT_Outline_GetOutsideBorder(src);
    return strokeGlyph(pg, sp, w, destroy);
}
