// Brotli decompression (RFC 7932)
const std = @import("std");
const Allocator = std.mem.Allocator;

// STATIC DATA

const dict_zz = @embedFile("brotli-dict.zz");
const dict_size = 122784;
const ndbits = [25]u5{ 0, 0, 0, 0, 10, 10, 11, 11, 10, 10, 10, 10, 10, 9, 9, 8, 7, 7, 8, 7, 7, 6, 6, 5, 5 };
const doffset = blk: {
    var o: [25]u32 = undefined;
    var x: u32 = 0;
    for (0..25) |l| {
        o[l] = x;
        if (l >= 4) x += l << ndbits[l];
    }
    if (x != dict_size) @compileError("dictionary size");
    break :blk o;
};

// prefix, elementary transform (0 identity, 1/2 ferment first/all,
// 3..11 omit first 1..9, 12..20 omit last 1..9), suffix:
const transforms = [121]struct { []const u8, u8, []const u8 }{
    .{ "", 0, "" },        .{ "", 0, " " },     .{ " ", 0, " " },        .{ "", 3, "" },              .{ "", 1, " " },
    .{ "", 0, " the " },   .{ " ", 0, "" },     .{ "s ", 0, " " },       .{ "", 0, " of " },          .{ "", 1, "" },
    .{ "", 0, " and " },   .{ "", 4, "" },      .{ "", 12, "" },         .{ ", ", 0, " " },           .{ "", 0, ", " },
    .{ " ", 1, " " },      .{ "", 0, " in " },  .{ "", 0, " to " },      .{ "e ", 0, " " },           .{ "", 0, "\"" },
    .{ "", 0, "." },       .{ "", 0, "\">" },   .{ "", 0, "\n" },        .{ "", 14, "" },             .{ "", 0, "]" },
    .{ "", 0, " for " },   .{ "", 5, "" },      .{ "", 13, "" },         .{ "", 0, " a " },           .{ "", 0, " that " },
    .{ " ", 1, "" },       .{ "", 0, ". " },    .{ ".", 0, "" },         .{ " ", 0, ", " },           .{ "", 6, "" },
    .{ "", 0, " with " },  .{ "", 0, "'" },     .{ "", 0, " from " },    .{ "", 0, " by " },          .{ "", 7, "" },
    .{ "", 8, "" },        .{ " the ", 0, "" }, .{ "", 15, "" },         .{ "", 0, ". The " },        .{ "", 2, "" },
    .{ "", 0, " on " },    .{ "", 0, " as " },  .{ "", 0, " is " },      .{ "", 18, "" },             .{ "", 12, "ing " },
    .{ "", 0, "\n\t" },    .{ "", 0, ":" },     .{ " ", 0, ". " },       .{ "", 0, "ed " },           .{ "", 11, "" },
    .{ "", 9, "" },        .{ "", 17, "" },     .{ "", 0, "(" },         .{ "", 1, ", " },            .{ "", 19, "" },
    .{ "", 0, " at " },    .{ "", 0, "ly " },   .{ " the ", 0, " of " }, .{ "", 16, "" },             .{ "", 20, "" },
    .{ " ", 1, ", " },     .{ "", 1, "\"" },    .{ ".", 0, "(" },        .{ "", 2, " " },             .{ "", 1, "\">" },
    .{ "", 0, "=\"" },     .{ " ", 0, "." },    .{ ".com/", 0, "" },     .{ " the ", 0, " of the " }, .{ "", 1, "'" },
    .{ "", 0, ". This " }, .{ "", 0, "," },     .{ ".", 0, " " },        .{ "", 1, "(" },             .{ "", 1, "." },
    .{ "", 0, " not " },   .{ " ", 0, "=\"" },  .{ "", 0, "er " },       .{ " ", 2, " " },            .{ "", 0, "al " },
    .{ " ", 2, "" },       .{ "", 0, "='" },    .{ "", 2, "\"" },        .{ "", 1, ". " },            .{ " ", 0, "(" },
    .{ "", 0, "ful " },    .{ " ", 1, ". " },   .{ "", 0, "ive " },      .{ "", 0, "less " },         .{ "", 2, "'" },
    .{ "", 0, "est " },    .{ " ", 1, "." },    .{ "", 2, "\">" },       .{ " ", 0, "='" },           .{ "", 1, "," },
    .{ "", 0, "ize " },    .{ "", 2, "." },     .{ "\xc2\xa0", 0, "" },  .{ " ", 0, "," },            .{ "", 1, "=\"" },
    .{ "", 2, "=\"" },     .{ "", 0, "ous " },  .{ "", 2, ", " },        .{ "", 1, "='" },            .{ " ", 1, "," },
    .{ " ", 2, "=\"" },    .{ " ", 2, ", " },   .{ "", 2, "," },         .{ "", 2, "(" },             .{ "", 2, ". " },
    .{ " ", 2, "." },      .{ "", 2, "='" },    .{ " ", 2, ". " },       .{ " ", 1, "=\"" },          .{ " ", 2, "='" },
    .{ " ", 1, "='" },
};

// context ID lookup tables
const lut0 = blk: {
    var t: [256]u8 = undefined;
    for (&t, 0..) |*v, i| v.* = switch (i) {
        '\t', '\n', '\r' => 4,
        ' ' => 8,
        '"', '\'' => 16,
        '%' => 20,
        '(', '<', '[', '{' => 24,
        ')', '>', ']', '}' => 28,
        ',', ':', ';' => 32,
        '.' => 36,
        '=' => 40,
        '0'...'9' => 44,
        'A', 'E', 'I', 'O', 'U' => 48,
        'B'...'D', 'F'...'H', 'J'...'N', 'P'...'T', 'V'...'Z' => 52,
        'a', 'e', 'i', 'o', 'u' => 56,
        'b'...'d', 'f'...'h', 'j'...'n', 'p'...'t', 'v'...'z' => 60,
        '!', '#', '$', '&', '*', '+', '-', '/', '?', '@', '\\', '^', '_', '`', '|', '~' => 12,
        0x80...0xbf => i & 1,
        0xc0...0xff => 2 + (i & 1),
        else => 0,
    };
    break :blk t;
};
const lut1 = blk: {
    var t: [256]u8 = undefined;
    for (&t, 0..) |*v, i| v.* = switch (i) {
        '0'...'9', 'A'...'Z', 0xe0...0xff => 2,
        'a'...'z' => 3,
        '!'...'/', ':'...'@', '['...'`', '{'...'~' => 1,
        else => 0,
    };
    break :blk t;
};
const lut2 = blk: {
    var t: [256]u8 = undefined;
    for (&t, 0..) |*v, i| v.* = switch (i) {
        0 => 0,
        1...15 => 1,
        16...63 => 2,
        64...127 => 3,
        128...191 => 4,
        192...239 => 5,
        240...254 => 6,
        else => 7,
    };
    break :blk t;
};

const blen_base = [26]u32{ 1, 5, 9, 13, 17, 25, 33, 41, 49, 65, 81, 97, 113, 145, 177, 209, 241, 305, 369, 497, 753, 1265, 2289, 4337, 8433, 16625 };
const blen_extra = [26]u5{ 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 7, 8, 9, 10, 11, 12, 13, 24 };
const ins_base = [24]u32{ 0, 1, 2, 3, 4, 5, 6, 8, 10, 14, 18, 26, 34, 50, 66, 98, 130, 194, 322, 578, 1090, 2114, 6210, 22594 };
const ins_extra = [24]u5{ 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 12, 14, 24 };
const copy_base = [24]u32{ 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 18, 22, 30, 38, 54, 70, 102, 134, 198, 326, 582, 1094, 2118 };
const copy_extra = [24]u5{ 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 24 };
const cell_ins = [11]u8{ 0, 0, 0, 0, 8, 8, 0, 16, 8, 16, 16 };
const cell_copy = [11]u8{ 0, 8, 0, 8, 0, 8, 16, 0, 16, 8, 16 };

// BIT INPUT

const Bits = struct {
    in: []const u8,
    pos: usize = 0,
    buf: u64 = 0,
    n: u32 = 0,

    // past the end, missing bits read as zeros until dropped:
    fn peek(b: *Bits, k: u5) u32 {
        while (b.n <= 56 and b.pos < b.in.len) : (b.pos += 1) {
            b.buf |= @as(u64, b.in[b.pos]) << @intCast(b.n);
            b.n += 8;
        }
        return @intCast(b.buf & ((@as(u64, 1) << k) - 1));
    }

    fn drop(b: *Bits, k: u5) !void {
        if (b.n < k) return error.BadBrotli;
        b.buf >>= k;
        b.n -= k;
    }

    fn get(b: *Bits, k: u5) !u32 {
        const v = b.peek(k);
        try b.drop(k);
        return v;
    }

    fn alignZero(b: *Bits) !void {
        if (try b.get(@intCast(b.n % 8)) != 0) return error.BadBrotli;
    }

    // whole bytes after alignZero; dst null: skip
    fn bytes(b: *Bits, dst: ?[]u8, len: usize) !void {
        var i: usize = 0;
        while (i < len and b.n >= 8) : (i += 1) {
            const v = try b.get(8);
            if (dst) |d| d[i] = @intCast(v);
        }
        if (b.in.len - b.pos < len - i) return error.BadBrotli;
        if (dst) |d| @memcpy(d[i..len], b.in[b.pos..][0 .. len - i]);
        b.pos += len - i;
    }
};

// PREFIX CODES

const Code = struct {
    count: [16]u16 = [_]u16{0} ** 16,
    sym: []u16 = &.{},
    single: bool = false,

    fn init(al: Allocator, lens: []const u8) !Code {
        var c = Code{};
        for (lens) |l| c.count[l] += 1;
        const n = lens.len - c.count[0];
        if (n == 0) return error.BadBrotli;
        c.count[0] = 0;
        var offs: [16]u16 = undefined;
        offs[1] = 0;
        for (2..16) |l| offs[l] = offs[l - 1] + c.count[l - 1];
        c.sym = try al.alloc(u16, n);
        for (lens, 0..) |l, s| if (l != 0) {
            c.sym[offs[l]] = @intCast(s);
            offs[l] += 1;
        };
        c.single = n == 1;
        return c;
    }

    fn decode(c: *const Code, b: *Bits) !u16 {
        if (c.single) return c.sym[0];
        const v = b.peek(15);
        var code: u32 = 0;
        var first: u32 = 0;
        var index: u32 = 0;
        for (1..16) |len| {
            code |= (v >> @intCast(len - 1)) & 1;
            const cnt = c.count[len];
            if (code >= first and code - first < cnt) {
                try b.drop(@intCast(len));
                return c.sym[index + code - first];
            }
            index += cnt;
            first = (first + cnt) << 1;
            code <<= 1;
        }
        return error.BadBrotli;
    }
};

const cl_order = [18]u8{ 1, 2, 3, 4, 0, 5, 17, 6, 16, 7, 8, 9, 10, 11, 12, 13, 14, 15 };
const cl_sym = [16]u8{ 0, 4, 3, 2, 0, 4, 3, 1, 0, 4, 3, 2, 0, 4, 3, 5 };
const cl_len = [16]u5{ 2, 2, 2, 3, 2, 2, 2, 4, 2, 2, 2, 3, 2, 2, 2, 4 };

fn readCode(al: Allocator, b: *Bits, alpha: u32) !Code {
    var lens_buf: [704]u8 = undefined;
    const lens = lens_buf[0..alpha];
    @memset(lens, 0);
    const hskip = try b.get(2);
    if (hskip == 1) {
        const nsym = try b.get(2) + 1;
        const w: u5 = @intCast(std.math.log2_int_ceil(u32, alpha));
        var s: [4]u16 = undefined;
        for (0..nsym) |i| {
            const v = try b.get(w);
            if (v >= alpha) return error.BadBrotli;
            for (s[0..i]) |x| if (x == v) return error.BadBrotli;
            s[i] = @intCast(v);
        }
        const l: [4]u8 = switch (nsym) {
            1 => .{ 1, 0, 0, 0 },
            2 => .{ 1, 1, 0, 0 },
            3 => .{ 1, 2, 2, 0 },
            else => if (try b.get(1) == 0) .{ 2, 2, 2, 2 } else .{ 1, 2, 3, 3 },
        };
        for (0..nsym) |i| lens[s[i]] = l[i];
        return Code.init(al, lens);
    }
    var cl = [_]u8{0} ** 18;
    var space: i32 = 32;
    var num: u32 = 0;
    var i: usize = hskip;
    while (i < 18 and space > 0) : (i += 1) {
        const p = b.peek(4);
        try b.drop(cl_len[p]);
        const v = cl_sym[p];
        cl[cl_order[i]] = v;
        if (v != 0) {
            space -= @as(i32, 32) >> @intCast(v);
            num += 1;
        }
    }
    if (num != 1 and space != 0) return error.BadBrotli;
    const clc = try Code.init(al, &cl);
    var prev: u8 = 8;
    var rep: u32 = 0;
    var rep_sym: u16 = 0;
    var sp: i32 = 32768;
    var k: u32 = 0;
    while (k < alpha and sp > 0) {
        const s = try clc.decode(b);
        if (s < 16) {
            lens[k] = @intCast(s);
            k += 1;
            rep = 0;
            if (s != 0) {
                prev = @intCast(s);
                sp -= @as(i32, 32768) >> @intCast(s);
            }
            continue;
        }
        const eb: u5 = if (s == 16) 2 else 3;
        const l: u8 = if (s == 16) prev else 0;
        if (rep_sym != s) rep = 0;
        const old = rep;
        if (rep > 0) rep = (rep - 2) << eb;
        rep += try b.get(eb) + 3;
        rep_sym = s;
        const d = rep - old;
        if (d > alpha - k) return error.BadBrotli;
        @memset(lens[k..][0..d], l);
        k += d;
        if (l != 0) sp -= @as(i32, @intCast(d)) * (@as(i32, 32768) >> @intCast(l));
    }
    if (sp != 0) return error.BadBrotli;
    return Code.init(al, lens);
}

fn readNum(b: *Bits) !u32 {
    if (try b.get(1) == 0) return 1;
    const n = try b.get(3);
    if (n == 0) return 2;
    return (@as(u32, 1) << @intCast(n)) + try b.get(@intCast(n)) + 1;
}

fn readCount(c: *const Code, b: *Bits) !u32 {
    const s = try c.decode(b);
    if (s >= 26) return error.BadBrotli;
    return blen_base[s] + try b.get(blen_extra[s]);
}

fn readCmap(al: Allocator, b: *Bits, size: usize, ntrees: u32) ![]u8 {
    const m = try al.alloc(u8, size);
    @memset(m, 0);
    if (ntrees < 2) return m;
    const rlemax: u32 = if (try b.get(1) == 1) try b.get(4) + 1 else 0;
    const c = try readCode(al, b, ntrees + rlemax);
    var i: usize = 0;
    while (i < size) {
        const s = try c.decode(b);
        if (s == 0) {
            i += 1;
        } else if (s <= rlemax) {
            const run = (@as(usize, 1) << @intCast(s)) + try b.get(@intCast(s));
            if (run > size - i) return error.BadBrotli;
            i += run;
        } else {
            m[i] = @intCast(s - rlemax);
            i += 1;
        }
    }
    if (try b.get(1) == 1) {
        var mtf: [256]u8 = undefined;
        for (&mtf, 0..) |*x, j| x.* = @intCast(j);
        for (m) |*v| {
            const idx = v.*;
            const val = mtf[idx];
            v.* = val;
            std.mem.copyBackwards(u8, mtf[1 .. @as(usize, idx) + 1], mtf[0..idx]);
            mtf[0] = val;
        }
    }
    return m;
}

// block category: literals, insert-and-copy lengths, or distances
const Cat = struct {
    n: u32 = 1,
    types: Code = .{},
    counts: Code = .{},
    cur: u32 = 0,
    prev: u32 = 1,
    left: u32 = 1 << 24,

    fn read(c: *Cat, al: Allocator, b: *Bits) !void {
        c.n = try readNum(b);
        if (c.n < 2) return;
        c.types = try readCode(al, b, c.n + 2);
        c.counts = try readCode(al, b, 26);
        c.left = try readCount(&c.counts, b);
    }

    fn next(c: *Cat, b: *Bits) !void {
        if (c.n < 2) {
            c.left = 1 << 24;
            return;
        }
        const s = try c.types.decode(b);
        const t = switch (s) {
            0 => c.prev,
            1 => (c.cur + 1) % c.n,
            else => s - 2,
        };
        if (t >= c.n) return error.BadBrotli;
        c.prev = c.cur;
        c.cur = t;
        c.left = try readCount(&c.counts, b);
    }
};

// DECODER

const Decoder = struct {
    a: Allocator,
    b: Bits,
    out: std.ArrayListUnmanaged(u8) = .{},
    limit: usize,
    dict: ?[]u8 = null,
    last: [4]u32 = .{ 4, 11, 15, 16 },

    fn run(d: *Decoder) !void {
        const b = &d.b;
        var wbits: u32 = 16;
        if (try b.get(1) == 1) {
            const x = try b.get(3);
            if (x != 0) {
                wbits = 17 + x;
            } else {
                const y = try b.get(3);
                if (y == 1) return error.BadBrotli;
                wbits = if (y == 0) 17 else 8 + y;
            }
        }
        const window = (@as(usize, 1) << @intCast(wbits)) - 16;
        var arena = std.heap.ArenaAllocator.init(d.a);
        defer arena.deinit();
        while (true) {
            const last = try b.get(1) == 1;
            if (last and try b.get(1) == 1) break;
            const mn = try b.get(2);
            if (mn == 3) {
                if (try b.get(1) != 0) return error.BadBrotli;
                const nb = try b.get(2);
                var len: usize = 0;
                for (0..nb) |i| {
                    const v = try b.get(8);
                    if (i + 1 == nb and nb > 1 and v == 0) return error.BadBrotli;
                    len |= @as(usize, v) << @intCast(8 * i);
                }
                if (nb > 0) len += 1;
                try b.alignZero();
                try b.bytes(null, len);
                if (last) break;
                continue;
            }
            const nib: u5 = @intCast(mn + 4);
            const mlen = try b.get(4 * nib);
            if (nib > 4 and mlen >> (4 * nib - 4) == 0) return error.BadBrotli;
            const len = @as(usize, mlen) + 1;
            if (len > d.limit - d.out.items.len) return error.TooLarge;
            try d.out.ensureTotalCapacity(d.a, d.out.items.len + len);
            if (!last and try b.get(1) == 1) {
                try b.alignZero();
                try b.bytes(d.out.addManyAsSliceAssumeCapacity(len), len);
                continue;
            }
            _ = arena.reset(.retain_capacity);
            try d.metaBlock(arena.allocator(), len, window);
            if (last) break;
        }
        try b.alignZero();
    }

    fn metaBlock(d: *Decoder, al: Allocator, mlen: usize, window: usize) !void {
        const b = &d.b;
        var cats = [_]Cat{ .{}, .{}, .{} };
        for (&cats) |*c| try c.read(al, b);
        const npostfix: u5 = @intCast(try b.get(2));
        const ndirect = try b.get(4) << npostfix;
        const modes = try al.alloc(u8, cats[0].n);
        for (modes) |*m| m.* = @intCast(try b.get(2));
        const ntl = try readNum(b);
        const cmapl = try readCmap(al, b, 64 * @as(usize, cats[0].n), ntl);
        const ntd = try readNum(b);
        const cmapd = try readCmap(al, b, 4 * @as(usize, cats[2].n), ntd);
        const lit = try al.alloc(Code, ntl);
        for (lit) |*c| c.* = try readCode(al, b, 256);
        const ins = try al.alloc(Code, cats[1].n);
        for (ins) |*c| c.* = try readCode(al, b, 704);
        const dst = try al.alloc(Code, ntd);
        for (dst) |*c| c.* = try readCode(al, b, 16 + ndirect + (@as(u32, 48) << npostfix));

        const out = &d.out;
        var left = mlen;
        while (left > 0) {
            const ci = &cats[1];
            if (ci.left == 0) try ci.next(b);
            ci.left -= 1;
            const cmd = try ins[ci.cur].decode(b);
            const cell = cmd >> 6;
            const ic = cell_ins[cell] + ((cmd >> 3) & 7);
            const cc = cell_copy[cell] + (cmd & 7);
            const ilen = ins_base[ic] + try b.get(ins_extra[ic]);
            const clen = copy_base[cc] + try b.get(copy_extra[cc]);
            if (ilen > left) return error.BadBrotli;
            const cl = &cats[0];
            for (0..ilen) |_| {
                if (cl.left == 0) try cl.next(b);
                cl.left -= 1;
                const n = out.items.len;
                const p1: u8 = if (n > 0) out.items[n - 1] else 0;
                const p2: u8 = if (n > 1) out.items[n - 2] else 0;
                const ctx: u8 = switch (modes[cl.cur]) {
                    0 => p1 & 63,
                    1 => p1 >> 2,
                    2 => lut0[p1] | lut1[p2],
                    else => lut2[p1] << 3 | lut2[p2],
                };
                const t = cmapl[@as(usize, cl.cur) * 64 + ctx];
                if (t >= lit.len) return error.BadBrotli;
                out.appendAssumeCapacity(@intCast(try lit[t].decode(b)));
            }
            left -= ilen;
            if (left == 0) break;

            var dcode: u32 = 0;
            if (cmd >= 128) {
                const cd = &cats[2];
                if (cd.left == 0) try cd.next(b);
                cd.left -= 1;
                const t = cmapd[@as(usize, cd.cur) * 4 + @min(clen, 5) - 2];
                if (t >= dst.len) return error.BadBrotli;
                dcode = try dst[t].decode(b);
            }
            const dist = try d.distance(dcode, npostfix, ndirect);
            const maxd = @min(window, out.items.len);
            if (dist > maxd) {
                var buf: [40]u8 = undefined;
                const w = try d.word(&buf, clen, dist - maxd - 1);
                if (w.len > left) return error.BadBrotli;
                out.appendSliceAssumeCapacity(w);
                left -= w.len;
            } else {
                if (dcode != 0) {
                    std.mem.copyBackwards(u32, d.last[1..], d.last[0..3]);
                    d.last[0] = @intCast(dist);
                }
                if (clen > left) return error.BadBrotli;
                var src = out.items.len - dist;
                for (0..clen) |_| {
                    out.appendAssumeCapacity(out.items[src]);
                    src += 1;
                }
                left -= clen;
            }
        }
    }

    fn distance(d: *Decoder, dcode: u32, npostfix: u5, ndirect: u32) !usize {
        if (dcode < 16) {
            const idx = [16]u8{ 0, 1, 2, 3, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1 };
            const off = [16]i8{ 0, 0, 0, 0, -1, 1, -2, 2, -3, 3, -1, 1, -2, 2, -3, 3 };
            const v = @as(i64, d.last[idx[dcode]]) + off[dcode];
            if (v <= 0) return error.BadBrotli;
            return @intCast(v);
        }
        if (dcode < 16 + ndirect) return dcode - 15;
        const x = dcode - ndirect - 16;
        const nbits: u5 = @intCast(1 + (x >> (npostfix + 1)));
        const extra = try d.b.get(nbits);
        const hcode = x >> npostfix;
        const lcode = x & ((@as(u32, 1) << npostfix) - 1);
        const offset = ((@as(usize, 2) + (hcode & 1)) << nbits) - 4;
        return ((offset + extra) << npostfix) + lcode + ndirect + 1;
    }

    fn word(d: *Decoder, buf: *[40]u8, len: usize, id: usize) ![]const u8 {
        if (len < 4 or len > 24) return error.BadBrotli;
        const nb = ndbits[len];
        const tid = id >> nb;
        if (tid >= transforms.len) return error.BadBrotli;
        if (d.dict == null) {
            const m = try d.a.alloc(u8, dict_size);
            errdefer d.a.free(m);
            try inflate(d.a, dict_zz, m);
            d.dict = m;
        }
        const off = doffset[len] + (id & ((@as(usize, 1) << nb) - 1)) * len;
        var w: []const u8 = d.dict.?[off..][0..len];
        const t = transforms[tid];
        if (t[1] >= 3 and t[1] <= 11) {
            w = w[@min(w.len, t[1] - 2)..];
        } else if (t[1] >= 12) {
            w = w[0 .. w.len - @min(w.len, t[1] - 11)];
        }
        var n = t[0].len;
        @memcpy(buf[0..n], t[0]);
        const s = buf[n..][0..w.len];
        @memcpy(s, w);
        n += w.len;
        var i: usize = 0;
        while ((t[1] == 1 or t[1] == 2) and i < s.len) {
            if (s[i] < 192) {
                if (s[i] >= 'a' and s[i] <= 'z') s[i] ^= 32;
                i += 1;
            } else if (s[i] < 224) {
                if (i + 1 < s.len) s[i + 1] ^= 32;
                i += 2;
            } else {
                if (i + 2 < s.len) s[i + 2] ^= 5;
                i += 3;
            }
            if (t[1] == 1) break;
        }
        @memcpy(buf[n..][0..t[2].len], t[2]);
        return buf[0 .. n + t[2].len];
    }
};

// Decompresses a complete Brotli stream; `limit`: maximum output size.
pub fn decompress(a: Allocator, input: []const u8, limit: usize) ![]u8 {
    var d = Decoder{ .a = a, .b = .{ .in = input }, .limit = limit };
    defer if (d.dict) |m| a.free(m);
    errdefer d.out.deinit(a);
    try d.run();
    return d.out.toOwnedSlice(a);
}

// Inflates zlib data that must fill `dst` exactly.
pub fn inflate(a: Allocator, src: []const u8, dst: []u8) !void {
    var fbs = std.io.fixedBufferStream(src);
    const Z = std.compress.zlib.Decompressor(@TypeOf(fbs.reader()));
    const z = try a.create(Z);
    defer a.destroy(z);
    z.* = std.compress.zlib.decompressor(fbs.reader());
    if (try z.reader().readAll(dst) != dst.len) return error.BadZlib;
    var extra: [1]u8 = undefined;
    if (try z.read(&extra) != 0) return error.BadZlib;
}

test "tables" {
    const crc = std.hash.Crc32.hash;
    try std.testing.expectEqual(0x8e91efb7, crc(&lut0));
    try std.testing.expectEqual(0xd01a32f4, crc(&lut1));
    try std.testing.expectEqual(0x0dd7a0d6, crc(&lut2));
    const m = try std.testing.allocator.alloc(u8, dict_size);
    defer std.testing.allocator.free(m);
    try inflate(std.testing.allocator, dict_zz, m);
    try std.testing.expectEqual(0x5136cb04, crc(m));
}
