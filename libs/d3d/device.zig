// FIXED-FUNCTION PIPELINE: Direct3D states as programs set them;
// vertices transformed, lit, fogged, and clipped for the rasterizer.
// The owner keeps the surfaces and flushes before anything else
// reads or writes them.
const std = @import("std");
pub const t = @import("types.zig");
pub const tx = @import("texture.zig");
pub const raster = @import("raster.zig");
const V4 = t.V4;
const RS = t.RS;
const TSS = t.TSS;
const Matrix = t.Matrix;
const Vertex = raster.Vertex;

pub const Viewport = struct { x: u32 = 0, y: u32 = 0, w: u32 = 0, h: u32 = 0, min_z: f32 = 0, max_z: f32 = 1 };

pub const Material = extern struct {
    diffuse: [4]f32 = .{ 0, 0, 0, 0 },
    ambient: [4]f32 = .{ 0, 0, 0, 0 },
    specular: [4]f32 = .{ 0, 0, 0, 0 },
    emissive: [4]f32 = .{ 0, 0, 0, 0 },
    power: f32 = 0,
};

pub const Light = extern struct {
    kind: u32 = 3, // 1 point, 2 spot, 3 directional
    diffuse: [4]f32 = .{ 1, 1, 1, 0 },
    specular: [4]f32 = .{ 0, 0, 0, 0 },
    ambient: [4]f32 = .{ 0, 0, 0, 0 },
    position: [3]f32 = .{ 0, 0, 0 },
    direction: [3]f32 = .{ 0, 0, 1 },
    range: f32 = 0,
    falloff: f32 = 0,
    attenuation0: f32 = 0,
    attenuation1: f32 = 0,
    attenuation2: f32 = 0,
    theta: f32 = 0,
    phi: f32 = 0,
};

// One vertex component: address and stride
pub const Data = struct {
    at: ?[*]const u8 = null,
    stride: usize = 0,

    inline fn floats(d: Data, i: usize, comptime n: usize) [n]f32 {
        const p: *align(1) const [n]f32 = @ptrCast(d.at.? + i * d.stride);
        return p.*;
    }

    inline fn word(d: Data, i: usize) u32 {
        return std.mem.readInt(u32, (d.at.? + i * d.stride)[0..4], .little);
    }
};

pub const Input = struct {
    position: Data = .{},
    rhw: bool = false, // transformed already: x, y, z, 1/w
    weights: Data = .{},
    weight_count: u8 = 0,
    normal: Data = .{},
    diffuse: Data = .{},
    specular: Data = .{},
    coords: [8]Data = @splat(.{}),
    coord_size: [8]u8 = @splat(2),
    coord_count: u8 = 0,
};

// Component addresses of an interleaved FVF vertex, and its size
pub fn layout(fvf: u32, memory: ?[*]const u8, stride0: usize) struct { input: Input, size: usize } {
    const F = t.FVF;
    var in: Input = .{};
    var at: usize = 0;
    const kind = fvf & F.position_mask;
    in.rhw = kind == F.xyzrhw;
    const size = strideOf(fvf);
    const stride = if (stride0 == 0) size else stride0;
    const put = struct {
        fn put(m: ?[*]const u8, off: *usize, n: usize, s: usize) Data {
            const d: Data = .{ .at = if (m) |p| p + off.* else null, .stride = s };
            off.* += n;
            return d;
        }
    }.put;
    in.position = put(memory, &at, if (in.rhw) 16 else 12, stride);
    if (kind >= F.xyzb1) {
        in.weight_count = @intCast((kind - F.xyzrhw) / 2);
        in.weights = put(memory, &at, 4 * @as(usize, in.weight_count), stride);
    }
    if (fvf & F.normal != 0) in.normal = put(memory, &at, 12, stride);
    if (fvf & F.reserved1 != 0) at += 4;
    if (fvf & F.diffuse != 0) in.diffuse = put(memory, &at, 4, stride);
    if (fvf & F.specular != 0) in.specular = put(memory, &at, 4, stride);
    in.coord_count = @intCast(@min(8, (fvf & F.tex_count_mask) >> F.tex_count_shift));
    for (0..in.coord_count) |i| {
        in.coord_size[i] = coordSize(fvf, i);
        in.coords[i] = put(memory, &at, 4 * @as(usize, in.coord_size[i]), stride);
    }
    return .{ .input = in, .size = size };
}

fn coordSize(fvf: u32, i: usize) u8 {
    return switch (fvf >> @intCast(16 + 2 * i) & 3) {
        0 => 2,
        1 => 3,
        2 => 4,
        else => 1,
    };
}

pub fn strideOf(fvf: u32) usize {
    const F = t.FVF;
    const kind = fvf & F.position_mask;
    var n: usize = if (kind == 0) 0 else if (kind == F.xyzrhw) 16 else 12;
    if (kind >= F.xyzb1) n += 4 * @as(usize, (kind - F.xyzrhw) / 2);
    if (fvf & F.normal != 0) n += 12;
    if (fvf & F.reserved1 != 0) n += 4;
    if (fvf & F.diffuse != 0) n += 4;
    if (fvf & F.specular != 0) n += 4;
    for (0..@min(8, (fvf & F.tex_count_mask) >> F.tex_count_shift)) |i| n += 4 * @as(usize, coordSize(fvf, i));
    return n;
}

// Clip-space vertex with outcodes
const Clipped = struct { p: V4, v: [raster.max_varyings]V4, out: u32 };

const near = 1 << 0;
const beyond = 1 << 1;
const left = 1 << 2;
const right = 1 << 3;
const bottom = 1 << 4;
const top = 1 << 5;
const behind = 1 << 6; // w <= 0
const user0 = 1 << 8;

pub const Backend = @import("gpu.zig").Backend;
pub const max_lights = 8;
pub const max_planes = 6;

pub const Device = struct {
    a: std.mem.Allocator,
    r: raster.Raster,
    rs: [RS.count]u32,
    tss: [raster.max_stages][TSS.count]u32,
    textures: [raster.max_stages]?*const tx.Texture = @splat(null),
    world: [4]Matrix = @splat(t.identity),
    view: Matrix = t.identity,
    projection: Matrix = t.identity,
    texture_matrix: [raster.max_stages]Matrix = @splat(t.identity),
    viewport: Viewport = .{},
    material: Material = .{},
    lights: std.ArrayListUnmanaged(struct { light: Light, on: bool }) = .empty,
    planes: [max_planes]V4 = @splat(@splat(0)),
    target: ?raster.Target = null,
    depth: ?raster.Depth = null,
    cache: std.ArrayListUnmanaged(Clipped) = .empty,
    current: ?*const raster.State = null, // cached raster state (null: rebuild)
    drawn: u64 = 0, // triangles, for GetInfo and tests

    pub fn init(a: std.mem.Allocator) Device {
        var d: Device = .{ .a = a, .r = .init(a), .rs = @splat(0), .tss = undefined };
        d.defaults();
        return d;
    }

    pub fn deinit(d: *Device) void {
        d.r.deinit();
        d.cache.deinit(d.a);
        d.lights.deinit(d.a);
    }

    fn defaults(d: *Device) void {
        const s = &d.rs;
        s[RS.FILLMODE] = t.FILL.solid;
        s[RS.SHADEMODE] = t.SHADE.gouraud;
        s[RS.ZWRITEENABLE] = 1;
        s[RS.LASTPIXEL] = 1;
        s[RS.SRCBLEND] = t.BLEND.one;
        s[RS.DESTBLEND] = t.BLEND.zero;
        s[RS.CULLMODE] = t.CULL.ccw;
        s[RS.ZFUNC] = t.CMP.less_equal;
        s[RS.ALPHAFUNC] = t.CMP.always;
        s[RS.FOGEND] = @bitCast(@as(f32, 1));
        s[RS.FOGDENSITY] = @bitCast(@as(f32, 1));
        s[RS.STENCILFAIL] = 1;
        s[RS.STENCILZFAIL] = 1;
        s[RS.STENCILPASS] = 1;
        s[RS.STENCILFUNC] = t.CMP.always;
        s[RS.STENCILMASK] = 0xFFFFFFFF;
        s[RS.STENCILWRITEMASK] = 0xFFFFFFFF;
        s[RS.TEXTUREFACTOR] = 0xFFFFFFFF;
        s[RS.CLIPPING] = 1;
        s[RS.LIGHTING] = 1;
        s[RS.COLORVERTEX] = 1;
        s[RS.LOCALVIEWER] = 1;
        s[RS.DIFFUSEMATERIALSOURCE] = 1;
        s[RS.SPECULARMATERIALSOURCE] = 2;
        for (&d.tss, 0..) |*g, i| {
            g.* = @splat(0);
            g[TSS.COLOROP] = if (i == 0) t.TOP.modulate else t.TOP.disable;
            g[TSS.COLORARG1] = t.TA.texture;
            g[TSS.COLORARG2] = t.TA.current;
            g[TSS.ALPHAOP] = if (i == 0) t.TOP.select_arg1 else t.TOP.disable;
            g[TSS.ALPHAARG1] = t.TA.texture;
            g[TSS.ALPHAARG2] = t.TA.current;
            g[TSS.TEXCOORDINDEX] = @intCast(i);
            g[TSS.ADDRESS] = t.ADDRESS.wrap;
            g[TSS.ADDRESSU] = t.ADDRESS.wrap;
            g[TSS.ADDRESSV] = t.ADDRESS.wrap;
            g[TSS.MAGFILTER] = 1;
            g[TSS.MINFILTER] = 1;
            g[TSS.MIPFILTER] = 1;
            g[TSS.MAXANISOTROPY] = 1;
        }
    }

    // Rebuilds the raster state at the next draw
    pub fn changed(d: *Device) void {
        d.current = null;
    }

    pub fn flush(d: *Device) void {
        d.r.flush();
        d.current = null; // it was in the rasterizer arena
    }

    pub fn submit(d: *Device) void {
        d.r.submit();
        d.current = null;
    }

    pub fn setTarget(d: *Device, target: ?raster.Target, depth: ?raster.Depth) void {
        d.flush();
        d.target = target;
        d.depth = depth;
    }

    fn area(d: *const Device) raster.Rect {
        const w: i32 = if (d.target) |g| g.w else if (d.depth) |z| z.w else 0;
        const h: i32 = if (d.target) |g| g.h else if (d.depth) |z| z.h else 0;
        const v = d.viewport;
        var r: raster.Rect = .{
            .x0 = @intCast(@min(v.x, 1 << 20)),
            .y0 = @intCast(@min(v.y, 1 << 20)),
            .x1 = @intCast(@min(@as(u64, v.x) + v.w, @as(u64, @intCast(w)))),
            .y1 = @intCast(@min(@as(u64, v.y) + v.h, @as(u64, @intCast(h)))),
        };
        if (d.depth) |z| {
            r.x1 = @min(r.x1, z.w);
            r.y1 = @min(r.y1, z.h);
        }
        return r;
    }

    // rects: empty clears the whole viewport
    pub fn clear(d: *Device, rects: []const raster.Rect, flags: u32, color: u32, z: f32, stencil: u32) void {
        const all = d.area();
        const with_z = d.depth != null;
        d.current = null;
        d.r.submit();
        const lazy = if (d.r.gpu) |g| g.clear == null else false;
        if (lazy and rects.len == 0) if (d.target) |g| {
            d.r.cleared = .{ .target = g, .area = all, .color = if (flags & t.CLEAR.target != 0) color else null };
            return;
        };
        const whole = [1]raster.Rect{all};
        for (if (rects.len == 0) &whole else rects) |q| d.r.clear(&.{
            .target = d.target,
            .depth = d.depth,
            .area = .{ .x0 = @max(q.x0, all.x0), .y0 = @max(q.y0, all.y0), .x1 = @min(q.x1, all.x1), .y1 = @min(q.y1, all.y1) },
            .color = if (flags & t.CLEAR.target != 0) color else null,
            .z = if (with_z and flags & t.CLEAR.zbuffer != 0) z else null,
            .stencil = if (with_z and flags & t.CLEAR.stencil != 0) stencil else null,
        });
    }

    // RASTER STATE

    inline fn on(d: *const Device, i: usize) bool {
        return d.rs[i] != 0;
    }

    fn state(d: *Device) !*const raster.State {
        if (d.current) |c| return c;
        const s = &d.rs;
        var o: raster.State = .{ .target = d.target, .depth = d.depth, .clip = d.area() };
        o.z_test = s[RS.ZENABLE] != 0 and d.depth != null;
        o.z_write = d.on(RS.ZWRITEENABLE);
        o.z_func = s[RS.ZFUNC];
        o.z_bias = @as(f32, @floatFromInt(@min(s[RS.ZBIAS], 16))) * (1.0 / 65536.0);
        if (d.on(RS.STENCILENABLE)) if (d.depth) |z| if (z.f == .d24s8) {
            o.stencil = .{ .func = s[RS.STENCILFUNC], .ref = s[RS.STENCILREF] & 255, .mask = s[RS.STENCILMASK] & 255, .write = s[RS.STENCILWRITEMASK], .fail = s[RS.STENCILFAIL], .zfail = s[RS.STENCILZFAIL], .pass = s[RS.STENCILPASS] };
        };
        if (d.on(RS.ALPHATESTENABLE) and s[RS.ALPHAFUNC] != t.CMP.always) o.alpha_test = .{ .func = s[RS.ALPHAFUNC], .ref = @floatFromInt(s[RS.ALPHAREF] & 255) };
        if (d.on(RS.ALPHABLENDENABLE) and !(s[RS.SRCBLEND] == t.BLEND.one and s[RS.DESTBLEND] == t.BLEND.zero)) o.blend = .{ .src = s[RS.SRCBLEND], .dst = s[RS.DESTBLEND] };
        o.color_key = d.on(RS.COLORKEYENABLE);
        o.dither = d.on(RS.DITHERENABLE);
        o.specular = d.on(RS.SPECULARENABLE);
        if (d.on(RS.FOGENABLE)) o.fog = .{
            .mode = s[RS.FOGTABLEMODE],
            .color = t.color(s[RS.FOGCOLOR]),
            .start = t.asFloat(s[RS.FOGSTART]),
            .end = t.asFloat(s[RS.FOGEND]),
            .density = t.asFloat(s[RS.FOGDENSITY]),
            .w_based = d.projection[2][3] != 0 or d.projection[3][3] != 1,
        };
        o.factor = t.color(s[RS.TEXTUREFACTOR]);
        for (0..raster.max_stages) |i| {
            const g = &d.tss[i];
            if (g[TSS.COLOROP] == t.TOP.disable or g[TSS.COLOROP] == 0) break;
            const q = &o.stages[i];
            q.color = .{ .op = g[TSS.COLOROP], .arg1 = g[TSS.COLORARG1], .arg2 = g[TSS.COLORARG2] };
            q.alpha = .{ .op = @max(1, g[TSS.ALPHAOP]), .arg1 = g[TSS.ALPHAARG1], .arg2 = g[TSS.ALPHAARG2] };
            q.coord = @intCast(i);
            const flags = g[TSS.TEXTURETRANSFORMFLAGS];
            if (flags & 256 != 0) q.projected = @intCast(std.math.clamp(flags & 7, 2, 4));
            for (0..4) |k| q.bump[k] = t.asFloat(g[TSS.BUMPENVMAT00 + k]);
            q.lum_scale = t.asFloat(g[TSS.BUMPENVLSCALE]);
            q.lum_offset = t.asFloat(g[TSS.BUMPENVLOFFSET]);
            if (d.textures[i]) |x| if (x.levels > 0) {
                const mag = g[TSS.MAGFILTER];
                q.sampler = .{
                    .tex = x,
                    .address = .{ g[TSS.ADDRESSU], g[TSS.ADDRESSV] },
                    .border = g[TSS.BORDERCOLOR],
                    .mag_linear = mag >= 2,
                    .min_linear = g[TSS.MINFILTER] >= 2,
                    .mip = switch (g[TSS.MIPFILTER]) {
                        2 => .point,
                        3 => .linear,
                        else => .none,
                    },
                    .bias = t.asFloat(g[TSS.MIPMAPLODBIAS]),
                    .max_level = g[TSS.MAXMIPLEVEL],
                };
                if (x.cube) q.sampler.?.address = .{ t.ADDRESS.clamp, t.ADDRESS.clamp };
            };
            // without a texture, operations on it pass the color on:
            if (q.sampler == null) {
                if (asks(q.color)) q.color = .{ .op = t.TOP.select_arg1, .arg1 = t.TA.current };
                if (asks(q.alpha)) q.alpha = .{ .op = t.TOP.select_arg1, .arg1 = t.TA.current };
            }
            o.stage_count = @intCast(i + 1);
        }
        o.varyings = 2 + o.stage_count;
        d.current = try d.r.keep(o);
        return d.current.?;
    }

    // Does the operation read the texture?
    fn asks(o: raster.Op) bool {
        if (o.op == t.TOP.disable) return false;
        if (o.op >= t.TOP.bump_env_map) return true;
        return o.arg1 & 0xF == t.TA.texture and o.op != t.TOP.select_arg2 or o.arg2 & 0xF == t.TA.texture and o.op != t.TOP.select_arg1;
    }

    // DRAWING

    pub fn draw(d: *Device, kind: u32, in: *const Input, first: usize, count: usize, indices: ?[]align(1) const u16) !void {
        if (d.target == null and d.depth == null) return;
        const s = try d.state();
        if (s.clip.x0 >= s.clip.x1 or s.clip.y0 >= s.clip.y1) return;
        const g = try Geometry.of(d, in, s);
        try d.cache.resize(d.a, count);
        for (d.cache.items, 0..) |*c, i| c.* = g.vertex(first + i);
        const n = if (indices) |x| x.len else count;
        const P = t.PRIM;
        const at = struct {
            fn at(q: *Device, x: ?[]align(1) const u16, i: usize) ?*const Clipped {
                const k: usize = if (x) |y| y[i] else i;
                return if (k < q.cache.items.len) &q.cache.items[k] else null;
            }
        }.at;
        var i: usize = 0;
        switch (kind) {
            P.points => while (i < n) : (i += 1) try g.point(at(d, indices, i) orelse continue),
            P.lines => while (i + 1 < n) : (i += 2) try g.line(at(d, indices, i) orelse continue, at(d, indices, i + 1) orelse continue),
            P.line_strip => while (i + 1 < n) : (i += 1) try g.line(at(d, indices, i) orelse continue, at(d, indices, i + 1) orelse continue),
            P.triangles => while (i + 2 < n) : (i += 3) try g.triangle(at(d, indices, i) orelse continue, at(d, indices, i + 1) orelse continue, at(d, indices, i + 2) orelse continue, false),
            P.triangle_strip => while (i + 2 < n) : (i += 1) try g.triangle(at(d, indices, i) orelse continue, at(d, indices, i + 1) orelse continue, at(d, indices, i + 2) orelse continue, i & 1 != 0),
            P.triangle_fan => while (i + 2 < n) : (i += 1) {
                // flat color from the second vertex, not the hub:
                try g.fan(at(d, indices, i + 1) orelse continue, at(d, indices, i + 2) orelse continue, at(d, indices, 0) orelse continue);
            },
            else => return error.Primitive,
        }
        if (d.r.full) d.submit();
    }

    // One vertex transformed and lit, for ProcessVertices
    pub fn process(d: *Device, in: *const Input, i: usize, lit: bool) !Vertex {
        var g = try Geometry.of(d, in, null);
        g.lit = g.lit and lit;
        const c = g.vertex(i);
        return g.screen(&c);
    }
};

// Per-draw transform, lighting, and clipping setup
const Geometry = struct {
    d: *Device,
    s: ?*const raster.State,
    in: *const Input,
    eye: [4]Matrix, // world to view, for each weight
    full: Matrix,
    normal: Matrix,
    lit: bool,
    blend: usize, // extra blend matrices
    fog: u32,
    lights: [max_lights]Lit = undefined,
    light_count: usize = 0,
    ambient: V4,
    center: V4,
    scale: V4,
    coords: usize,
    planes: [max_planes]V4 = undefined,
    plane_count: usize = 0,
    check: bool,

    const Lit = struct { l: Light, position: V4, direction: V4, cos_half_theta: f32, cos_half_phi: f32 };

    fn of(d: *Device, in: *const Input, s: ?*const raster.State) !Geometry {
        const v = d.viewport;
        const w: f32 = @floatFromInt(v.w);
        const h: f32 = @floatFromInt(v.h);
        var g: Geometry = .{
            .d = d,
            .s = s,
            .in = in,
            .eye = undefined,
            .full = undefined,
            .normal = undefined,
            .lit = d.on(RS.LIGHTING) and !in.rhw and in.normal.at != null or d.on(RS.LIGHTING) and !in.rhw,
            .blend = @min(d.rs[RS.VERTEXBLEND], 3),
            .fog = if (d.on(RS.FOGENABLE) and d.rs[RS.FOGTABLEMODE] == t.FOG.none) d.rs[RS.FOGVERTEXMODE] else t.FOG.none,
            .ambient = t.color(d.rs[RS.AMBIENT]),
            .center = .{ @as(f32, @floatFromInt(v.x)) + w / 2, @as(f32, @floatFromInt(v.y)) + h / 2, v.min_z, 0 },
            .scale = .{ w / 2, -h / 2, v.max_z - v.min_z, 1 },
            .coords = if (s) |x| x.stage_count else in.coord_count,
            .check = d.on(RS.CLIPPING),
        };
        if (in.rhw) return g;
        if (in.weight_count == 0) g.blend = 0;
        for (0..g.blend + 1) |i| g.eye[i] = t.mul(&d.world[i], &d.view);
        g.full = t.mul(&g.eye[0], &d.projection);
        // normals use the inverse transpose:
        const inv = t.inverse(&g.eye[0]) orelse t.identity;
        for (0..3) |i| for (0..4) |j| {
            g.normal[i][j] = if (j < 3) inv[j][i] else 0;
        };
        g.normal[3] = .{ 0, 0, 0, 0 };
        if (g.lit) {
            g.ambient[3] = 0;
            for (d.lights.items) |*e| {
                if (!e.on or g.light_count == max_lights) continue;
                const l = e.light;
                var dir = t.transform(.{ l.direction[0], l.direction[1], l.direction[2], 0 }, &d.view);
                dir[3] = 0;
                g.lights[g.light_count] = .{
                    .l = l,
                    .position = t.transform(.{ l.position[0], l.position[1], l.position[2], 1 }, &d.view),
                    .direction = t.normalize(dir),
                    .cos_half_theta = @cos(l.theta / 2),
                    .cos_half_phi = @cos(l.phi / 2),
                };
                g.light_count += 1;
            }
        }
        // user clip planes, from world into clip space:
        const wanted = d.rs[RS.CLIPPLANEENABLE];
        if (wanted != 0) {
            const vp = t.mul(&d.view, &d.projection);
            if (t.inverse(&vp)) |i| for (0..max_planes) |k| {
                if (wanted >> @intCast(k) & 1 == 0) continue;
                const p = d.planes[k];
                var q: V4 = undefined;
                for (0..4) |r| q[r] = @reduce(.Add, @as(V4, i[r]) * p);
                g.planes[g.plane_count] = q;
                g.plane_count += 1;
            };
        }
        return g;
    }

    fn vertex(g: *const Geometry, i: usize) Clipped {
        const d = g.d;
        const in = g.in;
        var c: Clipped = undefined;
        c.out = 0;
        c.v[1] = .{ 0, 0, 0, 1 };
        if (in.rhw) {
            const q = in.position.floats(i, 4);
            c.p = q; // on the screen already
            c.v[0] = if (in.diffuse.at != null) t.color(in.diffuse.word(i)) else @splat(1);
            if (in.specular.at != null) c.v[1] = t.color(in.specular.word(i));
            for (0..g.coords) |k| c.v[2 + k] = g.coord(i, k);
            return c;
        }
        const q = in.position.floats(i, 3);
        const p: V4 = .{ q[0], q[1], q[2], 1 };
        var eye: V4 = undefined;
        if (g.blend == 0) {
            eye = t.transform(p, &g.eye[0]);
            c.p = t.transform(p, &g.full);
        } else {
            eye = @splat(0);
            var rest: f32 = 1;
            for (0..g.blend + 1) |k| {
                const at: Data = .{ .at = in.weights.at.? + 4 * k, .stride = in.weights.stride };
                const weight = if (k < g.blend and k < in.weight_count) at.floats(i, 1)[0] else rest;
                rest -= weight;
                eye += t.transform(p, &g.eye[k]) * @as(V4, @splat(weight));
            }
            c.p = t.transform(eye, &d.projection);
        }
        var n: V4 = @splat(0);
        if (in.normal.at != null) {
            const m = in.normal.floats(i, 3);
            n = t.transform(.{ m[0], m[1], m[2], 0 }, &g.normal);
            n[3] = 0;
            if (d.on(RS.NORMALIZENORMALS)) n = t.normalize(n);
        }
        if (g.lit) {
            g.light(i, eye, n, &c);
        } else {
            c.v[0] = if (in.diffuse.at != null) t.color(in.diffuse.word(i)) else @splat(1);
            if (in.specular.at != null) c.v[1] = t.color(in.specular.word(i));
        }
        if (d.on(RS.FOGENABLE) and g.fog != t.FOG.none) c.v[1][3] = g.fogged(eye);
        for (0..g.coords) |k| c.v[2 + k] = g.texture(i, k, eye, n);
        // outcodes:
        const w = c.p[3];
        if (c.p[2] < 0) c.out |= near;
        if (c.p[2] > w) c.out |= beyond;
        if (c.p[0] < -w) c.out |= left;
        if (c.p[0] > w) c.out |= right;
        if (c.p[1] < -w) c.out |= bottom;
        if (c.p[1] > w) c.out |= top;
        if (w <= 0) c.out |= behind;
        for (g.planes[0..g.plane_count], 0..) |pl, k| {
            if (@reduce(.Add, pl * c.p) < 0) c.out |= @as(u32, user0) << @intCast(k);
        }
        return c;
    }

    fn fogged(g: *const Geometry, eye: V4) f32 {
        const s = &g.d.rs;
        const z = if (s[RS.RANGEFOGENABLE] != 0) @sqrt(t.dot3(eye, eye)) else @abs(eye[2]);
        const f = switch (g.fog) {
            t.FOG.linear => blk: {
                const a = t.asFloat(s[RS.FOGSTART]);
                const b = t.asFloat(s[RS.FOGEND]);
                break :blk if (a == b) 1 else (b - z) / (b - a);
            },
            t.FOG.exp => @exp(-z * t.asFloat(s[RS.FOGDENSITY])),
            else => blk: {
                const q = z * t.asFloat(s[RS.FOGDENSITY]);
                break :blk @exp(-q * q);
            },
        };
        return std.math.clamp(f, 0, 1);
    }

    // LIGHTING

    fn source(g: *const Geometry, i: usize, which: usize, material: [4]f32) V4 {
        if (g.d.rs[RS.COLORVERTEX] != 0) switch (g.d.rs[which]) {
            1 => if (g.in.diffuse.at != null) return t.color(g.in.diffuse.word(i)),
            2 => if (g.in.specular.at != null) return t.color(g.in.specular.word(i)),
            else => {},
        };
        return material;
    }

    fn light(g: *const Geometry, i: usize, eye: V4, n: V4, c: *Clipped) void {
        const d = g.d;
        const m = &d.material;
        const diffuse = g.source(i, RS.DIFFUSEMATERIALSOURCE, m.diffuse);
        const specular = g.source(i, RS.SPECULARMATERIALSOURCE, m.specular);
        const ambient = g.source(i, RS.AMBIENTMATERIALSOURCE, m.ambient);
        const emissive = g.source(i, RS.EMISSIVEMATERIALSOURCE, m.emissive);
        var sum_a = g.ambient;
        var sum_d: V4 = @splat(0);
        var sum_s: V4 = @splat(0);
        const shiny = d.on(RS.SPECULARENABLE);
        for (g.lights[0..g.light_count]) |*e| {
            const l = &e.l;
            var to: V4 = -e.direction;
            var k: f32 = 1;
            if (l.kind != 3) {
                to = e.position - eye;
                to[3] = 0;
                const far = @sqrt(t.dot3(to, to));
                if (far > l.range) continue;
                if (far > 0) to /= @splat(far);
                const by = l.attenuation0 + l.attenuation1 * far + l.attenuation2 * far * far;
                k = if (by > 0) 1 / by else 1;
                if (l.kind == 2) {
                    const rho = -t.dot3(to, e.direction);
                    if (rho <= e.cos_half_phi) continue;
                    if (rho < e.cos_half_theta) {
                        const q = (rho - e.cos_half_phi) / (e.cos_half_theta - e.cos_half_phi);
                        k *= if (l.falloff == 1 or l.falloff == 0) (if (l.falloff == 0) 1 else q) else std.math.pow(f32, q, l.falloff);
                    }
                }
            }
            const kv: V4 = @splat(k);
            sum_a += @as(V4, l.ambient) * kv;
            const nl = t.dot3(n, to);
            if (nl <= 0) continue;
            sum_d += @as(V4, l.diffuse) * @as(V4, @splat(nl)) * kv;
            if (shiny and m.power > 0) {
                const back: V4 = if (d.on(RS.LOCALVIEWER)) t.normalize(.{ -eye[0], -eye[1], -eye[2], 0 }) else .{ 0, 0, -1, 0 };
                const h = t.normalize(to + back);
                const nh = t.dot3(n, h);
                if (nh > 0) sum_s += @as(V4, l.specular) * @as(V4, @splat(std.math.pow(f32, nh, m.power))) * kv;
            }
        }
        const zero: V4 = @splat(0);
        const ones: V4 = @splat(1);
        var out = emissive + ambient * sum_a + diffuse * sum_d;
        out[3] = diffuse[3];
        c.v[0] = @min(@max(out, zero), ones);
        var shine = @min(@max(specular * sum_s, zero), ones);
        shine[3] = 1;
        c.v[1] = shine;
    }

    // TEXTURE COORDINATES: from the vertex or generated from the
    // camera-space position, normal, or reflection, then transformed
    // by the stage matrix

    fn coord(g: *const Geometry, i: usize, stage: usize) V4 {
        const k = g.d.tss[stage][TSS.TEXCOORDINDEX] & 0xFFFF;
        var o: V4 = .{ 0, 0, 0, 1 };
        if (k >= g.in.coord_count) return o;
        const p = g.in.coords[k];
        const n = g.in.coord_size[k];
        const f: [*]align(1) const f32 = @ptrCast(p.at.? + i * p.stride);
        for (0..n) |j| o[j] = f[j];
        return o;
    }

    fn texture(g: *const Geometry, i: usize, stage: usize, eye: V4, n: V4) V4 {
        const s = &g.d.tss[stage];
        const flags = s[TSS.TEXTURETRANSFORMFLAGS] & 0xFF;
        var o: V4 = undefined;
        switch (s[TSS.TEXCOORDINDEX] >> 16) {
            0 => {
                o = g.coord(i, stage);
                // a matrix takes 2 coordinates as (u, v, 1):
                const k = s[TSS.TEXCOORDINDEX] & 0xFFFF;
                if (flags != 0 and k < g.in.coord_count and g.in.coord_size[k] < 4) o[g.in.coord_size[k]] = 1;
            },
            1 => o = .{ n[0], n[1], n[2], 1 },
            2 => o = .{ eye[0], eye[1], eye[2], 1 },
            else => {
                const e = t.normalize(.{ eye[0], eye[1], eye[2], 0 });
                const q = e - n * @as(V4, @splat(2 * t.dot3(e, n)));
                o = .{ q[0], q[1], q[2], 1 };
            },
        }
        if (flags != 0) o = t.transform(o, &g.d.texture_matrix[stage]);
        return o;
    }

    // CLIPPING

    fn screen(g: *const Geometry, c: *const Clipped) Vertex {
        if (g.in.rhw) return .{ .x = c.p[0], .y = c.p[1], .z = c.p[2], .rhw = c.p[3], .v = c.v };
        const rhw = 1 / c.p[3];
        const q = c.p * @as(V4, @splat(rhw)) * g.scale + g.center;
        return .{ .x = q[0], .y = q[1], .z = q[2], .rhw = rhw, .v = c.v };
    }

    fn flat(g: *const Geometry) bool {
        return g.d.rs[RS.SHADEMODE] == t.SHADE.flat;
    }

    fn like(c: *const Clipped, first: *const Clipped) Clipped {
        var o = c.*;
        o.v[0] = first.v[0];
        const fog = o.v[1][3];
        o.v[1] = first.v[1];
        o.v[1][3] = fog;
        return o;
    }

    fn triangle(g: *const Geometry, a: *const Clipped, b: *const Clipped, c: *const Clipped, odd: bool) !void {
        if (a.out & b.out & c.out != 0) return;
        if (g.flat()) {
            const b2 = like(b, a);
            const c2 = like(c, a);
            return if (odd) g.clipped(a, &c2, &b2) else g.clipped(a, &b2, &c2);
        }
        return if (odd) g.clipped(a, c, b) else g.clipped(a, b, c);
    }

    // Flat color from b, the first vertex after the hub
    fn fan(g: *const Geometry, b: *const Clipped, c: *const Clipped, hub: *const Clipped) !void {
        if (b.out & c.out & hub.out != 0) return;
        if (g.flat()) {
            const c2 = like(c, b);
            const h2 = like(hub, b);
            return g.clipped(&h2, b, &c2);
        }
        return g.clipped(hub, b, c);
    }

    // Guard band, in viewports: the rasterizer clips within it
    const guard: f32 = 8;

    fn clipped(g: *const Geometry, a: *const Clipped, b: *const Clipped, c: *const Clipped) !void {
        const any = a.out | b.out | c.out;
        if (g.in.rhw or any == 0) return g.finish(&.{ g.screen(a), g.screen(b), g.screen(c) });
        // Sutherland-Hodgman, one plane at a time:
        var one: [24]Clipped = undefined;
        var two: [24]Clipped = undefined;
        one[0] = a.*;
        one[1] = b.*;
        one[2] = c.*;
        var in: []Clipped = one[0..3];
        var out: *[24]Clipped = &two;
        const sides = [_]struct { bit: u32, p: V4 }{
            .{ .bit = near | behind, .p = .{ 0, 0, 1, 0 } },
            .{ .bit = behind, .p = .{ 0, 0, 0, 1 } },
            .{ .bit = beyond, .p = .{ 0, 0, -1, 1 } },
            .{ .bit = left | behind, .p = .{ 1, 0, 0, guard } },
            .{ .bit = right | behind, .p = .{ -1, 0, 0, guard } },
            .{ .bit = bottom | behind, .p = .{ 0, 1, 0, guard } },
            .{ .bit = top | behind, .p = .{ 0, -1, 0, guard } },
        };
        for (sides) |e| if (any & e.bit != 0) {
            const eps: f32 = if (e.p[3] == 1 and e.p[2] == 0) 1e-6 else 0;
            in = cut(in, out, e.p, eps);
            if (in.len < 3) return;
            out = if (out == &two) &one else &two;
        };
        for (g.planes[0..g.plane_count], 0..) |p, k| if (any & (@as(u32, user0) << @intCast(k)) != 0) {
            in = cut(in, out, p, 0);
            if (in.len < 3) return;
            out = if (out == &two) &one else &two;
        };
        const hub = g.screen(&in[0]);
        var last = g.screen(&in[1]);
        for (in[2..]) |*v| {
            const next = g.screen(v);
            try g.finish(&.{ hub, last, next });
            last = next;
        }
    }

    fn cut(in: []const Clipped, out: *[24]Clipped, p: V4, eps: f32) []Clipped {
        var n: usize = 0;
        var prev = &in[in.len - 1];
        var dp = @reduce(.Add, p * prev.p) - eps;
        for (in) |*v| {
            const dv = @reduce(.Add, p * v.p) - eps;
            if ((dp >= 0) != (dv >= 0)) {
                out[n] = between(prev, v, dp / (dp - dv));
                n += 1;
            }
            if (dv >= 0) {
                out[n] = v.*;
                n += 1;
            }
            prev = v;
            dp = dv;
        }
        return out[0..n];
    }

    fn between(a: *const Clipped, b: *const Clipped, k: f32) Clipped {
        const f: V4 = @splat(k);
        var o: Clipped = undefined;
        o.p = a.p + (b.p - a.p) * f;
        for (&o.v, a.v, b.v) |*q, x, y| q.* = x + (y - x) * f;
        o.out = 0;
        return o;
    }

    fn fits(v: *const Vertex) bool {
        // NaN fails too:
        return @abs(v.x) < 32000 and @abs(v.y) < 32000;
    }

    fn finish(g: *const Geometry, v: *const [3]Vertex) !void {
        for (v) |*x| if (!fits(x)) return;
        const area = (v[1].x - v[0].x) * (v[2].y - v[0].y) - (v[2].x - v[0].x) * (v[1].y - v[0].y);
        // area > 0 is clockwise on the screen:
        switch (g.d.rs[RS.CULLMODE]) {
            t.CULL.cw => if (area > 0) return,
            t.CULL.ccw => if (area < 0) return,
            else => {},
        }
        g.d.drawn += 1;
        const s = g.s.?;
        switch (g.d.rs[RS.FILLMODE]) {
            t.FILL.point => for (v) |*x| try g.d.r.point(s, x),
            t.FILL.wireframe => for (0..3) |i| try g.d.r.line(s, &v[i], &v[(i + 1) % 3], false),
            else => try g.d.r.triangle(s, &v[0], &v[1], &v[2]),
        }
    }

    fn line(g: *const Geometry, a0: *const Clipped, b0: *const Clipped) !void {
        if (a0.out & b0.out != 0) return;
        var a = a0.*;
        var b = if (g.flat()) like(b0, a0) else b0.*;
        if (!g.in.rhw and (a.out | b.out) != 0) {
            const sides = [_]V4{ .{ 0, 0, 1, 0 }, .{ 0, 0, 0, 1 }, .{ 0, 0, -1, 1 }, .{ 1, 0, 0, 1 }, .{ -1, 0, 0, 1 }, .{ 0, 1, 0, 1 }, .{ 0, -1, 0, 1 } };
            for (sides, 0..) |p, i| if (!cutLine(&a, &b, p, if (i == 1) 1e-6 else 0)) return;
            for (g.planes[0..g.plane_count]) |p| if (!cutLine(&a, &b, p, 0)) return;
        }
        const x = g.screen(&a);
        const y = g.screen(&b);
        if (!fits(&x) or !fits(&y)) return;
        try g.d.r.line(g.s.?, &x, &y, g.d.on(RS.LASTPIXEL));
    }

    fn cutLine(a: *Clipped, b: *Clipped, p: V4, eps: f32) bool {
        const da = @reduce(.Add, p * a.p) - eps;
        const db = @reduce(.Add, p * b.p) - eps;
        if (da < 0 and db < 0) return false;
        if (da < 0) a.* = between(a, b, da / (da - db)) else if (db < 0) b.* = between(a, b, da / (da - db));
        return true;
    }

    fn point(g: *const Geometry, a: *const Clipped) !void {
        if (a.out != 0) return;
        const x = g.screen(a);
        if (!fits(&x)) return;
        try g.d.r.point(g.s.?, &x);
    }
};
