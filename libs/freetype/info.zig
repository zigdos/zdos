// What a face tells: character maps, kerning, advances, names, tables,
// and variation axes
const std = @import("std");
const t = @import("types.zig");
const mem = @import("mem.zig");
const calc = @import("calc.zig");
const sfnt = @import("sfnt.zig");
const vary = @import("vary.zig");
const face = @import("face.zig");
const Face = face.Face;
const faceOf = face.faceOf;

// CHARACTER MAPS

fn mapOf(f: *Face, cm: ?*t.CharMapRec) ?*face.CharMap {
    const c = cm orelse return null;
    for (f.maps) |*m| if (&m.rec == c) return m;
    return null;
}

pub fn FT_Select_Charmap(r: ?*t.FaceRec, enc: c_uint) callconv(.c) t.Err {
    const f = faceOf(r) orelse return t.err_invalid_face;
    if (enc == t.enc_none) return t.err_invalid_argument;
    if (enc == t.enc_unicode) {
        f.rec.charmap = face.unicodeMap(f) orelse return t.err_invalid_charmap;
        return 0;
    }
    for (f.maps) |*m| {
        if (m.rec.encoding == enc) {
            f.rec.charmap = &m.rec;
            return 0;
        }
    }
    return t.err_invalid_argument;
}

pub fn FT_Set_Charmap(r: ?*t.FaceRec, cm: ?*t.CharMapRec) callconv(.c) t.Err {
    const f = faceOf(r) orelse return t.err_invalid_face;
    const m = mapOf(f, cm) orelse return t.err_invalid_argument;
    if (m.cmap.format == 14) return t.err_invalid_argument;
    f.rec.charmap = &m.rec;
    return 0;
}

pub fn FT_Get_Charmap_Index(cm: ?*t.CharMapRec) callconv(.c) c_int {
    const c = cm orelse return -1;
    const f = Face.of(c.face);
    for (f.maps, 0..) |*m, i| if (&m.rec == c) return @intCast(i);
    return -1;
}

pub fn FT_Get_CMap_Language_ID(cm: ?*t.CharMapRec) callconv(.c) c_ulong {
    const c = cm orelse return 0;
    const m = mapOf(Face.of(c.face), c) orelse return 0;
    return m.cmap.language;
}

pub fn FT_Get_CMap_Format(cm: ?*t.CharMapRec) callconv(.c) c_long {
    const c = cm orelse return -1;
    const m = mapOf(Face.of(c.face), c) orelse return -1;
    return if (m.synthetic) -1 else m.cmap.format;
}

fn nextChar(r: ?*t.FaceRec, start: u64, gindex: ?*c_uint) c_ulong {
    if (gindex) |g| g.* = 0;
    const f = faceOf(r) orelse return 0;
    const m = mapOf(f, f.rec.charmap) orelse return 0;
    if (start > std.math.maxInt(u32)) return 0;
    const hit = sfnt.next(m.cmap, @intCast(start), f.font.num_glyphs) orelse return 0;
    if (gindex) |g| g.* = hit.gid;
    return hit.code;
}

pub fn FT_Get_First_Char(r: ?*t.FaceRec, gindex: ?*c_uint) callconv(.c) c_ulong {
    return nextChar(r, 0, gindex);
}

pub fn FT_Get_Next_Char(r: ?*t.FaceRec, code: c_ulong, gindex: ?*c_uint) callconv(.c) c_ulong {
    return nextChar(r, @as(u64, code) + 1, gindex);
}

fn variantMap(f: *Face) ?*face.CharMap {
    for (f.maps) |*m| if (m.cmap.format == 14) return m;
    return null;
}

pub fn FT_Face_GetCharVariantIndex(r: ?*t.FaceRec, code: c_ulong, sel: c_ulong) callconv(.c) c_uint {
    const f = faceOf(r) orelse return 0;
    const v = variantMap(f) orelse return 0;
    const g = sfnt.variant(v.cmap, @truncate(code), @truncate(sel)) orelse return 0;
    if (g != 0) return if (g < f.font.num_glyphs) g else 0;
    const u = face.unicodeMap(f) orelse return 0;
    const m: *face.CharMap = @fieldParentPtr("rec", u);
    const d = sfnt.lookup(m.cmap, @truncate(code));
    return if (d < f.font.num_glyphs) d else 0;
}

pub fn FT_Face_GetCharVariantIsDefault(r: ?*t.FaceRec, code: c_ulong, sel: c_ulong) callconv(.c) c_int {
    const f = faceOf(r) orelse return -1;
    const v = variantMap(f) orelse return -1;
    const g = sfnt.variant(v.cmap, @truncate(code), @truncate(sel)) orelse return -1;
    return if (g == 0) 1 else 0;
}

// Lists, sorted and ending with 0, valid until the next such call:
fn result(f: *Face, n: usize, fill: anytype) ?[*]u32 {
    const a = f.gpa();
    const buf = a.alloc(u32, n + 1) catch return null;
    a.free(f.vs_buf);
    f.vs_buf = buf;
    var k = fill.run(buf[0..n]);
    std.mem.sort(u32, buf[0..k], {}, std.sort.asc(u32));
    var u: usize = 0;
    for (buf[0..k]) |v| {
        if (u > 0 and buf[u - 1] == v) continue;
        buf[u] = v;
        u += 1;
    }
    k = u;
    buf[k] = 0;
    return buf.ptr;
}

pub fn FT_Face_GetVariantSelectors(r: ?*t.FaceRec) callconv(.c) ?[*]u32 {
    const f = faceOf(r) orelse return null;
    const v = variantMap(f) orelse return null;
    const n = sfnt.selectorCount(v.cmap);
    return result(f, n, struct {
        c: sfnt.Cmap,
        fn run(self: @This(), out: []u32) usize {
            for (out, 0..) |*o, i| o.* = sfnt.selectorAt(self.c, i);
            return out.len;
        }
    }{ .c = v.cmap });
}

pub fn FT_Face_GetVariantsOfChar(r: ?*t.FaceRec, code: c_ulong) callconv(.c) ?[*]u32 {
    const f = faceOf(r) orelse return null;
    const v = variantMap(f) orelse return null;
    const n = sfnt.selectorCount(v.cmap);
    return result(f, n, struct {
        c: sfnt.Cmap,
        code: u32,
        fn run(self: @This(), out: []u32) usize {
            var k: usize = 0;
            for (0..out.len) |i| {
                const sel = sfnt.selectorAt(self.c, i);
                if (sfnt.variant(self.c, self.code, sel) == null) continue;
                out[k] = sel;
                k += 1;
            }
            return k;
        }
    }{ .c = v.cmap, .code = @truncate(code) });
}

pub fn FT_Face_GetCharsOfVariant(r: ?*t.FaceRec, sel: c_ulong) callconv(.c) ?[*]u32 {
    const f = faceOf(r) orelse return null;
    const v = variantMap(f) orelse return null;
    for (0..sfnt.selectorCount(v.cmap)) |i| {
        if (sfnt.selectorAt(v.cmap, i) != sel) continue;
        return result(f, sfnt.selectorCodes(v.cmap, i, null), struct {
            c: sfnt.Cmap,
            i: usize,
            fn run(self: @This(), out: []u32) usize {
                return sfnt.selectorCodes(self.c, self.i, out);
            }
        }{ .c = v.cmap, .i = i });
    }
    return null;
}

// KERNING AND ADVANCES

pub fn FT_Get_Kerning(r: ?*t.FaceRec, left: c_uint, right: c_uint, mode: c_uint, out: ?*t.Vector) callconv(.c) t.Err {
    const o = out orelse return t.err_invalid_argument;
    o.* = .{};
    const f = faceOf(r) orelse return t.err_invalid_face;
    if (!f.font.hasKern()) return 0;
    const k = f.font.kerning(left, right);
    if (mode == t.kerning_unscaled) {
        o.x = k;
        return 0;
    }
    const m = f.scaleOf();
    var x = calc.mulFix(k, m.x_scale);
    if (mode != t.kerning_unfitted) {
        if (m.x_ppem < 25) x = calc.mulDiv(x, m.x_ppem, 25);
        x = calc.pixRound(x);
    }
    o.x = x;
    return 0;
}

pub fn FT_Get_Track_Kerning(r: ?*t.FaceRec, _: t.Fixed, _: c_int, out: ?*t.Fixed) callconv(.c) t.Err {
    if (out) |o| o.* = 0;
    return if (r == null) t.err_invalid_face else 0;
}

fn unitsAdvance(f: *Face, gid: u32, vertical: bool) !f32 {
    if (!vertical) {
        const base: f32 = @floatFromInt(f.font.hMetric(gid).advance);
        if (!f.varied) return base;
        if (f.vars.advanceDelta(gid, f.coordsSlice())) |d| return base + @round(d);
    } else if (!f.varied) {
        if (f.font.vMetric(gid)) |v| return @floatFromInt(v.advance);
    }
    const pp = try face.loadUnits(f, gid);
    return if (vertical) pp[2][1] - pp[3][1] else pp[1][0] - pp[0][0];
}

fn advance(f: *Face, gid: c_uint, flags: i32) !t.Fixed {
    if (gid >= f.font.num_glyphs) return error.InvalidArgument;
    const vertical = flags & t.load_vertical_layout != 0;
    const fast = flags & (t.load_no_scale | t.load_no_hinting) != 0 or t.targetMode(flags) == t.render_light;
    if (fast) {
        const u = @round(try unitsAdvance(f, gid, vertical));
        if (flags & t.load_no_scale != 0) return @intFromFloat(u);
        const m = f.scaleOf();
        return calc.mulDiv(@intFromFloat(u), if (vertical) m.y_scale else m.x_scale, 64);
    }
    const e = face.FT_Load_Glyph(&f.rec, gid, (flags | 0x100) & ~t.load_render);
    if (e != 0) return error.LoadFailed;
    const s = f.rec.glyph.?;
    return (if (vertical) s.advance.y else s.advance.x) << 10;
}

pub fn FT_Get_Advance(r: ?*t.FaceRec, gid: c_uint, flags: i32, out: ?*t.Fixed) callconv(.c) t.Err {
    const o = out orelse return t.err_invalid_argument;
    const f = faceOf(r) orelse return t.err_invalid_face;
    o.* = advance(f, gid, flags) catch |e| return errCode(e);
    return 0;
}

pub fn FT_Get_Advances(r: ?*t.FaceRec, start: c_uint, count: c_uint, flags: i32, out: ?[*]t.Fixed) callconv(.c) t.Err {
    const o = out orelse return t.err_invalid_argument;
    const f = faceOf(r) orelse return t.err_invalid_face;
    for (0..count) |i| o[i] = advance(f, start + @as(c_uint, @intCast(i)), flags) catch |e| return errCode(e);
    return 0;
}

fn errCode(e: anyerror) t.Err {
    return switch (e) {
        error.OutOfMemory => t.err_out_of_memory,
        error.InvalidArgument => t.err_invalid_argument,
        else => t.err_invalid_outline,
    };
}

// NAMES

pub fn FT_Get_Postscript_Name(r: ?*t.FaceRec) callconv(.c) ?[*:0]const u8 {
    const f = faceOf(r) orelse return null;
    return if (f.psname) |s| s.ptr else null;
}

pub fn FT_Get_Glyph_Name(r: ?*t.FaceRec, gid: c_uint, buf: ?[*]u8, size: c_uint) callconv(.c) t.Err {
    const b = buf orelse return t.err_invalid_argument;
    if (size == 0) return t.err_invalid_argument;
    b[0] = 0;
    const f = faceOf(r) orelse return t.err_invalid_face;
    if (!face.hasNames(f)) return t.err_invalid_argument;
    const n = face.glyphName(f, gid) orelse return t.err_invalid_glyph_index;
    const k = @min(n.len, size - 1);
    @memcpy(b[0..k], n[0..k]);
    b[k] = 0;
    return 0;
}

pub fn FT_Get_Name_Index(r: ?*t.FaceRec, name: ?[*:0]const u8) callconv(.c) c_uint {
    const f = faceOf(r) orelse return 0;
    const want = std.mem.span(name orelse return 0);
    if (!face.hasNames(f)) return 0;
    for (0..f.font.num_glyphs) |g| {
        const n = face.glyphName(f, @intCast(g)) orelse continue;
        if (std.mem.eql(u8, n, want)) return @intCast(g);
    }
    return 0;
}

pub fn FT_Has_PS_Glyph_Names(r: ?*t.FaceRec) callconv(.c) c_int {
    const f = faceOf(r) orelse return 0;
    return @intFromBool(face.hasNames(f));
}

pub fn FT_Get_Sfnt_Name_Count(r: ?*t.FaceRec) callconv(.c) c_uint {
    const f = faceOf(r) orelse return 0;
    return f.font.nameCount();
}

pub fn FT_Get_Sfnt_Name(r: ?*t.FaceRec, idx: c_uint, out: ?*t.SfntName) callconv(.c) t.Err {
    const o = out orelse return t.err_invalid_argument;
    const f = faceOf(r) orelse return t.err_invalid_face;
    const n = f.font.nameAt(idx) orelse return t.err_invalid_argument;
    o.* = .{
        .platform_id = n.platform,
        .encoding_id = n.encoding,
        .language_id = n.language,
        .name_id = n.id,
        .string = n.bytes.ptr,
        .string_len = @intCast(n.bytes.len),
    };
    return 0;
}

pub fn FT_Get_Sfnt_LangTag(_: ?*t.FaceRec, _: c_uint, _: ?*anyopaque) callconv(.c) t.Err {
    return t.err_invalid_argument;
}

// TABLES

pub fn FT_Get_Sfnt_Table(r: ?*t.FaceRec, which: c_uint) callconv(.c) ?*anyopaque {
    const f = faceOf(r) orelse return null;
    return switch (which) {
        0 => &f.font.tt_head,
        1 => &f.font.tt_maxp,
        2 => if (f.font.hasOs2()) &f.os2 else null,
        3 => &f.hhea,
        4 => if (f.font.num_vmetrics != 0) &f.font.tt_vhea else null,
        5 => if (f.font.post.len >= 32) &f.post else null,
        else => null,
    };
}

pub fn FT_Load_Sfnt_Table(r: ?*t.FaceRec, which: c_ulong, offset: c_long, buf: ?[*]u8, len: ?*c_ulong) callconv(.c) t.Err {
    const f = faceOf(r) orelse return t.err_invalid_face;
    const e: sfnt.Entry = if (which == 0)
        .{ .tag = 0, .off = 0, .len = @intCast(@min(f.font.src.size, std.math.maxInt(u32))) }
    else
        f.font.entry(@truncate(which)) orelse return t.err_table_missing;
    if (len) |l| if (l.* == 0) {
        l.* = e.len;
        return 0;
    };
    const b = buf orelse return t.err_invalid_argument;
    if (offset < 0 or offset > e.len) return t.err_invalid_argument;
    const off: u32 = @intCast(offset);
    const want: usize = if (len) |l| l.* else e.len - off;
    if (want > e.len - off) return t.err_invalid_argument;
    f.font.copy(e.off + off, b[0..want]) catch return t.err_invalid_table;
    return 0;
}

pub fn FT_Sfnt_Table_Info(r: ?*t.FaceRec, idx: c_uint, which: ?*c_ulong, len: ?*c_ulong) callconv(.c) t.Err {
    const f = faceOf(r) orelse return t.err_invalid_face;
    const l = len orelse return t.err_invalid_argument;
    const w = which orelse {
        l.* = f.font.num_tables;
        return 0;
    };
    const e = f.font.entryAt(idx) orelse return t.err_table_missing;
    w.* = e.tag;
    l.* = e.len;
    return 0;
}

pub fn FT_Get_FSType_Flags(r: ?*t.FaceRec) callconv(.c) c_ushort {
    const f = faceOf(r) orelse return 0;
    return if (f.font.hasOs2()) f.font.tt_os2.fsType else 0;
}

pub fn FT_Get_Gasp(r: ?*t.FaceRec, ppem: c_uint) callconv(.c) c_int {
    const f = faceOf(r) orelse return -1;
    return f.font.gaspFlags(ppem);
}

pub fn FT_Get_Font_Format(r: ?*t.FaceRec) callconv(.c) ?[*:0]const u8 {
    const f = faceOf(r) orelse return null;
    return if (f.font.kind == .truetype) "TrueType" else "CFF";
}

pub fn FT_Get_X11_Font_Format(r: ?*t.FaceRec) callconv(.c) ?[*:0]const u8 {
    return FT_Get_Font_Format(r);
}

pub fn FT_Get_SubGlyph_Info(sr: ?*t.GlyphSlotRec, idx: c_uint, index: ?*c_int, flags: ?*c_uint, arg1: ?*c_int, arg2: ?*c_int, m: ?*t.Matrix) callconv(.c) t.Err {
    const s = sr orelse return t.err_invalid_argument;
    if (s.format != t.format_composite or idx >= s.num_subglyphs) return t.err_invalid_argument;
    const subs: [*]const @import("glyf.zig").Sub = @ptrCast(@alignCast(s.subglyphs.?));
    const c = subs[idx];
    if (index) |p| p.* = c.index;
    if (flags) |p| p.* = c.flags;
    if (arg1) |p| p.* = c.arg1;
    if (arg2) |p| p.* = c.arg2;
    if (m) |p| p.* = .{ .xx = c.m[0], .xy = c.m[1], .yx = c.m[2], .yy = c.m[3] };
    return 0;
}

pub fn FT_Face_CheckTrueTypePatents(_: ?*t.FaceRec) callconv(.c) u8 {
    return 0;
}

pub fn FT_Face_SetUnpatentedHinting(_: ?*t.FaceRec, _: u8) callconv(.c) u8 {
    return 0;
}

// VARIATIONS

pub fn FT_Get_MM_Var(r: ?*t.FaceRec, out: ?*?*t.MMVar) callconv(.c) t.Err {
    const o = out orelse return t.err_invalid_argument;
    const f = faceOf(r) orelse return t.err_invalid_face;
    const v = &f.vars;
    const na: usize = v.axis_count;
    if (na == 0) return t.err_invalid_argument;
    const ni: usize = v.instance_count;
    const size = @sizeOf(t.MMVar) + na * @sizeOf(t.VarAxis) + ni * @sizeOf(t.VarNamedStyle) +
        na * @sizeOf(c_uint) + ni * na * @sizeOf(t.Fixed) + na * 8 + 16;
    const block = mem.alloc(f.lib.memory, u8, size) orelse return t.err_out_of_memory;
    var at = std.mem.alignForward(usize, @sizeOf(t.MMVar), @alignOf(t.VarAxis));
    const mm: *t.MMVar = @ptrCast(@alignCast(block.ptr));
    const axes: [*]t.VarAxis = @ptrCast(@alignCast(block.ptr + at));
    at += na * @sizeOf(t.VarAxis);
    const styles: [*]t.VarNamedStyle = @ptrCast(@alignCast(block.ptr + at));
    at += ni * @sizeOf(t.VarNamedStyle);
    const flags: [*]c_uint = @ptrCast(@alignCast(block.ptr + at));
    at = std.mem.alignForward(usize, at + na * @sizeOf(c_uint), @alignOf(t.Fixed));
    const coords: [*]t.Fixed = @ptrCast(@alignCast(block.ptr + at));
    at += ni * na * @sizeOf(t.Fixed);
    const names = block.ptr + at;
    mm.* = .{ .num_axis = @intCast(na), .num_designs = 0, .num_namedstyles = @intCast(ni), .axis = axes, .namedstyle = styles };
    for (0..na) |i| {
        const a = v.axis(i);
        const nm = names + 8 * i;
        inline for (0..4) |k| nm[k] = @truncate(a.tag >> (24 - 8 * k));
        nm[4] = 0;
        axes[i] = .{ .name = @ptrCast(nm), .minimum = a.min, .def = a.def, .maximum = a.max, .tag = a.tag, .strid = a.name_id };
        flags[i] = a.flags;
    }
    for (0..ni) |i| {
        for (0..na) |k| coords[i * na + k] = v.instanceCoord(i, k);
        styles[i] = .{ .coords = coords + i * na, .strid = v.instanceName(i), .psid = v.instancePsName(i) };
    }
    o.* = mm;
    return 0;
}

pub fn FT_Done_MM_Var(l: ?*anyopaque, mm: ?*t.MMVar) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    if (mm) |p| x.memory.free(x.memory, p);
    return 0;
}

pub fn FT_Get_Var_Axis_Flags(mm: ?*t.MMVar, idx: c_uint, out: ?*c_uint) callconv(.c) t.Err {
    const m = mm orelse return t.err_invalid_argument;
    const o = out orelse return t.err_invalid_argument;
    if (idx >= m.num_axis) return t.err_invalid_argument;
    const flags: [*]c_uint = @ptrCast(@alignCast(m.namedstyle + m.num_namedstyles));
    o.* = flags[idx];
    return 0;
}

fn varFace(r: ?*t.FaceRec) ?*Face {
    const f = faceOf(r) orelse return null;
    return if (f.vars.axis_count == 0) null else f;
}

pub fn FT_Set_Var_Design_Coordinates(r: ?*t.FaceRec, n: c_uint, c: ?[*]const t.Fixed) callconv(.c) t.Err {
    const f = varFace(r) orelse return t.err_invalid_argument;
    if (n != 0 and c == null) return t.err_invalid_argument;
    for (0..f.vars.axis_count) |i| f.design[i] = if (i < n) @truncate(c.?[i]) else f.vars.axis(i).def;
    face.applyDesign(f);
    return 0;
}

pub fn FT_Get_Var_Design_Coordinates(r: ?*t.FaceRec, n: c_uint, c: ?[*]t.Fixed) callconv(.c) t.Err {
    const f = varFace(r) orelse return t.err_invalid_argument;
    const o = c orelse return t.err_invalid_argument;
    for (0..n) |i| o[i] = if (i < f.vars.axis_count) f.design[i] else 0;
    return 0;
}

pub fn FT_Set_Var_Blend_Coordinates(r: ?*t.FaceRec, n: c_uint, c: ?[*]const t.Fixed) callconv(.c) t.Err {
    const f = varFace(r) orelse return t.err_invalid_argument;
    if (n != 0 and c == null) return t.err_invalid_argument;
    const na = f.vars.axis_count;
    var any = false;
    for (0..na) |i| {
        const v: i64 = if (i < n) std.math.clamp(c.?[i], -0x10000, 0x10000) else 0;
        f.coords[i] = @intCast((v + 2) >> 2);
        if (f.coords[i] != 0) any = true;
        const a = f.vars.axis(i);
        f.design[i] = a.def + @as(i32, @truncate(if (v < 0) calc.mulFix(v, a.def - a.min) else calc.mulFix(v, a.max - a.def)));
    }
    f.varied = any;
    f.zones = null;
    if (any) f.rec.face_flags |= t.face_variation else f.rec.face_flags &= ~t.face_variation;
    return 0;
}

pub fn FT_Get_Var_Blend_Coordinates(r: ?*t.FaceRec, n: c_uint, c: ?[*]t.Fixed) callconv(.c) t.Err {
    const f = varFace(r) orelse return t.err_invalid_argument;
    const o = c orelse return t.err_invalid_argument;
    for (0..n) |i| o[i] = if (i < f.vars.axis_count) @as(t.Fixed, f.coords[i]) << 2 else 0;
    return 0;
}

pub fn FT_Set_MM_Blend_Coordinates(r: ?*t.FaceRec, n: c_uint, c: ?[*]const t.Fixed) callconv(.c) t.Err {
    return FT_Set_Var_Blend_Coordinates(r, n, c);
}

pub fn FT_Get_MM_Blend_Coordinates(r: ?*t.FaceRec, n: c_uint, c: ?[*]t.Fixed) callconv(.c) t.Err {
    return FT_Get_Var_Blend_Coordinates(r, n, c);
}

pub fn FT_Set_Named_Instance(r: ?*t.FaceRec, idx: c_uint) callconv(.c) t.Err {
    const f = varFace(r) orelse return t.err_invalid_argument;
    if (idx > f.vars.instance_count) return t.err_invalid_argument;
    for (0..f.vars.axis_count) |i| f.design[i] = if (idx == 0) f.vars.axis(i).def else f.vars.instanceCoord(idx - 1, i);
    face.applyDesign(f);
    f.rec.face_index = (f.rec.face_index & 0xFFFF) | (@as(c_long, @intCast(idx & 0x7FFF)) << 16);
    return 0;
}

pub fn FT_Get_Default_Named_Instance(r: ?*t.FaceRec, out: ?*c_uint) callconv(.c) t.Err {
    const f = varFace(r) orelse return t.err_invalid_argument;
    const o = out orelse return t.err_invalid_argument;
    o.* = 0;
    for (0..f.vars.instance_count) |i| {
        var same = true;
        for (0..f.vars.axis_count) |k| {
            if (f.vars.instanceCoord(i, k) != f.vars.axis(k).def) same = false;
        }
        if (same) {
            o.* = @intCast(i + 1);
            break;
        }
    }
    return 0;
}

pub fn FT_Get_Multi_Master(_: ?*t.FaceRec, _: ?*anyopaque) callconv(.c) t.Err {
    return t.err_invalid_argument;
}

pub fn FT_Set_MM_Design_Coordinates(_: ?*t.FaceRec, _: c_uint, _: ?[*]const c_long) callconv(.c) t.Err {
    return t.err_invalid_argument;
}

pub fn FT_Set_MM_WeightVector(_: ?*t.FaceRec, _: c_uint, _: ?[*]const t.Fixed) callconv(.c) t.Err {
    return t.err_invalid_argument;
}

pub fn FT_Get_MM_WeightVector(_: ?*t.FaceRec, _: ?*c_uint, _: ?[*]t.Fixed) callconv(.c) t.Err {
    return t.err_invalid_argument;
}
