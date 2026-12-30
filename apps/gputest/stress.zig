// What only shows after many draws, or between two of them
const std = @import("std");
const gpu = @import("drv").gpu;
const frames = @import("frames.zig");
const scene = @import("scene.zig");
const rooms = @import("rooms.zig");
const print = @import("report.zig").print;

const size = 64;
const Texels = [size * size]u32;
const Vertex = extern struct { p: [4]f32, c: [4]f32 = .{ 1, 1, 1, 1 }, s: [4]f32 = .{ 0, 0, 0, 1 }, t: [4]f32 = .{ 0, 0, 0, 1 } };
const white = [4]f32{ 1, 1, 1, 1 };

var g: *const gpu.Gpu = undefined;
var client: u32 = 0;
var target: u32 = 0;
var depth: u32 = 0;
var pixels: Texels = undefined;
var wanted: Texels = undefined;
var failed: u32 = 0;

// Corners in pixels
fn quad(x0: f32, y0: f32, x1: f32, y1: f32, c: [4]f32) [6]Vertex {
    var v: [6]Vertex = undefined;
    for (&v, [_][2]f32{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, 1 }, .{ 0, 0 }, .{ 1, 1 }, .{ 0, 1 } }) |*o, k| {
        const x = x0 + (x1 - x0) * k[0];
        const y = y0 + (y1 - y0) * k[1];
        o.* = .{ .p = .{ x / 32 - 1, 1 - y / 32, 0, 1 }, .c = c, .t = .{ k[0], k[1], 0, 1 } };
    }
    return v;
}

fn base(v: []const Vertex, to: u32) gpu.Draw {
    var d: gpu.Draw = .{
        .targets = .{ .{ .texture = to }, .{}, .{}, .{} },
        .scale = .{ size / 2, -size / 2, 0.5 },
        .offset = .{ size / 2, size / 2, 0.5 },
        .scissor = .{ .w = size, .h = size },
        .vertices = std.mem.sliceAsBytes(v).ptr,
        .vertices_len = v.len * @sizeOf(Vertex),
        .count = 6,
        .attribute_count = 4,
        .fixed = &plain,
    };
    for (0..4) |i| d.attributes[i] = .{ .at = @intCast(i * 16), .stride = @sizeOf(Vertex) };
    return d;
}

const plain: gpu.Fixed = .{ .coord_count = 1 };
const textured: gpu.Fixed = blk: {
    var f: gpu.Fixed = .{ .coord_count = 1, .stage_count = 1 };
    f.stages[0].color = .{ .op = .arg1 };
    f.stages[0].alpha = .{ .op = .arg1 };
    break :blk f;
};

fn texture(info: gpu.TextureInfo) u32 {
    return g.texture(g.ctx, client, &info);
}

fn fill(to: u32, c: [4]f32) void {
    _ = g.clear(g.ctx, &.{ .flags = 1, .targets = .{ .{ .texture = to }, .{}, .{}, .{} }, .area = .{ .w = size, .h = size }, .color = c });
}

fn check(name: []const u8, ok: bool) void {
    var wrong: u32 = 0;
    if (!ok or !g.texture_read(g.ctx, target, &.{ .w = size, .h = size }, @ptrCast(&pixels), size * 4)) wrong = size * size;
    for (pixels, wanted) |a, b| {
        const x: [4]u8 = @bitCast(a);
        const y: [4]u8 = @bitCast(b);
        for (x[0..3], y[0..3]) |m, n| if (@max(m, n) - @min(m, n) > 2) {
            wrong += 1;
            break;
        };
    }
    print("{s} {s}\n", .{ if (wrong == 0) "ok  " else "FAIL", name });
    if (wrong != 0) {
        print("  {d} pixels differ\n", .{wrong});
        failed += 1;
    }
}

fn color(n: usize) [4]f32 {
    return .{ @as(f32, @floatFromInt(n % 64 * 4)) / 255, @as(f32, @floatFromInt(n / 64 * 4)) / 255, @as(f32, @floatFromInt(n % 7 * 30)) / 255, 1 };
}

fn number(n: usize) u32 {
    return @intCast(0xFF000000 | n % 64 * 4 << 16 | n / 64 * 4 << 8 | n % 7 * 30);
}

fn cell(n: usize, len: usize, c: [4]f32) [6]Vertex {
    const x: f32 = @floatFromInt(n % (size / len) * len);
    const y: f32 = @floatFromInt(n / (size / len) * len);
    const l: f32 = @floatFromInt(len);
    return quad(x, y, x + l, y + l, c);
}

fn want(len: usize) void {
    for (&wanted, 0..) |*w, i| w.* = number(i / size / len * (size / len) + i % size / len);
}

pub fn run(card: *const gpu.Gpu) u32 {
    g = card;
    failed = 0;
    client = g.open(g.ctx);
    if (client == 0) return 0;
    defer g.close(g.ctx, client);
    target = texture(.{ .format = .bgra8, .width = size, .height = size, .target = 1 });
    depth = texture(.{ .format = .d24s8, .width = size, .height = size, .target = 1 });
    vertices();
    buffers();
    constants();
    back();
    levels("six levels", 32, 32, 6);
    if (g.features & gpu.Feature.any_size != 0) levels("levels of an odd size", 29, 21, 5);
    stencil();
    if (g.features & gpu.Feature.programs != 0) {
        frames.run(g, client, &failed);
        scene.run(g, client, &failed);
    }
    rooms.run(g, client, &failed);
    return failed;
}

var many: [1 << 14]Vertex = undefined;

fn vertices() void {
    var ok = true;
    want(2);
    fill(target, .{ 0, 0, 0, 1 });
    for (0..1024) |n| {
        many[0..6].* = cell(n, 2, color(n));
        many[many.len - 6 ..][0..6].* = many[0..6].*;
        var d = base(&many, target);
        // From the end of what is copied:
        d.first = many.len - 6;
        ok = g.draw(g.ctx, &d) and ok;
    }
    check("many vertices", ok);
}

fn buffers() void {
    var ok = true;
    want(2);
    fill(target, .{ 0, 0, 0, 1 });
    const b = g.buffer(g.ctx, client, 6 * @sizeOf(Vertex));
    for (0..1024) |n| {
        const v = cell(n, 2, color(n));
        ok = g.buffer_write(g.ctx, b, 0, @ptrCast(&v), @sizeOf(@TypeOf(v)), false) and ok;
        var d = base(&v, target);
        d.vertices_len = 0;
        for (d.attributes[0..4]) |*a| a.buffer = b;
        ok = g.draw(g.ctx, &d) and ok;
    }
    g.buffer_free(g.ctx, b);
    check("a buffer written between draws", ok);
}

fn constants() void {
    if (g.features & gpu.Feature.programs == 0) return;
    const pass = [_]gpu.Ins{
        .{ .op = .mov, .dst = .{ .file = .output }, .src = .{ .{ .file = .input }, .{}, .{} } },
        .{ .op = .end },
    };
    const pick = [_]gpu.Ins{
        .{ .op = .mov, .dst = .{ .file = .temp }, .src = .{ .{ .file = .constant }, .{}, .{} } },
        .{ .op = .mov, .dst = .{ .file = .output }, .src = .{ .{ .file = .constant, .index = 1, .relative = 1 }, .{}, .{} } },
        .{ .op = .end },
    };
    const vs: gpu.Shader = .{ .code = &pass, .count = 2, .inputs = 1, .outputs = 1 };
    const p = g.program(g.ctx, client, &vs, &.{ .code = &pick, .count = 3, .temps = 1, .outputs = 1, .constants = 224, .uses = 32 });
    if (p == 0) return;
    var c: [224][4]f32 = @splat(.{ 1, 0, 1, 0 });
    var ok = true;
    want(1);
    fill(target, .{ 0, 0, 0, 1 });
    for (0..size * size) |n| {
        const v = cell(n, 1, white);
        const at = n % 200;
        c[0] = @splat(@floatFromInt(at));
        c[at + 1] = color(n);
        var d = base(&v, target);
        d.program = p;
        d.fragment_constants = &c;
        d.fragment_constant_count = c.len;
        ok = g.draw(g.ctx, &d) and ok;
        c[at + 1] = .{ 1, 0, 1, 0 };
    }
    check("many constants", ok);
}

// Drawn, read, drawn again, without a wait
fn back() void {
    const x = texture(.{ .format = .bgra8, .width = size, .height = size, .target = 1 });
    var ok = true;
    want(8);
    fill(target, .{ 0, 0, 0, 1 });
    for (0..64) |n| {
        const all = quad(0, 0, size, size, color(n));
        ok = g.draw(g.ctx, &base(&all, x)) and ok;
        const v = cell(n, 8, white);
        var d = base(&v, target);
        d.fixed = &textured;
        d.textures[0] = .{ .texture = x };
        ok = g.draw(g.ctx, &d) and ok;
    }
    check("a texture drawn between its uses", ok);
}

fn levels(name: []const u8, wide: usize, high: usize, count: u32) void {
    const x = texture(.{ .format = .bgra8, .width = @intCast(wide), .height = @intCast(high), .levels = count });
    var ok = true;
    var texels: [32 * 32]u32 = undefined;
    for (0..count) |l| {
        const w = @max(wide >> @intCast(l), 1);
        const h = @max(high >> @intCast(l), 1);
        for (texels[0 .. w * h], 0..) |*t, i| t.* = @intCast(0xFF000000 | (l + 1) * 40 << 16 | i % w * 8 << 8 | i / w * 8);
        ok = g.texture_write(g.ctx, x, &.{ .level = @intCast(l), .w = @intCast(w), .h = @intCast(h) }, @ptrCast(&texels), w * 4) and ok;
    }
    // Each level in full size, one after another:
    for (0..count) |l| {
        const w = @max(wide >> @intCast(l), 1);
        const h = @max(high >> @intCast(l), 1);
        @memset(&wanted, 0xFF000000);
        fill(target, .{ 0, 0, 0, 1 });
        for (0..w * h) |i| wanted[i / w * size + i % w] = @intCast(0xFF000000 | (l + 1) * 40 << 16 | i % w * 8 << 8 | i / w * 8);
        const v = quad(0, 0, @floatFromInt(w), @floatFromInt(h), white);
        var d = base(&v, target);
        d.fixed = &textured;
        d.textures[0] = .{ .texture = x, .sampler = .{ .mip = .nearest, .min_lod = @floatFromInt(l), .max_lod = @floatFromInt(l) } };
        ok = g.draw(g.ctx, &d) and ok;
        check(name, ok);
    }
}

fn stencil() void {
    var texels: Texels = undefined;
    for (&texels, 0..) |*t, i| {
        const s = (i % size * 5 ^ i / size * 3) & 0xFF;
        t.* = @intCast(s << 24 | 0xFFFFFF);
        wanted[i] = if (s & 0x15 == 0x15) 0xFFFFFFFF else 0xFF000000;
    }
    fill(target, .{ 0, 0, 0, 1 });
    var ok = g.texture_write(g.ctx, depth, &.{ .w = size, .h = size }, @ptrCast(&texels), size * 4);
    const v = quad(0, 0, size, size, white);
    var d = base(&v, target);
    d.depth = .{ .texture = depth };
    d.flags = gpu.DrawFlag.stencil;
    d.front = .{ .func = .equal, .ref = 0x15, .mask = 0x15 };
    d.back = d.front;
    ok = g.draw(g.ctx, &d) and ok;
    check("a stencil written by the CPU", ok);
}
