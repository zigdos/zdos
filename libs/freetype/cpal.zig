// CPAL: color palettes, the selected one writable (ftcolor.h)
const std = @import("std");
const t = @import("types.zig");
const s = @import("sfnt.zig");
const colr = @import("colr.zig");
const face = @import("face.zig");
const Color = colr.Color;

pub const Palettes = struct {
    count: u16 = 0,
    entries: u16 = 0,
    // native copies of the optional arrays (v1):
    types: []u16 = &.{},
    names: []u16 = &.{},
    entry_names: []u16 = &.{},
    current: []Color = &.{},
    index: u16 = 0,
    foreground: Color = .{ .blue = 0, .green = 0, .red = 0, .alpha = 255 },
    foreground_set: bool = false,
    data: []const u8 = &.{},

    pub fn init(a: std.mem.Allocator, d: []const u8) !Palettes {
        var p: Palettes = .{};
        if (d.len < 12) return p;
        const entries = s.u16At(d, 2);
        const count = s.u16At(d, 4);
        const records = s.u16At(d, 6);
        const first = s.u32At(d, 8);
        if (count == 0 or entries == 0 or 12 + 2 * @as(usize, count) > d.len) return p;
        if (first + 4 * @as(usize, records) > d.len) return p;
        for (0..count) |i| {
            if (@as(usize, s.u16At(d, 12 + 2 * i)) + entries > records) return p;
        }
        p.count = count;
        p.entries = entries;
        p.data = d;
        errdefer p.deinit(a);
        if (s.u16At(d, 0) >= 1) {
            const at = 12 + 2 * @as(usize, count);
            p.types = try array(a, d, s.u32At(d, at), count);
            p.names = try array(a, d, s.u32At(d, at + 4), count);
            p.entry_names = try array(a, d, s.u32At(d, at + 8), entries);
        }
        p.current = try a.alloc(Color, entries);
        p.select(0);
        return p;
    }

    fn array(a: std.mem.Allocator, d: []const u8, off: u32, n: usize) ![]u16 {
        if (off == 0 or off + 2 * n > d.len) return &.{};
        const r = try a.alloc(u16, n);
        for (r, 0..) |*v, i| v.* = s.u16At(d, off + 2 * i);
        return r;
    }

    pub fn deinit(self: *Palettes, a: std.mem.Allocator) void {
        a.free(self.types);
        a.free(self.names);
        a.free(self.entry_names);
        a.free(self.current);
        self.* = .{};
    }

    pub fn select(self: *Palettes, i: u16) void {
        const d = self.data;
        const first = s.u32At(d, 8) + 4 * @as(usize, s.u16At(d, 12 + 2 * @as(usize, i)));
        for (self.current, 0..) |*c, k| {
            const o = first + 4 * k;
            c.* = .{ .blue = d[o], .green = d[o + 1], .red = d[o + 2], .alpha = d[o + 3] };
        }
        self.index = i;
        if (!self.foreground_set) {
            const dark = self.types.len > i and self.types[i] & 2 != 0;
            self.foreground = if (dark) .{ .blue = 255, .green = 255, .red = 255, .alpha = 255 } else .{ .blue = 0, .green = 0, .red = 0, .alpha = 255 };
        }
    }
};

fn ptrOr(a: []const u16) ?[*]const c_ushort {
    return if (a.len == 0) null else @ptrCast(a.ptr);
}

pub fn FT_Palette_Data_Get(r: ?*t.FaceRec, out: ?*t.PaletteData) callconv(.c) t.Err {
    const o = out orelse return t.err_invalid_argument;
    const f = face.faceOf(r) orelse return t.err_invalid_face;
    const p = &f.palettes;
    o.* = .{
        .num_palettes = p.count,
        .palette_name_ids = ptrOr(p.names),
        .palette_flags = ptrOr(p.types),
        .num_palette_entries = p.entries,
        .palette_entry_name_ids = ptrOr(p.entry_names),
    };
    return 0;
}

pub fn FT_Palette_Select(r: ?*t.FaceRec, i: c_ushort, out: ?*?[*]Color) callconv(.c) t.Err {
    if (out) |o| o.* = null;
    const f = face.faceOf(r) orelse return t.err_invalid_face;
    const p = &f.palettes;
    if (p.count == 0) return t.err_invalid_argument;
    if (i >= p.count) return t.err_invalid_argument;
    p.select(i);
    if (out) |o| o.* = p.current.ptr;
    return 0;
}

pub fn FT_Palette_Set_Foreground_Color(r: ?*t.FaceRec, c: Color) callconv(.c) t.Err {
    const f = face.faceOf(r) orelse return t.err_invalid_face;
    f.palettes.foreground = c;
    f.palettes.foreground_set = true;
    return 0;
}
