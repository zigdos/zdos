// The desktop's background: the theme's, a color or a picture.
// A picture is made once at the screen's size (the panel over it)
// and kept until something changes.
const std = @import("std");
const ex = @import("../explorer.zig");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const picture = @import("../zdos/picture.zig");

const Rect = gdi.Rect;
const Surface = gdi.Surface;
const a = ex.a;

// The picture at the screen's size, and what it was made for
var made: ?Surface = null;
var made_for: struct { w: i32 = 0, h: i32 = 0, gen: u32 = 0, back: u32 = 0 } = .{};
var gen: u32 = 1; // bumped when the settings change
var bad_gen: u32 = 0; // the picture couldn't be read for this gen

// After the settings changed
pub fn changed() void {
    gen +%= 1;
    if (made) |*m| m.free(a);
    made = null;
}

// The last picture asked for couldn't be read
pub fn failed() bool {
    return bad_gen == gen;
}

// Around a centred picture, and the color mode's
fn color() u32 {
    return ex.config.wall_color orelse ex.t.background;
}

// r: a window's part of the screen, its top left at ox, oy there
pub fn draw(c: *gdi.Canvas, r: Rect, ox: i32, oy: i32) void {
    const cfg = ex.config;
    switch (cfg.wallpaper) {
        .theme => return c.fill(r, ex.t.background),
        .color => return c.fill(r, color()),
        .picture => {},
    }
    const w = ex.info.width;
    const h = ex.info.height;
    const back = color();
    const same = made_for.w == w and made_for.h == h and made_for.gen == gen and made_for.back == back;
    if (made == null or !same) {
        if (made) |*m| m.free(a);
        made = null;
        if (bad_gen != gen) made = make(w, h, back);
        made_for = .{ .w = w, .h = h, .gen = gen, .back = back };
    }
    const m = &(made orelse return c.fill(r, ex.t.background));
    c.copy(m, ox, oy, r);
}

fn make(w: i32, h: i32, back: u32) ?Surface {
    var src = load(ex.config.picture()) orelse {
        bad_gen = gen;
        return null;
    };
    defer src.free(a);
    return render(&src, ex.config.fit, w, h, back, 1);
}

pub const Fit = picture.Fit;
pub const render = picture.render;
pub const load = picture.load;
