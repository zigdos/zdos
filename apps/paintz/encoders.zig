// BMP, GIF AND JPEG WRITTEN: a flat picture (straight ARGB, a row
// after another) into a file's bytes. BMP keeps alpha (32 bits) when
// any pixel isn't opaque; GIF has the picture's 255 commonest colors
// by median cut and one transparent; JPEG is baseline, 4:4:4.
const std = @import("std");

const Allocator = std.mem.Allocator;
const List = std.ArrayListUnmanaged(u8);

fn chan(c: u32, shift: u5) u8 {
    return @truncate(c >> shift);
}

fn put16(out: *List, a: Allocator, v: u16) !void {
    var b: [2]u8 = undefined;
    std.mem.writeInt(u16, &b, v, .little);
    try out.appendSlice(a, &b);
}

fn put32(out: *List, a: Allocator, v: u32) !void {
    var b: [4]u8 = undefined;
    std.mem.writeInt(u32, &b, v, .little);
    try out.appendSlice(a, &b);
}

// BMP: bottom up; 24 bits, or 32 with a V4 header's masks (alpha too)
pub fn bmp(a: Allocator, px: []const u32, w: u32, h: u32) ![]u8 {
    var alpha = false;
    for (px) |p| if (p >> 24 != 255) {
        alpha = true;
        break;
    };
    const bpp: u32 = if (alpha) 32 else 24;
    const stride = (w * bpp / 8 + 3) & ~@as(u32, 3);
    const header: u32 = if (alpha) 108 else 40;
    const at = 14 + header;
    var out: List = .empty;
    errdefer out.deinit(a);
    try out.appendSlice(a, "BM");
    try put32(&out, a, at + stride * h);
    try put32(&out, a, 0);
    try put32(&out, a, at);
    try put32(&out, a, header);
    try put32(&out, a, w);
    try put32(&out, a, h);
    try put16(&out, a, 1);
    try put16(&out, a, @intCast(bpp));
    try put32(&out, a, if (alpha) 3 else 0); // BI_BITFIELDS, BI_RGB
    try put32(&out, a, stride * h);
    try put32(&out, a, 2835); // 72 per inch
    try put32(&out, a, 2835);
    try put32(&out, a, 0);
    try put32(&out, a, 0);
    if (alpha) {
        try put32(&out, a, 0x00FF0000);
        try put32(&out, a, 0x0000FF00);
        try put32(&out, a, 0x000000FF);
        try put32(&out, a, 0xFF000000);
        try put32(&out, a, 0x73524742); // "sRGB"
        try out.appendNTimes(a, 0, 48); // endpoints, gammas
    }
    var y = h;
    while (y > 0) {
        y -= 1;
        const row = px[y * w ..][0..w];
        const start = out.items.len;
        for (row) |p| {
            try out.appendSlice(a, &.{ chan(p, 0), chan(p, 8), chan(p, 16) });
            if (alpha) try out.append(a, chan(p, 24));
        }
        try out.appendNTimes(a, 0, stride - (out.items.len - start));
    }
    return out.toOwnedSlice(a);
}

// GIF: the colors by median cut on 5-bit buckets
const Box = struct { lo: u32, hi: u32 }; // a range of the sorted colors

fn bucket(p: u32) u16 {
    return @intCast((@as(u32, chan(p, 19) & 31) << 10) | (@as(u32, chan(p, 11) & 31) << 5) | (chan(p, 3) & 31));
}

fn part(c: u16, which: u2) u8 {
    return @truncate((c >> (@as(u4, 2 - which) * 5)) & 31);
}

pub fn gif(a: Allocator, px: []const u32, w: u32, h: u32) ![]u8 {
    if (w > 65535 or h > 65535) return error.TooLarge;
    // the colors used, by count (alpha under half: transparent):
    const counts = try a.alloc(u32, 32768);
    defer a.free(counts);
    @memset(counts, 0);
    var any_clear = false;
    for (px) |p| {
        if (p >> 24 < 128) {
            any_clear = true;
            continue;
        }
        counts[bucket(p)] += 1;
    }
    var used: std.ArrayListUnmanaged(u16) = .empty;
    defer used.deinit(a);
    for (counts, 0..) |n, i| if (n > 0) try used.append(a, @intCast(i));
    const slots: usize = if (any_clear) 255 else 256;
    var boxes: std.ArrayListUnmanaged(Box) = .empty;
    defer boxes.deinit(a);
    if (used.items.len > 0) try boxes.append(a, .{ .lo = 0, .hi = @intCast(used.items.len) });
    // the box with the widest channel split at its median, until
    // there are enough
    while (boxes.items.len < slots) {
        var best: ?usize = null;
        var best_span: u32 = 0;
        var best_ch: u2 = 0;
        for (boxes.items, 0..) |b, bi| {
            if (b.hi - b.lo < 2) continue;
            for ([_]u2{ 0, 1, 2 }) |ch| {
                var lo: u8 = 31;
                var hi: u8 = 0;
                for (used.items[b.lo..b.hi]) |c| {
                    lo = @min(lo, part(c, ch));
                    hi = @max(hi, part(c, ch));
                }
                if (hi - lo > best_span or best == null) {
                    best = bi;
                    best_span = hi - lo;
                    best_ch = ch;
                }
            }
        }
        const bi = best orelse break;
        const b = boxes.items[bi];
        const S = struct {
            ch: u2,
            fn less(s: @This(), x: u16, y: u16) bool {
                return part(x, s.ch) < part(y, s.ch);
            }
        };
        std.mem.sort(u16, used.items[b.lo..b.hi], S{ .ch = best_ch }, S.less);
        // the median by pixels counted:
        var total: u64 = 0;
        for (used.items[b.lo..b.hi]) |c| total += counts[c];
        var run: u64 = 0;
        var mid = b.lo + 1;
        for (used.items[b.lo..b.hi], b.lo..) |c, k| {
            run += counts[c];
            if (run * 2 >= total) {
                mid = @intCast(@max(b.lo + 1, @min(k + 1, b.hi - 1)));
                break;
            }
        }
        boxes.items[bi] = .{ .lo = b.lo, .hi = mid };
        try boxes.append(a, .{ .lo = mid, .hi = b.hi });
    }
    // each box's color: its pixels' average; each bucket's index
    var palette: [256][3]u8 = @splat(.{ 0, 0, 0 });
    const index = try a.alloc(u8, 32768);
    defer a.free(index);
    @memset(index, 0);
    for (boxes.items, 0..) |b, bi| {
        var sum = [3]u64{ 0, 0, 0 };
        var n: u64 = 0;
        for (used.items[b.lo..b.hi]) |c| {
            const k = counts[c];
            for (0..3) |ch| sum[ch] += @as(u64, part(c, @intCast(ch))) * k;
            n += k;
            index[c] = @intCast(bi);
        }
        for (0..3) |ch| palette[bi][ch] = @intCast(@min(255, (sum[ch] * 255 + n * 31 / 2) / @max(1, n * 31)));
    }
    // (with transparency 255 boxes at most, the next index free):
    const clear_index: u8 = if (any_clear) @intCast(boxes.items.len) else 0;
    const colors = boxes.items.len + @intFromBool(any_clear);
    var bits: u3 = 0; // the table: 2 << bits entries
    while ((@as(usize, 2) << bits) < colors) bits += 1;
    var out: List = .empty;
    errdefer out.deinit(a);
    try out.appendSlice(a, "GIF89a");
    try put16(&out, a, @intCast(w));
    try put16(&out, a, @intCast(h));
    try out.appendSlice(a, &.{ 0x80 | @as(u8, bits), 0, 0 });
    for (0..(@as(usize, 2) << bits)) |i| try out.appendSlice(a, &palette[i]);
    if (any_clear) try out.appendSlice(a, &.{ 0x21, 0xF9, 4, 1, 0, 0, clear_index, 0 });
    try out.append(a, 0x2C);
    try put16(&out, a, 0);
    try put16(&out, a, 0);
    try put16(&out, a, @intCast(w));
    try put16(&out, a, @intCast(h));
    try out.append(a, 0);
    const pixels = try a.alloc(u8, px.len);
    defer a.free(pixels);
    for (px, pixels) |p, *o| o.* = if (p >> 24 < 128) clear_index else index[bucket(p)];
    const min_code: u8 = @max(2, @as(u8, bits) + 1);
    try out.append(a, min_code);
    try lzw(a, &out, pixels, min_code);
    try out.append(a, 0x3B);
    return out.toOwnedSlice(a);
}

// GIF's LZW, in sub-blocks of at most 255 bytes, the table cleared
// when full
fn lzw(a: Allocator, out: *List, data: []const u8, min_code: u8) !void {
    const clear: u16 = @as(u16, 1) << @intCast(min_code);
    const end = clear + 1;
    // (prefix code, byte) to code:
    var table = std.AutoHashMapUnmanaged(u32, u16){};
    defer table.deinit(a);
    var next = end + 1;
    var size: u5 = @intCast(min_code + 1);
    var chunk: [256]u8 = undefined;
    var blen: usize = 0;
    var acc: u32 = 0;
    var nbits: u5 = 0;
    const W = struct {
        fn code(o: *List, al: Allocator, blk: *[256]u8, bl: *usize, ac: *u32, nb: *u5, c: u16, sz: u5) !void {
            ac.* |= @as(u32, c) << nb.*;
            nb.* += sz;
            while (nb.* >= 8) {
                blk[1 + bl.*] = @truncate(ac.*);
                bl.* += 1;
                ac.* >>= 8;
                nb.* -= 8;
                if (bl.* == 255) {
                    blk[0] = 255;
                    try o.appendSlice(al, blk[0..256]);
                    bl.* = 0;
                }
            }
        }
    };
    try W.code(out, a, &chunk, &blen, &acc, &nbits, clear, size);
    if (data.len > 0) {
        var prefix: u16 = data[0];
        for (data[1..]) |c| {
            const key = (@as(u32, prefix) << 8) | c;
            if (table.get(key)) |code| {
                prefix = code;
                continue;
            }
            try W.code(out, a, &chunk, &blen, &acc, &nbits, prefix, size);
            if (next < 4096) {
                try table.put(a, key, next);
                // the next code needs a bit more:
                if (next == (@as(u16, 1) << @intCast(size)) and size < 12) size += 1;
                next += 1;
            } else {
                try W.code(out, a, &chunk, &blen, &acc, &nbits, clear, size);
                table.clearRetainingCapacity();
                next = end + 1;
                size = @intCast(min_code + 1);
            }
            prefix = c;
        }
        try W.code(out, a, &chunk, &blen, &acc, &nbits, prefix, size);
    }
    try W.code(out, a, &chunk, &blen, &acc, &nbits, end, size);
    if (nbits > 0) {
        chunk[1 + blen] = @truncate(acc);
        blen += 1;
    }
    if (blen > 0) {
        chunk[0] = @intCast(blen);
        try out.appendSlice(a, chunk[0 .. blen + 1]);
    }
    try out.append(a, 0);
}

// JPEG: baseline, Huffman tables of the standard (Annex K), 8 x 8
// blocks of Y, Cb, Cr each (no subsampling); transparent pixels
// over white
const zigzag = [64]u8{ 0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63 };
const luma_q = [64]u8{ 16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, 14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62, 18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92, 49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99 };
const chroma_q = [64]u8{ 17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99, 24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99 };
const dc_luma_bits = [16]u8{ 0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0 };
const dc_chroma_bits = [16]u8{ 0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0 };
const dc_values = [12]u8{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 };
const ac_luma_bits = [16]u8{ 0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7d };
const ac_luma_values = [162]u8{ 0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07, 0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xa1, 0x08, 0x23, 0x42, 0xb1, 0xc1, 0x15, 0x52, 0xd1, 0xf0, 0x24, 0x33, 0x62, 0x72, 0x82, 0x09, 0x0a, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x25, 0x26, 0x27, 0x28, 0x29, 0x2a, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe1, 0xe2, 0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa };
const ac_chroma_bits = [16]u8{ 0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77 };
const ac_chroma_values = [162]u8{ 0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71, 0x13, 0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91, 0xa1, 0xb1, 0xc1, 0x09, 0x23, 0x33, 0x52, 0xf0, 0x15, 0x62, 0x72, 0xd1, 0x0a, 0x16, 0x24, 0x34, 0xe1, 0x25, 0xf1, 0x17, 0x18, 0x19, 0x1a, 0x26, 0x27, 0x28, 0x29, 0x2a, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe2, 0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa };

// A Huffman table's codes by symbol, from its counts and values
const Codes = struct {
    code: [256]u16 = @splat(0),
    len: [256]u8 = @splat(0),

    fn of(bits: []const u8, values: []const u8) Codes {
        var t: Codes = .{};
        var code: u16 = 0;
        var k: usize = 0;
        for (bits, 1..) |n, l| {
            for (0..n) |_| {
                t.code[values[k]] = code;
                t.len[values[k]] = @intCast(l);
                code += 1;
                k += 1;
            }
            code <<= 1;
        }
        return t;
    }
};

const Bits = struct {
    out: *List,
    a: Allocator,
    acc: u32 = 0,
    n: u5 = 0,

    fn put(b: *Bits, v: u32, len: u5) !void {
        var i = len;
        while (i > 0) {
            i -= 1;
            b.acc = (b.acc << 1) | ((v >> i) & 1);
            b.n += 1;
            if (b.n == 8) {
                const byte: u8 = @truncate(b.acc);
                try b.out.append(b.a, byte);
                // a 0xFF byte is followed by 0 (it isn't a marker):
                if (byte == 0xFF) try b.out.append(b.a, 0);
                b.acc = 0;
                b.n = 0;
            }
        }
    }

    fn flush(b: *Bits) !void {
        // the last byte padded with ones:
        while (b.n != 0) try b.put(1, 1);
    }
};

// A value's size category and its bits (negatives one less)
fn category(v: i32) struct { size: u5, bits: u32 } {
    const m: u32 = @abs(v);
    var size: u5 = 0;
    while ((m >> size) != 0) size += 1;
    const bits: u32 = if (v < 0) @bitCast(v - 1) else @intCast(v);
    return .{ .size = size, .bits = if (size == 0) 0 else bits & ((@as(u32, 1) << size) - 1) };
}

fn scaled(q: []const u8, quality: u32) [64]u8 {
    const s: u32 = if (quality < 50) 5000 / quality else 200 - quality * 2;
    var out: [64]u8 = undefined;
    for (q, 0..) |v, i| out[i] = @intCast(std.math.clamp((@as(u32, v) * s + 50) / 100, 1, 255));
    return out;
}

fn segment(out: *List, a: Allocator, marker: u8, body: []const u8) !void {
    try out.appendSlice(a, &.{ 0xFF, marker });
    var b: [2]u8 = undefined;
    std.mem.writeInt(u16, &b, @intCast(body.len + 2), .big);
    try out.appendSlice(a, &b);
    try out.appendSlice(a, body);
}

fn huffSegment(out: *List, a: Allocator, class_id: u8, bits: []const u8, values: []const u8) !void {
    var body: [1 + 16 + 162]u8 = undefined;
    body[0] = class_id;
    @memcpy(body[1..17], bits);
    @memcpy(body[17..][0..values.len], values);
    try segment(out, a, 0xC4, body[0 .. 17 + values.len]);
}

// One 8 x 8 block: forward DCT, quantized, coded; dc: the last DC
fn block(bw: *Bits, data: *const [64]f32, q: *const [64]u8, dc: *i32, dct: *const Codes, act: *const Codes) !void {
    var coef: [64]i32 = undefined;
    for (0..8) |v| for (0..8) |u| {
        var sum: f32 = 0;
        for (0..8) |y| for (0..8) |x| {
            sum += data[y * 8 + x] *
                @cos(@as(f32, @floatFromInt((2 * x + 1) * u)) * std.math.pi / 16) *
                @cos(@as(f32, @floatFromInt((2 * y + 1) * v)) * std.math.pi / 16);
        };
        const cu: f32 = if (u == 0) 1.0 / @sqrt(2.0) else 1;
        const cv: f32 = if (v == 0) 1.0 / @sqrt(2.0) else 1;
        const f = 0.25 * cu * cv * sum;
        coef[v * 8 + u] = @intFromFloat(@round(f / @as(f32, @floatFromInt(q[v * 8 + u]))));
    };
    // DC as the difference from the last block's:
    const diff = coef[0] - dc.*;
    dc.* = coef[0];
    const d = category(diff);
    try bw.put(dct.code[d.size], @intCast(dct.len[d.size]));
    if (d.size > 0) try bw.put(d.bits, d.size);
    var run: u32 = 0;
    for (1..64) |k| {
        const v = coef[zigzag[k]];
        if (v == 0) {
            run += 1;
            continue;
        }
        while (run > 15) {
            try bw.put(act.code[0xF0], @intCast(act.len[0xF0]));
            run -= 16;
        }
        const c = category(v);
        const sym: u8 = @intCast((run << 4) | c.size);
        try bw.put(act.code[sym], @intCast(act.len[sym]));
        try bw.put(c.bits, c.size);
        run = 0;
    }
    if (run > 0) try bw.put(act.code[0], @intCast(act.len[0]));
}

pub fn jpeg(a: Allocator, px: []const u32, w: u32, h: u32, quality: u32) ![]u8 {
    if (w > 65535 or h > 65535) return error.TooLarge;
    const ql = scaled(&luma_q, std.math.clamp(quality, 1, 100));
    const qc = scaled(&chroma_q, std.math.clamp(quality, 1, 100));
    var out: List = .empty;
    errdefer out.deinit(a);
    try out.appendSlice(a, &.{ 0xFF, 0xD8 });
    try segment(&out, a, 0xE0, &.{ 'J', 'F', 'I', 'F', 0, 1, 1, 0, 0, 1, 0, 1, 0, 0 });
    var dqt: [130]u8 = undefined;
    dqt[0] = 0;
    for (0..64) |i| dqt[1 + i] = ql[zigzag[i]];
    dqt[65] = 1;
    for (0..64) |i| dqt[66 + i] = qc[zigzag[i]];
    try segment(&out, a, 0xDB, &dqt);
    try segment(&out, a, 0xC0, &.{ 8, @intCast(h >> 8), @truncate(h), @intCast(w >> 8), @truncate(w), 3, 1, 0x11, 0, 2, 0x11, 1, 3, 0x11, 1 });
    try huffSegment(&out, a, 0x00, &dc_luma_bits, &dc_values);
    try huffSegment(&out, a, 0x10, &ac_luma_bits, &ac_luma_values);
    try huffSegment(&out, a, 0x01, &dc_chroma_bits, &dc_values);
    try huffSegment(&out, a, 0x11, &ac_chroma_bits, &ac_chroma_values);
    try segment(&out, a, 0xDA, &.{ 3, 1, 0x00, 2, 0x11, 3, 0x11, 0, 63, 0 });
    const dcl = Codes.of(&dc_luma_bits, &dc_values);
    const acl = Codes.of(&ac_luma_bits, &ac_luma_values);
    const dcc = Codes.of(&dc_chroma_bits, &dc_values);
    const acc = Codes.of(&ac_chroma_bits, &ac_chroma_values);
    var bw: Bits = .{ .out = &out, .a = a };
    var dc = [3]i32{ 0, 0, 0 };
    var by: u32 = 0;
    while (by < h) : (by += 8) {
        var bx: u32 = 0;
        while (bx < w) : (bx += 8) {
            var ys: [64]f32 = undefined;
            var cbs: [64]f32 = undefined;
            var crs: [64]f32 = undefined;
            for (0..8) |y| for (0..8) |x| {
                // past the edge: the edge's pixels again:
                const sx = @min(bx + x, w - 1);
                const sy = @min(by + y, h - 1);
                const p = px[sy * w + sx];
                const al: f32 = @floatFromInt(p >> 24);
                const k = al / 255;
                const r = @as(f32, @floatFromInt(chan(p, 16))) * k + 255 * (1 - k);
                const g = @as(f32, @floatFromInt(chan(p, 8))) * k + 255 * (1 - k);
                const b = @as(f32, @floatFromInt(chan(p, 0))) * k + 255 * (1 - k);
                ys[y * 8 + x] = 0.299 * r + 0.587 * g + 0.114 * b - 128;
                cbs[y * 8 + x] = -0.168736 * r - 0.331264 * g + 0.5 * b;
                crs[y * 8 + x] = 0.5 * r - 0.418688 * g - 0.081312 * b;
            };
            try block(&bw, &ys, &ql, &dc[0], &dcl, &acl);
            try block(&bw, &cbs, &qc, &dc[1], &dcc, &acc);
            try block(&bw, &crs, &qc, &dc[2], &dcc, &acc);
        }
    }
    try bw.flush();
    try out.appendSlice(a, &.{ 0xFF, 0xD9 });
    return out.toOwnedSlice(a);
}
