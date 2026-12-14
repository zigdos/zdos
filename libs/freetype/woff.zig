// WOFF and WOFF2: web fonts unpacked into plain SFNT files
const std = @import("std");
const Allocator = std.mem.Allocator;
const List = std.ArrayListUnmanaged(u8);
const brotli = @import("brotli.zig");

const max_size = 256 << 20;

fn tag(s: *const [4]u8) u32 {
    return std.mem.readInt(u32, s, .big);
}

fn be16(d: []const u8, o: usize) u16 {
    if (o > d.len or d.len - o < 2) return 0;
    return std.mem.readInt(u16, d[o..][0..2], .big);
}

fn be32(d: []const u8, o: usize) u32 {
    if (o > d.len or d.len - o < 4) return 0;
    return std.mem.readInt(u32, d[o..][0..4], .big);
}

fn put16(d: []u8, o: usize, v: u16) void {
    std.mem.writeInt(u16, d[o..][0..2], v, .big);
}

fn put32(d: []u8, o: usize, v: u32) void {
    std.mem.writeInt(u32, d[o..][0..4], v, .big);
}

fn add16(l: *List, al: Allocator, v: u16) !void {
    try l.appendSlice(al, &.{ @intCast(v >> 8), @truncate(v) });
}

const Reader = struct {
    d: []const u8,
    p: usize = 0,

    fn take(r: *Reader, n: usize) ![]const u8 {
        if (r.d.len - r.p < n) return error.BadWoff;
        const s = r.d[r.p..][0..n];
        r.p += n;
        return s;
    }

    fn byte(r: *Reader) !u8 {
        return (try r.take(1))[0];
    }

    fn u16be(r: *Reader) !u16 {
        return std.mem.readInt(u16, (try r.take(2))[0..2], .big);
    }

    fn u32be(r: *Reader) !u32 {
        return std.mem.readInt(u32, (try r.take(4))[0..4], .big);
    }

    fn var255(r: *Reader) !u16 {
        const c = try r.byte();
        return switch (c) {
            253 => try r.u16be(),
            254 => @as(u16, try r.byte()) + 506,
            255 => @as(u16, try r.byte()) + 253,
            else => c,
        };
    }

    fn base128(r: *Reader) !u32 {
        var v: u32 = 0;
        for (0..5) |i| {
            const c = try r.byte();
            if ((i == 0 and c == 0x80) or v & 0xfe000000 != 0) return error.BadWoff;
            v = v << 7 | (c & 0x7f);
            if (c & 0x80 == 0) return v;
        }
        return error.BadWoff;
    }
};

const Table = struct {
    tag: u32,
    data: []const u8 = &.{},
    // WOFF2:
    xf: bool = false,
    orig: u32 = 0,
    fmt: u16 = 0,
    done: bool = false,
};

const Font = struct { flavor: u32, idx: []u16 };

fn findIn(f: Font, tabs: []const Table, t: *const [4]u8) ?usize {
    for (f.idx) |i| if (tabs[i].tag == tag(t)) return i;
    return null;
}

// SFNT OUTPUT

fn checksum(d: []const u8) u32 {
    var s: u32 = 0;
    var i: usize = 0;
    while (i < d.len) : (i += 4) s +%= be32(d, i);
    return s;
}

fn assemble(a: Allocator, tmp: Allocator, fonts: []const Font, tabs: []const Table, ttc: bool) ![]u8 {
    var size: u64 = if (ttc) 12 + 4 * @as(u64, fonts.len) else 0;
    for (fonts) |f| size += 12 + 16 * @as(u64, f.idx.len);
    const offs = try tmp.alloc(u64, tabs.len);
    @memset(offs, 0);
    for (fonts) |f| for (f.idx) |i| if (offs[i] == 0) {
        offs[i] = size;
        size += (tabs[i].data.len + 3) & ~@as(u64, 3);
    };
    if (size > max_size) return error.BadWoff;
    const out = try a.alloc(u8, @intCast(size));
    errdefer a.free(out);
    @memset(out, 0);
    var head: ?usize = null;
    for (tabs, offs) |t, o| if (o != 0) {
        @memcpy(out[@intCast(o)..][0..t.data.len], t.data);
        if (!ttc and t.tag == tag("head") and t.data.len >= 12) {
            head = @intCast(o);
            put32(out, @intCast(o + 8), 0);
        }
    };
    var dir: usize = 0;
    if (ttc) {
        put32(out, 0, tag("ttcf"));
        put32(out, 4, 0x00010000);
        put32(out, 8, @intCast(fonts.len));
        dir = 12 + 4 * fonts.len;
    }
    for (fonts, 0..) |f, k| {
        if (ttc) put32(out, 12 + 4 * k, @intCast(dir));
        const idx = try tmp.dupe(u16, f.idx);
        std.mem.sort(u16, idx, tabs, struct {
            fn lt(t: []const Table, x: u16, y: u16) bool {
                return t[x].tag < t[y].tag;
            }
        }.lt);
        const n = idx.len;
        const es = std.math.log2_int(usize, n);
        put32(out, dir, f.flavor);
        put16(out, dir + 4, @intCast(n));
        put16(out, dir + 6, @truncate(@as(usize, 16) << es));
        put16(out, dir + 8, es);
        put16(out, dir + 10, @truncate(n * 16 - (@as(usize, 16) << es)));
        for (idx, 0..) |i, j| {
            if (j > 0 and tabs[idx[j - 1]].tag == tabs[i].tag) return error.BadWoff;
            const o: usize = @intCast(offs[i]);
            const len = tabs[i].data.len;
            const r = dir + 12 + 16 * j;
            put32(out, r, tabs[i].tag);
            put32(out, r + 4, checksum(out[o..][0 .. (len + 3) & ~@as(usize, 3)]));
            put32(out, r + 8, @intCast(o));
            put32(out, r + 12, @intCast(len));
        }
        dir += 12 + 16 * n;
    }
    if (head) |h| put32(out, h + 8, 0xb1b0afba -% checksum(out));
    return out;
}

// WOFF 1

fn woff1(a: Allocator, tmp: Allocator, d: []const u8) ![]u8 {
    if (d.len < 44) return error.BadWoff;
    const flavor = be32(d, 4);
    const n = be16(d, 12);
    if (n == 0 or flavor == tag("ttcf") or 44 + 20 * @as(usize, n) > d.len) return error.BadWoff;
    const tabs = try tmp.alloc(Table, n);
    const idx = try tmp.alloc(u16, n);
    var total: u64 = 0;
    for (0..n) |i| {
        const e = 44 + 20 * i;
        const off = be32(d, e + 4);
        const clen = be32(d, e + 8);
        const olen = be32(d, e + 12);
        if (off > d.len or clen > d.len - off or clen > olen) return error.BadWoff;
        total += olen;
        if (total > max_size) return error.BadWoff;
        tabs[i] = .{ .tag = be32(d, e), .data = d[off..][0..clen] };
        idx[i] = @intCast(i);
    }
    for (tabs, 0..) |*t, i| {
        const olen = be32(d, 44 + 20 * i + 12);
        if (t.data.len == olen) continue;
        const buf = try tmp.alloc(u8, olen);
        try brotli.inflate(tmp, t.data, buf);
        t.data = buf;
    }
    return assemble(a, tmp, &.{.{ .flavor = flavor, .idx = idx }}, tabs, false);
}

// WOFF 2

const known = "cmapheadhheahmtxmaxpnameOS/2postcvt fpgmglyflocaprepCFF VORGEBDTEBLCgasp" ++
    "hdmxkernLTSHPCLTVDMXvheavmtxBASEGDEFGPOSGSUBEBSCJSTFMATHCBDTCBLCCOLRCPALSVG " ++
    "sbixacntavarbdatblocbslncvarfdscfeatfmtxfvargvarhstyjustlcarmortmorxopbdprop" ++
    "trakZapfSilfGlatGlocFeatSill";

comptime {
    if (known.len != 63 * 4) @compileError("known tags");
}

fn woff2(a: Allocator, tmp: Allocator, d: []const u8) ![]u8 {
    if (d.len < 48) return error.BadWoff;
    const flavor = be32(d, 4);
    const n = be16(d, 12);
    if (n == 0) return error.BadWoff;
    var r = Reader{ .d = d, .p = 48 };
    const tabs = try tmp.alloc(Table, n);
    const lens = try tmp.alloc(u32, n);
    var total: u64 = 0;
    for (tabs, lens) |*t, *len| {
        const fl = try r.byte();
        const i: usize = fl & 63;
        t.* = .{ .tag = if (i == 63) try r.u32be() else tag(known[4 * i ..][0..4]) };
        const ver = fl >> 6;
        const gl = t.tag == tag("glyf") or t.tag == tag("loca");
        t.orig = try r.base128();
        t.xf = if (gl) ver != 3 else ver != 0;
        len.* = t.orig;
        if (t.xf) {
            if ((gl and ver != 0) or (!gl and (t.tag != tag("hmtx") or ver != 1))) return error.BadWoff;
            len.* = try r.base128();
            if (t.tag == tag("loca") and len.* != 0) return error.BadWoff;
        }
        total += len.*;
    }
    if (total > max_size) return error.BadWoff;

    var fonts: []Font = undefined;
    if (flavor == tag("ttcf")) {
        _ = try r.u32be();
        fonts = try tmp.alloc(Font, try r.var255());
        if (fonts.len == 0) return error.BadWoff;
        for (fonts) |*f| {
            f.idx = try tmp.alloc(u16, try r.var255());
            f.flavor = try r.u32be();
            if (f.idx.len == 0) return error.BadWoff;
            for (f.idx) |*x| {
                x.* = try r.var255();
                if (x.* >= n) return error.BadWoff;
            }
        }
    } else {
        fonts = try tmp.alloc(Font, 1);
        fonts[0] = .{ .flavor = flavor, .idx = try tmp.alloc(u16, n) };
        for (fonts[0].idx, 0..) |*x, i| x.* = @intCast(i);
    }

    const csize = be32(d, 20);
    if (csize > d.len - r.p) return error.BadWoff;
    const buf = try brotli.decompress(a, d[r.p..][0..csize], @intCast(total));
    defer a.free(buf);
    if (buf.len != total) return error.BadWoff;
    var pos: usize = 0;
    for (tabs, lens) |*t, len| {
        t.data = buf[pos..][0..len];
        pos += len;
    }

    for (tabs, 0..) |*t, i| if (t.tag == tag("glyf") and t.xf) {
        const l = for (tabs[i + 1 ..]) |*x| {
            if (x.tag == tag("loca") and x.xf and !x.done) break x;
        } else return error.BadWoff;
        try glyfDecode(tmp, t, l);
    };
    for (tabs) |t| if (t.tag == tag("loca") and t.xf and !t.done) return error.BadWoff;
    for (fonts) |f| {
        const g = findIn(f, tabs, "glyf") orelse continue;
        const h = findIn(f, tabs, "head") orelse continue;
        if (!tabs[g].xf or tabs[h].data.len < 54) continue;
        const o = @intFromPtr(tabs[h].data.ptr) - @intFromPtr(buf.ptr);
        put16(buf, o + 50, tabs[g].fmt);
    }
    for (tabs, 0..) |*t, i| if (t.tag == tag("hmtx") and t.xf) {
        const f = for (fonts) |f| {
            if (std.mem.indexOfScalar(u16, f.idx, @intCast(i)) != null) break f;
        } else return error.BadWoff;
        t.data = try hmtxDecode(tmp, t.data, f, tabs);
    };
    return assemble(a, tmp, fonts, tabs, flavor == tag("ttcf"));
}

// glyph point deltas from a flag and the glyph stream
fn triplet(f: u8, r: *Reader) ![2]i32 {
    const i: i32 = f & 0x7f;
    var dx: i32 = 0;
    var dy: i32 = 0;
    if (i < 10) {
        dy = (i >> 1) * 256 + try r.byte();
    } else if (i < 20) {
        dx = ((i - 10) >> 1) * 256 + try r.byte();
    } else if (i < 84) {
        const b = try r.byte();
        dx = 1 + ((i - 20) >> 4) * 16 + (b >> 4);
        dy = 1 + (((i - 20) >> 2) & 3) * 16 + (b & 15);
    } else if (i < 120) {
        dx = 1 + @divTrunc(i - 84, 12) * 256 + try r.byte();
        dy = 1 + @mod((i - 84) >> 2, 3) * 256 + try r.byte();
    } else if (i < 124) {
        const b = try r.take(3);
        dx = @as(i32, b[0]) << 4 | b[1] >> 4;
        dy = @as(i32, b[1] & 15) << 8 | b[2];
    } else {
        dx = try r.u16be();
        dy = try r.u16be();
    }
    const yp = if (i < 10) i & 1 != 0 else i & 2 != 0;
    return .{ if (i & 1 != 0) dx else -dx, if (yp) dy else -dy };
}

fn glyfDecode(al: Allocator, gt: *Table, lt: *Table) !void {
    var r = Reader{ .d = gt.data };
    _ = try r.u16be();
    const opt = try r.u16be();
    const ng = try r.u16be();
    const ifmt = try r.u16be();
    if ((@as(u64, ng) + 1) * @as(u64, if (ifmt == 0) 2 else 4) != lt.orig) return error.BadWoff;
    var sz: [7]u32 = undefined;
    for (&sz) |*z| z.* = try r.u32be();
    var s: [7]Reader = undefined;
    for (&s, sz) |*x, z| x.* = .{ .d = try r.take(z) };
    const overlap = if (opt & 1 != 0) try r.take((@as(usize, ng) + 7) / 8) else &[_]u8{};
    const nc, const np, const fl, const gs, const cs, const bb, const is =
        .{ &s[0], &s[1], &s[2], &s[3], &s[4], &s[5], &s[6] };
    const bmap = try bb.take(4 * ((@as(usize, ng) + 31) / 32));
    const pad: usize = if (ifmt == 0) 2 else 4;

    var out = List{};
    const bound = 15 * @as(u64, ng) + 2 * @as(u64, sz[1]) + 5 * @as(u64, sz[2]) + sz[4] + sz[6];
    try out.ensureTotalCapacity(al, @intCast(@min(bound, max_size)));
    const loca = try al.alloc(u32, @as(usize, ng) + 1);
    var pts = std.ArrayListUnmanaged([2]i32){};
    var flags = List{};
    var xs = List{};
    var ys = List{};
    for (0..ng) |g| {
        loca[g] = @intCast(out.items.len);
        const n: i16 = @bitCast(try nc.u16be());
        const has_bb = bmap[g >> 3] & (@as(u8, 0x80) >> @intCast(g & 7)) != 0;
        if (n == 0) {
            if (has_bb) return error.BadWoff;
            continue;
        }
        if (n < -1 or (n == -1 and !has_bb)) return error.BadWoff;
        var box = [4]i32{ 0, 0, 0, 0 };
        if (has_bb) for (&box) |*v| {
            v.* = @as(i16, @bitCast(try bb.u16be()));
        };
        const start = out.items.len;
        try add16(&out, al, @bitCast(n));
        try out.appendNTimes(al, 0, 8);
        if (n == -1) {
            const c0 = cs.p;
            var ins = false;
            while (true) {
                const f = try cs.u16be();
                var len: usize = if (f & 1 != 0) 6 else 4;
                if (f & 8 != 0) len += 2 else if (f & 0x40 != 0) len += 4 else if (f & 0x80 != 0) len += 8;
                _ = try cs.take(len);
                ins = ins or f & 0x100 != 0;
                if (f & 0x20 == 0) break;
            }
            try out.appendSlice(al, cs.d[c0..cs.p]);
            if (ins) {
                const ilen = try gs.var255();
                try add16(&out, al, ilen);
                try out.appendSlice(al, try is.take(ilen));
            }
        } else {
            var total: u32 = 0;
            for (0..@as(usize, @intCast(n))) |_| {
                total += try np.var255();
                if (total > 0xffff) return error.BadWoff;
                try add16(&out, al, @truncate(total -% 1));
            }
            const pf = try fl.take(total);
            try pts.resize(al, total);
            var x: i32 = 0;
            var y: i32 = 0;
            for (pf, pts.items, 0..) |f, *p, k| {
                p.* = try triplet(f, gs);
                x +%= p[0];
                y +%= p[1];
                if (has_bb) continue;
                if (k == 0) box = .{ x, y, x, y };
                box[0] = @min(box[0], x);
                box[1] = @min(box[1], y);
                box[2] = @max(box[2], x);
                box[3] = @max(box[3], y);
            }
            const ilen = try gs.var255();
            try add16(&out, al, ilen);
            try out.appendSlice(al, try is.take(ilen));
            flags.clearRetainingCapacity();
            xs.clearRetainingCapacity();
            ys.clearRetainingCapacity();
            for (pf, pts.items, 0..) |f, p, k| {
                var b: u8 = if (f & 0x80 == 0) 1 else 0;
                if (k == 0 and g / 8 < overlap.len and overlap[g / 8] & (@as(u8, 0x80) >> @intCast(g & 7)) != 0)
                    b |= 0x40;
                for (p, [2]*List{ &xs, &ys }, [2]u8{ 0x02, 0x04 }) |v, l, short| {
                    const same = short << 3;
                    if (v == 0) {
                        b |= same;
                    } else if (v >= -255 and v <= 255) {
                        b |= short | (if (v > 0) same else 0);
                        try l.append(al, @intCast(@abs(v)));
                    } else {
                        try add16(l, al, @bitCast(@as(i16, @truncate(v))));
                    }
                }
                try flags.append(al, b);
            }
            var k: usize = 0;
            while (k < flags.items.len) {
                const b = flags.items[k];
                var run: usize = 1;
                while (k + run < flags.items.len and flags.items[k + run] == b and run < 256) run += 1;
                if (run > 2) {
                    try out.appendSlice(al, &.{ b | 8, @intCast(run - 1) });
                } else {
                    try out.appendNTimes(al, b, run);
                }
                k += run;
            }
            try out.appendSlice(al, xs.items);
            try out.appendSlice(al, ys.items);
        }
        for (box, 0..) |v, k| put16(out.items, start + 2 + 2 * k, @bitCast(@as(i16, @truncate(v))));
        try out.appendNTimes(al, 0, (pad - out.items.len % pad) % pad);
        if (out.items.len > max_size) return error.BadWoff;
    }
    loca[ng] = @intCast(out.items.len);
    gt.fmt = if (ifmt == 0 and out.items.len > 0x1fffe) 1 else @intFromBool(ifmt != 0);
    const w: usize = if (gt.fmt == 0) 2 else 4;
    const lb = try al.alloc(u8, loca.len * w);
    for (loca, 0..) |o, i| {
        if (w == 2) put16(lb, 2 * i, @intCast(o / 2)) else put32(lb, 4 * i, o);
    }
    gt.data = out.items;
    lt.data = lb;
    lt.done = true;
}

fn hmtxDecode(al: Allocator, t: []const u8, f: Font, tabs: []const Table) ![]u8 {
    const glyf = tabs[findIn(f, tabs, "glyf") orelse return error.BadWoff].data;
    const loca = tabs[findIn(f, tabs, "loca") orelse return error.BadWoff].data;
    const head = tabs[findIn(f, tabs, "head") orelse return error.BadWoff].data;
    const hhea = tabs[findIn(f, tabs, "hhea") orelse return error.BadWoff].data;
    const maxp = tabs[findIn(f, tabs, "maxp") orelse return error.BadWoff].data;
    const long = be16(head, 50) != 0;
    const ng: usize = be16(maxp, 4);
    const nh: usize = be16(hhea, 34);
    var r = Reader{ .d = t };
    const fl = try r.byte();
    if (fl & 3 == 0 or fl & 0xfc != 0 or nh == 0 or nh > ng) return error.BadWoff;
    const out = try al.alloc(u8, 4 * nh + 2 * (ng - nh));
    for (0..nh) |i| put16(out, 4 * i, try r.u16be());
    for (0..ng) |i| {
        const o = if (i < nh) 4 * i + 2 else 2 * i + 2 * nh;
        if (fl & @as(u8, if (i < nh) 1 else 2) == 0) {
            put16(out, o, try r.u16be());
            continue;
        }
        const g0: usize = if (long) be32(loca, 4 * i) else 2 * @as(usize, be16(loca, 2 * i));
        const g1: usize = if (long) be32(loca, 4 * i + 4) else 2 * @as(usize, be16(loca, 2 * i + 2));
        put16(out, o, if (g0 < g1 and g1 <= glyf.len and g1 - g0 >= 10) be16(glyf, g0 + 2) else 0);
    }
    return out;
}

// null: not a WOFF/WOFF2 file; else the SFNT file, owned by the caller.
pub fn unpack(a: Allocator, data: []const u8) !?[]u8 {
    const sig = be32(data, 0);
    if (sig != tag("wOFF") and sig != tag("wOF2")) return null;
    if (be32(data, 16) > max_size) return error.BadWoff;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    if (sig == tag("wOFF")) return try woff1(a, arena.allocator(), data);
    return try woff2(a, arena.allocator(), data);
}
