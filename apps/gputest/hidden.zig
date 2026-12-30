// Objects behind walls, drawn between others with every kind of state:
// one that is seen leaves the number of its frame in red
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const gpu = @import("drv").gpu;
const report = @import("report.zig");
const print = report.print;

const width = 1920;
const height = 1200;
const across = 20;
const down = 12;
const cells = across * down;
const cell_w = width / across;
const cell_h = height / down;
const between = 250; // most frames between two looks

// As fast as it can, as a game at 60 frames a second, and with others
// that end its batches in the middle of a frame
const Pace = enum { fast, slow, cut };

const Vertex = extern struct { p: [4]f32, c: [4]f32, s: [4]f32 = .{ 0, 0, 0, 1 }, t: [4]f32 = .{ 0, 0, 0, 1 }, l: [4]f32 = .{ 0, 0, 0, 1 } };
const fans = [6]u16{ 0, 1, 2, 2, 1, 3 };
var pixels: []u32 = &.{};
var texels: [32 * 32]u32 = @splat(0xFFFFFFFF);

const F = gpu.DrawFlag;

fn stagesOf(comptime n: u32) gpu.Fixed {
    var f: gpu.Fixed = .{ .stage_count = n, .coord_count = 2 };
    for (f.stages[0..n], 0..) |*s, i| {
        s.color = .{ .op = .modulate, .arg2 = if (i == 0) gpu.Arg.diffuse else gpu.Arg.current };
        s.alpha = .{ .op = if (i == 0) .arg1 else .arg2 };
        s.coord = @intCast(i);
    }
    return f;
}
const kinds = [3]gpu.Fixed{ stagesOf(0), stagesOf(1), stagesOf(2) };

fn mixed(a: usize, b: usize) u32 {
    var x: u32 = @truncate(a *% 73856093 ^ b *% 19349663);
    x ^= x >> 13;
    x *%= 0x5BD1E995;
    return x ^ x >> 15;
}

const Scene = struct {
    g: *const gpu.Gpu,
    target: u32,
    depth: u32,
    shown: u32,
    textures: [2]u32,
    pace: Pace = .fast,
    first: usize = 0,
    ok: bool = true,

    // A rectangle of cells at one depth
    fn draw(s: *Scene, x: usize, y: usize, w: usize, h: usize, z: f32, color: [4]f32, kind: usize, indexed: bool, d: *gpu.Draw) void {
        var v: [6]Vertex = undefined;
        for (0..6) |i| {
            const k = if (indexed) i & 3 else fans[i];
            const px: f32 = @floatFromInt((x + (k & 1) * w) * cell_w);
            const py: f32 = @floatFromInt((y + (k >> 1) * h) * cell_h);
            v[i] = .{ .p = .{ px * 2 / width - 1, 1 - py * 2 / height, z, 1 }, .c = color };
        }
        d.targets[0].texture = s.target;
        d.depth.texture = s.depth;
        d.scale = .{ width / 2, -height / 2, d.scale[2] };
        d.offset = .{ width / 2, height / 2, 0 };
        d.flags |= F.zero_to_one;
        d.vertices = @ptrCast(&v);
        d.vertices_len = if (indexed) 4 * @sizeOf(Vertex) else @sizeOf(@TypeOf(v));
        d.count = 6;
        if (indexed) {
            d.indices = @ptrCast(&fans);
            d.index_size = 2;
        }
        d.attribute_count = 5;
        for (d.attributes[0..5], 0..) |*a, i| a.* = .{ .at = @intCast(i * 16), .stride = @sizeOf(Vertex) };
        d.fixed = &kinds[kind];
        for (d.textures[0..kind], s.textures[0..kind]) |*b, t| b.* = .{ .texture = t, .sampler = .{ .min = .linear } };
        s.ok = s.g.draw(s.g.ctx, d) and s.ok;
    }
};

const area: gpu.Rect = .{ .w = width, .h = height };

fn hiddenOne(s: *Scene, frame: usize, n: usize) void {
    const cell = (n * 77 + frame) % cells;
    const r = mixed(cell, frame);
    var d: gpu.Draw = .{ .scissor = area, .color_mask = 1, .depth_func = if (r & 1 != 0) .less else .less_equal };
    d.flags = F.depth_test;
    if (r & 2 != 0) d.flags |= F.depth_write;
    if (r & 4 != 0) d.flags |= F.blend;
    if (r & 24 == 0) {
        d.flags |= F.alpha_test;
        d.alpha_func = .greater;
        d.alpha_ref = 0.5;
    }
    if (r & 96 == 0) {
        d.offset_factor = -1;
        d.offset_units = -1;
    }
    const z = 0.6 + 0.3 * @as(f32, @floatFromInt(r >> 8 & 15)) / 15;
    const red = @as(f32, @floatFromInt(frame - s.first + 1)) / 255;
    s.draw(cell % across, cell / across, 1, 1, z, .{ red, 1, 1, 1 }, (r >> 12 & 7) % 3, r & 128 != 0, &d);
}

// What a hidden one must not take its state from
fn seenOne(s: *Scene, frame: usize, n: usize) void {
    const r = mixed(n + 1000, frame);
    var d: gpu.Draw = .{ .scissor = area, .color_mask = 6 };
    var z: f32 = 0.9;
    switch (r % 4) {
        0 => {},
        1 => {
            d.flags = F.depth_test;
            d.depth_func = .always;
        },
        2 => {
            d.flags = F.depth_test | F.depth_write;
            d.depth_func = .less_equal;
            d.scale[2] = 0.3;
        },
        else => {
            d.flags = F.blend;
            d.blend_src = .src_alpha;
            d.blend_dst = .inv_src_alpha;
            z = 0.1;
        },
    }
    s.draw(r >> 4 & 15, r >> 8 & 7, 2, 2, z, .{ 0, 0.5, 0.2, 0.5 }, (r >> 12 & 7) % 3, r & 0x10000 != 0, &d);
}

fn picture(s: *Scene, frame: usize) void {
    const g = s.g;
    s.ok = g.clear(g.ctx, &.{ .flags = 6, .depth = .{ .texture = s.depth }, .area = area }) and s.ok;
    for (0..cells / 4) |i| {
        const n = (i * 7 + frame) % (cells / 4);
        var d: gpu.Draw = .{ .scissor = area, .color_mask = 6, .flags = F.depth_test | F.depth_write, .depth_func = .less_equal };
        s.draw(n % (across / 2) * 2, n / (across / 2) * 2, 2, 2, 0.4, .{ 0, 0.3, 0.3, 1 }, 2, i & 1 != 0, &d);
    }
    for (0..cells) |n| {
        if (mixed(n, frame) >> 20 & 1 != 0) seenOne(s, frame, n);
        // As a game that moves its lights:
        if (n % 60 == 30) s.ok = g.texture_write(g.ctx, s.textures[1], &.{ .w = 32, .h = 32 }, @ptrCast(&texels), 32 * 4) and s.ok;
        if (s.pace == .cut and mixed(n + 2000, frame) % 60 == 0) {
            g.flush(g.ctx);
            if (n & 1 != 0) _ = zdos.sleepUntil(zdos.nanos() + 1_000_000);
        }
        hiddenOne(s, frame, n);
    }
    s.ok = g.texture_copy(g.ctx, s.shown, &.{ .w = width, .h = height }, s.target, 0, 0, 0, 0) and s.ok;
    g.flush(g.ctx);
}

// The objects seen since the last look
fn look(s: *Scene, shown: *u32) u32 {
    const whole: gpu.Box = .{ .w = width, .h = height };
    s.ok = s.g.texture_read(s.g.ctx, s.target, &whole, @ptrCast(pixels.ptr), width * 4) and s.ok;
    var count: u32 = 0;
    for (0..cells) |cell| {
        var wrong: u32 = 0;
        var red: u32 = 0;
        for (0..cell_h) |y| for (pixels[(cell / across * cell_h + y) * width + cell % across * cell_w ..][0..cell_w]) |p| {
            const v = p >> 16 & 255;
            wrong += @intFromBool(v != 0);
            red = @max(red, v);
        };
        if (wrong == 0) continue;
        count += 1;
        shown.* += 1;
        if (shown.* > 24) continue;
        const frame = s.first + red - 1;
        const r = mixed(cell, frame);
        const n = for (0..cells) |n| {
            if ((n * 77 + frame) % cells == cell) break n;
        } else 0;
        const after: i32 = if (mixed(n, frame) >> 20 & 1 != 0) @intCast(mixed(n + 1000, frame) % 4) else -1;
        print("  frame {d}, object {d}: {d} of {d} pixels, state {x}, after {d}, {s}\n", .{ frame, n, wrong, cell_w * cell_h, r & 0x7FFF, after, @tagName(s.pace) });
    }
    return count;
}

pub fn run(g: *const gpu.Gpu, seconds: u32) u32 {
    pixels = zdos.allocator.alloc(u32, width * height) catch return 1;
    defer zdos.allocator.free(pixels);
    const client = g.open(g.ctx);
    defer g.close(g.ctx, client);
    var info: gpu.TextureInfo = .{ .format = .bgra8, .width = width, .height = height, .target = 1 };
    var s: Scene = .{ .g = g, .target = g.texture(g.ctx, client, &info), .shown = g.texture(g.ctx, client, &info), .depth = 0, .textures = undefined };
    info.format = .d24s8;
    s.depth = g.texture(g.ctx, client, &info);
    for (&s.textures) |*t| {
        t.* = g.texture(g.ctx, client, &.{ .format = .bgra8, .width = 32, .height = 32 });
        s.ok = g.texture_write(g.ctx, t.*, &.{ .w = 32, .h = 32 }, @ptrCast(&texels), 32 * 4) and s.ok;
    }
    const from = report.micros();
    const until = from + @as(u64, seconds) * 1_000_000;
    var frame: usize = 0;
    var bad: u32 = 0;
    var shown: u32 = 0;
    var round: usize = 0;
    var frames: [3]usize = @splat(0);
    var wrong: [3]u32 = @splat(0);
    while (s.ok and report.micros() < until) : (round += 1) {
        // Slow first: the card has just started:
        s.pace = ([3]Pace{ .slow, .cut, .fast })[round % 3];
        s.first = frame;
        const count: usize = if (s.pace == .fast) between else 60;
        s.ok = g.clear(g.ctx, &.{ .flags = 1, .targets = .{ .{ .texture = s.target }, .{}, .{}, .{} }, .area = area }) and s.ok;
        while (frame < s.first + count and report.micros() < until) : (frame += 1) {
            const due = zdos.nanos() + 16_666_667;
            picture(&s, frame);
            if (s.pace != .fast) _ = zdos.sleepUntil(due);
        }
        const n = look(&s, &shown);
        bad += n;
        wrong[@intFromEnum(s.pace)] += n;
        frames[@intFromEnum(s.pace)] += frame - s.first;
    }
    const good = s.ok and bad == 0;
    print("{s} hidden objects: {d} seen in {d} frames{s}\n", .{ if (good) "ok  " else "FAIL", bad, frame, if (s.ok) "" else "; calls failed" });
    for (frames, wrong, 0..) |f, w, i| print("  {s}: {d} seen in {d} frames\n", .{ @tagName(@as(Pace, @enumFromInt(i))), w, f });
    return @intFromBool(!good);
}
