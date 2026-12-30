// DIRECT3D 7: IDirect3D7 (a face of the DirectDraw object),
// devices, and vertex buffers. The libs/d3d device keeps the states
// and draws in memory when the scene ends or a surface is needed;
// textures are read again after their surfaces change.
const std = @import("std");
const core = @import("../ddraw.zig");
const draw = @import("draw.zig");
const surface = @import("surface.zig");
const pixels = @import("pixels.zig");
const cores = @import("cores.zig");
const sys = @import("zdos").system;
const dev = @import("../d3d/device.zig");
const api = core.d;
const t = dev.t;
const tx = dev.tx;
const Card = dev.Backend(sys.gpu);
const RS = t.RS;
const TSS = t.TSS;
const cc = core.cc;
const a = core.a;
const HRESULT = core.HRESULT;
const DWORD = core.DWORD;
const BOOL = core.BOOL;
const RECT = core.RECT;
const GUID = core.GUID;
const P = core.P;
const guid = core.guid;
const DDraw = draw.DDraw;
const Surface = surface.Surface;

const OK = core.DD_OK;
const INVALID = core.DDERR_INVALIDPARAMS;
const NOMEM = core.DDERR_OUTOFMEMORY;
const D3DERR_INVALID_DEVICE = core.dd(705);
const D3DERR_SCENE_IN_SCENE = core.dd(760);
const D3DERR_SCENE_NOT_IN_SCENE = core.dd(761);
const D3DERR_INVALIDVERTEXFORMAT = core.dd(2048);
const D3DERR_VERTEXBUFFEROPTIMIZED = core.dd(2060);
const D3DERR_ZBUFFER_NOTPRESENT = core.dd(2070);
const D3DERR_STENCILBUFFER_NOTPRESENT = core.dd(2071);
const D3DERR_INVALIDPRIMITIVETYPE = core.dd(736);
const D3DERR_INVALIDSTATEBLOCK = core.dd(2100);
const D3DERR_INBEGINSTATEBLOCK = core.dd(2101);
const D3DERR_NOTINBEGINSTATEBLOCK = core.dd(2102);

pub const IID_IDirect3D7 = guid(0xF5049E77, 0x4861, 0x11D2, .{ 0xA4, 0x07, 0x00, 0xA0, 0xC9, 0x06, 0x29, 0xA8 });
const IID_IDirect3DDevice7 = guid(0xF5049E79, 0x4861, 0x11D2, .{ 0xA4, 0x07, 0x00, 0xA0, 0xC9, 0x06, 0x29, 0xA8 });
const IID_IDirect3DVertexBuffer7 = guid(0xF5049E7D, 0x4861, 0x11D2, .{ 0xA4, 0x07, 0x00, 0xA0, 0xC9, 0x06, 0x29, 0xA8 });
pub const IID_RGB = guid(0xA4665C60, 0x2673, 0x11CF, .{ 0xA3, 0x1A, 0x00, 0xAA, 0x00, 0xB9, 0x33, 0x56 });
pub const IID_HAL = guid(0x84E63DE0, 0x46AA, 0x11CF, .{ 0x81, 0x6F, 0x00, 0x00, 0xC0, 0x20, 0x15, 0x6E });
pub const IID_TnL = guid(0xF5049E78, 0x4861, 0x11D2, .{ 0xA4, 0x07, 0x00, 0xA0, 0xC9, 0x06, 0x29, 0xA8 });
const IID_MMX = guid(0x881949A1, 0xD6F3, 0x11D0, .{ 0x89, 0xAB, 0x00, 0xA0, 0xC9, 0x05, 0x41, 0x29 });
const IID_Ref = guid(0x50936643, 0x13E9, 0x11D1, .{ 0x89, 0xAA, 0x00, 0xA0, 0xC9, 0x05, 0x41, 0x29 });

// CAPABILITIES

pub const PRIMCAPS = extern struct {
    dwSize: DWORD = @sizeOf(PRIMCAPS),
    dwMiscCaps: DWORD = 0x70, // culling: none, either side
    // dither, depth test, subpixels, fog (vertex, table, range, w,
    // and z), level bias, depth bias
    dwRasterCaps: DWORD = 0x1 | 0x10 | 0x20 | 0x80 | 0x100 | 0x2000 | 0x4000 | 0x10000 | 0x100000 | 0x200000,
    dwZCmpCaps: DWORD = 0xFF,
    dwSrcBlendCaps: DWORD = 0x1FFF,
    dwDestBlendCaps: DWORD = 0x1FFF,
    dwAlphaCmpCaps: DWORD = 0xFF,
    dwShadeCaps: DWORD = 0x2 | 0x8 | 0x80 | 0x200 | 0x1000 | 0x4000 | 0x40000 | 0x80000,
    // perspective, alpha, color key, border, palette alpha,
    // projected, cube maps, color key blending
    dwTextureCaps: DWORD = 0x1 | 0x4 | 0x8 | 0x10 | 0x80 | 0x400 | 0x800 | 0x1000,
    dwTextureFilterCaps: DWORD = 0x3F | 0x300 | 0x30000 | 0x3000000,
    dwTextureBlendCaps: DWORD = 0xFF,
    dwTextureAddressCaps: DWORD = 0x1F,
    dwStippleWidth: DWORD = 0,
    dwStippleHeight: DWORD = 0,
};

pub const DEVICEDESC7 = extern struct {
    dwDevCaps: DWORD,
    dpcLineCaps: PRIMCAPS = .{},
    dpcTriCaps: PRIMCAPS = .{},
    dwDeviceRenderBitDepth: DWORD = 0x400 | 0x200 | 0x100, // 16, 24, 32
    dwDeviceZBufferBitDepth: DWORD = 0x400 | 0x200 | 0x100,
    dwMinTextureWidth: DWORD = 1,
    dwMinTextureHeight: DWORD = 1,
    dwMaxTextureWidth: DWORD = 4096,
    dwMaxTextureHeight: DWORD = 4096,
    dwMaxTextureRepeat: DWORD = 8192,
    dwMaxTextureAspectRatio: DWORD = 4096,
    dwMaxAnisotropy: DWORD = 1,
    dvGuardBandLeft: f32 = -32000,
    dvGuardBandTop: f32 = -32000,
    dvGuardBandRight: f32 = 32000,
    dvGuardBandBottom: f32 = 32000,
    dvExtentsAdjust: f32 = 0,
    dwStencilCaps: DWORD = 0xFF,
    dwFVFCaps: DWORD = 8,
    dwTextureOpCaps: DWORD = 0xFFFFFF,
    wMaxTextureBlendStages: u16 = 8,
    wMaxSimultaneousTextures: u16 = 8,
    dwMaxActiveLights: DWORD = dev.max_lights,
    dvMaxVertexW: f32 = 1e10,
    deviceGUID: GUID,
    wMaxUserClipPlanes: u16 = dev.max_planes,
    wMaxVertexBlendMatrices: u16 = 4,
    // texture coordinate generation, material sources, fog,
    // directional and point lights, local viewer
    dwVertexProcessingCaps: DWORD = 0x3F,
    reserved: [4]DWORD = @splat(0),
};

const Kind = enum { rgb, hal, tnl };

fn descOf(k: Kind) DEVICEDESC7 {
    // float vertices, textures in any memory, drawing at once; HAL
    // adds hardware rasterization, T&L hardware transform and light:
    const base: DWORD = 0x1 | 0x10 | 0x20 | 0x40 | 0x80 | 0x100 | 0x200 | 0x400 | 0x800 | 0x2000 | 0x8000;
    return switch (k) {
        .rgb => .{ .dwDevCaps = base, .deviceGUID = IID_RGB },
        .hal => .{ .dwDevCaps = base | 0x80000, .deviceGUID = IID_HAL },
        .tnl => .{ .dwDevCaps = base | 0x80000 | 0x10000, .deviceGUID = IID_TnL },
    };
}

fn kindOf(g: ?*const GUID) ?Kind {
    if (core.eq(g, IID_TnL)) return .tnl;
    if (core.eq(g, IID_HAL)) return .hal;
    if (core.eq(g, IID_RGB) or core.eq(g, IID_MMX) or core.eq(g, IID_Ref)) return .rgb;
    return null;
}

const PfCallback = *const fn (*api.DDPIXELFORMAT, P) callconv(cc) HRESULT;

const texture_formats = [_]pixels.Format{
    .{ .bpp = 16, .r = 0xF800, .g = 0x07E0, .b = 0x001F },
    .{ .bpp = 16, .r = 0x7C00, .g = 0x03E0, .b = 0x001F },
    .{ .bpp = 16, .r = 0x7C00, .g = 0x03E0, .b = 0x001F, .alpha = 0x8000 },
    .{ .bpp = 16, .r = 0x0F00, .g = 0x00F0, .b = 0x000F, .alpha = 0xF000 },
    .{ .bpp = 32, .r = 0xFF0000, .g = 0xFF00, .b = 0xFF },
    .{ .bpp = 32, .r = 0xFF0000, .g = 0xFF00, .b = 0xFF, .alpha = 0xFF000000 },
    .{ .bpp = 24, .r = 0xFF0000, .g = 0xFF00, .b = 0xFF },
    .{ .bpp = 8 },
    .{ .bpp = 8, .kind = .luminance, .r = 0xFF, .g = 0xFF, .b = 0xFF },
    .{ .bpp = 16, .kind = .luminance, .r = 0xFF, .g = 0xFF, .b = 0xFF, .alpha = 0xFF00 },
    .{ .bpp = 8, .kind = .alpha, .alpha = 0xFF },
    .{ .bpp = 16, .kind = .bump, .r = 0x00FF, .g = 0xFF00 },
    .{ .bpp = 16, .kind = .bump, .r = 0x001F, .g = 0x03E0, .b = 0xFC00 },
    .{ .bpp = 32, .kind = .bump, .r = 0xFF, .g = 0xFF00, .b = 0xFF0000 },
    .{ .bpp = 4, .kind = .dxt, .dxt = 1, .alpha = 1 },
    .{ .bpp = 8, .kind = .dxt, .dxt = 2, .alpha = 1 },
    .{ .bpp = 8, .kind = .dxt, .dxt = 3, .alpha = 1 },
    .{ .bpp = 8, .kind = .dxt, .dxt = 4, .alpha = 1 },
    .{ .bpp = 8, .kind = .dxt, .dxt = 5, .alpha = 1 },
};

const depth_formats = [_]pixels.Format{
    .{ .bpp = 16, .zbuffer = true, .z_mask = 0xFFFF },
    .{ .bpp = 32, .zbuffer = true, .z_mask = 0xFFFFFF },
    .{ .bpp = 32, .zbuffer = true, .z_mask = 0xFFFFFF, .stencil = true },
    .{ .bpp = 32, .zbuffer = true, .z_mask = 0xFFFFFFFF },
};

fn enumFormats(list: []const pixels.Format, cb: ?PfCallback, ctx: P) HRESULT {
    const f = cb orelse return INVALID;
    for (list) |x| {
        var pf = pixels.toPf(x);
        if (f(&pf, ctx) == 0) break;
    }
    return OK;
}

// IDIRECT3D7

const D3D = core.Face(DDraw);

const Direct3D = struct {
    pub fn QueryInterface(f: *D3D, iid: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
        return draw.queryInterface(f.obj, iid, out);
    }
    pub fn AddRef(f: *D3D) callconv(cc) u32 {
        f.obj.refs += 1;
        return f.obj.refs;
    }
    pub fn Release(f: *D3D) callconv(cc) u32 {
        return draw.release(f.obj);
    }
    const EnumCb = *const fn ([*:0]const u8, [*:0]const u8, *DEVICEDESC7, P) callconv(cc) HRESULT;
    pub fn EnumDevices(_: *D3D, cb: ?EnumCb, ctx: P) callconv(cc) HRESULT {
        const f = cb orelse return INVALID;
        inline for (.{
            .{ Kind.rgb, "ZDOS software renderer", "RGB Emulation" },
            .{ Kind.hal, "ZDOS Direct3D renderer", "Direct3D HAL" },
            .{ Kind.tnl, "ZDOS Direct3D renderer with transform and light", "Direct3D T&L HAL" },
        }) |x| {
            var desc = descOf(x[0]);
            if (f(x[1], x[2], &desc, ctx) == 0) return OK;
        }
        return OK;
    }
    pub fn CreateDevice(f: *D3D, clsid: ?*const GUID, target: P, out: ?*P) callconv(cc) HRESULT {
        const o = out orelse return INVALID;
        o.* = null;
        const k = kindOf(clsid) orelse return INVALID;
        const s = core.objOf(Surface, target) orelse return INVALID;
        const x = Device.create(f.obj, k, s) catch |e| return switch (e) {
            error.OutOfMemory => NOMEM,
            error.Format => core.DDERR_INVALIDPIXELFORMAT,
            error.Caps => core.DDERR_INVALIDCAPS,
        };
        o.* = &x.face;
        return OK;
    }
    pub fn CreateVertexBuffer(f: *D3D, desc: ?*const VBDESC, out: ?*P, _: DWORD) callconv(cc) HRESULT {
        const o = out orelse return INVALID;
        o.* = null;
        const q = desc orelse return INVALID;
        const size = dev.strideOf(q.dwFVF);
        if (size == 0 or q.dwNumVertices == 0 or q.dwNumVertices > 65535) return INVALID;
        const b = a.create(Buffer) catch return NOMEM;
        const mem = a.alignedAlloc(u8, 16, size * q.dwNumVertices) catch {
            a.destroy(b);
            return NOMEM;
        };
        @memset(mem, 0);
        b.* = .{ .face = .{ .vtbl = &vt_buffer, .obj = b }, .dd = f.obj, .mem = mem, .desc = q.*, .size = size };
        f.obj.refs += 1;
        o.* = &b.face;
        return OK;
    }
    pub fn EnumZBufferFormats(_: *D3D, _: ?*const GUID, cb: ?PfCallback, ctx: P) callconv(cc) HRESULT {
        return enumFormats(&depth_formats, cb, ctx);
    }
    pub fn EvictManagedTextures(_: *D3D) callconv(cc) HRESULT {
        return OK;
    }
};

pub const vt_d3d = core.vtable(&.{ "QueryInterface", "AddRef", "Release", "EnumDevices", "CreateDevice", "CreateVertexBuffer", "EnumZBufferFormats", "EvictManagedTextures" }, .{Direct3D});

// VERTEX BUFFERS

const VBDESC = extern struct { dwSize: DWORD, dwCaps: DWORD, dwFVF: DWORD, dwNumVertices: DWORD };

const Buffer = struct {
    face: core.Face(Buffer),
    refs: u32 = 1,
    dd: *DDraw,
    mem: []align(16) u8,
    desc: VBDESC,
    size: usize, // vertex size

    pub const vtbls = [1]*const anyopaque{&vt_buffer};
    const Self = core.Face(Buffer);

    fn input(b: *const Buffer, from: usize) dev.Input {
        return dev.layout(b.desc.dwFVF, b.mem.ptr + from * b.size, b.size).input;
    }
};

const BufferCalls = struct {
    const Self = Buffer.Self;
    pub fn QueryInterface(f: *Self, iid: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
        const o = out orelse return core.E_POINTER;
        o.* = null;
        if (!core.eq(iid, core.IID_IUnknown) and !core.eq(iid, IID_IDirect3DVertexBuffer7)) return core.E_NOINTERFACE;
        f.obj.refs += 1;
        o.* = f;
        return OK;
    }
    pub fn AddRef(f: *Self) callconv(cc) u32 {
        f.obj.refs += 1;
        return f.obj.refs;
    }
    pub fn Release(f: *Self) callconv(cc) u32 {
        const b = f.obj;
        b.refs -= 1;
        if (b.refs > 0) return b.refs;
        const dd = b.dd;
        a.free(b.mem);
        a.destroy(b);
        _ = draw.release(dd);
        return 0;
    }
    pub fn Lock(f: *Self, _: DWORD, out: ?*P, size: ?*DWORD) callconv(cc) HRESULT {
        const o = out orelse return INVALID;
        if (f.obj.desc.dwCaps & 0x80000000 != 0) return D3DERR_VERTEXBUFFEROPTIMIZED; // D3DVBCAPS_OPTIMIZED
        o.* = f.obj.mem.ptr;
        if (size) |s| s.* = @intCast(f.obj.mem.len);
        return OK;
    }
    pub fn Unlock(_: *Self) callconv(cc) HRESULT {
        return OK;
    }
    pub fn ProcessVertices(f: *Self, op: DWORD, at: DWORD, count: DWORD, src: P, from: DWORD, device: P, _: DWORD) callconv(cc) HRESULT {
        const q = core.objOf(Buffer, src) orelse return INVALID;
        if (@as(u64, from) + count > q.desc.dwNumVertices) return INVALID;
        const in = q.input(from);
        return process(f.obj, op, at, count, &in, device);
    }
    pub fn ProcessVerticesStrided(f: *Self, op: DWORD, at: DWORD, count: DWORD, data: ?*const STRIDED, fvf: DWORD, device: P, _: DWORD) callconv(cc) HRESULT {
        const in = strided(fvf, data orelse return INVALID);
        return process(f.obj, op, at, count, &in, device);
    }
    pub fn GetVertexBufferDesc(f: *Self, out: ?*VBDESC) callconv(cc) HRESULT {
        (out orelse return INVALID).* = f.obj.desc;
        return OK;
    }
    pub fn Optimize(f: *Self, _: P, _: DWORD) callconv(cc) HRESULT {
        f.obj.desc.dwCaps |= 0x80000000; // D3DVBCAPS_OPTIMIZED
        return OK;
    }
};

const vt_buffer = core.vtable(&.{ "QueryInterface", "AddRef", "Release", "Lock", "Unlock", "ProcessVertices", "GetVertexBufferDesc", "Optimize", "ProcessVerticesStrided" }, .{BufferCalls});

// Transforms (and lights) vertices into a buffer of screen vertices
fn process(b: *Buffer, op: DWORD, at: DWORD, count: DWORD, in: *const dev.Input, device: P) HRESULT {
    const x = core.objOf(Device, device) orelse return INVALID;
    if (op & 1 == 0) return INVALID; // D3DVOP_TRANSFORM
    if (@as(u64, at) + count > b.desc.dwNumVertices) return INVALID;
    const out = b.input(at);
    if (!out.rhw) return INVALID;
    x.bind();
    for (0..count) |i| {
        const v = x.d.process(in, i, op & 0x400 != 0) catch return NOMEM; // D3DVOP_LIGHT
        write(out.position, i, &.{ v.x, v.y, v.z, v.rhw });
        if (out.diffuse.at) |_| put(out.diffuse, i, colorOf(v.v[0]));
        if (out.specular.at) |_| put(out.specular, i, colorOf(v.v[1]));
        for (0..@min(out.coord_count, in.coord_count)) |k| write(out.coords[k], i, @as([4]f32, v.v[2 + k])[0..out.coord_size[k]]);
    }
    return OK;
}

fn write(q: dev.Data, i: usize, v: []const f32) void {
    const p: [*]align(1) f32 = @ptrCast(@constCast(q.at.? + i * q.stride));
    for (v, 0..) |x, k| p[k] = x;
}

fn put(q: dev.Data, i: usize, v: u32) void {
    std.mem.writeInt(u32, @constCast(q.at.? + i * q.stride)[0..4], v, .little);
}

fn colorOf(c: t.V4) u32 {
    var v: u32 = 0;
    for ([4]usize{ 3, 0, 1, 2 }) |i| v = v << 8 | @as(u32, @intFromFloat(std.math.clamp(c[i], 0, 1) * 255 + 0.5));
    return v;
}

// D3DDRAWPRIMITIVESTRIDEDDATA: a pointer and stride per component
const PTRSTRIDE = extern struct { p: ?[*]const u8, stride: DWORD };
const STRIDED = extern struct { position: PTRSTRIDE, normal: PTRSTRIDE, diffuse: PTRSTRIDE, specular: PTRSTRIDE, coords: [8]PTRSTRIDE };

fn strided(fvf: DWORD, s: *const STRIDED) dev.Input {
    var in = dev.layout(fvf, null, 0).input;
    const of = struct {
        fn of(x: PTRSTRIDE) dev.Data {
            return .{ .at = x.p, .stride = x.stride };
        }
    }.of;
    in.position = of(s.position);
    if (in.weight_count > 0) in.weights = .{ .at = if (s.position.p) |p| p + 12 else null, .stride = s.position.stride };
    if (fvf & t.FVF.normal != 0) in.normal = of(s.normal);
    if (fvf & t.FVF.diffuse != 0) in.diffuse = of(s.diffuse);
    if (fvf & t.FVF.specular != 0) in.specular = of(s.specular);
    for (0..in.coord_count) |i| {
        in.coords[i] = of(s.coords[i]);
        // a null pointer ends the texture coordinates:
        if (s.coords[i].p == null) {
            in.coord_count = @intCast(i);
            break;
        }
    }
    return in;
}

// DEVICES

const CLIPSTATUS = extern struct { dwFlags: DWORD = 0, dwStatus: DWORD = 0, minx: f32 = 0, maxx: f32 = 0, miny: f32 = 0, maxy: f32 = 0, minz: f32 = 0, maxz: f32 = 0 };

// One setting; a state block is a list of them
const Set = union(enum) {
    render: struct { i: u32, v: u32 },
    stage: struct { s: u8, i: u8, v: u32 },
    texture: struct { s: u8, v: ?*Surface },
    transform: struct { i: u32, m: t.Matrix },
    viewport: dev.Viewport,
    material: dev.Material,
    light: struct { i: u32, l: dev.Light },
    enable: struct { i: u32, on: bool },
    plane: struct { i: u32, p: [4]f32 },
};

const Block = std.ArrayListUnmanaged(Set);

var devices: ?*Device = null;

// Draws what any device still has queued
pub fn finishAll() void {
    var it = devices;
    while (it) |x| : (it = x.link) x.finish();
}

// Starts it; the pictures may stay on the GPU
fn submitAll() void {
    var it = devices;
    while (it) |x| : (it = x.link) x.d.submit();
}

// The CPU is about to use a depth buffer
pub fn finishDepth(s: *const Surface) void {
    var it = devices;
    while (it) |x| : (it = x.link) if (x.depth == s and x.d.r.gpu != null) {
        x.finish();
        x.d.r.sync(true);
    };
}

// A depth fill as a clear on the GPU; false: not one
pub fn fillDepth(s: *Surface, r: RECT, value: u32) bool {
    var it = devices;
    while (it) |x| : (it = x.link) if (x.depth == s and x.d.r.gpu != null) {
        x.bind();
        const top = s.f.z_mask;
        const v = x.d.viewport;
        defer x.d.viewport = v;
        x.d.viewport.x = 0;
        x.d.viewport.y = 0;
        x.d.viewport.w = @intCast(s.w);
        x.d.viewport.h = @intCast(s.h);
        const z = @as(f32, @floatFromInt(value & top)) / @as(f32, @floatFromInt(top));
        x.d.clear(&.{.{ .x0 = r.left, .y0 = r.top, .x1 = r.right, .y1 = r.bottom }}, t.CLEAR.zbuffer | t.CLEAR.stencil, 0, z, value >> 24);
        return x.d.r.gpu != null;
    };
    return false;
}

const pixel_states = [_]u16{ 7, 8, 9, 10, 14, 15, 16, 19, 20, 23, 24, 25, 26, 27, 34, 35, 36, 37, 38, 41, 47, 48, 52, 53, 54, 55, 56, 57, 58, 59, 60, 128, 129, 130, 131, 132, 133, 134, 135 };
const vertex_states = [_]u16{ 9, 22, 28, 29, 34, 35, 36, 37, 38, 48, 136, 137, 138, 139, 140, 141, 142, 143, 145, 146, 147, 148, 151, 152 };
const pixel_stage = [_]u8{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24 };
const vertex_stage = [_]u8{ 11, 24 };
const transforms = [_]u32{ 1, 2, 3, 4, 5, 6, 16, 17, 18, 19, 20, 21, 22, 23 };

pub const Device = struct {
    face: core.Face(Device),
    refs: u32 = 1,
    dd: *DDraw,
    kind: Kind,
    target: *Surface,
    depth: ?*Surface = null, // attached to the target, as last bound
    d: dev.Device,
    textures: [8]?*Surface = @splat(null),
    scene: bool = false,
    clip: CLIPSTATUS = .{},
    card: ?struct { client: sys.GpuClient, back: Card } = null,
    recording: ?Block = null,
    blocks: std.ArrayListUnmanaged(?Block) = .empty,
    link: ?*Device = null,

    pub const vtbls = [1]*const anyopaque{&vt_device};
    const Self = core.Face(Device);

    fn colorFormat(s: *const Surface) ?dev.raster.ColorFormat {
        const f = s.f;
        if (f.zbuffer or f.kind != .rgb) return null;
        if (f.bpp == 32 and f.r == 0xFF0000) return if (f.alpha != 0) .a8r8g8b8 else .x8r8g8b8;
        if (f.bpp == 24 and f.r == 0xFF0000) return .r8g8b8;
        if (f.bpp == 16) return switch (f.r) {
            0xF800 => .r5g6b5,
            0x7C00 => if (f.alpha != 0) .a1r5g5b5 else .x1r5g5b5,
            0x0F00 => .a4r4g4b4,
            else => null,
        };
        return null;
    }

    fn create(dd: *DDraw, k: Kind, s: *Surface) error{ OutOfMemory, Format, Caps }!*Device {
        if (colorFormat(s) == null) return error.Format;
        if (s.caps & surface.DDSCAPS_3DDEVICE == 0) return error.Caps;
        const x = try a.create(Device);
        x.* = .{ .face = .{ .vtbl = &vt_device, .obj = x }, .dd = dd, .kind = k, .target = s, .d = .init(a) };
        x.d.r.run = cores.run;
        if (k != .rgb) if (sys.openGpu()) |c| {
            x.card = .{ .client = c, .back = .init(a, c.table, c.id) };
            x.d.r.gpu = x.card.?.back.hook();
        };
        x.d.viewport = .{ .w = @intCast(s.w), .h = @intCast(s.h) };
        _ = surface.addRef(s);
        dd.refs += 1;
        x.bind();
        x.d.rs[RS.ZENABLE] = @intFromBool(x.depth != null);
        x.link = devices;
        devices = x;
        return x;
    }

    fn destroy(x: *Device) void {
        x.finish();
        var p = &devices;
        while (p.*) |q| : (p = &q.link) if (q == x) {
            p.* = x.link;
            break;
        };
        if (x.recording) |*b| freeBlock(b);
        for (x.blocks.items) |*b| if (b.*) |*q| freeBlock(q);
        x.blocks.deinit(a);
        for (&x.textures) |*s| if (s.*) |q| {
            _ = surface.release(q);
        };
        x.d.deinit();
        if (x.card) |*c| {
            c.back.deinit();
            sys.closeGpu(c.client);
        }
        _ = surface.release(x.target);
        const dd = x.dd;
        a.destroy(x);
        _ = draw.release(dd);
    }

    pub fn finish(x: *Device) void {
        if (!x.d.r.pending()) return;
        x.d.flush();
        surface.changed(x.target, null);
        if (x.d.r.gpu == null) if (x.depth) |z| {
            z.unique +%= 1;
        };
    }

    fn depthOf(s: *const Surface) ?*Surface {
        for (s.attached) |q| if (q) |z| if (z.f.zbuffer) return z;
        return null;
    }

    // Binds the current target and depth memory (a flip swaps it)
    fn bind(x: *Device) void {
        const s = x.target;
        const z = depthOf(s);
        const target: dev.raster.Target = .{ .mem = s.mem, .pitch = s.pitch, .w = s.w, .h = s.h, .f = colorFormat(s) orelse .x8r8g8b8 };
        const depth: ?dev.raster.Depth = if (z) |q| .{ .mem = q.mem, .pitch = q.pitch, .w = q.w, .h = q.h, .f = if (q.f.bpp == 16) .d16 else if (q.f.stencil) .d24s8 else if (q.f.z_mask == 0xFFFFFF) .d24x8 else .d32, .stamp = if (x.d.r.gpu != null) q.unique else 0 } else null;
        if (std.meta.eql(x.d.target, @as(?dev.raster.Target, target)) and std.meta.eql(x.d.depth, depth)) return;
        x.finish();
        x.d.setTarget(target, depth);
        x.depth = z;
    }

    // TEXTURES: read again when the surface, its levels, palette, or
    // color key change

    fn stamp(s: *const Surface) u64 {
        var h: u64 = if (s.keys.src) |k| @as(u64, k.low) << 32 ^ k.high ^ 1 else 0;
        for (0..6) |i| {
            const f = if (s.caps2 & surface.DDSCAPS2_CUBEMAP == 0) (if (i == 0) s else break) else surface.faceOf(@constCast(s), i) orelse continue;
            var l: ?*const Surface = f;
            while (l) |q| : (l = surface.smaller(q)) h = (h ^ q.unique ^ @intFromPtr(q.mem)) *% 0x100000001B3 +% i +% 1;
        }
        return h | 1;
    }

    fn textureOf(x: *Device, s: *Surface) ?*const tx.Texture {
        if (s == x.target or s.part_of == x.target) x.finish();
        const now = stamp(s);
        if (s.texture_of == now) return s.texture;
        submitAll(); // queued drawing uses the old one
        if (s.texture == null) {
            s.texture = a.create(tx.Texture) catch return null;
            s.texture.?.* = .{};
        }
        const e = s.texture.?;
        readTexture(e, s) catch {
            e.deinit(a);
            e.* = .{};
            return null;
        };
        s.texture_of = stamp(s);
        return e;
    }

    fn readTexture(e: *tx.Texture, s: *Surface) !void {
        const cube = s.caps2 & surface.DDSCAPS2_CUBEMAP != 0;
        e.deinit(a);
        e.* = .{ .cube = cube, .keyed = s.keys.src != null, .alpha = s.f.alpha != 0 };
        var lut: [256]u32 = undefined;
        if (s.f.paletted()) {
            for (&lut, s.lut()) |*q, v| q.* = v | 0xFF000000;
            if (s.palette) |p| if (p.alpha) {
                for (&lut, &p.alphas) |*q, v| q.* = q.* & 0xFFFFFF | @as(u32, v) << 24;
                e.alpha = true;
            };
        }
        const f = s.f;
        const format: tx.Format = switch (f.kind) {
            .dxt => .{ .dxt = f.dxt },
            .bump => .{ .bump = .{ .bytes = @intCast(f.bytes()), .du = f.r, .dv = f.g, .light = f.b } },
            else => if (f.paletted()) .{ .palette8 = &lut } else .{ .rgb = .{ .bytes = @intCast(f.bytes()), .r = f.r, .g = f.g, .b = f.b, .a = f.alpha } },
        };
        const key: ?tx.Key = if (s.keys.src) |k| .{ .low = k.low, .high = k.high } else null;
        var levels: u32 = 0;
        for (0..if (cube) 6 else 1) |i| {
            // a missing cube face repeats the first one:
            var l: ?*Surface = if (cube) surface.faceOf(s, i) orelse s else s;
            var n: u32 = 0;
            while (l) |q| : (l = surface.smaller(q)) {
                if (n == tx.max_levels or (i > 0 and n == levels)) break;
                const texels = try a.alloc(u32, @intCast(q.w * q.h));
                e.faces[i][n] = .{ .w = q.w, .h = q.h, .texels = texels };
                tx.convert(texels, q.w, q.h, q.mem, q.pitch, format, key);
                n += 1;
            }
            if (i == 0) levels = n;
        }
        e.levels = levels;
    }

    // STATES: applied at once or kept in the block being recorded

    fn set(x: *Device, s: Set) HRESULT {
        if (x.recording) |*b| {
            b.append(a, s) catch return NOMEM;
            hold(s, true);
            return OK;
        }
        return x.apply(s);
    }

    fn hold(s: Set, on: bool) void {
        if (s == .texture) if (s.texture.v) |q| {
            _ = if (on) surface.addRef(q) else surface.release(q);
        };
    }

    fn freeBlock(b: *Block) void {
        for (b.items) |s| hold(s, false);
        b.deinit(a);
    }

    fn matrix(x: *Device, i: u32) ?*t.Matrix {
        return switch (i) {
            1 => &x.d.world[0],
            2 => &x.d.view,
            3 => &x.d.projection,
            4...6 => &x.d.world[i - 3],
            16...23 => &x.d.texture_matrix[i - 16],
            else => null,
        };
    }

    fn lightAt(x: *Device, i: u32) ?*@TypeOf(x.d.lights.items[0]) {
        if (i > 0xFFFF) return null;
        while (x.d.lights.items.len <= i) x.d.lights.append(a, .{ .light = .{}, .on = false }) catch return null;
        return &x.d.lights.items[i];
    }

    fn apply(x: *Device, s: Set) HRESULT {
        switch (s) {
            .render => |q| {
                if (q.i >= RS.count) return OK;
                if (x.d.rs[q.i] == q.v) return OK;
                x.d.rs[q.i] = q.v;
            },
            .stage => |q| {
                if (q.i >= TSS.count) return OK;
                const g = &x.d.tss[q.s];
                if (q.i == TSS.ADDRESS) {
                    g[TSS.ADDRESSU] = q.v;
                    g[TSS.ADDRESSV] = q.v;
                } else if (g[q.i] == q.v) return OK;
                g[q.i] = q.v;
            },
            .texture => |q| {
                if (q.v) |n| _ = surface.addRef(n);
                if (x.textures[q.s]) |old| {
                    if (q.v != old) x.d.submit();
                    _ = surface.release(old);
                }
                x.textures[q.s] = q.v;
            },
            .transform => |q| (x.matrix(q.i) orelse return INVALID).* = q.m,
            .viewport => |q| x.d.viewport = q,
            .material => |q| x.d.material = q,
            .light => |q| (x.lightAt(q.i) orelse return NOMEM).light = q.l,
            .enable => |q| (x.lightAt(q.i) orelse return NOMEM).on = q.on,
            .plane => |q| x.d.planes[q.i] = q.p,
        }
        x.d.changed();
        return OK;
    }

    // The same setting with its current value
    fn current(x: *Device, s: Set) Set {
        return switch (s) {
            .render => |q| .{ .render = .{ .i = q.i, .v = if (q.i < RS.count) x.d.rs[q.i] else q.v } },
            .stage => |q| .{ .stage = .{ .s = q.s, .i = q.i, .v = x.d.tss[q.s][q.i] } },
            .texture => |q| .{ .texture = .{ .s = q.s, .v = x.textures[q.s] } },
            .transform => |q| .{ .transform = .{ .i = q.i, .m = (x.matrix(q.i) orelse return s).* } },
            .viewport => .{ .viewport = x.d.viewport },
            .material => .{ .material = x.d.material },
            .light => |q| .{ .light = .{ .i = q.i, .l = (x.lightAt(q.i) orelse return s).light } },
            .enable => |q| .{ .enable = .{ .i = q.i, .on = (x.lightAt(q.i) orelse return s).on } },
            .plane => |q| .{ .plane = .{ .i = q.i, .p = x.d.planes[q.i] } },
        };
    }

    fn block(x: *Device, h: DWORD) ?*?Block {
        if (h == 0 or h > x.blocks.items.len or x.blocks.items[h - 1] == null) return null;
        return &x.blocks.items[h - 1];
    }

    fn keepBlock(x: *Device, b: Block) ?DWORD {
        for (x.blocks.items, 1..) |*q, i| if (q.* == null) {
            q.* = b;
            return @intCast(i);
        };
        x.blocks.append(a, b) catch return null;
        return @intCast(x.blocks.items.len);
    }

    // DRAWING

    fn primitive(x: *Device, kind: DWORD, in: *const dev.Input, count: DWORD, indices: ?[*]align(1) const u16, n: DWORD) HRESULT {
        if (kind < 1 or kind > 6) return D3DERR_INVALIDPRIMITIVETYPE;
        if (!x.scene) return D3DERR_SCENE_NOT_IN_SCENE;
        if (in.position.at == null) return INVALID;
        if (count == 0) return OK;
        x.bind();
        for (0..8) |i| {
            if (x.d.tss[i][TSS.COLOROP] == t.TOP.disable) break;
            const e = if (x.textures[i]) |s| x.textureOf(s) else null;
            if (e != x.d.textures[i]) {
                x.d.textures[i] = e;
                x.d.changed();
            }
        }
        x.d.draw(kind, in, 0, count, if (indices) |p| p[0..n] else null) catch return NOMEM;
        return OK;
    }
};

const Calls = struct {
    const Self = Device.Self;

    pub fn QueryInterface(f: *Self, iid: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
        const o = out orelse return core.E_POINTER;
        o.* = null;
        if (!core.eq(iid, core.IID_IUnknown) and !core.eq(iid, IID_IDirect3DDevice7)) return core.E_NOINTERFACE;
        f.obj.refs += 1;
        o.* = f;
        return OK;
    }
    pub fn AddRef(f: *Self) callconv(cc) u32 {
        f.obj.refs += 1;
        return f.obj.refs;
    }
    pub fn Release(f: *Self) callconv(cc) u32 {
        f.obj.refs -= 1;
        if (f.obj.refs > 0) return f.obj.refs;
        f.obj.destroy();
        return 0;
    }
    pub fn GetCaps(f: *Self, out: ?*DEVICEDESC7) callconv(cc) HRESULT {
        (out orelse return INVALID).* = descOf(f.obj.kind);
        return OK;
    }
    pub fn EnumTextureFormats(_: *Self, cb: ?PfCallback, ctx: P) callconv(cc) HRESULT {
        return enumFormats(&texture_formats, cb, ctx);
    }
    pub fn BeginScene(f: *Self) callconv(cc) HRESULT {
        if (f.obj.scene) return D3DERR_SCENE_IN_SCENE;
        f.obj.scene = true;
        return OK;
    }
    pub fn EndScene(f: *Self) callconv(cc) HRESULT {
        if (!f.obj.scene) return D3DERR_SCENE_NOT_IN_SCENE;
        f.obj.scene = false;
        const shown = f.obj.target.caps & surface.DDSCAPS_PRIMARYSURFACE != 0;
        if (shown or f.obj.d.r.gpu == null) f.obj.finish() else f.obj.d.submit();
        return OK;
    }
    pub fn GetDirect3D(f: *Self, out: ?*P) callconv(cc) HRESULT {
        const o = out orelse return INVALID;
        f.obj.dd.refs += 1;
        o.* = &f.obj.dd.d3d_face;
        return OK;
    }
    pub fn SetRenderTarget(f: *Self, target: P, _: DWORD) callconv(cc) HRESULT {
        const x = f.obj;
        const s = core.objOf(Surface, target) orelse return INVALID;
        if (Device.colorFormat(s) == null) return core.DDERR_INVALIDPIXELFORMAT;
        if (s.caps & surface.DDSCAPS_3DDEVICE == 0) return core.DDERR_INVALIDCAPS;
        x.finish();
        _ = surface.addRef(s);
        const old = x.target;
        x.target = s;
        x.bind();
        _ = surface.release(old);
        x.d.viewport = .{ .w = @intCast(s.w), .h = @intCast(s.h), .min_z = x.d.viewport.min_z, .max_z = x.d.viewport.max_z };
        x.d.changed();
        return OK;
    }
    pub fn GetRenderTarget(f: *Self, out: ?*P) callconv(cc) HRESULT {
        const o = out orelse return INVALID;
        _ = surface.addRef(f.obj.target);
        o.* = f.obj.target.face(7);
        return OK;
    }
    pub fn Clear(f: *Self, count: DWORD, rects: ?[*]const RECT, flags: DWORD, color: DWORD, z: f32, stencil: DWORD) callconv(cc) HRESULT {
        const x = f.obj;
        if (flags & 7 == 0 or (count > 0 and rects == null)) return INVALID;
        x.bind();
        if (flags & t.CLEAR.zbuffer != 0 and x.depth == null) return D3DERR_ZBUFFER_NOTPRESENT;
        if (flags & t.CLEAR.stencil != 0 and (x.depth == null or !x.depth.?.f.stencil)) return D3DERR_STENCILBUFFER_NOTPRESENT;
        if (x.d.r.gpu == null) x.finish();
        if (count == 0) {
            x.d.clear(&.{}, flags, color, z, stencil);
        } else for (rects.?[0..count]) |r| x.d.clear(&.{.{ .x0 = r.left, .y0 = r.top, .x1 = r.right, .y1 = r.bottom }}, flags, color, z, stencil);
        if (flags & t.CLEAR.target != 0 and !x.d.r.ahead) surface.changed(x.target, null);
        return OK;
    }
    pub fn SetTransform(f: *Self, i: DWORD, m: ?*const t.Matrix) callconv(cc) HRESULT {
        if (f.obj.matrix(i) == null) return INVALID;
        return f.obj.set(.{ .transform = .{ .i = i, .m = (m orelse return INVALID).* } });
    }
    pub fn GetTransform(f: *Self, i: DWORD, m: ?*t.Matrix) callconv(cc) HRESULT {
        (m orelse return INVALID).* = (f.obj.matrix(i) orelse return INVALID).*;
        return OK;
    }
    pub fn SetViewport(f: *Self, v: ?*const dev.Viewport) callconv(cc) HRESULT {
        const q = (v orelse return INVALID).*;
        const s = f.obj.target;
        if (@as(u64, q.x) + q.w > @as(u64, @intCast(s.w)) or @as(u64, q.y) + q.h > @as(u64, @intCast(s.h))) return INVALID;
        return f.obj.set(.{ .viewport = q });
    }
    pub fn MultiplyTransform(f: *Self, i: DWORD, m: ?*const t.Matrix) callconv(cc) HRESULT {
        const q = f.obj.matrix(i) orelse return INVALID;
        return f.obj.set(.{ .transform = .{ .i = i, .m = t.mul(m orelse return INVALID, q) } });
    }
    pub fn GetViewport(f: *Self, v: ?*dev.Viewport) callconv(cc) HRESULT {
        (v orelse return INVALID).* = f.obj.d.viewport;
        return OK;
    }
    pub fn SetMaterial(f: *Self, m: ?*const dev.Material) callconv(cc) HRESULT {
        return f.obj.set(.{ .material = (m orelse return INVALID).* });
    }
    pub fn GetMaterial(f: *Self, m: ?*dev.Material) callconv(cc) HRESULT {
        (m orelse return INVALID).* = f.obj.d.material;
        return OK;
    }
    pub fn SetLight(f: *Self, i: DWORD, l: ?*const dev.Light) callconv(cc) HRESULT {
        const q = (l orelse return INVALID).*;
        if (q.kind < 1 or q.kind > 3) return INVALID;
        return f.obj.set(.{ .light = .{ .i = i, .l = q } });
    }
    pub fn GetLight(f: *Self, i: DWORD, l: ?*dev.Light) callconv(cc) HRESULT {
        if (i >= f.obj.d.lights.items.len) return INVALID;
        (l orelse return INVALID).* = f.obj.d.lights.items[i].light;
        return OK;
    }
    pub fn SetRenderState(f: *Self, i: DWORD, v: DWORD) callconv(cc) HRESULT {
        return f.obj.set(.{ .render = .{ .i = i, .v = v } });
    }
    pub fn GetRenderState(f: *Self, i: DWORD, v: ?*DWORD) callconv(cc) HRESULT {
        if (i >= RS.count) return INVALID;
        (v orelse return INVALID).* = f.obj.d.rs[i];
        return OK;
    }
    pub fn BeginStateBlock(f: *Self) callconv(cc) HRESULT {
        if (f.obj.recording != null) return D3DERR_INBEGINSTATEBLOCK;
        f.obj.recording = .empty;
        return OK;
    }
    pub fn EndStateBlock(f: *Self, out: ?*DWORD) callconv(cc) HRESULT {
        const x = f.obj;
        const o = out orelse return INVALID;
        const b = x.recording orelse return D3DERR_NOTINBEGINSTATEBLOCK;
        o.* = x.keepBlock(b) orelse return NOMEM;
        x.recording = null;
        return OK;
    }
    pub fn PreLoad(f: *Self, s: P) callconv(cc) HRESULT {
        _ = f.obj.textureOf(core.objOf(Surface, s) orelse return INVALID);
        return OK;
    }
    pub fn DrawPrimitive(f: *Self, kind: DWORD, fvf: DWORD, v: ?[*]const u8, count: DWORD, _: DWORD) callconv(cc) HRESULT {
        const l = dev.layout(fvf, v, 0);
        if (fvf & t.FVF.position_mask == 0) return D3DERR_INVALIDVERTEXFORMAT;
        return f.obj.primitive(kind, &l.input, count, null, 0);
    }
    pub fn DrawIndexedPrimitive(f: *Self, kind: DWORD, fvf: DWORD, v: ?[*]const u8, count: DWORD, x: ?[*]align(1) const u16, n: DWORD, _: DWORD) callconv(cc) HRESULT {
        const l = dev.layout(fvf, v, 0);
        if (fvf & t.FVF.position_mask == 0) return D3DERR_INVALIDVERTEXFORMAT;
        return f.obj.primitive(kind, &l.input, count, x orelse return INVALID, n);
    }
    pub fn SetClipStatus(f: *Self, s: ?*const CLIPSTATUS) callconv(cc) HRESULT {
        f.obj.clip = (s orelse return INVALID).*;
        return OK;
    }
    pub fn GetClipStatus(f: *Self, s: ?*CLIPSTATUS) callconv(cc) HRESULT {
        (s orelse return INVALID).* = f.obj.clip;
        return OK;
    }
    pub fn DrawPrimitiveStrided(f: *Self, kind: DWORD, fvf: DWORD, s: ?*const STRIDED, count: DWORD, _: DWORD) callconv(cc) HRESULT {
        const in = strided(fvf, s orelse return INVALID);
        return f.obj.primitive(kind, &in, count, null, 0);
    }
    pub fn DrawIndexedPrimitiveStrided(f: *Self, kind: DWORD, fvf: DWORD, s: ?*const STRIDED, count: DWORD, x: ?[*]align(1) const u16, n: DWORD, _: DWORD) callconv(cc) HRESULT {
        const in = strided(fvf, s orelse return INVALID);
        return f.obj.primitive(kind, &in, count, x orelse return INVALID, n);
    }
    pub fn DrawPrimitiveVB(f: *Self, kind: DWORD, vb: P, from: DWORD, count: DWORD, _: DWORD) callconv(cc) HRESULT {
        const b = core.objOf(Buffer, vb) orelse return INVALID;
        if (@as(u64, from) + count > b.desc.dwNumVertices) return INVALID;
        const in = b.input(from);
        return f.obj.primitive(kind, &in, count, null, 0);
    }
    pub fn DrawIndexedPrimitiveVB(f: *Self, kind: DWORD, vb: P, from: DWORD, count: DWORD, x: ?[*]align(1) const u16, n: DWORD, _: DWORD) callconv(cc) HRESULT {
        const b = core.objOf(Buffer, vb) orelse return INVALID;
        if (@as(u64, from) + count > b.desc.dwNumVertices) return INVALID;
        const in = b.input(from);
        return f.obj.primitive(kind, &in, count, x orelse return INVALID, n);
    }
    // Per view frustum side: inside (0), across (1), or outside (2)
    pub fn ComputeSphereVisibility(f: *Self, centers: ?[*]const [3]f32, radii: ?[*]const f32, count: DWORD, _: DWORD, out: ?[*]DWORD) callconv(cc) HRESULT {
        const d = &f.obj.d;
        const o = out orelse return INVALID;
        const m = t.mul(&t.mul(&d.world[0], &d.view), &d.projection);
        // left, right, top, bottom, near, far: coordinate and sign:
        const sides = [6][2]f32{ .{ 0, 1 }, .{ 0, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ 2, 1 }, .{ 2, -1 } };
        for (0..count) |i| {
            const c = (centers orelse return INVALID)[i];
            const r = (radii orelse return INVALID)[i];
            var v: DWORD = 0;
            for (sides, 0..) |s, k| {
                var p: t.V4 = undefined;
                const j: usize = @intFromFloat(s[0]);
                for (0..4) |row| p[row] = m[row][j] * s[1] + (if (k == 4) 0 else m[row][3]);
                const l = @sqrt(t.dot3(p, p));
                const far = (p[0] * c[0] + p[1] * c[1] + p[2] * c[2] + p[3]) / (if (l == 0) 1 else l);
                const is: DWORD = if (far < -r) 2 else if (far < r) 1 else 0;
                v |= is << @intCast(2 + 2 * k);
                if (is != 0) v = (v & ~@as(DWORD, 3)) | @max(v & 3, is);
            }
            o[i] = v;
        }
        return OK;
    }
    pub fn GetTexture(f: *Self, stage: DWORD, out: ?*P) callconv(cc) HRESULT {
        const o = out orelse return INVALID;
        o.* = null;
        if (stage >= 8) return INVALID;
        const s = f.obj.textures[stage] orelse return OK;
        _ = surface.addRef(s);
        o.* = s.face(7);
        return OK;
    }
    pub fn SetTexture(f: *Self, stage: DWORD, s: P) callconv(cc) HRESULT {
        if (stage >= 8) return INVALID;
        const q = if (s == null) null else core.objOf(Surface, s) orelse return INVALID;
        if (q) |x| if (x.caps & surface.DDSCAPS_TEXTURE == 0) return INVALID;
        return f.obj.set(.{ .texture = .{ .s = @intCast(stage), .v = q } });
    }
    pub fn GetTextureStageState(f: *Self, stage: DWORD, i: DWORD, v: ?*DWORD) callconv(cc) HRESULT {
        if (stage >= 8 or i >= TSS.count) return INVALID;
        (v orelse return INVALID).* = f.obj.d.tss[stage][i];
        return OK;
    }
    pub fn SetTextureStageState(f: *Self, stage: DWORD, i: DWORD, v: DWORD) callconv(cc) HRESULT {
        if (stage >= 8 or i >= TSS.count) return INVALID;
        return f.obj.set(.{ .stage = .{ .s = @intCast(stage), .i = @intCast(i), .v = v } });
    }
    pub fn ValidateDevice(_: *Self, passes: ?*DWORD) callconv(cc) HRESULT {
        if (passes) |p| p.* = 1;
        return OK;
    }
    pub fn ApplyStateBlock(f: *Self, h: DWORD) callconv(cc) HRESULT {
        const x = f.obj;
        if (x.recording != null) return D3DERR_INBEGINSTATEBLOCK;
        const b = x.block(h) orelse return D3DERR_INVALIDSTATEBLOCK;
        for (b.*.?.items) |s| _ = x.apply(s);
        return OK;
    }
    pub fn CaptureStateBlock(f: *Self, h: DWORD) callconv(cc) HRESULT {
        const x = f.obj;
        if (x.recording != null) return D3DERR_INBEGINSTATEBLOCK;
        const b = x.block(h) orelse return D3DERR_INVALIDSTATEBLOCK;
        for (b.*.?.items) |*s| {
            const n = x.current(s.*);
            Device.hold(n, true);
            Device.hold(s.*, false);
            s.* = n;
        }
        return OK;
    }
    pub fn DeleteStateBlock(f: *Self, h: DWORD) callconv(cc) HRESULT {
        const x = f.obj;
        if (x.recording != null) return D3DERR_INBEGINSTATEBLOCK;
        const b = x.block(h) orelse return D3DERR_INVALIDSTATEBLOCK;
        Device.freeBlock(&b.*.?);
        b.* = null;
        return OK;
    }
    // kind: all (1), pixel (2), or vertex (3) states
    pub fn CreateStateBlock(f: *Self, kind: DWORD, out: ?*DWORD) callconv(cc) HRESULT {
        const x = f.obj;
        const o = out orelse return INVALID;
        if (x.recording != null) return D3DERR_INBEGINSTATEBLOCK;
        if (kind < 1 or kind > 3) return INVALID;
        var b: Block = .empty;
        fill(x, &b, kind) catch {
            b.deinit(a);
            return NOMEM;
        };
        for (b.items) |*s| {
            s.* = x.current(s.*);
            Device.hold(s.*, true);
        }
        o.* = x.keepBlock(b) orelse return NOMEM;
        return OK;
    }
    fn fill(x: *Device, b: *Block, kind: DWORD) !void {
        if (kind != 3) for (pixel_states) |i| try b.append(a, .{ .render = .{ .i = i, .v = 0 } });
        if (kind != 2) for (vertex_states) |i| try b.append(a, .{ .render = .{ .i = i, .v = 0 } });
        for (0..8) |s| {
            for (if (kind == 3) &vertex_stage else &pixel_stage) |i| try b.append(a, .{ .stage = .{ .s = @intCast(s), .i = i, .v = 0 } });
            if (kind == 1) try b.append(a, .{ .texture = .{ .s = @intCast(s), .v = null } });
        }
        if (kind == 2) return;
        for (0..x.d.lights.items.len) |i| {
            if (kind == 1) try b.append(a, .{ .light = .{ .i = @intCast(i), .l = .{} } });
            try b.append(a, .{ .enable = .{ .i = @intCast(i), .on = false } });
        }
        if (kind != 1) return;
        for (transforms) |i| try b.append(a, .{ .transform = .{ .i = i, .m = t.identity } });
        for (0..dev.max_planes) |i| try b.append(a, .{ .plane = .{ .i = @intCast(i), .p = @splat(0) } });
        try b.append(a, .{ .viewport = .{} });
        try b.append(a, .{ .material = .{} });
    }
    // Copies a texture and its levels into one of the same format
    pub fn Load(_: *Self, dst: P, at: ?*const [2]i32, src: P, rect: ?*const RECT, _: DWORD) callconv(cc) HRESULT {
        var to = core.objOf(Surface, dst);
        var from = core.objOf(Surface, src);
        if (to == null or from == null) return INVALID;
        var r = if (rect) |q| q.* else from.?.bounds();
        var p = if (at) |q| q.* else [2]i32{ 0, 0 };
        // a smaller destination starts at the level of its size:
        if (rect == null and at == null) while (from) |q| : (from = surface.smaller(q)) {
            if (q.w <= to.?.w and q.h <= to.?.h) break;
            r = (surface.smaller(q) orelse return INVALID).bounds();
        };
        while (to) |x| {
            const y = from orelse break;
            const sr = r.intersect(y.bounds());
            const dr: RECT = .{ .left = p[0], .top = p[1], .right = p[0] + sr.width(), .bottom = p[1] + sr.height() };
            if (!sr.isEmpty()) {
                const e = surface.run(x, &.{dr}, y, .{ .dst_full = dr, .src = sr });
                if (e != OK) return e;
            }
            r = .{ .left = r.left >> 1, .top = r.top >> 1, .right = @max((r.left >> 1) + 1, r.right >> 1), .bottom = @max((r.top >> 1) + 1, r.bottom >> 1) };
            p = .{ p[0] >> 1, p[1] >> 1 };
            to = surface.smaller(x);
            from = surface.smaller(y);
        }
        return OK;
    }
    pub fn LightEnable(f: *Self, i: DWORD, on: BOOL) callconv(cc) HRESULT {
        return f.obj.set(.{ .enable = .{ .i = i, .on = on != 0 } });
    }
    pub fn GetLightEnable(f: *Self, i: DWORD, on: ?*BOOL) callconv(cc) HRESULT {
        if (i >= f.obj.d.lights.items.len) return INVALID;
        (on orelse return INVALID).* = @intFromBool(f.obj.d.lights.items[i].on);
        return OK;
    }
    pub fn SetClipPlane(f: *Self, i: DWORD, p: ?*const [4]f32) callconv(cc) HRESULT {
        if (i >= dev.max_planes) return INVALID;
        return f.obj.set(.{ .plane = .{ .i = i, .p = (p orelse return INVALID).* } });
    }
    pub fn GetClipPlane(f: *Self, i: DWORD, p: ?*[4]f32) callconv(cc) HRESULT {
        if (i >= dev.max_planes) return INVALID;
        (p orelse return INVALID).* = f.obj.d.planes[i];
        return OK;
    }
    pub fn GetInfo(_: *Self, _: DWORD, _: P, _: DWORD) callconv(cc) HRESULT {
        return core.S_FALSE;
    }
};

const vt_device = core.vtable(&.{
    "QueryInterface",         "AddRef",                  "Release",                     "GetCaps",
    "EnumTextureFormats",     "BeginScene",              "EndScene",                    "GetDirect3D",
    "SetRenderTarget",        "GetRenderTarget",         "Clear",                       "SetTransform",
    "GetTransform",           "SetViewport",             "MultiplyTransform",           "GetViewport",
    "SetMaterial",            "GetMaterial",             "SetLight",                    "GetLight",
    "SetRenderState",         "GetRenderState",          "BeginStateBlock",             "EndStateBlock",
    "PreLoad",                "DrawPrimitive",           "DrawIndexedPrimitive",        "SetClipStatus",
    "GetClipStatus",          "DrawPrimitiveStrided",    "DrawIndexedPrimitiveStrided", "DrawPrimitiveVB",
    "DrawIndexedPrimitiveVB", "ComputeSphereVisibility", "GetTexture",                  "SetTexture",
    "GetTextureStageState",   "SetTextureStageState",    "ValidateDevice",              "ApplyStateBlock",
    "CaptureStateBlock",      "DeleteStateBlock",        "CreateStateBlock",            "Load",
    "LightEnable",            "GetLightEnable",          "SetClipPlane",                "GetClipPlane",
    "GetInfo",
}, .{Calls});

comptime {
    std.debug.assert(@sizeOf(PRIMCAPS) == 56);
    std.debug.assert(@sizeOf(DEVICEDESC7) == 236);
    std.debug.assert(@sizeOf(dev.Light) == 104);
    std.debug.assert(@sizeOf(dev.Material) == 68);
}
