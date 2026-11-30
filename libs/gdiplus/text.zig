// TEXT: font families (the installed ones, Windows' names by GDI's
// aliases and the UI's), fonts, string formats; strings laid out in
// a rectangle, drawn through brushes, measured
const std = @import("std");
const zdos = @import("zdos");
const T = zdos.gdiplus_api;
const core = @import("../gdiplus.zig");
const geom = @import("geom.zig");
const paint = @import("paint.zig");
const region = @import("region.zig");
const graphics = @import("graphics.zig");
const cc = core.cc;
const a = core.a;
const Status = T.Status;
const P = T.P;
const PP = T.PP;
const gdi = zdos.gdi;

var fonts_ok = false;
var fonts: gdi.Fonts = undefined;

fn theFonts() *gdi.Fonts {
    if (!fonts_ok) {
        fonts = gdi.Fonts.init(a);
        fonts_ok = true;
    }
    return &fonts;
}

// FAMILIES

pub const Family = struct {
    name: [64]u8 = undefined,
    len: usize = 0,
    index: u8 = 0, // the installed family's, 0 the UI's
    mono: bool = false,

    fn named(f: *const Family) []const u8 {
        return f.name[0..f.len];
    }
};

const aliases = [_]struct { ms: []const u8, ours: []const u8 }{
    .{ .ms = "Times New Roman", .ours = "Tinos" },
    .{ .ms = "Times", .ours = "Tinos" },
    .{ .ms = "Arial", .ours = "Arimo" },
    .{ .ms = "Helvetica", .ours = "Arimo" },
    .{ .ms = "Courier New", .ours = "Cousine" },
    .{ .ms = "Courier", .ours = "Cousine" },
    .{ .ms = "Georgia", .ours = "Gelasio" },
};

// Windows' UI faces: the UI's own here
const ui_faces = [_][]const u8{ "Segoe UI", "Tahoma", "Microsoft Sans Serif", "MS Shell Dlg", "MS Shell Dlg 2", "Verdana", "Calibri", "Inter" };

const mono_faces = [_][]const u8{ "Consolas", "Lucida Console", "Cascadia Code", "Cascadia Mono" };

fn family(name: []const u8) ?Family {
    var f: Family = .{};
    const k = @min(name.len, f.name.len);
    @memcpy(f.name[0..k], name[0..k]);
    f.len = k;
    const fs = theFonts();
    f.index = fs.installedFamily(name);
    if (f.index != 0) return f;
    for (aliases) |al| if (std.ascii.eqlIgnoreCase(al.ms, name)) {
        f.index = fs.installedFamily(al.ours);
        if (f.index != 0) return f;
    };
    for (ui_faces) |u| if (std.ascii.eqlIgnoreCase(u, name)) return f;
    for (mono_faces) |m| if (std.ascii.eqlIgnoreCase(m, name)) {
        f.mono = true;
        return f;
    };
    return null;
}

fn wideName(name: T.WS, buf: []u8) []const u8 {
    return zdos.win32.fromWide(name orelse return "", -1, buf);
}

pub fn GdipCreateFontFamilyFromName(name: T.WS, _: P, out: PP) callconv(cc) Status {
    var b: [128]u8 = undefined;
    const f = family(wideName(name, &b)) orelse return T.FontFamilyNotFound;
    return core.give(out, core.new(Family, f) catch return T.OutOfMemory);
}

fn generic(name: []const u8, mono: bool, out: PP) Status {
    var f = family(name) orelse Family{};
    if (f.len == 0) {
        @memcpy(f.name[0..name.len], name);
        f.len = name.len;
    }
    f.mono = f.mono or mono;
    return core.give(out, core.new(Family, f) catch return T.OutOfMemory);
}

pub fn GdipGetGenericFontFamilySansSerif(out: PP) callconv(cc) Status {
    return generic("Microsoft Sans Serif", false, out);
}

pub fn GdipGetGenericFontFamilySerif(out: PP) callconv(cc) Status {
    return generic("Times New Roman", false, out);
}

pub fn GdipGetGenericFontFamilyMonospace(out: PP) callconv(cc) Status {
    return generic("Courier New", true, out);
}

pub fn GdipCloneFontFamily(f: P, out: PP) callconv(cc) Status {
    const x = core.of(Family, f) orelse return T.InvalidParameter;
    return core.give(out, core.new(Family, x.*) catch return T.OutOfMemory);
}

pub fn GdipDeleteFontFamily(f: P) callconv(cc) Status {
    a.destroy(core.of(Family, f) orelse return T.InvalidParameter);
    return T.Ok;
}

// LF_FACESIZE (32) characters
pub fn GdipGetFamilyName(f: P, out: ?[*]u16, _: u16) callconv(cc) Status {
    const x = core.of(Family, f) orelse return T.InvalidParameter;
    const o = out orelse return T.InvalidParameter;
    _ = zdos.win32.toWide(x.named(), o[0..32]);
    return T.Ok;
}

pub fn GdipIsStyleAvailable(f: P, _: i32, out: ?*i32) callconv(cc) Status {
    _ = core.of(Family, f) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = 1;
    return T.Ok;
}

// Design units: an em of 2048, the metrics as the font's at that size
const em_units = 2048;

fn metrics(f: *const Family, style: i32) ?[3]i32 {
    const font = theFonts().get(.{ .size = 200, .weight = if (style & 1 != 0) 700 else 400, .italic = style & 2 != 0, .mono = f.mono, .family = f.index }, 96) catch return null;
    const k: f32 = @as(f32, em_units) / 200;
    const asc: i32 = @intFromFloat(@as(f32, @floatFromInt(font.ascent)) * k);
    const desc: i32 = @intFromFloat(@as(f32, @floatFromInt(font.descent)) * k);
    const line: i32 = @intFromFloat(@as(f32, @floatFromInt(@max(font.height(), font.ascent + font.descent))) * k * 1.15);
    return .{ asc, desc, line };
}

pub fn GdipGetEmHeight(f: P, _: i32, out: ?*u16) callconv(cc) Status {
    _ = core.of(Family, f) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = em_units;
    return T.Ok;
}

pub fn GdipGetCellAscent(f: P, style: i32, out: ?*u16) callconv(cc) Status {
    const x = core.of(Family, f) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = @intCast((metrics(x, style) orelse return T.GenericError)[0]);
    return T.Ok;
}

pub fn GdipGetCellDescent(f: P, style: i32, out: ?*u16) callconv(cc) Status {
    const x = core.of(Family, f) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = @intCast((metrics(x, style) orelse return T.GenericError)[1]);
    return T.Ok;
}

pub fn GdipGetLineSpacing(f: P, style: i32, out: ?*u16) callconv(cc) Status {
    const x = core.of(Family, f) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = @intCast((metrics(x, style) orelse return T.GenericError)[2]);
    return T.Ok;
}

// COLLECTIONS: the installed families; private ones take files in
// name only (their families stay ZDOS's)

const Collection = struct { private: bool };

pub fn GdipNewInstalledFontCollection(out: PP) callconv(cc) Status {
    return core.give(out, core.new(Collection, .{ .private = false }) catch return T.OutOfMemory);
}

pub fn GdipNewPrivateFontCollection(out: PP) callconv(cc) Status {
    return core.give(out, core.new(Collection, .{ .private = true }) catch return T.OutOfMemory);
}

pub fn GdipDeletePrivateFontCollection(p: ?*P) callconv(cc) Status {
    const q = p orelse return T.InvalidParameter;
    if (core.of(Collection, q.*)) |c| a.destroy(c);
    q.* = null;
    return T.Ok;
}

pub fn GdipPrivateAddFontFile(c: P, _: T.WS) callconv(cc) Status {
    _ = core.of(Collection, c) orelse return T.InvalidParameter;
    return T.Ok;
}

pub fn GdipPrivateAddMemoryFont(c: P, _: ?*const anyopaque, _: i32) callconv(cc) Status {
    _ = core.of(Collection, c) orelse return T.InvalidParameter;
    return T.Ok;
}

pub fn GdipGetFontCollectionFamilyCount(c: P, out: ?*i32) callconv(cc) Status {
    const x = core.of(Collection, c) orelse return T.InvalidParameter;
    (out orelse return T.InvalidParameter).* = if (x.private) 0 else @intCast(theFonts().installedFamilies().len);
    return T.Ok;
}

pub fn GdipGetFontCollectionFamilyList(c: P, n: i32, out: ?[*]P, found: ?*i32) callconv(cc) Status {
    const x = core.of(Collection, c) orelse return T.InvalidParameter;
    const o = out orelse return T.InvalidParameter;
    var k: i32 = 0;
    if (!x.private) for (theFonts().installedFamilies(), 0..) |fam, i| {
        if (k >= n) break;
        var f: Family = .{ .index = @intCast(i + 1) };
        const name = fam.name;
        const len = @min(name.len, f.name.len);
        @memcpy(f.name[0..len], name[0..len]);
        f.len = len;
        o[@intCast(k)] = core.new(Family, f) catch return T.OutOfMemory;
        k += 1;
    };
    (found orelse return T.InvalidParameter).* = k;
    return T.Ok;
}

pub fn GdipFontCollectionEnumerable(c: P, _: P, out: ?*i32) callconv(cc) Status {
    return GdipGetFontCollectionFamilyCount(c, out);
}

pub fn GdipFontCollectionEnumerate(c: P, n: i32, out: ?[*]P, found: ?*i32, _: P) callconv(cc) Status {
    return GdipGetFontCollectionFamilyList(c, n, out, found);
}

// FONTS: a family, an em size in unit, a style (bold 1, italic 2,
// underline 4, strikeout 8)

pub const Font = struct {
    fam: Family,
    size: f32,
    style: i32,
    unit: i32,
};

pub fn GdipCreateFont(f: P, size: f32, style: i32, unit: i32, out: PP) callconv(cc) Status {
    const x = core.of(Family, f) orelse return T.InvalidParameter;
    if (size <= 0) return T.InvalidParameter;
    return core.give(out, core.new(Font, .{ .fam = x.*, .size = size, .style = style, .unit = unit }) catch return T.OutOfMemory);
}

pub fn GdipCloneFont(f: P, out: PP) callconv(cc) Status {
    const x = core.of(Font, f) orelse return T.InvalidParameter;
    return core.give(out, core.new(Font, x.*) catch return T.OutOfMemory);
}

pub fn GdipDeleteFont(f: P) callconv(cc) Status {
    a.destroy(core.of(Font, f) orelse return T.InvalidParameter);
    return T.Ok;
}

pub fn GdipGetFamily(f: P, out: PP) callconv(cc) Status {
    const x = core.of(Font, f) orelse return T.InvalidParameter;
    return core.give(out, core.new(Family, x.fam) catch return T.OutOfMemory);
}

pub fn GdipGetFontSize(f: P, out: ?*f32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (core.of(Font, f) orelse return T.InvalidParameter).size;
    return T.Ok;
}

pub fn GdipGetFontStyle(f: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (core.of(Font, f) orelse return T.InvalidParameter).style;
    return T.Ok;
}

pub fn GdipGetFontUnit(f: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = (core.of(Font, f) orelse return T.InvalidParameter).unit;
    return T.Ok;
}

// The em in pixels at dpi (world, display, pixel units: as they are)
fn emPixels(f: *const Font, dpi: f32) f32 {
    return switch (f.unit) {
        3 => f.size * dpi / 72,
        4 => f.size * dpi,
        5 => f.size * dpi / 300,
        6 => f.size * dpi / 25.4,
        else => f.size,
    };
}

// The line spacing at dpi, in the font's unit
pub fn GdipGetFontHeightGivenDPI(f: P, dpi: f32, out: ?*f32) callconv(cc) Status {
    const x = core.of(Font, f) orelse return T.InvalidParameter;
    const m = metrics(&x.fam, x.style) orelse return T.GenericError;
    const px = emPixels(x, dpi) * @as(f32, @floatFromInt(m[2])) / em_units;
    (out orelse return T.InvalidParameter).* = px * x.size / emPixels(x, dpi);
    return T.Ok;
}

pub fn GdipGetFontHeight(f: P, g: P, out: ?*f32) callconv(cc) Status {
    const x = core.of(Font, f) orelse return T.InvalidParameter;
    const dpi: f32 = if (graphics.of(g)) |gr| gr.dpi else 96;
    const m = metrics(&x.fam, x.style) orelse return T.GenericError;
    // in the graphics' units: pixels for the usual UnitDisplay:
    (out orelse return T.InvalidParameter).* = emPixels(x, dpi) * @as(f32, @floatFromInt(m[2])) / em_units;
    return T.Ok;
}

const LOGFONTW = T.LOGFONTW;
const LOGFONTA = T.LOGFONTA;

fn fromLog(face: []const u8, height: i32, weight: i32, italic: bool, underline: bool, strike: bool, out: PP) Status {
    const fam = family(face) orelse family("Microsoft Sans Serif").?;
    var style: i32 = 0;
    if (weight >= 600) style |= 1;
    if (italic) style |= 2;
    if (underline) style |= 4;
    if (strike) style |= 8;
    // a negative height: the em; positive: the cell (about 1.2 ems)
    const size: f32 = if (height < 0) @floatFromInt(-height) else if (height == 0) 12 else @as(f32, @floatFromInt(height)) / 1.2;
    return core.give(out, core.new(Font, .{ .fam = fam, .size = size, .style = style, .unit = 2 }) catch return T.OutOfMemory);
}

pub fn GdipCreateFontFromLogfontW(_: usize, lf: ?*const LOGFONTW, out: PP) callconv(cc) Status {
    const l = lf orelse return T.InvalidParameter;
    var b: [128]u8 = undefined;
    const face = zdos.win32.fromWide(@ptrCast(&l.lfFaceName), 32, &b);
    const name = face[0 .. std.mem.indexOfScalar(u8, face, 0) orelse face.len];
    return fromLog(name, l.lfHeight, l.lfWeight, l.lfItalic != 0, l.lfUnderline != 0, l.lfStrikeOut != 0, out);
}

pub fn GdipCreateFontFromLogfontA(_: usize, lf: ?*const LOGFONTA, out: PP) callconv(cc) Status {
    const l = lf orelse return T.InvalidParameter;
    const h = std.mem.readInt(i32, l.head[0..4], .little);
    const w = std.mem.readInt(i32, l.head[16..20], .little);
    const face = l.lfFaceName[0 .. std.mem.indexOfScalar(u8, &l.lfFaceName, 0) orelse 32];
    return fromLog(face, h, w, l.head[20] != 0, l.head[21] != 0, l.head[22] != 0, out);
}

// The DC's font (GetCurrentObject, OBJ_FONT 6)
pub fn GdipCreateFontFromDC(hdc: usize, out: PP) callconv(cc) Status {
    const gd = core.G() orelse return T.GenericError;
    const hf = gd.GetCurrentObject(hdc, 6);
    var lf: LOGFONTW = std.mem.zeroes(LOGFONTW);
    if (hf == 0 or gd.GetObjectW(hf, @sizeOf(LOGFONTW), &lf) == 0) return GdipCreateFontFromLogfontW(hdc, &lf, out);
    return GdipCreateFontFromLogfontW(hdc, &lf, out);
}

pub fn GdipGetLogFontW(f: P, g: P, out: ?*LOGFONTW) callconv(cc) Status {
    const x = core.of(Font, f) orelse return T.InvalidParameter;
    const o = out orelse return T.InvalidParameter;
    const dpi: f32 = if (graphics.of(g)) |gr| gr.dpi else 96;
    o.* = std.mem.zeroes(LOGFONTW);
    o.lfHeight = -@as(i32, @intFromFloat(@round(emPixels(x, dpi))));
    o.lfWeight = if (x.style & 1 != 0) 700 else 400;
    o.lfItalic = @intFromBool(x.style & 2 != 0);
    o.lfUnderline = @intFromBool(x.style & 4 != 0);
    o.lfStrikeOut = @intFromBool(x.style & 8 != 0);
    o.lfCharSet = 1;
    o.lfQuality = 5;
    _ = zdos.win32.toWide(x.fam.named(), o.lfFaceName[0..32]);
    return T.Ok;
}

pub fn GdipGetLogFontA(f: P, g: P, out: ?*LOGFONTA) callconv(cc) Status {
    var w: LOGFONTW = undefined;
    const s = GdipGetLogFontW(f, g, &w);
    if (s != T.Ok) return s;
    const o = out orelse return T.InvalidParameter;
    @memcpy(&o.head, std.mem.asBytes(&w)[0..28]);
    o.lfFaceName = @splat(0);
    const x = core.of(Font, f).?;
    const n = @min(x.fam.len, 31);
    @memcpy(o.lfFaceName[0..n], x.fam.name[0..n]);
    return T.Ok;
}

// STRING FORMATS

pub const Format = struct {
    flags: i32 = 0,
    align_: i32 = 0, // StringAlignmentNear, Center, Far
    line_align: i32 = 0,
    trimming: i32 = 1, // StringTrimmingCharacter
    hotkey: i32 = 0, // HotkeyPrefixNone, Show, Hide
    tab_first: f32 = 0,
    tabs: []f32 = &.{},
    ranges: []T.CharacterRange = &.{},
    lang: u16 = 0,
    subst: i32 = 0,

    fn deinit(f: *Format) void {
        a.free(f.tabs);
        a.free(f.ranges);
    }
};

const flag_no_wrap = 0x1000;
const flag_line_limit = 0x2000;
const flag_no_clip = 0x4000;

fn fmtOf(p: P) ?*Format {
    return core.of(Format, p);
}

pub fn GdipCreateStringFormat(flags: i32, lang: u16, out: PP) callconv(cc) Status {
    return core.give(out, core.new(Format, .{ .flags = flags, .lang = lang }) catch return T.OutOfMemory);
}

pub fn GdipStringFormatGetGenericDefault(out: PP) callconv(cc) Status {
    return GdipCreateStringFormat(0, 0, out);
}

// Typographic: no clipping, whole lines, no fit padding, no trimming
pub fn GdipStringFormatGetGenericTypographic(out: PP) callconv(cc) Status {
    const f = core.new(Format, .{ .flags = 0x4 | flag_line_limit | flag_no_clip, .trimming = 0 }) catch return T.OutOfMemory;
    return core.give(out, f);
}

pub fn GdipCloneStringFormat(p: P, out: PP) callconv(cc) Status {
    const f = fmtOf(p) orelse return T.InvalidParameter;
    var c = f.*;
    c.tabs = a.dupe(f32, f.tabs) catch return T.OutOfMemory;
    c.ranges = a.dupe(T.CharacterRange, f.ranges) catch return T.OutOfMemory;
    return core.give(out, core.new(Format, c) catch return T.OutOfMemory);
}

pub fn GdipDeleteStringFormat(p: P) callconv(cc) Status {
    const f = fmtOf(p) orelse return T.InvalidParameter;
    f.deinit();
    a.destroy(f);
    return T.Ok;
}

fn fsetter(comptime field: []const u8) fn (P, i32) callconv(cc) Status {
    return struct {
        fn f(p: P, v: i32) callconv(cc) Status {
            @field(fmtOf(p) orelse return T.InvalidParameter, field) = v;
            return T.Ok;
        }
    }.f;
}

fn fgetter(comptime field: []const u8) fn (P, ?*i32) callconv(cc) Status {
    return struct {
        fn f(p: P, out: ?*i32) callconv(cc) Status {
            (out orelse return T.InvalidParameter).* = @field(fmtOf(p) orelse return T.InvalidParameter, field);
            return T.Ok;
        }
    }.f;
}

pub const GdipSetStringFormatFlags = fsetter("flags");
pub const GdipGetStringFormatFlags = fgetter("flags");
pub const GdipSetStringFormatAlign = fsetter("align_");
pub const GdipGetStringFormatAlign = fgetter("align_");
pub const GdipSetStringFormatLineAlign = fsetter("line_align");
pub const GdipGetStringFormatLineAlign = fgetter("line_align");
pub const GdipSetStringFormatTrimming = fsetter("trimming");
pub const GdipGetStringFormatTrimming = fgetter("trimming");
pub const GdipSetStringFormatHotkeyPrefix = fsetter("hotkey");
pub const GdipGetStringFormatHotkeyPrefix = fgetter("hotkey");

pub fn GdipSetStringFormatDigitSubstitution(p: P, lang: u16, m: i32) callconv(cc) Status {
    const f = fmtOf(p) orelse return T.InvalidParameter;
    f.lang = lang;
    f.subst = m;
    return T.Ok;
}

pub fn GdipGetStringFormatDigitSubstitution(p: T.CP, lang: ?*u16, m: ?*i32) callconv(cc) Status {
    const f = core.ofConst(Format, p) orelse return T.InvalidParameter;
    if (lang) |l| l.* = f.lang;
    if (m) |x| x.* = f.subst;
    return T.Ok;
}

pub fn GdipSetStringFormatTabStops(p: P, first: f32, n: i32, tabs: ?[*]const f32) callconv(cc) Status {
    const f = fmtOf(p) orelse return T.InvalidParameter;
    if (n < 0) return T.InvalidParameter;
    const ts = a.dupe(f32, if (n == 0) &.{} else (tabs orelse return T.InvalidParameter)[0..@intCast(n)]) catch return T.OutOfMemory;
    a.free(f.tabs);
    f.tabs = ts;
    f.tab_first = first;
    return T.Ok;
}

pub fn GdipGetStringFormatTabStopCount(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intCast((fmtOf(p) orelse return T.InvalidParameter).tabs.len);
    return T.Ok;
}

pub fn GdipGetStringFormatTabStops(p: P, n: i32, first: ?*f32, tabs: ?[*]f32) callconv(cc) Status {
    const f = fmtOf(p) orelse return T.InvalidParameter;
    (first orelse return T.InvalidParameter).* = f.tab_first;
    const k = @min(@as(usize, @intCast(@max(n, 0))), f.tabs.len);
    if (k > 0) @memcpy((tabs orelse return T.InvalidParameter)[0..k], f.tabs[0..k]);
    return T.Ok;
}

pub fn GdipSetStringFormatMeasurableCharacterRanges(p: P, n: i32, r: ?[*]const T.CharacterRange) callconv(cc) Status {
    const f = fmtOf(p) orelse return T.InvalidParameter;
    if (n < 0 or n > 32) return T.ValueOverflow;
    const rs = a.dupe(T.CharacterRange, if (n == 0) &.{} else (r orelse return T.InvalidParameter)[0..@intCast(n)]) catch return T.OutOfMemory;
    a.free(f.ranges);
    f.ranges = rs;
    return T.Ok;
}

pub fn GdipGetStringFormatMeasurableCharacterRangeCount(p: P, out: ?*i32) callconv(cc) Status {
    (out orelse return T.InvalidParameter).* = @intCast((fmtOf(p) orelse return T.InvalidParameter).ranges.len);
    return T.Ok;
}

// LAYOUT: lines of the text (UTF-8, prefixes handled, tabs as four
// spaces), wrapped at words to the width; px: the font's pixel size

const Line = struct { start: usize, end: usize, width: i32 };

const Layout = struct {
    text: std.ArrayListUnmanaged(u8) = .empty,
    lines: std.ArrayListUnmanaged(Line) = .empty,
    font: *gdi.Font,
    height: i32, // a line's

    fn deinit(l: *Layout) void {
        l.text.deinit(a);
        l.lines.deinit(a);
    }
};

fn coreFont(f: *const Font, px: f32) !*gdi.Font {
    return theFonts().get(.{ .size = @max(px, 1), .weight = if (f.style & 1 != 0) 700 else 400, .italic = f.style & 2 != 0, .mono = f.fam.mono, .family = f.fam.index }, 96);
}

fn layout(s: []const u16, f: *const Font, px: f32, width: f32, fmt: ?*const Format) !Layout {
    var l: Layout = .{ .font = try coreFont(f, px), .height = 0 };
    errdefer l.deinit();
    const fnt = l.font;
    l.height = @max(fnt.height(), fnt.ascent + fnt.descent);
    // the text as UTF-8, &: per the prefix mode
    const hotkey = if (fmt) |x| x.hotkey else 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '&' and hotkey != 0) {
            if (i + 1 < s.len and s[i + 1] == '&') {
                try l.text.append(a, '&');
                i += 1;
            }
            continue;
        }
        if (c == '\t') {
            try l.text.appendSlice(a, "    ");
            continue;
        }
        var cp: u21 = c;
        if (c >= 0xD800 and c < 0xDC00 and i + 1 < s.len) {
            cp = 0x10000 + ((@as(u21, c) - 0xD800) << 10) + (s[i + 1] - 0xDC00);
            i += 1;
        }
        var buf: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &buf) catch 1;
        try l.text.appendSlice(a, buf[0..n]);
    }
    const wrap = width > 0 and (fmt == null or fmt.?.flags & flag_no_wrap == 0);
    const t = l.text.items;
    var start: usize = 0;
    while (start <= t.len) {
        const nl = std.mem.indexOfScalarPos(u8, t, start, '\n') orelse t.len;
        var seg_start = start;
        var seg_end = if (nl > start and t[nl - 1] == '\r') nl - 1 else nl;
        // wrapping at spaces, else inside a word:
        while (true) {
            const w = fnt.measure(t[seg_start..seg_end]);
            if (!wrap or @as(f32, @floatFromInt(w)) <= width or seg_end - seg_start <= 1) {
                try l.lines.append(a, .{ .start = seg_start, .end = seg_end, .width = w });
                break;
            }
            var cut = seg_end;
            while (cut > seg_start and @as(f32, @floatFromInt(fnt.measure(t[seg_start..cut]))) > width) {
                cut -= 1;
                while (cut > seg_start and t[cut] & 0xC0 == 0x80) cut -= 1;
            }
            var space = cut;
            while (space > seg_start and t[space] != ' ') space -= 1;
            if (space > seg_start) cut = space;
            if (cut == seg_start) cut = seg_start + 1;
            try l.lines.append(a, .{ .start = seg_start, .end = cut, .width = fnt.measure(t[seg_start..cut]) });
            seg_start = cut;
            while (seg_start < seg_end and t[seg_start] == ' ') seg_start += 1;
            if (seg_start >= seg_end) break;
            _ = &seg_end;
        }
        if (nl >= t.len) break;
        start = nl + 1;
    }
    return l;
}

// A line cut to width, an ellipsis after it (trimming 3-5)
fn trimmed(fnt: *gdi.Font, text: []const u8, width: f32, buf: []u8) []const u8 {
    if (@as(f32, @floatFromInt(fnt.measure(text))) <= width) return text;
    var cut = text.len;
    while (cut > 0) {
        cut -= 1;
        while (cut > 0 and text[cut] & 0xC0 == 0x80) cut -= 1;
        const n = @min(cut, buf.len - 3);
        @memcpy(buf[0..n], text[0..n]);
        @memcpy(buf[n .. n + 3], "\u{2026}");
        if (@as(f32, @floatFromInt(fnt.measure(buf[0 .. n + 3]))) <= width) return buf[0 .. n + 3];
    }
    return "";
}

fn rectOrZero(r: ?*const T.RectF) T.RectF {
    return if (r) |q| q.* else .{ .X = 0, .Y = 0, .Width = 0, .Height = 0 };
}

fn textOf(s: ?[*]const u16, n: i32) ?[]const u16 {
    const p = s orelse return null;
    if (n < 0) return std.mem.span(@as([*:0]const u16, @ptrCast(p)));
    return p[0..@intCast(n)];
}

// The font's size in device pixels (the world's scale with it)
fn devicePx(gr: *const graphics.Graphics, f: *const Font) f32 {
    return emPixels(f, gr.dpi) * gr.toDevice(false).scale();
}

// DRAWING: each line drawn white on black by the core font, its
// brightness the coverage of the brush

const Painter = struct {
    target: paint.Target,
    sampler: paint.Sampler,
    copy: bool,
    clip: []const gdi.Rect,
};

fn drawLine(p: *const Painter, fnt: *gdi.Font, text: []const u8, x: i32, top: i32, underline: bool, strike: bool) void {
    const w = fnt.measure(text) + 2;
    const h = @max(fnt.height(), fnt.ascent + fnt.descent) + 2;
    if (w <= 0 or h <= 0) return;
    var surf = gdi.Surface.alloc(a, w, h) catch return;
    defer surf.free(a);
    @memset(surf.pixels[0..@intCast(w * h)], 0);
    var all = gdi.Region.init(a);
    defer all.deinit();
    all.set(.{ .left = 0, .top = 0, .right = w, .bottom = h }) catch return;
    var canvas = gdi.Canvas.init(&surf, &all);
    fnt.draw(&canvas, 1, 1 + fnt.ascent, text, 0xFFFFFF);
    // underline and strikeout as bars:
    const bar = @max(1, @divTrunc(fnt.ascent + fnt.descent, 14));
    if (underline) bars(&surf, 1 + fnt.ascent + @divTrunc(fnt.descent, 2), bar);
    if (strike) bars(&surf, 1 + @divTrunc(fnt.ascent * 2, 3), bar);
    for (p.clip) |c| {
        var yy: i32 = 0;
        while (yy < h) : (yy += 1) {
            const dy = top - 1 + yy;
            if (dy < c.top or dy >= c.bottom or dy < 0 or dy >= p.target.height) continue;
            const row = paint.rowOf(&p.target, dy);
            var xx: i32 = 0;
            while (xx < w) : (xx += 1) {
                const dx = x - 1 + xx;
                if (dx < c.left or dx >= c.right or dx < 0 or dx >= p.target.width) continue;
                const cov = surf.pixels[@intCast(yy * w + xx)] & 0xFF;
                if (cov == 0) continue;
                const src = p.sampler.color(dx, dy);
                const ux: usize = @intCast(dx);
                const k = (cov * 256) / 255;
                paint.writeRow(row, p.target.format, ux, paint.compose(paint.readRow(row, p.target.format, ux), src, k, p.copy));
            }
        }
    }
}

fn bars(s: *gdi.Surface, y: i32, n: i32) void {
    var r = y;
    while (r < y + n and r < s.height) : (r += 1) {
        if (r < 0) continue;
        @memset(s.pixels[@intCast(r * s.width)..@intCast((r + 1) * s.width)], 0xFFFFFF);
    }
}

pub fn GdipDrawString(g: P, s: ?[*]const u16, n: i32, f: P, r: ?*const T.RectF, fp: P, b: P) callconv(cc) Status {
    const gr = graphics.of(g) orelse return T.InvalidParameter;
    const font = core.of(Font, f) orelse return T.InvalidParameter;
    const br = core.of(paint.Brush, b) orelse return T.InvalidParameter;
    const text = textOf(s, n) orelse return T.InvalidParameter;
    const fmt = fmtOf(fp);
    const rect = rectOrZero(r);
    const m = gr.toDevice(false);
    const px = devicePx(gr, font);
    const p0 = m.apply(.{ .X = rect.X, .Y = rect.Y });
    const scale = m.scale();
    const dw = rect.Width * scale;
    const dh = rect.Height * scale;
    var l = layout(text, font, px, dw, fmt) catch return T.OutOfMemory;
    defer l.deinit();
    // the target, its clip, and the layout box unless NoClip:
    var target_s: zdos.win32.DcSetup = undefined;
    var t: paint.Target = undefined;
    var clips: std.ArrayListUnmanaged(gdi.Rect) = .empty;
    defer clips.deinit(a);
    var ox: i32 = 0;
    var oy: i32 = 0;
    if (gr.img) |img| {
        t = img.target() orelse return T.InvalidParameter;
        clips.append(a, .{ .left = 0, .top = 0, .right = img.width, .bottom = img.height }) catch return T.OutOfMemory;
    } else {
        const gd = core.G() orelse return T.GenericError;
        if (gd.zdos_gdi_dc_target(gr.hdc, &target_s) == 0) return T.GenericError;
        t = .{ .base = @ptrFromInt(target_s.pixels), .stride = @as(isize, target_s.stride) * 4, .width = target_s.width, .height = target_s.height, .format = paint.format_dc };
        ox = target_s.ox;
        oy = target_s.oy;
        clips.appendSlice(a, @as([*]const gdi.Rect, @ptrCast(target_s.clip))[0..target_s.clip_count]) catch return T.OutOfMemory;
    }
    const X: i32 = @as(i32, @intFromFloat(@round(p0.X))) + ox;
    const Y: i32 = @as(i32, @intFromFloat(@round(p0.Y))) + oy;
    var box: gdi.Rect = .{ .left = X, .top = Y, .right = X + @as(i32, @intFromFloat(@ceil(dw))), .bottom = Y + @as(i32, @intFromFloat(@ceil(dh))) };
    const no_clip = (fmt != null and fmt.?.flags & flag_no_clip != 0) or dw <= 0 or dh <= 0;
    if (no_clip) box = region.everything;
    var final: std.ArrayListUnmanaged(gdi.Rect) = .empty;
    defer final.deinit(a);
    for (clips.items) |c| {
        if (gr.st.clip) |*gc| {
            for (gc.items()) |q| {
                const x = q.offset(ox, oy).intersect(c).intersect(box);
                if (!x.isEmpty()) final.append(a, x) catch return T.OutOfMemory;
            }
        } else {
            const x = c.intersect(box);
            if (!x.isEmpty()) final.append(a, x) catch return T.OutOfMemory;
        }
    }
    const dev = gr.toDevice(false).then(geom.Matrix.translation(@floatFromInt(ox), @floatFromInt(oy)));
    const painter: Painter = .{ .target = t, .sampler = paint.Sampler.init(br, dev), .copy = gr.st.compositing == 1, .clip = final.items };
    // lines that fit (LineLimit: whole ones only):
    const lh = l.height;
    var count = l.lines.items.len;
    if (dh > 0) {
        const fit: usize = @intFromFloat(@floor(dh / @as(f32, @floatFromInt(lh))));
        const limit = fmt != null and fmt.?.flags & flag_line_limit != 0;
        if (limit) count = @min(count, @max(fit, 1)) else count = @min(count, fit + 1);
    }
    const total: i32 = @intCast(count * @as(usize, @intCast(lh)));
    const line_align = if (fmt) |x| x.line_align else 0;
    const top: i32 = Y + if (dh > 0) switch (line_align) {
        1 => @divTrunc(@as(i32, @intFromFloat(dh)) - total, 2),
        2 => @as(i32, @intFromFloat(dh)) - total,
        else => 0,
    } else 0;
    const trimming = if (fmt) |x| x.trimming else 1;
    var tb: [1024]u8 = undefined;
    for (l.lines.items[0..count], 0..) |ln, i| {
        var piece: []const u8 = l.text.items[ln.start..ln.end];
        var w = ln.width;
        // the last line that shows, cut with an ellipsis:
        const last = i + 1 == count and count < l.lines.items.len;
        if (dw > 0 and (trimming >= 3 and trimming <= 5) and (@as(f32, @floatFromInt(w)) > dw or last)) {
            piece = trimmed(l.font, if (last) l.text.items[ln.start..l.text.items.len] else piece, dw, &tb);
            w = l.font.measure(piece);
        }
        const al = if (fmt) |x| x.align_ else 0;
        const x: i32 = X + if (dw > 0) switch (al) {
            1 => @divTrunc(@as(i32, @intFromFloat(dw)) - w, 2),
            2 => @as(i32, @intFromFloat(dw)) - w,
            else => 0,
        } else 0;
        drawLine(&painter, l.font, piece, x, top + @as(i32, @intCast(i)) * lh, font.style & 4 != 0, font.style & 8 != 0);
    }
    return T.Ok;
}

// The laid out text's bounds (world units), what fitted
pub fn GdipMeasureString(g: P, s: ?[*]const u16, n: i32, f: P, r: ?*const T.RectF, fp: P, out: ?*T.RectF, fitted: ?*i32, lines: ?*i32) callconv(cc) Status {
    const gr = graphics.of(g) orelse return T.InvalidParameter;
    const font = core.of(Font, f) orelse return T.InvalidParameter;
    const text = textOf(s, n) orelse return T.InvalidParameter;
    const fmt = fmtOf(fp);
    const rect = rectOrZero(r);
    const scale = gr.toDevice(false).scale();
    const dw = rect.Width * scale;
    const dh = rect.Height * scale;
    var l = layout(text, font, devicePx(gr, font), dw, fmt) catch return T.OutOfMemory;
    defer l.deinit();
    var count = l.lines.items.len;
    if (dh > 0) {
        const fit: usize = @intFromFloat(@floor(dh / @as(f32, @floatFromInt(l.height))));
        count = @min(count, @max(fit, 1));
    }
    var wmax: i32 = 0;
    for (l.lines.items[0..count]) |ln| wmax = @max(wmax, ln.width);
    const k = if (scale == 0) 1 else scale;
    // GDI+'s padding: a sixth of the em at each side, as it measures
    const pad = devicePx(gr, font) / 6;
    if (out) |o| o.* = .{ .X = rect.X, .Y = rect.Y, .Width = (@as(f32, @floatFromInt(wmax)) + 2 * pad) / k, .Height = @as(f32, @floatFromInt(count * @as(usize, @intCast(l.height)))) / k };
    if (fitted) |p| {
        var cps: i32 = 0;
        if (count > 0) {
            const end = l.lines.items[count - 1].end;
            cps = @intCast(std.unicode.utf8CountCodepoints(l.text.items[0..end]) catch end);
        }
        p.* = @min(cps, @as(i32, @intCast(text.len)));
    }
    if (lines) |p| p.* = @intCast(count);
    return T.Ok;
}

// The format's ranges as regions: each range's part of its line
pub fn GdipMeasureCharacterRanges(g: P, s: ?[*]const u16, n: i32, f: P, r: ?*const T.RectF, fp: P, count: i32, out: ?[*]P) callconv(cc) Status {
    const gr = graphics.of(g) orelse return T.InvalidParameter;
    const font = core.of(Font, f) orelse return T.InvalidParameter;
    const fmt = fmtOf(fp) orelse return T.InvalidParameter;
    const text = textOf(s, n) orelse return T.InvalidParameter;
    const o = out orelse return T.InvalidParameter;
    if (count < fmt.ranges.len) return T.InvalidParameter;
    const rect = rectOrZero(r);
    const scale = gr.toDevice(false).scale();
    const k = if (scale == 0) 1 else scale;
    var l = layout(text, font, devicePx(gr, font), rect.Width * scale, fmt) catch return T.OutOfMemory;
    defer l.deinit();
    for (fmt.ranges, 0..) |rg, i| {
        const reg = core.of(region.Region, o[i]) orelse return T.InvalidParameter;
        // the range's bytes in the UTF-8 text:
        const b0 = byteAt(l.text.items, @intCast(@max(rg.First, 0)));
        const b1 = byteAt(l.text.items, @intCast(@max(rg.First + rg.Length, 0)));
        reg.set(.empty) catch return T.OutOfMemory;
        for (l.lines.items, 0..) |ln, li| {
            const s0 = @max(b0, ln.start);
            const s1 = @min(b1, ln.end);
            if (s1 <= s0) continue;
            const x0 = l.font.measure(l.text.items[ln.start..s0]);
            const x1 = l.font.measure(l.text.items[ln.start..s1]);
            const q: T.RectF = .{
                .X = rect.X + @as(f32, @floatFromInt(x0)) / k,
                .Y = rect.Y + @as(f32, @floatFromInt(li * @as(usize, @intCast(l.height)))) / k,
                .Width = @as(f32, @floatFromInt(x1 - x0)) / k,
                .Height = @as(f32, @floatFromInt(l.height)) / k,
            };
            reg.combine(region.union_, .{ .rect = q }) catch return T.OutOfMemory;
        }
    }
    return T.Ok;
}

fn byteAt(t: []const u8, cp: usize) usize {
    var i: usize = 0;
    var c: usize = 0;
    while (i < t.len and c < cp) : (c += 1) i += std.unicode.utf8ByteSequenceLength(t[i]) catch 1;
    return @min(i, t.len);
}

// Driver strings: characters (DriverStringOptionsCmapLookup) each at
// its point, the baseline there; glyph indices drawn as the text
pub fn GdipDrawDriverString(g: P, s: ?[*]const u16, n: i32, f: P, b: P, pts: ?[*]const T.PointF, _: i32, _: P) callconv(cc) Status {
    const text = textOf(s, n) orelse return T.InvalidParameter;
    const p = pts orelse return T.InvalidParameter;
    const font = core.of(Font, f) orelse return T.InvalidParameter;
    const gr = graphics.of(g) orelse return T.InvalidParameter;
    const asc = blk: {
        const cf = coreFont(font, devicePx(gr, font)) catch break :blk @as(f32, 0);
        break :blk @as(f32, @floatFromInt(cf.ascent)) / @max(gr.toDevice(false).scale(), 0.0001);
    };
    for (text, 0..) |_, i| {
        const r: T.RectF = .{ .X = p[i].X, .Y = p[i].Y - asc, .Width = 0, .Height = 0 };
        const st = GdipDrawString(g, text.ptr + i, 1, f, &r, null, b);
        if (st != T.Ok) return st;
    }
    return T.Ok;
}

pub fn GdipMeasureDriverString(g: P, s: ?[*]const u16, n: i32, f: P, pts: ?[*]const T.PointF, _: i32, _: P, out: ?*T.RectF) callconv(cc) Status {
    const text = textOf(s, n) orelse return T.InvalidParameter;
    const p = pts orelse return T.InvalidParameter;
    var size: T.RectF = undefined;
    const st = GdipMeasureString(g, text.ptr, @intCast(text.len), f, null, null, &size, null, null);
    if (st != T.Ok) return st;
    (out orelse return T.InvalidParameter).* = .{ .X = if (text.len > 0) p[0].X else 0, .Y = (if (text.len > 0) p[0].Y else 0) - size.Height * 0.8, .Width = size.Width, .Height = size.Height };
    return T.Ok;
}
