// TEXTURES: 0xAARRGGBB mipmap levels from RGB, palette, bump,
// and DXT1-5 surfaces; point, linear, and trilinear sampling of
// eight coordinates at a time.
const std = @import("std");
const t = @import("types.zig");

pub const N = 8;
pub const F = @Vector(N, f32);
pub const I = @Vector(N, i32);
pub const U = @Vector(N, u32);
pub const B = @Vector(N, bool);

pub inline fn splat(x: f32) F {
    return @splat(x);
}

// Eight pixels as red, green, blue, and alpha from 0 to 1
pub const Color = struct {
    r: F,
    g: F,
    b: F,
    a: F,

    pub inline fn all(c: t.V4) Color {
        return .{ .r = @splat(c[0]), .g = @splat(c[1]), .b = @splat(c[2]), .a = @splat(c[3]) };
    }

    pub inline fn unpack(v: U) Color {
        const k = splat(1.0 / 255.0);
        const m: U = @splat(0xFF);
        return .{
            .r = @as(F, @floatFromInt(v >> @splat(16) & m)) * k,
            .g = @as(F, @floatFromInt(v >> @splat(8) & m)) * k,
            .b = @as(F, @floatFromInt(v & m)) * k,
            .a = @as(F, @floatFromInt(v >> @splat(24))) * k,
        };
    }

    pub inline fn pack(c: Color) U {
        const f = struct {
            inline fn f(x: F) U {
                return @intFromFloat(@min(@max(x, splat(0)), splat(1)) * splat(255) + splat(0.5));
            }
        }.f;
        return f(c.a) << @splat(24) | f(c.r) << @splat(16) | f(c.g) << @splat(8) | f(c.b);
    }
};

pub const Level = struct { w: i32, h: i32, d: i32 = 1, texels: []u32 };

pub const max_levels = 14;

pub const Texture = struct {
    // six cube map faces (+x -x +y -y +z -z), else one
    faces: [6][max_levels]Level = undefined,
    levels: u32 = 0,
    cube: bool = false,
    volume: bool = false, // d slices a level
    alpha: bool = false, // the format has alpha
    keyed: bool = false, // color-keyed texels have alpha 0
    serial: u64 = 0, // changes with the texels, for GPU copies

    pub fn deinit(x: *Texture, a: std.mem.Allocator) void {
        for (x.faces[0..if (x.cube) 6 else 1]) |f| for (f[0..x.levels]) |l| a.free(l.texels);
        x.levels = 0;
    }
};

var serials: u64 = 0;
pub fn newSerial() u64 {
    serials += 1;
    return serials;
}

// SOURCES

pub const Format = union(enum) {
    // bytes per pixel and channel masks (alpha 0: none)
    rgb: struct { bytes: u8, r: u32, g: u32, b: u32, a: u32 = 0 },
    palette8: *const [256]u32, // 0xAARRGGBB
    dxt: u8, // 1 to 5
    // signed du, dv (128: none) into red, green; luminance into blue
    bump: struct { bytes: u8, du: u32, dv: u32, light: u32 = 0 },
};

pub const Key = struct { low: u32, high: u32 };

fn field(v: u32, mask: u32) u32 {
    if (mask == 0) return 0;
    const shift: u5 = @intCast(@ctz(mask));
    const top = mask >> shift;
    return (((v & mask) >> shift) * 255 + top / 2) / top;
}

// Surface pixels to level texels; key: pixels with a raw value in
// the range become 0 (transparent black)
pub fn convert(out: []u32, w: i32, h: i32, src: [*]const u8, pitch: usize, f: Format, key: ?Key) void {
    const wd: usize = @intCast(w);
    const ht: usize = @intCast(h);
    switch (f) {
        .dxt => |n| dxt(out, wd, ht, src, n),
        .palette8 => |p| for (0..ht) |y| for (0..wd) |x| {
            const v = src[y * pitch + x];
            out[y * wd + x] = if (inKey(key, v)) 0 else p[v];
        },
        .bump => |m| for (0..ht) |y| for (0..wd) |x| {
            const v = load(src + y * pitch + x * m.bytes, m.bytes);
            out[y * wd + x] = 0xFF000000 | signed(v, m.du) << 16 | signed(v, m.dv) << 8 | (if (m.light == 0) 0xFF else field(v, m.light));
        },
        .rgb => |m| {
            const n: usize = m.bytes;
            const plain = n == 4 and m.r == 0xFF0000 and m.g == 0xFF00 and m.b == 0xFF and (m.a == 0 or m.a == 0xFF000000);
            for (0..ht) |y| {
                const row = src + y * pitch;
                for (0..wd) |x| {
                    const v = load(row + x * n, n);
                    out[y * wd + x] = if (inKey(key, v)) 0 else if (plain)
                        (if (m.a == 0) v | 0xFF000000 else v)
                    else
                        (if (m.a == 0) 0xFF else field(v, m.a)) << 24 | field(v, m.r) << 16 | field(v, m.g) << 8 | field(v, m.b);
                }
            }
        },
    }
}

fn signed(v: u32, mask: u32) u32 {
    if (mask == 0) return 128;
    const n: u5 = @intCast(@popCount(mask) - 1);
    const x = (v & mask) >> @intCast(@ctz(mask)) ^ @as(u32, 1) << n;
    return if (n >= 7) x >> (n - 7) else x << (7 - n);
}

inline fn inKey(key: ?Key, v: u32) bool {
    const k = key orelse return false;
    return v >= k.low and v <= k.high;
}

pub inline fn load(p: [*]const u8, n: usize) u32 {
    return switch (n) {
        1 => p[0],
        2 => std.mem.readInt(u16, p[0..2], .little),
        3 => @as(u32, p[0]) | @as(u32, p[1]) << 8 | @as(u32, p[2]) << 16,
        else => std.mem.readInt(u32, p[0..4], .little),
    };
}

// DXT1-5: 4x4 blocks of two 5-6-5 colors and 2 bits a texel;
// DXT2-5 have 8 bytes of alpha first
fn dxt(out: []u32, w: usize, h: usize, src: [*]const u8, kind: u8) void {
    const size: usize = if (kind == 1) 8 else 16;
    var p = src;
    var by: usize = 0;
    while (by < h) : (by += 4) {
        var bx: usize = 0;
        while (bx < w) : ({
            bx += 4;
            p += size;
        }) {
            var alpha: [16]u32 = @splat(255);
            if (kind == 2 or kind == 3) {
                for (0..16) |i| alpha[i] = @as(u32, p[i / 2] >> @intCast(i % 2 * 4) & 15) * 17;
            } else if (kind >= 4) {
                const a0: u32 = p[0];
                const a1: u32 = p[1];
                var table: [8]u32 = .{ a0, a1, 0, 0, 0, 0, 0, 255 };
                if (a0 > a1) {
                    for (1..7) |i| table[i + 1] = @intCast(((7 - i) * a0 + i * a1) / 7);
                } else for (1..5) |i| {
                    table[i + 1] = @intCast(((5 - i) * a0 + i * a1) / 5);
                }
                const bits = std.mem.readInt(u48, p[2..8], .little);
                for (0..16) |i| alpha[i] = table[@as(usize, @intCast(bits >> @intCast(i * 3) & 7))];
            }
            const c = p + size - 8;
            const c0 = std.mem.readInt(u16, c[0..2], .little);
            const c1 = std.mem.readInt(u16, c[2..4], .little);
            var pal: [4][3]u32 = undefined;
            pal[0] = rgb565(c0);
            pal[1] = rgb565(c1);
            const four = kind != 1 or c0 > c1;
            for (0..3) |i| {
                pal[2][i] = if (four) (2 * pal[0][i] + pal[1][i]) / 3 else (pal[0][i] + pal[1][i]) / 2;
                pal[3][i] = if (four) (pal[0][i] + 2 * pal[1][i]) / 3 else 0;
            }
            const bits = std.mem.readInt(u32, c[4..8], .little);
            for (0..16) |i| {
                const x = bx + i % 4;
                const y = by + i / 4;
                if (x >= w or y >= h) continue;
                const k: usize = bits >> @intCast(i * 2) & 3;
                const al = if (!four and k == 3) 0 else alpha[i];
                out[y * w + x] = al << 24 | pal[k][0] << 16 | pal[k][1] << 8 | pal[k][2];
            }
        }
    }
}

fn rgb565(v: u16) [3]u32 {
    return .{ field(v, 0xF800), field(v, 0x07E0), field(v, 0x001F) };
}

// Next mipmap level (box filter)
pub fn halve(a: std.mem.Allocator, from: Level) !Level {
    const w = @max(1, @divTrunc(from.w, 2));
    const h = @max(1, @divTrunc(from.h, 2));
    const out = try a.alloc(u32, @intCast(w * h));
    const sw: usize = @intCast(from.w);
    const sx: usize = if (from.w > 1) 1 else 0;
    const sy: usize = if (from.h > 1) sw else 0;
    for (0..@intCast(h)) |y| for (0..@intCast(w)) |x| {
        const i = y * (if (sy > 0) 2 * sw else 0) + x * (sx + 1);
        out[y * @as(usize, @intCast(w)) + x] = average(.{ from.texels[i], from.texels[i + sx], from.texels[i + sy], from.texels[i + sx + sy] });
    };
    return .{ .w = w, .h = h, .texels = out };
}

pub fn halveVolume(a: std.mem.Allocator, from: Level) !Level {
    const d = @max(1, @divTrunc(from.d, 2));
    const n: usize = @intCast(from.w * from.h);
    var out: []u32 = &.{};
    errdefer a.free(out);
    var r: Level = undefined;
    for (0..@intCast(d)) |z| {
        for (0..if (from.d > 1) 2 else 1) |i| {
            const l = try halve(a, .{ .w = from.w, .h = from.h, .texels = from.texels[(z * 2 + i) * n ..][0..n] });
            defer a.free(l.texels);
            if (out.len == 0) out = try a.alloc(u32, l.texels.len * @as(usize, @intCast(d)));
            r = .{ .w = l.w, .h = l.h, .d = d, .texels = out };
            for (out[z * l.texels.len ..][0..l.texels.len], l.texels) |*o, v| o.* = if (i == 0) v else mix(o.*, v, 128);
        }
    }
    return r;
}

fn average(c: [4]u32) u32 {
    var r: u32 = 0;
    inline for (.{ 0, 8, 16, 24 }) |s| {
        var sum: u32 = 2;
        for (c) |v| sum += v >> s & 0xFF;
        r |= sum / 4 << s;
    }
    return r;
}

// READING

pub const Sampler = struct {
    tex: *const Texture,
    address: [2]u32 = .{ t.ADDRESS.wrap, t.ADDRESS.wrap },
    address_w: u32 = t.ADDRESS.wrap, // of volumes
    border: u32 = 0,
    mag_linear: bool = false,
    min_linear: bool = false,
    mip: enum { none, point, linear } = .none,
    bias: f32 = 0,
    max_level: u32 = 0,
};

inline fn wrapped(i: i32, n: i32, mode: u32) ?i32 {
    if (i >= 0 and i < n) return i;
    return switch (mode) {
        t.ADDRESS.mirror => {
            const m = @mod(i, 2 * n);
            return if (m < n) m else 2 * n - 1 - m;
        },
        t.ADDRESS.clamp => if (i < 0) 0 else n - 1,
        t.ADDRESS.border => null,
        else => if (@popCount(n) == 1) i & (n - 1) else @mod(i, n),
    };
}

inline fn texel(l: *const Level, s: *const Sampler, x: i32, y: i32) u32 {
    const ix = wrapped(x, l.w, s.address[0]) orelse return s.border;
    const iy = wrapped(y, l.h, s.address[1]) orelse return s.border;
    return l.texels[@intCast(iy * l.w + ix)];
}

// a to b by f/256, two channels a step
inline fn mix(a: u32, b: u32, f: u32) u32 {
    const m = 0x00FF00FF;
    const rb = ((a & m) * (256 - f) + (b & m) * f) >> 8 & m;
    const ag = ((a >> 8 & m) * (256 - f) + (b >> 8 & m) * f) & ~@as(u32, m);
    return rb | ag;
}

// Coordinate clamp, before an f32 loses the fraction
const far: f32 = 1 << 22;

fn readLevel(s: *const Sampler, l: *const Level, u: f32, v: f32, linear: bool) u32 {
    const x = std.math.clamp(u * @as(f32, @floatFromInt(l.w)), -far, far);
    const y = std.math.clamp(v * @as(f32, @floatFromInt(l.h)), -far, far);
    if (!linear) return texel(l, s, @intFromFloat(@floor(x)), @intFromFloat(@floor(y)));
    const fx: i32 = @intFromFloat(@floor(x * 256 - 128));
    const fy: i32 = @intFromFloat(@floor(y * 256 - 128));
    const ix = fx >> 8;
    const iy = fy >> 8;
    const ax: u32 = @intCast(fx & 255);
    const ay: u32 = @intCast(fy & 255);
    var q: [4]u32 = undefined;
    if (ix >= 0 and iy >= 0 and ix + 1 < l.w and iy + 1 < l.h) {
        const p = l.texels.ptr + @as(usize, @intCast(iy * l.w + ix));
        q = .{ p[0], p[1], p[@intCast(l.w)], p[@as(usize, @intCast(l.w)) + 1] };
    } else q = .{ texel(l, s, ix, iy), texel(l, s, ix + 1, iy), texel(l, s, ix, iy + 1), texel(l, s, ix + 1, iy + 1) };
    return mix(mix(q[0], q[1], ax), mix(q[2], q[3], ax), ay);
}

// One or two slices
fn readVolume(s: *const Sampler, l: *const Level, u: f32, v: f32, w: f32, linear: bool) u32 {
    const z = std.math.clamp(w * @as(f32, @floatFromInt(l.d)), -far, far);
    const fz: i32 = @intFromFloat(@floor(if (linear) z * 256 - 128 else z * 256));
    const a = readSlice(s, l, u, v, fz >> 8, linear);
    if (!linear or fz & 255 == 0) return a;
    return mix(a, readSlice(s, l, u, v, (fz >> 8) + 1, linear), @intCast(fz & 255));
}

// What a volume level reads as at w: a flat level
pub fn sliceOf(a: std.mem.Allocator, s: *const Sampler, l: *const Level, w: f32) !Level {
    const z = std.math.clamp(w * @as(f32, @floatFromInt(l.d)), -far, far);
    const fz: i32 = @intFromFloat(@floor(if (s.mag_linear) z * 256 - 128 else z * 256));
    const out = try a.alloc(u32, @intCast(l.w * l.h));
    copySlice(s, l, fz >> 8, out, null);
    if (s.mag_linear and fz & 255 != 0) copySlice(s, l, (fz >> 8) + 1, out, @intCast(fz & 255));
    return .{ .w = l.w, .h = l.h, .texels = out };
}

// part: mixed with what is there
fn copySlice(s: *const Sampler, l: *const Level, z: i32, out: []u32, part: ?u32) void {
    const at = wrapped(z, l.d, s.address_w);
    for (out, 0..) |*o, i| {
        const v = if (at) |k| l.texels[@as(usize, @intCast(k)) * out.len + i] else s.border;
        o.* = if (part) |f| mix(o.*, v, f) else v;
    }
}

fn readSlice(s: *const Sampler, l: *const Level, u: f32, v: f32, z: i32, linear: bool) u32 {
    const i: usize = @intCast(wrapped(z, l.d, s.address_w) orelse return s.border);
    const n: usize = @intCast(l.w * l.h);
    return readLevel(s, &.{ .w = l.w, .h = l.h, .texels = l.texels[i * n ..][0..n] }, u, v, linear);
}

// Cube face a direction points at, and u, v on it
fn onCube(x: f32, y: f32, z: f32) struct { face: usize, u: f32, v: f32 } {
    const ax = @abs(x);
    const ay = @abs(y);
    const az = @abs(z);
    var face: usize = undefined;
    var m: f32 = undefined;
    var s: f32 = undefined;
    var q: f32 = undefined;
    if (ax >= ay and ax >= az) {
        face = if (x >= 0) 0 else 1;
        m = ax;
        s = if (x >= 0) -z else z;
        q = -y;
    } else if (ay >= az) {
        face = if (y >= 0) 2 else 3;
        m = ay;
        s = x;
        q = if (y >= 0) z else -z;
    } else {
        face = if (z >= 0) 4 else 5;
        m = az;
        s = if (z >= 0) x else -x;
        q = -y;
    }
    if (m == 0) m = 1;
    return .{ .face = face, .u = (s / m + 1) / 2, .v = (q / m + 1) / 2 };
}

// Eight texels; lod: level number (0 or less: magnified)
pub fn sample(s: *const Sampler, u: F, v: F, w: F, lod: f32, mask: B) U {
    const tex = s.tex;
    var out: [N]u32 = @splat(0);
    const top = tex.levels - 1;
    const base = @min(s.max_level, top);
    const want = std.math.clamp(lod + s.bias, @as(f32, @floatFromInt(base)), @as(f32, @floatFromInt(top)));
    const linear = if (lod + s.bias > 0) s.min_linear else s.mag_linear;
    var level: usize = base;
    var between: u32 = 0;
    switch (s.mip) {
        .none => {},
        .point => level = @intFromFloat(@round(want)),
        .linear => {
            level = @intFromFloat(@floor(want));
            between = @intFromFloat((want - @floor(want)) * 256);
            if (level >= top) between = 0;
        },
    }
    const us: [N]f32 = u;
    const vs: [N]f32 = v;
    const ws: [N]f32 = w;
    const on: [N]bool = mask;
    for (0..N) |i| {
        if (!on[i]) continue;
        var face: usize = 0;
        var x = us[i];
        var y = vs[i];
        if (tex.cube) {
            const c = onCube(x, y, ws[i]);
            face = c.face;
            x = c.u;
            y = c.v;
        }
        const f = &tex.faces[face];
        if (tex.volume) {
            out[i] = readVolume(s, &f[level], x, y, ws[i], linear);
            if (between > 0) out[i] = mix(out[i], readVolume(s, &f[level + 1], x, y, ws[i], linear), between);
            continue;
        }
        out[i] = readLevel(s, &f[level], x, y, linear);
        if (between > 0) out[i] = mix(out[i], readLevel(s, &f[level + 1], x, y, linear), between);
    }
    return out;
}
