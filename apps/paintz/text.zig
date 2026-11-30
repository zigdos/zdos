// TEXT LAYERS: the words drawn white on black with ZDOS's fonts, the
// brightness taken as the text color's coverage, into the layer
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const image = @import("image.zig");

const a = zdos.allocator;
const tile = image.tile;

// The layer's pixels drawn again from its text
pub fn render(doc: *image.Doc, l: *image.Layer, fonts: *gdi.Fonts) !void {
    const t = l.text orelse return;
    image.freeTiles(doc.alloc, l.tiles);
    defer doc.layerChanged(l);
    if (t.len == 0) return;
    // its family by name (0, the UI's, if it isn't installed):
    const family = if (t.font_len > 0) fonts.installedFamily(t.font()) else 0;
    const f = try fonts.get(.{ .size = @floatFromInt(@max(4, t.size)), .weight = if (t.bold) 700 else 400, .italic = t.italic, .family = family }, 96);
    const lh = f.height();
    // the lines' widest, their count:
    var w: i32 = 1;
    var lines: i32 = 0;
    var it = std.mem.splitScalar(u8, t.text(), '\n');
    while (it.next()) |line| {
        w = @max(w, f.measure(std.mem.trimRight(u8, line, "\r")));
        lines += 1;
    }
    const pad = @divFloor(lh, 4);
    var surf = try gdi.Surface.alloc(a, w + 2 * pad, lh * lines + 2 * pad);
    defer surf.free(a);
    @memset(surf.slice(), 0);
    var c = gdi.Canvas.init(&surf, null);
    it = std.mem.splitScalar(u8, t.text(), '\n');
    var row: i32 = 0;
    while (it.next()) |line| : (row += 1) {
        f.drawTop(&c, pad, pad + row * lh, std.mem.trimRight(u8, line, "\r"), 0xFFFFFF);
    }
    const ca: u32 = t.color >> 24;
    var y: i32 = 0;
    while (y < surf.height) : (y += 1) {
        const py = t.y + y - pad;
        if (py < 0 or py >= doc.height) continue;
        const src = surf.row(y);
        var x: i32 = 0;
        while (x < surf.width) : (x += 1) {
            const px = t.x + x - pad;
            if (px < 0 or px >= doc.width) continue;
            const v = src[@intCast(x)];
            const cov: u32 = @max(image.chan(v, 16), @max(image.chan(v, 8), image.chan(v, 0)));
            if (cov == 0) continue;
            const al = (cov * ca + 127) / 255;
            const tl = try doc.tileOf(l, @divFloor(px, tile), @divFloor(py, tile));
            tl[@intCast(@mod(py, tile) * tile + @mod(px, tile))] = (al << 24) | (t.color & 0xFFFFFF);
        }
    }
}
