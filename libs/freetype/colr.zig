// COLR: color glyphs as layers (v0) and paint graphs (v1)
const std = @import("std");
const t = @import("types.zig");
const s = @import("sfnt.zig");
const vary = @import("vary.zig");
const glyf = @import("glyf.zig");
const raster = @import("raster.zig");
const face = @import("face.zig");
const u16At = s.u16At;
const i16At = s.i16At;
const u32At = s.u32At;

// TABLE

pub const Colr = struct {
    data: []const u8,
    num_glyphs: u32,
    base0: usize = 0,
    n_base0: u32 = 0,
    layers0: usize = 0,
    n_layers0: u32 = 0,
    base1: usize = 0,
    n_base1: u32 = 0,
    layers1: usize = 0,
    n_layers1: u32 = 0,
    clips: usize = 0,
    n_clips: u32 = 0,
    map: usize = 0,
    store: usize = 0,

    fn fits(c: *const Colr, at: usize, n: u64, size: u64) bool {
        return @as(u64, at) + n * size <= c.data.len;
    }

    // a v1 list: offset and count of its records, or null when absent
    fn list(c: *const Colr, field: usize, head: usize, size: u64) !?[2]usize {
        const o = u32At(c.data, field);
        if (o == 0) return null;
        const n = u32At(c.data, o + head - 4);
        if (o >= c.data.len or !c.fits(o + head, n, size)) return error.Bad;
        return .{ o + head, n };
    }

    pub fn init(data: []const u8, num_glyphs: u32) ?Colr {
        const ver = u16At(data, 0);
        if (data.len < 14 or ver > 1) return null;
        var c: Colr = .{
            .data = data,
            .num_glyphs = num_glyphs,
            .n_base0 = u16At(data, 2),
            .base0 = u32At(data, 4),
            .layers0 = u32At(data, 8),
            .n_layers0 = u16At(data, 12),
        };
        if (!c.fits(c.base0, c.n_base0, 6) or !c.fits(c.layers0, c.n_layers0, 4)) return null;
        if (ver == 0) return c;
        if (data.len < 34) return null;
        if (c.list(14, 4, 6) catch return null) |l| {
            c.base1 = l[0];
            c.n_base1 = @intCast(l[1]);
        }
        if (c.list(18, 4, 4) catch return null) |l| {
            c.layers1 = l[0];
            c.n_layers1 = @intCast(l[1]);
        }
        if (c.list(22, 5, 7) catch return null) |l| if (data[l[0] - 5] == 1) {
            c.clips = l[0] - 5;
            c.n_clips = @intCast(l[1]);
        };
        c.map = u32At(data, 26);
        c.store = u32At(data, 30);
        if (c.map >= data.len) c.map = 0;
        if (c.store >= data.len) c.store = 0;
        return c;
    }

    fn find(c: *const Colr, at: usize, n: u32, size: usize, gid: u32) ?usize {
        var lo: usize = 0;
        var hi: usize = n;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            const g = u16At(c.data, at + mid * size);
            if (g == gid) return at + mid * size;
            if (g < gid) lo = mid + 1 else hi = mid;
        }
        return null;
    }

    pub fn hasGlyph(self: *const Colr, gid: u32) bool {
        return self.basePaint(gid) != null or self.find(self.base0, self.n_base0, 6, gid) != null;
    }

    pub fn layers(self: *const Colr, gid: u32) ?struct { first: u32, count: u32 } {
        const r = self.find(self.base0, self.n_base0, 6, gid) orelse return null;
        const first = u16At(self.data, r + 2);
        const count = u16At(self.data, r + 4);
        if (count == 0 or @as(u32, first) + count > self.n_layers0) return null;
        return .{ .first = first, .count = count };
    }

    pub fn layer(self: *const Colr, i: u32) struct { gid: u16, palette: u16 } {
        if (i >= self.n_layers0) return .{ .gid = 0, .palette = 0 };
        const r = self.layers0 + 4 * @as(usize, i);
        return .{ .gid = u16At(self.data, r), .palette = u16At(self.data, r + 2) };
    }

    pub const render = draw;

    fn basePaint(c: *const Colr, gid: u32) ?usize {
        const r = c.find(c.base1, c.n_base1, 6, gid) orelse return null;
        return c.ref(c.base1 - 4, u32At(c.data, r + 2));
    }

    fn ref(c: *const Colr, base: usize, off: u32) ?usize {
        if (off == 0 or off >= c.data.len -| base) return null;
        return base + off;
    }

    fn layerPaint(c: *const Colr, entry: usize) ?usize {
        return c.ref(c.layers1 - 4, u32At(c.data, entry));
    }

    // xMin, yMin, xMax, yMax in font units
    fn clipBox(c: *const Colr, gid: u32, coords: []const i16) ?[4]f64 {
        const d = c.data;
        var lo: usize = 0;
        var hi: usize = c.n_clips;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            if (u16At(d, c.clips + 5 + 7 * mid) <= gid) lo = mid + 1 else hi = mid;
        }
        if (lo == 0) return null;
        const r = c.clips + 5 + 7 * (lo - 1);
        if (gid > u16At(d, r + 2)) return null;
        const b = c.ref(c.clips, s.u24At(d, r + 4)) orelse return null;
        const f = d[b];
        if (f != 1 and f != 2) return null;
        var box: [4]f64 = undefined;
        for (&box, 0..) |*v, i| {
            v.* = @floatFromInt(i16At(d, b + 1 + 2 * i));
            if (f == 2) v.* += @floor(c.delta(u32At(d, b + 9), @intCast(i), coords) + 0.5);
        }
        return box;
    }

    // VARIATIONS

    fn delta(c: *const Colr, base: u32, i: u32, coords: []const i16) f64 {
        if (base == 0xFFFFFFFF or coords.len == 0 or c.store == 0) return 0;
        const idx = std.math.add(u32, base, i) catch return 0;
        var outer = idx >> 16;
        var inner = idx & 0xFFFF;
        if (c.map != 0) {
            const m = s.from(c.data, c.map);
            const ef = s.u8At(m, 1);
            const f = s.u8At(m, 0);
            if (f > 1) return 0;
            const n: u32 = if (f == 0) u16At(m, 2) else u32At(m, 2);
            const head: usize = if (f == 0) 4 else 6;
            if (n == 0) return 0;
            const size: usize = ((ef >> 4) & 3) + 1;
            const bits: u5 = @intCast((ef & 15) + 1);
            var e: u32 = 0;
            for (0..size) |k| e = e << 8 | s.u8At(m, head + @min(idx, n - 1) * size + k);
            outer = e >> bits;
            inner = e & ((@as(u32, 1) << bits) - 1);
        }
        return vary.storeDelta(s.from(c.data, c.store), outer, inner, coords);
    }

    // PAINTS

    fn child(c: *const Colr, p: usize, field: usize) ?usize {
        return c.ref(p, s.u24At(c.data, p + field));
    }

    fn node(c: *const Colr, p: usize, coords: []const i16) ?Node {
        const d = c.data;
        if (p >= d.len) return null;
        const f = d[p];
        const variable = f & 1 == 1 and f >= 3 and f <= 31 and f != 11;
        var n: Node = .{ .fmt = switch (f) {
            16...23 => 16,
            24...27 => 24,
            28...31 => 28,
            else => if (variable) f - 1 else f,
        }, .varline = variable };
        var o = p + 4;
        const kinds: []const u8 = switch (f) {
            1 => {
                n.id = s.u8At(d, p + 1);
                const first = u32At(d, p + 2);
                if (@as(u64, first) + n.id > c.n_layers1) return null;
                n.a = c.layers1 + 4 * @as(usize, first);
                return n;
            },
            10 => {
                n.a = c.child(p, 1) orelse return null;
                n.id = u16At(d, p + 4);
                return n;
            },
            11 => {
                n.id = u16At(d, p + 1);
                return n;
            },
            32 => {
                n.a = c.child(p, 1) orelse return null;
                n.id = s.u8At(d, p + 4);
                n.b = c.child(p, 5) orelse return null;
                return if (n.id < 28) n else null;
            },
            2, 3 => blk: {
                n.id = u16At(d, p + 1);
                o = p + 3;
                break :blk "d";
            },
            4...9 => blk: {
                n.line = c.child(p, 1) orelse return null;
                break :blk ([_][]const u8{ "ffffff", "ffuffu", "ffdd" })[(f - 4) / 2];
            },
            12, 13 => blk: {
                o = c.child(p, 4) orelse return null;
                break :blk "xxxxxx";
            },
            14...31 => ([_][]const u8{ "ff", "dd", "ddff", "d", "dff", "d", "dff", "dd", "ddff" })[(f - 14) / 2],
            else => return null,
        };
        if (f >= 12) n.a = c.child(p, 1) orelse return null;
        for (kinds, 0..) |k, i| {
            n.v[i] = switch (k) {
                'f' => @floatFromInt(i16At(d, o)),
                'u' => @floatFromInt(u16At(d, o)),
                'd' => @as(f64, @floatFromInt(i16At(d, o))) / 16384,
                else => @as(f64, @floatFromInt(s.i32At(d, o))) / 65536,
            };
            o += if (k == 'x') 4 else 2;
        }
        if (variable) for (kinds, 0..) |k, i| {
            const unit: f64 = switch (k) {
                'd' => 16384,
                'x' => 65536,
                else => 1,
            };
            n.v[i] += @floor(c.delta(u32At(d, o), @intCast(i), coords) + 0.5) / unit;
        };
        // uniform scales:
        const v = n.v;
        if (f >= 20 and f <= 23) n.v = .{ v[0], v[0], v[1], v[2], 0, 0 };
        return n;
    }

    fn stop(c: *const Colr, p: usize, variable: bool, coords: []const i16) Stop {
        const d = c.data;
        var st: Stop = .{
            .off = @as(f64, @floatFromInt(i16At(d, p))) / 16384,
            .pal = u16At(d, p + 2),
            .alpha = @as(f64, @floatFromInt(i16At(d, p + 4))) / 16384,
        };
        if (variable) {
            st.off += @floor(c.delta(u32At(d, p + 6), 0, coords) + 0.5) / 16384;
            st.alpha += @floor(c.delta(u32At(d, p + 6), 1, coords) + 0.5) / 16384;
        }
        return st;
    }

    fn offsetOf(c: *const Colr, p: ?[*]const u8) ?usize {
        const x = @intFromPtr(p orelse return null);
        const base = @intFromPtr(c.data.ptr);
        if (x < base or x - base >= c.data.len) return null;
        return x - base;
    }

    fn ptr(c: *const Colr, off: usize) ?[*]u8 {
        return @constCast(c.data.ptr + off);
    }
};

// fmt: 1, 2, 4, 6, 8, 10, 11, 12, 14, 16, 24, 28, or 32;
// v: the values in font units or real numbers (angles in half turns,
// sweeps unbiased), deltas applied;
// a, b: child paints (format 1: the first LayerList entry)
const Node = struct {
    fmt: u8,
    a: usize = 0,
    b: usize = 0,
    line: usize = 0,
    varline: bool,
    id: u32 = 0,
    v: [6]f64 = @splat(0),
};

const Stop = struct { off: f64, pal: u16, alpha: f64 };

// FREETYPE API

pub const PaintFormat = enum(c_uint) {
    colr_layers = 1,
    solid = 2,
    linear_gradient = 4,
    radial_gradient = 6,
    sweep_gradient = 8,
    glyph = 10,
    colr_glyph = 11,
    transform = 12,
    translate = 14,
    scale = 16,
    rotate = 24,
    skew = 28,
    composite = 32,
    max = 33,
    unsupported = 255,
    _,
};
pub const PaintExtend = enum(c_uint) { pad, repeat, reflect, _ };
pub const CompositeMode = enum(c_uint) {
    clear,
    src,
    dest,
    src_over,
    dest_over,
    src_in,
    dest_in,
    src_out,
    dest_out,
    src_atop,
    dest_atop,
    xor,
    plus,
    screen,
    overlay,
    darken,
    lighten,
    color_dodge,
    color_burn,
    hard_light,
    soft_light,
    difference,
    exclusion,
    multiply,
    hsl_hue,
    hsl_saturation,
    hsl_color,
    hsl_luminosity,
    max,
    _,
};
pub const ColorRootTransform = enum(c_uint) { include_root_transform, no_root_transform, max, _ };

pub const LayerIterator = extern struct { num_layers: c_uint = 0, layer: c_uint = 0, p: ?[*]u8 = null };
pub const OpaquePaint = extern struct { p: ?[*]u8 = null, insert_root_transform: u8 = 0 };
pub const ColorIndex = extern struct { palette_index: u16, alpha: i16 };
pub const ColorStop = extern struct { stop_offset: t.Fixed, color: ColorIndex };
pub const ColorStopIterator = extern struct {
    num_color_stops: c_uint,
    current_color_stop: c_uint,
    p: ?[*]u8,
    read_variable: u8,
};
pub const ColorLine = extern struct { extend: PaintExtend, color_stop_iterator: ColorStopIterator };
pub const Affine23 = extern struct { xx: t.Fixed, xy: t.Fixed, dx: t.Fixed, yx: t.Fixed, yy: t.Fixed, dy: t.Fixed };
pub const ClipBox = extern struct { bottom_left: t.Vector, top_left: t.Vector, top_right: t.Vector, bottom_right: t.Vector };

pub const PaintColrLayers = extern struct { layer_iterator: LayerIterator };
pub const PaintSolid = extern struct { color: ColorIndex };
pub const PaintLinearGradient = extern struct { colorline: ColorLine, p0: t.Vector, p1: t.Vector, p2: t.Vector };
pub const PaintRadialGradient = extern struct { colorline: ColorLine, c0: t.Vector, r0: t.Pos, c1: t.Vector, r1: t.Pos };
pub const PaintSweepGradient = extern struct { colorline: ColorLine, center: t.Vector, start_angle: t.Fixed, end_angle: t.Fixed };
pub const PaintGlyph = extern struct { paint: OpaquePaint, glyphID: c_uint };
pub const PaintColrGlyph = extern struct { glyphID: c_uint };
pub const PaintTransform = extern struct { paint: OpaquePaint, affine: Affine23 };
pub const PaintTranslate = extern struct { paint: OpaquePaint, dx: t.Fixed, dy: t.Fixed };
pub const PaintScale = extern struct { paint: OpaquePaint, scale_x: t.Fixed, scale_y: t.Fixed, center_x: t.Fixed, center_y: t.Fixed };
pub const PaintRotate = extern struct { paint: OpaquePaint, angle: t.Fixed, center_x: t.Fixed, center_y: t.Fixed };
pub const PaintSkew = extern struct { paint: OpaquePaint, x_skew_angle: t.Fixed, y_skew_angle: t.Fixed, center_x: t.Fixed, center_y: t.Fixed };
pub const PaintComposite = extern struct { source_paint: OpaquePaint, composite_mode: CompositeMode, backdrop_paint: OpaquePaint };
pub const ColrPaint = extern struct {
    format: PaintFormat,
    u: extern union {
        colr_layers: PaintColrLayers,
        glyph: PaintGlyph,
        solid: PaintSolid,
        linear_gradient: PaintLinearGradient,
        radial_gradient: PaintRadialGradient,
        sweep_gradient: PaintSweepGradient,
        transform: PaintTransform,
        translate: PaintTranslate,
        scale: PaintScale,
        rotate: PaintRotate,
        skew: PaintSkew,
        composite: PaintComposite,
        colr_glyph: PaintColrGlyph,
    },
};

fn fx(v: f64) t.Fixed {
    return @intFromFloat(std.math.clamp(@round(v * 65536), -0x80000000, 0x7FFFFFFF));
}

fn vec(x: f64, y: f64) t.Vector {
    return .{ .x = fx(x), .y = fx(y) };
}

fn f2(v: f64) i16 {
    return @intFromFloat(std.math.clamp(@round(v * 16384), -0x8000, 0x7FFF));
}

// a * b / 2^sh, rounded half away from zero
fn mulShift(a: i64, b: i64, comptime sh: u6) t.Fixed {
    const p: i128 = @as(i128, a) * b;
    const r = (@abs(p) + (1 << (sh - 1))) >> sh;
    const v: i128 = if (p < 0) -@as(i128, @intCast(r)) else @intCast(r);
    return @intCast(std.math.clamp(v, -0x80000000, 0x7FFFFFFF));
}

fn mulFix(a: i64, b: i64) t.Fixed {
    return mulShift(a, b, 16);
}

pub fn FT_Get_Color_Glyph_Layer(r: ?*t.FaceRec, base_glyph: c_uint, aglyph: ?*c_uint, acolor: ?*c_uint, iterator: ?*LayerIterator) callconv(.c) u8 {
    const c = face.colrOf(r) orelse return 0;
    const it = iterator orelse return 0;
    if (it.p == null) {
        const l = c.layers(base_glyph) orelse return 0;
        it.* = .{ .num_layers = l.count, .p = c.ptr(c.layers0 + 4 * @as(usize, l.first)) };
    }
    if (it.layer >= it.num_layers) return 0;
    const o = c.offsetOf(it.p) orelse return 0;
    if (o < c.layers0 or o + 4 > c.layers0 + 4 * @as(usize, c.n_layers0)) return 0;
    const g = u16At(c.data, o);
    if (g >= c.num_glyphs) return 0;
    if (aglyph) |p| p.* = g;
    if (acolor) |p| p.* = u16At(c.data, o + 2);
    it.p = c.ptr(o + 4);
    it.layer += 1;
    return 1;
}

pub fn FT_Get_Color_Glyph_Paint(r: ?*t.FaceRec, base_glyph: c_uint, root: ColorRootTransform, paint: ?*OpaquePaint) callconv(.c) u8 {
    const c = face.colrOf(r) orelse return 0;
    const out = paint orelse return 0;
    if (@intFromEnum(root) >= 2) return 0;
    const p = c.basePaint(base_glyph) orelse return 0;
    out.* = .{ .p = c.ptr(p), .insert_root_transform = @intFromBool(root == .include_root_transform) };
    return 1;
}

pub fn FT_Get_Color_Glyph_ClipBox(r: ?*t.FaceRec, base_glyph: c_uint, clip_box: ?*ClipBox) callconv(.c) u8 {
    const c = face.colrOf(r) orelse return 0;
    const out = clip_box orelse return 0;
    const b = c.clipBox(base_glyph, face.coordsOf(r)) orelse return 0;
    const sc = face.scaleOf2(r);
    const x0 = mulFix(@intFromFloat(b[0]), sc.x);
    const y0 = mulFix(@intFromFloat(b[1]), sc.y);
    const x1 = mulFix(@intFromFloat(b[2]), sc.x);
    const y1 = mulFix(@intFromFloat(b[3]), sc.y);
    const rt = face.rootTransformOf(r);
    const corner = struct {
        fn f(m: t.Matrix, d: t.Vector, x: t.Pos, y: t.Pos) t.Vector {
            return .{ .x = mulFix(x, m.xx) + mulFix(y, m.xy) + d.x, .y = mulFix(x, m.yx) + mulFix(y, m.yy) + d.y };
        }
    }.f;
    out.* = .{
        .bottom_left = corner(rt.m, rt.d, x0, y0),
        .top_left = corner(rt.m, rt.d, x0, y1),
        .top_right = corner(rt.m, rt.d, x1, y1),
        .bottom_right = corner(rt.m, rt.d, x1, y0),
    };
    return 1;
}

pub fn FT_Get_Paint_Layers(r: ?*t.FaceRec, iterator: ?*LayerIterator, paint: ?*OpaquePaint) callconv(.c) u8 {
    const c = face.colrOf(r) orelse return 0;
    const it = iterator orelse return 0;
    const out = paint orelse return 0;
    if (it.layer >= it.num_layers) return 0;
    const o = c.offsetOf(it.p) orelse return 0;
    if (o < c.layers1 or o + 4 > c.layers1 + 4 * @as(usize, c.n_layers1)) return 0;
    const p = c.layerPaint(o) orelse return 0;
    out.* = .{ .p = c.ptr(p) };
    it.p = c.ptr(o + 4);
    it.layer += 1;
    return 1;
}

pub fn FT_Get_Colorline_Stops(r: ?*t.FaceRec, color_stop: ?*ColorStop, iterator: ?*ColorStopIterator) callconv(.c) u8 {
    const c = face.colrOf(r) orelse return 0;
    const it = iterator orelse return 0;
    const out = color_stop orelse return 0;
    if (it.current_color_stop >= it.num_color_stops) return 0;
    const o = c.offsetOf(it.p) orelse return 0;
    const size: usize = if (it.read_variable != 0) 10 else 6;
    if (o + size * (it.num_color_stops - it.current_color_stop) > c.data.len) return 0;
    const st = c.stop(o, it.read_variable != 0, face.coordsOf(r));
    out.* = .{ .stop_offset = fx(st.off), .color = .{ .palette_index = st.pal, .alpha = f2(st.alpha) } };
    it.p = c.ptr(o + size);
    it.current_color_stop += 1;
    return 1;
}

pub fn FT_Get_Paint(r: ?*t.FaceRec, opaque_paint: OpaquePaint, paint: ?*ColrPaint) callconv(.c) u8 {
    const c = face.colrOf(r) orelse return 0;
    const out = paint orelse return 0;
    const at = c.offsetOf(opaque_paint.p) orelse return 0;
    if (opaque_paint.insert_root_transform != 0) {
        const rt = face.rootTransformOf(r);
        const sc = face.scaleOf2(r);
        out.format = .transform;
        out.u = .{ .transform = .{ .paint = .{ .p = opaque_paint.p }, .affine = .{
            .xx = mulFix(rt.m.xx, mulShift(sc.x, 1, 6)),
            .xy = mulFix(rt.m.xy, mulShift(sc.y, 1, 6)),
            .yx = mulFix(rt.m.yx, mulShift(sc.x, 1, 6)),
            .yy = mulFix(rt.m.yy, mulShift(sc.y, 1, 6)),
            .dx = mulShift(rt.d.x, 1 << 16, 6),
            .dy = mulShift(rt.d.y, 1 << 16, 6),
        } } };
        return 1;
    }
    const n = c.node(at, face.coordsOf(r)) orelse return 0;
    const v = n.v;
    const pa: OpaquePaint = .{ .p = c.ptr(n.a) };
    const line: ColorLine = .{ .extend = @enumFromInt(s.u8At(c.data, n.line)), .color_stop_iterator = .{
        .num_color_stops = u16At(c.data, n.line + 1),
        .current_color_stop = 0,
        .p = c.ptr(n.line + 3),
        .read_variable = @intFromBool(n.varline),
    } };
    out.format = @enumFromInt(n.fmt);
    out.u = switch (n.fmt) {
        1 => .{ .colr_layers = .{ .layer_iterator = .{ .num_layers = n.id, .p = c.ptr(n.a) } } },
        2 => .{ .solid = .{ .color = .{ .palette_index = @intCast(n.id), .alpha = f2(v[0]) } } },
        4 => .{ .linear_gradient = .{ .colorline = line, .p0 = vec(v[0], v[1]), .p1 = vec(v[2], v[3]), .p2 = vec(v[4], v[5]) } },
        6 => .{ .radial_gradient = .{ .colorline = line, .c0 = vec(v[0], v[1]), .r0 = fx(v[2]), .c1 = vec(v[3], v[4]), .r1 = fx(v[5]) } },
        8 => .{ .sweep_gradient = .{ .colorline = line, .center = vec(v[0], v[1]), .start_angle = fx(v[2]), .end_angle = fx(v[3]) } },
        10 => .{ .glyph = .{ .paint = pa, .glyphID = n.id } },
        11 => .{ .colr_glyph = .{ .glyphID = n.id } },
        12 => .{ .transform = .{ .paint = pa, .affine = .{ .xx = fx(v[0]), .yx = fx(v[1]), .xy = fx(v[2]), .yy = fx(v[3]), .dx = fx(v[4]), .dy = fx(v[5]) } } },
        14 => .{ .translate = .{ .paint = pa, .dx = fx(v[0]), .dy = fx(v[1]) } },
        16 => .{ .scale = .{ .paint = pa, .scale_x = fx(v[0]), .scale_y = fx(v[1]), .center_x = fx(v[2]), .center_y = fx(v[3]) } },
        24 => .{ .rotate = .{ .paint = pa, .angle = fx(v[0]), .center_x = fx(v[1]), .center_y = fx(v[2]) } },
        28 => .{ .skew = .{ .paint = pa, .x_skew_angle = fx(v[0]), .y_skew_angle = fx(v[1]), .center_x = fx(v[2]), .center_y = fx(v[3]) } },
        32 => .{ .composite = .{ .source_paint = pa, .composite_mode = @enumFromInt(n.id), .backdrop_paint = .{ .p = c.ptr(n.b) } } },
        else => return 0,
    };
    return 1;
}

// RENDERING

pub const Color = extern struct { blue: u8, green: u8, red: u8, alpha: u8 };

pub const Target = struct {
    // font units -> 26.6 device units: x' = m[0]*x + m[1]*y + m[4],
    // y' = m[2]*x + m[3]*y + m[5] (y up)
    m: [6]f32,
    palette: []const Color,
    foreground: Color,
    coords: []const i16,
    ctx: *anyopaque,
    // the outline of a glyph in font units into `out`, cleared by the
    // callee and grown with the allocator given to render
    outline: *const fn (ctx: *anyopaque, gid: u32, out: *glyf.Glyph) anyerror!void,
};

// BGRA, premultiplied, rows from the top, pitch 4 * width;
// left, top: like bitmap_left and bitmap_top in FreeType
pub const Image = struct {
    buf: []u8,
    width: u32,
    rows: u32,
    left: i32,
    top: i32,
};

// v1 interpolates and composes in linear light as the spec asks; v0 in
// sRGB like FreeType
const linear_light = true;
const max_depth = 64;
const max_visits = 1 << 16;
const max_side = 16384;
const max_pixels = 64 << 20;

// x' = m[0]*x + m[1]*y + m[4], y' = m[2]*x + m[3]*y + m[5]
const Aff = [6]f64;
const Box = [4]f64;
const Px = [4]f32;
const empty_box: Box = .{ std.math.inf(f64), std.math.inf(f64), -std.math.inf(f64), -std.math.inf(f64) };

fn mul(p: Aff, q: Aff) Aff {
    return .{
        p[0] * q[0] + p[1] * q[2],
        p[0] * q[1] + p[1] * q[3],
        p[2] * q[0] + p[3] * q[2],
        p[2] * q[1] + p[3] * q[3],
        p[0] * q[4] + p[1] * q[5] + p[4],
        p[2] * q[4] + p[3] * q[5] + p[5],
    };
}

fn apply(m: Aff, x: f64, y: f64) [2]f64 {
    return .{ m[0] * x + m[1] * y + m[4], m[2] * x + m[3] * y + m[5] };
}

fn invert(m: Aff) ?Aff {
    const det = m[0] * m[3] - m[1] * m[2];
    const size = @max(@abs(m[0]) + @abs(m[1]), @abs(m[2]) + @abs(m[3]));
    if (!(@abs(det) > 1e-9 * size * size)) return null;
    const a = m[3] / det;
    const b = -m[1] / det;
    const c = -m[2] / det;
    const d = m[0] / det;
    return .{ a, b, c, d, -(a * m[4] + b * m[5]), -(c * m[4] + d * m[5]) };
}

// a linear map l around the center (x, y)
fn around(l: [4]f64, x: f64, y: f64) Aff {
    return .{ l[0], l[1], l[2], l[3], x - l[0] * x - l[1] * y, y - l[2] * x - l[3] * y };
}

fn paintTransform(n: Node) Aff {
    const v = n.v;
    return switch (n.fmt) {
        12 => .{ v[0], v[2], v[1], v[3], v[4], v[5] },
        14 => .{ 1, 0, 0, 1, v[0], v[1] },
        16 => around(.{ v[0], 0, 0, v[1] }, v[2], v[3]),
        24 => around(.{ @cos(v[0] * std.math.pi), -@sin(v[0] * std.math.pi), @sin(v[0] * std.math.pi), @cos(v[0] * std.math.pi) }, v[1], v[2]),
        else => around(.{ 1, -@tan(v[0] * std.math.pi), @tan(v[1] * std.math.pi), 1 }, v[2], v[3]),
    };
}

fn grow(b: *Box, p: [2]f64) void {
    b[0] = @min(b[0], p[0]);
    b[1] = @min(b[1], p[1]);
    b[2] = @max(b[2], p[0]);
    b[3] = @max(b[3], p[1]);
}

const to_linear: [256]f32 = blk: {
    @setEvalBranchQuota(200000);
    var l: [256]f32 = undefined;
    for (&l, 0..) |*x, i| {
        const v = @as(f32, @floatFromInt(i)) / 255;
        x.* = if (v <= 0.04045) v / 12.92 else std.math.pow(f32, (v + 0.055) / 1.055, 2.4);
    }
    break :blk l;
};

fn toSrgb(v: f32) f32 {
    return if (v <= 0.0031308) v * 12.92 else 1.055 * std.math.pow(f32, v, 1.0 / 2.4) - 0.055;
}

const Ctx = struct {
    c: *const Colr,
    a: std.mem.Allocator,
    tgt: Target,
    w: usize = 0,
    h: usize = 0,
    left: i32 = 0,
    top: i32 = 0,
    linear: bool,
    visits: u32 = 0,
    stack: [max_depth + 2]u32 = undefined,
    depth: usize = 0,
    g: glyf.Glyph = .{},

    fn color(cx: *const Ctx, pal: u16, alpha: f64) Px {
        const col = if (pal == 0xFFFF) cx.tgt.foreground else if (pal < cx.tgt.palette.len) cx.tgt.palette[pal] else return @splat(0);
        const a = @as(f32, @floatFromInt(col.alpha)) / 255 * @as(f32, @floatCast(std.math.clamp(alpha, 0, 1)));
        const ch = [3]u8{ col.red, col.green, col.blue };
        var p: Px = undefined;
        for (0..3) |i| p[i] = a * (if (cx.linear) to_linear[ch[i]] else @as(f32, @floatFromInt(ch[i])) / 255);
        p[3] = a;
        return p;
    }

    fn alloc(cx: *const Ctx, n: usize) ![]f32 {
        const b = try cx.a.alloc(f32, cx.w * cx.h * n);
        @memset(b, 0);
        return b;
    }

    // the coverage of an outline (font units, glyf tags) under m:
    fn cover(cx: *Ctx, pts: []const [2]f32, tags: []const u8, ends: []const u16, m: Aff) !?[]f32 {
        if (pts.len == 0 or ends.len == 0 or pts.len > 0xFFFF or tags.len != pts.len) return null;
        const v = try cx.a.alloc(t.Vector, pts.len);
        defer cx.a.free(v);
        const tg = try cx.a.alloc(u8, pts.len);
        defer cx.a.free(tg);
        for (pts, tags, v, tg) |p, x, *q, *y| {
            const d = apply(m, p[0], p[1]);
            q.* = .{ .x = @intFromFloat(std.math.clamp(@round(d[0]), -0x3FFFFFFF, 0x3FFFFFFF)), .y = @intFromFloat(std.math.clamp(@round(d[1]), -0x3FFFFFFF, 0x3FFFFFFF)) };
            y.* = x & 3;
        }
        const o: t.Outline = .{
            .n_contours = @intCast(ends.len),
            .n_points = @intCast(pts.len),
            .points = v.ptr,
            .tags = tg.ptr,
            .contours = @ptrCast(@constCast(ends.ptr)),
        };
        const g: raster.Grid = .{ .w = cx.w, .h = cx.h, .ox = @as(i64, cx.left) * 64, .oy = @as(i64, cx.top) * 64, .sx = 1, .sy = 1 };
        const cov = raster.coverage(cx.a, &o, g, false) catch |e| return if (e == error.OutOfMemory) e else null;
        defer cx.a.free(cov);
        const mask = try cx.a.alloc(f32, cov.len);
        for (cov, mask) |x, *y| y.* = @as(f32, @floatFromInt(x)) / 255;
        return mask;
    }

    fn load(cx: *Ctx, gid: u32) !bool {
        cx.tgt.outline(cx.tgt.ctx, gid, &cx.g) catch |e| return if (e == error.OutOfMemory) e else false;
        return cx.g.pts.items.len != 0;
    }

    fn glyphMask(cx: *Ctx, gid: u32, m: Aff) !?[]f32 {
        if (!try cx.load(gid)) return null;
        return cx.cover(cx.g.pts.items, cx.g.tags.items, cx.g.ends.items, m);
    }

    fn clipMask(cx: *Ctx, b: Box, m: Aff) ![]f32 {
        const pts = [4][2]f32{ .{ @floatCast(b[0]), @floatCast(b[1]) }, .{ @floatCast(b[0]), @floatCast(b[3]) }, .{ @floatCast(b[2]), @floatCast(b[3]) }, .{ @floatCast(b[2]), @floatCast(b[1]) } };
        return try cx.cover(&pts, &.{ 1, 1, 1, 1 }, &.{3}, m) orelse cx.alloc(1);
    }

    fn glyphBox(cx: *Ctx, gid: u32, m: Aff, box: *Box) !void {
        if (!try cx.load(gid)) return;
        for (cx.g.pts.items) |p| grow(box, apply(m, p[0], p[1]));
    }

    fn enter(cx: *Ctx, gid: u32) bool {
        for (cx.stack[0..cx.depth]) |g| if (g == gid) return false;
        cx.stack[cx.depth] = gid;
        cx.depth += 1;
        return true;
    }

    // the device box (26.6) of what a paint can draw:
    fn bounds(cx: *Ctx, p: usize, m: Aff, depth: u32, box: *Box) anyerror!void {
        cx.visits += 1;
        if (depth > max_depth or cx.visits > max_visits) return;
        const n = cx.c.node(p, cx.tgt.coords) orelse return;
        switch (n.fmt) {
            1 => for (0..n.id) |i| {
                const l = cx.c.layerPaint(n.a + 4 * i) orelse continue;
                try cx.bounds(l, m, depth + 1, box);
            },
            10 => try cx.glyphBox(n.id, m, box),
            11 => {
                const r = cx.c.basePaint(n.id) orelse return;
                if (!cx.enter(n.id)) return;
                defer cx.depth -= 1;
                try cx.bounds(r, m, depth + 1, box);
            },
            12, 14, 16, 24, 28 => try cx.bounds(n.a, mul(m, paintTransform(n)), depth + 1, box),
            32 => {
                try cx.bounds(n.a, m, depth + 1, box);
                try cx.bounds(n.b, m, depth + 1, box);
            },
            else => {},
        }
    }

    // draws a paint over dst, within mask (null: everywhere):
    fn paint(cx: *Ctx, p: usize, m: Aff, depth: u32, dst: []f32, mask: ?[]const f32) anyerror!void {
        cx.visits += 1;
        if (depth > max_depth or cx.visits > max_visits) return;
        const n = cx.c.node(p, cx.tgt.coords) orelse return;
        switch (n.fmt) {
            1 => for (0..n.id) |i| {
                const l = cx.c.layerPaint(n.a + 4 * i) orelse continue;
                try cx.paint(l, m, depth + 1, dst, mask);
            },
            2 => {
                const col = cx.color(@intCast(n.id), n.v[0]);
                for (0..cx.w * cx.h) |k| over(dst[4 * k ..][0..4], col, if (mask) |mk| mk[k] else 1);
            },
            4, 6, 8 => try cx.gradient(n, m, dst, mask),
            10 => {
                const cov = try cx.glyphMask(n.id, m) orelse return;
                defer cx.a.free(cov);
                if (mask) |mk| intersect(cov, mk);
                try cx.paint(n.a, m, depth + 1, dst, cov);
            },
            11 => {
                const r = cx.c.basePaint(n.id) orelse return;
                if (!cx.enter(n.id)) return;
                defer cx.depth -= 1;
                const b = cx.c.clipBox(n.id, cx.tgt.coords) orelse return cx.paint(r, m, depth + 1, dst, mask);
                const cov = try cx.clipMask(b, m);
                defer cx.a.free(cov);
                if (mask) |mk| intersect(cov, mk);
                try cx.paint(r, m, depth + 1, dst, cov);
            },
            12, 14, 16, 24, 28 => try cx.paint(n.a, mul(m, paintTransform(n)), depth + 1, dst, mask),
            32 => {
                const src = try cx.alloc(4);
                defer cx.a.free(src);
                const bd = try cx.alloc(4);
                defer cx.a.free(bd);
                try cx.paint(n.a, m, depth + 1, src, null);
                try cx.paint(n.b, m, depth + 1, bd, null);
                for (0..cx.w * cx.h) |k| {
                    const d = bd[4 * k ..][0..4];
                    d.* = composite(@intCast(n.id), src[4 * k ..][0..4].*, d.*);
                    over(dst[4 * k ..][0..4], d.*, if (mask) |mk| mk[k] else 1);
                }
            },
            else => {},
        }
    }

    fn gradient(cx: *Ctx, n: Node, m: Aff, dst: []f32, mask: ?[]const f32) !void {
        const inv = invert(m) orelse return;
        const d = cx.c.data;
        const ext = s.u8At(d, n.line);
        const count = u16At(d, n.line + 1);
        const size: usize = if (n.varline) 10 else 6;
        if (count == 0 or n.line + 3 + size * count > d.len) return;
        const stops = try cx.a.alloc(Stop, count);
        defer cx.a.free(stops);
        for (stops, 0..) |*st, i| st.* = cx.c.stop(n.line + 3 + size * i, n.varline, cx.tgt.coords);
        std.sort.block(Stop, stops, {}, struct {
            fn lt(_: void, x: Stop, y: Stop) bool {
                return x.off < y.off;
            }
        }.lt);
        const cols = try cx.a.alloc(Px, count);
        defer cx.a.free(cols);
        for (stops, cols) |st, *col| col.* = cx.color(st.pal, st.alpha);
        const o0 = stops[0].off;
        const span = stops[count - 1].off - o0;
        if (span <= 0 and ext != 0 and count > 1) return;
        const v = n.v;
        // linear: offset 1 at p3, p1 projected onto the normal of p0p2:
        var ux: f64 = 0;
        var uy: f64 = 0;
        if (n.fmt == 4) {
            const nx = v[5] - v[1];
            const ny = v[0] - v[4];
            const nn = nx * nx + ny * ny;
            const dx = v[2] - v[0];
            const dy = v[3] - v[1];
            if (nn == 0 or dx * dx + dy * dy == 0) return;
            const k = (dx * nx + dy * ny) / nn;
            const ll = k * k * nn;
            if (!(ll > 1e-12 * (dx * dx + dy * dy))) return;
            ux = k * nx / ll;
            uy = k * ny / ll;
        }
        if (n.fmt == 6 and v[0] == v[3] and v[1] == v[4] and v[2] == v[5]) return;
        const a0 = (v[2] + 1) * 180;
        const a1 = (v[3] + 1) * 180;
        if (n.fmt == 8 and a0 == a1 and ext != 0) return;
        for (0..cx.h) |y| for (0..cx.w) |x| {
            const k = y * cx.w + x;
            const cov = if (mask) |mk| mk[k] else 1;
            if (cov == 0) continue;
            const q = apply(inv, (@as(f64, @floatFromInt(cx.left)) + @as(f64, @floatFromInt(x)) + 0.5) * 64, (@as(f64, @floatFromInt(cx.top)) - @as(f64, @floatFromInt(y)) - 0.5) * 64);
            var w: f64 = switch (n.fmt) {
                4 => (q[0] - v[0]) * ux + (q[1] - v[1]) * uy,
                6 => radial(v, q) orelse continue,
                else => blk: {
                    var ang = std.math.atan2(q[1] - v[1], q[0] - v[0]) * 180 / std.math.pi;
                    if (ang < 0) ang += 360;
                    if (a0 == a1) break :blk if (ang < a0) -1e30 else 1e30;
                    break :blk (ang - a0) / (a1 - a0);
                },
            };
            if (!std.math.isFinite(w)) continue;
            if (span > 0 and ext == 1) w = o0 + @mod(w - o0, span);
            if (span > 0 and ext == 2) {
                const u = @mod(w - o0, 2 * span);
                w = o0 + if (u > span) 2 * span - u else u;
            }
            over(dst[4 * k ..][0..4], lineColor(stops, cols, w), cov);
        };
    }
};

// coverages intersected: exact where edges coincide (a clip box around an
// outline), close enough where they cross
fn intersect(cov: []f32, mask: []const f32) void {
    for (cov, mask) |*x, y| x.* = @min(x.*, y);
}

fn radial(v: [6]f64, q: [2]f64) ?f64 {
    const cdx = v[3] - v[0];
    const cdy = v[4] - v[1];
    const dr = v[5] - v[2];
    const px = q[0] - v[0];
    const py = q[1] - v[1];
    const a = cdx * cdx + cdy * cdy - dr * dr;
    const b = px * cdx + py * cdy + v[2] * dr;
    const c = px * px + py * py - v[2] * v[2];
    if (@abs(a) < 1e-9 * (cdx * cdx + cdy * cdy + dr * dr)) {
        if (b == 0) return null;
        const w = c / (2 * b);
        return if (v[2] + w * dr > 0) w else null;
    }
    const disc = b * b - a * c;
    if (disc < 0) return null;
    const w1 = (b + @sqrt(disc)) / a;
    const w2 = (b - @sqrt(disc)) / a;
    const hi = @max(w1, w2);
    const lo = @min(w1, w2);
    if (v[2] + hi * dr > 0) return hi;
    if (v[2] + lo * dr > 0) return lo;
    return null;
}

// first stop above w, interpolated with the one before (premultiplied):
fn lineColor(stops: []const Stop, cols: []const Px, w: f64) Px {
    var lo: usize = 0;
    var hi: usize = stops.len;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        if (stops[mid].off <= w) lo = mid + 1 else hi = mid;
    }
    if (lo == 0) return cols[0];
    if (lo == stops.len) return cols[lo - 1];
    const f: f32 = @floatCast((w - stops[lo - 1].off) / (stops[lo].off - stops[lo - 1].off));
    var p: Px = undefined;
    for (0..4) |i| p[i] = cols[lo - 1][i] + (cols[lo][i] - cols[lo - 1][i]) * f;
    return p;
}

fn over(d: *[4]f32, src: Px, cov: f32) void {
    const k = 1 - src[3] * cov;
    for (d, src) |*x, y| x.* = y * cov + x.* * k;
}

// COMPOSITING

fn composite(mode: u8, sp: Px, d: Px) Px {
    const sa = sp[3];
    const da = d[3];
    var r: Px = undefined;
    if (mode <= 12) {
        const fa: f32, const fb: f32 = switch (mode) {
            0 => .{ 0, 0 },
            1 => .{ 1, 0 },
            2 => .{ 0, 1 },
            3 => .{ 1, 1 - sa },
            4 => .{ 1 - da, 1 },
            5 => .{ da, 0 },
            6 => .{ 0, sa },
            7 => .{ 1 - da, 0 },
            8 => .{ 0, 1 - sa },
            9 => .{ da, 1 - sa },
            10 => .{ 1 - da, sa },
            11 => .{ 1 - da, 1 - sa },
            else => .{ 1, 1 },
        };
        for (0..4) |i| r[i] = @min(sp[i] * fa + d[i] * fb, 1);
        return r;
    }
    var cs: [3]f32 = undefined;
    var cd: [3]f32 = undefined;
    for (0..3) |i| {
        cs[i] = if (sa > 0) @min(sp[i] / sa, 1) else 0;
        cd[i] = if (da > 0) @min(d[i] / da, 1) else 0;
    }
    var b: [3]f32 = undefined;
    switch (mode) {
        24 => b = setLum(setSat(cs, sat(cd)), lum(cd)),
        25 => b = setLum(setSat(cd, sat(cs)), lum(cd)),
        26 => b = setLum(cs, lum(cd)),
        27 => b = setLum(cd, lum(cs)),
        else => for (&b, cs, cd) |*x, y, z| {
            x.* = blend(mode, y, z);
        },
    }
    for (0..3) |i| r[i] = sp[i] * (1 - da) + d[i] * (1 - sa) + sa * da * b[i];
    r[3] = sa + da - sa * da;
    return r;
}

fn blend(mode: u8, cs: f32, cd: f32) f32 {
    return switch (mode) {
        13 => cs + cd - cs * cd,
        14 => hard(cd, cs),
        15 => @min(cs, cd),
        16 => @max(cs, cd),
        17 => if (cd <= 0) 0 else if (cs >= 1) 1 else @min(1, cd / (1 - cs)),
        18 => if (cd >= 1) 1 else if (cs <= 0) 0 else 1 - @min(1, (1 - cd) / cs),
        19 => hard(cs, cd),
        20 => if (cs <= 0.5) cd - (1 - 2 * cs) * cd * (1 - cd) else cd + (2 * cs - 1) * ((if (cd <= 0.25) ((16 * cd - 12) * cd + 4) * cd else @sqrt(cd)) - cd),
        21 => @abs(cs - cd),
        22 => cs + cd - 2 * cs * cd,
        else => cs * cd,
    };
}

fn hard(cs: f32, cd: f32) f32 {
    if (cs <= 0.5) return cd * 2 * cs;
    const x = 2 * cs - 1;
    return cd + x - cd * x;
}

fn lum(c: [3]f32) f32 {
    return 0.3 * c[0] + 0.59 * c[1] + 0.11 * c[2];
}

fn sat(c: [3]f32) f32 {
    return @max(c[0], c[1], c[2]) - @min(c[0], c[1], c[2]);
}

fn setSat(c: [3]f32, sv: f32) [3]f32 {
    const hi = @max(c[0], c[1], c[2]);
    const lo = @min(c[0], c[1], c[2]);
    var r: [3]f32 = @splat(0);
    if (hi > lo) for (&r, c) |*x, y| {
        x.* = (y - lo) * sv / (hi - lo);
    };
    return r;
}

fn setLum(c: [3]f32, l: f32) [3]f32 {
    const dl = l - lum(c);
    var r = [3]f32{ c[0] + dl, c[1] + dl, c[2] + dl };
    const m = lum(r);
    const lo = @min(r[0], r[1], r[2]);
    const hi = @max(r[0], r[1], r[2]);
    for (&r) |*x| {
        if (lo < 0 and m > lo) x.* = m + (x.* - m) * m / (m - lo);
        if (hi > 1 and hi > m) x.* = m + (x.* - m) * (1 - m) / (hi - m);
    }
    return r;
}

// DRAWING

pub fn render(self: *const Colr, a: std.mem.Allocator, gid: u32, tgt: Target) !?Image {
    return draw(self, a, gid, tgt);
}

fn draw(self: *const Colr, a: std.mem.Allocator, gid: u32, tgt: Target) !?Image {
    const root = self.basePaint(gid);
    const lay = self.layers(gid);
    if (root == null and lay == null) return null;
    var cx: Ctx = .{ .c = self, .a = a, .tgt = tgt, .linear = linear_light and root != null };
    defer cx.g.deinit(a);
    var m: Aff = undefined;
    for (&m, tgt.m) |*x, y| x.* = y;
    var box = empty_box;
    if (root != null) _ = cx.enter(gid);
    const clip = if (root != null) self.clipBox(gid, tgt.coords) else null;
    if (clip) |b| {
        for ([4][2]usize{ .{ 0, 1 }, .{ 0, 3 }, .{ 2, 1 }, .{ 2, 3 } }) |k| grow(&box, apply(m, b[k[0]], b[k[1]]));
    } else if (root) |r| {
        try cx.bounds(r, m, 0, &box);
    } else for (0..lay.?.count) |i| try cx.glyphBox(self.layer(lay.?.first + @as(u32, @intCast(i))).gid, m, &box);
    cx.visits = 0;
    const lim = 64.0 * 1e7;
    if (!(box[0] <= box[2] and box[1] <= box[3]) or !(@abs(box[0]) < lim and @abs(box[1]) < lim and @abs(box[2]) < lim and @abs(box[3]) < lim))
        return .{ .buf = try a.alloc(u8, 0), .width = 0, .rows = 0, .left = 0, .top = 0 };
    const x0 = @floor(box[0] / 64);
    const y1 = @ceil(box[3] / 64);
    const w = @ceil(box[2] / 64) - x0;
    const h = y1 - @floor(box[1] / 64);
    if (w > max_side or h > max_side or w * h > max_pixels) return error.ImageTooLarge;
    cx.w = @intFromFloat(w);
    cx.h = @intFromFloat(h);
    cx.left = @intFromFloat(x0);
    cx.top = @intFromFloat(y1);
    const px = try cx.alloc(4);
    defer a.free(px);
    if (root) |r| {
        const mask = if (clip) |b| try cx.clipMask(b, m) else null;
        defer if (mask) |mk| a.free(mk);
        try cx.paint(r, m, 0, px, mask);
    } else for (0..lay.?.count) |i| {
        const l = self.layer(lay.?.first + @as(u32, @intCast(i)));
        const cov = try cx.glyphMask(l.gid, m) orelse continue;
        defer a.free(cov);
        const col = cx.color(l.palette, 1);
        for (cov, 0..) |k, j| over(px[4 * j ..][0..4], col, k);
    }
    const buf = try a.alloc(u8, cx.w * cx.h * 4);
    for (0..cx.w * cx.h) |k| {
        const p = px[4 * k ..][0..4];
        const al = std.math.clamp(p[3], 0, 1);
        var out: [4]f32 = .{ p[2], p[1], p[0], al };
        if (cx.linear) for (out[0..3]) |*x| {
            x.* = if (al > 0) toSrgb(std.math.clamp(x.* / al, 0, 1)) * al else 0;
        };
        for (out, 0..) |x, i| buf[4 * k + i] = @intFromFloat(@round(std.math.clamp(@min(x, al), 0, 1) * 255));
    }
    return .{ .buf = buf, .width = @intCast(cx.w), .rows = @intCast(cx.h), .left = cx.left, .top = cx.top };
}
