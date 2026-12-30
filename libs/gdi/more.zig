// MORE OF GDI32: flood fills, MaskBlt (a mask choosing between two
// raster operations), LineDDA's points, bounds, layout and mapper
// flags kept, glyph-index widths and extents, character placement
// (left to right, one glyph a character), the system region, colour
// adjustment and the gamma ramp kept, no colour management.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../gdi.zig");
const texts = @import("text.zig");
const regions = @import("regions.zig");
const palettes = @import("palettes.zig");
const gdi = zdos.gdi;
const w = zdos.win32;
const cc = core.cc;
const a = core.a;
const HDC = w.HDC;
const HGDIOBJ = w.HGDIOBJ;
const BOOL = w.BOOL;
const UINT = w.UINT;
const DWORD = w.DWORD;
const COLORREF = w.COLORREF;
const Rect = gdi.Rect;
const ABC = zdos.gdi_api.ABC;
const GDI_ERROR: u32 = 0xFFFFFFFF;

// FLOOD FILLS: FLOODFILLBORDER fills up to the colour, FLOODFILLSURFACE
// all of the colour; row by row from x, y within the clip

const FLOODFILLSURFACE = 1;

pub fn ExtFloodFill(hdc: HDC, x: i32, y: i32, col: COLORREF, kind: UINT) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const fill = core.brushColor(dc, dc.brush) orelse return 0;
    core.syncSource(dc);
    dc.drawn = true;
    const key = palettes.rgb(col) & 0xFFFFFF;
    const surface = kind == FLOODFILLSURFACE;
    const box = dc.clip.bounds().intersect(dc.surface.bounds());
    const px = x + dc.ox;
    const py = y + dc.oy;
    const Ctx = struct {
        dc: *core.Dc,
        box: Rect,
        key: u32,
        surface: bool,
        seen: std.DynamicBitSetUnmanaged,

        fn ok(c: *@This(), qx: i32, qy: i32) bool {
            if (!c.box.contains(qx, qy) or !c.dc.clip.contains(qx, qy)) return false;
            const i: usize = @intCast((qy - c.box.top) * c.box.width() + qx - c.box.left);
            if (c.seen.isSet(i)) return false;
            const v = c.dc.surface.get(qx, qy) & 0xFFFFFF;
            return if (c.surface) v == c.key else v != c.key;
        }

        fn mark(c: *@This(), qx: i32, qy: i32) void {
            c.seen.set(@intCast((qy - c.box.top) * c.box.width() + qx - c.box.left));
        }
    };
    if (box.isEmpty()) return 0;
    var ctx: Ctx = .{
        .dc = dc,
        .box = box,
        .key = key,
        .surface = surface,
        .seen = std.DynamicBitSetUnmanaged.initEmpty(a, @intCast(box.area())) catch return 0,
    };
    defer ctx.seen.deinit(a);
    if (!ctx.ok(px, py)) return 0;
    var stack: std.ArrayListUnmanaged([2]i32) = .empty;
    defer stack.deinit(a);
    stack.append(a, .{ px, py }) catch return 0;
    while (stack.pop()) |p| {
        if (!ctx.ok(p[0], p[1])) continue;
        // the run through p, then the rows above and below it:
        var l = p[0];
        var r = p[0];
        while (ctx.ok(l - 1, p[1])) l -= 1;
        while (ctx.ok(r + 1, p[1])) r += 1;
        var i = l;
        while (i <= r) : (i += 1) ctx.mark(i, p[1]);
        dc.surface.fill(.{ .left = l, .top = p[1], .right = r + 1, .bottom = p[1] + 1 }, fill, box);
        for ([_]i32{ p[1] - 1, p[1] + 1 }) |ny| {
            var nx = l;
            while (nx <= r) : (nx += 1) {
                if (!ctx.ok(nx, ny)) continue;
                stack.append(a, .{ nx, ny }) catch return 0;
                while (nx <= r and ctx.ok(nx + 1, ny)) nx += 1;
            }
        }
    }
    return 1;
}

pub fn FloodFill(hdc: HDC, x: i32, y: i32, col: COLORREF) callconv(cc) BOOL {
    return ExtFloodFill(hdc, x, y, col, 0);
}

// MASKBLT: where the mask's pixel is 1 (not black) the low ROP3,
// else the high byte's; each ROP3 by its truth table

fn rop(code: u8, s: u32, d: u32, p: u32) u32 {
    var r: u32 = 0;
    inline for (0..8) |i| {
        if (code >> i & 1 != 0) {
            const tp = if (i & 4 != 0) p else ~p;
            const ts = if (i & 2 != 0) s else ~s;
            const td = if (i & 1 != 0) d else ~d;
            r |= tp & ts & td;
        }
    }
    return r & 0xFFFFFF;
}

pub fn MaskBlt(hdc: HDC, x: i32, y: i32, cx: i32, cy: i32, hsrc: HDC, sx: i32, sy: i32, hmask: HGDIOBJ, mx: i32, my: i32, op: DWORD) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const fore: u8 = @truncate(op >> 16);
    const back: u8 = @truncate(op >> 24);
    const src: ?*core.Dc = core.dcOf(hsrc);
    if (src) |s| core.syncSource(s);
    var mask: ?*core.Bitmap = null;
    if (hmask != 0) {
        mask = core.bitmapOf(hmask) orelse return 0;
        core.syncDib(mask.?);
    }
    const pat = core.brushColor(dc, dc.brush) orelse 0;
    dc.drawn = true;
    const target = Rect.xywh(x + dc.ox, y + dc.oy, @max(cx, 0), @max(cy, 0));
    for (dc.clip.items()) |clip| {
        const area = target.intersect(clip).intersect(dc.surface.bounds());
        if (area.isEmpty()) continue;
        var py = area.top;
        while (py < area.bottom) : (py += 1) {
            const row = dc.surface.row(py);
            var px = area.left;
            while (px < area.right) : (px += 1) {
                const ix = px - target.left;
                const iy = py - target.top;
                const s: u32 = if (src) |sd| sd.surface.get(sx + sd.ox + ix, sy + sd.oy + iy) else 0;
                const on = if (mask) |m| m.surface.get(mx + ix, my + iy) & 0xFFFFFF != 0 else true;
                const d = &row[@intCast(px)];
                d.* = rop(if (on) fore else back, s, d.*, pat);
            }
        }
    }
    return 1;
}

pub fn GetBrushOrgEx(hdc: HDC, out: ?*w.POINT) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    (out orelse return 0).* = .{ .x = dc.brush_org[0], .y = dc.brush_org[1] };
    return 1;
}

pub fn SetPixelV(hdc: HDC, x: i32, y: i32, col: COLORREF) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    var c = dc.canvas();
    c.fill(Rect.xywh(x + dc.ox, y + dc.oy, 1, 1), palettes.rgb(col));
    return 1;
}

const LINEDDAPROC = zdos.gdi_api.LINEDDAPROC;

// Each point from the start up to the end, which isn't one
pub fn LineDDA(x0: i32, y0: i32, x1: i32, y1: i32, proc: ?LINEDDAPROC, data: w.LPARAM) callconv(cc) BOOL {
    const f = proc orelse return 0;
    const dx: i64 = x1 - x0;
    const dy: i64 = y1 - y0;
    const n: i64 = @intCast(@max(@abs(dx), @abs(dy)));
    var i: i64 = 0;
    while (i < n) : (i += 1) {
        const px = x0 + @as(i32, @intCast(@divFloor(dx * i * 2 + n, n * 2)));
        const py = y0 + @as(i32, @intCast(@divFloor(dy * i * 2 + n, n * 2)));
        f(px, py, data);
    }
    return 1;
}

// BOUNDS: kept as set; drawing doesn't add to them

const DCB_RESET = 1;
const DCB_ACCUMULATE = 2;
const DCB_SET = 3;
const DCB_ENABLE = 4;
const DCB_DISABLE = 8;

fn boundsState(dc: *const core.Dc) UINT {
    return if (dc.bounds.isEmpty()) DCB_RESET else DCB_SET;
}

pub fn GetBoundsRect(hdc: HDC, out: ?*w.RECT, flags: UINT) callconv(cc) UINT {
    const dc = core.dcOf(hdc) orelse return 0;
    const o = out orelse return 0;
    const st = boundsState(dc);
    o.* = dc.bounds;
    if (flags & DCB_RESET != 0) dc.bounds = .{};
    return st;
}

pub fn SetBoundsRect(hdc: HDC, r: ?*const w.RECT, flags: UINT) callconv(cc) UINT {
    const dc = core.dcOf(hdc) orelse return 0;
    const old = boundsState(dc) | @as(UINT, if (dc.bounds_on) DCB_ENABLE else DCB_DISABLE);
    if (flags & DCB_RESET != 0) dc.bounds = .{};
    if (flags & DCB_ACCUMULATE != 0) if (r) |p| {
        dc.bounds = if (dc.bounds.isEmpty()) p.* else dc.bounds.hull(p.*);
    };
    if (flags & DCB_ENABLE != 0) dc.bounds_on = true;
    if (flags & DCB_DISABLE != 0) dc.bounds_on = false;
    return old;
}

// LAYOUT: LAYOUT_RTL is kept and read back; the picture isn't
// mirrored (all drawing stays left to right)

pub fn SetLayout(hdc: HDC, layout: DWORD) callconv(cc) DWORD {
    const dc = core.dcOf(hdc) orelse return GDI_ERROR;
    defer dc.layout = layout;
    return dc.layout;
}

pub fn GetLayout(hdc: HDC) callconv(cc) DWORD {
    const dc = core.dcOf(hdc) orelse return GDI_ERROR;
    return dc.layout;
}

var mapper: DWORD = 0;

pub fn SetMapperFlags(hdc: HDC, flags: DWORD) callconv(cc) DWORD {
    _ = core.dcOf(hdc) orelse return GDI_ERROR;
    defer mapper = flags;
    return mapper;
}

// TEXT: the extra kept, not spread over the breaks

pub fn SetTextJustification(hdc: HDC, extra: i32, breaks: i32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    dc.justify = if (breaks == 0) 0 else extra;
    dc.justify_breaks = breaks;
    return 1;
}

const FONTSIGNATURE = zdos.gdi_api.FONTSIGNATURE;

// ANSI_CHARSET: Basic Latin and Latin-1 (its Unicode and code page bits)
pub fn GetTextCharsetInfo(hdc: HDC, sig: ?*FONTSIGNATURE, _: DWORD) callconv(cc) i32 {
    _ = core.dcOf(hdc) orelse return -1; // DEFAULT_CHARSET's 1 isn't it
    if (sig) |s| s.* = .{ .fsUsb = .{ 0x3, 0, 0, 0 }, .fsCsb = .{ 0x1, 0 } };
    return 0;
}

const ABCFLOAT = zdos.gdi_api.ABCFLOAT;

pub fn GetCharABCWidthsFloatW(hdc: HDC, first: UINT, last: UINT, out: ?[*]ABCFLOAT) callconv(cc) BOOL {
    const o = out orelse return 0;
    if (last < first) return 0;
    for (first..last + 1, 0..) |cp, i| {
        var wd: i32 = 0;
        if (texts.GetCharWidth32W(hdc, @intCast(cp), @intCast(cp), @ptrCast(&wd)) == 0) return 0;
        o[i] = .{ .abcfA = 0, .abcfB = @floatFromInt(wd), .abcfC = 0 };
    }
    return 1;
}

pub fn GetCharABCWidthsFloatA(hdc: HDC, first: UINT, last: UINT, out: ?[*]ABCFLOAT) callconv(cc) BOOL {
    return GetCharABCWidthsFloatW(hdc, first, last, out);
}

// A glyph's advance: TrueType's by its index, the bitmap font's
// glyphs are its characters
fn glyphWidth(f: *gdi.Font, index: u32) i32 {
    if (f.ttf) |*t| {
        t.face.loadGlyph(index, 1 << 16) catch return 0; // light hinting
        return @intCast((t.face.glyph.advance.x + 32) >> 6);
    }
    var b: [4]u8 = undefined;
    const k = std.unicode.utf8Encode(@intCast(@min(index, 0x10FFFF)), &b) catch return 0;
    return f.measure(b[0..k]);
}

// The glyphs first.. (pgi null) or pgi's, no overhangs
pub fn GetCharABCWidthsI(hdc: HDC, first: UINT, n: UINT, pgi: ?[*]const u16, out: ?[*]ABC) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const f = core.fontOf(dc) orelse return 0;
    const o = out orelse return 0;
    for (0..n) |i| {
        const g: u32 = if (pgi) |p| p[i] else first + @as(u32, @intCast(i));
        o[i] = .{ .abcA = 0, .abcB = @intCast(@max(0, glyphWidth(f, g))), .abcC = 0 };
    }
    return 1;
}

pub fn GetTextExtentPointI(hdc: HDC, pgi: ?[*]const u16, n: i32, size: ?*w.SIZE) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const f = core.fontOf(dc) orelse return 0;
    const s = size orelse return 0;
    var total: i32 = 0;
    if (pgi) |p| for (p[0..@intCast(@max(n, 0))]) |g| {
        total += glyphWidth(f, g) + dc.char_extra;
    };
    s.* = .{ .cx = total, .cy = f.height() };
    return 1;
}

// CHARACTER PLACEMENT: as written, left to right, one glyph each

const GCP_MAXEXTENT = 0x00100000;
const GCPCLASS_LATIN = 1;

fn placement(comptime C: type, hdc: HDC, s: ?[*]const C, n: i32, max: i32, res: anytype, flags: DWORD) DWORD {
    const p = s orelse return 0;
    var wide: [1024]u16 = undefined;
    const count: usize = @min(@as(usize, @intCast(@max(n, 0))), wide.len);
    for (p[0..count], 0..) |c, i| wide[i] = c;
    var ends: [1024]i32 = undefined;
    var fit: i32 = 0;
    var size: w.SIZE = .{};
    const limit: i32 = if (flags & GCP_MAXEXTENT != 0 and max >= 0) max else std.math.maxInt(i32);
    if (texts.GetTextExtentExPointW(hdc, &wide, @intCast(count), limit, &fit, &ends, &size) == 0) return 0;
    const used: usize = @intCast(if (flags & GCP_MAXEXTENT != 0) fit else @as(i32, @intCast(count)));
    const width: i32 = if (used == 0) 0 else ends[used - 1];
    if (res) |r| {
        const m = @min(used, r.nGlyphs);
        for (0..m) |i| {
            const before: i32 = if (i == 0) 0 else ends[i - 1];
            if (r.lpOutString) |o| o[i] = p[i];
            if (r.lpOrder) |o| o[i] = @intCast(i);
            if (r.lpDx) |o| o[i] = ends[i] - before;
            if (r.lpCaretPos) |o| o[i] = before;
            if (r.lpClass) |o| o[i] = GCPCLASS_LATIN;
        }
        if (r.lpGlyphs) |o| _ = texts.GetGlyphIndicesW(hdc, &wide, @intCast(m), o, 0);
        r.nGlyphs = @intCast(m);
        r.nMaxFit = @intCast(used);
    }
    return @as(DWORD, @as(u16, @truncate(@as(u32, @bitCast(size.cy))))) << 16 | @as(u16, @truncate(@as(u32, @bitCast(width))));
}

pub fn GetCharacterPlacementW(hdc: HDC, s: ?[*]const u16, n: i32, max: i32, res: ?*zdos.gdi_api.GCP_RESULTSW, flags: DWORD) callconv(cc) DWORD {
    return placement(u16, hdc, s, n, max, res, flags);
}

pub fn GetCharacterPlacementA(hdc: HDC, s: ?[*]const u8, n: i32, max: i32, res: ?*zdos.gdi_api.GCP_RESULTSA, flags: DWORD) callconv(cc) DWORD {
    return placement(u8, hdc, s, n, max, res, flags);
}

// REGIONS: the system region (the DC's whole area, the program's
// clip not counted, in its own units); the clip (CLIPRGN, APIRGN)

const CLIPRGN = 1;
const METARGN = 2;
const APIRGN = 3;
const SYSRGN = 4;

pub fn GetRandomRgn(hdc: HDC, h: HGDIOBJ, which: i32) callconv(cc) i32 {
    const dc = core.dcOf(hdc) orelse return -1;
    const g = regions.regionOf(h) orelse return -1;
    switch (which) {
        CLIPRGN, APIRGN => return regions.GetClipRgn(hdc, h),
        METARGN => return 0,
        SYSRGN => {
            const base = &(dc.base_clip orelse return 0);
            g.copyFrom(base) catch return -1;
            g.offset(-dc.base_ox, -dc.base_oy);
            return 1;
        },
        else => return -1,
    }
}

pub fn CreatePolyPolygonRgn(pts: ?[*]const w.POINT, counts: ?[*]const i32, n: i32, mode: i32) callconv(cc) HGDIOBJ {
    const p = pts orelse return 0;
    const c = counts orelse return 0;
    if (n <= 0) return 0;
    return regions.polygons(p, c[0..@intCast(n)], mode);
}

// BITMAPS

const BITMAP = zdos.gdi_api.BITMAP;

pub fn CreateBitmapIndirect(bm: ?*const BITMAP) callconv(cc) HGDIOBJ {
    const b = bm orelse return 0;
    return core.CreateBitmap(b.bmWidth, b.bmHeight, b.bmPlanes, b.bmBitsPixel, b.bmBits);
}

// Its size in 0.1 mm, as SetBitmapDimensionEx's (nothing uses it)
pub fn GetBitmapDimensionEx(h: HGDIOBJ, out: ?*w.SIZE) callconv(cc) BOOL {
    const b = core.bitmapOf(h) orelse return 0;
    (out orelse return 0).* = .{ .cx = b.dim[0], .cy = b.dim[1] };
    return 1;
}

pub fn SetBitmapDimensionEx(h: HGDIOBJ, cx: i32, cy: i32, old: ?*w.SIZE) callconv(cc) BOOL {
    const b = core.bitmapOf(h) orelse return 0;
    if (old) |o| o.* = .{ .cx = b.dim[0], .cy = b.dim[1] };
    b.dim = .{ cx, cy };
    return 1;
}

// STATE KEPT: colour adjustment, batching, the gamma ramp

var adjust: [24]u8 = blk: {
    var d: [24]u8 = @splat(0);
    // caSize 24, gammas and the reference white 10000:
    for (.{ 0, 6, 8, 10, 14 }) |at| {
        const v: u16 = if (at == 0) 24 else 10000;
        d[at] = @truncate(v);
        d[at + 1] = @truncate(v >> 8);
    }
    break :blk d;
};

pub fn SetColorAdjustment(hdc: HDC, ca: ?*const anyopaque) callconv(cc) BOOL {
    _ = core.dcOf(hdc) orelse return 0;
    const p: *const [24]u8 = @ptrCast(ca orelse return 0);
    adjust = p.*;
    return 1;
}

pub fn GetColorAdjustment(hdc: HDC, ca: ?*anyopaque) callconv(cc) BOOL {
    _ = core.dcOf(hdc) orelse return 0;
    const p: *[24]u8 = @ptrCast(ca orelse return 0);
    p.* = adjust;
    return 1;
}

var batch: DWORD = 20;

// Nothing is batched here (GdiFlush has nothing to do)
pub fn GdiSetBatchLimit(n: DWORD) callconv(cc) DWORD {
    defer batch = if (n == 0) 20 else n;
    return batch;
}

pub fn GdiComment(hdc: HDC, _: UINT, _: ?*const anyopaque) callconv(cc) BOOL {
    _ = core.dcOf(hdc) orelse return 0;
    return 1;
}

var ramp: ?[3 * 256]u16 = null;

// Kept and read back (the display isn't changed); identity at first
pub fn SetDeviceGammaRamp(hdc: HDC, r: ?*const anyopaque) callconv(cc) BOOL {
    _ = core.dcOf(hdc) orelse return 0;
    const p: *const [3 * 256]u16 = @ptrCast(@alignCast(r orelse return 0));
    ramp = p.*;
    return 1;
}

pub fn GetDeviceGammaRamp(hdc: HDC, r: ?*anyopaque) callconv(cc) BOOL {
    _ = core.dcOf(hdc) orelse return 0;
    const p: *[3 * 256]u16 = @ptrCast(@alignCast(r orelse return 0));
    if (ramp) |k| {
        p.* = k;
    } else for (p, 0..) |*v, i| {
        v.* = @intCast((i % 256) * 257);
    }
    return 1;
}

// COLOUR MANAGEMENT: none (no profile, ICM stays off)

const ICM_OFF = 1;
const ICM_ON = 2;
const ICM_QUERY = 3;

pub fn SetICMMode(hdc: HDC, mode: i32) callconv(cc) i32 {
    _ = core.dcOf(hdc) orelse return 0;
    return switch (mode) {
        ICM_OFF => 1,
        ICM_QUERY => ICM_OFF,
        else => 0,
    };
}

pub fn GetICMProfileW(_: HDC, _: ?*DWORD, _: ?[*]u16) callconv(cc) BOOL {
    return 0;
}

pub fn GetICMProfileA(_: HDC, _: ?*DWORD, _: ?[*]u8) callconv(cc) BOOL {
    return 0;
}

// The same DC, its mode as it was
pub fn ResetDCW(hdc: HDC, _: ?*const anyopaque) callconv(cc) HDC {
    _ = core.dcOf(hdc) orelse return 0;
    return hdc;
}

pub fn ResetDCA(hdc: HDC, mode: ?*const anyopaque) callconv(cc) HDC {
    return ResetDCW(hdc, mode);
}
