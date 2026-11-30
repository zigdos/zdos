// THE PICTURE: layers of 64 x 64 tiles (an empty tile: none kept),
// straight ARGB (0xAARRGGBB, not premultiplied), composed into a
// tile cache of its own for the view and the files
const std = @import("std");

pub const tile = 64;
pub const tile_px = tile * tile;
pub const Tile = [tile_px]u32;

pub const max_side = 16384;
pub const max_layers = 64;

pub const Blend = enum(u8) {
    normal,
    multiply,
    screen,
    overlay,
    darken,
    lighten,
    difference,
    add,

    pub const names = [_][]const u8{ "Normal", "Multiply", "Screen", "Overlay", "Darken", "Lighten", "Difference", "Add" };
};

// LAYER STYLES: drawn around and on a layer's shape (its alpha)
pub const Effects = extern struct {
    shadow: bool = false,
    shadow_dx: i16 = 4,
    shadow_dy: i16 = 4,
    shadow_blur: u8 = 4,
    shadow_color: u32 = 0xFF000000,
    shadow_opacity: u8 = 60, // percent
    bevel: bool = false,
    bevel_size: u8 = 6,
    bevel_depth: u8 = 100, // percent
    bevel_soften: u8 = 0,
    bevel_angle: i16 = 120, // degrees, the light's direction
    bevel_down: bool = false, // pressed in instead of raised
    bevel_light: u32 = 0xFFFFFFFF,
    bevel_dark: u32 = 0xFF000000,
    stroke: bool = false,
    stroke_size: u8 = 2,
    stroke_color: u32 = 0xFF000000,
    stroke_inside: bool = false,

    pub fn any(e: Effects) bool {
        return e.shadow or e.bevel or e.stroke;
    }
};

// A TEXT LAYER's words: its pixels drawn from these
pub const Text = extern struct {
    buf: [512]u8 = undefined,
    len: usize = 0,
    size: u16 = 48, // pixels
    bold: bool = false,
    italic: bool = false,
    color: u32 = 0xFF000000,
    x: i32 = 0,
    y: i32 = 0,
    // the installed family's name (\SYSTEM\TTF's); none: the UI's
    font_buf: [48]u8 = undefined,
    font_len: u8 = 0,

    pub fn text(t: *const Text) []const u8 {
        return t.buf[0..t.len];
    }

    pub fn font(t: *const Text) []const u8 {
        return t.font_buf[0..t.font_len];
    }

    pub fn setFont(t: *Text, name: []const u8) void {
        t.font_len = @intCast(@min(name.len, t.font_buf.len));
        @memcpy(t.font_buf[0..t.font_len], name[0..t.font_len]);
    }

    pub fn set(t: *Text, s: []const u8) void {
        t.len = @min(s.len, t.buf.len);
        @memcpy(t.buf[0..t.len], s[0..t.len]);
    }
};

pub const Layer = struct {
    id: u32,
    name_buf: [64]u8 = undefined,
    name_len: usize = 0,
    visible: bool = true,
    opacity: u8 = 255,
    blend: Blend = .normal,
    tiles: []?*Tile,
    text: ?Text = null,
    fx: Effects = .{},
    // the layer with its effects, drawn when asked (fx_dirty)
    fx_tiles: ?[]?*Tile = null,
    fx_dirty: bool = true,

    pub fn name(l: *const Layer) []const u8 {
        return l.name_buf[0..l.name_len];
    }

    pub fn setName(l: *Layer, s: []const u8) void {
        l.name_len = @min(s.len, l.name_buf.len);
        @memcpy(l.name_buf[0..l.name_len], s[0..l.name_len]);
    }
};

// A SELECTION: a rectangle or an ellipse in the picture
pub const Selection = struct {
    pub const Kind = enum { rect, ellipse };
    kind: Kind,
    x0: i32,
    y0: i32,
    x1: i32, // past the last column
    y1: i32,

    pub fn contains(s: Selection, x: i32, y: i32) bool {
        if (x < s.x0 or y < s.y0 or x >= s.x1 or y >= s.y1) return false;
        if (s.kind == .rect) return true;
        const rx = @as(f32, @floatFromInt(s.x1 - s.x0)) / 2;
        const ry = @as(f32, @floatFromInt(s.y1 - s.y0)) / 2;
        const dx = (@as(f32, @floatFromInt(x - s.x0)) + 0.5 - rx) / rx;
        const dy = (@as(f32, @floatFromInt(y - s.y0)) + 0.5 - ry) / ry;
        return dx * dx + dy * dy <= 1;
    }
};

pub const Doc = struct {
    alloc: std.mem.Allocator,
    width: i32,
    height: i32,
    tw: i32, // tiles across
    th: i32,
    layers: std.ArrayListUnmanaged(*Layer) = .empty, // bottom first
    current: usize = 0,
    next_id: u32 = 1,
    selection: ?Selection = null,
    // the composed picture, a tile at a time (null: not made)
    comp: []?*Tile,
    comp_ok: []bool,

    pub fn init(alloc: std.mem.Allocator, width: i32, height: i32) !*Doc {
        if (width < 1 or height < 1 or width > max_side or height > max_side) return error.BadSize;
        const d = try alloc.create(Doc);
        errdefer alloc.destroy(d);
        const tw = @divFloor(width + tile - 1, tile);
        const th = @divFloor(height + tile - 1, tile);
        const n: usize = @intCast(tw * th);
        const comp = try alloc.alloc(?*Tile, n);
        errdefer alloc.free(comp);
        @memset(comp, null);
        const ok = try alloc.alloc(bool, n);
        @memset(ok, false);
        d.* = .{ .alloc = alloc, .width = width, .height = height, .tw = tw, .th = th, .comp = comp, .comp_ok = ok };
        return d;
    }

    pub fn deinit(d: *Doc) void {
        for (d.layers.items) |l| d.freeLayer(l);
        d.layers.deinit(d.alloc);
        freeTiles(d.alloc, d.comp);
        d.alloc.free(d.comp);
        d.alloc.free(d.comp_ok);
        d.alloc.destroy(d);
    }

    // A new size: the layers left empty, their tiles made anew by
    // the caller (crop, resize, rotate)
    pub fn setSize(d: *Doc, width: i32, height: i32) !void {
        if (width < 1 or height < 1 or width > max_side or height > max_side) return error.BadSize;
        const tw = @divFloor(width + tile - 1, tile);
        const th = @divFloor(height + tile - 1, tile);
        const n: usize = @intCast(tw * th);
        const comp = try d.alloc.alloc(?*Tile, n);
        errdefer d.alloc.free(comp);
        @memset(comp, null);
        const ok = try d.alloc.alloc(bool, n);
        errdefer d.alloc.free(ok);
        @memset(ok, false);
        // each layer's place for tiles first, then nothing can fail:
        const fresh = try d.alloc.alloc([]?*Tile, d.layers.items.len);
        defer d.alloc.free(fresh);
        var made: usize = 0;
        errdefer for (fresh[0..made]) |f| d.alloc.free(f);
        for (fresh) |*f| {
            f.* = try d.alloc.alloc(?*Tile, n);
            @memset(f.*, null);
            made += 1;
        }
        for (d.layers.items, fresh) |l, f| {
            freeTiles(d.alloc, l.tiles);
            d.alloc.free(l.tiles);
            l.tiles = f;
            if (l.fx_tiles) |x| {
                freeTiles(d.alloc, x);
                d.alloc.free(x);
            }
            l.fx_tiles = null;
            l.fx_dirty = true;
        }
        freeTiles(d.alloc, d.comp);
        d.alloc.free(d.comp);
        d.alloc.free(d.comp_ok);
        d.comp = comp;
        d.comp_ok = ok;
        d.width = width;
        d.height = height;
        d.tw = tw;
        d.th = th;
        d.selection = null;
    }

    pub fn tileCount(d: *const Doc) usize {
        return @intCast(d.tw * d.th);
    }

    // A new, empty layer (not yet in the list)
    pub fn newLayer(d: *Doc, name: []const u8) !*Layer {
        const tiles = try d.alloc.alloc(?*Tile, d.tileCount());
        @memset(tiles, null);
        const l = d.alloc.create(Layer) catch |e| {
            d.alloc.free(tiles);
            return e;
        };
        l.* = .{ .id = d.next_id, .tiles = tiles };
        d.next_id += 1;
        l.setName(name);
        return l;
    }

    pub fn freeLayer(d: *Doc, l: *Layer) void {
        freeTiles(d.alloc, l.tiles);
        d.alloc.free(l.tiles);
        if (l.fx_tiles) |f| {
            freeTiles(d.alloc, f);
            d.alloc.free(f);
        }
        d.alloc.destroy(l);
    }

    pub fn insertLayer(d: *Doc, at: usize, l: *Layer) !void {
        if (d.layers.items.len >= max_layers) return error.TooManyLayers;
        try d.layers.insert(d.alloc, at, l);
        d.dirtyAll();
    }

    pub fn indexOf(d: *const Doc, id: u32) ?usize {
        for (d.layers.items, 0..) |l, i| if (l.id == id) return i;
        return null;
    }

    pub fn byId(d: *const Doc, id: u32) ?*Layer {
        const i = d.indexOf(id) orelse return null;
        return d.layers.items[i];
    }

    pub fn layer(d: *const Doc) ?*Layer {
        if (d.layers.items.len == 0) return null;
        return d.layers.items[@min(d.current, d.layers.items.len - 1)];
    }

    // PIXELS

    pub fn tileIndex(d: *const Doc, tx: i32, ty: i32) usize {
        return @intCast(ty * d.tw + tx);
    }

    pub fn get(d: *const Doc, l: *const Layer, x: i32, y: i32) u32 {
        if (x < 0 or y < 0 or x >= d.width or y >= d.height) return 0;
        const t = l.tiles[d.tileIndex(@divFloor(x, tile), @divFloor(y, tile))] orelse return 0;
        return t[@intCast(@mod(y, tile) * tile + @mod(x, tile))];
    }

    // A layer's tile, made empty when asked for and missing
    pub fn tileOf(d: *Doc, l: *Layer, tx: i32, ty: i32) !*Tile {
        const i = d.tileIndex(tx, ty);
        if (l.tiles[i]) |t| return t;
        const t = try d.alloc.create(Tile);
        @memset(t, 0);
        l.tiles[i] = t;
        return t;
    }

    // A tile all transparent: given back (none kept)
    pub fn trim(d: *Doc, l: *Layer, tx: i32, ty: i32) void {
        const i = d.tileIndex(tx, ty);
        const t = l.tiles[i] orelse return;
        for (t) |p| if (p >> 24 != 0) return;
        d.alloc.destroy(t);
        l.tiles[i] = null;
    }

    // CHANGES: the composed tiles under them made again when shown
    pub fn dirtyTile(d: *Doc, tx: i32, ty: i32) void {
        if (tx < 0 or ty < 0 or tx >= d.tw or ty >= d.th) return;
        d.comp_ok[d.tileIndex(tx, ty)] = false;
    }

    pub fn dirtyRect(d: *Doc, x0: i32, y0: i32, x1: i32, y1: i32) void {
        var ty = @max(0, @divFloor(y0, tile));
        while (ty <= @min(d.th - 1, @divFloor(y1 - 1, tile))) : (ty += 1) {
            var tx = @max(0, @divFloor(x0, tile));
            while (tx <= @min(d.tw - 1, @divFloor(x1 - 1, tile))) : (tx += 1) d.dirtyTile(tx, ty);
        }
    }

    pub fn dirtyAll(d: *Doc) void {
        @memset(d.comp_ok, false);
    }

    // A layer's pixels changed: its effects drawn again, then shown
    pub fn layerChanged(d: *Doc, l: *Layer) void {
        l.fx_dirty = true;
        d.dirtyAll();
    }

    // COMPOSING: the visible layers bottom up, each with its opacity
    // and blend mode (its effects' tiles when it has effects)

    pub fn composed(d: *Doc, tx: i32, ty: i32) ?*const Tile {
        const i = d.tileIndex(tx, ty);
        if (d.comp_ok[i]) return d.comp[i];
        if (d.comp[i] == null) {
            d.comp[i] = d.alloc.create(Tile) catch return null;
        }
        const out = d.comp[i].?;
        @memset(out, 0);
        for (d.layers.items) |l| {
            if (!l.visible or l.opacity == 0) continue;
            const src = blk: {
                if (l.fx.any()) if (l.fx_tiles) |f| break :blk f[i];
                break :blk l.tiles[i];
            };
            const s = src orelse continue;
            composeTile(out, s, l.opacity, l.blend);
        }
        d.comp_ok[i] = true;
        return out;
    }

    // The composed pixel (straight ARGB)
    pub fn pixel(d: *Doc, x: i32, y: i32) u32 {
        if (x < 0 or y < 0 or x >= d.width or y >= d.height) return 0;
        const t = d.composed(@divFloor(x, tile), @divFloor(y, tile)) orelse return 0;
        return t[@intCast(@mod(y, tile) * tile + @mod(x, tile))];
    }
};

pub fn freeTiles(alloc: std.mem.Allocator, tiles: []?*Tile) void {
    for (tiles) |*t| if (t.*) |p| {
        alloc.destroy(p);
        t.* = null;
    };
}

// COLORS

pub fn argb(a: u8, r: u8, g: u8, b: u8) u32 {
    return @as(u32, a) << 24 | @as(u32, r) << 16 | @as(u32, g) << 8 | b;
}

pub fn alphaOf(c: u32) u8 {
    return @truncate(c >> 24);
}

pub fn chan(c: u32, shift: u5) u8 {
    return @truncate(c >> shift);
}

fn mul255(a: u32, b: u32) u32 {
    const t = a * b + 128;
    return (t + (t >> 8)) >> 8;
}

// One channel of a blend mode, both 0-255
fn blendChan(mode: Blend, d: u32, s: u32) u32 {
    return switch (mode) {
        .normal => s,
        .multiply => mul255(d, s),
        .screen => d + s - mul255(d, s),
        .overlay => if (d < 128) mul255(2 * d, s) else 255 - mul255(2 * (255 - d), 255 - s),
        .darken => @min(d, s),
        .lighten => @max(d, s),
        .difference => if (d > s) d - s else s - d,
        .add => @min(255, d + s),
    };
}

// src over dst: src's alpha times opacity, the blend mode where both
// are there (straight colors in and out)
pub fn over(dst: u32, src: u32, opacity: u8, mode: Blend) u32 {
    const sa = mul255(src >> 24, opacity);
    if (sa == 0) return dst;
    const da = dst >> 24;
    if (da == 0 and mode != .normal) return (sa << 24) | (src & 0xFFFFFF);
    if (mode == .normal and sa == 255) return src | 0xFF000000;
    const oa = sa + mul255(da, 255 - sa);
    if (oa == 0) return 0;
    var out: u32 = oa << 24;
    var shift: u5 = 0;
    while (true) : (shift += 8) {
        const sc = (src >> shift) & 0xFF;
        const dc = (dst >> shift) & 0xFF;
        const b = blendChan(mode, dc, sc);
        // (1-da)*sa*sc + sa*da*B + (1-sa)*da*dc, over oa:
        const num = mul255(255 - da, mul255(sa, sc)) + mul255(sa, mul255(da, b)) + mul255(255 - sa, mul255(da, dc));
        const c = @min(255, (num * 255 + oa / 2) / oa);
        out |= @as(u32, c) << shift;
        if (shift == 16) break;
    }
    return out;
}

pub fn composeTile(out: *Tile, src: *const Tile, opacity: u8, mode: Blend) void {
    for (out, src) |*o, s| {
        if (s >> 24 == 0) continue;
        o.* = over(o.*, s, opacity, mode);
    }
}

// HSL AND ITS WAY BACK, for the adjustments: h 0-360, s and l 0-1
pub fn toHsl(c: u32) [3]f32 {
    const r = @as(f32, @floatFromInt(chan(c, 16))) / 255;
    const g = @as(f32, @floatFromInt(chan(c, 8))) / 255;
    const b = @as(f32, @floatFromInt(chan(c, 0))) / 255;
    const mx = @max(r, @max(g, b));
    const mn = @min(r, @min(g, b));
    const l = (mx + mn) / 2;
    if (mx == mn) return .{ 0, 0, l };
    const d = mx - mn;
    const s = if (l > 0.5) d / (2 - mx - mn) else d / (mx + mn);
    var h: f32 = if (mx == r) (g - b) / d + (if (g < b) @as(f32, 6) else 0) else if (mx == g) (b - r) / d + 2 else (r - g) / d + 4;
    h *= 60;
    return .{ h, s, l };
}

fn hue(p: f32, q: f32, t0: f32) f32 {
    var t = t0;
    if (t < 0) t += 1;
    if (t > 1) t -= 1;
    if (t < 1.0 / 6.0) return p + (q - p) * 6 * t;
    if (t < 0.5) return q;
    if (t < 2.0 / 3.0) return p + (q - p) * (2.0 / 3.0 - t) * 6;
    return p;
}

pub fn fromHsl(alpha: u8, h: f32, s: f32, l: f32) u32 {
    var r = l;
    var g = l;
    var b = l;
    if (s > 0) {
        const q = if (l < 0.5) l * (1 + s) else l + s - l * s;
        const p = 2 * l - q;
        const hh = h / 360;
        r = hue(p, q, hh + 1.0 / 3.0);
        g = hue(p, q, hh);
        b = hue(p, q, hh - 1.0 / 3.0);
    }
    return argb(alpha, unit(r), unit(g), unit(b));
}

pub fn unit(v: f32) u8 {
    return @intFromFloat(std.math.clamp(v * 255 + 0.5, 0, 255));
}

test "over: opaque normal replaces, half alpha mixes" {
    try std.testing.expectEqual(@as(u32, 0xFF00FF00), over(0xFFFF0000, 0xFF00FF00, 255, .normal));
    const m = over(0xFF000000, 0xFFFFFFFF, 128, .normal);
    try std.testing.expect(chan(m, 16) > 120 and chan(m, 16) < 136 and alphaOf(m) == 255);
    try std.testing.expectEqual(@as(u32, 0x80FF0000), over(0, 0x80FF0000, 255, .normal));
    try std.testing.expectEqual(@as(u32, 0xFF000000), over(0xFFFFFFFF, 0xFF000000, 255, .multiply));
}

test "hsl round trip" {
    const c: u32 = 0xFF3366CC;
    const h = toHsl(c);
    const back = fromHsl(0xFF, h[0], h[1], h[2]);
    try std.testing.expect(@abs(@as(i32, chan(back, 16)) - 0x33) <= 1 and @abs(@as(i32, chan(back, 0)) - 0xCC) <= 1);
}

test "doc: tiles made on demand, composed" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 100, 70);
    defer d.deinit();
    const l = try d.newLayer("Background");
    try d.insertLayer(0, l);
    const t = try d.tileOf(l, 1, 1);
    t[0] = 0xFF112233;
    try std.testing.expectEqual(@as(u32, 0xFF112233), d.get(l, 64, 64));
    try std.testing.expectEqual(@as(u32, 0xFF112233), d.pixel(64, 64));
    try std.testing.expectEqual(@as(u32, 0), d.pixel(0, 0));
    d.trim(l, 0, 0);
    t[0] = 0;
    d.trim(l, 1, 1);
    try std.testing.expect(l.tiles[d.tileIndex(1, 1)] == null);
}
