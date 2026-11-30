// LAYER EFFECTS from a layer's shape (its alpha): a drop shadow under
// it, a stroke around or inside it, a bevel lit from one side. Drawn
// into the layer's effect tiles, which the picture shows instead.
const std = @import("std");
const image = @import("image.zig");
const filters = @import("filters.zig");
const Doc = image.Doc;
const Layer = image.Layer;
const tile = image.tile;

// The effect tiles made again (only when the layer changed)
pub fn update(alloc: std.mem.Allocator, doc: *Doc, l: *Layer) void {
    if (!l.fx_dirty) return;
    l.fx_dirty = false;
    if (!l.fx.any()) return;
    render(alloc, doc, l) catch {
        // without memory: the layer as it is, no effects:
        if (l.fx_tiles) |f| image.freeTiles(alloc, f);
    };
}

fn render(alloc: std.mem.Allocator, doc: *Doc, l: *Layer) !void {
    const fx = l.fx;
    if (l.fx_tiles == null) {
        const f = try alloc.alloc(?*image.Tile, l.tiles.len);
        @memset(f, null);
        l.fx_tiles = f;
    }
    const out_tiles = l.fx_tiles.?;
    image.freeTiles(alloc, out_tiles);
    const reach: i32 = @max(@max(if (fx.shadow) @as(i32, @max(@abs(fx.shadow_dx), @abs(fx.shadow_dy))) + @as(i32, fx.shadow_blur) * 2 else 0, if (fx.stroke and !fx.stroke_inside) @as(i32, fx.stroke_size) + 1 else 0), 0) + 2;
    const b = filters.bounds(doc, l, reach) orelse return;
    var r = try filters.take(alloc, doc, l, b);
    defer r.free(alloc);
    const w: usize = @intCast(r.w);
    const h: usize = @intCast(r.h);
    const n = w * h;
    const alpha = try alloc.alloc(u8, n);
    defer alloc.free(alpha);
    for (r.px, alpha) |c, *a| a.* = @intCast(c >> 24);
    const out = try alloc.alloc(u32, n);
    defer alloc.free(out);
    @memset(out, 0);
    // THE SHADOW: the shape moved and blurred, under all:
    if (fx.shadow) {
        const sh = try alloc.alloc(u8, n);
        defer alloc.free(sh);
        @memset(sh, 0);
        var y: usize = 0;
        while (y < h) : (y += 1) {
            const sy = @as(isize, @intCast(y)) - fx.shadow_dy;
            if (sy < 0 or sy >= @as(isize, @intCast(h))) continue;
            var x: usize = 0;
            while (x < w) : (x += 1) {
                const sx = @as(isize, @intCast(x)) - fx.shadow_dx;
                if (sx < 0 or sx >= @as(isize, @intCast(w))) continue;
                sh[y * w + x] = alpha[@as(usize, @intCast(sy)) * w + @as(usize, @intCast(sx))];
            }
        }
        try filters.blurPlane(alloc, sh, w, h, fx.shadow_blur);
        const ca: u32 = fx.shadow_color >> 24;
        for (out, sh) |*o, s| {
            const a = (@as(u32, s) * ca / 255) * fx.shadow_opacity / 100;
            if (a > 0) o.* = image.over(o.*, (fx.shadow_color & 0xFFFFFF) | (a << 24), 255, .normal);
        }
    }
    // THE STROKE outside: by the distance to the shape:
    if (fx.stroke and !fx.stroke_inside) {
        const dist = try distance(alloc, alpha, w, h, false);
        defer alloc.free(dist);
        const ca: u32 = fx.stroke_color >> 24;
        for (out, dist, alpha) |*o, d, a| {
            if (a == 255) continue;
            const cov = std.math.clamp(@as(f32, @floatFromInt(fx.stroke_size)) + 0.5 - d, 0, 1);
            const sa: u32 = @intFromFloat(cov * @as(f32, @floatFromInt(ca)));
            if (sa > 0) o.* = image.over(o.*, (fx.stroke_color & 0xFFFFFF) | (sa << 24), 255, .normal);
        }
    }
    // THE LAYER, its bevel and inside stroke on it:
    const shade = if (fx.bevel) try bevel(alloc, alpha, w, h, fx) else null;
    defer if (shade) |s| alloc.free(s);
    const inner = if (fx.stroke and fx.stroke_inside) try distance(alloc, alpha, w, h, true) else null;
    defer if (inner) |s| alloc.free(s);
    for (out, r.px, 0..) |*o, c, i| {
        if (c >> 24 == 0) continue;
        var p = c;
        if (shade) |s| {
            const v = s[i];
            if (v > 0) p = mix(p, fx.bevel_light, v) else if (v < 0) p = mix(p, fx.bevel_dark, -v);
        }
        if (inner) |d| {
            const cov = std.math.clamp(@as(f32, @floatFromInt(fx.stroke_size)) + 0.5 - d[i], 0, 1);
            if (cov > 0) p = mix(p, fx.stroke_color, cov * @as(f32, @floatFromInt(fx.stroke_color >> 24)) / 255);
        }
        o.* = image.over(o.*, p, 255, .normal);
    }
    // into tiles (only the painted ones kept):
    var y: i32 = r.y0;
    while (y < r.y0 + r.h) : (y += 1) {
        var x: i32 = r.x0;
        while (x < r.x0 + r.w) : (x += 1) {
            const v = out[@intCast((y - r.y0) * r.w + (x - r.x0))];
            if (v >> 24 == 0) continue;
            const i = doc.tileIndex(@divFloor(x, tile), @divFloor(y, tile));
            if (out_tiles[i] == null) {
                const t = try alloc.create(image.Tile);
                @memset(t, 0);
                out_tiles[i] = t;
            }
            out_tiles[i].?[@intCast(@mod(y, tile) * tile + @mod(x, tile))] = v;
        }
    }
}

// The color c moved toward k by f (0-1), its alpha kept
fn mix(c: u32, k: u32, f: f32) u32 {
    var out = c & 0xFF000000;
    var shift: u5 = 0;
    while (shift <= 16) : (shift += 8) {
        const a: f32 = @floatFromInt(image.chan(c, shift));
        const b: f32 = @floatFromInt(image.chan(k, shift));
        out |= @as(u32, image.unit((a + (b - a) * std.math.clamp(f, 0, 1)) / 255)) << shift;
    }
    return out;
}

// THE BEVEL: the shape blurred into heights, its slope's normal lit
// from the angle (30 degrees up); + toward the light color, - the
// dark one, inside the shape only
fn bevel(alloc: std.mem.Allocator, alpha: []const u8, w: usize, h: usize, fx: image.Effects) ![]f32 {
    const n = w * h;
    const height = try alloc.alloc(u8, n);
    defer alloc.free(height);
    @memcpy(height, alpha);
    try filters.blurPlane(alloc, height, w, h, @max(1, fx.bevel_size));
    const shade = try alloc.alloc(f32, n);
    errdefer alloc.free(shade);
    const ang = @as(f32, @floatFromInt(fx.bevel_angle)) * std.math.pi / 180;
    const elev: f32 = 30.0 * std.math.pi / 180.0;
    const lx = @cos(ang) * @cos(elev);
    const ly = -@sin(ang) * @cos(elev);
    const lz = @sin(elev);
    // steeper with depth, gentler with size:
    const k = @as(f32, @floatFromInt(fx.bevel_depth)) / 100 * 4 / @as(f32, @floatFromInt(@max(1, fx.bevel_size)));
    const sign: f32 = if (fx.bevel_down) -1 else 1;
    var y: usize = 0;
    while (y < h) : (y += 1) {
        var x: usize = 0;
        while (x < w) : (x += 1) {
            const i = y * w + x;
            if (alpha[i] == 0) {
                shade[i] = 0;
                continue;
            }
            const xl = height[y * w + (if (x > 0) x - 1 else x)];
            const xr = height[y * w + @min(w - 1, x + 1)];
            const yu = height[(if (y > 0) y - 1 else y) * w + x];
            const yd = height[@min(h - 1, y + 1) * w + x];
            const gx = sign * k * (@as(f32, @floatFromInt(xr)) - @as(f32, @floatFromInt(xl))) / 255;
            const gy = sign * k * (@as(f32, @floatFromInt(yd)) - @as(f32, @floatFromInt(yu))) / 255;
            const len = @sqrt(gx * gx + gy * gy + 1);
            const lit = (-gx * lx + -gy * ly + lz) / len - lz;
            shade[i] = std.math.clamp(lit * 2, -1, 1) * @as(f32, @floatFromInt(alpha[i])) / 255;
        }
    }
    if (fx.bevel_soften > 0) {
        // softened: the shade blurred as a plane (128 the flat):
        const tmp = try alloc.alloc(u8, n);
        defer alloc.free(tmp);
        for (shade, tmp) |s, *t| t.* = @intFromFloat(std.math.clamp(s * 127 + 128, 0, 255));
        try filters.blurPlane(alloc, tmp, w, h, fx.bevel_soften);
        for (shade, tmp, alpha) |*s, t, a| s.* = if (a == 0) 0 else (@as(f32, @floatFromInt(t)) - 128) / 127;
    }
    return shade;
}

// The distance of each pixel to the shape (inside: to its outside),
// two passes of the 3 x 3 chamfer (1, the square root of 2)
fn distance(alloc: std.mem.Allocator, alpha: []const u8, w: usize, h: usize, inside: bool) ![]f32 {
    const d = try alloc.alloc(f32, w * h);
    const far: f32 = 1e9;
    for (d, alpha) |*v, a| {
        const in_shape = a >= 128;
        v.* = if (in_shape != inside) 0 else far;
    }
    const diag: f32 = std.math.sqrt2;
    var y: usize = 0;
    while (y < h) : (y += 1) {
        var x: usize = 0;
        while (x < w) : (x += 1) {
            const i = y * w + x;
            if (x > 0) d[i] = @min(d[i], d[i - 1] + 1);
            if (y > 0) {
                d[i] = @min(d[i], d[i - w] + 1);
                if (x > 0) d[i] = @min(d[i], d[i - w - 1] + diag);
                if (x + 1 < w) d[i] = @min(d[i], d[i - w + 1] + diag);
            }
        }
    }
    y = h;
    while (y > 0) {
        y -= 1;
        var x = w;
        while (x > 0) {
            x -= 1;
            const i = y * w + x;
            if (x + 1 < w) d[i] = @min(d[i], d[i + 1] + 1);
            if (y + 1 < h) {
                d[i] = @min(d[i], d[i + w] + 1);
                if (x + 1 < w) d[i] = @min(d[i], d[i + w + 1] + diag);
                if (x > 0) d[i] = @min(d[i], d[i + w - 1] + diag);
            }
        }
    }
    // the edge's pixels half way between:
    for (d, alpha) |*v, a| {
        const in_shape = a >= 128;
        if (in_shape != inside and v.* == 0) v.* = 0 else v.* -= 0.5;
    }
    return d;
}

test "shadow below, stroke around, bevel lights one side" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 64, 64);
    defer d.deinit();
    const l = try d.newLayer("Button");
    try d.insertLayer(0, l);
    const t = try d.tileOf(l, 0, 0);
    var y: usize = 20;
    while (y < 40) : (y += 1) @memset(t[y * 64 + 20 .. y * 64 + 40], 0xFF808080);
    l.fx = .{ .shadow = true, .shadow_dx = 5, .shadow_dy = 5, .stroke = true, .stroke_size = 2, .stroke_color = 0xFFFF0000, .bevel = true, .bevel_size = 4 };
    update(a, d, l);
    const f = l.fx_tiles.?[0].?;
    // stroke just outside the left edge:
    try std.testing.expect(image.chan(f[30 * 64 + 18], 16) > 200);
    // shadow below right, past the stroke:
    try std.testing.expect(image.alphaOf(f[43 * 64 + 43]) > 0);
    // lit from the upper left: the top left lighter than the bottom right:
    try std.testing.expect(image.chan(f[21 * 64 + 21], 8) > image.chan(f[38 * 64 + 38], 8));
    d.freeLayer(d.layers.pop().?);
}
