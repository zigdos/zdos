// Pictures in motion as games draw them: large meshes, several
// frames ahead of the checks
const std = @import("std");
const gpu = @import("drv").gpu;
const report = @import("report.zig");
const print = report.print;

const small = @hasDecl(report, "small"); // slow
const width = if (small) 256 else 1920;
const height = if (small) 192 else 1200;
const cell = if (small) 16 else 24; // a mesh of 1 MB at most
const across = width / cell + 1;
const down = height / cell;
const ahead = if (small) 2 else 6; // frames
const background = 0xFF666666;

pub var count: usize = if (small) 4 else 120; // frames of a test

const Vertex = extern struct { p: [4]f32, c: [4]f32, s: [4]f32 = .{ 0, 0, 0, 1 }, t: [4]f32 = .{ 0, 0, 0, 1 } };
const plain: gpu.Fixed = .{ .coord_count = 1 };

var mesh: [across * down * 4]Vertex = undefined;
var indices: [across * down * 6]u16 = undefined;
var pixels: [width * height]u32 = undefined;

const Test = struct { name: []const u8, depth: bool = false, flushes: bool = false, indexed: bool = true };
const tests = [_]Test{
    .{ .name = "frames" },
    .{ .name = "frames, not indexed", .indexed = false },
    .{ .name = "frames in parts", .flushes = true },
    .{ .name = "frames with depth", .depth = true },
    .{ .name = "frames with depth in parts", .depth = true, .flushes = true },
};

fn colorOf(layer: usize, i: usize, j: usize, frame: usize) u32 {
    const n = (i * 7 + j * 13 + frame * 5) % 32 * 8;
    return @intCast(0xFF000000 | (layer * 80 + 40) << 16 | n << 8 | (i * 11 + frame * 3) % 32 * 8);
}

fn seen(layer: usize, i: usize, j: usize, frame: usize) bool {
    const k = (i + j + frame) % 3;
    return layer == 0 or (layer == 1 and k == 0) or (layer == 2 and k != 2);
}

fn wanted(t: *const Test, x: usize, y: usize, frame: usize) u32 {
    const i = (x + frame * 3 % cell) / cell;
    const j = y / cell;
    const layer: usize = switch ((i + j + frame) % 3) {
        0 => if (t.depth) 1 else 2,
        1 => 2,
        else => 0,
    };
    return colorOf(layer, i, j, frame);
}

fn part(v: u32, shift: u5) f32 {
    return @as(f32, @floatFromInt(v >> shift & 255)) / 255;
}

// The number of indices
fn build(layer: usize, frame: usize) u32 {
    const z: f32 = ([_]f32{ 0.8, 0.3, 0.6 })[layer];
    var n: u32 = 0;
    for (0..down) |j| for (0..across) |i| {
        const at = (j * across + i) * 4;
        const color = colorOf(layer, i, j, frame);
        for (mesh[at..][0..4], 0..) |*v, k| {
            const x = @as(f32, @floatFromInt((i + (k & 1)) * cell)) - @as(f32, @floatFromInt(frame * 3 % cell));
            const y: f32 = @floatFromInt((j + (k >> 1)) * cell);
            v.* = .{ .p = .{ x * 2 / width - 1, 1 - y * 2 / height, z, 1 }, .c = .{ part(color, 16), part(color, 8), part(color, 0), 1 } };
        }
        if (!seen(layer, i, j, frame)) continue;
        for ([_]usize{ 0, 1, 2, 2, 1, 3 }) |k| {
            indices[n] = @intCast(at + k);
            n += 1;
        }
    };
    return n;
}

var loose: [indices.len]Vertex = undefined;

fn draw(g: *const gpu.Gpu, t: *const Test, target: u32, depth: u32, frame: usize) bool {
    var c: gpu.Clear = .{ .flags = 1, .targets = .{ .{ .texture = target }, .{}, .{}, .{} }, .area = .{ .w = width, .h = height }, .color = .{ 0.4, 0.4, 0.4, 1 } };
    if (t.depth) {
        c.flags = 7;
        c.depth = .{ .texture = depth };
    }
    var ok = g.clear(g.ctx, &c);
    for (0..3) |layer| {
        const n = build(layer, frame);
        var d: gpu.Draw = .{
            .targets = c.targets,
            .depth = c.depth,
            .scale = .{ width / 2, -height / 2, 1 },
            .offset = .{ width / 2, height / 2, 0 },
            .scissor = c.area,
            .flags = gpu.DrawFlag.zero_to_one,
            .vertices = @ptrCast(&mesh),
            .vertices_len = @sizeOf(@TypeOf(mesh)),
            .count = n,
            .attribute_count = 4,
            .fixed = &plain,
        };
        if (t.depth) {
            d.flags |= gpu.DrawFlag.depth_test | gpu.DrawFlag.depth_write;
            d.depth_func = .less;
        }
        for (0..4) |i| d.attributes[i] = .{ .at = @intCast(i * 16), .stride = @sizeOf(Vertex) };
        if (t.indexed) {
            d.indices = @ptrCast(&indices);
            d.index_size = 2;
        } else {
            for (loose[0..n], indices[0..n]) |*v, i| v.* = mesh[i];
            var at: u32 = 0;
            while (at < n) : (at += d.count) {
                d.count = @min(n - at, 6000);
                d.vertices = @ptrCast(loose[at..]);
                d.vertices_len = d.count * @sizeOf(Vertex);
                ok = g.draw(g.ctx, &d) and ok;
            }
            continue;
        }
        ok = g.draw(g.ctx, &d) and ok;
        if (t.flushes) g.flush(g.ctx);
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
    const whole: gpu.Box = .{ .w = width, .h = height };
    var info: gpu.TextureInfo = .{ .format = .bgra8, .width = width, .height = height, .target = 1 };
    const target = g.texture(g.ctx, client, &info);
    var kept: [ahead]u32 = undefined;
    for (&kept) |*x| x.* = g.texture(g.ctx, client, &info);
    info.format = .d24s8;
    const depth = g.texture(g.ctx, client, &info);
    for (&tests) |*t| {
        var ok = true;
        var bad_frames: u32 = 0;
        // Wrong pixels: cleared ones, those of the frame before:
        var bad: [3]u64 = @splat(0);
        var first: usize = 0;
        while (first < count) : (first += ahead) {
            for (kept, first..) |x, frame| {
                ok = draw(g, t, target, depth, frame) and ok;
                ok = g.texture_copy(g.ctx, x, &whole, target, 0, 0, 0, 0) and ok;
                g.flush(g.ctx);
            }
            for (kept, first..) |x, frame| {
                ok = g.texture_read(g.ctx, x, &whole, @ptrCast(&pixels), width * 4) and ok;
                var wrong = false;
                for (&pixels, 0..) |p, i| {
                    const px = i % width;
                    const py = i / width;
                    if (near(p, wanted(t, px, py, frame))) continue;
                    wrong = true;
                    const what: usize = if (near(p, background)) 0 else if (frame > 0 and near(p, wanted(t, px, py, frame - 1))) 1 else 2;
                    bad[what] += 1;
                }
                bad_frames += @intFromBool(wrong);
            }
        }
        const good = ok and bad_frames == 0;
        print("{s} {s}\n", .{ if (good) "ok  " else "FAIL", t.name });
        if (good) continue;
        failed.* += 1;
        print("  {d} of {d} frames; pixels: {d} empty, {d} of the frame before, {d} others{s}\n", .{ bad_frames, first, bad[0], bad[1], bad[2], if (ok) "" else "; calls failed" });
    }
}
