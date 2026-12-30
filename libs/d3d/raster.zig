// RASTERIZER: triangles, lines, and points in screen coordinates
// into color and depth surfaces, eight pixels at a time. They are
// kept until flush, which draws tile by tile, one core a tile, so
// pixels need no locks and keep the draw order.
const std = @import("std");
const t = @import("types.zig");
const tx = @import("texture.zig");
const fast = @import("fast.zig");
const V4 = t.V4;
const N = tx.N;
const F = tx.F;
const I = tx.I;
const U = tx.U;
const B = tx.B;
const Color = tx.Color;
const splat = tx.splat;

pub const tile = 64;
pub const max_stages = 8;
pub const max_varyings = 2 + max_stages;

pub const ColorFormat = enum {
    r5g6b5,
    x1r5g5b5,
    a1r5g5b5,
    a4r4g4b4,
    r8g8b8,
    x8r8g8b8,
    a8r8g8b8,

    pub fn bytes(f: ColorFormat) usize {
        return switch (f) {
            .x8r8g8b8, .a8r8g8b8 => 4,
            .r8g8b8 => 3,
            else => 2,
        };
    }

    fn hasAlpha(f: ColorFormat) bool {
        return f == .a1r5g5b5 or f == .a4r4g4b4 or f == .a8r8g8b8;
    }
};

// 24-bit depth has 8 bits of stencil or padding on top
pub const DepthFormat = enum {
    d16,
    d24x8,
    d24s8,
    d32,

    pub fn bytes(f: DepthFormat) usize {
        return if (f == .d16) 2 else 4;
    }

    fn top(f: DepthFormat) u32 {
        return switch (f) {
            .d16 => 0xFFFF,
            .d24x8, .d24s8 => 0xFFFFFF,
            .d32 => 0xFFFFFFFF,
        };
    }
};

pub const Target = struct { mem: [*]u8, pitch: usize, w: i32, h: i32, f: ColorFormat };
// stamp: another one after the CPU wrote into it
pub const Depth = struct { mem: [*]u8, pitch: usize, w: i32, h: i32, f: DepthFormat, stamp: u32 = 0 };
pub const Rect = struct { x0: i32, y0: i32, x1: i32, y1: i32 };

// Stage operation on color or alpha; shift: times 1, 2, or 4
pub const Op = struct { op: u32 = t.TOP.disable, arg1: u32 = t.TA.texture, arg2: u32 = t.TA.current, arg0: u32 = t.TA.current, shift: u8 = 0 };

pub const Stage = struct {
    color: Op = .{},
    alpha: Op = .{},
    sampler: ?tx.Sampler = null,
    coord: u8 = 0, // texture coordinate varying (from 0)
    projected: u8 = 0, // the component to divide by (0: none)
    bump: [4]f32 = @splat(0),
    lum_scale: f32 = 0,
    lum_offset: f32 = 0,
    factor: ?V4 = null, // else State.factor
};

// Alpha factors: 0, as the colors
pub const Blend = struct { src: u32, dst: u32, op: BlendOp = .add, src_alpha: u32 = 0, dst_alpha: u32 = 0, op_alpha: BlendOp = .add, color: V4 = @splat(0) };
pub const BlendOp = enum(u8) { add, subtract, reverse_subtract, min, max };
pub const Stencil = struct { func: u32, ref: u32, mask: u32, write: u32, fail: u32, zfail: u32, pass: u32 };

// Pixel pipeline state, shared by many primitives
pub const State = struct {
    target: ?Target,
    depth: ?Depth,
    clip: Rect,
    z_test: bool = false,
    z_write: bool = false,
    z_func: u32 = t.CMP.less_equal,
    z_bias: f32 = 0,
    stencil: ?Stencil = null,
    alpha_test: ?struct { func: u32, ref: f32 } = null,
    blend: ?Blend = null,
    color_mask: u8 = 15, // red 1, green 2, blue 4, alpha 8
    color_key: bool = false,
    dither: bool = false,
    specular: bool = false,
    fog: ?struct { mode: u32, color: V4, start: f32, end: f32, density: f32, w_based: bool } = null,
    factor: V4 = @splat(0),
    stages: [max_stages]Stage = @splat(.{}),
    stage_count: u8 = 0,
    fill: ?fast.Fill = null, // fast.zig loop (null: general code)
    varyings: u8 = 2, // diffuse, specular (alpha: fog), texture coordinates
};

// Screen vertex: x, y, z, 1/w, and varyings
pub const Vertex = struct { x: f32, y: f32, z: f32, rhw: f32, v: [max_varyings]V4 };

pub const Plane = struct { at: V4, dx: V4, dy: V4 };
pub const Flat = struct {
    at: f32,
    dx: f32,
    dy: f32,

    inline fn row(p: Flat, dx: F, dy: f32) F {
        return splat(p.at + p.dy * dy) + splat(p.dx) * dx;
    }
};

pub const Kind = enum { triangle, line, point };

// GPU OFFLOAD: draws the kept primitives into the target memory.
// With clear and sync, the GPU keeps the picture and depth;
// else each flush draws a frame with new depth.
pub const Batch = struct { state: *const State, kind: Kind, first: u32, count: u32, mesh: ?Mesh = null };
// Triangles the GPU clips and culls: first and count are of
// Frame.indices, which count from vertex 0 of the mesh. A vertex
// is `per` fours of floats in Frame.mesh from `at` on: the clip
// space position (z from 0 to w, y down), then the varyings.
pub const Mesh = struct {
    at: u32,
    count: u32,
    per: u32,
    cull: Cull,
    view: View,
    offset: [2]f32 = .{ 0, 0 }, // of the depth: by slope, by units

    pub const Cull = enum(u8) { none, clockwise, counterclockwise };
    pub const View = struct { scale: [3]f32, offset: [3]f32 };
    pub const most = 1 << 16; // fours of floats
};
pub const Frame = struct {
    target: Target,
    batches: []const Batch,
    vertices: []const Vertex,
    mesh: []const V4 = &.{},
    indices: []const u16 = &.{},
    // area: cleared to clear first (null: drawn over the old pixels)
    area: Rect,
    clear: ?u32,
    depth: ?Depth = null,
    drawn: *u32, // batches finished, also when it fails
};
pub const Clear = struct { target: ?Target, depth: ?Depth, area: Rect, color: ?u32, z: ?f32, stencil: ?u32 };
pub const Gpu = struct {
    ctx: *anyopaque,
    // false: the CPU draws the rest
    draw: *const fn (ctx: *anyopaque, f: *const Frame) bool,
    clear: ?*const fn (ctx: *anyopaque, c: *const Clear) bool = null,
    // The picture, and with depth that too, back into memory
    sync: ?*const fn (ctx: *anyopaque, depth: bool) bool = null,
    // Only pixels of it into out, row by row; false: sync has to
    read: ?*const fn (ctx: *anyopaque, depth: bool, r: Rect, out: []u32) bool = null,
    meshes: bool = false,
};

pub const Prim = struct {
    state: *const State,
    kind: Kind,
    // triangles: each edge a*x + b*y + c, 0 or more inside
    a: [3]i32 = undefined,
    b: [3]i32 = undefined,
    c: [3]i64 = undefined,
    // lines: x0, y0, x1, y1
    line: [4]f32 = undefined,
    box: Rect, // inclusive
    ox: f32, // plane origin
    oy: f32,
    z: Flat,
    rhw: Flat,
    flat_w: bool, // 1/w constant
    v: [*]Plane,

    // Fog by w, unless 1/w is 1 everywhere (pretransformed vertices
    // without w give the distance by z)
    pub inline fn byW(p: *const Prim) bool {
        return !p.flat_w or p.rhw.at != 1;
    }
};

// Parallel for: job(arg, i) for each i below count
pub const Run = *const fn (count: usize, job: *const fn (arg: *anyopaque, i: usize) void, arg: *anyopaque) void;

pub fn oneByOne(count: usize, job: *const fn (arg: *anyopaque, i: usize) void, arg: *anyopaque) void {
    for (0..count) |i| job(arg, i);
}

pub const Raster = struct {
    a: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    prims: std.ArrayListUnmanaged(Prim) = .empty,
    bins: std.ArrayListUnmanaged(std.ArrayListUnmanaged(u32)) = .empty,
    across: i32 = 0,
    down: i32 = 0,
    busy: std.ArrayListUnmanaged(u32) = .empty, // tiles with work
    run: Run = oneByOne,
    hurry: bool = true, // fast.zig loops (off in tests: general code only)
    full: bool = false, // flush soon; the owner does it between draws
    gpu: ?Gpu = null,
    ahead: bool = false, // the GPU has a newer picture than the memory
    refused: u32 = 0, // draws by the GPU lower it
    batches: std.ArrayListUnmanaged(Batch) = .empty,
    vertices: std.ArrayListUnmanaged(Vertex) = .empty,
    mesh_vertices: std.ArrayListUnmanaged(V4) = .empty,
    indices: std.ArrayListUnmanaged(u16) = .empty,
    cleared: ?struct { target: Target, area: Rect, color: ?u32 } = null,

    const most = 1 << 16;

    pub fn init(a: std.mem.Allocator) Raster {
        return .{ .a = a, .arena = .init(a) };
    }

    pub fn deinit(r: *Raster) void {
        for (r.bins.items) |*b| b.deinit(r.a);
        r.bins.deinit(r.a);
        r.prims.deinit(r.a);
        r.busy.deinit(r.a);
        r.batches.deinit(r.a);
        r.vertices.deinit(r.a);
        r.mesh_vertices.deinit(r.a);
        r.indices.deinit(r.a);
        r.arena.deinit();
    }

    // State copy for the primitives that follow
    pub fn keep(r: *Raster, s: State) !*const State {
        const p = try r.arena.allocator().create(State);
        p.* = s;
        if (r.hurry) if (fast.kindOf(p)) |k| {
            p.fill = fast.fillOf(k);
        };
        return p;
    }

    pub fn pending(r: *const Raster) bool {
        return r.prims.items.len > 0 or r.batches.items.len > 0 or r.ahead;
    }

    // Queues vertices for the GPU as they are
    fn give(r: *Raster, s: *const State, kind: Kind, vs: []const *const Vertex) !void {
        const n = r.batches.items.len;
        if (n == 0 or r.batches.items[n - 1].state != s or r.batches.items[n - 1].kind != kind or r.batches.items[n - 1].mesh != null)
            try r.batches.append(r.a, .{ .state = s, .kind = kind, .first = @intCast(r.vertices.items.len), .count = 0 });
        for (vs) |v| try r.vertices.append(r.a, v.*);
        r.batches.items[r.batches.items.len - 1].count += @intCast(vs.len);
        if (r.vertices.items.len >= most) r.full = true;
    }

    // Room for the vertices and indices of a mesh, to be filled in;
    // add `base` to each index. The GPU must take meshes.
    pub fn mesh(r: *Raster, s: *const State, view: Mesh.View, cull: Mesh.Cull, offset: [2]f32, per: u32, count: u32, index_count: u32) !struct { vertices: []V4, indices: []u16, base: u16 } {
        const at: u32 = @intCast(r.mesh_vertices.items.len);
        const vertices = try r.mesh_vertices.addManyAsSlice(r.a, per * count);
        errdefer r.mesh_vertices.items.len = at;
        const first: u32 = @intCast(r.indices.items.len);
        const indices = try r.indices.addManyAsSlice(r.a, index_count);
        errdefer r.indices.items.len = first;
        if (at + vertices.len >= most * 4) r.full = true;
        if (r.batches.getLastOrNull()) |*last| if (last.state == s) if (last.mesh) |*m| {
            if (m.per == per and m.cull == cull and std.meta.eql(m.view, view) and std.meta.eql(m.offset, offset) and (m.count + count) * per <= Mesh.most) {
                const b = &r.batches.items[r.batches.items.len - 1];
                b.count += index_count;
                b.mesh.?.count += count;
                return .{ .vertices = vertices, .indices = indices, .base = @intCast(m.count) };
            }
        };
        try r.batches.append(r.a, .{ .state = s, .kind = .triangle, .first = first, .count = index_count, .mesh = .{ .at = at, .count = count, .per = per, .cull = cull, .view = view, .offset = offset } });
        return .{ .vertices = vertices, .indices = indices, .base = 0 };
    }

    // The CPU draws what the GPU refused, without triangles that
    // cross the plane of the eye
    fn drawMesh(r: *Raster, b: *const Batch, m: *const Mesh) void {
        const all = r.mesh_vertices.items[m.at..][0 .. m.count * m.per];
        const indices = r.indices.items[b.first..][0..b.count];
        var i: usize = 0;
        next: while (i + 2 < indices.len) : (i += 3) {
            var v: [3]Vertex = undefined;
            for (&v, indices[i..][0..3]) |*o, k| {
                const from = all[k * m.per ..][0..m.per];
                const p = from[0];
                if (!(p[3] > 0) or @abs(p[0]) > 4 * p[3] or @abs(p[1]) > 4 * p[3]) continue :next;
                o.rhw = 1 / p[3];
                o.x = m.view.offset[0] + p[0] * o.rhw * m.view.scale[0] - 0.5;
                o.y = m.view.offset[1] + p[1] * o.rhw * m.view.scale[1] - 0.5;
                o.z = std.math.clamp(m.view.offset[2] + p[2] * o.rhw * m.view.scale[2], 0, 1);
                @memcpy(o.v[0 .. m.per - 1], from[1..]);
            }
            const area = (v[1].x - v[0].x) * (v[2].y - v[0].y) - (v[2].x - v[0].x) * (v[1].y - v[0].y);
            if (m.cull == @as(Mesh.Cull, if (area > 0) .clockwise else .counterclockwise)) continue;
            if (area != 0 and (m.offset[0] != 0 or m.offset[1] != 0)) {
                const z1 = v[1].z - v[0].z;
                const z2 = v[2].z - v[0].z;
                const dx = (z1 * (v[2].y - v[0].y) - z2 * (v[1].y - v[0].y)) / area;
                const dy = (z2 * (v[1].x - v[0].x) - z1 * (v[2].x - v[0].x)) / area;
                const by = @max(@abs(dx), @abs(dy)) * m.offset[0] + m.offset[1] / 8388608.0;
                for (&v) |*q| q.z = std.math.clamp(q.z + by, 0, 1);
            }
            r.triangle(b.state, &v[0], &v[1], &v[2]) catch {};
        }
    }

    fn flushGpu(r: *Raster) void {
        defer {
            r.mesh_vertices.clearRetainingCapacity();
            r.indices.clearRetainingCapacity();
            r.batches.clearRetainingCapacity();
            r.vertices.clearRetainingCapacity();
            r.cleared = null;
        }
        const c = r.cleared;
        if (r.batches.items.len == 0) {
            if (c) |q| if (q.color) |v| clearColor(q.target, q.area, v);
            return;
        }
        const s = r.batches.items[0].state;
        var drawn: u32 = 0;
        const f: Frame = .{ .target = s.target orelse return, .batches = r.batches.items, .vertices = r.vertices.items, .mesh = r.mesh_vertices.items, .indices = r.indices.items, .area = if (c) |q| q.area else s.clip, .clear = if (c) |q| q.color else null, .depth = s.depth, .drawn = &drawn };
        const g = r.gpu.?;
        if (g.draw(g.ctx, &f)) {
            r.ahead = g.sync != null;
            r.refused -|= 1;
            return;
        }
        r.refuse();
        if (g.sync == null) return;
        const kept = r.gpu;
        r.gpu = null;
        defer r.gpu = kept;
        for (f.batches[drawn..]) |*b| {
            if (b.mesh) |*m| {
                r.drawMesh(b, m);
                continue;
            }
            const vs = f.vertices[b.first..][0..b.count];
            var i: usize = 0;
            while (i < vs.len) switch (b.kind) {
                .triangle => {
                    r.triangle(b.state, &vs[i], &vs[i + 1], &vs[i + 2]) catch {};
                    i += 3;
                },
                .line => {
                    r.line(b.state, &vs[i], &vs[i + 1], false) catch {};
                    i += 2;
                },
                .point => {
                    r.point(b.state, &vs[i]) catch {};
                    i += 1;
                },
            };
        }
        r.flushTiles();
    }

    // Too often, and the CPU alone is faster
    fn refuse(r: *Raster) void {
        r.sync(true);
        r.refused += 4;
        if (r.refused > 64) r.gpu = null;
    }

    pub fn sync(r: *Raster, with_depth: bool) void {
        const g = r.gpu orelse return;
        const f = g.sync orelse return;
        if (!r.ahead and !with_depth) return;
        r.ahead = false;
        if (!f(g.ctx, with_depth)) r.gpu = null;
    }

    // Pixels inside the target, without the rest of it; false: sync
    pub fn read(r: *Raster, depth: bool, area: Rect, out: []u32) bool {
        const g = r.gpu orelse return false;
        const f = g.read orelse return false;
        return f(g.ctx, depth, area, out);
    }

    pub fn clear(r: *Raster, c: *const Clear) void {
        if (r.gpu) |g| if (g.clear) |f| {
            if (f(g.ctx, c)) {
                r.ahead = true;
                return;
            }
            r.refuse();
        };
        if (c.color) |v| if (c.target) |g| clearColor(g, c.area, v);
        if (c.z != null or c.stencil != null) if (c.depth) |b| clearDepth(b, c.area, c.z, c.stencil);
    }

    // Starts the queued drawing; the picture may stay on the GPU
    pub fn submit(r: *Raster) void {
        if (r.gpu != null) r.flushGpu();
        r.flushTiles();
    }

    pub fn flush(r: *Raster) void {
        r.submit();
        r.sync(false);
    }

    fn flushTiles(r: *Raster) void {
        if (r.prims.items.len > 0) {
            r.run(r.busy.items.len, drawTile, r);
            for (r.busy.items) |i| r.bins.items[i].clearRetainingCapacity();
            r.busy.clearRetainingCapacity();
            r.prims.clearRetainingCapacity();
        }
        r.full = false;
        _ = r.arena.reset(.retain_capacity);
    }

    fn fit(r: *Raster, s: *const State) !void {
        const size = if (s.target) |x| .{ x.w, x.h } else if (s.depth) |d| .{ d.w, d.h } else return error.NoTarget;
        const across = @divTrunc(size[0] + tile - 1, tile);
        const down = @divTrunc(size[1] + tile - 1, tile);
        if (across == r.across and down == r.down) return;
        // new target size; the owner has flushed:
        const n: usize = @intCast(across * down);
        while (r.bins.items.len < n) try r.bins.append(r.a, .empty);
        r.across = across;
        r.down = down;
    }

    fn add(r: *Raster, p: Prim) !void {
        try r.fit(p.state);
        const i: u32 = @intCast(r.prims.items.len);
        try r.prims.append(r.a, p);
        var ty = @divTrunc(p.box.y0, tile);
        while (ty <= @divTrunc(p.box.y1, tile)) : (ty += 1) {
            var x = @divTrunc(p.box.x0, tile);
            while (x <= @divTrunc(p.box.x1, tile)) : (x += 1) {
                if (p.kind == .triangle and outside(&p, x * tile, ty * tile)) continue;
                const n: u32 = @intCast(ty * r.across + x);
                const b = &r.bins.items[n];
                if (b.items.len == 0) try r.busy.append(r.a, n);
                try b.append(r.a, i);
            }
        }
    }

    // Is the tile wholly outside an edge?
    fn outside(p: *const Prim, x: i32, y: i32) bool {
        for (0..3) |e| {
            const cx = if (p.a[e] > 0) x + tile - 1 else x;
            const cy = if (p.b[e] > 0) y + tile - 1 else y;
            if (@as(i64, p.a[e]) * cx + @as(i64, p.b[e]) * cy + p.c[e] < 0) return true;
        }
        return false;
    }

    fn planes(r: *Raster, s: *const State, vs: []const *const Vertex, flat_w: bool, g: anytype) ![*]Plane {
        const out = try r.arena.allocator().alloc(Plane, s.varyings);
        for (out, 0..) |*p, i| {
            var q: [3]V4 = undefined;
            for (vs, 0..) |v, k| q[k] = if (flat_w) v.v[i] else v.v[i] * @as(V4, @splat(v.rhw));
            p.* = g.plane4(&q);
        }
        return out.ptr;
    }

    // 1/16-pixel fixed point, as in hardware of the time; pixel
    // centers are at whole numbers
    fn fixed(x: f32) i32 {
        return @intFromFloat(@round(x * 16));
    }

    // Culling is done already: either winding will do. A pixel on an
    // edge belongs to the triangle right of or below it.
    pub fn triangle(r: *Raster, s: *const State, v0: *const Vertex, v1: *const Vertex, v2: *const Vertex) !void {
        var v = [3]*const Vertex{ v0, v1, v2 };
        var x: [3]i32 = undefined;
        var y: [3]i32 = undefined;
        for (0..3) |i| {
            x[i] = fixed(v[i].x);
            y[i] = fixed(v[i].y);
        }
        const area = @as(i64, x[1] - x[0]) * (y[2] - y[0]) - @as(i64, x[2] - x[0]) * (y[1] - y[0]);
        if (area == 0) return;
        if (r.gpu != null) return r.give(s, .triangle, &v);
        if (area < 0) {
            std.mem.swap(*const Vertex, &v[1], &v[2]);
            std.mem.swap(i32, &x[1], &x[2]);
            std.mem.swap(i32, &y[1], &y[2]);
        }
        const box: Rect = .{
            .x0 = @max(s.clip.x0, (@min(x[0], x[1], x[2]) + 15) >> 4),
            .y0 = @max(s.clip.y0, (@min(y[0], y[1], y[2]) + 15) >> 4),
            .x1 = @min(s.clip.x1 - 1, @max(x[0], x[1], x[2]) >> 4),
            .y1 = @min(s.clip.y1 - 1, @max(y[0], y[1], y[2]) >> 4),
        };
        if (box.x0 > box.x1 or box.y0 > box.y1) return;
        var p: Prim = .{ .state = s, .kind = .triangle, .box = box, .ox = v[0].x, .oy = v[0].y, .z = undefined, .rhw = undefined, .flat_w = undefined, .v = undefined };
        for (0..3) |i| {
            const j = (i + 1) % 3;
            const ex = x[j] - x[i];
            const ey = y[j] - y[i];
            p.a[i] = -ey * 16;
            p.b[i] = ex * 16;
            p.c[i] = @as(i64, ey) * x[i] - @as(i64, ex) * y[i];
            // top and left edges keep their pixels:
            if (!(ey < 0 or (ey == 0 and ex > 0))) p.c[i] -= 1;
        }
        const g = Gradient.of(v) orelse return;
        p.z = g.plane(.{ v[0].z, v[1].z, v[2].z });
        p.rhw = g.plane(.{ v[0].rhw, v[1].rhw, v[2].rhw });
        p.flat_w = v[0].rhw == v[1].rhw and v[0].rhw == v[2].rhw;
        p.v = try r.planes(s, &v, p.flat_w, g);
        try r.add(p);
        if (r.prims.items.len >= most) r.full = true;
    }

    pub fn line(r: *Raster, s: *const State, v0: *const Vertex, v1: *const Vertex, last: bool) !void {
        if (r.gpu != null) return r.give(s, .line, &.{ v0, v1 });
        const g = Along.of(v0, v1);
        const box: Rect = .{
            .x0 = @max(s.clip.x0, @as(i32, @intFromFloat(@floor(@min(v0.x, v1.x))))),
            .y0 = @max(s.clip.y0, @as(i32, @intFromFloat(@floor(@min(v0.y, v1.y))))),
            .x1 = @min(s.clip.x1 - 1, @as(i32, @intFromFloat(@ceil(@max(v0.x, v1.x))))),
            .y1 = @min(s.clip.y1 - 1, @as(i32, @intFromFloat(@ceil(@max(v0.y, v1.y))))),
        };
        if (box.x0 > box.x1 or box.y0 > box.y1) return;
        const vs = [2]*const Vertex{ v0, v1 };
        const flat_w = v0.rhw == v1.rhw;
        try r.add(.{
            .state = s,
            .kind = .line,
            .line = .{ v0.x, v0.y, if (last) v1.x + std.math.sign(v1.x - v0.x) * 0.51 else v1.x, if (last) v1.y + std.math.sign(v1.y - v0.y) * 0.51 else v1.y },
            .box = box,
            .ox = v0.x,
            .oy = v0.y,
            .z = g.plane(.{ v0.z, v1.z }),
            .rhw = g.plane(.{ v0.rhw, v1.rhw }),
            .flat_w = flat_w,
            .v = try r.planes(s, &vs, flat_w, g),
        });
    }

    pub fn point(r: *Raster, s: *const State, v: *const Vertex) !void {
        if (r.gpu != null) return r.give(s, .point, &.{v});
        const x: i32 = @intFromFloat(@round(v.x));
        const y: i32 = @intFromFloat(@round(v.y));
        if (x < s.clip.x0 or y < s.clip.y0 or x >= s.clip.x1 or y >= s.clip.y1) return;
        const g = Along{ .dx = 0, .dy = 0 };
        const vs = [1]*const Vertex{v};
        try r.add(.{ .state = s, .kind = .point, .box = .{ .x0 = x, .y0 = y, .x1 = x, .y1 = y }, .ox = v.x, .oy = v.y, .z = g.plane(.{ v.z, v.z }), .rhw = g.plane(.{ v.rhw, v.rhw }), .flat_w = true, .v = try r.planes(s, &vs, true, g) });
    }

    fn drawTile(arg: *anyopaque, i: usize) void {
        const r: *Raster = @ptrCast(@alignCast(arg));
        const n = r.busy.items[i];
        const x = @as(i32, @intCast(n % @as(u32, @intCast(r.across)))) * tile;
        const y = @as(i32, @intCast(n / @as(u32, @intCast(r.across)))) * tile;
        for (r.bins.items[n].items) |k| {
            const p = &r.prims.items[k];
            const box: Rect = .{ .x0 = @max(p.box.x0, x), .y0 = @max(p.box.y0, y), .x1 = @min(p.box.x1, x + tile - 1), .y1 = @min(p.box.y1, y + tile - 1) };
            switch (p.kind) {
                .triangle => if (p.state.fill) |f| f(p, box) else fillTriangle(p, box),
                .line => drawLine(p, box),
                .point => shade(p, box.x0, box.y0, one(0)),
            }
        }
    }
};

// Screen gradient of a value given at three vertices
const Gradient = struct {
    x1: f32,
    y1: f32,
    x2: f32,
    y2: f32,
    k: f32,

    fn of(v: [3]*const Vertex) ?Gradient {
        const x1 = v[1].x - v[0].x;
        const y1 = v[1].y - v[0].y;
        const x2 = v[2].x - v[0].x;
        const y2 = v[2].y - v[0].y;
        const area = x1 * y2 - x2 * y1;
        if (area == 0 or !std.math.isFinite(area)) return null;
        return .{ .x1 = x1, .y1 = y1, .x2 = x2, .y2 = y2, .k = 1 / area };
    }

    fn plane(g: Gradient, q: [3]f32) Flat {
        const a = q[1] - q[0];
        const b = q[2] - q[0];
        return .{ .at = q[0], .dx = (a * g.y2 - b * g.y1) * g.k, .dy = (b * g.x1 - a * g.x2) * g.k };
    }

    fn plane4(g: Gradient, q: *const [3]V4) Plane {
        const a = q[1] - q[0];
        const b = q[2] - q[0];
        const k: V4 = @splat(g.k);
        return .{ .at = q[0], .dx = (a * @as(V4, @splat(g.y2)) - b * @as(V4, @splat(g.y1))) * k, .dy = (b * @as(V4, @splat(g.x1)) - a * @as(V4, @splat(g.x2))) * k };
    }
};

// Gradient of a value given at line ends, along the major axis
const Along = struct {
    dx: f32,
    dy: f32,

    fn of(v0: *const Vertex, v1: *const Vertex) Along {
        const x = v1.x - v0.x;
        const y = v1.y - v0.y;
        if (@abs(x) >= @abs(y)) return .{ .dx = if (x == 0) 0 else 1 / x, .dy = 0 };
        return .{ .dx = 0, .dy = 1 / y };
    }

    fn plane(g: Along, q: [2]f32) Flat {
        return .{ .at = q[0], .dx = (q[1] - q[0]) * g.dx, .dy = (q[1] - q[0]) * g.dy };
    }

    fn plane4(g: Along, q: *const [3]V4) Plane {
        if (g.dx == 0 and g.dy == 0) return .{ .at = q[0], .dx = @splat(0), .dy = @splat(0) };
        const a = q[1] - q[0];
        return .{ .at = q[0], .dx = a * @as(V4, @splat(g.dx)), .dy = a * @as(V4, @splat(g.dy)) };
    }
};

const steps: I = .{ 0, 1, 2, 3, 4, 5, 6, 7 };
const steps_f: F = .{ 0, 1, 2, 3, 4, 5, 6, 7 };

fn one(i: usize) B {
    var m: [N]bool = @splat(false);
    m[i] = true;
    return m;
}

fn fillTriangle(p: *const Prim, box: Rect) void {
    const x0 = box.x0 & ~@as(i32, N - 1);
    // edge values at the corner, clamped to 32 bits: values that
    // far out keep their sign across the tile:
    var e: [3]i32 = undefined;
    var ax: [3]I = undefined;
    const most = 1 << 30;
    for (0..3) |i| {
        e[i] = @intCast(std.math.clamp(@as(i64, p.a[i]) * x0 + @as(i64, p.b[i]) * box.y0 + p.c[i], -most, most));
        ax[i] = @as(I, @splat(p.a[i])) *% steps;
    }
    const zero: I = @splat(0);
    const lo: I = @splat(box.x0);
    const hi: I = @splat(box.x1);
    var y = box.y0;
    while (y <= box.y1) : (y += 1) {
        var x = x0;
        var r = e;
        var seen = false;
        while (x <= box.x1) : (x += N) {
            var in: I = (@as(I, @splat(r[0])) +% ax[0]) | (@as(I, @splat(r[1])) +% ax[1]) | (@as(I, @splat(r[2])) +% ax[2]);
            const xs = @as(I, @splat(x)) + steps;
            in |= (xs - lo) | (hi - xs);
            const m = in >= zero;
            if (@reduce(.Or, m)) {
                seen = true;
                shade(p, x, y, m);
            } else if (seen) break;
            for (0..3) |i| r[i] +%= p.a[i] *% N;
        }
        for (0..3) |i| e[i] +%= p.b[i];
    }
}

fn drawLine(p: *const Prim, box: Rect) void {
    const x0, const y0, const x1, const y1 = p.line;
    const wide = @abs(x1 - x0) >= @abs(y1 - y0);
    const from = if (wide) x0 else y0;
    const to = if (wide) x1 else y1;
    if (from == to) return;
    const slope = if (wide) (y1 - y0) / (x1 - x0) else (x1 - x0) / (y1 - y0);
    // pixels from the start up to, not including, the end:
    const lo_f = if (from < to) @ceil(from - 0.5) else @floor(to + 0.5) + 1;
    const hi_f = if (from < to) @ceil(to - 0.5) - 1 else @floor(from + 0.5);
    var i = @max(@as(i32, @intFromFloat(lo_f)), if (wide) box.x0 else box.y0);
    const end = @min(@as(i32, @intFromFloat(hi_f)), if (wide) box.x1 else box.y1);
    while (i <= end) : (i += 1) {
        const other: i32 = @intFromFloat(@round((if (wide) y0 else x0) + (@as(f32, @floatFromInt(i)) - from) * slope));
        const x = if (wide) i else other;
        const y = if (wide) other else i;
        if (x < box.x0 or x > box.x1 or y < box.y0 or y > box.y1) continue;
        shade(p, x & ~@as(i32, N - 1), y, one(@intCast(x & (N - 1))));
    }
}

inline fn compare(func: u32, a: anytype, b: @TypeOf(a)) B {
    return switch (func) {
        t.CMP.never => @splat(false),
        t.CMP.less => a < b,
        t.CMP.equal => a == b,
        t.CMP.less_equal => a <= b,
        t.CMP.greater => a > b,
        t.CMP.not_equal => a != b,
        t.CMP.greater_equal => a >= b,
        else => @splat(true),
    };
}

inline fn both(a: B, b: B) B {
    return @select(bool, a, b, @as(B, @splat(false)));
}

inline fn not(a: B) B {
    return @select(bool, a, @as(B, @splat(false)), @as(B, @splat(true)));
}

inline fn pick(m: B, a: F, b: F) F {
    return @select(f32, m, a, b);
}

// Eight pixels from a row (n: those inside the surface)
fn loadRow(comptime T: type, p: [*]const u8, n: usize) U {
    if (n >= N) {
        const v: *align(1) const [N]T = @ptrCast(p);
        return @as(@Vector(N, T), v.*);
    }
    var v: [N]u32 = @splat(0);
    const q: [*]align(1) const T = @ptrCast(p);
    for (0..n) |i| v[i] = q[i];
    return v;
}

fn storeRow(comptime T: type, p: [*]u8, n: usize, v: U, m: B) void {
    const narrow: @Vector(N, T) = @truncate(v);
    if (n >= N) {
        const d: *align(1) [N]T = @ptrCast(p);
        d.* = @select(T, m, narrow, @as(@Vector(N, T), d.*));
        return;
    }
    const a: [N]T = narrow;
    const on: [N]bool = m;
    const q: [*]align(1) T = @ptrCast(p);
    for (0..n) |i| if (on[i]) {
        q[i] = a[i];
    };
}

// D3DSTENCILOP: 1 keep, 2 zero, 3 replace, 4 incrsat, 5 decrsat,
// 6 invert, 7 incr, 8 decr
fn stencilOp(op: u32, v: U, ref: u32) U {
    const o: U = @splat(1);
    const top: U = @splat(255);
    return switch (op) {
        2 => @splat(0),
        3 => @splat(ref),
        4 => @min(v + o, top),
        5 => @select(u32, v == @as(U, @splat(0)), v, v -% o),
        6 => ~v & top,
        7 => (v + o) & top,
        8 => (v -% o) & top,
        else => v,
    };
}

// Shades eight pixels from x, y on (those in mask)
fn shade(p: *const Prim, x: i32, y: i32, mask0: B) void {
    const s = p.state;
    var mask = mask0;
    const dx = splat(@as(f32, @floatFromInt(x)) - p.ox) + steps_f;
    const dy = @as(f32, @floatFromInt(y)) - p.oy;

    // DEPTH AND STENCIL
    var z_old: U = undefined;
    var z_new: U = undefined;
    var z_at: [*]u8 = undefined;
    var z_room: usize = 0;
    const late = s.alpha_test != null or s.color_key; // decided after texturing
    var passed = mask;
    var failed_stencil: B = @splat(false);
    if (s.depth) |d| {
        z_at = d.mem + @as(usize, @intCast(y)) * d.pitch + @as(usize, @intCast(x)) * d.f.bytes();
        z_room = @intCast(@max(0, d.w - x));
        z_old = if (d.f == .d16) loadRow(u16, z_at, z_room) else loadRow(u32, z_at, z_room);
        const zf = @min(@max(p.z.row(dx, dy) - splat(s.z_bias), splat(0)), splat(1));
        z_new = switch (d.f) {
            .d16 => @intFromFloat(zf * splat(65535) + splat(0.5)),
            .d24x8, .d24s8 => @intFromFloat(zf * splat(16777215)),
            .d32 => blk: {
                const wide: @Vector(N, f64) = zf;
                break :blk @intFromFloat(wide * @as(@Vector(N, f64), @splat(4294967295)));
            },
        };
        if (s.stencil) |st| if (d.f == .d24s8) {
            const ref: U = @splat(st.ref & st.mask);
            const ok = compare(st.func, ref, z_old >> @splat(24) & @as(U, @splat(st.mask)));
            failed_stencil = both(mask, not(ok));
            passed = both(mask, ok);
        };
        if (s.z_test) passed = both(passed, compare(s.z_func, z_new, z_old & @as(U, @splat(d.f.top()))));
        if (s.stencil == null and !@reduce(.Or, passed)) return;
    }

    // COLOR
    var cur: Color = undefined;
    const draw = @reduce(.Or, passed);
    if (draw and (s.target != null or late)) {
        const w: F = if (p.flat_w) undefined else splat(1) / p.rhw.row(dx, dy);
        var v: [max_varyings]Color = undefined;
        for (0..s.varyings) |i| {
            const q = &p.v[i];
            const at = q.at + q.dy * @as(V4, @splat(dy));
            var c: Color = .{
                .r = splat(at[0]) + splat(q.dx[0]) * dx,
                .g = splat(at[1]) + splat(q.dx[1]) * dx,
                .b = splat(at[2]) + splat(q.dx[2]) * dx,
                .a = splat(at[3]) + splat(q.dx[3]) * dx,
            };
            if (!p.flat_w) {
                c.r *= w;
                c.g *= w;
                c.b *= w;
                c.a *= w;
            }
            v[i] = c;
        }
        cur = textured(p, s, &v, dx, dy, &passed);
        if (s.alpha_test) |at| passed = both(passed, compare(at.func, @round(cur.a * splat(255)), splat(at.ref)));
        if (s.specular) {
            cur.r += v[1].r;
            cur.g += v[1].g;
            cur.b += v[1].b;
        }
        if (s.fog) |f| {
            const k = if (f.mode == t.FOG.none) v[1].a else fogOf(f, if (!f.w_based or !p.byW()) p.z.row(dx, dy) else if (p.flat_w) splat(1 / p.rhw.at) else w);
            const q = @min(@max(k, splat(0)), splat(1));
            cur.r = cur.r * q + splat(f.color[0]) * (splat(1) - q);
            cur.g = cur.g * q + splat(f.color[1]) * (splat(1) - q);
            cur.b = cur.b * q + splat(f.color[2]) * (splat(1) - q);
        }
    }

    // DEPTH AND STENCIL WRITE
    if (s.depth) |d| {
        const top: U = @splat(d.f.top());
        var out = z_old;
        var touched: B = @splat(false);
        if (s.z_write and s.z_test) {
            out = @select(u32, passed, (z_old & ~top) | z_new, z_old);
            touched = passed;
        }
        if (s.stencil) |st| if (d.f == .d24s8) {
            const old = z_old >> @splat(24);
            var new = @select(u32, failed_stencil, stencilOp(st.fail, old, st.ref), stencilOp(st.zfail, old, st.ref));
            new = @select(u32, passed, stencilOp(st.pass, old, st.ref), new);
            const wm: U = @splat(st.write);
            new = (old & ~wm) | (new & wm & @as(U, @splat(255)));
            out = (out & @as(U, @splat(0xFFFFFF))) | new << @splat(24);
            touched = mask;
        };
        if (@reduce(.Or, touched)) {
            if (d.f == .d16) storeRow(u16, z_at, z_room, out, touched) else storeRow(u32, z_at, z_room, out, touched);
        }
    }
    mask = passed;
    if (!@reduce(.Or, mask)) return;
    const tg = s.target orelse return;
    const at = tg.mem + @as(usize, @intCast(y)) * tg.pitch + @as(usize, @intCast(x)) * tg.f.bytes();
    const room: usize = @intCast(@max(0, tg.w - x));
    if (s.blend) |*b| cur = blended(cur, loadColor(tg.f, at, room), b);
    if (s.color_mask != 15) {
        const old = loadColor(tg.f, at, room);
        if (s.color_mask & 1 == 0) cur.r = old.r;
        if (s.color_mask & 2 == 0) cur.g = old.g;
        if (s.color_mask & 4 == 0) cur.b = old.b;
        if (s.color_mask & 8 == 0) cur.a = old.a;
    }
    storeColor(tg.f, at, room, cur, mask, if (s.dither) ditherRow(y) else splat(0.5));
}

// Fog factor at a depth (1: no fog)
fn fogOf(f: anytype, d: F) F {
    return switch (f.mode) {
        t.FOG.linear => (splat(f.end) - d) * splat(if (f.end == f.start) 1 else 1 / (f.end - f.start)),
        t.FOG.exp => @exp(-d * splat(f.density)),
        else => blk: {
            const q = d * splat(f.density);
            break :blk @exp(-q * q);
        },
    };
}

// TEXTURE STAGES

const Ctx = struct { diffuse: *const Color, specular: *const Color, cur: Color, tex: Color, factor: Color, all: [max_stages]Color = undefined };

inline fn argOf(c: *const Ctx, which: u32) Color {
    var v = switch (which & 0xF) {
        t.TA.diffuse => c.diffuse.*,
        t.TA.texture => c.tex,
        t.TA.factor => c.factor,
        t.TA.specular => c.specular.*,
        8...15 => c.all[which & 7],
        else => c.cur,
    };
    if (which & t.TA.alpha_replicate != 0) v = .{ .r = v.a, .g = v.a, .b = v.a, .a = v.a };
    if (which & t.TA.complement != 0) v = .{ .r = splat(1) - v.r, .g = splat(1) - v.g, .b = splat(1) - v.b, .a = splat(1) - v.a };
    return v;
}

inline fn sat(x: F) F {
    return @min(@max(x, splat(0)), splat(1));
}

// One channel: a, b arguments; aa: argument 1 alpha
inline fn operate(op: u32, a: F, b: F, aa: F, o: F, c: *const Ctx) F {
    return sat(switch (op) {
        t.TOP.multiply_add => o + a * b,
        t.TOP.lerp => a * o + b * (splat(1) - o),
        t.TOP.select_arg1 => a,
        t.TOP.select_arg2 => b,
        t.TOP.modulate, t.TOP.premodulate => a * b,
        t.TOP.modulate_2x => a * b * splat(2),
        t.TOP.modulate_4x => a * b * splat(4),
        t.TOP.add => a + b,
        t.TOP.add_signed => a + b - splat(0.5),
        t.TOP.add_signed_2x => (a + b - splat(0.5)) * splat(2),
        t.TOP.subtract => a - b,
        t.TOP.add_smooth => a + b - a * b,
        t.TOP.blend_diffuse_alpha => a * c.diffuse.a + b * (splat(1) - c.diffuse.a),
        t.TOP.blend_texture_alpha => a * c.tex.a + b * (splat(1) - c.tex.a),
        t.TOP.blend_factor_alpha => a * c.factor.a + b * (splat(1) - c.factor.a),
        t.TOP.blend_texture_alpha_pm => a + b * (splat(1) - c.tex.a),
        t.TOP.blend_current_alpha => a * c.cur.a + b * (splat(1) - c.cur.a),
        t.TOP.modulate_alpha_add_color => a + aa * b,
        t.TOP.modulate_color_add_alpha => a * b + aa,
        t.TOP.modulate_inv_alpha_add_color => (splat(1) - aa) * b + a,
        t.TOP.modulate_inv_color_add_alpha => (splat(1) - a) * b + aa,
        else => a,
    });
}

// Runs the texture stages; color-keyed texels leave mask
fn alphaPart(g: *const Stage, c: *const Ctx) F {
    if (g.alpha.op == t.TOP.disable) return c.cur.a;
    const a = argOf(c, g.alpha.arg1).a;
    return operate(g.alpha.op, a, argOf(c, g.alpha.arg2).a, a, argOf(c, g.alpha.arg0).a, c);
}

inline fn shifted(g: *const Stage, x: Color) Color {
    var c = x;
    if (g.color.shift != 0) {
        const by = splat(@floatFromInt(@as(u32, 1) << @intCast(g.color.shift)));
        c.r = sat(c.r * by);
        c.g = sat(c.g * by);
        c.b = sat(c.b * by);
    }
    if (g.alpha.shift != 0) c.a = sat(c.a * splat(@floatFromInt(@as(u32, 1) << @intCast(g.alpha.shift))));
    return c;
}

fn textured(p: *const Prim, s: *const State, v: *const [max_varyings]Color, dx: F, dy: f32, mask: *B) Color {
    var c: Ctx = .{ .diffuse = &v[0], .specular = &v[1], .cur = v[0], .tex = undefined, .factor = Color.all(s.factor) };
    var bump: ?[2]F = null;
    var light: ?F = null;
    for (s.stages[0..s.stage_count], 0..) |*g, stage| {
        if (g.sampler) |*sm| {
            const q = &v[2 + g.coord];
            var u = q.r;
            var w = q.g;
            if (g.projected != 0) {
                const by = splat(1) / switch (g.projected) {
                    2 => q.g,
                    3 => q.b,
                    else => q.a,
                };
                u *= by;
                w *= by;
            }
            if (bump) |b| {
                u += b[0];
                w += b[1];
                bump = null;
            }
            const lod = if (sm.tex.levels > 1 or sm.mag_linear != sm.min_linear) levelOf(p, g, sm, dx, dy, mask.*) else 0;
            c.tex = Color.unpack(tx.sample(sm, u, w, q.b, lod, mask.*));
            if (light) |l| {
                c.tex.r *= l;
                c.tex.g *= l;
                c.tex.b *= l;
                light = null;
            }
            if (s.color_key and sm.tex.keyed) {
                mask.* = both(mask.*, c.tex.a > splat(0.5));
                if (!sm.tex.alpha) c.tex.a = splat(1);
            }
            c.all[stage] = c.tex;
        }
        if (g.color.op == t.TOP.bump_env_map or g.color.op == t.TOP.bump_env_map_luminance) {
            // texels hold signed du, dv, and luminance:
            const du = c.tex.r * splat(255.0 / 128.0) - splat(1);
            const dv = c.tex.g * splat(255.0 / 128.0) - splat(1);
            bump = .{ du * splat(g.bump[0]) + dv * splat(g.bump[2]), du * splat(g.bump[1]) + dv * splat(g.bump[3]) };
            if (g.color.op == t.TOP.bump_env_map_luminance) light = sat(c.tex.b * splat(g.lum_scale) + splat(g.lum_offset));
            continue;
        }
        if (g.factor) |f| c.factor = Color.all(f);
        const a = argOf(&c, g.color.arg1);
        const b = argOf(&c, g.color.arg2);
        const o: Color = if (g.color.op >= t.TOP.multiply_add) argOf(&c, g.color.arg0) else undefined;
        var out: Color = undefined;
        if (g.color.op == t.TOP.dot_product3 or g.color.op == t.TOP.dot_rgb) {
            const h = splat(0.5);
            const d = sat(((a.r - h) * (b.r - h) + (a.g - h) * (b.g - h) + (a.b - h) * (b.b - h)) * splat(4));
            out = .{ .r = d, .g = d, .b = d, .a = d };
            if (g.color.op == t.TOP.dot_rgb) out.a = alphaPart(g, &c);
            c.cur = shifted(g, out);
            continue;
        }
        out.r = operate(g.color.op, a.r, b.r, a.a, o.r, &c);
        out.g = operate(g.color.op, a.g, b.g, a.a, o.g, &c);
        out.b = operate(g.color.op, a.b, b.b, a.a, o.b, &c);
        out.a = alphaPart(g, &c);
        c.cur = shifted(g, out);
    }
    return c.cur;
}

// LOD: log2 of texels a pixel, at the first pixel in mask
fn levelOf(p: *const Prim, g: *const Stage, sm: *const tx.Sampler, dx: F, dy: f32, mask: B) f32 {
    const i: usize = @ctz(@as(u8, @bitCast(mask)));
    const x = dx[i];
    const q = &p.v[2 + g.coord];
    var c = q.at + q.dx * @as(V4, @splat(x)) + q.dy * @as(V4, @splat(dy));
    var ax = q.dx;
    var ay = q.dy;
    if (!p.flat_w) {
        const r = p.rhw.at + p.rhw.dx * x + p.rhw.dy * dy;
        const w: V4 = @splat(1 / r);
        c *= w;
        ax = (ax - c * @as(V4, @splat(p.rhw.dx))) * w;
        ay = (ay - c * @as(V4, @splat(p.rhw.dy))) * w;
    }
    const l = &sm.tex.faces[0][0];
    const size: V4 = .{ @floatFromInt(l.w), @floatFromInt(l.h), if (sm.tex.cube) @floatFromInt(l.w) else if (sm.tex.volume) @floatFromInt(l.d) else 0, 0 };
    ax *= size;
    ay *= size;
    const m = @max(t.dot3(ax, ax), t.dot3(ay, ay));
    if (!(m > 0) or !std.math.isFinite(m)) return 0;
    return 0.5 * @log2(m);
}

// BLENDING

inline fn factorOf(f: u32, s: *const Color, d: *const Color, k: *const Color) Color {
    const o = splat(1);
    return switch (f) {
        t.BLEND.zero => Color.all(@splat(0)),
        t.BLEND.src_color => s.*,
        t.BLEND.inv_src_color => .{ .r = o - s.r, .g = o - s.g, .b = o - s.b, .a = o - s.a },
        t.BLEND.src_alpha, t.BLEND.both_src_alpha => .{ .r = s.a, .g = s.a, .b = s.a, .a = s.a },
        t.BLEND.inv_src_alpha, t.BLEND.both_inv_src_alpha => .{ .r = o - s.a, .g = o - s.a, .b = o - s.a, .a = o - s.a },
        t.BLEND.dest_alpha => .{ .r = d.a, .g = d.a, .b = d.a, .a = d.a },
        t.BLEND.inv_dest_alpha => .{ .r = o - d.a, .g = o - d.a, .b = o - d.a, .a = o - d.a },
        t.BLEND.dest_color => d.*,
        t.BLEND.inv_dest_color => .{ .r = o - d.r, .g = o - d.g, .b = o - d.b, .a = o - d.a },
        t.BLEND.src_alpha_sat => blk: {
            const m = @min(s.a, o - d.a);
            break :blk .{ .r = m, .g = m, .b = m, .a = o };
        },
        t.BLEND.constant => k.*,
        t.BLEND.inv_constant => .{ .r = o - k.r, .g = o - k.g, .b = o - k.b, .a = o - k.a },
        t.BLEND.constant_alpha => .{ .r = k.a, .g = k.a, .b = k.a, .a = k.a },
        t.BLEND.inv_constant_alpha => .{ .r = o - k.a, .g = o - k.a, .b = o - k.a, .a = o - k.a },
        else => Color.all(@splat(1)),
    };
}

inline fn combine(op: BlendOp, s: F, d: F, a: F, b: F) F {
    return switch (op) {
        .add => s * a + d * b,
        .subtract => s * a - d * b,
        .reverse_subtract => d * b - s * a,
        .min => @min(s, d),
        .max => @max(s, d),
    };
}

fn blended(s0: Color, d: Color, w: *const Blend) Color {
    const s: Color = .{ .r = sat(s0.r), .g = sat(s0.g), .b = sat(s0.b), .a = sat(s0.a) };
    // BOTHSRCALPHA and BOTHINVSRCALPHA set the destination too:
    const df = switch (w.src) {
        t.BLEND.both_src_alpha => t.BLEND.inv_src_alpha,
        t.BLEND.both_inv_src_alpha => t.BLEND.src_alpha,
        else => w.dst,
    };
    const k = Color.all(w.color);
    const a = factorOf(w.src, &s, &d, &k);
    const b = factorOf(df, &s, &d, &k);
    const aa = if (w.src_alpha == 0) a.a else factorOf(w.src_alpha, &s, &d, &k).a;
    const ba = if (w.dst_alpha == 0) b.a else factorOf(w.dst_alpha, &s, &d, &k).a;
    return .{ .r = combine(w.op, s.r, d.r, a.r, b.r), .g = combine(w.op, s.g, d.g, a.g, b.g), .b = combine(w.op, s.b, d.b, a.b, b.b), .a = combine(w.op_alpha, s.a, d.a, aa, ba) };
}

// PIXELS IN MEMORY

inline fn bits(v: U, shift: u5, width: u5) F {
    const m: u32 = (@as(u32, 1) << width) - 1;
    return @as(F, @floatFromInt(v >> @splat(shift) & @as(U, @splat(m)))) * splat(1 / @as(f32, @floatFromInt(m)));
}

fn loadColor(f: ColorFormat, p: [*]const u8, n: usize) Color {
    switch (f) {
        .a8r8g8b8, .x8r8g8b8 => {
            var c = Color.unpack(loadRow(u32, p, n));
            if (f == .x8r8g8b8) c.a = splat(1);
            return c;
        },
        .r8g8b8 => {
            var v: [N]u32 = @splat(0);
            for (0..@min(n, N)) |i| v[i] = tx.load(p + i * 3, 3);
            var c = Color.unpack(v);
            c.a = splat(1);
            return c;
        },
        else => {},
    }
    const v = loadRow(u16, p, n);
    return switch (f) {
        .r5g6b5 => .{ .r = bits(v, 11, 5), .g = bits(v, 5, 6), .b = bits(v, 0, 5), .a = splat(1) },
        .a4r4g4b4 => .{ .r = bits(v, 8, 4), .g = bits(v, 4, 4), .b = bits(v, 0, 4), .a = bits(v, 12, 4) },
        else => .{ .r = bits(v, 10, 5), .g = bits(v, 5, 5), .b = bits(v, 0, 5), .a = if (f.hasAlpha()) bits(v, 15, 1) else splat(1) },
    };
}

inline fn into(x: F, width: u5, shift: u5, round: F) U {
    const top: f32 = @floatFromInt((@as(u32, 1) << width) - 1);
    return @as(U, @intFromFloat(@min(sat(x) * splat(top) + round, splat(top)))) << @splat(shift);
}

fn storeColor(f: ColorFormat, p: [*]u8, n: usize, c: Color, m: B, round: F) void {
    const h = splat(0.5);
    switch (f) {
        .a8r8g8b8 => storeRow(u32, p, n, c.pack(), m),
        .x8r8g8b8 => storeRow(u32, p, n, c.pack() & @as(U, @splat(0xFFFFFF)), m),
        .r8g8b8 => {
            const v: [N]u32 = c.pack();
            const on: [N]bool = m;
            for (0..@min(n, N)) |i| if (on[i]) {
                p[i * 3] = @truncate(v[i]);
                p[i * 3 + 1] = @truncate(v[i] >> 8);
                p[i * 3 + 2] = @truncate(v[i] >> 16);
            };
        },
        .r5g6b5 => storeRow(u16, p, n, into(c.r, 5, 11, round) | into(c.g, 6, 5, round) | into(c.b, 5, 0, round), m),
        .a4r4g4b4 => storeRow(u16, p, n, into(c.a, 4, 12, h) | into(c.r, 4, 8, round) | into(c.g, 4, 4, round) | into(c.b, 4, 0, round), m),
        else => {
            var v = into(c.r, 5, 10, round) | into(c.g, 5, 5, round) | into(c.b, 5, 0, round);
            if (f == .a1r5g5b5) v |= into(c.a, 1, 15, h);
            storeRow(u16, p, n, v, m);
        },
    }
}

const bayer = [4][4]f32{ .{ 0, 8, 2, 10 }, .{ 12, 4, 14, 6 }, .{ 3, 11, 1, 9 }, .{ 15, 7, 13, 5 } };

fn ditherRow(y: i32) F {
    const r = bayer[@intCast(y & 3)];
    var v: [N]f32 = undefined;
    for (&v, 0..) |*q, i| q.* = (r[i & 3] + 0.5) / 16.0;
    return v;
}

// CLEARING

pub fn clearColor(g: Target, r: Rect, c: u32) void {
    const v = Color.all(t.color(c));
    var y = @max(0, r.y0);
    while (y < @min(g.h, r.y1)) : (y += 1) {
        const row = g.mem + @as(usize, @intCast(y)) * g.pitch;
        var x = @max(0, r.x0);
        while (x < @min(g.w, r.x1)) : (x += N) {
            const n: usize = @intCast(@min(g.w, r.x1) - x);
            storeColor(g.f, row + @as(usize, @intCast(x)) * g.f.bytes(), n, v, @splat(true), splat(0.5));
        }
    }
}

pub fn clearDepth(d: Depth, r: Rect, z: ?f32, stencil: ?u32) void {
    const top = d.f.top();
    const zv: u32 = @intFromFloat(std.math.clamp(@as(f64, z orelse 0), 0, 1) * @as(f64, @floatFromInt(top)));
    var value: u32 = zv;
    var mask: u32 = if (z != null) top else 0;
    if (d.f == .d24s8) if (stencil) |st| {
        value |= (st & 255) << 24;
        mask |= 0xFF000000;
    };
    if (mask == 0) return;
    var y = @max(0, r.y0);
    while (y < @min(d.h, r.y1)) : (y += 1) {
        const row = d.mem + @as(usize, @intCast(y)) * d.pitch;
        const x0: usize = @intCast(@max(0, r.x0));
        const x1: usize = @intCast(@max(0, @min(d.w, r.x1)));
        if (x0 >= x1) return;
        if (d.f == .d16) {
            const q: [*]align(1) u16 = @ptrCast(row);
            @memset(q[x0..x1], @truncate(value));
        } else {
            const q: [*]align(1) u32 = @ptrCast(row);
            if (mask == 0xFFFFFFFF or d.f == .d24x8) @memset(q[x0..x1], value) else for (q[x0..x1]) |*e| e.* = (e.* & ~mask) | (value & mask);
        }
    }
}
