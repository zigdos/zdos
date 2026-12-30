// x87.zig of the toolkit against exact values, run by zig build test
const std = @import("std");

comptime {
    _ = @import("x87");
}

// Through memory, cut to T's own digits:
inline fn hide(x: anytype) @TypeOf(x) {
    var y = x;
    return @as(*volatile @TypeOf(x), &y).*;
}

fn check(comptime T: type) !void {
    var prng = std.Random.DefaultPrng.init(9);
    const r = prng.random();
    const near: T = if (T == f32) 1e-5 else 1e-9;
    const Wide = if (T == f32) f64 else f128;
    const turn: Wide = 6.283185307179586476925286766559005768;
    for (0..20_000) |i| {
        const range: T = switch (i % 3) {
            0 => 4,
            1 => 300,
            else => 2e6,
        };
        const x: T = hide((r.float(T) * 2 - 1) * range);
        const whole: T = @floatFromInt(@as(i64, @intFromFloat(x)));
        const part = hide(x - whole);
        try std.testing.expectEqual(if (part < 0) whole - 1 else whole, hide(@floor(x)));
        try std.testing.expectEqual(if (part > 0) whole + 1 else whole, hide(@ceil(x)));
        try std.testing.expectEqual(if (part >= 0.5) whole + 1 else if (part <= -0.5) whole - 1 else whole, hide(@round(x)));
        // The same angle within one turn:
        const turns: Wide = @floatFromInt(@as(i64, @intFromFloat(@as(Wide, x) / turn)));
        const y: T = @floatCast(@as(Wide, x) - turns * turn);
        try std.testing.expectApproxEqAbs(@sin(y), @sin(x), near);
        try std.testing.expectApproxEqAbs(@cos(y), @cos(x), near);
        const e = x / range * 100;
        try std.testing.expectApproxEqRel(@exp(e * std.math.ln2), @exp2(e), near * 10);
    }
}

test "f32" {
    try check(f32);
}
test "f64" {
    try check(f64);
}
