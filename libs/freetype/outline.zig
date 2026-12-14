// Outlines: making, copying, moving, emboldening, measuring, drawing
const std = @import("std");
const t = @import("types.zig");
const mem = @import("mem.zig");
const calc = @import("calc.zig");
const path = @import("path.zig");
const raster = @import("raster.zig");

pub fn new(m: *t.Memory, np: usize, nc: usize) !t.Outline {
    if (np > 0xFFFF or nc > 0xFFFF) return error.InvalidArgument;
    const pts = mem.alloc(m, t.Vector, np) orelse return error.OutOfMemory;
    const tags = mem.alloc(m, u8, np) orelse {
        mem.free(m, pts);
        return error.OutOfMemory;
    };
    const ends = mem.alloc(m, c_ushort, nc) orelse {
        mem.free(m, pts);
        mem.free(m, tags);
        return error.OutOfMemory;
    };
    return .{
        .n_points = @intCast(np),
        .n_contours = @intCast(nc),
        .points = if (np != 0) pts.ptr else null,
        .tags = if (np != 0) tags.ptr else null,
        .contours = if (nc != 0) ends.ptr else null,
        .flags = t.outline_owner,
    };
}

pub fn done(m: *t.Memory, o: *t.Outline) void {
    if (o.flags & t.outline_owner != 0) {
        if (o.points) |p| m.free(m, p);
        if (o.tags) |p| m.free(m, p);
        if (o.contours) |p| m.free(m, p);
    }
    o.* = .{};
}

pub fn copy(src: *const t.Outline, dst: *t.Outline) void {
    const np = src.n_points;
    const nc = src.n_contours;
    if (np != 0) {
        @memcpy(dst.points.?[0..np], src.points.?[0..np]);
        @memcpy(dst.tags.?[0..np], src.tags.?[0..np]);
    }
    if (nc != 0) @memcpy(dst.contours.?[0..nc], src.contours.?[0..nc]);
    dst.flags = (src.flags & ~t.outline_owner) | (dst.flags & t.outline_owner);
}

pub fn clone(m: *t.Memory, src: *const t.Outline) !t.Outline {
    var o = try new(m, src.n_points, src.n_contours);
    copy(src, &o);
    return o;
}

pub fn FT_Outline_New(l: ?*anyopaque, np: c_uint, nc: c_int, out: ?*t.Outline) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    const o = out orelse return t.err_invalid_argument;
    if (nc < 0) return t.err_invalid_argument;
    o.* = new(x.memory, np, @intCast(nc)) catch |e| return if (e == error.OutOfMemory) t.err_out_of_memory else t.err_invalid_argument;
    return 0;
}

pub fn FT_Outline_Done(l: ?*anyopaque, o: ?*t.Outline) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    done(x.memory, o orelse return t.err_invalid_outline);
    return 0;
}

pub fn check(o: *const t.Outline) bool {
    if (o.n_points == 0 and o.n_contours == 0) return true;
    if (o.n_points == 0 or o.n_contours == 0) return false;
    const ends = o.contours orelse return false;
    var prev: i32 = -1;
    for (ends[0..o.n_contours]) |e| {
        if (e <= prev) return false;
        prev = e;
    }
    return prev == o.n_points - 1;
}

pub fn FT_Outline_Check(o: ?*const t.Outline) callconv(.c) t.Err {
    return if (check(o orelse return t.err_invalid_outline)) 0 else t.err_invalid_argument;
}

pub fn FT_Outline_Copy(src: ?*const t.Outline, dst: ?*t.Outline) callconv(.c) t.Err {
    const s = src orelse return t.err_invalid_outline;
    const d = dst orelse return t.err_invalid_outline;
    if (s.n_points != d.n_points or s.n_contours != d.n_contours) return t.err_invalid_argument;
    if (s == d) return 0;
    copy(s, d);
    return 0;
}

fn points(o: *t.Outline) []t.Vector {
    return if (o.points) |p| p[0..o.n_points] else &.{};
}

pub fn FT_Outline_Translate(o: ?*const t.Outline, dx: t.Pos, dy: t.Pos) callconv(.c) void {
    const x = @constCast(o orelse return);
    for (points(x)) |*p| {
        p.x +%= dx;
        p.y +%= dy;
    }
}

pub fn FT_Outline_Transform(o: ?*const t.Outline, m: ?*const t.Matrix) callconv(.c) void {
    const x = @constCast(o orelse return);
    const mm = m orelse return;
    for (points(x)) |*p| calc.transform(p, mm);
}

pub fn FT_Outline_Reverse(o: ?*t.Outline) callconv(.c) void {
    const x = o orelse return;
    if (x.n_contours == 0) return;
    const ends = x.contours.?;
    var first: usize = 0;
    for (ends[0..x.n_contours]) |e| {
        const last: usize = e;
        if (last >= x.n_points or last < first) return;
        std.mem.reverse(t.Vector, x.points.?[first .. last + 1]);
        std.mem.reverse(u8, x.tags.?[first .. last + 1]);
        first = last + 1;
    }
    x.flags ^= t.outline_reverse_fill;
}

pub fn FT_Outline_Get_CBox(o: ?*const t.Outline, out: ?*t.BBox) callconv(.c) void {
    const b = out orelse return;
    b.* = path.cbox(o orelse return);
}

pub fn orientation(o: *const t.Outline) c_uint {
    if (o.n_points == 0 or o.n_contours == 0) return t.orientation_none;
    const pts = o.points.?;
    var area: f64 = 0;
    var first: usize = 0;
    for (o.contours.?[0..o.n_contours]) |e| {
        const last: usize = e;
        if (last >= o.n_points or last < first) return t.orientation_none;
        var prev = pts[last];
        for (pts[first .. last + 1]) |p| {
            area += @as(f64, @floatFromInt(prev.x)) * @as(f64, @floatFromInt(p.y)) - @as(f64, @floatFromInt(p.x)) * @as(f64, @floatFromInt(prev.y));
            prev = p;
        }
        first = last + 1;
    }
    if (area > 0) return t.orientation_postscript;
    if (area < 0) return t.orientation_truetype;
    return t.orientation_none;
}

pub fn FT_Outline_Get_Orientation(o: ?*t.Outline) callconv(.c) c_uint {
    return orientation(o orelse return t.orientation_truetype);
}

// Each point moves along the bisector of its corner, by half the strength:
pub fn FT_Outline_EmboldenXY(o: ?*t.Outline, xs: t.Pos, ys: t.Pos) callconv(.c) t.Err {
    const x = o orelse return t.err_invalid_outline;
    if (xs == 0 and ys == 0) return 0;
    const ori = orientation(x);
    if (ori == t.orientation_none) return if (x.n_contours != 0) t.err_invalid_argument else 0;
    const sgn: f64 = if (ori == t.orientation_truetype) 1 else -1;
    const hx = @as(f64, @floatFromInt(xs)) / 2;
    const hy = @as(f64, @floatFromInt(ys)) / 2;
    const pts = x.points.?;
    var first: usize = 0;
    for (x.contours.?[0..x.n_contours]) |e| {
        const last: usize = e;
        if (last >= x.n_points or last < first) return t.err_invalid_outline;
        const head = pts[first];
        var prev = pts[last];
        for (first..last + 1) |i| {
            const cur = pts[i];
            const nxt = if (i == last) head else pts[i + 1];
            const in = unit(cur.x - prev.x, cur.y - prev.y);
            const out = unit(nxt.x - cur.x, nxt.y - cur.y);
            const a = in orelse out;
            const b = out orelse in;
            prev = cur;
            const u = a orelse continue;
            const v = b.?;
            const n1 = [2]f64{ -u[1] * sgn, u[0] * sgn };
            const n2 = [2]f64{ -v[1] * sgn, v[0] * sgn };
            const d = 1 + n1[0] * n2[0] + n1[1] * n2[1];
            var sx = n1[0] + n2[0];
            var sy = n1[1] + n2[1];
            if (d < 0.1) {
                const len = @sqrt(sx * sx + sy * sy);
                if (len < 1e-9) continue;
                sx /= len;
                sy /= len;
            } else {
                sx /= d;
                sy /= d;
            }
            pts[i].x = cur.x + @as(t.Pos, @intFromFloat(@round(sx * hx)));
            pts[i].y = cur.y + @as(t.Pos, @intFromFloat(@round(sy * hy)));
        }
        first = last + 1;
    }
    return 0;
}

fn unit(dx: t.Pos, dy: t.Pos) ?[2]f64 {
    if (dx == 0 and dy == 0) return null;
    const x: f64 = @floatFromInt(dx);
    const y: f64 = @floatFromInt(dy);
    const l = @sqrt(x * x + y * y);
    return .{ x / l, y / l };
}

pub fn FT_Outline_Embolden(o: ?*t.Outline, s: t.Pos) callconv(.c) t.Err {
    return FT_Outline_EmboldenXY(o, s, s);
}

// DECOMPOSE

const Calls = struct {
    f: *const t.OutlineFuncs,
    user: ?*anyopaque,
    code: c_int = 0,

    fn tr(self: *const Calls, v: t.Vector) t.Vector {
        const sh: u5 = @intCast(std.math.clamp(self.f.shift, 0, 31));
        return .{ .x = (v.x << sh) -% self.f.delta, .y = (v.y << sh) -% self.f.delta };
    }

    fn done_(self: *Calls, c: c_int) !void {
        if (c != 0) {
            self.code = c;
            return error.Stopped;
        }
    }

    pub fn move(self: *Calls, v: t.Vector) !void {
        const p = self.tr(v);
        if (self.f.move_to) |fun| try self.done_(fun(&p, self.user));
    }

    pub fn line(self: *Calls, v: t.Vector) !void {
        const p = self.tr(v);
        if (self.f.line_to) |fun| try self.done_(fun(&p, self.user));
    }

    pub fn conic(self: *Calls, c: t.Vector, v: t.Vector) !void {
        const q = self.tr(c);
        const p = self.tr(v);
        if (self.f.conic_to) |fun| try self.done_(fun(&q, &p, self.user));
    }

    pub fn cubic(self: *Calls, c1: t.Vector, c2: t.Vector, v: t.Vector) !void {
        const q1 = self.tr(c1);
        const q2 = self.tr(c2);
        const p = self.tr(v);
        if (self.f.cubic_to) |fun| try self.done_(fun(&q1, &q2, &p, self.user));
    }
};

pub fn FT_Outline_Decompose(o: ?*t.Outline, funcs: ?*const t.OutlineFuncs, user: ?*anyopaque) callconv(.c) t.Err {
    const x = o orelse return t.err_invalid_outline;
    const f = funcs orelse return t.err_invalid_argument;
    var c: Calls = .{ .f = f, .user = user };
    path.walk(x, &c) catch |e| return if (e == error.Stopped) c.code else t.err_invalid_outline;
    return 0;
}

// EXACT BOUNDING BOX

const Box = struct {
    b: t.BBox = .{ .xMin = std.math.maxInt(t.Pos), .yMin = std.math.maxInt(t.Pos), .xMax = std.math.minInt(t.Pos), .yMax = std.math.minInt(t.Pos) },
    last: t.Vector = .{},

    fn add(self: *Box, x: f64, y: f64) void {
        self.b.xMin = @min(self.b.xMin, @as(t.Pos, @intFromFloat(@floor(x))));
        self.b.yMin = @min(self.b.yMin, @as(t.Pos, @intFromFloat(@floor(y))));
        self.b.xMax = @max(self.b.xMax, @as(t.Pos, @intFromFloat(@ceil(x))));
        self.b.yMax = @max(self.b.yMax, @as(t.Pos, @intFromFloat(@ceil(y))));
    }

    fn addV(self: *Box, v: t.Vector) void {
        self.add(@floatFromInt(v.x), @floatFromInt(v.y));
        self.last = v;
    }

    pub fn move(self: *Box, v: t.Vector) !void {
        self.addV(v);
    }

    pub fn line(self: *Box, v: t.Vector) !void {
        self.addV(v);
    }

    pub fn conic(self: *Box, c: t.Vector, v: t.Vector) !void {
        const p = [3][2]f64{ fv(self.last), fv(c), fv(v) };
        inline for (0..2) |ax| {
            const den = p[0][ax] - 2 * p[1][ax] + p[2][ax];
            if (den != 0) {
                const u = (p[0][ax] - p[1][ax]) / den;
                if (u > 0 and u < 1) self.addAt(quad(p, u));
            }
        }
        self.addV(v);
    }

    pub fn cubic(self: *Box, c1: t.Vector, c2: t.Vector, v: t.Vector) !void {
        const p = [4][2]f64{ fv(self.last), fv(c1), fv(c2), fv(v) };
        inline for (0..2) |ax| {
            const a = -p[0][ax] + 3 * p[1][ax] - 3 * p[2][ax] + p[3][ax];
            const b = 2 * (p[0][ax] - 2 * p[1][ax] + p[2][ax]);
            const c = p[1][ax] - p[0][ax];
            var roots: [2]f64 = undefined;
            var n: usize = 0;
            if (@abs(a) < 1e-12) {
                if (b != 0) {
                    roots[0] = -c / b;
                    n = 1;
                }
            } else {
                const disc = b * b - 4 * a * c;
                if (disc >= 0) {
                    const sq = @sqrt(disc);
                    roots = .{ (-b + sq) / (2 * a), (-b - sq) / (2 * a) };
                    n = 2;
                }
            }
            for (roots[0..n]) |u| if (u > 0 and u < 1) self.addAt(cub(p, u));
        }
        self.addV(v);
    }

    fn addAt(self: *Box, q: [2]f64) void {
        self.add(q[0], q[1]);
    }
};

fn fv(v: t.Vector) [2]f64 {
    return .{ @floatFromInt(v.x), @floatFromInt(v.y) };
}

fn quad(p: [3][2]f64, u: f64) [2]f64 {
    const m = 1 - u;
    return .{ m * m * p[0][0] + 2 * m * u * p[1][0] + u * u * p[2][0], m * m * p[0][1] + 2 * m * u * p[1][1] + u * u * p[2][1] };
}

fn cub(p: [4][2]f64, u: f64) [2]f64 {
    const m = 1 - u;
    var r: [2]f64 = undefined;
    inline for (0..2) |ax| r[ax] = m * m * m * p[0][ax] + 3 * m * m * u * p[1][ax] + 3 * m * u * u * p[2][ax] + u * u * u * p[3][ax];
    return r;
}

pub fn FT_Outline_Get_BBox(o: ?*t.Outline, out: ?*t.BBox) callconv(.c) t.Err {
    const x = o orelse return t.err_invalid_outline;
    const b = out orelse return t.err_invalid_argument;
    if (x.n_points == 0) {
        b.* = .{};
        return 0;
    }
    var box: Box = .{};
    path.walk(x, &box) catch return t.err_invalid_outline;
    b.* = box.b;
    return 0;
}

// DRAWING

pub fn FT_Outline_Get_Bitmap(l: ?*anyopaque, o: ?*t.Outline, bm: ?*const t.Bitmap) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    const ol = o orelse return t.err_invalid_outline;
    const b = bm orelse return t.err_invalid_argument;
    const mode: raster.Mode = switch (b.pixel_mode) {
        t.pixel_mono => .mono,
        t.pixel_gray => .gray,
        else => return t.err_cannot_render,
    };
    raster.render(x.gpa(), ol, b, 0, 0, mode, null) catch |e| return if (e == error.OutOfMemory) t.err_out_of_memory else t.err_invalid_outline;
    return 0;
}

pub fn FT_Outline_Render(l: ?*anyopaque, o: ?*t.Outline, params: ?*t.RasterParams) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    const ol = o orelse return t.err_invalid_outline;
    const p = params orelse return t.err_invalid_argument;
    if (p.flags & t.raster_direct == 0) {
        const b = p.target orelse return t.err_invalid_argument;
        const mode: raster.Mode = if (p.flags & t.raster_aa != 0 and b.pixel_mode == t.pixel_gray) .gray else .mono;
        raster.render(x.gpa(), ol, b, 0, 0, mode, null) catch |e| return if (e == error.OutOfMemory) t.err_out_of_memory else t.err_invalid_outline;
        return 0;
    }
    const spans = p.gray_spans orelse return t.err_invalid_argument;
    if (ol.n_points == 0) return 0;
    const box = path.cbox(ol);
    var x0: i64 = calc.pixFloor(box.xMin) >> 6;
    var y0: i64 = calc.pixFloor(box.yMin) >> 6;
    var x1: i64 = calc.pixCeil(box.xMax) >> 6;
    var y1: i64 = calc.pixCeil(box.yMax) >> 6;
    if (p.flags & t.raster_clip != 0) {
        x0 = @max(x0, p.clip_box.xMin);
        y0 = @max(y0, p.clip_box.yMin);
        x1 = @min(x1, p.clip_box.xMax);
        y1 = @min(y1, p.clip_box.yMax);
    }
    if (x1 <= x0 or y1 <= y0) return 0;
    const a = x.gpa();
    const g: raster.Grid = .{ .w = @intCast(x1 - x0), .h = @intCast(y1 - y0), .ox = x0 * 64, .oy = y1 * 64, .sx = 1, .sy = 1 };
    const cov = raster.coverage(a, ol, g, ol.flags & t.outline_even_odd != 0) catch |e| return if (e == error.OutOfMemory) t.err_out_of_memory else t.err_invalid_outline;
    defer a.free(cov);
    var buf: [32]t.Span = undefined;
    for (0..g.h) |r| {
        const row = cov[r * g.w ..][0..g.w];
        const y: c_int = @intCast(y1 - 1 - @as(i64, @intCast(r)));
        var n: usize = 0;
        var i: usize = 0;
        while (i < g.w) {
            const c = row[i];
            var j = i + 1;
            while (j < g.w and row[j] == c and j - i < 0xFFFF) j += 1;
            if (c != 0) {
                buf[n] = .{ .x = @intCast(x0 + @as(i64, @intCast(i))), .len = @intCast(j - i), .coverage = c };
                n += 1;
                if (n == buf.len) {
                    spans(y, @intCast(n), &buf, p.user);
                    n = 0;
                }
            }
            i = j;
        }
        if (n != 0) spans(y, @intCast(n), &buf, p.user);
    }
    return 0;
}
