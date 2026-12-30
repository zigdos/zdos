// SURFACES (IDirectDrawSurface 1-4, 7, the primary's gamma control):
// pictures in memory; flip chains (the front's memory swapped with
// its back buffers'); locks; blits; GDI DCs over a 32-bit copy; the
// primary shown in its window
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../ddraw.zig");
const draw = @import("draw.zig");
const small = @import("small.zig");
const pixels = @import("pixels.zig");
const tx = @import("../d3d/texture.zig");
const d = core.d;
const cc = core.cc;
const a = core.a;
const HRESULT = core.HRESULT;
const DWORD = core.DWORD;
const BOOL = core.BOOL;
const HWND = core.HWND;
const HDC = core.HDC;
const RECT = core.RECT;
const GUID = core.GUID;
const P = core.P;
const DDraw = draw.DDraw;
const Palette = small.Palette;
const Clipper = small.Clipper;
const Format = pixels.Format;

pub const DDSCAPS_ALPHA = 0x2;
pub const DDSCAPS_BACKBUFFER = 0x4;
pub const DDSCAPS_COMPLEX = 0x8;
pub const DDSCAPS_FLIP = 0x10;
pub const DDSCAPS_FRONTBUFFER = 0x20;
pub const DDSCAPS_OFFSCREENPLAIN = 0x40;
pub const DDSCAPS_OVERLAY = 0x80;
pub const DDSCAPS_PALETTE = 0x100;
pub const DDSCAPS_PRIMARYSURFACE = 0x200;
pub const DDSCAPS_SYSTEMMEMORY = 0x800;
pub const DDSCAPS_TEXTURE = 0x1000;
pub const DDSCAPS_3DDEVICE = 0x2000;
pub const DDSCAPS_VIDEOMEMORY = 0x4000;
pub const DDSCAPS_VISIBLE = 0x8000;
pub const DDSCAPS_ZBUFFER = 0x20000;
pub const DDSCAPS_OWNDC = 0x40000;
pub const DDSCAPS_MIPMAP = 0x400000;
pub const DDSCAPS_LOCALVIDMEM = 0x10000000;
pub const DDSCAPS2_CUBEMAP = 0x200;
pub const cube_faces: DWORD = 0xFC00; // +x, -x, +y, -y, +z, -z: bits 10-15
const DDSCAPS2_MIPMAPSUBLEVEL = 0x10000;

const DDSD_CAPS = 0x1;
const DDSD_HEIGHT = 0x2;
const DDSD_WIDTH = 0x4;
const DDSD_PITCH = 0x8;
const DDSD_BACKBUFFERCOUNT = 0x20;
const DDSD_ZBUFFERBITDEPTH = 0x40;
const DDSD_LPSURFACE = 0x800;
const DDSD_PIXELFORMAT = 0x1000;
const DDSD_MIPMAPCOUNT = 0x20000;
const DDSD_LINEARSIZE = 0x80000;
const DDSD_CKDESTOVERLAY = 0x2000;
const DDSD_CKDESTBLT = 0x4000;
const DDSD_CKSRCOVERLAY = 0x8000;
const DDSD_CKSRCBLT = 0x10000;

const DDCKEY_COLORSPACE = 0x1;
const DDCKEY_DESTBLT = 0x2;
const DDCKEY_DESTOVERLAY = 0x4;
const DDCKEY_SRCBLT = 0x8;
const DDCKEY_SRCOVERLAY = 0x10;

const DDBLT_COLORFILL = 0x400;
const DDBLT_DDFX = 0x800;
const DDBLT_KEYDEST = 0x2000;
const DDBLT_KEYDESTOVERRIDE = 0x4000;
const DDBLT_KEYSRC = 0x8000;
const DDBLT_KEYSRCOVERRIDE = 0x10000;
const DDBLT_ROP = 0x20000;
const DDBLT_ROTATIONANGLE = 0x40000;
const DDBLT_DEPTHFILL = 0x2000000;
const DDBLTFX_MIRRORLEFTRIGHT = 0x2;
const DDBLTFX_MIRRORUPDOWN = 0x4;
const DDBLTFX_ROTATE180 = 0x10;
const DDBLTFX_ROTATE270 = 0x20;
const DDBLTFX_ROTATE90 = 0x40;
const DDBLTFAST_SRCCOLORKEY = 0x1;
const DDBLTFAST_DESTCOLORKEY = 0x2;
const DDFLIP_NOVSYNC = 0x8;
const DDLOCK_READONLY = 0x10;
const DDSPD_IUNKNOWNPOINTER = 0x1;
const DDENUMRET_CANCEL = 0;

const SRCCOPY = 0x00CC0020;
const BLACKNESS = 0x00000042;
const WHITENESS = 0x00FF0062;

const DDERR_NOROTATIONHW = core.hr(0x88760000 | 290);
const DDERR_NORASTEROPHW = core.hr(0x88760000 | 280);
const DDERR_CANTCREATEDC = core.hr(0x88760000 | 585);
const DDERR_INVALIDSURFACETYPE = core.hr(0x88760000 | 592);

// Its colour keys: destination and source blits, overlays'
const Keys = struct { dest: ?pixels.Key = null, src: ?pixels.Key = null, dest_overlay: ?pixels.Key = null, src_overlay: ?pixels.Key = null };

const Private = struct { id: GUID, data: []u8, unknown: bool };

pub const Surface = struct {
    faces: [5]core.Face(Surface) = undefined,
    gamma_face: core.Face(Surface) = undefined,
    refs: u32 = 1,
    dd: *DDraw,
    holds_dd: bool,
    w: i32,
    h: i32,
    f: Format,
    pitch: usize,
    mem: [*]u8,
    owned: ?[]align(16) u8 = null,
    caps: DWORD,
    caps2: DWORD = 0,
    keys: Keys = .{},
    palette: ?*Palette = null,
    clipper: ?*Clipper = null,
    // the flip chain: its next buffer; the front a back buffer has:
    next: ?*Surface = null,
    front: ?*Surface = null,
    attached: [8]?*Surface = @splat(null),
    // mipmap level or cube face: freed with the whole
    part_of: ?*Surface = null,
    // texels as Direct3D reads them, and the stamp they match
    texture: ?*tx.Texture = null,
    texture_of: u64 = 0,
    dup_of: ?*Surface = null,
    locks: u32 = 0,
    dirty: ?RECT = null,
    // GetDC's: a memory DC on a 32-bit DIB section:
    dc: HDC = 0,
    dc_dib: usize = 0,
    dc_bits: ?[*]u32 = null,
    privates: std.ArrayListUnmanaged(Private) = .empty,
    unique: DWORD = 1,
    priority: DWORD = 0,
    lod: DWORD = 0,
    link: ?*Surface = null,

    pub const vtbls = [5]*const anyopaque{ &vt1, &vt2, &vt3, &vt4, &vt7 };

    pub fn face(s: *Surface, v: u8) P {
        return &s.faces[draw.slot(v)];
    }

    pub fn bounds(s: *const Surface) RECT {
        return .{ .right = s.w, .bottom = s.h };
    }

    pub fn lut(s: *const Surface) *const [256]u32 {
        if (s.palette) |p| return &p.lut;
        if (s.front) |f| if (f.palette) |p| return &p.lut;
        return small.systemLut();
    }

    pub fn view(s: *const Surface) pixels.View {
        return .{ .mem = s.mem, .pitch = s.pitch, .w = s.w, .h = s.h, .f = s.f, .lut = s.lut() };
    }

    fn isPrimary(s: *const Surface) bool {
        return s.caps & DDSCAPS_PRIMARYSURFACE != 0;
    }
};

// Every surface (for GetSurfaceFromDC, palettes, EnumSurfaces)
var surfaces: ?*Surface = null;

pub const Failure = error{ OutOfMemory, Invalid, Caps, Format, Exists, NoCoop, NoExclusive, Overlay, Duplicate };

pub fn errorOf(e: Failure) HRESULT {
    return switch (e) {
        error.OutOfMemory => core.DDERR_OUTOFMEMORY,
        error.Invalid => core.DDERR_INVALIDPARAMS,
        error.Caps => core.DDERR_INVALIDCAPS,
        error.Format => core.DDERR_INVALIDPIXELFORMAT,
        error.Exists => core.DDERR_PRIMARYSURFACEALREADYEXISTS,
        error.NoCoop => core.DDERR_NOCOOPERATIVELEVELSET,
        error.NoExclusive => core.DDERR_NOEXCLUSIVEMODE,
        error.Overlay => core.DDERR_NOOVERLAYHW,
        error.Duplicate => core.DDERR_CANTDUPLICATE,
    };
}

// DESCRIPTIONS: DDSURFACEDESC or DDSURFACEDESC2, by their size

fn descSize(size: DWORD) ?bool {
    if (size == @sizeOf(d.DDSURFACEDESC)) return false;
    if (size == @sizeOf(d.DDSURFACEDESC2)) return true;
    return null;
}

fn capsOf(desc: *align(1) const d.DescHead, two: bool) [2]DWORD {
    if (desc.dwFlags & DDSD_CAPS == 0) return .{ 0, 0 };
    if (two) {
        const x: *align(1) const d.DDSURFACEDESC2 = @ptrCast(desc);
        return .{ x.ddsCaps.dwCaps, x.ddsCaps.dwCaps2 };
    }
    const x: *align(1) const d.DDSURFACEDESC = @ptrCast(desc);
    return .{ x.ddsCaps, 0 };
}

fn backCount(s: *const Surface) u32 {
    var n: u32 = 0;
    var b = s.next;
    while (b) |x| : (b = x.next) n += 1;
    return n;
}

fn keyOut(k: ?pixels.Key) d.DDCOLORKEY {
    const x = k orelse return .{};
    return .{ .low = x.low, .high = x.high };
}

// The surface into a description (its memory: lpSurface's)
fn describe(s: *const Surface, out: *align(1) d.DescHead, mem: ?*anyopaque) HRESULT {
    const size = out.dwSize;
    const two = descSize(size) orelse return core.DDERR_INVALIDPARAMS;
    const b: [*]u8 = @ptrCast(out);
    @memset(b[0..size], 0);
    out.dwSize = size;
    out.dwFlags = DDSD_CAPS | DDSD_WIDTH | DDSD_HEIGHT | DDSD_PITCH | DDSD_PIXELFORMAT;
    out.dwWidth = @intCast(s.w);
    out.dwHeight = @intCast(s.h);
    out.lPitch = @intCast(s.pitch);
    out.lpSurface = mem;
    if (mem != null) out.dwFlags |= DDSD_LPSURFACE;
    if (s.front == null and s.next != null) {
        out.dwFlags |= DDSD_BACKBUFFERCOUNT;
        out.dwBackBufferCount = backCount(s);
    }
    if (s.f.kind == .dxt) {
        out.dwFlags = out.dwFlags & ~@as(DWORD, DDSD_PITCH) | DDSD_LINEARSIZE;
        out.lPitch = @intCast(s.pitch * s.f.rowsOf(@intCast(s.h)));
    }
    if (s.caps & DDSCAPS_MIPMAP != 0) {
        out.dwFlags |= DDSD_MIPMAPCOUNT;
        out.dwRefreshRate = 1;
        var l = smaller(s);
        while (l) |x| : (l = smaller(x)) out.dwRefreshRate += 1;
    }
    out.ddpfPixelFormat = pixels.toPf(s.f);
    if (s.keys.dest) |_| out.dwFlags |= DDSD_CKDESTBLT;
    if (s.keys.src) |_| out.dwFlags |= DDSD_CKSRCBLT;
    if (s.keys.dest_overlay) |_| out.dwFlags |= DDSD_CKDESTOVERLAY;
    if (s.keys.src_overlay) |_| out.dwFlags |= DDSD_CKSRCOVERLAY;
    out.ddckCKDestBlt = keyOut(s.keys.dest);
    out.ddckCKSrcBlt = keyOut(s.keys.src);
    out.ddckCKDestOverlay = keyOut(s.keys.dest_overlay);
    out.ddckCKSrcOverlay = keyOut(s.keys.src_overlay);
    if (two) {
        const x: *align(1) d.DDSURFACEDESC2 = @ptrCast(out);
        x.ddsCaps = .{ .dwCaps = s.caps, .dwCaps2 = s.caps2 };
    } else {
        const x: *align(1) d.DDSURFACEDESC = @ptrCast(out);
        x.ddsCaps = s.caps;
    }
    return core.DD_OK;
}

// MAKING SURFACES

fn alloc(x: *DDraw, wd: i32, ht: i32, f: Format) Failure!struct { mem: []align(16) u8, pitch: usize } {
    if (wd <= 0 or ht <= 0 or wd > 16384 or ht > 16384) return error.Invalid;
    const pitch = f.pitchOf(@intCast(wd));
    const mem = a.alignedAlloc(u8, 16, pitch * f.rowsOf(@intCast(ht))) catch return error.OutOfMemory;
    @memset(mem, 0);
    x.used += mem.len;
    return .{ .mem = mem, .pitch = pitch };
}

fn newSurface(x: *DDraw, holds: bool, wd: i32, ht: i32, f: Format, caps: DWORD) Failure!*Surface {
    const m = try alloc(x, wd, ht, f);
    const s = a.create(Surface) catch {
        x.used -= m.mem.len;
        a.free(m.mem);
        return error.OutOfMemory;
    };
    s.* = .{ .dd = x, .holds_dd = holds, .w = wd, .h = ht, .f = f, .pitch = m.pitch, .mem = m.mem.ptr, .owned = m.mem, .caps = caps };
    for (&s.faces, 0..) |*fc, i| fc.* = .{ .vtbl = Surface.vtbls[i], .obj = s };
    s.gamma_face = .{ .vtbl = &vt_gamma, .obj = s };
    s.link = surfaces;
    surfaces = s;
    if (holds) x.refs += 1;
    return s;
}

pub fn create(x: *DDraw, desc: *align(1) const d.DescHead, v7: bool) Failure!*Surface {
    const two = descSize(desc.dwSize) orelse return error.Invalid;
    const cp = capsOf(desc, two);
    var caps = cp[0];
    const flags = desc.dwFlags;
    if (caps & DDSCAPS_OVERLAY != 0) return error.Overlay;
    if (caps & DDSCAPS_SYSTEMMEMORY != 0 and caps & DDSCAPS_VIDEOMEMORY != 0) return error.Caps;
    if (caps & DDSCAPS_SYSTEMMEMORY == 0) caps |= DDSCAPS_VIDEOMEMORY | DDSCAPS_LOCALVIDMEM;
    const flipping = caps & DDSCAPS_FLIP != 0;
    const backs: u32 = if (flipping) desc.dwBackBufferCount else 0;
    if (flipping and (caps & DDSCAPS_COMPLEX == 0 or flags & DDSD_BACKBUFFERCOUNT == 0 or backs == 0 or backs > 3)) return error.Caps;
    var wd: i32 = undefined;
    var ht: i32 = undefined;
    var f: Format = undefined;
    const mode = x.current();
    if (caps & DDSCAPS_PRIMARYSURFACE != 0) {
        if (x.primary != null) return error.Exists;
        if (x.coop == 0) return error.NoCoop;
        if (flipping and !x.exclusive) return error.NoExclusive;
        wd = @intCast(mode.w);
        ht = @intCast(mode.h);
        f = pixels.ofDepth(mode.bpp).?;
        caps |= DDSCAPS_VISIBLE;
        if (f.paletted()) caps |= DDSCAPS_PALETTE;
    } else {
        if (flags & DDSD_WIDTH == 0 or flags & DDSD_HEIGHT == 0) return error.Invalid;
        if (desc.dwWidth == 0 or desc.dwHeight == 0 or desc.dwWidth > 16384 or desc.dwHeight > 16384) return error.Invalid;
        wd = @intCast(desc.dwWidth);
        ht = @intCast(desc.dwHeight);
        if (flags & DDSD_PIXELFORMAT != 0) {
            f = pixels.fromPf(&desc.ddpfPixelFormat) orelse return error.Format;
        } else if (caps & DDSCAPS_ZBUFFER != 0) {
            f = pixels.depth(if (flags & DDSD_ZBUFFERBITDEPTH != 0) desc.dwRefreshRate else 16, 0, false) orelse return error.Format;
        } else f = pixels.ofDepth(mode.bpp).?;
        if (caps & DDSCAPS_ZBUFFER != 0 and !f.zbuffer) return error.Format;
    }
    if (flipping) caps |= DDSCAPS_FRONTBUFFER;
    const s = try newSurface(x, v7, wd, ht, f, caps);
    errdefer _ = release(s);
    s.caps2 = cp[1];
    if (flags & DDSD_LPSURFACE != 0 and desc.lpSurface != null and caps & DDSCAPS_PRIMARYSURFACE == 0) useMemory(s, desc);
    if (flags & DDSD_CKSRCBLT != 0) s.keys.src = .{ .low = desc.ddckCKSrcBlt.low, .high = desc.ddckCKSrcBlt.high };
    if (flags & DDSD_CKDESTBLT != 0) s.keys.dest = .{ .low = desc.ddckCKDestBlt.low, .high = desc.ddckCKDestBlt.high };
    // other cube faces, and the smaller levels of each:
    var levels: u32 = 1;
    if (caps & (DDSCAPS_MIPMAP | DDSCAPS_COMPLEX) == DDSCAPS_MIPMAP | DDSCAPS_COMPLEX) {
        const full = 32 - @clz(@as(u32, @intCast(@max(wd, ht))));
        levels = if (flags & DDSD_MIPMAPCOUNT != 0 and desc.dwRefreshRate > 0) @min(desc.dwRefreshRate, full) else full;
    }
    if (s.caps2 & DDSCAPS2_CUBEMAP != 0) {
        if (wd != ht or caps & (DDSCAPS_TEXTURE | DDSCAPS_COMPLEX) != DDSCAPS_TEXTURE | DDSCAPS_COMPLEX) return error.Invalid;
        const wanted = if (s.caps2 & cube_faces != 0) s.caps2 & cube_faces else cube_faces;
        s.caps2 &= ~cube_faces;
        var first = true;
        for (0..6) |i| {
            const bit = @as(DWORD, 0x400) << @intCast(i);
            if (wanted & bit == 0) continue;
            const face = if (first) s else try part(x, s, wd, ht, f, caps, s.caps2 & ~cube_faces);
            first = false;
            face.caps2 |= bit;
            try makeLevels(x, face, levels);
        }
    } else try makeLevels(x, s, levels);
    // its back buffers, the first one BACKBUFFER:
    var last = s;
    var i: u32 = 0;
    while (i < backs) : (i += 1) {
        var bc = (caps & ~@as(DWORD, DDSCAPS_FRONTBUFFER | DDSCAPS_PRIMARYSURFACE | DDSCAPS_VISIBLE));
        if (i == 0) bc |= DDSCAPS_BACKBUFFER;
        const b = try newSurface(x, false, wd, ht, f, bc);
        b.front = s;
        b.refs = 0;
        last.next = b;
        last = b;
    }
    if (caps & DDSCAPS_PRIMARYSURFACE != 0) {
        x.primary = s;
        show(s, null);
    }
    return s;
}

// A mipmap level or cube face attached to its whole
fn part(x: *DDraw, of: *Surface, wd: i32, ht: i32, f: Format, caps: DWORD, caps2: DWORD) Failure!*Surface {
    const n = try newSurface(x, false, wd, ht, f, caps);
    n.caps2 = caps2;
    n.refs = 0;
    n.part_of = of;
    n.keys = of.keys;
    for (&of.attached) |*t| if (t.* == null) {
        t.* = n;
        break;
    };
    return n;
}

fn makeLevels(x: *DDraw, top: *Surface, levels: u32) Failure!void {
    var of = top;
    for (1..levels) |_| of = try part(x, of, @max(1, @divTrunc(of.w, 2)), @max(1, @divTrunc(of.h, 2)), of.f, of.caps, of.caps2 | DDSCAPS2_MIPMAPSUBLEVEL);
}

fn isFace(s: *const Surface) bool {
    return s.caps2 & cube_faces != 0 and s.caps2 & DDSCAPS2_MIPMAPSUBLEVEL == 0;
}

// The next smaller level of a texture
pub fn smaller(s: *const Surface) ?*Surface {
    for (s.attached) |x| if (x) |t| {
        if (t.caps & DDSCAPS_MIPMAP != 0 and t.caps & DDSCAPS_TEXTURE != 0 and !isFace(t)) return t;
    };
    return null;
}

// Cube face 0 to 5, given the first face
pub fn faceOf(s: *Surface, i: usize) ?*Surface {
    const bit = @as(DWORD, 0x400) << @intCast(i);
    if (s.caps2 & bit != 0) return s;
    for (s.attached) |x| if (x) |t| if (isFace(t) and t.caps2 & bit != 0) return t;
    return null;
}

// The program's own memory for the picture (DDSD_LPSURFACE)
fn useMemory(s: *Surface, desc: *align(1) const d.DescHead) void {
    if (s.owned) |m| {
        s.dd.used -|= m.len;
        a.free(m);
    }
    s.owned = null;
    s.mem = @ptrCast(desc.lpSurface.?);
    if (desc.dwFlags & DDSD_PITCH != 0 and desc.lPitch > 0) s.pitch = @intCast(desc.lPitch);
}

pub fn duplicate(s: *Surface) Failure!*Surface {
    if (s.isPrimary() or s.next != null or s.front != null) return error.Duplicate;
    const n = a.create(Surface) catch return error.OutOfMemory;
    n.* = .{ .dd = s.dd, .holds_dd = s.holds_dd, .w = s.w, .h = s.h, .f = s.f, .pitch = s.pitch, .mem = s.mem, .caps = s.caps, .caps2 = s.caps2, .keys = s.keys, .dup_of = s };
    for (&n.faces, 0..) |*fc, i| fc.* = .{ .vtbl = Surface.vtbls[i], .obj = n };
    n.gamma_face = .{ .vtbl = &vt_gamma, .obj = n };
    n.link = surfaces;
    surfaces = n;
    s.refs += 1;
    if (n.holds_dd) s.dd.refs += 1;
    return n;
}

// The primary chain at the display mode's size and depth
pub fn remode(s: *Surface) void {
    const m = s.dd.current();
    const f = pixels.ofDepth(m.bpp).?;
    var b: ?*Surface = s;
    while (b) |x| : (b = x.next) {
        if (x.owned) |old| {
            const n = alloc(x.dd, @intCast(m.w), @intCast(m.h), f) catch continue;
            x.dd.used -|= old.len;
            a.free(old);
            x.owned = n.mem;
            x.mem = n.mem.ptr;
            x.pitch = n.pitch;
            x.w = @intCast(m.w);
            x.h = @intCast(m.h);
            x.f = f;
        }
    }
    show(s, null);
}

pub fn addRef(s: *Surface) u32 {
    s.refs += 1;
    return s.refs;
}

pub fn release(s: *Surface) u32 {
    if (s.refs > 0) s.refs -= 1;
    // a back buffer goes with its front, a part with the whole:
    if (s.refs > 0 or s.front != null or s.part_of != null) return s.refs;
    destroy(s);
    return 0;
}

fn unlink(s: *Surface) void {
    var p = &surfaces;
    while (p.*) |x| : (p = &x.link) if (x == s) {
        p.* = x.link;
        return;
    };
}

fn destroy(s: *Surface) void {
    core.finish();
    endDc(s, false);
    if (s.texture) |t| {
        t.deinit(a);
        a.destroy(t);
    }
    if (s.palette) |p| _ = p.release();
    if (s.clipper) |c| _ = c.release();
    for (&s.attached) |*t| if (t.*) |x| {
        t.* = null;
        if (x.part_of == s) destroy(x) else _ = release(x);
    };
    var b = s.next;
    while (b) |x| {
        b = x.next;
        if (x.front == s) destroy(x);
    }
    for (s.privates.items) |p| freePrivate(p);
    s.privates.deinit(a);
    if (s.dup_of) |o| {
        _ = release(o);
    } else if (s.owned) |m| {
        s.dd.used -|= m.len;
        a.free(m);
    }
    unlink(s);
    const x = s.dd;
    if (x.primary == s) x.primary = null;
    const holds = s.holds_dd;
    a.destroy(s);
    if (holds) _ = draw.release(x);
}

// A DirectDraw object's surfaces that do not keep it, as it goes
pub fn dropAll(x: *DDraw) void {
    while (true) {
        var it = surfaces;
        const s = while (it) |t| : (it = t.link) {
            if (t.dd == x and t.front == null and t.part_of == null and !t.holds_dd) break t;
        } else return;
        destroy(s);
    }
}

pub fn fromDc(hdc: HDC) ?*Surface {
    if (hdc == 0) return null;
    var it = surfaces;
    while (it) |s| : (it = s.link) if (s.dc == hdc) return s;
    return null;
}

pub fn paletteChanged(p: *Palette) void {
    var it = surfaces;
    while (it) |s| : (it = s.link) if (s.palette == p) changed(s, null);
}

pub const EnumCallback = *const fn (P, *anyopaque, P) callconv(cc) HRESULT;

pub fn enumOf(x: *DDraw, all: bool, filter: ?*align(1) const d.DescHead, v: u8, ctx: P, cb: EnumCallback) HRESULT {
    var it = surfaces;
    while (it) |s| : (it = s.link) {
        if (s.dd != x) continue;
        if (!all) if (filter) |fl| {
            if (fl.dwFlags & DDSD_WIDTH != 0 and fl.dwWidth != s.w) continue;
            if (fl.dwFlags & DDSD_HEIGHT != 0 and fl.dwHeight != s.h) continue;
        };
        if (enumOne(s, v, ctx, cb) == DDENUMRET_CANCEL) break;
    }
    return core.DD_OK;
}

// The callback with the surface (counted) and its description
fn enumOne(s: *Surface, v: u8, ctx: P, cb: EnumCallback) HRESULT {
    var desc2: d.DDSURFACEDESC2 = undefined;
    desc2.head.dwSize = if (v < 4) @sizeOf(d.DDSURFACEDESC) else @sizeOf(d.DDSURFACEDESC2);
    _ = describe(s, &desc2.head, null);
    _ = addRef(s);
    return cb(s.face(v), &desc2, ctx);
}

// SHOWING THE PRIMARY: its rectangle r (all: null) converted into
// the DirectDraw object's 32-bit picture, then drawn into the window
// (scaled to its client area in full-screen mode, else at the
// window's place on the screen)

pub fn show(s: *Surface, r: ?RECT) void {
    if (!s.isPrimary()) return;
    const x = s.dd;
    const u = core.U() orelse return;
    const g = core.G() orelse return;
    const hwnd = blk: {
        if (s.clipper) |c| if (c.hwnd != 0) break :blk c.hwnd;
        break :blk x.hwnd;
    };
    if (hwnd == 0) return;
    var cr: RECT = .{};
    if (u.GetClientRect(hwnd, &cr) == 0 or cr.right <= 0 or cr.bottom <= 0) return;
    var area = (r orelse s.bounds()).intersect(s.bounds());
    var dst: RECT = undefined;
    if (x.exclusive) {
        // a pixel more around it: the scaled edges' rounding:
        area = (RECT{ .left = area.left - 1, .top = area.top - 1, .right = area.right + 1, .bottom = area.bottom + 1 }).intersect(s.bounds());
        dst = .{
            .left = @intCast(@divFloor(@as(i64, area.left) * cr.right, s.w)),
            .top = @intCast(@divFloor(@as(i64, area.top) * cr.bottom, s.h)),
            .right = @intCast(@divFloor(@as(i64, area.right) * cr.right + s.w - 1, s.w)),
            .bottom = @intCast(@divFloor(@as(i64, area.bottom) * cr.bottom + s.h - 1, s.h)),
        };
    } else {
        var o: zdos.win32.POINT = .{};
        _ = u.ClientToScreen(hwnd, &o);
        area = area.intersect(cr.offset(o.x, o.y));
        dst = area.offset(-o.x, -o.y);
    }
    if (area.isEmpty() or dst.isEmpty()) return;
    const bits = draw.dibFor(x, s.w, s.h) orelse return;
    toPicture(s, area, bits, @intCast(s.w), x.gamma);
    const hdc = u.GetDC(hwnd);
    if (hdc == 0) return;
    if (dst.width() == area.width() and dst.height() == area.height())
        _ = g.BitBlt(hdc, dst.left, dst.top, dst.width(), dst.height(), x.memdc, area.left, area.top, SRCCOPY)
    else
        _ = g.StretchBlt(hdc, dst.left, dst.top, dst.width(), dst.height(), x.memdc, area.left, area.top, area.width(), area.height(), SRCCOPY);
    _ = u.ReleaseDC(hwnd, hdc);
}

// Rectangle r of the surface as 0x00RRGGBB into out (a row: stride)
fn toPicture(s: *const Surface, r: RECT, out: [*]u32, stride: usize, gamma: ?d.DDGAMMARAMP) void {
    const v = s.view();
    const n = s.f.bytes();
    var y = r.top;
    while (y < r.bottom) : (y += 1) {
        const src = v.at(r.left, y);
        const dst = out + @as(usize, @intCast(y)) * stride + @as(usize, @intCast(r.left));
        const wd: usize = @intCast(r.width());
        for (0..wd) |i| dst[i] = pixels.toRgb(s.f, v.lut, pixels.load(src + i * n, n));
        if (gamma) |gr| for (0..wd) |i| {
            const c = dst[i];
            dst[i] = @as(u32, gr.red[c >> 16 & 0xFF] >> 8) << 16 | @as(u32, gr.green[c >> 8 & 0xFF] >> 8) << 8 | gr.blue[c & 0xFF] >> 8;
        };
    }
}

pub fn changed(s: *Surface, r: ?RECT) void {
    s.unique +%= 1;
    show(s, r);
}

// GDI DCS: a 32-bit copy of the picture; back into it on ReleaseDC
// (pixels GDI changed only)

fn beginDc(s: *Surface) HRESULT {
    if (s.dc != 0) return core.DDERR_DCALREADYCREATED;
    if (s.f.zbuffer or s.f.kind != .rgb) return DDERR_CANTCREATEDC;
    core.finish();
    const g = core.G() orelse return DDERR_CANTCREATEDC;
    const info: zdos.gdi_api.BITMAPINFOHEADER = .{ .biSize = 40, .biWidth = s.w, .biHeight = -s.h, .biPlanes = 1, .biBitCount = 32, .biCompression = 0, .biSizeImage = 0, .biXPelsPerMeter = 0, .biYPelsPerMeter = 0, .biClrUsed = 0, .biClrImportant = 0 };
    var bits: ?*anyopaque = null;
    const h = g.CreateDIBSection(0, &info, 0, &bits, null, 0);
    if (h == 0 or bits == null) return DDERR_CANTCREATEDC;
    const dc = g.CreateCompatibleDC(0);
    if (dc == 0) {
        _ = g.DeleteObject(h);
        return DDERR_CANTCREATEDC;
    }
    _ = g.SelectObject(dc, h);
    s.dc = dc;
    s.dc_dib = h;
    s.dc_bits = @ptrCast(@alignCast(bits));
    toPicture(s, s.bounds(), s.dc_bits.?, @intCast(s.w), null);
    return core.DD_OK;
}

fn endDc(s: *Surface, keep: bool) void {
    if (s.dc == 0) return;
    const g = core.G() orelse return;
    _ = g.GdiFlush();
    if (keep) if (s.dc_bits) |bits| {
        const v = s.view();
        const n = s.f.bytes();
        var y: i32 = 0;
        while (y < s.h) : (y += 1) {
            const row = v.at(0, y);
            const pic = bits + @as(usize, @intCast(y)) * @as(usize, @intCast(s.w));
            for (0..@intCast(s.w)) |i| {
                const c = pic[i] & 0xFFFFFF;
                const old = pixels.load(row + i * n, n);
                if (pixels.toRgb(s.f, v.lut, old) != c) pixels.store(row + i * n, n, pixels.fromRgb(s.f, v.lut, c));
            }
        }
    };
    _ = g.DeleteDC(s.dc);
    _ = g.DeleteObject(s.dc_dib);
    s.dc = 0;
    s.dc_dib = 0;
    s.dc_bits = null;
}

// BLITS

fn rectIn(r: RECT, b: RECT) bool {
    return r.left >= b.left and r.top >= b.top and r.right <= b.right and r.bottom <= b.bottom and r.left < r.right and r.top < r.bottom;
}

fn keyOf(k: d.DDCOLORKEY) pixels.Key {
    return .{ .low = k.low, .high = @max(k.low, k.high) };
}

// The destination's rectangles a blit to dr may draw (its clipper's
// within the surface); null: dr is outside the surface
fn clips(s: *const Surface, dr: RECT, buf: *[1]RECT) ?[]const RECT {
    const c = s.clipper orelse {
        if (!rectIn(dr, s.bounds())) return null;
        buf[0] = dr;
        return buf[0..1];
    };
    return c.list(buf) orelse {
        buf[0] = dr;
        return buf[0..1];
    };
}

fn fillRect(s: *Surface, dr: RECT, value: u32) HRESULT {
    if (s.f.kind == .dxt) return core.DDERR_UNSUPPORTED;
    if (s.f.zbuffer and s.clipper == null and core.d3d7.fillDepth(s, dr, value)) return core.DD_OK;
    core.finish();
    if (s.f.zbuffer) core.d3d7.finishDepth(s);
    var buf: [1]RECT = undefined;
    const list = clips(s, dr, &buf) orelse return core.DDERR_INVALIDRECT;
    const v = s.view();
    for (list) |c| {
        const r = c.intersect(dr).intersect(s.bounds());
        if (!r.isEmpty()) pixels.fill(v, r, value);
    }
    changed(s, dr);
    return core.DD_OK;
}

fn blt(s: *Surface, dst_rect: ?*const RECT, src_iface: P, src_rect: ?*const RECT, flags: DWORD, fx: ?*align(1) const d.DDBLTFX) HRESULT {
    const dr = if (dst_rect) |r| r.* else s.bounds();
    if (dr.left >= dr.right or dr.top >= dr.bottom) return core.DDERR_INVALIDRECT;
    if (flags & (DDBLT_COLORFILL | DDBLT_DEPTHFILL) != 0) {
        const e = fx orelse return core.DDERR_INVALIDPARAMS;
        return fillRect(s, dr, @truncate(e.dwFillColor));
    }
    var mirror_x = false;
    var mirror_y = false;
    if (flags & DDBLT_ROP != 0) {
        const e = fx orelse return core.DDERR_INVALIDPARAMS;
        switch (e.dwROP) {
            SRCCOPY => {},
            BLACKNESS => return fillRect(s, dr, pixels.fromRgb(s.f, s.lut(), 0)),
            WHITENESS => return fillRect(s, dr, pixels.fromRgb(s.f, s.lut(), 0xFFFFFF)),
            else => return DDERR_NORASTEROPHW,
        }
    }
    if (flags & DDBLT_ROTATIONANGLE != 0) return DDERR_NOROTATIONHW;
    if (flags & DDBLT_DDFX != 0) {
        const e = fx orelse return core.DDERR_INVALIDPARAMS;
        if (e.dwDDFX & (DDBLTFX_ROTATE90 | DDBLTFX_ROTATE270) != 0) return DDERR_NOROTATIONHW;
        mirror_x = e.dwDDFX & (DDBLTFX_MIRRORLEFTRIGHT | DDBLTFX_ROTATE180) != 0;
        mirror_y = e.dwDDFX & (DDBLTFX_MIRRORUPDOWN | DDBLTFX_ROTATE180) != 0;
    }
    const src = core.objOf(Surface, src_iface) orelse return core.DDERR_INVALIDPARAMS;
    const sr = if (src_rect) |r| r.* else src.bounds();
    if (!rectIn(sr, src.bounds())) return core.DDERR_INVALIDRECT;
    var b: pixels.Blit = .{ .dst_full = dr, .src = sr, .mirror_x = mirror_x, .mirror_y = mirror_y };
    if (flags & DDBLT_KEYSRCOVERRIDE != 0) {
        b.key_src = keyOf((fx orelse return core.DDERR_INVALIDPARAMS).ddckSrcColorkey);
    } else if (flags & DDBLT_KEYSRC != 0) b.key_src = src.keys.src;
    if (flags & DDBLT_KEYDESTOVERRIDE != 0) {
        b.key_dst = keyOf((fx orelse return core.DDERR_INVALIDPARAMS).ddckDestColorkey);
    } else if (flags & DDBLT_KEYDEST != 0) b.key_dst = s.keys.dest;
    var buf: [1]RECT = undefined;
    const list = clips(s, dr, &buf) orelse return core.DDERR_INVALIDRECT;
    return run(s, list, src, b);
}

// The blit, from a copy when the source overlaps a stretched or
// keyed destination of the same memory
pub fn run(s: *Surface, list: []const RECT, src: *Surface, b0: pixels.Blit) HRESULT {
    core.finish();
    if (s.f.zbuffer) core.d3d7.finishDepth(s);
    if (src.f.zbuffer) core.d3d7.finishDepth(src);
    var b = b0;
    var sv = src.view();
    var copy: ?[]align(16) u8 = null;
    defer if (copy) |m| a.free(m);
    if (s.f.kind == .dxt) {
        // DXT only to the same format and size:
        if (!s.f.same(src.f) or s.w != src.w or s.h != src.h) return core.DDERR_UNSUPPORTED;
        const n = s.pitch * s.f.rowsOf(@intCast(s.h));
        if (s.mem != src.mem) @memcpy(s.mem[0..n], src.mem[0..n]);
        changed(s, null);
        return core.DD_OK;
    }
    if (src.f.kind == .dxt) {
        const n: usize = @intCast(src.w * src.h);
        const m = a.alignedAlloc(u8, 16, n * 4) catch return core.DDERR_OUTOFMEMORY;
        copy = m;
        const texels: [*]u32 = @ptrCast(m.ptr);
        tx.convert(texels[0..n], src.w, src.h, src.mem, src.pitch, .{ .dxt = src.f.dxt }, null);
        sv = .{ .mem = m.ptr, .pitch = @as(usize, @intCast(src.w)) * 4, .w = src.w, .h = src.h, .f = .{ .bpp = 32, .r = 0xFF0000, .g = 0xFF00, .b = 0xFF, .alpha = 0xFF000000 }, .lut = sv.lut };
    }
    const plain = src.f.kind != .dxt and b.dst_full.width() == b.src.width() and b.dst_full.height() == b.src.height() and !b.mirror_x and !b.mirror_y and b.key_src == null and b.key_dst == null and s.f.same(src.f);
    if (copy == null and src.mem == s.mem and !plain and b.src.overlaps(b.dst_full)) {
        const bytes = src.f.bytes();
        const pitch = @as(usize, @intCast(b.src.width())) * bytes;
        const m = a.alignedAlloc(u8, 16, pitch * @as(usize, @intCast(b.src.height()))) catch return core.DDERR_OUTOFMEMORY;
        copy = m;
        var y: i32 = 0;
        while (y < b.src.height()) : (y += 1) {
            const from = sv.at(b.src.left, b.src.top + y);
            @memcpy(m[@as(usize, @intCast(y)) * pitch ..][0..pitch], from[0..pitch]);
        }
        sv = .{ .mem = m.ptr, .pitch = pitch, .w = b.src.width(), .h = b.src.height(), .f = src.f, .lut = sv.lut };
        b.src = .{ .right = b.src.width(), .bottom = b.src.height() };
    }
    const dv = s.view();
    for (list) |c| {
        const r = c.intersect(b.dst_full).intersect(s.bounds());
        if (!r.isEmpty()) pixels.blit(dv, r, sv, b);
    }
    changed(s, b.dst_full);
    return core.DD_OK;
}

fn bltFast(s: *Surface, x: DWORD, y: DWORD, src_iface: P, src_rect: ?*const RECT, flags: DWORD) HRESULT {
    if (s.clipper != null) return core.DDERR_BLTFASTCANTCLIP;
    const src = core.objOf(Surface, src_iface) orelse return core.DDERR_INVALIDPARAMS;
    const sr = if (src_rect) |r| r.* else src.bounds();
    if (!rectIn(sr, src.bounds())) return core.DDERR_INVALIDRECT;
    const xi: i32 = @bitCast(x);
    const yi: i32 = @bitCast(y);
    const dr: RECT = .{ .left = xi, .top = yi, .right = xi + sr.width(), .bottom = yi + sr.height() };
    if (!rectIn(dr, s.bounds())) return core.DDERR_INVALIDRECT;
    var b: pixels.Blit = .{ .dst_full = dr, .src = sr };
    if (flags & DDBLTFAST_SRCCOLORKEY != 0) b.key_src = src.keys.src;
    if (flags & DDBLTFAST_DESTCOLORKEY != 0) b.key_dst = s.keys.dest;
    const one = [1]RECT{dr};
    return run(s, &one, src, b);
}

// FLIPPING: the front's memory and its buffers' turned round
// (a target given: swapped with it), then shown at the next beat

fn swap(p: *Surface, q: *Surface) void {
    std.mem.swap([*]u8, &p.mem, &q.mem);
    std.mem.swap(?[]align(16) u8, &p.owned, &q.owned);
    std.mem.swap(usize, &p.pitch, &q.pitch);
}

fn flip(s: *Surface, target: P, flags: DWORD) HRESULT {
    if (s.front != null or s.next == null) return core.DDERR_NOTFLIPPABLE;
    if (s.locks > 0 or s.dc != 0) return core.DDERR_SURFACEBUSY;
    core.finish();
    if (core.objOf(Surface, target)) |t| {
        if (t.front != s) return core.DDERR_INVALIDPARAMS;
        swap(s, t);
    } else {
        // the next buffer's memory to each, the front's to the last:
        var prev = s;
        var b = s.next;
        while (b) |x| : (b = x.next) {
            swap(prev, x);
            prev = x;
        }
    }
    if (flags & DDFLIP_NOVSYNC == 0) {
        const n = (flags >> 24) & 0xF;
        draw.waitTicks(if (n >= 2 and n <= 4) n else 1);
    }
    changed(s, null);
    return core.DD_OK;
}

// PRIVATE DATA

fn freePrivate(p: Private) void {
    if (p.unknown) comRelease(@as(*align(1) const P, @ptrCast(p.data.ptr)).*);
    a.free(p.data);
}

fn comRelease(p: P) void {
    const o = p orelse return;
    const vt: *const [3]*const fn (P) callconv(cc) u32 = @ptrCast(@alignCast(@as(*const *const anyopaque, @ptrCast(@alignCast(o))).*));
    _ = vt[2](o);
}

fn comAddRef(p: P) void {
    const o = p orelse return;
    const vt: *const [3]*const fn (P) callconv(cc) u32 = @ptrCast(@alignCast(@as(*const *const anyopaque, @ptrCast(@alignCast(o))).*));
    _ = vt[1](o);
}

fn findPrivate(s: *Surface, id: GUID) ?usize {
    for (s.privates.items, 0..) |p, i| if (std.meta.eql(p.id, id)) return i;
    return null;
}

// THE CALLS (every version's)

const Self = core.Face(Surface);

fn queryInterface(s: *Surface, iid: ?*const GUID, out: ?*P) HRESULT {
    const o = out orelse return core.E_POINTER;
    o.* = null;
    if (core.eq(iid, core.IID_IDirectDrawGammaControl)) {
        s.refs += 1;
        o.* = &s.gamma_face;
        return core.DD_OK;
    }
    const v: u8 = if (core.eq(iid, core.IID_IUnknown) or core.eq(iid, core.IID_IDirectDrawSurface)) 1 else if (core.eq(iid, core.IID_IDirectDrawSurface2)) 2 else if (core.eq(iid, core.IID_IDirectDrawSurface3)) 3 else if (core.eq(iid, core.IID_IDirectDrawSurface4)) 4 else if (core.eq(iid, core.IID_IDirectDrawSurface7)) 7 else return core.E_NOINTERFACE;
    s.refs += 1;
    o.* = s.face(v);
    return core.DD_OK;
}

const Calls = struct {
    pub fn QueryInterface(f: *Self, iid: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
        return queryInterface(f.obj, iid, out);
    }
    pub fn AddRef(f: *Self) callconv(cc) u32 {
        return addRef(f.obj);
    }
    pub fn Release(f: *Self) callconv(cc) u32 {
        return release(f.obj);
    }
    pub fn AddAttachedSurface(f: *Self, other: P) callconv(cc) HRESULT {
        const s = f.obj;
        const t = core.objOf(Surface, other) orelse return core.DDERR_INVALIDPARAMS;
        if (t == s) return core.DDERR_CANNOTATTACHSURFACE;
        for (s.attached) |x| if (x == t) return core.DDERR_SURFACEALREADYATTACHED;
        for (&s.attached) |*x| if (x.* == null) {
            x.* = t;
            _ = addRef(t);
            return core.DD_OK;
        };
        return core.DDERR_CANNOTATTACHSURFACE;
    }
    pub fn AddOverlayDirtyRect(_: *Self, _: ?*const RECT) callconv(cc) HRESULT {
        return core.DDERR_NOOVERLAYHW;
    }
    pub fn Blt(f: *Self, dr: ?*const RECT, src: P, sr: ?*const RECT, flags: DWORD, fx: ?*align(1) const d.DDBLTFX) callconv(cc) HRESULT {
        return blt(f.obj, dr, src, sr, flags, fx);
    }
    pub fn BltBatch(_: *Self, _: ?*anyopaque, _: DWORD, _: DWORD) callconv(cc) HRESULT {
        return core.DDERR_UNSUPPORTED;
    }
    pub fn BltFast(f: *Self, x: DWORD, y: DWORD, src: P, sr: ?*const RECT, flags: DWORD) callconv(cc) HRESULT {
        return bltFast(f.obj, x, y, src, sr, flags);
    }
    pub fn DeleteAttachedSurface(f: *Self, _: DWORD, other: P) callconv(cc) HRESULT {
        const s = f.obj;
        if (other == null) {
            for (&s.attached) |*x| if (x.*) |t| if (t.part_of != s) {
                x.* = null;
                _ = release(t);
            };
            return core.DD_OK;
        }
        const t = core.objOf(Surface, other) orelse return core.DDERR_INVALIDPARAMS;
        if (t.front == s or t.part_of == s) return core.DDERR_CANNOTDETACHSURFACE;
        for (&s.attached) |*x| if (x.* == t) {
            x.* = null;
            _ = release(t);
            return core.DD_OK;
        };
        return core.DDERR_SURFACENOTATTACHED;
    }
    pub fn EnumOverlayZOrders(_: *Self, _: DWORD, _: P, _: ?*const anyopaque) callconv(cc) HRESULT {
        return core.DD_OK;
    }
    pub fn Flip(f: *Self, target: P, flags: DWORD) callconv(cc) HRESULT {
        return flip(f.obj, target, flags);
    }
    pub fn GetBltStatus(_: *Self, _: DWORD) callconv(cc) HRESULT {
        return core.DD_OK;
    }
    pub fn GetClipper(f: *Self, out: ?*P) callconv(cc) HRESULT {
        const o = out orelse return core.DDERR_INVALIDPARAMS;
        const c = f.obj.clipper orelse {
            o.* = null;
            return core.DDERR_NOCLIPPERATTACHED;
        };
        c.addRef();
        o.* = c.iface();
        return core.DD_OK;
    }
    pub fn GetColorKey(f: *Self, flags: DWORD, out: ?*d.DDCOLORKEY) callconv(cc) HRESULT {
        const o = out orelse return core.DDERR_INVALIDPARAMS;
        const k = f.obj.keys;
        const key = switch (flags) {
            DDCKEY_DESTBLT => k.dest,
            DDCKEY_SRCBLT => k.src,
            DDCKEY_DESTOVERLAY => k.dest_overlay,
            DDCKEY_SRCOVERLAY => k.src_overlay,
            else => return core.DDERR_INVALIDPARAMS,
        } orelse return core.DDERR_NOCOLORKEY;
        o.* = .{ .low = key.low, .high = key.high };
        return core.DD_OK;
    }
    pub fn GetDC(f: *Self, out: ?*HDC) callconv(cc) HRESULT {
        const o = out orelse return core.DDERR_INVALIDPARAMS;
        o.* = 0;
        const r = beginDc(f.obj);
        if (r == core.DD_OK) o.* = f.obj.dc;
        return r;
    }
    pub fn GetFlipStatus(_: *Self, _: DWORD) callconv(cc) HRESULT {
        return core.DD_OK;
    }
    pub fn GetOverlayPosition(_: *Self, x: ?*i32, y: ?*i32) callconv(cc) HRESULT {
        if (x) |p| p.* = 0;
        if (y) |p| p.* = 0;
        return core.DDERR_NOOVERLAYHW;
    }
    pub fn GetPalette(f: *Self, out: ?*P) callconv(cc) HRESULT {
        const o = out orelse return core.DDERR_INVALIDPARAMS;
        const p = f.obj.palette orelse {
            o.* = null;
            return core.DDERR_NOPALETTEATTACHED;
        };
        p.addRef();
        o.* = p.iface();
        return core.DD_OK;
    }
    pub fn GetPixelFormat(f: *Self, out: ?*align(1) d.DDPIXELFORMAT) callconv(cc) HRESULT {
        (out orelse return core.DDERR_INVALIDPARAMS).* = pixels.toPf(f.obj.f);
        return core.DD_OK;
    }
    pub fn GetSurfaceDesc(f: *Self, out: ?*align(1) d.DescHead) callconv(cc) HRESULT {
        return describe(f.obj, out orelse return core.DDERR_INVALIDPARAMS, null);
    }
    pub fn Initialize(_: *Self, _: P, _: ?*const anyopaque) callconv(cc) HRESULT {
        return core.DDERR_ALREADYINITIALIZED;
    }
    pub fn IsLost(_: *Self) callconv(cc) HRESULT {
        return core.DD_OK;
    }
    pub fn Lock(f: *Self, rect: ?*const RECT, out: ?*align(1) d.DescHead, flags: DWORD, _: usize) callconv(cc) HRESULT {
        const s = f.obj;
        const o = out orelse return core.DDERR_INVALIDPARAMS;
        const r = if (rect) |p| p.* else s.bounds();
        if (!rectIn(r, s.bounds())) return core.DDERR_INVALIDRECT;
        core.finish();
        if (s.f.zbuffer) core.d3d7.finishDepth(s);
        const at = if (s.f.kind == .dxt)
            s.mem + @as(usize, @intCast(@divTrunc(r.top, 4))) * s.pitch + @as(usize, @intCast(@divTrunc(r.left, 4))) * @as(usize, if (s.f.dxt == 1) 8 else 16)
        else
            s.view().at(r.left, r.top);
        const res = describe(s, o, at);
        if (res != core.DD_OK) return res;
        s.locks += 1;
        if (flags & DDLOCK_READONLY == 0) s.dirty = if (s.dirty) |x| x.hull(r) else r;
        return core.DD_OK;
    }
    pub fn ReleaseDC(f: *Self, hdc: HDC) callconv(cc) HRESULT {
        const s = f.obj;
        if (s.dc == 0 or hdc != s.dc) return core.DDERR_NODC;
        endDc(s, true);
        changed(s, null);
        return core.DD_OK;
    }
    pub fn Restore(_: *Self) callconv(cc) HRESULT {
        return core.DD_OK;
    }
    pub fn SetClipper(f: *Self, c: P) callconv(cc) HRESULT {
        const s = f.obj;
        const n = if (c == null) null else core.objOf(Clipper, c) orelse return core.DDERR_INVALIDPARAMS;
        if (n) |x| x.addRef();
        if (s.clipper) |old| _ = old.release();
        s.clipper = n;
        return core.DD_OK;
    }
    pub fn SetColorKey(f: *Self, flags: DWORD, key: ?*const d.DDCOLORKEY) callconv(cc) HRESULT {
        const s = f.obj;
        const k: ?pixels.Key = if (key) |p| .{ .low = p.low, .high = if (flags & DDCKEY_COLORSPACE != 0) @max(p.low, p.high) else p.low } else null;
        switch (flags & ~@as(DWORD, DDCKEY_COLORSPACE)) {
            DDCKEY_DESTBLT => s.keys.dest = k,
            DDCKEY_SRCBLT => {
                s.keys.src = k;
                s.unique +%= 1;
            },
            DDCKEY_DESTOVERLAY => s.keys.dest_overlay = k,
            DDCKEY_SRCOVERLAY => s.keys.src_overlay = k,
            else => return core.DDERR_INVALIDPARAMS,
        }
        return core.DD_OK;
    }
    pub fn SetOverlayPosition(_: *Self, _: i32, _: i32) callconv(cc) HRESULT {
        return core.DDERR_NOOVERLAYHW;
    }
    pub fn SetPalette(f: *Self, p: P) callconv(cc) HRESULT {
        const s = f.obj;
        const n = if (p == null) null else core.objOf(Palette, p) orelse return core.DDERR_INVALIDPARAMS;
        if (n != null and !s.f.paletted()) return core.DDERR_NOTPALETTIZED;
        if (n) |x| x.addRef();
        if (s.palette) |old| _ = old.release();
        s.palette = n;
        changed(s, null);
        return core.DD_OK;
    }
    pub fn Unlock(f: *Self, _: P) callconv(cc) HRESULT {
        const s = f.obj;
        if (s.locks == 0) return core.DDERR_NOTLOCKED;
        s.locks -= 1;
        if (s.locks > 0) return core.DD_OK;
        if (s.dirty) |r| changed(s, r);
        s.dirty = null;
        return core.DD_OK;
    }
    pub fn UpdateOverlay(_: *Self, _: ?*const RECT, _: P, _: ?*const RECT, _: DWORD, _: ?*const anyopaque) callconv(cc) HRESULT {
        return core.DDERR_NOOVERLAYHW;
    }
    pub fn UpdateOverlayDisplay(_: *Self, _: DWORD) callconv(cc) HRESULT {
        return core.DDERR_NOOVERLAYHW;
    }
    pub fn UpdateOverlayZOrder(_: *Self, _: DWORD, _: P) callconv(cc) HRESULT {
        return core.DDERR_NOOVERLAYHW;
    }
    pub fn PageLock(_: *Self, _: DWORD) callconv(cc) HRESULT {
        return core.DD_OK;
    }
    pub fn PageUnlock(_: *Self, _: DWORD) callconv(cc) HRESULT {
        return core.DD_OK;
    }
    pub fn SetSurfaceDesc(f: *Self, desc: ?*align(1) const d.DescHead, _: DWORD) callconv(cc) HRESULT {
        const s = f.obj;
        const x = desc orelse return core.DDERR_INVALIDPARAMS;
        _ = descSize(x.dwSize) orelse return core.DDERR_INVALIDPARAMS;
        if (s.isPrimary() or s.next != null or s.front != null) return DDERR_INVALIDSURFACETYPE;
        if (x.dwFlags & DDSD_LPSURFACE == 0 or x.lpSurface == null) return core.DDERR_INVALIDPARAMS;
        if (x.dwFlags & DDSD_PIXELFORMAT != 0) s.f = pixels.fromPf(&x.ddpfPixelFormat) orelse return core.DDERR_INVALIDPIXELFORMAT;
        if (x.dwFlags & DDSD_WIDTH != 0) s.w = @intCast(@min(x.dwWidth, 16384));
        if (x.dwFlags & DDSD_HEIGHT != 0) s.h = @intCast(@min(x.dwHeight, 16384));
        s.pitch = @as(usize, @intCast(s.w)) * s.f.bytes();
        useMemory(s, x);
        return core.DD_OK;
    }
    pub fn SetPrivateData(f: *Self, id: ?*const GUID, data: ?*const anyopaque, size: DWORD, flags: DWORD) callconv(cc) HRESULT {
        const s = f.obj;
        const g = (id orelse return core.DDERR_INVALIDPARAMS).*;
        const unknown = flags & DDSPD_IUNKNOWNPOINTER != 0;
        if (unknown and size != @sizeOf(P)) return core.DDERR_INVALIDPARAMS;
        const src: [*]const u8 = @ptrCast(data orelse return core.DDERR_INVALIDPARAMS);
        const copy = a.alloc(u8, size) catch return core.DDERR_OUTOFMEMORY;
        @memcpy(copy, src[0..size]);
        if (unknown) comAddRef(@as(*align(1) const P, @ptrCast(copy.ptr)).*);
        if (findPrivate(s, g)) |i| {
            freePrivate(s.privates.items[i]);
            s.privates.items[i] = .{ .id = g, .data = copy, .unknown = unknown };
            return core.DD_OK;
        }
        s.privates.append(a, .{ .id = g, .data = copy, .unknown = unknown }) catch {
            freePrivate(.{ .id = g, .data = copy, .unknown = unknown });
            return core.DDERR_OUTOFMEMORY;
        };
        return core.DD_OK;
    }
    pub fn GetPrivateData(f: *Self, id: ?*const GUID, out: ?*anyopaque, size: ?*DWORD) callconv(cc) HRESULT {
        const s = f.obj;
        const sz = size orelse return core.DDERR_INVALIDPARAMS;
        const i = findPrivate(s, (id orelse return core.DDERR_INVALIDPARAMS).*) orelse return core.DDERR_NOTFOUND;
        const p = s.privates.items[i];
        if (out == null or sz.* < p.data.len) {
            sz.* = @intCast(p.data.len);
            return core.DDERR_MOREDATA;
        }
        const dst: [*]u8 = @ptrCast(out.?);
        @memcpy(dst[0..p.data.len], p.data);
        sz.* = @intCast(p.data.len);
        return core.DD_OK;
    }
    pub fn FreePrivateData(f: *Self, id: ?*const GUID) callconv(cc) HRESULT {
        const s = f.obj;
        const i = findPrivate(s, (id orelse return core.DDERR_INVALIDPARAMS).*) orelse return core.DDERR_NOTFOUND;
        freePrivate(s.privates.orderedRemove(i));
        return core.DD_OK;
    }
    pub fn GetUniquenessValue(f: *Self, out: ?*DWORD) callconv(cc) HRESULT {
        (out orelse return core.DDERR_INVALIDPARAMS).* = f.obj.unique;
        return core.DD_OK;
    }
    pub fn ChangeUniquenessValue(f: *Self) callconv(cc) HRESULT {
        f.obj.unique +%= 1;
        return core.DD_OK;
    }
    pub fn SetPriority(f: *Self, p: DWORD) callconv(cc) HRESULT {
        f.obj.priority = p;
        return core.DD_OK;
    }
    pub fn GetPriority(f: *Self, out: ?*DWORD) callconv(cc) HRESULT {
        (out orelse return core.DDERR_INVALIDPARAMS).* = f.obj.priority;
        return core.DD_OK;
    }
    pub fn SetLOD(f: *Self, l: DWORD) callconv(cc) HRESULT {
        f.obj.lod = l;
        return core.DD_OK;
    }
    pub fn GetLOD(f: *Self, out: ?*DWORD) callconv(cc) HRESULT {
        (out orelse return core.DDERR_INVALIDPARAMS).* = f.obj.lod;
        return core.DD_OK;
    }
};

// A version's own calls: its caps (DDSCAPS, DDSCAPS2), descriptions
// and the surfaces it gives (of its version)
fn Ver(comptime v: u8) type {
    const two = v >= 4;
    return struct {
        pub fn GetAttachedSurface(f: *Self, caps: ?*align(4) const anyopaque, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return core.DDERR_INVALIDPARAMS;
            o.* = null;
            const words: [*]const DWORD = @ptrCast(caps orelse return core.DDERR_INVALIDPARAMS);
            const want = words[0];
            const want2 = if (two) words[1] & (cube_faces | DDSCAPS2_CUBEMAP) else 0;
            const s = f.obj;
            const found = blk: {
                if (s.next) |n| if (n.caps & want == want) break :blk n;
                // the last back buffer's next: the front:
                if (s.front) |fr| if (s.next == null and fr.caps & want == want) break :blk fr;
                for (s.attached) |x| if (x) |t| if (t.caps & want == want and t.caps2 & want2 == want2) {
                    if (want2 & cube_faces != 0 or !isFace(t)) break :blk t;
                };
                return core.DDERR_NOTFOUND;
            };
            _ = addRef(found);
            o.* = found.face(v);
            return core.DD_OK;
        }
        pub fn GetCaps(f: *Self, out: ?*anyopaque) callconv(cc) HRESULT {
            const o = out orelse return core.DDERR_INVALIDPARAMS;
            if (two) {
                const c: *align(1) d.DDSCAPS2 = @ptrCast(o);
                c.* = .{ .dwCaps = f.obj.caps, .dwCaps2 = f.obj.caps2 };
            } else {
                const c: *align(1) DWORD = @ptrCast(o);
                c.* = f.obj.caps;
            }
            return core.DD_OK;
        }
        pub fn EnumAttachedSurfaces(f: *Self, ctx: P, cb: ?EnumCallback) callconv(cc) HRESULT {
            const fun = cb orelse return core.DDERR_INVALIDPARAMS;
            const s = f.obj;
            if (s.next) |n| if (enumOne(n, v, ctx, fun) == DDENUMRET_CANCEL) return core.DD_OK;
            for (s.attached) |x| if (x) |t| if (enumOne(t, v, ctx, fun) == DDENUMRET_CANCEL) return core.DD_OK;
            return core.DD_OK;
        }
        pub fn GetDDInterface(f: *Self, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return core.DDERR_INVALIDPARAMS;
            f.obj.dd.refs += 1;
            o.* = f.obj.dd.face(if (v < 4) 1 else v);
            return core.DD_OK;
        }
    };
}

// THE GAMMA CONTROL: the device's ramp, applied as the primary shows

const Gamma = struct {
    pub fn QueryInterface(f: *Self, iid: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
        return queryInterface(f.obj, iid, out);
    }
    pub fn AddRef(f: *Self) callconv(cc) u32 {
        return addRef(f.obj);
    }
    pub fn Release(f: *Self) callconv(cc) u32 {
        return release(f.obj);
    }
    pub fn GetGammaRamp(f: *Self, _: DWORD, out: ?*align(1) d.DDGAMMARAMP) callconv(cc) HRESULT {
        const o = out orelse return core.DDERR_INVALIDPARAMS;
        if (f.obj.dd.gamma) |g| {
            o.* = g;
            return core.DD_OK;
        }
        for (0..256) |i| {
            const x: u16 = @intCast(i * 257);
            o.red[i] = x;
            o.green[i] = x;
            o.blue[i] = x;
        }
        return core.DD_OK;
    }
    pub fn SetGammaRamp(f: *Self, _: DWORD, in: ?*align(1) const d.DDGAMMARAMP) callconv(cc) HRESULT {
        const x = f.obj.dd;
        const g = (in orelse return core.DDERR_INVALIDPARAMS).*;
        var plain = true;
        for (0..256) |i| {
            const k: u16 = @intCast(i);
            if (g.red[i] >> 8 != k or g.green[i] >> 8 != k or g.blue[i] >> 8 != k) plain = false;
        }
        x.gamma = if (plain) null else g;
        if (x.primary) |p| show(p, null);
        return core.DD_OK;
    }
};

// THE VTABLES

const names1 = [_][]const u8{ "QueryInterface", "AddRef", "Release", "AddAttachedSurface", "AddOverlayDirtyRect", "Blt", "BltBatch", "BltFast", "DeleteAttachedSurface", "EnumAttachedSurfaces", "EnumOverlayZOrders", "Flip", "GetAttachedSurface", "GetBltStatus", "GetCaps", "GetClipper", "GetColorKey", "GetDC", "GetFlipStatus", "GetOverlayPosition", "GetPalette", "GetPixelFormat", "GetSurfaceDesc", "Initialize", "IsLost", "Lock", "ReleaseDC", "Restore", "SetClipper", "SetColorKey", "SetOverlayPosition", "SetPalette", "Unlock", "UpdateOverlay", "UpdateOverlayDisplay", "UpdateOverlayZOrder" };
const names2 = names1 ++ [_][]const u8{ "GetDDInterface", "PageLock", "PageUnlock" };
const names3 = names2 ++ [_][]const u8{"SetSurfaceDesc"};
const names4 = names3 ++ [_][]const u8{ "SetPrivateData", "GetPrivateData", "FreePrivateData", "GetUniquenessValue", "ChangeUniquenessValue" };
const names7 = names4 ++ [_][]const u8{ "SetPriority", "GetPriority", "SetLOD", "GetLOD" };

const vt1 = core.vtable(&names1, .{ Ver(1), Calls });
const vt2 = core.vtable(&names2, .{ Ver(2), Calls });
const vt3 = core.vtable(&names3, .{ Ver(3), Calls });
const vt4 = core.vtable(&names4, .{ Ver(4), Calls });
const vt7 = core.vtable(&names7, .{ Ver(7), Calls });
const vt_gamma = core.vtable(&.{ "QueryInterface", "AddRef", "Release", "GetGammaRamp", "SetGammaRamp" }, .{Gamma});
