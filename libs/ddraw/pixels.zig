// PIXELS: formats (8 bpp through a palette, 16, 24, 32 by masks),
// pixels to and from 0x00RRGGBB, fills and blits (stretched,
// mirrored, colour-keyed) between pictures in memory.
const std = @import("std");
const core = @import("../ddraw.zig");
const d = core.d;
const RECT = core.RECT;

pub const DDPF_ALPHAPIXELS = 0x1;
pub const DDPF_FOURCC = 0x4;
pub const DDPF_PALETTEINDEXED4 = 0x8;
pub const DDPF_PALETTEINDEXEDTO8 = 0x10;
pub const DDPF_PALETTEINDEXED8 = 0x20;
pub const DDPF_RGB = 0x40;
pub const DDPF_YUV = 0x200;
pub const DDPF_ZBUFFER = 0x400;
pub const DDPF_PALETTEINDEXED1 = 0x800;
pub const DDPF_PALETTEINDEXED2 = 0x1000;

pub const Format = struct {
    bpp: u8,
    r: u32 = 0,
    g: u32 = 0,
    b: u32 = 0,
    alpha: u32 = 0,
    zbuffer: bool = false,

    pub fn bytes(f: Format) usize {
        return f.bpp / 8;
    }

    pub fn same(f: Format, o: Format) bool {
        return f.bpp == o.bpp and f.r == o.r and f.g == o.g and f.b == o.b;
    }

    pub fn paletted(f: Format) bool {
        return f.bpp == 8 and !f.zbuffer;
    }
};

// A display mode's (16: 5-6-5, 32: x8-8-8-8)
pub fn ofDepth(bpp: u32) ?Format {
    return switch (bpp) {
        8 => .{ .bpp = 8 },
        15 => .{ .bpp = 16, .r = 0x7C00, .g = 0x03E0, .b = 0x001F },
        16 => .{ .bpp = 16, .r = 0xF800, .g = 0x07E0, .b = 0x001F },
        24 => .{ .bpp = 24, .r = 0xFF0000, .g = 0xFF00, .b = 0xFF },
        32 => .{ .bpp = 32, .r = 0xFF0000, .g = 0xFF00, .b = 0xFF },
        else => null,
    };
}

pub fn fromPf(pf: *align(1) const d.DDPIXELFORMAT) ?Format {
    if (pf.dwFlags & (DDPF_FOURCC | DDPF_YUV | DDPF_PALETTEINDEXED1 | DDPF_PALETTEINDEXED2 | DDPF_PALETTEINDEXED4 | DDPF_PALETTEINDEXEDTO8) != 0) return null;
    const bpp = pf.dwRGBBitCount;
    if (bpp != 8 and bpp != 16 and bpp != 24 and bpp != 32) return null;
    if (pf.dwFlags & DDPF_ZBUFFER != 0) return .{ .bpp = @intCast(bpp), .zbuffer = true };
    if (pf.dwFlags & DDPF_PALETTEINDEXED8 != 0) return if (bpp == 8) .{ .bpp = 8 } else null;
    if (pf.dwFlags & DDPF_RGB == 0 or bpp == 8) return null;
    var f: Format = .{ .bpp = @intCast(bpp), .r = pf.dwRBitMask, .g = pf.dwGBitMask, .b = pf.dwBBitMask };
    if (pf.dwFlags & DDPF_ALPHAPIXELS != 0) f.alpha = pf.dwRGBAlphaBitMask;
    if (f.r == 0 and f.g == 0 and f.b == 0) f = ofDepth(bpp).?;
    return f;
}

pub fn toPf(f: Format) d.DDPIXELFORMAT {
    if (f.zbuffer) return .{ .dwFlags = DDPF_ZBUFFER, .dwRGBBitCount = f.bpp, .dwBBitMask = if (f.bpp == 32) 0xFFFFFFFF else (@as(u32, 1) << @intCast(f.bpp)) - 1 };
    if (f.bpp == 8) return .{ .dwFlags = DDPF_PALETTEINDEXED8 | DDPF_RGB, .dwRGBBitCount = 8 };
    return .{
        .dwFlags = DDPF_RGB | @as(u32, if (f.alpha != 0) DDPF_ALPHAPIXELS else 0),
        .dwRGBBitCount = f.bpp,
        .dwRBitMask = f.r,
        .dwGBitMask = f.g,
        .dwBBitMask = f.b,
        .dwRGBAlphaBitMask = f.alpha,
    };
}

// ONE PIXEL

pub inline fn load(p: [*]const u8, n: usize) u32 {
    return switch (n) {
        1 => p[0],
        2 => std.mem.readInt(u16, p[0..2], .little),
        3 => @as(u32, p[0]) | @as(u32, p[1]) << 8 | @as(u32, p[2]) << 16,
        else => std.mem.readInt(u32, p[0..4], .little),
    };
}

pub inline fn store(p: [*]u8, n: usize, v: u32) void {
    switch (n) {
        1 => p[0] = @truncate(v),
        2 => std.mem.writeInt(u16, p[0..2], @truncate(v), .little),
        3 => {
            p[0] = @truncate(v);
            p[1] = @truncate(v >> 8);
            p[2] = @truncate(v >> 16);
        },
        else => std.mem.writeInt(u32, p[0..4], v, .little),
    }
}

// The bits a mask picks, as 8 bits
fn channel(v: u32, mask: u32) u32 {
    if (mask == 0) return 0;
    const shift: u5 = @intCast(@ctz(mask));
    const width: u5 = @intCast(@min(31, @popCount(mask)));
    const raw = (v & mask) >> shift;
    if (width >= 8) return raw >> (width - 8);
    return (raw << (8 - width)) | (raw >> (2 * width -| 8));
}

// 8 bits into a mask
fn into(c: u32, mask: u32) u32 {
    if (mask == 0) return 0;
    const shift: u5 = @intCast(@ctz(mask));
    const width: u5 = @intCast(@min(31, @popCount(mask)));
    const v = if (width >= 8) c << (width - 8) else c >> (8 - width);
    return (v << shift) & mask;
}

// A pixel as 0x00RRGGBB (8 bpp: through lut, the palette's)
pub inline fn toRgb(f: Format, lut: *const [256]u32, v: u32) u32 {
    if (f.bpp == 8) return lut[v & 0xFF];
    if (f.bpp == 32 and f.r == 0xFF0000 and f.g == 0xFF00 and f.b == 0xFF) return v & 0xFFFFFF;
    return channel(v, f.r) << 16 | channel(v, f.g) << 8 | channel(v, f.b);
}

pub fn fromRgb(f: Format, lut: *const [256]u32, c: u32) u32 {
    if (f.bpp == 8) return nearest(lut, c);
    return into(c >> 16 & 0xFF, f.r) | into(c >> 8 & 0xFF, f.g) | into(c & 0xFF, f.b) | f.alpha;
}

// The palette's index nearest to a colour
pub fn nearest(lut: *const [256]u32, c: u32) u32 {
    const r: i32 = @intCast(c >> 16 & 0xFF);
    const g: i32 = @intCast(c >> 8 & 0xFF);
    const b: i32 = @intCast(c & 0xFF);
    var best: u32 = 0;
    var best_d: i32 = std.math.maxInt(i32);
    for (lut, 0..) |x, i| {
        const dr = r - @as(i32, @intCast(x >> 16 & 0xFF));
        const dg = g - @as(i32, @intCast(x >> 8 & 0xFF));
        const db = b - @as(i32, @intCast(x & 0xFF));
        const dist = dr * dr + dg * dg + db * db;
        if (dist < best_d) {
            best_d = dist;
            best = @intCast(i);
            if (dist == 0) break;
        }
    }
    return best;
}

// PICTURES: a surface's memory as blits see it

pub const View = struct {
    mem: [*]u8,
    pitch: usize,
    w: i32,
    h: i32,
    f: Format,
    lut: *const [256]u32,

    pub fn at(v: View, x: i32, y: i32) [*]u8 {
        return v.mem + @as(usize, @intCast(y)) * v.pitch + @as(usize, @intCast(x)) * v.f.bytes();
    }

    pub fn bounds(v: View) RECT {
        return .{ .right = v.w, .bottom = v.h };
    }
};

pub fn fill(v: View, r: RECT, value: u32) void {
    const n = v.f.bytes();
    const wd: usize = @intCast(r.width());
    var y = r.top;
    while (y < r.bottom) : (y += 1) {
        const p = v.at(r.left, y);
        switch (n) {
            1 => @memset(p[0..wd], @truncate(value)),
            4 => if (@intFromPtr(p) % 4 == 0) {
                const q: [*]u32 = @ptrCast(@alignCast(p));
                @memset(q[0..wd], value);
            } else for (0..wd) |i| store(p + i * 4, 4, value),
            else => for (0..wd) |i| store(p + i * n, n, value),
        }
    }
}

pub const Key = struct { low: u32, high: u32 };

pub const Blit = struct {
    // the whole destination rectangle (before clipping) and source:
    dst_full: RECT,
    src: RECT,
    mirror_x: bool = false,
    mirror_y: bool = false,
    key_src: ?Key = null,
    key_dst: ?Key = null,
};

fn keyed(k: ?Key, v: u32) bool {
    const x = k orelse return false;
    return v >= x.low and v <= x.high;
}

// Part clip of b.dst_full from src to dst
pub fn blit(dst: View, clip: RECT, src: View, b: Blit) void {
    const dw = b.dst_full.width();
    const dh = b.dst_full.height();
    const sw = b.src.width();
    const sh = b.src.height();
    if (dw <= 0 or dh <= 0 or sw <= 0 or sh <= 0 or clip.isEmpty()) return;
    const n = dst.f.bytes();
    const m = src.f.bytes();
    const convert = !dst.f.same(src.f);
    const plain = dw == sw and dh == sh and !b.mirror_x and !b.mirror_y and b.key_src == null and b.key_dst == null and !convert;
    if (plain) {
        const bytes: usize = @as(usize, @intCast(clip.width())) * n;
        const ox = b.src.left - b.dst_full.left;
        const oy = b.src.top - b.dst_full.top;
        // rows upwards when the same picture's source is below:
        const up = dst.mem == src.mem and oy < 0;
        var i: i32 = 0;
        while (i < clip.height()) : (i += 1) {
            const y = if (up) clip.bottom - 1 - i else clip.top + i;
            const from = src.at(clip.left + ox, y + oy);
            const to = dst.at(clip.left, y);
            if (dst.mem != src.mem) {
                @memcpy(to[0..bytes], from[0..bytes]);
            } else if (@intFromPtr(to) > @intFromPtr(from)) {
                std.mem.copyBackwards(u8, to[0..bytes], from[0..bytes]);
            } else std.mem.copyForwards(u8, to[0..bytes], from[0..bytes]);
        }
        return;
    }
    var y = clip.top;
    while (y < clip.bottom) : (y += 1) {
        const ty: i64 = y - b.dst_full.top;
        var sy: i32 = @intCast(@divTrunc(ty * sh, dh));
        sy = if (b.mirror_y) b.src.bottom - 1 - sy else b.src.top + sy;
        const row = dst.at(0, y);
        const srow = src.at(0, sy);
        var x = clip.left;
        while (x < clip.right) : (x += 1) {
            const tx: i64 = x - b.dst_full.left;
            var sx: i32 = @intCast(@divTrunc(tx * sw, dw));
            sx = if (b.mirror_x) b.src.right - 1 - sx else b.src.left + sx;
            const v = load(srow + @as(usize, @intCast(sx)) * m, m);
            if (keyed(b.key_src, v)) continue;
            const to = row + @as(usize, @intCast(x)) * n;
            if (b.key_dst != null and !keyed(b.key_dst, load(to, n))) continue;
            store(to, n, if (convert) fromRgb(dst.f, dst.lut, toRgb(src.f, src.lut, v)) else v);
        }
    }
}
