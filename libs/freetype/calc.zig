// Fixed-point arithmetic, angles, vectors, and matrices
const std = @import("std");
const t = @import("types.zig");

pub const Fixed = t.Fixed;
pub const angle_pi: Fixed = 180 << 16;

fn clong(v: i64) c_long {
    return @truncate(v);
}

pub fn mulFix(a: i64, b: i64) c_long {
    const c = a * b;
    return clong((c + 0x8000 - @as(i64, @intFromBool(c < 0))) >> 16);
}

pub fn mulDiv(a: i64, b: i64, c: i64) c_long {
    if (c == 0) return std.math.maxInt(i32);
    const neg = ((a < 0) != (b < 0)) != (c < 0);
    const ua: u128 = @abs(a);
    const ub: u128 = @abs(b);
    const uc: u128 = @abs(c);
    const r: i64 = @intCast(@min((ua * ub + uc / 2) / uc, std.math.maxInt(i64)));
    return clong(if (neg) -r else r);
}

pub fn divFix(a: i64, b: i64) c_long {
    return mulDiv(a, 0x10000, b);
}

pub fn pixRound(v: i64) c_long {
    return clong((v + 32) & ~@as(i64, 63));
}

pub fn pixFloor(v: i64) c_long {
    return clong(v & ~@as(i64, 63));
}

pub fn pixCeil(v: i64) c_long {
    return clong((v + 63) & ~@as(i64, 63));
}

pub fn FT_MulDiv(a: c_long, b: c_long, c: c_long) callconv(.c) c_long {
    return mulDiv(a, b, c);
}

pub fn FT_MulFix(a: c_long, b: c_long) callconv(.c) c_long {
    return mulFix(a, b);
}

pub fn FT_DivFix(a: c_long, b: c_long) callconv(.c) c_long {
    return divFix(a, b);
}

pub fn FT_RoundFix(a: Fixed) callconv(.c) Fixed {
    return a +% 0x8000 -% @intFromBool(a < 0) & ~@as(Fixed, 0xFFFF);
}

pub fn FT_CeilFix(a: Fixed) callconv(.c) Fixed {
    return a +% 0xFFFF & ~@as(Fixed, 0xFFFF);
}

pub fn FT_FloorFix(a: Fixed) callconv(.c) Fixed {
    return a & ~@as(Fixed, 0xFFFF);
}

pub fn transform(v: *t.Vector, m: *const t.Matrix) void {
    const x = mulFix(v.x, m.xx) +% mulFix(v.y, m.xy);
    const y = mulFix(v.x, m.yx) +% mulFix(v.y, m.yy);
    v.* = .{ .x = x, .y = y };
}

pub fn FT_Vector_Transform(v: ?*t.Vector, m: ?*const t.Matrix) callconv(.c) void {
    transform(v orelse return, m orelse return);
}

pub fn FT_Matrix_Multiply(a: ?*const t.Matrix, b: ?*t.Matrix) callconv(.c) void {
    const x = a orelse return;
    const y = b orelse return;
    y.* = .{
        .xx = mulFix(x.xx, y.xx) +% mulFix(x.xy, y.yx),
        .xy = mulFix(x.xx, y.xy) +% mulFix(x.xy, y.yy),
        .yx = mulFix(x.yx, y.xx) +% mulFix(x.yy, y.yx),
        .yy = mulFix(x.yx, y.xy) +% mulFix(x.yy, y.yy),
    };
}

pub fn FT_Matrix_Invert(m: ?*t.Matrix) callconv(.c) t.Err {
    const x = m orelse return t.err_invalid_argument;
    const det = mulFix(x.xx, x.yy) -% mulFix(x.xy, x.yx);
    if (det == 0) return t.err_invalid_argument;
    x.* = .{
        .xx = divFix(x.yy, det),
        .xy = -divFix(x.xy, det),
        .yx = -divFix(x.yx, det),
        .yy = divFix(x.xx, det),
    };
    return 0;
}

// ANGLES (16.16 degrees)

fn toRad(a: Fixed) f64 {
    return @as(f64, @floatFromInt(a)) / 65536.0 * std.math.pi / 180.0;
}

fn fromRad(r: f64) Fixed {
    return @intFromFloat(@round(r * 180.0 / std.math.pi * 65536.0));
}

fn fix(v: f64) Fixed {
    const m: f64 = @floatFromInt(std.math.maxInt(Fixed));
    return @intFromFloat(@round(std.math.clamp(v, -m, m)));
}

pub fn FT_Sin(a: Fixed) callconv(.c) Fixed {
    return fix(@sin(toRad(a)) * 65536.0);
}

pub fn FT_Cos(a: Fixed) callconv(.c) Fixed {
    return fix(@cos(toRad(a)) * 65536.0);
}

pub fn FT_Tan(a: Fixed) callconv(.c) Fixed {
    return fix(@tan(toRad(a)) * 65536.0);
}

pub fn FT_Atan2(x: Fixed, y: Fixed) callconv(.c) Fixed {
    if (x == 0 and y == 0) return 0;
    return fromRad(std.math.atan2(@as(f64, @floatFromInt(y)), @as(f64, @floatFromInt(x))));
}

pub fn FT_Angle_Diff(a1: Fixed, a2: Fixed) callconv(.c) Fixed {
    var d = a2 -% a1;
    while (d <= -angle_pi) d +%= 2 * angle_pi;
    while (d > angle_pi) d -%= 2 * angle_pi;
    return d;
}

pub fn FT_Vector_Unit(v: ?*t.Vector, a: Fixed) callconv(.c) void {
    const p = v orelse return;
    p.* = .{ .x = FT_Cos(a), .y = FT_Sin(a) };
}

pub fn FT_Vector_Rotate(v: ?*t.Vector, a: Fixed) callconv(.c) void {
    const p = v orelse return;
    const r = toRad(a);
    const x: f64 = @floatFromInt(p.x);
    const y: f64 = @floatFromInt(p.y);
    p.* = .{ .x = fix(x * @cos(r) - y * @sin(r)), .y = fix(x * @sin(r) + y * @cos(r)) };
}

pub fn length(x: Fixed, y: Fixed) Fixed {
    return fix(std.math.hypot(@as(f64, @floatFromInt(x)), @as(f64, @floatFromInt(y))));
}

pub fn FT_Vector_Length(v: ?*const t.Vector) callconv(.c) Fixed {
    const p = v orelse return 0;
    return length(p.x, p.y);
}

pub fn FT_Vector_Polarize(v: ?*const t.Vector, len: ?*Fixed, a: ?*Fixed) callconv(.c) void {
    const p = v orelse return;
    if (len) |l| l.* = length(p.x, p.y);
    if (a) |x| x.* = FT_Atan2(p.x, p.y);
}

pub fn FT_Vector_From_Polar(v: ?*t.Vector, len: Fixed, a: Fixed) callconv(.c) void {
    const p = v orelse return;
    p.* = .{ .x = len, .y = 0 };
    FT_Vector_Rotate(p, a);
}
