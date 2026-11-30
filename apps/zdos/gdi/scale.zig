// Logical units (1/96 inch) to pixels at a DPI, as Windows' MulDiv:
// edges are rounded, not sizes, so neighbours keep touching.
const Rect = @import("region.zig").Rect;

pub const dpis = [_]u32{ 72, 96, 120, 144, 192, 288 }; // 0.75x ... 3.0x

pub const Scale = struct {
    dpi: u32 = 96,

    // MulDiv(v, dpi, 96), rounded half away from 0
    pub fn px(s: Scale, v: i32) i32 {
        const p = @as(i64, v) * s.dpi;
        const q = if (p >= 0) @divTrunc(p + 48, 96) else -@divTrunc(-p + 48, 96);
        return @intCast(q);
    }

    // Logical x, y, w, h: each edge rounded
    pub fn rect(s: Scale, x: i32, y: i32, w: i32, h: i32) Rect {
        return .{ .left = s.px(x), .top = s.px(y), .right = s.px(x + w), .bottom = s.px(y + h) };
    }

    // A line's width, rounded down as Windows' (1 px up to 200%,
    // where px's rounding gave 2 at 150%): never below 1 px
    pub fn line(s: Scale, v: i32) i32 {
        const p = @divFloor(@as(i64, v) * s.dpi, 96);
        return @intCast(@max(1, p));
    }

    // Pixels for a logical size with fractions (fonts: 10.5 at 0.75x)
    pub fn size(s: Scale, v: f32) f32 {
        return v * @as(f32, @floatFromInt(s.dpi)) / 96.0;
    }

    // Back from pixels (the pointer's place)
    pub fn logical(s: Scale, p: i32) i32 {
        const v = @as(i64, p) * 96;
        return @intCast(@divFloor(v + s.dpi / 2, s.dpi));
    }

    // Percent: 75, 100, 125 ...
    pub fn percent(s: Scale) u32 {
        return (s.dpi * 100 + 48) / 96;
    }
};
