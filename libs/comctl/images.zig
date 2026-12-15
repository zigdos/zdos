// IMAGE LISTS: pictures of one size, one under another in a 32-bit
// DIB section with premultiplied alpha; a mask (white where
// transparent) in another. Drawn by AlphaBlend.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../comctl.zig");
const w = zdos.win32;
const cc = core.cc;
const BOOL = w.BOOL;
const UINT = w.UINT;
const HANDLE = w.HANDLE;
const HDC = w.HDC;
const COLORREF = w.COLORREF;
const BIH = zdos.gdi_api.BITMAPINFOHEADER;
const a = core.a;

const CLR_NONE: u32 = 0xFFFFFFFF;
const CLR_DEFAULT: u32 = 0xFF000000;
const ILC_MASK = 0x0001;
const ILD_MASK = 0x0010;
const ILD_IMAGE = 0x0020;
const ILD_BLEND25 = 0x0002;
const ILD_BLEND50 = 0x0004;
const SRCCOPY: u32 = 0x00CC0020;
const SRCAND: u32 = 0x008800C6;
const SRCPAINT: u32 = 0x00EE0086;

const Pic = struct {
    hbm: HANDLE = 0,
    bits: [*]u32 = undefined,
};

pub const List = struct {
    magic: u32 = 0x494D4C53, // "IMLS": a handle is checked
    cx: i32,
    cy: i32,
    flags: UINT,
    count: usize = 0,
    cap: usize = 0,
    grow: usize,
    image: Pic = .{},
    mask: Pic = .{},
    bk: u32 = CLR_NONE,
    dc: HDC = 0,
    overlays: [15]i32 = @splat(-1), // SetOverlayImage's 1 to 15
};

pub fn listOf(h: usize) ?*List {
    if (h == 0 or h % @alignOf(List) != 0) return null;
    const l: *List = @ptrFromInt(h);
    return if (l.magic == 0x494D4C53) l else null;
}

// A top-down 32-bit DIB section, black
fn section(width: i32, height: i32) ?Pic {
    var bih = std.mem.zeroes(BIH);
    bih.biSize = @sizeOf(BIH);
    bih.biWidth = width;
    bih.biHeight = -height;
    bih.biPlanes = 1;
    bih.biBitCount = 32;
    var bits: ?*anyopaque = null;
    const h = core.gdi.CreateDIBSection(0, &bih, 0, &bits, null, 0);
    if (h == 0 or bits == null) return null;
    return .{ .hbm = h, .bits = @ptrCast(@alignCast(bits.?)) };
}

fn px(l: *const List) usize {
    return @intCast(l.cx * l.cy);
}

// Room for n images; the old ones kept
fn reserve(l: *List, n: usize) bool {
    if (n <= l.cap) return true;
    const cap = @max(n, l.cap + @max(l.grow, 4));
    const img = section(l.cx, l.cy * @as(i32, @intCast(cap))) orelse return false;
    const msk = section(l.cx, l.cy * @as(i32, @intCast(cap))) orelse {
        _ = core.gdi.DeleteObject(img.hbm);
        return false;
    };
    @memset(msk.bits[0 .. cap * px(l)], 0xFFFFFF);
    if (l.cap > 0) {
        @memcpy(img.bits[0 .. l.count * px(l)], l.image.bits[0 .. l.count * px(l)]);
        @memcpy(msk.bits[0 .. l.count * px(l)], l.mask.bits[0 .. l.count * px(l)]);
        freePics(l);
    }
    l.image = img;
    l.mask = msk;
    l.cap = cap;
    return true;
}

fn freePics(l: *List) void {
    if (l.dc != 0) {
        _ = core.gdi.DeleteDC(l.dc);
        l.dc = 0;
    }
    if (l.image.hbm != 0) _ = core.gdi.DeleteObject(l.image.hbm);
    if (l.mask.hbm != 0) _ = core.gdi.DeleteObject(l.mask.hbm);
    l.image = .{};
    l.mask = .{};
}

pub fn ImageList_Create(cx: i32, cy: i32, flags: UINT, initial: i32, grow: i32) callconv(cc) usize {
    if (cx <= 0 or cy <= 0 or !core.setup()) return 0;
    const l = a.create(List) catch return 0;
    l.* = .{ .cx = cx, .cy = cy, .flags = flags, .grow = @intCast(@max(grow, 1)) };
    if (!reserve(l, @intCast(@max(initial, 1)))) {
        a.destroy(l);
        return 0;
    }
    return @intFromPtr(l);
}

pub fn ImageList_Destroy(h: usize) callconv(cc) BOOL {
    const l = listOf(h) orelse return 0;
    freePics(l);
    l.magic = 0;
    a.destroy(l);
    return 1;
}

pub fn ImageList_GetImageCount(h: usize) callconv(cc) i32 {
    const l = listOf(h) orelse return 0;
    return @intCast(l.count);
}

pub fn ImageList_SetImageCount(h: usize, n: UINT) callconv(cc) BOOL {
    const l = listOf(h) orelse return 0;
    if (!reserve(l, n)) return 0;
    if (n > l.count) {
        @memset(l.image.bits[l.count * px(l) .. n * px(l)], 0);
        @memset(l.mask.bits[l.count * px(l) .. n * px(l)], 0xFFFFFF);
    }
    l.count = n;
    return 1;
}

pub fn ImageList_GetIconSize(h: usize, cx: ?*i32, cy: ?*i32) callconv(cc) BOOL {
    const l = listOf(h) orelse return 0;
    if (cx) |p| p.* = l.cx;
    if (cy) |p| p.* = l.cy;
    return 1;
}

// A new size empties the list (Windows' rule)
pub fn ImageList_SetIconSize(h: usize, cx: i32, cy: i32) callconv(cc) BOOL {
    const l = listOf(h) orelse return 0;
    if (cx <= 0 or cy <= 0) return 0;
    freePics(l);
    l.cx = cx;
    l.cy = cy;
    l.count = 0;
    l.cap = 0;
    return @intFromBool(reserve(l, l.grow));
}

pub fn ImageList_SetBkColor(h: usize, c: COLORREF) callconv(cc) COLORREF {
    const l = listOf(h) orelse return CLR_NONE;
    defer l.bk = c;
    return l.bk;
}

pub fn ImageList_GetBkColor(h: usize) callconv(cc) COLORREF {
    const l = listOf(h) orelse return CLR_NONE;
    return l.bk;
}

// A bitmap's pixels, top-down, 0x00RRGGBB (alpha bits kept)
fn pixelsOf(hbm: HANDLE, width: *i32, height: *i32) ?[]u32 {
    var bm: extern struct { t: i32, w: i32, h: i32, wb: i32, planes: u16, bpp: u16, bits: ?*anyopaque } = undefined;
    if (core.gdi.GetObjectW(hbm, @sizeOf(@TypeOf(bm)), &bm) == 0) return null;
    if (bm.w <= 0 or bm.h <= 0) return null;
    const n: usize = @intCast(bm.w * bm.h);
    const buf = a.alloc(u32, n) catch return null;
    var bih = std.mem.zeroes(BIH);
    bih.biSize = @sizeOf(BIH);
    bih.biWidth = bm.w;
    bih.biHeight = -bm.h;
    bih.biPlanes = 1;
    bih.biBitCount = 32;
    if (core.gdi.GetDIBits(0, hbm, 0, @intCast(bm.h), buf.ptr, &bih, 0) == 0) {
        a.free(buf);
        return null;
    }
    width.* = bm.w;
    height.* = bm.h;
    return buf;
}

// A bitmap's top left pixel (0x00RRGGBB)
pub fn topLeft(hbm: HANDLE) ?u32 {
    var bw: i32 = 0;
    var bh: i32 = 0;
    const pic = pixelsOf(hbm, &bw, &bh) orelse return null;
    defer a.free(pic);
    return pic[0] & 0xFFFFFF;
}

// Images are kept premultiplied (alpha in the top byte), for AlphaBlend
fn premultiplied(al: u32, v: u32) u32 {
    return al << 24 | ((v >> 16 & 0xFF) * al / 255) << 16 | ((v >> 8 & 0xFF) * al / 255) << 8 | ((v & 0xFF) * al / 255);
}

// Each cx-wide slice of a bitmap strip as an image from index at;
// transparent where the mask's pixel is white (or the color key)
fn addStrip(l: *List, at: usize, hbm: HANDLE, hmask: HANDLE, key: ?u32) i32 {
    var bw: i32 = 0;
    var bh: i32 = 0;
    const pic = pixelsOf(hbm, &bw, &bh) orelse return -1;
    defer a.free(pic);
    var mw: i32 = 0;
    var mh: i32 = 0;
    const msk: ?[]u32 = if (hmask != 0) pixelsOf(hmask, &mw, &mh) else null;
    defer if (msk) |m| a.free(m);
    const n: usize = @intCast(@max(1, @divTrunc(bw, l.cx)));
    if (!reserve(l, @max(l.count, at + n))) return -1;
    const masked = l.flags & ILC_MASK != 0;
    const key_c: ?u32 = if (key) |c| (if (c == top_left) (if (pic.len > 0) pic[0] & 0xFFFFFF else null) else c) else null;
    // a 32-bit bitmap with alpha of its own: kept (else opaque or clear):
    var has_alpha = false;
    for (pic) |v| if (v >> 24 != 0) {
        has_alpha = true;
        break;
    };
    for (0..n) |k| {
        const base = (at + k) * px(l);
        for (0..@intCast(l.cy)) |y| for (0..@intCast(l.cx)) |x| {
            const sx = k * @as(usize, @intCast(l.cx)) + x;
            const o = base + y * @as(usize, @intCast(l.cx)) + x;
            if (y >= bh or sx >= bw) {
                l.image.bits[o] = 0;
                l.mask.bits[o] = 0xFFFFFF;
                continue;
            }
            const v = pic[y * @as(usize, @intCast(bw)) + sx];
            var clear = false;
            if (masked) {
                if (key_c) |c| clear = (v & 0xFFFFFF) == c;
                if (msk) |m| if (y < mh and sx < mw) {
                    clear = (m[y * @as(usize, @intCast(mw)) + sx] & 0xFFFFFF) != 0;
                };
            }
            const al: u32 = if (clear) 0 else if (has_alpha) v >> 24 else 255;
            l.image.bits[o] = premultiplied(al, v);
            l.mask.bits[o] = if (al == 0) 0xFFFFFF else 0;
        };
    }
    l.count = @max(l.count, at + n);
    return @intCast(at);
}

pub fn ImageList_Add(h: usize, hbm: HANDLE, hmask: HANDLE) callconv(cc) i32 {
    const l = listOf(h) orelse return -1;
    return addStrip(l, l.count, hbm, hmask, null);
}

// The mask colour key (as Windows'); CLR_DEFAULT: the bitmap's
// top left pixel's, CLR_NONE: none
pub fn ImageList_AddMasked(h: usize, hbm: HANDLE, key: COLORREF) callconv(cc) i32 {
    const l = listOf(h) orelse return -1;
    const k: ?u32 = switch (key) {
        0xFF000000 => top_left,
        0xFFFFFFFF => null,
        else => w.rgb(key),
    };
    return addStrip(l, l.count, hbm, 0, k);
}

// addStrip's key: the top left pixel's colour
const top_left: u32 = 0xFF000000;

pub fn ImageList_Replace(h: usize, i: i32, hbm: HANDLE, hmask: HANDLE) callconv(cc) BOOL {
    const l = listOf(h) orelse return 0;
    if (i < 0 or i >= l.count) return 0;
    return @intFromBool(addStrip(l, @intCast(i), hbm, hmask, null) >= 0);
}

// An icon's pixels (USER's GetIconInfo: colours with alpha) as
// image i (-1: a new one at the end), averaged to the list's size
pub fn ImageList_ReplaceIcon(h: usize, i: i32, icon: HANDLE) callconv(cc) i32 {
    const l = listOf(h) orelse return -1;
    const at: usize = if (i < 0) l.count else @intCast(i);
    if (at > l.count) return -1;
    if (!reserve(l, at + 1)) return -1;
    const dst_img = l.image.bits[at * px(l) .. (at + 1) * px(l)];
    const dst_msk = l.mask.bits[at * px(l) .. (at + 1) * px(l)];
    @memset(dst_img, 0);
    @memset(dst_msk, 0xFFFFFF);
    l.count = @max(l.count, at + 1);
    if (!core.setup()) return @intCast(at);
    var ii: zdos.user_api.ICONINFO = undefined;
    if (core.user.GetIconInfo(icon, &ii) == 0) return @intCast(at);
    defer {
        if (ii.hbmColor != 0) _ = core.gdi.DeleteObject(ii.hbmColor);
        if (ii.hbmMask != 0) _ = core.gdi.DeleteObject(ii.hbmMask);
    }
    var sw: i32 = 0;
    var sh: i32 = 0;
    const pic = pixelsOf(ii.hbmColor, &sw, &sh) orelse return @intCast(at);
    defer a.free(pic);
    const dw: usize = @intCast(l.cx);
    const dh: usize = @intCast(l.cy);
    const uw: usize = @intCast(sw);
    const uh: usize = @intCast(sh);
    for (0..dh) |y| for (0..dw) |x| {
        const x0 = x * uw / dw;
        const x1 = @max(x0 + 1, (x + 1) * uw / dw);
        const y0 = y * uh / dh;
        const y1 = @max(y0 + 1, (y + 1) * uh / dh);
        var sa: u32 = 0;
        var sr: u32 = 0;
        var sg: u32 = 0;
        var sb: u32 = 0;
        var n: u32 = 0;
        for (y0..y1) |yy| for (x0..x1) |xx| {
            const p = pic[yy * uw + xx];
            const al = p >> 24;
            sa += al;
            sr += (p >> 16 & 0xFF) * al;
            sg += (p >> 8 & 0xFF) * al;
            sb += (p & 0xFF) * al;
            n += 1;
        };
        const al = sa / n;
        // premultiplied: each colour's average weighted by alpha:
        dst_img[y * dw + x] = al << 24 | (sr / 255 / n) << 16 | (sg / 255 / n) << 8 | (sb / 255 / n);
        dst_msk[y * dw + x] = if (al == 0) 0xFFFFFF else 0;
    };
    return @intCast(at);
}

// Image i as an icon (its alpha kept)
pub fn ImageList_GetIcon(h: usize, i: i32, _: UINT) callconv(cc) HANDLE {
    const l = listOf(h) orelse return 0;
    if (i < 0 or i >= l.count or !core.setup()) return 0;
    const sec = section(l.cx, l.cy) orelse return 0;
    defer _ = core.gdi.DeleteObject(sec.hbm);
    const src = l.image.bits[@as(usize, @intCast(i)) * px(l) ..][0..px(l)];
    for (src, 0..) |p, k| {
        const al = p >> 24;
        // back to straight alpha:
        if (al == 0) {
            sec.bits[k] = 0;
            continue;
        }
        const r: u32 = @min(255, (p >> 16 & 0xFF) * 255 / al);
        const g: u32 = @min(255, (p >> 8 & 0xFF) * 255 / al);
        const b: u32 = @min(255, (p & 0xFF) * 255 / al);
        sec.bits[k] = al << 24 | r << 16 | g << 8 | b;
    }
    const mask = core.gdi.CreateBitmap(l.cx, l.cy, 1, 1, null);
    defer _ = core.gdi.DeleteObject(mask);
    const ii: zdos.user_api.ICONINFO = .{ .fIcon = 1, .xHotspot = 0, .yHotspot = 0, .hbmMask = mask, .hbmColor = sec.hbm };
    return core.user.CreateIconIndirect(&ii);
}

pub fn ImageList_Remove(h: usize, i: i32) callconv(cc) BOOL {
    const l = listOf(h) orelse return 0;
    if (i < 0) {
        l.count = 0;
        return 1;
    }
    if (i >= l.count) return 0;
    const at: usize = @intCast(i);
    const p = px(l);
    std.mem.copyForwards(u32, l.image.bits[at * p .. (l.count - 1) * p], l.image.bits[(at + 1) * p .. l.count * p]);
    std.mem.copyForwards(u32, l.mask.bits[at * p .. (l.count - 1) * p], l.mask.bits[(at + 1) * p .. l.count * p]);
    l.count -= 1;
    return 1;
}

const IMAGEINFO = zdos.comctl_api.IMAGEINFO;

pub fn ImageList_GetImageInfo(h: usize, i: i32, out: ?*IMAGEINFO) callconv(cc) BOOL {
    const l = listOf(h) orelse return 0;
    const o = out orelse return 0;
    if (i < 0 or i >= l.count) return 0;
    o.* = .{ .hbmImage = l.image.hbm, .hbmMask = l.mask.hbm, .Unused1 = 0, .Unused2 = 0, .rcImage = w.RECT.xywh(0, i * l.cy, l.cx, l.cy) };
    return 1;
}

pub fn ImageList_Duplicate(h: usize) callconv(cc) usize {
    const l = listOf(h) orelse return 0;
    const n = ImageList_Create(l.cx, l.cy, l.flags, @intCast(@max(l.count, 1)), @intCast(l.grow));
    const d = listOf(n) orelse return 0;
    @memcpy(d.image.bits[0 .. l.count * px(l)], l.image.bits[0 .. l.count * px(l)]);
    @memcpy(d.mask.bits[0 .. l.count * px(l)], l.mask.bits[0 .. l.count * px(l)]);
    d.count = l.count;
    d.bk = l.bk;
    d.overlays = l.overlays;
    return n;
}

// The program's bitmap resource as a list of cx-wide images
pub fn ImageList_LoadImageW(inst: HANDLE, name: usize, cx: i32, grow: i32, key: COLORREF, kind: UINT, flags: UINT) callconv(cc) usize {
    const hbm = core.user.LoadImageW(inst, name, kind, 0, 0, flags);
    if (hbm == 0 or kind != 0) return 0;
    defer _ = core.gdi.DeleteObject(hbm);
    var bw: i32 = 0;
    var bh: i32 = 0;
    const pic = pixelsOf(hbm, &bw, &bh) orelse return 0;
    a.free(pic);
    const width = if (cx > 0) cx else bh;
    const h = ImageList_Create(width, bh, if (key != CLR_NONE) ILC_MASK | 0x20 else 0x20, @max(1, @divTrunc(bw, width)), grow);
    const l = listOf(h) orelse return 0;
    _ = addStrip(l, 0, hbm, 0, if (key != CLR_NONE) w.rgb(key) else null);
    return h;
}

// THE DRAWING

fn source(l: *List, pic: HANDLE) HDC {
    if (l.dc == 0) l.dc = core.gdi.CreateCompatibleDC(0);
    _ = core.gdi.SelectObject(l.dc, pic);
    return l.dc;
}

fn draw(l: *List, i: i32, hdc: HDC, x: i32, y: i32, dw: i32, dh: i32, bk: u32, style: UINT) BOOL {
    if (i < 0 or i >= l.count) return 0;
    const cw = if (dw > 0) @min(dw, l.cx) else l.cx;
    const ch = if (dh > 0) @min(dh, l.cy) else l.cy;
    const sy = i * l.cy;
    if (style & ILD_MASK != 0) {
        _ = core.gdi.BitBlt(hdc, x, y, cw, ch, source(l, l.mask.hbm), 0, sy, SRCCOPY);
        return 1;
    }
    // the background (the list's, or the one asked for), then the image
    // blended over it (its alpha; ILD_BLEND: half):
    const back = if (bk == CLR_DEFAULT) l.bk else bk;
    if (back != CLR_NONE and back != CLR_DEFAULT) core.fill(hdc, w.RECT.xywh(x, y, cw, ch), back);
    const bf: zdos.gdi_api.BLENDFUNCTION = .{ .BlendOp = 0, .BlendFlags = 0, .SourceConstantAlpha = if (style & (ILD_BLEND25 | ILD_BLEND50) != 0) 128 else 255, .AlphaFormat = 1 };
    _ = core.gdi.AlphaBlend(hdc, x, y, cw, ch, source(l, l.image.hbm), 0, sy, cw, ch, @bitCast(bf));
    // INDEXTOOVERLAYMASK(n): n in bits 8 to 11, its image over this:
    const ov = (style >> 8) & 0xF;
    if (ov != 0 and style & ILD_IMAGE == 0) {
        const j = l.overlays[ov - 1];
        if (j >= 0 and j < l.count and j != i) _ = core.gdi.AlphaBlend(hdc, x, y, cw, ch, source(l, l.image.hbm), 0, j * l.cy, cw, ch, @bitCast(bf));
    }
    return 1;
}

pub fn ImageList_Draw(h: usize, i: i32, hdc: HDC, x: i32, y: i32, style: UINT) callconv(cc) BOOL {
    const l = listOf(h) orelse return 0;
    return draw(l, i, hdc, x, y, 0, 0, CLR_DEFAULT, style);
}

pub fn ImageList_DrawEx(h: usize, i: i32, hdc: HDC, x: i32, y: i32, dw: i32, dh: i32, bk: COLORREF, _: COLORREF, style: UINT) callconv(cc) BOOL {
    const l = listOf(h) orelse return 0;
    return draw(l, i, hdc, x, y, dw, dh, bk, style);
}

const COLORMAP = zdos.comctl_api.COLORMAP;

// A COLORREF (0x00BBGGRR) as a pixel (0x00RRGGBB)
fn rgb(c: COLORREF) u32 {
    return (c & 0xFF) << 16 | (c & 0xFF00) | (c >> 16 & 0xFF);
}

// A bitmap resource with colours swapped (COLORMAP: from, to)
pub fn CreateMappedBitmap(inst: HANDLE, id: isize, _: UINT, maps: ?[*]const COLORMAP, n: i32) callconv(cc) HANDLE {
    if (!core.setup()) return 0;
    // IMAGE_BITMAP:
    const src = core.user.LoadImageW(inst, @bitCast(id), 0, 0, 0, 0);
    if (src == 0) return 0;
    defer _ = core.gdi.DeleteObject(src);
    var bw: i32 = 0;
    var bh: i32 = 0;
    const pic = pixelsOf(src, &bw, &bh) orelse return 0;
    defer a.free(pic);
    const out = section(bw, bh) orelse return 0;
    const m = if (maps) |p| p[0..@intCast(@max(n, 0))] else &[_]COLORMAP{};
    for (pic, 0..) |v, i| {
        var c = v & 0xFFFFFF;
        for (m) |e| if (c == rgb(e.from)) {
            c = rgb(e.to);
            break;
        };
        out.bits[i] = c;
    }
    return out.hbm;
}

// DRAGGING: one image at a time (a list's image, its hot spot) drawn
// in a small top-most window that follows the drag; DragEnter's and
// DragMove's points are the window's (its top left at 0, 0)
const drag_class = std.unicode.utf8ToUtf16LeStringLiteral("ZdosDragImage");
var drag_registered = false;
var drag_list: usize = 0;
var drag_index: i32 = -1;
var drag_hot: [2]i32 = .{ 0, 0 };
var drag_win: w.HWND = 0;
var drag_over: w.HWND = 0;
var drag_shown = false;

fn dragProc(h: w.HWND, msg: UINT, wp: w.WPARAM, lp: w.LPARAM) callconv(cc) w.LRESULT {
    switch (msg) {
        w.WM_PAINT => {
            var ps: w.PAINTSTRUCT = undefined;
            const dc = core.user.BeginPaint(h, &ps);
            var r: w.RECT = undefined;
            _ = core.user.GetClientRect(h, &r);
            // COLOR_WINDOW, the image over it ILD_BLEND50:
            _ = core.gdi.zdos_gdi_fill_rect(dc, &r, core.gdi.zdos_gdi_sys_color_brush(5));
            _ = ImageList_Draw(drag_list, drag_index, dc, 0, 0, 0x0004);
            _ = core.user.EndPaint(h, &ps);
            return 0;
        },
        w.WM_NCHITTEST => return -1, // HTTRANSPARENT
        w.WM_MOUSEACTIVATE => return 3, // MA_NOACTIVATE
        else => return core.user.DefWindowProcW(h, msg, wp, lp),
    }
}

pub fn ImageList_BeginDrag(h: usize, i: i32, hx: i32, hy: i32) callconv(cc) BOOL {
    _ = listOf(h) orelse return 0;
    if (!drag_registered) {
        var wc = std.mem.zeroes(w.WNDCLASSEXW);
        wc.cbSize = @sizeOf(w.WNDCLASSEXW);
        wc.lpfnWndProc = dragProc;
        wc.lpszClassName = @intFromPtr(drag_class);
        if (core.user.RegisterClassExW(&wc) == 0) return 0;
        drag_registered = true;
    }
    ImageList_EndDrag();
    drag_list = h;
    drag_index = i;
    drag_hot = .{ hx, hy };
    var cx: i32 = 16;
    var cy: i32 = 16;
    _ = ImageList_GetIconSize(h, &cx, &cy);
    drag_win = core.user.CreateWindowExW(0x8 | 0x80, @intFromPtr(drag_class), null, 0x80000000, 0, 0, cx, cy, 0, 0, 0, 0); // WS_EX_TOPMOST | WS_EX_TOOLWINDOW, WS_POPUP
    return @intFromBool(drag_win != 0);
}

var drag_at: [2]i32 = .{ 0, 0 };

fn dragPlace(x: i32, y: i32) void {
    drag_at = .{ x, y };
    if (drag_win == 0) return;
    var r: w.RECT = .{};
    if (drag_over != 0) _ = core.user.GetWindowRect(drag_over, &r);
    _ = core.user.SetWindowPos(drag_win, std.math.maxInt(usize), r.left + x - drag_hot[0], r.top + y - drag_hot[1], 0, 0, 0x0001 | 0x0010 | (if (drag_shown) @as(UINT, 0x0040) else 0x0080)); // NOSIZE | NOACTIVATE | SHOW / HIDE
}

pub fn ImageList_DragEnter(over: w.HWND, x: i32, y: i32) callconv(cc) BOOL {
    if (drag_win == 0) return 0;
    drag_over = over;
    drag_shown = true;
    dragPlace(x, y);
    return 1;
}

pub fn ImageList_DragLeave(_: w.HWND) callconv(cc) BOOL {
    drag_shown = false;
    if (drag_win != 0) _ = core.user.ShowWindow(drag_win, 0);
    return 1;
}

pub fn ImageList_DragMove(x: i32, y: i32) callconv(cc) BOOL {
    if (drag_win == 0) return 0;
    dragPlace(x, y);
    return 1;
}

pub fn ImageList_DragShowNolock(show: BOOL) callconv(cc) BOOL {
    if (drag_win == 0) return 0;
    drag_shown = show != 0;
    _ = core.user.ShowWindow(drag_win, if (drag_shown) 8 else 0); // SW_SHOWNA
    return 1;
}

pub fn ImageList_EndDrag() callconv(cc) void {
    if (drag_win != 0) _ = core.user.DestroyWindow(drag_win);
    drag_win = 0;
    drag_over = 0;
    drag_shown = false;
    drag_list = 0;
}

// The list dragged, where (DragEnter's and DragMove's point) and its
// hot spot
pub fn ImageList_GetDragImage(at: ?*w.POINT, hot: ?*w.POINT) callconv(cc) usize {
    if (drag_win == 0) return 0;
    if (at) |p| p.* = .{ .x = drag_at[0], .y = drag_at[1] };
    if (hot) |p| p.* = .{ .x = drag_hot[0], .y = drag_hot[1] };
    return drag_list;
}

// The cursor's image isn't joined to the dragged one (the real cursor
// stays over it): the hot spot moved by the offset given
pub fn ImageList_SetDragCursorImage(h: usize, _: i32, dx: i32, dy: i32) callconv(cc) BOOL {
    _ = listOf(h) orelse return 0;
    if (drag_win == 0) return 0;
    drag_hot = .{ drag_hot[0] - dx, drag_hot[1] - dy };
    return 1;
}

pub fn ImageList_SetOverlayImage(h: usize, i: i32, overlay: i32) callconv(cc) BOOL {
    const l = listOf(h) orelse return 0;
    if (overlay < 1 or overlay > 15 or i < -1 or i >= l.count) return 0;
    l.overlays[@intCast(overlay - 1)] = i;
    return 1;
}

pub fn ImageList_GetFlags(h: usize) callconv(cc) UINT {
    const l = listOf(h) orelse return 0;
    return l.flags;
}

// The colour depth and ILC_MASK (the images kept as they are)
pub fn ImageList_SetFlags(h: usize, flags: UINT) callconv(cc) BOOL {
    const l = listOf(h) orelse return 0;
    l.flags = flags;
    return 1;
}

pub fn ImageList_LoadImageA(inst: HANDLE, name: usize, cx: i32, grow: i32, key: COLORREF, kind: UINT, flags: UINT) callconv(cc) usize {
    if (name < 0x10000) return ImageList_LoadImageW(inst, name, cx, grow, key, kind, flags);
    var buf: [260:0]u16 = undefined;
    const s = std.mem.span(@as([*:0]const u8, @ptrFromInt(name)));
    const n = w.toWide(s, buf[0..259]);
    buf[n] = 0;
    return ImageList_LoadImageW(inst, @intFromPtr(&buf), cx, grow, key, kind, flags);
}

pub const ImageList_LoadImage = ImageList_LoadImageA;

// IMAGELISTDRAWPARAMS: size, list, image, DC, place, size, the
// image's offset (not used), colours, style, ROP, state, frame
const IMAGELISTDRAWPARAMS = zdos.comctl_api.IMAGELISTDRAWPARAMS;

pub fn ImageList_DrawIndirect(p: ?*const IMAGELISTDRAWPARAMS) callconv(cc) BOOL {
    const d = p orelse return 0;
    if (d.cbSize < @offsetOf(IMAGELISTDRAWPARAMS, "fState")) return 0;
    const l = listOf(d.himl) orelse return 0;
    return draw(l, d.i, d.hdcDst, d.x, d.y, d.cx, d.cy, d.rgbBk, d.fStyle);
}

// Within one list: ILCF_MOVE 0 (src copied over dst), ILCF_SWAP 1
pub fn ImageList_Copy(dst: usize, di: i32, src: usize, si: i32, flags: UINT) callconv(cc) BOOL {
    const l = listOf(dst) orelse return 0;
    if (src != dst) return 0;
    if (di < 0 or si < 0 or di >= l.count or si >= l.count) return 0;
    const p = px(l);
    const x: usize = @intCast(di);
    const y: usize = @intCast(si);
    for ([_]*Pic{ &l.image, &l.mask }) |pic| {
        const da = pic.bits[x * p ..][0..p];
        const sa = pic.bits[y * p ..][0..p];
        if (flags & 1 != 0) {
            for (da, sa) |*u, *v| std.mem.swap(u32, u, v);
        } else @memcpy(da, sa);
    }
    return 1;
}

// A new one-image list: list 1's image with list 2's over it at
// (dx, dy), as big as both together
pub fn ImageList_Merge(h1: usize, n1: i32, h2: usize, n2: i32, dx: i32, dy: i32) callconv(cc) usize {
    const l1 = listOf(h1) orelse return 0;
    const l2 = listOf(h2) orelse return 0;
    if (n1 < 0 or n1 >= l1.count or n2 < 0 or n2 >= l2.count) return 0;
    const x0 = @min(0, dx);
    const y0 = @min(0, dy);
    const cx = @max(l1.cx, dx + l2.cx) - x0;
    const cy = @max(l1.cy, dy + l2.cy) - y0;
    const h = ImageList_Create(cx, cy, l1.flags | ILC_MASK, 1, 1);
    const m = listOf(h) orelse return 0;
    m.count = 1;
    @memset(m.image.bits[0..px(m)], 0);
    @memset(m.mask.bits[0..px(m)], 0xFFFFFF);
    const W: usize = @intCast(cx);
    for ([_]struct { l: *List, i: i32, ox: i32, oy: i32 }{ .{ .l = l1, .i = n1, .ox = -x0, .oy = -y0 }, .{ .l = l2, .i = n2, .ox = dx - x0, .oy = dy - y0 } }) |part| {
        const base = @as(usize, @intCast(part.i)) * px(part.l);
        for (0..@intCast(part.l.cy)) |y| for (0..@intCast(part.l.cx)) |x| {
            const sp = part.l.image.bits[base + y * @as(usize, @intCast(part.l.cx)) + x];
            const al = sp >> 24;
            if (al == 0) continue;
            const o = (y + @as(usize, @intCast(part.oy))) * W + x + @as(usize, @intCast(part.ox));
            // premultiplied "over":
            const dp = m.image.bits[o];
            const inv = 255 - al;
            var out: u32 = 0;
            inline for (.{ 24, 16, 8, 0 }) |sh| {
                const c = ((sp >> sh) & 0xFF) + ((dp >> sh) & 0xFF) * inv / 255;
                out |= @as(u32, @min(c, 255)) << sh;
            }
            m.image.bits[o] = out;
            m.mask.bits[o] = 0;
        };
    }
    return h;
}

// STREAMS: "IL", the list's header, then the images as a BMP file (4
// across, as many rows as needed), then the mask's (ILC_MASK, 1 bit
// per pixel, set where clear)

const ILHEAD = extern struct {
    magic: u16 align(1) = 0x4C49,
    version: u16 align(1) = 0x101,
    count: u16 align(1),
    max: u16 align(1),
    grow: u16 align(1),
    cx: u16 align(1),
    cy: u16 align(1),
    bk: u32 align(1),
    flags: u16 align(1),
    overlays: [4]i16 align(1),
};

comptime {
    std.debug.assert(@sizeOf(ILHEAD) == 28);
}

const BFH = extern struct { type: u16 align(1) = 0x4D42, size: u32 align(1), r1: u16 align(1) = 0, r2: u16 align(1) = 0, off: u32 align(1) };

const per_row = 4;

fn streamWrite(st: *anyopaque, bytes: []const u8) bool {
    const vt: [*]const usize = @as(*const [*]const usize, @ptrCast(@alignCast(st))).*;
    const f: *const fn (*anyopaque, ?*const anyopaque, u32, ?*u32) callconv(cc) i32 = @ptrFromInt(vt[4]);
    var put: u32 = 0;
    return f(st, bytes.ptr, @intCast(bytes.len), &put) >= 0 and put == bytes.len;
}

fn streamRead(st: *anyopaque, bytes: []u8) bool {
    const vt: [*]const usize = @as(*const [*]const usize, @ptrCast(@alignCast(st))).*;
    const f: *const fn (*anyopaque, ?*anyopaque, u32, ?*u32) callconv(cc) i32 = @ptrFromInt(vt[3]);
    var got: u32 = 0;
    return f(st, bytes.ptr, @intCast(bytes.len), &got) >= 0 and got == bytes.len;
}

// The grid's size for n images
fn grid(l: *const List, n: usize) [2]usize {
    const rows = @max(1, (n + per_row - 1) / per_row);
    return .{ @as(usize, @intCast(l.cx)) * per_row, @as(usize, @intCast(l.cy)) * rows };
}

// Image k's pixel (x, y) in the grid
fn cell(l: *const List, k: usize, x: usize, y: usize) [2]usize {
    return .{ (k % per_row) * @as(usize, @intCast(l.cx)) + x, (k / per_row) * @as(usize, @intCast(l.cy)) + y };
}

fn writeBmp(st: *anyopaque, gw: usize, gh: usize, bpp: u16, pixels: []const u8) bool {
    const stride = (gw * bpp + 31) / 32 * 4;
    const pal: usize = if (bpp == 1) 8 else 0;
    var bih = std.mem.zeroes(BIH);
    bih.biSize = @sizeOf(BIH);
    bih.biWidth = @intCast(gw);
    bih.biHeight = @intCast(gh);
    bih.biPlanes = 1;
    bih.biBitCount = bpp;
    bih.biSizeImage = @intCast(stride * gh);
    const off = 14 + @sizeOf(BIH) + pal;
    const fh = BFH{ .size = @intCast(off + stride * gh), .off = @intCast(off) };
    if (!streamWrite(st, std.mem.asBytes(&fh)) or !streamWrite(st, std.mem.asBytes(&bih))) return false;
    if (pal > 0 and !streamWrite(st, &[8]u8{ 0, 0, 0, 0, 255, 255, 255, 0 })) return false;
    return streamWrite(st, pixels);
}

pub fn ImageList_Write(h: usize, stream: ?*anyopaque) callconv(cc) BOOL {
    const l = listOf(h) orelse return 0;
    const st = stream orelse return 0;
    var hd = ILHEAD{ .count = @intCast(l.count), .max = @intCast(@max(l.cap, l.count)), .grow = @intCast(@min(l.grow, 0xFFFF)), .cx = @intCast(l.cx), .cy = @intCast(l.cy), .bk = l.bk, .flags = @intCast(l.flags & 0xFFFF), .overlays = undefined };
    for (&hd.overlays, 0..) |*v, i| v.* = @intCast(l.overlays[i]);
    if (!streamWrite(st, std.mem.asBytes(&hd))) return 0;
    const g = grid(l, @max(l.cap, l.count));
    const gw = g[0];
    const gh = g[1];
    // the images: 32 bits, straight alpha, bottom-up:
    const img = a.alloc(u8, gw * gh * 4) catch return 0;
    defer a.free(img);
    @memset(img, 0);
    const mstride = (gw + 31) / 32 * 4;
    const msk = a.alloc(u8, mstride * gh) catch return 0;
    defer a.free(msk);
    @memset(msk, 0xFF);
    const cxu: usize = @intCast(l.cx);
    for (0..l.count) |k| for (0..@intCast(l.cy)) |y| for (0..cxu) |x| {
        const p = l.image.bits[k * px(l) + y * cxu + x];
        const al = p >> 24;
        var v: u32 = 0;
        if (al != 0) {
            const r: u32 = @min(255, (p >> 16 & 0xFF) * 255 / al);
            const gg: u32 = @min(255, (p >> 8 & 0xFF) * 255 / al);
            const b: u32 = @min(255, (p & 0xFF) * 255 / al);
            v = al << 24 | r << 16 | gg << 8 | b;
        }
        const c = cell(l, k, x, y);
        const row = gh - 1 - c[1];
        std.mem.writeInt(u32, img[(row * gw + c[0]) * 4 ..][0..4], v, .little);
        if (l.mask.bits[k * px(l) + y * cxu + x] == 0) msk[row * mstride + c[0] / 8] &= ~(@as(u8, 0x80) >> @intCast(c[0] % 8));
    };
    if (!writeBmp(st, gw, gh, 32, img)) return 0;
    if (l.flags & ILC_MASK != 0 and !writeBmp(st, gw, gh, 1, msk)) return 0;
    return 1;
}

// ILP_NORMAL 0, ILP_DOWNLEVEL 1: the same stream here
pub fn ImageList_WriteEx(h: usize, _: u32, stream: ?*anyopaque) callconv(cc) i32 {
    return if (ImageList_Write(h, stream) != 0) 0 else @bitCast(@as(u32, 0x80004005));
}

// A BMP from the stream: its pixels top-down 0xAARRGGBB, its size
fn readBmp(st: *anyopaque, gw: *usize, gh: *usize) ?[]u32 {
    var fh: BFH = undefined;
    var bih: BIH = undefined;
    if (!streamRead(st, std.mem.asBytes(&fh)) or fh.type != 0x4D42) return null;
    if (!streamRead(st, std.mem.asBytes(&bih)) or bih.biSize < @sizeOf(BIH)) return null;
    if (bih.biSize > @sizeOf(BIH)) {
        var skip: [128]u8 = undefined;
        const n = bih.biSize - @sizeOf(BIH);
        if (n > skip.len or !streamRead(st, skip[0..n])) return null;
    }
    const bpp = bih.biBitCount;
    if (bih.biWidth <= 0 or bih.biHeight == 0 or bih.biWidth > 32768 or @abs(bih.biHeight) > 32768) return null;
    if (bih.biCompression != 0 and !(bih.biCompression == 3 and (bpp == 32 or bpp == 16))) return null;
    if (bih.biCompression == 3) {
        var masks: [12]u8 = undefined;
        if (!streamRead(st, &masks)) return null;
    }
    var pal: [256]u32 = @splat(0);
    if (bpp <= 8) {
        const n: usize = if (bih.biClrUsed != 0) @min(bih.biClrUsed, 256) else @as(usize, 1) << @intCast(bpp);
        if (!streamRead(st, std.mem.sliceAsBytes(pal[0..n]))) return null;
    }
    const W: usize = @intCast(bih.biWidth);
    const H: usize = @abs(bih.biHeight);
    const stride = (W * bpp + 31) / 32 * 4;
    const raw = a.alloc(u8, stride * H) catch return null;
    defer a.free(raw);
    if (!streamRead(st, raw)) return null;
    const out = a.alloc(u32, W * H) catch return null;
    for (0..H) |y| {
        const row = raw[(if (bih.biHeight > 0) H - 1 - y else y) * stride ..][0..stride];
        for (0..W) |x| out[y * W + x] = switch (bpp) {
            32 => std.mem.readInt(u32, row[x * 4 ..][0..4], .little),
            24 => @as(u32, row[x * 3]) | @as(u32, row[x * 3 + 1]) << 8 | @as(u32, row[x * 3 + 2]) << 16,
            16 => blk: {
                const v = std.mem.readInt(u16, row[x * 2 ..][0..2], .little);
                const r: u32 = (v >> 10) & 31;
                const g: u32 = (v >> 5) & 31;
                const b: u32 = v & 31;
                break :blk (r * 255 / 31) << 16 | (g * 255 / 31) << 8 | (b * 255 / 31);
            },
            8 => pal[row[x]] & 0xFFFFFF,
            4 => pal[(row[x / 2] >> @as(u3, if (x % 2 == 0) 4 else 0)) & 15] & 0xFFFFFF,
            1 => pal[(row[x / 8] >> @intCast(7 - x % 8)) & 1] & 0xFFFFFF,
            else => 0,
        };
    }
    gw.* = W;
    gh.* = H;
    return out;
}

pub fn ImageList_Read(stream: ?*anyopaque) callconv(cc) usize {
    const st = stream orelse return 0;
    if (!core.setup()) return 0;
    var hd: ILHEAD = undefined;
    if (!streamRead(st, std.mem.asBytes(&hd)) or hd.magic != 0x4C49) return 0;
    if (hd.version != 0x101 and hd.version != 0x600) return 0;
    if (hd.cx == 0 or hd.cy == 0) return 0;
    const h = ImageList_Create(hd.cx, hd.cy, hd.flags, @max(1, hd.max), @max(1, hd.grow));
    const l = listOf(h) orelse return 0;
    var gw: usize = 0;
    var gh: usize = 0;
    const pic = readBmp(st, &gw, &gh) orelse {
        _ = ImageList_Destroy(h);
        return 0;
    };
    defer a.free(pic);
    var mw: usize = 0;
    var mh: usize = 0;
    const msk: ?[]u32 = if (hd.flags & ILC_MASK != 0) readBmp(st, &mw, &mh) else null;
    defer if (msk) |m| a.free(m);
    if (!reserve(l, hd.count)) {
        _ = ImageList_Destroy(h);
        return 0;
    }
    var has_alpha = false;
    for (pic) |v| if (v >> 24 != 0) {
        has_alpha = true;
        break;
    };
    const cxu: usize = hd.cx;
    for (0..hd.count) |k| for (0..hd.cy) |y| for (0..cxu) |x| {
        const c = cell(l, k, x, y);
        const o = k * px(l) + y * cxu + x;
        if (c[0] >= gw or c[1] >= gh) continue;
        const v = pic[c[1] * gw + c[0]];
        var clear = false;
        if (msk) |m| if (c[0] < mw and c[1] < mh) {
            clear = (m[c[1] * mw + c[0]] & 0xFFFFFF) != 0;
        };
        const al: u32 = if (clear) 0 else if (has_alpha) v >> 24 else 255;
        l.image.bits[o] = premultiplied(al, v);
        l.mask.bits[o] = if (al == 0) 0xFFFFFF else 0;
    };
    l.count = hd.count;
    l.bk = hd.bk;
    for (hd.overlays, 0..) |v, i| l.overlays[i] = v;
    return h;
}

// An IImageList: image lists here aren't COM objects
pub fn ImageList_ReadEx(_: u32, _: ?*anyopaque, _: ?*const anyopaque, out: ?*?*anyopaque) callconv(cc) i32 {
    if (out) |o| o.* = null;
    return @bitCast(@as(u32, 0x80004002)); // E_NOINTERFACE
}

