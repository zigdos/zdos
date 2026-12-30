// GDI.ZDL: gdi32 on apps/zdos/gdi, one copy per program. user32's
// FillRect, FrameRect, DrawText and GetSysColor are drawn here,
// under zdos_gdi_* names; USER.ZDL exports them.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const gdi = zdos.gdi;
const w = zdos.win32;
const Api = zdos.gdi_api.Api;

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("gdi/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 2, 4, 0 };
pub const zdos_optimize = .fast;

pub const cc = w.cc;
const HDC = w.HDC;
const HGDIOBJ = w.HGDIOBJ;
const BOOL = w.BOOL;
const COLORREF = w.COLORREF;
const Rect = gdi.Rect;
pub const a = zdos.allocator;

const regions = @import("gdi/regions.zig");
const state = @import("gdi/state.zig");
const texts = @import("gdi/text.zig");
const shapes = @import("gdi/shapes.zig");
const pixels = @import("gdi/pixels.zig");
const printing = @import("gdi/printing.zig");
const palettes = @import("gdi/palettes.zig");
const paths = @import("gdi/paths.zig");
const more = @import("gdi/more.zig");
const uniscribe = @import("gdi/uniscribe.zig");

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(20000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| {
        const M = for (.{ @This(), regions, state, texts, shapes, pixels, printing, palettes, paths, more, uniscribe }) |m| {
            if (@hasDecl(m, f.name)) break m;
        } else @compileError("no " ++ f.name);
        @field(t, f.name) = &@field(M, f.name);
    }
    break :blk t;
};

// OBJECTS: brushes, pens, fonts, DCs. A handle is its kind, a
// generation and its index (from 1); a stale one is refused.

pub const Kind = enum(u8) { free, brush, pen, font, dc, bitmap, region, palette };

const Font = struct {
    height: i32, // lfHeight: < 0 the em in pixels, > 0 the cell, 0 the default
    weight: u16,
    italic: bool,
    mono: bool,
    // an installed family (Fonts.installedFamily), 0: the UI's or mono's:
    family: u8 = 0,
    face: [32]u8 = @splat(0), // the name asked for (GetObject, GetTextFace)
    face_len: u8 = 0,

    pub fn name(f: *const Font) []const u8 {
        if (f.face_len > 0) return f.face[0..f.face_len];
        return if (f.mono) "Consolas" else "Segoe UI";
    }
};

pub const Obj = struct {
    kind: Kind = .free,
    gen: u8 = 0,
    stock: bool = false,
    color: u32 = 0, // brush, pen: 0x00RRGGBB
    none: bool = false, // NULL_BRUSH, NULL_PEN
    sys: ?u8 = null, // a brush of a system color, followed
    dc_color: bool = false, // DC_BRUSH, DC_PEN
    width: i32 = 1, // pen
    font: Font = .{ .height = 0, .weight = 400, .italic = false, .mono = false },
    dc: ?*Dc = null,
    bmp: ?*Bitmap = null,
    rgn: ?*gdi.Region = null, // a region's rectangles (device units)
    hatch: i32 = -1, // a hatched brush's HS_ style
    pal: ?[]palettes.Entry = null, // a palette's entries
};

pub var objects: std.ArrayListUnmanaged(Obj) = .empty;
var theme: *const gdi.Theme = &gdi.dark;
var fonts: gdi.Fonts = undefined;
var fonts_ready = false;

fn handleOf(i: usize) HGDIOBJ {
    const o = objects.items[i];
    return @as(usize, @intFromEnum(o.kind)) << 24 | @as(usize, o.gen) << 16 | (i + 1);
}

pub fn get(h: HGDIOBJ, kind: Kind) ?*Obj {
    setup();
    const i = (h & 0xFFFF);
    if (i == 0 or i > objects.items.len) return null;
    const o = &objects.items[i - 1];
    if (o.kind != kind or handleOf(i - 1) != h) return null;
    return o;
}

pub fn kindOf(h: HGDIOBJ) Kind {
    const i = h & 0xFFFF;
    if (i == 0 or i > objects.items.len) return .free;
    const k = objects.items[i - 1].kind;
    return if (handleOf(i - 1) == h) k else .free;
}

pub fn new(o: Obj) HGDIOBJ {
    setup();
    for (objects.items, 0..) |*x, i| {
        if (x.kind != .free) continue;
        const gen = x.gen +% 1;
        x.* = o;
        x.gen = gen;
        return handleOf(i);
    }
    if (objects.items.len >= 0xFFFF) return 0;
    objects.append(a, o) catch return 0;
    return handleOf(objects.items.len - 1);
}

// Handles 1-20: the stock objects; 21-51: the system colors' brushes
fn setup() void {
    if (objects.items.len > 0) return;
    const stock = [w.stock_objects]Obj{
        .{ .kind = .brush, .color = 0xFFFFFF },
        .{ .kind = .brush, .color = 0xC0C0C0 },
        .{ .kind = .brush, .color = 0x808080 },
        .{ .kind = .brush, .color = 0x404040 },
        .{ .kind = .brush, .color = 0x000000 },
        .{ .kind = .brush, .none = true },
        .{ .kind = .pen, .color = 0xFFFFFF },
        .{ .kind = .pen, .color = 0x000000 },
        .{ .kind = .pen, .none = true },
        .{ .kind = .free },
        .{ .kind = .font, .font = .{ .height = 0, .weight = 400, .italic = false, .mono = true } },
        .{ .kind = .font, .font = .{ .height = 0, .weight = 400, .italic = false, .mono = true } },
        .{ .kind = .font, .font = .{ .height = 0, .weight = 0, .italic = false, .mono = false } },
        .{ .kind = .font, .font = .{ .height = 0, .weight = 0, .italic = false, .mono = false } },
        .{ .kind = .font, .font = .{ .height = 0, .weight = 0, .italic = false, .mono = false } },
        .{ .kind = .palette, .pal = palettes.defaultEntries() },
        .{ .kind = .font, .font = .{ .height = 0, .weight = 400, .italic = false, .mono = true } },
        .{ .kind = .font, .font = .{ .height = 0, .weight = 0, .italic = false, .mono = false } },
        .{ .kind = .brush, .dc_color = true },
        .{ .kind = .pen, .dc_color = true },
    };
    objects.ensureTotalCapacity(a, 64) catch return;
    for (stock) |o| {
        var s = o;
        s.stock = true;
        objects.appendAssumeCapacity(s);
    }
    for (0..w.colors) |i| objects.appendAssumeCapacity(.{ .kind = .brush, .stock = true, .sys = @intCast(i) });
}

pub fn stockHandle(i: usize) HGDIOBJ {
    setup();
    return handleOf(i);
}

// A brush's color; null: draws nothing. Brushes of COLOR_x + 1
// (hbrBackground) are system colors too.
pub fn brushColor(dc: *const Dc, h: HGDIOBJ) ?u32 {
    if (h >= 1 and h <= w.colors) return themeColor(dc.look orelse theme, @intCast(h - 1));
    const o = get(h, .brush) orelse return null;
    if (o.none) return null;
    if (o.sys) |i| return themeColor(dc.look orelse theme, i);
    if (o.dc_color) return dc.dc_brush;
    return o.color;
}

// GetSysColor's: the theme's roles, as USER's controls have them
fn sysColor(i: usize) u32 {
    return themeColor(theme, i);
}

// SetSysColors' (USER.ZDL's): the program's own system colours over
// the theme's, 0x00RRGGBB
var set_colors: [w.colors]?u32 = @splat(null);

fn zdos_gdi_set_sys_colors(n: i32, which: [*]const i32, rgb: [*]const COLORREF) callconv(cc) BOOL {
    for (0..@intCast(@max(n, 0))) |k| {
        const i = which[k];
        if (i < 0 or i >= w.colors) continue;
        set_colors[@intCast(i)] = w.rgb(rgb[k]);
    }
    return 1;
}

// A system colour in theme t (a window's own look's, its DC's)
fn themeColor(t: *const gdi.Theme, i: usize) u32 {
    if (i < set_colors.len) if (set_colors[i]) |c| return c;
    return switch (i) {
        w.COLOR_SCROLLBAR => t.face,
        // as Windows': the dialogs' colour (what programs paint their
        // dialogs' parts with), not ZDOS's buttons' face:
        w.COLOR_BTNFACE, w.COLOR_BACKGROUND, w.COLOR_APPWORKSPACE, 25 => t.background,
        // fields' and lists' (white in the light look, as Windows'):
        w.COLOR_WINDOW => t.field,
        w.COLOR_ACTIVECAPTION, w.COLOR_GRADIENTACTIVECAPTION => t.title_active,
        w.COLOR_INACTIVECAPTION, w.COLOR_GRADIENTINACTIVECAPTION => t.title_inactive,
        w.COLOR_MENU => t.field,
        w.COLOR_WINDOWFRAME, w.COLOR_ACTIVEBORDER, w.COLOR_BTNSHADOW => t.border,
        w.COLOR_INACTIVEBORDER => t.border_inactive,
        w.COLOR_HIGHLIGHT, w.COLOR_MENUHILIGHT => t.selection,
        w.COLOR_HIGHLIGHTTEXT => t.selection_text,
        w.COLOR_GRAYTEXT, w.COLOR_INACTIVECAPTIONTEXT => t.text_dim,
        w.COLOR_BTNHIGHLIGHT, w.COLOR_3DLIGHT => t.face_hover,
        w.COLOR_3DDKSHADOW => t.face_pressed,
        w.COLOR_INFOBK, w.COLOR_MENUBAR => t.panel,
        w.COLOR_HOTLIGHT => t.focus,
        else => t.text,
    };
}

// DEVICE CONTEXTS

pub const Dc = struct {
    surface: gdi.Surface,
    ox: i32,
    oy: i32,
    dpi: u32,
    clip: gdi.Region,
    brush: HGDIOBJ,
    pen: HGDIOBJ,
    font: HGDIOBJ,
    text: u32,
    bk: u32,
    look: ?*const gdi.Theme = null, // the window's, if not the system's
    bk_mode: i32 = w.OPAQUE,
    x: i32 = 0, // the current position (MoveToEx)
    y: i32 = 0,
    dc_brush: u32 = 0xFFFFFF,
    dc_pen: u32 = 0x000000,
    memory: bool = false, // CreateCompatibleDC's: draws on its bitmap
    bitmap: HGDIOBJ = 0, // the bitmap selected into it
    stretch: i32 = 1, // SetStretchBltMode's (BLACKONWHITE)
    // the window's (or bitmap's) own origin and clip; the viewport's
    // and the window's origins move ox, oy from there (state.zig):
    base_ox: i32 = 0,
    base_oy: i32 = 0,
    base_clip: ?gdi.Region = null,
    vp_x: i32 = 0,
    vp_y: i32 = 0,
    wo_x: i32 = 0,
    wo_y: i32 = 0,
    rop2: i32 = 13, // R2_COPYPEN
    text_align: u32 = 0, // TA_LEFT | TA_TOP
    palette: HGDIOBJ = 0, // SelectPalette's; 0: DEFAULT_PALETTE
    char_extra: i32 = 0,
    map_mode: i32 = 1, // MM_TEXT, the only one
    saved: std.ArrayListUnmanaged(state.Saved) = .empty, // SaveDC's
    path: paths.Path = .{}, // BeginPath's
    brush_org: [2]i32 = .{ 0, 0 }, // SetBrushOrgEx's: hatches don't move
    layout: u32 = 0, // SetLayout's: LAYOUT_RTL kept, not mirrored
    bounds: Rect = .{}, // SetBoundsRect's, device units
    bounds_on: bool = false, // DCB_ENABLE: drawing isn't added
    justify: i32 = 0, // SetTextJustification's extra
    justify_breaks: i32 = 0,
    drawn: bool = false, // something may have been drawn

    // ox, oy again from the base and the origins
    pub fn place(dc: *Dc) void {
        dc.ox = dc.base_ox + dc.vp_x - dc.wo_x;
        dc.oy = dc.base_oy + dc.vp_y - dc.wo_y;
    }

    // As made: its clip kept to come back to (SelectClipRgn(NULL))
    pub fn keepBase(dc: *Dc) void {
        dc.base_ox = dc.ox;
        dc.base_oy = dc.oy;
        if (dc.base_clip) |*b| b.deinit();
        dc.base_clip = gdi.Region.init(a);
        dc.base_clip.?.copyFrom(&dc.clip) catch {};
    }

    pub fn free(dc: *Dc) void {
        dc.clip.deinit();
        if (dc.base_clip) |*b| b.deinit();
        for (dc.saved.items) |*sv| sv.clip.deinit();
        dc.saved.deinit(a);
        dc.path.deinit();
    }

    pub fn canvas(dc: *Dc) gdi.Canvas {
        dc.drawn = true;
        return gdi.Canvas.init(&dc.surface, &dc.clip);
    }

    pub fn rect(dc: *const Dc, r: Rect) Rect {
        return r.offset(dc.ox, dc.oy);
    }

    fn scale(dc: *const Dc) gdi.Scale {
        return .{ .dpi = dc.dpi };
    }
};

pub fn dcOf(h: HDC) ?*Dc {
    const o = get(h, .dc) orelse return null;
    return o.dc;
}

// Windows' defaults are black on white, COLOR_WINDOWTEXT on
// COLOR_WINDOW in its classic theme: here the theme's
fn zdos_gdi_begin(s: *const w.DcSetup) callconv(cc) HDC {
    const dc = a.create(Dc) catch return 0;
    dc.* = .{
        .surface = .{ .pixels = @ptrFromInt(s.pixels), .width = s.width, .height = s.height, .stride = s.stride },
        .ox = s.ox,
        .oy = s.oy,
        .dpi = s.dpi,
        .clip = gdi.Region.init(a),
        .brush = stockHandle(w.WHITE_BRUSH),
        .pen = stockHandle(w.BLACK_PEN),
        .font = stockHandle(w.SYSTEM_FONT),
        .text = theme.text,
        .bk = theme.background,
        .look = switch (s.look) {
            1 => &gdi.dark,
            2 => &gdi.light,
            else => null,
        },
    };
    if (dc.look) |t| {
        dc.text = t.text;
        dc.bk = t.background;
    }
    for (s.clip[0..s.clip_count]) |r| dc.clip.add(r.intersect(dc.surface.bounds())) catch {};
    dc.keepBase();
    const h = new(.{ .kind = .dc, .dc = dc });
    if (h == 0) {
        dc.free();
        a.destroy(dc);
    }
    return h;
}

fn zdos_gdi_end(h: HDC) callconv(cc) void {
    const o = get(h, .dc) orelse return;
    o.dc.?.free();
    a.destroy(o.dc.?);
    o.kind = .free;
}

// USER's, before zdos_gdi_end: was anything drawn?
fn zdos_gdi_drawn(h: HDC) callconv(cc) BOOL {
    const dc = dcOf(h) orelse return 0;
    return @intFromBool(dc.drawn);
}

// The fonts, made at first use
pub fn theFonts() *gdi.Fonts {
    if (!fonts_ready) {
        fonts = gdi.Fonts.init(a);
        fonts_ready = true;
    }
    return &fonts;
}

// A font handle described, for USER.ZDL's controls (WM_SETFONT's)
fn zdos_gdi_font_desc(h: HGDIOBJ, out: *zdos.gdi_api.FontDesc) callconv(cc) BOOL {
    const o = get(h, .font) orelse return 0;
    out.* = .{ .height = o.font.height, .weight = o.font.weight, .italic = @intFromBool(o.font.italic), .mono = @intFromBool(o.font.mono), .family = o.font.family };
    return 1;
}

// The fonts, for USER.ZDL's built-in classes
fn zdos_gdi_fonts() callconv(cc) usize {
    return @intFromPtr(theFonts());
}

fn zdos_gdi_dark(on: BOOL) callconv(cc) void {
    theme = if (on != 0) &gdi.dark else &gdi.light;
}

// The screen, from USER: every DC's HORZRES and VERTRES, as on
// Windows (0 until USER says: the DC's own), and the program's DPI
var screen_size: [2]i32 = .{ 0, 0 };
var screen_dpi: u32 = 96;

fn zdos_gdi_screen(width: i32, height: i32, dpi: u32) callconv(cc) void {
    screen_size = .{ width, height };
    screen_dpi = dpi;
}

// OBJECTS' FUNCTIONS

fn GetStockObject(i: i32) callconv(cc) HGDIOBJ {
    if (i < 0 or i >= w.stock_objects) return 0;
    setup();
    if (objects.items[@intCast(i)].kind == .free) return 0;
    return handleOf(@intCast(i));
}

// user32's, exported by USER.ZDL (its FillRect ... call these):
const zdos_gdi_sys_color = GetSysColor;
const zdos_gdi_sys_color_brush = GetSysColorBrush;
const zdos_gdi_draw_text_w = DrawTextW;
const zdos_gdi_draw_text_a = DrawTextA;
const zdos_gdi_fill_rect = FillRect;
const zdos_gdi_frame_rect = FrameRect;

fn GetSysColor(i: i32) callconv(cc) w.DWORD {
    if (i < 0 or i >= w.colors) return 0;
    return w.colorref(sysColor(@intCast(i)));
}

fn GetSysColorBrush(i: i32) callconv(cc) HGDIOBJ {
    if (i < 0 or i >= w.colors) return 0;
    return stockHandle(w.stock_objects + @as(usize, @intCast(i)));
}

fn CreateSolidBrush(c: COLORREF) callconv(cc) HGDIOBJ {
    return new(.{ .kind = .brush, .color = palettes.rgb(c) });
}

fn CreatePen(style: i32, width: i32, c: COLORREF) callconv(cc) HGDIOBJ {
    return new(.{ .kind = .pen, .color = palettes.rgb(c), .width = @max(width, 1), .none = style == w.PS_NULL });
}

// WINDOWS' FONTS BY THEIR NAMES: the installed one of that name, else
// the one with Windows' metrics (Times New Roman: Tinos ...), else the
// UI's (Segoe UI, Tahoma ...: Inter) or the monospace one (Cousine:
// Consolas, Lucida Console ...)
pub const aliases = [_]struct { ms: []const u8, ours: []const u8 }{
    .{ .ms = "Times New Roman", .ours = "Tinos" },
    .{ .ms = "Times", .ours = "Tinos" },
    .{ .ms = "Arial", .ours = "Arimo" },
    .{ .ms = "Helvetica", .ours = "Arimo" },
    .{ .ms = "Courier New", .ours = "Cousine" },
    .{ .ms = "Courier", .ours = "Cousine" },
    .{ .ms = "Georgia", .ours = "Gelasio" },
};

fn isMono(face: []const u8) bool {
    return std.ascii.indexOfIgnoreCase(face, "courier") != null or std.ascii.indexOfIgnoreCase(face, "fixed") != null or
        std.ascii.indexOfIgnoreCase(face, "consol") != null or std.ascii.indexOfIgnoreCase(face, "terminal") != null or
        std.ascii.indexOfIgnoreCase(face, "mono") != null or std.ascii.indexOfIgnoreCase(face, "lucida console") != null;
}

fn fontObj(height: i32, weight: i32, italic: u32, face: []const u8) HGDIOBJ {
    var f: Font = .{ .height = height, .weight = @intCast(std.math.clamp(weight, 0, 1000)), .italic = italic != 0, .mono = false };
    const k = @min(face.len, f.face.len);
    @memcpy(f.face[0..k], face[0..k]);
    f.face_len = @intCast(k);
    if (face.len > 0) {
        const fs = theFonts();
        f.family = fs.installedFamily(face);
        if (f.family == 0) for (aliases) |al| {
            if (std.ascii.eqlIgnoreCase(al.ms, face)) {
                f.family = fs.installedFamily(al.ours);
                break;
            }
        };
        if (f.family == 0) f.mono = isMono(face) else f.mono = fs.installedFamilies()[f.family - 1].mono;
    }
    return new(.{ .kind = .font, .font = f });
}

fn CreateFontIndirectW(lf: *const w.LOGFONTW) callconv(cc) HGDIOBJ {
    var buf: [96]u8 = undefined;
    const face = w.fromWide(&lf.lfFaceName, @intCast(std.mem.indexOfScalar(u16, &lf.lfFaceName, 0) orelse 32), &buf);
    return fontObj(lf.lfHeight, lf.lfWeight, lf.lfItalic, face);
}

fn CreateFontIndirectA(lf: *const w.LOGFONTA) callconv(cc) HGDIOBJ {
    const n = std.mem.indexOfScalar(u8, &lf.lfFaceName, 0) orelse 32;
    return fontObj(lf.lfHeight, lf.lfWeight, lf.lfItalic, lf.lfFaceName[0..n]);
}

// ENUMLOGFONTEXDV: its LOGFONT (first) counts, the design vector not
fn CreateFontIndirectExW(e: ?*const w.LOGFONTW) callconv(cc) HGDIOBJ {
    return CreateFontIndirectW(e orelse return 0);
}

fn CreateFontIndirectExA(e: ?*const w.LOGFONTA) callconv(cc) HGDIOBJ {
    return CreateFontIndirectA(e orelse return 0);
}

fn CreateFontW(h: i32, _: i32, _: i32, _: i32, weight: i32, italic: u32, _: u32, _: u32, _: u32, _: u32, _: u32, _: u32, _: u32, face: ?[*:0]const u16) callconv(cc) HGDIOBJ {
    var buf: [96]u8 = undefined;
    const name = if (face) |f| w.fromWide(f, -1, &buf) else "";
    return fontObj(h, weight, italic, name);
}

fn CreateFontA(h: i32, _: i32, _: i32, _: i32, weight: i32, italic: u32, _: u32, _: u32, _: u32, _: u32, _: u32, _: u32, _: u32, face: ?[*:0]const u8) callconv(cc) HGDIOBJ {
    return fontObj(h, weight, italic, if (face) |f| std.mem.span(f) else "");
}

fn DeleteObject(h: HGDIOBJ) callconv(cc) BOOL {
    const k = kindOf(h);
    if (k == .free or k == .dc) return 0;
    const o = &objects.items[(h & 0xFFFF) - 1];
    if (o.stock) return 1;
    if (k == .bitmap) if (o.bmp) |b| freeBitmap(b);
    if (k == .region) if (o.rgn) |g| {
        g.deinit();
        a.destroy(g);
    };
    if (k == .palette) palettes.free(o);
    o.kind = .free;
    return 1;
}

fn SelectObject(hdc: HDC, h: HGDIOBJ) callconv(cc) HGDIOBJ {
    const dc = dcOf(hdc) orelse return 0;
    const slot = switch (kindOf(h)) {
        .brush => &dc.brush,
        .pen => &dc.pen,
        .font => &dc.font,
        .bitmap => return selectBitmap(dc, h),
        else => return 0,
    };
    const old = slot.*;
    slot.* = h;
    return old;
}

fn SetTextColor(hdc: HDC, c: COLORREF) callconv(cc) COLORREF {
    const dc = dcOf(hdc) orelse return w.CLR_INVALID;
    defer dc.text = palettes.rgb(c);
    return w.colorref(dc.text);
}

fn GetTextColor(hdc: HDC) callconv(cc) COLORREF {
    const dc = dcOf(hdc) orelse return w.CLR_INVALID;
    return w.colorref(dc.text);
}

fn SetBkColor(hdc: HDC, c: COLORREF) callconv(cc) COLORREF {
    const dc = dcOf(hdc) orelse return w.CLR_INVALID;
    defer dc.bk = palettes.rgb(c);
    return w.colorref(dc.bk);
}

fn GetBkColor(hdc: HDC) callconv(cc) COLORREF {
    const dc = dcOf(hdc) orelse return w.CLR_INVALID;
    return w.colorref(dc.bk);
}

fn SetBkMode(hdc: HDC, mode: i32) callconv(cc) i32 {
    const dc = dcOf(hdc) orelse return 0;
    defer dc.bk_mode = mode;
    return dc.bk_mode;
}

fn GetBkMode(hdc: HDC) callconv(cc) i32 {
    const dc = dcOf(hdc) orelse return 0;
    return dc.bk_mode;
}

fn SetDCBrushColor(hdc: HDC, c: COLORREF) callconv(cc) COLORREF {
    const dc = dcOf(hdc) orelse return w.CLR_INVALID;
    defer dc.dc_brush = palettes.rgb(c);
    return w.colorref(dc.dc_brush);
}

fn SetDCPenColor(hdc: HDC, c: COLORREF) callconv(cc) COLORREF {
    const dc = dcOf(hdc) orelse return w.CLR_INVALID;
    defer dc.dc_pen = palettes.rgb(c);
    return w.colorref(dc.dc_pen);
}

// TEXT

// The DC's font at its DPI; lfHeight is in device pixels
pub fn fontOf(dc: *Dc) ?*gdi.Font {
    _ = theFonts();
    const f = (get(dc.font, .font) orelse get(stockHandle(w.SYSTEM_FONT), .font).?).font;
    const dpi: f32 = @floatFromInt(dc.dpi);
    const px: f32 = if (f.height < 0)
        @floatFromInt(-f.height)
    else if (f.height > 0)
        @as(f32, @floatFromInt(f.height)) / 1.21
    else
        12 * dpi / 96; // the stock fonts: Windows' message font's
    const weight: u16 = if (f.weight == 0 or f.weight == 400) theme.text_weight else f.weight;
    return fonts.get(.{ .size = px * 96 / dpi, .weight = weight, .italic = f.italic, .mono = f.mono, .family = f.family }, dc.dpi) catch null;
}

fn ansi(p: [*]const u8, len: i32) []const u8 {
    return w.fromAnsi(p, len);
}

// As ExtTextOut (text.zig: the alignment, the extra space)
fn TextOutW(hdc: HDC, x: i32, y: i32, s: [*]const u16, n: i32) callconv(cc) BOOL {
    return texts.draw16(hdc, x, y, 0, null, s[0..@intCast(@max(n, 0))], null);
}

fn TextOutA(hdc: HDC, x: i32, y: i32, s: [*]const u8, n: i32) callconv(cc) BOOL {
    var wide: [1024]u16 = undefined;
    const t = ansi(s, @max(n, 0));
    const k = w.toWide(t, &wide);
    return texts.draw16(hdc, x, y, 0, null, wide[0..k], null);
}

// For text.zig: a font of a face, metrics, deleting
pub fn fontObjOf(height: i32, weight: i32, italic: bool, face: []const u8) HGDIOBJ {
    return fontObj(height, weight, @intFromBool(italic), face);
}

pub fn metricsOf(hdc: HDC, tm: *w.TEXTMETRICW) BOOL {
    return metrics(hdc, w.TEXTMETRICW, tm);
}

pub fn deleteObject(h: HGDIOBJ) BOOL {
    return DeleteObject(h);
}

fn extent(hdc: HDC, s: []const u8, size: *w.SIZE) BOOL {
    const dc = dcOf(hdc) orelse return 0;
    const f = fontOf(dc) orelse return 0;
    size.* = .{ .cx = f.measure(s), .cy = f.height() };
    return 1;
}

fn GetTextExtentPoint32W(hdc: HDC, s: [*]const u16, n: i32, size: *w.SIZE) callconv(cc) BOOL {
    var buf: [1024]u8 = undefined;
    return extent(hdc, w.fromWide(s, @max(n, 0), &buf), size);
}

fn GetTextExtentPoint32A(hdc: HDC, s: [*]const u8, n: i32, size: *w.SIZE) callconv(cc) BOOL {
    return extent(hdc, ansi(s, @max(n, 0)), size);
}

fn GetTextExtentPointA(hdc: HDC, s: [*]const u8, n: i32, size: *w.SIZE) callconv(cc) BOOL {
    return GetTextExtentPoint32A(hdc, s, n, size);
}

fn metrics(hdc: HDC, comptime T: type, tm: *T) BOOL {
    const dc = dcOf(hdc) orelse return 0;
    const f = fontOf(dc) orelse return 0;
    const height = f.height();
    const em: i32 = @intFromFloat(f.spec.size * @as(f32, @floatFromInt(dc.dpi)) / 96 + 0.5);
    tm.* = .{
        .tmHeight = height,
        .tmAscent = f.ascent,
        .tmDescent = height - f.ascent,
        .tmInternalLeading = @max(0, height - em),
        .tmExternalLeading = @max(0, f.line - height),
        .tmAveCharWidth = @divFloor(f.measure("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ") + 26, 52),
        .tmMaxCharWidth = f.measure("W"),
        .tmWeight = f.spec.weight,
        .tmOverhang = 0,
        .tmDigitizedAspectX = @intCast(dc.dpi),
        .tmDigitizedAspectY = @intCast(dc.dpi),
        .tmFirstChar = 0x20,
        .tmLastChar = if (@sizeOf(@TypeOf(tm.tmLastChar)) == 1) 0xFF else 0xFFFC,
        .tmDefaultChar = '?',
        .tmBreakChar = ' ',
        .tmItalic = @intFromBool(f.spec.italic),
        .tmUnderlined = 0,
        .tmStruckOut = 0,
        // bit 0 set: proportional (sic); FF_MODERN or FF_SWISS:
        .tmPitchAndFamily = if (f.spec.mono) 0x30 else 0x21,
        .tmCharSet = 0,
    };
    return 1;
}

pub fn GetTextMetricsW(hdc: HDC, tm: *w.TEXTMETRICW) callconv(cc) BOOL {
    return metrics(hdc, w.TEXTMETRICW, tm);
}

fn GetTextMetricsA(hdc: HDC, tm: *w.TEXTMETRICA) callconv(cc) BOOL {
    return metrics(hdc, w.TEXTMETRICA, tm);
}

// DrawText: lines split at line ends (not with DT_SINGLELINE),
// wrapped at spaces with DT_WORDBREAK; & before a letter dropped
// (&& is &) unless DT_NOPREFIX. The text's height.
fn drawText(hdc: HDC, text: []const u8, r: *w.RECT, flags: u32) i32 {
    const dc = dcOf(hdc) orelse return 0;
    const f = fontOf(dc) orelse return 0;
    var clean: [2048]u8 = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (i < text.len and n < clean.len) : (i += 1) {
        var ch = text[i];
        if (ch == '&' and flags & w.DT_NOPREFIX == 0) {
            if (i + 1 < text.len and text[i + 1] == '&') i += 1 else continue;
            ch = '&';
        }
        if (flags & w.DT_SINGLELINE != 0 and (ch == '\n' or ch == '\r')) ch = ' ';
        // lines end at \r\n, \n or \r alone (as Windows'):
        if (ch == '\r') {
            if (i + 1 < text.len and text[i + 1] == '\n') continue;
            ch = '\n';
        }
        clean[n] = ch;
        n += 1;
    }
    var lines: [128][]const u8 = undefined;
    var count: usize = 0;
    var widest: i32 = 0;
    const room = r.width();
    const wrap = flags & w.DT_WORDBREAK != 0 and flags & w.DT_SINGLELINE == 0;
    var paras = std.mem.splitScalar(u8, clean[0..n], '\n');
    while (paras.next()) |para_| {
        var para = std.mem.trimRight(u8, para_, "\r");
        // words that fit on a line, the rest on the next:
        while (count < lines.len) {
            var line = para;
            if (wrap and f.measure(para) > room) {
                var cut: ?usize = null;
                for (para, 0..) |ch, k| {
                    if (ch == ' ' and f.measure(para[0..k]) <= room) cut = k;
                }
                if (cut) |k| line = para[0..k];
            }
            lines[count] = line;
            count += 1;
            widest = @max(widest, f.measure(line));
            if (line.len == para.len) break;
            para = para[line.len + 1 ..];
        }
        if (flags & w.DT_SINGLELINE != 0) break;
    }
    const lh = f.line;
    const height: i32 = @as(i32, @intCast(count)) * lh;
    if (flags & w.DT_CALCRECT != 0) {
        r.right = r.left + widest;
        r.bottom = r.top + height;
        return height;
    }
    var y = r.top;
    if (flags & w.DT_SINGLELINE != 0) {
        if (flags & w.DT_VCENTER != 0) y = r.top + @divFloor(r.height() - (f.ascent + f.descent), 2);
        if (flags & w.DT_BOTTOM != 0) y = r.bottom - (f.ascent + f.descent);
    }
    // cut to r unless DT_NOCLIP:
    var clip = gdi.Region.init(a);
    defer clip.deinit();
    clip.copyFrom(&dc.clip) catch return 0;
    if (flags & w.DT_NOCLIP == 0) clip.intersect(dc.rect(r.*));
    dc.drawn = true;
    var c = gdi.Canvas.init(&dc.surface, &clip);
    for (lines[0..count]) |line| {
        const lw = f.measure(line);
        var x = r.left;
        if (flags & w.DT_CENTER != 0) x = r.left + @divFloor(r.width() - lw, 2);
        if (flags & w.DT_RIGHT != 0) x = r.right - lw;
        if (dc.bk_mode == w.OPAQUE) c.fill(Rect.xywh(x + dc.ox, y + dc.oy, lw, f.ascent + f.descent), dc.bk);
        f.draw(&c, x + dc.ox, y + dc.oy + f.ascent, line, dc.text);
        y += lh;
    }
    return height;
}

fn DrawTextW(hdc: HDC, s: [*]const u16, n: i32, r: *w.RECT, flags: u32) callconv(cc) i32 {
    var buf: [2048]u8 = undefined;
    return drawText(hdc, w.fromWide(s, n, &buf), r, flags);
}

fn DrawTextA(hdc: HDC, s: [*]const u8, n: i32, r: *w.RECT, flags: u32) callconv(cc) i32 {
    return drawText(hdc, ansi(s, n), r, flags);
}

// SHAPES

fn FillRect(hdc: HDC, r: *const w.RECT, brush: HGDIOBJ) callconv(cc) i32 {
    const dc = dcOf(hdc) orelse return 0;
    const col = brushColor(dc, brush) orelse return 1;
    var c = dc.canvas();
    c.fill(dc.rect(r.*), col);
    return 1;
}

fn FrameRect(hdc: HDC, r: *const w.RECT, brush: HGDIOBJ) callconv(cc) i32 {
    const dc = dcOf(hdc) orelse return 0;
    const col = brushColor(dc, brush) orelse return 1;
    var c = dc.canvas();
    c.frame(dc.rect(r.*), 1, col);
    return 1;
}

pub fn penOf(dc: *const Dc) ?struct { color: u32, width: i32 } {
    const o = get(dc.pen, .pen) orelse return null;
    if (o.none) return null;
    return .{ .color = if (o.dc_color) dc.dc_pen else o.color, .width = o.width };
}

fn Rectangle(hdc: HDC, l: i32, t: i32, r: i32, b: i32) callconv(cc) BOOL {
    const dc = dcOf(hdc) orelse return 0;
    if (paths.recording(dc)) return rectPath(dc, l, t, r, b);
    const box = dc.rect(.{ .left = l, .top = t, .right = r, .bottom = b });
    var c = dc.canvas();
    const pen = penOf(dc);
    const pw = if (pen) |p| p.width else 0;
    if (brushColor(dc, dc.brush)) |col| c.fill(box.inset(pw), col);
    if (pen) |p| c.frame(box, p.width, p.color);
    return 1;
}

// In an open path: a closed figure, counterclockwise (Windows' way)
fn rectPath(dc: *Dc, l: i32, t: i32, r: i32, b: i32) BOOL {
    paths.figureInts(dc, &.{ .{ .x = r, .y = t }, .{ .x = l, .y = t }, .{ .x = l, .y = b }, .{ .x = r, .y = b } }, true);
    return 1;
}

fn Ellipse(hdc: HDC, l: i32, t: i32, r: i32, b: i32) callconv(cc) BOOL {
    const dc = dcOf(hdc) orelse return 0;
    if (paths.recording(dc)) {
        paths.ellipse(dc, l, t, r, b);
        return 1;
    }
    const box = dc.rect(.{ .left = l, .top = t, .right = r, .bottom = b });
    const pen = penOf(dc);
    for (dc.canvas().clips()) |clip| {
        if (pen) |p| dc.surface.fillEllipse(box, p.color, 255, clip);
        if (brushColor(dc, dc.brush)) |col| dc.surface.fillEllipse(box.inset(if (pen) |p| p.width else 0), col, 255, clip);
    }
    return 1;
}

fn RoundRect(hdc: HDC, l: i32, t: i32, r: i32, b: i32, ew: i32, eh: i32) callconv(cc) BOOL {
    const dc = dcOf(hdc) orelse return 0;
    if (paths.recording(dc)) return rectPath(dc, l, t, r, b); // square corners
    const box = dc.rect(.{ .left = l, .top = t, .right = r, .bottom = b });
    const rad: f32 = @as(f32, @floatFromInt(@min(ew, eh))) / 2;
    var c = dc.canvas();
    const pen = penOf(dc);
    if (brushColor(dc, dc.brush)) |col| c.fillRound(box, rad, col);
    if (pen) |p| c.frameRound(box, rad, @floatFromInt(p.width), p.color);
    return 1;
}

pub fn MoveToEx(hdc: HDC, x: i32, y: i32, old: ?*w.POINT) callconv(cc) BOOL {
    const dc = dcOf(hdc) orelse return 0;
    if (old) |o| o.* = .{ .x = dc.x, .y = dc.y };
    if (paths.recording(dc)) paths.moveTo(dc, x, y);
    dc.x = x;
    dc.y = y;
    return 1;
}

// To x, y, which is not drawn (as Windows)
pub fn LineTo(hdc: HDC, x: i32, y: i32) callconv(cc) BOOL {
    const dc = dcOf(hdc) orelse return 0;
    defer {
        dc.x = x;
        dc.y = y;
    }
    if (paths.recording(dc)) {
        paths.lineTo(dc, @floatFromInt(x), @floatFromInt(y));
        return 1;
    }
    const p = penOf(dc) orelse return 1;
    var c = dc.canvas();
    const x0 = dc.x + dc.ox;
    const y0 = dc.y + dc.oy;
    const x1 = x + dc.ox;
    const y1 = y + dc.oy;
    if (p.width <= 1) {
        // one step short of the end:
        const dx = x1 - x0;
        const dy = y1 - y0;
        const len = @max(@abs(dx), @abs(dy));
        if (len == 0) return 1;
        const ex = x0 + @divTrunc(dx * (@as(i32, @intCast(len)) - 1), @as(i32, @intCast(len)));
        const ey = y0 + @divTrunc(dy * (@as(i32, @intCast(len)) - 1), @as(i32, @intCast(len)));
        c.line(x0, y0, ex, ey, p.color);
    } else {
        const pts = [_][2]f32{ .{ @as(f32, @floatFromInt(x0)) + 0.5, @as(f32, @floatFromInt(y0)) + 0.5 }, .{ @as(f32, @floatFromInt(x1)) + 0.5, @as(f32, @floatFromInt(y1)) + 0.5 } };
        c.polyline(&pts, @floatFromInt(p.width), p.color);
    }
    return 1;
}

fn SetPixel(hdc: HDC, x: i32, y: i32, col: COLORREF) callconv(cc) COLORREF {
    const dc = dcOf(hdc) orelse return w.CLR_INVALID;
    var c = dc.canvas();
    c.fill(Rect.xywh(x + dc.ox, y + dc.oy, 1, 1), palettes.rgb(col));
    return col;
}

fn GetPixel(hdc: HDC, x: i32, y: i32) callconv(cc) COLORREF {
    const dc = dcOf(hdc) orelse return w.CLR_INVALID;
    syncSource(dc);
    if (!dc.clip.contains(x + dc.ox, y + dc.oy)) return w.CLR_INVALID;
    return w.colorref(dc.surface.get(x + dc.ox, y + dc.oy));
}

fn GetDeviceCaps(hdc: HDC, what: i32) callconv(cc) i32 {
    const dc = dcOf(hdc) orelse return 0;
    return switch (what) {
        w.LOGPIXELSX, w.LOGPIXELSY => @intCast(dc.dpi),
        w.HORZRES => if (screen_size[0] > 0) screen_size[0] else dc.surface.width,
        w.VERTRES => if (screen_size[1] > 0) screen_size[1] else dc.surface.height,
        w.BITSPIXEL => 32,
        w.PLANES => 1,
        w.VREFRESH => @intCast(zdos.system.refreshRate()),
        else => 0,
    };
}

// BITMAPS: pictures of 0x00RRGGBB pixels (32-bit DIBs' own layout); a
// memory DC (CreateCompatibleDC) draws on the one selected into it.
// A 32-bit DIB section's bits are the picture itself (bottom-up ones
// through a negative stride); other images are converted when made.
// A DIB section of 1, 4, 8, 16 or 24 bpp keeps the program's bits at
// their depth (raw, with its header and colours in head) and a 32-bit
// copy made from them whenever GDI reads it (syncDib): the program
// draws by writing the bits; GDI's drawing into it isn't kept.

pub const Bitmap = struct {
    surface: gdi.Surface,
    mem: ?[]align(16) u8 = null, // ours to free
    bits: ?*anyopaque = null, // a DIB section's, as the program sees them
    dib_height: i32 = 0, // as its BITMAPINFOHEADER said (< 0: top-down)
    bpp: u16 = 32,
    raw: ?[]align(16) u8 = null, // a low-depth DIB section's bits
    head: ?[]align(4) u8 = null, // its header, colours or masks
    dim: [2]i32 = .{ 0, 0 }, // SetBitmapDimensionEx's, 0.1 mm
};

pub fn freeBitmap(b: *Bitmap) void {
    if (b.mem) |m| a.free(m);
    if (b.raw) |r| a.free(r);
    if (b.head) |h| a.free(h);
    a.destroy(b);
}

// A low-depth DIB section's 32-bit copy made again from its bits
pub fn syncDib(b: *Bitmap) void {
    const r = b.raw orelse return;
    const h = b.head orelse return;
    _ = decodeDib(@ptrCast(h.ptr), r.ptr, &b.surface);
}

// Before a memory DC's picture is read: its bitmap's copy up to date
pub fn syncSource(dc: *const Dc) void {
    if (!dc.memory) return;
    if (bitmapOf(dc.bitmap)) |b| syncDib(b);
}

// width x height, black; bottom_up: rows from the last (a DIB's)
pub fn makeBitmap(width: i32, height: i32, bottom_up: bool) ?*Bitmap {
    const wd: usize = @intCast(@max(width, 1));
    const ht: usize = @intCast(@max(height, 1));
    const mem = a.alignedAlloc(u8, 16, wd * ht * 4) catch return null;
    @memset(mem, 0);
    const b = a.create(Bitmap) catch {
        a.free(mem);
        return null;
    };
    const px: [*]u32 = @ptrCast(mem.ptr);
    b.* = .{
        .surface = if (bottom_up)
            .{ .pixels = px + (ht - 1) * wd, .width = @intCast(wd), .height = @intCast(ht), .stride = -@as(i32, @intCast(wd)) }
        else
            .{ .pixels = px, .width = @intCast(wd), .height = @intCast(ht), .stride = @intCast(wd) },
        .mem = mem,
        .bits = mem.ptr,
    };
    return b;
}

fn bitmapHandle(b: *Bitmap) HGDIOBJ {
    const h = new(.{ .kind = .bitmap, .bmp = b });
    if (h == 0) freeBitmap(b);
    return h;
}

pub fn bitmapOf(h: HGDIOBJ) ?*Bitmap {
    const o = get(h, .bitmap) orelse return null;
    return o.bmp;
}

// A memory DC's picture before any is selected: 1 x 1
var default_bitmap: HGDIOBJ = 0;

fn defaultBitmap() HGDIOBJ {
    if (default_bitmap == 0) {
        const b = makeBitmap(1, 1, false) orelse return 0;
        default_bitmap = bitmapHandle(b);
        if (default_bitmap != 0) objects.items[(default_bitmap & 0xFFFF) - 1].stock = true;
    }
    return default_bitmap;
}

pub fn selectBitmap(dc: *Dc, h: HGDIOBJ) HGDIOBJ {
    if (!dc.memory) return 0;
    const b = bitmapOf(h) orelse return 0;
    syncDib(b);
    const old = dc.bitmap;
    dc.bitmap = h;
    dc.surface = b.surface;
    dc.clip.set(b.surface.bounds()) catch {};
    dc.ox = 0; // a bitmap's own origin
    dc.oy = 0;
    dc.keepBase();
    dc.place();
    return old;
}

fn CreateCompatibleDC(hdc: HDC) callconv(cc) HDC {
    const dpi: u32 = if (dcOf(hdc)) |d| d.dpi else screen_dpi;
    const bmp = defaultBitmap();
    const b = bitmapOf(bmp) orelse return 0;
    const dc = a.create(Dc) catch return 0;
    dc.* = .{
        .surface = b.surface,
        .ox = 0,
        .oy = 0,
        .dpi = dpi,
        .clip = gdi.Region.init(a),
        .brush = stockHandle(w.WHITE_BRUSH),
        .pen = stockHandle(w.BLACK_PEN),
        .font = stockHandle(w.SYSTEM_FONT),
        .text = 0x000000,
        .bk = 0xFFFFFF,
        .memory = true,
        .bitmap = bmp,
    };
    dc.clip.set(b.surface.bounds()) catch {};
    dc.keepBase();
    const h = new(.{ .kind = .dc, .dc = dc });
    if (h == 0) {
        dc.free();
        a.destroy(dc);
    }
    return h;
}

// The display's DC by name ("DISPLAY", "\\.\DISPLAY1"): a memory DC
// on the screen's terms (drawing on it shows nowhere); an IC is
// one only asked, and printers aren't here
fn isDisplay(name: []const u8) bool {
    return std.ascii.eqlIgnoreCase(name, "DISPLAY") or std.ascii.startsWithIgnoreCase(name, "\\\\.\\DISPLAY");
}

fn displayDc(driver: []const u8, device: []const u8) HDC {
    if (!isDisplay(driver) and !isDisplay(device)) return 0;
    return CreateCompatibleDC(0);
}

fn CreateDCA(driver: ?[*:0]const u8, device: ?[*:0]const u8, _: ?[*:0]const u8, _: ?*const anyopaque) callconv(cc) HDC {
    return displayDc(if (driver) |d| std.mem.span(d) else "", if (device) |d| std.mem.span(d) else "");
}

fn CreateICA(driver: ?[*:0]const u8, device: ?[*:0]const u8, out: ?[*:0]const u8, mode: ?*const anyopaque) callconv(cc) HDC {
    return CreateDCA(driver, device, out, mode);
}

fn CreateDCW(driver: ?[*:0]const u16, device: ?[*:0]const u16, out: ?[*:0]const u16, mode: ?*const anyopaque) callconv(cc) HDC {
    return CreateICW(driver, device, out, mode);
}

fn CreateICW(driver: ?[*:0]const u16, device: ?[*:0]const u16, _: ?[*:0]const u16, _: ?*const anyopaque) callconv(cc) HDC {
    var b1: [64]u8 = undefined;
    var b2: [64]u8 = undefined;
    const d1 = if (driver) |d| w.fromWide(d, @intCast(@min(std.mem.len(d), 32)), &b1) else "";
    const d2 = if (device) |d| w.fromWide(d, @intCast(@min(std.mem.len(d), 32)), &b2) else "";
    return displayDc(d1, d2);
}

fn DeleteDC(h: HDC) callconv(cc) BOOL {
    const o = get(h, .dc) orelse return 0;
    const dc = o.dc.?;
    if (!dc.memory) return 0; // a window's: ReleaseDC / EndPaint
    dc.free();
    a.destroy(dc);
    o.kind = .free;
    return 1;
}

fn CreateCompatibleBitmap(_: HDC, width: i32, height: i32) callconv(cc) HGDIOBJ {
    if (width <= 0 or height <= 0) return CreateCompatibleBitmap(0, 1, 1);
    return bitmapHandle(makeBitmap(width, height, false) orelse return 0);
}

// 1 bpp (masks: 1 white), 32 bpp; others as 32 (DDBs are the screen's)
pub fn CreateBitmap(width: i32, height: i32, _: u32, bpp: u32, bits: ?*const anyopaque) callconv(cc) HGDIOBJ {
    const b = makeBitmap(width, height, false) orelse return 0;
    b.bpp = @intCast(@max(bpp, 1));
    if (bits) |p| {
        const src: [*]const u8 = @ptrCast(p);
        const wd: usize = @intCast(b.surface.width);
        var y: i32 = 0;
        while (y < b.surface.height) : (y += 1) {
            const dst = b.surface.row(y);
            const yy: usize = @intCast(y);
            if (bpp == 1) {
                const stride = ((wd + 15) / 16) * 2; // WORD-aligned rows
                for (0..wd) |x| dst[x] = if (src[yy * stride + x / 8] & (@as(u8, 0x80) >> @intCast(x % 8)) != 0) 0xFFFFFF else 0;
            } else if (bpp == 32) {
                const row: [*]align(1) const u32 = @ptrCast(src + yy * wd * 4);
                for (0..wd) |x| dst[x] = row[x] & 0xFFFFFF;
            }
        }
    }
    return bitmapHandle(b);
}

const BITMAPINFOHEADER = zdos.gdi_api.BITMAPINFOHEADER;

const BI_RGB = 0;
const BI_BITFIELDS = 3;

// A DIB's pixels (BITMAPINFO's header, its colors, the bits) as 0x00RRGGBB
// into a surface of its size; false for a kind not read here (RLE, JPEG)
pub fn decodeDib(info: *align(1) const BITMAPINFOHEADER, bits: [*]const u8, out: *gdi.Surface) bool {
    const bpp = info.biBitCount;
    const wd: usize = @intCast(@abs(info.biWidth));
    const ht: usize = @intCast(@abs(info.biHeight));
    const top_down = info.biHeight < 0;
    const colors: [*]align(1) const u32 = @ptrCast(@as([*]const u8, @ptrCast(info)) + info.biSize);
    var masks = [3]u32{ 0x7C00, 0x03E0, 0x001F };
    if (bpp == 32) masks = .{ 0xFF0000, 0x00FF00, 0x0000FF };
    if (info.biCompression == BI_BITFIELDS) masks = .{ colors[0], colors[1], colors[2] } else if (info.biCompression != BI_RGB) return false;
    const stride = ((wd * bpp + 31) / 32) * 4;
    for (0..ht) |y| {
        const src = bits + (if (top_down) y else ht - 1 - y) * stride;
        if (y >= out.height) break;
        const dst = out.row(@intCast(y));
        for (0..@min(wd, @as(usize, @intCast(out.width)))) |x| {
            dst[x] = switch (bpp) {
                1 => colors[(src[x / 8] >> @intCast(7 - x % 8)) & 1] & 0xFFFFFF,
                4 => colors[(src[x / 2] >> @as(u3, if (x % 2 == 0) 4 else 0)) & 0xF] & 0xFFFFFF,
                8 => colors[src[x]] & 0xFFFFFF,
                16, 32 => blk: {
                    const v: u32 = if (bpp == 16) std.mem.readInt(u16, src[x * 2 ..][0..2], .little) else std.mem.readInt(u32, src[x * 4 ..][0..4], .little);
                    break :blk channel(v, masks[0]) << 16 | channel(v, masks[1]) << 8 | channel(v, masks[2]);
                },
                24 => @as(u32, src[x * 3 + 2]) << 16 | @as(u32, src[x * 3 + 1]) << 8 | src[x * 3],
                else => 0,
            };
        }
    }
    return true;
}

// The bits a mask picks, as 8 bits
fn channel(v: u32, mask: u32) u32 {
    if (mask == 0) return 0;
    const shift: u5 = @intCast(@ctz(mask));
    const width: u5 = @intCast(@min(31, @popCount(mask)));
    const raw = (v & mask) >> shift;
    if (width >= 8) return raw >> (width - 8);
    return (raw << (8 - width)) | (raw >> (2 * width -| 8));
}

// Its color table's length: biClrUsed, else 2^bpp up to 8 bpp, the
// three masks of BI_BITFIELDS
fn colorBytes(info: *align(1) const BITMAPINFOHEADER) usize {
    if (info.biCompression == BI_BITFIELDS) return 12;
    if (info.biClrUsed != 0) return info.biClrUsed * 4;
    if (info.biBitCount <= 8) return (@as(usize, 1) << @intCast(info.biBitCount)) * 4;
    return 0;
}

const CBM_INIT = 0x04;

fn CreateDIBitmap(_: HDC, head: ?*align(1) const BITMAPINFOHEADER, init: u32, bits: ?*const anyopaque, info: ?*align(1) const BITMAPINFOHEADER, _: u32) callconv(cc) HGDIOBJ {
    const h = head orelse return 0;
    const b = makeBitmap(@intCast(@abs(h.biWidth)), @intCast(@abs(h.biHeight)), false) orelse return 0;
    if (init & CBM_INIT != 0) if (bits) |p| if (info) |i| {
        _ = decodeDib(i, @ptrCast(p), &b.surface);
    };
    return bitmapHandle(b);
}

// The program writes the pixels itself: 32 bpp are the picture, the
// lower depths kept as they are (Bitmap)
fn CreateDIBSection(_: HDC, info: ?*align(1) const BITMAPINFOHEADER, _: u32, bits: ?*?*anyopaque, _: ?*anyopaque, _: u32) callconv(cc) HGDIOBJ {
    const i = info orelse return 0;
    if (bits) |p| p.* = null;
    if (i.biCompression != BI_RGB and i.biCompression != BI_BITFIELDS) return 0;
    if (i.biCompression == BI_BITFIELDS and i.biBitCount != 16 and i.biBitCount != 32) return 0;
    if (i.biBitCount != 32) {
        const h = lowDib(i) orelse return 0;
        if (bits) |p| p.* = h.bits;
        return h.handle;
    }
    const b = makeBitmap(@intCast(@abs(i.biWidth)), @intCast(@abs(i.biHeight)), i.biHeight > 0) orelse return 0;
    b.dib_height = i.biHeight;
    if (bits) |p| p.* = b.bits;
    return bitmapHandle(b);
}

// A DIB section of 1, 4, 8, 16 or 24 bpp: its bits, header and
// colours kept, a 32-bit copy for GDI
fn lowDib(i: *align(1) const BITMAPINFOHEADER) ?struct { handle: HGDIOBJ, bits: *anyopaque } {
    switch (i.biBitCount) {
        1, 4, 8, 16, 24 => {},
        else => return null,
    }
    const wd: usize = @intCast(@abs(i.biWidth));
    const ht: usize = @intCast(@abs(i.biHeight));
    if (wd == 0 or ht == 0) return null;
    const stride = ((wd * i.biBitCount + 31) / 32) * 4;
    const raw = a.alignedAlloc(u8, 16, stride * ht) catch return null;
    @memset(raw, 0);
    // the header (biSize 40) and its colours, a full table up to 8 bpp:
    const table: usize = if (i.biBitCount <= 8) (@as(usize, 1) << @intCast(i.biBitCount)) * 4 else colorBytes(i);
    const head = a.alignedAlloc(u8, 4, @sizeOf(BITMAPINFOHEADER) + table) catch {
        a.free(raw);
        return null;
    };
    @memset(head, 0);
    var hdr = i.*;
    hdr.biSize = @sizeOf(BITMAPINFOHEADER);
    if (i.biBitCount <= 8) hdr.biClrUsed = 0;
    @memcpy(head[0..@sizeOf(BITMAPINFOHEADER)], std.mem.asBytes(&hdr));
    const given = @min(colorBytes(i), table);
    const src: [*]const u8 = @as([*]const u8, @ptrCast(i)) + i.biSize;
    @memcpy(head[@sizeOf(BITMAPINFOHEADER)..][0..given], src[0..given]);
    const b = makeBitmap(@intCast(wd), @intCast(ht), false) orelse {
        a.free(raw);
        a.free(head);
        return null;
    };
    b.raw = raw;
    b.head = head;
    b.bits = raw.ptr;
    b.bpp = i.biBitCount;
    b.dib_height = i.biHeight;
    const h = bitmapHandle(b);
    if (h == 0) return null;
    return .{ .handle = h, .bits = raw.ptr };
}

// A DIB drawn into a DC (scaled to dw x dh)
// 32-bpp pixels as they are, no copy
fn asSurface(i: *align(1) const BITMAPINFOHEADER, bits: *const anyopaque) ?gdi.Surface {
    if (i.biBitCount != 32 or i.biCompression != BI_RGB or @intFromPtr(bits) % 4 != 0) return null;
    if (i.biWidth <= 0 or i.biHeight == 0) return null;
    const px: [*]u32 = @ptrCast(@alignCast(@constCast(bits)));
    const height: i32 = @intCast(@abs(i.biHeight));
    if (i.biHeight < 0) return .{ .pixels = px, .width = i.biWidth, .height = height, .stride = i.biWidth };
    const last = @as(usize, @intCast(height - 1)) * @as(usize, @intCast(i.biWidth));
    return .{ .pixels = px + last, .width = i.biWidth, .height = height, .stride = -i.biWidth };
}

fn overlap(p: *const gdi.Surface, q: *const gdi.Surface) bool {
    const x = memoryOf(p);
    const y = memoryOf(q);
    return x[0] < y[1] and y[0] < x[1];
}

fn memoryOf(s: *const gdi.Surface) [2]usize {
    const first = @intFromPtr(s.row(0));
    const last = @intFromPtr(s.row(@max(s.height, 1) - 1));
    return .{ @min(first, last), @max(first, last) + @as(usize, @intCast(s.width)) * 4 };
}

fn StretchDIBits(hdc: HDC, dx: i32, dy: i32, dw: i32, dh: i32, sx: i32, sy: i32, sw: i32, sh: i32, bits: ?*const anyopaque, info: ?*align(1) const BITMAPINFOHEADER, _: u32, rop: u32) callconv(cc) i32 {
    const i = info orelse return 0;
    const p = bits orelse return 0;
    const dc = dcOf(hdc) orelse return 0;
    if (asSurface(i, p)) |s| if (!overlap(&s, &dc.surface)) {
        blit(dc, dx, dy, dw, dh, &s, 0, 0, sx, sy, sw, sh, rop);
        return dh;
    };
    const tmp = makeBitmap(@intCast(@abs(i.biWidth)), @intCast(@abs(i.biHeight)), false) orelse return 0;
    defer freeBitmap(tmp);
    if (!decodeDib(i, @ptrCast(p), &tmp.surface)) return 0;
    blit(dc, dx, dy, dw, dh, &tmp.surface, 0, 0, sx, sy, sw, sh, rop);
    return dh;
}

fn SetDIBitsToDevice(hdc: HDC, dx: i32, dy: i32, w_: u32, h_: u32, sx: i32, sy: i32, _: u32, lines: u32, bits: ?*const anyopaque, info: ?*align(1) const BITMAPINFOHEADER, usage: u32) callconv(cc) i32 {
    const wi: i32 = @intCast(w_);
    const hi: i32 = @intCast(h_);
    _ = StretchDIBits(hdc, dx, dy, wi, hi, sx, sy, wi, hi, bits, info, usage, SRCCOPY);
    return @intCast(lines);
}

// RASTER OPERATIONS: the source with the destination (and the brush)

const SRCCOPY: u32 = 0x00CC0020;
const SRCPAINT: u32 = 0x00EE0086;
const SRCAND: u32 = 0x008800C6;
const SRCINVERT: u32 = 0x00660046;
const SRCERASE: u32 = 0x00440328;
const NOTSRCCOPY: u32 = 0x00330008;
const NOTSRCERASE: u32 = 0x001100A6;
const MERGEPAINT: u32 = 0x00BB0226;
const PATCOPY: u32 = 0x00F00021;
const PATINVERT: u32 = 0x005A0049;
const DSTINVERT: u32 = 0x00550009;
const BLACKNESS: u32 = 0x00000042;
const WHITENESS: u32 = 0x00FF0062;

fn rop3(op: u32, s: u32, d: u32, pat: u32) u32 {
    return 0xFFFFFF & switch (op) {
        SRCCOPY => s,
        SRCPAINT => s | d,
        SRCAND => s & d,
        SRCINVERT => s ^ d,
        SRCERASE => s & ~d,
        NOTSRCCOPY => ~s,
        NOTSRCERASE => ~(s | d),
        MERGEPAINT => ~s | d,
        PATCOPY => pat,
        PATINVERT => pat ^ d,
        DSTINVERT => ~d,
        BLACKNESS => 0,
        WHITENESS => 0xFFFFFF,
        else => s,
    };
}

fn usesSource(op: u32) bool {
    return op != PATCOPY and op != PATINVERT and op != DSTINVERT and op != BLACKNESS and op != WHITENESS;
}

// The same size, all of it there
fn copyRows(to: gdi.Surface, area: Rect, src: *const gdi.Surface, from: Rect) void {
    const n: usize = @intCast(area.width());
    var y: i32 = 0;
    while (y < area.height()) : (y += 1) {
        const d = to.row(area.top + y)[@intCast(area.left)..][0..n];
        const s = src.row(from.top + y)[@intCast(from.left)..][0..n];
        for (d, s) |*p, v| p.* = v & 0xFFFFFF;
    }
}

// dw x dh at dx, dy of dc from sw x sh at sx, sy of src (nearest pixel
// when scaled), through dc's clip; overlapping copies in the right order
pub fn blit(dc: *Dc, dx: i32, dy: i32, dw: i32, dh: i32, src: ?*const gdi.Surface, sox: i32, soy: i32, sx: i32, sy: i32, sw: i32, sh: i32, op: u32) void {
    if (dw == 0 or dh == 0) return;
    dc.drawn = true;
    const pat = brushColor(dc, dc.brush) orelse 0;
    const target = Rect.xywh(dx + dc.ox, dy + dc.oy, @intCast(@abs(dw)), @intCast(@abs(dh)));
    const same = if (src) |s| s.pixels == dc.surface.pixels else false;
    for (dc.clip.items()) |clip| {
        const area = target.intersect(clip).intersect(dc.surface.bounds());
        if (area.isEmpty()) continue;
        if (op == SRCCOPY and !same and sw == dw and sh == dh) if (src) |s| {
            const from = area.offset(sx + sox - target.left, sy + soy - target.top);
            const inside = from.intersect(s.bounds());
            if (inside.width() == from.width() and inside.height() == from.height()) {
                copyRows(dc.surface, area, s, from);
                continue;
            }
        };
        // copying down, from the bottom row:
        const up = same and dy + dc.oy > sy + soy;
        const left = same and dx + dc.ox > sx + sox;
        var yi: i32 = 0;
        while (yi < area.height()) : (yi += 1) {
            const y = if (up) area.bottom - 1 - yi else area.top + yi;
            const drow = dc.surface.row(y);
            var xi: i32 = 0;
            while (xi < area.width()) : (xi += 1) {
                const x = if (left) area.right - 1 - xi else area.left + xi;
                var s: u32 = 0;
                if (src) |sf| {
                    const fx = sx + sox + @divFloor((x - target.left) * sw, dw);
                    const fy = sy + soy + @divFloor((y - target.top) * sh, dh);
                    s = sf.get(fx, fy);
                }
                const d = &drow[@intCast(x)];
                d.* = rop3(op, s, d.*, pat);
            }
        }
    }
}

fn BitBlt(hdc: HDC, x: i32, y: i32, cx: i32, cy: i32, hsrc: HDC, sx: i32, sy: i32, op: u32) callconv(cc) BOOL {
    const dc = dcOf(hdc) orelse return 0;
    if (!usesSource(op)) {
        blit(dc, x, y, cx, cy, null, 0, 0, 0, 0, cx, cy, op);
        return 1;
    }
    const sdc = dcOf(hsrc) orelse return 0;
    syncSource(sdc);
    blit(dc, x, y, cx, cy, &sdc.surface, sdc.ox, sdc.oy, sx, sy, cx, cy, op);
    return 1;
}

fn StretchBlt(hdc: HDC, x: i32, y: i32, cx: i32, cy: i32, hsrc: HDC, sx: i32, sy: i32, sw: i32, sh: i32, op: u32) callconv(cc) BOOL {
    const dc = dcOf(hdc) orelse return 0;
    if (!usesSource(op)) {
        blit(dc, x, y, cx, cy, null, 0, 0, 0, 0, cx, cy, op);
        return 1;
    }
    const sdc = dcOf(hsrc) orelse return 0;
    syncSource(sdc);
    blit(dc, x, y, cx, cy, &sdc.surface, sdc.ox, sdc.oy, sx, sy, sw, sh, op);
    return 1;
}

fn PatBlt(hdc: HDC, x: i32, y: i32, cx: i32, cy: i32, op: u32) callconv(cc) BOOL {
    const dc = dcOf(hdc) orelse return 0;
    blit(dc, x, y, cx, cy, null, 0, 0, 0, 0, cx, cy, op);
    return 1;
}

fn SetStretchBltMode(hdc: HDC, mode: i32) callconv(cc) i32 {
    const dc = dcOf(hdc) orelse return 0;
    defer dc.stretch = mode;
    return dc.stretch;
}

fn GetStretchBltMode(hdc: HDC) callconv(cc) i32 {
    const dc = dcOf(hdc) orelse return 0;
    return dc.stretch;
}

const OBJ_PEN = 1;
const OBJ_BRUSH = 2;
const OBJ_FONT = 6;
const OBJ_BITMAP = 7;
const OBJ_PAL = 5;

fn GetCurrentObject(hdc: HDC, kind: u32) callconv(cc) HGDIOBJ {
    const dc = dcOf(hdc) orelse return 0;
    return switch (kind) {
        OBJ_PEN => dc.pen,
        OBJ_BRUSH => dc.brush,
        OBJ_FONT => dc.font,
        OBJ_BITMAP => if (dc.memory) dc.bitmap else defaultBitmap(),
        OBJ_PAL => if (dc.palette != 0) dc.palette else stockHandle(w.DEFAULT_PALETTE),
        else => 0,
    };
}

const BITMAP = extern struct { bmType: i32, bmWidth: i32, bmHeight: i32, bmWidthBytes: i32, bmPlanes: u16, bmBitsPixel: u16, bmBits: ?*anyopaque };
const LOGBRUSH = extern struct { lbStyle: u32, lbColor: u32, lbHatch: usize };
const DIBSECTION = extern struct { dsBm: BITMAP, dsBmih: BITMAPINFOHEADER, dsBitfields: [3]u32, dshSection: usize, dsOffset: u32 };

// What an object is: BITMAP (a DIB section's DIBSECTION too), LOGFONT, LOGBRUSH
fn getObject(h: HGDIOBJ, size: i32, out: ?*anyopaque, wide: bool) i32 {
    switch (kindOf(h)) {
        .bitmap => {
            const b = bitmapOf(h) orelse return 0;
            // a low-depth DIB section: its own depth and rows:
            const bpp: u16 = if (b.raw != null) b.bpp else 32;
            const row: i32 = @intCast(((@as(usize, @intCast(b.surface.width)) * bpp + 31) / 32) * 4);
            const bm: BITMAP = .{ .bmType = 0, .bmWidth = b.surface.width, .bmHeight = b.surface.height, .bmWidthBytes = row, .bmPlanes = 1, .bmBitsPixel = bpp, .bmBits = if (b.dib_height != 0) b.bits else null };
            if (out == null) return @sizeOf(BITMAP);
            if (size >= @sizeOf(DIBSECTION) and b.dib_height != 0) {
                const ds: *align(1) DIBSECTION = @ptrCast(out.?);
                ds.* = std.mem.zeroes(DIBSECTION);
                ds.dsBm = bm;
                ds.dsBmih = .{ .biSize = @sizeOf(BITMAPINFOHEADER), .biWidth = b.surface.width, .biHeight = b.dib_height, .biPlanes = 1, .biBitCount = bpp, .biCompression = BI_RGB, .biSizeImage = @intCast(row * b.surface.height), .biXPelsPerMeter = 0, .biYPelsPerMeter = 0, .biClrUsed = 0, .biClrImportant = 0 };
                if (b.head) |hd| {
                    ds.dsBmih = @as(*align(1) const BITMAPINFOHEADER, @ptrCast(hd.ptr)).*;
                    ds.dsBmih.biSizeImage = @intCast(row * b.surface.height);
                    if (ds.dsBmih.biCompression == BI_BITFIELDS) @memcpy(std.mem.asBytes(&ds.dsBitfields), hd[@sizeOf(BITMAPINFOHEADER)..][0..12]);
                }
                return @sizeOf(DIBSECTION);
            }
            if (size < @sizeOf(BITMAP)) return 0;
            @as(*align(1) BITMAP, @ptrCast(out.?)).* = bm;
            return @sizeOf(BITMAP);
        },
        .brush => {
            const o = get(h, .brush) orelse return 0;
            if (out == null) return @sizeOf(LOGBRUSH);
            if (size < @sizeOf(LOGBRUSH)) return 0;
            @as(*align(1) LOGBRUSH, @ptrCast(out.?)).* = .{ .lbStyle = if (o.none) 1 else 0, .lbColor = w.colorref(o.color), .lbHatch = 0 };
            return @sizeOf(LOGBRUSH);
        },
        .font => {
            const o = get(h, .font) orelse return 0;
            if (wide) {
                const n: i32 = @sizeOf(w.LOGFONTW);
                if (out == null) return n;
                if (size < n) return 0;
                const lf: *align(1) w.LOGFONTW = @ptrCast(out.?);
                var v = std.mem.zeroes(w.LOGFONTW);
                v.lfHeight = o.font.height;
                v.lfWeight = o.font.weight;
                v.lfItalic = @intFromBool(o.font.italic);
                _ = w.toWide(o.font.name(), &v.lfFaceName);
                v.lfPitchAndFamily = if (o.font.mono) 0x31 else 0x22;
                lf.* = v;
                return n;
            }
            const n: i32 = @sizeOf(w.LOGFONTA);
            if (out == null) return n;
            if (size < n) return 0;
            const lf: *align(1) w.LOGFONTA = @ptrCast(out.?);
            lf.* = std.mem.zeroes(w.LOGFONTA);
            lf.lfHeight = o.font.height;
            lf.lfWeight = o.font.weight;
            lf.lfItalic = @intFromBool(o.font.italic);
            const face = o.font.name();
            @memcpy(lf.lfFaceName[0..@min(face.len, 31)], face[0..@min(face.len, 31)]);
            return n;
        },
        .palette => {
            // its number of entries, a WORD:
            const o = get(h, .palette) orelse return 0;
            if (out == null) return 2;
            if (size < 2) return 0;
            @as(*align(1) u16, @ptrCast(out.?)).* = @intCast((o.pal orelse return 0).len);
            return 2;
        },
        else => return 0,
    }
}

fn GetObjectW(h: HGDIOBJ, size: i32, out: ?*anyopaque) callconv(cc) i32 {
    return getObject(h, size, out, true);
}

fn GetObjectA(h: HGDIOBJ, size: i32, out: ?*anyopaque) callconv(cc) i32 {
    return getObject(h, size, out, false);
}

const OBJ_DC_KIND = 3;
const OBJ_MEMDC = 10;

fn GetObjectType(h: HGDIOBJ) callconv(cc) u32 {
    return switch (kindOf(h)) {
        .pen => OBJ_PEN,
        .brush => OBJ_BRUSH,
        .font => OBJ_FONT,
        .bitmap => OBJ_BITMAP,
        .region => 8, // OBJ_REGION
        .palette => OBJ_PAL,
        .dc => if (dcOf(h)) |d| (if (d.memory) OBJ_MEMDC else OBJ_DC_KIND) else 0,
        .free => 0,
    };
}

// The pixels of a bitmap into a 32-bit DIB's layout (others: 0)
fn GetDIBits(_: HDC, hbm: HGDIOBJ, start: u32, lines: u32, bits: ?*anyopaque, info: ?*align(1) BITMAPINFOHEADER, _: u32) callconv(cc) i32 {
    const b = bitmapOf(hbm) orelse return 0;
    syncDib(b);
    const i = info orelse return 0;
    if (bits == null) {
        // asked for the format: 32 bpp, top-down as asked or bottom-up:
        i.biWidth = b.surface.width;
        if (i.biHeight == 0) i.biHeight = b.surface.height;
        i.biPlanes = 1;
        if (i.biBitCount == 0) i.biBitCount = 32;
        i.biCompression = BI_RGB;
        i.biSizeImage = @intCast(b.surface.width * b.surface.height * 4);
        return @intCast(b.surface.height);
    }
    if (i.biBitCount != 32) return 0;
    const out: [*]u32 = @ptrCast(@alignCast(bits.?));
    const wd: usize = @intCast(b.surface.width);
    const ht: u32 = @intCast(b.surface.height);
    const top_down = i.biHeight < 0;
    var n: u32 = 0;
    var line = start;
    while (line < start + lines and line < ht) : (line += 1) {
        const y: i32 = @intCast(if (top_down) line else ht - 1 - line);
        const row = b.surface.row(y);
        @memcpy(out[(line - start) * wd ..][0..wd], row[0..wd]);
        n += 1;
    }
    return @intCast(n);
}

// For GDIPLUS.ZDL: a DC's picture, its origin, DPI and clip
// (rectangles of the picture, valid until the DC changes)
fn zdos_gdi_dc_target(h: HDC, out: *w.DcSetup) callconv(cc) BOOL {
    const dc = dcOf(h) orelse return 0;
    dc.drawn = true;
    const r = dc.clip.items();
    out.* = std.mem.zeroes(w.DcSetup);
    out.pixels = @intFromPtr(dc.surface.pixels);
    out.width = dc.surface.width;
    out.height = dc.surface.height;
    out.stride = dc.surface.stride;
    out.ox = dc.ox;
    out.oy = dc.oy;
    out.dpi = dc.dpi;
    out.clip_count = @intCast(r.len);
    out.clip = @ptrCast(r.ptr);
    return 1;
}

// For USER.ZDL (icons, image lists): a bitmap's picture
fn zdos_gdi_bitmap_surface(h: HGDIOBJ, out: *anyopaque) callconv(cc) BOOL {
    const b = bitmapOf(h) orelse return 0;
    @as(*gdi.Surface, @ptrCast(@alignCast(out))).* = b.surface;
    return 1;
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
