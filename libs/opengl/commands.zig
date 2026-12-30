// OPENGL'S COMMANDS on the current context
const std = @import("std");
const context = @import("context.zig");
const lists = @import("lists.zig");
const textures = @import("textures.zig");
const dev = @import("../d3d/device.zig");
const tx = dev.tx;
const Context = context.Context;
const Matrix = context.Matrix;
const Error = context.Error;
const V4 = dev.t.V4;
const F4 = [4]f32;

pub const Kind = enum(u32) { vertex, color, second, normal, coord, fog, position, window, edge };

fn inside(c: *Context) bool {
    if (c.begun == null) return false;
    c.fail(Error.invalid_operation);
    return true;
}

// Those display lists hold; arguments of whole words
pub const listed = struct {
    pub fn begin(c: *Context, mode: u32) void {
        if (inside(c)) return;
        if (mode > 9) return c.fail(Error.invalid_enum);
        c.begun = mode;
        c.verts.clearRetainingCapacity();
    }

    pub fn end(c: *Context) void {
        const mode = c.begun orelse return c.fail(Error.invalid_operation);
        c.begun = null;
        c.primitives(mode, null);
        c.materials.clearRetainingCapacity();
    }

    pub fn attribute(c: *Context, kind: Kind, unit: u32, v: F4) void {
        const cur = &c.s.current;
        switch (kind) {
            .vertex => {
                if (c.begun == null) return;
                c.verts.append(c.a, .{ .p = v, .n = cur.normal, .c = cur.color, .s = cur.second, .t = cur.coords, .edge = cur.edge }) catch c.fail(Error.out_of_memory);
            },
            .color => {
                cur.color = v;
            },
            .second => cur.second = .{ v[0], v[1], v[2], cur.second[3] },
            .normal => cur.normal = .{ v[0], v[1], v[2], 0 },
            .coord => if (unit < context.units) {
                cur.coords[unit] = v;
            } else c.fail(Error.invalid_enum),
            .fog => cur.second[3] = v[0],
            .edge => cur.edge = v[0] != 0,
            .position => if (!inside(c)) c.rasterPosition(v),
            .window => if (!inside(c)) {
                const p = &c.s.viewport;
                cur.position = .{ v[0], v[1], p.near + std.math.clamp(v[2], 0, 1) * (p.far - p.near), 1 };
                cur.position_color = cur.color;
                cur.position_ok = true;
            },
        }
    }

    pub fn rect(c: *Context, x0: f32, y0: f32, x1: f32, y1: f32) void {
        begin(c, 7);
        for ([4][2]f32{ .{ x0, y0 }, .{ x1, y0 }, .{ x1, y1 }, .{ x0, y1 } }) |p| attribute(c, .vertex, 0, .{ p[0], p[1], 0, 1 });
        end(c);
    }

    pub fn setCap(c: *Context, cap: u32, on: u32) void {
        if (inside(c)) return;
        const u = &c.s.texture.unit[c.s.texture.active];
        switch (cap) {
            0xDE0 => u.on[0] = on != 0,
            0xDE1 => u.on[1] = on != 0,
            0x806F => u.on[2] = on != 0,
            0x8513 => u.on[3] = on != 0,
            0xC60...0xC63 => u.gen[cap - 0xC60].on = on != 0,
            // maps and other known ones that change nothing:
            0xD90...0xDB8, 0x809E, 0x809F, 0x80A0, 0x8024...0x802E, 0x80D0...0x80D2 => {},
            else => {
                const k = context.capOf(cap) orelse return c.fail(Error.invalid_enum);
                c.s.on.setPresent(k, on != 0);
            },
        }
        c.changed();
    }

    // MATRICES

    pub fn matrixMode(c: *Context, mode: u32) void {
        if (mode < 0x1700 or mode > 0x1702) return c.fail(Error.invalid_enum);
        c.s.transform.mode = mode;
    }

    pub fn loadMatrix(c: *Context, m: Matrix) void {
        if (inside(c)) return;
        c.matrix().* = m;
        // fog by pixel depends on the projection:
        if (c.s.transform.mode == 0x1701) c.changed();
    }

    pub fn multMatrix(c: *Context, m: Matrix) void {
        loadMatrix(c, context.mul(c.matrix(), &m));
    }

    pub fn pushMatrix(c: *Context) void {
        step(c, true);
    }

    pub fn popMatrix(c: *Context) void {
        step(c, false);
        c.changed();
    }

    fn step(c: *Context, up: bool) void {
        if (inside(c)) return;
        switch (c.s.transform.mode) {
            0x1701 => move(c, &c.projection, up),
            0x1702 => move(c, &c.texture[c.s.texture.active], up),
            else => move(c, &c.model, up),
        }
    }

    fn move(c: *Context, s: anytype, up: bool) void {
        if (up) {
            if (s.top + 1 == s.m.len) return c.fail(Error.stack_overflow);
            s.m[s.top + 1] = s.m[s.top];
            s.top += 1;
        } else {
            if (s.top == 0) return c.fail(Error.stack_underflow);
            s.top -= 1;
        }
    }

    pub fn viewport(c: *Context, x: i32, y: i32, w: i32, h: i32) void {
        if (inside(c)) return;
        if (w < 0 or h < 0) return c.fail(Error.invalid_value);
        const v = &c.s.viewport;
        v.x = x;
        v.y = y;
        v.w = @min(w, context.max_size);
        v.h = @min(h, context.max_size);
    }

    pub fn depthRange(c: *Context, near: f32, far: f32) void {
        c.s.viewport.near = std.math.clamp(near, 0, 1);
        c.s.viewport.far = std.math.clamp(far, 0, 1);
    }

    pub fn clipPlane(c: *Context, plane: u32, v: F4) void {
        if (plane < 0x3000 or plane >= 0x3000 + context.max_planes) return c.fail(Error.invalid_enum);
        c.s.transform.planes[plane - 0x3000] = planeOf(c, v);
    }

    // A plane into eye space, by the inverse of the model view
    fn planeOf(c: *Context, v: V4) V4 {
        const i = context.invert(&c.model.m[c.model.top]) orelse return v;
        var o: V4 = undefined;
        inline for (0..4) |k| o[k] = context.dot(v, i[k * 4 ..][0..4].*);
        return o;
    }

    // PIXELS

    pub fn clear(c: *Context, mask: u32) void {
        if (!inside(c)) c.clear(mask);
    }

    pub fn clearColor(c: *Context, v: F4) void {
        c.s.color.clear = v;
    }

    pub fn clearDepth(c: *Context, z: f32) void {
        c.s.depth.clear = std.math.clamp(z, 0, 1);
    }

    pub fn clearStencil(c: *Context, v: i32) void {
        c.s.stencil.clear = v;
    }

    pub fn alphaFunc(c: *Context, func: u32, ref: f32) void {
        if (func & ~@as(u32, 7) != 0x200) return c.fail(Error.invalid_enum);
        c.s.color.alpha_func = func;
        c.s.color.alpha_ref = ref;
        c.changed();
    }

    pub fn blendFunc(c: *Context, src: u32, dst: u32, src_alpha: u32, dst_alpha: u32) void {
        const k = &c.s.color;
        k.src = src;
        k.dst = dst;
        k.src_alpha = src_alpha;
        k.dst_alpha = dst_alpha;
        c.changed();
    }

    pub fn blendEquation(c: *Context, op: u32, op_alpha: u32) void {
        c.s.color.op = op;
        c.s.color.op_alpha = op_alpha;
        c.changed();
    }

    pub fn blendColor(c: *Context, v: F4) void {
        c.s.color.blend = v;
        c.changed();
    }

    pub fn colorMask(c: *Context, mask: u32) void {
        c.s.color.mask = @truncate(mask);
        c.changed();
    }

    pub fn depthFunc(c: *Context, func: u32) void {
        if (func & ~@as(u32, 7) != 0x200) return c.fail(Error.invalid_enum);
        c.s.depth.func = func;
        c.changed();
    }

    pub fn depthMask(c: *Context, on: u32) void {
        c.s.depth.write = on != 0;
        c.changed();
    }

    fn stencilSides(c: *Context, face: u32) []context.StencilSide {
        c.changed();
        return switch (face) {
            0x404 => c.s.stencil.side[0..1],
            0x405 => c.s.stencil.side[1..2],
            else => &c.s.stencil.side,
        };
    }

    // face 0: the one of glActiveStencilFaceEXT
    pub fn stencilFunc(c: *Context, face: u32, func: u32, ref: i32, mask: u32) void {
        for (stencilSides(c, if (face == 0) c.s.stencil.face else face)) |*s| {
            s.func = func;
            s.ref = ref;
            s.mask = mask;
        }
    }

    pub fn stencilOp(c: *Context, face: u32, bad: u32, zfail: u32, pass: u32) void {
        for (stencilSides(c, if (face == 0) c.s.stencil.face else face)) |*s| {
            s.fail = bad;
            s.zfail = zfail;
            s.pass = pass;
        }
    }

    pub fn stencilMask(c: *Context, face: u32, mask: u32) void {
        for (stencilSides(c, if (face == 0) c.s.stencil.face else face)) |*s| s.write = mask;
    }

    pub fn stencilFace(c: *Context, face: u32) void {
        c.s.stencil.face = face;
    }

    pub fn scissor(c: *Context, x: i32, y: i32, w: i32, h: i32) void {
        if (w < 0 or h < 0) return c.fail(Error.invalid_value);
        c.s.scissor = .{ .x = x, .y = y, .w = w, .h = h };
        c.changed();
    }

    pub fn drawBuffer(c: *Context, buffer: u32) void {
        c.s.color.draw_buffer = buffer;
        c.changed();
    }

    // SHAPES

    pub fn cullFace(c: *Context, face: u32) void {
        if (face != 0x404 and face != 0x405 and face != 0x408) return c.fail(Error.invalid_enum);
        c.s.polygon.cull = face;
    }

    pub fn frontFace(c: *Context, way: u32) void {
        if (way != 0x900 and way != 0x901) return c.fail(Error.invalid_enum);
        c.s.polygon.front = way;
    }

    pub fn polygonMode(c: *Context, face: u32, mode: u32) void {
        if (mode < 0x1B00 or mode > 0x1B02) return c.fail(Error.invalid_enum);
        if (face != 0x405) c.s.polygon.mode[0] = mode;
        if (face != 0x404) c.s.polygon.mode[1] = mode;
    }

    pub fn polygonOffset(c: *Context, factor: f32, units: f32) void {
        c.s.polygon.factor = factor;
        c.s.polygon.offset = units;
    }

    pub fn lineWidth(c: *Context, w: f32) void {
        if (w <= 0) return c.fail(Error.invalid_value);
        c.s.line.width = w;
    }

    pub fn lineStipple(c: *Context, factor: i32, pattern: u32) void {
        c.s.line.factor = std.math.clamp(factor, 1, 256);
        c.s.line.pattern = pattern & 0xFFFF;
    }

    pub fn pointSize(c: *Context, size: f32) void {
        if (size <= 0) return c.fail(Error.invalid_value);
        c.s.point.size = size;
    }

    pub fn pointParameter(c: *Context, name: u32, v: F4) void {
        switch (name) {
            0x8126 => c.s.point.min = v[0],
            0x8127 => c.s.point.max = v[0],
            0x8128 => c.s.point.fade = v[0],
            0x8129 => c.s.point.distance = .{ v[0], v[1], v[2] },
            else => c.fail(Error.invalid_enum),
        }
    }

    pub fn shadeModel(c: *Context, mode: u32) void {
        if (mode & ~@as(u32, 1) != 0x1D00) return c.fail(Error.invalid_enum);
        c.s.lighting.smooth = mode == 0x1D01;
    }

    // LIGHT AND FOG

    pub fn light(c: *Context, which: u32, name: u32, v: F4) void {
        if (which < 0x4000 or which >= 0x4000 + context.max_lights) return c.fail(Error.invalid_enum);
        const l = &c.s.lighting.lights[which - 0x4000];
        const m = &c.model.m[c.model.top];
        switch (name) {
            0x1200 => l.ambient = v,
            0x1201 => l.diffuse = v,
            0x1202 => l.specular = v,
            0x1203 => l.position = context.apply(m, v),
            0x1204 => l.direction = context.apply(m, .{ v[0], v[1], v[2], 0 }),
            0x1205 => l.exponent = v[0],
            0x1206 => l.cutoff = v[0],
            0x1207...0x1209 => l.attenuation[name - 0x1207] = v[0],
            else => c.fail(Error.invalid_enum),
        }
    }

    pub fn lightModel(c: *Context, name: u32, v: F4) void {
        const l = &c.s.lighting;
        switch (name) {
            0xB53 => l.ambient = v,
            0xB51 => l.local = v[0] != 0,
            0xB52 => l.two_side = v[0] != 0,
            0x81F8 => l.separate = v[0] == 0x81FA,
            else => return c.fail(Error.invalid_enum),
        }
        c.changed();
    }

    pub fn material(c: *Context, face: u32, name: u32, v: F4) void {
        const was = c.s.lighting.material;
        defer if (c.begun != null and !std.meta.eql(was, c.s.lighting.material)) {
            if (c.materials.items.len == 0) c.materials.append(c.a, .{ .from = 0, .material = was }) catch c.fail(Error.out_of_memory);
            c.materials.append(c.a, .{ .from = c.verts.items.len, .material = c.s.lighting.material }) catch c.fail(Error.out_of_memory);
        };
        for (&c.s.lighting.material, 0..) |*m, i| {
            if (face == 0x404 and i == 1 or face == 0x405 and i == 0) continue;
            switch (name) {
                0x1200 => m.ambient = v,
                0x1201 => m.diffuse = v,
                0x1202 => m.specular = v,
                0x1600 => m.emission = v,
                0x1601 => m.shininess = std.math.clamp(v[0], 0, 128),
                0x1602 => {
                    m.ambient = v;
                    m.diffuse = v;
                },
                0x1603 => {},
                else => return c.fail(Error.invalid_enum),
            }
        }
    }

    pub fn colorMaterial(c: *Context, face: u32, mode: u32) void {
        c.s.lighting.track_face = face;
        c.s.lighting.track = mode;
    }

    pub fn fog(c: *Context, name: u32, v: F4) void {
        const f = &c.s.fog;
        switch (name) {
            0xB65 => f.mode = @intFromFloat(std.math.clamp(v[0], 0, 65535)),
            0xB62 => f.density = v[0],
            0xB63 => f.start = v[0],
            0xB64 => f.end = v[0],
            0xB66 => f.color = v,
            0xB61 => {},
            0x8450 => f.from_coord = v[0] == 0x8451,
            else => return c.fail(Error.invalid_enum),
        }
        c.changed();
    }

    // TEXTURES

    pub fn activeTexture(c: *Context, unit: u32) void {
        if (unit < 0x84C0 or unit >= 0x84C0 + context.units) return c.fail(Error.invalid_enum);
        c.s.texture.active = unit - 0x84C0;
    }

    pub fn bindTexture(c: *Context, target: u32, name: u32) void {
        if (inside(c)) return;
        const kind = kindOf(target) orelse return c.fail(Error.invalid_enum);
        const u = &c.s.texture.unit[c.s.texture.active];
        if (u.bound[kind] == name) return;
        if (name != 0) {
            const e = c.shared.textures.getOrPut(c.a, name) catch return c.fail(Error.out_of_memory);
            if (!e.found_existing) {
                e.value_ptr.* = c.a.create(textures.Object) catch {
                    _ = c.shared.textures.remove(name);
                    return c.fail(Error.out_of_memory);
                };
                e.value_ptr.*.* = .{};
            }
            const o = e.value_ptr.*;
            if (!o.made) {
                o.cube = kind == 3;
                o.volume = kind == 2;
            } else if (o.cube != (kind == 3) or o.volume != (kind == 2)) return c.fail(Error.invalid_operation);
            o.made = true;
        }
        u.bound[kind] = name;
        c.changed();
    }

    pub fn texParameter(c: *Context, target: u32, name: u32, v: F4) void {
        const kind = kindOf(target) orelse return c.fail(Error.invalid_enum);
        const o = c.objectOf(c.s.texture.active, kind);
        const e: u32 = @intFromFloat(std.math.clamp(v[0], 0, 1 << 24));
        switch (name) {
            0x2801 => {
                if (o.mipmapped() != (e >= 0x2700)) o.stale = true;
                o.min = e;
            },
            0x2800 => o.mag = e,
            0x2802 => o.wrap[0] = e,
            0x2803 => o.wrap[1] = e,
            0x8072 => o.wrap[2] = e,
            0x1004 => o.border = v,
            0x813A => o.min_lod = v[0],
            0x813B => o.max_lod = v[0],
            0x813C => o.base_level = e,
            0x813D => if (o.max_level != e) {
                o.max_level = e;
                o.stale = true;
            },
            0x8501 => o.bias = v[0],
            0x84FE => o.aniso = v[0],
            0x8066 => o.priority = v[0],
            0x8191 => o.generate = v[0] != 0,
            0x884B, 0x884C, 0x884D => {},
            else => return c.fail(Error.invalid_enum),
        }
        c.changed();
    }

    pub fn texEnv(c: *Context, target: u32, name: u32, v: F4) void {
        const u = &c.s.texture.unit[c.s.texture.active];
        const e: u32 = @intFromFloat(std.math.clamp(v[0], 0, 65535));
        if (target == 0x8500) {
            if (name == 0x8501) u.bias = v[0];
            return c.changed();
        }
        if (target == 0x8861) return;
        if (target != 0x2300) return c.fail(Error.invalid_enum);
        switch (name) {
            0x2200 => u.mode = e,
            0x2201 => u.color = v,
            0x8571, 0x8572 => u.combine[name - 0x8571] = e,
            0x8573 => u.scale[0] = v[0],
            0xD1C => u.scale[1] = v[0],
            0x8580...0x8582 => u.source[0][name - 0x8580] = e,
            0x8588...0x858A => u.source[1][name - 0x8588] = e,
            0x8590...0x8592 => u.operand[0][name - 0x8590] = e,
            0x8598...0x859A => u.operand[1][name - 0x8598] = e,
            else => return c.fail(Error.invalid_enum),
        }
        c.changed();
    }

    pub fn texGen(c: *Context, coord: u32, name: u32, v: F4) void {
        if (coord < 0x2000 or coord > 0x2003) return c.fail(Error.invalid_enum);
        const g = &c.s.texture.unit[c.s.texture.active].gen[coord - 0x2000];
        switch (name) {
            0x2500 => g.mode = @intFromFloat(std.math.clamp(v[0], 0, 65535)),
            0x2501 => g.object = v,
            0x2502 => g.eye = planeOf(c, v),
            else => c.fail(Error.invalid_enum),
        }
    }

    // Texels kept in a list: texture image, sub-image, picture
    pub fn blob(c: *Context, list: usize_, index: u32, what: u32, target: u32, level: u32, internal: u32, x: i32, y: i32, w: i32, h: i32, more: F4) void {
        const l: *lists.List = @ptrFromInt(@as(usize, @intCast(@as(u64, @bitCast(list)))));
        const copy = c.a.dupe(u32, l.blobs.items[index]) catch return c.fail(Error.out_of_memory);
        apply(c, copy, what, target, level, internal, x, y, w, h, more);
    }

    pub fn copyTexImage(c: *Context, target: u32, level: u32, internal: u32, x: i32, y: i32, w: i32, h: i32) void {
        const o = fromScreen(c, x, y, w, h) orelse return;
        apply(c, o, 0, target, level, internal, 0, 0, w, h, @splat(0));
    }

    pub fn copyTexSubImage(c: *Context, target: u32, level: u32, to_x: i32, to_y: i32, x: i32, y: i32, w: i32, h: i32) void {
        const o = fromScreen(c, x, y, w, h) orelse return;
        apply(c, o, 1, target, level, 0, to_x, to_y, w, h, @splat(0));
    }

    pub fn copyTexSubImage3D(c: *Context, target: u32, level: u32, to_x: i32, to_y: i32, z: i32, x: i32, y: i32, w: i32, h: i32) void {
        const o = fromScreen(c, x, y, w, h) orelse return;
        apply(c, o, 1, target, level, 0, to_x, to_y, w, h, .{ @floatFromInt(z), 1, 0, 0 });
    }

    pub fn copyPixels(c: *Context, x: i32, y: i32, w: i32, h: i32, kind: u32) void {
        if (kind != 0x1800) return;
        const o = fromScreen(c, x, y, w, h) orelse return;
        c.picture(o, w, h, 0, 0, c.zoom, false);
    }

    pub fn pixelZoom(c: *Context, x: f32, y: f32) void {
        c.zoom = .{ x, y };
    }

    // LISTS AND STACKS

    pub fn callList(c: *Context, name: u32) void {
        const l = c.shared.lists.get(name) orelse return;
        lists.run(c, l);
    }

    pub fn listBase(c: *Context, base: u32) void {
        c.s.list_base = base;
    }

    pub fn callFrom(c: *Context, name: u32) void {
        callList(c, c.s.list_base +% name);
    }

    pub fn pushAttrib(c: *Context, mask: u32) void {
        if (c.saved.items.len >= 16) return c.fail(Error.stack_overflow);
        c.saved.append(c.a, .{ .mask = mask, .s = c.s }) catch c.fail(Error.out_of_memory);
    }

    pub fn popAttrib(c: *Context) void {
        const q = c.saved.pop() orelse return c.fail(Error.stack_underflow);
        const Group = struct { u32, []const u8, []const context.Cap };
        const groups = [_]Group{
            .{ 1, "current", &.{} },
            .{ 2, "point", &.{.point_smooth} },
            .{ 4, "line", &.{ .line_smooth, .line_stipple } },
            .{ 8, "polygon", &.{ .cull_face, .polygon_smooth, .polygon_stipple, .offset_fill, .offset_line, .offset_point } },
            .{ 0x40, "lighting", &.{ .lighting, .color_material, .light0, .light1, .light2, .light3, .light4, .light5, .light6, .light7 } },
            .{ 0x80, "fog", &.{.fog} },
            .{ 0x100, "depth", &.{.depth_test} },
            .{ 0x400, "stencil", &.{ .stencil, .stencil_two_side } },
            .{ 0x800, "viewport", &.{} },
            .{ 0x1000, "transform", &.{ .normalize, .rescale_normal, .plane0, .plane1, .plane2, .plane3, .plane4, .plane5 } },
            .{ 0x4000, "color", &.{ .alpha_test, .blend, .dither, .logic_op } },
            .{ 0x20000, "list_base", &.{} },
            .{ 0x40000, "texture", &.{} },
            .{ 0x80000, "scissor", &.{.scissor} },
        };
        inline for (groups) |g| if (q.mask & g[0] != 0) {
            @field(c.s, g[1]) = @field(q.s, g[1]);
            for (g[2]) |k| c.s.on.setPresent(k, q.s.on.contains(k));
        };
        if (q.mask & 0x2000 != 0) {
            c.s.on = q.s.on;
            for (&c.s.texture.unit, &q.s.texture.unit) |*u, *v| {
                u.on = v.on;
                for (&u.gen, v.gen) |*x, y| x.on = y.on;
            }
        }
        // a texture may be gone since:
        for (&c.s.texture.unit) |*u| for (&u.bound) |*n| if (n.* != 0 and !c.shared.textures.contains(n.*)) {
            n.* = 0;
        };
        c.changed();
    }

    // SELECTION

    pub fn initNames(c: *Context) void {
        writeHit(c);
        c.name_count = 0;
    }

    pub fn pushName(c: *Context, name: u32) void {
        if (c.render_mode != 0x1C02) return;
        writeHit(c);
        if (c.name_count == c.names.len) return c.fail(Error.stack_overflow);
        c.names[c.name_count] = name;
        c.name_count += 1;
    }

    pub fn popName(c: *Context) void {
        if (c.render_mode != 0x1C02) return;
        writeHit(c);
        if (c.name_count == 0) return c.fail(Error.stack_underflow);
        c.name_count -= 1;
    }

    pub fn loadName(c: *Context, name: u32) void {
        if (c.render_mode != 0x1C02) return;
        writeHit(c);
        if (c.name_count == 0) return c.fail(Error.invalid_operation);
        c.names[c.name_count - 1] = name;
    }
};

const usize_ = [2]u32;

pub fn kindOf(target: u32) ?usize {
    return switch (target) {
        0xDE0, 0x8063 => 0,
        0xDE1, 0x8064 => 1,
        0x806F, 0x8070 => 2,
        0x8513, 0x8515...0x851A, 0x851B => 3,
        else => null,
    };
}

pub fn writeHit(c: *Context) void {
    if (!c.hit) return;
    c.hit = false;
    defer {
        c.hit_near = 1;
        c.hit_far = 0;
    }
    if (c.hit_count < 0) return;
    if (c.hit_at + 3 + c.name_count > c.hits.len) {
        c.hit_count = -1;
        return;
    }
    const o = c.hits[c.hit_at..];
    o[0] = @intCast(c.name_count);
    o[1] = @intFromFloat(@as(f64, std.math.clamp(c.hit_near, 0, 1)) * 4294967295);
    o[2] = @intFromFloat(@as(f64, std.math.clamp(c.hit_far, 0, 1)) * 4294967295);
    @memcpy(o[3..][0..c.name_count], c.names[0..c.name_count]);
    c.hit_at += 3 + c.name_count;
    c.hit_count += 1;
}

pub fn renderMode(c: *Context, mode: u32) i32 {
    if (mode != 0x1C00 and mode != 0x1C02) {
        c.fail(Error.invalid_enum);
        return 0;
    }
    writeHit(c);
    const n = if (c.render_mode == 0x1C02) c.hit_count else 0;
    c.render_mode = mode;
    c.hit_at = 0;
    c.hit_count = 0;
    c.name_count = 0;
    c.hit = false;
    c.hit_near = 1;
    c.hit_far = 0;
    return n;
}

// Pixels of the picture, lowest row first
pub fn fromScreen(c: *Context, x: i32, y: i32, w: i32, h: i32) ?[]u32 {
    if (w < 0 or h < 0 or w > context.max_size or h > context.max_size) {
        c.fail(Error.invalid_value);
        return null;
    }
    const o = c.a.alloc(u32, @intCast(w * h)) catch {
        c.fail(Error.out_of_memory);
        return null;
    };
    if (c.peek(false, x, y, w, h, o)) return o;
    c.finish();
    @memset(o, 0);
    var i: i32 = 0;
    while (i < h) : (i += 1) {
        const row = y + i;
        if (row < 0 or row >= c.h) continue;
        const from = @max(x, 0);
        const to = @min(x + w, c.w);
        if (from >= to) continue;
        const n: usize = @intCast(to - from);
        @memcpy(o[@intCast(i * w + from - x)..][0..n], c.rowOf(row)[@intCast(from)..][0..n]);
    }
    return o;
}

// Takes over texels: 0 a texture image, 1 part of one, 2 a picture,
// 3 a bitmap (more: its move and offset)
pub fn apply(c: *Context, texels: []u32, what: u32, target: u32, level: u32, internal: u32, x: i32, y: i32, w: i32, h: i32, more: F4) void {
    if (what >= 2) {
        const cur = &c.s.current;
        if (w > 0 and h > 0) c.picture(texels, w, h, if (what == 3) -more[2] else 0, if (what == 3) -more[3] else 0, if (what == 3) .{ 1, 1 } else c.zoom, what == 3) else c.a.free(texels);
        if (what == 3) {
            cur.position[0] += more[0];
            cur.position[1] += more[1];
        }
        return;
    }
    var kept = false;
    defer if (!kept) c.a.free(texels);
    const kind = kindOf(target) orelse return c.fail(Error.invalid_enum);
    // Of a volume: its first slice and their count:
    const z: i32 = @intFromFloat(more[0]);
    const d: i32 = if (kind == 2) @intFromFloat(more[1]) else 1;
    if (target == 0x8063 or target == 0x8064 or target == 0x8070 or target == 0x851B) {
        c.proxy = .{ .w = w, .h = h, .d = d, .internal = internal };
        return;
    }
    if (level >= tx.max_levels) return c.fail(Error.invalid_value);
    const face: usize = if (target >= 0x8515 and target <= 0x851A) target - 0x8515 else 0;
    c.submit(); // the old texels may be in use
    const o = c.objectOf(c.s.texture.active, kind);
    if (what == 0) {
        const base = textures.baseOf(internal) orelse return c.fail(Error.invalid_value);
        if (w <= 0 or h <= 0 or d <= 0) return;
        textures.reduce(texels, base);
        o.give(c.a, face, level, internal, .{ w, h, d }, texels);
        kept = true;
        return;
    }
    const l = o.levelOf(face, level) orelse return c.fail(Error.invalid_operation);
    if (x < 0 or y < 0 or w < 0 or h < 0 or x + w > l.w or y + h > l.h or z < 0 or d < 0 or z + d > l.d) return c.fail(Error.invalid_value);
    textures.reduce(texels, o.base);
    const wide: usize = @intCast(w);
    const high: usize = @intCast(h);
    for (0..@intCast(d)) |k| for (0..high) |i| {
        const row = (@as(usize, @intCast(z)) + k) * @as(usize, @intCast(l.h)) + @as(usize, @intCast(y)) + i;
        @memcpy(l.texels[row * @as(usize, @intCast(l.w)) + @as(usize, @intCast(x)) ..][0..wide], texels[(k * high + i) * wide ..][0..wide]);
    };
    o.stale = true;
    if (level == 0 and o.generate) o.mipmaps(c.a, face);
}

// A command now, into the list being made, or both
pub fn call(c: *Context, comptime name: []const u8, args: anytype) void {
    if (c.making != null) {
        lists.record(c, name, args);
        if (c.making_only) return;
    }
    @call(.auto, @field(listed, name), .{c} ++ args);
}

pub fn image(c: *Context, texels: []u32, what: u32, target: u32, level: u32, internal: u32, x: i32, y: i32, w: i32, h: i32, more: F4) void {
    if (c.making) |l| {
        const only = c.making_only;
        const copy = if (only) texels else c.a.dupe(u32, texels) catch return c.a.free(texels);
        const index: u32 = @intCast(l.blobs.items.len);
        l.blobs.append(c.a, copy) catch {
            c.a.free(copy);
            return c.fail(Error.out_of_memory);
        };
        lists.record(c, "blob", .{ @as(usize_, @bitCast(@as(u64, @intFromPtr(l)))), index, what, target, level, internal, x, y, w, h, more });
        if (only) return;
    }
    apply(c, texels, what, target, level, internal, x, y, w, h, more);
}

// ARRAYS

const Source = struct { at: ?[*]const u8, step: usize, size: usize, kind: u32, norm: bool };

fn source(c: *Context, q: *const context.Array, norm: bool) Source {
    var o: Source = .{ .at = null, .step = 0, .size = q.size, .kind = q.kind, .norm = norm };
    if (!q.on) return o;
    const n = q.size * width(q.kind);
    o.step = if (q.stride == 0) n else q.stride;
    var at = q.at;
    if (q.buffer != 0) {
        const b = c.shared.buffers.get(q.buffer) orelse return o;
        at += @intFromPtr(b.bytes.ptr);
    }
    if (at != 0) o.at = @ptrFromInt(at);
    return o;
}

pub fn width(kind: u32) usize {
    return if (kind == 0x140A) 8 else textures.typeBytes(kind);
}

pub fn scalar(p: [*]const u8, kind: u32, norm: bool) f32 {
    if (kind == 0x140A) return @floatCast(@as(f64, @bitCast(std.mem.readInt(u64, p[0..8], .little))));
    if (norm or kind == 0x1406) return textures.number(p, kind);
    return switch (kind) {
        0x1400 => @floatFromInt(@as(i8, @bitCast(p[0]))),
        0x1401 => @floatFromInt(p[0]),
        0x1402 => @floatFromInt(std.mem.readInt(i16, p[0..2], .little)),
        0x1403 => @floatFromInt(std.mem.readInt(u16, p[0..2], .little)),
        0x1404 => @floatFromInt(std.mem.readInt(i32, p[0..4], .little)),
        else => @floatFromInt(std.mem.readInt(u32, p[0..4], .little)),
    };
}

fn fetch(s: *const Source, i: usize, or_else: V4) V4 {
    const p = (s.at orelse return or_else) + i * s.step;
    var v: F4 = .{ 0, 0, 0, 1 };
    if (s.kind == 0x1406) {
        const f: [*]align(1) const f32 = @ptrCast(p);
        switch (s.size) {
            2 => v = .{ f[0], f[1], 0, 1 },
            3 => v = .{ f[0], f[1], f[2], 1 },
            4 => v = .{ f[0], f[1], f[2], f[3] },
            else => v[0] = f[0],
        }
    } else {
        const n = width(s.kind);
        for (v[0..s.size], 0..) |*q, k| q.* = scalar(p + k * n, s.kind, s.norm);
    }
    return v;
}

// index null: the vertices from first on
pub fn arrays(c: *Context, mode: u32, first: usize, count: usize, index: ?[*]const u8, kind: u32) void {
    if (inside(c)) return;
    if (mode > 9) return c.fail(Error.invalid_enum);
    if (count == 0) return;
    const size = width(kind);
    var low: usize = first;
    var high: usize = first + count - 1;
    const at = struct {
        fn at(p: [*]const u8, n: usize, i: usize) usize {
            return switch (n) {
                1 => p[i],
                2 => std.mem.readInt(u16, (p + i * 2)[0..2], .little),
                else => std.mem.readInt(u32, (p + i * 4)[0..4], .little),
            };
        }
    }.at;
    if (index) |p| {
        low = std.math.maxInt(usize);
        high = 0;
        for (0..count) |i| {
            const v = at(p, size, i);
            low = @min(low, v);
            high = @max(high, v);
        }
    }
    const A = &c.arrays;
    if (!A.vertex.on) return;
    const cur = &c.s.current;
    const p = source(c, &A.vertex, false);
    const n = source(c, &A.normal, true);
    const color = source(c, &A.color, true);
    const second = source(c, &A.second, true);
    const fog = source(c, &A.fog, false);
    const edge = source(c, &A.edge, false);
    var uv: [context.units]Source = undefined;
    for (&uv, &A.coords) |*o, *q| o.* = source(c, q, false);

    // a list takes the vertices themselves:
    const listing = c.making != null;
    const loose = listing or high - low > 4 * count + 1024;
    const total = if (loose) count else high - low + 1;
    c.verts.resize(c.a, total) catch return c.fail(Error.out_of_memory);
    for (c.verts.items, 0..) |*o, k| {
        const i = if (!loose) low + k else if (index) |x| at(x, size, k) else first + k;
        o.p = fetch(&p, i, .{ 0, 0, 0, 1 });
        o.n = if (n.at == null) cur.normal else fetch(&n, i, undefined);
        o.c = fetch(&color, i, cur.color);
        o.s = if (second.at == null) cur.second else fetch(&second, i, undefined);
        o.s[3] = if (fog.at == null) cur.second[3] else fetch(&fog, i, undefined)[0];
        for (&o.t, &uv, cur.coords) |*x, *q, y| x.* = fetch(q, i, y);
        o.edge = if (edge.at == null) cur.edge else edge.at.?[i * edge.step] != 0;
    }
    if (listing) {
        const some = c.a.dupe(context.In, c.verts.items) catch return c.fail(Error.out_of_memory);
        defer c.a.free(some);
        call(c, "begin", .{mode});
        for (some) |*v| {
            if (n.at != null) call(c, "attribute", .{ Kind.normal, @as(u32, 0), @as(F4, v.n) });
            if (color.at != null) call(c, "attribute", .{ Kind.color, @as(u32, 0), @as(F4, v.c) });
            if (second.at != null) call(c, "attribute", .{ Kind.second, @as(u32, 0), @as(F4, v.s) });
            for (uv, v.t, 0..) |q, x, u| if (q.at != null) call(c, "attribute", .{ Kind.coord, @as(u32, @intCast(u)), @as(F4, x) });
            call(c, "attribute", .{ Kind.vertex, @as(u32, 0), @as(F4, v.p) });
        }
        return call(c, "end", .{});
    }
    if (index == null or loose) return c.primitives(mode, null);
    const x = c.a.alloc(u32, count) catch return c.fail(Error.out_of_memory);
    defer c.a.free(x);
    for (x, 0..) |*o, i| o.* = @intCast(at(index.?, size, i) - low);
    c.primitives(mode, x);
}

pub fn arrayElement(c: *Context, i: usize) void {
    const A = &c.arrays;
    const one = struct {
        fn one(q: *Context, s: Source, kind: Kind, unit: u32, k: usize) void {
            if (s.at != null) call(q, "attribute", .{ kind, unit, @as(F4, fetch(&s, k, undefined)) });
        }
    }.one;
    one(c, source(c, &A.normal, true), .normal, 0, i);
    one(c, source(c, &A.color, true), .color, 0, i);
    one(c, source(c, &A.second, true), .second, 0, i);
    one(c, source(c, &A.fog, false), .fog, 0, i);
    for (&A.coords, 0..) |*q, u| one(c, source(c, q, false), .coord, @intCast(u), i);
    one(c, source(c, &A.vertex, false), .vertex, 0, i);
}
