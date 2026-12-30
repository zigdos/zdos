// The ZDOS disk shown while something loads: a ring with a turning arc
const std = @import("std");
const region = @import("region.zig");
const surface = @import("surface.zig");
const theme = @import("theme.zig");

const Rect = region.Rect;

pub const turn_ms = 1100; // once around
pub const step_ms = 40; // between two pictures

const hole = 0.44; // of the disk width
const tail = 0.38; // of a turn

// In the square r, at a clock time in ms
pub fn draw(to: *surface.Surface, r: Rect, th: *const theme.Theme, ms: u64, clip: Rect) void {
    const a = r.intersect(clip).intersect(to.bounds());
    if (a.isEmpty()) return;
    const is_light = th == &theme.light;
    const ring: u32 = if (is_light) 0xE8590C else 0xFFC000;
    const arc: u32 = if (is_light) 0xFFE3D1 else 0xFFFFFF;
    const outer = @as(f32, @floatFromInt(@min(r.width(), r.height()))) / 2;
    const inner = outer * hole;
    const cx = @as(f32, @floatFromInt(r.left + r.right)) / 2;
    const cy = @as(f32, @floatFromInt(r.top + r.bottom)) / 2;
    const front = @as(f32, @floatFromInt(ms % turn_ms)) / turn_ms;
    var y = a.top;
    while (y < a.bottom) : (y += 1) {
        const row = to.row(y);
        const dy = @as(f32, @floatFromInt(y)) + 0.5 - cy;
        var x = a.left;
        while (x < a.right) : (x += 1) {
            const dx = @as(f32, @floatFromInt(x)) + 0.5 - cx;
            const d = @sqrt(dx * dx + dy * dy);
            const cover = std.math.clamp(@min(outer - d, d - inner) + 0.5, 0, 1);
            if (cover <= 0) continue;
            // how far behind the front of the arc, clockwise, in turns:
            const at = std.math.atan2(dx, -dy) / std.math.tau;
            const behind = @mod(front - at, 1);
            // the front edge, a pixel wide:
            const edge = std.math.clamp((1 - behind) * std.math.tau * d + 0.5, 0, 1);
            const lit = if (behind < tail) (1 - behind / tail) else if (edge < 1) 1 - edge else 0;
            const color = surface.mix(ring, arc, level(@sqrt(lit)));
            const p = &row[@intCast(x)];
            p.* = surface.mix(p.*, color, level(cover));
        }
    }
}

fn level(v: f32) u8 {
    return @intFromFloat(v * 255 + 0.5);
}
