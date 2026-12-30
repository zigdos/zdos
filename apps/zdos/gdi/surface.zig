// A picture of 0x00RRGGBB pixels and what draws on it. Every call
// takes a clip rectangle; Canvas walks a region's.
const std = @import("std");
const region = @import("region.zig");
const Rect = region.Rect;
const Region = region.Region;

pub const Surface = struct {
    pixels: [*]u32,
    width: i32,
    height: i32,
    stride: i32, // pixels from one row to the next (< 0: bottom-up, as a DIB)

    pub fn alloc(allocator: std.mem.Allocator, width: i32, height: i32) !Surface {
        const n: usize = @intCast(width * height);
        const mem = try allocator.alloc(u32, n);
        return .{ .pixels = mem.ptr, .width = width, .height = height, .stride = width };
    }

    pub fn free(self: *Surface, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels[0..@intCast(self.width * self.height)]);
    }

    // The whole picture (stride == width)
    pub fn slice(self: *const Surface) []u32 {
        return self.pixels[0..@intCast(self.stride * self.height)];
    }

    pub fn bounds(self: *const Surface) Rect {
        return .{ .right = self.width, .bottom = self.height };
    }

    // A row's pixels; a negative stride counts up from the last row's
    pub fn row(self: *const Surface, y: i32) [*]u32 {
        const off: isize = @as(isize, y) * self.stride;
        return @ptrFromInt(@as(usize, @bitCast(@as(isize, @bitCast(@intFromPtr(self.pixels))) + off * 4)));
    }

    fn area(self: *const Surface, r: Rect, clip: Rect) Rect {
        return r.intersect(clip).intersect(self.bounds());
    }

    pub fn get(self: *const Surface, x: i32, y: i32) u32 {
        if (!self.bounds().contains(x, y)) return 0;
        return self.row(y)[@intCast(x)];
    }

    pub fn fill(self: *Surface, r: Rect, color: u32, clip: Rect) void {
        const a = self.area(r, clip);
        if (a.isEmpty()) return;
        var y = a.top;
        while (y < a.bottom) : (y += 1) @memset(self.row(y)[@intCast(a.left)..@intCast(a.right)], color);
    }

    // color over it at alpha (0-255)
    pub fn blend(self: *Surface, r: Rect, color: u32, alpha: u8, clip: Rect) void {
        if (alpha == 255) return self.fill(r, color, clip);
        const a = self.area(r, clip);
        if (a.isEmpty() or alpha == 0) return;
        var y = a.top;
        while (y < a.bottom) : (y += 1) {
            for (self.row(y)[@intCast(a.left)..@intCast(a.right)]) |*p| p.* = mix(p.*, color, alpha);
        }
    }

    // src's pixels from sx, sy to r; within one surface either way
    pub fn copy(self: *Surface, src: *const Surface, sx: i32, sy: i32, r: Rect, clip: Rect) void {
        var a = self.area(r, clip);
        // as much as src has:
        a = a.intersect(src.bounds().offset(r.left - sx, r.top - sy));
        if (a.isEmpty()) return;
        const dx = sx - r.left;
        const dy = sy - r.top;
        const w: usize = @intCast(a.width());
        const down = self.pixels == src.pixels and dy < 0; // bottom rows first
        var i: i32 = 0;
        while (i < a.height()) : (i += 1) {
            const y = if (down) a.bottom - 1 - i else a.top + i;
            const to = self.row(y) + @as(usize, @intCast(a.left));
            const from = src.row(y + dy) + @as(usize, @intCast(a.left + dx));
            if (self.pixels == src.pixels) {
                if (@intFromPtr(to) <= @intFromPtr(from)) std.mem.copyForwards(u32, to[0..w], from[0..w]) else std.mem.copyBackwards(u32, to[0..w], from[0..w]);
            } else @memcpy(to[0..w], from[0..w]);
        }
    }

    // src's pixels 0xAARRGGBB (not premultiplied) over it
    pub fn copyAlpha(self: *Surface, src: *const Surface, sx: i32, sy: i32, r: Rect, clip: Rect) void {
        var a = self.area(r, clip);
        a = a.intersect(src.bounds().offset(r.left - sx, r.top - sy));
        if (a.isEmpty()) return;
        var y = a.top;
        while (y < a.bottom) : (y += 1) {
            const from = src.row(y + sy - r.top);
            var x = a.left;
            while (x < a.right) : (x += 1) {
                const s = from[@intCast(x + sx - r.left)];
                const p = &self.row(y)[@intCast(x)];
                p.* = mix(p.*, s & 0xFFFFFF, @truncate(s >> 24));
            }
        }
    }

    // src's rectangle s stretched to r, nearest pixel
    pub fn stretch(self: *Surface, src: *const Surface, s: Rect, r: Rect, clip: Rect) void {
        const a = self.area(r, clip);
        if (a.isEmpty() or s.isEmpty()) return;
        const sw: i64 = s.width();
        const sh: i64 = s.height();
        const rw: i64 = r.width();
        const rh: i64 = r.height();
        var y = a.top;
        while (y < a.bottom) : (y += 1) {
            const syy: i32 = @intCast(s.top + @divFloor((y - r.top) * sh, rh));
            const from = src.row(syy);
            const to = self.row(y);
            var x = a.left;
            while (x < a.right) : (x += 1) {
                to[@intCast(x)] = from[@intCast(s.left + @divFloor((x - r.left) * sw, rw))];
            }
        }
    }

    // Coverage 0-255 (pitch bytes a row, w x h) at x, y in color;
    // lut adjusts the coverage (text's contrast)
    pub fn mask(self: *Surface, cov: [*]const u8, pitch: i32, w: i32, h: i32, x: i32, y: i32, color: u32, lut: ?*const [256]u8, clip: Rect) void {
        const a = self.area(Rect.xywh(x, y, w, h), clip);
        if (a.isEmpty()) return;
        var py = a.top;
        while (py < a.bottom) : (py += 1) {
            const src = cov + @as(usize, @intCast((py - y) * pitch));
            const to = self.row(py);
            var px = a.left;
            while (px < a.right) : (px += 1) {
                var c = src[@intCast(px - x)];
                if (c == 0) continue;
                if (lut) |l| c = l[c];
                const p = &to[@intCast(px)];
                p.* = if (c == 255) color else mix(p.*, color, c);
            }
        }
    }

    // 1-bit rows (the leftmost pixel in the high bit), each pixel
    // drawn as factor x factor
    pub fn bits(self: *Surface, data: []const u8, bytes_per_row: usize, w: i32, h: i32, x: i32, y: i32, factor: i32, color: u32, clip: Rect) void {
        const a = self.area(Rect.xywh(x, y, w * factor, h * factor), clip);
        if (a.isEmpty()) return;
        var py = a.top;
        while (py < a.bottom) : (py += 1) {
            const gy: usize = @intCast(@divFloor(py - y, factor));
            const src = data[gy * bytes_per_row ..];
            const to = self.row(py);
            var px = a.left;
            while (px < a.right) : (px += 1) {
                const gx: usize = @intCast(@divFloor(px - x, factor));
                if (src[gx / 8] & (@as(u8, 0x80) >> @intCast(gx % 8)) != 0) to[@intCast(px)] = color;
            }
        }
    }

    // A border w px wide inside r
    pub fn frame(self: *Surface, r: Rect, w: i32, color: u32, clip: Rect) void {
        const t = @min(w, @divFloor(r.height() + 1, 2));
        const s = @min(w, @divFloor(r.width() + 1, 2));
        self.fill(.{ .left = r.left, .top = r.top, .right = r.right, .bottom = r.top + t }, color, clip);
        self.fill(.{ .left = r.left, .top = r.bottom - t, .right = r.right, .bottom = r.bottom }, color, clip);
        self.fill(.{ .left = r.left, .top = r.top + t, .right = r.left + s, .bottom = r.bottom - t }, color, clip);
        self.fill(.{ .left = r.right - s, .top = r.top + t, .right = r.right, .bottom = r.bottom - t }, color, clip);
    }

    // Bresenham, both ends included
    pub fn line(self: *Surface, x0: i32, y0: i32, x1: i32, y1: i32, color: u32, clip: Rect) void {
        const c = clip.intersect(self.bounds());
        const dx: i32 = @intCast(@abs(x1 - x0));
        const dy: i32 = -@as(i32, @intCast(@abs(y1 - y0)));
        const sx: i32 = if (x0 < x1) 1 else -1;
        const sy: i32 = if (y0 < y1) 1 else -1;
        var err = dx + dy;
        var x = x0;
        var y = y0;
        while (true) {
            if (c.contains(x, y)) self.row(y)[@intCast(x)] = color;
            if (x == x1 and y == y1) break;
            const e2 = 2 * err;
            if (e2 >= dy) {
                err += dy;
                x += sx;
            }
            if (e2 <= dx) {
                err += dx;
                y += sy;
            }
        }
    }

    // Antialiased lines w px wide with round ends through pixel positions;
    // joints drawn once
    pub fn polyline(self: *Surface, points: []const [2]f32, w: f32, color: u32, clip: Rect) void {
        if (points.len < 2) return;
        const h = w / 2;
        var lo = points[0];
        var hi = points[0];
        for (points) |p| {
            lo = .{ @min(lo[0], p[0]), @min(lo[1], p[1]) };
            hi = .{ @max(hi[0], p[0]), @max(hi[1], p[1]) };
        }
        const box: Rect = .{
            .left = @intFromFloat(@floor(lo[0] - h - 1)),
            .top = @intFromFloat(@floor(lo[1] - h - 1)),
            .right = @intFromFloat(@ceil(hi[0] + h + 1)),
            .bottom = @intFromFloat(@ceil(hi[1] + h + 1)),
        };
        const a = self.area(box, clip);
        if (a.isEmpty()) return;
        var y = a.top;
        while (y < a.bottom) : (y += 1) {
            const to = self.row(y);
            var x = a.left;
            while (x < a.right) : (x += 1) {
                const cx = @as(f32, @floatFromInt(x)) + 0.5;
                const cy = @as(f32, @floatFromInt(y)) + 0.5;
                var d: f32 = std.math.floatMax(f32);
                for (points[0 .. points.len - 1], points[1..]) |p, q| d = @min(d, segment(cx, cy, p, q));
                const cov = std.math.clamp(h + 0.5 - d, 0, 1);
                if (cov <= 0) continue;
                const k: u8 = @intFromFloat(cov * 255 + 0.5);
                const px = &to[@intCast(x)];
                px.* = if (k == 255) color else mix(px.*, color, k);
            }
        }
    }

    // An antialiased polygon through pixel positions, even-odd;
    // four scan lines a row, exact coverage along each
    pub fn fillPoly(self: *Surface, points: []const [2]f32, color: u32, clip: Rect) void {
        if (points.len < 3) return;
        var lo = points[0];
        var hi = points[0];
        for (points) |p| {
            lo = .{ @min(lo[0], p[0]), @min(lo[1], p[1]) };
            hi = .{ @max(hi[0], p[0]), @max(hi[1], p[1]) };
        }
        const a = self.area(.{
            .left = @intFromFloat(@floor(lo[0])),
            .top = @intFromFloat(@floor(lo[1])),
            .right = @intFromFloat(@ceil(hi[0])),
            .bottom = @intFromFloat(@ceil(hi[1])),
        }, clip);
        var y = a.top;
        while (y < a.bottom) : (y += 1) {
            var at: [4][16]f32 = undefined;
            var n = [4]usize{ 0, 0, 0, 0 };
            for (&at, &n, 0..) |*xs, *k, i| {
                const sy = @as(f32, @floatFromInt(y)) + 0.125 + 0.25 * @as(f32, @floatFromInt(i));
                var q = points[points.len - 1];
                for (points) |p| {
                    if ((p[1] <= sy) != (q[1] <= sy) and k.* < xs.len) {
                        xs[k.*] = q[0] + (sy - q[1]) * (p[0] - q[0]) / (p[1] - q[1]);
                        k.* += 1;
                    }
                    q = p;
                }
                std.mem.sort(f32, xs[0..k.*], {}, std.sort.asc(f32));
            }
            const to = self.row(y);
            var x = a.left;
            while (x < a.right) : (x += 1) {
                const l: f32 = @floatFromInt(x);
                var cov: f32 = 0;
                for (&at, n) |*xs, k| {
                    var i: usize = 0;
                    while (i + 1 < k) : (i += 2) cov += @max(0, @min(l + 1, xs[i + 1]) - @max(l, xs[i]));
                }
                const v: u8 = @intFromFloat(@min(cov / 4, 1) * 255 + 0.5);
                const p = &to[@intCast(x)];
                if (v == 255) p.* = color else if (v > 0) p.* = mix(p.*, color, v);
            }
        }
    }

    // An ellipse filling r, its edge antialiased
    pub fn fillEllipse(self: *Surface, r: Rect, color: u32, alpha: u8, clip: Rect) void {
        const a = self.area(r, clip);
        if (a.isEmpty()) return;
        const rx = @as(f32, @floatFromInt(r.width())) / 2;
        const ry = @as(f32, @floatFromInt(r.height())) / 2;
        const cx = @as(f32, @floatFromInt(r.left)) + rx;
        const cy = @as(f32, @floatFromInt(r.top)) + ry;
        const m = @min(rx, ry);
        var y = a.top;
        while (y < a.bottom) : (y += 1) {
            const to = self.row(y);
            const dy = (@as(f32, @floatFromInt(y)) + 0.5 - cy) / ry;
            var x = a.left;
            while (x < a.right) : (x += 1) {
                const dx = (@as(f32, @floatFromInt(x)) + 0.5 - cx) / rx;
                // the distance from the edge, about in pixels:
                const d = (@sqrt(dx * dx + dy * dy) - 1) * m;
                const cov = std.math.clamp(0.5 - d, 0, 1);
                if (cov <= 0) continue;
                const k: u32 = @intFromFloat(cov * @as(f32, @floatFromInt(alpha)) + 0.5);
                if (k == 0) continue;
                const p = &to[@intCast(x)];
                p.* = if (k >= 255) color else mix(p.*, color, @intCast(k));
            }
        }
    }

    // A rounded rectangle, its edges antialiased (radius px;
    // a circle: half the side)
    pub fn fillRound(self: *Surface, r: Rect, radius: f32, color: u32, alpha: u8, clip: Rect) void {
        self.round(r, radius, 0, color, alpha, clip);
    }

    // Its outline, w px wide
    pub fn frameRound(self: *Surface, r: Rect, radius: f32, w: f32, color: u32, alpha: u8, clip: Rect) void {
        self.round(r, radius, w, color, alpha, clip);
    }

    // w 0: filled
    fn round(self: *Surface, r: Rect, radius: f32, w: f32, color: u32, alpha: u8, clip: Rect) void {
        const a = self.area(r, clip);
        if (a.isEmpty()) return;
        const half_w = @as(f32, @floatFromInt(r.width())) / 2;
        const half_h = @as(f32, @floatFromInt(r.height())) / 2;
        const rad = @min(radius, @min(half_w, half_h));
        const cx = @as(f32, @floatFromInt(r.left)) + half_w;
        const cy = @as(f32, @floatFromInt(r.top)) + half_h;
        const edge = @as(i32, @intFromFloat(@ceil(@max(rad, w)))) + 1;
        var y = a.top;
        while (y < a.bottom) : (y += 1) {
            const near_y = y < r.top + edge or y >= r.bottom - edge;
            const to = self.row(y);
            var x = a.left;
            while (x < a.right) : (x += 1) {
                const near = near_y or x < r.left + edge or x >= r.right - edge;
                if (!near) {
                    if (w == 0) {
                        to[@intCast(x)] = if (alpha == 255) color else mix(to[@intCast(x)], color, alpha);
                    } else {
                        // the inside of an outline, skipped:
                        x = r.right - edge - 1;
                    }
                    continue;
                }
                const px = @as(f32, @floatFromInt(x)) + 0.5 - cx;
                const py = @as(f32, @floatFromInt(y)) + 0.5 - cy;
                var cov = coverage(px, py, half_w, half_h, rad);
                if (w > 0) cov -= coverage(px, py, half_w - w, half_h - w, @max(rad - w, 0));
                if (cov <= 0) continue;
                const k: u32 = @intFromFloat(@min(cov, 1) * @as(f32, @floatFromInt(alpha)) + 0.5);
                if (k == 0) continue;
                const p = &to[@intCast(x)];
                p.* = if (k >= 255) color else mix(p.*, color, @intCast(k));
            }
        }
    }
};

// The distance from (x, y) to the segment p-q
fn segment(x: f32, y: f32, p: [2]f32, q: [2]f32) f32 {
    const dx = q[0] - p[0];
    const dy = q[1] - p[1];
    const px = x - p[0];
    const py = y - p[1];
    const t = std.math.clamp((px * dx + py * dy) / @max(dx * dx + dy * dy, 0.0001), 0, 1);
    const ex = px - t * dx;
    const ey = py - t * dy;
    return @sqrt(ex * ex + ey * ey);
}

// How much of the pixel at p (from the centre) a rounded box covers
fn coverage(px: f32, py: f32, hw: f32, hh: f32, rad: f32) f32 {
    if (hw <= 0 or hh <= 0) return 0;
    const qx = @abs(px) - (hw - rad);
    const qy = @abs(py) - (hh - rad);
    const ox = @max(qx, 0);
    const oy = @max(qy, 0);
    const d = @sqrt(ox * ox + oy * oy) + @min(@max(qx, qy), 0) - rad;
    return std.math.clamp(0.5 - d, 0, 1);
}

// s over d at alpha a, per channel rounded
pub fn mix(d: u32, s: u32, a: u8) u32 {
    const k: u32 = a;
    const n = 255 - k;
    var rb = (s & 0xFF00FF) * k + (d & 0xFF00FF) * n + 0x800080;
    rb = ((rb + ((rb >> 8) & 0xFF00FF)) >> 8) & 0xFF00FF;
    var g = (s & 0xFF00) * k + (d & 0xFF00) * n + 0x8000;
    g = ((g + ((g >> 8) & 0xFF00)) >> 8) & 0xFF00;
    return rb | g;
}

// A surface with a clip region (null: all of it)
pub const Canvas = struct {
    surface: *Surface,
    clip: ?*const Region = null,
    whole: [1]Rect = undefined,

    pub fn init(surface: *Surface, clip: ?*const Region) Canvas {
        return .{ .surface = surface, .clip = clip, .whole = .{surface.bounds()} };
    }

    pub fn clips(self: *const Canvas) []const Rect {
        return if (self.clip) |c| c.items() else &self.whole;
    }

    pub fn fill(self: *Canvas, r: Rect, color: u32) void {
        for (self.clips()) |c| self.surface.fill(r, color, c);
    }

    pub fn blend(self: *Canvas, r: Rect, color: u32, alpha: u8) void {
        for (self.clips()) |c| self.surface.blend(r, color, alpha, c);
    }

    pub fn frame(self: *Canvas, r: Rect, w: i32, color: u32) void {
        for (self.clips()) |c| self.surface.frame(r, w, color, c);
    }

    pub fn line(self: *Canvas, x0: i32, y0: i32, x1: i32, y1: i32, color: u32) void {
        for (self.clips()) |c| self.surface.line(x0, y0, x1, y1, color, c);
    }

    pub fn fillRound(self: *Canvas, r: Rect, radius: f32, color: u32) void {
        for (self.clips()) |c| self.surface.fillRound(r, radius, color, 255, c);
    }

    pub fn frameRound(self: *Canvas, r: Rect, radius: f32, w: f32, color: u32) void {
        for (self.clips()) |c| self.surface.frameRound(r, radius, w, color, 255, c);
    }

    pub fn polyline(self: *Canvas, points: []const [2]f32, w: f32, color: u32) void {
        for (self.clips()) |c| self.surface.polyline(points, w, color, c);
    }

    pub fn fillPoly(self: *Canvas, points: []const [2]f32, color: u32) void {
        for (self.clips()) |c| self.surface.fillPoly(points, color, c);
    }

    pub fn copy(self: *Canvas, src: *const Surface, sx: i32, sy: i32, r: Rect) void {
        for (self.clips()) |c| self.surface.copy(src, sx, sy, r, c);
    }

    pub fn copyAlpha(self: *Canvas, src: *const Surface, sx: i32, sy: i32, r: Rect) void {
        for (self.clips()) |c| self.surface.copyAlpha(src, sx, sy, r, c);
    }

    pub fn stretch(self: *Canvas, src: *const Surface, s: Rect, r: Rect) void {
        for (self.clips()) |c| self.surface.stretch(src, s, r, c);
    }
};
