// WHAT THE STATE IS (glGet)
const std = @import("std");
const context = @import("context.zig");
const commands = @import("commands.zig");
const textures = @import("textures.zig");
const Context = context.Context;
const Out = *[16]f64;

pub const extensions = "GL_ARB_multitexture GL_ARB_point_parameters GL_ARB_texture_border_clamp GL_ARB_texture_compression GL_ARB_texture_cube_map GL_ARB_texture_env_add GL_ARB_texture_env_combine GL_ARB_texture_env_crossbar GL_ARB_texture_env_dot3 GL_ARB_texture_mirrored_repeat GL_ARB_transpose_matrix GL_ARB_vertex_buffer_object GL_ARB_window_pos GL_EXT_abgr GL_EXT_bgra GL_EXT_blend_color GL_EXT_blend_func_separate GL_EXT_blend_minmax GL_EXT_blend_subtract GL_EXT_compiled_vertex_array GL_EXT_draw_range_elements GL_EXT_fog_coord GL_EXT_multi_draw_arrays GL_EXT_packed_pixels GL_EXT_secondary_color GL_EXT_separate_specular_color GL_EXT_stencil_two_side GL_EXT_stencil_wrap GL_EXT_texture3D GL_EXT_texture_compression_s3tc GL_EXT_texture_env_add GL_EXT_texture_env_combine GL_EXT_texture_lod_bias GL_S3_s3tc GL_SGIS_generate_mipmap GL_SGIS_texture_edge_clamp";

pub const queries = [_][]const u8{ "Light", "Material", "TexEnv", "TexGen", "TexParameter" };

fn put(out: Out, v: anytype) usize {
    inline for (v, 0..) |x, i| out[i] = switch (@typeInfo(@TypeOf(x))) {
        .bool => @floatFromInt(@intFromBool(x)),
        .int, .comptime_int => @floatFromInt(x),
        else => x,
    };
    return v.len;
}

fn four(out: Out, v: [4]f32) usize {
    for (out[0..4], v) |*o, x| o.* = x;
    return 4;
}

pub fn enabled(c: *Context, cap: u32) bool {
    const u = &c.s.texture.unit[c.s.texture.active];
    return switch (cap) {
        0xDE0 => u.on[0],
        0xDE1 => u.on[1],
        0x806F => u.on[2],
        0x8513 => u.on[3],
        0xC60...0xC63 => u.gen[cap - 0xC60].on,
        0x8074 => c.arrays.vertex.on,
        0x8075 => c.arrays.normal.on,
        0x8076 => c.arrays.color.on,
        0x8078 => c.arrays.coords[c.arrays.active].on,
        0x8079 => c.arrays.edge.on,
        0x8457 => c.arrays.fog.on,
        0x845E => c.arrays.second.on,
        else => if (context.capOf(cap)) |k| c.s.on.contains(k) else false,
    };
}

// Whole numbers of these are scaled to the integer range
pub fn normalized(what: u32) bool {
    return switch (what) {
        0xB00, 0xB02, 0xB04, 0xB53, 0xB66, 0xB70, 0xB73, 0xBC2, 0xC22, 0x8005 => true,
        else => false,
    };
}

pub fn get(c: *Context, what: u32, out: Out) ?usize {
    const s = &c.s;
    const unit = &s.texture.unit[s.texture.active];
    const A = &c.arrays;
    const coord = &A.coords[A.active];
    return switch (what) {
        0xB00 => four(out, s.current.color),
        0xB02 => put(out, .{ s.current.normal[0], s.current.normal[1], s.current.normal[2] }),
        0xB03 => four(out, s.current.coords[s.texture.active]),
        0xB04 => four(out, s.current.position_color),
        0xB07 => four(out, s.current.position),
        0xB08 => put(out, .{s.current.position_ok}),
        0xB11 => put(out, .{s.point.size}),
        0xB12, 0x846D => put(out, .{ 1, 64 }),
        0xB13, 0xB23 => put(out, .{0.125}),
        0xB21 => put(out, .{s.line.width}),
        0xB22, 0x846E => put(out, .{ 1, 64 }),
        0xB25 => put(out, .{s.line.pattern}),
        0xB26 => put(out, .{s.line.factor}),
        0xB30 => put(out, .{@as(u32, if (c.making == null) 0 else if (c.making_only) 0x1300 else 0x1301)}),
        0xB31 => put(out, .{64}),
        0xB32 => put(out, .{s.list_base}),
        0xB33 => put(out, .{if (c.making == null) 0 else c.making_name}),
        0xB40 => put(out, .{ s.polygon.mode[0], s.polygon.mode[1] }),
        0xB45 => put(out, .{s.polygon.cull}),
        0xB46 => put(out, .{s.polygon.front}),
        0xB51 => put(out, .{s.lighting.local}),
        0xB52 => put(out, .{s.lighting.two_side}),
        0xB53 => four(out, s.lighting.ambient),
        0xB54 => put(out, .{@as(u32, if (s.lighting.smooth) 0x1D01 else 0x1D00)}),
        0xB55 => put(out, .{s.lighting.track_face}),
        0xB56 => put(out, .{s.lighting.track}),
        0xB62 => put(out, .{s.fog.density}),
        0xB63 => put(out, .{s.fog.start}),
        0xB64 => put(out, .{s.fog.end}),
        0xB65 => put(out, .{s.fog.mode}),
        0xB66 => four(out, s.fog.color),
        0xB70 => put(out, .{ s.viewport.near, s.viewport.far }),
        0xB72 => put(out, .{s.depth.write}),
        0xB73 => put(out, .{s.depth.clear}),
        0xB74 => put(out, .{s.depth.func}),
        0xB91 => put(out, .{s.stencil.clear}),
        0xB92 => put(out, .{s.stencil.side[0].func}),
        0xB93 => put(out, .{s.stencil.side[0].mask}),
        0xB94 => put(out, .{s.stencil.side[0].fail}),
        0xB95 => put(out, .{s.stencil.side[0].zfail}),
        0xB96 => put(out, .{s.stencil.side[0].pass}),
        0xB97 => put(out, .{s.stencil.side[0].ref}),
        0xB98 => put(out, .{s.stencil.side[0].write}),
        0xBA0 => put(out, .{s.transform.mode}),
        0xBA2 => put(out, .{ s.viewport.x, s.viewport.y, s.viewport.w, s.viewport.h }),
        0xBA3 => put(out, .{c.model.top + 1}),
        0xBA4 => put(out, .{c.projection.top + 1}),
        0xBA5 => put(out, .{c.texture[s.texture.active].top + 1}),
        0xBA6 => matrix(out, &c.model.m[c.model.top], false),
        0xBA7 => matrix(out, &c.projection.m[c.projection.top], false),
        0xBA8 => matrix(out, &c.texture[s.texture.active].m[c.texture[s.texture.active].top], false),
        0x84E3 => matrix(out, &c.model.m[c.model.top], true),
        0x84E4 => matrix(out, &c.projection.m[c.projection.top], true),
        0x84E5 => matrix(out, &c.texture[s.texture.active].m[c.texture[s.texture.active].top], true),
        0xBB0 => put(out, .{c.saved.items.len}),
        0xBB1 => put(out, .{c.saved_client.items.len}),
        0xBC1 => put(out, .{s.color.alpha_func}),
        0xBC2 => put(out, .{s.color.alpha_ref}),
        0xBE0, 0x80C8 => put(out, .{s.color.dst}),
        0xBE1, 0x80C9 => put(out, .{s.color.src}),
        0x80CA => put(out, .{s.color.dst_alpha}),
        0x80CB => put(out, .{s.color.src_alpha}),
        0x8005 => four(out, s.color.blend),
        0x8009 => put(out, .{s.color.op}),
        0x883D => put(out, .{s.color.op_alpha}),
        0xC01 => put(out, .{s.color.draw_buffer}),
        0xC02 => put(out, .{0x405}),
        0xC10 => put(out, .{ s.scissor.x, s.scissor.y, s.scissor.w, s.scissor.h }),
        0xC22 => four(out, s.color.clear),
        0xC23 => put(out, .{ s.color.mask & 1 != 0, s.color.mask & 2 != 0, s.color.mask & 4 != 0, s.color.mask & 8 != 0 }),
        0xC30 => put(out, .{0}),
        0xC31 => put(out, .{1}),
        0xC32, 0xC33 => put(out, .{what == 0xC32}),
        0xC40 => put(out, .{c.render_mode}),
        0xC50...0xC54, 0x8192, 0x84EF => put(out, .{0x1100}),
        0xCF0 => put(out, .{c.unpack.swap}),
        0xCF1 => put(out, .{c.unpack.lsb}),
        0xCF2 => put(out, .{c.unpack.row}),
        0xCF3 => put(out, .{c.unpack.skip_rows}),
        0xCF4 => put(out, .{c.unpack.skip_pixels}),
        0xCF5 => put(out, .{c.unpack.align_}),
        0xD00 => put(out, .{c.pack.swap}),
        0xD01 => put(out, .{c.pack.lsb}),
        0xD02 => put(out, .{c.pack.row}),
        0xD03 => put(out, .{c.pack.skip_rows}),
        0xD04 => put(out, .{c.pack.skip_pixels}),
        0xD05 => put(out, .{c.pack.align_}),
        0xD16 => put(out, .{c.zoom[0]}),
        0xD17 => put(out, .{c.zoom[1]}),
        0xD31 => put(out, .{context.max_lights}),
        0xD32 => put(out, .{context.max_planes}),
        0xD33, 0x851C, 0x80E8, 0x80E9 => put(out, .{context.max_size}),
        0x8073 => put(out, .{context.max_depth}),
        0x806B => put(out, .{c.pack.skip_slices}),
        0x806C => put(out, .{c.pack.rows}),
        0x806D => put(out, .{c.unpack.skip_slices}),
        0x806E => put(out, .{c.unpack.rows}),
        0xD35, 0xD3B => put(out, .{16}),
        0xD36 => put(out, .{32}),
        0xD37 => put(out, .{64}),
        0xD38, 0xD39 => put(out, .{4}),
        0xD3A => put(out, .{ context.max_size, context.max_size }),
        0xD50 => put(out, .{4}),
        0xD51, 0xD58...0xD5B => put(out, .{0}),
        0xD52...0xD55 => put(out, .{8}),
        0xD56 => put(out, .{24}),
        0xD57 => put(out, .{8}),
        0xD70 => put(out, .{c.name_count}),
        0x2A00 => put(out, .{s.polygon.offset}),
        0x8038 => put(out, .{s.polygon.factor}),
        0x8068 => put(out, .{unit.bound[0]}),
        0x8069 => put(out, .{unit.bound[1]}),
        0x8514 => put(out, .{unit.bound[3]}),
        0x806A => put(out, .{unit.bound[2]}),
        0x81F8 => put(out, .{@as(u32, if (s.lighting.separate) 0x81FA else 0x81F9)}),
        0x8453 => put(out, .{s.current.second[3]}),
        0x8459 => four(out, s.current.second),
        0x84E0 => put(out, .{s.texture.active + 0x84C0}),
        0x84E1 => put(out, .{A.active + 0x84C0}),
        0x84E2 => put(out, .{context.units}),
        0x84FD => put(out, .{16}),
        0x84FF => put(out, .{1}),
        0x86A2 => put(out, .{4}),
        0x86A3 => put(out, .{ 0x83F0, 0x83F1, 0x83F2, 0x83F3 }),
        0x807A => put(out, .{A.vertex.size}),
        0x807B => put(out, .{A.vertex.kind}),
        0x807C => put(out, .{A.vertex.stride}),
        0x807E => put(out, .{A.normal.kind}),
        0x807F => put(out, .{A.normal.stride}),
        0x8081 => put(out, .{A.color.size}),
        0x8082 => put(out, .{A.color.kind}),
        0x8083 => put(out, .{A.color.stride}),
        0x8088 => put(out, .{coord.size}),
        0x8089 => put(out, .{coord.kind}),
        0x808A => put(out, .{coord.stride}),
        0x8894 => put(out, .{c.array_buffer}),
        0x8895 => put(out, .{c.element_buffer}),
        0x8896 => put(out, .{A.vertex.buffer}),
        0x8126 => put(out, .{s.point.min}),
        0x8127 => put(out, .{s.point.max}),
        0x8128 => put(out, .{s.point.fade}),
        0x8129 => put(out, .{ s.point.distance[0], s.point.distance[1], s.point.distance[2] }),
        0x8911 => put(out, .{s.stencil.face}),
        0x80A8, 0x80A9 => put(out, .{0}),
        else => if (context.capOf(what) != null or what == 0xDE0 or what == 0xDE1 or what == 0x806F or what == 0x8513 or (what >= 0xC60 and what <= 0xC63) or (what >= 0x8074 and what <= 0x8079)) put(out, .{enabled(c, what)}) else null,
    };
}

fn matrix(out: Out, m: *const context.Matrix, across: bool) usize {
    for (out, 0..) |*o, i| o.* = m[if (across) (i % 4) * 4 + i / 4 else i];
    return 16;
}

pub fn Light(c: *Context, which: u32, what: u32, out: Out) ?usize {
    if (which < 0x4000 or which >= 0x4000 + context.max_lights) return null;
    const l = &c.s.lighting.lights[which - 0x4000];
    return switch (what) {
        0x1200 => four(out, l.ambient),
        0x1201 => four(out, l.diffuse),
        0x1202 => four(out, l.specular),
        0x1203 => four(out, l.position),
        0x1204 => put(out, .{ l.direction[0], l.direction[1], l.direction[2] }),
        0x1205 => put(out, .{l.exponent}),
        0x1206 => put(out, .{l.cutoff}),
        0x1207...0x1209 => put(out, .{l.attenuation[what - 0x1207]}),
        else => null,
    };
}

pub fn Material(c: *Context, face: u32, what: u32, out: Out) ?usize {
    const m = &c.s.lighting.material[@intFromBool(face == 0x405)];
    return switch (what) {
        0x1200 => four(out, m.ambient),
        0x1201 => four(out, m.diffuse),
        0x1202 => four(out, m.specular),
        0x1600 => four(out, m.emission),
        0x1601 => put(out, .{m.shininess}),
        else => null,
    };
}

pub fn TexEnv(c: *Context, target: u32, what: u32, out: Out) ?usize {
    const u = &c.s.texture.unit[c.s.texture.active];
    if (target == 0x8500) return put(out, .{u.bias});
    return switch (what) {
        0x2200 => put(out, .{u.mode}),
        0x2201 => four(out, u.color),
        0x8571, 0x8572 => put(out, .{u.combine[what - 0x8571]}),
        0x8573 => put(out, .{u.scale[0]}),
        0xD1C => put(out, .{u.scale[1]}),
        0x8580...0x8582 => put(out, .{u.source[0][what - 0x8580]}),
        0x8588...0x858A => put(out, .{u.source[1][what - 0x8588]}),
        0x8590...0x8592 => put(out, .{u.operand[0][what - 0x8590]}),
        0x8598...0x859A => put(out, .{u.operand[1][what - 0x8598]}),
        else => null,
    };
}

pub fn TexGen(c: *Context, coord: u32, what: u32, out: Out) ?usize {
    if (coord < 0x2000 or coord > 0x2003) return null;
    const g = &c.s.texture.unit[c.s.texture.active].gen[coord - 0x2000];
    return switch (what) {
        0x2500 => put(out, .{g.mode}),
        0x2501 => four(out, g.object),
        0x2502 => four(out, g.eye),
        else => null,
    };
}

pub fn TexParameter(c: *Context, target: u32, what: u32, out: Out) ?usize {
    const o = c.objectOf(c.s.texture.active, commands.kindOf(target) orelse return null);
    return switch (what) {
        0x2800 => put(out, .{o.mag}),
        0x2801 => put(out, .{o.min}),
        0x2802, 0x2803 => put(out, .{o.wrap[what - 0x2802]}),
        0x8072 => put(out, .{o.wrap[2]}),
        0x1004 => four(out, o.border),
        0x8066 => put(out, .{o.priority}),
        0x8067 => put(out, .{1}),
        0x813A => put(out, .{o.min_lod}),
        0x813B => put(out, .{o.max_lod}),
        0x813C => put(out, .{o.base_level}),
        0x813D => put(out, .{o.max_level}),
        0x8191 => put(out, .{o.generate}),
        0x8501 => put(out, .{o.bias}),
        0x84FE => put(out, .{o.aniso}),
        else => null,
    };
}

pub fn texLevel(c: *Context, target: u32, level: u32, what: u32) ?f64 {
    if (target == 0x8063 or target == 0x8064 or target == 0x8070 or target == 0x851B) return switch (what) {
        0x1000 => @floatFromInt(c.proxy.w),
        0x1001 => @floatFromInt(c.proxy.h),
        0x8071 => @floatFromInt(c.proxy.d),
        0x1003 => @floatFromInt(c.proxy.internal),
        else => 0,
    };
    const o = c.objectOf(c.s.texture.active, commands.kindOf(target) orelse return null);
    const face: usize = if (target >= 0x8515 and target <= 0x851A) target - 0x8515 else 0;
    const l = o.levelOf(face, level);
    const base = o.base;
    const has = l != null;
    return switch (what) {
        0x1000 => if (l) |q| @floatFromInt(q.w) else 0,
        0x1001 => if (l) |q| @floatFromInt(q.h) else 0,
        0x8071 => if (l) |q| @floatFromInt(q.d) else 0,
        0x1003 => if (has) @floatFromInt(o.internal[level]) else 1,
        0x1005, 0x86A0, 0x86A1 => 0,
        0x805C...0x805E => if (has and (base == .rgb or base == .rgba)) 8 else 0,
        0x805F => if (has and (base == .rgba or base == .alpha or base == .luminance_alpha)) 8 else 0,
        0x8060 => if (has and (base == .luminance or base == .luminance_alpha)) 8 else 0,
        0x8061 => if (has and base == .intensity) 8 else 0,
        else => null,
    };
}

pub fn putDepth(p: [*]u8, kind: u32, v: u32, stencil: bool) void {
    const z = v & 0xFFFFFF;
    const s = v >> 24;
    switch (kind) {
        0x1400, 0x1401 => p[0] = @intCast(if (stencil) s else z >> 16),
        0x1402, 0x1403 => std.mem.writeInt(u16, p[0..2], @intCast(if (stencil) s else if (kind == 0x1403) z >> 8 else z >> 9), .little),
        0x1404, 0x1405 => std.mem.writeInt(u32, p[0..4], if (stencil) s else if (kind == 0x1405) z << 8 | z >> 16 else z << 7 | z >> 17, .little),
        0x1406 => std.mem.writeInt(u32, p[0..4], @bitCast(@as(f32, @floatFromInt(if (stencil) s else z)) / @as(f32, if (stencil) 1 else 16777215)), .little),
        else => {},
    }
}
