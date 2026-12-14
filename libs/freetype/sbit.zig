// Embedded bitmaps: the strikes of EBLC/EBDT (bloc/bdat, CBLC/CBDT)
// and sbix, as ttsbit.c in FreeType reads them.
// Built without PNG, as FreeType can be: PNG glyphs (CBDT 17-19,
// sbix) are an unimplemented feature.
const std = @import("std");
const t = @import("types.zig");
const sfnt = @import("sfnt.zig");
const calc = @import("calc.zig");
const Source = @import("source.zig").Source;
const Bytes = @import("source.zig").Bytes;
const u16At = sfnt.u16At;
const u32At = sfnt.u32At;
const tag = t.tag;

pub const Kind = enum { eblc, cblc, sbix };

pub const Error = error{
    MissingBitmap,
    InvalidComposite,
    InvalidTable,
    InvalidFormat,
    InvalidArgument,
    Unimplemented,
    UnknownFormat,
    OutOfMemory,
    ReadFailed,
};

pub fn errCode(e: Error) t.Err {
    return switch (e) {
        error.MissingBitmap => t.err_missing_bitmap,
        error.InvalidComposite => t.err_invalid_composite,
        error.InvalidTable => t.err_invalid_table,
        error.InvalidFormat => t.err_invalid_format,
        error.InvalidArgument => t.err_invalid_argument,
        error.Unimplemented => t.err_unimplemented,
        error.UnknownFormat => t.err_unknown_format,
        error.OutOfMemory => t.err_out_of_memory,
        error.ReadFailed => t.err_invalid_stream_read,
    };
}

// The metrics of a glyph in its strike, in pixels
pub const Metrics = struct {
    width: u16 = 0,
    height: u16 = 0,
    hori_x: i16 = 0,
    hori_y: i16 = 0,
    hori_adv: u16 = 0,
    vert_x: i16 = 0,
    vert_y: i16 = 0,
    vert_adv: u16 = 0,
};

// The bitmap of a glyph; buf (pitch * rows, zeroed): freed by the caller
pub const Image = struct { m: Metrics = .{}, bm: t.Bitmap = .{}, buf: ?[]u8 = null };

pub const Sbit = struct {
    kind: Kind,
    index: Bytes, // EBLC / CBLC whole, or the sbix header and strike offsets
    data_off: u64 = 0, // EBDT / CBDT, or the sbix table
    data_len: u64 = 0,
    count: u32 = 0, // strikes in the table
    overlay: bool = false, // sbix flags 3
    map: []u32 = &.{}, // available_sizes index to strike
    sizes: []t.BitmapSize = &.{},

    pub fn deinit(self: *Sbit, a: std.mem.Allocator) void {
        self.index.free(a);
        a.free(self.map);
        a.free(self.sizes);
    }

    // The bitmap tables of the font, CBLC first, then EBLC, bloc, and sbix;
    // null without one (or one FreeType rejects)
    pub fn init(a: std.mem.Allocator, font: *const sfnt.Font) !?Sbit {
        const src = font.src;
        var kind: Kind = .cblc;
        const e = font.entry(tag("CBLC")) orelse blk: {
            kind = .eblc;
            break :blk font.entry(tag("EBLC")) orelse font.entry(tag("bloc")) orelse {
                kind = .sbix;
                break :blk font.entry(tag("sbix")) orelse return null;
            };
        };
        if (e.len < 8) return null;
        var s: Sbit = .{ .kind = kind, .index = undefined };
        if (kind == .sbix) {
            const h = src.get(a, e.off, 8) catch |x| return if (x == error.OutOfMemory) x else null;
            const version = u16At(h.data, 0);
            const flags = u16At(h.data, 2);
            const n = u32At(h.data, 4);
            h.free(a);
            if (version < 1 or !(flags == 1 or flags == 3) or n >= 0x10000) return null;
            s.overlay = flags == 3;
            var count = n;
            if (8 + 4 * @as(u64, count) > e.len) count = (e.len - 8) / 4;
            s.index = src.get(a, e.off, 8 + 4 * @as(usize, count)) catch |x| return if (x == error.OutOfMemory) x else null;
            s.count = count;
            s.data_off = e.off;
            s.data_len = e.len;
            return s;
        }
        s.index = src.get(a, e.off, e.len) catch |x| return if (x == error.OutOfMemory) x else null;
        const d = s.index.data;
        const version = u32At(d, 0);
        const n = u32At(d, 4);
        if (version & 0xFFFF0000 != 0x00020000 and version & 0xFFFF != 0x0200 and
            version & 0xFFFF0000 != 0x00030000 and version & 0xFFFF != 0x0300)
        {
            s.index.free(a);
            return null;
        }
        if (n >= 0x10000) {
            s.index.free(a);
            return null;
        }
        var count = n;
        if (8 + 48 * @as(u64, count) > e.len) count = (e.len - 8) / 48;
        s.count = count;
        const data = font.entry(tag("CBDT")) orelse font.entry(tag("EBDT")) orelse font.entry(tag("bdat"));
        if (data) |x| {
            s.data_off = x.off;
            s.data_len = x.len;
        }
        if (s.data_len == 0) s.count = 0;
        return s;
    }

    // available_sizes and the map to strikes: those with a ppem
    pub fn buildSizes(self: *Sbit, a: std.mem.Allocator, font: *const sfnt.Font) !void {
        if (self.count == 0) return;
        var em: i64 = font.upem;
        var avg: i64 = font.tt_os2.xAvgCharWidth;
        if (em == 0 or !font.hasOs2()) {
            avg = 1;
            em = 1;
        }
        const sizes = try a.alloc(t.BitmapSize, self.count);
        errdefer a.free(sizes);
        const map = try a.alloc(u32, self.count);
        errdefer a.free(map);
        var n: usize = 0;
        for (0..self.count) |i| {
            const m = self.strikeMetrics(a, font, @intCast(i)) catch continue;
            sizes[n] = .{
                .height = @truncate(m.height >> 6),
                .width = @truncate(@divTrunc(avg * m.x_ppem + @divTrunc(em, 2), em)),
                .x_ppem = @as(t.Pos, m.x_ppem) << 6,
                .y_ppem = @as(t.Pos, m.y_ppem) << 6,
                .size = @as(t.Pos, m.y_ppem) << 6,
            };
            if (m.x_ppem != 0 and m.y_ppem != 0) {
                map[n] = @intCast(i);
                n += 1;
            }
        }
        if (n == 0) {
            a.free(sizes);
            a.free(map);
            return;
        }
        self.sizes = sizes[0..n];
        self.map = map[0..n];
    }

    // The size metrics of a strike (strike: its index in the table)
    pub fn strikeMetrics(self: *const Sbit, a: std.mem.Allocator, font: *const sfnt.Font, strike: u32) Error!t.SizeMetrics {
        if (strike >= self.count) return error.InvalidArgument;
        var m: t.SizeMetrics = .{};
        const upem: i64 = font.upem;
        if (self.kind == .sbix) {
            const off = u32At(self.index.data, 8 + 4 * @as(usize, strike));
            if (@as(u64, off) + 4 > self.data_len) return error.InvalidFormat;
            const h = try font.src.get(a, self.data_off + off, 4);
            const ppem = u16At(h.data, 0);
            h.free(a);
            m.x_ppem = ppem;
            m.y_ppem = ppem;
            const scale = calc.divFix(@as(i64, ppem) * 64, upem);
            const hh = font.tt_hhea;
            m.ascender = @intCast(calc.mulFix(hh.Ascender, scale));
            m.descender = @intCast(calc.mulFix(hh.Descender, scale));
            m.height = @intCast(calc.mulFix(@as(i64, hh.Ascender) - hh.Descender + hh.Line_Gap, scale));
            m.max_advance = @intCast(calc.mulFix(hh.advance_Width_Max, scale));
            m.x_scale = @intCast(scale);
            m.y_scale = @intCast(scale);
            return m;
        }
        const d = self.index.data;
        const s = 8 + 48 * @as(usize, strike);
        if (s + 48 > d.len) return error.InvalidFormat;
        const at = d[s..][0..48];
        m.x_ppem = at[44];
        m.y_ppem = at[45];
        const sc = struct {
            fn c(b: u8) i64 {
                return @as(i8, @bitCast(b));
            }
        }.c;
        var asc: i64 = sc(at[16]) * 64;
        var desc: i64 = sc(at[17]) * 64;
        const before = sc(at[24]);
        const after = sc(at[25]);
        if (desc > 0) {
            if (after < 0) desc = -desc;
        } else if (desc == 0 and asc == 0) {
            if (before != 0 or after != 0) {
                asc = before * 64;
                desc = after * 64;
            } else {
                asc = @as(i64, m.y_ppem) * 64;
                desc = 0;
            }
        }
        var height = asc - desc;
        if (height == 0) {
            height = @as(i64, m.y_ppem) * 64;
            desc = asc - height;
        }
        m.ascender = @intCast(asc);
        m.descender = @intCast(desc);
        m.height = @intCast(height);
        m.max_advance = @intCast((sc(at[22]) + at[18] + sc(at[23])) * 64);
        m.x_scale = @intCast(calc.divFix(@as(i64, m.x_ppem) * 64, upem));
        m.y_scale = @intCast(calc.divFix(@as(i64, m.y_ppem) * 64, upem));
        return m;
    }

    // Glyph gid of available size `size` (the FreeType strike index)
    pub fn load(self: *const Sbit, a: std.mem.Allocator, font: *const sfnt.Font, size: u32, gid: u32, metrics_only: bool) Error!Image {
        const strike = self.map[size];
        if (self.kind == .sbix) return self.loadSbix(a, font, strike, gid);
        var d: Decoder = .{ .s = self, .a = a, .src = font.src };
        errdefer if (d.img.buf) |b| a.free(b);
        const idx = self.index.data;
        const at = 8 + 48 * @as(usize, strike);
        if (at + 3 * 4 + 34 + 1 > idx.len) return error.InvalidFormat;
        d.array = u32At(idx, at);
        d.ranges = u32At(idx, at + 8);
        d.depth = idx[at + 46];
        if (d.array > idx.len or d.ranges > (idx.len - d.array) / 8) return error.InvalidFormat;
        try d.image(gid, 0, 0, 0, metrics_only);
        return d.img;
    }

    fn loadSbix(self: *const Sbit, a: std.mem.Allocator, font: *const sfnt.Font, strike: u32, gid_in: u32) Error!Image {
        var gid = gid_in;
        const off: u64 = u32At(self.index.data, 8 + 4 * @as(usize, strike));
        var depth: u32 = 0;
        while (true) {
            if (gid > font.num_glyphs) return error.InvalidArgument;
            if (off >= self.data_len or self.data_len - off < 4 + @as(u64, gid) * 4 + 8) return error.InvalidFormat;
            const r = try font.src.get(a, self.data_off + off + 4 + @as(u64, gid) * 4, 8);
            const start = u32At(r.data, 0);
            const end = u32At(r.data, 4);
            r.free(a);
            if (start == end) return error.MissingBitmap;
            if (start > end or end - start < 8 or self.data_len - off < end) return error.InvalidFormat;
            const g = try font.src.get(a, self.data_off + off + start, 10);
            defer g.free(a);
            const kind = u32At(g.data, 4);
            if (kind == tag("flip") or kind == tag("dupe")) {
                if (depth >= 4) return error.InvalidFormat;
                depth += 1;
                gid = u16At(g.data, 8);
                continue;
            }
            if (kind == tag("jpg ") or kind == tag("tiff") or kind == tag("rgbl")) return error.UnknownFormat;
            return error.Unimplemented; // PNG (and anything else)
        }
    }
};

// The FreeType decoder: one image, or a composite of images placed
// into its bitmap
const Decoder = struct {
    s: *const Sbit,
    a: std.mem.Allocator,
    src: *const Source,
    array: u32 = 0, // the index subtable array of the strike, in the table
    ranges: u32 = 0,
    depth: u8 = 0,
    loaded: bool = false, // metrics read
    allocated: bool = false,
    img: Image = .{},

    fn readMetrics(d: *Decoder, p: []const u8, at: *usize, big: bool) bool {
        if (at.* + 5 > p.len) return false;
        const m = &d.img.m;
        const b = p[at.*..];
        m.height = b[0];
        m.width = b[1];
        m.hori_x = @as(i8, @bitCast(b[2]));
        m.hori_y = @as(i8, @bitCast(b[3]));
        m.hori_adv = b[4];
        at.* += 5;
        if (big) {
            if (at.* + 3 > p.len) return false;
            const v = p[at.*..];
            m.vert_x = @as(i8, @bitCast(v[0]));
            m.vert_y = @as(i8, @bitCast(v[1]));
            m.vert_adv = v[2];
            at.* += 3;
        } else {
            m.vert_x = 0;
            m.vert_y = 0;
            m.vert_adv = 0;
        }
        d.loaded = true;
        return true;
    }

    fn alloc(d: *Decoder, metrics_only: bool) Error!void {
        if (!d.loaded) return error.InvalidArgument;
        const bm = &d.img.bm;
        const w: u32 = d.img.m.width;
        bm.width = w;
        bm.rows = d.img.m.height;
        switch (d.depth) {
            1 => {
                bm.pixel_mode = t.pixel_mono;
                bm.pitch = @intCast((w + 7) >> 3);
                bm.num_grays = 2;
            },
            2 => {
                bm.pixel_mode = t.pixel_gray2;
                bm.pitch = @intCast((w + 3) >> 2);
                bm.num_grays = 4;
            },
            4 => {
                bm.pixel_mode = t.pixel_gray4;
                bm.pitch = @intCast((w + 1) >> 1);
                bm.num_grays = 16;
            },
            8 => {
                bm.pixel_mode = t.pixel_gray;
                bm.pitch = @intCast(w);
                bm.num_grays = 256;
            },
            32 => {
                bm.pixel_mode = t.pixel_bgra;
                bm.pitch = @intCast(w * 4);
                bm.num_grays = 256;
            },
            else => return error.InvalidFormat,
        }
        if (metrics_only) return;
        const n = @as(usize, @intCast(bm.pitch)) * bm.rows;
        if (n != 0) {
            const buf = try d.a.alloc(u8, n);
            @memset(buf, 0);
            d.img.buf = buf;
            bm.buffer = buf.ptr;
            d.allocated = true;
        }
    }

    // The index subtable entry of gid, then its image
    fn image(d: *Decoder, gid: u32, x: i32, y: i32, recurse: u32, metrics_only: bool) Error!void {
        const idx = d.s.index.data;
        if (recurse > 100) return error.InvalidTable;
        var p: usize = d.array;
        var start: u32 = 0;
        var off: u32 = 0;
        var found = false;
        for (0..d.ranges) |_| {
            start = u16At(idx, p);
            const end = u16At(idx, p + 2);
            if (gid >= start and gid <= end) {
                off = u32At(idx, p + 4);
                found = true;
                break;
            }
            p += 8;
        }
        if (!found) return missing(recurse);
        if (off > idx.len - d.array) return error.InvalidTable;
        p = d.array + off;
        if (p + 8 > idx.len) return missing(recurse);
        const index_format = u16At(idx, p);
        const image_format = u16At(idx, p + 2);
        const data_off = u32At(idx, p + 4);
        p += 8;
        var img_start: u64 = 0;
        var img_end: u64 = 0;
        const k: u64 = gid - start;
        switch (index_format) {
            1 => {
                p += @intCast(4 * k);
                if (p + 8 > idx.len) return missing(recurse);
                img_start = u32At(idx, p);
                img_end = u32At(idx, p + 4);
                if (img_start == img_end) return missing(recurse);
            },
            2 => {
                if (p + 12 > idx.len) return missing(recurse);
                const size = u32At(idx, p);
                p += 4;
                if (!d.readMetrics(idx, &p, true)) return missing(recurse);
                img_start = size * k;
                img_end = img_start + size;
            },
            3 => {
                p += @intCast(2 * k);
                if (p + 4 > idx.len) return missing(recurse);
                img_start = u16At(idx, p);
                img_end = u16At(idx, p + 2);
                if (img_start == img_end) return missing(recurse);
            },
            4 => {
                if (p + 4 > idx.len) return missing(recurse);
                const n = u32At(idx, p);
                p += 4;
                if (p + 4 > idx.len or n > ((idx.len - p) >> 2) - 1) return missing(recurse);
                var i: u32 = 0;
                while (i < n) : (i += 1) {
                    if (u16At(idx, p) == gid) {
                        img_start = u16At(idx, p + 2);
                        img_end = u16At(idx, p + 6);
                        break;
                    }
                    p += 4;
                }
                if (i >= n) return missing(recurse);
            },
            5, 19 => {
                if (p + 16 > idx.len) return missing(recurse);
                const size = u32At(idx, p);
                p += 4;
                if (!d.readMetrics(idx, &p, true)) return missing(recurse);
                const n = u32At(idx, p);
                p += 4;
                if (n > (idx.len - p) >> 1) return missing(recurse);
                var i: u32 = 0;
                while (i < n) : (i += 1) {
                    if (u16At(idx, p) == gid) break;
                    p += 2;
                }
                if (i >= n) return missing(recurse);
                img_start = @as(u64, size) * i;
                img_end = img_start + size;
            },
            else => return missing(recurse),
        }
        if (img_start > img_end) return missing(recurse);
        return d.bitmap(image_format, data_off + img_start, img_end - img_start, x, y, recurse, metrics_only);
    }

    fn missing(recurse: u32) Error {
        return if (recurse != 0) error.InvalidComposite else error.MissingBitmap;
    }

    fn bitmap(d: *Decoder, format: u16, start: u64, size: u64, x: i32, y: i32, recurse: u32, metrics_only: bool) Error!void {
        if (size == 0 or start + size > d.s.data_len) return error.InvalidArgument;
        const data = try d.src.get(d.a, d.s.data_off + start, @intCast(size));
        defer data.free(d.a);
        const p = data.data;
        var at: usize = 0;
        const ok = switch (format) {
            1, 2, 8, 17 => d.readMetrics(p, &at, false),
            6, 7, 9, 18 => d.readMetrics(p, &at, true),
            else => true,
        };
        if (!ok) return error.InvalidArgument;
        const Loader = enum { byte, bit, compound };
        const loader: Loader = switch (format) {
            1, 6 => .byte,
            2, 7 => blk: {
                const w: u32 = d.img.m.width;
                const h: u32 = d.img.m.height;
                const bit_size = (w * h + 7) >> 3;
                const byte_size = h * ((w + 7) >> 3);
                break :blk if (bit_size < byte_size and byte_size == p.len - at) .byte else .bit;
            },
            5 => .bit,
            8, 9 => blk: {
                if (format == 8) {
                    if (at + 1 > p.len) return;
                    at += 1;
                }
                break :blk .compound;
            },
            17, 18, 19 => return error.Unimplemented,
            else => return error.InvalidTable,
        };
        if (!d.allocated) try d.alloc(metrics_only);
        if (metrics_only) return;
        const rest = p[at..];
        switch (loader) {
            .byte => try d.byteAligned(rest, x, y),
            .bit => try d.bitAligned(rest, x, y),
            .compound => try d.compound(rest, x, y, recurse),
        }
    }

    fn byteAligned(d: *Decoder, p: []const u8, x_in: i32, y: i32) Error!void {
        const bm = &d.img.bm;
        const line0 = bm.buffer orelse return;
        const pitch: usize = @intCast(bm.pitch);
        const w: i32 = d.img.m.width;
        const h: i32 = d.img.m.height;
        const line_bits: i32 = w * d.depth;
        if (x_in < 0 or @as(u32, @intCast(x_in + w)) > bm.width or y < 0 or @as(u32, @intCast(y + h)) > bm.rows)
            return error.InvalidFormat;
        if (@as(usize, @intCast((line_bits + 7) >> 3)) * @as(usize, @intCast(h)) > p.len) return error.InvalidFormat;
        var line = line0 + @as(usize, @intCast(y)) * pitch + @as(usize, @intCast(x_in >> 3));
        const x: u5 = @intCast(x_in & 7);
        var q: usize = 0;
        var row: i32 = h;
        while (row > 0) : ({
            row -= 1;
            line += pitch;
        }) {
            var o: usize = 0;
            var bits = line_bits;
            if (x == 0) {
                while (bits >= 8) : (bits -= 8) {
                    line[o] |= p[q];
                    q += 1;
                    o += 1;
                }
                if (bits > 0) {
                    line[o] |= @truncate(p[q] & (@as(u32, 0xFF00) >> @intCast(bits)));
                    q += 1;
                }
            } else {
                var v: u32 = 0;
                while (bits >= 8) : (bits -= 8) {
                    v |= p[q];
                    q += 1;
                    line[o] |= @truncate(v >> x);
                    o += 1;
                    v <<= 8;
                }
                if (bits > 0) {
                    v |= p[q] & (@as(u32, 0xFF00) >> @intCast(bits));
                    q += 1;
                }
                line[o] |= @truncate(v >> x);
                if (@as(i32, x) + bits > 8) {
                    o += 1;
                    v <<= 8;
                    line[o] |= @truncate(v >> x);
                }
            }
        }
    }

    fn bitAligned(d: *Decoder, p: []const u8, x_in: i32, y: i32) Error!void {
        const bm = &d.img.bm;
        const pitch: usize = @intCast(bm.pitch);
        const w: i32 = d.img.m.width;
        const h: i32 = d.img.m.height;
        const line_bits: i32 = w * d.depth;
        if (x_in < 0 or @as(u32, @intCast(x_in + w)) > bm.width or y < 0 or @as(u32, @intCast(y + h)) > bm.rows)
            return error.InvalidFormat;
        if (@as(usize, @intCast((line_bits * h + 7) >> 3)) > p.len) return error.InvalidFormat;
        if (line_bits == 0 or h == 0) return;
        const line0 = bm.buffer orelse return;
        var line = line0 + @as(usize, @intCast(y)) * pitch + @as(usize, @intCast(x_in >> 3));
        const x: i32 = x_in & 7;
        var q: usize = 0;
        // rval kept to 16 bits, as an FT_UShort in FreeType:
        var rval: u32 = 0;
        var nbits: i32 = 0;
        var row: i32 = h;
        while (row > 0) : ({
            row -= 1;
            line += pitch;
        }) {
            var o: usize = 0;
            var bits = line_bits;
            if (x != 0) {
                bits = @min(line_bits, 8 - x);
                if (row == h) {
                    rval = p[q];
                    q += 1;
                    nbits = x;
                } else if (nbits < bits) {
                    if (q < p.len) {
                        rval |= p[q];
                        q += 1;
                    }
                    nbits += 8 - bits;
                } else {
                    rval >>= 8;
                    nbits -= bits;
                }
                const mask = (~(@as(u32, 0xFF) << @intCast(bits))) << @intCast(8 - bits - x);
                line[o] |= @truncate(((rval >> @intCast(nbits)) & 0xFF) & mask);
                o += 1;
                rval = (rval << 8) & 0xFFFF;
                bits = line_bits - bits;
            }
            while (bits >= 8) : (bits -= 8) {
                rval |= p[q];
                q += 1;
                line[o] |= @truncate((rval >> @intCast(nbits)) & 0xFF);
                o += 1;
                rval = (rval << 8) & 0xFFFF;
            }
            if (bits > 0) {
                const mask = @as(u32, 0xFF00) >> @intCast(bits);
                if (nbits < bits) {
                    if (q < p.len) {
                        rval |= p[q];
                        q += 1;
                    }
                    line[o] |= @truncate(((rval >> @intCast(nbits)) & 0xFF) & mask);
                    nbits += 8 - bits;
                    rval = (rval << 8) & 0xFFFF;
                } else {
                    line[o] |= @truncate(((rval >> @intCast(nbits)) & 0xFF) & mask);
                    nbits -= bits;
                }
            }
        }
    }

    fn compound(d: *Decoder, p: []const u8, x: i32, y: i32, recurse: u32) Error!void {
        const keep = d.img.m;
        if (p.len < 2) return error.InvalidFormat;
        const n = u16At(p, 0);
        if (2 + 4 * @as(usize, n) > p.len) return error.InvalidFormat;
        for (0..n) |i| {
            const c = p[2 + 4 * i ..];
            const gid = u16At(c, 0);
            const dx: i32 = @as(i8, @bitCast(c[2]));
            const dy: i32 = @as(i8, @bitCast(c[3]));
            try d.image(gid, x + dx, y + dy, recurse + 1, false);
        }
        // truncated to bytes and chars, as in FreeType:
        d.img.m = .{
            .hori_x = @as(i8, @truncate(keep.hori_x)),
            .hori_y = @as(i8, @truncate(keep.hori_y)),
            .hori_adv = @as(u8, @truncate(keep.hori_adv)),
            .vert_x = @as(i8, @truncate(keep.vert_x)),
            .vert_y = @as(i8, @truncate(keep.vert_y)),
            .vert_adv = @as(u8, @truncate(keep.vert_adv)),
            .width = @as(u8, @truncate(d.img.bm.width)),
            .height = @as(u8, @truncate(d.img.bm.rows)),
        };
    }
};

// A premultiplied BGRA bitmap as 8-bit coverage (as FT_Bitmap_Convert):
// luminosity with a gamma of 2, then alpha
pub fn grayOf(bgra: []const u8) u8 {
    const a: u32 = bgra[3];
    if (a == 0) return 0;
    const b: u32 = bgra[0];
    const g: u32 = bgra[1];
    const r: u32 = bgra[2];
    const l = (4731 * b * b + 46868 * g * g + 13937 * r * r) >> 16;
    return @intCast(a - l / a);
}
