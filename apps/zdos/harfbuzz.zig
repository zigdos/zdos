// HARFBUZZ.ZDL (ports/libs/harfbuzz) for Zig programs: text shaping
// on FreeType faces (hb-ft). C convention; one copy per program.
const std = @import("std");
const zdos = @import("zdos.zig");
const ft = @import("freetype.zig");

// The functions used and their slots, exports.def's line order
// (ports/libs/harfbuzz/build.sh checks them)
const slots = .{
    .{ "hb_font_destroy", 301 },
    .{ "hb_buffer_create", 338 },
    .{ "hb_buffer_destroy", 343 },
    .{ "hb_buffer_guess_segment_properties", 358 },
    .{ "hb_buffer_clear_contents", 373 },
    .{ "hb_buffer_add_utf8", 380 },
    .{ "hb_buffer_get_length", 387 },
    .{ "hb_buffer_get_glyph_infos", 388 },
    .{ "hb_buffer_get_glyph_positions", 389 },
    .{ "hb_shape", 417 },
    .{ "hb_ft_font_create_referenced", 549 },
    .{ "hb_ft_font_set_load_flags", 553 },
    .{ "hb_ft_font_changed", 555 },
};

fn slot(comptime name: []const u8) usize {
    inline for (slots) |s| {
        if (comptime std.mem.eql(u8, s[0], name)) return s[1];
    }
    @compileError("no slot for " ++ name);
}

var table: ?[*]const usize = null;

pub const Error = error{ NotLoaded, NotSupported, OutOfMemory };

fn get(comptime name: []const u8, comptime F: type) Error!F {
    const t = table orelse return error.NotLoaded;
    if (slot(name) > t[0]) return error.NotSupported;
    return @ptrFromInt(t[slot(name)]);
}

pub fn load() Error!void {
    if (table != null) return;
    const t = zdos.loadLibrary("HARFBUZZ") catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.NotLoaded,
    };
    table = @ptrCast(@alignCast(t));
}

pub const GlyphInfo = extern struct {
    codepoint: u32, // after shaping: the glyph index
    mask: u32,
    cluster: u32, // the text's byte offset
    var1: u32,
    var2: u32,
};

// 26.6 pixels with hb-ft fonts
pub const GlyphPosition = extern struct {
    x_advance: i32,
    y_advance: i32,
    x_offset: i32,
    y_offset: i32,
    var_: u32,
};

pub const Feature = extern struct {
    tag: u32,
    value: u32,
    start: u32 = 0,
    end: u32 = std.math.maxInt(u32),
};

pub fn tag(comptime s: *const [4]u8) u32 {
    return @as(u32, s[0]) << 24 | @as(u32, s[1]) << 16 | @as(u32, s[2]) << 8 | s[3];
}

pub const Font = opaque {
    // Takes a reference to face; set its size and axes first
    pub fn fromFace(face: *ft.Face) Error!*Font {
        const f = try get("hb_ft_font_create_referenced", *const fn (*ft.Face) callconv(.c) ?*Font);
        return f(face) orelse error.OutOfMemory;
    }

    pub fn destroy(self: *Font) void {
        const f = get("hb_font_destroy", *const fn (*Font) callconv(.c) void) catch return;
        f(self);
    }

    // FreeType's load flags for advances
    pub fn setLoadFlags(self: *Font, flags: i32) void {
        const f = get("hb_ft_font_set_load_flags", *const fn (*Font, c_int) callconv(.c) void) catch return;
        f(self, flags);
    }

    // After the face's size or axes changed
    pub fn changed(self: *Font) void {
        const f = get("hb_ft_font_changed", *const fn (*Font) callconv(.c) void) catch return;
        f(self);
    }
};

pub const Buffer = opaque {
    pub fn create() Error!*Buffer {
        const f = try get("hb_buffer_create", *const fn () callconv(.c) ?*Buffer);
        return f() orelse error.OutOfMemory;
    }

    pub fn destroy(self: *Buffer) void {
        const f = get("hb_buffer_destroy", *const fn (*Buffer) callconv(.c) void) catch return;
        f(self);
    }

    // The text in, its script and direction guessed, shaped
    pub fn shape(self: *Buffer, font: *Font, text: []const u8, features: []const Feature) Error!void {
        (try get("hb_buffer_clear_contents", *const fn (*Buffer) callconv(.c) void))(self);
        const add = try get("hb_buffer_add_utf8", *const fn (*Buffer, [*]const u8, c_int, c_uint, c_int) callconv(.c) void);
        add(self, text.ptr, @intCast(text.len), 0, @intCast(text.len));
        (try get("hb_buffer_guess_segment_properties", *const fn (*Buffer) callconv(.c) void))(self);
        const sh = try get("hb_shape", *const fn (*Font, *Buffer, ?[*]const Feature, c_uint) callconv(.c) void);
        sh(font, self, if (features.len > 0) features.ptr else null, @intCast(features.len));
    }

    pub fn infos(self: *Buffer) []GlyphInfo {
        const f = get("hb_buffer_get_glyph_infos", *const fn (*Buffer, *c_uint) callconv(.c) ?[*]GlyphInfo) catch return &.{};
        var n: c_uint = 0;
        const p = f(self, &n) orelse return &.{};
        return p[0..n];
    }

    pub fn positions(self: *Buffer) []GlyphPosition {
        const f = get("hb_buffer_get_glyph_positions", *const fn (*Buffer, *c_uint) callconv(.c) ?[*]GlyphPosition) catch return &.{};
        var n: c_uint = 0;
        const p = f(self, &n) orelse return &.{};
        return p[0..n];
    }
};
