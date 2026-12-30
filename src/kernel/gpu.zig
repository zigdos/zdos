// GPUs: the table a driver registers (drv.Api.register_gpu) and
// 3D libraries call (abi.GpuApi.get), from any task: the driver
// has a lock. Functions are only added at the end.
const cc = @import("abi.zig").cc;

// A buffer, texture, or program; 0: none
pub const Handle = u32;

// Rows from height on are the blank between two pictures
pub const Beam = extern struct { row: u32 = 0, rows: u32 = 0, height: u32 = 0, period: u32 = 0 }; // period: microseconds

pub const Feature = struct {
    pub const programs = 1; // else only Draw.fixed
    pub const screen = 2; // the screen functions are there
    pub const cursor = 4;
    pub const any_size = 8; // textures of any size, repeating too
    pub const dxt = 16;
    pub const cube = 32;
    pub const volume = 64;
    pub const float_targets = 128;
    pub const instances = 256;
    pub const present = 512; // present copies without the CPU
    pub const beam = 1024;
    pub const rates = 2048; // rates and set_rate are there
};

pub const Gpu = extern struct {
    slots: usize = slotsOf(Gpu),
    ctx: ?*anyopaque = null,
    name: [48]u8 = @splat(0),
    name_len: u32 = 0,
    features: u32 = 0,
    textures: u32 = 0, // of a fragment program, or fixed stages
    vertex_textures: u32 = 0,
    max_size: u32 = 0, // texture side
    max_targets: u32 = 1,
    vertex_constants: u32 = 0, // of four floats
    fragment_constants: u32 = 0,
    varyings: u32 = 0,
    pad: u32 = 0,
    memory: u64 = 0,

    // CLIENTS

    // An owner of handles; 0: no more
    open: *const fn (ctx: ?*anyopaque) callconv(cc) u32,
    // Frees all of a client; called when a program ends too
    close: *const fn (ctx: ?*anyopaque, client: u32) callconv(cc) void,

    // MEMORY

    buffer: *const fn (ctx: ?*anyopaque, client: u32, size: usize) callconv(cc) Handle,
    // discard: the old contents may go, so nothing waits
    buffer_write: *const fn (ctx: ?*anyopaque, b: Handle, at: usize, data: [*]const u8, len: usize, discard: bool) callconv(cc) bool,
    buffer_free: *const fn (ctx: ?*anyopaque, b: Handle) callconv(cc) void,
    texture: *const fn (ctx: ?*anyopaque, client: u32, d: *const TextureInfo) callconv(cc) Handle,
    texture_write: *const fn (ctx: ?*anyopaque, x: Handle, box: *const Box, data: [*]const u8, pitch: usize) callconv(cc) bool,
    // Waits for the drawing into it
    texture_read: *const fn (ctx: ?*anyopaque, x: Handle, box: *const Box, data: [*]u8, pitch: usize) callconv(cc) bool,
    texture_free: *const fn (ctx: ?*anyopaque, x: Handle) callconv(cc) void,
    // Texels of the same format, no scaling
    texture_copy: *const fn (ctx: ?*anyopaque, to: Handle, box: *const Box, from: Handle, level: u32, face: u32, x: u32, y: u32) callconv(cc) bool,

    // DRAWING

    // A vertex and a fragment shader; the code is copied
    program: *const fn (ctx: ?*anyopaque, client: u32, vertex: *const Shader, fragment: *const Shader) callconv(cc) Handle,
    program_free: *const fn (ctx: ?*anyopaque, p: Handle) callconv(cc) void,
    draw: *const fn (ctx: ?*anyopaque, d: *const Draw) callconv(cc) bool,
    clear: *const fn (ctx: ?*anyopaque, c: *const Clear) callconv(cc) bool,
    // What was drawn starts; true
    flush: *const fn (ctx: ?*anyopaque) callconv(cc) void,
    // and has ended; false: the GPU hangs
    finish: *const fn (ctx: ?*anyopaque) callconv(cc) bool,
    // A bgrx8 or bgra8 texture onto the screen; flip: its last
    // row on top
    present: ?*const fn (ctx: ?*anyopaque, x: Handle, from: *const Rect, sx: i32, sy: i32, flip: bool) callconv(cc) bool = null,

    // THE SCREEN (Feature.screen)

    // Memory the CPU draws into, and its size
    screen: ?*const fn (ctx: ?*anyopaque, out: *Screen) callconv(cc) bool = null,
    // A rectangle of it changed
    update: ?*const fn (ctx: ?*anyopaque, r: *const Rect) callconv(cc) void = null,
    // The index-th mode; false past the last
    mode: ?*const fn (ctx: ?*anyopaque, index: u32, w: *u32, h: *u32) callconv(cc) bool = null,
    set_mode: ?*const fn (ctx: ?*anyopaque, w: u32, h: u32) callconv(cc) bool = null,
    // 64 x 64 pixels 0xAARRGGBB, or null: hidden
    cursor: ?*const fn (ctx: ?*anyopaque, pixels: ?[*]const u32, hot_x: u32, hot_y: u32) callconv(cc) bool = null,
    cursor_move: ?*const fn (ctx: ?*anyopaque, x: i32, y: i32) callconv(cc) void = null,

    // Where the display is in sending the screen; false: unknown
    beam: ?*const fn (ctx: ?*anyopaque, b: *Beam) callconv(cc) bool = null,
    // Refresh rates of the current size, slowest first, into hz;
    // returns how many
    rates: ?*const fn (ctx: ?*anyopaque, hz: [*]u32, max: u32) callconv(cc) u32 = null,
    // One of them, at once
    set_rate: ?*const fn (ctx: ?*anyopaque, hz: u32) callconv(cc) bool = null,
};

pub const Screen = extern struct {
    base: u64 = 0, // 0x00RRGGBB pixels
    width: u32 = 0,
    height: u32 = 0,
    pitch: u32 = 0, // bytes
    serial: u32 = 0, // changes with the size (a host window)
};

pub const Rect = extern struct { x: i32 = 0, y: i32 = 0, w: i32 = 0, h: i32 = 0 };

pub const Format = enum(u32) {
    none = 0,
    bgra8, // 0xAARRGGBB
    bgrx8,
    rgba8,
    b5g6r5,
    bgr5a1,
    bgra4,
    r8, // reads as r, 0, 0, 1
    rg8,
    rgba16f,
    rgba32f,
    dxt1,
    dxt3,
    dxt5,
    d16,
    d24s8, // depth in the low bits
    _,

    // Of a pixel; dxt: of a 4 x 4 block
    pub fn bytes(f: Format) u32 {
        return switch (f) {
            .r8 => 1,
            .b5g6r5, .bgr5a1, .bgra4, .rg8, .d16 => 2,
            .bgra8, .bgrx8, .rgba8, .d24s8 => 4,
            .rgba16f, .dxt1 => 8,
            .rgba32f, .dxt3, .dxt5 => 16,
            else => 0,
        };
    }

    pub fn blocks(f: Format) bool {
        return f == .dxt1 or f == .dxt3 or f == .dxt5;
    }

    pub fn isDepth(f: Format) bool {
        return f == .d16 or f == .d24s8;
    }
};

pub const Shape = enum(u32) { flat = 0, cube, volume, _ };

pub const TextureInfo = extern struct {
    shape: Shape = .flat,
    format: Format,
    width: u32,
    height: u32,
    depth: u32 = 1,
    levels: u32 = 1,
    target: u32 = 0, // 1: drawn into
    pad: u32 = 0,
};

// Part of a level; z: volume slice or cube face
// (+x -x +y -y +z -z)
pub const Box = extern struct { level: u32 = 0, x: u32 = 0, y: u32 = 0, z: u32 = 0, w: u32, h: u32, d: u32 = 1, pad: u32 = 0 };

// DRAWING
// Rows go down. The viewport scales and moves clip space to
// pixels (centers at .5).

pub const Compare = enum(u32) { never = 0, less, equal, less_equal, greater, not_equal, greater_equal, always, _ };
pub const Blend = enum(u32) {
    zero = 0,
    one,
    src_color,
    inv_src_color,
    src_alpha,
    inv_src_alpha,
    dst_alpha,
    inv_dst_alpha,
    dst_color,
    inv_dst_color,
    src_alpha_saturate,
    constant,
    inv_constant,
    constant_alpha,
    inv_constant_alpha,
    _,
};
pub const BlendOp = enum(u32) { add = 0, subtract, reverse_subtract, min, max, _ };
pub const StencilOp = enum(u32) { keep = 0, zero, replace, increment, decrement, invert, increment_wrap, decrement_wrap, _ };
pub const Primitive = enum(u32) { points = 0, lines, line_strip, triangles, triangle_strip, triangle_fan, _ };
// Triangles left out, by how they turn on the screen
pub const Cull = enum(u32) { none = 0, clockwise, counterclockwise, both, _ };
pub const Filter = enum(u32) { nearest = 0, linear, _ };
pub const Mip = enum(u32) { none = 0, nearest, linear, _ };
pub const Wrap = enum(u32) { repeat = 0, clamp, mirror, border, _ };

pub const Sampler = extern struct {
    min: Filter = .nearest,
    mag: Filter = .nearest,
    mip: Mip = .none,
    wrap: [3]Wrap = @splat(.repeat),
    bias: f32 = 0,
    min_lod: f32 = 0,
    max_lod: f32 = 1000,
    aniso: u32 = 1,
    border: [4]f32 = @splat(0),
};

pub const Bound = extern struct { texture: Handle = 0, sampler: Sampler = .{} };

pub const VertexFormat = enum(u32) {
    float1 = 0,
    float2,
    float3,
    float4,
    ubyte4_norm,
    bgra8_norm, // 0xAARRGGBB as r, g, b, a
    ubyte4,
    short2,
    short4,
    short2_norm,
    short4_norm,
    ushort2_norm,
    ushort4_norm,
    byte4_norm,
    half2,
    half4,
    _,

    pub fn bytes(f: VertexFormat) u32 {
        return switch (f) {
            .float2, .short4, .short4_norm, .ushort4_norm, .half4 => 8,
            .float3 => 12,
            .float4 => 16,
            else => 4,
        };
    }
};

// buffer 0: at counts from Draw.vertices
pub const Attribute = extern struct { buffer: Handle = 0, at: u32 = 0, stride: u32 = 0, format: VertexFormat = .float4, divisor: u32 = 0, pad: u32 = 0 };

pub const Stencil = extern struct {
    func: Compare = .always,
    fail: StencilOp = .keep,
    depth_fail: StencilOp = .keep,
    pass: StencilOp = .keep,
    ref: u32 = 0,
    mask: u32 = 0xFF,
    write: u32 = 0xFF,
};

pub const DrawFlag = struct {
    pub const depth_test = 1;
    pub const depth_write = 2;
    pub const stencil = 4;
    pub const alpha_test = 8;
    pub const blend = 16;
    pub const zero_to_one = 32; // clip z from 0 to w, else -w to w
    pub const flat = 64; // colors of the last vertex
    pub const point_size = 128; // by the vertex shader
    pub const sprites = 256; // points carry s, t in varying 0
    pub const dither = 512;
};

pub const max_attributes = 16;
pub const max_textures = 16;
pub const max_targets = 4;

pub const Target = extern struct { texture: Handle = 0, level: u32 = 0, layer: u32 = 0 };

pub const Draw = extern struct {
    size: u32 = @sizeOf(Draw),
    flags: u32 = 0,
    // TARGETS
    targets: [max_targets]Target = @splat(.{}),
    depth: Target = .{},
    scale: [3]f32 = .{ 1, 1, 1 },
    offset: [3]f32 = .{ 0, 0, 0 },
    scissor: Rect,
    // SHADERS (program 0: fixed)
    program: Handle = 0,
    vertex_constant_count: u32 = 0,
    fragment_constant_count: u32 = 0,
    vertex_constants: ?[*]const [4]f32 = null,
    fragment_constants: ?[*]const [4]f32 = null,
    fixed: ?*const Fixed = null,
    // VERTICES
    vertices: ?[*]const u8 = null, // copied before the call ends
    vertices_len: usize = 0,
    attributes: [max_attributes]Attribute = @splat(.{}),
    attribute_count: u32 = 0,
    primitive: Primitive = .triangles,
    first: u32 = 0,
    count: u32 = 0,
    base: i32 = 0, // added to each index
    instances: u32 = 1,
    index_size: u32 = 0, // 0 (none), 2, or 4 bytes
    index_buffer: Handle = 0, // 0: indices
    index_at: u32 = 0,
    indices: ?[*]const u8 = null,
    // TEXTURES: for the fragment shader, then the vertex shader
    textures: [max_textures]Bound = @splat(.{}),
    vertex_textures: [4]Bound = @splat(.{}),
    // PIXELS
    cull: Cull = .none,
    depth_func: Compare = .less,
    alpha_func: Compare = .always,
    alpha_ref: f32 = 0,
    front: Stencil = .{}, // clockwise on the screen
    back: Stencil = .{},
    blend_src: Blend = .one,
    blend_dst: Blend = .zero,
    blend_op: BlendOp = .add,
    blend_src_alpha: Blend = .one,
    blend_dst_alpha: Blend = .zero,
    blend_op_alpha: BlendOp = .add,
    blend_color: [4]f32 = @splat(0),
    color_mask: u32 = 0xF, // red 1, green 2, blue 4, alpha 8
    offset_factor: f32 = 0, // depth offset of triangles
    offset_units: f32 = 0,
    line_width: f32 = 1,
    size_of_points: f32 = 1,
};

pub const ClearFlag = struct {
    pub const color = 1;
    pub const depth = 2;
    pub const stencil = 4;
};

pub const Clear = extern struct {
    flags: u32,
    targets: [max_targets]Target = @splat(.{}),
    depth: Target = .{},
    area: Rect,
    color: [4]f32 = @splat(0),
    color_mask: u32 = 0xF,
    z: f32 = 1,
    stencil: u32 = 0,
    stencil_write: u32 = 0xFF,
};

// FIXED FUNCTION: texture stages for GPUs without programs (the
// others make a shader of it, sys/common/gpu/fixed.zig).
// Attributes: 0 position (clip space), 1 color, 2 second color
// (alpha: the fog factor, 1 none), 3 and up texture coordinates.

pub const max_stages = 8;

// As D3DTEXTUREOP
pub const StageOp = enum(u8) {
    disable = 1,
    arg1,
    arg2,
    modulate,
    modulate2,
    modulate4,
    add,
    add_signed,
    add_signed2,
    subtract,
    add_smooth,
    blend_diffuse_alpha,
    blend_texture_alpha,
    blend_factor_alpha,
    blend_texture_alpha_pm,
    blend_current_alpha,
    premodulate,
    modulate_alpha_add_color,
    modulate_color_add_alpha,
    modulate_inv_alpha_add_color,
    modulate_inv_color_add_alpha,
    bump,
    bump_luminance,
    dot3,
    multiply_add, // arg0 + arg1 * arg2
    lerp, // arg0 * arg1 + (1 - arg0) * arg2
    _,
};

// A source, with flags; other: the texture of stage n (OpenGL
// crossbar) as texture_0 + n
pub const Arg = struct {
    pub const diffuse = 0;
    pub const current = 1;
    pub const texture = 2;
    pub const factor = 3;
    pub const specular = 4;
    pub const zero = 5;
    pub const texture_0 = 8;
    pub const complement = 0x10;
    pub const alpha = 0x20; // its alpha for every channel
};

pub const StagePart = extern struct { op: StageOp = .disable, arg1: u8 = Arg.texture, arg2: u8 = Arg.current, arg0: u8 = Arg.current };

pub const Stage = extern struct {
    color: StagePart = .{},
    alpha: StagePart = .{},
    coord: u8 = 0, // attribute 3 + coord
    projected: u8 = 0, // divided by component 3 or 4 (0: not)
    shape: u8 = 0, // Shape of its texture
    flags: u8 = 0, // StageFlag
    factor: [4]f32 = @splat(1),
    bump: [4]f32 = @splat(0), // and luminance scale, offset
    luminance: [2]f32 = @splat(0),
};

pub const StageFlag = struct {
    pub const key = 1; // texels with alpha up to a half: no pixel
    pub const solid = 2; // alpha 1 for the others
    pub const biased = 4; // bump texels: 128 is 0
    pub const color_shift = 4; // bits: the result times 2 or 4
    pub const alpha_shift = 6;
};

pub const FixedFlag = struct {
    pub const specular = 1; // the second color added at the end
    pub const fog = 2; // by the alpha of the second color, or
    pub const fog_linear = 4; // by the distance w (fog_z: z)
    pub const fog_exp = 8;
    pub const fog_exp2 = 16;
    pub const fog_z = 32;
};

pub const Fixed = extern struct {
    flags: u32 = 0,
    stage_count: u32 = 0,
    coord_count: u32 = 0,
    fog_color: [4]f32 = @splat(0),
    fog_start: f32 = 0,
    fog_end: f32 = 1,
    fog_density: f32 = 1,
    pad: u32 = 0,
    stages: [max_stages]Stage = @splat(.{}),
};

// SHADERS: instructions on registers of four floats

pub const Op = enum(u8) {
    mov = 0,
    add,
    mul,
    mad, // a * b + c
    dp2,
    dp3,
    dp4,
    min,
    max,
    slt, // a < b: 1, else 0
    sge,
    seq,
    sne,
    rcp, // of a.x, as the next eight
    rsq, // of its absolute value
    sqrt,
    exp2,
    log2,
    pow, // a.x to b.x
    sin,
    cos,
    frc,
    flr,
    lrp, // a * b + (1 - a) * c
    cmp, // a < 0: b, else c
    ddx,
    ddy,
    tex, // a: coordinates; with bias or level in w; tex_grad's in b, c
    tex_bias,
    tex_level,
    tex_grad,
    kill, // if a component of a is below 0
    @"if", // a.x not 0
    @"else",
    end_if,
    loop,
    end_loop,
    brk,
    cont,
    end,
    _,
};

pub const File = enum(u8) { none = 0, temp, input, output, constant, immediate, _ };

// Outputs of the vertex shader, inputs of the fragment shader
pub const Slot = struct {
    pub const position = 0; // fragment: x, y, z, and 1 / w
    pub const point_size = 1; // vertex
    pub const facing = 1; // fragment: x above 0 for clockwise
    pub const varying = 2; // and up
    // Outputs of the fragment shader: 0 to 3 the targets, and
    pub const depth = 4; // in x
};

pub const xyzw = 0xE4; // the swizzle: two bits a component, x lowest

pub const Dst = extern struct { file: File = .none, mask: u8 = 0xF, index: u16 = 0, relative: u16 = 0, saturate: u8 = 0, pad: u8 = 0 };

pub const Src = extern struct {
    file: File = .none,
    swizzle: u8 = xyzw,
    index: u16 = 0,
    // 0, or 1 + 4 * temp index + component: added to index
    relative: u16 = 0,
    negate: u8 = 0, // after absolute
    absolute: u8 = 0,
};

pub const Ins = extern struct {
    op: Op,
    sampler: u8 = 0,
    shape: u8 = 0, // Shape of the texture
    pad: u8 = 0,
    dst: Dst = .{},
    src: [3]Src = @splat(.{}),
};

pub const Shader = extern struct {
    code: [*]const Ins,
    count: u32,
    temps: u32 = 0,
    inputs: u32 = 0, // vertex: attributes; fragment: varyings
    outputs: u32 = 0, // vertex: varyings; fragment: targets
    constants: u32 = 0,
    immediate_count: u32 = 0,
    immediates: ?[*]const [4]f32 = null,
    samplers: u32 = 0, // a bit each
    flat: u32 = 0, // varyings not interpolated, a bit each
    // 1 kill, 2 depth output, 4 position, 8 facing,
    // 16 point_size, 32 relative addresses
    uses: u32 = 0,
    pad: u32 = 0,
};

pub fn slotsOf(comptime T: type) usize {
    return @sizeOf(T) / @sizeOf(usize) - 1;
}
