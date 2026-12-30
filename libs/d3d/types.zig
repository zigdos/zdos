// DIRECT3D 7 CONSTANTS: render states, texture stage states, and
// their values (8 and 9 keep most); matrices and colors.
pub const V4 = @Vector(4, f32);

pub const RS = struct {
    pub const ZENABLE = 7;
    pub const FILLMODE = 8;
    pub const SHADEMODE = 9;
    pub const ZWRITEENABLE = 14;
    pub const ALPHATESTENABLE = 15;
    pub const LASTPIXEL = 16;
    pub const SRCBLEND = 19;
    pub const DESTBLEND = 20;
    pub const CULLMODE = 22;
    pub const ZFUNC = 23;
    pub const ALPHAREF = 24;
    pub const ALPHAFUNC = 25;
    pub const DITHERENABLE = 26;
    pub const ALPHABLENDENABLE = 27;
    pub const FOGENABLE = 28;
    pub const SPECULARENABLE = 29;
    pub const FOGCOLOR = 34;
    pub const FOGTABLEMODE = 35;
    pub const FOGSTART = 36;
    pub const FOGEND = 37;
    pub const FOGDENSITY = 38;
    pub const COLORKEYENABLE = 41;
    pub const ZBIAS = 47;
    pub const RANGEFOGENABLE = 48;
    pub const STENCILENABLE = 52;
    pub const STENCILFAIL = 53;
    pub const STENCILZFAIL = 54;
    pub const STENCILPASS = 55;
    pub const STENCILFUNC = 56;
    pub const STENCILREF = 57;
    pub const STENCILMASK = 58;
    pub const STENCILWRITEMASK = 59;
    pub const TEXTUREFACTOR = 60;
    pub const WRAP0 = 128;
    pub const CLIPPING = 136;
    pub const LIGHTING = 137;
    pub const AMBIENT = 139;
    pub const FOGVERTEXMODE = 140;
    pub const COLORVERTEX = 141;
    pub const LOCALVIEWER = 142;
    pub const NORMALIZENORMALS = 143;
    pub const DIFFUSEMATERIALSOURCE = 145;
    pub const SPECULARMATERIALSOURCE = 146;
    pub const AMBIENTMATERIALSOURCE = 147;
    pub const EMISSIVEMATERIALSOURCE = 148;
    pub const VERTEXBLEND = 151;
    pub const CLIPPLANEENABLE = 152;
    pub const count = 256;
};

pub const TSS = struct {
    pub const COLOROP = 1;
    pub const COLORARG1 = 2;
    pub const COLORARG2 = 3;
    pub const ALPHAOP = 4;
    pub const ALPHAARG1 = 5;
    pub const ALPHAARG2 = 6;
    pub const BUMPENVMAT00 = 7;
    pub const TEXCOORDINDEX = 11;
    pub const ADDRESS = 12;
    pub const ADDRESSU = 13;
    pub const ADDRESSV = 14;
    pub const BORDERCOLOR = 15;
    pub const MAGFILTER = 16;
    pub const MINFILTER = 17;
    pub const MIPFILTER = 18;
    pub const MIPMAPLODBIAS = 19;
    pub const MAXMIPLEVEL = 20;
    pub const MAXANISOTROPY = 21;
    pub const BUMPENVLSCALE = 22;
    pub const BUMPENVLOFFSET = 23;
    pub const TEXTURETRANSFORMFLAGS = 24;
    pub const count = 33;
};

pub const CMP = struct {
    pub const never = 1;
    pub const less = 2;
    pub const equal = 3;
    pub const less_equal = 4;
    pub const greater = 5;
    pub const not_equal = 6;
    pub const greater_equal = 7;
    pub const always = 8;
};

pub const BLEND = struct {
    pub const zero = 1;
    pub const one = 2;
    pub const src_color = 3;
    pub const inv_src_color = 4;
    pub const src_alpha = 5;
    pub const inv_src_alpha = 6;
    pub const dest_alpha = 7;
    pub const inv_dest_alpha = 8;
    pub const dest_color = 9;
    pub const inv_dest_color = 10;
    pub const src_alpha_sat = 11;
    pub const both_src_alpha = 12;
    pub const both_inv_src_alpha = 13;
    pub const constant = 14; // from here on for OpenGL
    pub const inv_constant = 15;
    pub const constant_alpha = 16;
    pub const inv_constant_alpha = 17;
};

// Texture operations
pub const TOP = struct {
    pub const disable = 1;
    pub const select_arg1 = 2;
    pub const select_arg2 = 3;
    pub const modulate = 4;
    pub const modulate_2x = 5;
    pub const modulate_4x = 6;
    pub const add = 7;
    pub const add_signed = 8;
    pub const add_signed_2x = 9;
    pub const subtract = 10;
    pub const add_smooth = 11;
    pub const blend_diffuse_alpha = 12;
    pub const blend_texture_alpha = 13;
    pub const blend_factor_alpha = 14;
    pub const blend_texture_alpha_pm = 15;
    pub const blend_current_alpha = 16;
    pub const premodulate = 17;
    pub const modulate_alpha_add_color = 18;
    pub const modulate_color_add_alpha = 19;
    pub const modulate_inv_alpha_add_color = 20;
    pub const modulate_inv_color_add_alpha = 21;
    pub const bump_env_map = 22;
    pub const bump_env_map_luminance = 23;
    pub const dot_product3 = 24;
    pub const multiply_add = 25; // arg0 + arg1 * arg2
    pub const lerp = 26; // arg0 * arg1 + (1 - arg0) * arg2
    pub const dot_rgb = 27; // dot_product3, but alpha has its own operation
};

// Texture operation arguments
pub const TA = struct {
    pub const diffuse = 0;
    pub const current = 1;
    pub const texture = 2;
    pub const factor = 3;
    pub const specular = 4;
    pub const texture_0 = 8; // and up: texture of a stage (OpenGL)
    pub const complement = 0x10;
    pub const alpha_replicate = 0x20;
};

pub const ADDRESS = struct {
    pub const wrap = 1;
    pub const mirror = 2;
    pub const clamp = 3;
    pub const border = 4;
};

pub const FOG = struct {
    pub const none = 0;
    pub const exp = 1;
    pub const exp2 = 2;
    pub const linear = 3;
};

pub const CULL = struct {
    pub const none = 1;
    pub const cw = 2;
    pub const ccw = 3;
};

pub const FILL = struct {
    pub const point = 1;
    pub const wireframe = 2;
    pub const solid = 3;
};

pub const SHADE = struct {
    pub const flat = 1;
    pub const gouraud = 2;
};

pub const PRIM = struct {
    pub const points = 1;
    pub const lines = 2;
    pub const line_strip = 3;
    pub const triangles = 4;
    pub const triangle_strip = 5;
    pub const triangle_fan = 6;
};

// Flexible vertex formats
pub const FVF = struct {
    pub const position_mask = 0x00E;
    pub const xyz = 0x002;
    pub const xyzrhw = 0x004;
    pub const xyzb1 = 0x006;
    pub const xyzb5 = 0x00E;
    pub const normal = 0x010;
    pub const reserved1 = 0x020;
    pub const diffuse = 0x040;
    pub const specular = 0x080;
    pub const tex_count_mask = 0xF00;
    pub const tex_count_shift = 8;
};

pub const CLEAR = struct {
    pub const target = 1;
    pub const zbuffer = 2;
    pub const stencil = 4;
};

pub const Matrix = [4][4]f32;
pub const identity: Matrix = .{ .{ 1, 0, 0, 0 }, .{ 0, 1, 0, 0 }, .{ 0, 0, 1, 0 }, .{ 0, 0, 0, 1 } };

// Row vectors: v * (a * b) applies a, then b
pub fn mul(a: *const Matrix, b: *const Matrix) Matrix {
    var r: Matrix = undefined;
    for (0..4) |i| r[i] = transform(a[i], b);
    return r;
}

pub inline fn transform(v: V4, m: *const Matrix) V4 {
    return @as(V4, @splat(v[0])) * @as(V4, m[0]) + @as(V4, @splat(v[1])) * @as(V4, m[1]) +
        @as(V4, @splat(v[2])) * @as(V4, m[2]) + @as(V4, @splat(v[3])) * @as(V4, m[3]);
}

pub inline fn dot3(a: V4, b: V4) f32 {
    const p = a * b;
    return p[0] + p[1] + p[2];
}

pub fn normalize(a: V4) V4 {
    const l = dot3(a, a);
    if (l <= 0) return a;
    return a * @as(V4, @splat(1 / @sqrt(l)));
}

pub fn cross(a: V4, b: V4) V4 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0], 0 };
}

// Gauss-Jordan inverse (null: singular)
pub fn inverse(m: *const Matrix) ?Matrix {
    var a = m.*;
    var r = identity;
    for (0..4) |c| {
        var p = c;
        for (c + 1..4) |i| if (@abs(a[i][c]) > @abs(a[p][c])) {
            p = i;
        };
        if (a[p][c] == 0) return null;
        const t = a[c];
        a[c] = a[p];
        a[p] = t;
        const u = r[c];
        r[c] = r[p];
        r[p] = u;
        const k = 1 / a[c][c];
        for (0..4) |j| {
            a[c][j] *= k;
            r[c][j] *= k;
        }
        for (0..4) |i| if (i != c) {
            const f = a[i][c];
            for (0..4) |j| {
                a[i][j] -= f * a[c][j];
                r[i][j] -= f * r[c][j];
            }
        };
    }
    return r;
}

// 0xAARRGGBB as red, green, blue, alpha from 0 to 1
pub fn color(c: u32) V4 {
    const v: V4 = .{ @floatFromInt(c >> 16 & 0xFF), @floatFromInt(c >> 8 & 0xFF), @floatFromInt(c & 0xFF), @floatFromInt(c >> 24) };
    return v * @as(V4, @splat(1.0 / 255.0));
}

pub fn asFloat(v: u32) f32 {
    return @bitCast(v);
}
