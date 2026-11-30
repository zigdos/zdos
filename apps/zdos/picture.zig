// PICTURES for backgrounds: a BMP, PNG or JPEG file read, and drawn
// at a size filled, stretched, tiled or centred over a colour.
const std = @import("std");
const zdos = @import("zdos.zig");
const gdi = @import("gdi/gdi.zig");
const zpng = @import("../vendor/zpng/src/zpng.zig");
const jpeg = @import("../vendor/zjpeg/src/root.zig");

const Rect = gdi.Rect;
const Surface = gdi.Surface;
const a = zdos.allocator;
const max_bytes = 64 * 1024 * 1024;
const max_pixels = 16 * 1024 * 1024;

pub const Fit = enum { fill, stretch, tile, center };

// src as a w x h desktop shows it; k: the desktop's scale (a
// preview's below 1, for tiles and the centred picture)
pub fn render(src_in: *const Surface, fit: Fit, w: i32, h: i32, back: u32, k: f32) ?Surface {
    // a PNG's see-through parts over this background, not another's:
    var flat: ?Surface = null;
    defer if (flat) |*m| m.free(a);
    var src0 = src_in;
    if (seeThrough(src_in)) {
        flat = Surface.alloc(a, src_in.width, src_in.height) catch return null;
        for (flat.?.slice(), src_in.slice()) |*o, p| o.* = gdi.mix(back, p & 0xFFFFFF, 255 - @as(u8, @intCast(p >> 24)));
        src0 = &flat.?;
    }
    var small: ?Surface = null;
    defer if (small) |*m| m.free(a);
    var src = src0;
    if (k < 1 and (fit == .tile or fit == .center)) {
        const sw0: f32 = @floatFromInt(src0.width);
        const sh0: f32 = @floatFromInt(src0.height);
        small = Surface.alloc(a, @max(1, @as(i32, @intFromFloat(sw0 * k))), @max(1, @as(i32, @intFromFloat(sh0 * k)))) catch return null;
        resample(src0, src0.bounds(), &small.?);
        src = &small.?;
    }
    var out = Surface.alloc(a, w, h) catch return null;
    var c = gdi.Canvas.init(&out, null);
    const all = out.bounds();
    // all of it written, whatever fails below:
    c.fill(all, back);
    const sw = src.width;
    const sh = src.height;
    switch (fit) {
        .stretch => resample(src, src.bounds(), &out),
        .fill => {
            // the picture's part with the desktop's shape, centred:
            var part = src.bounds();
            if (@as(i64, sw) * h > @as(i64, sh) * w) {
                const pw: i32 = @intCast(@divFloor(@as(i64, sh) * w, h));
                part.left = @divFloor(sw - pw, 2);
                part.right = part.left + @max(1, pw);
            } else {
                const ph: i32 = @intCast(@divFloor(@as(i64, sw) * h, w));
                part.top = @divFloor(sh - ph, 2);
                part.bottom = part.top + @max(1, ph);
            }
            resample(src, part, &out);
        },
        .tile => {
            var y: i32 = 0;
            while (y < h) : (y += sh) {
                var x: i32 = 0;
                while (x < w) : (x += sw) c.copy(src, 0, 0, Rect.xywh(x, y, sw, sh));
            }
        },
        .center => {
            c.fill(all, back);
            const x = @divFloor(w - sw, 2);
            const y = @divFloor(h - sh, 2);
            const to = Rect.xywh(x, y, sw, sh).intersect(all);
            c.copy(src, to.left - x, to.top - y, to);
        },
    }
    return out;
}

// RESAMPLING: src's part to all of out; areas averaged when
// shrinking, lines between pixels when enlarging, a row at a time

fn resample(src: *const Surface, part: Rect, out: *Surface) void {
    const w: usize = @intCast(out.width);
    const h: usize = @intCast(out.height);
    const ph: usize = @intCast(part.height());
    const rows = a.alloc([3]u32, w * 3) catch return;
    defer a.free(rows);
    const acc = rows[0..w];
    const r0 = rows[w .. 2 * w];
    const r1 = rows[2 * w ..];
    var have0: ?usize = null; // which source rows r0 and r1 hold
    var have1: ?usize = null;
    for (0..h) |y| {
        const to = out.row(@intCast(y));
        if (ph >= h) {
            const y0 = y * ph / h;
            const y1 = @max(y0 + 1, (y + 1) * ph / h);
            @memset(acc, .{ 0, 0, 0 });
            for (y0..y1) |sy| {
                hrow(src, part, part.top + @as(i32, @intCast(sy)), r0);
                for (acc, r0) |*s, p| {
                    for (0..3) |k| s[k] += p[k];
                }
            }
            const n: u32 = @intCast(y1 - y0);
            for (acc, 0..) |s, x| to[x] = (s[0] / n) << 16 | (s[1] / n) << 8 | s[2] / n;
            continue;
        }
        // between two source rows, 8 bits of fraction:
        const f = (@as(u64, y) * 2 + 1) * ph * 128 / h;
        const fy: usize = @intCast(@max(@as(i64, @intCast(f)) - 128, 0));
        const y0 = @min(fy >> 8, ph - 1);
        const y1 = @min(y0 + 1, ph - 1);
        const t: u32 = @intCast(fy & 0xFF);
        if (have0 != y0) {
            if (have1 == y0) {
                @memcpy(r0, r1);
            } else hrow(src, part, part.top + @as(i32, @intCast(y0)), r0);
            have0 = y0;
        }
        if (have1 != y1) {
            hrow(src, part, part.top + @as(i32, @intCast(y1)), r1);
            have1 = y1;
        }
        for (r0, r1, 0..) |p, q, x| {
            var o: u32 = 0;
            for (0..3) |k| o = o << 8 | (p[k] * (256 - t) + q[k] * t) >> 8;
            to[x] = o;
        }
    }
}

// Source row sy, part's columns, to out.len pixels as R, G, B
fn hrow(src: *const Surface, part: Rect, sy: i32, out: [][3]u32) void {
    const from = src.row(sy) + @as(usize, @intCast(part.left));
    const pw: usize = @intCast(part.width());
    const w = out.len;
    for (out, 0..) |*o, x| {
        if (pw >= w) {
            const x0 = x * pw / w;
            const x1 = @max(x0 + 1, (x + 1) * pw / w);
            var s: [3]u32 = .{ 0, 0, 0 };
            for (from[x0..x1]) |p| {
                s[0] += p >> 16 & 0xFF;
                s[1] += p >> 8 & 0xFF;
                s[2] += p & 0xFF;
            }
            const n: u32 = @intCast(x1 - x0);
            o.* = .{ s[0] / n, s[1] / n, s[2] / n };
            continue;
        }
        const f = (@as(u64, x) * 2 + 1) * pw * 128 / w;
        const fx: usize = @intCast(@max(@as(i64, @intCast(f)) - 128, 0));
        const x0 = @min(fx >> 8, pw - 1);
        const x1 = @min(x0 + 1, pw - 1);
        const t: u32 = @intCast(fx & 0xFF);
        const p = from[x0];
        const q = from[x1];
        for (0..3) |k| {
            const sh: u5 = @intCast(16 - 8 * k);
            o[k] = ((p >> sh & 0xFF) * (256 - t) + (q >> sh & 0xFF) * t) >> 8;
        }
    }
}

// DECODING: BMP (8, 24, 32 bits, uncompressed), PNG, JPEG

// Pixels 0xTTRRGGBB: TT how far a PNG's pixel is see-through (0:
// not at all, as every other picture's); render puts it over its
// background
pub fn load(path: []const u8) ?Surface {
    if (path.len == 0) return null;
    const f = zdos.open(path, .read) catch return null;
    defer f.close();
    const size = f.size() catch return null;
    if (size < 16 or size > max_bytes) return null;
    const bytes = a.alloc(u8, @intCast(size)) catch return null;
    defer a.free(bytes);
    var n: usize = 0;
    while (n < bytes.len) {
        const k = f.read(bytes[n..]) catch return null;
        if (k == 0) break;
        n += k;
    }
    if (n < 16) return null;
    const b = bytes[0..n];
    if (std.mem.startsWith(u8, b, "\x89PNG\r\n")) return png(b);
    if (b[0] == 0xFF and b[1] == 0xD8) return jpg(b);
    if (std.mem.startsWith(u8, b, "BM")) return bmp(b);
    return null;
}

fn seeThrough(src: *const Surface) bool {
    for (src.slice()) |p| {
        if (p >> 24 != 0) return true;
    }
    return false;
}

fn png(b: []const u8) ?Surface {
    if (b.len < 24) return null;
    const w = std.mem.readInt(u32, b[16..20], .big);
    const h = std.mem.readInt(u32, b[20..24], .big);
    if (w == 0 or h == 0 or @as(u64, w) * h > max_pixels) return null;
    var stream = std.io.fixedBufferStream(b);
    var img = zpng.Image.read(a, stream.reader()) catch return null;
    defer img.deinit(a);
    var out = Surface.alloc(a, @intCast(img.width), @intCast(img.height)) catch return null;
    for (out.slice(), img.pixels) |*o, p| {
        const rgb = @as(u32, p[0] >> 8) << 16 | @as(u32, p[1] >> 8) << 8 | p[2] >> 8;
        o.* = @as(u32, 255 - @as(u8, @intCast(p[3] >> 8))) << 24 | rgb;
    }
    return out;
}

fn jpg(b: []const u8) ?Surface {
    var img = jpeg.decode(a, b, .{ .max_pixels = max_pixels }) catch return null;
    defer img.deinit(a);
    var out = Surface.alloc(a, @intCast(img.width), @intCast(img.height)) catch return null;
    const ch: usize = img.channels;
    for (out.slice(), 0..) |*o, i| {
        const p = img.pixels[i * ch ..];
        const r: u32 = p[0];
        o.* = if (ch == 1) r << 16 | r << 8 | r else r << 16 | @as(u32, p[1]) << 8 | p[2];
    }
    return out;
}

fn bmp(b: []const u8) ?Surface {
    if (b.len < 54) return null;
    const off = std.mem.readInt(u32, b[10..14], .little);
    const dib = std.mem.readInt(u32, b[14..18], .little);
    const sw: i32 = @bitCast(std.mem.readInt(u32, b[18..22], .little));
    const sh: i32 = @bitCast(std.mem.readInt(u32, b[22..26], .little));
    const bpp = std.mem.readInt(u16, b[28..30], .little);
    const comp = std.mem.readInt(u32, b[30..34], .little);
    if (dib < 40 or sw <= 0 or sh == 0 or sh == std.math.minInt(i32)) return null;
    // BI_RGB, or BI_BITFIELDS with 32 bits (taken as BGRA):
    if (comp != 0 and !(comp == 3 and bpp == 32)) return null;
    if (bpp != 8 and bpp != 24 and bpp != 32) return null;
    const w: usize = @intCast(sw);
    const h: usize = @abs(sh);
    if (@as(u64, w) * h > max_pixels) return null;
    const stride = (w * bpp / 8 + 3) & ~@as(usize, 3);
    if (@as(u64, off) + stride * h > b.len) return null;
    var pal: [256]u32 = @splat(0);
    if (bpp == 8) {
        var used = std.mem.readInt(u32, b[46..50], .little);
        if (used == 0 or used > 256) used = 256;
        const at = 14 + dib;
        for (0..used) |i| {
            if (at + i * 4 + 3 > b.len) break;
            const q = b[at + i * 4 ..];
            pal[i] = @as(u32, q[2]) << 16 | @as(u32, q[1]) << 8 | q[0];
        }
    }
    var out = Surface.alloc(a, @intCast(w), @intCast(h)) catch return null;
    for (0..h) |y| {
        const fy = if (sh < 0) y else h - 1 - y;
        const row = b[off + fy * stride ..];
        const to = out.row(@intCast(y));
        for (0..w) |x| to[x] = switch (bpp) {
            8 => pal[row[x]],
            24 => @as(u32, row[x * 3 + 2]) << 16 | @as(u32, row[x * 3 + 1]) << 8 | row[x * 3],
            else => @as(u32, row[x * 4 + 2]) << 16 | @as(u32, row[x * 4 + 1]) << 8 | row[x * 4],
        };
    }
    return out;
}
