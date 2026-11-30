// GRAPHICS: a DC's picture or a bitmap's drawn on through the world,
// page and DPI transforms; shapes filled by brushes and outlined by
// pens, images drawn; clip, modes, saved states
const std = @import("std");
const zdos = @import("zdos");
const T = zdos.gdiplus_api;
const core = @import("../gdiplus.zig");
const geom = @import("geom.zig");
const raster = @import("raster.zig");
const paint = @import("paint.zig");
const stroke = @import("stroke.zig");
const region = @import("region.zig");
const image = @import("image.zig");
const cc = core.cc;
const a = core.a;
const Status = T.Status;
const P = T.P;
const PP = T.PP;
const PointF = T.PointF;
const Matrix = geom.Matrix;
const Pixels = zdos.gdi.Region;
const Rect = zdos.gdi.Rect;

const State = struct {
    world: Matrix = .{},
    unit: i32 = 1, // UnitDisplay
    scale: f32 = 1,
    smoothing: i32 = 0,
    interpolation: i32 = 7, // HighQualityBicubic's place: bilinear here
    pixel_offset: i32 = 0,
    compositing: i32 = 0, // SourceOver
    quality: i32 = 0,
    text_hint: i32 = 0,
    contrast: u32 = 4,
    origin: T.Point = .{ .X = 0, .Y = 0 },
    clip: ?Pixels = null, // device; none: everything
};

pub const Graphics = struct {
    hdc: usize = 0,
    img: ?*image.Image = null,
    dpi: f32 = 96,
    st: State = .{},
    saved: std.ArrayListUnmanaged(struct { id: u32, st: State }) = .empty,
    next_id: u32 = 1,
    // GetDC's on a bitmap: a memory DC over a copy
    dc_bitmap: usize = 0,
    dc_old: usize = 0,
    dc: usize = 0,
    abort: ?*anyopaque = null, // GdiplusAbort, kept

    pub fn deinit(g: *Graphics) void {
        if (g.st.clip) |*c| c.deinit();
        for (g.saved.items) |*s| if (s.st.clip) |*c| c.deinit();
        g.saved.deinit(a);
    }

    // Page units to pixels (UnitWorld and Display: one)
    fn unitScale(g: *const Graphics) f32 {
        return switch (g.st.unit) {
            3 => g.dpi / 72, // point
            4 => g.dpi, // inch
            5 => g.dpi / 300, // document
            6 => g.dpi / 25.4, // millimetre
            else => 1,
        };
    }

    // World to device pixels; with the pixel offset: GDI+'s default
    // puts pixel centres on whole numbers, the filler at .5
    pub fn toDevice(g: *const Graphics, offset: bool) Matrix {
        const k = g.unitScale() * g.st.scale;
        var m = g.st.world.then(Matrix.scaling(k, k));
        const half = g.st.pixel_offset == 2 or g.st.pixel_offset == 4;
        if (offset and !half) m = m.then(Matrix.translation(0.5, 0.5));
        return m;
    }

    fn aa(g: *const Graphics) bool {
        return g.st.smoothing == 2 or g.st.smoothing == 4 or g.st.smoothing == 5;
    }
};

pub fn of(p: P) ?*Graphics {
    return core.of(Graphics, p);
}

// THE TARGET: pixels, and the clip as device rectangles

const Ready = struct {
    t: paint.Target,
    ox: i32 = 0, // the device origin in the picture
    oy: i32 = 0,
    clips: std.ArrayListUnmanaged(Rect) = .empty,

    fn deinit(r: *Ready) void {
        r.clips.deinit(a);
    }
};

fn ready(g: *Graphics) ?Ready {
    var r: Ready = undefined;
    var dc_clip: []const Rect = &.{};
    if (g.img) |img| {
        r = .{ .t = img.target() orelse return null };
        dc_clip = &.{.{ .left = 0, .top = 0, .right = img.width, .bottom = img.height }};
    } else {
        const gd = core.G() orelse return null;
        var s: zdos.win32.DcSetup = undefined;
        if (gd.zdos_gdi_dc_target(g.hdc, &s) == 0) return null;
        r = .{
            .t = .{ .base = @ptrFromInt(s.pixels), .stride = @as(isize, s.stride) * 4, .width = s.width, .height = s.height, .format = paint.format_dc },
            .ox = s.ox,
            .oy = s.oy,
        };
        dc_clip = @as([*]const Rect, @ptrCast(s.clip))[0..s.clip_count];
    }
    // the DC's clip and the graphics' (device, moved to the picture):
    for (dc_clip) |c| {
        if (g.st.clip) |*gc| {
            for (gc.items()) |q| {
                const x = q.offset(r.ox, r.oy).intersect(c);
                if (!x.isEmpty()) r.clips.append(a, x) catch return null;
            }
        } else r.clips.append(a, c) catch return null;
    }
    return r;
}

const Emit = struct {
    t: *const paint.Target,
    s: *const paint.Sampler,
    copy: bool,
};

fn emit(e: Emit, y: i32, x: i32, cov: []const f32) void {
    paint.paintSpan(e.t, e.s, y, x, cov, e.copy, 1);
}

fn boundsOf(f: *const geom.Flat) ?raster.Box {
    var lo: PointF = .{ .X = std.math.inf(f32), .Y = std.math.inf(f32) };
    var hi: PointF = .{ .X = -std.math.inf(f32), .Y = -std.math.inf(f32) };
    for (f.polys.items) |p| for (p.pts.items) |q| {
        lo = .{ .X = @min(lo.X, q.X), .Y = @min(lo.Y, q.Y) };
        hi = .{ .X = @max(hi.X, q.X), .Y = @max(hi.Y, q.Y) };
    };
    if (!std.math.isFinite(lo.X + lo.Y + hi.X + hi.Y)) return null;
    const lim: f32 = 1 << 24;
    return .{
        .x0 = @intFromFloat(@floor(std.math.clamp(lo.X, -lim, lim)) - 1),
        .y0 = @intFromFloat(@floor(std.math.clamp(lo.Y, -lim, lim)) - 1),
        .x1 = @intFromFloat(@ceil(std.math.clamp(hi.X, -lim, lim)) + 1),
        .y1 = @intFromFloat(@ceil(std.math.clamp(hi.Y, -lim, lim)) + 1),
    };
}

// A flattened shape (device, the picture's origin added) filled
fn fillFlat(g: *Graphics, f: *geom.Flat, winding: bool, b: *paint.Brush, aa: bool) Status {
    var r = ready(g) orelse return T.GenericError;
    defer r.deinit();
    for (f.polys.items) |*p| for (p.pts.items) |*q| {
        q.X += @floatFromInt(r.ox);
        q.Y += @floatFromInt(r.oy);
    };
    const bb = boundsOf(f) orelse return T.Ok;
    // the brush in device space (the picture's origin too):
    const dev = g.toDevice(true).then(Matrix.translation(@floatFromInt(r.ox), @floatFromInt(r.oy)));
    const s = paint.Sampler.init(b, dev);
    const e: Emit = .{ .t = &r.t, .s = &s, .copy = g.st.compositing == 1 };
    for (r.clips.items) |c| {
        const box: raster.Box = .{ .x0 = @max(c.left, bb.x0), .y0 = @max(c.top, bb.y0), .x1 = @min(c.right, bb.x1), .y1 = @min(c.bottom, bb.y1) };
        raster.fill(f, winding, aa, box, e, emit) catch return T.OutOfMemory;
    }
    return T.Ok;
}

fn fillPathWith(g: *Graphics, p: *const geom.Path, b: *paint.Brush) Status {
    var f = geom.flatten(p, g.toDevice(true), 0.2) catch return T.OutOfMemory;
    defer f.deinit();
    return fillFlat(g, &f, p.winding, b, g.aa());
}

fn drawPathWith(g: *Graphics, p: *const geom.Path, pen: *stroke.Pen) Status {
    const m = g.toDevice(true);
    var f = geom.flatten(p, m, 0.2) catch return T.OutOfMemory;
    defer f.deinit();
    // UnitPixel pens: as wide in pixels whatever the world
    const scale = if (pen.unit == 2) 1 else m.scale();
    var o = stroke.outline(&f, pen, scale) catch return T.OutOfMemory;
    defer stroke.free(&o);
    var of_ = stroke.asFlat(&o) catch return T.OutOfMemory;
    defer of_.deinit();
    return fillFlat(g, &of_, true, &pen.brush, g.aa());
}

// A shape built into a path, then drawn or filled
fn shape(g: P, pen_or_brush: P, comptime fill: bool, builder: anytype) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    var p: geom.Path = .{};
    defer p.deinit();
    builder.build(&p) catch return T.OutOfMemory;
    if (fill) {
        const b = core.of(paint.Brush, pen_or_brush) orelse return T.InvalidParameter;
        return fillPathWith(gr, &p, b);
    }
    const pen = core.of(stroke.Pen, pen_or_brush) orelse return T.InvalidParameter;
    return drawPathWith(gr, &p, pen);
}

fn fi(v: i32) f32 {
    return @floatFromInt(v);
}

// CREATING AND DELETING

pub fn GdipCreateFromHDC(hdc: usize, out: PP) callconv(cc) Status {
    if (hdc == 0) return T.OutOfMemory;
    const gd = core.G() orelse return T.GenericError;
    var s: zdos.win32.DcSetup = undefined;
    if (gd.zdos_gdi_dc_target(hdc, &s) == 0) return T.OutOfMemory;
    return core.give(out, core.new(Graphics, .{ .hdc = hdc, .dpi = @floatFromInt(if (s.dpi == 0) 96 else s.dpi) }) catch return T.OutOfMemory);
}

pub fn GdipCreateFromHDC2(hdc: usize, _: usize, out: PP) callconv(cc) Status {
    return GdipCreateFromHDC(hdc, out);
}

// A window's: its DC (GetDC), kept for the graphics' life
pub fn GdipCreateFromHWND(hwnd: usize, out: PP) callconv(cc) Status {
    const u = core.U() orelse return T.GenericError;
    const dc = u.GetDC(hwnd);
    if (dc == 0) return T.OutOfMemory;
    return GdipCreateFromHDC(dc, out);
}

pub fn GdipCreateFromHWNDICM(hwnd: usize, out: PP) callconv(cc) Status {
    return GdipCreateFromHWND(hwnd, out);
}

pub fn GdipGetImageGraphicsContext(img: P, out: PP) callconv(cc) Status {
    const i = core.of(image.Image, img) orelse return T.InvalidParameter;
    if (i.target() == null) return T.OutOfMemory; // indexed: as GDI+
    return core.give(out, core.new(Graphics, .{ .img = i, .dpi = i.dpi_x }) catch return T.OutOfMemory);
}

pub fn GdipDeleteGraphics(g: P) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    gr.deinit();
    a.destroy(gr);
    return T.Ok;
}

// Drawing is done at once: nothing to flush
pub fn GdipFlush(g: P, _: i32) callconv(cc) Status {
    _ = of(g) orelse return T.InvalidParameter;
    return T.Ok;
}

// The DC: a DC's own; a bitmap's: a memory DC over a 32-bit copy,
// copied back at ReleaseDC
pub fn GdipGetDC(g: P, out: ?*usize) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const o = out orelse return T.InvalidParameter;
    if (gr.img == null) {
        o.* = gr.hdc;
        return T.Ok;
    }
    if (gr.dc != 0) return T.ObjectBusy;
    const img = gr.img.?;
    const gd = core.G() orelse return T.GenericError;
    var bi = std.mem.zeroes(zdos.gdi_api.BITMAPINFOHEADER);
    bi.biSize = @sizeOf(zdos.gdi_api.BITMAPINFOHEADER);
    bi.biWidth = img.width;
    bi.biHeight = -img.height;
    bi.biPlanes = 1;
    bi.biBitCount = 32;
    var bits: ?*anyopaque = null;
    const hbm = gd.CreateDIBSection(0, @ptrCast(&bi), 0, &bits, null, 0);
    if (hbm == 0 or bits == null) return T.OutOfMemory;
    const px: [*]u32 = @ptrCast(@alignCast(bits.?));
    var y: i32 = 0;
    while (y < img.height) : (y += 1) {
        var x: i32 = 0;
        while (x < img.width) : (x += 1) px[@intCast(y * img.width + x)] = paint.unpremul(img.get(x, y)) & 0xFFFFFF;
    }
    const dc = gd.CreateCompatibleDC(0);
    gr.dc_old = gd.SelectObject(dc, hbm);
    gr.dc_bitmap = hbm;
    gr.dc = dc;
    o.* = dc;
    return T.Ok;
}

pub fn GdipReleaseDC(g: P, hdc: usize) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    if (gr.img == null) return if (hdc == gr.hdc) T.Ok else T.InvalidParameter;
    if (gr.dc == 0 or hdc != gr.dc) return T.InvalidParameter;
    const gd = core.G() orelse return T.GenericError;
    const img = gr.img.?;
    var s: [64]u8 align(8) = undefined;
    if (gd.zdos_gdi_bitmap_surface(gr.dc_bitmap, &s) != 0) {
        const surf: *const zdos.gdi.Surface = @ptrCast(@alignCast(&s));
        var y: i32 = 0;
        while (y < img.height) : (y += 1) {
            var x: i32 = 0;
            while (x < img.width) : (x += 1) {
                const at: usize = @intCast(if (surf.stride < 0) (surf.height - 1 - y) * -surf.stride + x else y * surf.stride + x);
                img.set(x, y, surf.pixels[at] | 0xFF000000);
            }
        }
    }
    _ = gd.SelectObject(gr.dc, gr.dc_old);
    _ = gd.DeleteDC(gr.dc);
    _ = gd.DeleteObject(gr.dc_bitmap);
    gr.dc = 0;
    return T.Ok;
}

// MODES

fn setter(comptime field: []const u8) fn (P, i32) callconv(cc) Status {
    return struct {
        fn f(g: P, v: i32) callconv(cc) Status {
            @field((of(g) orelse return T.InvalidParameter).st, field) = v;
            return T.Ok;
        }
    }.f;
}

fn getter(comptime field: []const u8) fn (P, ?*i32) callconv(cc) Status {
    return struct {
        fn f(g: P, out: ?*i32) callconv(cc) Status {
            (out orelse return T.InvalidParameter).* = @field((of(g) orelse return T.InvalidParameter).st, field);
            return T.Ok;
        }
    }.f;
}

pub const GdipSetSmoothingMode = setter("smoothing");
pub const GdipGetSmoothingMode = getter("smoothing");
pub const GdipSetInterpolationMode = setter("interpolation");
pub const GdipGetInterpolationMode = getter("interpolation");
pub const GdipSetPixelOffsetMode = setter("pixel_offset");
pub const GdipGetPixelOffsetMode = getter("pixel_offset");
pub const GdipSetCompositingMode = setter("compositing");
pub const GdipGetCompositingMode = getter("compositing");
pub const GdipSetCompositingQuality = setter("quality");
pub const GdipGetCompositingQuality = getter("quality");
pub const GdipSetTextRenderingHint = setter("text_hint");
pub const GdipGetTextRenderingHint = getter("text_hint");
pub const GdipSetPageUnit = setter("unit");
pub const GdipGetPageUnit = getter("unit");

pub fn GdipSetTextContrast(g: P, v: u32) callconv(cc) Status {
    (of(g) orelse return T.InvalidParameter).st.contrast = v;
    return T.Ok;
}

pub fn GdipGetTextContrast(g: P, out: ?*u32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(g) orelse return T.InvalidParameter).st.contrast;
    return T.Ok;
}

pub fn GdipSetPageScale(g: P, s: f32) callconv(cc) Status {
    if (s <= 0) return T.InvalidParameter;
    (of(g) orelse return T.InvalidParameter).st.scale = s;
    return T.Ok;
}

pub fn GdipGetPageScale(g: P, out: ?*f32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(g) orelse return T.InvalidParameter).st.scale;
    return T.Ok;
}

pub fn GdipResetPageTransform(g: P) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    gr.st.unit = 1;
    gr.st.scale = 1;
    return T.Ok;
}

pub fn GdipGraphicsSetAbort(g: P, abort: ?*anyopaque) callconv(cc) Status {
    (of(g) orelse return T.InvalidParameter).abort = abort;
    return T.Ok;
}

// Comments go to metafiles only
pub fn GdipComment(g: P, _: u32, _: ?[*]const u8) callconv(cc) Status {
    _ = of(g) orelse return T.InvalidParameter;
    return T.Ok;
}

pub fn GdipSetRenderingOrigin(g: P, x: i32, y: i32) callconv(cc) Status {
    (of(g) orelse return T.InvalidParameter).st.origin = .{ .X = x, .Y = y };
    return T.Ok;
}

pub fn GdipGetRenderingOrigin(g: P, x: ?*i32, y: ?*i32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    (x orelse return T.InvalidParameter).* = gr.st.origin.X;
    (y orelse return T.InvalidParameter).* = gr.st.origin.Y;
    return T.Ok;
}

pub fn GdipGetDpiX(g: P, out: ?*f32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (of(g) orelse return T.InvalidParameter).dpi;
    return T.Ok;
}

pub fn GdipGetDpiY(g: P, out: ?*f32) callconv(cc) Status {
    return GdipGetDpiX(g, out);
}

// Halftone palettes: the screen is true colour, none needed
pub fn GdipCreateHalftonePalette() callconv(cc) usize {
    const gd = core.G() orelse return 0;
    return gd.CreateHalftonePalette(0);
}

pub fn GdipGetNearestColor(g: P, c: ?*T.ARGB) callconv(cc) Status {
    _ = of(g) orelse return T.InvalidParameter;
    _ = c orelse return T.InvalidParameter;
    return T.Ok;
}

// TRANSFORMS

fn world(g: P) ?*Matrix {
    return &(of(g) orelse return null).st.world;
}

pub fn GdipSetWorldTransform(g: P, m: P) callconv(cc) Status {
    (world(g) orelse return T.InvalidParameter).* = (core.of(Matrix, m) orelse return T.InvalidParameter).*;
    return T.Ok;
}

pub fn GdipGetWorldTransform(g: P, m: P) callconv(cc) Status {
    (core.of(Matrix, m) orelse return T.InvalidParameter).* = (world(g) orelse return T.InvalidParameter).*;
    return T.Ok;
}

pub fn GdipResetWorldTransform(g: P) callconv(cc) Status {
    (world(g) orelse return T.InvalidParameter).* = .{};
    return T.Ok;
}

pub fn GdipMultiplyWorldTransform(g: P, m: P, order: i32) callconv(cc) Status {
    (world(g) orelse return T.InvalidParameter).combine((core.of(Matrix, m) orelse return T.InvalidParameter).*, order);
    return T.Ok;
}

pub fn GdipTranslateWorldTransform(g: P, dx: f32, dy: f32, order: i32) callconv(cc) Status {
    (world(g) orelse return T.InvalidParameter).combine(Matrix.translation(dx, dy), order);
    return T.Ok;
}

pub fn GdipScaleWorldTransform(g: P, sx: f32, sy: f32, order: i32) callconv(cc) Status {
    (world(g) orelse return T.InvalidParameter).combine(Matrix.scaling(sx, sy), order);
    return T.Ok;
}

pub fn GdipRotateWorldTransform(g: P, deg: f32, order: i32) callconv(cc) Status {
    (world(g) orelse return T.InvalidParameter).combine(Matrix.rotation(deg), order);
    return T.Ok;
}

// Points between spaces: CoordinateSpaceWorld 0, Page 1, Device 2
fn spaceMatrix(gr: *const Graphics, space: i32) Matrix {
    const k = gr.unitScale() * gr.st.scale;
    return switch (space) {
        0 => .{},
        1 => gr.st.world,
        else => gr.st.world.then(Matrix.scaling(k, k)),
    };
}

pub fn GdipTransformPoints(g: P, to: i32, from: i32, pts: ?[*]PointF, n: i32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    if (n <= 0) return T.InvalidParameter;
    const inv = spaceMatrix(gr, to).invert() orelse return T.InvalidParameter;
    const m = spaceMatrix(gr, from).then(inv);
    for ((pts orelse return T.InvalidParameter)[0..@intCast(n)]) |*p| p.* = m.apply(p.*);
    return T.Ok;
}

pub fn GdipTransformPointsI(g: P, to: i32, from: i32, pts: ?[*]T.Point, n: i32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    if (n <= 0) return T.InvalidParameter;
    const inv = spaceMatrix(gr, to).invert() orelse return T.InvalidParameter;
    const m = spaceMatrix(gr, from).then(inv);
    for ((pts orelse return T.InvalidParameter)[0..@intCast(n)]) |*p| {
        const q = m.apply(.{ .X = fi(p.X), .Y = fi(p.Y) });
        p.* = .{ .X = @intFromFloat(@round(q.X)), .Y = @intFromFloat(@round(q.Y)) };
    }
    return T.Ok;
}

// SAVED STATES and containers (a container: a state saved, its
// transform the default)

pub fn GdipSaveGraphics(g: P, out: ?*u32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    var st = gr.st;
    if (gr.st.clip) |*c| {
        var copy = Pixels.init(a);
        copy.copyFrom(c) catch return T.OutOfMemory;
        st.clip = copy;
    }
    const id = gr.next_id;
    gr.next_id += 1;
    gr.saved.append(a, .{ .id = id, .st = st }) catch return T.OutOfMemory;
    (out orelse return T.InvalidParameter).* = id;
    return T.Ok;
}

pub fn GdipRestoreGraphics(g: P, id: u32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    var i = gr.saved.items.len;
    while (i > 0) {
        i -= 1;
        if (gr.saved.items[i].id != id) continue;
        if (gr.st.clip) |*c| c.deinit();
        gr.st = gr.saved.items[i].st;
        // those saved after it go too:
        for (gr.saved.items[i + 1 ..]) |*s| if (s.st.clip) |*c| c.deinit();
        gr.saved.shrinkRetainingCapacity(i);
        return T.Ok;
    }
    return T.Ok;
}

pub fn GdipBeginContainer2(g: P, out: ?*u32) callconv(cc) Status {
    return GdipSaveGraphics(g, out);
}

pub fn GdipBeginContainer(g: P, dst: ?*const T.RectF, src: ?*const T.RectF, unit: i32, out: ?*u32) callconv(cc) Status {
    const s = GdipSaveGraphics(g, out);
    if (s != T.Ok) return s;
    const gr = of(g).?;
    const d = dst orelse return T.Ok;
    const r = src orelse return T.Ok;
    _ = unit;
    if (r.Width == 0 or r.Height == 0) return T.InvalidParameter;
    const m = Matrix.translation(-r.X, -r.Y).then(Matrix.scaling(d.Width / r.Width, d.Height / r.Height)).then(Matrix.translation(d.X, d.Y));
    gr.st.world = m.then(gr.st.world);
    return T.Ok;
}

pub fn GdipBeginContainerI(g: P, dst: ?*const T.Rect, src: ?*const T.Rect, unit: i32, out: ?*u32) callconv(cc) Status {
    const d = dst orelse return T.InvalidParameter;
    const r = src orelse return T.InvalidParameter;
    const df: T.RectF = .{ .X = fi(d.X), .Y = fi(d.Y), .Width = fi(d.Width), .Height = fi(d.Height) };
    const rf: T.RectF = .{ .X = fi(r.X), .Y = fi(r.Y), .Width = fi(r.Width), .Height = fi(r.Height) };
    return GdipBeginContainer(g, &df, &rf, unit, out);
}

pub fn GdipEndContainer(g: P, id: u32) callconv(cc) Status {
    return GdipRestoreGraphics(g, id);
}

// CLIPPING: in device pixels, set through the transform of the time

fn setClipPixels(gr: *Graphics, px: *Pixels, mode: i32) Status {
    if (mode == region.replace or gr.st.clip == null and mode == region.intersect) {
        if (gr.st.clip) |*c| c.deinit();
        gr.st.clip = px.*;
        return T.Ok;
    }
    defer px.deinit();
    if (gr.st.clip == null) {
        var all = Pixels.init(a);
        all.set(region.everything) catch return T.OutOfMemory;
        gr.st.clip = all;
    }
    region.apply(&gr.st.clip.?, mode, px, region.everything) catch return T.OutOfMemory;
    return T.Ok;
}

fn clipShape(g: P, s: region.Shape, mode: i32) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    var r = region.Region.init(s) catch return T.OutOfMemory;
    defer r.deinit();
    var px = r.pixels(gr.toDevice(false), region.everything) catch return T.OutOfMemory;
    return setClipPixels(gr, &px, mode);
}

pub fn GdipSetClipRect(g: P, x: f32, y: f32, w: f32, h: f32, mode: i32) callconv(cc) Status {
    return clipShape(g, .{ .rect = .{ .X = x, .Y = y, .Width = w, .Height = h } }, mode);
}

pub fn GdipSetClipRectI(g: P, x: i32, y: i32, w: i32, h: i32, mode: i32) callconv(cc) Status {
    return GdipSetClipRect(g, fi(x), fi(y), fi(w), fi(h), mode);
}

pub fn GdipSetClipPath(g: P, p: P, mode: i32) callconv(cc) Status {
    const q = core.of(geom.Path, p) orelse return T.InvalidParameter;
    const gr = of(g) orelse return T.InvalidParameter;
    var c = q.clone() catch return T.OutOfMemory;
    defer c.deinit();
    var r = region.Region.init(.{ .path = c.clone() catch return T.OutOfMemory }) catch return T.OutOfMemory;
    defer r.deinit();
    var px = r.pixels(gr.toDevice(false), region.everything) catch return T.OutOfMemory;
    return setClipPixels(gr, &px, mode);
}

pub fn GdipSetClipRegion(g: P, rg: P, mode: i32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const r = core.of(region.Region, rg) orelse return T.InvalidParameter;
    if (r.isInfinite() and mode == region.replace) return GdipResetClip(g);
    var px = r.pixels(gr.toDevice(false), region.everything) catch return T.OutOfMemory;
    return setClipPixels(gr, &px, mode);
}

// An HRGN's clip: device coordinates, as GDI gives them
pub fn GdipSetClipHrgn(g: P, h: usize, mode: i32) callconv(cc) Status {
    var rp: P = null;
    const s = core.GdipCreateRegionHrgn(h, &rp);
    if (s != T.Ok) return s;
    defer _ = core.GdipDeleteRegion(rp);
    const gr = of(g) orelse return T.InvalidParameter;
    var px = (core.of(region.Region, rp).?).pixels(.{}, region.everything) catch return T.OutOfMemory;
    return setClipPixels(gr, &px, mode);
}

pub fn GdipSetClipGraphics(g: P, src: P, mode: i32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const o = of(src) orelse return T.InvalidParameter;
    const c = o.st.clip orelse {
        if (mode == region.replace) return GdipResetClip(g);
        return T.Ok;
    };
    var px = Pixels.init(a);
    px.copyFrom(&c) catch return T.OutOfMemory;
    return setClipPixels(gr, &px, mode);
}

pub fn GdipResetClip(g: P) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    if (gr.st.clip) |*c| c.deinit();
    gr.st.clip = null;
    return T.Ok;
}

pub fn GdipTranslateClip(g: P, dx: f32, dy: f32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    if (gr.st.clip) |*c| {
        const d = gr.toDevice(false).applyVector(.{ .X = dx, .Y = dy });
        c.offset(@intFromFloat(@round(d.X)), @intFromFloat(@round(d.Y)));
    }
    return T.Ok;
}

pub fn GdipTranslateClipI(g: P, dx: i32, dy: i32) callconv(cc) Status {
    return GdipTranslateClip(g, fi(dx), fi(dy));
}

// The clip in world units (its bounds through the inverse)
pub fn GdipGetClipBounds(g: P, out: ?*T.RectF) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const o = out orelse return T.InvalidParameter;
    var dev: Rect = region.everything;
    if (gr.st.clip) |*c| dev = c.bounds() else if (ready(gr)) |r0| {
        var r = r0;
        defer r.deinit();
        if (r.clips.items.len > 0) {
            dev = r.clips.items[0];
            for (r.clips.items[1..]) |c| dev = dev.hull(c);
            dev = dev.offset(-r.ox, -r.oy);
        }
    }
    const inv = gr.toDevice(false).invert() orelse return T.InvalidParameter;
    const p0 = inv.apply(.{ .X = fi(dev.left), .Y = fi(dev.top) });
    const p1 = inv.apply(.{ .X = fi(dev.right), .Y = fi(dev.bottom) });
    o.* = .{ .X = @min(p0.X, p1.X), .Y = @min(p0.Y, p1.Y), .Width = @abs(p1.X - p0.X), .Height = @abs(p1.Y - p0.Y) };
    return T.Ok;
}

pub fn GdipGetClipBoundsI(g: P, out: ?*T.Rect) callconv(cc) Status {
    var f: T.RectF = undefined;
    const s = GdipGetClipBounds(g, &f);
    if (s != T.Ok) return s;
    (out orelse return T.InvalidParameter).* = .{ .X = @intFromFloat(@floor(f.X)), .Y = @intFromFloat(@floor(f.Y)), .Width = @intFromFloat(@ceil(f.Width)), .Height = @intFromFloat(@ceil(f.Height)) };
    return T.Ok;
}

pub fn GdipGetVisibleClipBounds(g: P, out: ?*T.RectF) callconv(cc) Status {
    return GdipGetClipBounds(g, out);
}

pub fn GdipGetVisibleClipBoundsI(g: P, out: ?*T.Rect) callconv(cc) Status {
    return GdipGetClipBoundsI(g, out);
}

pub fn GdipIsClipEmpty(g: P, out: ?*i32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = @intFromBool(if (gr.st.clip) |*c| c.isEmpty() else false);
    return T.Ok;
}

pub fn GdipIsVisibleClipEmpty(g: P, out: ?*i32) callconv(cc) Status {
    return GdipIsClipEmpty(g, out);
}

// The clip as a region (in device pixels, the transform's inverse)
pub fn GdipGetClip(g: P, rg: P) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const r = core.of(region.Region, rg) orelse return T.InvalidParameter;
    const c = gr.st.clip orelse {
        r.set(.infinite) catch return T.OutOfMemory;
        return T.Ok;
    };
    var p: geom.Path = .{ .winding = true };
    for (c.items()) |q| p.addRect(fi(q.left), fi(q.top), fi(q.right - q.left), fi(q.bottom - q.top)) catch return T.OutOfMemory;
    if (gr.toDevice(false).invert()) |inv| p.transform(inv);
    r.set(if (c.isEmpty()) .empty else .{ .path = p }) catch return T.OutOfMemory;
    return T.Ok;
}

pub fn GdipIsVisiblePoint(g: P, x: f32, y: f32, out: ?*i32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const d = gr.toDevice(false).apply(.{ .X = x, .Y = y });
    const ix: i32 = @intFromFloat(@floor(d.X));
    const iy: i32 = @intFromFloat(@floor(d.Y));
    (out orelse return T.InvalidParameter).* = @intFromBool(if (gr.st.clip) |*c| c.contains(ix, iy) else true);
    return T.Ok;
}

pub fn GdipIsVisiblePointI(g: P, x: i32, y: i32, out: ?*i32) callconv(cc) Status {
    return GdipIsVisiblePoint(g, fi(x), fi(y), out);
}

pub fn GdipIsVisibleRect(g: P, x: f32, y: f32, w: f32, h: f32, out: ?*i32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const m = gr.toDevice(false);
    const p0 = m.apply(.{ .X = x, .Y = y });
    const p1 = m.apply(.{ .X = x + w, .Y = y + h });
    const r: Rect = .{ .left = @intFromFloat(@floor(@min(p0.X, p1.X))), .top = @intFromFloat(@floor(@min(p0.Y, p1.Y))), .right = @intFromFloat(@ceil(@max(p0.X, p1.X))), .bottom = @intFromFloat(@ceil(@max(p0.Y, p1.Y))) };
    var any = gr.st.clip == null;
    if (gr.st.clip) |*c| for (c.items()) |q| if (q.overlaps(r)) {
        any = true;
        break;
    };
    (out orelse return T.InvalidParameter).* = @intFromBool(any);
    return T.Ok;
}

pub fn GdipIsVisibleRectI(g: P, x: i32, y: i32, w: i32, h: i32, out: ?*i32) callconv(cc) Status {
    return GdipIsVisibleRect(g, fi(x), fi(y), fi(w), fi(h), out);
}

// CLEARING: every pixel in the clip, source copy

pub fn GdipGraphicsClear(g: P, c: T.ARGB) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    var r = ready(gr) orelse return T.GenericError;
    defer r.deinit();
    const v = paint.premul(c);
    for (r.clips.items) |q0| {
        const q = q0.intersect(.{ .left = 0, .top = 0, .right = r.t.width, .bottom = r.t.height });
        var y = q.top;
        while (y < q.bottom) : (y += 1) {
            const row = paint.rowOf(&r.t, y);
            var x = q.left;
            while (x < q.right) : (x += 1) paint.writeRow(row, r.t.format, @intCast(x), v);
        }
    }
    return T.Ok;
}

// LINES, ARCS, CURVES

const Lines = struct {
    pts: []const PointF,
    fn build(s: @This(), p: *geom.Path) !void {
        try p.addLines(s.pts);
    }
};

pub fn GdipDrawLine(g: P, pen: P, x1: f32, y1: f32, x2: f32, y2: f32) callconv(cc) Status {
    return shape(g, pen, false, Lines{ .pts = &.{ .{ .X = x1, .Y = y1 }, .{ .X = x2, .Y = y2 } } });
}

pub fn GdipDrawLineI(g: P, pen: P, x1: i32, y1: i32, x2: i32, y2: i32) callconv(cc) Status {
    return GdipDrawLine(g, pen, fi(x1), fi(y1), fi(x2), fi(y2));
}

pub fn GdipDrawLines(g: P, pen: P, pts: ?[*]const PointF, n: i32) callconv(cc) Status {
    return shape(g, pen, false, Lines{ .pts = core.points(pts, n) orelse return T.InvalidParameter });
}

pub fn GdipDrawLinesI(g: P, pen: P, pts: ?[*]const T.Point, n: i32) callconv(cc) Status {
    const f = core.pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipDrawLines(g, pen, f.ptr, n);
}

const Arc = struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    s: f32,
    sw: f32,
    fn build(q: @This(), p: *geom.Path) !void {
        try p.addArc(q.x, q.y, q.w, q.h, q.s, q.sw);
    }
};

pub fn GdipDrawArc(g: P, pen: P, x: f32, y: f32, w: f32, h: f32, start: f32, sweep: f32) callconv(cc) Status {
    return shape(g, pen, false, Arc{ .x = x, .y = y, .w = w, .h = h, .s = start, .sw = sweep });
}

pub fn GdipDrawArcI(g: P, pen: P, x: i32, y: i32, w: i32, h: i32, start: f32, sweep: f32) callconv(cc) Status {
    return GdipDrawArc(g, pen, fi(x), fi(y), fi(w), fi(h), start, sweep);
}

const Beziers = struct {
    pts: []const PointF,
    fn build(s: @This(), p: *geom.Path) !void {
        try p.addBeziers(s.pts);
    }
};

pub fn GdipDrawBezier(g: P, pen: P, x1: f32, y1: f32, x2: f32, y2: f32, x3: f32, y3: f32, x4: f32, y4: f32) callconv(cc) Status {
    return shape(g, pen, false, Beziers{ .pts = &.{ .{ .X = x1, .Y = y1 }, .{ .X = x2, .Y = y2 }, .{ .X = x3, .Y = y3 }, .{ .X = x4, .Y = y4 } } });
}

pub fn GdipDrawBezierI(g: P, pen: P, x1: i32, y1: i32, x2: i32, y2: i32, x3: i32, y3: i32, x4: i32, y4: i32) callconv(cc) Status {
    return GdipDrawBezier(g, pen, fi(x1), fi(y1), fi(x2), fi(y2), fi(x3), fi(y3), fi(x4), fi(y4));
}

pub fn GdipDrawBeziers(g: P, pen: P, pts: ?[*]const PointF, n: i32) callconv(cc) Status {
    return shape(g, pen, false, Beziers{ .pts = core.points(pts, n) orelse return T.InvalidParameter });
}

pub fn GdipDrawBeziersI(g: P, pen: P, pts: ?[*]const T.Point, n: i32) callconv(cc) Status {
    const f = core.pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipDrawBeziers(g, pen, f.ptr, n);
}

const Curve = struct {
    pts: []const PointF,
    t: f32,
    closed: bool,
    fn build(s: @This(), p: *geom.Path) !void {
        try p.addCurve(s.pts, s.t, s.closed);
    }
};

pub fn GdipDrawCurve(g: P, pen: P, pts: ?[*]const PointF, n: i32) callconv(cc) Status {
    return GdipDrawCurve2(g, pen, pts, n, 0.5);
}

pub fn GdipDrawCurve2(g: P, pen: P, pts: ?[*]const PointF, n: i32, t: f32) callconv(cc) Status {
    return shape(g, pen, false, Curve{ .pts = core.points(pts, n) orelse return T.InvalidParameter, .t = t, .closed = false });
}

// A part of the curve: segments from offset, its count
pub fn GdipDrawCurve3(g: P, pen: P, pts: ?[*]const PointF, n: i32, offset: i32, segs: i32, t: f32) callconv(cc) Status {
    if (offset < 0 or segs < 1 or offset + segs >= n) return T.InvalidParameter;
    const all = core.points(pts, n) orelse return T.InvalidParameter;
    return shape(g, pen, false, Curve{ .pts = all[@intCast(offset)..@intCast(offset + segs + 1)], .t = t, .closed = false });
}

pub fn GdipDrawCurveI(g: P, pen: P, pts: ?[*]const T.Point, n: i32) callconv(cc) Status {
    return GdipDrawCurve2I(g, pen, pts, n, 0.5);
}

pub fn GdipDrawCurve2I(g: P, pen: P, pts: ?[*]const T.Point, n: i32, t: f32) callconv(cc) Status {
    const f = core.pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipDrawCurve2(g, pen, f.ptr, n, t);
}

pub fn GdipDrawCurve3I(g: P, pen: P, pts: ?[*]const T.Point, n: i32, offset: i32, segs: i32, t: f32) callconv(cc) Status {
    const f = core.pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipDrawCurve3(g, pen, f.ptr, n, offset, segs, t);
}

pub fn GdipDrawClosedCurve(g: P, pen: P, pts: ?[*]const PointF, n: i32) callconv(cc) Status {
    return GdipDrawClosedCurve2(g, pen, pts, n, 0.5);
}

pub fn GdipDrawClosedCurve2(g: P, pen: P, pts: ?[*]const PointF, n: i32, t: f32) callconv(cc) Status {
    return shape(g, pen, false, Curve{ .pts = core.points(pts, n) orelse return T.InvalidParameter, .t = t, .closed = true });
}

pub fn GdipDrawClosedCurveI(g: P, pen: P, pts: ?[*]const T.Point, n: i32) callconv(cc) Status {
    return GdipDrawClosedCurve2I(g, pen, pts, n, 0.5);
}

pub fn GdipDrawClosedCurve2I(g: P, pen: P, pts: ?[*]const T.Point, n: i32, t: f32) callconv(cc) Status {
    const f = core.pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipDrawClosedCurve2(g, pen, f.ptr, n, t);
}

pub fn GdipFillClosedCurve(g: P, b: P, pts: ?[*]const PointF, n: i32) callconv(cc) Status {
    return GdipFillClosedCurve2(g, b, pts, n, 0.5, 0);
}

pub fn GdipFillClosedCurve2(g: P, b: P, pts: ?[*]const PointF, n: i32, t: f32, fill: i32) callconv(cc) Status {
    const C = struct {
        pts: []const PointF,
        t: f32,
        winding: bool,
        fn build(s: @This(), p: *geom.Path) !void {
            p.winding = s.winding;
            try p.addCurve(s.pts, s.t, true);
        }
    };
    return shape(g, b, true, C{ .pts = core.points(pts, n) orelse return T.InvalidParameter, .t = t, .winding = fill == 1 });
}

pub fn GdipFillClosedCurveI(g: P, b: P, pts: ?[*]const T.Point, n: i32) callconv(cc) Status {
    return GdipFillClosedCurve2I(g, b, pts, n, 0.5, 0);
}

pub fn GdipFillClosedCurve2I(g: P, b: P, pts: ?[*]const T.Point, n: i32, t: f32, fill: i32) callconv(cc) Status {
    const f = core.pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipFillClosedCurve2(g, b, f.ptr, n, t, fill);
}

// RECTANGLES, ELLIPSES, PIES, POLYGONS

const Rects = struct {
    rs: []const T.RectF,
    fn build(s: @This(), p: *geom.Path) !void {
        for (s.rs) |r| try p.addRect(r.X, r.Y, r.Width, r.Height);
    }
};

fn rectsI(rs: ?[*]const T.Rect, n: i32) ?[]T.RectF {
    if (n <= 0) return null;
    const src = (rs orelse return null)[0..@intCast(n)];
    const out = a.alloc(T.RectF, src.len) catch return null;
    for (src, out) |s, *o| o.* = .{ .X = fi(s.X), .Y = fi(s.Y), .Width = fi(s.Width), .Height = fi(s.Height) };
    return out;
}

pub fn GdipDrawRectangle(g: P, pen: P, x: f32, y: f32, w: f32, h: f32) callconv(cc) Status {
    return shape(g, pen, false, Rects{ .rs = &.{.{ .X = x, .Y = y, .Width = w, .Height = h }} });
}

pub fn GdipDrawRectangleI(g: P, pen: P, x: i32, y: i32, w: i32, h: i32) callconv(cc) Status {
    return GdipDrawRectangle(g, pen, fi(x), fi(y), fi(w), fi(h));
}

pub fn GdipDrawRectangles(g: P, pen: P, rs: ?[*]const T.RectF, n: i32) callconv(cc) Status {
    if (n <= 0) return T.InvalidParameter;
    return shape(g, pen, false, Rects{ .rs = (rs orelse return T.InvalidParameter)[0..@intCast(n)] });
}

pub fn GdipDrawRectanglesI(g: P, pen: P, rs: ?[*]const T.Rect, n: i32) callconv(cc) Status {
    const f = rectsI(rs, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipDrawRectangles(g, pen, f.ptr, n);
}

pub fn GdipFillRectangle(g: P, b: P, x: f32, y: f32, w: f32, h: f32) callconv(cc) Status {
    return shape(g, b, true, Rects{ .rs = &.{.{ .X = x, .Y = y, .Width = w, .Height = h }} });
}

pub fn GdipFillRectangleI(g: P, b: P, x: i32, y: i32, w: i32, h: i32) callconv(cc) Status {
    return GdipFillRectangle(g, b, fi(x), fi(y), fi(w), fi(h));
}

pub fn GdipFillRectangles(g: P, b: P, rs: ?[*]const T.RectF, n: i32) callconv(cc) Status {
    if (n <= 0) return T.InvalidParameter;
    return shape(g, b, true, Rects{ .rs = (rs orelse return T.InvalidParameter)[0..@intCast(n)] });
}

pub fn GdipFillRectanglesI(g: P, b: P, rs: ?[*]const T.Rect, n: i32) callconv(cc) Status {
    const f = rectsI(rs, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipFillRectangles(g, b, f.ptr, n);
}

const Ellipse = struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    fn build(q: @This(), p: *geom.Path) !void {
        try p.addEllipse(q.x, q.y, q.w, q.h);
    }
};

pub fn GdipDrawEllipse(g: P, pen: P, x: f32, y: f32, w: f32, h: f32) callconv(cc) Status {
    return shape(g, pen, false, Ellipse{ .x = x, .y = y, .w = w, .h = h });
}

pub fn GdipDrawEllipseI(g: P, pen: P, x: i32, y: i32, w: i32, h: i32) callconv(cc) Status {
    return GdipDrawEllipse(g, pen, fi(x), fi(y), fi(w), fi(h));
}

pub fn GdipFillEllipse(g: P, b: P, x: f32, y: f32, w: f32, h: f32) callconv(cc) Status {
    return shape(g, b, true, Ellipse{ .x = x, .y = y, .w = w, .h = h });
}

pub fn GdipFillEllipseI(g: P, b: P, x: i32, y: i32, w: i32, h: i32) callconv(cc) Status {
    return GdipFillEllipse(g, b, fi(x), fi(y), fi(w), fi(h));
}

const Pie = struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    s: f32,
    sw: f32,
    fn build(q: @This(), p: *geom.Path) !void {
        try p.addPie(q.x, q.y, q.w, q.h, q.s, q.sw);
    }
};

pub fn GdipDrawPie(g: P, pen: P, x: f32, y: f32, w: f32, h: f32, start: f32, sweep: f32) callconv(cc) Status {
    return shape(g, pen, false, Pie{ .x = x, .y = y, .w = w, .h = h, .s = start, .sw = sweep });
}

pub fn GdipDrawPieI(g: P, pen: P, x: i32, y: i32, w: i32, h: i32, start: f32, sweep: f32) callconv(cc) Status {
    return GdipDrawPie(g, pen, fi(x), fi(y), fi(w), fi(h), start, sweep);
}

pub fn GdipFillPie(g: P, b: P, x: f32, y: f32, w: f32, h: f32, start: f32, sweep: f32) callconv(cc) Status {
    return shape(g, b, true, Pie{ .x = x, .y = y, .w = w, .h = h, .s = start, .sw = sweep });
}

pub fn GdipFillPieI(g: P, b: P, x: i32, y: i32, w: i32, h: i32, start: f32, sweep: f32) callconv(cc) Status {
    return GdipFillPie(g, b, fi(x), fi(y), fi(w), fi(h), start, sweep);
}

const Polygon = struct {
    pts: []const PointF,
    winding: bool = false,
    fn build(s: @This(), p: *geom.Path) !void {
        p.winding = s.winding;
        try p.addPolygon(s.pts);
    }
};

pub fn GdipDrawPolygon(g: P, pen: P, pts: ?[*]const PointF, n: i32) callconv(cc) Status {
    return shape(g, pen, false, Polygon{ .pts = core.points(pts, n) orelse return T.InvalidParameter });
}

pub fn GdipDrawPolygonI(g: P, pen: P, pts: ?[*]const T.Point, n: i32) callconv(cc) Status {
    const f = core.pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipDrawPolygon(g, pen, f.ptr, n);
}

pub fn GdipFillPolygon(g: P, b: P, pts: ?[*]const PointF, n: i32, fill: i32) callconv(cc) Status {
    return shape(g, b, true, Polygon{ .pts = core.points(pts, n) orelse return T.InvalidParameter, .winding = fill == 1 });
}

pub fn GdipFillPolygonI(g: P, b: P, pts: ?[*]const T.Point, n: i32, fill: i32) callconv(cc) Status {
    const f = core.pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipFillPolygon(g, b, f.ptr, n, fill);
}

pub fn GdipFillPolygon2(g: P, b: P, pts: ?[*]const PointF, n: i32) callconv(cc) Status {
    return GdipFillPolygon(g, b, pts, n, 0);
}

pub fn GdipFillPolygon2I(g: P, b: P, pts: ?[*]const T.Point, n: i32) callconv(cc) Status {
    return GdipFillPolygonI(g, b, pts, n, 0);
}

pub fn GdipDrawPath(g: P, pen: P, p: P) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const pn = core.of(stroke.Pen, pen) orelse return T.InvalidParameter;
    return drawPathWith(gr, core.of(geom.Path, p) orelse return T.InvalidParameter, pn);
}

pub fn GdipFillPath(g: P, b: P, p: P) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const br = core.of(paint.Brush, b) orelse return T.InvalidParameter;
    return fillPathWith(gr, core.of(geom.Path, p) orelse return T.InvalidParameter, br);
}

// A region's pixels filled (device, as GDI+ does)
pub fn GdipFillRegion(g: P, b: P, rg: P) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const br = core.of(paint.Brush, b) orelse return T.InvalidParameter;
    const r = core.of(region.Region, rg) orelse return T.InvalidParameter;
    var px = r.pixels(gr.toDevice(false), region.everything) catch return T.OutOfMemory;
    defer px.deinit();
    var f: geom.Flat = .{};
    defer f.deinit();
    for (px.items()) |q| {
        var poly: geom.Poly = .{ .closed = true };
        poly.pts.appendSlice(a, &.{ .{ .X = fi(q.left), .Y = fi(q.top) }, .{ .X = fi(q.right), .Y = fi(q.top) }, .{ .X = fi(q.right), .Y = fi(q.bottom) }, .{ .X = fi(q.left), .Y = fi(q.bottom) } }) catch return T.OutOfMemory;
        f.polys.append(a, poly) catch return T.OutOfMemory;
    }
    return fillFlat(gr, &f, true, br, false);
}

// IMAGES: a parallelogram (its upper-left, upper-right, lower-left
// corners) painted from a source rectangle, bilinear or nearest

const Attributes = core.Attributes;

const ImageSampler = struct {
    img: *const image.Image,
    inv: Matrix, // device to source pixels
    src: T.RectF,
    nearest: bool,
    attr: ?*const Attributes,

    fn px(s: *const ImageSampler, x: i32, y: i32) u32 {
        const lo_x: i32 = @intFromFloat(@floor(s.src.X));
        const lo_y: i32 = @intFromFloat(@floor(s.src.Y));
        const hi_x: i32 = @as(i32, @intFromFloat(@ceil(s.src.X + s.src.Width))) - 1;
        const hi_y: i32 = @as(i32, @intFromFloat(@ceil(s.src.Y + s.src.Height))) - 1;
        const cx = std.math.clamp(x, @max(lo_x, 0), @min(hi_x, s.img.width - 1));
        const cy = std.math.clamp(y, @max(lo_y, 0), @min(hi_y, s.img.height - 1));
        return s.img.get(cx, cy);
    }

    fn color(s: *const ImageSampler, x: i32, y: i32) u32 {
        const p = s.inv.apply(.{ .X = fi(x) + 0.5, .Y = fi(y) + 0.5 });
        var c: u32 = undefined;
        if (s.nearest) {
            c = s.px(@intFromFloat(@floor(p.X)), @intFromFloat(@floor(p.Y)));
        } else {
            const fx = p.X - 0.5;
            const fy = p.Y - 0.5;
            const x0: i32 = @intFromFloat(@floor(fx));
            const y0: i32 = @intFromFloat(@floor(fy));
            const tx = fx - fi(x0);
            const ty = fy - fi(y0);
            const top = paint.lerp(s.px(x0, y0), s.px(x0 + 1, y0), tx);
            const bot = paint.lerp(s.px(x0, y0 + 1), s.px(x0 + 1, y0 + 1), tx);
            c = paint.lerp(top, bot, ty);
        }
        if (s.attr) |at| c = adjust(at, c);
        return c;
    }
};

// The attributes' colour key, matrix and output channel on a
// premultiplied colour
pub fn adjust(at: *const Attributes, c: u32) u32 {
    var v = paint.unpremul(c);
    if (at.keyed) {
        var inside = true;
        inline for (.{ 0, 8, 16 }) |sh| {
            const ch = (v >> sh) & 0xFF;
            if (ch < ((at.key_lo >> sh) & 0xFF) or ch > ((at.key_hi >> sh) & 0xFF)) inside = false;
        }
        if (inside) return 0;
    }
    if (at.matrix) |m| {
        const in = [4]f32{ fi(@intCast((v >> 16) & 0xFF)) / 255, fi(@intCast((v >> 8) & 0xFF)) / 255, fi(@intCast(v & 0xFF)) / 255, fi(@intCast(v >> 24)) / 255 };
        var out: [4]f32 = undefined;
        for (0..4) |j| {
            var sum = m.m[4][j];
            for (0..4) |i| sum += in[i] * m.m[i][j];
            out[j] = std.math.clamp(sum, 0, 1);
        }
        const r: u32 = @intFromFloat(out[0] * 255 + 0.5);
        const gg: u32 = @intFromFloat(out[1] * 255 + 0.5);
        const b: u32 = @intFromFloat(out[2] * 255 + 0.5);
        const al: u32 = @intFromFloat(out[3] * 255 + 0.5);
        v = al << 24 | r << 16 | gg << 8 | b;
    }
    if (at.channel) |ch| {
        // the channel's ink as grey, none white:
        const cmy = [3]u32{ 255 - ((v >> 16) & 0xFF), 255 - ((v >> 8) & 0xFF), 255 - (v & 0xFF) };
        const ink = if (ch == 3) @min(cmy[0], cmy[1], cmy[2]) else cmy[@intCast(ch)];
        v = (v & 0xFF000000) | (255 - ink) * 0x010101;
    }
    return paint.premul(v);
}

const ImageEmit = struct {
    t: *const paint.Target,
    s: *const ImageSampler,
    copy: bool,
};

fn imageEmit(e: ImageEmit, y: i32, x0: i32, cov: []const f32) void {
    const row = paint.rowOf(e.t, y);
    for (cov, 0..) |c, i| {
        const x = x0 + @as(i32, @intCast(i));
        if (x < 0 or x >= e.t.width) continue;
        const k: u32 = @intFromFloat(std.math.clamp(c * 256, 0, 256));
        if (k == 0) continue;
        const src = e.s.color(x, y);
        if (src == 0 and !e.copy) continue;
        const ux: usize = @intCast(x);
        writeBack(row, e.t.format, ux, paint.compose(paint.readRow(row, e.t.format, ux), src, k, e.copy));
    }
}

fn writeBack(row: [*]u8, format: i32, x: usize, c: u32) void {
    paint.writeRow(row, format, x, c);
}

// Source units: UnitPixel (2) or the image's own resolution's
fn srcScale(img: *const image.Image, unit: i32) f32 {
    return switch (unit) {
        3 => img.dpi_x / 72,
        4 => img.dpi_x,
        5 => img.dpi_x / 300,
        6 => img.dpi_x / 25.4,
        else => 1,
    };
}

fn drawImage(gr: *Graphics, img: *image.Image, dst: [3]PointF, src_in: T.RectF, unit: i32, attr: ?*const Attributes) Status {
    var r = ready(gr) orelse return T.GenericError;
    defer r.deinit();
    const k = srcScale(img, unit);
    const src: T.RectF = .{ .X = src_in.X * k, .Y = src_in.Y * k, .Width = src_in.Width * k, .Height = src_in.Height * k };
    if (src.Width == 0 or src.Height == 0) return T.InvalidParameter;
    const dev = gr.toDevice(true).then(Matrix.translation(fi(r.ox), fi(r.oy)));
    const p0 = dev.apply(dst[0]);
    const p1 = dev.apply(dst[1]);
    const p2 = dev.apply(dst[2]);
    // source pixels to device: the parallelogram
    const ux: PointF = .{ .X = (p1.X - p0.X) / src.Width, .Y = (p1.Y - p0.Y) / src.Width };
    const uy: PointF = .{ .X = (p2.X - p0.X) / src.Height, .Y = (p2.Y - p0.Y) / src.Height };
    const to_dev: Matrix = .{ .m = .{ ux.X, ux.Y, uy.X, uy.Y, p0.X - src.X * ux.X - src.Y * uy.X, p0.Y - src.X * ux.Y - src.Y * uy.Y } };
    const inv = to_dev.invert() orelse return T.Ok;
    var f: geom.Flat = .{};
    defer f.deinit();
    var poly: geom.Poly = .{ .closed = true };
    const p3: PointF = .{ .X = p1.X + p2.X - p0.X, .Y = p1.Y + p2.Y - p0.Y };
    poly.pts.appendSlice(a, &.{ p0, p1, p3, p2 }) catch return T.OutOfMemory;
    f.polys.append(a, poly) catch return T.OutOfMemory;
    const bb = boundsOf(&f) orelse return T.Ok;
    const s: ImageSampler = .{ .img = img, .inv = inv, .src = src, .nearest = gr.st.interpolation == 5, .attr = attr };
    // straight images keep crisp edges; turned ones smoothed as shapes
    const turned = ux.Y != 0 or uy.X != 0;
    const e: ImageEmit = .{ .t = &r.t, .s = &s, .copy = gr.st.compositing == 1 };
    for (r.clips.items) |c| {
        const box: raster.Box = .{ .x0 = @max(c.left, bb.x0), .y0 = @max(c.top, bb.y0), .x1 = @min(c.right, bb.x1), .y1 = @min(c.bottom, bb.y1) };
        raster.fill(&f, false, turned and gr.aa(), box, e, imageEmit) catch return T.OutOfMemory;
    }
    return T.Ok;
}

fn imgOf(p: P) ?*image.Image {
    return core.of(image.Image, p);
}

fn wholeRect(img: *const image.Image) T.RectF {
    return .{ .X = 0, .Y = 0, .Width = fi(img.width), .Height = fi(img.height) };
}

// At x, y: its size in the image's resolution, as GDI+ draws it
pub fn GdipDrawImage(g: P, im: P, x: f32, y: f32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const img = imgOf(im) orelse return T.InvalidParameter;
    const w = fi(img.width) * gr.dpi / img.dpi_x;
    const h = fi(img.height) * gr.dpi / img.dpi_y;
    return drawImage(gr, img, .{ .{ .X = x, .Y = y }, .{ .X = x + w, .Y = y }, .{ .X = x, .Y = y + h } }, wholeRect(img), 2, null);
}

pub fn GdipDrawImageI(g: P, im: P, x: i32, y: i32) callconv(cc) Status {
    return GdipDrawImage(g, im, fi(x), fi(y));
}

pub fn GdipDrawImageRect(g: P, im: P, x: f32, y: f32, w: f32, h: f32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const img = imgOf(im) orelse return T.InvalidParameter;
    return drawImage(gr, img, .{ .{ .X = x, .Y = y }, .{ .X = x + w, .Y = y }, .{ .X = x, .Y = y + h } }, wholeRect(img), 2, null);
}

pub fn GdipDrawImageRectI(g: P, im: P, x: i32, y: i32, w: i32, h: i32) callconv(cc) Status {
    return GdipDrawImageRect(g, im, fi(x), fi(y), fi(w), fi(h));
}

pub fn GdipDrawImagePoints(g: P, im: P, pts: ?[*]const PointF, n: i32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const img = imgOf(im) orelse return T.InvalidParameter;
    if (n != 3) return T.InvalidParameter;
    const p = pts orelse return T.InvalidParameter;
    return drawImage(gr, img, .{ p[0], p[1], p[2] }, wholeRect(img), 2, null);
}

pub fn GdipDrawImagePointsI(g: P, im: P, pts: ?[*]const T.Point, n: i32) callconv(cc) Status {
    const f = core.pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipDrawImagePoints(g, im, f.ptr, n);
}

// A part (sx, sy, sw, sh in unit) at x, y, its own size
pub fn GdipDrawImagePointRect(g: P, im: P, x: f32, y: f32, sx: f32, sy: f32, sw: f32, sh: f32, unit: i32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const img = imgOf(im) orelse return T.InvalidParameter;
    const k = srcScale(img, unit);
    return drawImage(gr, img, .{ .{ .X = x, .Y = y }, .{ .X = x + sw * k, .Y = y }, .{ .X = x, .Y = y + sh * k } }, .{ .X = sx, .Y = sy, .Width = sw, .Height = sh }, unit, null);
}

pub fn GdipDrawImagePointRectI(g: P, im: P, x: i32, y: i32, sx: i32, sy: i32, sw: i32, sh: i32, unit: i32) callconv(cc) Status {
    return GdipDrawImagePointRect(g, im, fi(x), fi(y), fi(sx), fi(sy), fi(sw), fi(sh), unit);
}

pub fn GdipDrawImageRectRect(g: P, im: P, dx: f32, dy: f32, dw: f32, dh: f32, sx: f32, sy: f32, sw: f32, sh: f32, unit: i32, attr: P, _: ?*const anyopaque, _: ?*anyopaque) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const img = imgOf(im) orelse return T.InvalidParameter;
    return drawImage(gr, img, .{ .{ .X = dx, .Y = dy }, .{ .X = dx + dw, .Y = dy }, .{ .X = dx, .Y = dy + dh } }, .{ .X = sx, .Y = sy, .Width = sw, .Height = sh }, unit, core.of(Attributes, attr));
}

pub fn GdipDrawImageRectRectI(g: P, im: P, dx: i32, dy: i32, dw: i32, dh: i32, sx: i32, sy: i32, sw: i32, sh: i32, unit: i32, attr: P, cb: ?*const anyopaque, data: ?*anyopaque) callconv(cc) Status {
    return GdipDrawImageRectRect(g, im, fi(dx), fi(dy), fi(dw), fi(dh), fi(sx), fi(sy), fi(sw), fi(sh), unit, attr, cb, data);
}

pub fn GdipDrawImagePointsRect(g: P, im: P, pts: ?[*]const PointF, n: i32, sx: f32, sy: f32, sw: f32, sh: f32, unit: i32, attr: P, _: ?*const anyopaque, _: ?*anyopaque) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const img = imgOf(im) orelse return T.InvalidParameter;
    if (n != 3) return T.InvalidParameter;
    const p = pts orelse return T.InvalidParameter;
    return drawImage(gr, img, .{ p[0], p[1], p[2] }, .{ .X = sx, .Y = sy, .Width = sw, .Height = sh }, unit, core.of(Attributes, attr));
}

pub fn GdipDrawImagePointsRectI(g: P, im: P, pts: ?[*]const T.Point, n: i32, sx: i32, sy: i32, sw: i32, sh: i32, unit: i32, attr: P, cb: ?*const anyopaque, data: ?*anyopaque) callconv(cc) Status {
    const f = core.pointsI(pts, n) orelse return T.InvalidParameter;
    defer a.free(f);
    return GdipDrawImagePointsRect(g, im, f.ptr, n, fi(sx), fi(sy), fi(sw), fi(sh), unit, attr, cb, data);
}

// CACHED BITMAPS: a copy drawn 1:1 at whole pixels

pub fn GdipCreateCachedBitmap(im: P, g: P, out: PP) callconv(cc) Status {
    _ = of(g) orelse return T.InvalidParameter;
    const img = imgOf(im) orelse return T.InvalidParameter;
    return core.give(out, image.clone(img) catch return T.OutOfMemory);
}

pub fn GdipDeleteCachedBitmap(c: P) callconv(cc) Status {
    const img = imgOf(c) orelse return T.InvalidParameter;
    img.deinit();
    a.destroy(img);
    return T.Ok;
}

pub fn GdipDrawCachedBitmap(g: P, c: P, x: i32, y: i32) callconv(cc) Status {
    const gr = of(g) orelse return T.InvalidParameter;
    const img = imgOf(c) orelse return T.InvalidParameter;
    const w = fi(img.width);
    const h = fi(img.height);
    return drawImage(gr, img, .{ .{ .X = fi(x), .Y = fi(y) }, .{ .X = fi(x) + w, .Y = fi(y) }, .{ .X = fi(x), .Y = fi(y) + h } }, wholeRect(img), 2, null);
}
