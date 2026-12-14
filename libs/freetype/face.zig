// The library, faces, sizes, and glyph slots; loading and drawing glyphs
const std = @import("std");
const t = @import("types.zig");
const mem = @import("mem.zig");
const calc = @import("calc.zig");
const sfnt = @import("sfnt.zig");
const vary = @import("vary.zig");
const glyf = @import("glyf.zig");
const path = @import("path.zig");
const raster = @import("raster.zig");
const hint = @import("hint.zig");
const outline = @import("outline.zig");
const cff = @import("cff.zig");
const colr = @import("colr.zig");
const cpal = @import("cpal.zig");
const woff = @import("woff.zig");
const sbit = @import("sbit.zig");
const svg = @import("svg.zig");
const Source = @import("source.zig").Source;
const sys = @import("root").sys;
const Library = mem.Library;

pub const CharMap = struct { rec: t.CharMapRec, cmap: sfnt.Cmap, synthetic: bool = false };

pub const Size = struct {
    rec: t.SizeRec,
    next: ?*Size = null,
    strike: ?u32 = null, // the available size selected, if any

    pub fn of(r: *t.SizeRec) *Size {
        return @fieldParentPtr("rec", r);
    }
};

pub const Slot = struct {
    rec: t.GlyphSlotRec,
    g: glyf.Glyph = .{},
    pts: []t.Vector = &.{},
    tags: []u8 = &.{},
    ends: []c_ushort = &.{},
    bitmap: ?[]u8 = null,
    subs: std.ArrayListUnmanaged(glyf.Sub) = .empty,
    // FT_LOAD_COLOR of a color glyph: font units to outline units
    color: ?[6]f32 = null,
    // an SVG glyph: its document (rec.other) and the bytes
    svg_doc: t.SvgDocument = .{},
    svg_data: ?[]u8 = null,

    pub fn of(r: *t.GlyphSlotRec) *Slot {
        return @fieldParentPtr("rec", r);
    }

    pub fn face(self: *Slot) *Face {
        return Face.of(self.rec.face);
    }

    pub fn dropBitmap(self: *Slot) void {
        if (self.bitmap) |b| self.face().gpa().free(b);
        self.bitmap = null;
        self.rec.bitmap.buffer = null;
    }

    fn reserve(self: *Slot, n: usize, nc: usize) !void {
        const a = self.face().gpa();
        if (self.pts.len < n) {
            const k = @max(n, 64);
            const p = try a.alloc(t.Vector, k);
            a.free(self.pts);
            self.pts = p;
            const tg = try a.alloc(u8, k);
            a.free(self.tags);
            self.tags = tg;
        }
        if (self.ends.len < nc) {
            const e = try a.alloc(c_ushort, @max(nc, 16));
            a.free(self.ends);
            self.ends = e;
        }
    }
};

pub const Face = struct {
    rec: t.FaceRec,
    lib: *Library,
    refs: usize = 1,
    next: ?*Face = null,
    font: sfnt.Font,
    vars: vary.Var,
    owned: ?[]u8 = null,
    source: Source,
    file: ?sys.File = null,
    cff: ?cff.Cff = null,
    colr: ?colr.Colr = null,
    palettes: cpal.Palettes = .{},
    sbit: ?sbit.Sbit = null,
    svg: ?svg.Table = null,
    has_outline: bool = true,
    stream: t.Stream = .{},
    ext: ?*t.Stream = null,
    maps: []CharMap = &.{},
    map_ptrs: []*t.CharMapRec = &.{},
    family: ?[:0]u8 = null,
    style: ?[:0]u8 = null,
    psname: ?[:0]u8 = null,
    design: [vary.max_axes]i32 = .{0} ** vary.max_axes,
    coords: [vary.max_axes]i16 = .{0} ** vary.max_axes,
    varied: bool = false,
    matrix: t.Matrix = t.identity,
    delta: t.Vector = .{},
    transformed: bool = false,
    slot: Slot,
    size0: Size,
    os2: t.TTOS2,
    post: t.TTPostscript,
    hhea: t.TTHoriHeader = .{},
    zones: ?hint.Zones = null,
    vs_buf: []u32 = &.{},
    enc_table: []u8 = &.{},

    pub fn of(r: *t.FaceRec) *Face {
        return @fieldParentPtr("rec", r);
    }

    pub fn gpa(self: *Face) std.mem.Allocator {
        return self.lib.gpa();
    }

    pub fn coordsSlice(self: *const Face) []const i16 {
        return if (self.varied) self.coords[0..self.vars.axis_count] else &.{};
    }

    pub fn scaleOf(self: *Face) *const t.SizeMetrics {
        return &(self.rec.size orelse &self.size0.rec).metrics;
    }
};

pub fn faceOf(r: ?*t.FaceRec) ?*Face {
    return if (r) |x| Face.of(x) else null;
}

// LIBRARY

pub fn FT_Init_FreeType(out: ?*?*anyopaque) callconv(.c) t.Err {
    const o = out orelse return t.err_invalid_argument;
    o.* = mem.newLibrary(null) orelse return t.err_out_of_memory;
    return 0;
}

pub fn FT_New_Library(memory: ?*t.Memory, out: ?*?*anyopaque) callconv(.c) t.Err {
    const o = out orelse return t.err_invalid_argument;
    const m = memory orelse return t.err_invalid_argument;
    o.* = mem.newLibrary(m) orelse return t.err_out_of_memory;
    return 0;
}

pub fn FT_Reference_Library(l: ?*anyopaque) callconv(.c) t.Err {
    mem.lib(l orelse return t.err_invalid_library).refs += 1;
    return 0;
}

pub fn FT_Done_Library(l: ?*anyopaque) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    x.refs -= 1;
    if (x.refs > 0) return 0;
    while (x.faces) |f| destroyFace(@ptrCast(@alignCast(f)));
    if (x.svg_loaded) if (x.svg_hooks) |h| h.free_svg.?(&x.svg_state);
    mem.freeLibrary(x);
    return 0;
}

pub fn FT_Done_FreeType(l: ?*anyopaque) callconv(.c) t.Err {
    return FT_Done_Library(l);
}

pub fn FT_Add_Default_Modules(_: ?*anyopaque) callconv(.c) void {}

pub fn FT_Set_Default_Properties(_: ?*anyopaque) callconv(.c) void {}

pub fn FT_Library_Version(_: ?*anyopaque, major: ?*c_int, minor: ?*c_int, patch: ?*c_int) callconv(.c) void {
    if (major) |p| p.* = 2;
    if (minor) |p| p.* = 15;
    if (patch) |p| p.* = 0;
}

const modules = [_][]const u8{ "truetype", "autofitter", "smooth", "raster1", "sfnt", "cff", "type1", "t1cid", "psaux", "pshinter", "psnames", "winfonts", "pfr", "type42", "sdf", "bsdf", "ot-svg" };

fn knownModule(name: ?[*:0]const u8) bool {
    const n = std.mem.span(name orelse return false);
    for (modules) |m| if (std.mem.eql(u8, m, n)) return true;
    return false;
}

pub fn FT_Property_Set(l: ?*anyopaque, module: ?[*:0]const u8, name: ?[*:0]const u8, value: ?*const anyopaque) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    if (!knownModule(module)) return t.err_missing_module;
    const n = std.mem.span(name orelse return t.err_missing_property);
    if (std.mem.eql(u8, std.mem.span(module.?), "ot-svg")) {
        if (!std.mem.eql(u8, n, "svg-hooks")) return t.err_missing_property;
        const h: *const t.SvgHooks = @ptrCast(@alignCast(value orelse return t.err_invalid_argument));
        if (h.init_svg == null or h.free_svg == null or h.render_svg == null or h.preset_slot == null) return t.err_invalid_argument;
        x.svg_hooks = h.*;
        return 0;
    }
    if (std.mem.eql(u8, n, "no-stem-darkening")) {
        const v: *const u8 = @ptrCast(value orelse return t.err_invalid_argument);
        x.darken = v.* == 0;
    } else if (std.mem.eql(u8, n, "spread")) {
        const v: *const c_int = @ptrCast(@alignCast(value orelse return t.err_invalid_argument));
        if (v.* < 2 or v.* > 32) return t.err_invalid_argument;
        x.spread = @intCast(v.*);
    }
    return 0;
}

pub fn FT_Property_Get(l: ?*anyopaque, module: ?[*:0]const u8, name: ?[*:0]const u8, value: ?*anyopaque) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    if (!knownModule(module)) return t.err_missing_module;
    const n = std.mem.span(name orelse return t.err_missing_property);
    if (std.mem.eql(u8, n, "spread")) {
        @as(*c_int, @ptrCast(@alignCast(value orelse return t.err_invalid_argument))).* = @intCast(x.spread);
        return 0;
    }
    if (std.mem.eql(u8, n, "svg-hooks") and std.mem.eql(u8, std.mem.span(module.?), "ot-svg")) {
        @as(*t.SvgHooks, @ptrCast(@alignCast(value orelse return t.err_invalid_argument))).* = x.svg_hooks orelse .{};
        return 0;
    }
    if (std.mem.eql(u8, n, "interpreter-version")) {
        @as(*c_uint, @ptrCast(@alignCast(value orelse return t.err_invalid_argument))).* = 40;
        return 0;
    }
    return t.err_missing_property;
}

pub fn FT_Library_SetLcdFilter(l: ?*anyopaque, filter: c_uint) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    switch (filter) {
        0 => x.lcd_on = false,
        1, 16 => {
            x.lcd = .{ 0x08, 0x4D, 0x56, 0x4D, 0x08 };
            x.lcd_on = true;
        },
        2 => {
            x.lcd = .{ 0x00, 0x55, 0x56, 0x55, 0x00 };
            x.lcd_on = true;
        },
        else => return t.err_invalid_argument,
    }
    return 0;
}

pub fn FT_Library_SetLcdFilterWeights(l: ?*anyopaque, w: ?[*]const u8) callconv(.c) t.Err {
    const x = mem.lib(l orelse return t.err_invalid_library);
    const p = w orelse return t.err_invalid_argument;
    x.lcd = p[0..5].*;
    x.lcd_on = true;
    return 0;
}

pub fn FT_Library_SetLcdGeometry(l: ?*anyopaque, _: ?*const [3]t.Vector) callconv(.c) t.Err {
    return if (l == null) t.err_invalid_library else 0;
}

// FACES

const Origin = union(enum) {
    memory: []const u8,
    path: [*:0]const u8,
    stream: *t.Stream,
};

// Files up to this size are read whole when opened, larger ones read
// as their parts are used:
const whole_max = 4 << 20;

const Opened = struct {
    data: ?[]const u8 = null,
    owned: ?[]u8 = null,
    size: u64 = 0,
    file: ?sys.File = null,
    ext: ?*t.Stream = null,
};

fn isWoff(head: []const u8) bool {
    return head.len >= 4 and (std.mem.eql(u8, head[0..4], "wOFF") or std.mem.eql(u8, head[0..4], "wOF2"));
}

fn readStream(ctx: ?*anyopaque, off: u64, buf: []u8) bool {
    const st: *t.Stream = @ptrCast(@alignCast(ctx.?));
    return st.read.?(st, @intCast(off), buf.ptr, @intCast(buf.len)) == buf.len;
}

fn readFile(ctx: ?*anyopaque, off: u64, buf: []u8) bool {
    const file: *sys.File = @ptrCast(@alignCast(ctx.?));
    return file.readAt(off, buf);
}

fn open(a: std.mem.Allocator, origin: Origin) error{ OutOfMemory, CannotOpen, InvalidStream, InvalidFormat }!Opened {
    var o: Opened = .{};
    errdefer if (o.owned) |b| a.free(b);
    switch (origin) {
        .memory => |m| o.data = m,
        .path => |p| {
            var file = sys.openFile(std.mem.span(p)) catch return error.CannotOpen;
            errdefer file.close();
            o.size = file.size() catch return error.CannotOpen;
            var head: [4]u8 = .{ 0, 0, 0, 0 };
            _ = file.readAt(0, head[0..@min(4, o.size)]);
            if (o.size > whole_max and !isWoff(&head)) {
                o.file = file;
                return o;
            }
            const buf = try a.alloc(u8, @intCast(o.size));
            o.owned = buf;
            if (!file.readAt(0, buf)) return error.CannotOpen;
            file.close();
            o.data = buf;
        },
        .stream => |st| {
            o.ext = st;
            o.size = st.size;
            if (st.read == null) {
                o.data = (st.base orelse return error.InvalidStream)[0..st.size];
                return o;
            }
            var head: [4]u8 = .{ 0, 0, 0, 0 };
            _ = readStream(st, 0, head[0..@min(4, o.size)]);
            if (o.size > whole_max and !isWoff(&head)) return o;
            const buf = try a.alloc(u8, @intCast(o.size));
            o.owned = buf;
            if (!readStream(st, 0, buf)) return error.InvalidStream;
            o.data = buf;
        },
    }
    if (woff.unpack(a, o.data.?) catch return error.InvalidFormat) |sfnt_bytes| {
        if (o.owned) |b| a.free(b);
        o.owned = sfnt_bytes;
        o.data = sfnt_bytes;
    }
    o.size = o.data.?.len;
    return o;
}

fn openFace(lp: ?*anyopaque, origin: Origin, index: c_long, out: ?*?*t.FaceRec) t.Err {
    const o = out orelse return t.err_invalid_argument;
    o.* = null;
    const l = mem.lib(lp orelse return t.err_invalid_library);
    const a = l.gpa();
    const ext: ?*t.Stream = if (origin == .stream) origin.stream else null;
    var opened = open(a, origin) catch |e| {
        const code: t.Err = switch (e) {
            error.OutOfMemory => t.err_out_of_memory,
            error.InvalidStream => t.err_invalid_stream_read,
            error.InvalidFormat => t.err_invalid_format,
            else => t.err_cannot_open,
        };
        return if (ext) |st| closeWith(st, code) else code;
    };
    const f = newFace(l, &opened, index) catch |e| {
        if (opened.owned) |b| a.free(b);
        if (opened.file) |*file| file.close();
        const code: t.Err = switch (e) {
            error.UnknownFormat => t.err_unknown_format,
            error.BadIndex => t.err_invalid_argument,
            error.OutOfMemory => t.err_out_of_memory,
            else => t.err_invalid_format,
        };
        return if (ext) |st| closeWith(st, code) else code;
    };
    if (ext) |st| {
        f.ext = st;
        f.rec.stream = st;
        f.rec.face_flags |= t.face_external_stream;
    }
    o.* = &f.rec;
    return 0;
}

fn closeWith(st: *t.Stream, code: t.Err) t.Err {
    if (st.close) |c| c(st);
    return code;
}

fn newFace(l: *Library, op: *Opened, index: c_long) !*Face {
    const sub: u32 = if (index < 0) 0 else @intCast(index & 0xFFFF);
    const instance: u32 = if (index < 0) 0 else @intCast((index >> 16) & 0x7FFF);
    const f = mem.create(l.memory, Face) orelse return error.OutOfMemory;
    f.* = .{
        .rec = .{},
        .lib = l,
        .font = undefined,
        .vars = .{},
        .slot = .{ .rec = .{ .library = l, .face = undefined } },
        .size0 = .{ .rec = .{ .face = undefined } },
        .os2 = .{},
        .post = .{},
        .file = op.file,
        .source = .{ .size = op.size, .mem = op.data },
    };
    if (op.data == null) {
        if (f.file != null) {
            f.source.ctx = &f.file;
            f.source.read = readFile;
        } else {
            f.source.ctx = op.ext;
            f.source.read = readStream;
        }
    }
    f.font = sfnt.Font.init(l.gpa(), &f.source, sub) catch |e| {
        mem.free(l.memory, f);
        return e;
    };
    const font = &f.font;
    f.owned = op.owned;
    op.owned = null;
    op.file = null;
    errdefer mem.free(l.memory, f);
    errdefer releaseSource(f);
    f.vars = vary.Var.init(font);
    f.os2 = font.tt_os2;
    f.post = font.tt_post;
    f.hhea = font.tt_hhea;
    f.colr = colr.Colr.init(font.colr, font.num_glyphs);
    f.palettes = try cpal.Palettes.init(l.gpa(), font.cpal);
    if (font.kind != .truetype) {
        const e = font.outlines.?;
        f.cff = try cff.Cff.init(l.gpa(), &f.source, e.off, e.len, font.kind == .cff2, font.upem);
        const n = f.cff.?.glyphCount();
        font.num_glyphs = if (font.num_glyphs == 0) n else @min(font.num_glyphs, n);
    }
    errdefer freeParts(f);
    f.sbit = try sbit.Sbit.init(l.gpa(), font);
    f.svg = try svg.Table.init(l.gpa(), font);
    if (f.sbit) |*b| try b.buildSizes(l.gpa(), font);
    // FreeType ignores the outlines of CBLC / CBDT fonts:
    f.has_outline = (font.glyf != null or font.outlines != null) and
        font.entry(t.tag("CBLC")) == null and font.entry(t.tag("CBDT")) == null;
    const r = &f.rec;
    r.num_faces = @intCast(font.num_faces);
    r.face_index = index;
    r.memory = l.memory;
    f.stream = .{ .base = if (op.data) |d| @constCast(d.ptr) else null, .size = @intCast(f.source.size), .memory = l.memory };
    r.stream = &f.stream;
    r.glyph = &f.slot.rec;
    f.slot.rec.face = r;
    f.size0.rec.face = r;
    r.size = &f.size0.rec;
    r.num_glyphs = @intCast(font.num_glyphs);
    r.units_per_EM = font.upem;
    r.bbox = .{ .xMin = font.tt_head.xMin, .yMin = font.tt_head.yMin, .xMax = font.tt_head.xMax, .yMax = font.tt_head.yMax };
    r.face_flags = t.face_sfnt | t.face_horizontal | t.face_hinter;
    if (f.has_outline) {
        // with sbix bitmaps a bitmap font, as FreeType has it:
        r.face_flags |= if (font.entry(t.tag("sbix")) != null) t.face_sbix else t.face_scalable;
    }
    if (f.sbit) |*b| {
        if (b.kind != .eblc) r.face_flags |= t.face_color;
        if (b.overlay) r.face_flags |= t.face_sbix_overlay;
        if (b.sizes.len != 0) {
            r.face_flags |= t.face_fixed_sizes;
            r.num_fixed_sizes = @intCast(b.sizes.len);
            r.available_sizes = b.sizes.ptr;
        }
    }
    if (r.face_flags & (t.face_fixed_sizes | t.face_scalable) == 0) r.face_flags |= t.face_scalable;
    if (font.num_vmetrics != 0) r.face_flags |= t.face_vertical;
    if (font.hasKern()) r.face_flags |= t.face_kerning;
    if (font.tt_post.isFixedPitch != 0) r.face_flags |= t.face_fixed_width;
    if (hasNames(f)) r.face_flags |= t.face_glyph_names;
    if (f.colr != null) r.face_flags |= t.face_color;
    if (f.svg != null) r.face_flags |= t.face_svg | t.face_color;
    if (f.vars.axis_count != 0) {
        r.face_flags |= t.face_multiple_masters;
        r.style_flags |= @as(c_long, f.vars.instance_count) << 16;
    }
    if (f.has_outline and font.hasOs2()) {
        const fs = font.tt_os2.fsSelection;
        if (fs & 0x201 != 0) r.style_flags |= t.style_italic;
        if (fs & 0x20 != 0) r.style_flags |= t.style_bold;
    } else {
        const ms = font.tt_head.Mac_Style;
        if (ms & 2 != 0) r.style_flags |= t.style_italic;
        if (ms & 1 != 0) r.style_flags |= t.style_bold;
    }
    for (0..f.vars.axis_count) |i| f.design[i] = f.vars.axis(i).def;
    if (instance != 0 and instance <= f.vars.instance_count) {
        for (0..f.vars.axis_count) |i| f.design[i] = f.vars.instanceCoord(instance - 1, i);
        applyDesign(f);
    }
    setMetrics(f);
    try buildCharmaps(f);
    try setNames(f, instance);
    f.next = @ptrCast(@alignCast(l.faces));
    l.faces = f;
    return f;
}

// Bitmap fonts (not scalable, no sbix) have no face metrics in FreeType
pub fn setMetrics(f: *Face) void {
    const r = &f.rec;
    if (r.face_flags & (t.face_scalable | t.face_sbix) == 0) {
        r.units_per_EM = 0;
        r.bbox = .{};
        r.ascender = 0;
        r.descender = 0;
        r.height = 0;
        r.max_advance_width = 0;
        r.max_advance_height = 0;
        r.underline_position = 0;
        r.underline_thickness = 0;
        return;
    }
    const h = &f.hhea;
    var asc: i32 = h.Ascender;
    var desc: i32 = h.Descender;
    var gap: i32 = h.Line_Gap;
    if (f.font.hasOs2() and f.os2.fsSelection & 128 != 0) {
        // USE_TYPO_METRICS:
        asc = f.os2.sTypoAscender;
        desc = f.os2.sTypoDescender;
        gap = f.os2.sTypoLineGap;
    } else if (asc == 0 and desc == 0 and f.font.hasOs2()) {
        asc = f.os2.sTypoAscender;
        desc = f.os2.sTypoDescender;
        gap = f.os2.sTypoLineGap;
        if (asc == 0 and desc == 0) {
            asc = f.os2.usWinAscent;
            desc = -@as(i32, f.os2.usWinDescent);
            gap = 0;
        }
    }
    r.ascender = @truncate(asc);
    r.descender = @truncate(desc);
    r.height = @truncate(asc - desc + gap);
    r.max_advance_width = @bitCast(h.advance_Width_Max);
    r.max_advance_height = if (f.font.num_vmetrics != 0) @bitCast(f.font.tt_vhea.advance_Width_Max) else r.height;
    r.underline_position = @truncate(@as(i32, f.post.underlinePosition) - @divTrunc(@as(i32, f.post.underlineThickness), 2));
    r.underline_thickness = f.post.underlineThickness;
}

fn buildCharmaps(f: *Face) !void {
    const a = f.gpa();
    const n = f.font.cmapCount();
    var count: usize = 0;
    for (0..n) |i| {
        if (f.font.cmapAt(i) != null) count += 1;
    }
    // the encoding of the CFF itself, as a format 6 table:
    var enc = if (f.cff) |*c| c.encoding() else null;
    if (enc) |e| if (std.mem.allEqual(u16, e.codes, 0)) {
        enc = null;
    };
    if (enc) |e| {
        const d = try a.alloc(u8, 10 + 2 * 256);
        @memset(d[0..10], 0);
        d[8] = 1;
        for (e.codes, 0..) |g, i| std.mem.writeInt(u16, d[10 + 2 * i ..][0..2], g, .big);
        f.enc_table = d;
        count += 1;
    }
    f.maps = try a.alloc(CharMap, count);
    f.map_ptrs = try a.alloc(*t.CharMapRec, count);
    var k: usize = 0;
    for (0..n) |i| {
        const c = f.font.cmapAt(i) orelse continue;
        f.maps[k] = .{ .rec = .{ .face = &f.rec, .encoding = sfnt.encodingOf(c), .platform_id = c.platform, .encoding_id = c.encoding }, .cmap = c };
        f.map_ptrs[k] = &f.maps[k].rec;
        k += 1;
    }
    if (enc) |e| {
        const kinds = [_]c_uint{ t.enc_adobe_standard, t.enc_adobe_expert, t.enc_adobe_custom };
        const c: sfnt.Cmap = .{ .platform = 7, .encoding = e.kind, .format = 6, .language = 0, .data = f.enc_table };
        f.maps[k] = .{ .rec = .{ .face = &f.rec, .encoding = kinds[e.kind], .platform_id = 7, .encoding_id = e.kind }, .cmap = c, .synthetic = true };
        f.map_ptrs[k] = &f.maps[k].rec;
    }
    f.rec.num_charmaps = @intCast(count);
    f.rec.charmaps = if (count != 0) f.map_ptrs.ptr else null;
    f.rec.charmap = unicodeMap(f);
}

pub fn unicodeMap(f: *Face) ?*t.CharMapRec {
    var best: ?*t.CharMapRec = null;
    for (f.maps) |*m| {
        if (m.rec.encoding != t.enc_unicode) continue;
        if (m.cmap.format == 12 or m.cmap.format == 13) return &m.rec;
        if (best == null and m.cmap.format != 14) best = &m.rec;
    }
    return best;
}

fn ascii(a: std.mem.Allocator, n: sfnt.Font.Name) ![:0]u8 {
    const wide = n.platform == 0 or n.platform == 3;
    const len = if (wide) n.bytes.len / 2 else n.bytes.len;
    const s = try a.allocSentinel(u8, len, 0);
    for (s, 0..) |*c, i| {
        const v: u16 = if (wide) sfnt.u16At(n.bytes, 2 * i) else n.bytes[i];
        c.* = if (v >= 32 and v < 127) @intCast(v) else '?';
    }
    return s;
}

fn nameString(f: *Face, ids: []const u16) !?[:0]u8 {
    for (ids) |id| {
        if (f.font.findName(id)) |n| return try ascii(f.gpa(), n);
    }
    return null;
}

fn setNames(f: *Face, instance: u32) !void {
    const a = f.gpa();
    const r = &f.rec;
    f.family = try nameString(f, &.{ 16, 1 });
    if (instance != 0 and instance <= f.vars.instance_count) {
        f.style = try nameString(f, &.{f.vars.instanceName(instance - 1)});
    }
    if (f.style == null) f.style = try nameString(f, &.{ 17, 2 });
    if (f.style == null) {
        const s: []const u8 = switch (r.style_flags & 3) {
            1 => "Italic",
            2 => "Bold",
            3 => "Bold Italic",
            else => "Regular",
        };
        f.style = try a.dupeZ(u8, s);
    }
    f.psname = try nameString(f, &.{6});
    r.family_name = if (f.family) |s| s.ptr else null;
    r.style_name = if (f.style) |s| s.ptr else null;
}

fn freeParts(f: *Face) void {
    const a = f.gpa();
    f.slot.dropBitmap();
    f.slot.g.deinit(a);
    f.slot.subs.deinit(a);
    a.free(f.slot.pts);
    a.free(f.slot.tags);
    a.free(f.slot.ends);
    a.free(f.maps);
    a.free(f.map_ptrs);
    a.free(f.vs_buf);
    a.free(f.enc_table);
    f.palettes.deinit(a);
    if (f.sbit) |*b| b.deinit(a);
    if (f.slot.svg_data) |d| a.free(d);
    if (f.family) |s| a.free(s);
    if (f.style) |s| a.free(s);
    if (f.psname) |s| a.free(s);
}

// COLOR

pub fn colrOf(r: ?*t.FaceRec) ?*const colr.Colr {
    const f = faceOf(r) orelse return null;
    return if (f.colr) |*c| c else null;
}

pub fn paletteOf(r: ?*t.FaceRec) []const colr.Color {
    const f = faceOf(r) orelse return &.{};
    return f.palettes.current;
}

pub fn coordsOf(r: ?*t.FaceRec) []const i16 {
    const f = faceOf(r) orelse return &.{};
    return f.coordsSlice();
}

pub fn rootTransformOf(r: ?*t.FaceRec) struct { m: t.Matrix, d: t.Vector } {
    const f = faceOf(r) orelse return .{ .m = t.identity, .d = .{} };
    const m = f.scaleOf();
    var x: t.Matrix = .{ .xx = m.x_scale, .xy = 0, .yx = 0, .yy = m.y_scale };
    calc.FT_Matrix_Multiply(&f.matrix, &x);
    return .{ .m = x, .d = f.delta };
}

pub fn scaleOf2(r: ?*t.FaceRec) struct { x: t.Fixed, y: t.Fixed } {
    const f = faceOf(r) orelse return .{ .x = 0, .y = 0 };
    const m = f.scaleOf();
    return .{ .x = m.x_scale, .y = m.y_scale };
}

fn colorOutline(ctx: *anyopaque, gid: u32, out: *glyf.Glyph) anyerror!void {
    const f: *Face = @ptrCast(@alignCast(ctx));
    if (gid >= f.font.num_glyphs) return error.InvalidGlyph;
    _ = try loadInto(f, gid, out);
}

pub fn hasNames(f: *const Face) bool {
    if (f.font.hasNames()) return true;
    return if (f.cff) |*c| c.glyphName(0) != null else false;
}

pub fn glyphName(f: *const Face, gid: u32) ?[]const u8 {
    if (f.font.hasNames()) return f.font.glyphName(gid);
    return if (f.cff) |*c| c.glyphName(gid) else null;
}

fn releaseSource(f: *Face) void {
    const a = f.gpa();
    if (f.cff) |*c| c.deinit(a);
    f.cff = null;
    f.font.deinit(a);
    if (f.owned) |b| a.free(b);
    f.owned = null;
    if (f.file) |*file| file.close();
    f.file = null;
}

fn destroyFace(f: *Face) void {
    const l = f.lib;
    var p: *?*anyopaque = &l.faces;
    while (p.*) |q| {
        const x: *Face = @ptrCast(@alignCast(q));
        if (x == f) {
            p.* = f.next;
            break;
        }
        p = @ptrCast(&x.next);
    }
    if (f.rec.generic.finalizer) |fin| fin(&f.rec);
    if (f.slot.rec.generic.finalizer) |fin| fin(&f.slot.rec);
    while (f.size0.next) |s| {
        f.size0.next = s.next;
        if (s.rec.generic.finalizer) |fin| fin(&s.rec);
        mem.free(l.memory, s);
    }
    if (f.size0.rec.generic.finalizer) |fin| fin(&f.size0.rec);
    freeParts(f);
    releaseSource(f);
    if (f.ext) |st| {
        if (st.close) |c| c(st);
    }
    mem.free(l.memory, f);
}

pub fn FT_New_Face(l: ?*anyopaque, p: ?[*:0]const u8, index: c_long, out: ?*?*t.FaceRec) callconv(.c) t.Err {
    return openFace(l, .{ .path = p orelse return t.err_invalid_argument }, index, out);
}

pub fn FT_New_Memory_Face(l: ?*anyopaque, base: ?[*]const u8, size: c_long, index: c_long, out: ?*?*t.FaceRec) callconv(.c) t.Err {
    const b = base orelse return t.err_invalid_argument;
    if (size < 0) return t.err_invalid_argument;
    return openFace(l, .{ .memory = b[0..@intCast(size)] }, index, out);
}

pub fn FT_Open_Face(l: ?*anyopaque, args: ?*const t.OpenArgs, index: c_long, out: ?*?*t.FaceRec) callconv(.c) t.Err {
    const x = args orelse return t.err_invalid_argument;
    if (x.flags & t.open_memory != 0) {
        const b = x.memory_base orelse return t.err_invalid_argument;
        if (x.memory_size < 0) return t.err_invalid_argument;
        return openFace(l, .{ .memory = b[0..@intCast(x.memory_size)] }, index, out);
    }
    if (x.flags & t.open_stream != 0) {
        return openFace(l, .{ .stream = x.stream orelse return t.err_invalid_stream }, index, out);
    }
    if (x.flags & t.open_pathname != 0) {
        return openFace(l, .{ .path = x.pathname orelse return t.err_invalid_argument }, index, out);
    }
    return t.err_invalid_argument;
}

pub fn FT_Attach_File(_: ?*t.FaceRec, _: ?[*:0]const u8) callconv(.c) t.Err {
    return t.err_unimplemented;
}

pub fn FT_Attach_Stream(_: ?*t.FaceRec, _: ?*const t.OpenArgs) callconv(.c) t.Err {
    return t.err_unimplemented;
}

pub fn FT_Reference_Face(r: ?*t.FaceRec) callconv(.c) t.Err {
    (faceOf(r) orelse return t.err_invalid_face).refs += 1;
    return 0;
}

pub fn FT_Done_Face(r: ?*t.FaceRec) callconv(.c) t.Err {
    const f = faceOf(r) orelse return t.err_invalid_face;
    f.refs -= 1;
    if (f.refs == 0) destroyFace(f);
    return 0;
}

pub fn FT_Face_Properties(r: ?*t.FaceRec, _: c_uint, _: ?[*]t.Parameter) callconv(.c) t.Err {
    return if (r == null) t.err_invalid_face else 0;
}

// SIZES

pub fn FT_New_Size(r: ?*t.FaceRec, out: ?*?*t.SizeRec) callconv(.c) t.Err {
    const f = faceOf(r) orelse return t.err_invalid_face;
    const o = out orelse return t.err_invalid_argument;
    const s = mem.create(f.lib.memory, Size) orelse return t.err_out_of_memory;
    s.* = .{ .rec = .{ .face = &f.rec }, .next = f.size0.next };
    f.size0.next = s;
    o.* = &s.rec;
    return 0;
}

pub fn FT_Done_Size(sr: ?*t.SizeRec) callconv(.c) t.Err {
    const r = sr orelse return t.err_invalid_size;
    const f = Face.of(r.face);
    if (r == &f.size0.rec) return t.err_invalid_size;
    const s = Size.of(r);
    var p = &f.size0.next;
    while (p.*) |q| : (p = &q.next) {
        if (q == s) {
            p.* = s.next;
            break;
        }
    } else return t.err_invalid_size;
    if (f.rec.size == r) f.rec.size = &f.size0.rec;
    if (r.generic.finalizer) |fin| fin(r);
    mem.free(f.lib.memory, s);
    return 0;
}

pub fn FT_Activate_Size(sr: ?*t.SizeRec) callconv(.c) t.Err {
    const r = sr orelse return t.err_invalid_size;
    r.face.size = r;
    return 0;
}

pub fn FT_Select_Size(r: ?*t.FaceRec, index: c_int) callconv(.c) t.Err {
    const f = faceOf(r) orelse return t.err_invalid_face;
    if (f.rec.face_flags & t.face_fixed_sizes == 0) return t.err_invalid_face;
    if (index < 0 or index >= f.rec.num_fixed_sizes) return t.err_invalid_argument;
    const sr = f.rec.size orelse return t.err_invalid_size;
    return selectStrike(f, Size.of(sr), @intCast(index));
}

// An available size as the face size: metrics of scaled outlines at
// its ppem, else the strike metrics
fn selectStrike(f: *Face, sz: *Size, index: u32) t.Err {
    const b = &f.sbit.?;
    const m = &sz.rec.metrics;
    sz.strike = index;
    if (f.rec.face_flags & t.face_scalable != 0) {
        const bs = b.sizes[index];
        m.x_ppem = @truncate(@as(u64, @intCast(bs.x_ppem + 32)) >> 6);
        m.y_ppem = @truncate(@as(u64, @intCast(bs.y_ppem + 32)) >> 6);
        m.x_scale = calc.divFix(bs.x_ppem, f.rec.units_per_EM);
        m.y_scale = calc.divFix(bs.y_ppem, f.rec.units_per_EM);
        scaledMetrics(f, m);
        return 0;
    }
    m.* = b.strikeMetrics(f.gpa(), &f.font, b.map[index]) catch |e| {
        sz.strike = null;
        return sbit.errCode(e);
    };
    return 0;
}

// FT_Match_Size: the available size of exactly the nominal size asked
fn matchStrike(f: *Face, q: *const t.SizeRequest) ?u32 {
    if (q.type != t.size_nominal) return null;
    var w = reqDim(q.width, q.horiResolution);
    var h = reqDim(q.height, q.vertResolution);
    if (q.width != 0 and q.height == 0) h = w else if (q.width == 0 and q.height != 0) w = h;
    w = calc.pixRound(w);
    h = calc.pixRound(h);
    if (w == 0 or h == 0) return null;
    for (f.sbit.?.sizes, 0..) |bs, i| {
        if (h == calc.pixRound(bs.y_ppem) and w == calc.pixRound(bs.x_ppem)) return @intCast(i);
    }
    return null;
}

fn scaledMetrics(f: *Face, m: *t.SizeMetrics) void {
    const fr = &f.rec;
    m.ascender = calc.pixCeil(calc.mulFix(fr.ascender, m.y_scale));
    m.descender = calc.pixFloor(calc.mulFix(fr.descender, m.y_scale));
    m.height = calc.pixRound(calc.mulFix(fr.height, m.y_scale));
    m.max_advance = calc.pixRound(calc.mulFix(fr.max_advance_width, m.x_scale));
}

fn reqDim(v: c_long, res: c_uint) i64 {
    return if (res != 0) @divTrunc(@as(i64, v) * res + 36, 72) else v;
}

pub fn FT_Request_Size(r: ?*t.FaceRec, rq: ?*const t.SizeRequest) callconv(.c) t.Err {
    const f = faceOf(r) orelse return t.err_invalid_face;
    const q = rq orelse return t.err_invalid_argument;
    if (q.width < 0 or q.height < 0 or q.type > t.size_scales) return t.err_invalid_argument;
    const sr = f.rec.size orelse return t.err_invalid_size;
    const m = &sr.metrics;
    const fr = &f.rec;
    if (fr.face_flags & t.face_fixed_sizes != 0) {
        if (matchStrike(f, q)) |i| return selectStrike(f, Size.of(sr), i);
    }
    Size.of(sr).strike = null;
    if (fr.face_flags & t.face_scalable == 0) {
        m.* = .{ .x_scale = 1 << 16, .y_scale = 1 << 16 };
        return t.err_invalid_pixel_size;
    }
    var xs: i64 = 0;
    var ys: i64 = 0;
    if (q.type == t.size_scales) {
        xs = q.width;
        ys = q.height;
        if (xs == 0) xs = ys else if (ys == 0) ys = xs;
    } else {
        var w: i64 = fr.units_per_EM;
        var h: i64 = fr.units_per_EM;
        switch (q.type) {
            t.size_real_dim => {
                h = @as(i64, fr.ascender) - fr.descender;
                w = h;
            },
            t.size_bbox => {
                w = fr.bbox.xMax - fr.bbox.xMin;
                h = fr.bbox.yMax - fr.bbox.yMin;
            },
            t.size_cell => {
                w = fr.max_advance_width;
                h = @as(i64, fr.ascender) - fr.descender;
            },
            else => {},
        }
        if (w <= 0) w = 1;
        if (h <= 0) h = 1;
        const sw = reqDim(q.width, q.horiResolution);
        const sh = reqDim(q.height, q.vertResolution);
        if (q.width != 0) xs = calc.divFix(sw, w);
        if (q.height != 0) ys = calc.divFix(sh, h);
        if (q.width == 0) xs = ys else if (q.height == 0) ys = xs;
        if (q.type == t.size_cell and q.width != 0 and q.height != 0) {
            xs = @min(xs, ys);
            ys = xs;
        }
    }
    if (xs <= 0 or ys <= 0) return t.err_invalid_pixel_size;
    const sw = calc.mulFix(fr.units_per_EM, xs);
    const sh = calc.mulFix(fr.units_per_EM, ys);
    m.x_scale = @truncate(xs);
    m.y_scale = @truncate(ys);
    m.x_ppem = @truncate(@as(u64, @intCast(@max(0, (@as(i64, sw) + 32) >> 6))));
    m.y_ppem = @truncate(@as(u64, @intCast(@max(0, (@as(i64, sh) + 32) >> 6))));
    scaledMetrics(f, m);
    return 0;
}

pub fn FT_Set_Char_Size(r: ?*t.FaceRec, w_in: c_long, h_in: c_long, hr_in: c_uint, vr_in: c_uint) callconv(.c) t.Err {
    var w = if (w_in == 0) h_in else w_in;
    var h = if (h_in == 0) w_in else h_in;
    w = @max(w, 64);
    h = @max(h, 64);
    var hr = if (hr_in == 0) vr_in else hr_in;
    var vr = if (vr_in == 0) hr_in else vr_in;
    if (hr == 0) hr = 72;
    if (vr == 0) vr = 72;
    const q: t.SizeRequest = .{ .type = t.size_nominal, .width = w, .height = h, .horiResolution = hr, .vertResolution = vr };
    return FT_Request_Size(r, &q);
}

pub fn FT_Set_Pixel_Sizes(r: ?*t.FaceRec, w_in: c_uint, h_in: c_uint) callconv(.c) t.Err {
    var w = if (w_in == 0) h_in else w_in;
    var h = if (h_in == 0) w_in else h_in;
    w = std.math.clamp(w, 1, 0xFFFF);
    h = std.math.clamp(h, 1, 0xFFFF);
    const q: t.SizeRequest = .{ .type = t.size_nominal, .width = @as(c_long, @intCast(w)) << 6, .height = @as(c_long, @intCast(h)) << 6, .horiResolution = 0, .vertResolution = 0 };
    return FT_Request_Size(r, &q);
}

// TRANSFORM

pub fn FT_Set_Transform(r: ?*t.FaceRec, m: ?*const t.Matrix, d: ?*const t.Vector) callconv(.c) void {
    const f = faceOf(r) orelse return;
    f.matrix = if (m) |x| x.* else t.identity;
    f.delta = if (d) |x| x.* else .{};
    f.transformed = f.delta.x != 0 or f.delta.y != 0 or !std.meta.eql(f.matrix, t.identity);
}

pub fn FT_Get_Transform(r: ?*t.FaceRec, m: ?*t.Matrix, d: ?*t.Vector) callconv(.c) void {
    const f = faceOf(r) orelse return;
    if (m) |x| x.* = f.matrix;
    if (d) |x| x.* = f.delta;
}

// VARIATIONS (the coordinates set; the API is in info.zig)

pub fn applyDesign(f: *Face) void {
    const n = f.vars.axis_count;
    f.vars.normalize(f.design[0..n], f.coords[0..n]);
    f.varied = false;
    f.zones = null;
    for (f.coords[0..n]) |c| if (c != 0) {
        f.varied = true;
    };
    if (f.varied) f.rec.face_flags |= t.face_variation else f.rec.face_flags &= ~t.face_variation;
    f.os2 = f.font.tt_os2;
    f.post = f.font.tt_post;
    f.hhea = f.font.tt_hhea;
    if (f.varied and f.vars.mvar.len != 0) {
        const c = f.coordsSlice();
        const v = &f.vars;
        const asc = mv(v, "hasc", c);
        const desc = mv(v, "hdsc", c);
        const gap = mv(v, "hlgp", c);
        f.os2.sTypoAscender +%= asc;
        f.os2.sTypoDescender +%= desc;
        f.os2.sTypoLineGap +%= gap;
        f.hhea.Ascender +%= asc;
        f.hhea.Descender +%= desc;
        f.hhea.Line_Gap +%= gap;
        f.hhea.caret_Slope_Rise +%= mv(v, "hcrs", c);
        f.hhea.caret_Slope_Run +%= mv(v, "hcrn", c);
        f.hhea.caret_Offset +%= mv(v, "hcof", c);
        f.os2.usWinAscent +%= @bitCast(mv(v, "hcla", c));
        f.os2.usWinDescent +%= @bitCast(mv(v, "hcld", c));
        f.os2.sxHeight +%= mv(v, "xhgt", c);
        f.os2.sCapHeight +%= mv(v, "cpht", c);
        f.os2.yStrikeoutSize +%= mv(v, "strs", c);
        f.os2.yStrikeoutPosition +%= mv(v, "stro", c);
        f.post.underlinePosition +%= mv(v, "undo", c);
        f.post.underlineThickness +%= mv(v, "unds", c);
    }
    setMetrics(f);
}

fn mv(v: *const vary.Var, comptime name: *const [4]u8, c: []const i16) i16 {
    return @intFromFloat(@round(v.metricDelta(t.tag(name), c)));
}

// GLYPHS

pub fn FT_Get_Char_Index(r: ?*t.FaceRec, code: c_ulong) callconv(.c) c_uint {
    const f = faceOf(r) orelse return 0;
    const cm = f.rec.charmap orelse return 0;
    const m: *CharMap = @fieldParentPtr("rec", cm);
    if (code > std.math.maxInt(u32)) return 0;
    const g = sfnt.lookup(m.cmap, @intCast(code));
    return if (g < f.font.num_glyphs) g else 0;
}

pub fn FT_Load_Char(r: ?*t.FaceRec, code: c_ulong, flags: i32) callconv(.c) t.Err {
    const f = faceOf(r) orelse return t.err_invalid_face;
    const g: c_uint = if (f.rec.charmap != null) FT_Get_Char_Index(r, code) else @truncate(code);
    return FT_Load_Glyph(r, g, flags);
}

fn round26(v: f32) c_long {
    return @intFromFloat(@round(std.math.clamp(v, -1e9, 1e9)));
}

// The points of the glyph in font units and its phantom points:
pub fn loadUnits(f: *Face, gid: u32) !glyf.Phantom {
    return loadInto(f, gid, &f.slot.g);
}

fn loadInto(f: *Face, gid: u32, g: *glyf.Glyph) !glyf.Phantom {
    g.reset();
    if (f.cff) |*c| {
        try c.load(f.gpa(), gid, f.coordsSlice(), g);
        var y_max: f32 = 0;
        for (g.pts.items, 0..) |p, i| y_max = if (i == 0) p[1] else @max(y_max, p[1]);
        const adv: f32 = @floatFromInt(f.font.hMetric(gid).advance);
        var top: f32 = undefined;
        var vadv: f32 = undefined;
        if (f.font.vMetric(gid)) |v| {
            top = y_max + @as(f32, @floatFromInt(v.bearing));
            vadv = @floatFromInt(v.advance);
        } else {
            top = @floatFromInt(f.rec.ascender);
            vadv = @floatFromInt(@as(i32, f.rec.ascender) - f.rec.descender);
        }
        return .{ .{ 0, 0 }, .{ adv, 0 }, .{ 0, top }, .{ 0, top - vadv } };
    }
    const l: glyf.Loader = .{ .a = f.gpa(), .font = &f.font, .vars = &f.vars, .coords = f.coordsSlice() };
    return l.load(gid, g);
}

fn extent(f: *Face, cm: *const CharMap, ch: u32) ?[2]f32 {
    const gid = sfnt.lookup(cm.cmap, ch);
    if (gid == 0 or gid >= f.font.num_glyphs) return null;
    _ = loadUnits(f, gid) catch return null;
    var r: ?[2]f32 = null;
    for (f.slot.g.pts.items, f.slot.g.tags.items) |p, tg| {
        if (tg & 1 == 0) continue;
        r = if (r) |v| .{ @min(v[0], p[1]), @max(v[1], p[1]) } else .{ p[1], p[1] };
    }
    return r;
}

// The heights of x, H, h, and p, and the overshoots of o and O:
fn zonesOf(f: *Face) *const hint.Zones {
    if (f.zones) |*z| return z;
    var z: hint.Zones = .{};
    if (unicodeMap(f)) |u| {
        const cm: *const CharMap = @fieldParentPtr("rec", u);
        const x = extent(f, cm, 'x');
        const o = extent(f, cm, 'o');
        const cap = extent(f, cm, 'H');
        const round_cap = extent(f, cm, 'O');
        const asc = extent(f, cm, 'h') orelse extent(f, cm, 'd');
        const desc = extent(f, cm, 'p');
        if (x) |v| z.add(.{ .flat = v[1], .over = if (o) |w| w[1] else v[1], .top = true, .xheight = true });
        if (cap) |v| z.add(.{ .flat = v[1], .over = if (round_cap) |w| w[1] else v[1], .top = true });
        if (asc) |v| z.add(.{ .flat = v[1], .over = v[1], .top = true });
        z.add(.{ .flat = 0, .over = if (o) |w| @min(0, w[0]) else 0, .top = false });
        if (desc) |v| z.add(.{ .flat = v[0], .over = v[0], .top = false });
    }
    f.zones = z;
    return &f.zones.?;
}

// Strokes widened a little at small sizes:
fn darkening(ppem: f32) t.Pos {
    return @intFromFloat(@round(std.math.clamp((40 - ppem) / 30, 0, 1) * 24));
}

pub fn FT_Load_Glyph(r: ?*t.FaceRec, gid: c_uint, flags_in: i32) callconv(.c) t.Err {
    const f = faceOf(r) orelse return t.err_invalid_face;
    var flags = flags_in;
    if (flags & t.load_no_recurse != 0) flags |= t.load_no_scale | t.load_ignore_transform;
    if (flags & t.load_no_scale != 0) flags = (flags | t.load_no_hinting | t.load_no_bitmap) & ~t.load_render;
    if (flags & t.load_bitmap_metrics_only != 0) flags &= ~t.load_render;
    if (gid >= f.font.num_glyphs) return t.err_invalid_argument;
    const slot = &f.slot;
    const s = &slot.rec;
    slot.dropBitmap();
    slot.color = null;
    if (slot.svg_data) |d| f.gpa().free(d);
    slot.svg_data = null;
    // Slot clearing in FreeType leaves num_grays as it was:
    s.* = .{ .library = f.lib, .face = &f.rec, .generic = s.generic, .glyph_index = gid, .bitmap = .{ .num_grays = s.bitmap.num_grays } };
    // The strike bitmap where the size is one (not for variations):
    const scalable = f.rec.face_flags & t.face_scalable != 0;
    if (f.rec.size) |sr| if (Size.of(sr).strike) |strike| {
        if (!(flags & t.load_no_bitmap != 0 and scalable) and !f.varied) {
            if (loadBitmap(f, strike, gid, flags)) |e| {
                if (!scalable) return e;
                slot.dropBitmap();
                s.* = .{ .library = f.lib, .face = &f.rec, .generic = s.generic, .glyph_index = gid, .bitmap = .{ .num_grays = s.bitmap.num_grays } };
            } else return 0;
        }
    };
    if (flags & t.load_sbits_only != 0) return t.err_invalid_argument;
    // The SVG document with FT_LOAD_COLOR, where a program set the
    // hooks to draw it (without them COLR or the outline instead):
    if (f.svg != null and f.lib.svg_hooks != null and flags & t.load_no_svg == 0 and flags & t.load_color != 0) {
        if (loadSvg(f, gid, flags)) |e| return e;
    }
    if (flags & t.load_svg_only != 0) return t.err_invalid_argument;
    if (flags & t.load_no_recurse != 0 and f.font.kind == .truetype) {
        const comp = glyf.components(f.gpa(), &f.font, gid, &slot.subs) catch return t.err_out_of_memory;
        if (comp) {
            const h = f.font.hMetric(gid);
            s.format = t.format_composite;
            s.num_subglyphs = @intCast(slot.subs.items.len);
            s.subglyphs = slot.subs.items.ptr;
            s.metrics.horiAdvance = h.advance;
            s.metrics.horiBearingX = h.bearing;
            s.linearHoriAdvance = h.advance;
            s.advance.x = h.advance;
            return 0;
        }
    }
    const metrics = f.scaleOf();
    const unscaled = flags & t.load_no_scale != 0;
    if (!unscaled and metrics.x_scale == 0) return t.err_invalid_size;
    const hinted = flags & t.load_no_hinting == 0;
    const zones: ?*const hint.Zones = if (hinted) zonesOf(f) else null;
    const pp = loadUnits(f, gid) catch |e| return switch (e) {
        error.OutOfMemory => t.err_out_of_memory,
        else => t.err_invalid_outline,
    };
    const g = &slot.g;
    const n = g.pts.items.len;
    slot.reserve(n, g.ends.items.len) catch return t.err_out_of_memory;
    const fx: f32 = if (unscaled) 1 else @as(f32, @floatFromInt(metrics.x_scale)) / 65536;
    const fy: f32 = if (unscaled) 1 else @as(f32, @floatFromInt(metrics.y_scale)) / 65536;
    const shift = pp[0][0];
    if (unscaled and f.cff != null) {
        for (g.pts.items, slot.pts[0..n]) |p, *v| v.* = .{ .x = @intFromFloat(@floor(p[0])), .y = @intFromFloat(@floor(p[1])) };
    } else for (g.pts.items, slot.pts[0..n]) |p, *v| v.* = .{ .x = round26((p[0] - shift) * fx), .y = round26(p[1] * fy) };
    @memcpy(slot.tags[0..n], g.tags.items);
    for (g.ends.items, slot.ends[0..g.ends.items.len]) |e, *o| o.* = e;
    s.outline = .{
        .n_points = @intCast(n),
        .n_contours = @intCast(g.ends.items.len),
        .points = slot.pts.ptr,
        .tags = slot.tags.ptr,
        .contours = slot.ends.ptr,
        .flags = if (g.overlap) t.outline_overlap else 0,
    };
    var adv_u = @round(pp[1][0] - pp[0][0]);
    if (f.varied) {
        if (f.vars.advanceDelta(gid, f.coordsSlice())) |d| adv_u = @as(f32, @floatFromInt(f.font.hMetric(gid).advance)) + @round(d);
    }
    if (hinted and n != 0) {
        const hg: hint.Glyph = .{
            .pts = slot.pts[0..n],
            .tags = slot.tags[0..n],
            .ends = slot.ends[0..g.ends.items.len],
            .truetype = outline.orientation(&s.outline) != t.orientation_postscript,
            .em = fy * @as(f32, @floatFromInt(f.font.upem)),
        };
        const a = f.gpa();
        const mono = t.targetMode(flags) == t.render_mono or flags & t.load_monochrome != 0;
        hint.hint(a, hg, 1, zones, fy, 0, mono) catch return t.err_out_of_memory;
        if (mono) {
            hint.hint(a, hg, 0, null, fx, adv_u * fx, true) catch return t.err_out_of_memory;
        } else if (f.lib.darken) {
            _ = outline.FT_Outline_EmboldenXY(&s.outline, darkening(hg.em / 64), 0);
        }
    }
    const vadv_u = @round(pp[2][1] - pp[3][1]);
    var adv = round26(adv_u * fx);
    var vadv = round26(vadv_u * fy);
    const linear = if (unscaled or flags & t.load_linear_design != 0) 1 else @as(f32, @floatFromInt(metrics.x_scale)) / 64;
    const vlinear = if (unscaled or flags & t.load_linear_design != 0) 1 else @as(f32, @floatFromInt(metrics.y_scale)) / 64;
    s.linearHoriAdvance = round26(adv_u * linear);
    s.linearVertAdvance = round26(vadv_u * vlinear);
    const box = path.cbox(&s.outline);
    var m: t.GlyphMetrics = .{
        .horiBearingX = box.xMin,
        .horiBearingY = box.yMax,
        .width = box.xMax - box.xMin,
        .height = box.yMax - box.yMin,
    };
    if (n == 0) m = .{};
    const top_u: f32 = pp[2][1];
    m.vertBearingY = round26(top_u * fy) - box.yMax;
    if (flags & t.load_no_hinting == 0) {
        const left = calc.pixFloor(m.horiBearingX);
        const top = calc.pixCeil(m.horiBearingY);
        const right = calc.pixCeil(m.horiBearingX + m.width);
        const bottom = calc.pixFloor(m.horiBearingY - m.height);
        m = .{
            .horiBearingX = left,
            .horiBearingY = top,
            .width = right - left,
            .height = top - bottom,
            .vertBearingY = calc.pixRound(m.vertBearingY),
        };
        adv = calc.pixRound(adv);
        vadv = calc.pixRound(vadv);
    }
    m.horiAdvance = adv;
    m.vertAdvance = vadv;
    m.vertBearingX = m.horiBearingX - @divTrunc(adv, 2);
    s.metrics = m;
    s.advance = if (flags & t.load_vertical_layout != 0) .{ .y = vadv } else .{ .x = adv };
    s.format = t.format_outline;
    if (flags & t.load_color != 0 and !unscaled and f.colr != null and f.colr.?.hasGlyph(gid)) {
        var cm = [6]f32{ fx, 0, 0, fy, -shift * fx, 0 };
        if (f.transformed and flags & t.load_ignore_transform == 0) {
            const k: f32 = 1.0 / 65536.0;
            const a = @as(f32, @floatFromInt(f.matrix.xx)) * k;
            const b = @as(f32, @floatFromInt(f.matrix.xy)) * k;
            const c = @as(f32, @floatFromInt(f.matrix.yx)) * k;
            const d = @as(f32, @floatFromInt(f.matrix.yy)) * k;
            cm = .{ a * fx, b * fy, c * fx, d * fy, a * cm[4] + @as(f32, @floatFromInt(f.delta.x)), c * cm[4] + @as(f32, @floatFromInt(f.delta.y)) };
        }
        slot.color = cm;
    }
    if (f.transformed and !unscaled and flags & t.load_ignore_transform == 0) {
        for (slot.pts[0..n]) |*p| {
            calc.transform(p, &f.matrix);
            p.x +%= f.delta.x;
            p.y +%= f.delta.y;
        }
        calc.transform(&s.advance, &f.matrix);
    }
    if (flags & t.load_render != 0) {
        var mode = t.targetMode(flags);
        if (flags & t.load_monochrome != 0) mode = t.render_mono;
        return FT_Render_Glyph(s, mode);
    }
    return 0;
}

// A glyph of a strike into the slot (null: done), as load_sbit_image
// in FreeType and what FT_Load_Glyph adds
fn loadBitmap(f: *Face, strike: u32, gid: u32, flags: i32) ?t.Err {
    const b = &f.sbit.?;
    const slot = &f.slot;
    const s = &slot.rec;
    const a = f.gpa();
    const fr = &f.rec;
    const scalable = fr.face_flags & t.face_scalable != 0;
    const sm = f.scaleOf();
    const img = b.load(a, &f.font, strike, gid, flags & t.load_bitmap_metrics_only != 0) catch |e| {
        // a missing glyph of a bitmap font is a space (hmtx):
        if (e != error.MissingBitmap or scalable or f.font.hmtx.len == 0) return sbit.errCode(e);
        const h = f.font.hMetric(gid);
        const v = vMetric0(f, gid);
        s.metrics = .{
            .horiBearingX = calc.mulFix(h.bearing, sm.x_scale),
            .horiAdvance = calc.mulFix(h.advance, sm.x_scale),
            .vertBearingY = calc.mulFix(v.bearing, sm.y_scale),
            .vertAdvance = calc.mulFix(v.advance, sm.y_scale),
        };
        s.format = t.format_bitmap;
        s.bitmap.pixel_mode = t.pixel_mono;
        finishBitmap(f, flags);
        return null;
    };
    var bm = img.bm;
    var buf = img.buf;
    // Color as gray unless FT_LOAD_COLOR:
    if (bm.pixel_mode == t.pixel_bgra and flags & (t.load_color | t.load_bitmap_metrics_only) == 0) {
        const n = @as(usize, bm.width) * bm.rows;
        var gray: ?[]u8 = null;
        if (n != 0) {
            const g = a.alloc(u8, n) catch {
                if (buf) |x| a.free(x);
                return t.err_out_of_memory;
            };
            for (0..bm.rows) |y| {
                const row = buf.?[y * @as(usize, @intCast(bm.pitch)) ..];
                for (0..bm.width) |x| g[y * bm.width + x] = sbit.grayOf(row[4 * x ..][0..4]);
            }
            gray = g;
        }
        if (buf) |x| a.free(x);
        buf = gray;
        bm.pixel_mode = t.pixel_gray;
        bm.pitch = @intCast(bm.width);
        bm.num_grays = 256;
        bm.buffer = if (gray) |g| g.ptr else null;
    }
    slot.bitmap = buf;
    s.bitmap = bm;
    const m = img.m;
    s.metrics = .{
        .width = @as(t.Pos, m.width) * 64,
        .height = @as(t.Pos, m.height) * 64,
        .horiBearingX = @as(t.Pos, m.hori_x) * 64,
        .horiBearingY = @as(t.Pos, m.hori_y) * 64,
        .horiAdvance = @as(t.Pos, m.hori_adv) * 64,
        .vertBearingX = @as(t.Pos, m.vert_x) * 64,
        .vertBearingY = @as(t.Pos, m.vert_y) * 64,
        .vertAdvance = @as(t.Pos, m.vert_adv) * 64,
    };
    s.format = t.format_bitmap;
    if (flags & t.load_vertical_layout != 0) {
        s.bitmap_left = m.vert_x;
        s.bitmap_top = m.vert_y;
    } else {
        s.bitmap_left = m.hori_x;
        s.bitmap_top = m.hori_y;
    }
    if (scalable or fr.face_flags & t.face_sbix != 0) {
        // the outline advances in font units (the linear ones;
        // the bitmap ones if it has none):
        var adv: i64 = f.font.hMetric(gid).advance;
        var vadv: i64 = 0;
        if (loadUnits(f, gid)) |pp| {
            adv = @intFromFloat(@round(pp[1][0] - pp[0][0]));
            vadv = @intFromFloat(@round(pp[2][1] - pp[3][1]));
        } else |_| {}
        s.linearHoriAdvance = @intCast(adv);
        s.linearVertAdvance = @intCast(vadv);
        if (s.metrics.horiAdvance == 0 and adv != 0) s.metrics.horiAdvance = calc.mulFix(adv, sm.x_scale);
        if (s.metrics.vertAdvance == 0 and vadv != 0) s.metrics.vertAdvance = calc.mulFix(vadv, sm.y_scale);
    }
    finishBitmap(f, flags);
    return null;
}

// An SVG glyph: its document and advances, then the transform and
// rendering of FT_Load_Glyph (or the hook preset); null: not one
fn loadSvg(f: *Face, gid: u32, flags: i32) ?t.Err {
    const slot = &f.slot;
    const s = &slot.rec;
    const a = f.gpa();
    const doc = f.svg.?.load(a, &f.font, gid) catch |e| return if (e == error.OutOfMemory) t.err_out_of_memory else null;
    slot.svg_data = doc.data;
    const sm = f.scaleOf();
    slot.svg_doc = .{
        .svg_document = doc.data.ptr,
        .svg_document_length = doc.data.len,
        .metrics = sm.*,
        .units_per_EM = f.rec.units_per_EM,
        .start_glyph_id = doc.first,
        .end_glyph_id = doc.last,
    };
    s.other = &slot.svg_doc;
    s.format = t.format_svg;
    const h = f.font.hMetric(gid);
    const v: sfnt.Font.Metric = f.font.vMetric(gid) orelse .{ .advance = 0, .bearing = 0 };
    s.linearHoriAdvance = h.advance;
    s.linearVertAdvance = v.advance;
    s.metrics.horiAdvance = calc.mulFix(h.advance, sm.x_scale);
    s.metrics.vertAdvance = calc.mulFix(v.advance, sm.y_scale);
    s.advance = if (flags & t.load_vertical_layout != 0) .{ .y = s.metrics.vertAdvance } else .{ .x = s.metrics.horiAdvance };
    if (flags & t.load_linear_design == 0 and f.rec.face_flags & t.face_scalable != 0) {
        s.linearHoriAdvance = calc.mulDiv(s.linearHoriAdvance, sm.x_scale, 64);
        s.linearVertAdvance = calc.mulDiv(s.linearVertAdvance, sm.y_scale, 64);
    }
    if (f.transformed and flags & t.load_ignore_transform == 0) {
        // the face transform after the document one:
        const d = &slot.svg_doc;
        var m = d.transform;
        calc.FT_Matrix_Multiply(&f.matrix, &m);
        const dx = calc.mulFix(f.matrix.xx, d.delta.x) + calc.mulFix(f.matrix.xy, d.delta.y) + f.delta.x;
        const dy = calc.mulFix(f.matrix.yx, d.delta.x) + calc.mulFix(f.matrix.yy, d.delta.y) + f.delta.y;
        d.delta = .{ .x = dx, .y = dy };
        d.transform = m;
        calc.transform(&s.advance, &f.matrix);
    }
    if (flags & t.load_render != 0) {
        var mode = t.targetMode(flags);
        if (mode == t.render_normal and flags & t.load_monochrome != 0) mode = t.render_mono;
        return FT_Render_Glyph(s, mode);
    }
    _ = svgPreset(f.lib, s, false);
    return 0;
}

fn svgStart(l: *Library) *const t.SvgHooks {
    const h = &l.svg_hooks.?;
    if (!l.svg_loaded) {
        _ = h.init_svg.?(&l.svg_state);
        l.svg_loaded = true;
    }
    return h;
}

fn svgPreset(l: *Library, s: *t.GlyphSlotRec, cache: bool) t.Err {
    if (l.svg_hooks == null) return t.err_missing_svg_hooks;
    return svgStart(l).preset_slot.?(s, @intFromBool(cache), &l.svg_state);
}

// ft_svg_render: the hooks draw into a bitmap the preset sized
fn renderSvg(slot: *Slot, mode: c_uint) t.Err {
    const s = &slot.rec;
    const l = slot.face().lib;
    if (mode != t.render_normal) return t.err_bad_argument;
    if (l.svg_hooks == null) return t.err_missing_svg_hooks;
    const h = svgStart(l);
    _ = svgPreset(l, s, true);
    slot.dropBitmap();
    const n = @as(usize, @abs(s.bitmap.pitch)) * s.bitmap.rows;
    if (n != 0) {
        const buf = slot.face().gpa().alloc(u8, n) catch return t.err_out_of_memory;
        @memset(buf, 0);
        slot.bitmap = buf;
        s.bitmap.buffer = buf.ptr;
    }
    const e = h.render_svg.?(s, &l.svg_state);
    if (e != 0) slot.dropBitmap();
    return e;
}

// The part of FT_Load_Glyph after the driver, for a bitmap: the
// advance, the linear advances in 16.16 pixels, the advance transformed
fn finishBitmap(f: *Face, flags: i32) void {
    const s = &f.slot.rec;
    const sm = f.scaleOf();
    s.advance = if (flags & t.load_vertical_layout != 0) .{ .y = s.metrics.vertAdvance } else .{ .x = s.metrics.horiAdvance };
    if (flags & t.load_linear_design == 0 and f.rec.face_flags & t.face_scalable != 0) {
        s.linearHoriAdvance = calc.mulDiv(s.linearHoriAdvance, sm.x_scale, 64);
        s.linearVertAdvance = calc.mulDiv(s.linearVertAdvance, sm.y_scale, 64);
    }
    if (f.transformed and flags & t.load_ignore_transform == 0) calc.transform(&s.advance, &f.matrix);
}

// TT_Get_VMetrics with no glyph height: vmtx, else the OS/2 or hhea
// ascender to descender
fn vMetric0(f: *Face, gid: u32) sfnt.Font.Metric {
    if (f.font.vMetric(gid)) |v| return v;
    const asc: i32, const desc: i32 = if (f.font.hasOs2())
        .{ f.font.tt_os2.sTypoAscender, f.font.tt_os2.sTypoDescender }
    else
        .{ f.font.tt_hhea.Ascender, f.font.tt_hhea.Descender };
    return .{ .bearing = @truncate(asc), .advance = @truncate(@abs(asc - desc)) };
}

// DRAWING

pub const Drawn = struct { bitmap: t.Bitmap, left: c_int, top: c_int, buf: ?[]u8 };

// An outline drawn into a new bitmap, in the modes of FT_Render_Glyph:
pub fn draw(l: *Library, o: *const t.Outline, mode: c_uint) !Drawn {
    const rmode: raster.Mode = switch (mode) {
        t.render_normal, t.render_light => .gray,
        t.render_mono => .mono,
        t.render_lcd => .lcd,
        t.render_lcd_v => .lcd_v,
        t.render_sdf => .sdf,
        else => return error.CannotRender,
    };
    var bm: t.Bitmap = .{ .pixel_mode = t.pixel_gray, .num_grays = 256 };
    const box = path.cbox(o);
    var x0: i64 = calc.pixFloor(box.xMin);
    var y0: i64 = calc.pixFloor(box.yMin);
    var x1: i64 = calc.pixCeil(box.xMax);
    var y1: i64 = calc.pixCeil(box.yMax);
    if (rmode == .mono) {
        x0 = calc.pixCeil(box.xMin - 32);
        y0 = calc.pixCeil(box.yMin - 32);
        x1 = @max(x0 + 64, calc.pixFloor(box.xMax - 32) + 64);
        y1 = @max(y0 + 64, calc.pixFloor(box.yMax - 32) + 64);
    }
    if (o.n_points == 0) {
        x0 = 0;
        y0 = 0;
        x1 = 0;
        y1 = 0;
    }
    if (x1 - x0 > 0x7FFF * 64 or y1 - y0 > 0x7FFF * 64) return error.InvalidOutline;
    const filter: ?[5]u8 = if (l.lcd_on) l.lcd else null;
    if (rmode == .sdf and x1 > x0 and y1 > y0) {
        const pad: i64 = 64 * @as(i64, l.spread);
        x0 -= pad;
        y0 -= pad;
        x1 += pad;
        y1 += pad;
    }
    if (x1 > x0 and y1 > y0 and filter != null) {
        if (rmode == .lcd) {
            x0 -= 64;
            x1 += 64;
        }
        if (rmode == .lcd_v) {
            y0 -= 64;
            y1 += 64;
        }
    }
    var w: usize = @intCast((x1 - x0) >> 6);
    var h: usize = @intCast((y1 - y0) >> 6);
    var pitch: usize = w;
    switch (rmode) {
        .gray, .sdf => {},
        .mono => {
            bm.pixel_mode = t.pixel_mono;
            bm.num_grays = 2;
            pitch = ((w + 15) >> 4) << 1;
        },
        .lcd => {
            bm.pixel_mode = t.pixel_lcd;
            w *= 3;
            pitch = (w + 3) & ~@as(usize, 3);
        },
        .lcd_v => {
            bm.pixel_mode = t.pixel_lcd_v;
            h *= 3;
        },
    }
    bm.width = @intCast(w);
    bm.rows = @intCast(h);
    bm.pitch = @intCast(pitch);
    var d: Drawn = .{ .bitmap = bm, .left = @intCast(x0 >> 6), .top = @intCast(y1 >> 6), .buf = null };
    if (w != 0 and h != 0) {
        const a = l.gpa();
        const buf = try a.alloc(u8, std.math.mul(usize, pitch, h) catch return error.OutOfMemory);
        errdefer a.free(buf);
        @memset(buf, 0);
        d.bitmap.buffer = buf.ptr;
        if (rmode == .sdf) {
            try raster.sdf(a, o, &d.bitmap, x0, y0, l.spread);
        } else try raster.render(a, o, &d.bitmap, x0, y0, rmode, filter);
        d.buf = buf;
    }
    return d;
}

// null: drawn (or failed with the error returned); else not a color one
fn renderColor(slot: *Slot, cm: [6]f32) ?t.Err {
    const f = slot.face();
    const s = &slot.rec;
    const a = f.gpa();
    const tgt: colr.Target = .{
        .m = cm,
        .palette = f.palettes.current,
        .foreground = f.palettes.foreground,
        .coords = f.coordsSlice(),
        .ctx = f,
        .outline = colorOutline,
    };
    const img = (f.colr.?.render(a, s.glyph_index, tgt) catch |e| return if (e == error.OutOfMemory) t.err_out_of_memory else t.err_cannot_render) orelse return null;
    slot.bitmap = if (img.buf.len != 0) img.buf else blk: {
        a.free(img.buf);
        break :blk null;
    };
    s.bitmap = .{
        .rows = img.rows,
        .width = img.width,
        .pitch = @intCast(4 * img.width),
        .buffer = if (slot.bitmap) |b| b.ptr else null,
        .num_grays = 256,
        .pixel_mode = t.pixel_bgra,
    };
    s.bitmap_left = img.left;
    s.bitmap_top = img.top;
    s.format = t.format_bitmap;
    return 0;
}

pub fn FT_Render_Glyph(sr: ?*t.GlyphSlotRec, mode: c_uint) callconv(.c) t.Err {
    const s = sr orelse return t.err_invalid_slot;
    if (s.format == t.format_bitmap) return 0;
    if (s.format == t.format_svg) return renderSvg(Slot.of(s), mode);
    if (s.format != t.format_outline) return t.err_invalid_glyph_format;
    const slot = Slot.of(s);
    slot.dropBitmap();
    if (slot.color) |cm| if (mode != t.render_mono and mode != t.render_sdf) {
        if (renderColor(slot, cm)) |e| return e;
    };
    const d = draw(slot.face().lib, &s.outline, mode) catch |e| return switch (e) {
        error.OutOfMemory => t.err_out_of_memory,
        error.CannotRender => t.err_cannot_render,
        else => t.err_invalid_outline,
    };
    slot.bitmap = d.buf;
    s.bitmap = d.bitmap;
    s.bitmap_left = d.left;
    s.bitmap_top = d.top;
    s.format = t.format_bitmap;
    return 0;
}
