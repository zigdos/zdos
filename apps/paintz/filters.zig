// FILTERS AND ADJUSTMENTS on a layer, inside the selection: the
// layer's painted part (and the room a filter reaches) taken out as
// planes, changed, put back tile by tile with the history told
const std = @import("std");
const image = @import("image.zig");
const history = @import("history.zig");
const Doc = image.Doc;
const Layer = image.Layer;
const tile = image.tile;

pub const Kind = enum { blur, pixelate, sharpen, brightness, hue, invert, grayscale };

pub const Params = struct {
    radius: i32 = 4, // blur, sharpen
    size: i32 = 8, // pixelate's blocks
    amount: i32 = 100, // sharpen, percent
    brightness: i32 = 0, // -100 to 100
    contrast: i32 = 0, // -100 to 100
    hue: i32 = 0, // -180 to 180
    saturation: i32 = 0, // -100 to 100
    lightness: i32 = 0, // -100 to 100
};

pub const names = [_][]const u8{ "Blur", "Pixelate", "Sharpen", "Brightness and contrast", "Hue and saturation", "Invert", "Grayscale" };

// A REGION of the picture, its pixels in a row-major array
pub const Region = struct {
    x0: i32,
    y0: i32,
    w: i32,
    h: i32,
    px: []u32,

    pub fn at(r: *const Region, x: i32, y: i32) u32 {
        return r.px[@intCast((y - r.y0) * r.w + (x - r.x0))];
    }

    pub fn free(r: *Region, alloc: std.mem.Allocator) void {
        alloc.free(r.px);
    }
};

// The layer's painted tiles' bounds, grown by margin, in the picture
pub fn bounds(doc: *const Doc, l: *const Layer, margin: i32) ?[4]i32 {
    var x0: i32 = doc.width;
    var y0: i32 = doc.height;
    var x1: i32 = 0;
    var y1: i32 = 0;
    for (l.tiles, 0..) |t, i| if (t != null) {
        const tx: i32 = @intCast(i % @as(usize, @intCast(doc.tw)));
        const ty: i32 = @intCast(i / @as(usize, @intCast(doc.tw)));
        x0 = @min(x0, tx * tile);
        y0 = @min(y0, ty * tile);
        x1 = @max(x1, (tx + 1) * tile);
        y1 = @max(y1, (ty + 1) * tile);
    };
    if (x1 <= x0) return null;
    return .{ @max(0, x0 - margin), @max(0, y0 - margin), @min(doc.width, x1 + margin), @min(doc.height, y1 + margin) };
}

pub fn take(alloc: std.mem.Allocator, doc: *const Doc, l: *const Layer, b: [4]i32) !Region {
    const w = b[2] - b[0];
    const h = b[3] - b[1];
    const px = try alloc.alloc(u32, @intCast(w * h));
    var y = b[1];
    while (y < b[3]) : (y += 1) {
        var x = b[0];
        while (x < b[2]) : (x += 1) px[@intCast((y - b[1]) * w + (x - b[0]))] = doc.get(l, x, y);
    }
    return .{ .x0 = b[0], .y0 = b[1], .w = w, .h = h, .px = px };
}

// Back into the layer, where the selection lets
pub fn put(doc: *Doc, l: *Layer, hist: ?*history.History, r: *const Region) !void {
    var ty = @divFloor(r.y0, tile);
    while (ty <= @divFloor(r.y0 + r.h - 1, tile)) : (ty += 1) {
        var tx = @divFloor(r.x0, tile);
        while (tx <= @divFloor(r.x0 + r.w - 1, tile)) : (tx += 1) {
            if (hist) |h| h.before(doc, l, tx, ty);
            const t = try doc.tileOf(l, tx, ty);
            var k: usize = 0;
            while (k < image.tile_px) : (k += 1) {
                const x = tx * tile + @as(i32, @intCast(k % tile));
                const y = ty * tile + @as(i32, @intCast(k / tile));
                if (x < r.x0 or y < r.y0 or x >= r.x0 + r.w or y >= r.y0 + r.h or x >= doc.width or y >= doc.height) continue;
                if (doc.selection) |sel| if (!sel.contains(x, y)) continue;
                t[k] = r.at(x, y);
            }
            doc.trim(l, tx, ty);
            doc.dirtyTile(tx, ty);
        }
    }
    doc.layerChanged(l);
}

// PREMULTIPLIED PLANES: blurs and averages without dark fringes
pub const Planes = struct {
    w: usize,
    h: usize,
    p: [4][]u8, // a, r, g, b (colors times alpha)

    pub fn of(alloc: std.mem.Allocator, r: *const Region) !Planes {
        const n = r.px.len;
        var pl: Planes = .{ .w = @intCast(r.w), .h = @intCast(r.h), .p = undefined };
        var made: usize = 0;
        errdefer for (pl.p[0..made]) |q| alloc.free(q);
        while (made < 4) : (made += 1) pl.p[made] = try alloc.alloc(u8, n);
        for (r.px, 0..) |c, i| {
            const a: u32 = c >> 24;
            pl.p[0][i] = @intCast(a);
            pl.p[1][i] = @intCast((((c >> 16) & 0xFF) * a + 127) / 255);
            pl.p[2][i] = @intCast((((c >> 8) & 0xFF) * a + 127) / 255);
            pl.p[3][i] = @intCast(((c & 0xFF) * a + 127) / 255);
        }
        return pl;
    }

    pub fn back(pl: *const Planes, r: *Region) void {
        for (r.px, 0..) |*c, i| {
            const a: u32 = pl.p[0][i];
            if (a == 0) {
                c.* = 0;
                continue;
            }
            const red: u32 = @min(255, (@as(u32, pl.p[1][i]) * 255 + a / 2) / a);
            const g: u32 = @min(255, (@as(u32, pl.p[2][i]) * 255 + a / 2) / a);
            const b: u32 = @min(255, (@as(u32, pl.p[3][i]) * 255 + a / 2) / a);
            c.* = (a << 24) | (red << 16) | (g << 8) | b;
        }
    }

    pub fn free(pl: *Planes, alloc: std.mem.Allocator) void {
        for (pl.p) |q| alloc.free(q);
    }
};

// A box blur of radius r, once across and once down
fn boxPass(alloc: std.mem.Allocator, plane: []u8, w: usize, h: usize, r: usize) !void {
    if (r == 0) return;
    const tmp = try alloc.alloc(u8, @max(w, h));
    defer alloc.free(tmp);
    const span = 2 * r + 1;
    // rows:
    var y: usize = 0;
    while (y < h) : (y += 1) {
        const row = plane[y * w ..][0..w];
        var sum: u32 = 0;
        var i: isize = -@as(isize, @intCast(r));
        while (i <= @as(isize, @intCast(r))) : (i += 1) sum += row[clampIdx(i, w)];
        var x: usize = 0;
        while (x < w) : (x += 1) {
            tmp[x] = @intCast((sum + span / 2) / span);
            sum += row[clampIdx(@as(isize, @intCast(x + r + 1)), w)];
            sum -= row[clampIdx(@as(isize, @intCast(x)) - @as(isize, @intCast(r)), w)];
        }
        @memcpy(row, tmp[0..w]);
    }
    // columns:
    var x: usize = 0;
    while (x < w) : (x += 1) {
        var sum: u32 = 0;
        var i: isize = -@as(isize, @intCast(r));
        while (i <= @as(isize, @intCast(r))) : (i += 1) sum += plane[clampIdx(i, h) * w + x];
        y = 0;
        while (y < h) : (y += 1) {
            tmp[y] = @intCast((sum + span / 2) / span);
            sum += plane[clampIdx(@as(isize, @intCast(y + r + 1)), h) * w + x];
            sum -= plane[clampIdx(@as(isize, @intCast(y)) - @as(isize, @intCast(r)), h) * w + x];
        }
        y = 0;
        while (y < h) : (y += 1) plane[y * w + x] = tmp[y];
    }
}

fn clampIdx(i: isize, n: usize) usize {
    if (i < 0) return 0;
    if (i >= @as(isize, @intCast(n))) return n - 1;
    return @intCast(i);
}

// Close to a Gaussian of that radius: three box blurs, each a third
pub fn blurPlane(alloc: std.mem.Allocator, plane: []u8, w: usize, h: usize, radius: usize) !void {
    if (radius == 0) return;
    const r = @max(1, (radius + 2) / 3);
    var k: usize = 0;
    while (k < 3) : (k += 1) try boxPass(alloc, plane, w, h, r);
}

pub fn apply(alloc: std.mem.Allocator, doc: *Doc, l: *Layer, hist: ?*history.History, kind: Kind, p: Params) !void {
    const margin: i32 = switch (kind) {
        .blur, .sharpen => p.radius * 2,
        else => 0,
    };
    const b = bounds(doc, l, margin) orelse return;
    var r = try take(alloc, doc, l, b);
    defer r.free(alloc);
    switch (kind) {
        .blur, .sharpen => {
            var pl = try Planes.of(alloc, &r);
            defer pl.free(alloc);
            if (kind == .blur) {
                for (pl.p) |q| try blurPlane(alloc, q, pl.w, pl.h, @intCast(@max(1, p.radius)));
                pl.back(&r);
            } else {
                var orig = try Planes.of(alloc, &r);
                defer orig.free(alloc);
                for (pl.p[1..]) |q| try blurPlane(alloc, q, pl.w, pl.h, @intCast(@max(1, p.radius)));
                for (1..4) |c| for (orig.p[c], pl.p[c]) |o, *bl| {
                    const v = @as(i32, o) + @divTrunc((@as(i32, o) - bl.*) * p.amount, 100);
                    bl.* = @intCast(std.math.clamp(v, 0, 255));
                };
                // the alpha kept, colors no more than it:
                @memcpy(pl.p[0], orig.p[0]);
                for (1..4) |c| for (pl.p[c], pl.p[0]) |*v, a| {
                    if (v.* > a) v.* = a;
                };
                pl.back(&r);
            }
        },
        .pixelate => {
            const s: usize = @intCast(@max(2, p.size));
            var pl = try Planes.of(alloc, &r);
            defer pl.free(alloc);
            // blocks aligned to the picture, not the region:
            const ox: usize = @intCast(@mod(r.x0, @as(i32, @intCast(s))));
            const oy: usize = @intCast(@mod(r.y0, @as(i32, @intCast(s))));
            var by: usize = 0;
            while (by < pl.h + oy) : (by += s) {
                var bx: usize = 0;
                while (bx < pl.w + ox) : (bx += s) {
                    const y0 = if (by > oy) by - oy else 0;
                    const x0 = if (bx > ox) bx - ox else 0;
                    const y1 = @min(pl.h, by + s - oy);
                    const x1 = @min(pl.w, bx + s - ox);
                    if (x1 <= x0 or y1 <= y0) continue;
                    for (pl.p) |q| {
                        var sum: u32 = 0;
                        var yy = y0;
                        while (yy < y1) : (yy += 1) for (q[yy * pl.w + x0 .. yy * pl.w + x1]) |v| {
                            sum += v;
                        };
                        const avg: u8 = @intCast(sum / @as(u32, @intCast((x1 - x0) * (y1 - y0))));
                        yy = y0;
                        while (yy < y1) : (yy += 1) @memset(q[yy * pl.w + x0 .. yy * pl.w + x1], avg);
                    }
                }
            }
            pl.back(&r);
        },
        .brightness => {
            const bright: f32 = @as(f32, @floatFromInt(p.brightness)) * 1.28;
            const c: f32 = @as(f32, @floatFromInt(std.math.clamp(p.contrast, -100, 99))) / 100;
            const factor = (1 + c) / (1 - c);
            for (r.px) |*px| px.* = mapRgb(px.*, struct {
                fn f(v: f32, args: [2]f32) f32 {
                    return (v - 128) * args[1] + 128 + args[0];
                }
            }.f, .{ bright, factor });
        },
        .hue => {
            const dh: f32 = @floatFromInt(p.hue);
            const ds: f32 = @as(f32, @floatFromInt(p.saturation)) / 100;
            const dl: f32 = @as(f32, @floatFromInt(p.lightness)) / 100;
            for (r.px) |*px| {
                if (px.* >> 24 == 0) continue;
                var hsl = image.toHsl(px.*);
                hsl[0] = @mod(hsl[0] + dh, 360);
                hsl[1] = std.math.clamp(if (ds >= 0) hsl[1] + (1 - hsl[1]) * ds else hsl[1] * (1 + ds), 0, 1);
                hsl[2] = std.math.clamp(if (dl >= 0) hsl[2] + (1 - hsl[2]) * dl else hsl[2] * (1 + dl), 0, 1);
                px.* = image.fromHsl(image.alphaOf(px.*), hsl[0], hsl[1], hsl[2]);
            }
        },
        .invert => for (r.px) |*px| {
            if (px.* >> 24 != 0) px.* ^= 0x00FFFFFF;
        },
        .grayscale => for (r.px) |*px| {
            const c = px.*;
            const y: u32 = (@as(u32, image.chan(c, 16)) * 77 + @as(u32, image.chan(c, 8)) * 150 + @as(u32, image.chan(c, 0)) * 29 + 128) >> 8;
            px.* = (c & 0xFF000000) | (y << 16) | (y << 8) | y;
        },
    }
    if (hist) |h| h.begin(names[@intFromEnum(kind)]);
    try put(doc, l, hist, &r);
    if (hist) |h| h.commit(doc);
}

fn mapRgb(c: u32, f: *const fn (f32, [2]f32) f32, args: [2]f32) u32 {
    if (c >> 24 == 0) return c;
    var out = c & 0xFF000000;
    var shift: u5 = 0;
    while (shift <= 16) : (shift += 8) {
        const v = f(@floatFromInt(image.chan(c, shift)), args);
        out |= @as(u32, image.unit(v / 255)) << shift;
    }
    return out;
}

test "blur spreads, keeps the total roughly" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 64, 64);
    defer d.deinit();
    const l = try d.newLayer("L");
    try d.insertLayer(0, l);
    const t = try d.tileOf(l, 0, 0);
    t[32 * 64 + 32] = 0xFFFFFFFF;
    try apply(a, d, l, null, .blur, .{ .radius = 3 });
    try std.testing.expect(image.alphaOf(d.get(l, 33, 32)) > 0);
    try std.testing.expect(image.alphaOf(d.get(l, 32, 32)) < 255);
    // colors don't darken at the edge (premultiplied):
    try std.testing.expectEqual(@as(u32, 0xFFFFFF), d.get(l, 33, 32) & 0xFFFFFF);
}

test "pixelate, invert, grayscale, hue, brightness" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 64, 64);
    defer d.deinit();
    const l = try d.newLayer("L");
    try d.insertLayer(0, l);
    const t = try d.tileOf(l, 0, 0);
    for (t, 0..) |*p, i| p.* = if (i % 2 == 0) 0xFF000000 else 0xFFFFFFFF;
    try apply(a, d, l, null, .pixelate, .{ .size = 4 });
    const g = d.get(l, 1, 1);
    try std.testing.expect(image.chan(g, 16) > 100 and image.chan(g, 16) < 160);
    try apply(a, d, l, null, .invert, .{});
    try apply(a, d, l, null, .grayscale, .{});
    @memset(t, 0xFFFF0000);
    try apply(a, d, l, null, .hue, .{ .hue = 120 });
    try std.testing.expect(image.chan(d.get(l, 0, 0), 8) > 200);
    try apply(a, d, l, null, .brightness, .{ .brightness = -100 });
    try std.testing.expect(image.chan(d.get(l, 0, 0), 8) < 140);
}
