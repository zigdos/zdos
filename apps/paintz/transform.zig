// SCALE, ROTATE, FLIP, CROP: a layer's pixels (the selected ones
// when there's a selection) or the whole picture's, drawn again
// through a map from each new pixel to its place in the old. Samples
// are bilinear on premultiplied colors, several of them a pixel
// when shrinking, so nothing gets dark edges or jagged.
const std = @import("std");
const image = @import("image.zig");
const history = @import("history.zig");
const Doc = image.Doc;
const Layer = image.Layer;
const Tile = image.Tile;
const tile = image.tile;

// From a new pixel's place to the old: ox = a x + b y + c,
// oy = d x + e y + f
pub const Map = struct {
    a: f32 = 1,
    b: f32 = 0,
    c: f32 = 0,
    d: f32 = 0,
    e: f32 = 1,
    f: f32 = 0,
    smooth: bool = true, // false: the nearest pixel (exact moves)

    pub fn at(m: Map, x: f32, y: f32) [2]f32 {
        return .{ m.a * x + m.b * y + m.c, m.d * x + m.e * y + m.f };
    }

    // The other way: from the old place to the new
    pub fn inverse(m: Map) Map {
        const det = m.a * m.e - m.b * m.d;
        if (@abs(det) < 1e-9) return m;
        const ia = m.e / det;
        const ib = -m.b / det;
        const id = -m.d / det;
        const ie = m.a / det;
        return .{ .a = ia, .b = ib, .c = -(ia * m.c + ib * m.f), .d = id, .e = ie, .f = -(id * m.c + ie * m.f), .smooth = m.smooth };
    }

    // How many old pixels a new one spans, at most (the samples
    // taken across it)
    fn spread(m: Map) u32 {
        const sx = @sqrt(m.a * m.a + m.d * m.d);
        const sy = @sqrt(m.b * m.b + m.e * m.e);
        const s = @max(sx, sy);
        return std.math.clamp(@as(u32, @intFromFloat(@ceil(s))), 1, 4);
    }

    pub fn scaleAbout(cx: f32, cy: f32, sx: f32, sy: f32) Map {
        return .{ .a = 1 / sx, .c = cx - cx / sx, .e = 1 / sy, .f = cy - cy / sy };
    }

    // Turned deg degrees clockwise about cx, cy
    pub fn rotateAbout(cx: f32, cy: f32, deg: f32) Map {
        const r = deg * std.math.pi / 180.0;
        const co = @cos(r);
        const si = @sin(r);
        return .{ .a = co, .b = si, .c = cx - co * cx - si * cy, .d = -si, .e = co, .f = cy + si * cx - co * cy };
    }
};

// The old pixels, read where the selection lets
const Source = struct {
    tiles: []?*Tile,
    tw: i32,
    w: i32,
    h: i32,
    sel: ?image.Selection = null,

    fn get(s: *const Source, x: i32, y: i32) u32 {
        if (x < 0 or y < 0 or x >= s.w or y >= s.h) return 0;
        if (s.sel) |sel| if (!sel.contains(x, y)) return 0;
        const t = s.tiles[@intCast(@divFloor(y, tile) * s.tw + @divFloor(x, tile))] orelse return 0;
        return t[@intCast(@mod(y, tile) * tile + @mod(x, tile))];
    }

    // Premultiplied at x, y (pixel centres at .5)
    fn bilinear(s: *const Source, x: f32, y: f32, acc: *[4]f32) void {
        const fx = x - 0.5;
        const fy = y - 0.5;
        const x0: i32 = @intFromFloat(@floor(fx));
        const y0: i32 = @intFromFloat(@floor(fy));
        const tx = fx - @floor(fx);
        const ty = fy - @floor(fy);
        const ws = [4]f32{ (1 - tx) * (1 - ty), tx * (1 - ty), (1 - tx) * ty, tx * ty };
        const ps = [4]u32{ s.get(x0, y0), s.get(x0 + 1, y0), s.get(x0, y0 + 1), s.get(x0 + 1, y0 + 1) };
        for (ws, ps) |wt, p| {
            if (p >> 24 == 0 or wt == 0) continue;
            const al = @as(f32, @floatFromInt(p >> 24)) * wt;
            acc[0] += al;
            acc[1] += al * @as(f32, @floatFromInt(image.chan(p, 16)));
            acc[2] += al * @as(f32, @floatFromInt(image.chan(p, 8)));
            acc[3] += al * @as(f32, @floatFromInt(image.chan(p, 0)));
        }
    }

    fn sample(s: *const Source, m: Map, n: u32, x: i32, y: i32) u32 {
        if (!m.smooth) {
            const o = m.at(@as(f32, @floatFromInt(x)) + 0.5, @as(f32, @floatFromInt(y)) + 0.5);
            return s.get(@intFromFloat(@floor(o[0])), @intFromFloat(@floor(o[1])));
        }
        var acc = [4]f32{ 0, 0, 0, 0 };
        const nf: f32 = @floatFromInt(n);
        var j: u32 = 0;
        while (j < n) : (j += 1) {
            var i: u32 = 0;
            while (i < n) : (i += 1) {
                const px = @as(f32, @floatFromInt(x)) + (@as(f32, @floatFromInt(i)) + 0.5) / nf;
                const py = @as(f32, @floatFromInt(y)) + (@as(f32, @floatFromInt(j)) + 0.5) / nf;
                const o = m.at(px, py);
                s.bilinear(o[0], o[1], &acc);
            }
        }
        const al = acc[0] / (nf * nf);
        if (al < 0.5) return 0;
        const k = 1 / acc[0];
        return image.argb(@intFromFloat(@min(255, @round(al))), unit(acc[1] * k), unit(acc[2] * k), unit(acc[3] * k));
    }
};

fn unit(v: f32) u8 {
    return @intFromFloat(std.math.clamp(@round(v), 0, 255));
}

// Where the old content lands: its bounds through the map
fn landing(src: *const Source, m: Map, w: i32, h: i32) ?[4]i32 {
    var x0: i32 = src.w;
    var y0: i32 = src.h;
    var x1: i32 = 0;
    var y1: i32 = 0;
    for (src.tiles, 0..) |t, i| if (t != null) {
        const tx: i32 = @intCast(@mod(@as(i32, @intCast(i)), src.tw));
        const ty: i32 = @intCast(@divFloor(@as(i32, @intCast(i)), src.tw));
        x0 = @min(x0, tx * tile);
        y0 = @min(y0, ty * tile);
        x1 = @max(x1, (tx + 1) * tile);
        y1 = @max(y1, (ty + 1) * tile);
    };
    if (src.sel) |s| {
        x0 = @max(x0, s.x0);
        y0 = @max(y0, s.y0);
        x1 = @min(x1, s.x1);
        y1 = @min(y1, s.y1);
    }
    if (x1 <= x0 or y1 <= y0) return null;
    const fwd = m.inverse();
    var lo = [2]f32{ std.math.floatMax(f32), std.math.floatMax(f32) };
    var hi = [2]f32{ -std.math.floatMax(f32), -std.math.floatMax(f32) };
    for ([_][2]i32{ .{ x0, y0 }, .{ x1, y0 }, .{ x0, y1 }, .{ x1, y1 } }) |c| {
        const p = fwd.at(@floatFromInt(c[0]), @floatFromInt(c[1]));
        lo = .{ @min(lo[0], p[0]), @min(lo[1], p[1]) };
        hi = .{ @max(hi[0], p[0]), @max(hi[1], p[1]) };
    }
    const clampi = struct {
        fn f(v: f32, top: i32) i32 {
            return @intFromFloat(std.math.clamp(v, 0, @as(f32, @floatFromInt(top))));
        }
    }.f;
    const r = [4]i32{ clampi(@floor(lo[0]) - 2, w), clampi(@floor(lo[1]) - 2, h), clampi(@ceil(hi[0]) + 2, w), clampi(@ceil(hi[1]) + 2, h) };
    if (r[2] <= r[0] or r[3] <= r[1]) return null;
    return r;
}

// New tiles (w by h pixels) from the source through the map; keep:
// what stays under them (the unselected pixels), or null
fn render(alloc: std.mem.Allocator, src: *const Source, keep: ?*const Source, m: Map, w: i32, h: i32) ![]?*Tile {
    const tw = @divFloor(w + tile - 1, tile);
    const th = @divFloor(h + tile - 1, tile);
    const out = try alloc.alloc(?*Tile, @intCast(tw * th));
    @memset(out, null);
    errdefer {
        image.freeTiles(alloc, out);
        alloc.free(out);
    }
    const n = m.spread();
    const land = landing(src, m, w, h);
    var ty: i32 = 0;
    while (ty < th) : (ty += 1) {
        var tx: i32 = 0;
        while (tx < tw) : (tx += 1) {
            var buf: Tile = undefined;
            var any = false;
            for (&buf, 0..) |*o, k| {
                const x = tx * tile + @as(i32, @intCast(k % tile));
                const y = ty * tile + @as(i32, @intCast(k / tile));
                var v: u32 = if (keep) |kp| kp.get(x, y) else 0;
                if (land) |l| if (x >= l[0] and y >= l[1] and x < l[2] and y < l[3] and x < w and y < h) {
                    const moved = src.sample(m, n, x, y);
                    if (moved >> 24 != 0) v = image.over(v, moved, 255, .normal);
                };
                o.* = v;
                if (v >> 24 != 0) any = true;
            }
            if (!any) continue;
            const t = try alloc.create(Tile);
            t.* = buf;
            out[@intCast(ty * tw + tx)] = t;
        }
    }
    return out;
}

// ONE LAYER: its pixels through the map (the picture's size kept)
pub fn layer(alloc: std.mem.Allocator, doc: *Doc, l: *Layer, hist: ?*history.History, label: []const u8, m: Map) !void {
    const src: Source = .{ .tiles = l.tiles, .tw = doc.tw, .w = doc.width, .h = doc.height, .sel = doc.selection };
    // with a selection the rest stays: the old less the selected:
    const all: Source = .{ .tiles = l.tiles, .tw = doc.tw, .w = doc.width, .h = doc.height };
    const kept: ?KeepOut = if (doc.selection) |sel| .{ .src = all, .sel = sel } else null;
    const out = try renderKeeping(alloc, &src, kept, m, doc.width, doc.height);
    if (hist) |h| {
        h.begin(label);
        var ty: i32 = 0;
        while (ty < doc.th) : (ty += 1) {
            var tx: i32 = 0;
            while (tx < doc.tw) : (tx += 1) h.before(doc, l, tx, ty);
        }
    }
    image.freeTiles(alloc, l.tiles);
    alloc.free(l.tiles);
    l.tiles = out;
    doc.layerChanged(l);
    if (hist) |h| h.commit(doc);
}

const KeepOut = struct {
    src: Source,
    sel: image.Selection,
};

fn renderKeeping(alloc: std.mem.Allocator, src: *const Source, keep: ?KeepOut, m: Map, w: i32, h: i32) ![]?*Tile {
    if (keep == null) return render(alloc, src, null, m, w, h);
    // the kept pixels (the selected cut out) as a source of their own:
    const k = keep.?;
    const tw = @divFloor(w + tile - 1, tile);
    const th = @divFloor(h + tile - 1, tile);
    const cut = try alloc.alloc(?*Tile, @intCast(tw * th));
    @memset(cut, null);
    defer {
        image.freeTiles(alloc, cut);
        alloc.free(cut);
    }
    for (k.src.tiles, 0..) |t, i| if (t) |p| {
        const c = try alloc.create(Tile);
        const tx: i32 = @intCast(@mod(@as(i32, @intCast(i)), tw));
        const ty: i32 = @intCast(@divFloor(@as(i32, @intCast(i)), tw));
        for (c, p, 0..) |*o, v, j| {
            const x = tx * tile + @as(i32, @intCast(j % tile));
            const y = ty * tile + @as(i32, @intCast(j / tile));
            o.* = if (k.sel.contains(x, y)) 0 else v;
        }
        cut[i] = c;
    };
    const ks: Source = .{ .tiles = cut, .tw = tw, .w = w, .h = h };
    return render(alloc, src, &ks, m, w, h);
}

// THE WHOLE PICTURE: a new size, each layer through the map; a text
// layer keeps its words when text_change can move them (retext then
// draws them again), else it becomes pixels
pub const TextChange = *const fn (t: *image.Text) bool; // false: pixels

pub fn picture(alloc: std.mem.Allocator, doc: *Doc, hist: ?*history.History, label: []const u8, w: i32, h: i32, m: Map, text_change: TextChange, retext: *const fn (*Doc, *Layer) void) !void {
    if (w < 1 or h < 1 or w > image.max_side or h > image.max_side) return error.BadSize;
    const n = doc.layers.items.len;
    const made = try alloc.alloc([]?*Tile, n);
    defer alloc.free(made);
    var count: usize = 0;
    errdefer for (made[0..count]) |t| {
        image.freeTiles(alloc, t);
        alloc.free(t);
    };
    for (doc.layers.items) |l| {
        const src: Source = .{ .tiles = l.tiles, .tw = doc.tw, .w = doc.width, .h = doc.height };
        made[count] = try render(alloc, &src, null, m, w, h);
        count += 1;
    }
    if (hist) |hs| {
        hs.begin(label);
        var i = n;
        while (i > 0) {
            i -= 1;
            hs.layerDeleted(doc, i);
        }
        hs.resized(doc.width, doc.height, w, h);
    }
    doc.setSize(w, h) catch |e| {
        // nothing changed yet: the records not to be replayed:
        if (hist) |hs| hs.discard();
        return e;
    };
    count = 0;
    for (doc.layers.items, made) |l, t| {
        image.freeTiles(alloc, l.tiles);
        alloc.free(l.tiles);
        l.tiles = t;
        if (l.text) |*tx| {
            if (text_change(tx)) retext(doc, l) else l.text = null;
        }
    }
    doc.dirtyAll();
    if (hist) |hs| {
        for (0..n) |i| hs.layerAdded(doc, i);
        hs.commit(doc);
    }
}

// THE MAPS OF THE PICTURE'S CHANGES (w, h: its size before)

pub fn cropMap(x0: i32, y0: i32) Map {
    return .{ .c = @floatFromInt(x0), .f = @floatFromInt(y0), .smooth = false };
}

pub fn resizeMap(w: i32, h: i32, nw: i32, nh: i32) Map {
    return .{ .a = @as(f32, @floatFromInt(w)) / @as(f32, @floatFromInt(nw)), .e = @as(f32, @floatFromInt(h)) / @as(f32, @floatFromInt(nh)) };
}

pub const Turn = enum { right, left, half, flip_h, flip_v };

// Its size after: right and left swap the sides
pub fn turned(t: Turn, w: i32, h: i32) [2]i32 {
    return switch (t) {
        .right, .left => .{ h, w },
        else => .{ w, h },
    };
}

pub fn turnMap(t: Turn, w: i32, h: i32) Map {
    const fw: f32 = @floatFromInt(w);
    const fh: f32 = @floatFromInt(h);
    return switch (t) {
        // new x = h - oy, new y = ox:
        .right => .{ .a = 0, .b = 1, .c = 0, .d = -1, .e = 0, .f = fh, .smooth = false },
        // new x = oy, new y = w - ox:
        .left => .{ .a = 0, .b = -1, .c = fw, .d = 1, .e = 0, .f = 0, .smooth = false },
        .half => .{ .a = -1, .c = fw, .e = -1, .f = fh, .smooth = false },
        .flip_h => .{ .a = -1, .c = fw, .smooth = false },
        .flip_v => .{ .e = -1, .f = fh, .smooth = false },
    };
}

test "turning right moves the top left corner to the top right" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 100, 40);
    defer d.deinit();
    const l = try d.newLayer("L");
    try d.insertLayer(0, l);
    (try d.tileOf(l, 0, 0))[0] = 0xFF112233;
    const Keep = struct {
        fn change(_: *image.Text) bool {
            return true;
        }
        fn retext(_: *Doc, _: *Layer) void {}
    };
    const sz = turned(.right, 100, 40);
    try picture(a, d, null, "Turn", sz[0], sz[1], turnMap(.right, 100, 40), Keep.change, Keep.retext);
    try std.testing.expectEqual(@as(i32, 40), d.width);
    try std.testing.expectEqual(@as(i32, 100), d.height);
    try std.testing.expectEqual(@as(u32, 0xFF112233), d.get(l, 39, 0));
    try std.testing.expectEqual(@as(u32, 0), d.get(l, 0, 0));
}

test "a layer scaled by half about its corner" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 64, 64);
    defer d.deinit();
    const l = try d.newLayer("L");
    try d.insertLayer(0, l);
    const t = try d.tileOf(l, 0, 0);
    for (t, 0..) |*p, i| p.* = if (i % 64 < 40 and i / 64 < 40) 0xFFFF0000 else 0;
    try layer(a, d, l, null, "Scale", Map.scaleAbout(0, 0, 0.5, 0.5));
    try std.testing.expectEqual(@as(u32, 0xFFFF0000), d.get(l, 10, 10));
    try std.testing.expectEqual(@as(u32, 0), d.get(l, 30, 10));
}
