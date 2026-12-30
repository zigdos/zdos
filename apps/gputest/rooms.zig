// A still picture of textured and lit surfaces, as games draw rooms:
// again and again it must stay the same
const std = @import("std");
const gpu = @import("drv").gpu;
const report = @import("report.zig");
const print = report.print;

const small = @hasDecl(report, "small"); // slow
const width = if (small) 256 else 1920;
const height = if (small) 192 else 1200;
const cell = if (small) 32 else 60;
const across = width / cell;
const down = height / cell;
const layers = 3;
const count = if (small) 3 else 40; // frames

const Vertex = extern struct { p: [4]f32, c: [4]f32 = .{ 1, 1, 1, 1 }, s: [4]f32 = .{ 0, 0, 0, 1 }, t: [4]f32, l: [4]f32 };
var meshes: [layers][across * down][6]Vertex = undefined;
var pixels: [width * height]u32 = undefined;
var shots: [3][width * height]u32 = undefined;

const lit: gpu.Fixed = blk: {
    var f: gpu.Fixed = .{ .stage_count = 2, .coord_count = 2 };
    f.stages[0].color = .{ .op = .modulate, .arg2 = gpu.Arg.diffuse };
    f.stages[0].alpha = .{ .op = .arg1 };
    f.stages[1].color = .{ .op = .modulate2 };
    f.stages[1].alpha = .{ .op = .arg2 };
    f.stages[1].coord = 1;
    break :blk f;
};

fn mixed(a: usize, b: usize, c: usize) u32 {
    var x: u32 = @truncate(a *% 73856093 ^ b *% 19349663 ^ c *% 83492791);
    x ^= x >> 13;
    x *%= 0x5BD1E995;
    return x ^ x >> 15;
}

// A corner of the net: moved, and at its own distance
fn corner(layer: usize, i: usize, j: usize) struct { x: f32, y: f32, w: f32 } {
    const r = mixed(i, j, layer);
    const edge = i == 0 or j == 0 or i == across or j == down;
    const dx: f32 = if (edge) 0 else @as(f32, @floatFromInt(r % 41)) - 20;
    const dy: f32 = if (edge) 0 else @as(f32, @floatFromInt(r / 64 % 41)) - 20;
    const part = @as(f32, cell) / 60;
    return .{
        .x = @as(f32, @floatFromInt(i * cell)) + dx * part,
        .y = @as(f32, @floatFromInt(j * cell)) + dy * part,
        .w = 1 + @as(f32, @floatFromInt((i * 3 + j * 5) % 16)) / 8,
    };
}

fn build() void {
    for (&meshes, 0..) |*mesh, layer| for (mesh, 0..) |*q, n| {
        for (q, [_][2]usize{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, 1 }, .{ 0, 0 }, .{ 1, 1 }, .{ 0, 1 } }) |*v, k| {
            const i = n % across + k[0];
            const j = n / across + k[1];
            const c = corner(layer, i, j);
            const z = 0.2 + 0.3 * @as(f32, @floatFromInt(layer));
            const u: f32 = @floatFromInt(i);
            const w: f32 = @floatFromInt(j);
            v.* = .{
                .p = .{ (c.x * 2 / width - 1) * c.w, (1 - c.y * 2 / height) * c.w, z * c.w, c.w },
                .t = .{ u * 0.7, w * 0.7, 0, 1 },
                .l = .{ u / across, w / down, 0, 1 },
            };
        }
    };
}

fn texture(g: *const gpu.Gpu, client: u32, size: u32, levels: u32, seed: usize) u32 {
    const info: gpu.TextureInfo = .{ .format = .bgra8, .width = size, .height = size, .levels = levels };
    const h = g.texture(g.ctx, client, &info);
    for (0..levels) |l| {
        const s = size >> @intCast(l);
        for (pixels[0 .. s * s], 0..) |*p, i| {
            const r = mixed(i % s, i / s, seed);
            // Lights change slowly:
            p.* = 0xFF000000 | if (levels == 1) @as(u32, @intCast(80 + (i % s + i / s + seed * 40) % 128)) * 0x10101 else r & 0x7F7F7F | 0x404040;
        }
        _ = g.texture_write(g.ctx, h, &.{ .level = @intCast(l), .w = s, .h = s }, @ptrCast(&pixels), s * 4);
    }
    return h;
}

const Scene = struct { target: u32, depth: u32, walls: [8]u32, lights: [4]u32 };

fn draw(g: *const gpu.Gpu, s: *const Scene) bool {
    const F = gpu.DrawFlag;
    const clear: gpu.Clear = .{
        .flags = 7,
        .targets = .{ .{ .texture = s.target }, .{}, .{}, .{} },
        .depth = .{ .texture = s.depth },
        .area = .{ .w = width, .h = height },
        .color = .{ 0, 0, 0, 1 },
    };
    var ok = g.clear(g.ctx, &clear);
    for (0..layers * across * down) |i| {
        const n = i * 37 % (layers * across * down);
        const layer = n % layers;
        const at = n / layers;
        var d: gpu.Draw = .{
            .targets = clear.targets,
            .depth = clear.depth,
            .scale = .{ width / 2, -height / 2, 1 },
            .offset = .{ width / 2, height / 2, 0 },
            .scissor = clear.area,
            .flags = F.zero_to_one | F.depth_test | F.depth_write,
            .depth_func = .less_equal,
            .vertices = std.mem.asBytes(&meshes[layer][at]).ptr,
            .vertices_len = 6 * @sizeOf(Vertex),
            .count = 6,
            .attribute_count = 5,
            .fixed = &lit,
        };
        for (d.attributes[0..5], 0..) |*a, k| a.* = .{ .at = @intCast(k * 16), .stride = @sizeOf(Vertex) };
        d.textures[0] = .{ .texture = s.walls[mixed(at, layer, 1) % 8], .sampler = .{ .min = .linear, .mip = .linear } };
        d.textures[1] = .{ .texture = s.lights[mixed(at, layer, 2) % 4], .sampler = .{ .min = .linear, .mag = .linear, .wrap = @splat(.clamp) } };
        ok = g.draw(g.ctx, &d) and ok;
    }
    return ok;
}

fn near(a: u32, b: u32) bool {
    inline for (.{ 0, 8, 16 }) |s| {
        const x = a >> s & 255;
        const y = b >> s & 255;
        if (@max(x, y) - @min(x, y) > 2) return false;
    }
    return true;
}

pub fn run(g: *const gpu.Gpu, client: u32, failed: *u32) void {
    build();
    const whole: gpu.Box = .{ .w = width, .h = height };
    var info: gpu.TextureInfo = .{ .format = .bgra8, .width = width, .height = height, .target = 1 };
    var s: Scene = undefined;
    s.target = g.texture(g.ctx, client, &info);
    info.format = .d24s8;
    s.depth = g.texture(g.ctx, client, &info);
    for (&s.walls, 0..) |*t, i| t.* = texture(g, client, 64, 4, i);
    for (&s.lights, 0..) |*t, i| t.* = texture(g, client, 128, 1, i);
    var ok = true;
    for (&shots) |*x| {
        ok = draw(g, &s) and ok;
        ok = g.texture_read(g.ctx, s.target, &whole, @ptrCast(x), width * 4) and ok;
    }
    // What two of three agree on:
    for (&shots[0], &shots[1], &shots[2]) |*a, b, c| if (b == c) {
        a.* = b;
    };
    var bad_frames: u32 = 0;
    var bad: u64 = 0;
    var shown: u32 = 0;
    for (0..count) |frame| {
        ok = draw(g, &s) and ok;
        ok = g.texture_read(g.ctx, s.target, &whole, @ptrCast(&pixels), width * 4) and ok;
        var wrong: u32 = 0;
        for (&pixels, &shots[0], 0..) |p, q, i| if (!near(p, q)) {
            if (wrong % 64 == 0 and shown < 6) {
                shown += 1;
                print("  frame {d}: ({d}, {d}) is {x:0>8}, not {x:0>8}\n", .{ frame, i % width, i / width, p, q });
            }
            wrong += 1;
        };
        bad += wrong;
        bad_frames += @intFromBool(wrong > 0);
    }
    const good = ok and bad == 0;
    if (!good) failed.* += 1;
    print("{s} rooms\n", .{if (good) "ok  " else "FAIL"});
    if (!good) print("  {d} pixels in {d} of {d} frames{s}\n", .{ bad, bad_frames, count, if (ok) "" else "; calls failed" });
}
