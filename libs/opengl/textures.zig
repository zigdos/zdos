// TEXTURE OBJECTS, and pixel formats to and from 0xAARRGGBB
const std = @import("std");
const dev = @import("../d3d/device.zig");
const tx = dev.tx;
const t = dev.t;

pub const Base = enum { alpha, luminance, luminance_alpha, intensity, rgb, rgba };

pub fn baseOf(internal: u32) ?Base {
    return switch (internal) {
        0x1906, 0x803B...0x803E, 0x84E9 => .alpha,
        1, 0x1909, 0x803F...0x8042, 0x84EA => .luminance,
        2, 0x190A, 0x8043...0x8048, 0x84EB => .luminance_alpha,
        0x8049...0x804D, 0x84EC => .intensity,
        3, 0x1907, 0x2A10, 0x804F...0x8054, 0x84ED, 0x83F0, 0x80E0 => .rgb,
        4, 0x1908, 0x8055...0x805B, 0x84EE, 0x83F1...0x83F3, 0x80E1 => .rgba,
        else => null,
    };
}

pub const Object = struct {
    cube: bool = false,
    volume: bool = false,
    made: bool = false, // bound once
    tex: tx.Texture = .{},
    base: Base = .rgba,
    internal: [tx.max_levels]u32 = @splat(4),
    has: [6]u32 = @splat(0), // levels given, a bit each
    min: u32 = 0x2702,
    mag: u32 = 0x2601,
    wrap: [3]u32 = @splat(0x2901),
    border: [4]f32 = @splat(0),
    min_lod: f32 = -1000,
    max_lod: f32 = 1000,
    base_level: u32 = 0,
    max_level: u32 = 1000,
    bias: f32 = 0,
    aniso: f32 = 1,
    priority: f32 = 1,
    generate: bool = false,
    stale: bool = true, // levels to count again
    ready: bool = false,

    pub fn free(o: *Object, a: std.mem.Allocator) void {
        for (0..6) |f| for (0..tx.max_levels) |i| o.drop(a, f, i);
        o.tex.levels = 0;
    }

    fn drop(o: *Object, a: std.mem.Allocator, face: usize, level: usize) void {
        const bit = @as(u32, 1) << @intCast(level);
        if (o.has[face] & bit == 0) return;
        a.free(o.tex.faces[face][level].texels);
        o.has[face] &= ~bit;
        o.stale = true;
    }

    pub fn levelOf(o: *Object, face: usize, level: u32) ?*tx.Level {
        if (level >= tx.max_levels or o.has[face] >> @intCast(level) & 1 == 0) return null;
        return &o.tex.faces[face][level];
    }

    // The object takes over the texels
    pub fn give(o: *Object, a: std.mem.Allocator, face: usize, level: u32, internal: u32, size: [3]i32, texels: []u32) void {
        o.drop(a, face, level);
        if (level == 0) o.base = baseOf(internal) orelse .rgba;
        o.internal[level] = internal;
        o.tex.faces[face][level] = .{ .w = size[0], .h = size[1], .d = size[2], .texels = texels };
        o.has[face] |= @as(u32, 1) << @intCast(level);
        o.stale = true;
        if (level == 0 and o.generate) o.mipmaps(a, face);
    }

    pub fn mipmaps(o: *Object, a: std.mem.Allocator, face: usize) void {
        var i: u32 = 0;
        while (i + 1 < tx.max_levels) : (i += 1) {
            const l = o.levelOf(face, i) orelse return;
            if (l.w <= 1 and l.h <= 1 and l.d <= 1) return;
            const next = (if (o.volume) tx.halveVolume(a, l.*) else tx.halve(a, l.*)) catch return;
            o.drop(a, face, i + 1);
            o.internal[i + 1] = o.internal[i];
            o.tex.faces[face][i + 1] = next;
            o.has[face] |= @as(u32, 2) << @intCast(i);
        }
    }

    pub fn mipmapped(o: *const Object) bool {
        return o.min >= 0x2700;
    }

    // Counts the levels that fit together; false: incomplete, so
    // the unit is off
    pub fn complete(o: *Object) bool {
        if (!o.stale) return o.ready;
        o.stale = false;
        o.ready = false;
        o.tex.levels = 0;
        o.tex.serial = tx.newSerial();
        o.tex.cube = o.cube;
        o.tex.volume = o.volume;
        const first = o.levelOf(0, 0) orelse return false;
        var w = first.w;
        var h = first.h;
        var d = first.d;
        const faces: usize = if (o.cube) 6 else 1;
        for (0..faces) |f| {
            const l = o.levelOf(f, 0) orelse return false;
            if (l.w != w or l.h != h or w < 1 or h < 1) return false;
        }
        var n: u32 = 1;
        const top = @min(o.max_level, tx.max_levels - 1);
        count: while (n <= top and (w > 1 or h > 1 or d > 1)) : (n += 1) {
            w = @max(1, @divTrunc(w, 2));
            h = @max(1, @divTrunc(h, 2));
            d = @max(1, @divTrunc(d, 2));
            for (0..faces) |f| {
                const l = o.levelOf(f, n) orelse break :count;
                if (l.w != w or l.h != h or l.d != d) break :count;
            }
        }
        if (o.mipmapped() and n <= top and (w > 1 or h > 1 or d > 1)) return false;
        o.tex.levels = n;
        o.ready = true;
        return true;
    }

    pub fn sampler(o: *const Object, bias: f32) tx.Sampler {
        const A = t.ADDRESS;
        const c = o.border;
        var s: tx.Sampler = .{
            .tex = &o.tex,
            .mag_linear = o.mag == 0x2601,
            .min_linear = o.min & 1 != 0,
            .mip = if (!o.mipmapped()) .none else if (o.min >= 0x2702) .linear else .point,
            .bias = o.bias + bias,
            .max_level = @max(o.base_level, @as(u32, @intFromFloat(std.math.clamp(o.min_lod, 0, 32)))),
            .border = pack(.{ c[0], c[1], c[2], c[3] }),
        };
        for ([_]*u32{ &s.address[0], &s.address[1], &s.address_w }, o.wrap) |x, v| x.* = switch (v) {
            0x2900, 0x812F => A.clamp,
            0x812D => A.border,
            0x8370 => A.mirror,
            else => A.wrap,
        };
        if (o.cube) s.address = .{ A.clamp, A.clamp };
        return s;
    }
};

pub fn pack(c: [4]f32) u32 {
    var r: u32 = 0;
    for (c, [_]u5{ 16, 8, 0, 24 }) |v, s| r |= @as(u32, @intFromFloat(std.math.clamp(v, 0, 1) * 255 + 0.5)) << s;
    return r;
}

// PIXELS IN THE PROGRAM'S MEMORY

pub const Store = struct { align_: u32 = 4, row: u32 = 0, skip_rows: u32 = 0, skip_pixels: u32 = 0, rows: u32 = 0, skip_slices: u32 = 0, swap: bool = false, lsb: bool = false };

pub fn components(format: u32) usize {
    return switch (format) {
        0x1900, 0x1901, 0x1902, 0x1903...0x1906, 0x1909 => 1,
        0x190A => 2,
        0x1907, 0x80E0 => 3,
        0x1908, 0x80E1, 0x8000 => 4,
        else => 0,
    };
}

const Packed = struct { bytes: usize, masks: [4]u32 }; // of components 1 to 4

fn packedType(kind: u32) ?Packed {
    return switch (kind) {
        0x8032 => .{ .bytes = 1, .masks = .{ 0xE0, 0x1C, 0x03, 0 } },
        0x8362 => .{ .bytes = 1, .masks = .{ 0x07, 0x38, 0xC0, 0 } },
        0x8363 => .{ .bytes = 2, .masks = .{ 0xF800, 0x07E0, 0x001F, 0 } },
        0x8364 => .{ .bytes = 2, .masks = .{ 0x001F, 0x07E0, 0xF800, 0 } },
        0x8033 => .{ .bytes = 2, .masks = .{ 0xF000, 0x0F00, 0x00F0, 0x000F } },
        0x8365 => .{ .bytes = 2, .masks = .{ 0x000F, 0x00F0, 0x0F00, 0xF000 } },
        0x8034 => .{ .bytes = 2, .masks = .{ 0xF800, 0x07C0, 0x003E, 0x0001 } },
        0x8366 => .{ .bytes = 2, .masks = .{ 0x001F, 0x03E0, 0x7C00, 0x8000 } },
        0x8035 => .{ .bytes = 4, .masks = .{ 0xFF000000, 0xFF0000, 0xFF00, 0xFF } },
        0x8367 => .{ .bytes = 4, .masks = .{ 0xFF, 0xFF00, 0xFF0000, 0xFF000000 } },
        0x8036 => .{ .bytes = 4, .masks = .{ 0xFFC00000, 0x3FF000, 0xFFC, 0x3 } },
        0x8368 => .{ .bytes = 4, .masks = .{ 0x3FF, 0xFFC00, 0x3FF00000, 0xC0000000 } },
        else => null,
    };
}

pub fn typeBytes(kind: u32) usize {
    return switch (kind) {
        0x1400, 0x1401 => 1,
        0x1402, 0x1403 => 2,
        0x1404, 0x1405, 0x1406 => 4,
        else => 0,
    };
}

pub fn pixelBytes(format: u32, kind: u32) usize {
    if (packedType(kind)) |p| return p.bytes;
    return components(format) * typeBytes(kind);
}

pub fn pitchOf(s: *const Store, w: usize, bytes: usize) usize {
    const n = (if (s.row > 0) s.row else w) * bytes;
    return std.mem.alignForward(usize, n, s.align_);
}

pub fn number(p: [*]const u8, kind: u32) f32 {
    return switch (kind) {
        0x1400 => @max(-1, @as(f32, @floatFromInt(@as(i8, @bitCast(p[0])))) / 127),
        0x1401 => @as(f32, @floatFromInt(p[0])) / 255,
        0x1402 => @max(-1, @as(f32, @floatFromInt(std.mem.readInt(i16, p[0..2], .little))) / 32767),
        0x1403 => @as(f32, @floatFromInt(std.mem.readInt(u16, p[0..2], .little))) / 65535,
        0x1404 => @max(-1, @as(f32, @floatFromInt(std.mem.readInt(i32, p[0..4], .little))) / 2147483647),
        0x1405 => @as(f32, @floatFromInt(std.mem.readInt(u32, p[0..4], .little))) / 4294967295,
        0x1406 => @bitCast(std.mem.readInt(u32, p[0..4], .little)),
        else => 0,
    };
}

// Components as the format orders them to r, g, b, a
fn colorOf(format: u32, v: [4]f32) [4]f32 {
    return switch (format) {
        0x1903 => .{ v[0], 0, 0, 1 },
        0x1904 => .{ 0, v[0], 0, 1 },
        0x1905 => .{ 0, 0, v[0], 1 },
        0x1906 => .{ 0, 0, 0, v[0] },
        0x1909 => .{ v[0], v[0], v[0], 1 },
        0x190A => .{ v[0], v[0], v[0], v[1] },
        0x1907 => .{ v[0], v[1], v[2], 1 },
        0x80E0 => .{ v[2], v[1], v[0], 1 },
        0x80E1 => .{ v[2], v[1], v[0], v[3] },
        0x8000 => .{ v[3], v[2], v[1], v[0] },
        else => v,
    };
}

pub fn unpack(out: []u32, w: usize, h: usize, format: u32, kind: u32, data: [*]const u8, s: *const Store) void {
    const n = pixelBytes(format, kind);
    const pitch = pitchOf(s, w, n);
    const from = data + s.skip_rows * pitch + s.skip_pixels * n;
    const bytes = kind == 0x1401 or (kind == 0x8367 and (format == 0x1908 or format == 0x80E1));
    const packed_ = packedType(kind);
    const count = components(format);
    const size = typeBytes(kind);
    for (0..h) |y| {
        const row = from + y * pitch;
        const o = out[y * w ..][0..w];
        if (bytes) switch (format) {
            0x1907 => {
                for (o, 0..) |*q, x| q.* = 0xFF000000 | @as(u32, row[x * 3]) << 16 | @as(u32, row[x * 3 + 1]) << 8 | row[x * 3 + 2];
                continue;
            },
            0x1908 => {
                for (o, 0..) |*q, x| {
                    const v = std.mem.readInt(u32, row[x * 4 ..][0..4], .little);
                    q.* = (v & 0xFF00FF00) | (v & 0xFF) << 16 | (v >> 16 & 0xFF);
                }
                continue;
            },
            0x80E1 => {
                @memcpy(std.mem.sliceAsBytes(o), row[0 .. w * 4]);
                continue;
            },
            else => {},
        };
        for (o, 0..) |*q, x| {
            const p = row + x * n;
            var v: [4]f32 = .{ 0, 0, 0, 1 };
            if (packed_) |k| {
                const word = tx.load(p, k.bytes);
                for (&v, k.masks) |*c, m| if (m != 0) {
                    c.* = @as(f32, @floatFromInt((word & m) >> @intCast(@ctz(m)))) / @as(f32, @floatFromInt(m >> @intCast(@ctz(m))));
                };
            } else for (v[0..count], 0..) |*c, i| c.* = number(p + i * size, kind);
            q.* = pack(colorOf(format, v));
        }
    }
}

// Only what the base format of the texture keeps
pub fn reduce(texels: []u32, base: Base) void {
    switch (base) {
        .rgba => {},
        .rgb => for (texels) |*q| {
            q.* |= 0xFF000000;
        },
        .alpha => for (texels) |*q| {
            q.* &= 0xFF000000;
        },
        .luminance => for (texels) |*q| {
            q.* = 0xFF000000 | (q.* >> 16 & 0xFF) * 0x10101;
        },
        .luminance_alpha => for (texels) |*q| {
            q.* = q.* & 0xFF000000 | (q.* >> 16 & 0xFF) * 0x10101;
        },
        .intensity => for (texels) |*q| {
            q.* = (q.* >> 16 & 0xFF) * 0x1010101;
        },
    }
}

fn put(p: [*]u8, kind: u32, v: f32) void {
    const c: f64 = std.math.clamp(v, 0, 1);
    switch (kind) {
        0x1400 => p[0] = @intFromFloat(c * 127 + 0.5),
        0x1401 => p[0] = @intFromFloat(c * 255 + 0.5),
        0x1402 => std.mem.writeInt(u16, p[0..2], @intFromFloat(c * 32767 + 0.5), .little),
        0x1403 => std.mem.writeInt(u16, p[0..2], @intFromFloat(c * 65535 + 0.5), .little),
        0x1404 => std.mem.writeInt(u32, p[0..4], @intFromFloat(c * 2147483647), .little),
        0x1405 => std.mem.writeInt(u32, p[0..4], @intFromFloat(c * 4294967295), .little),
        0x1406 => std.mem.writeInt(u32, p[0..4], @bitCast(v), .little),
        else => {},
    }
}

// One row of texels to program memory
pub fn packRow(row: []const u32, format: u32, kind: u32, out: [*]u8) void {
    const n = pixelBytes(format, kind);
    const count = components(format);
    const size = typeBytes(kind);
    for (row, 0..) |q, x| {
        const c = t.color(q);
        const v: [4]f32 = switch (format) {
            0x1904 => .{ c[1], 0, 0, 0 },
            0x1905 => .{ c[2], 0, 0, 0 },
            0x1906 => .{ c[3], 0, 0, 0 },
            0x1909 => .{ @min(1, c[0] + c[1] + c[2]), 0, 0, 0 },
            0x190A => .{ @min(1, c[0] + c[1] + c[2]), c[3], 0, 0 },
            0x80E0, 0x80E1 => .{ c[2], c[1], c[0], c[3] },
            0x8000 => .{ c[3], c[2], c[1], c[0] },
            else => c,
        };
        const p = out + x * n;
        if (packedType(kind)) |k| {
            var word: u32 = 0;
            for (v, k.masks) |f, m| if (m != 0) {
                const top: f64 = @floatFromInt(m >> @intCast(@ctz(m)));
                word |= @as(u32, @intFromFloat(@as(f64, f) * top + 0.5)) << @intCast(@ctz(m));
            };
            for (0..k.bytes) |i| p[i] = @truncate(word >> @intCast(i * 8));
        } else for (0..count) |i| put(p + i * size, kind, v[i]);
    }
}
