// COMCTL toolbar pictures (TB_ADDBITMAP with HINST_COMMCTRL):
// IDB_STD_*, IDB_VIEW_* and IDB_HIST_*, drawn at any size
const std = @import("std");
const zdos = @import("zdos");
const gdi = zdos.gdi;
const Surface = gdi.Surface;
const Rect = gdi.Rect;

pub const Set = enum { std, view, hist };

pub fn count(set: Set) usize {
    return switch (set) {
        .std => 15,
        .view => 13,
        .hist => 5,
    };
}

const page = 0xFFFFFF;
const outline = 0x5A6270;
const ink = 0x3A4048;
const gray = 0x8A929C;
const light = 0xC8CDD3;
const blue = 0x2F6FD0;
const navy = 0x2F5FB0;
const red = 0xD9433B;
const green = 0x3C9A4B;
const folder = 0xF2C14E;
const folder_dark = 0xC9952E;
const brown = 0xB07A3B;
const sky = 0xBFD9F2;
const gold = 0xE8B020;

// Drawing in a 16 by 16 grid, scaled and centered in the surface
const Pen = struct {
    s: *Surface,
    k: f32,
    ox: f32,
    oy: f32,

    fn px(p: Pen, v: f32) i32 {
        return @intFromFloat(@round(v * p.k));
    }

    fn box(p: Pen, x0: f32, y0: f32, x1: f32, y1: f32) Rect {
        return .{ .left = @intFromFloat(@round(p.ox + x0 * p.k)), .top = @intFromFloat(@round(p.oy + y0 * p.k)), .right = @intFromFloat(@round(p.ox + x1 * p.k)), .bottom = @intFromFloat(@round(p.oy + y1 * p.k)) };
    }

    fn fill(p: Pen, x0: f32, y0: f32, x1: f32, y1: f32, color: u32) void {
        p.s.fill(p.box(x0, y0, x1, y1), color, p.s.bounds());
    }

    fn round(p: Pen, x0: f32, y0: f32, x1: f32, y1: f32, r: f32, color: u32) void {
        p.s.fillRound(p.box(x0, y0, x1, y1), r * p.k, color, 255, p.s.bounds());
    }

    fn frame(p: Pen, x0: f32, y0: f32, x1: f32, y1: f32, color: u32) void {
        p.s.frame(p.box(x0, y0, x1, y1), @max(1, p.px(1)), color, p.s.bounds());
    }

    fn disc(p: Pen, cx: f32, cy: f32, r: f32, color: u32) void {
        p.s.fillRound(p.box(cx - r, cy - r, cx + r, cy + r), r * p.k, color, 255, p.s.bounds());
    }

    fn ring(p: Pen, cx: f32, cy: f32, r: f32, wd: f32, color: u32) void {
        p.s.frameRound(p.box(cx - r, cy - r, cx + r, cy + r), r * p.k, wd * p.k, color, 255, p.s.bounds());
    }

    fn line(p: Pen, pts: []const [2]f32, wd: f32, color: u32) void {
        var buf: [16][2]f32 = undefined;
        const n = @min(pts.len, buf.len);
        for (pts[0..n], 0..) |q, i| buf[i] = .{ p.ox + q[0] * p.k, p.oy + q[1] * p.k };
        p.s.polyline(buf[0..n], @max(1, wd * p.k), color, p.s.bounds());
    }

    // A sheet with an outline (lines: text on it)
    fn sheet(p: Pen, x0: f32, y0: f32, x1: f32, y1: f32, lines: bool) void {
        p.fill(x0, y0, x1, y1, page);
        p.frame(x0, y0, x1, y1, outline);
        if (!lines) return;
        var y = y0 + 3;
        while (y < y1 - 1.5) : (y += 2) p.fill(x0 + 2, y, x1 - 2, y + 1, light);
    }

    fn folderShape(p: Pen, open: bool) void {
        p.fill(1, 3, 7, 5, folder_dark);
        p.fill(1, 4, 14, 14, folder_dark);
        if (open) {
            p.fill(3, 7, 15, 14, folder);
            p.frame(3, 7, 15, 14, folder_dark);
        } else p.fill(1, 6, 14, 14, folder);
    }

    fn arrow(p: Pen, left: bool, cy: f32, color: u32) void {
        const a: f32 = if (left) 1 else -1;
        const x0: f32 = if (left) 3.5 else 12.5;
        p.line(&.{ .{ x0, cy }, .{ x0 + a * 9, cy } }, 1.8, color);
        p.line(&.{ .{ x0 + a * 4, cy - 4 }, .{ x0, cy }, .{ x0 + a * 4, cy + 4 } }, 1.8, color);
    }

    fn star(p: Pen, cx: f32, cy: f32, r: f32, color: u32) void {
        var pts: [11][2]f32 = undefined;
        for (0..11) |i| {
            const ang = std.math.pi * (@as(f32, @floatFromInt(i)) / 5.0) - std.math.pi / 2.0;
            const rr = if (i % 2 == 0) r else r * 0.45;
            pts[i] = .{ cx + rr * @cos(ang), cy + rr * @sin(ang) };
        }
        p.disc(cx, cy, r * 0.45, color);
        p.line(&pts, 1.3, color);
    }

    fn plus(p: Pen, cx: f32, cy: f32, color: u32) void {
        p.line(&.{ .{ cx - 2.5, cy }, .{ cx + 2.5, cy } }, 1.6, color);
        p.line(&.{ .{ cx, cy - 2.5 }, .{ cx, cy + 2.5 } }, 1.6, color);
    }
};

fn drawStd(p: Pen, i: usize) void {
    switch (i) {
        0 => { // cut: two blades over two handles
            p.line(&.{ .{ 5, 1.5 }, .{ 10.5, 10 } }, 1.4, ink);
            p.line(&.{ .{ 11, 1.5 }, .{ 5.5, 10 } }, 1.4, ink);
            p.ring(4.5, 12.5, 2.2, 1.3, red);
            p.ring(11.5, 12.5, 2.2, 1.3, red);
        },
        1 => { // copy
            p.sheet(1, 1, 10, 11, false);
            p.sheet(5, 4, 15, 15, true);
        },
        2 => { // paste
            p.round(2, 2, 13, 15, 1.5, brown);
            p.fill(5, 1, 10, 4, gray);
            p.sheet(6, 6, 15, 15, true);
        },
        3, 4 => { // undo, redo: a curve back, its head
            const m: f32 = if (i == 3) 0 else 16;
            const f: f32 = if (i == 3) 1 else -1;
            p.line(&.{ .{ m + f * 12.5, 12.5 }, .{ m + f * 13, 9 }, .{ m + f * 11.5, 6.5 }, .{ m + f * 8.5, 5.5 }, .{ m + f * 4, 5.5 } }, 1.7, blue);
            p.line(&.{ .{ m + f * 7, 2.5 }, .{ m + f * 3.5, 5.5 }, .{ m + f * 7, 8.5 } }, 1.7, blue);
        },
        5 => { // delete
            p.line(&.{ .{ 3.5, 3.5 }, .{ 12.5, 12.5 } }, 2.2, red);
            p.line(&.{ .{ 12.5, 3.5 }, .{ 3.5, 12.5 } }, 2.2, red);
        },
        6 => { // new: a sheet with its corner turned
            p.fill(3, 4, 13, 15, page);
            p.fill(3, 1, 10, 4, page);
            p.line(&.{ .{ 3.5, 1.5 }, .{ 9.5, 1.5 }, .{ 12.5, 4.5 }, .{ 12.5, 14.5 }, .{ 3.5, 14.5 }, .{ 3.5, 1.5 } }, 1, outline);
            p.line(&.{ .{ 9.5, 1.5 }, .{ 9.5, 4.5 }, .{ 12.5, 4.5 } }, 1, outline);
        },
        7 => p.folderShape(true), // open
        8 => { // save: a disk
            p.round(1, 1, 15, 15, 1.5, navy);
            p.fill(4, 2, 12, 7, page);
            p.fill(5, 10, 11, 15, light);
            p.fill(8.5, 11, 10, 14, ink);
        },
        9 => { // print preview: a sheet under a lens
            p.sheet(2, 1, 11, 14, true);
            p.disc(10, 9.5, 2.6, sky);
            p.ring(10, 9.5, 3, 1.4, ink);
            p.line(&.{ .{ 12.3, 11.8 }, .{ 15, 14.5 } }, 2, ink);
        },
        10 => { // properties: a sheet of entries
            p.sheet(2, 1, 14, 15, false);
            var y: f32 = 4;
            while (y < 13) : (y += 3) {
                p.fill(4, y, 6, y + 2, blue);
                p.fill(7.5, y + 0.5, 12, y + 1.5, gray);
            }
        },
        11 => { // help: a question mark on a disc
            p.disc(8, 8, 7, blue);
            p.line(&.{ .{ 5.6, 6 }, .{ 6.2, 4.3 }, .{ 8, 3.6 }, .{ 9.9, 4.3 }, .{ 10.4, 6 }, .{ 9.5, 7.5 }, .{ 8, 8.6 }, .{ 8, 10.2 } }, 1.6, page);
            p.disc(8, 12.3, 1, page);
        },
        12 => { // find: a lens
            p.disc(6.5, 6.5, 3.8, sky);
            p.ring(6.5, 6.5, 4.5, 1.6, ink);
            p.line(&.{ .{ 9.8, 9.8 }, .{ 14.5, 14.5 } }, 2.4, ink);
        },
        13 => { // replace: a lens and an arrow on
            p.disc(5.5, 5.5, 2.8, sky);
            p.ring(5.5, 5.5, 3.5, 1.4, ink);
            p.line(&.{ .{ 8, 8 }, .{ 10, 10 } }, 2, ink);
            p.line(&.{ .{ 7.5, 13 }, .{ 15, 13 } }, 1.6, green);
            p.line(&.{ .{ 12.5, 10.5 }, .{ 15, 13 }, .{ 12.5, 15.5 } }, 1.6, green);
        },
        14 => { // print: a printer, a sheet in and out
            p.fill(4, 1, 12, 7, page);
            p.frame(4, 1, 12, 7, outline);
            p.round(1, 6, 15, 12, 1.5, gray);
            p.disc(12.5, 8, 0.9, green);
            p.sheet(4, 10, 12, 15, false);
        },
        else => {},
    }
}

fn drawView(p: Pen, i: usize) void {
    switch (i) {
        0 => for ([_][2]f32{ .{ 2, 2 }, .{ 9, 2 }, .{ 2, 9 }, .{ 9, 9 } }) |o| p.round(o[0], o[1], o[0] + 5, o[1] + 5, 1, blue),
        1 => for ([_]f32{ 2, 7, 12 }) |y| for ([_]f32{ 1, 8.5 }) |x| {
            p.fill(x, y, x + 3, y + 3, blue);
            p.fill(x + 4, y + 1, x + 7, y + 2, gray);
        },
        2 => for ([_]f32{ 2, 6.5, 11 }) |y| {
            p.fill(2, y, 5, y + 3, blue);
            p.fill(6.5, y + 1, 14, y + 2, gray);
        },
        3 => {
            p.fill(1, 2, 15, 4, gray);
            for ([_]f32{ 6, 9, 12 }) |y| {
                p.fill(1, y, 3, y + 2, blue);
                p.fill(4, y + 0.5, 9, y + 1.5, ink);
                p.fill(10, y + 0.5, 15, y + 1.5, light);
            }
        },
        4, 5, 6, 7 => { // sort by name, size, date, type: an arrow down beside
            p.line(&.{ .{ 12.5, 2 }, .{ 12.5, 13.5 } }, 1.4, ink);
            p.line(&.{ .{ 10, 11 }, .{ 12.5, 13.5 }, .{ 15, 11 } }, 1.4, ink);
            switch (i) {
                4 => for ([_]f32{ 3, 7, 11 }, [_]f32{ 8, 6, 4 }) |y, n| p.fill(1, y, 1 + n, y + 2, blue),
                5 => for ([_]f32{ 1, 4, 7 }, [_]f32{ 3, 6, 10 }) |x, n| p.fill(x, 14 - n, x + 2, 14, blue),
                6 => {
                    p.fill(1, 3, 10, 14, page);
                    p.fill(1, 3, 10, 6, red);
                    p.frame(1, 3, 10, 14, outline);
                    for ([_]f32{ 3, 6 }) |x| for ([_]f32{ 8, 11 }) |y| p.fill(x, y, x + 1.5, y + 1.5, gray);
                },
                else => {
                    p.disc(3.5, 4, 2.5, red);
                    p.fill(1, 8.5, 6, 13.5, blue);
                    p.line(&.{ .{ 7, 1 }, .{ 9.5, 5.5 }, .{ 4.5, 5.5 }, .{ 7, 1 } }, 1.2, green);
                },
            }
        },
        8 => { // up to the parent folder
            p.folderShape(false);
            p.line(&.{ .{ 7.5, 13 }, .{ 7.5, 7 } }, 1.6, ink);
            p.line(&.{ .{ 5, 9.5 }, .{ 7.5, 7 }, .{ 10, 9.5 } }, 1.6, ink);
        },
        9, 10 => { // a network drive, joined or not
            p.round(2, 2, 14, 8, 1, gray);
            p.disc(11.5, 5, 0.9, green);
            p.line(&.{ .{ 8, 8 }, .{ 8, 13.5 } }, 1.4, ink);
            p.fill(3, 13, 13, 14.5, ink);
            if (i == 10) {
                p.line(&.{ .{ 10, 9.5 }, .{ 14.5, 14 } }, 1.6, red);
                p.line(&.{ .{ 14.5, 9.5 }, .{ 10, 14 } }, 1.6, red);
            }
        },
        11 => { // new folder
            p.folderShape(false);
            p.plus(12, 4, green);
        },
        12 => { // the view menu: an arrow down
            p.line(&.{ .{ 3.5, 6 }, .{ 8, 10.5 }, .{ 12.5, 6 } }, 2, ink);
        },
        else => {},
    }
}

fn drawHist(p: Pen, i: usize) void {
    switch (i) {
        0, 1 => {
            p.disc(8, 8, 7, green);
            p.arrow(i == 0, 8, page);
        },
        2 => {
            p.folderShape(false);
            p.star(9, 10, 4, gold);
        },
        3 => {
            p.star(7, 9, 5.5, gold);
            p.plus(12.5, 3.5, green);
        },
        4 => { // a tree of items
            p.line(&.{ .{ 3.5, 3 }, .{ 3.5, 12.5 }, .{ 7, 12.5 } }, 1, gray);
            p.line(&.{ .{ 3.5, 7.5 }, .{ 7, 7.5 } }, 1, gray);
            p.fill(1, 1, 6, 5, folder);
            for ([_]f32{ 6, 11 }) |y| p.fill(7.5, y, 14, y + 3, folder);
        },
        else => {},
    }
}

// Picture i of the set, cx by cy, into pixels (premultiplied ARGB)
// and a mask (white where clear); drawn on black and on white, the
// difference its alpha
pub fn render(a: std.mem.Allocator, set: Set, i: usize, cx: i32, cy: i32, img: []u32, mask: []u32) void {
    const n: usize = @intCast(cx * cy);
    const on = a.alloc(u32, 2 * n) catch return;
    defer a.free(on);
    const side: f32 = @floatFromInt(@min(cx, cy));
    for ([_]u32{ 0, 0xFFFFFF }, 0..) |bg, k| {
        const px = on[k * n ..][0..n];
        @memset(px, bg);
        var s: Surface = .{ .pixels = px.ptr, .width = cx, .height = cy, .stride = cx };
        const p: Pen = .{ .s = &s, .k = side / 16, .ox = @as(f32, @floatFromInt(cx)) / 2 - side / 2, .oy = @as(f32, @floatFromInt(cy)) / 2 - side / 2 };
        switch (set) {
            .std => drawStd(p, i),
            .view => drawView(p, i),
            .hist => drawHist(p, i),
        }
    }
    for (0..n) |k| {
        const b = on[k];
        const wh = on[n + k];
        // the background showing through: white less black:
        const through = ((wh >> 8) & 0xFF) -| ((b >> 8) & 0xFF);
        const al: u32 = 255 - @min(through, 255);
        var c: u32 = 0;
        for ([_]u5{ 0, 8, 16 }) |sh| c |= @min((b >> sh) & 0xFF, al) << sh;
        img[k] = if (al == 0) 0 else al << 24 | c;
        mask[k] = if (al == 0) 0xFFFFFF else 0;
    }
}
