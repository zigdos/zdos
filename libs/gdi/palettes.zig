// PALETTES: ZDOS's screens are true colour, as Windows' are when
// palettes do nothing; a palette is a table kept for the program
// (its entries, the one a DC has), realizing it changes no
// colour on the screen. The system palette is Windows' 20 static
// colours around a 6x6x6 cube and greys.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../gdi.zig");
const w = zdos.win32;
const cc = core.cc;
const a = core.a;
const HDC = w.HDC;
const HGDIOBJ = w.HGDIOBJ;
const BOOL = w.BOOL;
const COLORREF = w.COLORREF;

// PALETTEENTRY: red, green, blue, flags
pub const Entry = zdos.gdi_api.PALETTEENTRY;
const LOGPALETTE = zdos.gdi_api.LOGPALETTE;

const max_entries = 4096;
const SYSPAL_STATIC = 1;
const CLR_INVALID: u32 = 0xFFFFFFFF;

const static_low = [10]u32{ 0x000000, 0x800000, 0x008000, 0x808000, 0x000080, 0x800080, 0x008080, 0xC0C0C0, 0xC0DCC0, 0xA6CAF0 };
const static_high = [10]u32{ 0xFFFBF0, 0xA0A0A4, 0x808080, 0xFF0000, 0x00FF00, 0xFFFF00, 0x0000FF, 0xFF00FF, 0x00FFFF, 0xFFFFFF };

fn entry(c: u32) Entry {
    return .{ .r = @truncate(c >> 16), .g = @truncate(c >> 8), .b = @truncate(c), .flags = 0 };
}

// Entry i of the system palette (0-255)
fn system(i: usize) Entry {
    if (i < 10) return entry(static_low[i]);
    if (i >= 246) return entry(static_high[i - 246]);
    const k = i - 10;
    if (k < 216) {
        const lv = [6]u8{ 0, 0x33, 0x66, 0x99, 0xCC, 0xFF };
        return .{ .r = lv[k / 36], .g = lv[k / 6 % 6], .b = lv[k % 6], .flags = 0 };
    }
    const g: u8 = @intCast((k - 216 + 1) * 12);
    return .{ .r = g, .g = g, .b = g, .flags = 0 };
}

// The stock DEFAULT_PALETTE's 20 colours
pub fn defaultEntries() ?[]Entry {
    const e = a.alloc(Entry, 20) catch return null;
    for (e, 0..) |*x, i| x.* = system(if (i < 10) i else 236 + i);
    return e;
}

pub fn free(o: *core.Obj) void {
    if (o.pal) |p| a.free(p);
    o.pal = null;
}

// The palette a program selected last: PALETTEINDEX colours
// are its entries (a program has one palette, as a rule)
var last: HGDIOBJ = 0;

// A COLORREF as 0x00RRGGBB: PALETTERGB's flag dropped,
// PALETTEINDEX(i) the last palette's entry i (the default's at
// first)
pub fn rgb(c: COLORREF) u32 {
    if (c >> 24 != 1) return w.rgb(c & 0xFFFFFF);
    const i = c & 0xFFFF;
    const p = if (palOf(last)) |o| o.pal.? else (palOf(core.stockHandle(w.DEFAULT_PALETTE)) orelse return 0).pal.?;
    if (i >= p.len) return 0;
    const e = p[i];
    return @as(u32, e.r) << 16 | @as(u32, e.g) << 8 | e.b;
}

fn palOf(h: HGDIOBJ) ?*core.Obj {
    return core.get(h, .palette);
}

fn make(n: usize) HGDIOBJ {
    const e = a.alloc(Entry, n) catch return 0;
    const h = core.new(.{ .kind = .palette, .pal = e });
    if (h == 0) a.free(e);
    return h;
}

pub fn CreatePalette(lp: ?*align(1) const LOGPALETTE) callconv(cc) HGDIOBJ {
    const l = lp orelse return 0;
    if (l.count == 0 or l.count > max_entries) return 0;
    const h = make(l.count);
    if (h == 0) return 0;
    const src: [*]align(1) const Entry = @ptrFromInt(@intFromPtr(l) + @sizeOf(LOGPALETTE));
    for (palOf(h).?.pal.?, 0..) |*x, i| x.* = src[i];
    return h;
}

pub fn CreateHalftonePalette(_: HDC) callconv(cc) HGDIOBJ {
    const h = make(256);
    if (h == 0) return 0;
    for (palOf(h).?.pal.?, 0..) |*x, i| x.* = system(i);
    return h;
}

// The DC's palette before (DEFAULT_PALETTE at first)
pub fn SelectPalette(hdc: HDC, h: HGDIOBJ, _: BOOL) callconv(cc) HGDIOBJ {
    const dc = core.dcOf(hdc) orelse return 0;
    _ = palOf(h) orelse return 0;
    const old = if (dc.palette != 0) dc.palette else core.stockHandle(w.DEFAULT_PALETTE);
    dc.palette = h;
    last = h;
    return old;
}

// No colour of the screen changes
pub fn RealizePalette(hdc: HDC) callconv(cc) u32 {
    _ = core.dcOf(hdc) orelse return 0xFFFFFFFF; // GDI_ERROR
    return 0;
}

pub fn UnrealizeObject(_: HGDIOBJ) callconv(cc) BOOL {
    return 1;
}

pub fn UpdateColors(_: HDC) callconv(cc) BOOL {
    return 1;
}

pub fn GetPaletteEntries(h: HGDIOBJ, start: u32, n: u32, out: ?[*]align(1) Entry) callconv(cc) u32 {
    const p = (palOf(h) orelse return 0).pal.?;
    const o = out orelse return @intCast(p.len);
    if (start >= p.len) return 0;
    const k = @min(n, p.len - start);
    for (0..k) |i| o[i] = p[start + i];
    return @intCast(k);
}

pub fn SetPaletteEntries(h: HGDIOBJ, start: u32, n: u32, in: ?[*]align(1) const Entry) callconv(cc) u32 {
    const p = (palOf(h) orelse return 0).pal.?;
    const src = in orelse return 0;
    if (start >= p.len) return 0;
    const k = @min(n, p.len - start);
    for (0..k) |i| p[start + i] = src[i];
    return @intCast(k);
}

// The entries a palette animation changes: they are its colours now
pub fn AnimatePalette(h: HGDIOBJ, start: u32, n: u32, in: ?[*]align(1) const Entry) callconv(cc) BOOL {
    return @intFromBool(SetPaletteEntries(h, start, n, in) > 0);
}

pub fn ResizePalette(h: HGDIOBJ, n: u32) callconv(cc) BOOL {
    const o = palOf(h) orelse return 0;
    if (n == 0 or n > max_entries) return 0;
    const old = o.pal.?;
    const e = a.alloc(Entry, n) catch return 0;
    for (e, 0..) |*x, i| x.* = if (i < old.len) old[i] else .{ .r = 0, .g = 0, .b = 0, .flags = 0 };
    a.free(old);
    o.pal = e;
    return 1;
}

pub fn GetNearestPaletteIndex(h: HGDIOBJ, c: COLORREF) callconv(cc) u32 {
    const p = (palOf(h) orelse return CLR_INVALID).pal.?;
    const r: i32 = @intCast(c & 0xFF);
    const g: i32 = @intCast(c >> 8 & 0xFF);
    const b: i32 = @intCast(c >> 16 & 0xFF);
    var best: u32 = 0;
    var best_d: i32 = std.math.maxInt(i32);
    for (p, 0..) |x, i| {
        const dr = r - x.r;
        const dg = g - x.g;
        const db = b - x.b;
        const d = dr * dr + dg * dg + db * db;
        if (d < best_d) {
            best_d = d;
            best = @intCast(i);
        }
    }
    return best;
}

// True colour: the colour itself
pub fn GetNearestColor(hdc: HDC, c: COLORREF) callconv(cc) COLORREF {
    _ = core.dcOf(hdc) orelse return CLR_INVALID;
    return c & 0xFFFFFF;
}

pub fn GetSystemPaletteEntries(_: HDC, start: u32, n: u32, out: ?[*]align(1) Entry) callconv(cc) u32 {
    const o = out orelse return 256;
    if (start >= 256) return 0;
    const k = @min(n, 256 - start);
    for (0..k) |i| o[i] = system(start + i);
    return k;
}

pub fn GetSystemPaletteUse(_: HDC) callconv(cc) u32 {
    return SYSPAL_STATIC;
}

pub fn SetSystemPaletteUse(_: HDC, _: u32) callconv(cc) u32 {
    return SYSPAL_STATIC;
}

// A DIB section's colour table (1, 4, 8 bpp), through the memory
// DC it is selected into; 0 for any other bitmap
fn colourTable(hdc: HDC) ?[]align(1) u32 {
    const dc = core.dcOf(hdc) orelse return null;
    if (!dc.memory) return null;
    const b = core.bitmapOf(dc.bitmap) orelse return null;
    const h = b.head orelse return null;
    if (b.bpp > 8) return null;
    const n = @as(usize, 1) << @intCast(b.bpp);
    const at = @sizeOf(zdos.gdi_api.BITMAPINFOHEADER);
    return @as([*]align(1) u32, @ptrCast(h.ptr + at))[0..n];
}

pub fn GetDIBColorTable(hdc: HDC, start: u32, n: u32, out: ?*anyopaque) callconv(cc) u32 {
    const t = colourTable(hdc) orelse return 0;
    const o: [*]align(1) u32 = @ptrCast(out orelse return 0);
    if (start >= t.len) return 0;
    const k = @min(n, t.len - start);
    for (0..k) |i| o[i] = t[start + i];
    return @intCast(k);
}

pub fn SetDIBColorTable(hdc: HDC, start: u32, n: u32, in: ?*const anyopaque) callconv(cc) u32 {
    const t = colourTable(hdc) orelse return 0;
    const src: [*]align(1) const u32 = @ptrCast(in orelse return 0);
    if (start >= t.len) return 0;
    const k = @min(n, t.len - start);
    for (0..k) |i| t[start + i] = src[i];
    return @intCast(k);
}
