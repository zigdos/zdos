// Variable fonts: fvar axes and instances, avar, gvar, HVAR and MVAR
const std = @import("std");
const t = @import("types.zig");
const s = @import("sfnt.zig");
const u16At = s.u16At;
const i16At = s.i16At;
const u32At = s.u32At;
const Source = @import("source.zig").Source;

pub const max_axes = 16;

pub const Axis = struct { tag: u32, min: i32, def: i32, max: i32, flags: u16, name_id: u16 };

pub const Pt = [2]f32;

pub const Var = struct {
    fvar: []const u8 = &.{},
    avar: []const u8 = &.{},
    gvar: []const u8 = &.{},
    hvar: []const u8 = &.{},
    mvar: []const u8 = &.{},
    src: ?*const Source = null,
    gvar_data: u64 = 0,
    has_gvar: bool = false,
    axis_count: u16 = 0,
    instance_count: u16 = 0,
    instance_size: u16 = 0,

    pub fn init(f: *const s.Font) Var {
        var v: Var = .{};
        const fvar = f.fvar;
        const n = u16At(fvar, 8);
        if (n == 0 or n > max_axes or u16At(fvar, 10) != 20) return v;
        if (@as(usize, u16At(fvar, 4)) + 20 * @as(usize, n) > fvar.len) return v;
        v.fvar = fvar;
        v.axis_count = n;
        v.instance_count = u16At(fvar, 12);
        v.instance_size = u16At(fvar, 14);
        if (v.instance_size < 4 + 4 * n) v.instance_count = 0;
        v.avar = f.avar;
        v.gvar = f.gvar;
        v.hvar = f.hvar;
        v.mvar = f.mvar;
        v.src = f.src;
        v.gvar_data = f.gvar_data;
        v.has_gvar = v.gvar.len >= 20 and u16At(v.gvar, 4) == n;
        return v;
    }

    pub fn axis(self: *const Var, i: usize) Axis {
        const o = @as(usize, u16At(self.fvar, 4)) + 20 * i;
        const d = self.fvar;
        const def = s.i32At(d, o + 8);
        return .{
            .tag = u32At(d, o),
            .min = @min(s.i32At(d, o + 4), def),
            .def = def,
            .max = @max(s.i32At(d, o + 12), def),
            .flags = u16At(d, o + 16),
            .name_id = u16At(d, o + 18),
        };
    }

    fn instanceAt(self: *const Var, i: usize) usize {
        return @as(usize, u16At(self.fvar, 4)) + 20 * @as(usize, self.axis_count) + @as(usize, self.instance_size) * i;
    }

    pub fn instanceName(self: *const Var, i: usize) u16 {
        return u16At(self.fvar, self.instanceAt(i));
    }

    pub fn instancePsName(self: *const Var, i: usize) u16 {
        if (self.instance_size < 6 + 4 * @as(usize, self.axis_count)) return 0xFFFF;
        return u16At(self.fvar, self.instanceAt(i) + 4 + 4 * @as(usize, self.axis_count));
    }

    pub fn instanceCoord(self: *const Var, i: usize, a: usize) i32 {
        return s.i32At(self.fvar, self.instanceAt(i) + 4 + 4 * a);
    }

    // Design coordinates (16.16) to normalized ones (2.14), through avar:
    pub fn normalize(self: *const Var, design: []const i32, out: []i16) void {
        var seg: usize = 8;
        const have_avar = u16At(self.avar, 0) == 1 and u16At(self.avar, 6) == self.axis_count;
        for (0..self.axis_count) |i| {
            const a = self.axis(i);
            const v = std.math.clamp(if (i < design.len) design[i] else a.def, a.min, a.max);
            var n: f64 = 0;
            if (v < a.def and a.def > a.min) {
                n = -@as(f64, @floatFromInt(a.def - v)) / @as(f64, @floatFromInt(a.def - a.min));
            } else if (v > a.def and a.max > a.def) {
                n = @as(f64, @floatFromInt(v - a.def)) / @as(f64, @floatFromInt(a.max - a.def));
            }
            if (have_avar) {
                const pairs = u16At(self.avar, seg);
                n = segmentMap(self.avar, seg + 2, pairs, n);
                seg += 2 + 4 * @as(usize, pairs);
            }
            out[i] = @intFromFloat(@round(std.math.clamp(n, -1, 1) * 16384));
        }
    }

    fn segmentMap(d: []const u8, o: usize, n: u16, v: f64) f64 {
        if (n < 2) return v;
        var prev_from: f64 = f2(i16At(d, o));
        var prev_to: f64 = f2(i16At(d, o + 2));
        if (v <= prev_from) return prev_to + (v - prev_from);
        for (1..n) |k| {
            const fr = f2(i16At(d, o + 4 * k));
            const to = f2(i16At(d, o + 4 * k + 2));
            if (v <= fr) {
                if (fr == prev_from) return to;
                return prev_to + (to - prev_to) * (v - prev_from) / (fr - prev_from);
            }
            prev_from = fr;
            prev_to = to;
        }
        return prev_to + (v - prev_from);
    }

    // GVAR: deltas of the points of a glyph (and its four phantom points)
    // added into `out`; `ends`: contour ends of a simple glyph, for
    // interpolating untouched points
    pub fn glyphDeltas(self: *const Var, a: std.mem.Allocator, gid: u32, coords: []const i16, orig: []const Pt, ends: ?[]const u16, out: []Pt) !void {
        const g = self.gvar;
        if (!self.has_gvar or allZero(coords)) return;
        const count = u16At(g, 12);
        if (gid >= count) return;
        const long = u16At(g, 14) & 1 != 0;
        const off0: usize = if (long) u32At(g, 20 + 4 * gid) else @as(usize, u16At(g, 20 + 2 * gid)) * 2;
        const off1: usize = if (long) u32At(g, 24 + 4 * gid) else @as(usize, u16At(g, 22 + 2 * gid)) * 2;
        if (off1 <= off0) return;
        const bytes = try self.src.?.get(a, self.gvar_data + off0, off1 - off0);
        defer bytes.free(a);
        const d = bytes.data;
        const ac = self.axis_count;
        const shared_tuples = s.from(g, u32At(g, 8));
        const header = u16At(d, 0);
        const tuples = header & 0x0FFF;
        var serial: usize = u16At(d, 2);
        const n = orig.len;

        const pts = try a.alloc(u16, n);
        defer a.free(pts);
        const shared = try a.alloc(u16, n);
        defer a.free(shared);
        const dx = try a.alloc(f32, n);
        defer a.free(dx);
        const dy = try a.alloc(f32, n);
        defer a.free(dy);
        const touched = try a.alloc(bool, n);
        defer a.free(touched);
        const delta = try a.alloc(Pt, n);
        defer a.free(delta);

        var shared_n: ?usize = null;
        if (header & 0x8000 != 0) {
            const r = readPoints(d, serial, shared);
            shared_n = r.count;
            serial = r.end;
        }
        var h: usize = 4;
        for (0..tuples) |_| {
            const size = u16At(d, h);
            const idx = u16At(d, h + 2);
            var p = h + 4;
            var peak: []const u8 = undefined;
            if (idx & 0x8000 != 0) {
                peak = s.sub(d, p, 2 * @as(usize, ac));
                p += 2 * @as(usize, ac);
            } else {
                peak = s.sub(shared_tuples, 2 * @as(usize, ac) * (idx & 0x0FFF), 2 * @as(usize, ac));
            }
            var start: ?[]const u8 = null;
            var end: []const u8 = &.{};
            if (idx & 0x4000 != 0) {
                start = s.sub(d, p, 2 * @as(usize, ac));
                end = s.sub(d, p + 2 * @as(usize, ac), 2 * @as(usize, ac));
                p += 4 * @as(usize, ac);
            }
            h = p;
            const data_at = serial;
            serial += size;
            const scalar = tupleScalar(coords, peak, start, end);
            if (scalar == 0) continue;
            var q = data_at;
            var np: ?usize = shared_n;
            var list: []const u16 = shared;
            if (idx & 0x2000 != 0) {
                const r = readPoints(d, q, pts);
                np = r.count;
                q = r.end;
                list = pts;
            }
            const k = np orelse n;
            q = readDeltas(d, q, dx[0..k]);
            _ = readDeltas(d, q, dy[0..k]);
            if (np == null) {
                for (0..n) |i| {
                    out[i][0] += scalar * dx[i];
                    out[i][1] += scalar * dy[i];
                }
                continue;
            }
            @memset(touched, false);
            @memset(delta, .{ 0, 0 });
            for (list[0..k], 0..) |pi, i| {
                if (pi >= n) continue;
                touched[pi] = true;
                delta[pi] = .{ dx[i], dy[i] };
            }
            if (ends) |e| interpolate(orig, e, touched, delta);
            for (0..n) |i| {
                out[i][0] += scalar * delta[i][0];
                out[i][1] += scalar * delta[i][1];
            }
        }
    }

    // ITEM VARIATION STORES (HVAR, MVAR)

    pub fn advanceDelta(self: *const Var, gid: u32, coords: []const i16) ?f32 {
        const d = self.hvar;
        if (d.len < 20 or allZero(coords)) return if (d.len < 20) null else 0;
        const store = s.from(d, u32At(d, 4));
        const map_off = u32At(d, 8);
        var outer: u32 = 0;
        var inner: u32 = gid;
        if (map_off != 0) {
            const m = s.from(d, map_off);
            const format = s.u8At(m, 0);
            const ef = s.u8At(m, 1);
            const cnt: u32 = if (format == 1) u32At(m, 2) else u16At(m, 2);
            if (cnt == 0) return 0;
            const at: usize = if (format == 1) 6 else 4;
            const esize: usize = ((ef >> 4) & 3) + 1;
            const bits: u5 = @intCast((ef & 0xF) + 1);
            const i = @min(gid, cnt - 1);
            var v: u32 = 0;
            for (0..esize) |b| v = v << 8 | s.u8At(m, at + i * esize + b);
            outer = v >> bits;
            inner = v & ((@as(u32, 1) << bits) - 1);
        }
        return storeDelta(store, outer, inner, coords);
    }

    pub fn metricDelta(self: *const Var, which: u32, coords: []const i16) f32 {
        const d = self.mvar;
        if (d.len < 12 or allZero(coords)) return 0;
        const size = u16At(d, 6);
        const n = u16At(d, 8);
        const store = s.from(d, u16At(d, 10));
        for (0..n) |i| {
            const r = 12 + @as(usize, size) * i;
            if (u32At(d, r) == which) return storeDelta(store, u16At(d, r + 4), u16At(d, r + 6), coords);
        }
        return 0;
    }
};

fn f2(v: i16) f64 {
    return @as(f64, @floatFromInt(v)) / 16384;
}

fn allZero(c: []const i16) bool {
    for (c) |v| if (v != 0) return false;
    return true;
}

fn axisScalar(coord: i32, start: i32, peak: i32, end: i32) f32 {
    if (peak == 0 or start > peak or peak > end) return 1;
    if (start < 0 and end > 0) return 1;
    if (coord == peak) return 1;
    if (coord <= start or coord >= end) return 0;
    const c: f32 = @floatFromInt(coord);
    if (coord < peak) return (c - @as(f32, @floatFromInt(start))) / @as(f32, @floatFromInt(peak - start));
    return (@as(f32, @floatFromInt(end)) - c) / @as(f32, @floatFromInt(end - peak));
}

fn tupleScalar(coords: []const i16, peak: []const u8, start: ?[]const u8, end: []const u8) f32 {
    var r: f32 = 1;
    for (coords, 0..) |c, i| {
        const p = i16At(peak, 2 * i);
        if (p == 0) continue;
        if (start) |st| {
            r *= axisScalar(c, i16At(st, 2 * i), p, i16At(end, 2 * i));
        } else {
            if (c == 0 or (c < 0) != (p < 0)) return 0;
            if (c == p) continue;
            if (@abs(c) > @abs(p)) return 0;
            r *= @as(f32, @floatFromInt(c)) / @as(f32, @floatFromInt(p));
        }
        if (r == 0) return 0;
    }
    return r;
}

const Points = struct { count: ?usize, end: usize };

// null count: all points
fn readPoints(d: []const u8, at: usize, out: []u16) Points {
    var o = at;
    var n: usize = s.u8At(d, o);
    o += 1;
    if (n == 0) return .{ .count = null, .end = o };
    if (n & 0x80 != 0) {
        n = (n & 0x7F) << 8 | s.u8At(d, o);
        o += 1;
    }
    n = @min(n, out.len);
    var i: usize = 0;
    var last: u16 = 0;
    while (i < n and o < d.len) {
        const ctl = s.u8At(d, o);
        o += 1;
        const run = @min(@as(usize, ctl & 0x7F) + 1, n - i);
        for (0..run) |_| {
            if (ctl & 0x80 != 0) {
                last +%= u16At(d, o);
                o += 2;
            } else {
                last +%= s.u8At(d, o);
                o += 1;
            }
            out[i] = last;
            i += 1;
        }
    }
    return .{ .count = i, .end = o };
}

fn readDeltas(d: []const u8, at: usize, out: []f32) usize {
    var o = at;
    var i: usize = 0;
    while (i < out.len) {
        if (o >= d.len) {
            @memset(out[i..], 0);
            break;
        }
        const ctl = d[o];
        o += 1;
        const run = @min(@as(usize, ctl & 0x3F) + 1, out.len - i);
        for (0..run) |_| {
            out[i] = switch (ctl & 0xC0) {
                0x80 => 0,
                0x40 => blk: {
                    o += 2;
                    break :blk @floatFromInt(i16At(d, o - 2));
                },
                0xC0 => blk: {
                    o += 4;
                    break :blk @floatFromInt(s.i32At(d, o - 4));
                },
                else => blk: {
                    o += 1;
                    break :blk @floatFromInt(@as(i8, @bitCast(s.u8At(d, o - 1))));
                },
            };
            i += 1;
        }
    }
    return o;
}

// Untouched points follow their touched neighbors (per contour):
fn interpolate(orig: []const Pt, ends: []const u16, touched: []const bool, delta: []Pt) void {
    var first: usize = 0;
    for (ends) |e| {
        const last: usize = e;
        if (last >= orig.len or last < first) break;
        defer first = last + 1;
        var ref: ?usize = null;
        for (first..last + 1) |i| if (touched[i]) {
            ref = i;
            break;
        };
        const r0 = ref orelse continue;
        var cur = r0;
        while (true) {
            var nxt = if (cur == last) first else cur + 1;
            while (!touched[nxt]) nxt = if (nxt == last) first else nxt + 1;
            var i = if (cur == last) first else cur + 1;
            while (i != nxt) : (i = if (i == last) first else i + 1) {
                inline for (0..2) |ax| delta[i][ax] = between(orig[i][ax], orig[cur][ax], orig[nxt][ax], delta[cur][ax], delta[nxt][ax]);
            }
            cur = nxt;
            if (cur == r0) break;
        }
    }
}

fn between(p: f32, a_in: f32, b_in: f32, da_in: f32, db_in: f32) f32 {
    var a = a_in;
    var b = b_in;
    var da = da_in;
    var db = db_in;
    if (a > b) {
        std.mem.swap(f32, &a, &b);
        std.mem.swap(f32, &da, &db);
    }
    if (p <= a) return da;
    if (p >= b) return db;
    if (a == b) return if (da == db) da else 0;
    return da + (p - a) * (db - da) / (b - a);
}

pub fn storeDelta(store: []const u8, outer: u32, inner: u32, coords: []const i16) f32 {
    if (outer >= u16At(store, 6)) return 0;
    const regions = s.from(store, u32At(store, 2));
    const ac = u16At(regions, 0);
    const rc = u16At(regions, 2);
    const v = s.from(store, u32At(store, 8 + 4 * outer));
    const items = u16At(v, 0);
    if (inner >= items) return 0;
    const wdc = u16At(v, 2);
    const long = wdc & 0x8000 != 0;
    const words: usize = wdc & 0x7FFF;
    const ric: usize = u16At(v, 4);
    const big: usize = if (long) 4 else 2;
    const small: usize = if (long) 2 else 1;
    const row_size = words * big + (ric -| words) * small;
    var o = 6 + 2 * ric + row_size * inner;
    var sum: f32 = 0;
    for (0..ric) |k| {
        const ri = u16At(v, 6 + 2 * k);
        var dv: f32 = undefined;
        if (k < words) {
            dv = @floatFromInt(if (long) s.i32At(v, o) else i16At(v, o));
            o += big;
        } else {
            dv = @floatFromInt(if (long) i16At(v, o) else @as(i8, @bitCast(s.u8At(v, o))));
            o += small;
        }
        if (ri >= rc or dv == 0) continue;
        var sc: f32 = 1;
        for (0..ac) |ax| {
            const r = 4 + 6 * (@as(usize, ri) * ac + ax);
            const c: i32 = if (ax < coords.len) coords[ax] else 0;
            sc *= axisScalar(c, i16At(regions, r), i16At(regions, r + 2), i16At(regions, r + 4));
            if (sc == 0) break;
        }
        sum += sc * dv;
    }
    return sum;
}
