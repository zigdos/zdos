// Fonts: Inter through FREETYPE.ZDL (HARFBUZZ.ZDL shaping, kerning),
// one-width text in Cousine (\SYSTEM\TTF: its Regular, Bold, Italic,
// BoldItalic), Terminus .zfn where those are missing or text is below
// 9 px, and for characters they lack.
// A font is a size, weight and DPI; its glyphs are cached.
const std = @import("std");
const zdos = @import("../zdos.zig");
const ft = @import("../freetype.zig");
const hb = @import("../harfbuzz.zig");
const Zfn = @import("zfn.zig").Zfn;
const families = @import("families.zig");
pub const Family = families.Family;
const surface = @import("surface.zig");
const Canvas = surface.Canvas;
const Rect = @import("region.zig").Rect;

pub const Spec = struct {
    size: f32 = 14, // logical pixels (1/96 inch)
    weight: u16 = 400,
    italic: bool = false,
    tabular: bool = false, // digits of one width (tnum)
    mono: bool = false, // of one width: the monospace family, else Terminus
    // an installed family (installedFamily's), 0: the UI's or mono's
    family: u8 = 0,
};

const ui_file = "\\SYSTEM\\TTF\\Inter-var_opsz_wght.ttf";
const mono_family = "Cousine";
// the monospace family's styles: regular, bold, italic, bold italic
const mono_styles = [4][]const u8{ "Regular", "Bold", "Italic", "BoldItalic" };
const italic_file = "\\SYSTEM\\TTF\\Inter-Italic-var_opsz_wght.ttf";
const min_ttf_px = 9;

// Terminus's sizes, by cell height
const terminus = [_][2]u8{
    .{ 6, 12 },  .{ 8, 14 },  .{ 8, 16 },  .{ 10, 18 }, .{ 10, 20 },
    .{ 11, 22 }, .{ 12, 24 }, .{ 14, 28 }, .{ 16, 32 },
};

// Not moved once a font is made: fonts point back to it
pub const Fonts = struct {
    allocator: std.mem.Allocator,
    lib: ?*ft.Library = null,
    shaper: ?*hb.Buffer = null,
    ui: ?[]u8 = null, // the font files' bytes
    ui_italic: ?[]u8 = null,
    mono: [4]?[]u8 = @splat(null), // the monospace family's files (mono_styles)
    installed: families.Registry = .{}, // \SYSTEM\TTF's families, when asked
    bitmap_only: bool = false, // as without FreeType
    zfns: [terminus.len]?Zfn = @splat(null),
    fonts: std.ArrayListUnmanaged(*Font) = .empty,
    light_lut: [256]u8 = undefined, // light text on dark: thicker
    drive: u8 = 'C',
    borrowed: bool = false, // ui and ui_italic another's

    pub fn init(allocator: std.mem.Allocator) Fonts {
        var f: Fonts = .{ .allocator = allocator };
        var buf: [300]u8 = undefined;
        if (zdos.getVar("COMSPEC", &buf)) |spec| {
            if (spec.len > 1 and spec[1] == ':' and std.ascii.isAlphabetic(spec[0])) f.drive = std.ascii.toUpper(spec[0]);
        }
        for (&f.light_lut, 0..) |*v, i| {
            const c = @as(f32, @floatFromInt(i)) / 255;
            v.* = @intFromFloat(std.math.pow(f32, c, 1.0 / 1.35) * 255 + 0.5);
        }
        f.lib = ft.Library.init() catch null;
        if (f.lib != null) {
            f.ui = f.readFile(ui_file) catch null;
            f.ui_italic = f.readFile(italic_file) catch null;
            for (mono_styles, &f.mono) |style, *m| {
                var pb: [128]u8 = undefined;
                const path = std.fmt.bufPrint(&pb, "\\SYSTEM\\TTF\\{s}-{s}.ttf", .{ mono_family, style }) catch continue;
                m.* = f.readPath(path) catch null;
            }
            if (hb.load()) {
                f.shaper = hb.Buffer.create() catch null;
            } else |_| {}
        }
        return f;
    }

    // Another library's font files, FreeType and HarfBuzz of its own
    // (a library's copy of these modules has globals of its own)
    pub fn initBorrowing(allocator: std.mem.Allocator, from: *const Fonts) Fonts {
        var f: Fonts = .{ .allocator = allocator, .drive = from.drive, .light_lut = from.light_lut, .bitmap_only = from.bitmap_only, .borrowed = true };
        f.lib = ft.Library.init() catch null;
        if (f.lib != null) {
            f.ui = from.ui;
            f.ui_italic = from.ui_italic;
            f.mono = from.mono;
            if (hb.load()) {
                f.shaper = hb.Buffer.create() catch null;
            } else |_| {}
        }
        return f;
    }

    pub fn deinit(self: *Fonts) void {
        for (self.fonts.items) |font| font.destroy();
        self.fonts.deinit(self.allocator);
        if (self.shaper) |b| b.destroy();
        if (self.lib) |l| l.deinit() catch {};
        if (!self.borrowed) {
            if (self.ui) |d| self.allocator.free(d);
            if (self.ui_italic) |d| self.allocator.free(d);
            for (self.mono) |m| if (m) |d| self.allocator.free(d);
        }
        self.installed.deinit(self.allocator);
        for (&self.zfns) |*z| if (z.*) |*font| font.free(self.allocator);
    }

    pub fn trueType(self: *const Fonts) bool {
        return !self.bitmap_only and self.ui != null;
    }

    pub fn shaping(self: *const Fonts) bool {
        return self.shaper != null;
    }

    // Fonts made so far go (a change of bitmap_only)
    pub fn reset(self: *Fonts) void {
        for (self.fonts.items) |font| font.destroy();
        self.fonts.clearRetainingCapacity();
    }

    pub fn get(self: *Fonts, spec: Spec, dpi: u32) !*Font {
        for (self.fonts.items) |font| {
            if (font.dpi == dpi and std.meta.eql(font.spec, spec)) return font;
        }
        const font = try self.allocator.create(Font);
        errdefer self.allocator.destroy(font);
        font.* = try Font.make(self, spec, dpi);
        try self.fonts.append(self.allocator, font);
        return font;
    }

    // The installed families (\SYSTEM\TTF's, by name)
    pub fn installedFamilies(self: *Fonts) []const Family {
        self.installed.scan(self.allocator, self.drive);
        return self.installed.families.items;
    }

    // An installed family by name (case ignored): Spec.family's number
    pub fn installedFamily(self: *Fonts, name: []const u8) u8 {
        self.installed.scan(self.allocator, self.drive);
        const i = self.installed.find(name) orelse return 0;
        return if (i < 255) @intCast(i + 1) else 0;
    }

    // The file of the family's face nearest weight and slant
    fn familyFile(self: *Fonts, family: u8, weight: u16, italic: bool) ?[]const u8 {
        self.installed.scan(self.allocator, self.drive);
        const face = self.installed.face(family - 1, weight, italic) orelse return null;
        if (face.data == null) face.data = self.readWhole(face.path) catch return null;
        return face.data;
    }

    // The monospace family's file for a weight and slant (bold, italic
    // and both as they are there, else the regular one)
    pub fn monoFile(self: *const Fonts, weight: u16, italic: bool) ?[]const u8 {
        const bold = weight >= 600;
        const i: usize = @as(usize, @intFromBool(bold)) + 2 * @as(usize, @intFromBool(italic));
        return self.mono[i] orelse (if (italic) self.mono[2] else null) orelse (if (bold) self.mono[1] else null) orelse self.mono[0];
    }

    fn readFile(self: *Fonts, comptime path: []const u8) ![]u8 {
        return self.readPath(path);
    }

    fn readPath(self: *Fonts, path: []const u8) ![]u8 {
        var buf: [160]u8 = undefined;
        return self.readWhole(try std.fmt.bufPrint(&buf, "{c}:{s}", .{ self.drive, path }));
    }

    fn readWhole(self: *Fonts, full: []const u8) ![]u8 {
        const f = try zdos.open(full, .read);
        defer f.close();
        const size: usize = @intCast(try f.size());
        const data = try self.allocator.alloc(u8, size);
        errdefer self.allocator.free(data);
        var done: usize = 0;
        while (done < size) {
            const n = try f.read(data[done..]);
            if (n == 0) return error.EndOfFile;
            done += n;
        }
        return data;
    }

    // Terminus for a text px high: the cell nearest 8/7 of it (14 px:
    // 8x16), doubled above 40
    fn bitmapFor(self: *Fonts, px: f32) !Bitmap {
        var want = px * 16 / 14;
        var factor: i32 = 1;
        if (want > 40) {
            factor = 2;
            want /= 2;
        }
        var best: usize = 0;
        for (terminus, 0..) |t, i| {
            if (@abs(@as(f32, @floatFromInt(t[1])) - want) < @abs(@as(f32, @floatFromInt(terminus[best][1])) - want)) best = i;
        }
        if (self.zfns[best] == null) {
            var buf: [64]u8 = undefined;
            const path = try std.fmt.bufPrint(&buf, "{c}:\\SYSTEM\\FONTS\\terminus-{d}x{d}.zfn", .{ self.drive, terminus[best][0], terminus[best][1] });
            self.zfns[best] = try Zfn.load(self.allocator, path);
        }
        return .{ .zfn = &self.zfns[best].?, .factor = factor };
    }
};

const Bitmap = struct {
    zfn: *const Zfn,
    factor: i32,
};

const Glyph = struct {
    pixels: []u8,
    w: i32,
    h: i32,
    left: i32,
    top: i32,
    advance: i32, // 26.6
};

const TrueType = struct {
    face: *ft.Face,
    shaper: ?*hb.Font,
    glyphs: std.AutoHashMapUnmanaged(u32, Glyph) = .empty,
};

// One glyph placed by layout: x in 26.6 from the start
const Placed = struct {
    x: i32,
    y: i32, // 26.6, up
    glyph: u32, // TrueType: its index; bitmap: the character
    bitmap: bool,
};

pub const Font = struct {
    fonts: *Fonts,
    spec: Spec,
    dpi: u32,
    ttf: ?TrueType,
    // the font itself without TrueType, else for missing characters:
    bitmap: ?Bitmap,
    bold: bool, // bitmap drawn twice, 1 px apart
    ascent: i32, // pixels above the baseline
    descent: i32,
    line: i32, // from one baseline to the next
    loads: u32 = 0, // glyphs drawn by FreeType (the cache's misses)
    placed: std.ArrayListUnmanaged(Placed) = .empty,

    fn make(fonts: *Fonts, spec: Spec, dpi: u32) !Font {
        const px = spec.size * @as(f32, @floatFromInt(dpi)) / 96;
        var f: Font = .{
            .fonts = fonts,
            .spec = spec,
            .dpi = dpi,
            .ttf = null,
            .bitmap = fonts.bitmapFor(px) catch null,
            .bold = spec.weight >= 600,
            .ascent = 0,
            .descent = 0,
            .line = 0,
        };
        const data = if (spec.family != 0)
            fonts.familyFile(spec.family, spec.weight, spec.italic)
        else if (spec.mono) fonts.monoFile(spec.weight, spec.italic) else if (spec.italic) fonts.ui_italic orelse fonts.ui else fonts.ui;
        if (fonts.trueType() and px >= min_ttf_px and data != null) {
            if (makeTrueType(fonts, data.?, spec, px)) |t| {
                f.ttf = t;
                const m = t.face.size.?.metrics;
                f.ascent = @intCast(@divFloor(m.ascender + 63, 64));
                f.descent = @intCast(@divFloor(-m.descender + 63, 64));
                f.line = @intCast(@divFloor(m.height + 32, 64));
                return f;
            } else |_| {}
        }
        const b = f.bitmap orelse return error.NoFont;
        f.ascent = @as(i32, b.zfn.baseline) * b.factor;
        f.descent = @as(i32, b.zfn.height - b.zfn.baseline) * b.factor;
        f.line = @as(i32, b.zfn.height) * b.factor;
        return f;
    }

    fn makeTrueType(fonts: *Fonts, data: []const u8, spec: Spec, px: f32) !TrueType {
        const face = try fonts.lib.?.memoryFace(data, 0);
        errdefer face.deinit() catch {};
        if (face.getVar()) |mm| {
            defer face.doneVar(mm);
            var coords: [16]ft.Fixed = undefined;
            const n = @min(mm.num_axis, coords.len);
            for (mm.axis[0..n], coords[0..n]) |a, *c| {
                const want: ft.Fixed = if (a.tag == ft.tag("opsz"))
                    @intFromFloat(spec.size * 65536)
                else if (a.tag == ft.tag("wght"))
                    @as(ft.Fixed, spec.weight) << 16
                else
                    a.def;
                c.* = std.math.clamp(want, a.minimum, a.maximum);
            }
            try face.setVarCoords(coords[0..n]);
        } else |_| {}
        try face.setCharSize(@intFromFloat(px * 64 + 0.5));
        var t: TrueType = .{ .face = face, .shaper = null };
        if (fonts.shaper != null) {
            t.shaper = hb.Font.fromFace(face) catch null;
            if (t.shaper) |s| s.setLoadFlags(ft.load_target_light);
        }
        return t;
    }

    fn destroy(self: *Font) void {
        const a = self.fonts.allocator;
        if (self.ttf) |*t| {
            var it = t.glyphs.valueIterator();
            while (it.next()) |g| a.free(g.pixels);
            t.glyphs.deinit(a);
            if (t.shaper) |s| s.destroy();
            t.face.deinit() catch {};
        }
        self.placed.deinit(a);
        a.destroy(self);
    }

    // The text's height as Windows' tmHeight: the line's when
    // ascent and descent, each rounded up, make a pixel more
    pub fn height(self: *const Font) i32 {
        return @min(self.line, self.ascent + self.descent);
    }

    pub fn isTrueType(self: *const Font) bool {
        return self.ttf != null;
    }

    fn glyph(self: *Font, index: u32) !*const Glyph {
        const t = &self.ttf.?;
        const a = self.fonts.allocator;
        const entry = try t.glyphs.getOrPut(a, index);
        if (entry.found_existing) return entry.value_ptr;
        errdefer _ = t.glyphs.remove(index);
        try t.face.loadGlyph(index, ft.load_render | ft.load_target_light);
        self.loads += 1;
        const g = t.face.glyph;
        const bm = &g.bitmap;
        const w: usize = bm.width;
        const h: usize = bm.rows;
        const pixels = try a.alloc(u8, w * h);
        for (0..h) |y| {
            for (0..w) |x| pixels[y * w + x] = bm.at(x, y);
        }
        entry.value_ptr.* = .{
            .pixels = pixels,
            .w = @intCast(w),
            .h = @intCast(h),
            .left = g.bitmap_left,
            .top = g.bitmap_top,
            .advance = @intCast(g.advance.x),
        };
        return entry.value_ptr;
    }

    fn bitmapAdvance(self: *const Font) i32 {
        const b = self.bitmap orelse return @divFloor(self.ascent * 64 * 3, 5);
        return @as(i32, b.zfn.width) * b.factor * 64;
    }

    // The text's glyphs into self.placed; its width in 26.6
    fn layout(self: *Font, text: []const u8) !i32 {
        const a = self.fonts.allocator;
        self.placed.clearRetainingCapacity();
        var pen: i32 = 0;
        if (self.ttf) |t| if (t.shaper) |font| {
            const buf = self.fonts.shaper.?;
            const tnum = [_]hb.Feature{.{ .tag = hb.tag("tnum"), .value = 1 }};
            const features: []const hb.Feature = if (self.spec.tabular) &tnum else &.{};
            try buf.shape(font, text, features);
            for (buf.infos(), buf.positions()) |info, pos| {
                if (info.codepoint == 0) {
                    const cp = charAt(text, info.cluster);
                    if (self.standInGlyph(cp)) |index| {
                        const g = try self.glyph(index);
                        try self.placed.append(a, .{ .x = pen, .y = 0, .glyph = index, .bitmap = false });
                        pen += whole(g.advance);
                        continue;
                    }
                    try self.placed.append(a, .{ .x = pen, .y = 0, .glyph = cp, .bitmap = true });
                    pen += self.bitmapAdvance();
                    continue;
                }
                try self.placed.append(a, .{ .x = pen + pos.x_offset, .y = pos.y_offset, .glyph = info.codepoint, .bitmap = false });
                pen += whole(pos.x_advance);
            }
            return pen;
        };
        var it = std.unicode.Utf8View.initUnchecked(text).iterator();
        while (it.nextCodepoint()) |cp| {
            if (self.ttf) |*t| {
                const index = t.face.charIndex(cp) catch 0;
                if (if (index != 0) index else self.standInGlyph(cp)) |found| {
                    const g = try self.glyph(found);
                    try self.placed.append(a, .{ .x = pen, .y = 0, .glyph = found, .bitmap = false });
                    pen += whole(g.advance);
                    continue;
                }
            }
            try self.placed.append(a, .{ .x = pen, .y = 0, .glyph = cp, .bitmap = true });
            pen += self.bitmapAdvance();
        }
        return pen;
    }

    // A missing character's stand-in in the TrueType font
    fn standInGlyph(self: *Font, cp: u21) ?u32 {
        const sub = standIn(cp);
        if (sub == cp) return null;
        const t = &(self.ttf orelse return null);
        const index = t.face.charIndex(sub) catch 0;
        return if (index == 0) null else index;
    }

    // Pixels wide (GetTextExtentPoint32's cx)
    pub fn measure(self: *Font, text: []const u8) i32 {
        const w = self.layout(text) catch return 0;
        return @divFloor(w + 32, 64);
    }

    // Text with its baseline at y
    pub fn draw(self: *Font, canvas: *Canvas, x: i32, y: i32, text: []const u8, color: u32) void {
        _ = self.layout(text) catch return;
        const light = luminance(color) > 128;
        const lut: ?*const [256]u8 = if (light) &self.fonts.light_lut else null;
        for (self.placed.items) |p| {
            const ox = x + @divFloor(p.x + 32, 64);
            if (p.bitmap) {
                self.drawBitmap(canvas, ox, y, @intCast(p.glyph), color);
                continue;
            }
            const g = self.glyph(p.glyph) catch continue;
            if (g.w == 0) continue;
            const gx = ox + g.left;
            const gy = y - @divFloor(p.y + 32, 64) - g.top;
            for (canvas.clips()) |c| canvas.surface.mask(g.pixels.ptr, g.w, g.w, g.h, gx, gy, color, lut, c);
        }
    }

    // Text with its line's top at y
    pub fn drawTop(self: *Font, canvas: *Canvas, x: i32, y: i32, text: []const u8, color: u32) void {
        self.draw(canvas, x, y + self.ascent, text, color);
    }

    fn drawBitmap(self: *Font, canvas: *Canvas, x: i32, baseline: i32, cp: u21, color: u32) void {
        const b = self.bitmap orelse return self.missing(canvas, x, baseline, cp, 1, color);
        const z = b.zfn;
        const top = baseline - @as(i32, z.baseline) * b.factor;
        const rows = z.glyph(cp) orelse z.glyph(standIn(cp)) orelse return self.missing(canvas, x, baseline, cp, b.factor, color);
        const w: i32 = z.width;
        const h: i32 = z.height;
        for (canvas.clips()) |c| {
            canvas.surface.bits(rows, z.rowBytes(), w, h, x, top, b.factor, color, c);
            if (self.bold and self.ttf == null) canvas.surface.bits(rows, z.rowBytes(), w, h, x + 1, top, b.factor, color, c);
        }
    }

    // No glyph anywhere: a few signs drawn (three bars: U+2630,
    // U+2261, U+2263, a menu's sign), else a box
    fn missing(self: *Font, canvas: *Canvas, x: i32, baseline: i32, cp: u21, k: i32, color: u32) void {
        switch (cp) {
            0x2630, 0x2261, 0x2263 => {
                const w = @divFloor(self.bitmapAdvance(), 64);
                const t = @max(1, @divFloor(self.ascent, 10));
                const left = x + @divFloor(w, 8);
                const right = x + w - @divFloor(w, 8);
                for ([_]i32{ 75, 50, 25 }) |pct| {
                    const y = baseline - @divFloor(self.ascent * pct, 100) - @divFloor(t, 2);
                    canvas.fill(Rect{ .left = left, .top = y, .right = right, .bottom = y + t }, color);
                }
            },
            else => self.box(canvas, x, baseline, k, color),
        }
    }

    fn box(self: *Font, canvas: *Canvas, x: i32, baseline: i32, k: i32, color: u32) void {
        const w = @divFloor(self.bitmapAdvance(), 64);
        const h = @divFloor(self.ascent * 3, 4);
        canvas.frame(Rect.xywh(x + k, baseline - h, w - 2 * k, h), k, color);
    }
};

fn charAt(text: []const u8, at: u32) u21 {
    if (at >= text.len) return 0xFFFD;
    const n = std.unicode.utf8ByteSequenceLength(text[at]) catch return 0xFFFD;
    if (at + n > text.len) return 0xFFFD;
    return std.unicode.utf8Decode(text[at..][0..n]) catch 0xFFFD;
}

fn luminance(c: u32) u32 {
    const r = (c >> 16) & 0xFF;
    const g = (c >> 8) & 0xFF;
    const b = c & 0xFF;
    return (r * 299 + g * 587 + b * 114) / 1000;
}

// An advance (26.6) to whole pixels, as hinted text's: glyphs a run
// apart evenly ("..." dots the same distance apart)
fn whole(v: i32) i32 {
    return (v + 32) & ~@as(i32, 63);
}

// For a character no font has, a look-alike (before a box): full-width
// forms as ASCII, crosses as the multiplication sign
fn standIn(cp: u21) u21 {
    return switch (cp) {
        0xFF01...0xFF5E => cp - 0xFEE0,
        0x3000 => ' ',
        0x2715...0x2718, 0x2A2F, 0x274C => 0x00D7,
        0x2795 => '+',
        0x2796 => 0x2212,
        0x2713, 0x2714 => 0x221A,
        // arrows Inter lacks, the nearest it has:
        0x21C5, 0x21F5 => 0x2195, // up and down
        0x21C4, 0x21C6 => 0x2194, // left and right
        0x2935 => 0x21B4, // right then down
        0x2934 => 0x21B1, // right then up
        0x21C8 => 0x2191,
        0x21CA => 0x2193,
        else => cp,
    };
}
