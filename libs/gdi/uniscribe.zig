// USP10 (Uniscribe): left-to-right runs, a glyph per UTF-16 unit
// (the unit itself; 0 when the font lacks it), measured and drawn
// by GDI's text functions

const std = @import("std");
const zdos = @import("zdos");
const core = @import("../gdi.zig");
const texts = @import("text.zig");
const w = zdos.win32;
const cc = core.cc;
const a = core.a;
const HDC = w.HDC;
const BOOL = w.BOOL;
const UINT = w.UINT;
const HR = i32;

const S_OK = w.S_OK;
const E_INVALIDARG = w.E_INVALIDARG;
const E_OUTOFMEMORY = w.E_OUTOFMEMORY;
const E_FAIL = w.E_FAIL;
const E_PENDING = w.E_PENDING;

const api = zdos.gdi_api;
const Analysis = api.ScriptAnalysis;
const Item = api.ScriptItem;
// SCRIPT_VISATTR: fClusterStart bit 4
const VisAttr = u16;
const cluster_start: u16 = 1 << 4;
const GOffset = api.ScriptGOffset;
const ABC = api.ScriptABC;
const FontProps = api.ScriptFontProperties;
// SCRIPT_LOGATTR's bits: soft break, white space, char stop, word stop
const soft_break: u8 = 1;
const white_space: u8 = 2;
const char_stop: u8 = 4;
const word_stop: u8 = 8;

fn high(c: u16) bool {
    return c >= 0xD800 and c < 0xDC00;
}

fn low(c: u16) bool {
    return c >= 0xDC00 and c < 0xE000;
}

// A run's kind: 256-character blocks; ASCII's spaces, digits and
// punctuation go with any (-1); surrogates one kind
fn kindOf(c: u16) i32 {
    if (c < 0x80) return if ((c | 0x20) >= 'a' and (c | 0x20) <= 'z') 0 else -1;
    if (high(c) or low(c)) return 0x100;
    return c >> 8;
}

fn width(hdc: HDC, units: []const u16) i32 {
    var size: w.SIZE = .{};
    _ = texts.GetTextExtentExPointW(hdc, units.ptr, @intCast(units.len), 0, null, null, &size);
    return size.cx;
}

// A missing glyph drawn as '?'
fn shown(g: u16) u16 {
    return if (g != 0) g else '?';
}

pub fn ScriptItemize(s: ?[*]const u16, n: i32, max: i32, _: ?*const anyopaque, _: ?*const anyopaque, items: ?[*]Item, count: ?*i32) callconv(cc) HR {
    const t = s orelse return E_INVALIDARG;
    const it = items orelse return E_INVALIDARG;
    if (n <= 0 or max < 2) return E_INVALIDARG;
    it[0] = .{ .pos = 0, .a = .{ .bits = 0, .state = 0 } };
    var k: usize = 0;
    var kind: i32 = -1;
    for (t[0..@intCast(n)], 0..) |c, i| {
        const kc = kindOf(c);
        if (kc < 0 or kc == kind) continue;
        if (kind >= 0) {
            // a new run:
            k += 1;
            if (k >= max) return E_OUTOFMEMORY;
            it[k] = .{ .pos = @intCast(i), .a = .{ .bits = 0, .state = 0 } };
        }
        kind = kc;
    }
    it[k + 1] = .{ .pos = n, .a = .{ .bits = 0, .state = 0 } };
    if (count) |p| p.* = @intCast(k + 1);
    return S_OK;
}

pub fn ScriptLayout(n: i32, _: ?[*]const u8, v2l: ?[*]i32, l2v: ?[*]i32) callconv(cc) HR {
    if (n < 0) return E_INVALIDARG;
    for (0..@intCast(n)) |i| {
        if (v2l) |p| p[i] = @intCast(i);
        if (l2v) |p| p[i] = @intCast(i);
    }
    return S_OK;
}

pub fn ScriptShape(hdc: HDC, _: ?*?*anyopaque, s: ?[*]const u16, n: i32, max: i32, sa: ?*Analysis, glyphs: ?[*]u16, clusters: ?[*]u16, attrs: ?[*]VisAttr, count: ?*i32) callconv(cc) HR {
    const t = s orelse return E_INVALIDARG;
    const g = glyphs orelse return E_INVALIDARG;
    const out = count orelse return E_INVALIDARG;
    if (n <= 0) return E_INVALIDARG;
    if (max < n) return E_OUTOFMEMORY;
    const len: usize = @intCast(n);
    const index = a.alloc(u16, len) catch return E_OUTOFMEMORY;
    defer a.free(index);
    // GGI_MARK_NONEXISTING_GLYPHS:
    const known = hdc != 0 and texts.GetGlyphIndicesW(hdc, t, n, index.ptr, 1) != 0xFFFFFFFF;
    for (0..len) |i| {
        const pair = i + 1 < len and high(t[i]) and low(t[i + 1]);
        const second = i > 0 and high(t[i - 1]) and low(t[i]);
        // pairs: GDI can't say; drawn as they are:
        g[i] = if (known and !pair and !second and index[i] == 0xFFFF) 0 else t[i];
        if (clusters) |c| c[i] = @intCast(i);
        if (attrs) |v| v[i] = if (second) 0 else cluster_start;
    }
    if (sa) |p| p.bits |= 1 << 15;
    out.* = n;
    return S_OK;
}

pub fn ScriptPlace(hdc: HDC, _: ?*?*anyopaque, glyphs: ?[*]const u16, n: i32, attrs: ?[*]const VisAttr, _: ?*Analysis, advances: ?[*]i32, offsets: ?[*]GOffset, abc: ?*ABC) callconv(cc) HR {
    const g = glyphs orelse return E_INVALIDARG;
    const adv = advances orelse return E_INVALIDARG;
    if (n < 0) return E_INVALIDARG;
    if (hdc == 0) return E_PENDING;
    const len: usize = @intCast(n);
    var total: i32 = 0;
    for (0..len) |i| {
        if (attrs) |v| if (v[i] & cluster_start == 0) {
            // a pair's second half:
            adv[i] = 0;
            if (offsets) |o| o[i] = .{ .du = 0, .dv = 0 };
            continue;
        };
        if (i + 1 < len and high(g[i]) and low(g[i + 1])) {
            adv[i] = width(hdc, &.{ g[i], g[i + 1] });
        } else adv[i] = width(hdc, &.{shown(g[i])});
        if (offsets) |o| o[i] = .{ .du = 0, .dv = 0 };
        total += adv[i];
    }
    if (abc) |p| p.* = .{ .a = 0, .b = @intCast(total), .c = 0 };
    return S_OK;
}

pub fn ScriptTextOut(hdc: HDC, _: ?*?*anyopaque, x: i32, y: i32, options: UINT, rect: ?*const w.RECT, _: ?*const Analysis, _: ?[*]const u16, _: i32, glyphs: ?[*]const u16, n: i32, advances: ?[*]const i32, justify: ?[*]const i32, _: ?[*]const GOffset) callconv(cc) HR {
    if (n == 0) return S_OK;
    const g = glyphs orelse return E_INVALIDARG;
    if (n < 0) return E_INVALIDARG;
    const len: usize = @intCast(n);
    const text = a.alloc(u16, len) catch return E_OUTOFMEMORY;
    defer a.free(text);
    for (text, g[0..len]) |*d, c| d.* = shown(c);
    // ETO_CLIPPED, ETO_OPAQUE:
    const ok = texts.ExtTextOutW(hdc, x, y, options & 6, rect, text.ptr, @intCast(len), justify orelse advances);
    return if (ok != 0) S_OK else E_FAIL;
}

pub fn ScriptCPtoX(cp: i32, trailing: BOOL, n: i32, glyph_count: i32, clusters: ?[*]const u16, _: ?[*]const VisAttr, advances: ?[*]const i32, sa: ?*const Analysis, x: ?*i32) callconv(cc) HR {
    _ = sa;
    const out = x orelse return E_INVALIDARG;
    const adv = advances orelse return E_INVALIDARG;
    if (cp < 0) {
        out.* = 0;
        return S_OK;
    }
    var end: i32 = if (cp >= n) glyph_count else if (clusters) |c| c[@intCast(cp)] else cp;
    if (cp < n and trailing != 0) end += 1;
    var sum: i32 = 0;
    var i: i32 = 0;
    while (i < end and i < glyph_count) : (i += 1) sum += adv[@intCast(i)];
    out.* = sum;
    return S_OK;
}

// The character at x, and whether x is in its trailing half
pub fn ScriptXtoCP(x: i32, n: i32, glyph_count: i32, _: ?[*]const u16, _: ?[*]const VisAttr, advances: ?[*]const i32, _: ?*const Analysis, cp: ?*i32, trailing: ?*i32) callconv(cc) HR {
    const adv = advances orelse return E_INVALIDARG;
    const c = cp orelse return E_INVALIDARG;
    const tr = trailing orelse return E_INVALIDARG;
    if (x < 0) {
        c.* = -1;
        tr.* = 1;
        return S_OK;
    }
    var left: i32 = 0;
    var i: i32 = 0;
    while (i < glyph_count and i < n) : (i += 1) {
        const wd = adv[@intCast(i)];
        if (x < left + wd) {
            c.* = i;
            tr.* = @intFromBool(x >= left + @divTrunc(wd, 2));
            return S_OK;
        }
        left += wd;
    }
    c.* = n;
    tr.* = 0;
    return S_OK;
}

pub fn ScriptFreeCache(cache: ?*?*anyopaque) callconv(cc) HR {
    if (cache) |p| p.* = null;
    return S_OK;
}

// Breaks: after spaces and between CJK characters, a word stop at
// each word's start
pub fn ScriptBreak(s: ?[*]const u16, n: i32, _: ?*const Analysis, out: ?[*]u8) callconv(cc) HR {
    const t = s orelse return E_INVALIDARG;
    const o = out orelse return E_INVALIDARG;
    if (n <= 0) return E_INVALIDARG;
    const len: usize = @intCast(n);
    for (0..len) |i| {
        const c = t[i];
        var f: u8 = 0;
        const space = c == ' ' or c == '\t' or c == 0x3000 or c == 0xA0;
        if (space) f |= white_space;
        if (!low(c)) f |= char_stop;
        if (i > 0) {
            const p = t[i - 1];
            const prev_space = p == ' ' or p == '\t' or p == 0x3000;
            const cjk = (c >= 0x3040 and c < 0xA000) or (c >= 0xAC00 and c < 0xD7A4);
            if (prev_space and !space) f |= soft_break | word_stop;
            if (cjk and !low(c)) f |= soft_break;
        } else if (!space) f |= word_stop;
        o[i] = f;
    }
    return S_OK;
}

pub fn ScriptGetFontProperties(_: HDC, _: ?*?*anyopaque, out: ?*FontProps) callconv(cc) HR {
    const p = out orelse return E_INVALIDARG;
    if (p.size != @sizeOf(FontProps)) return E_INVALIDARG;
    p.* = .{ .size = @sizeOf(FontProps), .blank = ' ', .default = 0, .invalid = 0, .kashida = 0xFFFF, .kashida_width = 0 };
    return S_OK;
}

// One script (0: undefined), left to right, not complex
const Properties = api.ScriptProperties;
const properties = [_]Properties{.{ .bits = 0, .more = 0 }};
const property_list = [_]*const Properties{&properties[0]};

pub fn ScriptGetProperties(out: ?*[*]const *const Properties, count: ?*i32) callconv(cc) HR {
    if (out) |p| p.* = &property_list;
    if (count) |c| c.* = property_list.len;
    return S_OK;
}

// SIC_COMPLEX asked: none of these runs needs shaping
pub fn ScriptIsComplex(s: ?[*]const u16, n: i32, _: u32) callconv(cc) HR {
    _ = s orelse return E_INVALIDARG;
    if (n < 0) return E_INVALIDARG;
    return 1; // S_FALSE
}

// Spreads dx over the glyphs (as they were placed, the rest to the
// last one)
pub fn ScriptJustify(_: ?[*]const VisAttr, advances: ?[*]const i32, n: i32, dx: i32, _: i32, out: ?[*]i32) callconv(cc) HR {
    const adv = advances orelse return E_INVALIDARG;
    const o = out orelse return E_INVALIDARG;
    if (n <= 0) return E_INVALIDARG;
    const len: usize = @intCast(n);
    var total: i32 = 0;
    for (0..len) |i| total += adv[i];
    const extra = dx - total;
    const each = @divTrunc(extra, n);
    for (0..len) |i| o[i] = adv[i] + each;
    o[len - 1] += extra - each * n;
    return S_OK;
}

// Each glyph's width given to its character
pub fn ScriptGetLogicalWidths(_: ?*const Analysis, n: i32, glyph_count: i32, advances: ?[*]const i32, clusters: ?[*]const u16, _: ?[*]const VisAttr, out: ?[*]i32) callconv(cc) HR {
    const adv = advances orelse return E_INVALIDARG;
    const o = out orelse return E_INVALIDARG;
    if (n < 0) return E_INVALIDARG;
    for (0..@intCast(n)) |i| {
        const g: i32 = if (clusters) |c| c[i] else @intCast(i);
        o[i] = if (g < glyph_count) adv[@intCast(g)] else 0;
    }
    return S_OK;
}

pub fn ScriptGetCMap(hdc: HDC, _: ?*?*anyopaque, s: ?[*]const u16, n: i32, _: u32, glyphs: ?[*]u16) callconv(cc) HR {
    const t = s orelse return E_INVALIDARG;
    const g = glyphs orelse return E_INVALIDARG;
    if (n < 0) return E_INVALIDARG;
    const len: usize = @intCast(n);
    if (hdc == 0) return E_PENDING;
    const index = a.alloc(u16, len) catch return E_OUTOFMEMORY;
    defer a.free(index);
    const known = texts.GetGlyphIndicesW(hdc, t, n, index.ptr, 1) != 0xFFFFFFFF;
    var all: bool = true;
    for (0..len) |i| {
        const missing = known and index[i] == 0xFFFF;
        g[i] = if (missing) 0 else t[i];
        if (missing) all = false;
    }
    // S_FALSE: some not in the font
    return if (all) S_OK else 1;
}

pub fn ScriptGetGlyphABCWidth(hdc: HDC, _: ?*?*anyopaque, glyph: u16, abc: ?*ABC) callconv(cc) HR {
    const p = abc orelse return E_INVALIDARG;
    if (hdc == 0) return E_PENDING;
    p.* = .{ .a = 0, .b = @intCast(width(hdc, &.{shown(glyph)})), .c = 0 };
    return S_OK;
}

pub fn ScriptCacheGetHeight(hdc: HDC, _: ?*?*anyopaque, height: ?*i32) callconv(cc) HR {
    const h = height orelse return E_INVALIDARG;
    if (hdc == 0) return E_PENDING;
    var tm: w.TEXTMETRICW = undefined;
    if (core.GetTextMetricsW(hdc, &tm) == 0) return E_FAIL;
    h.* = tm.tmHeight;
    return S_OK;
}

// Digits as they are (no national digit shapes)
pub fn ScriptRecordDigitSubstitution(_: u32, out: ?*[2]u32) callconv(cc) HR {
    const p = out orelse return E_INVALIDARG;
    p.* = .{ 0, 0 };
    return S_OK;
}

// fContextDigits (control bit 16) and fDigitSubstitute (state bit
// 8) cleared
pub fn ScriptApplyDigitSubstitution(_: ?*const [2]u32, sc: ?*u32, ss: ?*u16) callconv(cc) HR {
    if (sc) |p| p.* &= ~@as(u32, 1 << 16);
    if (ss) |p| p.* &= ~@as(u16, 1 << 8);
    return S_OK;
}
