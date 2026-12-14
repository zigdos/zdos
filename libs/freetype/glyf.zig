// TrueType glyphs: simple and composite outlines in font units, with
// their variation deltas applied
const std = @import("std");
const s = @import("sfnt.zig");
const vary = @import("vary.zig");
const Pt = vary.Pt;
const u16At = s.u16At;
const i16At = s.i16At;

pub const Glyph = struct {
    pts: std.ArrayListUnmanaged(Pt) = .empty,
    tags: std.ArrayListUnmanaged(u8) = .empty,
    ends: std.ArrayListUnmanaged(u16) = .empty,
    overlap: bool = false,

    pub fn reset(g: *Glyph) void {
        g.pts.clearRetainingCapacity();
        g.tags.clearRetainingCapacity();
        g.ends.clearRetainingCapacity();
        g.overlap = false;
    }

    pub fn deinit(g: *Glyph, a: std.mem.Allocator) void {
        g.pts.deinit(a);
        g.tags.deinit(a);
        g.ends.deinit(a);
    }
};

pub const Phantom = [4]Pt;

pub const Loader = struct {
    a: std.mem.Allocator,
    font: *const s.Font,
    vars: *const vary.Var,
    coords: []const i16,

    pub fn load(l: *const Loader, gid: u32, out: *Glyph) !Phantom {
        return l.glyph(gid, out, 0);
    }

    fn phantoms(l: *const Loader, gid: u32, d: []const u8) Phantom {
        const f = l.font;
        const h = f.hMetric(gid);
        const x_min: f32 = @floatFromInt(i16At(d, 2));
        const y_max: f32 = @floatFromInt(i16At(d, 8));
        const pp1x = x_min - @as(f32, @floatFromInt(h.bearing));
        var top: f32 = undefined;
        var vadv: f32 = undefined;
        if (f.vMetric(gid)) |v| {
            top = y_max + @as(f32, @floatFromInt(v.bearing));
            vadv = @floatFromInt(v.advance);
        } else {
            const asc: f32, const desc: f32 = if (f.hasOs2())
                .{ @floatFromInt(f.tt_os2.sTypoAscender), @floatFromInt(f.tt_os2.sTypoDescender) }
            else
                .{ @floatFromInt(f.tt_hhea.Ascender), @floatFromInt(f.tt_hhea.Descender) };
            top = asc;
            vadv = asc - desc;
        }
        return .{ .{ pp1x, 0 }, .{ pp1x + @as(f32, @floatFromInt(h.advance)), 0 }, .{ 0, top }, .{ 0, top - vadv } };
    }

    fn glyph(l: *const Loader, gid: u32, out: *Glyph, depth: u8) anyerror!Phantom {
        if (depth > 16) return error.InvalidComposite;
        const bytes = try l.font.glyphBytes(l.a, gid);
        defer bytes.free(l.a);
        const d = bytes.data;
        var pp = l.phantoms(gid, d);
        if (d.len < 10) {
            var delta = [_]Pt{.{ 0, 0 }} ** 4;
            try l.vars.glyphDeltas(l.a, gid, l.coords, &pp, null, &delta);
            for (&pp, delta) |*p, dv| p.* = .{ p[0] + dv[0], p[1] + dv[1] };
            return pp;
        }
        const nc = i16At(d, 0);
        if (nc >= 0) return l.simple(gid, d, @intCast(nc), out, pp);
        return l.composite(gid, d, out, pp, depth);
    }

    fn simple(l: *const Loader, gid: u32, d: []const u8, nc: usize, out: *Glyph, pp_in: Phantom) !Phantom {
        const a = l.a;
        var pp = pp_in;
        if (nc == 0) return pp;
        var n: usize = 0;
        for (0..nc) |i| {
            const e = @as(usize, u16At(d, 10 + 2 * i)) + 1;
            if (e < n) return error.InvalidOutline;
            n = e;
        }
        const base = out.pts.items.len;
        if (base + n > 0xFFFF or 10 + 2 * nc > d.len) return error.InvalidOutline;
        var o = 12 + 2 * nc + @as(usize, u16At(d, 10 + 2 * nc));
        try out.tags.ensureUnusedCapacity(a, n);
        try out.pts.ensureUnusedCapacity(a, n + 4);
        try out.ends.ensureUnusedCapacity(a, nc);
        const flags = out.tags.addManyAsSliceAssumeCapacity(n);
        var i: usize = 0;
        while (i < n) {
            if (o >= d.len) return error.InvalidOutline;
            const f = d[o];
            o += 1;
            var rep: usize = 1;
            if (f & 8 != 0) {
                rep += s.u8At(d, o);
                o += 1;
            }
            for (0..@min(rep, n - i)) |_| {
                flags[i] = f;
                i += 1;
            }
        }
        const pts = out.pts.addManyAsSliceAssumeCapacity(n);
        inline for (0..2) |ax| {
            const short: u8 = if (ax == 0) 2 else 4;
            const same: u8 = if (ax == 0) 0x10 else 0x20;
            var v: i32 = 0;
            for (flags, pts) |f, *p| {
                if (f & short != 0) {
                    const b: i32 = s.u8At(d, o);
                    o += 1;
                    v += if (f & same != 0) b else -b;
                } else if (f & same == 0) {
                    v += i16At(d, o);
                    o += 2;
                }
                p[ax] = @floatFromInt(v);
            }
        }
        if (o > d.len) return error.InvalidOutline;
        for (flags) |*f| {
            if (f.* & 0x40 != 0) out.overlap = true;
            f.* &= 1;
        }
        const ends = out.ends.addManyAsSliceAssumeCapacity(nc);
        for (ends, 0..) |*e, k| e.* = u16At(d, 10 + 2 * k);
        if (l.vars.has_gvar and l.coords.len != 0) {
            const orig = try a.alloc(Pt, n + 4);
            defer a.free(orig);
            const delta = try a.alloc(Pt, n + 4);
            defer a.free(delta);
            @memcpy(orig[0..n], pts);
            @memcpy(orig[n..], &pp);
            @memset(delta, .{ 0, 0 });
            try l.vars.glyphDeltas(a, gid, l.coords, orig, ends, delta);
            for (pts, delta[0..n]) |*p, dv| p.* = .{ p[0] + dv[0], p[1] + dv[1] };
            for (&pp, delta[n..]) |*p, dv| p.* = .{ p[0] + dv[0], p[1] + dv[1] };
        }
        for (ends) |*e| e.* += @intCast(base);
        return pp;
    }

    const Component = struct {
        gid: u16,
        flags: u16,
        arg1: i32,
        arg2: i32,
        m: [4]f32,
    };

    fn composite(l: *const Loader, gid: u32, d: []const u8, out: *Glyph, pp_in: Phantom, depth: u8) !Phantom {
        const a = l.a;
        var pp = pp_in;
        var comps: std.ArrayListUnmanaged(Component) = .empty;
        defer comps.deinit(a);
        var o: usize = 10;
        while (true) {
            if (o + 4 > d.len) return error.InvalidComposite;
            const flags = u16At(d, o);
            var c: Component = .{ .gid = u16At(d, o + 2), .flags = flags, .arg1 = 0, .arg2 = 0, .m = .{ 1, 0, 0, 1 } };
            o += 4;
            const xy = flags & 2 != 0;
            if (flags & 1 != 0) {
                c.arg1 = if (xy) i16At(d, o) else u16At(d, o);
                c.arg2 = if (xy) i16At(d, o + 2) else u16At(d, o + 2);
                o += 4;
            } else {
                c.arg1 = if (xy) @as(i8, @bitCast(s.u8At(d, o))) else s.u8At(d, o);
                c.arg2 = if (xy) @as(i8, @bitCast(s.u8At(d, o + 1))) else s.u8At(d, o + 1);
                o += 2;
            }
            if (flags & 0x08 != 0) {
                c.m[0] = f2(d, o);
                c.m[3] = c.m[0];
                o += 2;
            } else if (flags & 0x40 != 0) {
                c.m[0] = f2(d, o);
                c.m[3] = f2(d, o + 2);
                o += 4;
            } else if (flags & 0x80 != 0) {
                c.m = .{ f2(d, o), f2(d, o + 2), f2(d, o + 4), f2(d, o + 6) };
                o += 8;
            }
            try comps.append(a, c);
            if (flags & 0x20 == 0) break;
        }
        const nc = comps.items.len;
        if (l.vars.has_gvar and l.coords.len != 0) {
            const orig = try a.alloc(Pt, nc + 4);
            defer a.free(orig);
            const delta = try a.alloc(Pt, nc + 4);
            defer a.free(delta);
            for (comps.items, orig[0..nc]) |c, *p| p.* = .{ @floatFromInt(c.arg1), @floatFromInt(c.arg2) };
            @memcpy(orig[nc..], &pp);
            @memset(delta, .{ 0, 0 });
            try l.vars.glyphDeltas(a, gid, l.coords, orig, null, delta);
            for (comps.items, delta[0..nc]) |*c, dv| {
                if (c.flags & 2 == 0) continue;
                c.arg1 += @intFromFloat(@round(dv[0]));
                c.arg2 += @intFromFloat(@round(dv[1]));
            }
            for (&pp, delta[nc..]) |*p, dv| p.* = .{ p[0] + dv[0], p[1] + dv[1] };
        }
        const start = out.pts.items.len;
        for (comps.items) |c| {
            const first = out.pts.items.len;
            const cpp = try l.glyph(c.gid, out, depth + 1);
            if (c.flags & 0x200 != 0) pp = cpp;
            const pts = out.pts.items[first..];
            const m = c.m;
            const scaled = m[0] != 1 or m[1] != 0 or m[2] != 0 or m[3] != 1;
            if (scaled) {
                for (pts) |*p| p.* = .{ p[0] * m[0] + p[1] * m[2], p[0] * m[1] + p[1] * m[3] };
            }
            var dx: f32 = 0;
            var dy: f32 = 0;
            if (c.flags & 2 != 0) {
                dx = @floatFromInt(c.arg1);
                dy = @floatFromInt(c.arg2);
                if (scaled and c.flags & 0x800 != 0 and c.flags & 0x1000 == 0) {
                    const x = dx;
                    dx = x * m[0] + dy * m[2];
                    dy = x * m[1] + dy * m[3];
                }
            } else {
                const p1: usize = @intCast(c.arg1);
                const p2: usize = @intCast(c.arg2);
                if (start + p1 >= first or p2 >= pts.len) return error.InvalidComposite;
                const pa = out.pts.items[start + p1];
                dx = pa[0] - pts[p2][0];
                dy = pa[1] - pts[p2][1];
            }
            if (dx != 0 or dy != 0) {
                for (pts) |*p| p.* = .{ p[0] + dx, p[1] + dy };
            }
        }
        return pp;
    }
};

fn f2(d: []const u8, o: usize) f32 {
    return @as(f32, @floatFromInt(i16At(d, o))) / 16384;
}

// COMPONENTS (unexpanded)

pub const Sub = extern struct { index: c_int, flags: c_uint, arg1: c_int, arg2: c_int, m: [4]c_long };

// false: not a composite glyph
pub fn components(a: std.mem.Allocator, font: *const s.Font, gid: u32, out: *std.ArrayListUnmanaged(Sub)) !bool {
    out.clearRetainingCapacity();
    const bytes = try font.glyphBytes(a, gid);
    defer bytes.free(a);
    const d = bytes.data;
    if (d.len < 10 or i16At(d, 0) >= 0) return false;
    var o: usize = 10;
    while (o + 4 <= d.len) {
        const flags = u16At(d, o);
        var c: Sub = .{ .index = u16At(d, o + 2), .flags = flags, .arg1 = 0, .arg2 = 0, .m = .{ 0x10000, 0, 0, 0x10000 } };
        o += 4;
        const xy = flags & 2 != 0;
        if (flags & 1 != 0) {
            c.arg1 = if (xy) i16At(d, o) else u16At(d, o);
            c.arg2 = if (xy) i16At(d, o + 2) else u16At(d, o + 2);
            o += 4;
        } else {
            c.arg1 = if (xy) @as(i8, @bitCast(s.u8At(d, o))) else s.u8At(d, o);
            c.arg2 = if (xy) @as(i8, @bitCast(s.u8At(d, o + 1))) else s.u8At(d, o + 1);
            o += 2;
        }
        const fx = struct {
            fn f(b: []const u8, at: usize) c_long {
                return @as(c_long, i16At(b, at)) << 2;
            }
        }.f;
        if (flags & 0x08 != 0) {
            c.m[0] = fx(d, o);
            c.m[3] = c.m[0];
            o += 2;
        } else if (flags & 0x40 != 0) {
            c.m[0] = fx(d, o);
            c.m[3] = fx(d, o + 2);
            o += 4;
        } else if (flags & 0x80 != 0) {
            c.m = .{ fx(d, o), fx(d, o + 4), fx(d, o + 2), fx(d, o + 6) };
            o += 8;
        }
        try out.append(a, c);
        if (flags & 0x20 == 0) break;
    }
    return true;
}
