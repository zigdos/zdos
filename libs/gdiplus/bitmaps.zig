// BITMAPS AND IMAGES as GDI+ hands them out: made from memory, files,
// streams, GDI's bitmaps and icons; their pixels, locks, codecs; one
// frame each, no property items
const std = @import("std");
const zdos = @import("zdos");
const T = zdos.gdiplus_api;
const core = @import("../gdiplus.zig");
const paint = @import("paint.zig");
const image = @import("image.zig");
const graphics = @import("graphics.zig");
const cc = core.cc;
const a = core.a;
const Status = T.Status;
const P = T.P;
const PP = T.PP;
const Image = image.Image;

fn img(p: P) ?*Image {
    return core.of(Image, p);
}

fn made(r: anyerror!*Image, out: PP) Status {
    const i = r catch |e| return core.status(e);
    return core.give(out, i);
}

// CREATING

// Scan0 given: the program's pixels, used where they are
pub fn GdipCreateBitmapFromScan0(w: i32, h: i32, stride: i32, format: i32, scan0: ?[*]u8, out: PP) callconv(cc) Status {
    if (w <= 0 or h <= 0 or paint.bitsOf(format) == 0) return T.InvalidParameter;
    const p = scan0 orelse return made(image.create(w, h, format), out);
    if (stride == 0 or @mod(stride, 4) != 0) return T.InvalidParameter;
    const i = a.create(Image) catch return T.OutOfMemory;
    i.* = .{ .width = w, .height = h, .format = format, .stride = stride, .data = p, .owned = false };
    if (format & 0x10000 != 0) {
        const n: usize = @as(usize, 1) << @intCast(paint.bitsOf(format));
        i.palette = a.alloc(u32, n) catch return T.OutOfMemory;
        for (i.palette, 0..) |*q, k| {
            const v: u32 = @intCast(k * 255 / (n - 1));
            q.* = 0xFF000000 | v << 16 | v << 8 | v;
        }
    }
    return core.give(out, i);
}

pub fn GdipCreateBitmapFromGraphics(w: i32, h: i32, g: P, out: PP) callconv(cc) Status {
    const gr = graphics.of(g) orelse return T.InvalidParameter;
    const i = image.create(w, h, T.PixelFormat32bppPARGB) catch |e| return core.status(e);
    i.dpi_x = gr.dpi;
    i.dpi_y = gr.dpi;
    return core.give(out, i);
}

fn readPath(path: T.WS) ![]u8 {
    var b: [520]u8 = undefined;
    const p = zdos.win32.fromWide(path orelse return error.InvalidParameter, -1, &b);
    const f = zdos.open(p, .read) catch return error.FileNotFound;
    defer f.close();
    const size = f.size() catch return error.FileNotFound;
    if (size > 256 << 20) return error.OutOfMemory;
    const bytes = try a.alloc(u8, @intCast(size));
    errdefer a.free(bytes);
    var n: usize = 0;
    while (n < bytes.len) {
        const k = f.read(bytes[n..]) catch return error.FileNotFound;
        if (k == 0) break;
        n += k;
    }
    return bytes[0..n];
}

fn fromFile(path: T.WS) !*Image {
    const b = try readPath(path);
    defer a.free(b);
    return image.decode(b);
}

pub fn GdipCreateBitmapFromFile(path: T.WS, out: PP) callconv(cc) Status {
    return made(fromFile(path), out);
}

pub fn GdipCreateBitmapFromFileICM(path: T.WS, out: PP) callconv(cc) Status {
    return GdipCreateBitmapFromFile(path, out);
}

pub fn GdipLoadImageFromFile(path: T.WS, out: PP) callconv(cc) Status {
    return GdipCreateBitmapFromFile(path, out);
}

pub fn GdipLoadImageFromFileICM(path: T.WS, out: PP) callconv(cc) Status {
    return GdipCreateBitmapFromFile(path, out);
}

// IStream, through its table: Read, Write, Seek
const Stream = extern struct { vtbl: *const extern struct {
    QueryInterface: *const anyopaque,
    AddRef: *const anyopaque,
    Release: *const anyopaque,
    Read: *const fn (*Stream, ?*anyopaque, u32, ?*u32) callconv(cc) i32,
    Write: *const fn (*Stream, ?*const anyopaque, u32, ?*u32) callconv(cc) i32,
    Seek: *const fn (*Stream, i64, u32, ?*u64) callconv(cc) i32,
} };

// From where it is to its end
fn readStream(s: *Stream) ![]u8 {
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    errdefer buf.deinit(a);
    var chunk: [65536]u8 = undefined;
    while (true) {
        var got: u32 = 0;
        const hr = s.vtbl.Read(s, &chunk, chunk.len, &got);
        if (got > 0) try buf.appendSlice(a, chunk[0..got]);
        if (hr != 0 or got == 0) break;
        if (buf.items.len > 256 << 20) return error.OutOfMemory;
    }
    return buf.toOwnedSlice(a);
}

fn fromStream(p: P) !*Image {
    const s: *Stream = @ptrCast(@alignCast(p orelse return error.InvalidParameter));
    const b = try readStream(s);
    defer a.free(b);
    return image.decode(b);
}

pub fn GdipCreateBitmapFromStream(s: P, out: PP) callconv(cc) Status {
    return made(fromStream(s), out);
}

pub fn GdipCreateBitmapFromStreamICM(s: P, out: PP) callconv(cc) Status {
    return GdipCreateBitmapFromStream(s, out);
}

pub fn GdipLoadImageFromStream(s: P, out: PP) callconv(cc) Status {
    return GdipCreateBitmapFromStream(s, out);
}

pub fn GdipLoadImageFromStreamICM(s: P, out: PP) callconv(cc) Status {
    return GdipCreateBitmapFromStream(s, out);
}

// GDI's bitmaps: their pixels at 32 bits (GetDIBits), 32bppRGB as
// GDI+ makes them
fn fromHbitmap(hbm: usize, with_alpha: bool) !*Image {
    const gd = core.G() orelse return error.InvalidParameter;
    var bm: zdos.gdi_api.BITMAP = undefined;
    if (gd.GetObjectW(hbm, @sizeOf(zdos.gdi_api.BITMAP), &bm) == 0) return error.InvalidParameter;
    const w = bm.bmWidth;
    const h = bm.bmHeight;
    if (w <= 0 or h <= 0) return error.InvalidParameter;
    const i = try image.create(w, h, if (with_alpha) T.PixelFormat32bppARGB else T.PixelFormat32bppRGB);
    errdefer {
        i.deinit();
        a.destroy(i);
    }
    var bi = std.mem.zeroes(zdos.gdi_api.BITMAPINFOHEADER);
    bi.biSize = @sizeOf(zdos.gdi_api.BITMAPINFOHEADER);
    bi.biWidth = w;
    bi.biHeight = -h;
    bi.biPlanes = 1;
    bi.biBitCount = 32;
    const dc = gd.CreateCompatibleDC(0);
    defer _ = gd.DeleteDC(dc);
    if (gd.GetDIBits(dc, hbm, 0, @intCast(h), i.data, @ptrCast(&bi), 0) == 0) return error.InvalidParameter;
    if (!with_alpha) {
        var y: i32 = 0;
        while (y < h) : (y += 1) {
            const r = i.rowOf(y);
            var x: usize = 0;
            while (x < @as(usize, @intCast(w))) : (x += 1) r[x * 4 + 3] = 0xFF;
        }
    }
    return i;
}

pub fn GdipCreateBitmapFromHBITMAP(hbm: usize, _: usize, out: PP) callconv(cc) Status {
    return made(fromHbitmap(hbm, false), out);
}

// An icon: its colours with their alpha, else the mask's
pub fn GdipCreateBitmapFromHICON(hicon: usize, out: PP) callconv(cc) Status {
    const u = core.U() orelse return T.GenericError;
    const gd = core.G() orelse return T.GenericError;
    var ii: zdos.user_api.ICONINFO = undefined;
    if (u.GetIconInfo(hicon, &ii) == 0) return T.InvalidParameter;
    defer {
        if (ii.hbmColor != 0) _ = gd.DeleteObject(ii.hbmColor);
        if (ii.hbmMask != 0) _ = gd.DeleteObject(ii.hbmMask);
    }
    const i = fromHbitmap(if (ii.hbmColor != 0) ii.hbmColor else ii.hbmMask, true) catch |e| return core.status(e);
    var any = false;
    var y: i32 = 0;
    while (y < i.height) : (y += 1) {
        const r = i.rowOf(y);
        var x: usize = 0;
        while (x < @as(usize, @intCast(i.width))) : (x += 1) if (r[x * 4 + 3] != 0) {
            any = true;
        };
    }
    if (!any and ii.hbmMask != 0) {
        // the mask's set bits: transparent
        const m = fromHbitmap(ii.hbmMask, false) catch null;
        defer if (m) |mm| {
            mm.deinit();
            a.destroy(mm);
        };
        y = 0;
        while (y < i.height) : (y += 1) {
            const r = i.rowOf(y);
            var x: i32 = 0;
            while (x < i.width) : (x += 1) {
                const clear = if (m) |mm| (mm.get(x, y) & 0xFFFFFF) != 0 else false;
                r[@as(usize, @intCast(x)) * 4 + 3] = if (clear) 0 else 0xFF;
            }
        }
    }
    return core.give(out, i);
}

// A bitmap resource of the module (LoadImage's, as a DIB section)
pub fn GdipCreateBitmapFromResource(inst: usize, name: T.WS, out: PP) callconv(cc) Status {
    const u = core.U() orelse return T.GenericError;
    const gd = core.G() orelse return T.GenericError;
    const hbm = u.LoadImageW(inst, @intFromPtr(name), 0, 0, 0, 0x2000);
    if (hbm == 0) return T.InvalidParameter;
    defer _ = gd.DeleteObject(hbm);
    return made(fromHbitmap(hbm, false), out);
}

// A packed DIB's header (and colours) with its bits apart
pub fn GdipCreateBitmapFromGdiDib(info: ?*const anyopaque, bits: ?[*]const u8, out: PP) callconv(cc) Status {
    const h: [*]const u8 = @ptrCast(info orelse return T.InvalidParameter);
    const b = bits orelse return T.InvalidParameter;
    const hs = std.mem.readInt(u32, h[0..4], .little);
    const w = std.mem.readInt(i32, h[4..8], .little);
    const ht = std.mem.readInt(i32, h[8..12], .little);
    const bpp = std.mem.readInt(u16, h[14..16], .little);
    const comp = std.mem.readInt(u32, h[16..20], .little);
    var used = std.mem.readInt(u32, h[32..36], .little);
    if (bpp <= 8 and used == 0) used = @as(u32, 1) << @intCast(bpp);
    const head = hs + used * 4 + (if (comp == 3) @as(u32, 12) else 0);
    const stride: usize = (@as(usize, @intCast(@abs(w))) * bpp + 31) / 32 * 4;
    const size = stride * @as(usize, @intCast(@abs(ht)));
    const all = a.alloc(u8, head + size) catch return T.OutOfMemory;
    defer a.free(all);
    @memcpy(all[0..head], h[0..head]);
    @memcpy(all[head..], b[0..size]);
    return made(image.fromDib(all, head), out);
}

pub fn GdipCreateBitmapFromDirectDrawSurface(_: P, _: PP) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipCloneImage(p: P, out: PP) callconv(cc) Status {
    return made(image.clone(img(p) orelse return T.InvalidParameter), out);
}

pub fn GdipCloneBitmapArea(x: f32, y: f32, w: f32, h: f32, format: i32, src: P, out: PP) callconv(cc) Status {
    const i = img(src) orelse return T.InvalidParameter;
    return made(image.cloneArea(i, @intFromFloat(x), @intFromFloat(y), @intFromFloat(w), @intFromFloat(h), format), out);
}

pub fn GdipCloneBitmapAreaI(x: i32, y: i32, w: i32, h: i32, format: i32, src: P, out: PP) callconv(cc) Status {
    const i = img(src) orelse return T.InvalidParameter;
    return made(image.cloneArea(i, x, y, w, h, format), out);
}

pub fn GdipDisposeImage(p: P) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    i.deinit();
    a.destroy(i);
    return T.Ok;
}

// WHAT AN IMAGE IS

pub fn GdipGetImageWidth(p: P, out: ?*u32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intCast((img(p) orelse return T.InvalidParameter).width);
    return T.Ok;
}

pub fn GdipGetImageHeight(p: P, out: ?*u32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intCast((img(p) orelse return T.InvalidParameter).height);
    return T.Ok;
}

pub fn GdipGetImageDimension(p: P, w: ?*f32, h: ?*f32) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    (w orelse return T.InvalidParameter).* = @floatFromInt(i.width);
    (h orelse return T.InvalidParameter).* = @floatFromInt(i.height);
    return T.Ok;
}

// In pixels (UnitPixel, 2)
pub fn GdipGetImageBounds(p: P, out: ?*T.RectF, unit: ?*i32) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = .{ .X = 0, .Y = 0, .Width = @floatFromInt(i.width), .Height = @floatFromInt(i.height) };
    (unit orelse return T.InvalidParameter).* = 2;
    return T.Ok;
}

pub fn GdipGetImagePixelFormat(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (img(p) orelse return T.InvalidParameter).format;
    return T.Ok;
}

// ImageFlags: alpha, has-translucent, colour space RGB, read only
pub fn GdipGetImageFlags(p: P, out: ?*u32) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    var f: u32 = 0x10; // ColorSpaceRGB
    if (i.format & 0x40000 != 0) f |= 0x2; // HasAlpha
    if (i.kind != .memory_bmp) f |= 0x1000 | 0x10000; // HasRealPixelSize, ReadOnly
    (out orelse return T.InvalidParameter).* = f;
    return T.Ok;
}

pub fn GdipGetImageRawFormat(p: P, out: ?*T.GUID) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = image.formatOf((img(p) orelse return T.InvalidParameter).kind);
    return T.Ok;
}

// ImageTypeBitmap
pub fn GdipGetImageType(p: P, out: ?*i32) callconv(cc) Status {
    _ = img(p) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = 1;
    return T.Ok;
}

pub fn GdipGetImageHorizontalResolution(p: P, out: ?*f32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (img(p) orelse return T.InvalidParameter).dpi_x;
    return T.Ok;
}

pub fn GdipGetImageVerticalResolution(p: P, out: ?*f32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (img(p) orelse return T.InvalidParameter).dpi_y;
    return T.Ok;
}

pub fn GdipBitmapSetResolution(p: P, x: f32, y: f32) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    if (x <= 0 or y <= 0) return T.InvalidParameter;
    i.dpi_x = x;
    i.dpi_y = y;
    return T.Ok;
}

// ColorPalette: flags, count, the entries
pub fn GdipGetImagePaletteSize(p: P, out: ?*i32) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = @intCast(8 + 4 * @max(i.palette.len, 1));
    return T.Ok;
}

pub fn GdipGetImagePalette(p: P, out: ?*T.ColorPalette, size: i32) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    const o = out orelse return T.InvalidParameter;
    const need: i32 = @intCast(8 + 4 * @max(i.palette.len, 1));
    if (size < need) return T.InvalidParameter;
    o.Flags = if (i.palette.len > 0) 0 else 0;
    o.Count = @intCast(i.palette.len);
    const e: [*]u32 = @ptrCast(&o.Entries);
    @memcpy(e[0..i.palette.len], i.palette);
    return T.Ok;
}

pub fn GdipSetImagePalette(p: P, pal: ?*const T.ColorPalette) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    const q = pal orelse return T.InvalidParameter;
    if (i.palette.len == 0) return T.InvalidParameter;
    const e: [*]const u32 = @ptrCast(&q.Entries);
    const n = @min(q.Count, i.palette.len);
    @memcpy(i.palette[0..n], e[0..n]);
    return T.Ok;
}

// PIXELS

pub fn GdipBitmapGetPixel(p: P, x: i32, y: i32, out: ?*T.ARGB) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    if (x < 0 or y < 0 or x >= i.width or y >= i.height) return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = paint.unpremul(i.get(x, y));
    return T.Ok;
}

pub fn GdipBitmapSetPixel(p: P, x: i32, y: i32, c: T.ARGB) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    if (x < 0 or y < 0 or x >= i.width or y >= i.height) return T.InvalidParameter;
    if (i.format & 0x10000 != 0) return T.InvalidParameter;
    i.set(x, y, paint.premul(c));
    return T.Ok;
}

pub fn GdipBitmapLockBits(p: P, r: ?*const T.Rect, mode: u32, format: i32, out: ?*T.BitmapData) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    const o = out orelse return T.InvalidParameter;
    const rect = if (r) |q| q.* else T.Rect{ .X = 0, .Y = 0, .Width = i.width, .Height = i.height };
    image.lock(i, rect, mode, format, o) catch |e| return core.status(e);
    return T.Ok;
}

pub fn GdipBitmapUnlockBits(p: P, d: ?*T.BitmapData) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    image.unlock(i, d orelse return T.InvalidParameter) catch |e| return core.status(e);
    return T.Ok;
}

// RotateFlipType: the rotation (0-3 quarters) and a flip in x
pub fn GdipImageRotateFlip(p: P, kind: i32) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    if (kind < 0 or kind > 7) return T.InvalidParameter;
    const q: u2 = @intCast(kind & 3);
    const flip = kind >= 4;
    const w = if (q & 1 == 1) i.height else i.width;
    const h = if (q & 1 == 1) i.width else i.height;
    const out = image.create(w, h, if (i.format & 0x10000 != 0) T.PixelFormat32bppARGB else i.format) catch return T.OutOfMemory;
    defer {
        out.deinit();
        a.destroy(out);
    }
    var y: i32 = 0;
    while (y < h) : (y += 1) {
        var x: i32 = 0;
        while (x < w) : (x += 1) {
            const fx = if (flip) w - 1 - x else x;
            const src: [2]i32 = switch (q) {
                0 => .{ fx, y },
                1 => .{ y, i.height - 1 - fx },
                2 => .{ i.width - 1 - fx, i.height - 1 - y },
                3 => .{ i.width - 1 - y, fx },
            };
            out.set(x, y, i.get(src[0], src[1]));
        }
    }
    // the image takes the new pixels (its own now):
    if (i.owned) a.free(i.data[0..i.bytes()]);
    i.data = out.data;
    i.width = out.width;
    i.height = out.height;
    i.stride = out.stride;
    i.format = out.format;
    i.owned = true;
    a.free(i.palette);
    i.palette = &.{};
    out.owned = false;
    return T.Ok;
}

// A smaller copy (bilinear through a graphics)
pub fn GdipGetImageThumbnail(p: P, w: u32, h: u32, out: PP, _: ?*const anyopaque, _: ?*anyopaque) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    const tw: i32 = if (w == 0) 120 else @intCast(w);
    const th: i32 = if (h == 0) 120 else @intCast(h);
    const t = image.create(tw, th, T.PixelFormat32bppPARGB) catch return T.OutOfMemory;
    var g: P = null;
    if (graphics.GdipGetImageGraphicsContext(t, &g) == T.Ok) {
        _ = graphics.GdipDrawImageRectI(g, i, 0, 0, tw, th);
        _ = graphics.GdipDeleteGraphics(g);
    }
    return core.give(out, t);
}

// TO GDI: a 32-bit DIB section (premultiplied; over the background
// when it's opaque), an icon from its alpha

pub fn GdipCreateHBITMAPFromBitmap(p: P, out: ?*usize, back: T.ARGB) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    const gd = core.G() orelse return T.GenericError;
    var bi = std.mem.zeroes(zdos.gdi_api.BITMAPINFOHEADER);
    bi.biSize = @sizeOf(zdos.gdi_api.BITMAPINFOHEADER);
    bi.biWidth = i.width;
    bi.biHeight = -i.height;
    bi.biPlanes = 1;
    bi.biBitCount = 32;
    var bits: ?*anyopaque = null;
    const hbm = gd.CreateDIBSection(0, @ptrCast(&bi), 0, &bits, null, 0);
    if (hbm == 0 or bits == null) return T.OutOfMemory;
    const px: [*]u32 = @ptrCast(@alignCast(bits.?));
    const bg = paint.premul(back);
    var y: i32 = 0;
    while (y < i.height) : (y += 1) {
        var x: i32 = 0;
        while (x < i.width) : (x += 1) {
            const c = i.get(x, y);
            px[@intCast(y * i.width + x)] = if (back >> 24 == 0) c else paint.compose(bg, c, 256, false);
        }
    }
    (out orelse return T.InvalidParameter).* = hbm;
    return T.Ok;
}

pub fn GdipCreateHICONFromBitmap(p: P, out: ?*usize) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    const gd = core.G() orelse return T.GenericError;
    const u = core.U() orelse return T.GenericError;
    var color: usize = 0;
    if (GdipCreateHBITMAPFromBitmap(p, &color, 0) != T.Ok) return T.OutOfMemory;
    defer _ = gd.DeleteObject(color);
    // the colours unpremultiplied, as icons hold them:
    var s: [64]u8 align(8) = undefined;
    if (gd.zdos_gdi_bitmap_surface(color, &s) != 0) {
        const surf: *const zdos.gdi.Surface = @ptrCast(@alignCast(&s));
        const n: usize = @intCast(i.width * i.height);
        for (surf.pixels[0..n]) |*q| q.* = paint.unpremul(q.*);
    }
    const mask = gd.CreateBitmap(i.width, i.height, 1, 1, null);
    defer _ = gd.DeleteObject(mask);
    const ii: zdos.user_api.ICONINFO = .{ .fIcon = 1, .xHotspot = 0, .yHotspot = 0, .hbmMask = mask, .hbmColor = color };
    const h = u.CreateIconIndirect(&ii);
    if (h == 0) return T.OutOfMemory;
    (out orelse return T.InvalidParameter).* = h;
    return T.Ok;
}

// CODECS

pub fn GdipGetImageEncodersSize(num: ?*u32, size: ?*u32) callconv(cc) Status {
    _ = image.codecList(true, null, 0, num orelse return T.InvalidParameter, size orelse return T.InvalidParameter);
    return T.Ok;
}

pub fn GdipGetImageEncoders(num: u32, size: u32, out: ?[*]u8) callconv(cc) Status {
    var n: u32 = 0;
    var need: u32 = 0;
    _ = image.codecList(true, null, 0, &n, &need);
    if (num < n or size < need) return T.GenericError;
    _ = image.codecList(true, out orelse return T.InvalidParameter, size, &n, &need);
    return T.Ok;
}

pub fn GdipGetImageDecodersSize(num: ?*u32, size: ?*u32) callconv(cc) Status {
    _ = image.codecList(false, null, 0, num orelse return T.InvalidParameter, size orelse return T.InvalidParameter);
    return T.Ok;
}

pub fn GdipGetImageDecoders(num: u32, size: u32, out: ?[*]u8) callconv(cc) Status {
    var n: u32 = 0;
    var need: u32 = 0;
    _ = image.codecList(false, null, 0, &n, &need);
    if (num < n or size < need) return T.GenericError;
    _ = image.codecList(false, out orelse return T.InvalidParameter, size, &n, &need);
    return T.Ok;
}

fn encoded(p: P, clsid: ?*const T.GUID) !std.ArrayListUnmanaged(u8) {
    const i = img(p) orelse return error.InvalidParameter;
    const kind = image.encoderOf(clsid orelse return error.InvalidParameter) orelse return error.UnknownImageFormat;
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(a);
    try image.encode(i, kind, &out);
    return out;
}

pub fn GdipSaveImageToFile(p: P, path: T.WS, clsid: ?*const T.GUID, _: ?*const anyopaque) callconv(cc) Status {
    var data = encoded(p, clsid) catch |e| return core.status(e);
    defer data.deinit(a);
    var b: [520]u8 = undefined;
    const name = zdos.win32.fromWide(path orelse return T.InvalidParameter, -1, &b);
    const f = zdos.open(name, .write) catch return T.Win32Error;
    defer f.close();
    var n: usize = 0;
    while (n < data.items.len) n += f.write(data.items[n..]) catch return T.Win32Error;
    return T.Ok;
}

pub fn GdipSaveImageToStream(p: P, sp: P, clsid: ?*const T.GUID, _: ?*const anyopaque) callconv(cc) Status {
    const s: *Stream = @ptrCast(@alignCast(sp orelse return T.InvalidParameter));
    var data = encoded(p, clsid) catch |e| return core.status(e);
    defer data.deinit(a);
    var done: usize = 0;
    while (done < data.items.len) {
        var w: u32 = 0;
        const want: u32 = @intCast(@min(data.items.len - done, 1 << 20));
        if (s.vtbl.Write(s, data.items.ptr + done, want, &w) != 0 or w == 0) return T.Win32Error;
        done += w;
    }
    return T.Ok;
}

// Multi-frame saving: one frame each here
pub fn GdipSaveAdd(_: P, _: ?*const anyopaque) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipSaveAddImage(_: P, _: P, _: ?*const anyopaque) callconv(cc) Status {
    return T.NotImplemented;
}

// No encoder parameters (quality, compression ...) to set
pub fn GdipGetEncoderParameterListSize(_: P, _: ?*const T.GUID, out: ?*u32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = 0;
    return T.NotImplemented;
}

pub fn GdipGetEncoderParameterList(_: P, _: ?*const T.GUID, _: u32, _: ?*anyopaque) callconv(cc) Status {
    return T.NotImplemented;
}

// FRAMES: one, of FrameDimensionPage (a GIF's: Time)

const page_dim: T.GUID = .{ .Data1 = 0x7462dc86, .Data2 = 0x6180, .Data3 = 0x4c7e, .Data4 = .{ 0x8e, 0x3f, 0xee, 0x73, 0x33, 0xa7, 0xa4, 0x83 } };
const time_dim: T.GUID = .{ .Data1 = 0x6aedbd6d, .Data2 = 0x3fb5, .Data3 = 0x418a, .Data4 = .{ 0x83, 0xa6, 0x7f, 0x45, 0x22, 0x9d, 0xc8, 0x72 } };

pub fn GdipImageGetFrameDimensionsCount(p: P, out: ?*u32) callconv(cc) Status {
    _ = img(p) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = 1;
    return T.Ok;
}

pub fn GdipImageGetFrameDimensionsList(p: P, out: ?[*]T.GUID, n: u32) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    if (n < 1) return T.InvalidParameter;
    (out orelse return T.InvalidParameter)[0] = if (i.kind == .gif) time_dim else page_dim;
    return T.Ok;
}

pub fn GdipImageGetFrameCount(p: P, _: ?*const T.GUID, out: ?*u32) callconv(cc) Status {
    _ = img(p) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = 1;
    return T.Ok;
}

pub fn GdipImageSelectActiveFrame(p: P, _: ?*const T.GUID, index: u32) callconv(cc) Status {
    _ = img(p) orelse return T.InvalidParameter;
    return if (index == 0) T.Ok else T.InvalidParameter;
}

// PROPERTY ITEMS (EXIF, GIF delays): none kept

pub fn GdipGetPropertyCount(p: P, out: ?*u32) callconv(cc) Status {
    _ = img(p) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = 0;
    return T.Ok;
}

pub fn GdipGetPropertyIdList(p: P, n: u32, _: ?[*]u32) callconv(cc) Status {
    _ = img(p) orelse return T.InvalidParameter;
    return if (n == 0) T.Ok else T.InvalidParameter;
}

pub fn GdipGetPropertyItemSize(p: P, _: u32, out: ?*u32) callconv(cc) Status {
    _ = img(p) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = 0;
    return T.PropertyNotFound;
}

pub fn GdipGetPropertyItem(p: P, _: u32, _: u32, _: ?*anyopaque) callconv(cc) Status {
    _ = img(p) orelse return T.InvalidParameter;
    return T.PropertyNotFound;
}

pub fn GdipGetPropertySize(p: P, total: ?*u32, count: ?*u32) callconv(cc) Status {
    _ = img(p) orelse return T.InvalidParameter;
    (total orelse return T.InvalidParameter).* = 0;
    (count orelse return T.InvalidParameter).* = 0;
    return T.Ok;
}

pub fn GdipGetAllPropertyItems(p: P, _: u32, _: u32, _: ?*anyopaque) callconv(cc) Status {
    _ = img(p) orelse return T.InvalidParameter;
    return T.Ok;
}

pub fn GdipRemovePropertyItem(p: P, _: u32) callconv(cc) Status {
    _ = img(p) orelse return T.InvalidParameter;
    return T.PropertyNotFound;
}

pub fn GdipSetPropertyItem(p: P, _: ?*const anyopaque) callconv(cc) Status {
    _ = img(p) orelse return T.InvalidParameter;
    return T.PropertyNotSupported;
}

// HISTOGRAMS: 256 counts a channel; HistogramFormatARGB 0, PARGB 1,
// RGB 2, Gray 3, B 4, G 5, R 6, A 7

pub fn GdipBitmapGetHistogramSize(format: i32, out: ?*u32) callconv(cc) Status {
    if (format < 0 or format > 7) return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = 256;
    return T.Ok;
}

pub fn GdipBitmapGetHistogram(p: P, format: i32, n: u32, c0: ?[*]u32, c1: ?[*]u32, c2: ?[*]u32, c3: ?[*]u32) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    if (format < 0 or format > 7 or n < 256) return T.InvalidParameter;
    const want: usize = switch (format) {
        0, 1 => 4,
        2 => 3,
        else => 1,
    };
    const all = [4]?[*]u32{ c0, c1, c2, c3 };
    var ch: [4][]u32 = undefined;
    for (0..want) |k| {
        ch[k] = (all[k] orelse return T.InvalidParameter)[0..256];
        @memset(ch[k], 0);
    }
    var y: i32 = 0;
    while (y < i.height) : (y += 1) {
        var x: i32 = 0;
        while (x < i.width) : (x += 1) {
            const pm = i.get(x, y);
            const v = if (format == 1) pm else paint.unpremul(pm);
            const al = v >> 24;
            const r = (v >> 16) & 0xFF;
            const g = (v >> 8) & 0xFF;
            const b = v & 0xFF;
            switch (format) {
                0, 1 => for ([4]u32{ al, r, g, b }, 0..) |c, k| {
                    ch[k][c] += 1;
                },
                2 => for ([3]u32{ r, g, b }, 0..) |c, k| {
                    ch[k][c] += 1;
                },
                3 => ch[0][(76 * r + 150 * g + 29 * b) >> 8] += 1,
                4 => ch[0][b] += 1,
                5 => ch[0][g] += 1,
                6 => ch[0][r] += 1,
                else => ch[0][al] += 1,
            }
        }
    }
    return T.Ok;
}

// PALETTES: PaletteTypeCustom 0, Optimal 1, FixedBW 2, Halftone8 3,
// then 27, 64, 125, 216, 252, 256 colours (4-9)

const system16 = [16]u32{ 0xFF000000, 0xFF800000, 0xFF008000, 0xFF808000, 0xFF000080, 0xFF800080, 0xFF008080, 0xFF808080, 0xFFC0C0C0, 0xFFFF0000, 0xFF00FF00, 0xFFFFFF00, 0xFF0000FF, 0xFFFF00FF, 0xFF00FFFF, 0xFFFFFFFF };

// Into out: the entries' count and the ColorPalette flags
fn fixedPalette(kind: i32, transparent: bool, out: *[256]u32) ?struct { n: usize, flags: u32 } {
    var n: usize = 0;
    var flags: u32 = 4; // PaletteFlagsHalftone
    // levels of red, green, blue; halftones up to 216 add the
    // system colours first:
    const lv: [3]u32 = switch (kind) {
        2 => .{ 0, 0, 0 },
        3 => .{ 0, 0, 0 },
        4 => .{ 3, 3, 3 },
        5 => .{ 4, 4, 4 },
        6 => .{ 5, 5, 5 },
        7 => .{ 6, 6, 6 },
        8 => .{ 6, 7, 6 },
        9 => .{ 8, 8, 4 },
        else => return null,
    };
    if (kind == 2) {
        out[0] = 0xFF000000;
        out[1] = 0xFFFFFFFF;
        n = 2;
        flags = 2; // PaletteFlagsGrayScale
    } else if (kind <= 7) {
        @memcpy(out[0..16], &system16);
        n = 16;
    }
    if (lv[0] > 0) for (0..lv[0]) |r| for (0..lv[1]) |g| for (0..lv[2]) |b| {
        const rv: u32 = @intCast(r * 255 / (lv[0] - 1));
        const gv: u32 = @intCast(g * 255 / (lv[1] - 1));
        const bv: u32 = @intCast(b * 255 / (lv[2] - 1));
        out[n] = 0xFF000000 | rv << 16 | gv << 8 | bv;
        n += 1;
    };
    if (transparent) {
        // an extra entry, or the last one at 256:
        if (n == 256) n -= 1;
        out[n] = 0;
        n += 1;
        flags |= 1; // PaletteFlagsHasAlpha
    }
    return .{ .n = n, .flags = flags };
}

pub fn GdipInitializePalette(pal: ?*T.ColorPalette, kind: i32, _: i32, transparent: i32, _: P) callconv(cc) Status {
    const q = pal orelse return T.InvalidParameter;
    if (kind == 0) return T.Ok;
    if (kind == 1) return T.NotImplemented;
    var buf: [256]u32 = undefined;
    const f = fixedPalette(kind, transparent != 0, &buf) orelse return T.InvalidParameter;
    const e: [*]u32 = @ptrCast(&q.Entries);
    @memcpy(e[0..f.n], buf[0..f.n]);
    q.Count = @intCast(f.n);
    q.Flags = f.flags;
    return T.Ok;
}

// In place; indexed formats take the palette given or the fixed
// one of its type (no dithering)
pub fn GdipBitmapConvertFormat(p: P, format: i32, _: i32, kind: i32, pal: ?*T.ColorPalette, _: f32) callconv(cc) Status {
    const i = img(p) orelse return T.InvalidParameter;
    if (paint.bitsOf(format) == 0) return T.InvalidParameter;
    if (i.locked) return T.WrongState;
    if (format == i.format and pal == null) return T.Ok;
    const n = image.create(i.width, i.height, format) catch |e| return core.status(e);
    if (n.palette.len > 0) {
        var buf: [256]u32 = undefined;
        var src: []const u32 = &.{};
        if (pal) |q| {
            const e: [*]const u32 = @ptrCast(&q.Entries);
            src = e[0..q.Count];
        } else if (fixedPalette(kind, false, &buf)) |f| src = buf[0..f.n];
        const k = @min(src.len, n.palette.len);
        @memcpy(n.palette[0..k], src[0..k]);
    }
    var y: i32 = 0;
    while (y < i.height) : (y += 1) {
        var x: i32 = 0;
        while (x < i.width) : (x += 1) n.set(x, y, i.get(x, y));
    }
    // the new pixels into the old image:
    std.mem.swap([*]u8, &i.data, &n.data);
    std.mem.swap(bool, &i.owned, &n.owned);
    std.mem.swap([]u32, &i.palette, &n.palette);
    std.mem.swap(isize, &i.stride, &n.stride);
    std.mem.swap(i32, &i.format, &n.format);
    n.deinit();
    a.destroy(n);
    return T.Ok;
}

pub fn GdipImageSetAbort(p: P, abort: ?*anyopaque) callconv(cc) Status {
    (img(p) orelse return T.InvalidParameter).abort = abort;
    return T.Ok;
}

// Decoded when loaded: nothing left to check
pub fn GdipImageForceValidation(p: P) callconv(cc) Status {
    _ = img(p) orelse return T.InvalidParameter;
    return T.Ok;
}
