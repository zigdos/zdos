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
pub const DDPF_ALPHA = 0x2;
pub const DDPF_STENCILBUFFER = 0x4000;
pub const DDPF_LUMINANCE = 0x20000;
pub const DDPF_BUMPLUMINANCE = 0x40000;
pub const DDPF_BUMPDUDV = 0x80000;

// Texture kinds: RGB, luminance (in all three masks), alpha only,
// bump (du, dv, luminance), DXT blocks
pub const Kind = enum(u8) { rgb, luminance, alpha, bump, dxt };

pub const Format = struct {
    bpp: u8,
    r: u32 = 0,
    g: u32 = 0,
    b: u32 = 0,
    alpha: u32 = 0,
    zbuffer: bool = false,
    kind: Kind = .rgb,
    dxt: u8 = 0, // 1 to 5
    stencil: bool = false, // upper 8 of 32 bits
    z_mask: u32 = 0,

    // Row size and count; a compressed row is 4x4 blocks
    pub fn pitchOf(f: Format, wd: usize) usize {
        if (f.kind == .dxt) return @max(1, (wd + 3) / 4) * @as(usize, if (f.dxt == 1) 8 else 16);
        // rows of whole 8 bytes:
        return (wd * f.bytes() + 7) & ~@as(usize, 7);
    }

    pub fn rowsOf(f: Format, ht: usize) usize {
        return if (f.kind == .dxt) @max(1, (ht + 3) / 4) else ht;
    }

    pub fn bytes(f: Format) usize {
        return f.bpp / 8;
    }

    pub fn same(f: Format, o: Format) bool {
        return f.bpp == o.bpp and f.r == o.r and f.g == o.g and f.b == o.b and f.kind == o.kind and f.dxt == o.dxt and f.zbuffer == o.zbuffer;
    }

    pub fn paletted(f: Format) bool {
        return f.bpp == 8 and !f.zbuffer and f.kind == .rgb;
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

fn fourCc(n: u8) u32 {
    return std.mem.readInt(u32, &.{ 'D', 'X', 'T', '0' + n }, .little);
}

pub const compressed = [5]u32{ fourCc(1), fourCc(2), fourCc(3), fourCc(4), fourCc(5) };

pub fn depth(bits: u32, mask: u32, stencil: bool) ?Format {
    if (bits == 16) return if (stencil) null else .{ .bpp = 16, .zbuffer = true, .z_mask = 0xFFFF };
    if (bits != 24 and bits != 32) return null;
    // 24-bit depth, a partial mask, or stencil: 24 of 32 bits:
    const top: u32 = if (stencil or bits == 24 or (mask != 0 and mask != 0xFFFFFFFF)) 0xFFFFFF else 0xFFFFFFFF;
    return .{ .bpp = 32, .zbuffer = true, .stencil = stencil, .z_mask = top };
}

pub fn fromPf(pf: *align(1) const d.DDPIXELFORMAT) ?Format {
    const flags = pf.dwFlags;
    if (flags & DDPF_FOURCC != 0) {
        for (compressed, 1..) |c, n| if (c == pf.dwFourCC) return .{ .bpp = if (n == 1) 4 else 8, .kind = .dxt, .dxt = @intCast(n), .alpha = 1 };
        return null;
    }
    if (flags & (DDPF_YUV | DDPF_PALETTEINDEXED1 | DDPF_PALETTEINDEXED2 | DDPF_PALETTEINDEXED4 | DDPF_PALETTEINDEXEDTO8) != 0) return null;
    const bpp = pf.dwRGBBitCount;
    // dwRBitMask is dwStencilBitDepth, dwGBitMask dwZBitMask:
    if (flags & DDPF_ZBUFFER != 0) return depth(bpp, pf.dwGBitMask, flags & DDPF_STENCILBUFFER != 0 and pf.dwRBitMask != 0);
    if (bpp != 8 and bpp != 16 and bpp != 24 and bpp != 32) return null;
    if (flags & DDPF_PALETTEINDEXED8 != 0) return if (bpp == 8) .{ .bpp = 8 } else null;
    const alpha = if (flags & DDPF_ALPHAPIXELS != 0) pf.dwRGBAlphaBitMask else 0;
    if (flags & DDPF_ALPHA != 0) return if (bpp == 8) .{ .bpp = 8, .kind = .alpha, .alpha = 0xFF } else null;
    if (flags & DDPF_LUMINANCE != 0) {
        const m = pf.dwRBitMask;
        return if (m == 0) null else .{ .bpp = @intCast(bpp), .kind = .luminance, .r = m, .g = m, .b = m, .alpha = alpha };
    }
    if (flags & DDPF_BUMPDUDV != 0) return .{ .bpp = @intCast(bpp), .kind = .bump, .r = pf.dwRBitMask, .g = pf.dwGBitMask, .b = if (flags & DDPF_BUMPLUMINANCE != 0) pf.dwBBitMask else 0 };
    if (flags & DDPF_RGB == 0 or bpp == 8) return null;
    var f: Format = .{ .bpp = @intCast(bpp), .r = pf.dwRBitMask, .g = pf.dwGBitMask, .b = pf.dwBBitMask, .alpha = alpha };
    if (f.r == 0 and f.g == 0 and f.b == 0) f = ofDepth(bpp).?;
    return f;
}

pub fn toPf(f: Format) d.DDPIXELFORMAT {
    if (f.zbuffer) return .{
        .dwFlags = DDPF_ZBUFFER | @as(u32, if (f.stencil) DDPF_STENCILBUFFER else 0),
        .dwRGBBitCount = f.bpp,
        .dwRBitMask = if (f.stencil) 8 else 0,
        .dwGBitMask = f.z_mask,
        .dwBBitMask = if (f.stencil) 0xFF000000 else 0,
    };
    if (f.kind == .dxt) return .{ .dwFlags = DDPF_FOURCC, .dwFourCC = compressed[f.dxt - 1] };
    if (f.paletted()) return .{ .dwFlags = DDPF_PALETTEINDEXED8 | DDPF_RGB, .dwRGBBitCount = 8 };
    var o: d.DDPIXELFORMAT = .{ .dwRGBBitCount = f.bpp, .dwRBitMask = f.r, .dwGBitMask = f.g, .dwBBitMask = f.b, .dwRGBAlphaBitMask = f.alpha };
    const with: u32 = if (f.alpha != 0) DDPF_ALPHAPIXELS else 0;
    switch (f.kind) {
        .alpha => o.dwFlags = DDPF_ALPHA,
        .luminance => {
            o.dwFlags = DDPF_LUMINANCE | with;
            o.dwGBitMask = 0;
            o.dwBBitMask = 0;
        },
        .bump => o.dwFlags = DDPF_BUMPDUDV | @as(u32, if (f.b != 0) DDPF_BUMPLUMINANCE else 0),
        else => o.dwFlags = DDPF_RGB | with,
    }
    return o;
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
    if (f.paletted()) return lut[v & 0xFF];
    if (f.bpp == 32 and f.r == 0xFF0000 and f.g == 0xFF00 and f.b == 0xFF) return v & 0xFFFFFF;
    return channel(v, f.r) << 16 | channel(v, f.g) << 8 | channel(v, f.b);
}

pub fn fromRgb(f: Format, lut: *const [256]u32, c: u32) u32 {
    if (f.paletted()) return nearest(lut, c);
    if (f.kind == .luminance) return into(((c >> 16 & 0xFF) * 77 + (c >> 8 & 0xFF) * 150 + (c & 0xFF) * 29) >> 8, f.r) | f.alpha;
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
