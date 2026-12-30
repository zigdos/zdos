// The same scenes by libs/d3d's CPU renderer and on the GPU
const std = @import("std");
const gpu = @import("drv").gpu;
const dev = @import("libs").dev;
const report = @import("report.zig");
const raster = dev.raster;
const tx = dev.tx;
const t = dev.t;
const RS = t.RS;
const TSS = t.TSS;

const size = 128;
const Card = dev.Backend(gpu);
const Picture = struct { color: [size * size]u32 align(16) = @splat(0), z: [size * size]u32 align(16) = @splat(0) };
const Vertex = extern struct { x: f32, y: f32, z: f32, rhw: f32 = 1, diffuse: u32 = 0xFFFFFFFF, specular: u32 = 0xFF000000, uv: [2][2]f32 = @splat(.{ 0, 0 }) };
const fvf = t.FVF.xyzrhw | t.FVF.diffuse | t.FVF.specular | 2 << 8;

var pictures: [2]*Picture = undefined;
var textures: [3]tx.Texture = undefined;
var a: std.mem.Allocator = undefined;

const Setting = struct { stage: ?u8 = null, i: usize, v: u32 };
const Scene = struct { name: []const u8, set: []const Setting = &.{}, texture: [2]?u8 = .{ null, null }, near: u32 = 8, flat: bool = false, kind: u32 = 4 };

fn s(comptime i: usize, v: u32) Setting {
    return .{ .i = i, .v = v };
}
fn g(comptime stage: u8, comptime i: usize, v: u32) Setting {
    return .{ .stage = stage, .i = i, .v = v };
}
fn f(v: f32) u32 {
    return @bitCast(v);
}

const linear = [_]Setting{ g(0, TSS.MAGFILTER, 2), g(0, TSS.MINFILTER, 2), g(0, TSS.MIPFILTER, 3) };
const scenes = [_]Scene{
    .{ .name = "colors" },
    .{ .name = "lines", .kind = 2 },
    .{ .name = "alpha blend", .set = &.{ s(RS.ALPHABLENDENABLE, 1), s(RS.SRCBLEND, 5), s(RS.DESTBLEND, 6) } },
    .{ .name = "both source alpha", .set = &.{ s(RS.ALPHABLENDENABLE, 1), s(RS.SRCBLEND, 12), s(RS.DESTBLEND, 1) } },
    .{ .name = "color blend", .set = &.{ s(RS.ALPHABLENDENABLE, 1), s(RS.SRCBLEND, 9), s(RS.DESTBLEND, 3) } },
    .{ .name = "greater depth", .set = &.{s(RS.ZFUNC, 5)} },
    .{ .name = "no depth", .set = &.{s(RS.ZENABLE, 0)} },
    .{ .name = "alpha tests", .set = &.{ s(RS.ALPHATESTENABLE, 1), s(RS.ALPHAFUNC, 5), s(RS.ALPHAREF, 128) } },
    .{ .name = "stencil", .set = &.{ s(RS.STENCILENABLE, 1), s(RS.STENCILFUNC, 7), s(RS.STENCILREF, 1), s(RS.STENCILPASS, 7), s(RS.STENCILZFAIL, 6), s(RS.STENCILFAIL, 1) } },
    .{ .name = "specular", .set = &.{s(RS.SPECULARENABLE, 1)} },
    .{ .name = "vertex fog", .set = &.{ s(RS.FOGENABLE, 1), s(RS.FOGCOLOR, 0x8040C0) } },
    .{ .name = "linear fog", .set = &.{ s(RS.FOGENABLE, 1), s(RS.FOGCOLOR, 0x8040C0), s(RS.FOGTABLEMODE, 3), s(RS.FOGSTART, f(0.2)), s(RS.FOGEND, f(0.9)) } },
    .{ .name = "exp fog", .set = &.{ s(RS.FOGENABLE, 1), s(RS.FOGCOLOR, 0x8040C0), s(RS.FOGTABLEMODE, 1), s(RS.FOGDENSITY, f(1.5)) } },
    .{ .name = "exp2 fog", .set = &.{ s(RS.FOGENABLE, 1), s(RS.FOGCOLOR, 0x8040C0), s(RS.FOGTABLEMODE, 2), s(RS.FOGDENSITY, f(1.5)) } },
    .{ .name = "texels", .texture = .{ 0, null } },
    .{ .name = "clamp", .texture = .{ 0, null }, .set = &.{g(0, TSS.ADDRESS, 3)} },
    .{ .name = "mirror", .texture = .{ 0, null }, .set = &.{g(0, TSS.ADDRESS, 2)} },
    .{ .name = "border", .texture = .{ 0, null }, .set = &.{ g(0, TSS.ADDRESS, 4), g(0, TSS.BORDERCOLOR, 0xFF30A050) } },
    .{ .name = "linear and mipmaps", .texture = .{ 1, null }, .set = &linear, .near = 24 },
    .{ .name = "color key", .texture = .{ 2, null }, .set = &.{s(RS.COLORKEYENABLE, 1)} },
    .{ .name = "add signed", .texture = .{ 0, null }, .set = &.{g(0, TSS.COLOROP, 8)} },
    .{ .name = "modulate 2x", .texture = .{ 0, null }, .set = &.{g(0, TSS.COLOROP, 5)} },
    .{ .name = "dot3", .texture = .{ 0, null }, .set = &.{ g(0, TSS.COLOROP, 24), g(0, TSS.COLORARG2, 0) }, .near = 12 },
    .{ .name = "complement", .texture = .{ 0, null }, .set = &.{g(0, TSS.COLORARG1, 0x12)} },
    .{ .name = "factor", .texture = .{ 0, null }, .set = &.{ g(0, TSS.COLOROP, 14), s(RS.TEXTUREFACTOR, 0x60FF8020) } },
    .{ .name = "two textures", .texture = .{ 0, 1 }, .set = &.{ g(1, TSS.COLOROP, 7), g(1, TSS.ALPHAOP, 2), g(1, TSS.TEXCOORDINDEX, 1) } },
    .{ .name = "bump", .texture = .{ 0, 1 }, .set = &.{ g(0, TSS.COLOROP, 22), g(0, TSS.BUMPENVMAT00, f(0.1)), g(0, TSS.BUMPENVMAT00 + 3, f(0.1)), g(1, TSS.COLOROP, 4), g(1, TSS.TEXCOORDINDEX, 1) } },
};

fn number(r: std.Random, from: f32, to: f32) f32 {
    return from + r.float(f32) * (to - from);
}

fn draw(d: *dev.Device, c: *const Scene) !void {
    d.clear(&.{}, 7, 0xFF203040, if (std.mem.eql(u8, c.name, "greater depth")) 0 else 1, 0);
    d.rs[RS.CULLMODE] = t.CULL.none;
    d.rs[RS.ZENABLE] = 1;
    for (c.texture, 0..) |x, i| d.textures[i] = if (x) |k| &textures[k] else null;
    for (c.set) |q| if (q.stage) |i| {
        d.tss[i][q.i] = q.v;
        if (q.i == TSS.ADDRESS) {
            d.tss[i][TSS.ADDRESSU] = q.v;
            d.tss[i][TSS.ADDRESSV] = q.v;
        }
    } else {
        d.rs[q.i] = q.v;
    };
    d.changed();
    var prng = std.Random.DefaultPrng.init(5);
    const r = prng.random();
    for (0..4) |round| {
        var v: [12]Vertex = undefined;
        for (&v) |*q| q.* = .{
            .x = number(r, -10, size + 10),
            .y = number(r, -10, size + 10),
            .z = number(r, 0, 1),
            .rhw = number(r, 0.4, 2),
            .diffuse = r.int(u32),
            .specular = r.int(u32) & 0xFF3F3F3F,
            .uv = .{ .{ number(r, -1, 2), number(r, -1, 2) }, .{ number(r, 0, 2), number(r, 0, 2) } },
        };
        const l = dev.layout(fvf, @ptrCast(&v), 0);
        try d.draw(c.kind, &l.input, 0, v.len, null);
        // the CPU draws on it, and part is cleared, between draws:
        if (round == 1) {
            d.flush();
            const at: [*]u32 = @ptrCast(@alignCast(d.target.?.mem));
            for (40..60) |y| for (90..110) |x| {
                at[y * size + x] = 0xFFE0E020;
            };
        }
        if (round == 2) d.clear(&.{.{ .x0 = 10, .y0 = 80, .x1 = 40, .y1 = 100 }}, 3, 0xFF60C060, 1, 0);
    }
    d.flush();
}

fn differs(x: u32, y: u32, near: u32) bool {
    inline for (.{ 0, 8, 16 }) |k| {
        const p = x >> k & 255;
        const q = y >> k & 255;
        if (@max(p, q) - @min(p, q) > near) return true;
    }
    return false;
}

fn checkers(x: *tx.Texture, side: i32, alpha: bool, keyed: bool) !void {
    x.* = .{ .alpha = alpha, .keyed = keyed, .serial = tx.newSerial() };
    const n: usize = @intCast(side);
    const l = try a.alloc(u32, n * n);
    for (l, 0..) |*q, i| {
        const u: u32 = @intCast(i % n);
        const v: u32 = @intCast(i / n);
        const on = (u ^ v) & 1 != 0;
        q.* = 0xFF000000 | (u * 255 / (@as(u32, @intCast(side)) - 1)) << 16 | (v * 255 / (@as(u32, @intCast(side)) - 1)) << 8 | @as(u32, if (on) 200 else 40);
        if (alpha and !on) q.* &= 0x80FFFFFF;
        if (keyed and on) q.* &= 0xFFFFFF;
    }
    x.faces[0][0] = .{ .w = side, .h = side, .texels = l };
    x.levels = 1;
    if (keyed) return;
    while (x.faces[0][x.levels - 1].w > 1) : (x.levels += 1) x.faces[0][x.levels] = try tx.halve(a, x.faces[0][x.levels - 1]);
}

pub fn run(card: *const gpu.Gpu) !u32 {
    const heap = 8 << 20;
    var fixed = std.heap.FixedBufferAllocator.init((report.allocPages(heap / 4096) orelse return error.OutOfMemory)[0..heap]);
    a = fixed.allocator();
    for (&pictures) |*p| {
        p.* = try a.create(Picture);
        p.*.* = .{};
    }
    try checkers(&textures[0], 8, true, false);
    try checkers(&textures[1], 32, false, false);
    try checkers(&textures[2], 8, false, true);
    const client = card.open(card.ctx);
    defer card.close(card.ctx, client);
    var bad: u32 = 0;
    for (&scenes) |*c| {
        const mark = fixed.end_index;
        defer fixed.end_index = mark;
        for (pictures, 0..) |p, i| {
            const d = try a.create(dev.Device);
            d.* = .init(a);
            var b = Card.init(a, card, client);
            if (i == 1) d.r.gpu = b.hook();
            d.setTarget(.{ .mem = @ptrCast(&p.color), .pitch = size * 4, .w = size, .h = size, .f = .x8r8g8b8 }, .{ .mem = @ptrCast(&p.z), .pitch = size * 4, .w = size, .h = size, .f = .d24s8 });
            d.viewport = .{ .w = size, .h = size };
            try draw(d, c);
            if (i == 1 and d.r.refused != 0) report.print("  {s}: in part by the CPU\n", .{c.name});
            b.deinit();
            d.deinit();
        }
        var n: u32 = 0;
        var drawn: u32 = 0;
        for (pictures[0].color, pictures[1].color) |x, y| {
            n += @intFromBool(differs(x, y, c.near));
            drawn += @intFromBool(differs(x, 0x203040, 8));
        }
        // edges may round another way:
        const ok = n <= size * size / 40 and drawn > 1200;
        report.print("{s} Direct3D {s}: {d} of {d} pixels differ\n", .{ if (ok) "ok  " else "FAIL", c.name, n, drawn });
        if (ok) continue;
        bad += 1;
        var by_cpu: [64]u8 = undefined;
        report.picture(std.fmt.bufPrint(&by_cpu, "{s} CPU", .{c.name}) catch "CPU", size, size, &pictures[0].color);
        report.picture(c.name, size, size, &pictures[1].color);
    }
    return bad;
}
