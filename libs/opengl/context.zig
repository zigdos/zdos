// AN OPENGL CONTEXT: state and vertices; libs/d3d draws the pixels
const std = @import("std");
const dev = @import("../d3d/device.zig");
pub const textures = @import("textures.zig");
pub const raster = dev.raster;
const tx = dev.tx;
const t = dev.t;
const V4 = t.V4;
const TOP = t.TOP;
const TA = t.TA;

pub const units = 4;
pub const max_lights = 8;
pub const max_planes = 6;
pub const max_size = 4096;
pub const max_depth = 512; // and width and height of volumes
pub const Matrix = [16]f32; // by columns

pub const identity: Matrix = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };

pub const Error = struct {
    pub const invalid_enum = 0x500;
    pub const invalid_value = 0x501;
    pub const invalid_operation = 0x502;
    pub const stack_overflow = 0x503;
    pub const stack_underflow = 0x504;
    pub const out_of_memory = 0x505;
};

pub const Cap = enum { alpha_test, auto_normal, blend, color_material, cull_face, depth_test, dither, fog, light0, light1, light2, light3, light4, light5, light6, light7, lighting, line_smooth, line_stipple, logic_op, normalize, point_smooth, offset_fill, offset_line, offset_point, polygon_smooth, polygon_stipple, rescale_normal, scissor, stencil, stencil_two_side, color_sum, plane0, plane1, plane2, plane3, plane4, plane5, multisample };

pub fn capOf(e: u32) ?Cap {
    return switch (e) {
        0xBC0 => .alpha_test,
        0xD80 => .auto_normal,
        0xBE2 => .blend,
        0xB57 => .color_material,
        0xB44 => .cull_face,
        0xB71 => .depth_test,
        0xBD0 => .dither,
        0xB60 => .fog,
        0x4000...0x4007 => @enumFromInt(@intFromEnum(Cap.light0) + e - 0x4000),
        0xB50 => .lighting,
        0xB20 => .line_smooth,
        0xB24 => .line_stipple,
        0xBF1, 0xBF2 => .logic_op,
        0xBA1 => .normalize,
        0xB10 => .point_smooth,
        0x8037 => .offset_fill,
        0x2A02 => .offset_line,
        0x2A01 => .offset_point,
        0xB41 => .polygon_smooth,
        0xB42 => .polygon_stipple,
        0x803A => .rescale_normal,
        0xC11 => .scissor,
        0xB90 => .stencil,
        0x8910 => .stencil_two_side,
        0x8458 => .color_sum,
        0x3000...0x3005 => @enumFromInt(@intFromEnum(Cap.plane0) + e - 0x3000),
        0x809D => .multisample,
        else => null,
    };
}

pub const Light = struct {
    ambient: V4 = .{ 0, 0, 0, 1 },
    diffuse: V4 = .{ 0, 0, 0, 1 },
    specular: V4 = .{ 0, 0, 0, 1 },
    position: V4 = .{ 0, 0, 1, 0 }, // eye space
    direction: V4 = .{ 0, 0, -1, 0 },
    exponent: f32 = 0,
    cutoff: f32 = 180,
    attenuation: [3]f32 = .{ 1, 0, 0 },
};

pub const Material = struct {
    ambient: V4 = .{ 0.2, 0.2, 0.2, 1 },
    diffuse: V4 = .{ 0.8, 0.8, 0.8, 1 },
    specular: V4 = .{ 0, 0, 0, 1 },
    emission: V4 = .{ 0, 0, 0, 1 },
    shininess: f32 = 0,
};

pub const Gen = struct { on: bool = false, mode: u32 = 0x2400, object: V4 = @splat(0), eye: V4 = @splat(0) };

pub const Unit = struct {
    on: [4]bool = @splat(false), // 1D, 2D, 3D, cube map
    bound: [4]u32 = @splat(0),
    mode: u32 = 0x2100,
    color: V4 = @splat(0),
    bias: f32 = 0,
    combine: [2]u32 = .{ 0x2100, 0x2100 }, // color, alpha
    source: [2][3]u32 = @splat(.{ 0x1702, 0x8578, 0x8576 }),
    operand: [2][3]u32 = .{ .{ 0x300, 0x300, 0x302 }, .{ 0x302, 0x302, 0x302 } },
    scale: [2]f32 = @splat(1),
    gen: [4]Gen = .{ .{ .object = .{ 1, 0, 0, 0 }, .eye = .{ 1, 0, 0, 0 } }, .{ .object = .{ 0, 1, 0, 0 }, .eye = .{ 0, 1, 0, 0 } }, .{}, .{} },
};

pub const StencilSide = struct { func: u32 = 0x207, ref: i32 = 0, mask: u32 = 0xFFFFFFFF, write: u32 = 0xFFFFFFFF, fail: u32 = 0x1E00, zfail: u32 = 0x1E00, pass: u32 = 0x1E00 };

// What glPushAttrib keeps, by its bits
pub const State = struct {
    on: std.EnumSet(Cap) = .initMany(&.{ .dither, .multisample }),
    current: struct { color: V4 = @splat(1), second: V4 = .{ 0, 0, 0, 0 }, normal: V4 = .{ 0, 0, 1, 0 }, coords: [units]V4 = @splat(.{ 0, 0, 0, 1 }), edge: bool = true, position: V4 = .{ 0, 0, 0, 1 }, position_color: V4 = @splat(1), position_ok: bool = true } = .{},
    point: struct { size: f32 = 1, min: f32 = 0, max: f32 = 64, fade: f32 = 1, distance: [3]f32 = .{ 1, 0, 0 } } = .{},
    line: struct { width: f32 = 1, factor: i32 = 1, pattern: u32 = 0xFFFF } = .{},
    polygon: struct { cull: u32 = 0x405, front: u32 = 0x901, mode: [2]u32 = .{ 0x1B02, 0x1B02 }, factor: f32 = 0, offset: f32 = 0 } = .{},
    lighting: struct { lights: [max_lights]Light = @splat(.{}), material: [2]Material = @splat(.{}), ambient: V4 = .{ 0.2, 0.2, 0.2, 1 }, local: bool = false, two_side: bool = false, separate: bool = false, track_face: u32 = 0x408, track: u32 = 0x1602, smooth: bool = true } = .{},
    fog: struct { mode: u32 = 0x800, density: f32 = 1, start: f32 = 0, end: f32 = 1, color: V4 = @splat(0), from_coord: bool = false } = .{},
    depth: struct { func: u32 = 0x201, write: bool = true, clear: f32 = 1 } = .{},
    stencil: struct { side: [2]StencilSide = @splat(.{}), clear: i32 = 0, face: u32 = 0 } = .{},
    viewport: struct { x: i32 = 0, y: i32 = 0, w: i32 = 0, h: i32 = 0, near: f32 = 0, far: f32 = 1 } = .{},
    transform: struct { mode: u32 = 0x1700, planes: [max_planes]V4 = @splat(@splat(0)) } = .{},
    color: struct { alpha_func: u32 = 0x207, alpha_ref: f32 = 0, src: u32 = 1, dst: u32 = 0, src_alpha: u32 = 1, dst_alpha: u32 = 0, op: u32 = 0x8006, op_alpha: u32 = 0x8006, blend: V4 = @splat(0), mask: u8 = 15, clear: V4 = @splat(0), draw_buffer: u32 = 0x405 } = .{},
    scissor: struct { x: i32 = 0, y: i32 = 0, w: i32 = 0, h: i32 = 0 } = .{},
    texture: struct { active: u32 = 0, unit: [units]Unit = @splat(.{}) } = .{},
    list_base: u32 = 0,
};

pub const Array = struct { on: bool = false, size: u32 = 4, kind: u32 = 0x1406, stride: u32 = 0, at: usize = 0, buffer: u32 = 0 };
pub const Arrays = struct { vertex: Array = .{}, normal: Array = .{ .size = 3 }, color: Array = .{}, second: Array = .{ .size = 3 }, fog: Array = .{ .size = 1 }, edge: Array = .{ .size = 1 }, coords: [units]Array = @splat(.{}), active: u32 = 0 };

pub const In = struct { p: V4, n: V4, c: V4, s: V4, t: [units]V4, edge: bool = true };
const Out = struct { p: V4, eye: V4, c: V4, s: V4, bc: V4, bs: V4, t: [units]V4, code: u32, planes: u32 };

// The materials from a vertex on
const Change = struct { from: usize, material: [2]Material };

pub fn Stack(comptime n: usize) type {
    return struct {
        m: [n]Matrix = @splat(identity),
        top: usize = 0,
        const depth = n;
    };
}

pub fn mul(a: *const Matrix, b: *const Matrix) Matrix {
    var r: Matrix = undefined;
    for (0..4) |i| {
        const c = apply(a, b[i * 4 ..][0..4].*);
        r[i * 4 ..][0..4].* = c;
    }
    return r;
}

pub fn apply(m: *const Matrix, v: V4) V4 {
    var r = @as(V4, m[0..4].*) * @as(V4, @splat(v[0]));
    r += @as(V4, m[4..8].*) * @as(V4, @splat(v[1]));
    r += @as(V4, m[8..12].*) * @as(V4, @splat(v[2]));
    return r + @as(V4, m[12..16].*) * @as(V4, @splat(v[3]));
}

pub fn dot(a: V4, b: V4) f32 {
    return @reduce(.Add, a * b);
}

fn dot3(a: V4, b: V4) f32 {
    const m = a * b;
    return m[0] + m[1] + m[2];
}

pub fn unitOf(v: V4) V4 {
    const l = @sqrt(dot3(v, v));
    return if (l == 0) v else v * @as(V4, @splat(1 / l));
}

pub fn invert(m: *const Matrix) ?Matrix {
    var a: [4][8]f64 = undefined;
    for (0..4) |r| for (0..4) |c| {
        a[r][c] = m[c * 4 + r];
        a[r][c + 4] = if (r == c) 1 else 0;
    };
    for (0..4) |i| {
        var p = i;
        for (i + 1..4) |r| if (@abs(a[r][i]) > @abs(a[p][i])) {
            p = r;
        };
        if (a[p][i] == 0) return null;
        std.mem.swap([8]f64, &a[p], &a[i]);
        const k = 1 / a[i][i];
        for (&a[i]) |*x| x.* *= k;
        for (0..4) |r| if (r != i) {
            const f = a[r][i];
            for (&a[r], a[i]) |*x, y| x.* -= f * y;
        };
    }
    var o: Matrix = undefined;
    for (0..4) |r| for (0..4) |c| {
        o[c * 4 + r] = @floatCast(a[r][c + 4]);
    };
    return o;
}

fn clamp01(v: V4) V4 {
    return @min(@max(v, @as(V4, @splat(0))), @as(V4, @splat(1)));
}

fn withAlpha(v: V4, a: f32) V4 {
    return .{ v[0], v[1], v[2], a };
}

// Textures and buffers, shared between contexts
pub const Shared = struct {
    textures: std.AutoHashMapUnmanaged(u32, *textures.Object) = .empty,
    buffers: std.AutoHashMapUnmanaged(u32, *Buffer) = .empty,
    lists: std.AutoHashMapUnmanaged(u32, *@import("lists.zig").List) = .empty,
    zero: [4]textures.Object = .{ .{}, .{}, .{ .volume = true }, .{ .cube = true } },
    users: u32 = 1,
};

pub const Buffer = struct { bytes: []align(16) u8 = &.{}, usage: u32 = 0x88E4, mapped: bool = false, access: u32 = 0x88BA };

pub const Context = struct {
    a: std.mem.Allocator,
    r: raster.Raster,
    shared: *Shared,
    s: State = .{},
    err: u32 = 0,
    // THE WINDOW'S PICTURE
    color: []align(16) u8 = &.{},
    depth: []align(16) u8 = &.{},
    w: i32 = 0,
    h: i32 = 0,
    seen: bool = false, // a viewport was set
    // MATRICES
    model: Stack(32) = .{},
    projection: Stack(4) = .{},
    texture: [units]Stack(4) = @splat(.{}),
    // DRAWING
    current: [2]?*const raster.State = .{ null, null }, // front, back
    begun: ?u32 = null,
    verts: std.ArrayListUnmanaged(In) = .empty,
    materials: std.ArrayListUnmanaged(Change) = .empty, // between begin and end
    outs: std.ArrayListUnmanaged(Out) = .empty,
    temps: std.ArrayListUnmanaged(*tx.Texture) = .empty,
    active: [units]u8 = @splat(0), // units drawn with
    active_count: usize = 0,
    projected: bool = false,
    lit: bool = false,
    line_phase: f32 = 0,
    proxy: struct { w: i32 = 0, h: i32 = 0, d: i32 = 0, internal: u32 = 0 } = .{},
    // THE PROGRAM'S MEMORY
    arrays: Arrays = .{},
    array_buffer: u32 = 0,
    element_buffer: u32 = 0,
    pack: textures.Store = .{},
    unpack: textures.Store = .{},
    zoom: [2]f32 = .{ 1, 1 },
    // STACKS AND LISTS
    saved: std.ArrayListUnmanaged(struct { mask: u32, s: State }) = .empty,
    saved_client: std.ArrayListUnmanaged(struct { mask: u32, arrays: Arrays, pack: textures.Store, unpack: textures.Store }) = .empty,
    making: ?*@import("lists.zig").List = null,
    making_name: u32 = 0,
    making_only: bool = false,
    nesting: u32 = 0,
    // SELECTION
    render_mode: u32 = 0x1C00,
    names: [64]u32 = undefined,
    name_count: usize = 0,
    hits: []u32 = &.{},
    hit_at: usize = 0,
    hit_count: i32 = 0,
    hit: bool = false,
    hit_near: f32 = 1,
    hit_far: f32 = 0,

    pub fn init(a: std.mem.Allocator, shared: *Shared) Context {
        var c: Context = .{ .a = a, .r = .init(a), .shared = shared };
        c.s.lighting.lights[0].diffuse = @splat(1);
        c.s.lighting.lights[0].specular = @splat(1);
        return c;
    }

    pub fn deinit(c: *Context) void {
        c.submit();
        c.r.deinit();
        c.a.free(c.color);
        c.a.free(c.depth);
        c.verts.deinit(c.a);
        c.materials.deinit(c.a);
        c.outs.deinit(c.a);
        c.temps.deinit(c.a);
        c.saved.deinit(c.a);
        c.saved_client.deinit(c.a);
    }

    pub fn fail(c: *Context, e: u32) void {
        if (c.err == 0) c.err = e;
    }

    pub fn resize(c: *Context, w: i32, h: i32) !void {
        if (w == c.w and h == c.h) return;
        c.finish();
        const n: usize = @intCast(@max(1, w) * @max(1, h) * 4);
        const color = try c.a.alignedAlloc(u8, 16, n);
        errdefer c.a.free(color);
        const depth = try c.a.alignedAlloc(u8, 16, n);
        @memset(color, 0);
        @memset(depth, 0xFF);
        c.a.free(c.color);
        c.a.free(c.depth);
        c.color = color;
        c.depth = depth;
        c.w = @max(1, w);
        c.h = @max(1, h);
        if (!c.seen) {
            c.s.viewport.w = w;
            c.s.viewport.h = h;
            c.s.scissor = .{ .w = w, .h = h };
            c.seen = true;
        }
        c.changed();
    }

    pub fn target(c: *Context) raster.Target {
        return .{ .mem = c.color.ptr, .pitch = @intCast(c.w * 4), .w = c.w, .h = c.h, .f = .a8r8g8b8 };
    }

    pub fn depthTarget(c: *Context) raster.Depth {
        return .{ .mem = c.depth.ptr, .pitch = @intCast(c.w * 4), .w = c.w, .h = c.h, .f = .d24s8 };
    }

    pub fn changed(c: *Context) void {
        c.current = .{ null, null };
    }

    // Starts the drawing: textures may change after it
    pub fn submit(c: *Context) void {
        c.r.submit();
        c.changed();
        for (c.temps.items) |x| {
            x.deinit(c.a);
            c.a.destroy(x);
        }
        c.temps.clearRetainingCapacity();
    }

    // The picture into memory
    pub fn finish(c: *Context) void {
        c.submit();
        c.r.sync(false);
    }

    // Part of the picture or its depth, lowest row first;
    // false: not on the GPU
    pub fn peek(c: *Context, depth: bool, x: i32, y: i32, w: i32, h: i32, out: []u32) bool {
        if (x < 0 or y < 0 or w <= 0 or h <= 0 or x > c.w - w or y > c.h - h) return false;
        c.submit();
        const wide: usize = @intCast(w);
        const high: usize = @intCast(h);
        if (!c.r.read(depth, .{ .x0 = x, .y0 = c.h - y - h, .x1 = x + w, .y1 = c.h - y }, out[0 .. wide * high])) return false;
        for (0..high / 2) |i| {
            for (out[i * wide ..][0..wide], out[(high - 1 - i) * wide ..][0..wide]) |*u, *v| std.mem.swap(u32, u, v);
        }
        return true;
    }

    pub fn matrix(c: *Context) *Matrix {
        return switch (c.s.transform.mode) {
            0x1701 => &c.projection.m[c.projection.top],
            0x1702 => &c.texture[c.s.texture.active].m[c.texture[c.s.texture.active].top],
            else => &c.model.m[c.model.top],
        };
    }

    // THE PIXELS' STATE

    fn area(c: *const Context) raster.Rect {
        var r: raster.Rect = .{ .x0 = 0, .y0 = 0, .x1 = c.w, .y1 = c.h };
        if (c.s.on.contains(.scissor)) {
            const q = c.s.scissor;
            r.x0 = std.math.clamp(q.x, 0, c.w);
            r.x1 = std.math.clamp(q.x +| q.w, 0, c.w);
            r.y0 = std.math.clamp(c.h - (q.y +| q.h), 0, c.h);
            r.y1 = std.math.clamp(c.h - q.y, 0, c.h);
        }
        return r;
    }

    pub fn objectOf(c: *Context, unit: usize, kind: usize) *textures.Object {
        const name = c.s.texture.unit[unit].bound[kind];
        return if (name == 0) &c.shared.zero[kind] else c.shared.textures.get(name) orelse &c.shared.zero[kind];
    }

    fn textureOf(c: *Context, unit: usize) ?*textures.Object {
        const u = &c.s.texture.unit[unit];
        const kind: usize = if (u.on[3]) 3 else if (u.on[2]) 2 else if (u.on[1]) 1 else if (u.on[0]) 0 else return null;
        const o = c.objectOf(unit, kind);
        return if (o.complete()) o else null;
    }

    fn compare(f: u32) u32 {
        return (f & 7) + 1;
    }

    fn stencilOp(f: u32) u32 {
        return switch (f) {
            0 => 2,
            0x1E01 => 3,
            0x1E02 => 4,
            0x1E03 => 5,
            0x150A => 6,
            0x8507 => 7,
            0x8508 => 8,
            else => 1,
        };
    }

    fn factor(f: u32) u32 {
        const B = t.BLEND;
        return switch (f) {
            0 => B.zero,
            0x300 => B.src_color,
            0x301 => B.inv_src_color,
            0x302 => B.src_alpha,
            0x303 => B.inv_src_alpha,
            0x304 => B.dest_alpha,
            0x305 => B.inv_dest_alpha,
            0x306 => B.dest_color,
            0x307 => B.inv_dest_color,
            0x308 => B.src_alpha_sat,
            0x8001 => B.constant,
            0x8002 => B.inv_constant,
            0x8003 => B.constant_alpha,
            0x8004 => B.inv_constant_alpha,
            else => B.one,
        };
    }

    fn blendOp(f: u32) raster.BlendOp {
        return switch (f) {
            0x800A => .subtract,
            0x800B => .reverse_subtract,
            0x8007 => .min,
            0x8008 => .max,
            else => .add,
        };
    }

    // Everything but the textures
    fn pixelState(c: *Context, back: bool) raster.State {
        const s = &c.s;
        const with_stencil = s.on.contains(.stencil);
        var o: raster.State = .{ .target = c.target(), .depth = c.depthTarget(), .clip = c.area(), .varyings = 2 };
        // the quick loops of the CPU know no stencil:
        if (!with_stencil) o.depth.?.f = .d24x8;
        o.z_test = s.on.contains(.depth_test);
        o.z_write = s.depth.write;
        o.z_func = compare(s.depth.func);
        if (with_stencil) {
            const q = &s.stencil.side[@intFromBool(back and s.on.contains(.stencil_two_side))];
            o.stencil = .{ .func = compare(q.func), .ref = @intCast(std.math.clamp(q.ref, 0, 255)), .mask = q.mask & 255, .write = q.write & 255, .fail = stencilOp(q.fail), .zfail = stencilOp(q.zfail), .pass = stencilOp(q.pass) };
        }
        if (s.on.contains(.alpha_test) and s.color.alpha_func != 0x207) o.alpha_test = .{ .func = compare(s.color.alpha_func), .ref = @round(std.math.clamp(s.color.alpha_ref, 0, 1) * 255) };
        const k = &s.color;
        if (s.on.contains(.blend) and !(k.src == 1 and k.dst == 0 and k.src_alpha == 1 and k.dst_alpha == 0 and k.op == 0x8006 and k.op_alpha == 0x8006)) o.blend = .{ .src = factor(k.src), .dst = factor(k.dst), .op = blendOp(k.op), .src_alpha = factor(k.src_alpha), .dst_alpha = factor(k.dst_alpha), .op_alpha = blendOp(k.op_alpha), .color = k.blend };
        o.color_mask = if (k.draw_buffer == 0) 0 else k.mask;
        o.specular = s.on.contains(.color_sum) or (s.on.contains(.lighting) and s.lighting.separate);
        if (s.on.contains(.fog)) {
            const f = &s.fog;
            o.fog = .{ .mode = t.FOG.none, .color = clamp01(f.color), .start = f.start, .end = f.end, .density = f.density, .w_based = true };
            if (c.fogByPixel()) o.fog.?.mode = switch (f.mode) {
                0x2601 => t.FOG.linear,
                0x801 => t.FOG.exp2,
                else => t.FOG.exp,
            };
        }
        return o;
    }

    // w is the distance to the eye in a perspective view
    fn fogByPixel(c: *const Context) bool {
        const m = &c.projection.m[c.projection.top];
        return !c.s.fog.from_coord and m[3] == 0 and m[7] == 0 and m[11] == -1 and m[15] == 0;
    }

    pub fn state(c: *Context, back: bool) !*const raster.State {
        const which: usize = @intFromBool(back and c.s.on.contains(.stencil_two_side));
        if (c.current[which]) |x| return x;
        var o = c.pixelState(back);
        c.active_count = 0;
        for (0..units) |u| {
            const x = c.textureOf(u) orelse continue;
            c.active[c.active_count] = @intCast(u);
            const g = &o.stages[c.active_count];
            g.sampler = x.sampler(c.s.texture.unit[u].bias);
            g.coord = @intCast(c.active_count);
            g.factor = clamp01(c.s.texture.unit[u].color);
            if (c.projected and !x.cube) g.projected = 4;
            environment(&c.s.texture.unit[u], x.base, g);
            c.active_count += 1;
        }
        o.stage_count = @intCast(c.active_count);
        o.varyings = 2 + o.stage_count;
        c.current[which] = try c.r.keep(o);
        return c.current[which].?;
    }

    // TEXTURE ENVIRONMENTS as Direct3D stages

    fn environment(u: *const Unit, base: textures.Base, g: *raster.Stage) void {
        const op = struct {
            fn op(o: u32, x: u32, y: u32) raster.Op {
                return .{ .op = o, .arg1 = x, .arg2 = y };
            }
        }.op;
        const keep = op(TOP.select_arg1, TA.current, TA.current);
        const take = op(TOP.select_arg1, TA.texture, TA.current);
        const by = op(TOP.modulate, TA.texture, TA.current);
        const has_color = base != .alpha;
        const has_alpha = base != .rgb and base != .luminance;
        switch (u.mode) {
            0x1E01 => { // REPLACE
                g.color = if (has_color) take else keep;
                g.alpha = if (has_alpha) take else keep;
            },
            0x2101 => { // DECAL
                g.color = if (base == .rgba) op(TOP.blend_texture_alpha, TA.texture, TA.current) else if (has_color) take else keep;
                g.alpha = keep;
            },
            0xBE2 => { // BLEND
                const mix: raster.Op = .{ .op = TOP.lerp, .arg0 = TA.texture, .arg1 = TA.factor, .arg2 = TA.current };
                g.color = if (has_color) mix else keep;
                g.alpha = if (base == .intensity) mix else if (has_alpha) by else keep;
            },
            0x104 => { // ADD
                g.color = if (has_color) op(TOP.add, TA.texture, TA.current) else keep;
                g.alpha = if (base == .intensity) op(TOP.add, TA.texture, TA.current) else if (has_alpha) by else keep;
            },
            0x8570 => { // COMBINE
                g.color = combined(u, 0);
                g.alpha = combined(u, 1);
                if (u.combine[0] == 0x86AF) g.alpha = g.color;
            },
            else => { // MODULATE
                g.color = if (has_color) by else keep;
                g.alpha = if (has_alpha) by else keep;
            },
        }
    }

    fn argument(u: *const Unit, part: usize, i: usize) u32 {
        const source: u32 = switch (u.source[part][i]) {
            0x1702 => TA.texture,
            0x8576 => TA.factor,
            0x8577 => TA.diffuse,
            0x84C0...0x84C0 + units - 1 => |n| TA.texture_0 + n - 0x84C0,
            else => TA.current,
        };
        return source | @as(u32, switch (u.operand[part][i]) {
            0x301 => TA.complement,
            0x302 => if (part == 0) TA.alpha_replicate else 0,
            0x303 => TA.complement | @as(u32, if (part == 0) TA.alpha_replicate else 0),
            else => 0,
        });
    }

    fn combined(u: *const Unit, part: usize) raster.Op {
        var o: raster.Op = .{ .arg1 = argument(u, part, 0), .arg2 = argument(u, part, 1) };
        o.shift = if (u.scale[part] == 4) 2 else if (u.scale[part] == 2) 1 else 0;
        o.op = switch (u.combine[part]) {
            0x1E01 => TOP.select_arg1,
            0x104 => TOP.add,
            0x8574 => TOP.add_signed,
            0x84E7 => TOP.subtract,
            0x8575 => TOP.lerp,
            0x86AE => TOP.dot_rgb,
            0x86AF => TOP.dot_product3,
            else => TOP.modulate,
        };
        if (o.op == TOP.lerp) o.arg0 = argument(u, part, 2);
        return o;
    }

    // VERTICES

    const Eye = struct { model: Matrix, full: Matrix, normal: [3]V4, rescale: f32, two: bool, spec: bool };

    fn view(c: *Context) Eye {
        const m = &c.model.m[c.model.top];
        var e: Eye = .{ .model = m.*, .full = mul(&c.projection.m[c.projection.top], m), .normal = undefined, .rescale = 1, .two = c.s.lighting.two_side, .spec = c.s.lighting.separate };
        // a normal's matrix: the inverse, transposed:
        const i = invert(m) orelse identity;
        for (0..3) |r| e.normal[r] = .{ i[r * 4], i[r * 4 + 1], i[r * 4 + 2], 0 };
        if (c.s.on.contains(.rescale_normal)) {
            const l = @sqrt(i[2] * i[2] + i[6] * i[6] + i[10] * i[10]);
            if (l > 0) e.rescale = 1 / l;
        }
        return e;
    }

    fn light(c: *Context, eye: V4, n: V4, color: V4, face: usize, e: *const Eye, out: *V4, second: *V4) void {
        const L = &c.s.lighting;
        var m = L.material[face];
        if (c.s.on.contains(.color_material) and (L.track_face == 0x408 or L.track_face == @as(u32, 0x404) + @intFromBool(face == 1))) switch (L.track) {
            0x1200 => m.ambient = color,
            0x1201 => m.diffuse = color,
            0x1202 => m.specular = color,
            0x1600 => m.emission = color,
            else => {
                m.ambient = color;
                m.diffuse = color;
            },
        };
        var sum = m.emission + m.ambient * L.ambient;
        var shine: V4 = @splat(0);
        for (&L.lights, 0..) |*q, i| {
            if (!c.s.on.contains(@enumFromInt(@intFromEnum(Cap.light0) + i))) continue;
            var to = q.position;
            var near: f32 = 1;
            if (q.position[3] != 0) {
                to = withAlpha(q.position * @as(V4, @splat(1 / q.position[3])) - eye, 0);
                const d = @sqrt(dot3(to, to));
                near = 1 / (q.attenuation[0] + q.attenuation[1] * d + q.attenuation[2] * d * d);
            }
            to = unitOf(to);
            if (q.cutoff != 180) {
                const k = -dot3(to, unitOf(q.direction));
                if (k < @cos(q.cutoff * std.math.pi / 180.0)) continue;
                if (q.exponent != 0) near *= std.math.pow(f32, @max(k, 0), q.exponent);
            }
            var part = q.ambient * m.ambient;
            const nl = dot3(n, to);
            if (nl > 0) {
                part += q.diffuse * m.diffuse * @as(V4, @splat(nl));
                const from: V4 = if (L.local) unitOf(-eye) else .{ 0, 0, 1, 0 };
                const nh = dot3(n, unitOf(to + from));
                if (nh > 0) {
                    const k = if (m.shininess == 0) 1 else std.math.pow(f32, nh, m.shininess);
                    shine += q.specular * m.specular * @as(V4, @splat(k * near));
                }
            }
            sum += part * @as(V4, @splat(near));
        }
        if (!e.spec) sum += shine;
        out.* = clamp01(withAlpha(sum, m.diffuse[3]));
        second.* = if (e.spec) clamp01(shine) else @splat(0);
    }

    fn generated(c: *Context, u: *const Unit, in: *const In, eye: V4, n: V4, q0: V4) V4 {
        var q = q0;
        for (&u.gen, 0..) |*g, i| if (g.on) {
            q[i] = switch (g.mode) {
                0x2401 => dot(g.object, in.p),
                0x2400 => dot(g.eye, eye),
                0x8511 => n[i],
                else => blk: {
                    const v = unitOf(withAlpha(eye, 0));
                    var r = v - n * @as(V4, @splat(2 * dot3(n, v)));
                    if (g.mode == 0x8512) break :blk r[i];
                    r[2] += 1;
                    const l = 2 * @sqrt(dot3(r, r));
                    break :blk if (l == 0) 0.5 else r[i] / l + 0.5;
                },
            };
        };
        _ = c;
        return q;
    }

    fn process(c: *Context, e: *const Eye, in: *const In) Out {
        const s = &c.s;
        var o: Out = undefined;
        o.p = apply(&e.full, in.p);
        o.eye = apply(&e.model, in.p);
        var n: V4 = .{ dot3(e.normal[0], in.n), dot3(e.normal[1], in.n), dot3(e.normal[2], in.n), 0 };
        if (s.on.contains(.normalize)) n = unitOf(n) else n *= @splat(e.rescale);
        if (c.lit) {
            const eye = if (o.eye[3] != 0 and o.eye[3] != 1) o.eye * @as(V4, @splat(1 / o.eye[3])) else o.eye;
            c.light(eye, n, in.c, 0, e, &o.c, &o.s);
            if (e.two) c.light(eye, -n, in.c, 1, e, &o.bc, &o.bs) else {
                o.bc = o.c;
                o.bs = o.s;
            }
            if (s.on.contains(.color_sum) and !e.spec) {
                o.s = in.s;
                o.bs = in.s;
            }
        } else {
            o.c = clamp01(in.c);
            o.s = clamp01(in.s);
            o.bc = o.c;
            o.bs = o.s;
        }
        var fog: f32 = 1;
        if (s.on.contains(.fog)) {
            const f = &s.fog;
            const d = if (f.from_coord) in.s[3] else @abs(o.eye[2]);
            fog = std.math.clamp(switch (f.mode) {
                0x2601 => (f.end - d) / (if (f.end == f.start) 1 else f.end - f.start),
                0x801 => @exp(-(f.density * d) * (f.density * d)),
                else => @exp(-f.density * d),
            }, 0, 1);
        }
        o.s[3] = fog;
        o.bs[3] = fog;
        for (c.active[0..c.active_count], 0..) |u, i| {
            const q = &s.texture.unit[u];
            var v = in.t[u];
            if (q.gen[0].on or q.gen[1].on or q.gen[2].on or q.gen[3].on) v = c.generated(q, in, o.eye, n, v);
            const m = &c.texture[u];
            if (m.top > 0 or !std.mem.eql(u8, std.mem.asBytes(&m.m[0]), std.mem.asBytes(&identity))) v = apply(&m.m[m.top], v);
            o.t[i] = v;
        }
        o.planes = 0;
        for (0..max_planes) |i| if (s.on.contains(@enumFromInt(@intFromEnum(Cap.plane0) + i))) {
            if (dot(s.transform.planes[i], o.eye) < 0) o.planes |= @as(u32, 1) << @intCast(i);
        };
        o.code = outside(o.p) | o.planes << 6;
        return o;
    }

    fn outside(p: V4) u32 {
        var k: u32 = 0;
        inline for (0..3) |i| {
            if (p[i] < -p[3]) k |= 1 << (i * 2);
            if (p[i] > p[3]) k |= 2 << (i * 2);
        }
        if (p[3] <= 0) k |= 16;
        return k;
    }

    fn side(c: *const Context, o: *const Out, plane: u5) f32 {
        if (plane >= 6) return dot(c.s.transform.planes[plane - 6], o.eye);
        const v = o.p[plane / 2];
        return if (plane & 1 == 0) o.p[3] + v else o.p[3] - v;
    }

    fn between(a: *const Out, b: *const Out, k: f32, n: usize) Out {
        const f: V4 = @splat(k);
        var o = a.*;
        inline for (.{ "p", "eye", "c", "s", "bc", "bs" }) |name| @field(o, name) = @field(a, name) + (@field(b, name) - @field(a, name)) * f;
        for (0..n) |i| o.t[i] = a.t[i] + (b.t[i] - a.t[i]) * f;
        o.code = 0;
        return o;
    }

    fn project(c: *const Context, o: *const Out, back: bool) raster.Vertex {
        const v = &c.s.viewport;
        const rhw = 1 / o.p[3];
        const w: f32 = @floatFromInt(v.w);
        const h: f32 = @floatFromInt(v.h);
        var r: raster.Vertex = undefined;
        r.x = @as(f32, @floatFromInt(v.x)) + (o.p[0] * rhw + 1) * w / 2 - 0.5;
        r.y = @as(f32, @floatFromInt(c.h - v.y)) - (o.p[1] * rhw + 1) * h / 2 - 0.5;
        r.z = v.near + (o.p[2] * rhw + 1) / 2 * (v.far - v.near);
        r.rhw = rhw;
        r.v[0] = if (back) o.bc else o.c;
        r.v[1] = if (back) o.bs else o.s;
        for (0..c.active_count) |i| r.v[2 + i] = o.t[i];
        return r;
    }

    // PRIMITIVES

    const Edge = struct {
        const ab = 1;
        const bc = 2;
        const ca = 4;
    };

    fn touch(c: *Context, z: f32) void {
        c.hit = true;
        c.hit_near = @min(c.hit_near, z);
        c.hit_far = @max(c.hit_far, z);
    }

    fn point(c: *Context, a: *const Out) void {
        if (a.code != 0) return;
        var v = c.project(a, false);
        if (c.render_mode != 0x1C00) return c.touch(v.z);
        const s = c.state(false) catch return c.fail(Error.out_of_memory);
        const q = &c.s.point;
        var size = q.size;
        if (q.distance[1] != 0 or q.distance[2] != 0 or q.distance[0] != 1) {
            const d = @abs(a.eye[2]);
            size *= @sqrt(1 / @max(1e-10, q.distance[0] + q.distance[1] * d + q.distance[2] * d * d));
        }
        size = std.math.clamp(size, q.min, q.max);
        if (size <= 1.5) return c.r.point(s, &v) catch c.fail(Error.out_of_memory);
        const k = size / 2;
        var corner: [4]raster.Vertex = @splat(v);
        for (&corner, [4][2]f32{ .{ -k, -k }, .{ k, -k }, .{ k, k }, .{ -k, k } }) |*x, by| {
            x.x += by[0];
            x.y += by[1];
        }
        c.r.triangle(s, &corner[0], &corner[1], &corner[2]) catch {};
        c.r.triangle(s, &corner[0], &corner[2], &corner[3]) catch {};
    }

    fn line(c: *Context, a0: *const Out, b0: *const Out, back: bool) void {
        if (a0.code & b0.code != 0) return;
        var a = a0.*;
        var b = b0.*;
        if (!c.s.lighting.smooth) {
            a.c = b.c;
            a.s = b.s;
        }
        const codes = a.code | b.code;
        if (codes != 0) {
            var from: f32 = 0;
            var to: f32 = 1;
            for (0..12) |i| if (codes >> @intCast(i) & 1 != 0) {
                const p = c.side(&a, @intCast(i));
                const q = c.side(&b, @intCast(i));
                if (p < 0 and q < 0) return;
                if (p < 0) from = @max(from, p / (p - q)) else if (q < 0) to = @min(to, p / (p - q));
            };
            if (from >= to) return;
            const x = between(&a, &b, from, c.active_count);
            const y = between(&a, &b, to, c.active_count);
            a = x;
            b = y;
            if (a.p[3] <= 0 or b.p[3] <= 0) return;
        }
        const p = c.project(&a, back);
        const q = c.project(&b, back);
        if (c.render_mode != 0x1C00) {
            c.touch(p.z);
            return c.touch(q.z);
        }
        const s = c.state(back) catch return c.fail(Error.out_of_memory);
        if (c.s.on.contains(.line_stipple) and c.s.line.pattern != 0xFFFF) return c.stippled(s, &p, &q);
        c.segment(s, &p, &q);
    }

    fn segment(c: *Context, s: *const raster.State, p: *const raster.Vertex, q: *const raster.Vertex) void {
        const width = c.s.line.width;
        if (width <= 1.5) return c.r.line(s, p, q, false) catch c.fail(Error.out_of_memory);
        const steep = @abs(q.y - p.y) > @abs(q.x - p.x);
        const k = width / 2;
        var v = [4]raster.Vertex{ p.*, p.*, q.*, q.* };
        for (&v, [4]f32{ -k, k, k, -k }) |*x, by| if (steep) {
            x.x += by;
        } else {
            x.y += by;
        };
        c.r.triangle(s, &v[0], &v[1], &v[2]) catch {};
        c.r.triangle(s, &v[0], &v[2], &v[3]) catch {};
    }

    fn along(p: *const raster.Vertex, q: *const raster.Vertex, k: f32) raster.Vertex {
        var r = p.*;
        r.x += (q.x - p.x) * k;
        r.y += (q.y - p.y) * k;
        r.z += (q.z - p.z) * k;
        r.rhw += (q.rhw - p.rhw) * k;
        for (&r.v, p.v, q.v) |*x, y, z| x.* = (y * @as(V4, @splat(p.rhw * (1 - k))) + z * @as(V4, @splat(q.rhw * k))) / @as(V4, @splat(r.rhw));
        return r;
    }

    fn stippled(c: *Context, s: *const raster.State, p: *const raster.Vertex, q: *const raster.Vertex) void {
        const length = @max(@abs(q.x - p.x), @abs(q.y - p.y));
        const each: f32 = @floatFromInt(c.s.line.factor);
        if (length <= 0 or length > 16384) return;
        var at: f32 = 0;
        while (at < length) {
            const phase = c.line_phase + at;
            const bit = @floor(phase / each);
            const end = @min(length, (bit + 1) * each - c.line_phase);
            const next = if (end <= at) at + each else end;
            if (c.s.line.pattern >> @intCast(@as(u32, @intFromFloat(bit)) & 15) & 1 != 0) c.segment(s, &along(p, q, at / length), &along(p, q, @min(1, next / length)));
            at = next;
        }
        c.line_phase = @mod(c.line_phase + length, 16 * each);
    }

    // last: the vertex a flat triangle takes its color from
    fn triangle(c: *Context, a: *const Out, b: *const Out, d: *const Out, last: *const Out, edges: u8) void {
        if (a.code & b.code & d.code != 0) return;
        const p = &c.s.polygon;
        // the sign of the area, right behind the eye too:
        const area2 = a.p[0] * (b.p[1] * d.p[3] - d.p[1] * b.p[3]) - b.p[0] * (a.p[1] * d.p[3] - d.p[1] * a.p[3]) + d.p[0] * (a.p[1] * b.p[3] - b.p[1] * a.p[3]);
        if (area2 == 0) return;
        const back = (area2 > 0) != (p.front == 0x901);
        if (c.s.on.contains(.cull_face)) {
            if (p.cull == 0x408 or (p.cull == 0x405) == back) return;
        }
        const mode = p.mode[@intFromBool(back)];
        if (mode == 0x1B01) {
            var v = [3]Out{ a.*, b.*, d.* };
            if (back) for (&v) |*x| {
                x.c = x.bc;
                x.s = x.bs;
            };
            if (edges & Edge.ab != 0) c.line(&v[0], &v[1], back);
            if (edges & Edge.bc != 0) c.line(&v[1], &v[2], back);
            if (edges & Edge.ca != 0) c.line(&v[2], &v[0], back);
            return;
        }
        if (mode == 0x1B00) {
            if (edges & Edge.ab != 0) c.point(a);
            if (edges & Edge.bc != 0) c.point(b);
            if (edges & Edge.ca != 0) c.point(d);
            return;
        }
        var list: [16]raster.Vertex = undefined;
        var n: usize = 3;
        const codes = a.code | b.code | d.code;
        if (codes == 0) {
            for (list[0..3], [3]*const Out{ a, b, d }) |*x, y| x.* = c.project(y, back);
        } else {
            var one: [16]Out = undefined;
            var two: [16]Out = undefined;
            one[0..3].* = .{ a.*, b.*, d.* };
            var from: []Out = &one;
            var to: []Out = &two;
            for (0..12) |i| if (codes >> @intCast(i) & 1 != 0) {
                var m: usize = 0;
                for (0..n) |k| {
                    const x = &from[k];
                    const y = &from[(k + 1) % n];
                    const sx = c.side(x, @intCast(i));
                    const sy = c.side(y, @intCast(i));
                    if (sx >= 0) {
                        to[m] = x.*;
                        m += 1;
                    }
                    if ((sx < 0) != (sy < 0)) {
                        to[m] = between(x, y, sx / (sx - sy), c.active_count);
                        m += 1;
                    }
                }
                n = m;
                if (n < 3) return;
                std.mem.swap([]Out, &from, &to);
            };
            for (list[0..n], from[0..n]) |*x, *y| {
                if (y.p[3] <= 0) return;
                x.* = c.project(y, back);
            }
        }
        if (c.render_mode != 0x1C00) {
            for (list[0..n]) |*x| c.touch(x.z);
            return;
        }
        if (!c.s.lighting.smooth) for (list[0..n]) |*x| {
            const fog = x.v[1][3];
            x.v[0] = if (back) last.bc else last.c;
            x.v[1] = withAlpha(if (back) last.bs else last.s, fog);
        };
        if (c.s.on.contains(.offset_fill)) offset(p.factor, p.offset, list[0..n]);
        const s = c.state(back) catch return c.fail(Error.out_of_memory);
        for (1..n - 1) |i| c.r.triangle(s, &list[0], &list[i], &list[i + 1]) catch return c.fail(Error.out_of_memory);
    }

    fn offset(by_slope: f32, by_units: f32, v: []raster.Vertex) void {
        const x1 = v[1].x - v[0].x;
        const y1 = v[1].y - v[0].y;
        const x2 = v[2].x - v[0].x;
        const y2 = v[2].y - v[0].y;
        const area2 = x1 * y2 - x2 * y1;
        var slope: f32 = 0;
        if (area2 != 0) {
            const z1 = v[1].z - v[0].z;
            const z2 = v[2].z - v[0].z;
            slope = @max(@abs((z1 * y2 - z2 * y1) / area2), @abs((z2 * x1 - z1 * x2) / area2));
        }
        const by = slope * by_slope + by_units * (1.0 / 8388608.0);
        for (v) |*q| q.z = std.math.clamp(q.z + by, 0, 1);
    }

    // Common triangles, clipped and culled by the GPU;
    // false: one by one
    fn mesh(c: *Context, mode: u32, index: ?[]const u32, total: usize, e: *const Eye) bool {
        if (!(c.r.gpu orelse return false).meshes or mode < 4 or mode > 9) return false;
        const s = &c.s;
        const p = &s.polygon;
        const per: u32 = @intCast(3 + c.active_count);
        const count: u32 = @intCast(c.verts.items.len);
        if (count * per > raster.Mesh.most or total > raster.Mesh.most * 2) return false;
        if (p.mode[0] != 0x1B02 or p.mode[1] != 0x1B02 or c.render_mode != 0x1C00) return false;
        if (!s.lighting.smooth or (c.lit and e.two)) return false;
        inline for (.{ .stencil_two_side, .plane0, .plane1, .plane2, .plane3, .plane4, .plane5 }) |cap| if (s.on.contains(cap)) return false;
        const corners: u32 = @intCast(switch (mode) {
            4 => total / 3 * 3,
            7 => total / 4 * 6,
            8 => if (total < 4) 0 else (total / 2 - 1) * 6,
            else => if (total < 3) 0 else (total - 2) * 3,
        });
        if (corners == 0) return true;
        var cull: raster.Mesh.Cull = .none;
        if (s.on.contains(.cull_face)) {
            if (p.cull == 0x408) return true;
            cull = if ((p.cull == 0x405) == (p.front == 0x901)) .clockwise else .counterclockwise;
        }
        const v = &s.viewport;
        const w: f32 = @as(f32, @floatFromInt(v.w)) / 2;
        const h: f32 = @as(f32, @floatFromInt(v.h)) / 2;
        const view_: raster.Mesh.View = .{
            .scale = .{ w, h, v.far - v.near },
            .offset = .{ @as(f32, @floatFromInt(v.x)) + w, @as(f32, @floatFromInt(c.h - v.y)) - h, v.near },
        };
        const at = c.state(false) catch return false;
        const m = c.r.mesh(at, view_, cull, if (s.on.contains(.offset_fill)) .{ p.factor, p.offset } else .{ 0, 0 }, per, count, corners) catch return false;
        for (c.verts.items, 0..) |*in, i| {
            const o = c.process(e, in);
            const to = m.vertices[i * per ..][0..per];
            to[0] = .{ o.p[0], -o.p[1], (o.p[2] + o.p[3]) / 2, o.p[3] };
            to[1] = o.c;
            to[2] = o.s;
            for (to[3..], o.t[0 .. per - 3]) |*x, y| x.* = y;
        }
        const Put = struct {
            to: []u16,
            x: ?[]const u32,
            base: u16,
            n: usize = 0,
            fn three(q: *@This(), i: usize, j: usize, k: usize) void {
                for ([3]usize{ i, j, k }) |u| {
                    q.to[q.n] = q.base + @as(u16, @intCast(if (q.x) |x| x[u] else u));
                    q.n += 1;
                }
            }
        };
        var q: Put = .{ .to = m.indices, .x = index, .base = m.base };
        var i: usize = 0;
        switch (mode) {
            4 => while (i + 2 < total) : (i += 3) q.three(i, i + 1, i + 2),
            5 => while (i + 2 < total) : (i += 1) q.three(i + (i & 1), i + 1 - (i & 1), i + 2),
            7 => while (i + 3 < total) : (i += 4) {
                q.three(i, i + 1, i + 2);
                q.three(i, i + 2, i + 3);
            },
            8 => while (i + 3 < total) : (i += 2) {
                q.three(i, i + 1, i + 3);
                q.three(i, i + 3, i + 2);
            },
            else => while (i + 2 < total) : (i += 1) q.three(0, i + 1, i + 2),
        }
        return true;
    }

    // The vertices in verts; index null: in order
    pub fn primitives(c: *Context, mode: u32, index: ?[]const u32) void {
        const total = if (index) |x| x.len else c.verts.items.len;
        if (total == 0 or c.w == 0) return;
        if (c.r.full) c.submit();
        c.lit = c.s.on.contains(.lighting);
        c.projected = false;
        // the units, then whether a coordinate has a q:
        for (0..units) |u| if (c.textureOf(u) != null) {
            const m = &c.texture[u].m[c.texture[u].top];
            var q = m[3] != 0 or m[7] != 0 or m[11] != 0 or m[15] != 1 or c.s.texture.unit[u].gen[3].on;
            if (!q) for (c.verts.items) |*v| {
                if (v.t[u][3] != 1) {
                    q = true;
                    break;
                }
            };
            c.projected = c.projected or q;
        };
        for (&c.current) |*x| if (x.*) |s| {
            const was = s.stage_count > 0 and s.stages[0].projected != 0;
            if (was != c.projected and s.stage_count > 0) x.* = null;
        };
        _ = c.state(false) catch return c.fail(Error.out_of_memory);
        const e = c.view();
        if (c.materials.items.len == 0 and c.mesh(mode, index, total, &e)) return;
        c.outs.resize(c.a, c.verts.items.len) catch return c.fail(Error.out_of_memory);
        var next: usize = 0;
        for (c.outs.items, c.verts.items, 0..) |*o, *v, i| {
            while (next < c.materials.items.len and c.materials.items[next].from <= i) : (next += 1) c.s.lighting.material = c.materials.items[next].material;
            o.* = c.process(&e, v);
        }
        if (c.materials.getLastOrNull()) |x| c.s.lighting.material = x.material;

        const Get = struct {
            o: []const Out,
            v: []const In,
            x: ?[]const u32,
            fn at(g: @This(), i: usize) *const Out {
                return &g.o[if (g.x) |x| x[i] else i];
            }
            fn edge(g: @This(), i: usize, bit: u8) u8 {
                return if (g.v[if (g.x) |x| x[i] else i].edge) bit else 0;
            }
        };
        const g: Get = .{ .o = c.outs.items, .v = c.verts.items, .x = index };
        c.line_phase = 0;
        var i: usize = 0;
        switch (mode) {
            0 => while (i < total) : (i += 1) c.point(g.at(i)),
            1 => while (i + 1 < total) : (i += 2) {
                c.line_phase = 0;
                c.line(g.at(i), g.at(i + 1), false);
            },
            2, 3 => {
                while (i + 1 < total) : (i += 1) c.line(g.at(i), g.at(i + 1), false);
                if (mode == 2 and total > 1) c.line(g.at(total - 1), g.at(0), false);
            },
            4 => while (i + 2 < total) : (i += 3) c.triangle(g.at(i), g.at(i + 1), g.at(i + 2), g.at(i + 2), g.edge(i, 1) | g.edge(i + 1, 2) | g.edge(i + 2, 4)),
            5 => while (i + 2 < total) : (i += 1) {
                const k = i & 1;
                c.triangle(g.at(i + k), g.at(i + 1 - k), g.at(i + 2), g.at(i + 2), 7);
            },
            6 => while (i + 2 < total) : (i += 1) c.triangle(g.at(0), g.at(i + 1), g.at(i + 2), g.at(i + 2), 7),
            7 => while (i + 3 < total) : (i += 4) {
                c.triangle(g.at(i), g.at(i + 1), g.at(i + 2), g.at(i + 3), g.edge(i, 1) | g.edge(i + 1, 2));
                c.triangle(g.at(i), g.at(i + 2), g.at(i + 3), g.at(i + 3), g.edge(i + 2, 2) | g.edge(i + 3, 4));
            },
            8 => while (i + 3 < total) : (i += 2) {
                c.triangle(g.at(i), g.at(i + 1), g.at(i + 3), g.at(i + 3), 1 | 2);
                c.triangle(g.at(i), g.at(i + 3), g.at(i + 2), g.at(i + 3), 2 | 4);
            },
            9 => while (i + 2 < total) : (i += 1) {
                const first: u8 = if (i == 0) g.edge(0, 1) else 0;
                const end: u8 = if (i + 3 == total) g.edge(i + 2, 4) else 0;
                c.triangle(g.at(0), g.at(i + 1), g.at(i + 2), g.at(0), first | g.edge(i + 1, 2) | end);
            },
            else => c.fail(Error.invalid_enum),
        }
    }

    // WHOLE-PICTURE OPERATIONS

    pub fn clear(c: *Context, mask: u32) void {
        if (c.w == 0 or c.render_mode != 0x1C00) return;
        const s = &c.s;
        c.submit();
        const area_ = c.area();
        if (area_.x0 >= area_.x1 or area_.y0 >= area_.y1) return;
        const color = mask & 0x4000 != 0 and s.color.draw_buffer != 0 and s.color.mask != 0;
        var q: raster.Clear = .{ .target = c.target(), .depth = c.depthTarget(), .area = area_, .color = null, .z = null, .stencil = null };
        if (color and s.color.mask == 15) q.color = textures.pack(s.color.clear);
        if (mask & 0x100 != 0 and s.depth.write) q.z = s.depth.clear;
        if (mask & 0x400 != 0 and s.stencil.side[0].write & 255 != 0) q.stencil = @intCast(s.stencil.clear & 255);
        if (q.color != null or q.z != null or q.stencil != null) c.r.clear(&q);
        if (color and s.color.mask != 15) {
            const o: raster.State = .{ .target = c.target(), .depth = c.depthTarget(), .clip = area_, .color_mask = s.color.mask, .varyings = 2 };
            c.rectangle(o, .{ 0, 0, @floatFromInt(c.w), @floatFromInt(c.h) }, 0, clamp01(s.color.clear));
        }
    }

    // Memory pixels x0, y0, x1, y1; texture coordinates 0 to 1
    fn rectangle(c: *Context, o: raster.State, r: [4]f32, z: f32, color: V4) void {
        const s = c.r.keep(o) catch return c.fail(Error.out_of_memory);
        var v: [4]raster.Vertex = undefined;
        for (&v, [4][2]f32{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, 1 }, .{ 0, 1 } }) |*x, k| {
            x.* = .{ .x = r[0] + (r[2] - r[0]) * k[0] - 0.5, .y = r[1] + (r[3] - r[1]) * k[1] - 0.5, .z = z, .rhw = 1, .v = @splat(@splat(0)) };
            x.v[0] = color;
            x.v[1] = .{ 0, 0, 0, 1 };
            x.v[2] = .{ k[0], k[1], 0, 1 };
        }
        c.r.triangle(s, &v[0], &v[1], &v[2]) catch return c.fail(Error.out_of_memory);
        c.r.triangle(s, &v[0], &v[2], &v[3]) catch return c.fail(Error.out_of_memory);
    }

    // A picture at the raster position (glBitmap, glDrawPixels); it
    // belongs to the context from now on
    pub fn picture(c: *Context, texels: []u32, w: i32, h: i32, dx: f32, dy: f32, zoom: [2]f32, bitmap: bool) void {
        const x = c.a.create(tx.Texture) catch return c.a.free(texels);
        x.* = .{ .levels = 1, .alpha = !bitmap, .keyed = bitmap, .serial = tx.newSerial() };
        x.faces[0][0] = .{ .w = w, .h = h, .texels = texels };
        c.temps.append(c.a, x) catch {
            x.deinit(c.a);
            return c.a.destroy(x);
        };
        const cur = &c.s.current;
        if (!cur.position_ok or c.w == 0 or c.render_mode != 0x1C00) return;
        var o = c.pixelState(false);
        o.specular = false;
        o.stage_count = 1;
        o.varyings = 3;
        o.color_key = bitmap;
        o.stages[0] = .{ .color = .{ .op = if (bitmap) TOP.modulate else TOP.select_arg1 }, .alpha = .{ .op = if (bitmap) TOP.modulate else TOP.select_arg1 }, .sampler = .{ .tex = x, .address = @splat(t.ADDRESS.clamp) } };
        const left = @floor(cur.position[0] + dx + 0.5);
        const top = @as(f32, @floatFromInt(c.h)) - @floor(cur.position[1] + dy + 0.5);
        c.rectangle(o, .{ left, top, left + @as(f32, @floatFromInt(w)) * zoom[0], top - @as(f32, @floatFromInt(h)) * zoom[1] }, cur.position[2], clamp01(cur.position_color));
        if (c.temps.items.len >= 256) c.submit();
    }

    pub fn rasterPosition(c: *Context, v: V4) void {
        const one = In{ .p = v, .n = c.s.current.normal, .c = c.s.current.color, .s = c.s.current.second, .t = c.s.current.coords };
        c.lit = c.s.on.contains(.lighting);
        c.active_count = 0;
        c.changed();
        const o = c.process(&c.view(), &one);
        const cur = &c.s.current;
        cur.position_ok = o.code == 0;
        if (o.code != 0) return;
        const p = c.project(&o, false);
        cur.position = .{ p.x + 0.5, @as(f32, @floatFromInt(c.h)) - p.y - 0.5, p.z, o.p[3] };
        cur.position_color = o.c;
    }

    // Row y from the bottom, of the picture in memory
    pub fn rowOf(c: *Context, y: i32) [*]u32 {
        const p: [*]u32 = @ptrCast(@alignCast(c.color.ptr));
        return p + @as(usize, @intCast((c.h - 1 - y) * c.w));
    }

    pub fn depthRow(c: *Context, y: i32) [*]u32 {
        const p: [*]u32 = @ptrCast(@alignCast(c.depth.ptr));
        return p + @as(usize, @intCast((c.h - 1 - y) * c.w));
    }
};
