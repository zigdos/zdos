// ICONS: the program's (RT_GROUP_ICON's best size, RT_ICON's image),
// .ico files' (LR_LOADFROMFILE), made from bitmaps (CreateIconIndirect,
// CreateIcon) or from an icon resource's bytes. An image: a DIB (its
// colours and AND mask) or a PNG. Kept as 32-bit pixels with alpha,
// scaled to the size asked for; drawn blended (DrawIconEx). System
// icons (IDI_HAND ... IDI_SHIELD): drawn here; system cursors: ZWIN's
// shapes (handles 1 to 9, systemPicture's pixels).
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../user.zig");
const gfx = zdos.gfx;
const w = zdos.win32;
const cc = w.cc;
const a = core.a;
const HANDLE = w.HANDLE;
const HDC = w.HDC;
const BOOL = w.BOOL;
const UINT = w.UINT;
const BIH = zdos.gdi_api.BITMAPINFOHEADER;
const ICONINFO = zdos.user_api.ICONINFO;

pub const Icon = struct {
    magic: u32 = magic,
    w: i32,
    h: i32,
    hot_x: u32 = 0,
    hot_y: u32 = 0,
    is_icon: bool = true,
    dpi: u32 = 0, // the program's when made (0: before ZWIN)
    px: []u32, // top-down 0xAARRGGBB, alpha not premultiplied
};

const magic: u32 = 0x4E4F4349; // "ICON"

pub fn iconOf(h: HANDLE) ?*Icon {
    if (h < 0x10000 or h % @alignOf(Icon) != 0) return null;
    const i: *Icon = @ptrFromInt(h);
    return if (i.magic == magic) i else null;
}

fn make(width: i32, height: i32) ?*Icon {
    if (width <= 0 or height <= 0 or width > 1024 or height > 1024) return null;
    const px = a.alloc(u32, @intCast(width * height)) catch return null;
    const i = a.create(Icon) catch {
        a.free(px);
        return null;
    };
    i.* = .{ .w = width, .h = height, .px = px, .dpi = if (core.ready) core.info.dpi else 0 };
    return i;
}

pub fn free(i: *Icon) void {
    i.magic = 0;
    a.free(i.px);
    a.destroy(i);
}

fn handle(i: ?*Icon) HANDLE {
    return if (i) |x| @intFromPtr(x) else 0;
}

// THE SYSTEM'S ICONS (LoadIcon(NULL, IDI_...)): as ZDOS's message
// boxes draw them, a coloured circle and its sign, at a size; kept
// (shared, as Windows' are: never freed)

// A system icon without a picture (IDI_APPLICATION): not 1, the arrow
pub const no_picture: HANDLE = 10;

const Stock = struct { name: usize, size: i32, h: HANDLE };
var stock: [24]Stock = undefined;
var stock_n: usize = 0;

pub fn systemIcon(name: usize, size: i32) HANDLE {
    // IDI_HAND, IDI_QUESTION, IDI_EXCLAMATION, IDI_ASTERISK, IDI_SHIELD:
    const look: struct { color: u32, sign: []const u8, ink: u32 } = switch (name) {
        32513 => .{ .color = 0xD01818, .sign = "\u{00D7}", .ink = 0xFFFFFF },
        32514 => .{ .color = 0x1F5299, .sign = "?", .ink = 0xFFFFFF },
        32515 => .{ .color = 0xF0A000, .sign = "!", .ink = 0x141312 },
        32516 => .{ .color = 0x1F5299, .sign = "i", .ink = 0xFFFFFF },
        32518 => .{ .color = 0x1F5299, .sign = "!", .ink = 0xFFFFFF },
        else => return no_picture,
    };
    const n = std.math.clamp(size, 8, 256);
    for (stock[0..stock_n]) |s| if (s.name == name and s.size == n) return s.h;
    const i = make(n, n) orelse return no_picture;
    // the sign on the circle's colour, then the circle's edge as alpha:
    var sf = zdos.gdi.Surface.alloc(a, n, n) catch {
        free(i);
        return no_picture;
    };
    defer sf.free(a);
    @memset(sf.slice(), look.color);
    if (core.fonts()) |fs| if (fs.get(.{ .size = @as(f32, @floatFromInt(n)) * 0.62 * 96 / @as(f32, @floatFromInt(core.scale().dpi)), .weight = 800 }, core.scale().dpi)) |f| {
        var c = zdos.gdi.Canvas.init(&sf, null);
        const tw = f.measure(look.sign);
        f.draw(&c, @divFloor(n - tw, 2), @divFloor(n - (f.ascent + f.descent), 2) + f.ascent, look.sign, look.ink);
    } else |_| {};
    const r: f32 = @as(f32, @floatFromInt(n)) / 2;
    for (0..@intCast(n)) |y| for (0..@intCast(n)) |x| {
        const dx = @as(f32, @floatFromInt(x)) + 0.5 - r;
        const dy = @as(f32, @floatFromInt(y)) + 0.5 - r;
        const cov = std.math.clamp(r - @sqrt(dx * dx + dy * dy), 0, 1);
        const alpha: u32 = @intFromFloat(cov * 255 + 0.5);
        i.px[y * @as(usize, @intCast(n)) + x] = alpha << 24 | (sf.get(@intCast(x), @intCast(y)) & 0xFFFFFF);
    };
    const h = handle(i);
    if (stock_n < stock.len) {
        stock[stock_n] = .{ .name = name, .size = n, .h = h };
        stock_n += 1;
    }
    return h;
}

// ZDOS's own icons (EXPLORER's: folder, file, program, drive) as
// icons, in the system's theme: drawn on black and on white, their
// alpha from the difference; kept
const Kinded = struct { kind: u32, size: i32, h: HANDLE, light: bool };
var kinded: [16]Kinded = undefined;
var kinded_n: usize = 0;

pub fn zdos_user_kind_icon(kind: u32, size: i32) callconv(w.cc) HANDLE {
    if (kind > 3) return 0;
    const n = std.math.clamp(size, 8, 256);
    const light = core.theme == &zdos.gdi.light;
    for (kinded[0..kinded_n]) |k| if (k.kind == kind and k.size == n and k.light == light) return k.h;
    const i = make(n, n) orelse return 0;
    var on: [2]zdos.gdi.Surface = undefined;
    for (&on, [_]u32{ 0x000000, 0xFFFFFF }, 0..) |*sf, bg, j| {
        sf.* = zdos.gdi.Surface.alloc(a, n, n) catch {
            if (j == 1) on[0].free(a);
            free(i);
            return 0;
        };
        @memset(sf.slice(), bg);
        var c = zdos.gdi.Canvas.init(sf, null);
        zdos.gdi.icons.draw(&c, core.theme, @enumFromInt(kind), zdos.gdi.Rect.xywh(0, 0, n, n), false);
    }
    defer for (&on) |*sf| sf.free(a);
    for (0..@intCast(n)) |y| for (0..@intCast(n)) |x| {
        const b = on[0].get(@intCast(x), @intCast(y));
        const wh = on[1].get(@intCast(x), @intCast(y));
        // alpha: 255 less the white's lift over the black (green's):
        const al: u32 = 255 - @min(255, ((wh >> 8) & 0xFF) -| ((b >> 8) & 0xFF));
        var px: u32 = 0;
        if (al > 0) for (0..3) |k| {
            const sh: u5 = @intCast(k * 8);
            const ch: u32 = (b >> sh) & 0xFF;
            px |= @as(u32, @min(255, ch * 255 / al)) << sh;
        };
        i.px[y * @as(usize, @intCast(n)) + x] = al << 24 | px;
    };
    const h = handle(i);
    if (kinded_n < kinded.len) {
        kinded[kinded_n] = .{ .kind = kind, .size = n, .h = h, .light = light };
        kinded_n += 1;
    }
    return h;
}

// A system icon kept here: not freed (DestroyIcon on it does nothing)
fn isStock(h: HANDLE) bool {
    for (stock[0..stock_n]) |s| if (s.h == h) return true;
    for (kinded[0..kinded_n]) |k| if (k.h == h) return true;
    return false;
}

// IMAGES: a DIB (height twice: the colours, then the AND mask) or a PNG

fn le16(b: []const u8) u16 {
    return std.mem.readInt(u16, b[0..2], .little);
}

fn le32(b: []const u8) u32 {
    return std.mem.readInt(u32, b[0..4], .little);
}

fn fromImage(d: []const u8) ?*Icon {
    if (d.len >= 8 and std.mem.eql(u8, d[0..8], "\x89PNG\r\n\x1a\n")) return fromPng(d);
    return fromDib(d);
}

fn fromDib(d: []const u8) ?*Icon {
    if (d.len < 40) return null;
    const hs = le32(d[0..]);
    const width: i32 = @bitCast(le32(d[4..]));
    const height: i32 = @divTrunc(@as(i32, @bitCast(le32(d[8..]))), 2);
    const bpp = le16(d[14..]);
    if (width <= 0 or height <= 0 or hs > d.len) return null;
    var colors: usize = le32(d[32..]);
    if (colors == 0 and bpp <= 8) colors = @as(usize, 1) << @intCast(bpp);
    const pal = d[hs..@min(d.len, hs + colors * 4)];
    const xor_at = hs + colors * 4;
    const uw: usize = @intCast(width);
    const uh: usize = @intCast(height);
    const xor_stride = ((uw * bpp + 31) / 32) * 4;
    const and_stride = ((uw + 31) / 32) * 4;
    const and_at = xor_at + xor_stride * uh;
    if (and_at > d.len) return null;
    const i = make(width, height) orelse return null;
    var any_alpha = false;
    for (0..uh) |y| {
        const row = d[xor_at + (uh - 1 - y) * xor_stride ..];
        for (0..uw) |x| {
            const v: u32 = switch (bpp) {
                32 => le32(row[x * 4 ..]),
                24 => 0xFF000000 | @as(u32, row[x * 3]) | @as(u32, row[x * 3 + 1]) << 8 | @as(u32, row[x * 3 + 2]) << 16,
                8, 4, 1 => blk: {
                    const bit = x * bpp;
                    // the mask in 16 bits (8 bits' 1 << 8 would overflow):
                    const mask: u16 = (@as(u16, 1) << @intCast(bpp)) - 1;
                    const idx: usize = (row[bit / 8] >> @intCast(8 - bpp - bit % 8)) & mask;
                    if (idx * 4 + 3 > pal.len) break :blk 0xFF000000;
                    break :blk 0xFF000000 | @as(u32, pal[idx * 4]) | @as(u32, pal[idx * 4 + 1]) << 8 | @as(u32, pal[idx * 4 + 2]) << 16;
                },
                else => 0xFF000000,
            };
            if (bpp == 32 and v >> 24 != 0) any_alpha = true;
            i.px[y * uw + x] = v;
        }
    }
    // without alpha of its own: the AND mask (1 = transparent):
    if (!any_alpha) {
        for (0..uh) |y| {
            const row = d[and_at + (uh - 1 - y) * and_stride ..];
            for (0..uw) |x| {
                const clear = and_at + (uh - 1 - y) * and_stride + x / 8 < d.len and (row[x / 8] >> @intCast(7 - x % 8)) & 1 != 0;
                const p = &i.px[y * uw + x];
                p.* = if (clear) 0 else (p.* | 0xFF000000);
            }
        }
    }
    return i;
}

// PNG: 8-bit RGBA, RGB, grey (with alpha) or palette, not interlaced
fn fromPng(d: []const u8) ?*Icon {
    var at: usize = 8;
    var width: u32 = 0;
    var height: u32 = 0;
    var depth: u8 = 0;
    var kind: u8 = 0;
    var palette: []const u8 = &.{};
    var trns: []const u8 = &.{};
    var idat: std.ArrayListUnmanaged(u8) = .empty;
    defer idat.deinit(a);
    while (at + 8 <= d.len) {
        const n = std.mem.readInt(u32, d[at..][0..4], .big);
        const t = d[at + 4 .. at + 8];
        if (at + 12 + n > d.len) return null;
        const body = d[at + 8 .. at + 8 + n];
        if (std.mem.eql(u8, t, "IHDR") and n >= 13) {
            width = std.mem.readInt(u32, body[0..4], .big);
            height = std.mem.readInt(u32, body[4..8], .big);
            depth = body[8];
            kind = body[9];
            if (body[12] != 0) return null; // interlaced
        } else if (std.mem.eql(u8, t, "PLTE")) {
            palette = body;
        } else if (std.mem.eql(u8, t, "tRNS")) {
            trns = body;
        } else if (std.mem.eql(u8, t, "IDAT")) {
            idat.appendSlice(a, body) catch return null;
        } else if (std.mem.eql(u8, t, "IEND")) break;
        at += 12 + n;
    }
    if (depth != 8 or width == 0 or height == 0 or width > 1024 or height > 1024) return null;
    const chans: usize = switch (kind) {
        0 => 1,
        2 => 3,
        3 => 1,
        4 => 2,
        6 => 4,
        else => return null,
    };
    const stride = width * chans;
    var raw: std.ArrayListUnmanaged(u8) = .empty;
    defer raw.deinit(a);
    var in = std.io.fixedBufferStream(idat.items);
    std.compress.zlib.decompress(in.reader(), raw.writer(a)) catch return null;
    if (raw.items.len < (stride + 1) * height) return null;
    // the rows unfiltered (filter byte first):
    const prev = a.alloc(u8, stride) catch return null;
    defer a.free(prev);
    @memset(prev, 0);
    const i = make(@intCast(width), @intCast(height)) orelse return null;
    for (0..height) |y| {
        const line = raw.items[y * (stride + 1) ..][0 .. stride + 1];
        const f = line[0];
        const cur = line[1..];
        for (0..stride) |x| {
            const left: u8 = if (x >= chans) cur[x - chans] else 0;
            const up = prev[x];
            const ul: u8 = if (x >= chans) prev[x - chans] else 0;
            cur[x] = cur[x] +% switch (f) {
                1 => left,
                2 => up,
                3 => @as(u8, @intCast((@as(u16, left) + up) / 2)),
                4 => paeth(left, up, ul),
                else => 0,
            };
        }
        @memcpy(prev, cur);
        for (0..width) |x| {
            const p = cur[x * chans ..];
            const v: u32 = switch (kind) {
                6 => @as(u32, p[3]) << 24 | @as(u32, p[0]) << 16 | @as(u32, p[1]) << 8 | p[2],
                2 => 0xFF000000 | @as(u32, p[0]) << 16 | @as(u32, p[1]) << 8 | p[2],
                4 => @as(u32, p[1]) << 24 | @as(u32, p[0]) * 0x010101,
                0 => 0xFF000000 | @as(u32, p[0]) * 0x010101,
                else => blk: {
                    const k = p[0];
                    if (k * 3 + 2 >= palette.len) break :blk 0;
                    const alpha: u32 = if (k < trns.len) trns[k] else 255;
                    break :blk alpha << 24 | @as(u32, palette[k * 3]) << 16 | @as(u32, palette[k * 3 + 1]) << 8 | palette[k * 3 + 2];
                },
            };
            i.px[y * width + x] = v;
        }
    }
    return i;
}

fn paeth(l: u8, u: u8, ul: u8) u8 {
    const p = @as(i16, l) + u - ul;
    const pa = @abs(p - l);
    const pb = @abs(p - u);
    const pc = @abs(p - ul);
    return if (pa <= pb and pa <= pc) l else if (pb <= pc) u else ul;
}

// Another size: each pixel the average of what it covers (alpha
// weighted), or the nearest when growing
fn scaled(i: *const Icon, width: i32, height: i32) ?*Icon {
    if (width == i.w and height == i.h) {
        const c = make(width, height) orelse return null;
        @memcpy(c.px, i.px);
        c.hot_x = i.hot_x;
        c.hot_y = i.hot_y;
        c.is_icon = i.is_icon;
        c.dpi = i.dpi;
        return c;
    }
    const c = make(width, height) orelse return null;
    c.is_icon = i.is_icon;
    const sw: usize = @intCast(i.w);
    const sh: usize = @intCast(i.h);
    const dw: usize = @intCast(width);
    const dh: usize = @intCast(height);
    for (0..dh) |y| for (0..dw) |x| {
        const x0 = x * sw / dw;
        const x1 = @max(x0 + 1, (x + 1) * sw / dw);
        const y0 = y * sh / dh;
        const y1 = @max(y0 + 1, (y + 1) * sh / dh);
        var sa: u32 = 0;
        var sr: u32 = 0;
        var sg: u32 = 0;
        var sb: u32 = 0;
        var n: u32 = 0;
        for (y0..y1) |yy| for (x0..x1) |xx| {
            const p = i.px[yy * sw + xx];
            const al = p >> 24;
            sa += al;
            sr += (p >> 16 & 0xFF) * al;
            sg += (p >> 8 & 0xFF) * al;
            sb += (p & 0xFF) * al;
            n += 1;
        };
        c.px[y * dw + x] = if (sa == 0) 0 else (sa / n) << 24 | (sr / sa) << 16 | (sg / sa) << 8 | (sb / sa);
    };
    c.hot_x = @intCast(@as(usize, i.hot_x) * dw / sw);
    c.hot_y = @intCast(@as(usize, i.hot_y) * dh / sh);
    return c;
}

fn sized(i: ?*Icon, width: i32, height: i32) ?*Icon {
    const x = i orelse return null;
    if ((width <= 0 or width == x.w) and (height <= 0 or height == x.h)) return x;
    defer free(x);
    return scaled(x, if (width > 0) width else x.w, if (height > 0) height else x.h);
}

// DIRECTORIES: the entry nearest the size (the same, else the smallest
// bigger, else the biggest); more colours better

const Entry = struct { w: u32, h: u32, bpp: u16, index: usize };

fn better(e: Entry, best: ?Entry, want: u32) bool {
    const b = best orelse return true;
    const ed: i64 = @as(i64, e.w) - want;
    const bd: i64 = @as(i64, b.w) - want;
    if (ed == bd) return e.bpp > b.bpp;
    if (ed == 0) return true;
    if (bd == 0) return false;
    if (ed > 0 and bd > 0) return ed < bd;
    if (ed > 0) return true;
    if (bd > 0) return false;
    return ed > bd;
}

// A directory's entries (resource: 14 bytes each, the id last; file:
// 16 bytes each, offset last); the index of the one to take
fn choose(dir: []const u8, entry_size: usize, want: u32) ?usize {
    if (dir.len < 6) return null;
    const n = le16(dir[4..]);
    var best: ?Entry = null;
    for (0..n) |k| {
        const at = 6 + k * entry_size;
        if (at + entry_size > dir.len) break;
        const e: Entry = .{ .w = if (dir[at] == 0) 256 else dir[at], .h = if (dir[at + 1] == 0) 256 else dir[at + 1], .bpp = le16(dir[at + 6 ..]), .index = k };
        if (better(e, best, want)) best = e;
    }
    return if (best) |b| b.index else null;
}

fn wantSize(cx: i32, flags: UINT) i32 {
    _ = flags;
    if (cx > 0) return cx;
    return core.GetSystemMetrics(11); // SM_CXICON
}

var kernel: ?*const zdos.kernel_api.Api = null;

fn resource(inst: HANDLE, name: usize, kind: usize, wide: bool) ?[]const u8 {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return null;
    const k = kernel.?;
    const r = if (wide) k.FindResourceW(inst, @ptrFromInt(name), @ptrFromInt(kind)) else k.FindResourceA(inst, @ptrFromInt(name), @ptrFromInt(kind));
    if (r == 0) return null;
    const p: [*]const u8 = @ptrCast(k.LockResource(k.LoadResource(inst, r)) orelse return null);
    return p[0..k.SizeofResource(inst, r)];
}

const RT_ICON = 3;
const RT_GROUP_ICON = 14;

const LR_DEFAULTSIZE = 0x40;

// The program's icon resource at a size; the image's own without a
// size or LR_DEFAULTSIZE (as Windows' LoadImage)
pub fn fromResource(inst: HANDLE, name: usize, cx: i32, cy: i32, flags: UINT, wide: bool) HANDLE {
    const want = wantSize(cx, flags);
    const dir = resource(inst, name, RT_GROUP_ICON, wide) orelse return 0;
    const k = choose(dir, 14, @intCast(want)) orelse return 0;
    const id = le16(dir[6 + k * 14 + 12 ..]);
    const img = resource(inst, id, RT_ICON, true) orelse return 0;
    if (cx <= 0 and cy <= 0 and flags & LR_DEFAULTSIZE == 0) return handle(fromImage(img));
    return handle(sized(fromImage(img), want, if (cy > 0) cy else want));
}

// An .ico file at a size
pub fn fromFile(path: []const u8, cx: i32, cy: i32, flags: UINT) HANDLE {
    const want = wantSize(cx, flags);
    const f = zdos.open(path, .read) catch return 0;
    defer f.close();
    const size = f.size() catch return 0;
    if (size < 22 or size > 16 << 20) return 0;
    const buf = a.alloc(u8, @intCast(size)) catch return 0;
    defer a.free(buf);
    if ((f.read(buf) catch 0) != buf.len) return 0;
    const k = choose(buf, 16, @intCast(want)) orelse return 0;
    const e = buf[6 + k * 16 ..];
    const len = le32(e[8..]);
    const off = le32(e[12..]);
    if (@as(usize, off) + len > buf.len) return 0;
    return handle(sized(fromImage(buf[off .. off + len]), want, if (cy > 0) cy else want));
}

// FROM BITMAPS: a colour bitmap (its alpha, else the mask's) and mask

fn bitsOf(hbm: HANDLE, width: *i32, height: *i32) ?[]u32 {
    const g = core.gdi_t;
    var bm: extern struct { t: i32, w: i32, h: i32, wb: i32, planes: u16, bpp: u16, bits: ?*anyopaque } = undefined;
    if (g.GetObjectW(hbm, @sizeOf(@TypeOf(bm)), &bm) == 0 or bm.w <= 0 or bm.h <= 0) return null;
    const buf = a.alloc(u32, @intCast(bm.w * bm.h)) catch return null;
    var bih = std.mem.zeroes(BIH);
    bih.biSize = @sizeOf(BIH);
    bih.biWidth = bm.w;
    bih.biHeight = -bm.h;
    bih.biPlanes = 1;
    bih.biBitCount = 32;
    if (g.GetDIBits(0, hbm, 0, @intCast(bm.h), buf.ptr, &bih, 0) == 0) {
        a.free(buf);
        return null;
    }
    width.* = bm.w;
    height.* = bm.h;
    return buf;
}

pub fn CreateIconIndirect(ii: ?*const ICONINFO) callconv(cc) HANDLE {
    const info = ii orelse return 0;
    // pixels alone (GDI's): no window server needed:
    _ = core.gdiTable() orelse return 0;
    var mw: i32 = 0;
    var mh: i32 = 0;
    const mask = if (info.hbmMask != 0) bitsOf(info.hbmMask, &mw, &mh) else null;
    defer if (mask) |m| a.free(m);
    var cw: i32 = 0;
    var ch: i32 = 0;
    const color = if (info.hbmColor != 0) bitsOf(info.hbmColor, &cw, &ch) else null;
    defer if (color) |c| a.free(c);
    var i: *Icon = undefined;
    if (color) |c| {
        i = make(cw, ch) orelse return 0;
        var any_alpha = false;
        for (c) |p| if (p >> 24 != 0) {
            any_alpha = true;
            break;
        };
        for (c, 0..) |p, k| {
            if (any_alpha) {
                i.px[k] = p;
            } else {
                const clear = if (mask) |m| (k < m.len and m[k] & 0xFFFFFF != 0) else false;
                i.px[k] = if (clear) 0 else p | 0xFF000000;
            }
        }
    } else {
        // monochrome: the mask twice as high (AND above XOR):
        const m = mask orelse return 0;
        const half = @divTrunc(mh, 2);
        i = make(mw, half) orelse return 0;
        const n: usize = @intCast(mw * half);
        for (0..n) |k| {
            const and_bit = m[k] & 0xFFFFFF != 0;
            const xor_bit = m[k + n] & 0xFFFFFF != 0;
            i.px[k] = if (and_bit) 0 else if (xor_bit) 0xFFFFFFFF else 0xFF000000;
        }
    }
    i.is_icon = info.fIcon != 0;
    i.hot_x = info.xHotspot;
    i.hot_y = info.yHotspot;
    return handle(i);
}

// Its colours (a 32-bit DIB section, alpha kept) and mask (1 bit:
// 1 where transparent); the caller deletes both
pub fn GetIconInfo(h: HANDLE, out: ?*ICONINFO) callconv(cc) BOOL {
    const o = out orelse return 0;
    if (h == 0 or core.gdiTable() == null) return 0;
    const g = core.gdi_t;
    const system = if (iconOf(h) == null) systemPicture(h) else null;
    defer if (system) |x| free(x);
    const i = iconOf(h) orelse system orelse {
        const s = core.scale().px(32);
        o.* = .{ .fIcon = 1, .xHotspot = @intCast(@divTrunc(s, 2)), .yHotspot = @intCast(@divTrunc(s, 2)), .hbmMask = g.CreateBitmap(s, s, 1, 1, null), .hbmColor = g.CreateBitmap(s, s, 1, 32, null) };
        return 1;
    };
    var bih = std.mem.zeroes(BIH);
    bih.biSize = @sizeOf(BIH);
    bih.biWidth = i.w;
    bih.biHeight = -i.h;
    bih.biPlanes = 1;
    bih.biBitCount = 32;
    var bits: ?*anyopaque = null;
    const color = g.CreateDIBSection(0, &bih, 0, &bits, null, 0);
    if (color == 0 or bits == null) return 0;
    const dst: [*]u32 = @ptrCast(@alignCast(bits.?));
    @memcpy(dst[0..i.px.len], i.px);
    // the mask: rows of whole 16-bit words:
    const stride: usize = ((@as(usize, @intCast(i.w)) + 15) / 16) * 2;
    const mbits = a.alloc(u8, stride * @as(usize, @intCast(i.h))) catch return 0;
    defer a.free(mbits);
    @memset(mbits, 0);
    for (0..@intCast(i.h)) |y| for (0..@intCast(i.w)) |x| {
        if (i.px[y * @as(usize, @intCast(i.w)) + x] >> 24 == 0) mbits[y * stride + x / 8] |= @as(u8, 0x80) >> @intCast(x % 8);
    };
    o.* = .{ .fIcon = @intFromBool(i.is_icon), .xHotspot = i.hot_x, .yHotspot = i.hot_y, .hbmMask = g.CreateBitmap(i.w, i.h, 1, 1, mbits.ptr), .hbmColor = color };
    return 1;
}

pub fn CreateIcon(_: HANDLE, width: i32, height: i32, planes: u8, bpp: u8, and_bits: ?[*]const u8, xor_bits: ?[*]const u8) callconv(cc) HANDLE {
    const am = and_bits orelse return 0;
    const xm = xor_bits orelse return 0;
    const i = make(width, height) orelse return 0;
    const uw: usize = @intCast(width);
    const and_stride = ((uw + 15) / 16) * 2;
    const bits: usize = @as(usize, planes) * bpp;
    const xor_stride = ((uw * bits + 15) / 16) * 2;
    for (0..@intCast(height)) |y| for (0..uw) |x| {
        const clear = (am[y * and_stride + x / 8] >> @intCast(7 - x % 8)) & 1 != 0;
        const v: u32 = switch (bits) {
            32 => std.mem.readInt(u32, xm[y * xor_stride + x * 4 ..][0..4], .little) | 0xFF000000,
            1 => if ((xm[y * xor_stride + x / 8] >> @intCast(7 - x % 8)) & 1 != 0) 0xFFFFFFFF else 0xFF000000,
            else => 0xFF000000,
        };
        i.px[y * uw + x] = if (clear) 0 else v;
    };
    return handle(i);
}

// An RT_ICON resource's bytes (a DIB or PNG), at a size (0: its own)
pub fn CreateIconFromResourceEx(bits: ?[*]const u8, size: UINT, icon: BOOL, _: UINT, cx: i32, cy: i32, _: UINT) callconv(cc) HANDLE {
    const b = bits orelse return 0;
    const i = sized(fromImage(b[0..size]), cx, cy) orelse return 0;
    i.is_icon = icon != 0;
    return handle(i);
}

pub fn CreateIconFromResource(bits: ?[*]const u8, size: UINT, icon: BOOL, ver: UINT) callconv(cc) HANDLE {
    return CreateIconFromResourceEx(bits, size, icon, ver, 0, 0, 0);
}

// An RT_GROUP_ICON's entry for a size: its RT_ICON id
pub fn LookupIconIdFromDirectoryEx(dir: ?[*]const u8, _: BOOL, cx: i32, _: i32, flags: UINT) callconv(cc) i32 {
    const d = dir orelse return 0;
    const n = le16(d[4..6]);
    const bytes = d[0 .. 6 + @as(usize, n) * 14];
    const k = choose(bytes, 14, @intCast(wantSize(cx, flags))) orelse return 0;
    return le16(bytes[6 + k * 14 + 12 ..]);
}

pub fn LookupIconIdFromDirectory(dir: ?[*]const u8, icon: BOOL) callconv(cc) i32 {
    return LookupIconIdFromDirectoryEx(dir, icon, 0, 0, 0);
}

pub fn destroy(h: HANDLE) void {
    if (isStock(h)) return;
    if (iconOf(h)) |i| free(i);
}

pub fn copy(h: HANDLE, cx: i32, cy: i32) HANDLE {
    const i = iconOf(h) orelse return h;
    return handle(scaled(i, if (cx > 0) cx else i.w, if (cy > 0) cy else i.h));
}

// DRAWING: premultiplied, blended over the DC (DI_NORMAL; DI_MASK alone:
// the mask in black and white)
const DI_MASK = 0x1;
const DI_IMAGE = 0x2;
const DI_DEFAULTSIZE = 0x8;

pub fn DrawIconEx(dc: HDC, x: i32, y: i32, h: HANDLE, cx: i32, cy: i32, _: UINT, brush: HANDLE, flags: UINT) callconv(cc) BOOL {
    const system = if (iconOf(h) == null) systemPicture(h) else null;
    defer if (system) |p| free(p);
    const i = iconOf(h) orelse system orelse return 1;
    if (core.gdiTable() == null) return 0;
    const g = core.gdi_t;
    const dw = if (cx > 0) cx else if (flags & DI_DEFAULTSIZE != 0) core.GetSystemMetrics(11) else i.w;
    const dh = if (cy > 0) cy else if (flags & DI_DEFAULTSIZE != 0) core.GetSystemMetrics(12) else i.h;
    if (brush != 0) {
        const r: w.RECT = .{ .left = x, .top = y, .right = x + dw, .bottom = y + dh };
        _ = g.zdos_gdi_fill_rect(dc, &r, brush);
    }
    var bih = std.mem.zeroes(BIH);
    bih.biSize = @sizeOf(BIH);
    bih.biWidth = i.w;
    bih.biHeight = -i.h;
    bih.biPlanes = 1;
    bih.biBitCount = 32;
    var bits: ?*anyopaque = null;
    const section = g.CreateDIBSection(0, &bih, 0, &bits, null, 0);
    if (section == 0 or bits == null) return 0;
    defer _ = g.DeleteObject(section);
    const dst: [*]u32 = @ptrCast(@alignCast(bits.?));
    const mask_only = flags & (DI_MASK | DI_IMAGE) == DI_MASK;
    for (i.px, 0..) |p, k| {
        const al = p >> 24;
        dst[k] = if (mask_only)
            (if (al == 0) 0xFFFFFFFF else 0xFF000000)
        else
            al << 24 | ((p >> 16 & 0xFF) * al / 255) << 16 | ((p >> 8 & 0xFF) * al / 255) << 8 | ((p & 0xFF) * al / 255);
    }
    const mem = g.CreateCompatibleDC(dc);
    if (mem == 0) return 0;
    defer _ = g.DeleteDC(mem);
    const old = g.SelectObject(mem, section);
    defer _ = g.SelectObject(mem, old);
    const bf: zdos.gdi_api.BLENDFUNCTION = .{ .BlendOp = 0, .BlendFlags = 0, .SourceConstantAlpha = 255, .AlphaFormat = 1 };
    _ = g.AlphaBlend(dc, x, y, dw, dh, mem, 0, 0, i.w, i.h, @bitCast(bf));
    return 1;
}

pub fn DrawIcon(dc: HDC, x: i32, y: i32, h: HANDLE) callconv(cc) BOOL {
    return DrawIconEx(dc, x, y, h, 0, 0, 0, 0, 0x3 | DI_DEFAULTSIZE);
}

// CURSORS OF A PROGRAM'S OWN: icons with a point, as Windows keeps
// them (RT_GROUP_CURSOR, RT_CURSOR: the point's two words, then the
// image; .cur files: the point in the entries' planes and bit count)

const RT_CURSOR = 1;
const RT_GROUP_CURSOR = 12;

// The system's cursor size (SM_CXCURSOR)
fn cursorSize() u32 {
    return @intCast(core.GetSystemMetrics(13));
}

// Grown smoothly: each pixel mixed from the four nearest (alpha
// weighted); made smaller as an icon
fn stretched(i: *const Icon, width: i32, height: i32) ?*Icon {
    if (width <= i.w or height <= i.h) return scaled(i, width, height);
    const c = make(width, height) orelse return null;
    c.is_icon = i.is_icon;
    const sx = @as(f32, @floatFromInt(i.w)) / @as(f32, @floatFromInt(width));
    const sy = @as(f32, @floatFromInt(i.h)) / @as(f32, @floatFromInt(height));
    for (0..@intCast(height)) |y| for (0..@intCast(width)) |x| {
        const fx = @max(0, (@as(f32, @floatFromInt(x)) + 0.5) * sx - 0.5);
        const fy = @max(0, (@as(f32, @floatFromInt(y)) + 0.5) * sy - 0.5);
        const x0: i32 = @intFromFloat(fx);
        const y0: i32 = @intFromFloat(fy);
        const tx = fx - @as(f32, @floatFromInt(x0));
        const ty = fy - @as(f32, @floatFromInt(y0));
        // alpha, then the colors by it:
        var sum: [4]f32 = @splat(0);
        for ([_]i32{ 0, 1 }) |dy| for ([_]i32{ 0, 1 }) |dx| {
            const px = @min(x0 + dx, i.w - 1);
            const py = @min(y0 + dy, i.h - 1);
            const p = i.px[@intCast(py * i.w + px)];
            const part = (if (dx == 1) tx else 1 - tx) * (if (dy == 1) ty else 1 - ty) * @as(f32, @floatFromInt(p >> 24));
            sum[0] += part;
            sum[1] += part * @as(f32, @floatFromInt(p >> 16 & 0xFF));
            sum[2] += part * @as(f32, @floatFromInt(p >> 8 & 0xFF));
            sum[3] += part * @as(f32, @floatFromInt(p & 0xFF));
        };
        var out: u32 = @intFromFloat(@min(255, sum[0] + 0.5));
        for (sum[1..]) |v| out = out << 8 | if (sum[0] > 0) @as(u32, @intFromFloat(@min(255, v / sum[0] + 0.5))) else 0;
        c.px[y * @as(usize, @intCast(width)) + x] = out;
    };
    c.hot_x = @intCast(@divTrunc(@as(i32, @intCast(i.hot_x)) * width, i.w));
    c.hot_y = @intCast(@divTrunc(@as(i32, @intCast(i.hot_y)) * height, i.h));
    return c;
}

// A cursor for the screen's DPI now, at most ZWIN's 128 x 128; null:
// as it is
pub fn forScreen(i: *const Icon) ?*Icon {
    if (i.dpi == 0) return null;
    const big = @max(i.w, i.h);
    const want = @max(1, @min(128, @divTrunc(big * @as(i32, @intCast(core.screen_dpi)), @as(i32, @intCast(i.dpi)))));
    if (want == big) return null;
    return stretched(i, @max(1, @divTrunc(i.w * want, big)), @max(1, @divTrunc(i.h * want, big)));
}

// A system cursor's pixels in its cell (SM_CXCURSOR), as ZWIN draws
// it; the caller frees them
fn systemPicture(h: HANDLE) ?*Icon {
    if (h < 1 or h > 9 or h == 8 or !core.ensure()) return null;
    const look = gfx.pointerSize(core.info.dpi, core.info.height);
    const arrow = gfx.arrowOf(look.size);
    const art: gfx.Art = switch (h) {
        6 => gfx.handOf(look.size),
        7 => gfx.ibeamOf(look.size),
        else => .{ .rows = arrow, .x = 0, .y = 0 },
    };
    const resizing: ?gfx.ResizeShape = switch (h) {
        2 => .horizontal,
        3 => .vertical,
        4 => .diagonal,
        5 => .antidiagonal,
        else => null,
    };
    const side: i32 = @intCast(gfx.resizeSide(look.size));
    const rows: i32 = if (resizing != null) side else @intCast(art.rows.len);
    const cols: i32 = if (resizing != null) side else @intCast(art.rows[0].len);
    const n = @max(core.GetSystemMetrics(w.SM_CXCURSOR), @max(rows, cols) * look.k);
    const i = make(n, n) orelse return null;
    @memset(i.px, 0);
    i.is_icon = false;
    // the arrow in the top left, mirrored in the top right, the
    // others in the middle:
    const left = if (h == 1) 0 else if (h == 9) n - cols * look.k else @divTrunc(n - cols * look.k, 2);
    const top = if (h == 1 or h == 9) 0 else @divTrunc(n - rows * look.k, 2);
    i.hot_x = @intCast(if (h == 9) n - look.k else left + (if (resizing != null) @divTrunc(side, 2) else art.x) * look.k);
    i.hot_y = @intCast(top + (if (resizing != null) @divTrunc(side, 2) else art.y) * look.k);
    for (0..@intCast(rows * look.k)) |y| for (0..@intCast(cols * look.k)) |x| {
        const dx = x / @as(usize, @intCast(look.k));
        const dy = y / @as(usize, @intCast(look.k));
        const ch = if (resizing) |r| gfx.resizeAt(look.size, r, dx, dy) else if (h == 9) art.rows[dy][@as(usize, @intCast(cols)) - 1 - dx] else art.rows[dy][dx];
        const color: u32 = switch (ch) {
            ' ' => continue,
            '#' => 0xFF000000,
            '+' => 0xFF808080,
            else => 0xFFFFFFFF,
        };
        i.px[(@as(usize, @intCast(top)) + y) * @as(usize, @intCast(n)) + @as(usize, @intCast(left)) + x] = color;
    };
    return i;
}

// At a size (0: its own), its point with it
fn cursorSized(h: HANDLE, size: i32) HANDLE {
    const i = iconOf(h) orelse return h;
    if (size <= 0 or (i.w == size and i.h == size)) return h;
    const c = stretched(i, size, size) orelse return h;
    free(i);
    return handle(c);
}

fn asCursor(i: ?*Icon, hot_x: u32, hot_y: u32) HANDLE {
    const x = i orelse return 0;
    x.is_icon = false;
    x.hot_x = @min(hot_x, @as(u32, @intCast(x.w - 1)));
    x.hot_y = @min(hot_y, @as(u32, @intCast(x.h - 1)));
    return handle(x);
}

pub fn cursorFromResource(inst: HANDLE, name: usize, wide: bool, size: i32) HANDLE {
    const dir = resource(inst, name, RT_GROUP_CURSOR, wide) orelse return 0;
    const k = choose(dir, 14, cursorSize()) orelse return 0;
    const id = le16(dir[6 + k * 14 + 12 ..]);
    const img = resource(inst, id, RT_CURSOR, true) orelse return 0;
    if (img.len < 8) return 0;
    return cursorSized(asCursor(fromImage(img[4..]), le16(img[0..]), le16(img[2..])), size);
}

pub fn cursorFromFile(path: []const u8, want: i32) HANDLE {
    const f = zdos.open(path, .read) catch return 0;
    defer f.close();
    const size = f.size() catch return 0;
    if (size < 22 or size > 4 << 20) return 0;
    const buf = a.alloc(u8, @intCast(size)) catch return 0;
    defer a.free(buf);
    if ((f.read(buf) catch 0) != buf.len or le16(buf[2..]) != 2) return 0;
    const k = choose(buf, 16, cursorSize()) orelse return 0;
    const e = buf[6 + k * 16 ..];
    const len = le32(e[8..]);
    const off = le32(e[12..]);
    if (@as(usize, off) + len > buf.len) return 0;
    return cursorSized(asCursor(fromImage(buf[off .. off + len]), le16(e[4..]), le16(e[6..])), want);
}

// From two monochrome masks (rows WORD-aligned, as Windows' bitmaps):
// AND 1 and XOR 0 clear, XOR 1 white, else black (AND 1 and XOR 1,
// the screen inverted on Windows: black here)
pub fn CreateCursor(_: HANDLE, hot_x: i32, hot_y: i32, width: i32, height: i32, and_bits: ?*const anyopaque, xor_bits: ?*const anyopaque) callconv(cc) HANDLE {
    const am: [*]const u8 = @ptrCast(and_bits orelse return 0);
    const xm: [*]const u8 = @ptrCast(xor_bits orelse return 0);
    const i = make(width, height) orelse return 0;
    const stride: usize = @intCast(@divTrunc(width + 15, 16) * 2);
    for (0..@intCast(height)) |y| for (0..@intCast(width)) |x| {
        const bit: u8 = @as(u8, 0x80) >> @intCast(x % 8);
        const at = y * stride + x / 8;
        const and_on = am[at] & bit != 0;
        const xor_on = xm[at] & bit != 0;
        i.px[y * @as(usize, @intCast(width)) + x] = if (and_on and !xor_on) 0 else if (xor_on and !and_on) 0xFFFFFFFF else 0xFF000000;
    };
    return asCursor(i, @intCast(@max(hot_x, 0)), @intCast(@max(hot_y, 0)));
}

pub fn LoadCursorFromFileW(name: ?[*:0]const u16) callconv(cc) HANDLE {
    var buf: [600]u8 = undefined;
    return cursorFromFile(w.fromWide(name orelse return 0, -1, &buf), core.GetSystemMetrics(w.SM_CXCURSOR));
}

pub fn LoadCursorFromFileA(name: ?[*:0]const u8) callconv(cc) HANDLE {
    return cursorFromFile(std.mem.span(name orelse return 0), core.GetSystemMetrics(w.SM_CXCURSOR));
}

// Freed unless it is ZWIN's own shape (1 ... 9) or the one shown
pub fn destroyCursor(h: HANDLE) BOOL {
    if (h <= 9) return 1;
    const i = iconOf(h) orelse return 0;
    if (core.cursor == h) return 0;
    if (core.picture_now == h) core.picture_now = 0;
    free(i);
    return 1;
}
