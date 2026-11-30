// The desktop's pictures for things, drawn at any size in a theme's colours:
// a folder, a file, a program, a drive; a shortcut's arrow on top.
// SHELL.ZDL's system image list holds them.
const std = @import("std");
const surface = @import("surface.zig");
const region = @import("region.zig");
const theme = @import("theme.zig");
const Canvas = surface.Canvas;
const Rect = region.Rect;
const mix = surface.mix;

pub const Kind = enum { folder, file, program, drive };

pub fn draw(c: *Canvas, t: *const theme.Theme, kind: Kind, r: Rect, link: bool) void {
    const w: f32 = @floatFromInt(r.width());
    const rad = @max(1.0, w / 10);
    switch (kind) {
        .folder => {
            const tab = Rect{ .left = r.left, .top = r.top + @divFloor(r.height(), 8), .right = r.left + @divFloor(r.width() * 2, 5), .bottom = r.top + @divFloor(r.height(), 3) };
            c.fillRound(tab, rad, mix(t.warning, 0x000000, 50));
            c.fillRound(.{ .left = r.left, .top = r.top + @divFloor(r.height(), 4), .right = r.right, .bottom = r.bottom - @divFloor(r.height(), 8) }, rad, t.warning);
        },
        .file => {
            // as Windows' document: a white page, a thin grey edge, its
            // top right corner folded, faint lines (on light and dark)
            const page = Rect{ .left = r.left + @divFloor(r.width(), 6), .top = r.top, .right = r.right - @divFloor(r.width(), 6), .bottom = r.bottom };
            const fold = @max(2, @divFloor(page.width(), 3));
            const edge: f32 = @max(1, @round(w / 32));
            const outline: u32 = 0x8C8C8C;
            // the page less the corner, then the folded flap row by row
            c.fill(.{ .left = page.left, .top = page.top, .right = page.right - fold, .bottom = page.bottom }, 0xFFFFFF);
            c.fill(.{ .left = page.right - fold, .top = page.top + fold, .right = page.right, .bottom = page.bottom }, 0xFFFFFF);
            var k: i32 = 0;
            while (k < fold) : (k += 1) {
                c.fill(.{ .left = page.right - fold, .top = page.top + k, .right = page.right - fold + k + 1, .bottom = page.top + k + 1 }, 0xE2E2E2);
            }
            const half = edge / 2;
            const l: f32 = @as(f32, @floatFromInt(page.left)) + half;
            const tp: f32 = @as(f32, @floatFromInt(page.top)) + half;
            const rt: f32 = @as(f32, @floatFromInt(page.right)) - half;
            const b: f32 = @as(f32, @floatFromInt(page.bottom)) - half;
            const f: f32 = @floatFromInt(fold);
            c.polyline(&.{ .{ l, tp }, .{ rt - f, tp }, .{ rt, tp + f }, .{ rt, b }, .{ l, b }, .{ l, tp } }, edge, outline);
            c.polyline(&.{ .{ rt - f, tp }, .{ rt - f, tp + f }, .{ rt, tp + f } }, edge, outline);
            // the text's lines
            const line_h = @max(1, @divFloor(r.height(), 24));
            const step = @max(line_h * 3, @divFloor(r.height(), 9));
            var y = page.top + fold + @divFloor(page.height(), 8);
            while (y < page.bottom - @divFloor(page.height(), 6)) : (y += step) {
                c.fill(.{ .left = page.left + @divFloor(page.width(), 5), .top = y, .right = page.right - @divFloor(page.width(), 5), .bottom = y + line_h }, 0xB4B4B4);
            }
        },
        .program => {
            // a terminal's green, darker on the light theme; its dots
            // dark grey on the dark
            const dark = std.mem.eql(u8, t.name, "dark");
            c.fillRound(r.inset(@divFloor(r.width(), 12)), rad * 1.5, if (dark) 0x00D000 else 0x007E00);
            // three dots where a title bar would be:
            const inner = r.inset(@divFloor(r.width(), 4));
            const d = @max(2, @divFloor(inner.height(), 5));
            const y = inner.top + @divFloor(@divFloor(inner.height(), 4) - d, 2);
            const step = @divFloor(inner.width() - d, 2);
            for (0..3) |k| {
                const dot = Rect.xywh(inner.left + @as(i32, @intCast(k)) * step, y, d, d);
                c.fillRound(dot, @as(f32, @floatFromInt(d)) / 2, if (dark) 0x303030 else 0xFFFFFF);
            }
        },
        .drive => {
            const body = Rect{ .left = r.left, .top = r.top + @divFloor(r.height(), 4), .right = r.right, .bottom = r.bottom - @divFloor(r.height(), 4) };
            c.fillRound(body, rad, mix(t.text, t.background, 90));
            const led = Rect.xywh(body.right - @divFloor(body.width(), 5), body.top + @divFloor(body.height() * 2, 5), @max(2, @divFloor(r.width(), 10)), @max(2, @divFloor(r.width(), 10)));
            c.fillRound(led, @as(f32, @floatFromInt(led.width())) / 2, t.success);
        },
    }
    if (link) arrow(c, r);
}

// A shortcut's arrow, bottom left of r
pub fn arrow(c: *Canvas, r: Rect) void {
    const w: f32 = @floatFromInt(r.width());
    const rad = @max(1.0, w / 10);
    {
        const b = Rect.xywh(r.left, r.bottom - @divFloor(r.height(), 3), @divFloor(r.width(), 3), @divFloor(r.height(), 3));
        c.fillRound(b, rad / 2, 0xFFFFFF);
        const x0: f32 = @floatFromInt(b.left);
        const y0: f32 = @floatFromInt(b.top);
        const bw: f32 = @floatFromInt(b.width());
        c.polyline(&.{ .{ x0 + bw * 0.3, y0 + bw * 0.75 }, .{ x0 + bw * 0.7, y0 + bw * 0.3 } }, @max(1.2, bw / 8), 0x141312);
        c.polyline(&.{ .{ x0 + bw * 0.4, y0 + bw * 0.3 }, .{ x0 + bw * 0.7, y0 + bw * 0.3 }, .{ x0 + bw * 0.7, y0 + bw * 0.6 } }, @max(1.2, bw / 8), 0x141312);
    }
}
