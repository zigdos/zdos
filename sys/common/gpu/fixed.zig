// Fixed function (gpu.Fixed) as a pair of shaders
const std = @import("std");
const gpu = @import("drv").gpu;

const Arg = gpu.Arg;
const Src = gpu.Src;
const Ins = gpu.Ins;

// Constants of the fragment shader: the fog color, of each stage
// factor, bump, luminance, then the fog distances
pub const constant_count = 2 + gpu.max_stages * 3;
const fog_at = constant_count - 1;

pub fn constants(f: *const gpu.Fixed, out: *[constant_count][4]f32) void {
    out[0] = f.fog_color;
    const range = f.fog_end - f.fog_start;
    const k: f32 = if (range == 0) 1 else 1 / range;
    // e to the power as 2 to the power:
    const density = f.fog_density * @as(f32, if (f.flags & gpu.FixedFlag.fog_exp2 != 0) 1.2011224 else 1.442695);
    out[fog_at] = .{ -k, f.fog_end * k, density, 0 };
    for (&f.stages, 0..) |*s, i| {
        out[1 + i * 3] = s.factor;
        out[2 + i * 3] = s.bump;
        out[3 + i * 3] = .{ s.luminance[0], s.luminance[1], 0, 0 };
    }
}

// What the shaders depend on: equal keys, equal shaders
pub const Key = extern struct {
    flags: u32,
    counts: [2]u8,
    pad: u16 = 0,
    stages: [gpu.max_stages][12]u8,
};

pub fn keyOf(f: *const gpu.Fixed) Key {
    var k: Key = .{ .flags = f.flags, .counts = .{ @intCast(f.stage_count), @intCast(f.coord_count) }, .stages = @splat(@splat(0)) };
    for (f.stages[0..f.stage_count], k.stages[0..f.stage_count]) |*s, *x| x.* = std.mem.asBytes(s)[0..12].*;
    return k;
}

pub const Made = struct {
    vertex_code: [4 + gpu.max_stages]Ins = undefined,
    code: [256]Ins = undefined,
    count: u32 = 0,
    samplers: u32 = 0,
    kills: u32 = 0,
    vertex: gpu.Shader = undefined,
    fragment: gpu.Shader = undefined,

    fn put(m: *Made, op: gpu.Op, d: gpu.Dst, a: Src, b: Src, c: Src) void {
        m.code[m.count] = .{ .op = op, .dst = d, .src = .{ a, b, c } };
        m.count += 1;
    }
};

const none: Src = .{};
const cur = 0; // temps: the current color, then two arguments,
const arg_a = 1; // the third, a result, and textures from
const arg_b = 2;
const arg_c = 3;
const work = 4;
const tex_0 = 5;
const temp_count = tex_0 + gpu.max_stages;

fn temp(i: u16) Src {
    return .{ .file = .temp, .index = i };
}

fn varying(i: u16) Src {
    return .{ .file = .input, .index = gpu.Slot.varying + i };
}

fn constant(i: u16) Src {
    return .{ .file = .constant, .index = i };
}

const immediates = [_][4]f32{ .{ 0, 1, 0.5, 2 }, .{ 4, -1, 255.0 / 128.0, 0 } };

fn number(comptime v: f32) Src {
    const at = comptime blk: {
        for (immediates, 0..) |row, r| {
            for (row, 0..) |x, c| if (x == v) break :blk .{ r, c };
        }
        @compileError("no such immediate");
    };
    return .{ .file = .immediate, .index = at[0], .swizzle = at[1] * 0x55 };
}

fn to(i: u16, mask: u8) gpu.Dst {
    return .{ .file = .temp, .index = i, .mask = mask };
}

fn neg(s: Src) Src {
    var r = s;
    r.negate ^= 1;
    return r;
}

fn alphaOf(s: Src) Src {
    var r = s;
    const w = s.swizzle >> 6 & 3;
    r.swizzle = w * 0x55;
    return r;
}

fn source(arg: u8, stage: usize) Src {
    const s: Src = switch (arg & 15) {
        Arg.diffuse => varying(0),
        Arg.current => if (stage == 0) varying(0) else temp(cur),
        Arg.texture => temp(@intCast(tex_0 + stage)),
        Arg.factor => constant(@intCast(1 + stage * 3)),
        // its alpha is the fog:
        Arg.specular => .{ .file = .input, .index = gpu.Slot.varying + 1 },
        Arg.zero => number(0),
        else => |a| temp(tex_0 + (a - Arg.texture_0)),
    };
    return if (arg & Arg.alpha != 0) alphaOf(s) else s;
}

fn part(m: *Made, p: *const gpu.StagePart, stage: usize, mask: u8) void {
    var a = source(p.arg1, stage);
    var b = source(p.arg2, stage);
    var c = source(p.arg0, stage);
    inline for (.{ .{ &a, p.arg1, arg_a }, .{ &b, p.arg2, arg_b }, .{ &c, p.arg0, arg_c } }) |x| {
        if (x[1] & Arg.complement != 0) {
            m.put(.add, to(x[2], mask), number(1), neg(x[0].*), none);
            x[0].* = temp(x[2]);
        }
    }
    const out = blk: {
        var d = to(work, mask);
        d.saturate = 1;
        break :blk d;
    };
    const tex = temp(@intCast(tex_0 + stage));
    const half = number(0.5);
    switch (p.op) {
        .arg1 => m.put(.mov, out, a, none, none),
        .arg2 => m.put(.mov, out, b, none, none),
        .modulate => m.put(.mul, out, a, b, none),
        .modulate2, .modulate4 => {
            m.put(.mul, to(work, mask), a, b, none);
            m.put(.mul, out, temp(work), if (p.op == .modulate2) number(2) else number(4), none);
        },
        .add => m.put(.add, out, a, b, none),
        .add_signed, .add_signed2 => {
            m.put(.add, to(work, mask), a, b, none);
            if (p.op == .add_signed) return m.put(.add, out, temp(work), neg(half), none);
            m.put(.mad, out, temp(work), number(2), number(-1));
        },
        .subtract => m.put(.add, out, a, neg(b), none),
        .add_smooth => {
            m.put(.add, to(work, mask), number(1), neg(a), none);
            m.put(.mad, out, temp(work), b, a);
        },
        .blend_diffuse_alpha => m.put(.lrp, out, alphaOf(varying(0)), a, b),
        .blend_texture_alpha => m.put(.lrp, out, alphaOf(tex), a, b),
        .blend_factor_alpha => m.put(.lrp, out, alphaOf(source(Arg.factor, stage)), a, b),
        .blend_current_alpha => m.put(.lrp, out, alphaOf(source(Arg.current, stage)), a, b),
        .blend_texture_alpha_pm => {
            m.put(.add, to(work, mask), number(1), neg(alphaOf(tex)), none);
            m.put(.mad, out, temp(work), b, a);
        },
        .modulate_alpha_add_color => m.put(.mad, out, alphaOf(a), b, a),
        .modulate_color_add_alpha => m.put(.mad, out, a, b, alphaOf(a)),
        .modulate_inv_alpha_add_color => {
            m.put(.add, to(work, mask), number(1), neg(alphaOf(a)), none);
            m.put(.mad, out, temp(work), b, a);
        },
        .modulate_inv_color_add_alpha => {
            m.put(.add, to(work, mask), number(1), neg(a), none);
            m.put(.mad, out, temp(work), b, alphaOf(a));
        },
        .dot3 => {
            m.put(.add, to(arg_a, 7), a, neg(half), none);
            m.put(.add, to(arg_b, 7), b, neg(half), none);
            m.put(.dp3, to(work, mask), temp(arg_a), temp(arg_b), none);
            m.put(.mul, out, temp(work), number(4), none);
        },
        .multiply_add => m.put(.mad, out, a, b, c),
        .lerp => m.put(.lrp, out, c, a, b),
        // bump: moves the coordinates of the next stage, not the color:
        else => m.put(.mov, out, source(Arg.current, stage), none, none),
    }
}

pub fn make(m: *Made, f: *const gpu.Fixed) void {
    m.count = 0;
    m.samplers = 0;
    m.kills = 0;
    const stages = f.stages[0..f.stage_count];
    for (stages, 0..) |*s, i| {
        const t: u16 = @intCast(tex_0 + i);
        var at = varying(2 + @as(u16, s.coord));
        if (s.coord >= f.coord_count) at = number(0);
        const bumped = i > 0 and (stages[i - 1].color.op == .bump or stages[i - 1].color.op == .bump_luminance);
        if (s.projected != 0) {
            const c: u8 = s.projected - 1;
            m.put(.rcp, to(work, 8), .{ .file = at.file, .index = at.index, .swizzle = c * 0x55 }, none, none);
            m.put(.mul, to(work, 7), at, alphaOf(temp(work)), none);
            at = temp(work);
        }
        if (bumped) {
            const before = temp(t - 1);
            var before_uv = before;
            if (stages[i - 1].flags & gpu.StageFlag.biased != 0) {
                m.put(.mad, to(arg_b, 3), before, .{ .file = .immediate, .index = 1, .swizzle = 0xAA }, number(-1));
                before_uv = temp(arg_b);
            }
            const matrix = constant(@intCast(2 + (i - 1) * 3));
            // du' = m00 du + m10 dv, dv' = m01 du + m11 dv:
            m.put(.mad, to(arg_a, 3), .{ .file = .temp, .index = before_uv.index, .swizzle = 0x00 }, matrix, at);
            m.put(.mad, to(arg_a, 3), .{ .file = .temp, .index = before_uv.index, .swizzle = 0x55 }, .{ .file = .constant, .index = matrix.index, .swizzle = 0x0E }, temp(arg_a));
            at = temp(arg_a);
        }
        m.code[m.count] = .{ .op = .tex, .sampler = @intCast(i), .shape = s.shape, .dst = to(t, 15), .src = .{ at, none, none } };
        m.count += 1;
        m.samplers |= @as(u32, 1) << @intCast(i);
        if (bumped and stages[i - 1].color.op == .bump_luminance) {
            const lum = constant(@intCast(3 + (i - 1) * 3));
            var d = to(arg_a, 1);
            d.saturate = 1;
            m.put(.mad, d, .{ .file = .temp, .index = t - 1, .swizzle = 0xAA }, .{ .file = .constant, .index = lum.index, .swizzle = 0 }, .{ .file = .constant, .index = lum.index, .swizzle = 0x55 });
            m.put(.mul, to(t, 7), temp(t), .{ .file = .temp, .index = arg_a, .swizzle = 0 }, none);
        }
        if (s.flags & gpu.StageFlag.key != 0) {
            m.put(.add, to(work, 1), alphaOf(temp(t)), neg(number(0.5)), none);
            m.put(.kill, .{}, .{ .file = .temp, .index = work, .swizzle = 0 }, none, none);
            m.kills = 1;
        }
        if (s.flags & gpu.StageFlag.solid != 0) m.put(.mov, to(t, 8), number(1), none, none);
    }
    var current = varying(0);
    for (stages, 0..) |*s, i| {
        if (s.color.op == .disable) break;
        part(m, &s.color, i, 7);
        if (s.alpha.op == .disable) m.put(.mov, to(work, 8), current, none, none) else part(m, &s.alpha, i, 8);
        for ([_]u8{ 7, 8 }, [_]u3{ gpu.StageFlag.color_shift, gpu.StageFlag.alpha_shift }) |mask, at| {
            const shift = s.flags >> at & 3;
            if (shift == 0) continue;
            var d = to(work, mask);
            d.saturate = 1;
            m.put(.mul, d, temp(work), if (shift == 1) number(2) else number(4), none);
        }
        m.put(.mov, to(cur, 15), temp(work), none, none);
        current = temp(cur);
    }
    if (f.flags & gpu.FixedFlag.specular != 0) {
        var d = to(cur, 7);
        d.saturate = 1;
        m.put(.add, d, current, varying(1), none);
        if (current.file != .temp) m.put(.mov, to(cur, 8), current, none, none);
        current = temp(cur);
    }
    const F = gpu.FixedFlag;
    const by_distance = f.flags & (F.fog_linear | F.fog_exp | F.fog_exp2) != 0;
    if (f.flags & F.fog != 0 or by_distance) {
        var amount = alphaOf(varying(1));
        if (by_distance) {
            const position: Src = .{ .file = .input, .index = gpu.Slot.position };
            const c = struct {
                fn c(i: u8) Src {
                    return .{ .file = .constant, .index = fog_at, .swizzle = i * 0x55 };
                }
            }.c;
            const x: Src = .{ .file = .temp, .index = work, .swizzle = 0 };
            if (f.flags & F.fog_z != 0)
                m.put(.mov, to(work, 1), .{ .file = position.file, .index = position.index, .swizzle = 0xAA }, none, none)
            else
                m.put(.rcp, to(work, 1), alphaOf(position), none, none);
            var d = to(work, 1);
            d.saturate = 1;
            if (f.flags & F.fog_linear != 0) {
                m.put(.mad, d, x, c(0), c(1));
            } else {
                m.put(.mul, to(work, 1), x, c(2), none);
                if (f.flags & F.fog_exp2 != 0) m.put(.mul, to(work, 1), x, x, none);
                m.put(.exp2, d, neg(x), none, none);
            }
            amount = x;
        }
        m.put(.lrp, to(cur, 7), amount, current, constant(0));
        if (current.file != .temp) m.put(.mov, to(cur, 8), current, none, none);
        current = temp(cur);
    }
    m.put(.mov, .{ .file = .output }, current, none, none);
    m.put(.end, .{}, none, none, none);

    const varyings = 2 + f.coord_count;
    for (0..1 + varyings) |i| m.vertex_code[i] = .{
        .op = .mov,
        .dst = .{ .file = .output, .index = @intCast(if (i == 0) gpu.Slot.position else gpu.Slot.varying + i - 1) },
        .src = .{ .{ .file = .input, .index = @intCast(i) }, none, none },
    };
    m.vertex_code[1 + varyings] = .{ .op = .end };
    m.vertex = .{ .code = &m.vertex_code, .count = 2 + varyings, .inputs = 1 + varyings, .outputs = varyings };
    m.fragment = .{
        .code = &m.code,
        .count = m.count,
        .temps = temp_count,
        .inputs = varyings,
        .outputs = 1,
        .constants = constant_count,
        .immediate_count = immediates.len,
        .immediates = &immediates,
        .samplers = m.samplers,
        .uses = @as(u32, if (by_distance) 4 else 0) | m.kills,
    };
}
