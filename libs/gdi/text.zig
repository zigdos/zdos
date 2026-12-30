// TEXT on a DC: ExtTextOut (its rectangle filled or clipping, a step
// per character), the alignment (SetTextAlign: left, right, centre;
// top, baseline, bottom; the current position), extra space per
// character, measuring what fits and each character's width, the
// face's name and the families there are (the UI's sans and mono).
// Font files aren't added nor outlines read here.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../gdi.zig");
const gdi = zdos.gdi;
const w = zdos.win32;
const cc = core.cc;
const a = core.a;
const HDC = w.HDC;
const HGDIOBJ = w.HGDIOBJ;
const BOOL = w.BOOL;
const UINT = w.UINT;
const Rect = gdi.Rect;

const TA_UPDATECP = 1;
const TA_RIGHT = 2;
const TA_CENTER = 6;
const TA_BOTTOM = 8;
const TA_BASELINE = 24;
const ETO_OPAQUE = 0x2;
const ETO_CLIPPED = 0x4;
const ETO_GLYPH_INDEX = 0x10;
const GDI_ERROR: u32 = 0xFFFFFFFF;

// One character of a UTF-16 string: its UTF-8 and how many units
fn unitChar(s: []const u16, i: usize, buf: *[4]u8) struct { text: []const u8, units: usize } {
    var cp: u21 = s[i];
    var units: usize = 1;
    if (cp >= 0xD800 and cp < 0xDC00 and i + 1 < s.len and s[i + 1] >= 0xDC00 and s[i + 1] < 0xE000) {
        cp = 0x10000 + ((cp - 0xD800) << 10) + (s[i + 1] - 0xDC00);
        units = 2;
    }
    const n = std.unicode.utf8Encode(cp, buf) catch 0;
    return .{ .text = buf[0..n], .units = units };
}

// The string's width with the extra space per character
fn width(f: *gdi.Font, dc: *const core.Dc, s: []const u8) i32 {
    var n: i32 = 0;
    if (dc.char_extra != 0) {
        const view = std.unicode.Utf8View.initUnchecked(s);
        var it = view.iterator();
        while (it.nextCodepoint()) |_| n += 1;
    }
    return f.measure(s) + n * dc.char_extra;
}

// x, y as the alignment has them: the text's top left
fn origin(dc: *core.Dc, f: *gdi.Font, x: i32, y: i32, total: i32) [2]i32 {
    var px = x;
    var py = y;
    if (dc.text_align & TA_UPDATECP != 0) {
        px = dc.x;
        py = dc.y;
    }
    const horiz = dc.text_align & TA_CENTER;
    if (horiz == TA_CENTER) px -= @divTrunc(total, 2) else if (horiz == TA_RIGHT) px -= total;
    const vert = dc.text_align & TA_BASELINE;
    if (vert == TA_BASELINE) py -= f.ascent else if (vert == TA_BOTTOM) py -= f.ascent + f.descent;
    return .{ px, py };
}

// The text (UTF-16) at x, y; dx: each unit's step (lpDx)
pub fn draw16(hdc: HDC, x: i32, y: i32, options: UINT, rect: ?*const w.RECT, s: []const u16, dx: ?[*]const i32) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const f = core.fontOf(dc) orelse return 0;
    var buf: [2048]u8 = undefined;
    const s8 = w.fromWide(s.ptr, @intCast(s.len), &buf);
    // the whole width: the steps given, else the font's:
    var total: i32 = 0;
    if (dx) |d| {
        for (0..s.len) |i| total += d[i];
    } else total = width(f, dc, s8);
    const o = origin(dc, f, x, y, total);
    var clip = gdi.Region.init(a);
    defer clip.deinit();
    clip.copyFrom(&dc.clip) catch return 0;
    dc.drawn = true;
    if (rect) |r| {
        if (options & ETO_OPAQUE != 0) {
            var c0 = gdi.Canvas.init(&dc.surface, &dc.clip);
            c0.fill(dc.rect(r.*), dc.bk);
        }
        if (options & ETO_CLIPPED != 0) clip.intersect(dc.rect(r.*));
    }
    var c = gdi.Canvas.init(&dc.surface, &clip);
    const h = f.ascent + f.descent;
    if (dc.bk_mode == w.OPAQUE and options & ETO_OPAQUE == 0) c.fill(Rect.xywh(o[0] + dc.ox, o[1] + dc.oy, total, h), dc.bk);
    if (dx == null and dc.char_extra == 0) {
        f.draw(&c, o[0] + dc.ox, o[1] + dc.oy + f.ascent, s8, dc.text);
    } else {
        // a character at a time, at the steps:
        var px = o[0];
        var i: usize = 0;
        while (i < s.len) {
            var cb: [4]u8 = undefined;
            const ch = unitChar(s, i, &cb);
            f.draw(&c, px + dc.ox, o[1] + dc.oy + f.ascent, ch.text, dc.text);
            if (dx) |d| {
                for (0..ch.units) |k| px += d[i + k];
            } else px += f.measure(ch.text) + dc.char_extra;
            i += ch.units;
        }
    }
    if (dc.text_align & TA_UPDATECP != 0) dc.x = o[0] + total;
    return 1;
}

pub fn ExtTextOutW(hdc: HDC, x: i32, y: i32, options: UINT, rect: ?*const w.RECT, s: ?[*]const u16, n: UINT, dx: ?[*]const i32) callconv(cc) BOOL {
    // glyph indices: not this font's (none drawn):
    if (options & ETO_GLYPH_INDEX != 0) return 1;
    const t: []const u16 = if (s) |p| p[0..n] else &.{};
    if (t.len == 0) {
        // no text: just the rectangle:
        const dc = core.dcOf(hdc) orelse return 0;
        if (rect) |r| if (options & ETO_OPAQUE != 0) {
            var c = dc.canvas();
            c.fill(dc.rect(r.*), dc.bk);
        };
        return 1;
    }
    return draw16(hdc, x, y, options, rect, t, dx);
}

pub fn ExtTextOutA(hdc: HDC, x: i32, y: i32, options: UINT, rect: ?*const w.RECT, s: ?[*]const u8, n: UINT, dx: ?[*]const i32) callconv(cc) BOOL {
    var wide: [1024]u16 = undefined;
    const t = if (s) |p| p[0..@min(n, wide.len - 1)] else "";
    for (t, 0..) |c, i| wide[i] = c;
    return ExtTextOutW(hdc, x, y, options, rect, &wide, @intCast(t.len), dx);
}

pub fn SetTextAlign(hdc: HDC, al: UINT) callconv(cc) UINT {
    const dc = core.dcOf(hdc) orelse return GDI_ERROR;
    defer dc.text_align = al;
    return dc.text_align;
}

pub fn GetTextAlign(hdc: HDC) callconv(cc) UINT {
    const dc = core.dcOf(hdc) orelse return GDI_ERROR;
    return dc.text_align;
}

pub fn SetTextCharacterExtra(hdc: HDC, extra: i32) callconv(cc) i32 {
    const dc = core.dcOf(hdc) orelse return @bitCast(@as(u32, 0x80000000));
    defer dc.char_extra = extra;
    return dc.char_extra;
}

pub fn GetTextCharacterExtra(hdc: HDC) callconv(cc) i32 {
    const dc = core.dcOf(hdc) orelse return @bitCast(@as(u32, 0x80000000));
    return dc.char_extra;
}

// MEASURING

// How many units fit in max (fit), and each prefix's width (dx)
pub fn GetTextExtentExPointW(hdc: HDC, s: ?[*]const u16, n: i32, max: i32, fit: ?*i32, dx: ?[*]i32, size: ?*w.SIZE) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const f = core.fontOf(dc) orelse return 0;
    const t: []const u16 = if (s) |p| p[0..@intCast(@max(n, 0))] else &.{};
    var px: i32 = 0;
    var fits: i32 = 0;
    var full = fit != null;
    var i: usize = 0;
    var line: [2048]u8 = undefined;
    var used: usize = 0;
    while (i < t.len) {
        var cb: [4]u8 = undefined;
        const ch = unitChar(t, i, &cb);
        // the width of the prefix so far (kerning and all):
        if (used + ch.text.len <= line.len) {
            @memcpy(line[used..][0..ch.text.len], ch.text);
            used += ch.text.len;
            px = f.measure(line[0..used]) + @as(i32, @intCast(i + ch.units)) * dc.char_extra;
        } else px += f.measure(ch.text) + dc.char_extra;
        for (0..ch.units) |k| {
            if (dx) |d| d[i + k] = px;
        }
        if (full and px <= max) fits = @intCast(i + ch.units) else full = false;
        i += ch.units;
    }
    if (fit) |p| p.* = fits;
    if (size) |sz| sz.* = .{ .cx = px, .cy = f.ascent + f.descent };
    return 1;
}

pub fn GetTextExtentExPointA(hdc: HDC, s: ?[*]const u8, n: i32, max: i32, fit: ?*i32, dx: ?[*]i32, size: ?*w.SIZE) callconv(cc) BOOL {
    var wide: [1024]u16 = undefined;
    const t = if (s) |p| p[0..@intCast(@min(@max(n, 0), wide.len))] else "";
    for (t, 0..) |c, i| wide[i] = c;
    return GetTextExtentExPointW(hdc, &wide, @intCast(t.len), max, fit, dx, size);
}

pub fn GetTextExtentPointW(hdc: HDC, s: ?[*]const u16, n: i32, size: ?*w.SIZE) callconv(cc) BOOL {
    return GetTextExtentExPointW(hdc, s, n, 0, null, null, size);
}

fn charWidth(f: *gdi.Font, cp: u32) i32 {
    var b: [4]u8 = undefined;
    const k = std.unicode.utf8Encode(@intCast(@min(cp, 0x10FFFF)), &b) catch return 0;
    return f.measure(b[0..k]);
}

pub fn GetCharWidth32W(hdc: HDC, first: UINT, last: UINT, out: ?[*]i32) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const f = core.fontOf(dc) orelse return 0;
    const o = out orelse return 0;
    if (last < first) return 0;
    for (first..last + 1, 0..) |cp, i| o[i] = charWidth(f, @intCast(cp));
    return 1;
}

pub fn GetCharWidthW(hdc: HDC, first: UINT, last: UINT, out: ?[*]i32) callconv(cc) BOOL {
    return GetCharWidth32W(hdc, first, last, out);
}

// Single-byte codes: 0x80-0xFF as Latin-1's characters
pub fn GetCharWidth32A(hdc: HDC, first: UINT, last: UINT, out: ?[*]i32) callconv(cc) BOOL {
    if (last > 0xFF) return 0;
    return GetCharWidth32W(hdc, first, last, out);
}

pub fn GetCharWidthA(hdc: HDC, first: UINT, last: UINT, out: ?[*]i32) callconv(cc) BOOL {
    return GetCharWidth32A(hdc, first, last, out);
}

const ABC = zdos.gdi_api.ABC;

// No overhangs known: all of it is the black part
pub fn GetCharABCWidthsW(hdc: HDC, first: UINT, last: UINT, out: ?[*]ABC) callconv(cc) BOOL {
    const dc = core.dcOf(hdc) orelse return 0;
    const f = core.fontOf(dc) orelse return 0;
    const o = out orelse return 0;
    if (last < first) return 0;
    for (first..last + 1, 0..) |cp, i| o[i] = .{ .abcA = 0, .abcB = @intCast(@max(0, charWidth(f, @intCast(cp)))), .abcC = 0 };
    return 1;
}

// FACES AND FAMILIES

fn faceOf(hdc: HDC) []const u8 {
    const dc = core.dcOf(hdc) orelse return "";
    const o = core.get(dc.font, .font) orelse return "Segoe UI";
    return o.font.name();
}

pub fn GetTextFaceW(hdc: HDC, n: i32, out: ?[*]u16) callconv(cc) i32 {
    const face = faceOf(hdc);
    const o = out orelse return @intCast(face.len + 1);
    if (n <= 0) return 0;
    const k = @min(face.len, @as(usize, @intCast(n - 1)));
    for (face[0..k], 0..) |c, i| o[i] = c;
    o[k] = 0;
    return @intCast(k);
}

pub fn GetTextFaceA(hdc: HDC, n: i32, out: ?[*]u8) callconv(cc) i32 {
    const face = faceOf(hdc);
    const o = out orelse return @intCast(face.len + 1);
    if (n <= 0) return 0;
    const k = @min(face.len, @as(usize, @intCast(n - 1)));
    @memcpy(o[0..k], face[0..k]);
    o[k] = 0;
    return @intCast(k);
}

// The families: the installed ones (\SYSTEM\TTF's), Windows' names
// with one of them for it (Times New Roman: Tinos ...), the UI's
// (Segoe UI, MS Shell Dlg) and the monospace one's (Consolas)
const Family = struct { name: []const u8, mono: bool };
const ui_names = [_]Family{
    .{ .name = "Segoe UI", .mono = false },
    .{ .name = "MS Shell Dlg", .mono = false },
    .{ .name = "Consolas", .mono = true },
};

fn familyList(buf: []Family) []Family {
    var n: usize = 0;
    const fs = core.theFonts();
    for (fs.installedFamilies()) |f| {
        if (n == buf.len) break;
        buf[n] = .{ .name = f.name, .mono = f.mono };
        n += 1;
    }
    for (core.aliases) |al| {
        if (n == buf.len) break;
        const i = fs.installedFamily(al.ours);
        if (i == 0) continue;
        buf[n] = .{ .name = al.ms, .mono = fs.installedFamilies()[i - 1].mono };
        n += 1;
    }
    for (ui_names) |u| {
        if (n == buf.len) break;
        buf[n] = u;
        n += 1;
    }
    return buf[0..n];
}

const FONTENUMPROCW = zdos.gdi_api.FONTENUMPROCW;
const TRUETYPE_FONTTYPE = 4;

// ENUMLOGFONTEXW is LOGFONTW, then full name, style, script: the
// LOGFONTW's room and more given (programs read past it)
const ENUMLOGFONTEXW = extern struct { lf: w.LOGFONTW, full: [64]u16, style: [32]u16, script: [32]u16 };
const NEWTEXTMETRICEXW = extern struct { tm: w.TEXTMETRICW, flags: u32, size: u32, height: u32, avg: u32, sig: [24]u8 };

fn enumFamilies(hdc: HDC, want: ?[]const u16, proc: FONTENUMPROCW, lp: isize) i32 {
    var last: i32 = 1;
    var lb: [96]Family = undefined;
    for (familyList(&lb)) |fam| {
        if (want) |wf| if (wf.len > 0) {
            var buf: [64]u8 = undefined;
            if (!std.ascii.eqlIgnoreCase(w.fromWide(wf.ptr, @intCast(wf.len), &buf), fam.name)) continue;
        };
        var e = std.mem.zeroes(ENUMLOGFONTEXW);
        e.lf.lfHeight = 16;
        e.lf.lfWeight = 400;
        // FIXED_PITCH | FF_MODERN, VARIABLE_PITCH | FF_SWISS:
        e.lf.lfPitchAndFamily = if (fam.mono) 0x31 else 0x22;
        _ = w.toWide(fam.name, &e.lf.lfFaceName);
        _ = w.toWide(fam.name, &e.full);
        _ = w.toWide("Regular", &e.style);
        _ = w.toWide("Western", &e.script);
        var tm = std.mem.zeroes(NEWTEXTMETRICEXW);
        // the metrics of the face at the DC's size:
        const font = core.fontObjOf(16, 400, false, fam.name);
        if (font != 0) {
            const dc = core.dcOf(hdc);
            if (dc) |d| {
                const old = d.font;
                d.font = font;
                _ = core.metricsOf(hdc, &tm.tm);
                d.font = old;
            }
            _ = core.deleteObject(font);
        }
        last = proc(&e.lf, &tm.tm, TRUETYPE_FONTTYPE, lp);
        if (last == 0) break;
    }
    return last;
}

pub fn EnumFontFamiliesExW(hdc: HDC, lf: ?*const w.LOGFONTW, proc: ?FONTENUMPROCW, lp: isize, _: u32) callconv(cc) i32 {
    const p = proc orelse return 0;
    const want: ?[]const u16 = if (lf) |l| l.lfFaceName[0 .. std.mem.indexOfScalar(u16, &l.lfFaceName, 0) orelse 32] else null;
    return enumFamilies(hdc, want, p, lp);
}

pub fn EnumFontFamiliesW(hdc: HDC, face: ?[*:0]const u16, proc: ?FONTENUMPROCW, lp: isize) callconv(cc) i32 {
    const p = proc orelse return 0;
    return enumFamilies(hdc, if (face) |f| std.mem.span(f) else null, p, lp);
}

// EnumFontFamiliesA: the W one's records in A form for proc
const FONTENUMPROCA = zdos.gdi_api.FONTENUMPROCA;
const ENUMLOGFONTEXA = extern struct { lf: w.LOGFONTA, full: [64]u8, style: [32]u8, script: [32]u8 };
const NEWTEXTMETRICEXA = extern struct { tm: w.TEXTMETRICA, flags: u32, size: u32, height: u32, avg: u32, sig: [24]u8 };
const AnsiEnum = struct { proc: FONTENUMPROCA, lp: isize };

fn narrow(dst: []u8, src: []const u16) void {
    var buf: [256]u8 = undefined;
    const n = std.mem.indexOfScalar(u16, src, 0) orelse src.len;
    const t = w.fromWide(src.ptr, @intCast(n), &buf);
    const k = @min(t.len, dst.len - 1);
    @memcpy(dst[0..k], t[0..k]);
    dst[k] = 0;
}

fn toAnsi(lf: *const w.LOGFONTW, tm: *const w.TEXTMETRICW, kind: u32, lp: isize) callconv(cc) i32 {
    const ctx: *const AnsiEnum = @ptrFromInt(@as(usize, @bitCast(lp)));
    const ew: *const ENUMLOGFONTEXW = @ptrCast(lf);
    const tw: *const NEWTEXTMETRICEXW = @ptrCast(tm);
    var ea = std.mem.zeroes(ENUMLOGFONTEXA);
    inline for (@typeInfo(w.LOGFONTA).@"struct".fields) |f| {
        if (comptime !std.mem.eql(u8, f.name, "lfFaceName")) @field(ea.lf, f.name) = @field(ew.lf, f.name);
    }
    narrow(&ea.lf.lfFaceName, &ew.lf.lfFaceName);
    narrow(&ea.full, &ew.full);
    narrow(&ea.style, &ew.style);
    narrow(&ea.script, &ew.script);
    var ta = std.mem.zeroes(NEWTEXTMETRICEXA);
    inline for (@typeInfo(w.TEXTMETRICA).@"struct".fields) |f| {
        const v = @field(tw.tm, f.name);
        @field(ta.tm, f.name) = if (@TypeOf(v) == u16 and f.type == u8) @intCast(@min(v, 0xFF)) else v;
    }
    ta.flags = tw.flags;
    ta.size = tw.size;
    ta.height = tw.height;
    ta.avg = tw.avg;
    ta.sig = tw.sig;
    return ctx.proc(&ea.lf, &ta.tm, kind, ctx.lp);
}

pub fn EnumFontFamiliesA(hdc: HDC, face: ?[*:0]const u8, proc: ?FONTENUMPROCA, lp: isize) callconv(cc) i32 {
    const p = proc orelse return 0;
    const ctx: AnsiEnum = .{ .proc = p, .lp = lp };
    const me: isize = @bitCast(@intFromPtr(&ctx));
    var wide: [33]u16 = @splat(0);
    if (face) |f| {
        const k = w.toWide(std.mem.span(f), wide[0..32]);
        return enumFamilies(hdc, wide[0..k], &toAnsi, me);
    }
    return enumFamilies(hdc, null, &toAnsi, me);
}

pub fn EnumFontsW(hdc: HDC, face: ?[*:0]const u16, proc: ?FONTENUMPROCW, lp: isize) callconv(cc) i32 {
    return EnumFontFamiliesW(hdc, face, proc, lp);
}

pub fn EnumFontsA(hdc: HDC, face: ?[*:0]const u8, proc: ?FONTENUMPROCA, lp: isize) callconv(cc) i32 {
    return EnumFontFamiliesA(hdc, face, proc, lp);
}

// The LOGFONT's face picks the family (charset and pitch aren't asked)
pub fn EnumFontFamiliesExA(hdc: HDC, lf: ?*const w.LOGFONTA, proc: ?FONTENUMPROCA, lp: isize, _: u32) callconv(cc) i32 {
    const l = lf orelse return EnumFontFamiliesA(hdc, null, proc, lp);
    if (l.lfFaceName[0] == 0) return EnumFontFamiliesA(hdc, null, proc, lp);
    var face: [33]u8 = @splat(0);
    const n = std.mem.indexOfScalar(u8, &l.lfFaceName, 0) orelse 32;
    @memcpy(face[0..n], l.lfFaceName[0..n]);
    return EnumFontFamiliesA(hdc, @ptrCast(&face), proc, lp);
}

// FONT FILES AND OUTLINES: not here

pub fn AddFontResourceExW(_: ?[*:0]const u16, _: u32, _: ?*anyopaque) callconv(cc) i32 {
    return 0;
}

pub fn RemoveFontResourceExW(_: ?[*:0]const u16, _: u32, _: ?*anyopaque) callconv(cc) BOOL {
    return 0;
}

pub fn AddFontResourceW(name: ?[*:0]const u16) callconv(cc) i32 {
    return AddFontResourceExW(name, 0, null);
}

pub fn AddFontResourceA(_: ?[*:0]const u8) callconv(cc) i32 {
    return AddFontResourceExW(null, 0, null);
}

pub fn RemoveFontResourceW(name: ?[*:0]const u16) callconv(cc) BOOL {
    return RemoveFontResourceExW(name, 0, null);
}

pub fn RemoveFontResourceA(_: ?[*:0]const u8) callconv(cc) BOOL {
    return RemoveFontResourceExW(null, 0, null);
}

pub fn AddFontMemResourceEx(_: ?*anyopaque, _: u32, _: ?*anyopaque, count: ?*u32) callconv(cc) w.HANDLE {
    if (count) |c| c.* = 0;
    return 0;
}

pub fn RemoveFontMemResourceEx(_: w.HANDLE) callconv(cc) BOOL {
    return 0;
}

pub fn GetGlyphOutlineW(_: HDC, _: UINT, _: UINT, _: ?*anyopaque, _: u32, _: ?*anyopaque, _: ?*const anyopaque) callconv(cc) u32 {
    return GDI_ERROR;
}

pub fn GetOutlineTextMetricsW(_: HDC, _: UINT, _: ?*anyopaque) callconv(cc) UINT {
    return 0;
}

pub fn GetGlyphOutlineA(hdc: HDC, ch: UINT, fmt: UINT, gm: ?*anyopaque, size: u32, buf: ?*anyopaque, mat: ?*const anyopaque) callconv(cc) u32 {
    return GetGlyphOutlineW(hdc, ch, fmt, gm, size, buf, mat);
}

pub fn GetOutlineTextMetricsA(hdc: HDC, size: UINT, out: ?*anyopaque) callconv(cc) UINT {
    return GetOutlineTextMetricsW(hdc, size, out);
}

const GGI_MARK_NONEXISTING_GLYPHS = 1;

// The font's glyph of each character: TrueType's index, else (the
// bitmap font) the character itself; missing ones 0, or 0xFFFF
// with GGI_MARK_NONEXISTING_GLYPHS
pub fn GetGlyphIndicesW(hdc: HDC, s: ?[*]const u16, n: i32, out: ?[*]u16, flags: u32) callconv(cc) u32 {
    const dc = core.dcOf(hdc) orelse return GDI_ERROR;
    const f = core.fontOf(dc) orelse return GDI_ERROR;
    const p = s orelse return GDI_ERROR;
    const o = out orelse return GDI_ERROR;
    const count: usize = @intCast(@max(n, 0));
    const none: u16 = if (flags & GGI_MARK_NONEXISTING_GLYPHS != 0) 0xFFFF else 0;
    for (p[0..count], o[0..count]) |c, *g| {
        var index: u32 = 0;
        if (f.ttf) |*t| {
            index = t.face.charIndex(c) catch 0;
        } else if (f.bitmap) |b| {
            if (b.zfn.glyph(c) != null) index = c;
        }
        g.* = if (index == 0 or index > 0xFFFE) none else @intCast(index);
    }
    return @intCast(count);
}

pub fn GetKerningPairsW(_: HDC, _: u32, _: ?*anyopaque) callconv(cc) u32 {
    return 0;
}

pub fn GetKerningPairsA(hdc: HDC, n: u32, out: ?*anyopaque) callconv(cc) u32 {
    return GetKerningPairsW(hdc, n, out);
}

pub fn GetFontData(_: HDC, _: u32, _: u32, _: ?*anyopaque, _: u32) callconv(cc) u32 {
    return GDI_ERROR;
}

pub fn GetFontUnicodeRanges(_: HDC, _: ?*anyopaque) callconv(cc) u32 {
    return 0;
}

pub fn GetTextCharset(_: HDC) callconv(cc) i32 {
    return 0; // ANSI_CHARSET
}

// A: the bytes as characters (ASCII; UTF-8 has no one-byte others)
pub fn GetCharABCWidthsA(hdc: HDC, first: UINT, last: UINT, out: ?[*]ABC) callconv(cc) BOOL {
    return GetCharABCWidthsW(hdc, first, last, out);
}
