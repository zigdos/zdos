// raster.Gpu over the GPU table (src/kernel/gpu.zig): the target
// and depth buffers stay on the GPU until the CPU needs them
const std = @import("std");
const raster = @import("raster.zig");
const tx = @import("texture.zig");
const t = @import("types.zig");

pub fn Backend(comptime gpu: type) type {
    return struct {
        a: std.mem.Allocator,
        g: *const gpu.Gpu,
        client: u32,
        color: Plane = .{},
        depth: Plane = .{},
        shown: Plane = .{}, // the last finished picture (picture)
        stamp: u32 = 0,
        textures: std.AutoHashMapUnmanaged(u64, Copy) = .empty, // by serial
        slices: [32]Slice = @splat(.{}),
        draws: u64 = 0,
        vertices: std.ArrayListUnmanaged([4]f32) = .empty,

        const Self = @This();
        const Copy = struct { handle: gpu.Handle, used: u64 };
        // A volume at one depth, for cards without volumes
        const Slice = struct { handle: gpu.Handle = 0, used: u64 = 0, serial: u64 = 0, w: f32 = 0, linear: bool = false, address: u32 = 0, border: u32 = 0 };
        const Plane = struct {
            handle: gpu.Handle = 0,
            format: gpu.Format = .none,
            w: i32 = 0,
            h: i32 = 0,
            mem: ?[*]u8 = null,
            pitch: usize = 0,
            bytes: bool = false, // memory and GPU hold the same format
            valid: bool = false, // the GPU has the picture
        };
        const most_vertices = 6 << 10; // of a draw

        pub fn init(a: std.mem.Allocator, g: *const gpu.Gpu, client: u32) Self {
            return .{ .a = a, .g = g, .client = client };
        }

        pub fn deinit(b: *Self) void {
            var it = b.textures.valueIterator();
            while (it.next()) |c| b.g.texture_free(b.g.ctx, c.handle);
            b.textures.deinit(b.a);
            for (b.slices[0..]) |*x| if (x.handle != 0) b.g.texture_free(b.g.ctx, x.handle);
            b.vertices.deinit(b.a);
            for ([_]*Plane{ &b.color, &b.depth, &b.shown }) |p| if (p.handle != 0) b.g.texture_free(b.g.ctx, p.handle);
        }

        pub fn hook(b: *Self) raster.Gpu {
            return .{ .ctx = b, .draw = draw, .clear = clear, .sync = sync, .read = read, .meshes = b.g.features & gpu.Feature.programs != 0 };
        }

        // THE TARGET

        fn all(p: *const Plane) gpu.Box {
            return .{ .w = @intCast(p.w), .h = @intCast(p.h) };
        }

        fn fit(b: *Self, p: *Plane, format: gpu.Format, w: i32, h: i32, mem: [*]u8, pitch: usize) bool {
            if (p.handle == 0 or p.format != format or p.w != w or p.h != h) {
                if (w <= 0 or h <= 0 or w > b.g.max_size or h > b.g.max_size) return false;
                if (p.handle != 0) b.g.texture_free(b.g.ctx, p.handle);
                p.* = .{ .format = format, .w = w, .h = h };
                p.handle = b.g.texture(b.g.ctx, b.client, &.{ .format = format, .width = @intCast(w), .height = @intCast(h), .target = 1 });
                if (p.handle == 0) return false;
            }
            if (p.mem != mem or p.pitch != pitch) p.valid = false;
            p.mem = mem;
            p.pitch = pitch;
            return true;
        }

        fn fill(b: *Self, p: *Plane) bool {
            if (p.valid) return true;
            p.valid = !p.bytes or b.g.texture_write(b.g.ctx, p.handle, &all(p), p.mem.?, p.pitch);
            return p.valid;
        }

        fn setColor(b: *Self, x: raster.Target) bool {
            const f: gpu.Format = switch (x.f) {
                .x8r8g8b8 => .bgrx8,
                .a8r8g8b8 => .bgra8,
                .r5g6b5 => .b5g6r5,
                .a1r5g5b5, .x1r5g5b5 => .bgr5a1,
                .a4r4g4b4 => .bgra4,
                else => return false,
            };
            if (!b.fit(&b.color, f, x.w, x.h, x.mem, x.pitch)) return false;
            b.color.bytes = true;
            return true;
        }

        fn setDepth(b: *Self, x: raster.Depth) bool {
            if (!b.fit(&b.depth, if (x.f == .d16) .d16 else .d24s8, x.w, x.h, x.mem, x.pitch)) return false;
            b.depth.bytes = x.f != .d32;
            if (b.stamp != x.stamp) b.depth.valid = false;
            b.stamp = x.stamp;
            return true;
        }

        fn whole(p: *const Plane, r: raster.Rect) bool {
            return r.x0 <= 0 and r.y0 <= 0 and r.x1 >= p.w and r.y1 >= p.h;
        }

        fn rect(r: raster.Rect) gpu.Rect {
            return .{ .x = r.x0, .y = r.y0, .w = @max(0, r.x1 - r.x0), .h = @max(0, r.y1 - r.y0) };
        }

        fn clear(ctx: *anyopaque, c: *const raster.Clear) bool {
            const b: *Self = @ptrCast(@alignCast(ctx));
            if (c.area.x0 >= c.area.x1 or c.area.y0 >= c.area.y1) return true;
            var o: gpu.Clear = .{ .flags = 0, .area = rect(c.area) };
            if (c.color) |v| if (c.target) |x| {
                if (!b.setColor(x)) return false;
                if (!whole(&b.color, c.area) and !b.fill(&b.color)) return false;
                b.color.valid = true;
                o.flags |= gpu.ClearFlag.color;
                o.targets[0].texture = b.color.handle;
                o.color = t.color(v);
            };
            if (c.z != null or c.stencil != null) if (c.depth) |x| {
                if (!b.setDepth(x)) return false;
                const both = c.z != null and (c.stencil != null or x.f != .d24s8);
                if (!(both and whole(&b.depth, c.area)) and !b.fill(&b.depth)) return false;
                b.depth.valid = true;
                o.depth.texture = b.depth.handle;
                if (c.z) |z| {
                    o.flags |= gpu.ClearFlag.depth;
                    o.z = std.math.clamp(z, 0, 1);
                }
                if (c.stencil) |v| if (x.f == .d24s8) {
                    o.flags |= gpu.ClearFlag.stencil;
                    o.stencil = v & 255;
                };
            };
            return o.flags == 0 or b.g.clear(b.g.ctx, &o);
        }

        // The CPU writes the memory next, so it's sent again
        fn sync(ctx: *anyopaque, with_depth: bool) bool {
            const b: *Self = @ptrCast(@alignCast(ctx));
            if (b.color.valid and !b.g.texture_read(b.g.ctx, b.color.handle, &all(&b.color), b.color.mem.?, b.color.pitch)) return false;
            b.color.valid = false;
            if (!with_depth or !b.depth.valid or !b.depth.bytes) return true;
            if (!b.g.texture_read(b.g.ctx, b.depth.handle, &all(&b.depth), b.depth.mem.?, b.depth.pitch)) return false;
            b.depth.valid = false;
            return true;
        }

        fn read(ctx: *anyopaque, with_depth: bool, r: raster.Rect, out: []u32) bool {
            const b: *Self = @ptrCast(@alignCast(ctx));
            const p = if (with_depth) &b.depth else &b.color;
            if (!p.valid or !p.bytes) return false;
            if (p.format != @as(gpu.Format, if (with_depth) .d24s8 else .bgra8) and (with_depth or p.format != .bgrx8)) return false;
            const w: u32 = @intCast(r.x1 - r.x0);
            const box: gpu.Box = .{ .x = @intCast(r.x0), .y = @intCast(r.y0), .w = w, .h = @intCast(r.y1 - r.y0) };
            return b.g.texture_read(b.g.ctx, p.handle, &box, @ptrCast(out.ptr), w * 4);
        }

        // A copy of the target for the window server to show; 0: only
        // the CPU can
        pub fn picture(b: *Self) gpu.Handle {
            const c = &b.color;
            if (!c.valid or b.g.features & gpu.Feature.present == 0) return 0;
            if (c.format != .bgra8 and c.format != .bgrx8) return 0;
            if (!b.fit(&b.shown, c.format, c.w, c.h, c.mem.?, c.pitch)) return 0;
            if (!b.g.texture_copy(b.g.ctx, b.shown.handle, &all(c), c.handle, 0, 0, 0, 0)) return 0;
            b.g.flush(b.g.ctx);
            return b.shown.handle;
        }

        // TEXTURES

        fn copyOf(b: *Self, x: *const tx.Texture) gpu.Handle {
            const e = b.textures.getOrPut(b.a, x.serial) catch return 0;
            if (!e.found_existing) {
                e.value_ptr.* = .{ .handle = b.send(x), .used = 0 };
                if (e.value_ptr.handle == 0) {
                    _ = b.textures.remove(x.serial);
                    return 0;
                }
            }
            e.value_ptr.used = b.draws;
            return e.value_ptr.handle;
        }

        fn send(b: *Self, x: *const tx.Texture) gpu.Handle {
            const top = x.faces[0][0];
            // no more levels than the size has:
            const levels = @min(x.levels, 32 - @clz(@as(u32, @intCast(@max(top.w, top.h, top.d)))));
            if (b.g.features & gpu.Feature.any_size == 0 and (@popCount(top.w) != 1 or @popCount(top.h) != 1 or @popCount(top.d) != 1)) return 0;
            const h = b.g.texture(b.g.ctx, b.client, &.{ .shape = if (x.cube) .cube else if (x.volume) .volume else .flat, .format = .bgra8, .width = @intCast(top.w), .height = @intCast(top.h), .depth = @intCast(top.d), .levels = levels });
            if (h == 0) return 0;
            for (0..if (x.cube) 6 else 1) |face| for (x.faces[face][0..levels], 0..) |*l, i| {
                const w: usize = @intCast(l.w);
                const n = w * @as(usize, @intCast(l.h));
                for (0..@intCast(l.d)) |z| {
                    if (b.g.texture_write(b.g.ctx, h, &.{ .level = @intCast(i), .z = @intCast(face + z), .w = @intCast(l.w), .h = @intCast(l.h) }, @ptrCast(l.texels[z * n ..].ptr), w * 4)) continue;
                    b.g.texture_free(b.g.ctx, h);
                    return 0;
                }
            };
            return h;
        }

        fn sliceOf(b: *Self, m: *const tx.Sampler, w: f32) gpu.Handle {
            var to = &b.slices[0];
            for (&b.slices) |*x| {
                if (x.handle != 0 and x.serial == m.tex.serial and x.w == w and x.linear == m.mag_linear and x.address == m.address_w and x.border == m.border) {
                    x.used = b.draws;
                    return x.handle;
                }
                if (x.used < to.used) to = x;
            }
            var flat: tx.Texture = .{};
            defer flat.deinit(b.a);
            for (m.tex.faces[0][0..m.tex.levels], 0..) |*l, i| {
                flat.faces[0][i] = tx.sliceOf(b.a, m, l, w) catch return 0;
                flat.levels += 1;
            }
            if (to.handle != 0) b.g.texture_free(b.g.ctx, to.handle);
            to.* = .{ .handle = b.send(&flat), .used = b.draws, .serial = m.tex.serial, .w = w, .linear = m.mag_linear, .address = m.address_w, .border = m.border };
            return to.handle;
        }

        // The stage with a volume the card doesn't have
        fn slicedStage(b: *Self, s: *const raster.State) ?*const raster.Stage {
            if (b.g.features & gpu.Feature.volume != 0) return null;
            for (s.stages[0..s.stage_count]) |*g| if (g.sampler) |*m| if (m.tex.volume) return g;
            return null;
        }

        // The depth vertex i of a batch reads
        fn depthAt(f: *const raster.Frame, q: *const raster.Batch, g: *const raster.Stage, i: usize) f32 {
            const c = if (q.mesh) |*m| f.mesh[m.at + f.indices[q.first + i] * @as(usize, m.per) + 3 + g.coord] else f.vertices[q.first + i].v[2 + g.coord];
            return if (g.projected != 0) c[2] / c[g.projected - 1] else c[2];
        }

        // How many vertices from i on read one depth; 0: not even
        // a whole triangle
        fn sameDepth(f: *const raster.Frame, q: *const raster.Batch, g: *const raster.Stage, i: usize) u32 {
            const w = depthAt(f, q, g, i);
            if (!std.math.isFinite(w)) return 0;
            const near = 1.0 / 512.0 / @as(f32, @floatFromInt(g.sampler.?.tex.faces[0][0].d));
            var n = i;
            while (n < q.count and @abs(depthAt(f, q, g, n) - w) <= near) n += 1;
            const each: usize = switch (q.kind) {
                .triangle => 3,
                .line => 2,
                .point => 1,
            };
            return @intCast((n - i) / each * each);
        }

        // Such a volume as flat slices, if each triangle reads one
        // depth; checked first, as a part can't be taken back
        fn sliced(b: *Self, f: *const raster.Frame, q: *const raster.Batch, g: *const raster.Stage) bool {
            const m = &g.sampler.?;
            if (m.min_linear != m.mag_linear) return false;
            // one depth, so one volume:
            for (q.state.stages[0..q.state.stage_count]) |*o| if (o != g) if (o.sampler) |*x| if (x.tex.volume) return false;
            var depths: [8]struct { w: f32, count: u32 } = undefined;
            var n: usize = 0;
            var i: usize = 0;
            while (i < q.count) : (n += 1) {
                const count = sameDepth(f, q, g, i);
                if (count == 0 or n == depths.len) return false;
                depths[n] = .{ .w = depthAt(f, q, g, i), .count = count };
                i += count;
            }
            for (depths[0..n]) |d| if (b.sliceOf(m, d.w) == 0) return false;
            var part_of = q.*;
            for (depths[0..n]) |d| {
                part_of.count = d.count;
                if (!b.batch(f, part_of, d.w)) return false;
                part_of.first += d.count;
            }
            return true;
        }

        fn forget(b: *Self) void {
            var old: [64]u64 = undefined;
            var n: usize = 0;
            var it = b.textures.iterator();
            while (it.next()) |e| if (b.draws - e.value_ptr.used > 20000 and n < old.len) {
                old[n] = e.key_ptr.*;
                n += 1;
            };
            for (old[0..n]) |k| if (b.textures.fetchRemove(k)) |e| b.g.texture_free(b.g.ctx, e.value.handle);
        }

        fn samplerOf(s: *const tx.Sampler) gpu.Sampler {
            var o: gpu.Sampler = .{
                .min = if (s.min_linear) .linear else .nearest,
                .mag = if (s.mag_linear) .linear else .nearest,
                .mip = if (s.tex.levels < 2) .none else switch (s.mip) {
                    .none => .none,
                    .point => .nearest,
                    .linear => .linear,
                },
                .bias = s.bias,
                .min_lod = @floatFromInt(@min(s.max_level, s.tex.levels - 1)),
                .border = t.color(s.border),
            };
            for (&o.wrap, s.address ++ .{s.address_w}) |*w, v| w.* = switch (v) {
                t.ADDRESS.mirror => .mirror,
                t.ADDRESS.clamp => .clamp,
                t.ADDRESS.border => .border,
                else => .repeat,
            };
            return o;
        }

        // DRAWING

        fn draw(ctx: *anyopaque, f: *const raster.Frame) bool {
            const b: *Self = @ptrCast(@alignCast(ctx));
            if (!b.setColor(f.target) or !b.fill(&b.color)) return false;
            if (f.depth) |z| if (!b.setDepth(z) or !b.fill(&b.depth)) return false;
            for (f.batches) |q| {
                const done = if (b.slicedStage(q.state)) |g| b.sliced(f, &q, g) else b.batch(f, q, null);
                if (!done) return false;
                f.drawn.* += 1;
            }
            b.g.flush(b.g.ctx);
            if (b.textures.count() > 64) b.forget();
            return true;
        }

        fn part(o: raster.Op) gpu.StagePart {
            const op: u8 = if (o.op == t.TOP.dot_rgb) t.TOP.dot_product3 else @truncate(o.op);
            return .{ .op = @enumFromInt(op), .arg1 = @truncate(o.arg1), .arg2 = @truncate(o.arg2), .arg0 = @truncate(o.arg0) };
        }

        // depth: of the slice, for a volume the card doesn't have
        fn batch(b: *Self, f: *const raster.Frame, q: raster.Batch, depth: ?f32) bool {
            const s = q.state;
            b.draws += 1;
            var fixed: gpu.Fixed = .{ .stage_count = s.stage_count, .coord_count = s.stage_count };
            var d: gpu.Draw = .{
                .scissor = rect(s.clip),
                .scale = .{ @as(f32, @floatFromInt(f.target.w)) / 2, @as(f32, @floatFromInt(f.target.h)) / 2, 1 },
                .offset = .{ @as(f32, @floatFromInt(f.target.w)) / 2, @as(f32, @floatFromInt(f.target.h)) / 2, -s.z_bias },
                .flags = gpu.DrawFlag.zero_to_one,
                .fixed = &fixed,
                .primitive = switch (q.kind) {
                    .triangle => .triangles,
                    .line => .lines,
                    .point => .points,
                },
            };
            d.targets[0].texture = b.color.handle;
            for (s.stages[0..s.stage_count], fixed.stages[0..s.stage_count], 0..) |*g, *o, i| {
                o.* = .{ .color = part(g.color), .alpha = part(g.alpha), .coord = g.coord, .projected = g.projected, .factor = g.factor orelse s.factor, .flags = (g.color.shift << 4) | (g.alpha.shift << 6), .bump = g.bump, .luminance = .{ g.lum_scale, g.lum_offset } };
                if (g.color.op == t.TOP.dot_product3) o.alpha = o.color;
                switch (o.color.op) {
                    .bump, .bump_luminance => {
                        o.alpha = .{ .op = .disable };
                        o.flags |= gpu.StageFlag.biased;
                    },
                    else => {},
                }
                const m = &(g.sampler orelse continue);
                const slice = if (m.tex.volume) depth else null;
                if (m.tex.cube) o.shape = @intFromEnum(gpu.Shape.cube) else if (m.tex.volume and slice == null) o.shape = @intFromEnum(gpu.Shape.volume);
                if (s.color_key and m.tex.keyed) o.flags |= gpu.StageFlag.key | @as(u8, if (m.tex.alpha) 0 else gpu.StageFlag.solid);
                d.textures[i] = .{ .texture = if (slice) |w| b.sliceOf(m, w) else b.copyOf(m.tex), .sampler = samplerOf(m) };
                if (d.textures[i].texture == 0) return false;
            }
            const F = gpu.DrawFlag;
            if (f.depth != null) {
                d.depth.texture = b.depth.handle;
                if (s.z_test) d.flags |= F.depth_test;
                if (s.z_test and s.z_write) d.flags |= F.depth_write;
                d.depth_func = compare(s.z_func);
                if (s.stencil) |x| if (f.depth.?.f == .d24s8) {
                    d.flags |= F.stencil;
                    d.front = .{ .func = compare(x.func), .fail = stencilOp(x.fail), .depth_fail = stencilOp(x.zfail), .pass = stencilOp(x.pass), .ref = x.ref, .mask = x.mask, .write = x.write & 255 };
                    d.back = d.front;
                };
            }
            if (s.alpha_test) |x| {
                d.flags |= F.alpha_test;
                d.alpha_func = compare(x.func);
                // between two steps of 1/255:
                d.alpha_ref = (x.ref + @as(f32, switch (x.func) {
                    t.CMP.greater, t.CMP.less_equal => 0.5,
                    t.CMP.less, t.CMP.greater_equal => -0.5,
                    else => 0,
                })) / 255;
            }
            if (s.blend) |x| {
                d.flags |= F.blend;
                d.blend_src = blend(x.src);
                d.blend_dst = if (x.src == t.BLEND.both_src_alpha) .inv_src_alpha else if (x.src == t.BLEND.both_inv_src_alpha) .src_alpha else blend(x.dst);
                d.blend_src_alpha = if (x.src_alpha == 0) d.blend_src else blend(x.src_alpha);
                d.blend_dst_alpha = if (x.dst_alpha == 0) d.blend_dst else blend(x.dst_alpha);
                d.blend_op = @enumFromInt(@intFromEnum(x.op));
                d.blend_op_alpha = @enumFromInt(@intFromEnum(x.op_alpha));
                d.blend_color = x.color;
            }
            d.color_mask = s.color_mask;
            if (s.dither) d.flags |= F.dither;
            if (s.specular) fixed.flags |= gpu.FixedFlag.specular;
            if (s.fog) |x| {
                fixed.fog_color = x.color;
                fixed.fog_start = x.start;
                fixed.fog_end = x.end;
                fixed.fog_density = x.density;
                const flat = q.mesh == null and for (f.vertices[q.first..][0..q.count]) |*v| {
                    if (v.rhw != 1) break false;
                } else true;
                fixed.flags |= switch (x.mode) {
                    t.FOG.none => gpu.FixedFlag.fog,
                    t.FOG.linear => gpu.FixedFlag.fog_linear,
                    t.FOG.exp => gpu.FixedFlag.fog_exp,
                    else => gpu.FixedFlag.fog_exp2,
                };
                if (!x.w_based or flat) fixed.flags |= gpu.FixedFlag.fog_z;
            }
            if (q.mesh) |*m| return b.meshData(&d, f, &q, m);
            return b.vertexData(&d, f.vertices[q.first..][0..q.count], s.varyings);
        }

        fn meshData(b: *Self, d: *gpu.Draw, f: *const raster.Frame, q: *const raster.Batch, m: *const raster.Mesh) bool {
            d.attribute_count = m.per;
            for (d.attributes[0..m.per], 0..) |*o, i| o.* = .{ .at = @intCast(i * 16), .stride = m.per * 16 };
            const v = f.mesh[m.at..][0 .. m.count * m.per];
            d.vertices = @ptrCast(v.ptr);
            d.vertices_len = v.len * 16;
            d.indices = @ptrCast(f.indices[q.first..].ptr);
            d.index_size = 2;
            d.count = q.count;
            d.cull = switch (m.cull) {
                .none => .none,
                .clockwise => .clockwise,
                .counterclockwise => .counterclockwise,
            };
            d.offset_factor = m.offset[0];
            d.offset_units = m.offset[1];
            const bias = d.offset[2];
            d.scale = m.view.scale;
            d.offset = m.view.offset;
            d.offset[2] += bias;
            return b.g.draw(b.g.ctx, d);
        }

        fn vertexData(b: *Self, d: *gpu.Draw, list: []const raster.Vertex, varyings: usize) bool {
            const n = 1 + varyings;
            d.attribute_count = @intCast(n);
            for (d.attributes[0..n], 0..) |*o, i| o.* = .{ .at = @intCast(i * 16), .stride = @intCast(n * 16) };
            const x = 1 / d.scale[0];
            const y = 1 / d.scale[1];
            var first: usize = 0;
            while (first < list.len) : (first += most_vertices) {
                const some = list[first..@min(first + most_vertices, list.len)];
                b.vertices.resize(b.a, some.len * n) catch return false;
                for (some, 0..) |*v, i| {
                    const o = b.vertices.items[i * n ..][0..n];
                    const w: f32 = if (v.rhw > 0 and std.math.isFinite(v.rhw)) 1 / v.rhw else 1;
                    o[0] = .{ ((v.x + 0.5) * x - 1) * w, ((v.y + 0.5) * y - 1) * w, std.math.clamp(v.z, 0, 1) * w, w };
                    for (o[1..], v.v[0..varyings]) |*p, c| p.* = c;
                }
                d.vertices = @ptrCast(b.vertices.items.ptr);
                d.vertices_len = b.vertices.items.len * 16;
                d.count = @intCast(some.len);
                if (!b.g.draw(b.g.ctx, d)) return false;
            }
            return true;
        }

        fn compare(f: u32) gpu.Compare {
            return @enumFromInt(@min(f -| 1, 7));
        }

        fn stencilOp(f: u32) gpu.StencilOp {
            return @enumFromInt(@min(f -| 1, 7));
        }

        fn blend(f: u32) gpu.Blend {
            return switch (f) {
                t.BLEND.both_src_alpha => .src_alpha,
                t.BLEND.both_inv_src_alpha => .inv_src_alpha,
                t.BLEND.constant...t.BLEND.inv_constant_alpha => @enumFromInt(f - 3),
                else => @enumFromInt(@min(f -| 1, 10)),
            };
        }
    };
}
