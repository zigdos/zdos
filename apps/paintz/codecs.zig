// PNG, JPEG, BMP AND GIF: read into a picture of one layer (a GIF's
// first frame); the composed picture written as any of them (PNG 8
// bits with alpha)
const std = @import("std");
const image = @import("image.zig");
const effects = @import("effects.zig");
const zpng = @import("../vendor/zpng/src/zpng.zig");
const zjpeg = @import("../vendor/zjpeg/src/root.zig");
const lzw = @import("../zdos/lzw.zig");
const encoders = @import("encoders.zig");
const Doc = image.Doc;
const tile = image.tile;

pub const Kind = enum { png, jpeg, psd, bmp, gif, unknown };

pub fn kindOf(b: []const u8) Kind {
    if (b.len >= 8 and std.mem.eql(u8, b[0..8], "\x89PNG\r\n\x1a\n")) return .png;
    if (b.len >= 3 and b[0] == 0xFF and b[1] == 0xD8 and b[2] == 0xFF) return .jpeg;
    if (b.len >= 4 and std.mem.eql(u8, b[0..4], "8BPS")) return .psd;
    if (b.len >= 2 and b[0] == 'B' and b[1] == 'M') return .bmp;
    if (b.len >= 6 and (std.mem.eql(u8, b[0..6], "GIF87a") or std.mem.eql(u8, b[0..6], "GIF89a"))) return .gif;
    return .unknown;
}

fn put(doc: *Doc, l: *image.Layer, x: i32, y: i32, v: u32) !void {
    if (v >> 24 == 0) return;
    const t = try doc.tileOf(l, @divFloor(x, tile), @divFloor(y, tile));
    t[@intCast(@mod(y, tile) * tile + @mod(x, tile))] = v;
}

pub fn readPng(a: std.mem.Allocator, b: []const u8) !*Doc {
    if (b.len < 24) return error.BadFile;
    const w = std.mem.readInt(u32, b[16..20], .big);
    const h = std.mem.readInt(u32, b[20..24], .big);
    if (w == 0 or h == 0 or w > image.max_side or h > image.max_side) return error.TooLarge;
    var stream = std.io.fixedBufferStream(b);
    var p = try zpng.Image.read(a, stream.reader());
    defer p.deinit(a);
    const doc = try Doc.init(a, @intCast(p.width), @intCast(p.height));
    errdefer doc.deinit();
    const l = try doc.newLayer("Background");
    errdefer doc.freeLayer(l);
    for (p.pixels, 0..) |q, i| {
        const v = image.argb(@intCast(q[3] >> 8), @intCast(q[0] >> 8), @intCast(q[1] >> 8), @intCast(q[2] >> 8));
        try put(doc, l, @intCast(i % p.width), @intCast(i / p.width), v);
    }
    try doc.insertLayer(0, l);
    return doc;
}

pub fn readJpeg(a: std.mem.Allocator, b: []const u8) !*Doc {
    var j = try zjpeg.decode(a, b, .{ .max_pixels = @as(u64, image.max_side) * image.max_side });
    defer j.deinit(a);
    if (j.width > image.max_side or j.height > image.max_side) return error.TooLarge;
    const doc = try Doc.init(a, @intCast(j.width), @intCast(j.height));
    errdefer doc.deinit();
    const l = try doc.newLayer("Background");
    errdefer doc.freeLayer(l);
    const ch: usize = j.channels;
    var i: usize = 0;
    while (i < @as(usize, j.width) * j.height) : (i += 1) {
        const p = j.pixels[i * ch ..];
        const v = if (ch == 1) image.argb(255, p[0], p[0], p[0]) else image.argb(255, p[0], p[1], p[2]);
        try put(doc, l, @intCast(i % j.width), @intCast(i / j.width), v);
    }
    try doc.insertLayer(0, l);
    return doc;
}

fn le16(b: []const u8, at: usize) u16 {
    return std.mem.readInt(u16, b[at..][0..2], .little);
}

fn le32(b: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, b[at..][0..4], .little);
}

fn oneLayer(a: std.mem.Allocator, w: u32, h: u32) !struct { doc: *Doc, l: *image.Layer } {
    if (w == 0 or h == 0 or w > image.max_side or h > image.max_side) return error.TooLarge;
    const doc = try Doc.init(a, @intCast(w), @intCast(h));
    errdefer doc.deinit();
    const l = try doc.newLayer("Background");
    errdefer doc.freeLayer(l);
    try doc.insertLayer(0, l);
    return .{ .doc = doc, .l = l };
}

// BMP: 1, 4, 8, 24 or 32 bits (32: the alpha mask's, when it has one
// and uses it), bottom up or top down; 4 and 8 run-length packed too
// (pixels it skips: transparent)
pub fn readBmp(a: std.mem.Allocator, b: []const u8) !*Doc {
    if (b.len < 54) return error.BadFile;
    const data_at = le32(b, 10);
    const dib = le32(b, 14);
    if (dib < 40 or 14 + dib > b.len) return error.BadFile;
    const sw: i32 = @bitCast(le32(b, 18));
    const sh: i32 = @bitCast(le32(b, 22));
    const bpp = le16(b, 28);
    const comp = le32(b, 30);
    if (sw <= 0 or sh == 0) return error.BadFile;
    const w: u32 = @intCast(sw);
    const h: u32 = @abs(sh);
    // BI_RGB, or BI_BITFIELDS with 32 bits (masks after a 40-byte header):
    const rle = (comp == 1 and bpp == 8) or (comp == 2 and bpp == 4);
    if (!(comp == 0 or rle or (comp == 3 and bpp == 32))) return error.Unsupported;
    var masks = [4]u32{ 0x00FF0000, 0x0000FF00, 0x000000FF, 0 };
    if (comp == 3) {
        const at: usize = if (dib >= 56) 54 else 14 + dib;
        if (at + 12 > b.len) return error.BadFile;
        masks = .{ le32(b, at), le32(b, at + 4), le32(b, at + 8), if (dib >= 56) le32(b, 66) else 0 };
    } else if (bpp == 32 and dib >= 56) masks[3] = le32(b, 66);
    if (bpp == 32 and masks[3] == 0 and dib < 56) masks[3] = 0xFF000000;
    var palette: [256]u32 = @splat(0xFF000000);
    if (bpp <= 8) {
        if (bpp != 1 and bpp != 4 and bpp != 8) return error.Unsupported;
        const used = le32(b, 46);
        const n: usize = if (used == 0 or used > 256) @as(usize, 1) << @intCast(bpp) else used;
        const at: usize = 14 + dib;
        if (at + n * 4 > b.len) return error.BadFile;
        for (0..n) |i| palette[i] = image.argb(255, b[at + i * 4 + 2], b[at + i * 4 + 1], b[at + i * 4]);
    } else if (bpp != 24 and bpp != 32) return error.Unsupported;
    if (rle) {
        if (sh < 0 or data_at > b.len) return error.BadFile;
        const r = try oneLayer(a, w, h);
        errdefer r.doc.deinit();
        try unpackRle(r.doc, r.l, b[data_at..], bpp == 4, &palette);
        return r.doc;
    }
    const stride: usize = ((@as(usize, w) * bpp + 31) / 32) * 4;
    if (data_at + stride * h > b.len) return error.BadFile;
    const r = try oneLayer(a, w, h);
    errdefer r.doc.deinit();
    // all alpha zero in a 32-bit file: it doesn't use alpha (opaque):
    var any_alpha = false;
    if (bpp == 32 and masks[3] != 0) {
        var i: usize = 0;
        while (i < @as(usize, w) * h) : (i += 1) {
            const row = i / w;
            if (le32(b, data_at + row * stride + (i % w) * 4) & masks[3] != 0) {
                any_alpha = true;
                break;
            }
        }
    }
    for (0..h) |y| {
        const src = data_at + (if (sh < 0) y else h - 1 - y) * stride;
        for (0..w) |x| {
            const v: u32 = switch (bpp) {
                1 => palette[(b[src + x / 8] >> @as(u3, @intCast(7 - x % 8))) & 1],
                4 => palette[(b[src + x / 2] >> @as(u3, if (x % 2 == 0) 4 else 0)) & 15],
                8 => palette[b[src + x]],
                24 => image.argb(255, b[src + x * 3 + 2], b[src + x * 3 + 1], b[src + x * 3]),
                else => blk: {
                    const p = le32(b, src + x * 4);
                    const al: u8 = if (any_alpha) field(p, masks[3]) else 255;
                    break :blk image.argb(al, field(p, masks[0]), field(p, masks[1]), field(p, masks[2]));
                },
            };
            try put(r.doc, r.l, @intCast(x), @intCast(y), v);
        }
    }
    return r.doc;
}

// RLE8 and RLE4: (count, index) runs, 0 0 a row's end, 0 1 the
// picture's, 0 2 dx dy a jump, 0 n n indices as they are (padded to
// two bytes); rows bottom up
fn unpackRle(doc: *Doc, l: *image.Layer, b: []const u8, four: bool, palette: *const [256]u32) !void {
    const h: usize = @intCast(doc.height);
    var x: usize = 0;
    var row: usize = 0;
    var at: usize = 0;
    const Dot = struct {
        fn set(d: *Doc, ly: *image.Layer, px: usize, r: usize, v: u32) !void {
            if (px >= @as(usize, @intCast(d.width)) or r >= @as(usize, @intCast(d.height))) return;
            try put(d, ly, @intCast(px), d.height - 1 - @as(i32, @intCast(r)), v);
        }
    };
    while (at + 1 < b.len and row < h) {
        const n = b[at];
        const c = b[at + 1];
        at += 2;
        if (n > 0) {
            for (0..n) |k| {
                const i = if (four) (if (k % 2 == 0) c >> 4 else c & 15) else c;
                try Dot.set(doc, l, x, row, palette[i]);
                x += 1;
            }
            continue;
        }
        switch (c) {
            0 => {
                x = 0;
                row += 1;
            },
            1 => return,
            2 => {
                if (at + 2 > b.len) return error.BadFile;
                x += b[at];
                row += b[at + 1];
                at += 2;
            },
            else => {
                const bytes: usize = if (four) (c + 1) / 2 else c;
                if (at + bytes > b.len) return error.BadFile;
                for (0..c) |k| {
                    const i = if (four) (if (k % 2 == 0) b[at + k / 2] >> 4 else b[at + k / 2] & 15) else b[at + k];
                    try Dot.set(doc, l, x, row, palette[i]);
                    x += 1;
                }
                at += bytes + (bytes & 1);
            },
        }
    }
}

// A color field of a pixel by its mask, as 8 bits
fn field(p: u32, mask: u32) u8 {
    if (mask == 0) return 0;
    const shift: u5 = @intCast(@ctz(mask));
    const top = mask >> shift;
    const v = (p & mask) >> shift;
    return @intCast((v * 255 + top / 2) / top);
}

// GIF: its first frame on the screen's size (transparent around it
// and where its transparent index is)
pub fn readGif(a: std.mem.Allocator, b: []const u8) !*Doc {
    if (b.len < 13) return error.BadFile;
    const sw = le16(b, 6);
    const sh = le16(b, 8);
    var at: usize = 13;
    var global: [256]u32 = @splat(0xFF000000);
    if (b[10] & 0x80 != 0) {
        const n = @as(usize, 2) << @intCast(b[10] & 7);
        if (at + n * 3 > b.len) return error.BadFile;
        for (0..n) |i| global[i] = image.argb(255, b[at + i * 3], b[at + i * 3 + 1], b[at + i * 3 + 2]);
        at += n * 3;
    }
    var transparent: ?u8 = null;
    while (at < b.len) {
        switch (b[at]) {
            0x21 => { // an extension: the graphic control's transparency
                if (at + 2 > b.len) return error.BadFile;
                if (b[at + 1] == 0xF9 and at + 7 < b.len and b[at + 2] == 4 and b[at + 3] & 1 != 0) transparent = b[at + 6];
                at += 2;
                while (at < b.len and b[at] != 0) at += 1 + @as(usize, b[at]);
                at += 1;
            },
            0x2C => break,
            else => return error.BadFile,
        }
    }
    if (at + 10 > b.len) return error.BadFile;
    const fx = le16(b, at + 1);
    const fy = le16(b, at + 3);
    const fw = le16(b, at + 5);
    const fh = le16(b, at + 7);
    const flags = b[at + 9];
    at += 10;
    var palette = global;
    if (flags & 0x80 != 0) {
        const n = @as(usize, 2) << @intCast(flags & 7);
        if (at + n * 3 > b.len) return error.BadFile;
        for (0..n) |i| palette[i] = image.argb(255, b[at + i * 3], b[at + i * 3 + 1], b[at + i * 3 + 2]);
        at += n * 3;
    }
    if (at >= b.len) return error.BadFile;
    const min_code = b[at];
    if (min_code < 2 or min_code > 11) return error.BadFile;
    at += 1;
    // the sub-blocks joined:
    var data: std.ArrayListUnmanaged(u8) = .empty;
    defer data.deinit(a);
    while (at < b.len and b[at] != 0) {
        const n: usize = b[at];
        if (at + 1 + n > b.len) return error.BadFile;
        try data.appendSlice(a, b[at + 1 .. at + 1 + n]);
        at += 1 + n;
    }
    const idx = try a.alloc(u8, @as(usize, fw) * fh);
    defer a.free(idx);
    try lzw.decode(data.items, min_code, idx);
    const r = try oneLayer(a, @max(sw, fx + fw), @max(sh, fy + fh));
    errdefer r.doc.deinit();
    // interlaced: rows in four passes:
    const interlaced = flags & 0x40 != 0;
    var rows = try a.alloc(u16, fh);
    defer a.free(rows);
    if (interlaced) {
        var k: usize = 0;
        for ([_][2]u16{ .{ 0, 8 }, .{ 4, 8 }, .{ 2, 4 }, .{ 1, 2 } }) |pass| {
            var y = pass[0];
            while (y < fh) : (y += pass[1]) {
                rows[k] = y;
                k += 1;
            }
        }
    } else for (rows, 0..) |*y, i| {
        y.* = @intCast(i);
    }
    for (0..fh) |i| {
        for (0..fw) |x| {
            const c = idx[i * fw + x];
            if (transparent != null and c == transparent.?) continue;
            try put(r.doc, r.l, @intCast(fx + x), @intCast(fy + rows[i]), palette[c]);
        }
    }
    return r.doc;
}

// The picture as it's seen, a row after another (free it)
pub fn flatten(a: std.mem.Allocator, doc: *Doc) ![]u32 {
    for (doc.layers.items) |l| effects.update(a, doc, l);
    const w: usize = @intCast(doc.width);
    const px = try a.alloc(u32, w * @as(usize, @intCast(doc.height)));
    for (px, 0..) |*p, i| p.* = doc.pixel(@intCast(i % w), @intCast(i / w));
    return px;
}

pub const Format = enum { png, jpeg, bmp, gif };

// The composed picture as a file of that format
pub fn write(a: std.mem.Allocator, doc: *Doc, f: Format) ![]u8 {
    if (f == .png) return writePng(a, doc);
    const px = try flatten(a, doc);
    defer a.free(px);
    const w: u32 = @intCast(doc.width);
    const h: u32 = @intCast(doc.height);
    return switch (f) {
        .bmp => encoders.bmp(a, px, w, h),
        .gif => encoders.gif(a, px, w, h),
        .jpeg => encoders.jpeg(a, px, w, h, 90),
        .png => unreachable,
    };
}

pub fn writePng(a: std.mem.Allocator, doc: *Doc) ![]u8 {
    for (doc.layers.items) |l| effects.update(a, doc, l);
    var p = try zpng.Image.init(a, @intCast(doc.width), @intCast(doc.height));
    defer p.deinit(a);
    for (p.pixels, 0..) |*q, i| {
        const c = doc.pixel(@intCast(i % p.width), @intCast(i / p.width));
        const r: u16 = image.chan(c, 16);
        const g: u16 = image.chan(c, 8);
        const bl: u16 = image.chan(c, 0);
        const al: u16 = image.chan(c, 24);
        q.* = .{ r * 257, g * 257, bl * 257, al * 257 };
    }
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(a);
    try p.write(a, out.writer(a), .{ .bit_depth = 8, .color_type = .truecolor_alpha });
    return out.toOwnedSlice(a);
}

test "bmp and gif read" {
    const a = std.testing.allocator;
    // a 2 x 2 24-bit BMP, bottom up: red, green over blue, white:
    var bmp = [_]u8{0} ** (54 + 16);
    @memcpy(bmp[0..2], "BM");
    std.mem.writeInt(u32, bmp[10..14], 54, .little);
    std.mem.writeInt(u32, bmp[14..18], 40, .little);
    std.mem.writeInt(u32, bmp[18..22], 2, .little);
    std.mem.writeInt(u32, bmp[22..26], 2, .little);
    std.mem.writeInt(u16, bmp[28..30], 24, .little);
    @memcpy(bmp[54..60], &[_]u8{ 0xFF, 0, 0, 0xFF, 0xFF, 0xFF });
    @memcpy(bmp[62..68], &[_]u8{ 0, 0, 0xFF, 0, 0xFF, 0 });
    try std.testing.expectEqual(Kind.bmp, kindOf(&bmp));
    const d = try readBmp(a, &bmp);
    defer d.deinit();
    try std.testing.expectEqual(@as(u32, 0xFFFF0000), d.pixel(0, 0));
    try std.testing.expectEqual(@as(u32, 0xFF00FF00), d.pixel(1, 0));
    try std.testing.expectEqual(@as(u32, 0xFF0000FF), d.pixel(0, 1));
    // a 2 x 1 GIF: red, then index 1 (transparent):
    const gif = [_]u8{ 'G', 'I', 'F', '8', '9', 'a', 2, 0, 1, 0, 0x80, 0, 0, 0xFF, 0, 0, 0, 0, 0, 0x21, 0xF9, 4, 1, 0, 0, 1, 0, 0x2C, 0, 0, 0, 0, 2, 0, 1, 0, 0, 2, 2, 0x44, 0x0A, 0, 0x3B };
    try std.testing.expectEqual(Kind.gif, kindOf(&gif));
    const g = try readGif(a, &gif);
    defer g.deinit();
    try std.testing.expectEqual(@as(u32, 0xFFFF0000), g.pixel(0, 0));
    try std.testing.expectEqual(@as(u32, 0), g.pixel(1, 0));
}

test "bmp, gif and jpeg written, read back" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 37, 21);
    defer d.deinit();
    const l = try d.newLayer("L");
    try d.insertLayer(0, l);
    for (0..21) |y| for (0..37) |x| {
        const v: u32 = if (x < 5) 0 else image.argb(255, @intCast(x * 6), @intCast(y * 12), 200);
        try put(d, l, @intCast(x), @intCast(y), v);
    };
    // BMP: every pixel exact, the transparent ones too (32 bits):
    const b = try write(a, d, .bmp);
    defer a.free(b);
    const db = try readBmp(a, b);
    defer db.deinit();
    for (0..21) |y| for (0..37) |x| try std.testing.expectEqual(d.pixel(@intCast(x), @intCast(y)), db.pixel(@intCast(x), @intCast(y)));
    // GIF: about 600 colors here, 255 kept: close:
    const g = try write(a, d, .gif);
    defer a.free(g);
    const dg = try readGif(a, g);
    defer dg.deinit();
    try std.testing.expectEqual(@as(u32, 0), dg.pixel(2, 3));
    const want = d.pixel(20, 10);
    const got = dg.pixel(20, 10);
    for ([_]u5{ 0, 8, 16 }) |sh| {
        const diff = @abs(@as(i32, image.chan(want, sh)) - @as(i32, image.chan(got, sh)));
        if (diff > 16) std.debug.print("gif channel {d}: {X} vs {X}\n", .{ sh, want, got });
        try std.testing.expect(diff <= 16);
    }
    // JPEG: its markers (its pixels checked by other decoders):
    const j = try write(a, d, .jpeg);
    defer a.free(j);
    try std.testing.expectEqual(Kind.jpeg, kindOf(j));
    try std.testing.expect(std.mem.endsWith(u8, j, "\xFF\xD9"));
}

test "png round trip" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 70, 10);
    defer d.deinit();
    const l = try d.newLayer("L");
    try d.insertLayer(0, l);
    (try d.tileOf(l, 1, 0))[3 * 64 + 2] = 0x80123456;
    const png = try writePng(a, d);
    defer a.free(png);
    try std.testing.expectEqual(Kind.png, kindOf(png));
    const back = try readPng(a, png);
    defer back.deinit();
    try std.testing.expectEqual(@as(u32, 0x80123456), back.pixel(66, 3));
    try std.testing.expectEqual(@as(i32, 70), back.width);
}
