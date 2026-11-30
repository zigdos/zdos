// IMAGES: bitmaps of any pixel format (their own pixels, or the
// program's at Scan0), LockBits, codecs (PNG and JPEG by ZDOS's
// decoders, BMP, GIF and ICO here; PNG and BMP written)
const std = @import("std");
const zdos = @import("zdos");
const T = zdos.gdiplus_api;
const paint = @import("paint.zig");
const zpng = @import("zpng");
const zjpeg = @import("zjpeg");
const a = zdos.allocator;

pub const Format = enum { memory_bmp, bmp, png, jpeg, gif, icon };

pub const Image = struct {
    width: i32,
    height: i32,
    format: i32,
    stride: isize,
    data: [*]u8,
    owned: bool = true,
    palette: []u32 = &.{}, // ARGB, indexed formats'
    kind: Format = .memory_bmp,
    dpi_x: f32 = 96,
    dpi_y: f32 = 96,
    locked: bool = false,
    lock_buf: ?[]u8 = null,
    lock_data: T.BitmapData = undefined,
    lock_rect: T.Rect = undefined,
    lock_mode: u32 = 0,
    abort: ?*anyopaque = null, // GdiplusAbort, kept

    pub fn bpp(img: *const Image) u32 {
        return paint.bitsOf(img.format);
    }

    pub fn deinit(img: *Image) void {
        if (img.owned) a.free(img.data[0..img.bytes()]);
        a.free(img.palette);
        if (img.lock_buf) |b| a.free(b);
    }

    pub fn bytes(img: *const Image) usize {
        return @as(usize, @intCast(@abs(img.stride))) * @as(usize, @intCast(img.height));
    }

    pub fn rowOf(img: *const Image, y: i32) [*]u8 {
        const off = @as(isize, y) * img.stride;
        return @ptrFromInt(@as(usize, @bitCast(@as(isize, @bitCast(@intFromPtr(img.data))) + off)));
    }

    // Premultiplied ARGB of a pixel
    pub fn get(img: *const Image, x: i32, y: i32) u32 {
        const r = img.rowOf(y);
        const ux: usize = @intCast(x);
        switch (img.format) {
            T.PixelFormat8bppIndexed => return paint.premul(img.entry(r[ux])),
            T.PixelFormat4bppIndexed => return paint.premul(img.entry(if (ux & 1 == 0) r[ux / 2] >> 4 else r[ux / 2] & 15)),
            T.PixelFormat1bppIndexed => return paint.premul(img.entry((r[ux / 8] >> @intCast(7 - (ux & 7))) & 1)),
            else => return paint.readRow(r, img.format, ux),
        }
    }

    fn entry(img: *const Image, i: u8) u32 {
        return if (i < img.palette.len) img.palette[i] else 0xFF000000;
    }

    pub fn set(img: *Image, x: i32, y: i32, c: u32) void {
        const r = img.rowOf(y);
        const ux: usize = @intCast(x);
        switch (img.format) {
            T.PixelFormat8bppIndexed => r[ux] = img.nearest(paint.unpremul(c)),
            T.PixelFormat4bppIndexed => {
                const i = img.nearest(paint.unpremul(c)) & 15;
                const b = &r[ux / 2];
                b.* = if (ux & 1 == 0) (b.* & 0x0F) | i << 4 else (b.* & 0xF0) | i;
            },
            T.PixelFormat1bppIndexed => {
                const bit: u3 = @intCast(7 - (ux & 7));
                const i = img.nearest(paint.unpremul(c)) & 1;
                r[ux / 8] = r[ux / 8] & ~(@as(u8, 1) << bit) | i << bit;
            },
            else => paint.writeRow(r, img.format, ux, c),
        }
    }

    fn nearest(img: *const Image, c: u32) u8 {
        var best: u8 = 0;
        var bd: i32 = std.math.maxInt(i32);
        for (img.palette, 0..) |p, i| {
            var d: i32 = 0;
            inline for (.{ 0, 8, 16, 24 }) |sh| {
                const e = @as(i32, @intCast((p >> sh) & 0xFF)) - @as(i32, @intCast((c >> sh) & 0xFF));
                d += e * e;
            }
            if (d < bd) {
                bd = d;
                best = @intCast(i);
            }
            if (i == 255) break;
        }
        return best;
    }

    // A texture's or drawing's copy: premultiplied, top-down
    pub fn picture(img: *const Image) !paint.Picture {
        const n: usize = @intCast(img.width * img.height);
        const px = try a.alloc(u32, n);
        var i: usize = 0;
        var y: i32 = 0;
        while (y < img.height) : (y += 1) {
            var x: i32 = 0;
            while (x < img.width) : (x += 1) {
                px[i] = img.get(x, y);
                i += 1;
            }
        }
        return .{ .px = px, .width = img.width, .height = img.height };
    }

    // As a target for Graphics: indexed formats can't be drawn on
    pub fn target(img: *Image) ?paint.Target {
        if (img.format & 0x10000 != 0) return null;
        return .{ .base = img.data, .stride = img.stride, .width = img.width, .height = img.height, .format = img.format };
    }
};

pub fn strideOf(width: i32, format: i32) isize {
    const bits: usize = paint.bitsOf(format);
    const b = (@as(usize, @intCast(width)) * bits + 31) / 32 * 4;
    return @intCast(b);
}

pub fn create(width: i32, height: i32, format: i32) !*Image {
    if (width <= 0 or height <= 0) return error.InvalidParameter;
    if (paint.bitsOf(format) == 0) return error.InvalidParameter;
    const stride = strideOf(width, format);
    const data = try a.alloc(u8, @as(usize, @intCast(stride)) * @as(usize, @intCast(height)));
    @memset(data, 0);
    const img = try a.create(Image);
    img.* = .{ .width = width, .height = height, .format = format, .stride = stride, .data = data.ptr };
    if (format & 0x10000 != 0) {
        const n: usize = @as(usize, 1) << @intCast(paint.bitsOf(format));
        img.palette = try a.alloc(u32, n);
        for (img.palette, 0..) |*p, i| {
            const v: u32 = @intCast(i * 255 / (n - 1));
            p.* = 0xFF000000 | v << 16 | v << 8 | v;
        }
    }
    return img;
}

pub fn clone(src: *const Image) !*Image {
    const img = try create(src.width, src.height, src.format);
    errdefer {
        img.deinit();
        a.destroy(img);
    }
    var y: i32 = 0;
    const row_bytes: usize = @intCast(@min(@abs(src.stride), @abs(img.stride)));
    while (y < src.height) : (y += 1) @memcpy(img.rowOf(y)[0..row_bytes], src.rowOf(y)[0..row_bytes]);
    if (src.palette.len > 0) @memcpy(img.palette, src.palette[0..@min(src.palette.len, img.palette.len)]);
    img.kind = src.kind;
    img.dpi_x = src.dpi_x;
    img.dpi_y = src.dpi_y;
    return img;
}

// A part, in another format (or its own)
pub fn cloneArea(src: *const Image, x: i32, y: i32, w: i32, h: i32, format: i32) !*Image {
    if (x < 0 or y < 0 or w <= 0 or h <= 0 or x + w > src.width or y + h > src.height) return error.InvalidParameter;
    const f = if (format == 0) src.format else format;
    const img = try create(w, h, f);
    if (src.palette.len > 0 and img.palette.len > 0) @memcpy(img.palette[0..@min(src.palette.len, img.palette.len)], src.palette[0..@min(src.palette.len, img.palette.len)]);
    var j: i32 = 0;
    while (j < h) : (j += 1) {
        var i: i32 = 0;
        while (i < w) : (i += 1) img.set(i, j, src.get(x + i, y + j));
    }
    return img;
}

// LOCKING: ImageLockModeRead 1, Write 2, UserInputBuf 4

pub fn lock(img: *Image, r: T.Rect, mode: u32, format: i32, out: *T.BitmapData) !void {
    if (img.locked) return error.WrongState;
    if (r.X < 0 or r.Y < 0 or r.Width <= 0 or r.Height <= 0 or r.X + r.Width > img.width or r.Y + r.Height > img.height) return error.InvalidParameter;
    const f = if (format == 0) img.format else format;
    if (paint.bitsOf(f) == 0) return error.InvalidParameter;
    const direct = f == img.format and mode & 4 == 0 and (paint.bitsOf(f) >= 8);
    if (direct) {
        const bx: usize = @as(usize, @intCast(r.X)) * paint.bitsOf(f) / 8;
        out.* = .{ .Width = @intCast(r.Width), .Height = @intCast(r.Height), .Stride = @intCast(img.stride), .PixelFormat = f, .Scan0 = img.rowOf(r.Y) + bx, .Reserved = 0 };
    } else {
        const stride = if (mode & 4 != 0) @as(isize, out.Stride) else strideOf(r.Width, f);
        var base: [*]u8 = undefined;
        if (mode & 4 != 0) {
            base = @ptrCast(out.Scan0 orelse return error.InvalidParameter);
        } else {
            const buf = try a.alloc(u8, @as(usize, @intCast(@abs(stride))) * @as(usize, @intCast(r.Height)));
            img.lock_buf = buf;
            base = buf.ptr;
        }
        out.* = .{ .Width = @intCast(r.Width), .Height = @intCast(r.Height), .Stride = @intCast(stride), .PixelFormat = f, .Scan0 = base, .Reserved = 0 };
        if (mode & 1 != 0) {
            var y: i32 = 0;
            while (y < r.Height) : (y += 1) {
                const row = rowIn(base, stride, y);
                var x: i32 = 0;
                while (x < r.Width) : (x += 1) paint.writeRow(row, f, @intCast(x), img.get(r.X + x, r.Y + y));
            }
        }
    }
    img.lock_data = out.*;
    img.lock_rect = r;
    img.lock_mode = mode;
    img.locked = true;
}

fn rowIn(base: [*]u8, stride: isize, y: i32) [*]u8 {
    return @ptrFromInt(@as(usize, @bitCast(@as(isize, @bitCast(@intFromPtr(base))) + @as(isize, y) * stride)));
}

pub fn unlock(img: *Image, data: *const T.BitmapData) !void {
    if (!img.locked) return error.WrongState;
    img.locked = false;
    const r = img.lock_rect;
    const d = img.lock_data;
    const direct = d.Scan0 == data.Scan0 and img.lock_buf == null and img.lock_mode & 4 == 0;
    if (!direct and img.lock_mode & 2 != 0) {
        const base: [*]u8 = @ptrCast(d.Scan0.?);
        var y: i32 = 0;
        while (y < r.Height) : (y += 1) {
            const row = rowIn(base, d.Stride, y);
            var x: i32 = 0;
            while (x < r.Width) : (x += 1) img.set(r.X + x, r.Y + y, paint.readRow(row, d.PixelFormat, @intCast(x)));
        }
    }
    if (img.lock_buf) |b| a.free(b);
    img.lock_buf = null;
}

// DECODING

pub fn decode(b: []const u8) !*Image {
    if (b.len < 8) return error.UnknownImageFormat;
    if (std.mem.startsWith(u8, b, "\x89PNG\r\n\x1a\n")) return png(b);
    if (b[0] == 0xFF and b[1] == 0xD8) return jpeg(b);
    if (std.mem.startsWith(u8, b, "BM")) return bmp(b, .bmp);
    if (std.mem.startsWith(u8, b, "GIF8")) return gif(b);
    if (b[0] == 0 and b[1] == 0 and (b[2] == 1 or b[2] == 2) and b[3] == 0) return icon(b);
    return error.UnknownImageFormat;
}

const max_pixels = 1 << 28;

fn png(b: []const u8) !*Image {
    if (b.len < 26) return error.UnknownImageFormat;
    const w0 = std.mem.readInt(u32, b[16..20], .big);
    const h0 = std.mem.readInt(u32, b[20..24], .big);
    if (w0 == 0 or h0 == 0 or @as(u64, w0) * h0 > max_pixels) return error.UnknownImageFormat;
    var stream = std.io.fixedBufferStream(b);
    var p = zpng.Image.read(a, stream.reader()) catch return error.UnknownImageFormat;
    defer p.deinit(a);
    // colour type 6 or 4 (alpha), or a tRNS chunk: ARGB, else RGB
    const ct = b[25];
    const alpha = ct == 4 or ct == 6 or std.mem.indexOf(u8, b, "tRNS") != null;
    const img = try create(@intCast(p.width), @intCast(p.height), if (alpha) T.PixelFormat32bppARGB else T.PixelFormat24bppRGB);
    img.kind = .png;
    for (p.pixels, 0..) |q, i| {
        const x: i32 = @intCast(i % p.width);
        const y: i32 = @intCast(i / p.width);
        const c = @as(u32, q[3] >> 8) << 24 | @as(u32, q[0] >> 8) << 16 | @as(u32, q[1] >> 8) << 8 | q[2] >> 8;
        img.set(x, y, paint.premul(c));
    }
    return img;
}

fn jpeg(b: []const u8) !*Image {
    var j = zjpeg.decode(a, b, .{ .max_pixels = max_pixels }) catch return error.UnknownImageFormat;
    defer j.deinit(a);
    const img = try create(@intCast(j.width), @intCast(j.height), T.PixelFormat24bppRGB);
    img.kind = .jpeg;
    const ch: usize = j.channels;
    var y: i32 = 0;
    while (y < img.height) : (y += 1) {
        const row = img.rowOf(y);
        var x: usize = 0;
        while (x < j.width) : (x += 1) {
            const p = j.pixels[(@as(usize, @intCast(y)) * j.width + x) * ch ..];
            const r = p[0];
            row[x * 3 + 2] = r;
            row[x * 3 + 1] = if (ch == 1) r else p[1];
            row[x * 3] = if (ch == 1) r else p[2];
        }
    }
    return img;
}

// BITMAPINFOHEADER (40 bytes and later ones): uncompressed or
// BI_BITFIELDS, 1 to 32 bits, bottom-up or top-down
fn dib(b: []const u8, bits_at: usize, kind: Format, and_mask: bool) !*Image {
    if (b.len < 40) return error.UnknownImageFormat;
    const hs = std.mem.readInt(u32, b[0..4], .little);
    const w = std.mem.readInt(i32, b[4..8], .little);
    var h = std.mem.readInt(i32, b[8..12], .little);
    const bits = std.mem.readInt(u16, b[14..16], .little);
    const comp = std.mem.readInt(u32, b[16..20], .little);
    var used = std.mem.readInt(u32, b[32..36], .little);
    if (and_mask) h = @divTrunc(h, 2);
    if (w <= 0 or h == 0 or comp != 0 and comp != 3) return error.UnknownImageFormat;
    const top_down = h < 0;
    const hh: i32 = @intCast(@abs(h));
    if (bits <= 8 and used == 0) used = @as(u32, 1) << @intCast(bits);
    const pal_at: usize = hs + (if (comp == 3) @as(usize, 12) else 0);
    const fmt: i32 = switch (bits) {
        1 => T.PixelFormat1bppIndexed,
        4 => T.PixelFormat4bppIndexed,
        8 => T.PixelFormat8bppIndexed,
        16 => T.PixelFormat16bppRGB555,
        24 => T.PixelFormat24bppRGB,
        32 => if (and_mask) T.PixelFormat32bppARGB else T.PixelFormat32bppRGB,
        else => return error.UnknownImageFormat,
    };
    const img = try create(w, hh, fmt);
    errdefer {
        img.deinit();
        a.destroy(img);
    }
    img.kind = kind;
    if (bits <= 8) {
        for (img.palette, 0..) |*p, i| {
            const at = pal_at + i * 4;
            if (i >= used or at + 4 > b.len) break;
            p.* = 0xFF000000 | @as(u32, b[at + 2]) << 16 | @as(u32, b[at + 1]) << 8 | b[at];
        }
    }
    const src_stride: usize = (@as(usize, @intCast(w)) * bits + 31) / 32 * 4;
    const start = if (bits_at != 0) bits_at else pal_at + @as(usize, used) * 4;
    if (start + src_stride * @as(usize, @intCast(hh)) > b.len) return error.UnknownImageFormat;
    var y: i32 = 0;
    while (y < hh) : (y += 1) {
        const sy: usize = @intCast(if (top_down) y else hh - 1 - y);
        const src = b[start + sy * src_stride ..][0..src_stride];
        const n = @min(src_stride, @as(usize, @intCast(@abs(img.stride))));
        @memcpy(img.rowOf(y)[0..n], src[0..n]);
    }
    // an icon's 32 bits with no alpha at all, or fewer bits: its mask:
    if (and_mask) {
        const mask_stride: usize = (@as(usize, @intCast(w)) + 31) / 32 * 4;
        const mask_at = start + src_stride * @as(usize, @intCast(hh));
        var any_alpha = false;
        if (bits == 32) {
            var yy: i32 = 0;
            while (yy < hh) : (yy += 1) {
                const r = img.rowOf(yy);
                var x: usize = 0;
                while (x < @as(usize, @intCast(w))) : (x += 1) if (r[x * 4 + 3] != 0) {
                    any_alpha = true;
                };
            }
        }
        if (!any_alpha) {
            const out = try create(w, hh, T.PixelFormat32bppARGB);
            out.kind = kind;
            var yy: i32 = 0;
            while (yy < hh) : (yy += 1) {
                const sy: usize = @intCast(hh - 1 - yy);
                var x: i32 = 0;
                while (x < w) : (x += 1) {
                    const ux: usize = @intCast(x);
                    const m_at = mask_at + sy * mask_stride + ux / 8;
                    const clear = m_at < b.len and (b[m_at] >> @intCast(7 - (ux & 7))) & 1 != 0;
                    const c = img.get(x, yy) | 0xFF000000;
                    out.set(x, yy, if (clear) 0 else c);
                }
            }
            img.deinit();
            a.destroy(img);
            return out;
        }
    }
    return img;
}

// A packed DIB: its header and colours, its bits at bits_at
pub fn fromDib(b: []const u8, bits_at: usize) !*Image {
    return dib(b, bits_at, .memory_bmp, false);
}

fn bmp(b: []const u8, kind: Format) !*Image {
    if (b.len < 54) return error.UnknownImageFormat;
    const off = std.mem.readInt(u32, b[10..14], .little);
    return dib(b[14..], if (off >= 14) off - 14 else 0, kind, false);
}

// The largest image of an .ico (PNG inside, or a DIB with its mask)
fn icon(b: []const u8) !*Image {
    const n = std.mem.readInt(u16, b[4..6], .little);
    var best: ?struct { at: u32, size: u32, area: u32 } = null;
    for (0..n) |i| {
        const e = 6 + i * 16;
        if (e + 16 > b.len) break;
        const w: u32 = if (b[e] == 0) 256 else b[e];
        const h: u32 = if (b[e + 1] == 0) 256 else b[e + 1];
        const size = std.mem.readInt(u32, b[e + 8 ..][0..4], .little);
        const at = std.mem.readInt(u32, b[e + 12 ..][0..4], .little);
        if (best == null or w * h > best.?.area) best = .{ .at = at, .size = size, .area = w * h };
    }
    const e = best orelse return error.UnknownImageFormat;
    if (@as(usize, e.at) + e.size > b.len) return error.UnknownImageFormat;
    const part = b[e.at..][0..e.size];
    const img = if (std.mem.startsWith(u8, part, "\x89PNG")) try png(part) else try dib(part, 0, .icon, true);
    img.kind = .icon;
    return img;
}

// GIF: the first frame, its colours and transparent index
fn gif(b: []const u8) !*Image {
    if (b.len < 13) return error.UnknownImageFormat;
    const sw = std.mem.readInt(u16, b[6..8], .little);
    const sh = std.mem.readInt(u16, b[8..10], .little);
    var at: usize = 13;
    var global: []const u8 = &.{};
    if (b[10] & 0x80 != 0) {
        const n = @as(usize, 3) << @intCast((b[10] & 7) + 1);
        if (at + n > b.len) return error.UnknownImageFormat;
        global = b[at .. at + n];
        at += n;
    }
    var transparent: ?u8 = null;
    while (at < b.len) {
        switch (b[at]) {
            0x21 => {
                // extensions: graphic control's transparent index:
                if (at + 1 < b.len and b[at + 1] == 0xF9 and at + 7 < b.len and b[at + 3] & 1 != 0) transparent = b[at + 6];
                at += 2;
                while (at < b.len and b[at] != 0) at += @as(usize, b[at]) + 1;
                at += 1;
            },
            0x2C => {
                if (at + 10 > b.len) return error.UnknownImageFormat;
                const fx = std.mem.readInt(u16, b[at + 1 ..][0..2], .little);
                const fy = std.mem.readInt(u16, b[at + 3 ..][0..2], .little);
                const fw = std.mem.readInt(u16, b[at + 5 ..][0..2], .little);
                const fh = std.mem.readInt(u16, b[at + 7 ..][0..2], .little);
                const flags = b[at + 9];
                at += 10;
                var colors = global;
                if (flags & 0x80 != 0) {
                    const n = @as(usize, 3) << @intCast((flags & 7) + 1);
                    if (at + n > b.len) return error.UnknownImageFormat;
                    colors = b[at .. at + n];
                    at += n;
                }
                const interlaced = flags & 0x40 != 0;
                const w: i32 = @max(sw, fx + fw);
                const h: i32 = @max(sh, fy + fh);
                const img = try create(w, h, T.PixelFormat8bppIndexed);
                errdefer {
                    img.deinit();
                    a.destroy(img);
                }
                img.kind = .gif;
                for (img.palette, 0..) |*p, i| {
                    p.* = if (i * 3 + 2 < colors.len) 0xFF000000 | @as(u32, colors[i * 3]) << 16 | @as(u32, colors[i * 3 + 1]) << 8 | colors[i * 3 + 2] else 0xFF000000;
                }
                if (transparent) |t| img.palette[t] = 0;
                // the background (the transparent index, else 0):
                var y: i32 = 0;
                while (y < h) : (y += 1) @memset(img.rowOf(y)[0..@intCast(w)], transparent orelse 0);
                try lzw(b, &at, img, fx, fy, fw, fh, interlaced);
                return img;
            },
            else => break,
        }
    }
    return error.UnknownImageFormat;
}

fn lzw(b: []const u8, at: *usize, img: *Image, fx: u16, fy: u16, fw: u16, fh: u16, interlaced: bool) !void {
    if (at.* >= b.len) return error.UnknownImageFormat;
    const min_bits: u5 = @intCast(@min(b[at.*], 11));
    at.* += 1;
    // the sub-blocks joined:
    var data: std.ArrayListUnmanaged(u8) = .empty;
    defer data.deinit(a);
    while (at.* < b.len and b[at.*] != 0) {
        const n = b[at.*];
        if (at.* + 1 + n > b.len) break;
        try data.appendSlice(a, b[at.* + 1 .. at.* + 1 + n]);
        at.* += 1 + n;
    }
    var prefix: [4096]u16 = undefined;
    var suffix: [4096]u8 = undefined;
    var stack: [4097]u8 = undefined;
    const clear: u16 = @as(u16, 1) << @intCast(min_bits);
    const end = clear + 1;
    var next = clear + 2;
    var size: u5 = min_bits + 1;
    var old: ?u16 = null;
    var first: u8 = 0;
    var bitbuf: u32 = 0;
    var nbits: u5 = 0;
    var pos: usize = 0;
    var px: usize = 0;
    const total = @as(usize, fw) * fh;
    var row_i: usize = 0;
    // interlaced rows: 0, 4, 2, 1 then steps 8, 8, 4, 2
    const passes = [4][2]u8{ .{ 0, 8 }, .{ 4, 8 }, .{ 2, 4 }, .{ 1, 2 } };
    var pass: usize = 0;
    var ry: usize = 0;
    for (0..256) |i| {
        prefix[i] = 0;
        suffix[i] = @intCast(i);
    }
    while (px < total) {
        while (nbits < size) {
            if (pos >= data.items.len) return;
            bitbuf |= @as(u32, data.items[pos]) << nbits;
            pos += 1;
            nbits += 8;
        }
        var code: u16 = @intCast(bitbuf & ((@as(u32, 1) << size) - 1));
        bitbuf >>= size;
        nbits -= size;
        if (code == clear) {
            next = clear + 2;
            size = min_bits + 1;
            old = null;
            continue;
        }
        if (code == end) return;
        var sp: usize = 0;
        const in_code = code;
        if (old == null) {
            first = @intCast(code & 0xFF);
            stack[0] = first;
            sp = 1;
        } else {
            if (code >= next) {
                stack[sp] = first;
                sp += 1;
                code = old.?;
            }
            while (code >= clear) {
                if (sp >= stack.len or code >= 4096) return;
                stack[sp] = suffix[code];
                sp += 1;
                code = prefix[code];
            }
            first = suffix[code];
            stack[sp] = first;
            sp += 1;
            if (next < 4096) {
                prefix[next] = old.?;
                suffix[next] = first;
                next += 1;
                if (next == (@as(u16, 1) << @intCast(size)) and size < 12) size += 1;
            }
        }
        old = in_code;
        while (sp > 0 and px < total) {
            sp -= 1;
            const x = px % fw;
            if (x == 0 and px > 0) {
                row_i += 1;
                if (interlaced) {
                    ry += passes[pass][1];
                    while (pass < 3 and ry >= fh) {
                        pass += 1;
                        ry = passes[pass][0];
                    }
                } else ry = row_i;
            }
            const y = ry;
            if (y < fh) img.rowOf(@intCast(fy + y))[fx + x] = stack[sp];
            px += 1;
        }
    }
}

// ENCODING: PNG (zpng) and BMP (24 or 32 bits)

pub fn encode(img: *const Image, kind: Format, out: *std.ArrayListUnmanaged(u8)) !void {
    switch (kind) {
        .png => {
            var p = try zpng.Image.init(a, @intCast(img.width), @intCast(img.height));
            defer p.deinit(a);
            for (p.pixels, 0..) |*q, i| {
                const c = paint.unpremul(img.get(@intCast(i % @as(usize, @intCast(img.width))), @intCast(i / @as(usize, @intCast(img.width)))));
                q.* = .{ @as(u16, @intCast((c >> 16) & 0xFF)) * 257, @as(u16, @intCast((c >> 8) & 0xFF)) * 257, @as(u16, @intCast(c & 0xFF)) * 257, @as(u16, @intCast(c >> 24)) * 257 };
            }
            try p.write(a, out.writer(a), .{});
        },
        .bmp => {
            const alpha = img.format & 0x40000 != 0;
            const bits: u32 = if (alpha) 32 else 24;
            const stride: u32 = (@as(u32, @intCast(img.width)) * bits + 31) / 32 * 4;
            const size = 54 + stride * @as(u32, @intCast(img.height));
            const wr = out.writer(a);
            try wr.writeAll("BM");
            try wr.writeInt(u32, size, .little);
            try wr.writeInt(u32, 0, .little);
            try wr.writeInt(u32, 54, .little);
            try wr.writeInt(u32, 40, .little);
            try wr.writeInt(i32, img.width, .little);
            try wr.writeInt(i32, img.height, .little);
            try wr.writeInt(u16, 1, .little);
            try wr.writeInt(u16, @intCast(bits), .little);
            try wr.writeInt(u32, 0, .little);
            try wr.writeInt(u32, stride * @as(u32, @intCast(img.height)), .little);
            try wr.writeInt(i32, 3780, .little);
            try wr.writeInt(i32, 3780, .little);
            try wr.writeInt(u32, 0, .little);
            try wr.writeInt(u32, 0, .little);
            var y: i32 = img.height - 1;
            while (y >= 0) : (y -= 1) {
                var n: u32 = 0;
                var x: i32 = 0;
                while (x < img.width) : (x += 1) {
                    const c = paint.unpremul(img.get(x, y));
                    try wr.writeByte(@truncate(c));
                    try wr.writeByte(@truncate(c >> 8));
                    try wr.writeByte(@truncate(c >> 16));
                    n += 3;
                    if (alpha) {
                        try wr.writeByte(@truncate(c >> 24));
                        n += 1;
                    }
                }
                while (n < stride) : (n += 1) try wr.writeByte(0);
            }
        },
        else => return error.UnknownImageFormat,
    }
}

// CODECS: Windows' class IDs ({557CF40x-1A04-11D3-9A73-0000F81EF32E})
// and formats ({B96B3CAx-0728-11D3-9D7B-0000F81EF32E})

fn codecId(last: u8) T.GUID {
    return .{ .Data1 = 0x557CF400 + @as(u32, last), .Data2 = 0x1A04, .Data3 = 0x11D3, .Data4 = .{ 0x9A, 0x73, 0x00, 0x00, 0xF8, 0x1E, 0xF3, 0x2E } };
}

pub fn formatId(last: u8) T.GUID {
    return .{ .Data1 = 0xB96B3CA0 + @as(u32, last), .Data2 = 0x0728, .Data3 = 0x11D3, .Data4 = .{ 0x9D, 0x7B, 0x00, 0x00, 0xF8, 0x1E, 0xF3, 0x2E } };
}

pub fn formatOf(kind: Format) T.GUID {
    return formatId(switch (kind) {
        .memory_bmp => 0xA,
        .bmp => 0xB,
        .jpeg => 0xE,
        .png => 0xF,
        .gif => 0x10,
        .icon => 0x15,
    });
}

const Codec = struct { last: u8, fmt: u8, name: []const u8, ext: []const u8, mime: []const u8, kind: Format, enc: bool };

const codecs = [_]Codec{
    .{ .last = 0, .fmt = 0xB, .name = "BMP", .ext = "*.BMP;*.DIB;*.RLE", .mime = "image/bmp", .kind = .bmp, .enc = true },
    .{ .last = 1, .fmt = 0xE, .name = "JPEG", .ext = "*.JPG;*.JPEG;*.JPE;*.JFIF", .mime = "image/jpeg", .kind = .jpeg, .enc = false },
    .{ .last = 2, .fmt = 0x10, .name = "GIF", .ext = "*.GIF", .mime = "image/gif", .kind = .gif, .enc = false },
    .{ .last = 6, .fmt = 0xF, .name = "PNG", .ext = "*.PNG", .mime = "image/png", .kind = .png, .enc = true },
    .{ .last = 7, .fmt = 0x15, .name = "ICO", .ext = "*.ICO", .mime = "image/x-icon", .kind = .icon, .enc = false },
};

pub fn encoderOf(clsid: *const T.GUID) ?Format {
    for (codecs) |c| if (c.enc and std.meta.eql(codecId(c.last), clsid.*)) return c.kind;
    return null;
}

// The codec list (ImageCodecInfo records, then their strings): its
// count and size; out written when given
pub fn codecList(encoders: bool, out: ?[*]u8, size: u32, count: *u32, need: *u32) bool {
    var n: u32 = 0;
    var bytes: u32 = 0;
    for (codecs) |c| {
        if (encoders and !c.enc) continue;
        n += 1;
        // "Built-in X Codec", "GDIPLUS.ZDL", X, extensions, MIME type:
        bytes += @sizeOf(T.ImageCodecInfo) + 2 * @as(u32, @intCast(c.name.len + 16 + 12 + c.name.len + 1 + c.ext.len + 1 + c.mime.len + 1));
    }
    count.* = n;
    need.* = bytes;
    const o = out orelse return true;
    if (size < bytes) return false;
    const infos: [*]align(1) T.ImageCodecInfo = @ptrCast(o);
    var strings: [*]u16 = @ptrCast(@alignCast(o + n * @sizeOf(T.ImageCodecInfo)));
    var i: usize = 0;
    for (codecs) |c| {
        if (encoders and !c.enc) continue;
        var name_b: [40]u8 = undefined;
        const name = std.fmt.bufPrint(&name_b, "Built-in {s} Codec", .{c.name}) catch c.name;
        const s_name = put(&strings, name);
        const s_dll = put(&strings, "GDIPLUS.ZDL");
        const s_desc = put(&strings, c.name);
        const s_ext = put(&strings, c.ext);
        const s_mime = put(&strings, c.mime);
        infos[i] = .{
            .Clsid = codecId(c.last),
            .FormatID = formatId(c.fmt),
            .CodecName = s_name,
            .DllName = s_dll,
            .FormatDescription = s_desc,
            .FilenameExtension = s_ext,
            .MimeType = s_mime,
            // Encoder 1, Decoder 2, SupportBitmap 4, BuiltIn 0x10000:
            .Flags = 0x10006 | (if (c.enc) @as(u32, 1) else 0),
            .Version = 1,
            .SigCount = 0,
            .SigSize = 0,
            .SigPattern = null,
            .SigMask = null,
        };
        i += 1;
    }
    return true;
}

fn put(at: *[*]u16, s: []const u8) [*:0]const u16 {
    const start = at.*;
    for (s, 0..) |ch, i| at.*[i] = ch;
    at.*[s.len] = 0;
    at.* += s.len + 1;
    return @ptrCast(start);
}
