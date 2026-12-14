// Scan conversion: exact signed areas per cell, summed along rows
const std = @import("std");
const t = @import("types.zig");
const path = @import("path.zig");

pub const Grid = struct {
    w: usize,
    h: usize,
    // outline space: 26.6 left and top edge; cells per pixel
    ox: i64,
    oy: i64,
    sx: f32,
    sy: f32,
};

const Acc = struct {
    g: Grid,
    a: []f32,
    last: [2]f32 = .{ 0, 0 },
    first: [2]f32 = .{ 0, 0 },

    fn pt(self: *const Acc, v: t.Vector) [2]f32 {
        return .{
            @as(f32, @floatFromInt(v.x - self.g.ox)) * self.g.sx / 64,
            @as(f32, @floatFromInt(self.g.oy - v.y)) * self.g.sy / 64,
        };
    }

    pub fn move(self: *Acc, v: t.Vector) !void {
        self.last = self.pt(v);
        self.first = self.last;
    }

    pub fn line(self: *Acc, v: t.Vector) !void {
        const p = self.pt(v);
        self.seg(self.last, p);
        self.last = p;
    }

    pub fn conic(self: *Acc, c: t.Vector, v: t.Vector) !void {
        conicTo(self, c, v);
    }

    pub fn cubic(self: *Acc, c1: t.Vector, c2: t.Vector, v: t.Vector) !void {
        cubicTo(self, c1, c2, v);
    }

    fn seg(self: *Acc, a: [2]f32, b: [2]f32) void {
        if (a[1] == b[1]) return;
        const dir: f32 = if (a[1] < b[1]) 1 else -1;
        const p, const q = if (a[1] < b[1]) .{ a, b } else .{ b, a };
        const h: f32 = @floatFromInt(self.g.h);
        if (q[1] <= 0 or p[1] >= h) return;
        const dxdy = (q[0] - p[0]) / (q[1] - p[1]);
        var y = @max(p[1], 0);
        const ye = @min(q[1], h);
        var x = p[0] + (y - p[1]) * dxdy;
        var row: usize = @intFromFloat(@floor(y));
        while (y < ye and row < self.g.h) : (row += 1) {
            const yn = @min(@as(f32, @floatFromInt(row + 1)), ye);
            const xn = x + (yn - y) * dxdy;
            self.cells(row, x, xn, (yn - y) * dir);
            x = xn;
            y = yn;
        }
    }

    fn cells(self: *Acc, row: usize, xa: f32, xb: f32, d: f32) void {
        const w: f32 = @floatFromInt(self.g.w);
        const lo = std.math.clamp(@min(xa, xb), 0, w);
        const hi = std.math.clamp(@max(xa, xb), 0, w);
        const r = self.a[row * (self.g.w + 2) ..][0 .. self.g.w + 2];
        var k: usize = @intFromFloat(@floor(lo));
        if (hi - lo < 1e-6) {
            const f = lo - @as(f32, @floatFromInt(k));
            r[k] += d * (1 - f);
            r[k + 1] += d * f;
            return;
        }
        const per = d / (hi - lo);
        var xl = lo;
        while (xl < hi and k <= self.g.w) : (k += 1) {
            const kf: f32 = @floatFromInt(k);
            const xr = @min(hi, kf + 1);
            const dk = per * (xr - xl);
            const avg = (xl + xr) / 2 - kf;
            r[k] += dk * (1 - avg);
            r[k + 1] += dk * avg;
            xl = xr;
        }
    }
};

fn conicTo(self: anytype, c: t.Vector, v: t.Vector) void {
    const p0 = self.last;
    const p1 = self.pt(c);
    const p2 = self.pt(v);
    const dx = p0[0] - 2 * p1[0] + p2[0];
    const dy = p0[1] - 2 * p1[1] + p2[1];
    const n = steps(@sqrt(dx * dx + dy * dy) * 2.5);
    var prev = p0;
    for (1..n + 1) |i| {
        const u = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n));
        const m = 1 - u;
        const q = [2]f32{
            m * m * p0[0] + 2 * m * u * p1[0] + u * u * p2[0],
            m * m * p0[1] + 2 * m * u * p1[1] + u * u * p2[1],
        };
        self.seg(prev, q);
        prev = q;
    }
    self.last = p2;
}

fn cubicTo(self: anytype, c1: t.Vector, c2: t.Vector, v: t.Vector) void {
    const p0 = self.last;
    const p1 = self.pt(c1);
    const p2 = self.pt(c2);
    const p3 = self.pt(v);
    const ax = p0[0] - 2 * p1[0] + p2[0];
    const ay = p0[1] - 2 * p1[1] + p2[1];
    const bx = p1[0] - 2 * p2[0] + p3[0];
    const by = p1[1] - 2 * p2[1] + p3[1];
    const dd = @max(@sqrt(ax * ax + ay * ay), @sqrt(bx * bx + by * by));
    const n = steps(dd * 15);
    var prev = p0;
    for (1..n + 1) |i| {
        const u = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n));
        const m = 1 - u;
        const q = [2]f32{
            m * m * m * p0[0] + 3 * m * m * u * p1[0] + 3 * m * u * u * p2[0] + u * u * u * p3[0],
            m * m * m * p0[1] + 3 * m * m * u * p1[1] + 3 * m * u * u * p2[1] + u * u * u * p3[1],
        };
        self.seg(prev, q);
        prev = q;
    }
    self.last = p3;
}

fn steps(v: f32) usize {
    if (!(v > 1)) return 1;
    return @intFromFloat(@min(@ceil(@sqrt(v)), 128));
}

// Coverage 0-255 of each cell, rows from the top:
pub fn coverage(a: std.mem.Allocator, o: *const t.Outline, g: Grid, even_odd: bool) ![]u8 {
    const stride = g.w + 2;
    const cells = std.math.mul(usize, stride, g.h) catch return error.OutOfMemory;
    const acc = try a.alloc(f32, cells);
    defer a.free(acc);
    @memset(acc, 0);
    var st: Acc = .{ .g = g, .a = acc };
    path.walk(o, &st) catch return error.InvalidOutline;
    const out = try a.alloc(u8, cells - 2 * g.h);
    for (0..g.h) |y| {
        var sum: f32 = 0;
        for (0..g.w) |x| {
            sum += acc[y * stride + x];
            var v = @abs(sum);
            if (even_odd) {
                v = @mod(v, 2);
                if (v > 1) v = 2 - v;
            }
            out[y * g.w + x] = @intFromFloat(@min(v, 1) * 255 + 0.5);
        }
    }
    return out;
}

pub const Mode = enum { gray, mono, lcd, lcd_v, sdf };

fn rowPtr(bm: *const t.Bitmap, y: usize) [*]u8 {
    const pitch: usize = @abs(bm.pitch);
    const at = if (bm.pitch >= 0) y * pitch else (bm.rows - 1 - y) * pitch;
    return bm.buffer.? + at;
}

// Into a bitmap whose bottom-left corner is at (ox, oy), 26.6:
pub fn render(a: std.mem.Allocator, o: *const t.Outline, bm: *const t.Bitmap, ox: i64, oy: i64, mode: Mode, filter: ?[5]u8) !void {
    if (bm.buffer == null or bm.width == 0 or bm.rows == 0) return;
    const even_odd = o.flags & t.outline_even_odd != 0;
    var g: Grid = .{ .w = bm.width, .h = bm.rows, .ox = ox, .oy = oy, .sx = 1, .sy = 1 };
    switch (mode) {
        .gray, .mono, .sdf => g.oy = oy + 64 * @as(i64, bm.rows),
        .lcd => {
            g.sx = 3;
            g.oy = oy + 64 * @as(i64, bm.rows);
        },
        .lcd_v => {
            g.sy = 3;
            g.oy = oy + @divTrunc(64 * @as(i64, bm.rows), 3);
        },
    }
    const cov = try coverage(a, o, g, even_odd);
    defer a.free(cov);
    if (filter) |f| switch (mode) {
        .lcd => for (0..g.h) |y| fir(cov[y * g.w ..][0..g.w], 1, f),
        .lcd_v => for (0..g.w) |x| firCol(cov, g.w, g.h, x, f),
        else => {},
    };
    if (mode == .mono) dropouts(cov, g.w, g.h);
    for (0..g.h) |y| {
        const dst = rowPtr(bm, y);
        const src = cov[y * g.w ..][0..g.w];
        if (mode == .mono) {
            for (src, 0..) |c, x| {
                if (c >= 128) dst[x / 8] |= @as(u8, 0x80) >> @intCast(x % 8);
            }
        } else {
            for (src, 0..) |c, x| {
                if (c != 0) dst[x] = c;
            }
        }
    }
}

fn fir(line: []u8, step: usize, f: [5]u8) void {
    var win = [_]u32{0} ** 5;
    var i: usize = 0;
    const n = (line.len + step - 1) / step;
    while (i < n + 2) : (i += 1) {
        std.mem.copyForwards(u32, win[0..4], win[1..5]);
        win[4] = if (i < n) line[i * step] else 0;
        if (i < 2) continue;
        var v: u32 = 0;
        for (win, f) |c, wgt| v += c * wgt;
        line[(i - 2) * step] = @intCast(@min(v >> 8, 255));
    }
}

fn firCol(cov: []u8, w: usize, h: usize, x: usize, f: [5]u8) void {
    fir(cov[x..][0 .. (h - 1) * w + 1], w, f);
}

// Thin parts kept in 1-bit drawings: a run of partly covered cells in a
// row or column without a set one gets its strongest cell set
fn dropouts(cov: []u8, w: usize, h: usize) void {
    for (0..h) |y| dropRun(cov[y * w ..], w, 1);
    for (0..w) |x| dropRun(cov[x..], h, w);
}

fn dropRun(line: []u8, n: usize, step: usize) void {
    var i: usize = 0;
    while (i < n) {
        if (line[i * step] == 0) {
            i += 1;
            continue;
        }
        var best = i;
        var sum: u32 = 0;
        var set = false;
        while (i < n and line[i * step] != 0) : (i += 1) {
            const c = line[i * step];
            sum += c;
            if (c >= 128) set = true;
            if (c > line[best * step]) best = i;
        }
        if (!set and sum >= 96) line[best * step] = 128;
    }
}

// SIGNED DISTANCES

const Segs = struct {
    g: Grid,
    list: std.ArrayListUnmanaged([4]f32) = .empty,
    a: std.mem.Allocator,
    last: [2]f32 = .{ 0, 0 },
    failed: bool = false,

    fn pt(self: *const Segs, v: t.Vector) [2]f32 {
        return .{
            @as(f32, @floatFromInt(v.x - self.g.ox)) / 64,
            @as(f32, @floatFromInt(self.g.oy - v.y)) / 64,
        };
    }

    fn seg(self: *Segs, p: [2]f32, q: [2]f32) void {
        self.list.append(self.a, .{ p[0], p[1], q[0], q[1] }) catch {
            self.failed = true;
        };
    }

    pub fn move(self: *Segs, v: t.Vector) !void {
        self.last = self.pt(v);
    }

    pub fn line(self: *Segs, v: t.Vector) !void {
        const p = self.pt(v);
        self.seg(self.last, p);
        self.last = p;
    }

    pub fn conic(self: *Segs, c: t.Vector, v: t.Vector) !void {
        conicTo(self, c, v);
    }

    pub fn cubic(self: *Segs, c1: t.Vector, c2: t.Vector, v: t.Vector) !void {
        cubicTo(self, c1, c2, v);
    }
};

// 128 at the outline, more inside, less outside, by `spread` pixels:
pub fn sdf(a: std.mem.Allocator, o: *const t.Outline, bm: *const t.Bitmap, ox: i64, oy: i64, spread: u32) !void {
    if (bm.buffer == null or bm.width == 0 or bm.rows == 0) return;
    const g: Grid = .{ .w = bm.width, .h = bm.rows, .ox = ox, .oy = oy + 64 * @as(i64, bm.rows), .sx = 1, .sy = 1 };
    const cov = try coverage(a, o, g, o.flags & t.outline_even_odd != 0);
    defer a.free(cov);
    var segs: Segs = .{ .g = g, .a = a };
    defer segs.list.deinit(a);
    path.walk(o, &segs) catch return error.InvalidOutline;
    if (segs.failed) return error.OutOfMemory;
    const sp: f32 = @floatFromInt(spread);
    for (0..g.h) |y| {
        const dst = rowPtr(bm, y);
        for (0..g.w) |x| {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            var best = sp * sp;
            for (segs.list.items) |sg| {
                if (@min(sg[0], sg[2]) - px > sp or px - @max(sg[0], sg[2]) > sp) continue;
                if (@min(sg[1], sg[3]) - py > sp or py - @max(sg[1], sg[3]) > sp) continue;
                best = @min(best, dist2(px, py, sg));
            }
            var d = @sqrt(best);
            if (cov[y * g.w + x] < 128) d = -d;
            dst[x] = @intFromFloat(std.math.clamp(128 * (d / sp + 1), 0, 255));
        }
    }
}

fn dist2(px: f32, py: f32, sg: [4]f32) f32 {
    const dx = sg[2] - sg[0];
    const dy = sg[3] - sg[1];
    const l = dx * dx + dy * dy;
    var u: f32 = 0;
    if (l > 0) u = std.math.clamp(((px - sg[0]) * dx + (py - sg[1]) * dy) / l, 0, 1);
    const ex = sg[0] + u * dx - px;
    const ey = sg[1] + u * dy - py;
    return ex * ex + ey * ey;
}
