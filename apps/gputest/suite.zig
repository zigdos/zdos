// What every driver must draw alike
const std = @import("std");
const gpu = @import("drv").gpu;
const report = @import("report.zig");

const size = 64;
var g: *const gpu.Gpu = undefined;
var client: u32 = 0;
var target: u32 = 0;
var depth: u32 = 0;
var pixels: [size * size]u32 = undefined;
var failed: u32 = 0;

const red = 0xFFFF0000;
const green = 0xFF00FF00;
const blue = 0xFF0000FF;
const black = 0xFF000000;
const white = 0xFFFFFFFF;

const Vertex = extern struct { p: [4]f32, c: [4]f32 = .{ 1, 1, 1, 1 }, s: [4]f32 = .{ 0, 0, 0, 1 }, t: [4]f32 = .{ 0, 0, 0, 1 } };

fn read() void {
    if (!g.texture_read(g.ctx, target, &.{ .w = size, .h = size }, @ptrCast(&pixels), size * 4)) report.print("  read failed\n", .{});
}

fn at(x: usize, y: usize) u32 {
    return pixels[y * size + x];
}

fn near(a: u32, b: u32, d: i32) bool {
    inline for (.{ 0, 8, 16, 24 }) |s| {
        const x: i32 = @intCast(a >> s & 255);
        const y: i32 = @intCast(b >> s & 255);
        if (@abs(x - y) > d) return false;
    }
    return true;
}

const Point = struct { x: usize, y: usize, c: u32 };

fn check(name: []const u8, points: []const Point) void {
    read();
    var ok = true;
    for (points) |p| if (!near(at(p.x, p.y), p.c, 3)) {
        report.print("  {s}: ({d}, {d}) is {x:0>8}, not {x:0>8}\n", .{ name, p.x, p.y, at(p.x, p.y), p.c });
        ok = false;
    };
    report.print("{s} {s}\n", .{ if (ok) "ok  " else "FAIL", name });
    if (!ok) {
        failed += 1;
        report.picture(name, size, size, &pixels);
    }
}

fn clear(c: [4]f32) void {
    _ = g.clear(g.ctx, &.{ .flags = 7, .targets = .{ .{ .texture = target }, .{}, .{}, .{} }, .depth = .{ .texture = depth }, .area = .{ .w = size, .h = size }, .color = c });
}

fn base(v: []const Vertex) gpu.Draw {
    var d: gpu.Draw = .{
        .targets = .{ .{ .texture = target }, .{}, .{}, .{} },
        .depth = .{ .texture = depth },
        .scale = .{ size / 2, -size / 2, 0.5 },
        .offset = .{ size / 2, size / 2, 0.5 },
        .scissor = .{ .w = size, .h = size },
        .vertices = std.mem.sliceAsBytes(v).ptr,
        .vertices_len = v.len * @sizeOf(Vertex),
        .count = @intCast(v.len),
        .attribute_count = 4,
        .fixed = &plain,
    };
    for (0..4) |i| d.attributes[i] = .{ .at = @intCast(i * 16), .stride = @sizeOf(Vertex) };
    return d;
}

const plain: gpu.Fixed = .{ .coord_count = 1 };

fn quad(x0: f32, y0: f32, x1: f32, y1: f32, z: f32, c: [4]f32) [6]Vertex {
    const a: Vertex = .{ .p = .{ x0, y0, z, 1 }, .c = c, .t = .{ 0, 0, 0, 1 } };
    const b: Vertex = .{ .p = .{ x1, y0, z, 1 }, .c = c, .t = .{ 1, 0, 0, 1 } };
    const d: Vertex = .{ .p = .{ x1, y1, z, 1 }, .c = c, .t = .{ 1, 1, 0, 1 } };
    const e: Vertex = .{ .p = .{ x0, y1, z, 1 }, .c = c, .t = .{ 0, 1, 0, 1 } };
    return .{ a, b, d, a, d, e };
}

fn draw(d: *const gpu.Draw) void {
    if (!g.draw(g.ctx, d)) report.print("  draw failed\n", .{});
}

fn texture(format: gpu.Format, w: u32, h: u32, data: []const u8) u32 {
    const x = g.texture(g.ctx, client, &.{ .format = format, .width = w, .height = h });
    const rows = if (format.blocks()) (h + 3) / 4 else h;
    if (!g.texture_write(g.ctx, x, &.{ .w = w, .h = h }, data.ptr, data.len / rows)) report.print("  texture write failed\n", .{});
    return x;
}

pub fn run(card: *const gpu.Gpu) u32 {
    g = card;
    if (g.screen) |f| {
        var s: gpu.Screen = .{};
        if (f(g.ctx, &s)) {
            report.print("screen {d}x{d}\n", .{ s.width, s.height });
            const p: [*]u32 = @ptrFromInt(@as(usize, @intCast(s.base)));
            for (0..s.height) |y| for (0..s.width) |x| {
                p[y * s.pitch / 4 + x] = @intCast((x * 255 / s.width) << 16 | (y * 255 / s.height) << 8);
            };
            if (g.update) |u| u(g.ctx, &.{ .w = @intCast(s.width), .h = @intCast(s.height) });
        }
    }
    client = g.open(g.ctx);
    if (client == 0) {
        report.print("no 3D\n", .{});
        return 0;
    }
    failed = 0;
    target = g.texture(g.ctx, client, &.{ .format = .bgra8, .width = size, .height = size, .target = 1 });
    depth = g.texture(g.ctx, client, &.{ .format = .d24s8, .width = size, .height = size, .target = 1 });
    states();
    textures();
    if (g.features & gpu.Feature.programs != 0) programs();
    speed();
    g.close(g.ctx, client);
    return failed;
}

fn states() void {
    clear(.{ 1, 0, 0, 1 });
    check("clear", &.{ .{ .x = 0, .y = 0, .c = red }, .{ .x = 63, .y = 63, .c = red } });

    clear(.{ 0, 0, 0, 1 });
    var q = quad(-1, 0, 0, 1, 0, .{ 0, 1, 0, 1 });
    var d = base(&q);
    draw(&d);
    check("top-left", &.{ .{ .x = 8, .y = 8, .c = green }, .{ .x = 8, .y = 56, .c = black }, .{ .x = 56, .y = 8, .c = black } });

    clear(.{ 0, 0, 0, 1 });
    d.cull = .clockwise;
    draw(&d); // counterclockwise with y up: on the screen too
    q = quad(1, 0, 0, 1, 0, .{ 0, 0, 1, 1 });
    draw(&d);
    check("cull", &.{ .{ .x = 8, .y = 8, .c = green }, .{ .x = 56, .y = 8, .c = black } });

    clear(.{ 0, 0, 0, 1 });
    q = quad(-1, -1, 1, 1, 0.5, .{ 0, 1, 0, 1 });
    d = base(&q);
    d.flags = gpu.DrawFlag.depth_test | gpu.DrawFlag.depth_write;
    draw(&d);
    q = quad(-1, -1, 0, 1, 0, .{ 1, 0, 0, 1 });
    draw(&d);
    q = quad(-1, -1, 1, 1, 0.8, .{ 0, 0, 1, 1 });
    draw(&d);
    check("depth", &.{ .{ .x = 8, .y = 8, .c = red }, .{ .x = 56, .y = 8, .c = green } });

    _ = g.clear(g.ctx, &.{ .flags = 3, .targets = d.targets, .depth = d.depth, .area = .{ .x = 0, .y = 32, .w = 64, .h = 32 }, .color = .{ 1, 1, 1, 1 } });
    draw(&d);
    check("clear part", &.{ .{ .x = 8, .y = 8, .c = red }, .{ .x = 8, .y = 56, .c = blue }, .{ .x = 56, .y = 56, .c = blue } });

    clear(.{ 0, 0, 1, 1 });
    q = quad(-1, -1, 1, 1, 0, .{ 1, 0, 0, 0.5 });
    d = base(&q);
    d.flags = gpu.DrawFlag.blend;
    d.blend_src = .src_alpha;
    d.blend_dst = .inv_src_alpha;
    d.scissor = .{ .x = 0, .y = 0, .w = 32, .h = 32 };
    // Cards without programs blend alpha as the colors:
    const apart = g.features & gpu.Feature.programs != 0;
    if (!apart) {
        d.blend_src_alpha = d.blend_src;
        d.blend_dst_alpha = d.blend_dst;
    }
    draw(&d);
    check("blend, scissor", &.{ .{ .x = 8, .y = 8, .c = if (apart) 0x80800080 else 0xBF800080 }, .{ .x = 8, .y = 40, .c = blue }, .{ .x = 40, .y = 8, .c = blue } });

    clear(.{ 0, 0, 0, 1 });
    q = quad(-1, -1, 0, 1, 0, .{ 1, 0, 0, 1 });
    d = base(&q);
    d.flags = gpu.DrawFlag.stencil;
    d.front = .{ .pass = .replace, .ref = 5 };
    d.back = d.front;
    draw(&d);
    q = quad(-1, -1, 1, 1, 0, .{ 0, 1, 0, 1 });
    d.front = .{ .func = .not_equal, .ref = 5 };
    d.back = d.front;
    draw(&d);
    check("stencil", &.{ .{ .x = 8, .y = 8, .c = red }, .{ .x = 56, .y = 8, .c = green } });

    clear(.{ 0, 0, 0, 1 });
    q = quad(-1, -1, 1, 1, 0, .{ 1, 1, 1, 0.3 });
    d = base(&q);
    d.color_mask = 1 | 8;
    draw(&d);
    d.color_mask = 15;
    d.flags = gpu.DrawFlag.alpha_test;
    d.alpha_func = .greater;
    d.alpha_ref = 0.5;
    draw(&d);
    check("mask, alpha test", &.{.{ .x = 8, .y = 8, .c = 0x4DFF0000 }});

    clear(.{ 0, 0, 0, 1 });
    q = quad(-1, -1, 1, 1, 0, .{ 0, 1, 1, 1 });
    d = base(&q);
    const order = [_]u16{ 0, 1, 2 };
    d.indices = std.mem.sliceAsBytes(&order).ptr;
    d.index_size = 2;
    d.count = 3;
    draw(&d);
    check("indices", &.{ .{ .x = 56, .y = 40, .c = 0xFF00FFFF }, .{ .x = 8, .y = 24, .c = black } });

    clear(.{ 0, 0, 0, 1 });
    const b = g.buffer(g.ctx, client, @sizeOf(@TypeOf(q)));
    _ = g.buffer_write(g.ctx, b, 0, @ptrCast(&q), @sizeOf(@TypeOf(q)), true);
    d = base(&q);
    d.vertices_len = 0;
    for (d.attributes[0..4]) |*a| a.buffer = b;
    draw(&d);
    g.buffer_free(g.ctx, b);
    check("buffer", &.{ .{ .x = 56, .y = 40, .c = 0xFF00FFFF }, .{ .x = 8, .y = 24, .c = 0xFF00FFFF } });
}

fn textures() void {
    const texels = [_]u32{ red, green, blue, white };
    const x = texture(.bgra8, 2, 2, std.mem.sliceAsBytes(&texels));
    var f: gpu.Fixed = .{ .coord_count = 1, .stage_count = 1 };
    f.stages[0].color = .{ .op = .modulate, .arg2 = gpu.Arg.diffuse };
    f.stages[0].alpha = .{ .op = .arg1 };
    var q = quad(-1, 1, 1, -1, 0, .{ 1, 1, 1, 1 });
    var d = base(&q);
    d.fixed = &f;
    d.textures[0] = .{ .texture = x };
    clear(.{ 0, 0, 0, 1 });
    draw(&d);
    check("texture", &.{ .{ .x = 8, .y = 8, .c = red }, .{ .x = 56, .y = 8, .c = green }, .{ .x = 8, .y = 56, .c = blue }, .{ .x = 56, .y = 56, .c = white } });

    const one = [_]u32{white};
    _ = g.texture_write(g.ctx, x, &.{ .w = 1, .h = 1 }, @ptrCast(&one), 4);
    draw(&d);
    check("texture part", &.{ .{ .x = 8, .y = 8, .c = white }, .{ .x = 56, .y = 8, .c = green } });

    f.flags = gpu.FixedFlag.specular | gpu.FixedFlag.fog;
    f.fog_color = .{ 0, 0, 1, 1 };
    for (&q) |*v| {
        v.c = .{ 0.5, 0.5, 0.5, 1 };
        v.s = .{ 0.25, 0, 0, 0.5 };
    }
    draw(&d);
    check("specular, fog", &.{ .{ .x = 8, .y = 8, .c = 0xFF6040C0 }, .{ .x = 56, .y = 8, .c = 0xFF204080 } });

    if (g.textures > 1) {
        const y = texture(.bgra8, 1, 1, std.mem.asBytes(&@as(u32, 0xFF808080)));
        f = .{ .coord_count = 1, .stage_count = 2 };
        f.stages[0].color = .{ .op = .arg1 };
        f.stages[0].alpha = .{ .op = .arg1 };
        f.stages[1].color = .{ .op = .modulate2 };
        f.stages[1].alpha = .{ .op = .arg2 };
        d.textures[1] = .{ .texture = y };
        draw(&d);
        check("two stages", &.{ .{ .x = 8, .y = 56, .c = blue }, .{ .x = 56, .y = 8, .c = green } });
        f.stages[1].color = .{ .op = .subtract, .arg1 = gpu.Arg.current, .arg2 = gpu.Arg.texture };
        if (g.draw(g.ctx, &d)) check("subtract", &.{ .{ .x = 8, .y = 56, .c = 0xFF00007F }, .{ .x = 56, .y = 56, .c = 0xFF7F7F7F } });
        g.texture_free(g.ctx, y);
    }
    g.texture_free(g.ctx, x);

    if (g.features & gpu.Feature.dxt != 0) {
        const block = [_]u16{ 0xF800, 0x001F, 0x5500, 0x5500 };
        const z = texture(.dxt1, 4, 4, std.mem.sliceAsBytes(&block));
        f = .{ .coord_count = 1, .stage_count = 1 };
        f.stages[0].color = .{ .op = .arg1 };
        f.stages[0].alpha = .{ .op = .arg1 };
        d.textures = @splat(.{});
        d.textures[0] = .{ .texture = z };
        draw(&d);
        check("dxt1", &.{ .{ .x = 8, .y = 8, .c = red }, .{ .x = 8, .y = 24, .c = blue } });
        g.texture_free(g.ctx, z);
    }
}

const S = gpu.Src;
const D = gpu.Dst;
const mov_all = [_]gpu.Ins{
    .{ .op = .mov, .dst = .{ .file = .output }, .src = .{ .{ .file = .input }, .{}, .{} } },
    .{ .op = .mov, .dst = .{ .file = .output, .index = 2 }, .src = .{ .{ .file = .input, .index = 1 }, .{}, .{} } },
    .{ .op = .end },
};

fn programs() void {
    const vs: gpu.Shader = .{ .code = &mov_all, .count = mov_all.len, .inputs = 2, .outputs = 1 };
    var q = quad(-1, 1, 1, -1, 0, .{ 1, 1, 1, 1 });
    var d = base(&q);

    const position = [_]gpu.Ins{
        .{ .op = .mul, .dst = .{ .file = .output }, .src = .{ .{ .file = .input }, .{ .file = .constant }, .{} } },
        .{ .op = .end },
    };
    const scale = [_][4]f32{.{ 1.0 / 64.0, 1.0 / 64.0, 0, 1 }};
    d.fragment_constants = &scale;
    d.fragment_constant_count = 1;
    d.program = g.program(g.ctx, client, &vs, &.{ .code = &position, .count = 2, .inputs = 1, .outputs = 1, .constants = 1, .uses = 4 });
    clear(.{ 0, 0, 0, 1 });
    draw(&d);
    check("position", &.{ .{ .x = 8, .y = 8, .c = 0xFF222200 }, .{ .x = 56, .y = 8, .c = 0xFFE12200 }, .{ .x = 8, .y = 56, .c = 0xFF22E100 } });

    const facing = [_]gpu.Ins{
        .{ .op = .cmp, .dst = .{ .file = .output }, .src = .{ .{ .file = .input, .index = gpu.Slot.facing, .swizzle = 0 }, .{ .file = .constant }, .{ .file = .constant, .index = 1 } } },
        .{ .op = .end },
    };
    const two = [_][4]f32{ .{ 1, 0, 0, 1 }, .{ 0, 1, 0, 1 } };
    d.fragment_constants = &two;
    d.fragment_constant_count = 2;
    d.program = g.program(g.ctx, client, &vs, &.{ .code = &facing, .count = 2, .inputs = 1, .outputs = 1, .constants = 2, .uses = 8 });
    draw(&d); // clockwise on the screen
    check("facing", &.{.{ .x = 8, .y = 8, .c = green }});

    // Adds constants 0 to 3, picked by a loop's counter:
    const T = struct {
        fn t(i: u16) S {
            return .{ .file = .temp, .index = i };
        }
        fn imm(c: u8) S {
            return .{ .file = .immediate, .swizzle = c * 0x55 };
        }
    };
    const loop = [_]gpu.Ins{
        .{ .op = .mov, .dst = .{ .file = .temp }, .src = .{ T.imm(0), .{}, .{} } },
        .{ .op = .mov, .dst = .{ .file = .temp, .index = 1 }, .src = .{ T.imm(0), .{}, .{} } },
        .{ .op = .loop },
        .{ .op = .sge, .dst = .{ .file = .temp, .index = 2, .mask = 1 }, .src = .{ T.t(0), T.imm(2), .{} } },
        .{ .op = .@"if", .src = .{ .{ .file = .temp, .index = 2, .swizzle = 0 }, .{}, .{} } },
        .{ .op = .brk },
        .{ .op = .end_if },
        .{ .op = .add, .dst = .{ .file = .temp, .index = 1 }, .src = .{ T.t(1), .{ .file = .constant, .relative = 1 }, .{} } },
        .{ .op = .add, .dst = .{ .file = .temp, .mask = 1 }, .src = .{ T.t(0), T.imm(1), .{} } },
        .{ .op = .end_loop },
        .{ .op = .mov, .dst = .{ .file = .output }, .src = .{ T.t(1), .{}, .{} } },
        .{ .op = .end },
    };
    const four = [_][4]f32{ .{ 0.5, 0, 0, 0 }, .{ 0, 0.5, 0, 0 }, .{ 0, 0, 0.5, 0.5 }, .{ 0.5, 0, 0, 0.5 } };
    const imm = [_][4]f32{.{ 0, 1, 4, 0 }};
    d.fragment_constants = &four;
    d.fragment_constant_count = 4;
    d.program = g.program(g.ctx, client, &vs, &.{ .code = &loop, .count = loop.len, .temps = 3, .inputs = 1, .outputs = 1, .constants = 4, .uses = 32, .immediates = &imm, .immediate_count = 1 });
    draw(&d);
    check("loop", &.{.{ .x = 30, .y = 30, .c = 0xFFFF8080 }});

    var c: gpu.TextureInfo = .{ .shape = .cube, .format = .rgba8, .width = 1, .height = 1 };
    const cube = g.texture(g.ctx, client, &c);
    for ([_]u32{ red, green, blue, white, black, 0xFFFFFF00 }, 0..) |v, i| _ = g.texture_write(g.ctx, cube, &.{ .w = 1, .h = 1, .z = @intCast(i) }, @ptrCast(&v), 4);
    const sample = [_]gpu.Ins{
        .{ .op = .tex, .shape = 1, .dst = .{ .file = .output }, .src = .{ .{ .file = .constant }, .{}, .{} } },
        .{ .op = .end },
    };
    const down = [_][4]f32{.{ 0, 0, -1, 0 }};
    d.fragment_constants = &down;
    d.fragment_constant_count = 1;
    d.textures[0] = .{ .texture = cube };
    d.program = g.program(g.ctx, client, &vs, &.{ .code = &sample, .count = 2, .inputs = 1, .outputs = 1, .constants = 1, .samplers = 1 });
    draw(&d);
    check("cube", &.{.{ .x = 30, .y = 30, .c = 0xFF00FFFF }});
    c = undefined;
}

fn speed() void {
    var q = quad(-0.1, -0.1, 0.1, 0.1, 0, .{ 1, 1, 1, 1 });
    const d = base(&q);
    const from = report.micros();
    const count = 5000;
    for (0..count) |_| draw(&d);
    _ = g.finish(g.ctx);
    report.print("{d} draws per second\n", .{count * 1_000_000 / (report.micros() - from)});

    const f = g.present orelse return;
    const big = g.texture(g.ctx, client, &.{ .format = .bgrx8, .width = 512, .height = 512, .target = 1 });
    var p = quad(-1, -1, 1, 1, 0, .{ 1, 0.5, 0, 1 });
    p[2].c = .{ 0, 0, 1, 1 };
    p[4].c = .{ 0, 0, 1, 1 };
    var e = base(&p);
    e.targets[0].texture = big;
    e.depth = .{};
    e.scale = .{ 256, -256, 0.5 };
    e.offset = .{ 256, 256, 0.5 };
    e.scissor = .{ .w = 512, .h = 512 };
    const frames = if (@hasDecl(report, "small")) 10 else 100;
    const begin = report.micros();
    for (0..frames) |_| {
        draw(&e);
        if (!f(g.ctx, big, &.{ .w = 512, .h = 512 }, 100, 100, false)) {
            failed += 1;
            return report.print("FAIL present\n", .{});
        }
    }
    _ = g.finish(g.ctx);
    report.print("{d} frames per second\n", .{frames * 1_000_000 / (report.micros() - begin)});
}
