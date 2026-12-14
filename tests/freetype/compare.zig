// FREETYPE.ZDL against FreeType built from its sources (linked as C),
// on the same fonts, glyphs, and sizes; prints the differences
//   compare FONT...   (built and run by compare.sh)
const std = @import("std");
const t = @import("ft/types.zig");
const face = @import("ft/face.zig");
const info = @import("ft/info.zig");
const glyph = @import("ft/glyph.zig");
const outline = @import("ft/outline.zig");
const stroke = @import("ft/stroke.zig");
const cache = @import("ft/cache.zig");
const cpal = @import("ft/cpal.zig");
const c = @cImport({
    @cInclude("ft2build.h");
    @cInclude("freetype/freetype.h");
    @cInclude("freetype/ftmm.h");
    @cInclude("freetype/ftadvanc.h");
    @cInclude("freetype/ftoutln.h");
    @cInclude("freetype/ftbbox.h");
    @cInclude("freetype/tttables.h");
    @cInclude("freetype/ftbitmap.h");
    @cInclude("freetype/ftmodapi.h");
    @cInclude("freetype/ftcolor.h");
    @cInclude("freetype/otsvg.h");
});

var live: isize = 0;
var bytes: usize = 0;
var peak: usize = 0;

pub const sys = struct {
    pub fn alloc(n: usize) ?[*]u8 {
        live += 1;
        const p: [*]u8 = @ptrCast(std.c.malloc(n + 16) orelse return null);
        @as(*usize, @ptrCast(@alignCast(p))).* = n;
        bytes += n;
        peak = @max(peak, bytes);
        return p + 16;
    }

    pub fn free(p: [*]u8) void {
        live -= 1;
        const b = p - 16;
        bytes -= @as(*usize, @ptrCast(@alignCast(b))).*;
        std.c.free(b);
    }

    pub const File = struct {
        f: std.fs.File,

        pub fn size(self: *File) !u64 {
            return (try self.f.stat()).size;
        }

        pub fn readAt(self: *File, off: u64, buf: []u8) bool {
            const n = self.f.preadAll(buf, off) catch return false;
            return n == buf.len;
        }

        pub fn close(self: *File) void {
            self.f.close();
        }
    };

    pub fn openFile(path: []const u8) !File {
        return .{ .f = try std.fs.cwd().openFile(path, .{}) };
    }
};

const Stats = struct {
    glyphs: u32 = 0,
    index_diff: u32 = 0,
    adv_diff: u32 = 0,
    linear_diff: u32 = 0,
    metric_diff: u32 = 0,
    point_diff: u32 = 0,
    max_point: u64 = 0,
    box_diff: u32 = 0,
    pix_total: u64 = 0,
    pix_diff: u64 = 0,
    pix_max: u32 = 0,
    hinted_adv_diff: u32 = 0,
};

fn check(e: c_int, what: []const u8) void {
    if (e != 0) std.debug.print("  {s}: error {d}\n", .{ what, e });
}

fn compareFace(rf: c.FT_Face, mf: *t.FaceRec, px: u32, st: *Stats, show: bool) void {
    check(c.FT_Set_Pixel_Sizes(rf, 0, px), "ref size");
    check(face.FT_Set_Pixel_Sizes(mf, 0, px), "my size");
    const rm = rf.*.size.*.metrics;
    const mm = mf.size.?.metrics;
    if (rm.x_scale != mm.x_scale or rm.ascender != mm.ascender or rm.descender != mm.descender or rm.height != mm.height)
        std.debug.print("  size {d}: ref scale {d} asc {d} desc {d} h {d}; mine {d} {d} {d} {d}\n", .{ px, rm.x_scale, rm.ascender, rm.descender, rm.height, mm.x_scale, mm.ascender, mm.descender, mm.height });
    const chars = " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~";
    const extra = [_]u21{ 0xC4, 0xE9, 0xF1, 0xDF, 0x2014, 0x20AC, 0x2026, 0x201C, 0x0416, 0x03A9, 0xFB01, 0x2192 };
    var cps: [chars.len + extra.len]u21 = undefined;
    for (chars, 0..) |ch, i| cps[i] = ch;
    for (extra, 0..) |e, i| cps[chars.len + i] = e;
    for (cps) |cp| {
        const ri = c.FT_Get_Char_Index(rf, cp);
        const mi = face.FT_Get_Char_Index(mf, cp);
        st.glyphs += 1;
        if (ri != mi) {
            st.index_diff += 1;
            continue;
        }
        if (ri == 0) continue;
        // unhinted outlines and metrics:
        const fl = c.FT_LOAD_NO_HINTING;
        check(c.FT_Load_Glyph(rf, ri, fl), "ref load");
        check(face.FT_Load_Glyph(mf, mi, fl), "my load");
        const rs = rf.*.glyph.*;
        const ms = mf.glyph.?.*;
        if (rs.advance.x != ms.advance.x) st.adv_diff += 1;
        if (@abs(rs.linearHoriAdvance - ms.linearHoriAdvance) > 1) {
            st.linear_diff += 1;
            if (show) std.debug.print("  U+{X} linear ref {d} mine {d}\n", .{ cp, rs.linearHoriAdvance, ms.linearHoriAdvance });
        }
        if (rs.metrics.width != ms.metrics.width or rs.metrics.height != ms.metrics.height or rs.metrics.horiBearingX != ms.metrics.horiBearingX or rs.metrics.horiBearingY != ms.metrics.horiBearingY) {
            st.metric_diff += 1;
            if (show) std.debug.print("  U+{X} metrics ref {d} {d} {d} {d} mine {d} {d} {d} {d}\n", .{ cp, rs.metrics.horiBearingX, rs.metrics.horiBearingY, rs.metrics.width, rs.metrics.height, ms.metrics.horiBearingX, ms.metrics.horiBearingY, ms.metrics.width, ms.metrics.height });
        }
        if (rs.outline.n_points != ms.outline.n_points or rs.outline.n_contours != ms.outline.n_contours) {
            st.point_diff += 1;
            if (show) std.debug.print("  U+{X} points ref {d}/{d} mine {d}/{d}\n", .{ cp, rs.outline.n_points, rs.outline.n_contours, ms.outline.n_points, ms.outline.n_contours });
        } else {
            for (0..rs.outline.n_points) |i| {
                const d = @max(@abs(rs.outline.points[i].x - ms.outline.points.?[i].x), @abs(rs.outline.points[i].y - ms.outline.points.?[i].y));
                st.max_point = @max(st.max_point, d);
                if (d > 1) {
                    st.point_diff += 1;
                    if (show) std.debug.print("  U+{X} pt {d}: ref {d},{d} mine {d},{d}\n", .{ cp, i, rs.outline.points[i].x, rs.outline.points[i].y, ms.outline.points.?[i].x, ms.outline.points.?[i].y });
                    break;
                }
            }
        }
        var rb: c.FT_BBox = undefined;
        var mb: t.BBox = undefined;
        _ = c.FT_Outline_Get_BBox(&rf.*.glyph.*.outline, &rb);
        _ = outline.FT_Outline_Get_BBox(&mf.glyph.?.outline, &mb);
        if (@abs(rb.xMin - mb.xMin) > 1 or @abs(rb.yMin - mb.yMin) > 1 or @abs(rb.xMax - mb.xMax) > 1 or @abs(rb.yMax - mb.yMax) > 1) st.box_diff += 1;
        // drawn, unhinted:
        check(c.FT_Render_Glyph(rf.*.glyph, c.FT_RENDER_MODE_NORMAL), "ref render");
        check(face.FT_Render_Glyph(mf.glyph, t.render_normal), "my render");
        const rbm = rf.*.glyph.*.bitmap;
        const mbm = mf.glyph.?.bitmap;
        const rl = rf.*.glyph.*.bitmap_left;
        const rt = rf.*.glyph.*.bitmap_top;
        const ml = mf.glyph.?.bitmap_left;
        const mt = mf.glyph.?.bitmap_top;
        // compare on the union box:
        const x0 = @min(rl, ml);
        const y1 = @max(rt, mt);
        const x1 = @max(rl + @as(c_int, @intCast(rbm.width)), ml + @as(c_int, @intCast(mbm.width)));
        const y0 = @min(rt - @as(c_int, @intCast(rbm.rows)), mt - @as(c_int, @intCast(mbm.rows)));
        var y = y1 - 1;
        var worst: u32 = 0;
        while (y >= y0) : (y -= 1) {
            var x = x0;
            while (x < x1) : (x += 1) {
                const a = pix(rbm.buffer, rbm.pitch, rbm.width, rbm.rows, x - rl, rt - 1 - y);
                const b = pix(mbm.buffer, mbm.pitch, mbm.width, mbm.rows, x - ml, mt - 1 - y);
                const d: u32 = @abs(@as(i32, a) - b);
                st.pix_total += 1;
                st.pix_diff += d;
                worst = @max(worst, d);
            }
        }
        st.pix_max = @max(st.pix_max, worst);
        if (show and worst > 64) std.debug.print("  U+{X} at {d}px: max pixel difference {d}\n", .{ cp, px, worst });
        // hinted advances (FreeType hints, this library rounds):
        var ra: c.FT_Fixed = 0;
        var ma: t.Fixed = 0;
        _ = c.FT_Get_Advance(rf, ri, c.FT_LOAD_TARGET_LIGHT, &ra);
        _ = info.FT_Get_Advance(mf, mi, 1 << 16, &ma);
        if (ra != ma) st.hinted_adv_diff += 1;
    }
}

// The embedded bitmaps: available sizes, size metrics of each strike
// (FT_Select_Size and FT_Set_Pixel_Sizes) and every glyph loaded
// with several flags: errors, metrics, bitmaps
fn compareStrikes(rf: c.FT_Face, mf: *t.FaceRec) void {
    const rn = rf.*.num_fixed_sizes;
    const mn = mf.num_fixed_sizes;
    std.debug.print("  fixed sizes {d} / {d}; em {d} / {d}; bbox {d} {d} {d} {d} / {d} {d} {d} {d}\n", .{ mn, rn, mf.units_per_EM, rf.*.units_per_EM, mf.bbox.xMin, mf.bbox.yMin, mf.bbox.xMax, mf.bbox.yMax, rf.*.bbox.xMin, rf.*.bbox.yMin, rf.*.bbox.xMax, rf.*.bbox.yMax });
    if (rn != mn) return;
    const flag_sets = [_]i32{ 0, c.FT_LOAD_RENDER, c.FT_LOAD_COLOR | c.FT_LOAD_RENDER, c.FT_LOAD_VERTICAL_LAYOUT, c.FT_LOAD_BITMAP_METRICS_ONLY, c.FT_LOAD_NO_BITMAP, c.FT_LOAD_SBITS_ONLY, c.FT_LOAD_LINEAR_DESIGN };
    for (0..@intCast(rn)) |i| {
        const ra = rf.*.available_sizes[i];
        const ma = mf.available_sizes.?[i];
        if (ra.height != ma.height or ra.width != ma.width or ra.size != ma.size or ra.x_ppem != ma.x_ppem or ra.y_ppem != ma.y_ppem)
            std.debug.print("  size {d}: ref {d} {d} {d} {d} {d}; mine {d} {d} {d} {d} {d}\n", .{ i, ra.height, ra.width, ra.size, ra.x_ppem, ra.y_ppem, ma.height, ma.width, ma.size, ma.x_ppem, ma.y_ppem });
        for (0..2) |how| {
            var re: c_int = undefined;
            var me: c_int = undefined;
            if (how == 0) {
                re = c.FT_Select_Size(rf, @intCast(i));
                me = face.FT_Select_Size(mf, @intCast(i));
            } else {
                const ppem: c_uint = @intCast((ra.y_ppem + 32) >> 6);
                re = c.FT_Set_Pixel_Sizes(rf, 0, ppem);
                me = face.FT_Set_Pixel_Sizes(mf, 0, ppem);
            }
            const rm = rf.*.size.*.metrics;
            const mm = mf.size.?.metrics;
            if (re != me or rm.x_ppem != mm.x_ppem or rm.y_ppem != mm.y_ppem or rm.x_scale != mm.x_scale or rm.y_scale != mm.y_scale or rm.ascender != mm.ascender or rm.descender != mm.descender or rm.height != mm.height or rm.max_advance != mm.max_advance)
                std.debug.print("  strike {d} ({s}): ref err {d} {d}/{d} {d}/{d} {d} {d} {d} {d}; mine err {d} {d}/{d} {d}/{d} {d} {d} {d} {d}\n", .{ i, if (how == 0) "select" else "pixels", re, rm.x_ppem, rm.y_ppem, rm.x_scale, rm.y_scale, rm.ascender, rm.descender, rm.height, rm.max_advance, me, mm.x_ppem, mm.y_ppem, mm.x_scale, mm.y_scale, mm.ascender, mm.descender, mm.height, mm.max_advance });
        }
        var loads: u32 = 0;
        var diffs: u32 = 0;
        var shown: u32 = 0;
        var errs: [4]u32 = .{ 0, 0, 0, 0 };
        const ng: usize = @intCast(rf.*.num_glyphs);
        const step = @max(1, ng / 400);
        var gi: usize = 0;
        while (gi < ng) : (gi += step) {
            // outlines (no bitmap, or FT_LOAD_NO_BITMAP): errors and
            // formats only, the hinting differs
            const has_bm = c.FT_Load_Glyph(rf, @intCast(gi), c.FT_LOAD_SBITS_ONLY) == 0 and rf.*.glyph.*.format == c.FT_GLYPH_FORMAT_BITMAP;
            for (flag_sets) |fl| {
                loads += 1;
                const re = c.FT_Load_Glyph(rf, @intCast(gi), fl);
                const me = face.FT_Load_Glyph(mf, @intCast(gi), fl);
                if (re != 0) errs[@min(3, @as(usize, if (re == 0x9D) 0 else if (re == 0x07) 1 else if (re == 0x06) 2 else 3))] += 1;
                const rs = rf.*.glyph.*;
                const ms = mf.glyph.?.*;
                var why: []const u8 = "";
                const full = has_bm and fl & c.FT_LOAD_NO_BITMAP == 0;
                if (re != me) why = "error" else if (re == 0 and !full) {
                    if (fl & c.FT_LOAD_RENDER == 0 and rs.format != ms.format) why = "format";
                } else if (re == 0) {
                    const a = rs.metrics;
                    const b = ms.metrics;
                    if (rs.format != ms.format) why = "format" else if (a.width != b.width or a.height != b.height or a.horiBearingX != b.horiBearingX or a.horiBearingY != b.horiBearingY or a.horiAdvance != b.horiAdvance or a.vertBearingX != b.vertBearingX or a.vertBearingY != b.vertBearingY or a.vertAdvance != b.vertAdvance) why = "metrics" else if (rs.advance.x != ms.advance.x or rs.advance.y != ms.advance.y) why = "advance" else if (rs.linearHoriAdvance != ms.linearHoriAdvance or rs.linearVertAdvance != ms.linearVertAdvance) why = "linear" else if (rs.format == c.FT_GLYPH_FORMAT_BITMAP) {
                        if (rs.bitmap_left != ms.bitmap_left or rs.bitmap_top != ms.bitmap_top) why = "position" else if (rs.bitmap.pitch != ms.bitmap.pitch or rs.bitmap.num_grays != ms.bitmap.num_grays or rs.bitmap.rows != ms.bitmap.rows or rs.bitmap.width != ms.bitmap.width or rs.bitmap.pixel_mode != ms.bitmap.pixel_mode) why = "layout" else if (!exactBitmap(rs.bitmap, ms.bitmap)) why = "bitmap";
                    }
                }
                if (why.len != 0) {
                    diffs += 1;
                    if (shown < 6) {
                        shown += 1;
                        std.debug.print("    glyph {d} flags {x}: {s}; ref err {d} fmt {x} mode {d} {d}x{d} at {d},{d} adv {d} lin {d}/{d} m {d} {d} {d} {d}; mine err {d} fmt {x} mode {d} {d}x{d} at {d},{d} adv {d} lin {d}/{d} m {d} {d} {d} {d}\n", .{ gi, fl, why, re, rs.format, rs.bitmap.pixel_mode, rs.bitmap.width, rs.bitmap.rows, rs.bitmap_left, rs.bitmap_top, rs.advance.x, rs.linearHoriAdvance, rs.linearVertAdvance, rs.metrics.horiBearingX, rs.metrics.horiBearingY, rs.metrics.vertBearingY, rs.metrics.vertAdvance, me, ms.format, ms.bitmap.pixel_mode, ms.bitmap.width, ms.bitmap.rows, ms.bitmap_left, ms.bitmap_top, ms.advance.x, ms.linearHoriAdvance, ms.linearVertAdvance, ms.metrics.horiBearingX, ms.metrics.horiBearingY, ms.metrics.vertBearingY, ms.metrics.vertAdvance });
                    }
                }
            }
        }
        std.debug.print("  strike {d} ({d}px): {d} loads, {d} differ; ref errors: missing {d}, unimplemented {d}, argument {d}, other {d}\n", .{ i, (ra.y_ppem + 32) >> 6, loads, diffs, errs[0], errs[1], errs[2], errs[3] });
    }
}

// SVG: the same test hooks on both (the preset sizes a bitmap from
// the document, the render writes its length into it), then glyphs
// loaded with FT_LOAD_COLOR: documents, metrics, advances, bitmaps
var svg_calls: [2][4]u32 = .{ .{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 } };
fn svgHooks(comptime k: usize) type {
    return struct {
        fn init(st: [*c]?*anyopaque) callconv(.c) c_int {
            st.* = null;
            svg_calls[k][0] += 1;
            return 0;
        }
        fn free(_: [*c]?*anyopaque) callconv(.c) void {
            svg_calls[k][1] += 1;
        }
        fn render(sp: *anyopaque, _: [*c]?*anyopaque) callconv(.c) c_int {
            const slot: *c.FT_GlyphSlotRec = @ptrCast(@alignCast(sp));
            svg_calls[k][2] += 1;
            const doc: *c.FT_SVG_DocumentRec = @ptrCast(@alignCast(slot.*.other));
            if (slot.*.bitmap.buffer) |b| b[0] = @truncate(doc.svg_document_length);
            slot.*.format = c.FT_GLYPH_FORMAT_BITMAP;
            return 0;
        }
        fn preset(sp: *anyopaque, _: c.FT_Bool, _: [*c]?*anyopaque) callconv(.c) c_int {
            const slot: *c.FT_GlyphSlotRec = @ptrCast(@alignCast(sp));
            svg_calls[k][3] += 1;
            const doc: *c.FT_SVG_DocumentRec = @ptrCast(@alignCast(slot.*.other));
            slot.*.bitmap.rows = 1 + @as(c_uint, @intCast(doc.svg_document_length % 7));
            slot.*.bitmap.width = 3;
            slot.*.bitmap.pitch = 12;
            slot.*.bitmap.pixel_mode = c.FT_PIXEL_MODE_BGRA;
            slot.*.bitmap_left = @intCast(doc.end_glyph_id - doc.start_glyph_id);
            slot.*.bitmap_top = @intCast(doc.metrics.x_ppem);
            return 0;
        }
    };
}

fn svgTest(rl: c.FT_Library, ml: *anyopaque, rf: c.FT_Face, mf: *t.FaceRec) void {
    const H0 = svgHooks(0);
    const H1 = svgHooks(1);
    var rh: c.SVG_RendererHooks = .{ .init_svg = @ptrCast(&H0.init), .free_svg = @ptrCast(&H0.free), .render_svg = @ptrCast(&H0.render), .preset_slot = @ptrCast(&H0.preset) };
    var mh: c.SVG_RendererHooks = .{ .init_svg = @ptrCast(&H1.init), .free_svg = @ptrCast(&H1.free), .render_svg = @ptrCast(&H1.render), .preset_slot = @ptrCast(&H1.preset) };
    check(c.FT_Property_Set(rl, "ot-svg", "svg-hooks", &rh), "ref hooks");
    check(face.FT_Property_Set(ml, "ot-svg", "svg-hooks", &mh), "my hooks");
    _ = c.FT_Set_Pixel_Sizes(rf, 0, 40);
    _ = face.FT_Set_Pixel_Sizes(mf, 0, 40);
    var diffs: u32 = 0;
    var docs: u32 = 0;
    const flag_sets = [_]i32{ c.FT_LOAD_COLOR, c.FT_LOAD_COLOR | c.FT_LOAD_RENDER, c.FT_LOAD_COLOR | c.FT_LOAD_NO_SVG, c.FT_LOAD_COLOR | c.FT_LOAD_RENDER | c.FT_LOAD_TARGET_LIGHT, c.FT_LOAD_COLOR | c.FT_LOAD_VERTICAL_LAYOUT };
    const ng: usize = @intCast(rf.*.num_glyphs);
    var gi: usize = 0;
    var reasons = std.StringHashMap(u32).init(std.heap.page_allocator);
    while (gi < ng) : (gi += @max(1, ng / 300)) {
        const is_svg = c.FT_Load_Glyph(rf, @intCast(gi), c.FT_LOAD_COLOR) == 0 and rf.*.glyph.*.format == c.FT_GLYPH_FORMAT_SVG;
        const mine_svg = face.FT_Load_Glyph(mf, @intCast(gi), c.FT_LOAD_COLOR) == 0 and mf.glyph.?.format == t.format_svg;
        if (is_svg != mine_svg) {
            diffs += 1;
            std.debug.print("    svg glyph {d}: SVG in ref {} mine {}\n", .{ gi, is_svg, mine_svg });
        }
        if (!is_svg) continue;
        for (flag_sets) |fl| {
            const re = c.FT_Load_Glyph(rf, @intCast(gi), fl);
            const me = face.FT_Load_Glyph(mf, @intCast(gi), fl);
            const rs = rf.*.glyph.*;
            const ms = mf.glyph.?.*;
            var why: []const u8 = "";
            if (re != me) why = "error" else if (re == 0 and rs.format != ms.format) why = "format" else if (re == 0 and (rs.format == c.FT_GLYPH_FORMAT_SVG or rs.format == c.FT_GLYPH_FORMAT_BITMAP) and fl & c.FT_LOAD_NO_SVG == 0) {
                if (rs.metrics.horiAdvance != ms.metrics.horiAdvance or rs.metrics.vertAdvance != ms.metrics.vertAdvance or rs.advance.x != ms.advance.x or rs.advance.y != ms.advance.y) why = "advance" else if (rs.linearHoriAdvance != ms.linearHoriAdvance or rs.linearVertAdvance != ms.linearVertAdvance) why = "linear" else if (rs.bitmap.rows != ms.bitmap.rows or rs.bitmap_left != ms.bitmap_left or rs.bitmap_top != ms.bitmap_top) why = "preset" else if (rs.format == c.FT_GLYPH_FORMAT_SVG) {
                    docs += 1;
                    const a: *c.FT_SVG_DocumentRec = @ptrCast(@alignCast(rs.other));
                    const b: *t.SvgDocument = @ptrCast(@alignCast(ms.other));
                    if (a.svg_document_length != b.svg_document_length or !std.mem.eql(u8, a.svg_document[0..a.svg_document_length], b.svg_document.?[0..b.svg_document_length]) or a.start_glyph_id != b.start_glyph_id or a.end_glyph_id != b.end_glyph_id or a.units_per_EM != b.units_per_EM or a.metrics.x_scale != b.metrics.x_scale) why = "document";
                } else if (rs.bitmap.buffer != null and ms.bitmap.buffer != null and rs.bitmap.buffer[0] != ms.bitmap.buffer.?[0]) why = "render";
            }
            if (why.len != 0) {
                diffs += 1;
                const e = reasons.getOrPut(why) catch unreachable;
                e.value_ptr.* = if (e.found_existing) e.value_ptr.* + 1 else 1;
                if (diffs <= 6) std.debug.print("    svg glyph {d} flags {x}: {s}; ref err {d} fmt {x}; mine err {d} fmt {x}\n", .{ gi, fl, why, re, rs.format, me, ms.format });
            }
        }
    }
    std.debug.print("  svg: {d} documents compared, {d} differ; hook calls ref {any} mine {any}\n", .{ docs, diffs, svg_calls[0], svg_calls[1] });
    var it = reasons.iterator();
    while (it.next()) |e| std.debug.print("    {s}: {d}\n", .{ e.key_ptr.*, e.value_ptr.* });
}

fn pix(buf: [*c]u8, pitch: c_int, w: c_uint, h: c_uint, x: c_int, y: c_int) u8 {
    if (x < 0 or y < 0 or x >= w or y >= h or buf == null) return 0;
    return buf[@intCast(y * pitch + x)];
}

pub fn main() !void {
    var gpa_state = std.heap.DebugAllocator(.{}){};
    const gpa = gpa_state.allocator();
    const args = try std.process.argsAlloc(gpa);
    defer std.process.argsFree(gpa, args);

    var rl: c.FT_Library = null;
    _ = c.FT_Init_FreeType(&rl);
    var ml: ?*anyopaque = null;
    _ = face.FT_Init_FreeType(&ml);
    const show = std.posix.getenv("SHOW") != null;

    // MINE=REFERENCE: this library opens one file, FreeType another
    for (args[1..]) |arg| {
        std.debug.print("{s}\n", .{arg});
        const eq = std.mem.indexOfScalar(u8, arg, '=');
        const path: [:0]const u8 = if (eq) |i| gpa.dupeZ(u8, arg[0..i]) catch return else arg;
        const ref_path: [:0]const u8 = if (eq) |i| arg[i + 1 ..] else arg;
        var rf: c.FT_Face = null;
        var mfo: ?*t.FaceRec = null;
        check(c.FT_New_Face(rl, ref_path.ptr, 0, &rf), "ref open");
        check(face.FT_New_Face(ml, path.ptr, 0, &mfo), "my open");
        const mf = mfo orelse continue;
        std.debug.print("  {s} / {s}; ref {s} / {s}; flags {x} / {x}; glyphs {d} / {d}\n", .{ mf.family_name.?, mf.style_name.?, rf.*.family_name, rf.*.style_name, mf.face_flags, rf.*.face_flags, mf.num_glyphs, rf.*.num_glyphs });
        if (mf.ascender != rf.*.ascender or mf.descender != rf.*.descender or mf.height != rf.*.height or mf.underline_position != rf.*.underline_position)
            std.debug.print("  face metrics differ: {d} {d} {d} {d} / {d} {d} {d} {d}\n", .{ mf.ascender, mf.descender, mf.height, mf.underline_position, rf.*.ascender, rf.*.descender, rf.*.height, rf.*.underline_position });
        if (mf.num_charmaps != rf.*.num_charmaps) std.debug.print("  charmaps {d} / {d}\n", .{ mf.num_charmaps, rf.*.num_charmaps });
        for (0..@intCast(@min(mf.num_charmaps, rf.*.num_charmaps))) |i| {
            const a = rf.*.charmaps[i].*;
            const b = mf.charmaps.?[i].*;
            const fa = c.FT_Get_CMap_Format(rf.*.charmaps[i]);
            const fb = info.FT_Get_CMap_Format(mf.charmaps.?[i]);
            var codes_differ: u32 = 0;
            _ = c.FT_Set_Charmap(rf, rf.*.charmaps[i]);
            _ = info.FT_Set_Charmap(mf, mf.charmaps.?[i]);
            for (0..256) |code| {
                if (c.FT_Get_Char_Index(rf, code) != face.FT_Get_Char_Index(mf, code)) codes_differ += 1;
            }
            if (a.encoding != b.encoding or a.platform_id != b.platform_id or a.encoding_id != b.encoding_id or fa != fb or codes_differ != 0)
                std.debug.print("  charmap {d}: ref {x} {d}/{d} format {d}; mine {x} {d}/{d} format {d}; codes 0-255 differ {d}\n", .{ i, a.encoding, a.platform_id, a.encoding_id, fa, b.encoding, b.platform_id, b.encoding_id, fb, codes_differ });
        }
        _ = c.FT_Select_Charmap(rf, c.FT_ENCODING_UNICODE);
        _ = info.FT_Select_Charmap(mf, t.enc_unicode);
        const ps_m = info.FT_Get_Postscript_Name(mf);
        const ps_r = c.FT_Get_Postscript_Name(rf);
        if (ps_m != null and ps_r != null and !std.mem.eql(u8, std.mem.span(ps_m.?), std.mem.span(ps_r))) std.debug.print("  postscript {s} / {s}\n", .{ ps_m.?, ps_r });
        // first and next characters:
        var rg: c.FT_UInt = 0;
        var mg: c_uint = 0;
        var rc = c.FT_Get_First_Char(rf, &rg);
        var mc = info.FT_Get_First_Char(mf, &mg);
        var n: u32 = 0;
        var cdiff: u32 = 0;
        while (rg != 0 and n < 100000) : (n += 1) {
            if (rc != mc or rg != mg) cdiff += 1;
            rc = c.FT_Get_Next_Char(rf, rc, &rg);
            mc = info.FT_Get_Next_Char(mf, mc, &mg);
        }
        std.debug.print("  {d} characters, {d} differ\n", .{ n, cdiff });
        var ndiff: u32 = 0;
        var idiff: u32 = 0;
        for (0..@intCast(rf.*.num_glyphs)) |gi| {
            var rn: [64]u8 = undefined;
            var mn: [64]u8 = undefined;
            const re = c.FT_Get_Glyph_Name(rf, @intCast(gi), &rn, 64);
            const me = info.FT_Get_Glyph_Name(mf, @intCast(gi), &mn, 64);
            const a = std.mem.sliceTo(&rn, 0);
            if ((re == 0) != (me == 0) or !std.mem.eql(u8, a, std.mem.sliceTo(&mn, 0))) ndiff += 1;
            if (gi % 97 == 0 and re == 0 and a.len != 0 and c.FT_Get_Name_Index(rf, &rn) != info.FT_Get_Name_Index(mf, @ptrCast(&rn))) idiff += 1;
        }
        std.debug.print("  glyph names: {d} differ, name lookups {d} differ\n", .{ ndiff, idiff });

        var designs = [_][3]c_long{ .{ 0, 0, 0 }, .{ 700 << 16, 0, 0 }, .{ 300 << 16, 32 << 16, 0 } };
        const is_var = mf.face_flags & t.face_multiple_masters != 0;
        for (&designs, 0..) |*d, k| {
            if (k > 0 and !is_var) break;
            if (is_var) {
                var mmv: ?*t.MMVar = null;
                check(info.FT_Get_MM_Var(mf, &mmv), "mm var");
                const v = mmv.?;
                var coords: [16]c_long = undefined;
                for (0..v.num_axis) |i| {
                    const a = v.axis[i];
                    coords[i] = a.def;
                    if (k > 0 and a.tag == t.tag("wght")) coords[i] = std.math.clamp(d[0], a.minimum, a.maximum);
                    if (k > 0 and a.tag == t.tag("opsz") and d[1] != 0) coords[i] = std.math.clamp(d[1], a.minimum, a.maximum);
                }
                if (k == 0) std.debug.print("  {d} axes, {d} instances\n", .{ v.num_axis, v.num_namedstyles });
                check(c.FT_Set_Var_Design_Coordinates(rf, v.num_axis, &coords), "ref var");
                check(info.FT_Set_Var_Design_Coordinates(mf, v.num_axis, &coords), "my var");
                var rb: [16]c.FT_Fixed = undefined;
                var mb: [16]t.Fixed = undefined;
                _ = c.FT_Get_Var_Blend_Coordinates(rf, v.num_axis, &rb);
                _ = info.FT_Get_Var_Blend_Coordinates(mf, v.num_axis, &mb);
                for (0..v.num_axis) |i| {
                    if (@abs(rb[i] - mb[i]) > 4) std.debug.print("  blend axis {d}: ref {d} mine {d}\n", .{ i, rb[i], mb[i] });
                }
                _ = info.FT_Done_MM_Var(ml, v);
            }
            for ([_]u32{ 11, 16, 22, 48 }) |px| {
                var st: Stats = .{};
                compareFace(rf, mf, px, &st, show);
                const mean = @as(f64, @floatFromInt(st.pix_diff)) / @as(f64, @floatFromInt(@max(st.pix_total, 1)));
                std.debug.print("  var {d} {d}px: {d} glyphs; index {d}, advance {d}, linear {d}, metrics {d}, points {d} (max {d}), bbox {d}, light advance {d}; pixels mean {d:.3} max {d}\n", .{ k, px, st.glyphs, st.index_diff, st.adv_diff, st.linear_diff, st.metric_diff, st.point_diff, st.max_point, st.box_diff, st.hinted_adv_diff, mean, st.pix_max });
            }
        }
        compareStrikes(rf, mf);
        if (std.posix.getenv("SVG") != null and rf.*.face_flags & c.FT_FACE_FLAG_SVG != 0) svgTest(rl, ml.?, rf, mf);
        if (std.posix.getenv("DUMP")) |chars| dump(rf, mf, chars);
        if (std.posix.getenv("COLOR")) |list| colorDump(mf, list);
        if (std.posix.getenv("DUMPCP")) |hex| {
            const cp = std.fmt.parseInt(u32, hex, 16) catch 0;
            _ = face.FT_Set_Pixel_Sizes(mf, 0, 24);
            check(face.FT_Load_Char(mf, cp, t.load_render), "load");
            show2("this", mf.glyph.?.bitmap, mf.glyph.?.bitmap_left, mf.glyph.?.bitmap_top);
        }
        if (std.posix.getenv("LINE")) |text| {
            const px: u32 = if (std.posix.getenv("PX")) |v| std.fmt.parseInt(u32, v, 10) catch 13 else 13;
            const fl: i32 = if (std.posix.getenv("MONO") != null) @intCast(c.FT_LOAD_TARGET_MONO) else @intCast(c.FT_LOAD_TARGET_LIGHT);
            line(rf, mf, text, px, fl);
        }
        _ = c.FT_Done_Face(rf);
        _ = face.FT_Done_Face(mf);
        if (eq != null) gpa.free(path);
    }
    if (args.len > 1 and std.mem.indexOfScalar(u8, args[1], '=') == null) cacheTest(ml.?, args[1]);
    if (std.posix.getenv("EXTRA") != null) for (args[1..]) |p| extras(rl, ml.?, p);
    _ = c.FT_Done_FreeType(rl);
    _ = face.FT_Done_FreeType(ml);
    std.debug.print("blocks not freed: {d}; peak {d} KB\n", .{ live, peak / 1024 });
}

fn show2(label: []const u8, bm: anytype, left: c_int, top: c_int) void {
    std.debug.print("  {s}: {d}x{d} at {d},{d} mode {d}\n", .{ label, bm.width, bm.rows, left, top, bm.pixel_mode });
    const shades = " .:-=+*#%@";
    for (0..bm.rows) |y| {
        std.debug.print("    ", .{});
        for (0..bm.width) |x| {
            const row = bm.buffer.? + y * @as(usize, @intCast(bm.pitch));
            const v: u8 = if (bm.pixel_mode == 1) (if (row[x / 8] >> @intCast(7 - x % 8) & 1 != 0) 255 else 0) else row[x];
            std.debug.print("{c}", .{shades[@as(usize, v) * 9 / 255]});
        }
        std.debug.print("\n", .{});
    }
}

fn dump(rf: c.FT_Face, mf: *t.FaceRec, chars: []const u8) void {
    _ = c.FT_Set_Pixel_Sizes(rf, 0, 16);
    _ = face.FT_Set_Pixel_Sizes(mf, 0, 16);
    for (chars) |ch| {
        for ([_]i32{ @intCast(c.FT_LOAD_TARGET_MONO), c.FT_LOAD_NO_HINTING }) |fl| {
            _ = c.FT_Load_Char(rf, ch, fl | @as(i32, c.FT_LOAD_RENDER));
            _ = face.FT_Load_Char(mf, ch, fl | t.load_render);
            show2("FreeType", rf.*.glyph.*.bitmap, rf.*.glyph.*.bitmap_left, rf.*.glyph.*.bitmap_top);
            show2("this", mf.glyph.?.bitmap, mf.glyph.?.bitmap_left, mf.glyph.?.bitmap_top);
        }
        // stroked, 1 pixel:
        _ = face.FT_Load_Char(mf, ch, 0);
        var g: ?*t.GlyphRec = null;
        _ = glyph.FT_Get_Glyph(mf.glyph, &g);
        var st: ?*stroke.Stroker = null;
        _ = stroke.FT_Stroker_New(mf.glyph.?.library, &st);
        stroke.FT_Stroker_Set(st, 64, 1, 0, 0);
        check(stroke.FT_Glyph_Stroke(&g, st, 1), "stroke");
        check(glyph.FT_Glyph_To_Bitmap(&g, 0, null, 1), "to bitmap");
        const b = glyph.asBitmap(g.?);
        show2("stroked", b.bitmap, b.left, b.top);
        glyph.FT_Done_Glyph(g);
        stroke.FT_Stroker_Done(st);
    }
}

fn requester(id: t.FaceId, lib: *anyopaque, _: ?*anyopaque, out: *?*t.FaceRec) callconv(.c) t.Err {
    return face.FT_New_Face(lib, @ptrCast(id), 0, out);
}

fn cacheTest(lib: *anyopaque, path: [:0]const u8) void {
    var m: ?*cache.Manager = null;
    check(cache.FTC_Manager_New(lib, 1, 1, 0, &requester, null, &m), "manager");
    var cm: ?*cache.Cache = null;
    check(cache.FTC_CMapCache_New(m, &cm), "cmap cache");
    const id: t.FaceId = @constCast(@ptrCast(path.ptr));
    const g = cache.FTC_CMapCache_Lookup(cm, id, -1, 'A');
    var ic: ?*cache.Cache = null;
    check(cache.FTC_ImageCache_New(m, &ic), "image cache");
    var sc: ?*cache.Cache = null;
    check(cache.FTC_SBitCache_New(m, &sc), "sbit cache");
    var sum: u32 = 0;
    for (0..3) |_| {
        for ([_]c_uint{ 12, 16, 24 }) |px| {
            const sl: t.Scaler = .{ .face_id = id, .width = px, .height = px, .pixel = 1, .x_res = 0, .y_res = 0 };
            var gl: ?*t.GlyphRec = null;
            check(cache.FTC_ImageCache_LookupScaler(ic, &sl, @intCast(t.load_render), g, &gl, null), "image lookup");
            sum += glyph.asBitmap(gl.?).bitmap.width;
            const it: t.ImageType = .{ .face_id = id, .width = px, .height = px, .flags = 0 };
            var sb: ?*t.SBitRec = null;
            check(cache.FTC_SBitCache_Lookup(sc, &it, g, &sb, null), "sbit lookup");
            sum += sb.?.width;
        }
    }
    std.debug.print("cache: glyph {d} for 'A', width sum {d}\n", .{ g, sum });
    cache.FTC_Manager_Done(m);
}

const W = 400;
const H = 40;

fn put(canvas: *[H][W]u8, bm: anytype, x0: i32, y0: i32) void {
    if (bm.buffer == null) return;
    const buf: [*]u8 = @ptrCast(bm.buffer);
    for (0..bm.rows) |y| for (0..bm.width) |x| {
        const row = buf + y * @as(usize, @intCast(bm.pitch));
        const v: u8 = if (bm.pixel_mode == 1) (if (row[x / 8] >> @intCast(7 - x % 8) & 1 != 0) 255 else 0) else row[x];
        const cx = x0 + @as(i32, @intCast(x));
        const cy = y0 + @as(i32, @intCast(y));
        if (cx >= 0 and cy >= 0 and cx < W and cy < H) canvas[@intCast(cy)][@intCast(cx)] = @max(canvas[@intCast(cy)][@intCast(cx)], v);
    };
}

fn print(canvas: *[H][W]u8, width: usize) void {
    const shades = " .:-=+*#%@";
    for (canvas) |row| {
        var any = false;
        for (row) |v| any = any or v != 0;
        if (!any) continue;
        std.debug.print("  |", .{});
        for (row[0..width]) |v| std.debug.print("{c}", .{shades[@as(usize, v) * 9 / 255]});
        std.debug.print("|\n", .{});
    }
}

fn line(rf: c.FT_Face, mf: *t.FaceRec, text: []const u8, px: u32, fl: i32) void {
    _ = c.FT_Set_Pixel_Sizes(rf, 0, px);
    _ = face.FT_Set_Pixel_Sizes(mf, 0, px);
    for (0..2) |which| {
        var canvas = std.mem.zeroes([H][W]u8);
        var pen: i32 = 1;
        const base: i32 = @intCast(px + 4);
        for (text) |ch| {
            if (which == 0) {
                _ = c.FT_Load_Char(rf, ch, fl | @as(i32, c.FT_LOAD_RENDER));
                const sl = rf.*.glyph.*;
                put(&canvas, sl.bitmap, pen + sl.bitmap_left, base - sl.bitmap_top);
                pen += @intCast((sl.advance.x + 32) >> 6);
            } else {
                _ = face.FT_Load_Char(mf, ch, fl | t.load_render);
                const sl = mf.glyph.?.*;
                put(&canvas, sl.bitmap, pen + sl.bitmap_left, base - sl.bitmap_top);
                pen += @intCast((sl.advance.x + 32) >> 6);
            }
        }
        std.debug.print("  {s}:\n", .{if (which == 0) "FreeType" else "this"});
        print(&canvas, @intCast(@min(W, pen + 2)));
    }
}

// EXTRAS: streams, bitmaps, subglyphs, variation selectors, SDF

fn streamRead(st: [*c]c.FT_StreamRec, off: c_ulong, buf: [*c]u8, n: c_ulong) callconv(.c) c_ulong {
    const file: *std.fs.File = @ptrCast(@alignCast(st.*.descriptor.pointer));
    if (n == 0) return 0;
    return file.preadAll(buf[0..n], off) catch 0;
}

var stream_closed = false;

fn streamClose(_: [*c]c.FT_StreamRec) callconv(.c) void {
    stream_closed = true;
}

// Byte for byte, the row bytes the width covers
fn exactBitmap(a: anytype, b: anytype) bool {
    const ap: [*]const u8 = @ptrCast(a.buffer orelse return b.buffer == null);
    const bp: [*]const u8 = @ptrCast(b.buffer orelse return false);
    const p: usize = @intCast(@abs(a.pitch));
    return std.mem.eql(u8, ap[0 .. p * a.rows], bp[0 .. p * a.rows]);
}

fn sameBitmap(a: anytype, b: anytype) bool {
    if (a.width != b.width or a.rows != b.rows or a.pixel_mode != b.pixel_mode) return false;
    const ap: [*]const u8 = @ptrCast(a.buffer orelse return b.buffer == null);
    const bp: [*]const u8 = @ptrCast(b.buffer orelse return false);
    const w: usize = switch (a.pixel_mode) {
        1 => (a.width + 7) / 8,
        3 => (a.width + 3) / 4,
        4 => (a.width + 1) / 2,
        7 => a.width * 4,
        else => a.width,
    };
    var worst: u32 = 0;
    for (0..a.rows) |y| for (0..w) |x| {
        worst = @max(worst, @abs(@as(i32, ap[y * @as(usize, @intCast(@abs(a.pitch))) + x]) - bp[y * @as(usize, @intCast(@abs(b.pitch))) + x]));
    };
    return worst <= 1;
}

fn extras(rl: c.FT_Library, ml: *anyopaque, path: [:0]const u8) void {
    std.debug.print("extras: {s}\n", .{path});
    // a stream read on demand:
    var file = std.fs.cwd().openFile(path, .{}) catch return;
    defer file.close();
    var st: t.Stream = .{ .size = @intCast((file.stat() catch return).size), .descriptor = .{ .pointer = &file }, .read = @ptrCast(&streamRead), .close = @ptrCast(&streamClose) };
    const args: t.OpenArgs = .{ .flags = t.open_stream, .memory_base = null, .memory_size = 0, .pathname = null, .stream = &st, .driver = null, .num_params = 0, .params = null };
    var mfo: ?*t.FaceRec = null;
    check(face.FT_Open_Face(ml, &args, 0, &mfo), "stream open");
    const mf = mfo orelse return;
    var rf: c.FT_Face = null;
    check(c.FT_New_Face(rl, path.ptr, 0, &rf), "ref open");
    _ = c.FT_Set_Pixel_Sizes(rf, 0, 20);
    _ = face.FT_Set_Pixel_Sizes(mf, 0, 20);
    var bad_embolden: u32 = 0;
    var bad_convert: u32 = 0;
    var sub_diff: u32 = 0;
    var composites: u32 = 0;
    for ("AgQ\xc4\xe9%") |ch| {
        // emboldened bitmaps of each mode:
        for ([_]i32{ c.FT_LOAD_TARGET_NORMAL, @intCast(c.FT_LOAD_TARGET_MONO), c.FT_LOAD_TARGET_LCD }) |fl| {
            _ = c.FT_Load_Char(rf, ch, fl | @as(i32, c.FT_LOAD_RENDER));
            var rb: c.FT_Bitmap = undefined;
            c.FT_Bitmap_Init(&rb);
            _ = c.FT_Bitmap_Copy(rl, &rf.*.glyph.*.bitmap, &rb);
            var mb: t.Bitmap = .{};
            _ = glyph.FT_Bitmap_Copy(ml, @ptrCast(&rb), &mb);
            _ = c.FT_Bitmap_Embolden(rl, &rb, 128, 64);
            _ = glyph.FT_Bitmap_Embolden(ml, &mb, 128, 64);
            if (rb.width != mb.width or rb.rows != mb.rows or rb.pixel_mode != mb.pixel_mode) bad_embolden += 1;
            var rc: c.FT_Bitmap = undefined;
            c.FT_Bitmap_Init(&rc);
            var mc: t.Bitmap = .{};
            _ = c.FT_Bitmap_Convert(rl, &rf.*.glyph.*.bitmap, &rc, 4);
            _ = glyph.FT_Bitmap_Convert(ml, @ptrCast(&rf.*.glyph.*.bitmap), &mc, 4);
            if (!sameBitmap(rc, mc)) bad_convert += 1;
            _ = c.FT_Bitmap_Done(rl, &rb);
            _ = c.FT_Bitmap_Done(rl, &rc);
            _ = glyph.FT_Bitmap_Done(ml, &mb);
            _ = glyph.FT_Bitmap_Done(ml, &mc);
        }
        // unexpanded composites:
        const gi = c.FT_Get_Char_Index(rf, ch);
        _ = c.FT_Load_Glyph(rf, gi, c.FT_LOAD_NO_RECURSE);
        _ = face.FT_Load_Glyph(mf, gi, t.load_no_recurse);
        if (rf.*.glyph.*.format == c.FT_GLYPH_FORMAT_COMPOSITE) {
            composites += 1;
            if (rf.*.glyph.*.num_subglyphs != mf.glyph.?.num_subglyphs) sub_diff += 1;
            for (0..rf.*.glyph.*.num_subglyphs) |k| {
                var ri: c.FT_Int = 0;
                var rfl: c.FT_UInt = 0;
                var ra1: c.FT_Int = 0;
                var ra2: c.FT_Int = 0;
                var rm: c.FT_Matrix = undefined;
                var mi: c_int = 0;
                var mfl: c_uint = 0;
                var ma1: c_int = 0;
                var ma2: c_int = 0;
                var mm: t.Matrix = undefined;
                _ = c.FT_Get_SubGlyph_Info(rf.*.glyph, @intCast(k), &ri, &rfl, &ra1, &ra2, &rm);
                _ = info.FT_Get_SubGlyph_Info(mf.glyph, @intCast(k), &mi, &mfl, &ma1, &ma2, &mm);
                if (ri != mi or rfl != mfl or ra1 != ma1 or ra2 != ma2 or rm.xx != mm.xx or rm.xy != mm.xy or rm.yx != mm.yx or rm.yy != mm.yy) sub_diff += 1;
            }
        } else if (mf.glyph.?.format == t.format_composite) sub_diff += 1;
    }
    std.debug.print("  stream face {s}; embolden size differences {d}, convert {d}; {d} composites, {d} differ\n", .{ mf.family_name.?, bad_embolden, bad_convert, composites, sub_diff });
    // blend two glyphs into BGRA:
    var rt: c.FT_Bitmap = undefined;
    c.FT_Bitmap_Init(&rt);
    var mt: t.Bitmap = .{};
    var ro: c.FT_Vector = .{ .x = 0, .y = 0 };
    var mo: t.Vector = .{};
    for ("Hg", 0..) |ch, k| {
        _ = c.FT_Load_Char(rf, ch, c.FT_LOAD_RENDER);
        const so: c.FT_Vector = .{ .x = @as(c_long, @intCast(k)) * 640 + rf.*.glyph.*.bitmap_left * 64, .y = rf.*.glyph.*.bitmap_top * 64 };
        const col: c.FT_Color = .{ .blue = 200, .green = 40, .red = 10, .alpha = 180 };
        _ = c.FT_Bitmap_Blend(rl, &rf.*.glyph.*.bitmap, so, &rt, &ro, col);
        _ = glyph.FT_Bitmap_Blend(ml, @ptrCast(&rf.*.glyph.*.bitmap), .{ .x = so.x, .y = so.y }, &mt, &mo, .{ .blue = 200, .green = 40, .red = 10, .alpha = 180 });
    }
    std.debug.print("  blend: {d}x{d} at {d},{d} / {d}x{d} at {d},{d}; same {}\n", .{ rt.width, rt.rows, ro.x, ro.y, mt.width, mt.rows, mo.x, mo.y, sameBitmap(rt, mt) });
    _ = c.FT_Bitmap_Done(rl, &rt);
    _ = glyph.FT_Bitmap_Done(ml, &mt);
    // variation selectors:
    const rs = c.FT_Face_GetVariantSelectors(rf);
    const ms = info.FT_Face_GetVariantSelectors(mf);
    if (rs != null or ms != null) {
        var n: usize = 0;
        var same = rs != null and ms != null;
        if (same) while (rs[n] != 0 or ms.?[n] != 0) : (n += 1) {
            if (rs[n] != ms.?[n]) same = false;
            if (!same) break;
            const rc = c.FT_Face_GetCharsOfVariant(rf, rs[n]);
            const mc = info.FT_Face_GetCharsOfVariant(mf, rs[n]);
            var k: usize = 0;
            while (rc[k] != 0 or mc.?[k] != 0) : (k += 1) if (rc[k] != mc.?[k]) {
                same = false;
                break;
            };
        };
        std.debug.print("  {d} variation selectors, same {}\n", .{ n, same });
    }
    // palettes:
    var rpd: c.FT_Palette_Data = undefined;
    var mpd: t.PaletteData = undefined;
    if (c.FT_Palette_Data_Get(rf, &rpd) == 0 and cpal.FT_Palette_Data_Get(mf, &mpd) == 0 and rpd.num_palettes != 0) {
        var same = rpd.num_palettes == mpd.num_palettes and rpd.num_palette_entries == mpd.num_palette_entries;
        var k: c_ushort = 0;
        while (same and k < rpd.num_palettes) : (k += 1) {
            var rp: [*c]c.FT_Color = null;
            var mp: ?[*]@import("ft/colr.zig").Color = null;
            _ = c.FT_Palette_Select(rf, k, &rp);
            _ = cpal.FT_Palette_Select(mf, k, &mp);
            for (0..rpd.num_palette_entries) |e| {
                if (rp[e].red != mp.?[e].red or rp[e].alpha != mp.?[e].alpha or rp[e].blue != mp.?[e].blue) same = false;
            }
            if (rpd.palette_flags != null and (mpd.palette_flags == null or rpd.palette_flags[k] != mpd.palette_flags.?[k])) same = false;
        }
        std.debug.print("  {d} palettes of {d} colors, same {}\n", .{ rpd.num_palettes, rpd.num_palette_entries, same });
    }
    // SDF:
    if (c.FT_Load_Char(rf, 'g', c.FT_LOAD_NO_HINTING) == 0 and c.FT_Render_Glyph(rf.*.glyph, c.FT_RENDER_MODE_SDF) == 0) {
        _ = face.FT_Load_Char(mf, 'g', t.load_no_hinting);
        check(face.FT_Render_Glyph(mf.glyph, t.render_sdf), "sdf");
        const a = rf.*.glyph.*.bitmap;
        const b = mf.glyph.?.bitmap;
        var diff: u64 = 0;
        var worst: u32 = 0;
        const w = @min(a.width, b.width);
        const h = @min(a.rows, b.rows);
        for (0..h) |y| for (0..w) |x| {
            const d: u32 = @abs(@as(i32, a.buffer[y * @as(usize, @intCast(a.pitch)) + x]) - b.buffer.?[y * @as(usize, @intCast(b.pitch)) + x]);
            diff += d;
            worst = @max(worst, d);
        };
        std.debug.print("  sdf: {d}x{d} at {d},{d} / {d}x{d} at {d},{d}; mean {d:.2} max {d}\n", .{ a.width, a.rows, rf.*.glyph.*.bitmap_left, rf.*.glyph.*.bitmap_top, b.width, b.rows, mf.glyph.?.bitmap_left, mf.glyph.?.bitmap_top, @as(f64, @floatFromInt(diff)) / @as(f64, @floatFromInt(@max(1, w * h))), worst });
    }
    _ = c.FT_Done_Face(rf);
    _ = face.FT_Done_Face(mf);
    std.debug.print("  stream closed {}\n", .{stream_closed});
}

// COLOR="1F600 1F308": each drawn in color into build/color-CODE.bgra
// (u32 width, u32 rows, then BGRA rows), sizes by PX
fn colorDump(mf: *t.FaceRec, list: []const u8) void {
    const px: u32 = if (std.posix.getenv("PX")) |v| std.fmt.parseInt(u32, v, 10) catch 64 else 64;
    _ = face.FT_Set_Pixel_Sizes(mf, 0, px);
    var it = std.mem.tokenizeScalar(u8, list, ' ');
    while (it.next()) |hex| {
        const cp = std.fmt.parseInt(u32, hex, 16) catch continue;
        var gi = face.FT_Get_Char_Index(mf, cp);
        if (hex[0] == 'g') gi = std.fmt.parseInt(u32, hex[1..], 10) catch 0;
        const e = face.FT_Load_Glyph(mf, gi, t.load_color | t.load_render | t.load_no_hinting);
        const b = mf.glyph.?.bitmap;
        std.debug.print("  {s}: glyph {d} error {d}, {d}x{d} mode {d} at {d},{d}\n", .{ hex, gi, e, b.width, b.rows, b.pixel_mode, mf.glyph.?.bitmap_left, mf.glyph.?.bitmap_top });
        var name: [64]u8 = undefined;
        const path = std.fmt.bufPrint(&name, "build/color-{s}.bgra", .{hex}) catch continue;
        const file = std.fs.cwd().createFile(path, .{}) catch continue;
        defer file.close();
        file.writeAll(std.mem.asBytes(&[2]u32{ b.width, b.rows })) catch {};
        if (b.buffer) |p| for (0..b.rows) |y| {
            const w: usize = if (b.pixel_mode == t.pixel_bgra) 4 * b.width else b.width;
            file.writeAll(p[y * @as(usize, @intCast(b.pitch)) ..][0..w]) catch {};
        };
    }
}
