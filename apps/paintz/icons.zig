// TOOL PICTURES, in the style of Vectorz: lines with round ends and
// filled parts, on a square of 16 units
const std = @import("std");
const gdi = @import("../zdos/gdi/gdi.zig");

// SVG path commands M L H V C Z, and O: an ellipse (center, radii,
// dashes or 0, degrees)
pub const Drawing = struct { line: []const u8 = "", fill: []const u8 = "", width: f32 = 1.3 };

pub const move: Drawing = .{ .line = "M8 1.8V14.2M1.8 8H14.2M6 3.8L8 1.8L10 3.8M6 12.2L8 14.2L10 12.2M3.8 6L1.8 8L3.8 10M12.2 6L14.2 8L12.2 10" };
pub const select_rect: Drawing = .{ .line = "M2 5.2V3H4.4M7 3H9M11.6 3H14V5.2M14 7.2V8.8M14 10.8V13H11.6M9 13H7M4.4 13H2V10.8M2 8.8V7.2" };
pub const select_ellipse: Drawing = .{ .line = "O8 8 6 5 10 0" };
pub const pencil: Drawing = .{ .line = "M2.3 13.7L3.2 10.2L11 2.4L13.6 5L5.8 12.8ZM9.2 4.2L11.8 6.8" };
pub const brush: Drawing = .{
    .line = "M7 7.4L11.8 2.6C13 1.4 14.6 3 13.4 4.2L8.6 9Z",
    .fill = "M6 8.2L7.8 10C8.2 12.4 6 14.2 1.8 13.8C3.2 12.8 2.8 11.6 3.2 10.2C3.6 8.8 4.8 8 6 8.2Z",
};
pub const airbrush: Drawing = .{
    .line = "M6.8 7.6H13.4V14.2H6.8ZM6.8 7.6L8.2 5.6H12L13.4 7.6",
    .fill = "M8.8 2H11.4V4.7H8.8ZO6.6 3.3 1 1 0 0O4.2 2.1 1 1 0 0O4.2 4.5 1 1 0 0O1.8 1.4 1 1 0 0O1.8 3.6 1 1 0 0O1.8 5.8 1 1 0 0",
};
pub const eraser: Drawing = .{ .line = "M9.6 2.3L13.7 6.4L6.4 13.7L2.3 9.6Z", .fill = "M5.2 6.7L9.3 10.8L6.4 13.7L2.3 9.6Z" };
pub const smudge: Drawing = .{ .line = "M5.5 6.5V12.8C5.5 14.2 7.5 14.2 7.5 12.8V8.8C7.5 9.8 9.4 9.8 9.4 8.6V8C9.4 9 11.2 9 11.2 7.8V7.2C11.2 8.1 13 8.1 13 7V5C13 2.8 11.4 1.6 9.2 1.6C7 1.6 6.2 2.6 5.2 4L3.2 6.6C2.5 7.6 3.8 8.6 4.6 7.6L5.5 6.5M10 13.7H14" };
pub const fill: Drawing = .{
    .line = "O6.8 5.6 4.4 1.5 0 -45M9.9 2.5L13 5.6C14.4 7 8.2 13.2 6.8 11.8L3.7 8.7",
    .fill = "M2.2 10.2C3 11.5 3.7 12.3 3.7 13.1C3.7 15.1 0.7 15.1 0.7 13.1C0.7 12.3 1.4 11.5 2.2 10.2Z",
};
pub const gradient: Drawing = .{ .line = "M2 3.5H14V12.5H2Z", .fill = "M9 4H13.5V12H9ZM7 4H8V12H7ZM5.2 4H5.7V12H5.2Z" };
pub const picker: Drawing = .{
    .line = "M4.7 11.3L5.2 9.1L8.6 5.7L10.3 7.4L6.9 10.8Z",
    .fill = "M7.6 4.4L8.6 3.4L9.4 4.2L11 2.4C12.4 1 15 3.6 13.6 5L11.8 6.6L12.6 7.4L11.6 8.4ZM2.6 10.4C3.4 11.7 4.1 12.4 4.1 13.2C4.1 15.2 1.1 15.2 1.1 13.2C1.1 12.4 1.8 11.7 2.6 10.4Z",
};
pub const line: Drawing = .{ .line = "M3 13L13 3", .fill = "M1.6 11.6H4.4V14.4H1.6ZM11.6 1.6H14.4V4.4H11.6Z" };
pub const rect: Drawing = .{ .line = "M2 3.5H14V12.5H2Z" };
pub const ellipse: Drawing = .{ .line = "O8 8 6 4.8 0 0" };
pub const text: Drawing = .{ .fill = "M3 2.5H13V5.5H11.8L11.4 4H8.9V12.2L10.6 12.6V13.6H5.4V12.6L7.1 12.2V4H4.6L4.2 5.5H3Z" };

const Point = [2]f32;
const Pieces = std.BoundedArray([2]Point, 256);

const Reader = struct {
    s: []const u8,
    at: usize = 0,

    fn number(r: *Reader) f32 {
        while (r.at < r.s.len and r.s[r.at] == ' ') r.at += 1;
        const from = r.at;
        while (r.at < r.s.len) : (r.at += 1) switch (r.s[r.at]) {
            '0'...'9', '.', '-' => {},
            else => break,
        };
        return std.fmt.parseFloat(f32, r.s[from..r.at]) catch 0;
    }

    fn point(r: *Reader) Point {
        const x = r.number();
        return .{ x, r.number() };
    }
};

fn flatten(s: []const u8, out: *Pieces) void {
    var r: Reader = .{ .s = s };
    var first: Point = .{ 0, 0 };
    var p: Point = .{ 0, 0 };
    while (r.at < s.len) {
        const c = s[r.at];
        r.at += 1;
        const from = p;
        switch (c) {
            'M' => {
                p = r.point();
                first = p;
                continue;
            },
            'L' => p = r.point(),
            'H' => p[0] = r.number(),
            'V' => p[1] = r.number(),
            'Z' => p = first,
            'C' => {
                const q = [4]Point{ from, r.point(), r.point(), r.point() };
                p = q[3];
                var last = from;
                for (1..9) |i| {
                    const t = @as(f32, @floatFromInt(i)) / 8;
                    const u = 1 - t;
                    var n: Point = undefined;
                    for (&n, 0..) |*v, k| v.* = u * u * u * q[0][k] + 3 * u * u * t * q[1][k] + 3 * u * t * t * q[2][k] + t * t * t * q[3][k];
                    out.append(.{ last, n }) catch return;
                    last = n;
                }
                continue;
            },
            'O' => {
                const center = r.point();
                const radii = r.point();
                const dashes: usize = @intFromFloat(r.number());
                const turn = r.number() * std.math.pi / 180;
                const steps: usize = if (dashes == 0) 32 else dashes * 6;
                for (0..steps) |i| {
                    // a dash and its gap: 3 pieces each:
                    if (dashes > 0 and i % 6 >= 3) continue;
                    var ends: [2]Point = undefined;
                    for (&ends, i..) |*e, k| {
                        const w = std.math.tau * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(steps));
                        const x = radii[0] * @cos(w);
                        const y = radii[1] * @sin(w);
                        e.* = .{ center[0] + x * @cos(turn) - y * @sin(turn), center[1] + x * @sin(turn) + y * @cos(turn) };
                    }
                    out.append(ends) catch return;
                }
                continue;
            },
            else => continue,
        }
        out.append(.{ from, p }) catch return;
    }
}

fn distance(p: Point, s: [2]Point) f32 {
    const d = Point{ s[1][0] - s[0][0], s[1][1] - s[0][1] };
    const long = d[0] * d[0] + d[1] * d[1];
    const t = if (long == 0) 0 else std.math.clamp(((p[0] - s[0][0]) * d[0] + (p[1] - s[0][1]) * d[1]) / long, 0, 1);
    return std.math.hypot(p[0] - s[0][0] - t * d[0], p[1] - s[0][1] - t * d[1]);
}

fn inside(p: Point, pieces: []const [2]Point) bool {
    var in = false;
    for (pieces) |s| {
        if ((s[0][1] > p[1]) == (s[1][1] > p[1])) continue;
        if (p[0] < s[0][0] + (p[1] - s[0][1]) / (s[1][1] - s[0][1]) * (s[1][0] - s[0][0])) in = !in;
    }
    return in;
}

// In r, smoothed: 4 x 4 samples a pixel
pub fn draw(to: *gdi.Surface, r: gdi.Rect, d: Drawing, ink: u32) void {
    var lines: Pieces = .{};
    var fills: Pieces = .{};
    flatten(d.line, &lines);
    flatten(d.fill, &fills);
    const unit = 16 / @as(f32, @floatFromInt(r.width()));
    const b = r.intersect(to.bounds());
    var y = b.top;
    while (y < b.bottom) : (y += 1) {
        const row = to.row(y);
        var x = b.left;
        while (x < b.right) : (x += 1) {
            var hits: u32 = 0;
            for (0..16) |i| {
                const p = Point{
                    (@as(f32, @floatFromInt(x - r.left)) + (@as(f32, @floatFromInt(i % 4)) + 0.5) / 4) * unit,
                    (@as(f32, @floatFromInt(y - r.top)) + (@as(f32, @floatFromInt(i / 4)) + 0.5) / 4) * unit,
                };
                const on = inside(p, fills.constSlice()) or for (lines.constSlice()) |s| {
                    if (distance(p, s) <= d.width / 2) break true;
                } else false;
                hits += @intFromBool(on);
            }
            const o = &row[@intCast(x)];
            if (hits > 0) o.* = if (hits == 16) ink else gdi.mix(o.*, ink, @intCast(hits * 255 / 16));
        }
    }
}
