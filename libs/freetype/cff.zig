// CFF and CFF2: PostScript outlines of OpenType fonts
const std = @import("std");
const src = @import("source.zig");
const glyf = @import("glyf.zig");
const Allocator = std.mem.Allocator;

const Error = error{ InvalidFormat, InvalidOutline, OutOfMemory, ReadFailed };
const max_stack = 513;
const max_depth = 10;
const def_matrix = [6]f64{ 0.001, 0, 0, 0.001, 0, 0 };

// big-endian n-byte value at o, 0 when out of range
fn be(d: []const u8, o: u64, n: u3) u32 {
    if (o > d.len or d.len - o < n) return 0;
    var v: u32 = 0;
    for (d[@intCast(o)..][0..n]) |b| v = v << 8 | b;
    return v;
}

fn s16(u: u32) f64 {
    return @floatFromInt(@as(i16, @bitCast(@as(u16, @truncate(u)))));
}

fn toInt(v: f64) i32 {
    if (!(v > -2e9 and v < 2e9)) return 0;
    return @intFromFloat(v);
}

fn toOff(v: f64) !u64 {
    if (!(v >= 0 and v < 4294967296.0)) return error.InvalidFormat;
    return @intFromFloat(v);
}

fn bias(n: u32) i32 {
    return if (n < 1240) 107 else if (n < 33900) 1131 else 32768;
}

fn isDefault(m: [6]f64) bool {
    for (m, def_matrix) |x, y| if (@abs(x - y) > 1e-9) return false;
    return true;
}

// f applied first, then t
fn mul(f: [6]f64, t: [6]f64) [6]f64 {
    return .{
        f[0] * t[0] + f[1] * t[2],        f[0] * t[1] + f[1] * t[3],
        f[2] * t[0] + f[3] * t[2],        f[2] * t[1] + f[3] * t[3],
        f[4] * t[0] + f[5] * t[2] + t[4], f[4] * t[1] + f[5] * t[3] + t[5],
    };
}

// INDEX

const Index = struct {
    count: u32 = 0,
    osz: u3 = 1,
    offs: []const u8 = &.{},
    data: []const u8 = &.{},
    base: u64 = 0,
    size: u64 = 0,

    fn end(ix: *const Index) u64 {
        return ix.base + ix.size;
    }

    fn span(ix: *const Index, i: u32) ?[2]u64 {
        if (i >= ix.count) return null;
        const a = be(ix.offs, @as(u64, i) * ix.osz, ix.osz);
        const b = be(ix.offs, (@as(u64, i) + 1) * ix.osz, ix.osz);
        if (a < 1 or a > b or b - 1 > ix.size) return null;
        return .{ a - 1, b - 1 };
    }

    fn get(ix: *const Index, i: u32) ?[]const u8 {
        const sp = ix.span(i) orelse return null;
        if (sp[1] > ix.data.len) return null;
        return ix.data[@intCast(sp[0])..@intCast(sp[1])];
    }
};

// ITEM VARIATION STORE

fn ivd(vs: []const u8, i: u16) ?u64 {
    if (i >= be(vs, 6, 2)) return null;
    const o = be(vs, 8 + 4 * @as(u64, i), 4);
    if (o == 0 or o + 6 > vs.len) return null;
    return o;
}

fn regionCount(vs: []const u8, i: u16) ?usize {
    return be(vs, (ivd(vs, i) orelse return null) + 4, 2);
}

fn scalar(vs: []const u8, i: u16, j: usize, coords: []const i16) f64 {
    const o = ivd(vs, i) orelse return 0;
    const ri: u64 = be(vs, o + 6 + 2 * @as(u64, j), 2);
    const rl: u64 = be(vs, 2, 4);
    const axes: u64 = be(vs, rl, 2);
    if (ri >= be(vs, rl + 2, 2)) return 0;
    var f: f64 = 1;
    for (0..@intCast(axes)) |ax| {
        const p = rl + 4 + (ri * axes + ax) * 6;
        const lo = s16(be(vs, p, 2));
        const pk = s16(be(vs, p + 2, 2));
        const hi = s16(be(vs, p + 4, 2));
        const c: f64 = if (ax < coords.len) @floatFromInt(coords[ax]) else 0;
        if (pk == 0 or lo > pk or pk > hi or (lo < 0 and hi > 0) or c == pk) continue;
        if (c <= lo or c >= hi) return 0;
        f *= if (c < pk) (c - lo) / (pk - lo) else (hi - c) / (hi - pk);
    }
    return f;
}

// DICT

const Vals = struct {
    charset: u64 = 0,
    encoding: u64 = 0,
    chars: ?u64 = null,
    priv: ?[2]u64 = null,
    matrix: ?[6]f64 = null,
    ros: bool = false,
    fdarray: ?u64 = null,
    fdselect: ?u64 = null,
    vstore: ?u64 = null,
    subrs: ?u64 = null,
    vsi: u16 = 0,
};

const Dict = struct {
    d: []const u8,
    vs: []const u8,
    i: usize = 0,
    n: usize = 0,
    vsi: u16 = 0,
    st: [max_stack]f64 = undefined,

    fn byte(p: *Dict) i32 {
        const v: i32 = if (p.i < p.d.len) p.d[p.i] else 0;
        p.i += 1;
        return v;
    }

    fn next(p: *Dict) !?u16 {
        p.n = 0;
        while (p.i < p.d.len) {
            const b = p.d[p.i];
            p.i += 1;
            const v: f64 = switch (b) {
                28, 29 => blk: {
                    const w: u3 = if (b == 28) 2 else 4;
                    const u = be(p.d, p.i, w);
                    p.i += w;
                    break :blk if (b == 28) s16(u) else @floatFromInt(@as(i32, @bitCast(u)));
                },
                30 => p.real(),
                32...246 => @floatFromInt(@as(i32, b) - 139),
                247...250 => @floatFromInt((@as(i32, b) - 247) * 256 + p.byte() + 108),
                251...254 => @floatFromInt(-(@as(i32, b) - 251) * 256 - p.byte() - 108),
                12 => return 0x0c00 | @as(u16, @intCast(p.byte())),
                23 => {
                    p.blend();
                    continue;
                },
                else => return b,
            };
            if (p.n == max_stack) return error.InvalidFormat;
            p.st[p.n] = v;
            p.n += 1;
        }
        return null;
    }

    // keep the default values, drop the deltas
    fn blend(p: *Dict) void {
        if (p.n == 0) return;
        p.n -= 1;
        const n = std.math.cast(usize, toInt(p.st[p.n])) orelse 0;
        const k = regionCount(p.vs, p.vsi) orelse 0;
        if (n > p.n or n * (k + 1) > p.n) {
            p.n = 0;
            return;
        }
        p.n -= n * k;
    }

    fn real(p: *Dict) f64 {
        var m: f64 = 0;
        var sc: i32 = 0;
        var e: i32 = 0;
        var neg = false;
        var eneg = false;
        var frac = false;
        var ex = false;
        scan: while (p.i < p.d.len) {
            const b = p.d[p.i];
            p.i += 1;
            for ([2]u8{ b >> 4, b & 15 }) |q| {
                switch (q) {
                    0...9 => if (ex) {
                        e = @min(e * 10 + q, 1000);
                    } else {
                        m = m * 10 + @as(f64, @floatFromInt(q));
                        if (frac) sc -= 1;
                    },
                    0xa => frac = true,
                    0xb => ex = true,
                    0xc => {
                        ex = true;
                        eneg = true;
                    },
                    0xe => neg = true,
                    0xf => break :scan,
                    else => {},
                }
            }
        }
        if (m == 0) return 0;
        const x = std.math.clamp(sc + (if (eneg) -e else e), -400, 400);
        const v = m * std.math.pow(f64, 10, @floatFromInt(x));
        return if (neg) -v else v;
    }
};

fn parseDict(d: []const u8, vs: []const u8) !Vals {
    var p = Dict{ .d = d, .vs = vs };
    var v = Vals{};
    while (try p.next()) |op| {
        const a = p.st[0..p.n];
        if (a.len == 0) continue;
        const last = a[a.len - 1];
        switch (op) {
            15 => v.charset = try toOff(last),
            16 => v.encoding = try toOff(last),
            17 => v.chars = try toOff(last),
            18 => if (a.len >= 2) {
                v.priv = .{ try toOff(a[a.len - 2]), try toOff(last) };
            },
            19 => v.subrs = try toOff(last),
            22 => {
                p.vsi = std.math.cast(u16, toInt(last)) orelse 0;
                v.vsi = p.vsi;
            },
            24 => v.vstore = try toOff(last),
            0x0c07 => if (a.len >= 6) {
                v.matrix = a[a.len - 6 ..][0..6].*;
            },
            0x0c1e => v.ros = true,
            0x0c24 => v.fdarray = try toOff(last),
            0x0c25 => v.fdselect = try toOff(last),
            else => {},
        }
    }
    return v;
}

// FONT

const Fd = struct {
    subrs: Index = .{},
    vsi: u16 = 0,
    m: [6]f64 = .{ 1, 0, 0, 1, 0, 0 },
    xf: bool = false,
};

pub const Cff = struct {
    source: *const src.Source,
    off: u64,
    len: u64,
    cff2: bool,
    cid: bool = false,
    bufs: std.ArrayListUnmanaged([]u8) = .empty,
    gsubrs: Index = .{},
    chars: Index = .{},
    strings: Index = .{},
    fds: []Fd = &.{},
    fdsel: []const u8 = &.{},
    charset: []u16 = &.{},
    ncs: u32 = 0,
    // the built-in encoding: 0 standard, 1 expert, 2 custom; code -> glyph
    enc_kind: u8 = 0,
    codes: ?*[256]u16 = null,
    vs: []const u8 = &.{},
    fetched: u64 = 0,

    pub fn init(a: Allocator, source: *const src.Source, off: u64, len: u64, cff2: bool, upem: u16) !Cff {
        var c = Cff{ .source = source, .off = off, .len = len, .cff2 = cff2 };
        errdefer c.deinit(a);
        var hb: [5]u8 = undefined;
        const h = try c.peek(a, 0, &hb);
        if (h.len < 4 or h[0] != @as(u8, if (cff2) 2 else 1)) return error.InvalidFormat;
        var top: []const u8 = undefined;
        if (cff2) {
            if (h.len < 5) return error.InvalidFormat;
            const tl = be(h, 3, 2);
            top = try c.fetch(a, h[2], tl);
            c.gsubrs = try c.readIndex(a, @as(u64, h[2]) + tl, false);
        } else {
            const names = try c.readIndex(a, h[2], true);
            const tops = try c.readIndex(a, names.end(), false);
            top = tops.get(0) orelse return error.InvalidFormat;
            c.strings = try c.readIndex(a, tops.end(), false);
            c.gsubrs = try c.readIndex(a, c.strings.end(), false);
        }
        const t = try parseDict(top, &.{});
        if (t.vstore) |vo| try c.readVstore(a, vo);
        c.chars = try c.readIndex(a, t.chars orelse return error.InvalidFormat, true);
        if (c.chars.count == 0) return error.InvalidFormat;
        // like FreeType, only the shape of the FontMatrix is used:
        _ = upem;
        if (t.fdarray) |fo| {
            const fda = try c.readIndex(a, fo, false);
            if (fda.count == 0 or fda.count > 65536) return error.InvalidFormat;
            c.fds = try a.alloc(Fd, fda.count);
            for (c.fds, 0..) |*fd, k| {
                const d = fda.get(@intCast(k)) orelse return error.InvalidFormat;
                fd.* = try c.loadFd(a, d, t.matrix);
            }
            if (t.fdselect) |so| c.fdsel = try c.readFdSelect(a, so);
            c.cid = t.ros;
        } else {
            c.fds = try a.alloc(Fd, 1);
            c.fds[0] = try c.loadFd(a, top, null);
        }
        if (!cff2 and !c.cid) {
            try c.readCharset(a, t.charset);
            try c.readEncoding(a, t.encoding);
        }
        return c;
    }

    pub fn deinit(c: *Cff, a: Allocator) void {
        for (c.bufs.items) |b| a.free(b);
        c.bufs.deinit(a);
        a.free(c.fds);
        a.free(c.charset);
        if (c.codes) |p| a.destroy(p);
        c.* = undefined;
    }

    pub fn glyphCount(c: *const Cff) u32 {
        return c.chars.count;
    }

    pub fn encoding(c: *const Cff) ?struct { kind: u8, codes: *const [256]u16 } {
        return .{ .kind = c.enc_kind, .codes = c.codes orelse return null };
    }

    pub fn glyphName(c: *const Cff, gid: u32) ?[]const u8 {
        if (gid >= c.ncs) return null;
        const sid = c.charset[gid];
        if (sid < std_count) return stdName(sid);
        return c.strings.get(sid - std_count);
    }

    pub fn load(c: *const Cff, a: Allocator, gid: u32, coords: []const i16, out: *glyf.Glyph) !void {
        if (gid >= c.chars.count) return error.BadIndex;
        var r = Run{ .c = c, .a = a, .out = out, .coords = if (c.cff2) coords else &.{} };
        try r.glyph(gid, 0, 0);
    }

    // [at, at + n) of the table
    fn tmp(c: *const Cff, a: Allocator, at: u64, n: u64) !src.Bytes {
        if (at > c.len or n > c.len - at) return error.InvalidFormat;
        const l = std.math.cast(usize, n) orelse return error.InvalidFormat;
        return c.source.get(a, c.off +| at, l);
    }

    fn fetch(c: *Cff, a: Allocator, at: u64, n: u64) ![]const u8 {
        // shared regions must not be copied without bound:
        c.fetched += n;
        if (c.fetched > 2 * c.len + 4096) return error.InvalidFormat;
        const b = try c.tmp(a, at, n);
        if (b.owned) c.bufs.append(a, @constCast(b.data)) catch |e| {
            b.free(a);
            return e;
        };
        return b.data;
    }

    fn peek(c: *const Cff, a: Allocator, at: u64, buf: []u8) ![]u8 {
        if (at > c.len) return error.InvalidFormat;
        const n: usize = @intCast(@min(buf.len, c.len - at));
        const b = try c.tmp(a, at, n);
        defer b.free(a);
        @memcpy(buf[0..n], b.data);
        return buf[0..n];
    }

    fn readIndex(c: *Cff, a: Allocator, at: u64, lazy: bool) !Index {
        var hb: [5]u8 = undefined;
        const h = try c.peek(a, at, &hb);
        const cw: u3 = if (c.cff2) 4 else 2;
        if (h.len < cw) return error.InvalidFormat;
        var ix = Index{ .base = at + cw };
        const count = be(h, 0, cw);
        if (count == 0) return ix;
        if (h.len <= cw or h[cw] < 1 or h[cw] > 4) return error.InvalidFormat;
        ix.osz = @intCast(h[cw]);
        const n = (@as(u64, count) + 1) * ix.osz;
        ix.offs = try c.fetch(a, at + cw + 1, n);
        ix.count = count;
        ix.base = at + cw + 1 + n;
        ix.size = @min(be(ix.offs, n - ix.osz, ix.osz) -| 1, c.len - ix.base);
        if (!lazy) ix.data = try c.fetch(a, ix.base, ix.size);
        return ix;
    }

    // the length field may be too small: find the extent
    fn readVstore(c: *Cff, a: Allocator, at: u64) !void {
        var hb: [10]u8 = undefined;
        const h = try c.peek(a, at, &hb);
        const base = at + 2;
        const rl = be(h, 4, 4);
        const n = be(h, 8, 2);
        var rb: [4]u8 = undefined;
        const r = try c.peek(a, base + rl, &rb);
        var ext = @max(be(h, 0, 2), 8 + 4 * @as(u64, n), rl + 4 + 6 * @as(u64, be(r, 0, 2)) * be(r, 2, 2));
        const offs = try c.tmp(a, base + 8, 4 * @as(u64, n));
        defer offs.free(a);
        for (0..n) |i| {
            const o = be(offs.data, 4 * i, 4);
            var ib: [6]u8 = undefined;
            const v = try c.peek(a, base + o, &ib);
            ext = @max(ext, o + 6 + 2 * @as(u64, be(v, 4, 2)));
        }
        c.vs = try c.fetch(a, base, @min(ext, c.len - base));
    }

    fn loadFd(c: *Cff, a: Allocator, dict: []const u8, top: ?[6]f64) !Fd {
        const v = try parseDict(dict, c.vs);
        var fd = Fd{};
        if (v.priv) |p| {
            const b = try c.tmp(a, p[1], p[0]);
            defer b.free(a);
            const pv = try parseDict(b.data, c.vs);
            fd.vsi = pv.vsi;
            if (pv.subrs) |so| fd.subrs = try c.readIndex(a, p[1] + so, false);
        }
        var m = v.matrix orelse top orelse def_matrix;
        if (v.matrix != null and top != null and !isDefault(top.?)) m = mul(m, top.?);
        // only the shape matters, not the scale:
        const sc = if (m[3] != 0) @abs(m[3]) else @abs(m[0]);
        if (sc == 0) return fd;
        for (&fd.m, m) |*d, x| d.* = x / sc;
        for (fd.m, [6]f64{ 1, 0, 0, 1, 0, 0 }) |x, y| {
            if (@abs(x - y) > 1e-6) fd.xf = true;
        }
        return fd;
    }

    fn readFdSelect(c: *Cff, a: Allocator, at: u64) ![]const u8 {
        var hb: [5]u8 = undefined;
        const h = try c.peek(a, at, &hb);
        const n: u64 = switch (be(h, 0, 1)) {
            0 => 1 + @as(u64, c.chars.count),
            3 => 5 + 3 * @as(u64, be(h, 1, 2)),
            4 => 9 + 6 * @as(u64, be(h, 1, 4)),
            else => return error.InvalidFormat,
        };
        return c.fetch(a, at, @min(n, c.len - at));
    }

    fn readCharset(c: *Cff, a: Allocator, at: u64) !void {
        const n = c.chars.count;
        c.charset = try a.alloc(u16, n);
        if (at <= 2) {
            var g: u32 = 0;
            for (predef_charsets[@intCast(at)]) |rg| {
                var sid = rg[0];
                while (sid <= rg[1] and g < n) : (sid += 1) {
                    c.charset[g] = sid;
                    g += 1;
                }
            }
            c.ncs = g;
            return;
        }
        c.charset[0] = 0;
        const b = c.tmp(a, at, @min(c.len -| at, 1 + 4 * @as(u64, n))) catch return;
        defer b.free(a);
        const d = b.data;
        const f = be(d, 0, 1);
        var g: u32 = 1;
        var p: u64 = 1;
        while (g < n and p < d.len and f <= 2) {
            if (f == 0) {
                c.charset[g] = @intCast(be(d, p, 2));
                g += 1;
                p += 2;
                continue;
            }
            const first = be(d, p, 2);
            const left = be(d, p + 2, if (f == 1) 1 else 2);
            p += if (f == 1) 3 else 4;
            var j: u32 = 0;
            while (j <= left and g < n) : (j += 1) {
                c.charset[g] = @truncate(first + j);
                g += 1;
            }
        }
        c.ncs = g;
    }

    fn fdOf(c: *const Cff, gid: u32) *const Fd {
        const d = c.fdsel;
        var fd: u32 = 0;
        if (d.len > 0) switch (d[0]) {
            0 => fd = be(d, 1 + @as(u64, gid), 1),
            3, 4 => {
                const w: u3 = if (d[0] == 3) 2 else 4;
                const rs: u64 = w + w / 2;
                const nr: u64 = be(d, 1, w);
                const hs: u64 = 1 + @as(u64, w);
                var lo: u64 = 0;
                var hi = nr;
                while (lo < hi) {
                    const mid = (lo + hi) / 2;
                    if (be(d, hs + mid * rs, w) <= gid) lo = mid + 1 else hi = mid;
                }
                if (lo > 0 and gid < be(d, hs + nr * rs, w))
                    fd = be(d, hs + (lo - 1) * rs + w, w / 2);
            },
            else => {},
        };
        return &c.fds[if (fd < c.fds.len) fd else 0];
    }

    fn sidGlyph(c: *const Cff, sid: u16) u16 {
        if (sid == 0) return 0;
        for (c.charset[0..c.ncs], 0..) |v, g| if (v == sid) return @intCast(g);
        return 0;
    }

    fn readEncoding(c: *Cff, a: Allocator, at: u64) !void {
        const codes = try a.create([256]u16);
        @memset(codes, 0);
        c.codes = codes;
        if (at <= 1) {
            c.enc_kind = @intCast(at);
            if (at == 0) {
                for (32..127) |k| codes[k] = c.sidGlyph(@intCast(k - 31));
                for (std_enc_hi, 0..) |e, k| codes[e] = c.sidGlyph(@intCast(96 + k));
            } else {
                var i: usize = 0;
                while (i + 2 < expert_runs.len) : (i += 3) {
                    for (0..expert_runs[i + 2]) |k| codes[expert_runs[i] + k] = c.sidGlyph(@intCast(expert_runs[i + 1] + k));
                }
            }
            return;
        }
        c.enc_kind = 2;
        var buf: [1 + 1 + 2 * 256 + 1 + 3 * 256]u8 = undefined;
        const d = try c.peek(a, at, &buf);
        if (d.len < 2) return;
        const format = d[0];
        var p: usize = 2;
        var gid: u32 = 1;
        if (format & 0x7f == 0) {
            for (0..d[1]) |_| {
                if (p >= d.len) return;
                if (gid < c.ncs) codes[d[p]] = @intCast(gid);
                gid += 1;
                p += 1;
            }
        } else if (format & 0x7f == 1) {
            for (0..d[1]) |_| {
                if (p + 1 >= d.len) return;
                for (0..@as(usize, d[p + 1]) + 1) |k| {
                    const code = @as(usize, d[p]) + k;
                    if (code < 256 and gid < c.ncs) codes[code] = @intCast(gid);
                    gid += 1;
                }
                p += 2;
            }
        } else return;
        if (format & 0x80 != 0 and p < d.len) {
            const n = d[p];
            p += 1;
            for (0..n) |_| {
                if (p + 2 >= d.len) return;
                codes[d[p]] = c.sidGlyph(@intCast(be(d, p + 1, 2)));
                p += 3;
            }
        }
    }

    // the glyph of a Standard Encoding code, for seac
    fn stdGlyph(c: *const Cff, code: i32) ?u32 {
        var sid: u16 = 0;
        if (code >= 32 and code <= 126) sid = @intCast(code - 31);
        for (std_enc_hi, 0..) |e, k| {
            if (e == code) sid = @intCast(96 + k);
        }
        if (sid == 0) return null;
        for (c.charset[0..c.ncs], 0..) |v, g| if (v == sid) return @intCast(g);
        return null;
    }
};

// CHARSTRINGS

const Run = struct {
    c: *const Cff,
    a: Allocator,
    out: *glyf.Glyph,
    coords: []const i16,
    fd: *const Fd = undefined,
    st: [max_stack]f64 = undefined,
    sp: usize = 0,
    x: f64 = 0,
    y: f64 = 0,
    ox: f64 = 0,
    oy: f64 = 0,
    start: usize = 0,
    open: bool = false,
    stems: u32 = 0,
    width: bool = false,
    done: bool = false,
    seac: bool = true,
    vsi: u16 = 0,
    budget: u32 = 1 << 22,
    rnd: u32 = 1,
    trans: [32]f64 = [_]f64{0} ** 32,

    fn glyph(r: *Run, gid: u32, ox: f64, oy: f64) Error!void {
        const c = r.c;
        const sp = c.chars.span(gid) orelse return error.InvalidFormat;
        const b = try c.tmp(r.a, c.chars.base + sp[0], sp[1] - sp[0]);
        defer b.free(r.a);
        r.fd = c.fdOf(gid);
        r.vsi = r.fd.vsi;
        r.sp = 0;
        r.x = 0;
        r.y = 0;
        r.ox = ox;
        r.oy = oy;
        r.open = false;
        r.stems = 0;
        r.width = false;
        r.done = false;
        try r.exec(b.data, 0);
        try r.close();
    }

    fn push(r: *Run, v: f64) !void {
        if (r.sp >= @as(usize, if (r.c.cff2) max_stack else 48)) return error.InvalidOutline;
        r.st[r.sp] = v;
        r.sp += 1;
    }

    fn pop(r: *Run) !f64 {
        if (r.sp == 0) return error.InvalidOutline;
        r.sp -= 1;
        return r.st[r.sp];
    }

    fn arg(r: *const Run, k: usize) f64 {
        return if (k < r.sp) r.st[k] else 0;
    }

    fn top(r: *const Run, k: usize) f64 {
        return if (k <= r.sp) r.st[r.sp - k] else 0;
    }

    // the optional width before the first stack-clearing operator
    fn clearing(r: *Run, has_width: bool) void {
        if (r.width) return;
        r.width = true;
        if (!has_width or r.c.cff2 or r.sp == 0) return;
        std.mem.copyForwards(f64, r.st[0 .. r.sp - 1], r.st[1..r.sp]);
        r.sp -= 1;
    }

    fn stem(r: *Run) void {
        r.clearing(r.sp % 2 == 1);
        r.stems +|= @intCast(r.sp / 2);
        r.sp = 0;
    }

    // tag 0: the end of a line, dropped when zero-length
    fn add(r: *Run, x: f64, y: f64, tag: u8) !void {
        const o = r.out;
        if (o.pts.items.len >= 0xFFFF) return error.InvalidOutline;
        var px = x + r.ox;
        var py = y + r.oy;
        if (r.fd.xf) {
            const m = r.fd.m;
            const tx = m[0] * px + m[2] * py + m[4];
            py = m[1] * px + m[3] * py + m[5];
            px = tx;
        }
        if (!(@abs(px) < 1e9 and @abs(py) < 1e9)) return error.InvalidOutline;
        // on a 1/1024 grid like FreeType:
        const q = [2]f32{ @floatCast(@round(px * 1024) / 1024), @floatCast(@round(py * 1024) / 1024) };
        const n = o.pts.items.len;
        if (tag == 0 and n > r.start and o.pts.items[n - 1][0] == q[0] and o.pts.items[n - 1][1] == q[1]) return;
        try o.pts.ensureUnusedCapacity(r.a, 1);
        try o.tags.ensureUnusedCapacity(r.a, 1);
        o.pts.appendAssumeCapacity(q);
        o.tags.appendAssumeCapacity(@max(tag, 1));
    }

    fn close(r: *Run) !void {
        if (!r.open) return;
        r.open = false;
        const o = r.out;
        var n = o.pts.items.len;
        const p = o.pts.items;
        const same = p[n - 1][0] == p[r.start][0] and p[n - 1][1] == p[r.start][1];
        if (n - r.start > 1 and o.tags.items[n - 1] == 1 and same) n -= 1;
        if (n - r.start < 2) n = r.start;
        o.pts.shrinkRetainingCapacity(n);
        o.tags.shrinkRetainingCapacity(n);
        if (n > r.start) try o.ends.append(r.a, @intCast(n - 1));
    }

    fn move(r: *Run, dx: f64, dy: f64) !void {
        try r.close();
        r.x += dx;
        r.y += dy;
        r.start = r.out.pts.items.len;
        try r.add(r.x, r.y, 1);
        r.open = true;
    }

    fn line(r: *Run, dx: f64, dy: f64) !void {
        if (!r.open) try r.move(0, 0);
        r.x += dx;
        r.y += dy;
        try r.add(r.x, r.y, 0);
    }

    fn curve(r: *Run, d: [6]f64) !void {
        if (!r.open) try r.move(0, 0);
        const x1 = r.x + d[0];
        const y1 = r.y + d[1];
        const x2 = x1 + d[2];
        const y2 = y1 + d[3];
        r.x = x2 + d[4];
        r.y = y2 + d[5];
        try r.add(x1, y1, 2);
        try r.add(x2, y2, 2);
        try r.add(r.x, r.y, 1);
    }

    fn exec(r: *Run, code: []const u8, depth: u32) Error!void {
        if (depth > max_depth) return error.InvalidOutline;
        var i: usize = 0;
        while (i < code.len and !r.done) {
            if (r.budget == 0) return error.InvalidOutline;
            r.budget -= 1;
            const b = code[i];
            i += 1;
            if (b >= 32 or b == 28) {
                var v: f64 = undefined;
                if (b == 28 or b == 255) {
                    const w: u3 = if (b == 28) 2 else 4;
                    if (code.len - i < w) return error.InvalidOutline;
                    const u = be(code, i, w);
                    v = if (b == 28) s16(u) else @as(f64, @floatFromInt(@as(i32, @bitCast(u)))) / 65536;
                    i += w;
                } else if (b <= 246) {
                    v = @floatFromInt(@as(i32, b) - 139);
                } else {
                    if (i >= code.len) return error.InvalidOutline;
                    const w: i32 = code[i];
                    i += 1;
                    v = @floatFromInt(if (b <= 250)
                        (@as(i32, b) - 247) * 256 + w + 108
                    else
                        -(@as(i32, b) - 251) * 256 - w - 108);
                }
                try r.push(v);
                continue;
            }
            const st = r.st[0..r.sp];
            switch (b) {
                1, 3, 18, 23 => r.stem(),
                19, 20 => {
                    if (r.sp > 0) r.stem() else r.clearing(false);
                    i +|= (@as(usize, @min(r.stems, 0xFFFF)) + 7) / 8;
                },
                // movetos take their arguments from the top:
                21 => {
                    r.clearing(r.sp > 2);
                    try r.move(r.top(2), r.top(1));
                },
                22 => {
                    r.clearing(r.sp > 1);
                    try r.move(r.top(1), 0);
                },
                4 => {
                    r.clearing(r.sp > 1);
                    try r.move(0, r.top(1));
                },
                5 => {
                    var k: usize = 0;
                    while (k + 2 <= st.len) : (k += 2) try r.line(st[k], st[k + 1]);
                },
                6, 7 => {
                    var h = b == 6;
                    for (st) |d| {
                        if (h) try r.line(d, 0) else try r.line(0, d);
                        h = !h;
                    }
                },
                8 => {
                    var k: usize = 0;
                    while (k + 6 <= st.len) : (k += 6) try r.curve(st[k..][0..6].*);
                },
                24 => {
                    var k: usize = 0;
                    while (k + 8 <= st.len) : (k += 6) try r.curve(st[k..][0..6].*);
                    if (k + 2 <= st.len) try r.line(st[k], st[k + 1]);
                },
                25 => {
                    var k: usize = 0;
                    while (k + 8 <= st.len) : (k += 2) try r.line(st[k], st[k + 1]);
                    if (k + 6 <= st.len) try r.curve(st[k..][0..6].*);
                },
                26, 27 => {
                    var k: usize = st.len % 2;
                    var e: f64 = if (k == 1) st[0] else 0;
                    while (k + 4 <= st.len) : (k += 4) {
                        const q = st[k..][0..4];
                        try r.curve(if (b == 27)
                            .{ q[0], e, q[1], q[2], q[3], 0 }
                        else
                            .{ e, q[0], q[1], q[2], 0, q[3] });
                        e = 0;
                    }
                },
                30, 31 => {
                    var h = b == 31;
                    var k: usize = 0;
                    while (k + 4 <= st.len) : (k += 4) {
                        const q = st[k..][0..4];
                        const e: f64 = if (st.len - k == 5) st[k + 4] else 0;
                        try r.curve(if (h)
                            .{ q[0], 0, q[1], q[2], e, q[3] }
                        else
                            .{ 0, q[0], q[1], q[2], q[3], e });
                        h = !h;
                    }
                },
                10, 29 => {
                    const ix = if (b == 10) &r.fd.subrs else &r.c.gsubrs;
                    const n = toInt(try r.pop()) + bias(ix.count);
                    const u = std.math.cast(u32, n) orelse return error.InvalidOutline;
                    try r.exec(ix.get(u) orelse return error.InvalidOutline, depth + 1);
                    continue;
                },
                11 => return,
                14 => if (!r.c.cff2) {
                    r.clearing(r.sp == 1 or r.sp == 5);
                    if (r.sp >= 4) return r.seacOp();
                    try r.close();
                    r.done = true;
                    return;
                },
                15 => if (r.c.cff2) {
                    r.vsi = std.math.cast(u16, toInt(try r.pop())) orelse return error.InvalidOutline;
                },
                16 => if (r.c.cff2) {
                    try r.blend();
                    continue;
                },
                12 => {
                    if (i >= code.len) return error.InvalidOutline;
                    i += 1;
                    if (try r.escape(code[i - 1])) continue;
                },
                else => {},
            }
            r.sp = 0;
        }
    }

    // endchar with adx ady bchar achar: base and accent glyphs
    fn seacOp(r: *Run) Error!void {
        const s = r.st[r.sp - 4 ..][0..4].*;
        if (!r.seac) return error.InvalidOutline;
        r.seac = false;
        r.done = true;
        const base = r.c.stdGlyph(toInt(s[2])) orelse return;
        const accent = r.c.stdGlyph(toInt(s[3])) orelse return;
        try r.close();
        try r.glyph(accent, s[0], s[1]);
        try r.glyph(base, 0, 0);
        r.done = true;
    }

    fn blend(r: *Run) !void {
        const n = std.math.cast(usize, toInt(try r.pop())) orelse return error.InvalidOutline;
        const vs = r.c.vs;
        const k = regionCount(vs, r.vsi) orelse return error.InvalidOutline;
        if (n > r.sp or n * (k + 1) > r.sp) return error.InvalidOutline;
        const base = r.sp - n * (k + 1);
        if (r.coords.len > 0) for (0..k) |j| {
            const sc = scalar(vs, r.vsi, j, r.coords);
            if (sc == 0) continue;
            for (0..n) |q| r.st[base + q] += sc * r.st[base + n + q * k + j];
        };
        r.sp = base + n;
    }

    // true if the operator keeps the stack
    fn escape(r: *Run, e: u8) !bool {
        const g = Run.arg;
        switch (e) {
            34 => {
                try r.curve(.{ g(r, 0), 0, g(r, 1), g(r, 2), g(r, 3), 0 });
                try r.curve(.{ g(r, 4), 0, g(r, 5), -g(r, 2), g(r, 6), 0 });
            },
            35 => {
                try r.curve(.{ g(r, 0), g(r, 1), g(r, 2), g(r, 3), g(r, 4), g(r, 5) });
                try r.curve(.{ g(r, 6), g(r, 7), g(r, 8), g(r, 9), g(r, 10), g(r, 11) });
            },
            36 => {
                const dy = -(g(r, 1) + g(r, 3) + g(r, 7));
                try r.curve(.{ g(r, 0), g(r, 1), g(r, 2), g(r, 3), g(r, 4), 0 });
                try r.curve(.{ g(r, 5), 0, g(r, 6), g(r, 7), g(r, 8), dy });
            },
            37 => {
                var dx: f64 = 0;
                var dy: f64 = 0;
                for (0..5) |k| {
                    dx += g(r, 2 * k);
                    dy += g(r, 2 * k + 1);
                }
                const d6 = g(r, 10);
                const l = if (@abs(dx) > @abs(dy)) [2]f64{ d6, -dy } else [2]f64{ -dx, d6 };
                try r.curve(.{ g(r, 0), g(r, 1), g(r, 2), g(r, 3), g(r, 4), g(r, 5) });
                try r.curve(.{ g(r, 6), g(r, 7), g(r, 8), g(r, 9), l[0], l[1] });
            },
            3, 4, 10, 11, 12, 15, 24 => {
                const y = try r.pop();
                const x = try r.pop();
                try r.push(switch (e) {
                    3 => @floatFromInt(@intFromBool(x != 0 and y != 0)),
                    4 => @floatFromInt(@intFromBool(x != 0 or y != 0)),
                    10 => x + y,
                    11 => x - y,
                    12 => if (y == 0) 0 else x / y,
                    15 => @floatFromInt(@intFromBool(x == y)),
                    else => x * y,
                });
            },
            5, 9, 14, 26, 27 => {
                const x = try r.pop();
                if (e == 27) try r.push(x);
                try r.push(switch (e) {
                    5 => @floatFromInt(@intFromBool(x == 0)),
                    9 => @abs(x),
                    14 => -x,
                    26 => if (x > 0) @sqrt(x) else 0,
                    else => x,
                });
            },
            18 => _ = try r.pop(),
            20 => {
                const k = toInt(try r.pop());
                const v = try r.pop();
                if (k >= 0 and k < 32) r.trans[@intCast(k)] = v;
            },
            21 => {
                const k = toInt(try r.pop());
                try r.push(if (k >= 0 and k < 32) r.trans[@intCast(k)] else 0);
            },
            22 => {
                const v2 = try r.pop();
                const v1 = try r.pop();
                const s2 = try r.pop();
                const s1 = try r.pop();
                try r.push(if (v1 <= v2) s1 else s2);
            },
            23 => {
                r.rnd = r.rnd *% 1103515245 +% 12345;
                try r.push(@as(f64, @floatFromInt((r.rnd >> 8 & 0xFFFF) + 1)) / 65536.0);
            },
            28 => {
                if (r.sp < 2) return error.InvalidOutline;
                std.mem.swap(f64, &r.st[r.sp - 1], &r.st[r.sp - 2]);
            },
            29 => {
                const k: usize = @intCast(@max(0, toInt(try r.pop())));
                if (k >= r.sp) return error.InvalidOutline;
                try r.push(r.st[r.sp - 1 - k]);
            },
            30 => {
                const j = toInt(try r.pop());
                const n = toInt(try r.pop());
                if (n < 0 or n > r.sp) return error.InvalidOutline;
                if (n > 0) {
                    const nu: usize = @intCast(n);
                    const sh: usize = @intCast(@mod(-@as(i64, j), n));
                    std.mem.rotate(f64, r.st[r.sp - nu .. r.sp], sh);
                }
            },
            else => return false,
        }
        return e < 34 or e > 37;
    }
};

// STANDARD STRINGS

// Expert Encoding: code, SID, count
const expert_runs = [_]u16{
    32, 1, 1, 33, 229, 2, 36, 231, 8, 44, 13, 3, 47, 99, 1, 48, 239, 10, 58, 27, 2, 60, 249, 4, 65, 253, 5, 73, 258, 1, 76, 259, 4, 82, 263, 3, 86, 266, 1, 87, 109, 2, 89, 267, 3, 93, 270, 34, 161, 304, 3, 166, 307, 5, 172, 312, 1, 175, 313, 1, 178, 314, 2, 182, 316, 3, 188, 158, 1, 189, 155, 1, 190, 163, 1, 191, 319, 7, 200, 326, 1, 201, 150, 1, 202, 164, 1, 203, 169, 1, 204, 327, 52,
};

const std_enc_hi = [_]u8{
    161, 162, 163, 164, 165, 166, 167, 168, 169, 170, 171, 172, 173, 174,
    175, 177, 178, 179, 180, 182, 183, 184, 185, 186, 187, 188, 189, 191,
    193, 194, 195, 196, 197, 198, 199, 200, 202, 203, 205, 206, 207, 208,
    225, 227, 232, 233, 234, 235, 241, 245, 248, 249, 250, 251,
};

// ISOAdobe, Expert, and ExpertSubset as SID ranges
const predef_charsets = [3][]const [2]u16{
    &.{.{ 0, 228 }},
    &.{
        .{ 0, 1 },     .{ 229, 238 }, .{ 13, 15 },   .{ 99, 99 },   .{ 239, 248 },
        .{ 27, 28 },   .{ 249, 266 }, .{ 109, 110 }, .{ 267, 318 }, .{ 158, 158 },
        .{ 155, 155 }, .{ 163, 163 }, .{ 319, 326 }, .{ 150, 150 }, .{ 164, 164 },
        .{ 169, 169 }, .{ 327, 378 },
    },
    &.{
        .{ 0, 1 },     .{ 231, 232 }, .{ 235, 238 }, .{ 13, 15 },   .{ 99, 99 },
        .{ 239, 248 }, .{ 27, 28 },   .{ 249, 251 }, .{ 253, 266 }, .{ 109, 110 },
        .{ 267, 270 }, .{ 272, 272 }, .{ 300, 302 }, .{ 305, 305 }, .{ 314, 315 },
        .{ 158, 158 }, .{ 155, 155 }, .{ 163, 163 }, .{ 320, 326 }, .{ 150, 150 },
        .{ 164, 164 }, .{ 169, 169 }, .{ 327, 346 },
    },
};

const std_count = 391;

const std_names =
    \\.notdef space exclam quotedbl numbersign dollar percent ampersand
    \\quoteright parenleft parenright asterisk plus comma hyphen period slash
    \\zero one two three four five six seven eight nine colon semicolon less
    \\equal greater question at A B C D E F G H I J K L M N O P Q R S T U V W X
    \\Y Z bracketleft backslash bracketright asciicircum underscore quoteleft
    \\a b c d e f g h i j k l m n o p q r s t u v w x y z braceleft bar
    \\braceright asciitilde exclamdown cent sterling fraction yen florin section
    \\currency quotesingle quotedblleft guillemotleft guilsinglleft
    \\guilsinglright fi fl endash dagger daggerdbl periodcentered paragraph
    \\bullet quotesinglbase quotedblbase quotedblright guillemotright ellipsis
    \\perthousand questiondown grave acute circumflex tilde macron breve
    \\dotaccent dieresis ring cedilla hungarumlaut ogonek caron emdash AE
    \\ordfeminine Lslash Oslash OE ordmasculine ae dotlessi lslash oslash oe
    \\germandbls onesuperior logicalnot mu trademark Eth onehalf plusminus Thorn
    \\onequarter divide brokenbar degree thorn threequarters twosuperior
    \\registered minus eth multiply threesuperior copyright Aacute Acircumflex
    \\Adieresis Agrave Aring Atilde Ccedilla Eacute Ecircumflex Edieresis Egrave
    \\Iacute Icircumflex Idieresis Igrave Ntilde Oacute Ocircumflex Odieresis
    \\Ograve Otilde Scaron Uacute Ucircumflex Udieresis Ugrave Yacute Ydieresis
    \\Zcaron aacute acircumflex adieresis agrave aring atilde ccedilla eacute
    \\ecircumflex edieresis egrave iacute icircumflex idieresis igrave ntilde
    \\oacute ocircumflex odieresis ograve otilde scaron uacute ucircumflex
    \\udieresis ugrave yacute ydieresis zcaron exclamsmall Hungarumlautsmall
    \\dollaroldstyle dollarsuperior ampersandsmall Acutesmall parenleftsuperior
    \\parenrightsuperior twodotenleader onedotenleader zerooldstyle oneoldstyle
    \\twooldstyle threeoldstyle fouroldstyle fiveoldstyle sixoldstyle
    \\sevenoldstyle eightoldstyle nineoldstyle commasuperior
    \\threequartersemdash periodsuperior questionsmall asuperior bsuperior
    \\centsuperior dsuperior esuperior isuperior lsuperior msuperior nsuperior
    \\osuperior rsuperior ssuperior tsuperior ff ffi ffl parenleftinferior
    \\parenrightinferior Circumflexsmall hyphensuperior Gravesmall Asmall Bsmall
    \\Csmall Dsmall Esmall Fsmall Gsmall Hsmall Ismall Jsmall Ksmall Lsmall
    \\Msmall Nsmall Osmall Psmall Qsmall Rsmall Ssmall Tsmall Usmall Vsmall
    \\Wsmall Xsmall Ysmall Zsmall colonmonetary onefitted rupiah Tildesmall
    \\exclamdownsmall centoldstyle Lslashsmall Scaronsmall Zcaronsmall
    \\Dieresissmall Brevesmall Caronsmall Dotaccentsmall Macronsmall figuredash
    \\hypheninferior Ogoneksmall Ringsmall Cedillasmall questiondownsmall
    \\oneeighth threeeighths fiveeighths seveneighths onethird twothirds
    \\zerosuperior foursuperior fivesuperior sixsuperior sevensuperior
    \\eightsuperior ninesuperior zeroinferior oneinferior twoinferior
    \\threeinferior fourinferior fiveinferior sixinferior seveninferior
    \\eightinferior nineinferior centinferior dollarinferior periodinferior
    \\commainferior Agravesmall Aacutesmall Acircumflexsmall Atildesmall
    \\Adieresissmall Aringsmall AEsmall Ccedillasmall Egravesmall Eacutesmall
    \\Ecircumflexsmall Edieresissmall Igravesmall Iacutesmall Icircumflexsmall
    \\Idieresissmall Ethsmall Ntildesmall Ogravesmall Oacutesmall
    \\Ocircumflexsmall Otildesmall Odieresissmall OEsmall Oslashsmall
    \\Ugravesmall Uacutesmall Ucircumflexsmall Udieresissmall Yacutesmall
    \\Thornsmall Ydieresissmall 001.000 001.001 001.002 001.003 Black Bold Book
    \\Light Medium Regular Roman Semibold
;

// start of each name, and one past the end
const std_starts = blk: {
    @setEvalBranchQuota(20000);
    var st: [std_count + 1]u16 = undefined;
    var n = 1;
    st[0] = 0;
    for (std_names, 0..) |ch, i| if (ch == ' ' or ch == '\n') {
        st[n] = i + 1;
        n += 1;
    };
    if (n != std_count or std_enc_hi.len != 54) @compileError("bad tables");
    st[n] = std_names.len + 1;
    break :blk st;
};

fn stdName(sid: u16) []const u8 {
    return std_names[std_starts[sid] .. std_starts[sid + 1] - 1];
}
