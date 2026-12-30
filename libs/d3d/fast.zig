// FAST TRIANGLES: 32-bit targets, one texture or none times the
// vertex colors, specular, linear fog, and the common blends, in
// integer colors with two channels a word. raster.zig does the
// rest, with the same picture but for rounding.
const std = @import("std");
const t = @import("types.zig");
const tx = @import("texture.zig");
const raster = @import("raster.zig");
const N = tx.N;
const F = tx.F;
const I = tx.I;
const U = tx.U;
const B = tx.B;
const splat = tx.splat;
const H = @Vector(N * 2, u16);

// Loop variant, chosen once a state; each is compiled separately
pub const Kind = packed struct {
    texture: enum(u2) { none, point, linear } = .none,
    wrap: bool = true, // both ways, sizes powers of two
    depth: enum(u2) { none, d16, d24 } = .none,
    blend: enum(u2) { none, screen, alpha } = .none,
};

// Variant for a state (null: raster.zig draws it)
pub fn kindOf(s: *const raster.State) ?Kind {
    const g = s.target orelse return null;
    if (g.f != .x8r8g8b8 and g.f != .a8r8g8b8) return null;
    if (s.stencil != null or s.alpha_test != null or s.stage_count > 1 or s.color_mask != 15) return null;
    var k: Kind = .{};
    if (s.depth) |d| if (s.z_test) {
        if (s.z_func != t.CMP.less_equal) return null;
        k.depth = switch (d.f) {
            .d16 => .d16,
            .d24x8 => .d24,
            else => return null,
        };
    };
    if (s.stage_count == 1) {
        const q = &s.stages[0];
        if (q.projected != 0 or q.coord != 0 or q.color.shift | q.alpha.shift != 0) return null;
        if (q.sampler) |*m| {
            const T = t.TA;
            if (q.color.op != t.TOP.modulate or m.tex.cube or m.tex.volume or m.tex.levels == 0) return null;
            const one = q.color.arg1 == T.texture and (q.color.arg2 == T.current or q.color.arg2 == T.diffuse);
            if (!one or q.alpha.op > t.TOP.modulate) return null;
            if (m.mip == .linear or m.mag_linear != m.min_linear) return null;
            k.texture = if (m.mag_linear) .linear else .point;
            const l = &m.tex.faces[0][0];
            k.wrap = m.address[0] == t.ADDRESS.wrap and m.address[1] == t.ADDRESS.wrap and @popCount(l.w) == 1 and @popCount(l.h) == 1;
            for (m.address) |x| if (x != t.ADDRESS.wrap and x != t.ADDRESS.clamp) return null;
        } else if (q.color.op != t.TOP.select_arg1 or q.color.arg1 != t.TA.current) return null;
    }
    if (s.blend) |b| {
        const X = t.BLEND;
        if (b.op != .add) return null;
        k.blend = if (b.src == X.one and b.dst == X.inv_src_color) .screen else if (b.src == X.src_alpha and b.dst == X.inv_src_alpha and s.stage_count == 1 and s.stages[0].sampler != null and s.stages[0].alpha.op == t.TOP.select_arg1 and s.stages[0].alpha.arg1 == t.TA.texture) .alpha else return null;
    }
    if (s.fog) |f| {
        if (f.mode != t.FOG.linear and f.mode != t.FOG.none) return null;
    }
    return k;
}

pub const Fill = *const fn (p: *const raster.Prim, box: raster.Rect) void;

// Comptime-specialized loop for a variant
pub fn fillOf(k: Kind) Fill {
    @setEvalBranchQuota(20000);
    inline for (.{ .none, .point, .linear }) |texture| if (k.texture == texture) {
        inline for (if (texture == .none) .{true} else .{ true, false }) |wrap| if (texture == .none or k.wrap == wrap) {
            inline for (.{ .none, .d16, .d24 }) |depth| if (k.depth == depth) {
                inline for (if (texture == .none) .{ .none, .screen } else .{ .none, .screen, .alpha }) |blend| if (k.blend == blend) {
                    const A = struct {
                        fn fill(p: *const raster.Prim, box: raster.Rect) void {
                            loop(.{ .texture = texture, .wrap = wrap, .depth = depth, .blend = blend }, p, box);
                        }
                    };
                    return A.fill;
                };
            };
        };
    };
    unreachable;
}

inline fn floats(v: I) F {
    return @floatFromInt(v);
}

inline fn floor(v: F) I {
    const i: I = @intFromFloat(v);
    return i - @as(I, @intFromBool(floats(i) > v));
}

const low: U = @splat(0x00FF00FF);

// Both 16-bit lanes times a per-pixel 0 to 256 (not shifted back)
inline fn scaled(c: U, by: U) U {
    const twice = by | by << @splat(16);
    const r: H = @as(H, @bitCast(c)) *% @as(H, @bitCast(twice));
    return @bitCast(r);
}

// a to b by f/256, all four channels
inline fn lerp(a: U, b: U, f: U) U {
    const g = @as(U, @splat(256)) - f;
    const rb = (scaled(a & low, g) +% scaled(b & low, f)) >> @splat(8) & low;
    const ag = (scaled(a >> @splat(8) & low, g) +% scaled(b >> @splat(8) & low, f)) & ~low;
    return rb | ag;
}

inline fn saturated(a: U, b: U) U {
    const x: @Vector(N * 4, u8) = @bitCast(a);
    const y: @Vector(N * 4, u8) = @bitCast(b);
    return @bitCast(x +| y);
}

inline fn byte(v: F) U {
    const i: I = @min(@max(@as(I, @intFromFloat(v)), @as(I, @splat(0))), @as(I, @splat(255)));
    return @bitCast(i);
}

const Row = struct { at: f32, dx: f32 };

inline fn row(p: raster.Flat, dy: f32) Row {
    return .{ .at = p.at + p.dy * dy, .dx = p.dx };
}

inline fn along(r: Row, dx: F) F {
    return splat(r.at) + splat(r.dx) * dx;
}

fn loop(comptime k: Kind, p: *const raster.Prim, box: raster.Rect) void {
    const s = p.state;
    const g = s.target.?;
    const steps: I = .{ 0, 1, 2, 3, 4, 5, 6, 7 };
    const steps_f: F = .{ 0, 1, 2, 3, 4, 5, 6, 7 };
    // EDGES, as in raster.zig
    const x0 = box.x0 & ~@as(i32, N - 1);
    var e: [3]i32 = undefined;
    var ax: [3]I = undefined;
    const most = 1 << 30;
    for (0..3) |i| {
        e[i] = @intCast(std.math.clamp(@as(i64, p.a[i]) * x0 + @as(i64, p.b[i]) * box.y0 + p.c[i], -most, most));
        ax[i] = @as(I, @splat(p.a[i])) *% steps;
    }
    const zero: I = @splat(0);
    const lo: I = @splat(box.x0);
    const hi: I = @splat(box.x1);

    const specular = s.specular;
    const fog = s.fog;
    const fog_color: U = if (fog) |f| @splat(colorOf(f.color)) else undefined;
    const fog_k: f32 = if (fog) |f| (if (f.end == f.start) 1 else 256 / (f.end - f.start)) else 0;
    const z_top: f32 = if (k.depth == .d16) 65535 else 16777215;
    const z_round: f32 = if (k.depth == .d16) 0.5 else 0;
    const sm: ?*const tx.Sampler = if (k.texture != .none) &s.stages[0].sampler.? else null;
    const key = if (sm) |m| s.color_key and m.tex.keyed else false;

    var y = box.y0;
    while (y <= box.y1) : (y += 1) {
        var r = e;
        for (0..3) |i| e[i] +%= p.b[i];
        const dy = @as(f32, @floatFromInt(y)) - p.oy;
        const px = @as([*]align(1) u32, @ptrCast(g.mem + @as(usize, @intCast(y)) * g.pitch));
        const z_row = row(p.z, dy);
        const w_row = row(p.rhw, dy);
        const diffuse = &p.v[0];
        const d_at = diffuse.at + diffuse.dy * @as(t.V4, @splat(dy));
        var seen = false;
        var x = x0;
        while (x <= box.x1) : (x += N) {
            const xs = @as(I, @splat(x)) + steps;
            var in: I = (@as(I, @splat(r[0])) +% ax[0]) | (@as(I, @splat(r[1])) +% ax[1]) | (@as(I, @splat(r[2])) +% ax[2]);
            for (0..3) |i| r[i] +%= p.a[i] *% N;
            in |= (xs - lo) | (hi - xs);
            var mask = in >= zero;
            if (!@reduce(.Or, mask)) {
                if (seen) break;
                continue;
            }
            seen = true;
            const room: usize = @intCast(@min(N, g.w - x));
            const dx = splat(@as(f32, @floatFromInt(x)) - p.ox) + steps_f;

            // DEPTH
            const zf = along(z_row, dx) - splat(s.z_bias);
            var z_new: U = undefined;
            var z_old: U = undefined;
            if (k.depth != .none) {
                z_new = @bitCast(@as(I, @intFromFloat(@min(@max(zf, splat(0)), splat(1)) * splat(z_top) + splat(z_round))));
                const d = s.depth.?;
                const at = d.mem + @as(usize, @intCast(y)) * d.pitch + @as(usize, @intCast(x)) * (if (k.depth == .d16) 2 else 4);
                z_old = if (k.depth == .d16) load(u16, at, room) else load(u32, at, room) & @as(U, @splat(0xFFFFFF));
                mask = @select(bool, z_new <= z_old, mask, @as(B, @splat(false)));
                if (!@reduce(.Or, mask)) continue;
            }

            // COLOR
            const w: F = if (p.flat_w) splat(1) else splat(1) / along(w_row, dx);
            const f255 = splat(255);
            var red = (splat(d_at[0]) + splat(diffuse.dx[0]) * dx) * w;
            var green = (splat(d_at[1]) + splat(diffuse.dx[1]) * dx) * w;
            var blue = (splat(d_at[2]) + splat(diffuse.dx[2]) * dx) * w;
            var c: U = undefined;
            if (k.texture == .none) {
                red = red * f255 + splat(0.5);
                green = green * f255 + splat(0.5);
                blue = blue * f255 + splat(0.5);
                c = byte(red) << @splat(16) | byte(green) << @splat(8) | byte(blue);
            } else {
                const m = sm.?;
                const q = &p.v[2];
                const u = (splat(q.at[0] + q.dy[0] * dy) + splat(q.dx[0]) * dx) * w;
                const v = (splat(q.at[1] + q.dy[1] * dy) + splat(q.dx[1]) * dx) * w;
                const texels = fetch(k, p, m, u, v, dx, dy);
                if (key or k.blend == .alpha) {
                    if (key) mask = @select(bool, texels >= @as(U, @splat(0x80000000)), mask, @as(B, @splat(false)));
                    if (!@reduce(.Or, mask)) continue;
                }
                const scale = splat(256);
                const mr = level(red * scale);
                const mg = level(green * scale);
                const mb = level(blue * scale);
                // red and blue by their own factors in one multiply:
                const rb: H = @as(H, @bitCast(texels & low)) *% @as(H, @bitCast(mr << @splat(16) | mb));
                const gr = scaled(texels >> @splat(8) & @as(U, @splat(0xFF)), mg);
                c = (@as(U, @bitCast(rb)) >> @splat(8) & low) | (gr & @as(U, @splat(0xFF00)));
                if (k.blend == .alpha) c |= texels & @as(U, @splat(0xFF000000));
            }
            if (specular) {
                const q = &p.v[1];
                const a = q.at + q.dy * @as(t.V4, @splat(dy));
                const shine = byte((splat(a[0]) + splat(q.dx[0]) * dx) * w * f255) << @splat(16) | byte((splat(a[1]) + splat(q.dx[1]) * dx) * w * f255) << @splat(8) | byte((splat(a[2]) + splat(q.dx[2]) * dx) * w * f255);
                c = saturated(c, shine);
            }
            if (fog) |f| {
                const amount = if (f.mode == t.FOG.none) blk: {
                    const q = &p.v[1];
                    break :blk (splat(q.at[3] + q.dy[3] * dy) + splat(q.dx[3]) * dx) * w * splat(256);
                } else (splat(f.end) - (if (!f.w_based or !p.byW()) along(z_row, dx) else if (p.flat_w) splat(1 / p.rhw.at) else w)) * splat(fog_k);
                const a = c & @as(U, @splat(0xFF000000));
                c = lerp(fog_color, c & @as(U, @splat(0xFFFFFF)), level(amount)) & @as(U, @splat(0xFFFFFF)) | a;
            }

            // INTO MEMORY
            const to = px + @as(usize, @intCast(x));
            if (k.blend != .none) {
                const old = load(u32, @ptrCast(to), room);
                if (k.blend == .screen) {
                    // new + old * (255 - new) / 255:
                    const inv = ~c & @as(U, @splat(0xFFFFFF));
                    const part = times(old & @as(U, @splat(0xFFFFFF)), inv);
                    c = saturated(c, part);
                } else {
                    const a = c >> @splat(24);
                    c = lerp(old, c, a + (a >> @splat(7)));
                }
            }
            store(u32, @ptrCast(to), room, c, mask);
            if (k.depth != .none and s.z_write) {
                const d = s.depth.?;
                const at = d.mem + @as(usize, @intCast(y)) * d.pitch + @as(usize, @intCast(x)) * (if (k.depth == .d16) 2 else 4);
                if (k.depth == .d16) store(u16, at, room, z_new, mask) else store(u32, at, room, z_new, mask);
            }
        }
    }
}

inline fn level(v: F) U {
    const i: I = @min(@max(@as(I, @intFromFloat(v + splat(0.5))), @as(I, @splat(0))), @as(I, @splat(256)));
    return @bitCast(i);
}

// a * b / 255 per channel
inline fn times(a: U, b: U) U {
    const rb: H = @as(H, @bitCast(a & low)) *% @as(H, @bitCast(b & low));
    const g: H = @as(H, @bitCast(a >> @splat(8) & low)) *% @as(H, @bitCast(b >> @splat(8) & low));
    const half: H = @splat(128);
    const x: U = @bitCast(rb +% half);
    const y: U = @bitCast(g +% half);
    return (@as(U, @bitCast(@as(H, @bitCast(x)) +% (@as(H, @bitCast(x)) >> @splat(8)))) >> @splat(8) & low) | (@as(U, @bitCast(@as(H, @bitCast(y)) +% (@as(H, @bitCast(y)) >> @splat(8)))) & ~low);
}

fn colorOf(c: t.V4) u32 {
    var v: u32 = 0;
    for (0..3) |i| v = v << 8 | @as(u32, @intFromFloat(std.math.clamp(c[i], 0, 1) * 255 + 0.5));
    return v;
}

// Eight texels, point or bilinear
inline fn fetch(comptime k: Kind, p: *const raster.Prim, m: *const tx.Sampler, u: F, v: F, dx: F, dy: f32) U {
    const l = &m.tex.faces[0][pick(p, m, dx[3], dy)];
    const texels = l.texels.ptr;
    const w: I = @splat(l.w);
    const one: I = @splat(1);
    // clamp before an f32 loses the fraction:
    const far = splat(1 << 22);
    const fu = @min(@max(u * floats(w), -far), far);
    const fv = @min(@max(v * splat(@floatFromInt(l.h)), -far), far);
    if (k.texture == .point) {
        const i = wrapped(k, floor(fv), l.h, m.address[1]) * w + wrapped(k, floor(fu), l.w, m.address[0]);
        return gather(texels, i);
    }
    const x = floor(fu * splat(256) - splat(128));
    const y = floor(fv * splat(256) - splat(128));
    const xi = x >> @splat(8);
    const yi = y >> @splat(8);
    const x0 = wrapped(k, xi, l.w, m.address[0]);
    const x1 = wrapped(k, xi +% one, l.w, m.address[0]);
    const y0 = wrapped(k, yi, l.h, m.address[1]) * w;
    const y1 = wrapped(k, yi +% one, l.h, m.address[1]) * w;
    const ff: U = @splat(0xFF);
    const ax = @as(U, @bitCast(x)) & ff;
    const ay = @as(U, @bitCast(y)) & ff;
    return lerp(lerp(gather(texels, y0 + x0), gather(texels, y0 + x1), ax), lerp(gather(texels, y1 + x0), gather(texels, y1 + x1), ax), ay);
}

inline fn wrapped(comptime k: Kind, i: I, n: i32, mode: u32) I {
    if (k.wrap) return i & @as(I, @splat(n - 1));
    if (mode == t.ADDRESS.clamp) return @min(@max(i, @as(I, @splat(0))), @as(I, @splat(n - 1)));
    if (@popCount(n) == 1) return i & @as(I, @splat(n - 1));
    return @mod(i, @as(I, @splat(n)));
}

inline fn gather(texels: [*]const u32, i: I) U {
    const at: [N]i32 = i;
    var o: [N]u32 = undefined;
    inline for (0..N) |j| o[j] = texels[@intCast(at[j])];
    return o;
}

// Mipmap level from the texel footprint of a pixel
inline fn pick(p: *const raster.Prim, m: *const tx.Sampler, x: f32, dy: f32) usize {
    const top = m.tex.levels - 1;
    const base = @min(m.max_level, top);
    if (m.mip == .none or top == 0) return base;
    const q = &p.v[2];
    const l = &m.tex.faces[0][0];
    var ax = q.dx;
    var ay = q.dy;
    if (!p.flat_w) {
        const w = 1 / (p.rhw.at + p.rhw.dx * x + p.rhw.dy * dy);
        const c = (q.at + q.dx * @as(t.V4, @splat(x)) + q.dy * @as(t.V4, @splat(dy))) * @as(t.V4, @splat(w));
        ax = (ax - c * @as(t.V4, @splat(p.rhw.dx))) * @as(t.V4, @splat(w));
        ay = (ay - c * @as(t.V4, @splat(p.rhw.dy))) * @as(t.V4, @splat(w));
    }
    const lw: f32 = @floatFromInt(l.w);
    const lh: f32 = @floatFromInt(l.h);
    const a = ax[0] * ax[0] * lw * lw + ax[1] * ax[1] * lh * lh;
    const b = ay[0] * ay[0] * lw * lw + ay[1] * ay[1] * lh * lh;
    const far = @max(a, b);
    // half log2, rounded, from the float exponent of 2 * far:
    if (!(far > 0) or !std.math.isFinite(far)) return base;
    const e: i32 = @as(i32, @intCast(@as(u32, @bitCast(far * 2)) >> 23 & 255)) - 127;
    const n = (e + (if (m.bias == 0) 0 else @as(i32, @intFromFloat(std.math.clamp(m.bias * 2, -60, 60))))) >> 1;
    return @intCast(std.math.clamp(n, @as(i32, @intCast(base)), @as(i32, @intCast(top))));
}

inline fn load(comptime T: type, p: [*]const u8, n: usize) U {
    if (n >= N) {
        const v: *align(1) const [N]T = @ptrCast(p);
        return @as(@Vector(N, T), v.*);
    }
    var v: [N]u32 = @splat(0);
    const q: [*]align(1) const T = @ptrCast(p);
    for (0..n) |i| v[i] = q[i];
    return v;
}

inline fn store(comptime T: type, p: [*]u8, n: usize, v: U, m: B) void {
    const narrow: @Vector(N, T) = @truncate(v);
    if (n >= N) {
        const d: *align(1) [N]T = @ptrCast(p);
        if (@reduce(.And, m)) d.* = narrow else d.* = @select(T, m, narrow, @as(@Vector(N, T), d.*));
        return;
    }
    const a: [N]T = narrow;
    const on: [N]bool = m;
    const q: [*]align(1) T = @ptrCast(p);
    for (0..n) |i| if (on[i]) {
        q[i] = a[i];
    };
}
