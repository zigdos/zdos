// Glyph objects (ftglyph.h), bitmaps (ftbitmap.h), emboldening and
// slanting of slots (ftsynth.h)
const std = @import("std");
const t = @import("types.zig");
const mem = @import("mem.zig");
const calc = @import("calc.zig");
const path = @import("path.zig");
const outline = @import("outline.zig");
const face = @import("face.zig");
const Library = mem.Library;

pub const bitmap_class: t.GlyphClass = .{ .glyph_size = @sizeOf(t.BitmapGlyphRec), .glyph_format = t.format_bitmap };
pub const outline_class: t.GlyphClass = .{ .glyph_size = @sizeOf(t.OutlineGlyphRec), .glyph_format = t.format_outline };

fn libOf(g: *const t.GlyphRec) *Library {
    return mem.lib(g.library);
}

pub fn newOutlineGlyph(l: *Library) ?*t.OutlineGlyphRec {
    const g = mem.create(l.memory, t.OutlineGlyphRec) orelse return null;
    g.root = .{ .library = l, .clazz = &outline_class, .format = t.format_outline, .advance = .{} };
    return g;
}

pub fn newBitmapGlyph(l: *Library) ?*t.BitmapGlyphRec {
    const g = mem.create(l.memory, t.BitmapGlyphRec) orelse return null;
    g.root = .{ .library = l, .clazz = &bitmap_class, .format = t.format_bitmap, .advance = .{} };
    return g;
}

pub fn asOutline(g: *t.GlyphRec) *t.OutlineGlyphRec {
    return @ptrCast(@alignCast(g));
}

pub fn asBitmap(g: *t.GlyphRec) *t.BitmapGlyphRec {
    return @ptrCast(@alignCast(g));
}

fn bitmapBytes(b: *const t.Bitmap) usize {
    return @as(usize, @abs(b.pitch)) * b.rows;
}

fn copyBitmap(m: *t.Memory, src: *const t.Bitmap, dst: *t.Bitmap) !void {
    dst.* = src.*;
    dst.buffer = null;
    const n = bitmapBytes(src);
    if (n == 0 or src.buffer == null) return;
    const buf = mem.alloc(m, u8, n) orelse return error.OutOfMemory;
    @memcpy(buf, src.buffer.?[0..n]);
    dst.buffer = buf.ptr;
}

pub fn done(g: *t.GlyphRec) void {
    const m = libOf(g).memory;
    if (g.format == t.format_outline) {
        outline.done(m, &asOutline(g).outline);
    } else if (g.format == t.format_bitmap) {
        if (asBitmap(g).bitmap.buffer) |b| m.free(m, b);
    }
    m.free(m, g);
}

pub fn FT_New_Glyph(l: ?*anyopaque, format: c_uint, out: ?*?*t.GlyphRec) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    const o = out orelse return t.err_invalid_argument;
    o.* = switch (format) {
        t.format_outline => &(newOutlineGlyph(x) orelse return t.err_out_of_memory).root,
        t.format_bitmap => &(newBitmapGlyph(x) orelse return t.err_out_of_memory).root,
        else => return t.err_invalid_glyph_format,
    };
    return 0;
}

pub fn FT_Get_Glyph(sr: ?*t.GlyphSlotRec, out: ?*?*t.GlyphRec) callconv(.c) t.Err {
    const s = sr orelse return t.err_invalid_slot;
    const o = out orelse return t.err_invalid_argument;
    o.* = null;
    const l = mem.lib(s.library);
    const adv: t.Vector = .{ .x = s.advance.x << 10, .y = s.advance.y << 10 };
    if (s.format == t.format_outline) {
        const g = newOutlineGlyph(l) orelse return t.err_out_of_memory;
        g.outline = outline.clone(l.memory, &s.outline) catch {
            l.memory.free(l.memory, g);
            return t.err_out_of_memory;
        };
        g.root.advance = adv;
        o.* = &g.root;
    } else if (s.format == t.format_bitmap) {
        const g = newBitmapGlyph(l) orelse return t.err_out_of_memory;
        copyBitmap(l.memory, &s.bitmap, &g.bitmap) catch {
            l.memory.free(l.memory, g);
            return t.err_out_of_memory;
        };
        g.left = s.bitmap_left;
        g.top = s.bitmap_top;
        g.root.advance = adv;
        o.* = &g.root;
    } else return t.err_invalid_glyph_format;
    return 0;
}

pub fn FT_Glyph_Copy(src: ?*t.GlyphRec, out: ?*?*t.GlyphRec) callconv(.c) t.Err {
    const g = src orelse return t.err_invalid_argument;
    const o = out orelse return t.err_invalid_argument;
    o.* = null;
    const l = libOf(g);
    if (g.format == t.format_outline) {
        const n = newOutlineGlyph(l) orelse return t.err_out_of_memory;
        n.outline = outline.clone(l.memory, &asOutline(g).outline) catch {
            l.memory.free(l.memory, n);
            return t.err_out_of_memory;
        };
        n.root.advance = g.advance;
        o.* = &n.root;
    } else if (g.format == t.format_bitmap) {
        const b = asBitmap(g);
        const n = newBitmapGlyph(l) orelse return t.err_out_of_memory;
        copyBitmap(l.memory, &b.bitmap, &n.bitmap) catch {
            l.memory.free(l.memory, n);
            return t.err_out_of_memory;
        };
        n.left = b.left;
        n.top = b.top;
        n.root.advance = g.advance;
        o.* = &n.root;
    } else return t.err_invalid_glyph_format;
    return 0;
}

pub fn FT_Glyph_Transform(gp: ?*t.GlyphRec, m: ?*const t.Matrix, d: ?*const t.Vector) callconv(.c) t.Err {
    const g = gp orelse return t.err_invalid_argument;
    if (g.format != t.format_outline) return t.err_invalid_glyph_format;
    const o = &asOutline(g).outline;
    if (m) |mm| {
        outline.FT_Outline_Transform(o, mm);
        calc.transform(&g.advance, mm);
    }
    if (d) |v| outline.FT_Outline_Translate(o, v.x, v.y);
    return 0;
}

pub fn FT_Glyph_Get_CBox(gp: ?*t.GlyphRec, mode: c_uint, out: ?*t.BBox) callconv(.c) void {
    const b = out orelse return;
    b.* = .{};
    const g = gp orelse return;
    if (g.format == t.format_outline) {
        b.* = path.cbox(&asOutline(g).outline);
    } else if (g.format == t.format_bitmap) {
        const x = asBitmap(g);
        b.xMin = @as(t.Pos, x.left) << 6;
        b.xMax = @as(t.Pos, x.left + @as(c_int, @intCast(x.bitmap.width))) << 6;
        b.yMax = @as(t.Pos, x.top) << 6;
        b.yMin = @as(t.Pos, x.top - @as(c_int, @intCast(x.bitmap.rows))) << 6;
    } else return;
    if (mode == 1 or mode == 3) {
        b.xMin = calc.pixFloor(b.xMin);
        b.yMin = calc.pixFloor(b.yMin);
        b.xMax = calc.pixCeil(b.xMax);
        b.yMax = calc.pixCeil(b.yMax);
    }
    if (mode == 2 or mode == 3) {
        b.xMin >>= 6;
        b.yMin >>= 6;
        b.xMax >>= 6;
        b.yMax >>= 6;
    }
}

pub fn FT_Glyph_To_Bitmap(gpp: ?*?*t.GlyphRec, mode: c_uint, origin: ?*const t.Vector, destroy: u8) callconv(.c) t.Err {
    const pg = gpp orelse return t.err_invalid_argument;
    const g = pg.* orelse return t.err_invalid_argument;
    if (g.format == t.format_bitmap) return 0;
    if (g.format != t.format_outline) return t.err_invalid_glyph_format;
    const l = libOf(g);
    const src = &asOutline(g).outline;
    if (origin) |v| outline.FT_Outline_Translate(src, v.x, v.y);
    const d = face.draw(l, src, mode);
    if (origin) |v| outline.FT_Outline_Translate(src, -v.x, -v.y);
    const drawn = d catch |e| return switch (e) {
        error.OutOfMemory => t.err_out_of_memory,
        error.CannotRender => t.err_cannot_render,
        else => t.err_invalid_outline,
    };
    const b = newBitmapGlyph(l) orelse {
        if (drawn.buf) |buf| l.gpa().free(buf);
        return t.err_out_of_memory;
    };
    b.bitmap = drawn.bitmap;
    b.left = drawn.left;
    b.top = drawn.top;
    b.root.advance = g.advance;
    if (destroy != 0) done(g);
    pg.* = &b.root;
    return 0;
}

pub fn FT_Done_Glyph(gp: ?*t.GlyphRec) callconv(.c) void {
    done(gp orelse return);
}

// BITMAPS

pub fn FT_Bitmap_Init(b: ?*t.Bitmap) callconv(.c) void {
    if (b) |x| x.* = .{};
}

pub fn FT_Bitmap_New(b: ?*t.Bitmap) callconv(.c) void {
    FT_Bitmap_Init(b);
}

pub fn FT_Bitmap_Copy(l: ?*anyopaque, src: ?*const t.Bitmap, dst: ?*t.Bitmap) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    const s = src orelse return t.err_invalid_argument;
    const d = dst orelse return t.err_invalid_argument;
    if (s == d) return 0;
    if (d.buffer) |b| x.memory.free(x.memory, b);
    copyBitmap(x.memory, s, d) catch return t.err_out_of_memory;
    return 0;
}

pub fn FT_Bitmap_Done(l: ?*anyopaque, b: ?*t.Bitmap) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    const bm = b orelse return t.err_invalid_argument;
    if (bm.buffer) |p| x.memory.free(x.memory, p);
    bm.* = .{};
    return 0;
}

fn rowOf(b: *const t.Bitmap, y: usize) [*]u8 {
    const p: usize = @abs(b.pitch);
    return b.buffer.? + if (b.pitch >= 0) y * p else (b.rows - 1 - y) * p;
}

pub fn FT_Bitmap_Convert(l: ?*anyopaque, src: ?*const t.Bitmap, dst: ?*t.Bitmap, alignment: c_int) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    const s = src orelse return t.err_invalid_argument;
    const d = dst orelse return t.err_invalid_argument;
    var w: usize = s.width;
    var grays: c_ushort = 256;
    switch (s.pixel_mode) {
        t.pixel_mono => grays = 2,
        t.pixel_gray2 => grays = 4,
        t.pixel_gray4 => grays = 16,
        t.pixel_gray, t.pixel_lcd, t.pixel_lcd_v, t.pixel_bgra => {},
        else => return t.err_invalid_argument,
    }
    const al: usize = @intCast(@max(alignment, 1));
    const pitch = (w + al - 1) / al * al;
    const n = pitch * s.rows;
    var buf: ?[]u8 = null;
    if (n != 0) {
        buf = mem.alloc(x.memory, u8, n) orelse return t.err_out_of_memory;
    }
    if (d.buffer) |b| if (s.buffer != b) x.memory.free(x.memory, b);
    if (buf) |out| {
        for (0..s.rows) |y| {
            const r = rowOf(s, y);
            const o = out[y * pitch ..][0..w];
            for (o, 0..) |*c, i| c.* = switch (s.pixel_mode) {
                t.pixel_mono => (r[i / 8] >> @intCast(7 - i % 8)) & 1,
                t.pixel_gray2 => (r[i / 4] >> @intCast(6 - 2 * (i % 4))) & 3,
                t.pixel_gray4 => (r[i / 2] >> @intCast(4 - 4 * (i % 2))) & 15,
                t.pixel_bgra => r[4 * i + 3],
                else => r[i],
            };
        }
    }
    if (s.pixel_mode == t.pixel_bgra) w = s.width;
    d.* = .{
        .rows = s.rows,
        .width = @intCast(w),
        .pitch = @intCast(pitch),
        .buffer = if (buf) |b| b.ptr else null,
        .num_grays = grays,
        .pixel_mode = t.pixel_gray,
    };
    return 0;
}

// Grown up and right by whole pixels (each the maximum of its neighbors);
// 2- and 4-bit bitmaps become 8-bit
pub fn FT_Bitmap_Embolden(l: ?*anyopaque, b: ?*t.Bitmap, xs: t.Pos, ys: t.Pos) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    const bm = b orelse return t.err_invalid_argument;
    var dx: usize = @intCast(@max(0, (xs + 32) >> 6));
    var dy: usize = @intCast(@max(0, (ys + 32) >> 6));
    if (dx == 0 and dy == 0) return 0;
    if (bm.pixel_mode == t.pixel_gray2 or bm.pixel_mode == t.pixel_gray4) {
        var g: t.Bitmap = .{};
        const e = FT_Bitmap_Convert(l, bm, &g, 1);
        if (e != 0) return e;
        const levels: u32 = g.num_grays - 1;
        if (g.buffer) |p| for (p[0 .. g.width * g.rows]) |*c| {
            c.* = @intCast(@as(u32, c.*) * 255 / levels);
        };
        if (bm.buffer) |p| x.memory.free(x.memory, p);
        g.num_grays = 256;
        bm.* = g;
    }
    var bpp: usize = 1;
    switch (bm.pixel_mode) {
        t.pixel_mono => dx = @min(dx, 8),
        t.pixel_gray => {},
        t.pixel_lcd => dx *= 3,
        t.pixel_lcd_v => dy *= 3,
        t.pixel_bgra => bpp = 4,
        else => return t.err_invalid_glyph_format,
    }
    const w: usize = bm.width + dx;
    const h: usize = bm.rows + dy;
    const pitch: usize = if (bm.pixel_mode == t.pixel_mono) (w + 7) / 8 else w * bpp;
    if (bm.buffer == null) {
        bm.width = @intCast(w);
        bm.rows = @intCast(h);
        bm.pitch = @intCast(pitch);
        return 0;
    }
    const out = mem.alloc(x.memory, u8, pitch * h) orelse return t.err_out_of_memory;
    for (0..bm.rows) |y| {
        const r = rowOf(bm, y);
        for (0..bm.width) |i| {
            if (bm.pixel_mode == t.pixel_mono) {
                if (r[i / 8] & (@as(u8, 0x80) >> @intCast(i % 8)) == 0) continue;
                for (0..dy + 1) |oy| for (0..dx + 1) |ox| {
                    const k = i + ox;
                    out[(y + oy) * pitch + k / 8] |= @as(u8, 0x80) >> @intCast(k % 8);
                };
                continue;
            }
            const px = r[i * bpp ..][0..bpp];
            if (std.mem.allEqual(u8, px, 0)) continue;
            for (0..dy + 1) |oy| for (0..dx + 1) |ox| {
                const d = out[(y + oy) * pitch + (i + ox) * bpp ..][0..bpp];
                for (d, px) |*o, c| o.* = @max(o.*, c);
            };
        }
    }
    x.memory.free(x.memory, bm.buffer);
    bm.buffer = out.ptr;
    bm.width = @intCast(w);
    bm.rows = @intCast(h);
    bm.pitch = @intCast(pitch);
    return 0;
}

pub const Color = extern struct { blue: u8, green: u8, red: u8, alpha: u8 };

fn coverage(b: *const t.Bitmap, x: usize, y: usize) u32 {
    const r = rowOf(b, y);
    return switch (b.pixel_mode) {
        t.pixel_mono => if (r[x / 8] & (@as(u8, 0x80) >> @intCast(x % 8)) != 0) 255 else 0,
        t.pixel_gray2 => @as(u32, (r[x / 4] >> @intCast(6 - 2 * (x % 4))) & 3) * 85,
        t.pixel_gray4 => @as(u32, (r[x / 2] >> @intCast(4 - 4 * (x % 2))) & 15) * 17,
        t.pixel_bgra => r[4 * x + 3],
        else => if (b.num_grays > 1 and b.num_grays != 256) @as(u32, r[x]) * 255 / (b.num_grays - 1) else r[x],
    };
}

// The source as a mask of `color`, drawn over a BGRA target that grows
// to hold it; offsets: upper left corners, y up, in whole 26.6 pixels
pub fn FT_Bitmap_Blend(l: ?*anyopaque, src: ?*const t.Bitmap, src_off: t.Vector, dst: ?*t.Bitmap, dst_off: ?*t.Vector, color: Color) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    const s = src orelse return t.err_invalid_argument;
    const d = dst orelse return t.err_invalid_argument;
    const doff = dst_off orelse return t.err_invalid_argument;
    if (s.width == 0 or s.rows == 0 or s.buffer == null) return 0;
    if (d.buffer != null and d.pixel_mode != t.pixel_bgra) return t.err_invalid_argument;
    const sx: i64 = src_off.x >> 6;
    const sy: i64 = src_off.y >> 6;
    var x0 = sx;
    var y1 = sy;
    var x1 = sx + s.width;
    var y0 = sy - s.rows;
    const have = d.buffer != null and d.width != 0 and d.rows != 0;
    const tx: i64 = doff.x >> 6;
    const ty: i64 = doff.y >> 6;
    if (have) {
        x0 = @min(x0, tx);
        y1 = @max(y1, ty);
        x1 = @max(x1, tx + d.width);
        y0 = @min(y0, ty - d.rows);
    }
    const w: usize = @intCast(x1 - x0);
    const h: usize = @intCast(y1 - y0);
    if (!have or x0 != tx or y1 != ty or w != d.width or h != d.rows) {
        const buf = mem.alloc(x.memory, u8, std.math.mul(usize, 4 * w, h) catch return t.err_out_of_memory) orelse return t.err_out_of_memory;
        if (have) {
            const ox: usize = @intCast(tx - x0);
            const oy: usize = @intCast(y1 - ty);
            for (0..d.rows) |y| @memcpy(buf[(oy + y) * 4 * w + 4 * ox ..][0 .. 4 * d.width], rowOf(d, y)[0 .. 4 * d.width]);
        }
        if (d.buffer) |p| x.memory.free(x.memory, p);
        d.* = .{ .rows = @intCast(h), .width = @intCast(w), .pitch = @intCast(4 * w), .buffer = buf.ptr, .num_grays = 256, .pixel_mode = t.pixel_bgra };
        doff.* = .{ .x = @intCast(x0 << 6), .y = @intCast(y1 << 6) };
    }
    const ox: usize = @intCast(sx - x0);
    const oy: usize = @intCast(y1 - sy);
    for (0..s.rows) |y| {
        const r = rowOf(d, oy + y);
        for (0..s.width) |i| {
            const a = coverage(s, i, y) * color.alpha / 255;
            if (a == 0) continue;
            const p = r[4 * (ox + i) ..][0..4];
            const c = [4]u32{ color.blue, color.green, color.red, 255 };
            for (p, c) |*o, v| o.* = @intCast((v * a + @as(u32, o.*) * (255 - a)) / 255);
        }
    }
    return 0;
}

pub fn FT_GlyphSlot_Own_Bitmap(sr: ?*t.GlyphSlotRec) callconv(.c) t.Err {
    return if (sr == null) t.err_invalid_slot else 0;
}

// SYNTHESIS

fn embolden(s: *t.GlyphSlotRec, xs_in: t.Pos, ys_in: t.Pos) void {
    var xs = xs_in;
    var ys = ys_in;
    if (s.format == t.format_outline) {
        if (outline.FT_Outline_EmboldenXY(&s.outline, xs, ys) != 0) return;
    } else if (s.format == t.format_bitmap) {
        xs = @max(64, calc.pixFloor(xs));
        ys = @max(64, calc.pixFloor(ys));
        if (FT_Bitmap_Embolden(s.library, &s.bitmap, xs, ys) != 0) return;
        const slot = face.Slot.of(s);
        slot.bitmap = if (s.bitmap.buffer) |p| p[0 .. @as(usize, s.bitmap.width) * s.bitmap.rows] else null;
        s.bitmap_top += @intCast(ys >> 6);
    } else return;
    s.metrics.width += xs;
    s.metrics.height += ys;
    s.metrics.horiAdvance += xs;
    s.metrics.vertAdvance += ys;
    s.metrics.horiBearingY += ys;
    if (s.advance.x != 0) s.advance.x += xs;
    if (s.advance.y != 0) s.advance.y += ys;
}

fn emScaled(s: *t.GlyphSlotRec, vertical: bool) t.Pos {
    const f = face.Face.of(s.face);
    const m = f.scaleOf();
    return calc.mulFix(f.rec.units_per_EM, if (vertical) m.y_scale else m.x_scale);
}

pub fn FT_GlyphSlot_Embolden(sr: ?*t.GlyphSlotRec) callconv(.c) void {
    const s = sr orelse return;
    const v = @divTrunc(emScaled(s, true), 24);
    embolden(s, v, v);
}

pub fn FT_GlyphSlot_AdjustWeight(sr: ?*t.GlyphSlotRec, xd: t.Fixed, yd: t.Fixed) callconv(.c) void {
    const s = sr orelse return;
    embolden(s, calc.mulFix(emScaled(s, false), xd), calc.mulFix(emScaled(s, true), yd));
}

pub fn FT_GlyphSlot_Slant(sr: ?*t.GlyphSlotRec, xs: t.Fixed, ys: t.Fixed) callconv(.c) void {
    const s = sr orelse return;
    if (s.format != t.format_outline) return;
    const m: t.Matrix = .{ .xx = 0x10000, .xy = xs, .yx = ys, .yy = 0x10000 };
    outline.FT_Outline_Transform(&s.outline, &m);
}

pub fn FT_GlyphSlot_Oblique(sr: ?*t.GlyphSlotRec) callconv(.c) void {
    FT_GlyphSlot_Slant(sr, 0x0366A, 0);
}
