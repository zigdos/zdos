// SFNT files: the table directory, metrics, names, and character maps
const std = @import("std");
const t = @import("types.zig");
const tag = t.tag;
const names = @import("names.zig");
const Source = @import("source.zig").Source;
const Bytes = @import("source.zig").Bytes;

pub fn u8At(d: []const u8, o: usize) u8 {
    return if (o < d.len) d[o] else 0;
}

pub fn u16At(d: []const u8, o: usize) u16 {
    if (o > d.len or d.len - o < 2) return 0;
    return @as(u16, d[o]) << 8 | d[o + 1];
}

pub fn i16At(d: []const u8, o: usize) i16 {
    return @bitCast(u16At(d, o));
}

pub fn u24At(d: []const u8, o: usize) u32 {
    if (o > d.len or d.len - o < 3) return 0;
    return @as(u32, d[o]) << 16 | @as(u32, d[o + 1]) << 8 | d[o + 2];
}

pub fn u32At(d: []const u8, o: usize) u32 {
    if (o > d.len or d.len - o < 4) return 0;
    return @as(u32, u16At(d, o)) << 16 | u16At(d, o + 2);
}

pub fn i32At(d: []const u8, o: usize) i32 {
    return @bitCast(u32At(d, o));
}

pub fn sub(d: []const u8, o: usize, n: usize) []const u8 {
    if (o >= d.len) return d[0..0];
    return d[o..@min(d.len, o +| n)];
}

pub fn from(d: []const u8, o: usize) []const u8 {
    return if (o >= d.len) d[0..0] else d[o..];
}

pub const Cmap = struct {
    platform: u16,
    encoding: u16,
    format: u16,
    language: u32,
    data: []const u8,
};

pub const Entry = struct { tag: u32, off: u64, len: u32 };

pub const Kind = enum { truetype, cff, cff2 };

pub const Font = struct {
    src: *const Source,
    dir: Bytes = .{ .data = &.{}, .owned = false },
    kept: [28]Bytes = undefined,
    n_kept: usize = 0,
    num_faces: u32 = 1,
    num_tables: u16 = 0,
    kind: Kind = .truetype,
    head: []const u8 = &.{},
    hhea: []const u8 = &.{},
    hmtx: []const u8 = &.{},
    vhea: []const u8 = &.{},
    vmtx: []const u8 = &.{},
    loca: []const u8 = &.{},
    cmap: []const u8 = &.{},
    name: []const u8 = &.{},
    kern: []const u8 = &.{},
    gasp: []const u8 = &.{},
    maxp: []const u8 = &.{},
    os2: []const u8 = &.{},
    post: []const u8 = &.{},
    fvar: []const u8 = &.{},
    avar: []const u8 = &.{},
    hvar: []const u8 = &.{},
    mvar: []const u8 = &.{},
    colr: []const u8 = &.{},
    cpal: []const u8 = &.{},
    // gvar up to its glyph data (offsets, shared tuples):
    gvar: []const u8 = &.{},
    gvar_data: u64 = 0,
    glyf: ?Entry = null,
    outlines: ?Entry = null,
    num_glyphs: u32 = 0,
    upem: u16 = 1000,
    loca_long: bool = false,
    num_hmetrics: u16 = 0,
    num_vmetrics: u16 = 0,
    tt_head: t.TTHeader = .{},
    tt_hhea: t.TTHoriHeader = .{},
    tt_vhea: t.TTHoriHeader = .{},
    tt_os2: t.TTOS2 = .{},
    tt_post: t.TTPostscript = .{},
    tt_maxp: t.TTMaxProfile = .{},

    pub fn init(a: std.mem.Allocator, src: *const Source, index: u32) !Font {
        var f: Font = .{ .src = src };
        errdefer f.deinit(a);
        const hdr = try src.get(a, 0, @intCast(@min(src.size, 12)));
        defer hdr.free(a);
        var dir: u64 = 0;
        const sig = u32At(hdr.data, 0);
        if (sig == tag("ttcf")) {
            f.num_faces = u32At(hdr.data, 8);
            if (f.num_faces == 0 or f.num_faces > (src.size -| 12) / 4) return error.InvalidFormat;
            if (index >= f.num_faces) return error.BadIndex;
            const o = try src.get(a, 12 + 4 * @as(u64, index), 4);
            defer o.free(a);
            dir = u32At(o.data, 0);
        } else if (sig != 0x00010000 and sig != tag("true") and sig != tag("OTTO")) {
            return error.UnknownFormat;
        } else if (index > 0) return error.BadIndex;
        const top = src.get(a, dir, 12) catch return error.InvalidFormat;
        const inner = u32At(top.data, 0);
        f.num_tables = u16At(top.data, 4);
        top.free(a);
        if (inner != 0x00010000 and inner != tag("true") and inner != tag("OTTO")) return error.UnknownFormat;
        f.dir = src.get(a, dir + 12, 16 * @as(usize, f.num_tables)) catch return error.InvalidFormat;
        f.head = try f.keep(a, "head");
        if (f.head.len < 54) return error.InvalidFormat;
        f.hhea = try f.keep(a, "hhea");
        f.hmtx = try f.keep(a, "hmtx");
        f.vhea = try f.keep(a, "vhea");
        f.vmtx = try f.keep(a, "vmtx");
        f.cmap = try f.keep(a, "cmap");
        f.name = try f.keep(a, "name");
        f.kern = try f.keep(a, "kern");
        f.gasp = try f.keep(a, "gasp");
        f.maxp = try f.keep(a, "maxp");
        f.os2 = try f.keep(a, "OS/2");
        f.post = try f.keep(a, "post");
        f.fvar = try f.keep(a, "fvar");
        f.avar = try f.keep(a, "avar");
        f.hvar = try f.keep(a, "HVAR");
        f.mvar = try f.keep(a, "MVAR");
        f.colr = try f.keep(a, "COLR");
        f.cpal = try f.keep(a, "CPAL");
        if (f.entry(tag("gvar"))) |g| {
            const h = try src.get(a, g.off, @min(g.len, 20));
            const data_at = u32At(h.data, 16);
            const shared_end = @as(u64, u32At(h.data, 8)) + 2 * @as(u64, u16At(h.data, 4)) * u16At(h.data, 6);
            h.free(a);
            f.gvar = try f.keepPart(a, g, @min(g.len, @max(data_at, shared_end)));
            f.gvar_data = g.off + data_at;
        }
        f.parseHead();
        if (f.entry(tag("glyf"))) |g| {
            f.glyf = g;
            f.loca = try f.keep(a, "loca");
        } else if (f.entry(tag("CFF "))) |c| {
            f.kind = .cff;
            f.outlines = c;
        } else if (f.entry(tag("CFF2"))) |c| {
            f.kind = .cff2;
            f.outlines = c;
        }
        f.parseMaxp();
        f.parseHhea();
        f.parseOs2();
        f.parsePost();
        if (f.hhea.len == 0) return error.UnknownFormat;
        // Without outlines only as a bitmap font:
        if (f.kind == .truetype and (f.glyf == null or f.loca.len == 0)) {
            const bitmaps = [_]u32{ tag("EBLC"), tag("CBLC"), tag("bloc"), tag("sbix") };
            for (bitmaps) |x| {
                if (f.entry(x) != null) break;
            } else return error.UnknownFormat;
            f.glyf = null;
            f.num_glyphs = f.tt_maxp.numGlyphs;
        }
        return f;
    }

    pub fn deinit(self: *Font, a: std.mem.Allocator) void {
        for (self.kept[0..self.n_kept]) |b| b.free(a);
        self.n_kept = 0;
        self.dir.free(a);
        self.dir = .{ .data = &.{}, .owned = false };
    }

    fn keepPart(self: *Font, a: std.mem.Allocator, e: Entry, len: u64) ![]const u8 {
        if (self.n_kept == self.kept.len) return error.InvalidFormat;
        const b = self.src.get(a, e.off, @intCast(len)) catch |err| return if (err == error.OutOfMemory) err else &.{};
        self.kept[self.n_kept] = b;
        self.n_kept += 1;
        return b.data;
    }

    fn keep(self: *Font, a: std.mem.Allocator, comptime name: *const [4]u8) ![]const u8 {
        const e = self.entry(tag(name)) orelse return &.{};
        return self.keepPart(a, e, e.len);
    }

    pub fn entry(self: *const Font, want: u32) ?Entry {
        for (0..self.num_tables) |i| {
            const e = self.entryAt(i) orelse continue;
            if (e.tag == want) return e;
        }
        return null;
    }

    pub fn entryAt(self: *const Font, i: usize) ?Entry {
        if (i >= self.num_tables) return null;
        const d = self.dir.data;
        const off = u32At(d, 16 * i + 8);
        const len = u32At(d, 16 * i + 12);
        if (off > self.src.size or len > self.src.size - off) return null;
        return .{ .tag = u32At(d, 16 * i), .off = off, .len = len };
    }

    pub fn has(self: *const Font, want: u32) bool {
        return self.entry(want) != null;
    }

    fn parseHead(f: *Font) void {
        const d = f.head;
        const h = &f.tt_head;
        h.Table_Version = i32At(d, 0);
        h.Font_Revision = i32At(d, 4);
        h.CheckSum_Adjust = @bitCast(@as(c_ulong, u32At(d, 8)));
        h.Magic_Number = @bitCast(@as(c_ulong, u32At(d, 12)));
        h.Flags = u16At(d, 16);
        h.Units_Per_EM = u16At(d, 18);
        h.Created = .{ u32At(d, 20), u32At(d, 24) };
        h.Modified = .{ u32At(d, 28), u32At(d, 32) };
        h.xMin = i16At(d, 36);
        h.yMin = i16At(d, 38);
        h.xMax = i16At(d, 40);
        h.yMax = i16At(d, 42);
        h.Mac_Style = u16At(d, 44);
        h.Lowest_Rec_PPEM = u16At(d, 46);
        h.Font_Direction = i16At(d, 48);
        h.Index_To_Loc_Format = i16At(d, 50);
        h.Glyph_Data_Format = i16At(d, 52);
        f.upem = if (h.Units_Per_EM >= 16) h.Units_Per_EM else 1000;
        f.loca_long = h.Index_To_Loc_Format != 0;
    }

    fn parseMaxp(f: *Font) void {
        const d = f.maxp;
        const m = &f.tt_maxp;
        m.version = i32At(d, 0);
        inline for (comptime std.meta.fieldNames(t.TTMaxProfile)[1..], 0..) |name, i| {
            @field(m, name) = u16At(d, 4 + 2 * i);
        }
        const by_loca = f.loca.len / @as(usize, if (f.loca_long) 4 else 2);
        f.num_glyphs = if (f.kind == .truetype) @min(m.numGlyphs, by_loca -| 1) else m.numGlyphs;
    }

    fn parseHhea(f: *Font) void {
        inline for (.{ .{ f.hhea, &f.tt_hhea, &f.num_hmetrics }, .{ f.vhea, &f.tt_vhea, &f.num_vmetrics } }) |x| {
            const d = x[0];
            const h = x[1];
            if (d.len >= 36) {
                h.Version = i32At(d, 0);
                h.Ascender = i16At(d, 4);
                h.Descender = i16At(d, 6);
                h.Line_Gap = i16At(d, 8);
                h.advance_Width_Max = u16At(d, 10);
                h.min_Left_Side_Bearing = i16At(d, 12);
                h.min_Right_Side_Bearing = i16At(d, 14);
                h.xMax_Extent = i16At(d, 16);
                h.caret_Slope_Rise = i16At(d, 18);
                h.caret_Slope_Run = i16At(d, 20);
                h.caret_Offset = i16At(d, 22);
                h.metric_Data_Format = i16At(d, 32);
                h.number_Of_HMetrics = u16At(d, 34);
                x[2].* = h.number_Of_HMetrics;
            }
        }
        if (f.vmtx.len == 0) f.num_vmetrics = 0;
    }

    fn parseOs2(f: *Font) void {
        const d = f.os2;
        if (d.len < 78) return;
        const o = &f.tt_os2;
        o.version = u16At(d, 0);
        o.xAvgCharWidth = i16At(d, 2);
        o.usWeightClass = u16At(d, 4);
        o.usWidthClass = u16At(d, 6);
        o.fsType = u16At(d, 8);
        o.ySubscriptXSize = i16At(d, 10);
        o.ySubscriptYSize = i16At(d, 12);
        o.ySubscriptXOffset = i16At(d, 14);
        o.ySubscriptYOffset = i16At(d, 16);
        o.ySuperscriptXSize = i16At(d, 18);
        o.ySuperscriptYSize = i16At(d, 20);
        o.ySuperscriptXOffset = i16At(d, 22);
        o.ySuperscriptYOffset = i16At(d, 24);
        o.yStrikeoutSize = i16At(d, 26);
        o.yStrikeoutPosition = i16At(d, 28);
        o.sFamilyClass = i16At(d, 30);
        @memcpy(&o.panose, d[32..42]);
        o.ulUnicodeRange1 = u32At(d, 42);
        o.ulUnicodeRange2 = u32At(d, 46);
        o.ulUnicodeRange3 = u32At(d, 50);
        o.ulUnicodeRange4 = u32At(d, 54);
        @memcpy(&o.achVendID, d[58..62]);
        o.fsSelection = u16At(d, 62);
        o.usFirstCharIndex = u16At(d, 64);
        o.usLastCharIndex = u16At(d, 66);
        o.sTypoAscender = i16At(d, 68);
        o.sTypoDescender = i16At(d, 70);
        o.sTypoLineGap = i16At(d, 72);
        o.usWinAscent = u16At(d, 74);
        o.usWinDescent = u16At(d, 76);
        if (o.version >= 1 and d.len >= 86) {
            o.ulCodePageRange1 = u32At(d, 78);
            o.ulCodePageRange2 = u32At(d, 82);
        }
        if (o.version >= 2 and d.len >= 96) {
            o.sxHeight = i16At(d, 86);
            o.sCapHeight = i16At(d, 88);
            o.usDefaultChar = u16At(d, 90);
            o.usBreakChar = u16At(d, 92);
            o.usMaxContext = u16At(d, 94);
        }
        if (o.version >= 5 and d.len >= 100) {
            o.usLowerOpticalPointSize = u16At(d, 96);
            o.usUpperOpticalPointSize = u16At(d, 98);
        }
    }

    fn parsePost(f: *Font) void {
        const d = f.post;
        if (d.len < 32) return;
        const p = &f.tt_post;
        p.FormatType = i32At(d, 0);
        p.italicAngle = i32At(d, 4);
        p.underlinePosition = i16At(d, 8);
        p.underlineThickness = i16At(d, 10);
        p.isFixedPitch = u32At(d, 12);
        p.minMemType42 = u32At(d, 16);
        p.maxMemType42 = u32At(d, 20);
        p.minMemType1 = u32At(d, 24);
        p.maxMemType1 = u32At(d, 28);
    }

    // GLYPH NAMES ('post' formats 1 and 2)

    pub fn hasNames(self: *const Font) bool {
        const v = self.tt_post.FormatType;
        return v == 0x10000 or v == 0x20000;
    }

    pub fn glyphName(self: *const Font, gid: u32) ?[]const u8 {
        if (gid >= self.num_glyphs) return null;
        if (self.tt_post.FormatType == 0x10000) return if (gid < 258) names.mac[gid] else null;
        if (self.tt_post.FormatType != 0x20000) return null;
        const d = self.post;
        const n = u16At(d, 32);
        if (gid >= n) return null;
        const idx = u16At(d, 34 + 2 * gid);
        if (idx < 258) return names.mac[idx];
        var o = 34 + 2 * @as(usize, n);
        var k: usize = idx - 258;
        while (o < d.len) {
            const len = d[o];
            if (k == 0) return sub(d, o + 1, len);
            o += 1 + len;
            k -= 1;
        }
        return null;
    }

    pub fn hasOs2(self: *const Font) bool {
        return self.tt_os2.version != 0xFFFF;
    }

    pub const Metric = struct { advance: u16, bearing: i16 };

    pub fn hMetric(self: *const Font, gid: u32) Metric {
        return metric(self.hmtx, self.num_hmetrics, gid);
    }

    pub fn vMetric(self: *const Font, gid: u32) ?Metric {
        if (self.num_vmetrics == 0) return null;
        return metric(self.vmtx, self.num_vmetrics, gid);
    }

    fn metric(d: []const u8, n: u16, gid: u32) Metric {
        if (n == 0) return .{ .advance = 0, .bearing = 0 };
        if (gid < n) return .{ .advance = u16At(d, 4 * gid), .bearing = i16At(d, 4 * gid + 2) };
        return .{ .advance = u16At(d, 4 * (@as(usize, n) - 1)), .bearing = i16At(d, 4 * @as(usize, n) + 2 * (gid - n)) };
    }

    pub fn glyphBytes(self: *const Font, a: std.mem.Allocator, gid: u32) !Bytes {
        const none: Bytes = .{ .data = &.{}, .owned = false };
        const g = self.glyf orelse return none;
        if (gid >= self.num_glyphs) return none;
        const x: u64, const y: u64 = if (self.loca_long)
            .{ u32At(self.loca, 4 * gid), u32At(self.loca, 4 * gid + 4) }
        else
            .{ @as(u64, u16At(self.loca, 2 * gid)) * 2, @as(u64, u16At(self.loca, 2 * gid + 2)) * 2 };
        if (y <= x or y > g.len) return none;
        return self.src.get(a, g.off + x, @intCast(y - x));
    }

    pub fn copy(self: *const Font, off: u64, dst: []u8) !void {
        if (off > self.src.size or dst.len > self.src.size - off) return error.InvalidFormat;
        if (self.src.mem) |m| {
            @memcpy(dst, m[@intCast(off)..][0..dst.len]);
        } else if (dst.len != 0 and !self.src.read.?(self.src.ctx, off, dst)) return error.ReadFailed;
    }

    // NAMES

    pub const Name = struct { platform: u16, encoding: u16, language: u16, id: u16, bytes: []const u8 };

    pub fn nameCount(self: *const Font) u16 {
        return u16At(self.name, 2);
    }

    pub fn nameAt(self: *const Font, i: usize) ?Name {
        if (i >= self.nameCount()) return null;
        const r = 6 + 12 * i;
        const strings = u16At(self.name, 4);
        const len = u16At(self.name, r + 8);
        const off = @as(usize, strings) + u16At(self.name, r + 10);
        if (off + len > self.name.len) return null;
        return .{
            .platform = u16At(self.name, r),
            .encoding = u16At(self.name, r + 2),
            .language = u16At(self.name, r + 4),
            .id = u16At(self.name, r + 6),
            .bytes = self.name[off..][0..len],
        };
    }

    // The best record of an ID: Windows English, Windows, Mac Roman
    pub fn findName(self: *const Font, id: u16) ?Name {
        var best: ?Name = null;
        var rank: u8 = 0;
        for (0..self.nameCount()) |i| {
            const n = self.nameAt(i) orelse continue;
            if (n.id != id or n.bytes.len == 0) continue;
            const r: u8 = if (n.platform == 3 and (n.encoding == 1 or n.encoding == 10))
                (if (n.language == 0x409) 4 else 3)
            else if (n.platform == 0) 2 else if (n.platform == 1 and n.encoding == 0 and n.language == 0) 1 else 0;
            if (r > rank) {
                rank = r;
                best = n;
            }
        }
        return best;
    }

    // GASP

    pub fn gaspFlags(self: *const Font, ppem: u32) i32 {
        const n = u16At(self.gasp, 2);
        if (self.gasp.len == 0) return -1;
        for (0..n) |i| {
            if (ppem <= u16At(self.gasp, 4 + 4 * i)) return u16At(self.gasp, 6 + 4 * i);
        }
        return 0;
    }

    // KERN: format 0 pairs, Microsoft and Apple headers

    pub fn hasKern(self: *const Font) bool {
        return self.kern.len >= 4;
    }

    pub fn kerning(self: *const Font, left: u32, right: u32) i32 {
        const d = self.kern;
        const apple = u16At(d, 0) == 1;
        const n: u32 = if (apple) u32At(d, 4) else u16At(d, 2);
        var o: usize = if (apple) 8 else 4;
        var sum: i32 = 0;
        for (0..@min(n, 64)) |_| {
            if (o + 8 > d.len) break;
            var len: usize = undefined;
            var format: u8 = undefined;
            var use: bool = undefined;
            var hdr: usize = undefined;
            if (apple) {
                len = u32At(d, o);
                const cov = u16At(d, o + 4);
                format = @truncate(cov);
                use = cov & 0xE000 == 0;
                hdr = 8;
            } else {
                len = u16At(d, o + 2);
                const cov = u16At(d, o + 4);
                format = @truncate(cov >> 8);
                use = cov & 0x7 == 1;
                hdr = 6;
            }
            if (format == 0 and use) sum += pairValue(sub(d, o + hdr, d.len), left, right);
            if (len < hdr) break;
            o += len;
        }
        return sum;
    }

    fn pairValue(s: []const u8, left: u32, right: u32) i32 {
        const n = @min(u16At(s, 0), (s.len -| 8) / 6);
        const key = left << 16 | right;
        var lo: usize = 0;
        var hi: usize = n;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            const k = u32At(s, 8 + 6 * mid);
            if (k == key) return i16At(s, 8 + 6 * mid + 4);
            if (k < key) lo = mid + 1 else hi = mid;
        }
        return 0;
    }

    // CHARACTER MAPS

    pub fn cmapCount(self: *const Font) u16 {
        return u16At(self.cmap, 2);
    }

    pub fn cmapAt(self: *const Font, i: usize) ?Cmap {
        if (i >= self.cmapCount()) return null;
        const r = 4 + 8 * i;
        const off = u32At(self.cmap, r + 4);
        const d = from(self.cmap, off);
        const format = u16At(d, 0);
        const language: u32 = switch (format) {
            8, 10, 12, 13 => u32At(d, 8),
            14 => 0,
            else => u16At(d, 4),
        };
        const len: usize = switch (format) {
            8, 10, 12, 13 => u32At(d, 4),
            14 => u32At(d, 2),
            else => u16At(d, 2),
        };
        return .{
            .platform = u16At(self.cmap, r),
            .encoding = u16At(self.cmap, r + 2),
            .format = format,
            .language = language,
            .data = if (format == 4) d else sub(d, 0, len),
        };
    }
};

// sfnt_find_encoding of FreeType (variation selectors too: Unicode)
pub fn encodingOf(c: Cmap) c_uint {
    return switch (c.platform) {
        0 => t.enc_unicode,
        1 => if (c.encoding == 0) t.enc_apple_roman else t.enc_none,
        3 => switch (c.encoding) {
            0 => t.enc_symbol,
            1, 10 => t.enc_unicode,
            2 => t.enc_sjis,
            3 => t.enc_prc,
            4 => t.enc_big5,
            5 => t.enc_wansung,
            6 => t.enc_johab,
            else => t.enc_none,
        },
        else => t.enc_none,
    };
}

pub fn lookup(c: Cmap, code: u32) u32 {
    const d = c.data;
    switch (c.format) {
        0 => return if (code < 256) u8At(d, 6 + code) else 0,
        4 => {
            if (code > 0xFFFF) return 0;
            const segs: usize = u16At(d, 6) / 2;
            var lo: usize = 0;
            var hi: usize = segs;
            while (lo < hi) {
                const mid = (lo + hi) / 2;
                const end = u16At(d, 14 + 2 * mid);
                if (end < code) lo = mid + 1 else hi = mid;
            }
            if (lo >= segs) return 0;
            return seg4(d, segs, lo, code);
        },
        2 => return lookup2(d, code),
        6 => {
            const first = u16At(d, 6);
            const n = u16At(d, 8);
            if (code < first or code - first >= n) return 0;
            return u16At(d, 10 + 2 * (code - first));
        },
        10 => {
            const first = u32At(d, 12);
            const n = u32At(d, 16);
            if (code < first or code - first >= n) return 0;
            return u16At(d, 20 + 2 * @as(usize, code - first));
        },
        8 => {
            const n = @min(u32At(d, 8204), (d.len -| 8208) / 12);
            for (0..n) |i| {
                const g = 8208 + 12 * i;
                const s0 = u32At(d, g);
                if (code >= s0 and code <= u32At(d, g + 4)) return u32At(d, g + 8) +% (code - s0);
            }
            return 0;
        },
        12, 13 => {
            const n = @min(u32At(d, 12), (d.len -| 16) / 12);
            var lo: usize = 0;
            var hi: usize = n;
            while (lo < hi) {
                const mid = (lo + hi) / 2;
                const g = 16 + 12 * mid;
                if (code < u32At(d, g)) {
                    hi = mid;
                } else if (code > u32At(d, g + 4)) {
                    lo = mid + 1;
                } else {
                    const start = u32At(d, g + 8);
                    return if (c.format == 12) start +% (code - u32At(d, g)) else start;
                }
            }
            return 0;
        },
        else => return 0,
    }
}

// Format 2: high bytes select subheaders, 0 for single-byte codes
fn lookup2(d: []const u8, code: u32) u32 {
    if (code > 0xFFFF) return 0;
    const hi = code >> 8;
    const lo = code & 0xFF;
    const k: u32 = u16At(d, 6 + 2 * hi) / 8;
    if (k == 0 and hi != 0) return 0;
    if (k != 0 and hi == 0) return 0;
    const sh = 6 + 512 + 8 * @as(usize, k);
    const first = u16At(d, sh);
    const count = u16At(d, sh + 2);
    const delta = u16At(d, sh + 4);
    const ro = u16At(d, sh + 6);
    const c = if (k == 0) code else lo;
    if (c < first or c - first >= count) return 0;
    const g = u16At(d, sh + 6 + ro + 2 * (c - first));
    return if (g == 0) 0 else (g + delta) & 0xFFFF;
}

fn seg4(d: []const u8, segs: usize, i: usize, code: u32) u32 {
    const start = u16At(d, 16 + 2 * segs + 2 * i);
    if (code < start) return 0;
    const delta = u16At(d, 16 + 4 * segs + 2 * i);
    const ro_at = 16 + 6 * segs + 2 * i;
    const ro = u16At(d, ro_at);
    if (ro == 0) return (code + delta) & 0xFFFF;
    const g = u16At(d, ro_at + ro + 2 * (code - start));
    return if (g == 0) 0 else (g + delta) & 0xFFFF;
}

// The first code at or above `start` with a glyph:
pub fn next(c: Cmap, start: u32, num_glyphs: u32) ?struct { code: u32, gid: u32 } {
    const d = c.data;
    switch (c.format) {
        0, 6, 10 => {
            const first: u32 = switch (c.format) {
                0 => 0,
                6 => u16At(d, 6),
                else => u32At(d, 12),
            };
            const n: u32 = switch (c.format) {
                0 => 256,
                6 => u16At(d, 8),
                else => @min(u32At(d, 16), 0x110000),
            };
            var code = @max(start, first);
            while (code < first + n) : (code += 1) {
                const g = lookup(c, code);
                if (g != 0 and g < num_glyphs) return .{ .code = code, .gid = g };
            }
        },
        4 => {
            const segs: usize = u16At(d, 6) / 2;
            for (0..segs) |i| {
                const end = u16At(d, 14 + 2 * i);
                const s = u16At(d, 16 + 2 * segs + 2 * i);
                if (end < start or s > end) continue;
                var code: u32 = @max(start, s);
                while (code <= end) : (code += 1) {
                    const g = seg4(d, segs, i, code);
                    if (g != 0 and g < num_glyphs) return .{ .code = code, .gid = g };
                    if (code == 0xFFFF) break;
                }
            }
        },
        12, 13 => {
            const n = @min(u32At(d, 12), (d.len -| 16) / 12);
            for (0..n) |i| {
                const g = 16 + 12 * i;
                const s = u32At(d, g);
                const e = u32At(d, g + 4);
                if (e < start or s > e) continue;
                var code = @max(start, s);
                while (code <= e) : (code += 1) {
                    const gid = lookup(c, code);
                    if (gid != 0 and gid < num_glyphs) return .{ .code = code, .gid = gid };
                    if (code == e) break;
                }
            }
        },
        2, 8 => {
            var code = start;
            const end: u32 = if (c.format == 2) 0x10000 else 0x110000;
            while (code < end) : (code += 1) {
                const g = lookup(c, code);
                if (g != 0 and g < num_glyphs) return .{ .code = code, .gid = g };
            }
        },
        else => {},
    }
    return null;
}

// FORMAT 14: variation sequences

pub fn selectorCount(c: Cmap) usize {
    return @min(u32At(c.data, 6), (c.data.len -| 10) / 11);
}

pub fn selectorAt(c: Cmap, i: usize) u32 {
    return u24At(c.data, 10 + 11 * i);
}

// The codes of a selector, default and mapped ones, into `out` (null:
// only counted); codes may repeat
pub fn selectorCodes(c: Cmap, i: usize, out: ?[]u32) usize {
    const d = c.data;
    const r = 10 + 11 * i;
    var n: usize = 0;
    const def = u32At(d, r + 3);
    const nondef = u32At(d, r + 7);
    const cap = if (out) |o| o.len else std.math.maxInt(usize);
    if (def != 0) {
        const k = @min(u32At(d, def), (d.len -| def -| 4) / 4);
        for (0..k) |j| {
            const s0 = u24At(d, def + 4 + 4 * j);
            for (0..@as(u32, u8At(d, def + 7 + 4 * j)) + 1) |e| {
                if (n == cap) return n;
                if (out) |o| o[n] = s0 + @as(u32, @intCast(e));
                n += 1;
            }
        }
    }
    if (nondef != 0) {
        const k = @min(u32At(d, nondef), (d.len -| nondef -| 4) / 5);
        for (0..k) |j| {
            if (n == cap) return n;
            if (out) |o| o[n] = u24At(d, nondef + 4 + 5 * j);
            n += 1;
        }
    }
    return n;
}

// null: not in the table, 0: default
pub fn variant(c: Cmap, code: u32, selector: u32) ?u32 {
    const d = c.data;
    const n = @min(u32At(d, 6), (d.len -| 10) / 11);
    for (0..n) |i| {
        const r = 10 + 11 * i;
        if (u24At(d, r) != selector) continue;
        const def = u32At(d, r + 3);
        const nondef = u32At(d, r + 7);
        if (def != 0) {
            const k = @min(u32At(d, def), (d.len -| def -| 4) / 4);
            for (0..k) |j| {
                const s = u24At(d, def + 4 + 4 * j);
                if (code >= s and code <= s + u8At(d, def + 7 + 4 * j)) return 0;
            }
        }
        if (nondef != 0) {
            const k = @min(u32At(d, nondef), (d.len -| nondef -| 4) / 5);
            for (0..k) |j| {
                if (u24At(d, nondef + 4 + 5 * j) == code) return u16At(d, nondef + 7 + 5 * j);
            }
        }
        return null;
    }
    return null;
}
