// PSD FILES: 8-bit RGB with layers (each with its effects and text
// drawn in, so any program shows them as here), PackBits rows, the
// flattened picture last. A block of PAINTZ's own ("zpLY") keeps a
// layer's text and effects and, with effects, its pixels without
// them, for opening here again. Read back: those and plain layered
// files; anything else (groups, smart objects, adjustment layers,
// other modes or depths) as the flattened picture alone.
const std = @import("std");
const image = @import("image.zig");
const history = @import("history.zig");
const effects = @import("effects.zig");
const Doc = image.Doc;
const Layer = image.Layer;
const tile = image.tile;

const blend_keys = [_]*const [4]u8{ "norm", "mul ", "scrn", "over", "dark", "lite", "diff", "lddg" };
const own_key = "zpLY";

const Out = std.ArrayListUnmanaged(u8);

fn be16(o: *Out, a: std.mem.Allocator, v: u16) !void {
    var b: [2]u8 = undefined;
    std.mem.writeInt(u16, &b, v, .big);
    try o.appendSlice(a, &b);
}

fn be32(o: *Out, a: std.mem.Allocator, v: u32) !void {
    var b: [4]u8 = undefined;
    std.mem.writeInt(u32, &b, v, .big);
    try o.appendSlice(a, &b);
}

fn patch32(o: *Out, at: usize, v: u32) void {
    std.mem.writeInt(u32, o.items[at..][0..4], v, .big);
}

// PackBits: runs of 2 to 128, literals of 1 to 128
fn packBits(o: *Out, a: std.mem.Allocator, row: []const u8) !void {
    var i: usize = 0;
    while (i < row.len) {
        var run: usize = 1;
        while (i + run < row.len and run < 128 and row[i + run] == row[i]) run += 1;
        if (run >= 2) {
            try o.append(a, @intCast(257 - run));
            try o.append(a, row[i]);
            i += run;
            continue;
        }
        var lit: usize = 1;
        while (i + lit < row.len and lit < 128 and !(i + lit + 1 < row.len and row[i + lit] == row[i + lit + 1])) lit += 1;
        try o.append(a, @intCast(lit - 1));
        try o.appendSlice(a, row[i .. i + lit]);
        i += lit;
    }
}

const Shift = [4]u5{ 16, 8, 0, 24 }; // r, g, b, a

// A channel of a rectangle of pixels: compression 1, the rows'
// lengths, the rows (id: 0-2 a color, -1 the alpha)
fn channel(o: *Out, a: std.mem.Allocator, rows: usize, cols: usize, shift: u5, pix: anytype) !void {
    try be16(o, a, 1);
    const counts = o.items.len;
    try o.appendNTimes(a, 0, rows * 2);
    const row = try a.alloc(u8, cols);
    defer a.free(row);
    var y: usize = 0;
    while (y < rows) : (y += 1) {
        for (row, 0..) |*v, x| v.* = @truncate(pix.at(x, y) >> shift);
        const before = o.items.len;
        try packBits(o, a, row);
        std.mem.writeInt(u16, o.items[counts + y * 2 ..][0..2], @intCast(o.items.len - before), .big);
    }
}

// What a layer shows: its effect tiles, else its own
const LayerPix = struct {
    doc: *Doc,
    tiles: []?*image.Tile,
    x0: i32,
    y0: i32,
    fn at(p: LayerPix, x: usize, y: usize) u32 {
        const px = p.x0 + @as(i32, @intCast(x));
        const py = p.y0 + @as(i32, @intCast(y));
        const t = p.tiles[p.doc.tileIndex(@divFloor(px, tile), @divFloor(py, tile))] orelse return 0;
        return t[@intCast(@mod(py, tile) * tile + @mod(px, tile))];
    }
};

const Composite = struct {
    doc: *Doc,
    fn at(p: Composite, x: usize, y: usize) u32 {
        return p.doc.pixel(@intCast(x), @intCast(y));
    }
};

// The tiles' painted bounds, exact to the pixel
fn exactBounds(doc: *const Doc, tiles: []?*image.Tile) ?[4]i32 {
    var x0: i32 = doc.width;
    var y0: i32 = doc.height;
    var x1: i32 = 0;
    var y1: i32 = 0;
    for (tiles, 0..) |t, i| if (t) |p| {
        const tx: i32 = @intCast(i % @as(usize, @intCast(doc.tw)));
        const ty: i32 = @intCast(i / @as(usize, @intCast(doc.tw)));
        for (p, 0..) |v, k| if (v >> 24 != 0) {
            const x = tx * tile + @as(i32, @intCast(k % tile));
            const y = ty * tile + @as(i32, @intCast(k / tile));
            x0 = @min(x0, x);
            y0 = @min(y0, y);
            x1 = @max(x1, x + 1);
            y1 = @max(y1, y + 1);
        };
    };
    if (x1 <= x0) return null;
    return .{ x0, y0, @min(x1, doc.width), @min(y1, doc.height) };
}

pub fn write(a: std.mem.Allocator, doc: *Doc) ![]u8 {
    var o: Out = .empty;
    errdefer o.deinit(a);
    for (doc.layers.items) |l| effects.update(a, doc, l);
    // HEADER: RGB with alpha, 8 bits:
    try o.appendSlice(a, "8BPS");
    try be16(&o, a, 1);
    try o.appendNTimes(a, 0, 6);
    try be16(&o, a, 4);
    try be32(&o, a, @intCast(doc.height));
    try be32(&o, a, @intCast(doc.width));
    try be16(&o, a, 8);
    try be16(&o, a, 3);
    try be32(&o, a, 0); // no color mode data
    try be32(&o, a, 0); // no image resources
    // LAYERS AND MASKS:
    const lm = o.items.len;
    try be32(&o, a, 0);
    const li = o.items.len;
    try be32(&o, a, 0);
    // negative: the flattened picture's first extra channel its alpha:
    try be16(&o, a, @bitCast(-@as(i16, @intCast(doc.layers.items.len))));
    // the records, bottom first; each channel's length patched later:
    var len_at: std.ArrayListUnmanaged(usize) = .empty;
    defer len_at.deinit(a);
    var rects: std.ArrayListUnmanaged([4]i32) = .empty;
    defer rects.deinit(a);
    for (doc.layers.items) |l| {
        const shown = if (l.fx.any() and l.fx_tiles != null) l.fx_tiles.? else l.tiles;
        const b = exactBounds(doc, shown) orelse [4]i32{ 0, 0, 0, 0 };
        try rects.append(a, b);
        for ([_]i32{ b[1], b[0], b[3], b[2] }) |v| try be32(&o, a, @bitCast(v));
        try be16(&o, a, 4);
        for ([_]i16{ -1, 0, 1, 2 }) |id| {
            try be16(&o, a, @bitCast(id));
            try len_at.append(a, o.items.len);
            try be32(&o, a, 0);
        }
        try o.appendSlice(a, "8BIM");
        try o.appendSlice(a, blend_keys[@intFromEnum(l.blend)]);
        try o.append(a, l.opacity);
        try o.append(a, 0); // not clipped
        try o.append(a, if (l.visible) 0 else 2);
        try o.append(a, 0);
        const extra = o.items.len;
        try be32(&o, a, 0);
        try be32(&o, a, 0); // no mask
        try be32(&o, a, 0); // no blending ranges
        // the name, Pascal, padded to 4 (its length byte included):
        const nm = l.name();
        const ascii_len: usize = @min(nm.len, 255);
        try o.append(a, @intCast(ascii_len));
        try o.appendSlice(a, nm[0..ascii_len]);
        try o.appendNTimes(a, 0, (4 - (ascii_len + 1) % 4) % 4);
        // the name in UTF-16 ("luni"):
        try o.appendSlice(a, "8BIMluni");
        const ln = o.items.len;
        try be32(&o, a, 0);
        var units: [128]u16 = undefined;
        const nu = std.unicode.utf8ToUtf16Le(&units, nm) catch 0;
        try be32(&o, a, @intCast(nu));
        for (units[0..nu]) |u| try be16(&o, a, u);
        if ((o.items.len - ln - 4) % 2 != 0) try o.append(a, 0);
        patch32(&o, ln, @intCast(o.items.len - ln - 4));
        // PAINTZ's own: properties, and its pixels before effects:
        try ownBlock(&o, a, doc, l);
        patch32(&o, extra, @intCast(o.items.len - extra - 4));
    }
    // THE CHANNELS, in the records' order:
    var k: usize = 0;
    for (doc.layers.items, rects.items) |l, b| {
        const shown = if (l.fx.any() and l.fx_tiles != null) l.fx_tiles.? else l.tiles;
        const pix: LayerPix = .{ .doc = doc, .tiles = shown, .x0 = b[0], .y0 = b[1] };
        for ([_]u5{ 24, 16, 8, 0 }) |shift| {
            const start = o.items.len;
            try channel(&o, a, @intCast(b[3] - b[1]), @intCast(b[2] - b[0]), shift, pix);
            patch32(&o, len_at.items[k], @intCast(o.items.len - start));
            k += 1;
        }
    }
    if ((o.items.len - li - 4) % 2 != 0) try o.append(a, 0);
    patch32(&o, li, @intCast(o.items.len - li - 4));
    try be32(&o, a, 0); // no global mask
    patch32(&o, lm, @intCast(o.items.len - lm - 4));
    // THE FLATTENED PICTURE: compression 1, all the channels' rows'
    // lengths, then the rows (r, g, b, alpha):
    try be16(&o, a, 1);
    const h: usize = @intCast(doc.height);
    const w: usize = @intCast(doc.width);
    const counts = o.items.len;
    try o.appendNTimes(a, 0, 4 * h * 2);
    const row = try a.alloc(u8, w);
    defer a.free(row);
    for (Shift, 0..) |shift, c| {
        var y: usize = 0;
        while (y < h) : (y += 1) {
            for (row, 0..) |*v, x| v.* = @truncate(doc.pixel(@intCast(x), @intCast(y)) >> shift);
            const before = o.items.len;
            try packBits(&o, a, row);
            std.mem.writeInt(u16, o.items[counts + (c * h + y) * 2 ..][0..2], @intCast(o.items.len - before), .big);
        }
    }
    return o.toOwnedSlice(a);
}

fn ownBlock(o: *Out, a: std.mem.Allocator, doc: *const Doc, l: *const Layer) !void {
    if (!l.fx.any() and l.text == null) return;
    try o.appendSlice(a, "8BIM" ++ own_key);
    const at = o.items.len;
    try be32(o, a, 0);
    const props = history.Props.of(l);
    try o.appendSlice(a, "ZP01");
    try o.appendSlice(a, std.mem.asBytes(&props));
    // with effects: the layer's own pixels, tile by tile:
    var n: u32 = 0;
    if (l.fx.any()) for (l.tiles) |t| if (t != null) {
        n += 1;
    };
    try be32(o, a, n);
    if (n > 0) {
        var enc: [image.tile_px * 6 + 1]u8 = undefined;
        for (l.tiles, 0..) |t, i| if (t) |p| {
            const e = history.encodeTile(p, &enc);
            try be32(o, a, @intCast(i));
            try be32(o, a, @intCast(e.len));
            try o.appendSlice(a, e);
        };
    }
    _ = doc;
    while ((o.items.len - at - 4) % 4 != 0) try o.append(a, 0);
    patch32(o, at, @intCast(o.items.len - at - 4));
}

// READING

pub const Read = struct {
    doc: *Doc,
    flattened: bool, // its layers not read: the flattened picture
};

const In = struct {
    b: []const u8,
    at: usize = 0,
    fn need(r: *In, n: usize) !void {
        if (r.at + n > r.b.len) return error.Truncated;
    }
    fn u16be(r: *In) !u16 {
        try r.need(2);
        defer r.at += 2;
        return std.mem.readInt(u16, r.b[r.at..][0..2], .big);
    }
    fn u32be(r: *In) !u32 {
        try r.need(4);
        defer r.at += 4;
        return std.mem.readInt(u32, r.b[r.at..][0..4], .big);
    }
    fn bytes(r: *In, n: usize) ![]const u8 {
        try r.need(n);
        defer r.at += n;
        return r.b[r.at .. r.at + n];
    }
};

const LayerRec = struct {
    top: i32,
    left: i32,
    bottom: i32,
    right: i32,
    ids: [16]i16 = undefined,
    lens: [16]u32 = undefined,
    nch: usize = 0,
    blend: image.Blend = .normal,
    opacity: u8 = 255,
    visible: bool = true,
    name: [255]u8 = undefined,
    name_len: usize = 0,
    own: ?[]const u8 = null,
};

pub fn read(a: std.mem.Allocator, data: []const u8) !Read {
    var r: In = .{ .b = data };
    if (!std.mem.eql(u8, try r.bytes(4), "8BPS") or try r.u16be() != 1) return error.NotPsd;
    _ = try r.bytes(6);
    const nch = try r.u16be();
    const h = try r.u32be();
    const w = try r.u32be();
    const depth = try r.u16be();
    const mode = try r.u16be();
    if (depth != 8 or mode != 3 or nch < 3) return error.Unsupported;
    if (w == 0 or h == 0 or w > image.max_side or h > image.max_side) return error.Unsupported;
    {
        const skip = try r.u32be(); // color mode data
        r.at += skip;
    }
    {
        const skip = try r.u32be(); // image resources
        r.at += skip;
    }
    const lm_len = try r.u32be();
    const lm_end = r.at + lm_len;
    const doc = try Doc.init(a, @intCast(w), @intCast(h));
    errdefer doc.deinit();
    const layered = layers(a, doc, &r, lm_len) catch |e| switch (e) {
        error.Unsupported => false,
        else => return e,
    };
    if (!layered) {
        // the flattened picture as one layer:
        for (doc.layers.items) |l| doc.freeLayer(l);
        doc.layers.clearRetainingCapacity();
        r.at = lm_end;
        try flattened(a, doc, &r, nch);
    }
    doc.current = doc.layers.items.len - 1;
    return .{ .doc = doc, .flattened = !layered };
}

// The layers; false: none there (the flattened picture's then)
fn layers(a: std.mem.Allocator, doc: *Doc, r: *In, lm_len: u32) !bool {
    if (lm_len < 4) return false;
    const li_len = try r.u32be();
    if (li_len < 2) return false;
    const count_raw: i16 = @bitCast(try r.u16be());
    const count: usize = @abs(count_raw);
    if (count == 0 or count > image.max_layers) return if (count == 0) false else error.Unsupported;
    const recs = try a.alloc(LayerRec, count);
    defer a.free(recs);
    for (recs) |*rec| {
        rec.* = .{ .top = @bitCast(try r.u32be()), .left = @bitCast(try r.u32be()), .bottom = @bitCast(try r.u32be()), .right = @bitCast(try r.u32be()) };
        rec.nch = try r.u16be();
        if (rec.nch > 16) return error.Unsupported;
        for (0..rec.nch) |c| {
            rec.ids[c] = @bitCast(try r.u16be());
            rec.lens[c] = try r.u32be();
        }
        if (!std.mem.eql(u8, try r.bytes(4), "8BIM")) return error.Unsupported;
        const key = try r.bytes(4);
        rec.blend = for (blend_keys, 0..) |k, i| {
            if (std.mem.eql(u8, k, key)) break @enumFromInt(i);
        } else if (std.mem.eql(u8, key, "pass")) .normal else return error.Unsupported;
        rec.opacity = (try r.bytes(1))[0];
        if ((try r.bytes(1))[0] != 0) return error.Unsupported; // clipped
        const flags = (try r.bytes(1))[0];
        rec.visible = flags & 2 == 0;
        _ = try r.bytes(1);
        const extra = try r.u32be();
        const extra_end = r.at + extra;
        {
            const skip = try r.u32be(); // the mask's data
            r.at += skip;
        }
        {
            const skip = try r.u32be(); // blending ranges
            r.at += skip;
        }
        const nl = (try r.bytes(1))[0];
        const nm = try r.bytes(nl);
        rec.name_len = nl;
        @memcpy(rec.name[0..nl], nm);
        r.at += (4 - (nl + 1) % 4) % 4;
        // additional information: the unsupported refused, ours kept:
        while (r.at + 12 <= extra_end) {
            const sig = try r.bytes(4);
            if (!std.mem.eql(u8, sig, "8BIM") and !std.mem.eql(u8, sig, "8B64")) break;
            const k = try r.bytes(4);
            const len = try r.u32be();
            const body = try r.bytes(@min(len, extra_end - r.at));
            for ([_]*const [4]u8{ "lsct", "lsdk", "SoLd", "PlLd", "SoLE", "levl", "curv", "brit", "blnc", "hue ", "hue2", "selc", "mixr", "grdm", "phfl", "expA", "vibA", "CgEd", "nvrt", "post", "thrs", "blwh", "clrL", "SoCo", "GdFl", "PtFl" }) |bad| {
                if (std.mem.eql(u8, k, bad)) return error.Unsupported;
            }
            if (std.mem.eql(u8, k, "luni") and body.len >= 4) {
                const nu = std.mem.readInt(u32, body[0..4], .big);
                var name: [255]u8 = undefined;
                var nb: usize = 0;
                var u: usize = 0;
                while (u < nu and 4 + u * 2 + 2 <= body.len) : (u += 1) {
                    const cp = std.mem.readInt(u16, body[4 + u * 2 ..][0..2], .big);
                    const len_cp = std.unicode.utf8Encode(cp, name[nb..]) catch break;
                    nb += len_cp;
                    if (nb + 4 > name.len) break;
                }
                @memcpy(rec.name[0..nb], name[0..nb]);
                rec.name_len = nb;
            }
            if (std.mem.eql(u8, k, own_key)) rec.own = body;
        }
        r.at = extra_end;
    }
    // the channels' data, each layer's in its channels' order:
    for (recs) |*rec| {
        const l = try doc.newLayer(rec.name[0..rec.name_len]);
        errdefer doc.freeLayer(l);
        l.blend = rec.blend;
        l.opacity = rec.opacity;
        l.visible = rec.visible;
        const lw: usize = @intCast(@max(0, rec.right - rec.left));
        const lh: usize = @intCast(@max(0, rec.bottom - rec.top));
        const plane = try a.alloc(u8, lw * lh);
        defer a.free(plane);
        var have_alpha = false;
        const px = try a.alloc(u32, lw * lh);
        defer a.free(px);
        @memset(px, 0xFF000000);
        for (0..rec.nch) |c| {
            const start = r.at;
            const id = rec.ids[c];
            const shift: ?u5 = switch (id) {
                -1 => 24,
                0 => 16,
                1 => 8,
                2 => 0,
                else => null,
            };
            if (shift) |s| {
                try channelData(r, plane, lw, lh);
                if (s == 24) have_alpha = true;
                const mask = ~(@as(u32, 0xFF) << s);
                for (px, plane) |*p, v| p.* = (p.* & mask) | (@as(u32, v) << s);
            }
            r.at = start + rec.lens[c];
        }
        if (!have_alpha) {} // opaque
        // into tiles, cut to the picture:
        var y: usize = 0;
        while (y < lh) : (y += 1) {
            const py = rec.top + @as(i32, @intCast(y));
            if (py < 0 or py >= doc.height) continue;
            var x: usize = 0;
            while (x < lw) : (x += 1) {
                const pxx = rec.left + @as(i32, @intCast(x));
                if (pxx < 0 or pxx >= doc.width) continue;
                const v = px[y * lw + x];
                if (v >> 24 == 0) continue;
                const t = try doc.tileOf(l, @divFloor(pxx, tile), @divFloor(py, tile));
                t[@intCast(@mod(py, tile) * tile + @mod(pxx, tile))] = v;
            }
        }
        if (rec.own) |own| try applyOwn(doc, l, own);
        try doc.insertLayer(doc.layers.items.len, l);
    }
    return true;
}

// PAINTZ's block: the properties, the pixels before the effects
fn applyOwn(doc: *Doc, l: *Layer, b: []const u8) !void {
    const n = @sizeOf(history.Props);
    if (b.len < 4 + n + 4 or !std.mem.eql(u8, b[0..4], "ZP01")) return;
    var p: history.Props = undefined;
    @memcpy(std.mem.asBytes(&p), b[4..][0..n]);
    const name = l.name_buf;
    const name_len = l.name_len;
    p.apply(l);
    l.name_buf = name;
    l.name_len = name_len;
    var at: usize = 4 + n;
    const count = std.mem.readInt(u32, b[at..][0..4], .big);
    at += 4;
    if (count == 0) return;
    image.freeTiles(doc.alloc, l.tiles);
    var k: u32 = 0;
    while (k < count and at + 8 <= b.len) : (k += 1) {
        const i = std.mem.readInt(u32, b[at..][0..4], .big);
        const len = std.mem.readInt(u32, b[at + 4 ..][0..4], .big);
        at += 8;
        if (at + len > b.len or i >= l.tiles.len) return error.BadFile;
        const t = try doc.alloc.create(image.Tile);
        history.decodeTile(b[at .. at + len], t) catch {
            doc.alloc.destroy(t);
            return error.BadFile;
        };
        l.tiles[i] = t;
        at += len;
    }
    l.fx_dirty = true;
}

// A channel: compression 0 (raw) or 1 (PackBits rows)
fn channelData(r: *In, plane: []u8, w: usize, h: usize) !void {
    const comp = try r.u16be();
    switch (comp) {
        0 => @memcpy(plane, try r.bytes(w * h)),
        1 => {
            const counts = try r.bytes(h * 2);
            for (0..h) |y| {
                const n = std.mem.readInt(u16, counts[y * 2 ..][0..2], .big);
                try unpack(try r.bytes(n), plane[y * w ..][0..w]);
            }
        },
        else => return error.Unsupported,
    }
}

fn unpack(src: []const u8, dst: []u8) !void {
    var i: usize = 0;
    var o: usize = 0;
    while (i < src.len and o < dst.len) {
        const c: i8 = @bitCast(src[i]);
        i += 1;
        if (c >= 0) {
            const n: usize = @as(usize, @intCast(c)) + 1;
            if (i + n > src.len or o + n > dst.len) return error.BadFile;
            @memcpy(dst[o .. o + n], src[i .. i + n]);
            i += n;
            o += n;
        } else if (c != -128) {
            const n: usize = @as(usize, @intCast(-@as(i16, c))) + 1;
            if (i >= src.len or o + n > dst.len) return error.BadFile;
            @memset(dst[o .. o + n], src[i]);
            i += 1;
            o += n;
        }
    }
    if (o != dst.len) return error.BadFile;
}

fn flattened(a: std.mem.Allocator, doc: *Doc, r: *In, nch: u16) !void {
    const comp = try r.u16be();
    const w: usize = @intCast(doc.width);
    const h: usize = @intCast(doc.height);
    const l = try doc.newLayer("Background");
    errdefer doc.freeLayer(l);
    const plane = try a.alloc(u8, w * h);
    defer a.free(plane);
    const px = try a.alloc(u32, w * h);
    defer a.free(px);
    @memset(px, 0xFF000000);
    const used = @min(nch, 4);
    var counts: []const u8 = &.{};
    if (comp == 1) counts = try r.bytes(@as(usize, nch) * h * 2) else if (comp != 0) return error.Unsupported;
    for (0..used) |c| {
        if (comp == 0) {
            @memcpy(plane, try r.bytes(w * h));
        } else for (0..h) |y| {
            const n = std.mem.readInt(u16, counts[(c * h + y) * 2 ..][0..2], .big);
            try unpack(try r.bytes(n), plane[y * w ..][0..w]);
        }
        const shift = Shift[c];
        const mask = ~(@as(u32, 0xFF) << shift);
        for (px, plane) |*p, v| p.* = (p.* & mask) | (@as(u32, v) << shift);
    }
    for (px, 0..) |v, i| {
        if (v >> 24 == 0) continue;
        const x: i32 = @intCast(i % w);
        const y: i32 = @intCast(i / w);
        const t = try doc.tileOf(l, @divFloor(x, tile), @divFloor(y, tile));
        t[@intCast(@mod(y, tile) * tile + @mod(x, tile))] = v;
    }
    try doc.insertLayer(0, l);
}

test "packbits round trip" {
    const a = std.testing.allocator;
    var o: Out = .empty;
    defer o.deinit(a);
    const row = [_]u8{ 1, 1, 1, 1, 2, 3, 4, 5, 5, 6 } ++ [_]u8{9} ** 300;
    try packBits(&o, a, &row);
    var back: [row.len]u8 = undefined;
    try unpack(o.items, &back);
    try std.testing.expectEqualSlices(u8, &row, &back);
}

test "layers, names, effects and text kept through a PSD" {
    const a = std.testing.allocator;
    const d = try Doc.init(a, 100, 80);
    defer d.deinit();
    const bg = try d.newLayer("Background");
    try d.insertLayer(0, bg);
    for (d.layers.items[0].tiles, 0..) |_, i| {
        const t = try d.tileOf(bg, @intCast(i % 2), @intCast(i / 2));
        @memset(t, 0xFFFFFFFF);
    }
    const top = try d.newLayer("Кнопка"); // a UTF-8 name
    try d.insertLayer(1, top);
    (try d.tileOf(top, 0, 0))[10 * 64 + 10] = 0x80FF0000;
    top.opacity = 200;
    top.blend = .multiply;
    top.fx = .{ .stroke = true, .stroke_size = 3 };
    top.text = .{};
    top.text.?.set("Hi");
    const bytes = try write(a, d);
    defer a.free(bytes);
    const r = try read(a, bytes);
    defer r.doc.deinit();
    try std.testing.expect(!r.flattened);
    try std.testing.expectEqual(@as(usize, 2), r.doc.layers.items.len);
    const t2 = r.doc.layers.items[1];
    try std.testing.expectEqualStrings("Кнопка", t2.name());
    try std.testing.expectEqual(@as(u8, 200), t2.opacity);
    try std.testing.expectEqual(image.Blend.multiply, t2.blend);
    try std.testing.expect(t2.fx.stroke and t2.fx.stroke_size == 3);
    try std.testing.expectEqualStrings("Hi", t2.text.?.text());
    // its own pixels (no stroke drawn in) came back:
    try std.testing.expectEqual(@as(u32, 0x80FF0000), r.doc.get(t2, 10, 10));
    try std.testing.expectEqual(@as(u32, 0), r.doc.get(t2, 7, 10));
    try std.testing.expectEqual(@as(u32, 0xFFFFFFFF), r.doc.get(r.doc.layers.items[0], 99, 79));
}
