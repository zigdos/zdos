// PAINTING: where pixels go (a DC's picture or a bitmap's, in their
// pixel formats), brushes sampled per pixel, coverage composited;
// premultiplied, source over or source copy
const std = @import("std");
const zdos = @import("zdos");
const T = zdos.gdiplus_api;
const geom = @import("geom.zig");
const a = zdos.allocator;
const Matrix = geom.Matrix;
const PointF = T.PointF;

// A DC's picture: 0x00RRGGBB, alpha 0 taken as opaque
pub const format_dc: i32 = -1;

pub const Target = struct {
    base: [*]u8,
    stride: isize, // bytes from one row to the next
    width: i32,
    height: i32,
    format: i32,
    clip: []const zdos.gdi.Rect = &.{}, // device; none: the whole
    has_clip: bool = false,
};

// COLOURS: ARGB to premultiplied and back

pub fn premul(c: u32) u32 {
    const al = c >> 24;
    if (al == 255) return c;
    if (al == 0) return 0;
    const r = ((c >> 16) & 0xFF) * al / 255;
    const g = ((c >> 8) & 0xFF) * al / 255;
    const b = (c & 0xFF) * al / 255;
    return al << 24 | r << 16 | g << 8 | b;
}

pub fn unpremul(c: u32) u32 {
    const al = c >> 24;
    if (al == 255 or al == 0) return if (al == 0) 0 else c;
    const r: u32 = @min(255, ((c >> 16) & 0xFF) * 255 / al);
    const g: u32 = @min(255, ((c >> 8) & 0xFF) * 255 / al);
    const b: u32 = @min(255, (c & 0xFF) * 255 / al);
    return al << 24 | r << 16 | g << 8 | b;
}

// Premultiplied colours mixed: x at 1-t, y at t
pub fn lerp(x: u32, y: u32, t: f32) u32 {
    const k: u32 = @intFromFloat(std.math.clamp(t, 0, 1) * 256);
    const n = 256 - k;
    var out: u32 = 0;
    inline for (.{ 0, 8, 16, 24 }) |sh| {
        const v = (((x >> sh) & 0xFF) * n + ((y >> sh) & 0xFF) * k) >> 8;
        out |= @as(u32, @min(v, 255)) << sh;
    }
    return out;
}

// PIXELS of every format GDI+ draws on, as premultiplied ARGB

pub fn bitsOf(format: i32) u32 {
    return if (format == format_dc) 32 else @as(u32, @intCast((format >> 8) & 0xFF));
}

fn rowAt(t: *const Target, y: i32) [*]u8 {
    const off = @as(isize, y) * t.stride;
    return @ptrFromInt(@as(usize, @bitCast(@as(isize, @bitCast(@intFromPtr(t.base))) + off)));
}

pub fn readRow(row: [*]u8, format: i32, x: usize) u32 {
    switch (format) {
        format_dc => {
            const v = std.mem.readInt(u32, row[x * 4 ..][0..4], .little);
            return if (v >> 24 == 0) v | 0xFF000000 else v;
        },
        T.PixelFormat32bppPARGB => return std.mem.readInt(u32, row[x * 4 ..][0..4], .little),
        T.PixelFormat32bppARGB => return premul(std.mem.readInt(u32, row[x * 4 ..][0..4], .little)),
        T.PixelFormat32bppRGB => return std.mem.readInt(u32, row[x * 4 ..][0..4], .little) | 0xFF000000,
        T.PixelFormat24bppRGB => {
            const p = row + x * 3;
            return 0xFF000000 | @as(u32, p[2]) << 16 | @as(u32, p[1]) << 8 | p[0];
        },
        T.PixelFormat16bppRGB565 => {
            const v: u32 = std.mem.readInt(u16, row[x * 2 ..][0..2], .little);
            const r = (v >> 11) & 31;
            const g = (v >> 5) & 63;
            const b = v & 31;
            return 0xFF000000 | (r * 255 / 31) << 16 | (g * 255 / 63) << 8 | (b * 255 / 31);
        },
        T.PixelFormat16bppRGB555, T.PixelFormat16bppARGB1555 => {
            const v: u32 = std.mem.readInt(u16, row[x * 2 ..][0..2], .little);
            const al: u32 = if (format == T.PixelFormat16bppRGB555 or v & 0x8000 != 0) 0xFF else 0;
            const c = al << 24 | (((v >> 10) & 31) * 255 / 31) << 16 | (((v >> 5) & 31) * 255 / 31) << 8 | ((v & 31) * 255 / 31);
            return premul(c);
        },
        else => return 0,
    }
}

pub fn writeRow(row: [*]u8, format: i32, x: usize, c: u32) void {
    switch (format) {
        format_dc, T.PixelFormat32bppPARGB => std.mem.writeInt(u32, row[x * 4 ..][0..4], c, .little),
        T.PixelFormat32bppARGB => std.mem.writeInt(u32, row[x * 4 ..][0..4], unpremul(c), .little),
        T.PixelFormat32bppRGB => std.mem.writeInt(u32, row[x * 4 ..][0..4], 0xFF000000 | (unpremul(c) & 0xFFFFFF), .little),
        T.PixelFormat24bppRGB => {
            const v = unpremul(c);
            const p = row + x * 3;
            p[0] = @truncate(v);
            p[1] = @truncate(v >> 8);
            p[2] = @truncate(v >> 16);
        },
        T.PixelFormat16bppRGB565 => {
            const v = unpremul(c);
            const r = ((v >> 16) & 0xFF) >> 3;
            const g = ((v >> 8) & 0xFF) >> 2;
            const b = (v & 0xFF) >> 3;
            std.mem.writeInt(u16, row[x * 2 ..][0..2], @intCast(r << 11 | g << 5 | b), .little);
        },
        T.PixelFormat16bppRGB555, T.PixelFormat16bppARGB1555 => {
            const v = unpremul(c);
            const r = ((v >> 16) & 0xFF) >> 3;
            const g = ((v >> 8) & 0xFF) >> 3;
            const b = (v & 0xFF) >> 3;
            const al: u32 = if (v >> 24 >= 128) 0x8000 else 0;
            std.mem.writeInt(u16, row[x * 2 ..][0..2], @intCast(al | r << 10 | g << 5 | b), .little);
        },
        else => {},
    }
}

pub fn rowOf(t: *const Target, y: i32) [*]u8 {
    return rowAt(t, y);
}

// Source over (copy: false) or source copy, coverage 0-256
pub fn compose(dst: u32, src: u32, cov: u32, copy: bool) u32 {
    if (copy) return lerpInt(dst, src, cov);
    if (cov == 256 and src >> 24 == 255) return src;
    const sa = ((src >> 24) * cov) >> 8;
    const keep = 255 - sa;
    var out: u32 = 0;
    inline for (.{ 0, 8, 16, 24 }) |sh| {
        const s = (((src >> sh) & 0xFF) * cov) >> 8;
        const d = ((dst >> sh) & 0xFF) * keep / 255;
        out |= @as(u32, @min(s + d, 255)) << sh;
    }
    return out;
}

fn lerpInt(x: u32, y: u32, k: u32) u32 {
    const n = 256 - k;
    var out: u32 = 0;
    inline for (.{ 0, 8, 16, 24 }) |sh| {
        out |= @as(u32, @min((((x >> sh) & 0xFF) * n + ((y >> sh) & 0xFF) * k) >> 8, 255)) << sh;
    }
    return out;
}

// BRUSHES

// BrushType
pub const solid: i32 = 0;
pub const hatch: i32 = 1;
pub const texture: i32 = 2;
pub const path_gradient: i32 = 3;
pub const linear_gradient: i32 = 4;

// WrapMode
pub const wrap_tile: i32 = 0;
pub const wrap_flip_x: i32 = 1;
pub const wrap_flip_y: i32 = 2;
pub const wrap_flip_xy: i32 = 3;
pub const wrap_clamp: i32 = 4;

// A texture's picture: premultiplied pixels, top-down
pub const Picture = struct {
    px: []u32,
    width: i32,
    height: i32,
};

pub const Brush = struct {
    kind: i32,
    color: u32 = 0xFF000000, // ARGB: solid's, hatch's fore
    back: u32 = 0, // hatch's
    style: i32 = 0, // hatch's
    xform: Matrix = .{}, // brush space to world
    wrap: i32 = wrap_tile,
    // textures: their own copy of the picture
    pic: ?Picture = null,
    // gradients: brush space to t (its x), then the colours
    grad: Matrix = .{},
    rect: T.RectF = .{ .X = 0, .Y = 0, .Width = 0, .Height = 0 },
    colors: [2]u32 = .{ 0xFF000000, 0xFFFFFFFF },
    blend_f: []f32 = &.{}, // factors and their positions
    blend_p: []f32 = &.{},
    preset_c: []u32 = &.{}, // preset colours and positions
    preset_p: []f32 = &.{},
    gamma: bool = false,
    lut: [256]u32 = undefined, // t (0-255) to premultiplied
    lut_ok: bool = false,
    // path gradients: the boundary in brush space
    boundary: []PointF = &.{},
    surround: []u32 = &.{},
    center: PointF = .{ .X = 0, .Y = 0 },
    center_color: u32 = 0xFFFFFFFF,
    focus: PointF = .{ .X = 0, .Y = 0 },
    source_path: ?*geom.Path = null,

    pub fn deinit(b: *Brush) void {
        if (b.pic) |p| a.free(p.px);
        a.free(b.blend_f);
        a.free(b.blend_p);
        a.free(b.preset_c);
        a.free(b.preset_p);
        a.free(b.boundary);
        a.free(b.surround);
        if (b.source_path) |p| {
            p.deinit();
            a.destroy(p);
        }
    }

    pub fn clone(b: *const Brush) !Brush {
        var c = b.*;
        c.pic = if (b.pic) |p| .{ .px = try a.dupe(u32, p.px), .width = p.width, .height = p.height } else null;
        c.blend_f = try a.dupe(f32, b.blend_f);
        c.blend_p = try a.dupe(f32, b.blend_p);
        c.preset_c = try a.dupe(u32, b.preset_c);
        c.preset_p = try a.dupe(f32, b.preset_p);
        c.boundary = try a.dupe(PointF, b.boundary);
        c.surround = try a.dupe(u32, b.surround);
        if (b.source_path) |p| {
            const q = try a.create(geom.Path);
            q.* = try p.clone();
            c.source_path = q;
        }
        return c;
    }

    // Colour at t (0-1), premultiplied, from the blend or preset
    fn at(b: *const Brush, t: f32) u32 {
        if (b.preset_c.len >= 2) {
            const p = b.preset_p;
            const c = b.preset_c;
            if (t <= p[0]) return premul(c[0]);
            for (1..c.len) |i| if (t <= p[i]) {
                const span = p[i] - p[i - 1];
                const k = if (span <= 0) 1 else (t - p[i - 1]) / span;
                return lerp(premul(c[i - 1]), premul(c[i]), k);
            };
            return premul(c[c.len - 1]);
        }
        var f = t;
        if (b.blend_f.len >= 2) {
            const p = b.blend_p;
            const fs = b.blend_f;
            f = fs[fs.len - 1];
            if (t <= p[0]) f = fs[0] else for (1..fs.len) |i| if (t <= p[i]) {
                const span = p[i] - p[i - 1];
                const k = if (span <= 0) 1 else (t - p[i - 1]) / span;
                f = fs[i - 1] + (fs[i] - fs[i - 1]) * k;
                break;
            };
        }
        return lerp(premul(b.colors[0]), premul(b.colors[1]), f);
    }

    pub fn ready(b: *Brush) void {
        if (b.lut_ok) return;
        for (0..256) |i| b.lut[i] = b.at(@as(f32, @floatFromInt(i)) / 255);
        b.lut_ok = true;
    }

    // The gradient line's t of a point, wrapped
    fn wrapT(b: *const Brush, t: f32, flip: bool) f32 {
        if (b.wrap == wrap_clamp) return std.math.clamp(t, 0, 1);
        const f = t - @floor(t);
        if (!flip) return f;
        const odd = @mod(@floor(t), 2) != 0;
        return if (odd) 1 - f else f;
    }
};

// 8x8 hatch patterns, a row a byte (bit 7 left): the line styles,
// the others as their share of dots
fn hatchRow(style: i32, x: u32, y: u32) bool {
    const bayer = [8][8]u8{
        .{ 0, 32, 8, 40, 2, 34, 10, 42 },     .{ 48, 16, 56, 24, 50, 18, 58, 26 },
        .{ 12, 44, 4, 36, 14, 46, 6, 38 },    .{ 60, 28, 52, 20, 62, 30, 54, 22 },
        .{ 3, 35, 11, 43, 1, 33, 9, 41 },     .{ 51, 19, 59, 27, 49, 17, 57, 25 },
        .{ 15, 47, 7, 39, 13, 45, 5, 37 },    .{ 63, 31, 55, 23, 61, 29, 53, 21 },
    };
    const xi = x & 7;
    const yi = y & 7;
    return switch (style) {
        0 => yi == 0, // horizontal
        1 => xi == 0, // vertical
        2 => xi == yi, // forward diagonal
        3 => xi == 7 - yi, // backward diagonal
        4 => xi == 0 or yi == 0, // cross
        5 => xi == yi or xi == 7 - yi, // diagonal cross
        6...17 => blk: {
            const pct = [_]u8{ 5, 10, 20, 25, 30, 40, 50, 60, 70, 75, 80, 90 };
            break :blk bayer[yi][xi] < @as(u32, pct[@intCast(style - 6)]) * 64 / 100;
        },
        18, 20, 22 => (xi + yi) % 4 == 0, // light and dark downward diagonals
        19, 21, 23 => (xi + 8 - yi) % 4 == 0,
        24, 26, 28 => xi % 4 == 0, // vertical lines
        25, 27, 29 => yi % 4 == 0, // horizontal lines
        else => bayer[yi][xi] < 32,
    };
}

pub const Sampler = struct {
    b: *Brush,
    inv: Matrix, // device to brush space

    pub fn init(b: *Brush, world_to_device: Matrix) Sampler {
        b.ready();
        const to_dev = b.xform.then(world_to_device);
        return .{ .b = b, .inv = to_dev.invert() orelse .{} };
    }

    pub fn color(s: *const Sampler, x: i32, y: i32) u32 {
        const b = s.b;
        switch (b.kind) {
            solid => return premul(b.color),
            hatch => return premul(if (hatchRow(b.style, @bitCast(x), @bitCast(y))) b.color else b.back),
            else => {},
        }
        const p = s.inv.apply(.{ .X = @as(f32, @floatFromInt(x)) + 0.5, .Y = @as(f32, @floatFromInt(y)) + 0.5 });
        switch (b.kind) {
            texture => {
                const pic = b.pic orelse return 0;
                if (pic.width <= 0 or pic.height <= 0) return 0;
                const fw: f32 = @floatFromInt(pic.width);
                const fh: f32 = @floatFromInt(pic.height);
                var u = p.X;
                var v = p.Y;
                if (b.wrap == wrap_clamp) {
                    if (u < 0 or v < 0 or u >= fw or v >= fh) return 0;
                } else {
                    const fx = b.wrap == wrap_flip_x or b.wrap == wrap_flip_xy;
                    const fy = b.wrap == wrap_flip_y or b.wrap == wrap_flip_xy;
                    const tu = @floor(u / fw);
                    const tv = @floor(v / fh);
                    u -= tu * fw;
                    v -= tv * fh;
                    if (fx and @mod(tu, 2) != 0) u = fw - 1 - u;
                    if (fy and @mod(tv, 2) != 0) v = fh - 1 - v;
                }
                const ix: usize = @intFromFloat(std.math.clamp(u, 0, fw - 1));
                const iy: usize = @intFromFloat(std.math.clamp(v, 0, fh - 1));
                return pic.px[iy * @as(usize, @intCast(pic.width)) + ix];
            },
            linear_gradient => {
                const t = b.grad.apply(p).X;
                const flip = b.wrap == wrap_flip_x or b.wrap == wrap_flip_xy or b.wrap == wrap_flip_y;
                const k = b.wrapT(t, flip);
                return b.lut[@intFromFloat(std.math.clamp(k * 255 + 0.5, 0, 255))];
            },
            path_gradient => return pathColor(b, p),
            else => return 0,
        }
    }
};

// A path gradient's colour: where p's ray from the centre meets the
// boundary (its surround colour there), the centre's at the centre
fn pathColor(b: *const Brush, p: PointF) u32 {
    const pts = b.boundary;
    if (pts.len < 3) return 0;
    const c = b.center;
    const dx = p.X - c.X;
    const dy = p.Y - c.Y;
    if (dx == 0 and dy == 0) return premul(b.center_color);
    var best: f32 = std.math.inf(f32);
    var edge_col: u32 = 0;
    for (pts, 0..) |q0, i| {
        const q1 = pts[(i + 1) % pts.len];
        const ex = q1.X - q0.X;
        const ey = q1.Y - q0.Y;
        const den = dx * ey - dy * ex;
        if (den == 0) continue;
        // c + s*(p-c) = q0 + u*(q1-q0):
        const s = ((q0.X - c.X) * ey - (q0.Y - c.Y) * ex) / den;
        const u = ((q0.X - c.X) * dy - (q0.Y - c.Y) * dx) / den;
        if (s <= 0 or u < 0 or u > 1) continue;
        if (s < best) {
            best = s;
            const sc = b.surround;
            const c0 = if (sc.len == 0) b.center_color else sc[@min(i, sc.len - 1)];
            const c1 = if (sc.len == 0) b.center_color else sc[@min((i + 1) % pts.len, sc.len - 1)];
            edge_col = lerp(premul(c0), premul(c1), u);
        }
    }
    // outside the path: nothing (GDI+ paints only inside):
    if (!std.math.isFinite(best) or best < 1) return 0;
    var t = 1 - 1 / best; // 0 at the boundary, 1 at the centre
    // the centre's colour reaches out to the focus scales:
    const fs = @max(b.focus.X, b.focus.Y);
    if (fs > 0 and fs < 1) t = if (t >= 1 - fs) 1 else t / (1 - fs);
    const k = b.lut[@intFromFloat(std.math.clamp(t * 255 + 0.5, 0, 255))];
    // the blend's factor through the LUT's alpha-free mix:
    const f = gradFactor(b, t);
    _ = k;
    return lerp(edge_col, premul(b.center_color), f);
}

fn gradFactor(b: *const Brush, t: f32) f32 {
    if (b.blend_f.len < 2) return t;
    const p = b.blend_p;
    const fs = b.blend_f;
    if (t <= p[0]) return fs[0];
    for (1..fs.len) |i| if (t <= p[i]) {
        const span = p[i] - p[i - 1];
        const k = if (span <= 0) 1 else (t - p[i - 1]) / span;
        return fs[i - 1] + (fs[i] - fs[i - 1]) * k;
    };
    return fs[fs.len - 1];
}

// Gradient lines: brush space to t along x, from p1 (t 0) to p2 (t 1)
pub fn lineGrad(p1: PointF, p2: PointF) Matrix {
    const dx = p2.X - p1.X;
    const dy = p2.Y - p1.Y;
    const l2 = dx * dx + dy * dy;
    if (l2 == 0) return .{ .m = .{ 0, 0, 0, 0, 0, 0 } };
    // t = ((x-p1x)*dx + (y-p1y)*dy) / l2:
    return .{ .m = .{ dx / l2, -dy / l2, dy / l2, dx / l2, -(p1.X * dx + p1.Y * dy) / l2, 0 } };
}

// A rectangle's gradient by LinearGradientMode: horizontal,
// vertical, forward or backward diagonal
pub fn rectGrad(r: T.RectF, mode: i32) Matrix {
    const w = if (r.Width == 0) 1 else r.Width;
    const h = if (r.Height == 0) 1 else r.Height;
    return switch (mode) {
        1 => .{ .m = .{ 0, 0, 1 / h, 0, -r.Y / h, 0 } },
        2 => .{ .m = .{ 0.5 / w, 0, 0.5 / h, 0, -0.5 * (r.X / w + r.Y / h), 0 } },
        3 => .{ .m = .{ -0.5 / w, 0, 0.5 / h, 0, 0.5 * (r.X / w - r.Y / h) + 0.5, 0 } },
        else => .{ .m = .{ 1 / w, 0, 0, 0, -r.X / w, 0 } },
    };
}

// An angle's gradient across a rectangle (degrees, clockwise): t 0
// to 1 between its corners' extremes along the angle
pub fn angleGrad(r: T.RectF, deg: f32) Matrix {
    const rad = deg * std.math.pi / 180;
    const c = @cos(rad);
    const s = @sin(rad);
    const xs = [4]f32{ r.X, r.X + r.Width, r.X, r.X + r.Width };
    const ys = [4]f32{ r.Y, r.Y, r.Y + r.Height, r.Y + r.Height };
    var lo: f32 = std.math.inf(f32);
    var hi: f32 = -std.math.inf(f32);
    for (0..4) |i| {
        const d = xs[i] * c + ys[i] * s;
        lo = @min(lo, d);
        hi = @max(hi, d);
    }
    const span = if (hi - lo == 0) 1 else hi - lo;
    return .{ .m = .{ c / span, 0, s / span, 0, -lo / span, 0 } };
}

// A span of coverage painted through a brush onto the target
pub fn paintSpan(t: *const Target, s: *const Sampler, y: i32, x0: i32, cov: []const f32, copy: bool, opacity: f32) void {
    const r = rowOf(t, y);
    for (cov, 0..) |c, i| {
        const x = x0 + @as(i32, @intCast(i));
        if (x < 0 or x >= t.width) continue;
        const k: u32 = @intFromFloat(std.math.clamp(c * opacity * 256, 0, 256));
        if (k == 0) continue;
        const src = s.color(x, y);
        if (src == 0 and !copy) continue;
        const ux: usize = @intCast(x);
        const dst = readRow(r, t.format, ux);
        writeRow(r, t.format, ux, compose(dst, src, k, copy));
    }
}
