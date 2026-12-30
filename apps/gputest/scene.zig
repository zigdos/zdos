// Many small draws with their own constants, as in games: depth hides
// a layer, a second pass adds at equal depth
const std = @import("std");
const gpu = @import("drv").gpu;
const report = @import("report.zig");
const print = report.print;

const small = @hasDecl(report, "small"); // slow
const width = if (small) 256 else 1920;
const height = if (small) 192 else 1200;
const tile = if (small) 32 else 48;
const across = width / tile;
const down = height / tile;
const count = if (small) 2 else 60; // frames

const Vertex = extern struct { p: [4]f32 };
var quads: [3][across * down][6]Vertex = undefined; // by layer
var pixels: [width * height]u32 = undefined;

const from: gpu.Src = .{ .file = .input };
const vertex_code = [_]gpu.Ins{ .{ .op = .mov, .dst = .{ .file = .output }, .src = .{ from, .{}, .{} } }, .{ .op = .end } };
const one_color = [_]gpu.Ins{ .{ .op = .mov, .dst = .{ .file = .output }, .src = .{ .{ .file = .constant }, .{}, .{} } }, .{ .op = .end } };
// The color for the front, or the one for the back:
const two_colors = [_]gpu.Ins{
    .{ .op = .cmp, .dst = .{ .file = .output }, .src = .{ .{ .file = .input, .index = gpu.Slot.facing, .swizzle = 0 }, .{ .file = .constant }, .{ .file = .constant, .index = 1 } } },
    .{ .op = .end },
};

const depths = [3][2]f32{ .{ 0.85, 0.9 }, .{ 0.2, 0.4 }, .{ 0.6, 0.7 } };

fn build() void {
    for (&quads, depths) |*layer, z| for (layer, 0..) |*q, n| {
        const x0: f32 = @floatFromInt(n % across * tile);
        const y0: f32 = @floatFromInt(n / across * tile);
        for (q, [_][2]f32{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, 1 }, .{ 0, 0 }, .{ 1, 1 }, .{ 0, 1 } }) |*v, k| {
            v.p = .{ (x0 + k[0] * tile) * 2 / width - 1, 1 - (y0 + k[1] * tile) * 2 / height, z[0] + (z[1] - z[0]) * (k[0] + k[1]) / 2, 1 };
        }
    };
}

fn level(v: usize) f32 {
    return @as(f32, @floatFromInt(v)) / 255;
}

fn base(n: usize, frame: usize) [3]usize {
    return .{ (n * 7 + frame * 3) % 100 + 20, (n * 13 + frame) % 100 + 20, (n * 5 + frame * 11) % 100 + 20 };
}

fn colorOf(pass: usize, n: usize, frame: usize) [4]f32 {
    const c = base(n, frame);
    return switch (pass) {
        1 => .{ level(c[0]), level(c[1]), level(c[2]), 1 },
        3 => .{ level(100), level(50), level(n % 2 * 100), 0 },
        else => .{ 1, level(pass * 100), 1, 1 },
    };
}

fn wanted(n: usize, frame: usize) u32 {
    const c = base(n, frame);
    return @intCast((c[0] + 100) << 16 | (c[1] + 50) << 8 | (c[2] + n % 2 * 100));
}

fn near(a: u32, b: u32) bool {
    inline for (.{ 0, 8, 16 }) |s| {
        const x = a >> s & 255;
        const y = b >> s & 255;
        if (@max(x, y) - @min(x, y) > 2) return false;
    }
    return true;
}

fn draw(g: *const gpu.Gpu, programs: [2]u32, target: u32, depth: u32, frame: usize) bool {
    const F = gpu.DrawFlag;
    const clear: gpu.Clear = .{
        .flags = 7,
        .targets = .{ .{ .texture = target }, .{}, .{}, .{} },
        .depth = .{ .texture = depth },
        .area = .{ .w = width, .h = height },
        .color = .{ 0, 0, 0, 1 },
    };
    var ok = g.clear(g.ctx, &clear);
    for (0..4) |pass| for (0..across * down) |i| {
        const n = (i * 37 + frame) % (across * down);
        const color = colorOf(pass, n, frame);
        const constants = [2][4]f32{ color, color };
        var d: gpu.Draw = .{
            .targets = clear.targets,
            .depth = clear.depth,
            .scale = .{ width / 2, -height / 2, 1 },
            .offset = .{ width / 2, height / 2, 0 },
            .scissor = clear.area,
            .flags = F.zero_to_one | F.depth_test,
            .depth_func = .less_equal,
            .vertices = std.mem.asBytes(&quads[if (pass == 3) 1 else pass][n]).ptr,
            .vertices_len = 6 * @sizeOf(Vertex),
            .count = 6,
            .attribute_count = 1,
            .program = programs[(n + pass) % 2],
            .fragment_constants = &constants,
            .fragment_constant_count = 2,
        };
        d.attributes[0] = .{ .stride = @sizeOf(Vertex) };
        if (pass == 3) {
            d.flags |= F.blend;
            d.depth_func = .equal;
            d.blend_src = .one;
            d.blend_dst = .one;
        } else d.flags |= F.depth_write;
        ok = g.draw(g.ctx, &d) and ok;
    };
    return ok;
}

pub fn run(g: *const gpu.Gpu, client: u32, failed: *u32) void {
    build();
    const whole: gpu.Box = .{ .w = width, .h = height };
    var info: gpu.TextureInfo = .{ .format = .bgra8, .width = width, .height = height, .target = 1 };
    const target = g.texture(g.ctx, client, &info);
    info.format = .d24s8;
    const depth = g.texture(g.ctx, client, &info);
    const vs: gpu.Shader = .{ .code = &vertex_code, .count = 2, .inputs = 1 };
    var programs = [2]u32{
        g.program(g.ctx, client, &vs, &.{ .code = &one_color, .count = 2, .outputs = 1, .constants = 1 }),
        g.program(g.ctx, client, &vs, &.{ .code = &two_colors, .count = 2, .outputs = 1, .constants = 2, .uses = 8 }),
    };
    if (programs[1] == 0) programs[1] = programs[0]; // no facing
    var ok = true;
    var whole_tiles: u32 = 0; // a draw went wrong
    var parts: u32 = 0; // memory of the picture or its depth did
    var bad: u64 = 0;
    for (0..count) |frame| {
        ok = draw(g, programs, target, depth, frame) and ok;
        ok = g.texture_read(g.ctx, target, &whole, @ptrCast(&pixels), width * 4) and ok;
        for (0..across * down) |n| {
            var wrong: u32 = 0;
            for (0..tile) |y| for (0..tile) |x| {
                const p = pixels[(n / across * tile + y) * width + n % across * tile + x];
                if (near(p, wanted(n, frame))) continue;
                if (whole_tiles + parts < 6 and wrong == 0) print("  frame {d}, tile {d}: ({d}, {d}) is {x:0>8}, not {x:0>6}\n", .{ frame, n, x, y, p, wanted(n, frame) });
                wrong += 1;
            };
            bad += wrong;
            if (wrong == tile * tile) whole_tiles += 1 else if (wrong > 0) parts += 1;
        }
    }
    const good = ok and bad == 0;
    print("{s} a scene of small draws\n", .{if (good) "ok  " else "FAIL"});
    if (good) return;
    failed.* += 1;
    print("  {d} whole tiles, {d} in part, {d} pixels, of {d} frames{s}\n", .{ whole_tiles, parts, bad, count, if (ok) "" else "; calls failed" });
}
