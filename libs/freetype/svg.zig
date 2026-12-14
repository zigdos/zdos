// OT-SVG: documents of the SVG table by glyph, as ttsvg.c in FreeType
// finds them (gzip-compressed ones inflated); drawn by the hooks a
// program sets ("ot-svg", "svg-hooks")
const std = @import("std");
const t = @import("types.zig");
const sfnt = @import("sfnt.zig");
const u16At = sfnt.u16At;
const u32At = sfnt.u32At;

const header_size = 10;
const record_size = 12;
const max_size = 1 << 26;

pub const Doc = struct { data: []u8, first: u16, last: u16 };

pub const Table = struct {
    off: u64, // the table in the font
    len: u64,
    list: u64, // the document list, from the table
    count: u16,

    // null without the table or with a broken one
    pub fn init(a: std.mem.Allocator, font: *const sfnt.Font) !?Table {
        const e = font.entry(t.tag("SVG ")) orelse return null;
        if (e.len < header_size + 2 + record_size) return null;
        const h = font.src.get(a, e.off, header_size) catch |x| return if (x == error.OutOfMemory) x else null;
        const list = u32At(h.data, 2);
        h.free(a);
        if (list < header_size or list > e.len - (2 + record_size)) return null;
        const c = font.src.get(a, e.off + list, 2) catch |x| return if (x == error.OutOfMemory) x else null;
        const count = u16At(c.data, 0);
        c.free(a);
        if (@as(u64, list) + 2 + @as(u64, count) * record_size > e.len) return null;
        return .{ .off = e.off, .len = e.len, .list = list, .count = count };
    }

    fn record(self: *const Table, a: std.mem.Allocator, font: *const sfnt.Font, i: u32) ![record_size]u8 {
        const r = try font.src.get(a, self.off + self.list + 2 + @as(u64, i) * record_size, record_size);
        defer r.free(a);
        return r.data[0..record_size].*;
    }

    // The document of glyph gid; the caller frees it
    pub fn load(self: *const Table, a: std.mem.Allocator, font: *const sfnt.Font, gid: u32) !Doc {
        if (self.count == 0) return error.InvalidTable;
        var lo: u32 = 0;
        var hi: u32 = self.count;
        const found = while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const r = try self.record(a, font, mid);
            if (gid < u16At(&r, 0)) {
                hi = mid;
            } else if (gid > u16At(&r, 2)) {
                lo = mid + 1;
            } else break r;
        } else return error.InvalidGlyphIndex;
        const off: u64 = u32At(&found, 4);
        const len: u64 = u32At(&found, 8);
        const limit = self.len - self.list;
        if (off > limit or len > limit - off) return error.InvalidTable;
        const raw = try font.src.get(a, self.off + self.list + off, @intCast(len));
        defer raw.free(a);
        const d = raw.data;
        var doc: Doc = .{ .data = undefined, .first = u16At(&found, 0), .last = u16At(&found, 2) };
        if (d.len > 6 and d[0] == 0x1F and d[1] == 0x8B and d[2] == 0x08) {
            const size = std.mem.readInt(u32, d[d.len - 4 ..][0..4], .little);
            if (size >= max_size) return error.ArrayTooLarge;
            const out = try a.alloc(u8, size);
            errdefer a.free(out);
            gunzip(a, d, out) catch return error.InvalidTable;
            doc.data = out;
        } else doc.data = try a.dupe(u8, d);
        return doc;
    }
};

fn gunzip(a: std.mem.Allocator, src: []const u8, dst: []u8) !void {
    var in = std.io.fixedBufferStream(src);
    const G = std.compress.gzip.Decompressor(@TypeOf(in.reader()));
    const g = try a.create(G);
    defer a.destroy(g);
    g.* = std.compress.gzip.decompressor(in.reader());
    var out = std.io.fixedBufferStream(dst);
    try g.decompress(out.writer());
    if (out.pos != dst.len) return error.InvalidTable;
}
