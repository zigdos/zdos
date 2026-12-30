// x86 (32-bit): rounding, sin, cos, tan, and exp2 by the FPU itself.
// Zig's own rely on results cut to 64 bits, the x87 keeps 80.
const std = @import("std");

const Mode = enum(u16) { down = 0x0400, up = 0x0800, to_zero = 0x0C00 };

// Runs code with x on the FPU's stack, the result in its place:
inline fn fpu(comptime code: []const u8, x: f64) f64 {
    var v = x;
    asm volatile ("fldl (%[v])\n" ++ code ++ "\nfstpl (%[v])"
        :
        : [v] "r" (&v),
        : "memory", "cc", "st", "st(1)", "st(2)", "st(3)", "st(4)", "st(5)", "st(6)", "st(7)"
    );
    return v;
}

fn rounded(x: f64, mode: Mode) f64 {
    var v = x;
    var old: u16 = undefined;
    asm volatile ("fnstcw (%[o])"
        :
        : [o] "r" (&old),
        : "memory"
    );
    var new = old & ~@as(u16, 0x0C00) | @intFromEnum(mode);
    asm volatile ("fldl (%[v])\nfldcw (%[n])\nfrndint\nfldcw (%[o])\nfstpl (%[v])"
        :
        : [v] "r" (&v),
          [n] "r" (&new),
          [o] "r" (&old),
        : "memory", "st", "st(1)", "st(2)", "st(3)", "st(4)", "st(5)", "st(6)", "st(7)"
    );
    return v;
}

fn down(x: f64) f64 {
    return rounded(x, .down);
}
fn up(x: f64) f64 {
    return rounded(x, .up);
}

// Halfway away from zero:
fn nearest(x: f64) f64 {
    if (!(@abs(x) < 0x1p52)) return x;
    const whole = rounded(x, .to_zero);
    if (@abs(x - whole) < 0.5) return whole;
    return whole + std.math.copysign(@as(f64, 1), x);
}

// The FPU takes angles below 2^63:
fn angle(x: f64) f64 {
    return if (@abs(x) < 0x1p62) x else @rem(x, 2 * std.math.pi);
}
fn sine(x: f64) f64 {
    return fpu("fsin", angle(x));
}
fn cosine(x: f64) f64 {
    return fpu("fcos", angle(x));
}
fn tangent(x: f64) f64 {
    return fpu("fptan\nfstp %%st(0)", angle(x));
}

fn powerOf2(x: f64) f64 {
    if (std.math.isNan(x)) return x;
    // 2^part * 2^whole:
    return fpu(
        \\fld %%st(0)
        \\frndint
        \\fsubr %%st(0), %%st(1)
        \\fxch
        \\f2xm1
        \\fld1
        \\faddp
        \\fscale
        \\fstp %%st(1)
    , std.math.clamp(x, -2000, 2000));
}

// Apart from the code above: LLVM makes (float)sin(x) a call of sinf
fn Export(comptime code: fn (f64) f64) type {
    return struct {
        fn double(x: f64) callconv(.c) f64 {
            return code(x);
        }
        fn float(x: f32) callconv(.c) f32 {
            return @floatCast(code(x));
        }
    };
}
fn sincos(x: f64, s: *f64, c: *f64) callconv(.c) void {
    s.* = sine(x);
    c.* = cosine(x);
}
fn sincosf(x: f32, s: *f32, c: *f32) callconv(.c) void {
    s.* = @floatCast(sine(x));
    c.* = @floatCast(cosine(x));
}

comptime {
    if (@import("builtin").cpu.arch == .x86) {
        // weak: the C library has its own:
        for (.{ .{ "floor", down }, .{ "ceil", up }, .{ "round", nearest }, .{ "sin", sine }, .{ "cos", cosine }, .{ "tan", tangent }, .{ "exp2", powerOf2 } }) |f| {
            @export(&Export(f[1]).double, .{ .name = f[0], .linkage = .weak });
            @export(&Export(f[1]).float, .{ .name = f[0] ++ "f", .linkage = .weak });
        }
        @export(&sincos, .{ .name = "sincos", .linkage = .weak });
        @export(&sincosf, .{ .name = "sincosf", .linkage = .weak });
    }
}
