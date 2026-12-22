// Renderer host tests (zig build test)
const std = @import("std");
const dev = @import("device.zig");
const raster = @import("raster.zig");
const t = dev.t;
const RS = t.RS;
const TSS = t.TSS;

const Screen = struct {
    color: []align(16) u8,
    z: []align(16) u8,
    w: i32,
    h: i32,
    f: raster.ColorFormat,

    fn init(w: i32, h: i32, f: raster.ColorFormat) !Screen {
        const n: usize = @intCast(w * h);
        const s: Screen = .{ .color = try std.testing.allocator.alignedAlloc(u8, 16, n * f.bytes()), .z = try std.testing.allocator.alignedAlloc(u8, 16, n * 4), .w = w, .h = h, .f = f };
        @memset(s.color, 0);
        return s;
    }

    fn deinit(s: Screen) void {
        std.testing.allocator.free(s.color);
        std.testing.allocator.free(s.z);
    }

    fn on(s: Screen, d: *dev.Device) void {
        const w: usize = @intCast(s.w);
        d.setTarget(.{ .mem = s.color.ptr, .pitch = w * s.f.bytes(), .w = s.w, .h = s.h, .f = s.f }, .{ .mem = s.z.ptr, .pitch = w * 4, .w = s.w, .h = s.h, .f = .d24s8 });
        d.viewport = .{ .w = @intCast(s.w), .h = @intCast(s.h) };
        d.clear(&.{}, 7, 0, 1, 0);
    }

    fn at(s: Screen, x: usize, y: usize) u32 {
        const i = (y * @as(usize, @intCast(s.w)) + x) * 4;
        return std.mem.readInt(u32, s.color[i..][0..4], .little);
    }
};

const Flat = extern struct { x: f32, y: f32, z: f32 = 0, rhw: f32 = 1, c: u32 };
const flat_fvf = t.FVF.xyzrhw | t.FVF.diffuse;

fn drawFlat(d: *dev.Device, kind: u32, v: []const Flat, indices: ?[]const u16) !void {
    const l = dev.layout(flat_fvf, @ptrCast(v.ptr), 0);
    try std.testing.expectEqual(@as(usize, @sizeOf(Flat)), l.size);
    try d.draw(kind, &l.input, 0, v.len, indices);
}

// Shared edges and corners: one triangle draws each pixel
test "a mesh covers every pixel once" {
    var prng = std.Random.DefaultPrng.init(7);
    const rnd = prng.random();
    const s = try Screen.init(200, 150, .x8r8g8b8);
    defer s.deinit();
    for (0..40) |round| {
        var d = dev.Device.init(std.testing.allocator);
        defer d.deinit();
        s.on(&d);
        d.rs[RS.CULLMODE] = t.CULL.none;
        d.rs[RS.ALPHABLENDENABLE] = 1;
        d.rs[RS.SRCBLEND] = t.BLEND.one;
        d.rs[RS.DESTBLEND] = t.BLEND.one;
        const n = 9;
        var v: [n * n]Flat = undefined;
        for (0..n) |j| for (0..n) |i| {
            const inner = i > 0 and j > 0 and i < n - 1 and j < n - 1;
            const jx = if (inner) rnd.float(f32) * 14 - 7 else 0;
            const jy = if (inner) rnd.float(f32) * 10 - 5 else 0;
            v[j * n + i] = .{ .x = 10 + @as(f32, @floatFromInt(i)) * 22 + jx, .y = 10 + @as(f32, @floatFromInt(j)) * 16 + jy, .c = 0x010101 };
        };
        var x: [(n - 1) * (n - 1) * 6]u16 = undefined;
        var k: usize = 0;
        for (0..n - 1) |j| for (0..n - 1) |i| {
            const a: u16 = @intCast(j * n + i);
            const q = if ((i + j + round) % 2 == 0) [6]u16{ a, a + 1, a + n, a + 1, a + n + 1, a + n } else [6]u16{ a, a + 1, a + n + 1, a, a + n + 1, a + n };
            for (q) |e| {
                x[k] = e;
                k += 1;
            }
        };
        try drawFlat(&d, t.PRIM.triangles, &v, &x);
        d.flush();
        for (0..150) |py| for (0..200) |px| {
            const inside = px >= 10 and px < 186 and py >= 10 and py < 138;
            const c = s.at(px, py) & 0xFFFFFF;
            if (c != @as(u32, if (inside) 0x010101 else 0)) {
                std.debug.print("round {d} at {d},{d}: {x}\n", .{ round, px, py, c });
                return error.Coverage;
            }
        };
    }
}

test "depth, stencil and the alpha test" {
    const s = try Screen.init(64, 64, .x8r8g8b8);
    defer s.deinit();
    var d = dev.Device.init(std.testing.allocator);
    defer d.deinit();
    s.on(&d);
    d.rs[RS.CULLMODE] = t.CULL.none;
    d.rs[RS.ZENABLE] = 1;
    const quad = struct {
        fn quad(x: *dev.Device, x0: f32, x1: f32, z: f32, c: u32) !void {
            const v = [4]Flat{ .{ .x = x0, .y = 0, .z = z, .c = c }, .{ .x = x1, .y = 0, .z = z, .c = c }, .{ .x = x0, .y = 64, .z = z, .c = c }, .{ .x = x1, .y = 64, .z = z, .c = c } };
            try drawFlat(x, t.PRIM.triangle_strip, &v, null);
        }
    }.quad;
    try quad(&d, 0, 64, 0.5, 0xFF00FF00);
    try quad(&d, 0, 32, 0.7, 0xFFFF0000); // behind
    try quad(&d, 16, 48, 0.2, 0xFF0000FF); // in front
    d.flush();
    try std.testing.expectEqual(@as(u32, 0x00FF00), s.at(8, 8));
    try std.testing.expectEqual(@as(u32, 0x0000FF), s.at(20, 8));
    try std.testing.expectEqual(@as(u32, 0x00FF00), s.at(60, 8));
    // stencil 3 in the left half, then draw only there:
    d.clear(&.{}, 7, 0, 1, 0);
    d.rs[RS.STENCILENABLE] = 1;
    d.rs[RS.STENCILREF] = 3;
    d.rs[RS.STENCILPASS] = 3; // replace
    d.changed();
    try quad(&d, 0, 32, 0.5, 0xFF111111);
    d.rs[RS.STENCILFUNC] = t.CMP.equal;
    d.rs[RS.STENCILPASS] = 1;
    d.changed();
    try quad(&d, 0, 64, 0.1, 0xFFFFFFFF);
    d.flush();
    try std.testing.expectEqual(@as(u32, 0xFFFFFF), s.at(8, 8));
    try std.testing.expectEqual(@as(u32, 0), s.at(40, 8));
    d.rs[RS.STENCILENABLE] = 0;
    d.rs[RS.ALPHATESTENABLE] = 1;
    d.rs[RS.ALPHAFUNC] = t.CMP.greater_equal;
    d.rs[RS.ALPHAREF] = 128;
    d.changed();
    try quad(&d, 32, 48, 0.05, 0x7FFF0000);
    try quad(&d, 48, 64, 0.05, 0x80FF0000);
    d.flush();
    try std.testing.expectEqual(@as(u32, 0), s.at(40, 8));
    try std.testing.expectEqual(@as(u32, 0xFF0000), s.at(56, 8));
}

test "perspective, clipping and winding" {
    const s = try Screen.init(160, 120, .x8r8g8b8);
    defer s.deinit();
    var d = dev.Device.init(std.testing.allocator);
    defer d.deinit();
    s.on(&d);
    d.rs[RS.LIGHTING] = 0;
    d.rs[RS.ZENABLE] = 1;
    // 90-degree field of view, z from 1 to 100:
    d.projection = .{ .{ 0.75, 0, 0, 0 }, .{ 0, 1, 0, 0 }, .{ 0, 0, 100.0 / 99.0, 1 }, .{ 0, 0, -100.0 / 99.0, 0 } };
    const V = extern struct { x: f32, y: f32, z: f32, c: u32 };
    // floor from behind the eye into the distance, clockwise from above:
    const v = [4]V{ .{ .x = -50, .y = -1, .z = -10, .c = 0xFFFFFFFF }, .{ .x = -50, .y = -1, .z = 60, .c = 0xFFFFFFFF }, .{ .x = 50, .y = -1, .z = -10, .c = 0xFFFFFFFF }, .{ .x = 50, .y = -1, .z = 60, .c = 0xFFFFFFFF } };
    const l = dev.layout(t.FVF.xyz | t.FVF.diffuse, @ptrCast(&v), 0);
    try d.draw(t.PRIM.triangle_strip, &l.input, 0, 4, null);
    d.flush();
    try std.testing.expectEqual(@as(u32, 0), s.at(80, 58));
    try std.testing.expectEqual(@as(u32, 0xFFFFFF), s.at(80, 63));
    for (0..160) |x| try std.testing.expectEqual(@as(u32, 0xFFFFFF), s.at(x, 119));
    // clockwise culling hides it:
    d.clear(&.{}, 3, 0, 1, 0);
    d.rs[RS.CULLMODE] = t.CULL.cw;
    d.changed();
    try d.draw(t.PRIM.triangle_strip, &l.input, 0, 4, null);
    d.flush();
    try std.testing.expectEqual(@as(u32, 0), s.at(80, 100));
}
