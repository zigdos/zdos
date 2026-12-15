// UXTHEME.ZDL: Win32's visual styles (uxtheme's) and DWMAPI's; themes
// off, as on classic Windows: programs draw the classic way. One part
// is there, for programs that paint their status bars: its size grip.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
const Api = zdos.uxtheme_api.Api;

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("uxtheme/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

const cc = w.cc;
const HR = i32;
const H = usize;
const HDC = w.HDC;
const HWND = w.HWND;
const BOOL = w.BOOL;
const P = ?*anyopaque;
const CP = ?*const anyopaque;
const CW = ?[*:0]const u16;

pub const zdos_library: Api = blk: {
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| @field(t, f.name) = &@field(@This(), f.name);
    break :blk t;
};

const S_OK = w.S_OK;
const E_NOTIMPL = w.E_NOTIMPL;
const E_HANDLE: HR = @bitCast(@as(u32, 0x80070006));

var gdi: ?*const zdos.gdi_api.Api = null;

fn G() ?*const zdos.gdi_api.Api {
    if (gdi == null) gdi = zdos.library(zdos.gdi_api.Api, "GDI") catch null;
    return gdi;
}

fn IsThemeActive() callconv(cc) BOOL {
    return 0;
}

fn IsAppThemed() callconv(cc) BOOL {
    return 0;
}

fn IsCompositionActive() callconv(cc) BOOL {
    return 0;
}

// The "Status" class's handle and its part
const status_theme: H = 0x5354;
const SP_GRIPPER = 3;

fn OpenThemeData(_: HWND, classes: CW) callconv(cc) H {
    const name = std.mem.span(classes orelse return 0);
    const want = "status";
    if (name.len != want.len) return 0;
    for (name, want) |c, k| if (c > 0x7F or std.ascii.toLower(@intCast(c)) != k) return 0;
    return status_theme;
}

fn OpenThemeDataEx(h: HWND, classes: CW, _: u32) callconv(cc) H {
    return OpenThemeData(h, classes);
}

fn OpenThemeDataForDpi(h: HWND, classes: CW, _: u32) callconv(cc) H {
    return OpenThemeData(h, classes);
}

fn scaled(v: i32) i32 {
    const u = U() orelse return v;
    return w.mulDiv(v, @intCast(u.GetDpiForSystem()), 96);
}

fn OpenNcThemeData(h: HWND, classes: CW) callconv(cc) H {
    return OpenThemeData(h, classes);
}

// DARK MODE (Windows 10's, uxtheme's ordinals 132 ...): dark when
// GDI's window colour is; what a program asks for is kept (the frames
// and menus follow the theme already)
fn dark() bool {
    // USER started first: GDI's colours are the theme's from then on
    // (a program may ask before it has a window):
    if (U()) |u| {
        _ = u.GetSystemMetrics(0);
        // the system's, not the program's own (GDI's colors):
        return u.zdos_user_look(0) != 0;
    }
    const g = G() orelse return false;
    const c = g.zdos_gdi_sys_color(5); // COLOR_WINDOW, 0x00BBGGRR
    const lum = (c & 0xFF) * 299 + (c >> 8 & 0xFF) * 587 + (c >> 16 & 0xFF) * 114;
    return lum < 128 * 1000;
}

// PreferredAppMode: Default, AllowDark, ForceDark, ForceLight
var app_mode: u32 = 0;
var allowed: [64]HWND = @splat(0);

fn ShouldAppsUseDarkMode() callconv(cc) bool {
    return switch (app_mode) {
        2 => true,
        3 => false,
        else => dark(),
    };
}

fn ShouldSystemUseDarkMode() callconv(cc) bool {
    return dark();
}

fn AllowDarkModeForWindow(h: HWND, allow: bool) callconv(cc) bool {
    for (&allowed) |*slot| if (slot.* == h) {
        if (!allow) slot.* = 0;
        return true;
    };
    if (!allow) return true;
    for (&allowed) |*slot| if (slot.* == 0) {
        slot.* = h;
        return true;
    };
    return false;
}

fn IsDarkModeAllowedForWindow(h: HWND) callconv(cc) bool {
    for (allowed[0..]) |x| if (x == h and h != 0) return true;
    return false;
}

// 1809's AllowDarkModeForApp(bool), 1903's SetPreferredAppMode(mode):
// the same ordinal (135); the old mode back
fn AllowDarkModeForApp(mode: u8) callconv(cc) u32 {
    const old = app_mode;
    app_mode = mode;
    // ForceDark, ForceLight: the program's look; else kept (the
    // program handles dark mode either way):
    if (U()) |u| _ = u.zdos_user_dark(0, @as(BOOL, if (mode == 2) 1 else if (mode == 3) 0 else 2) | 4);
    return old;
}

fn SetPreferredAppMode(mode: u8) callconv(cc) u32 {
    return AllowDarkModeForApp(mode);
}

fn GetIsImmersiveColorUsingHighContrast(_: u32) callconv(cc) bool {
    return false;
}

fn RefreshImmersiveColorPolicyState() callconv(cc) void {
    return;
}

fn FlushMenuThemes() callconv(cc) void {
    return;
}

fn IsDarkModeAllowedForApp() callconv(cc) bool {
    return app_mode != 3;
}

fn CloseThemeData(_: H) callconv(cc) HR {
    return S_OK;
}

// Windows 10's dark classes (DarkMode_Explorer, DarkMode_CFD ...): the
// control drawn dark by USER; other classes as its dialog is
fn SetWindowTheme(h: HWND, app: CW, _: CW) callconv(cc) HR {
    const u = U() orelse return S_OK;
    var on = false;
    if (app) |name| {
        const prefix = std.unicode.utf8ToUtf16LeStringLiteral("DarkMode");
        const n = std.mem.len(name);
        on = n >= prefix.len and std.mem.eql(u16, name[0..prefix.len], prefix);
    }
    // dark, else as the window's dialog (or the system) is:
    _ = u.zdos_user_dark(h, if (on) 1 else 2);
    return S_OK;
}

fn GetWindowTheme(_: HWND) callconv(cc) H {
    return 0;
}

fn EnableThemeDialogTexture(_: HWND, _: u32) callconv(cc) HR {
    return S_OK;
}

fn IsThemeDialogTextureEnabled(_: HWND) callconv(cc) BOOL {
    return 0;
}

var app_properties: u32 = 0;

fn SetThemeAppProperties(v: u32) callconv(cc) void {
    app_properties = v;
}

fn GetThemeAppProperties() callconv(cc) u32 {
    return app_properties;
}

fn IsThemePartDefined(_: H, _: i32, _: i32) callconv(cc) BOOL {
    return 0;
}

fn IsThemeBackgroundPartiallyTransparent(_: H, _: i32, _: i32) callconv(cc) BOOL {
    return 0;
}

// With no theme open, every theme handle is a wrong one
// The grip: dots in the rectangle's bottom right corner, a gray seen on
// light and dark bars (COMCTL's status bar draws the same)
fn DrawThemeBackground(theme: H, dc: HDC, part: i32, _: i32, rect: ?*const w.RECT, _: ?*const w.RECT) callconv(cc) HR {
    if (theme != status_theme) return E_HANDLE;
    if (part != SP_GRIPPER) return E_NOTIMPL;
    const g = G() orelse return E_NOTIMPL;
    const r = rect orelse return E_INVALIDARG;
    const dot = scaled(2);
    const step = dot + @max(1, @divFloor(scaled(2), 2));
    const brush = g.CreateSolidBrush(0x9A9A9A);
    defer _ = g.DeleteObject(brush);
    for (0..3) |row| for (0..3 - row) |col| {
        const right = r.right - scaled(1) - @as(i32, @intCast(col)) * step;
        const bottom = r.bottom - scaled(1) - @as(i32, @intCast(row)) * step;
        const one: w.RECT = .{ .left = right - dot, .top = bottom - dot, .right = right, .bottom = bottom };
        _ = g.zdos_gdi_fill_rect(dc, &one, brush);
    };
    return S_OK;
}

fn DrawThemeBackgroundEx(theme: H, dc: HDC, part: i32, state: i32, rect: ?*const w.RECT, _: CP) callconv(cc) HR {
    return DrawThemeBackground(theme, dc, part, state, rect, null);
}

// The parent's background behind a control: its face colour
fn DrawThemeParentBackground(_: HWND, dc: HDC, r: ?*const w.RECT) callconv(cc) HR {
    const g = G() orelse return E_NOTIMPL;
    const p = r orelse return E_NOTIMPL;
    _ = g.zdos_gdi_fill_rect(dc, p, g.zdos_gdi_sys_color_brush(w.COLOR_BTNFACE));
    return S_OK;
}

fn DrawThemeText(_: H, _: HDC, _: i32, _: i32, _: CW, _: i32, _: u32, _: u32, _: ?*const w.RECT) callconv(cc) HR {
    return E_HANDLE;
}

fn DrawThemeTextEx(_: H, _: HDC, _: i32, _: i32, _: CW, _: i32, _: u32, _: ?*w.RECT, _: CP) callconv(cc) HR {
    return E_HANDLE;
}

fn DrawThemeEdge(_: H, _: HDC, _: i32, _: i32, _: ?*const w.RECT, _: u32, _: u32, _: ?*w.RECT) callconv(cc) HR {
    return E_HANDLE;
}

fn DrawThemeIcon(_: H, _: HDC, _: i32, _: i32, _: ?*const w.RECT, _: usize, _: i32) callconv(cc) HR {
    return E_HANDLE;
}

fn GetThemeBackgroundContentRect(_: H, _: HDC, _: i32, _: i32, _: ?*const w.RECT, _: ?*w.RECT) callconv(cc) HR {
    return E_HANDLE;
}

fn GetThemeBackgroundExtent(_: H, _: HDC, _: i32, _: i32, _: ?*const w.RECT, _: ?*w.RECT) callconv(cc) HR {
    return E_HANDLE;
}

fn GetThemePartSize(theme: H, _: HDC, part: i32, _: i32, _: ?*const w.RECT, _: i32, out: ?*w.SIZE) callconv(cc) HR {
    if (theme != status_theme) return E_HANDLE;
    if (part != SP_GRIPPER) return E_NOTIMPL;
    (out orelse return E_INVALIDARG).* = .{ .cx = scaled(12), .cy = scaled(12) };
    return S_OK;
}

fn GetThemeTextExtent(_: H, _: HDC, _: i32, _: i32, _: CW, _: i32, _: u32, _: ?*const w.RECT, _: ?*w.RECT) callconv(cc) HR {
    return E_HANDLE;
}

fn GetThemeColor(_: H, _: i32, _: i32, _: i32, _: ?*u32) callconv(cc) HR {
    return E_HANDLE;
}

fn GetThemeMetric(_: H, _: HDC, _: i32, _: i32, _: i32, _: ?*i32) callconv(cc) HR {
    return E_HANDLE;
}

fn GetThemeInt(_: H, _: i32, _: i32, _: i32, _: ?*i32) callconv(cc) HR {
    return E_HANDLE;
}

fn GetThemeBool(_: H, _: i32, _: i32, _: i32, _: ?*BOOL) callconv(cc) HR {
    return E_HANDLE;
}

fn GetThemeMargins(_: H, _: HDC, _: i32, _: i32, _: i32, _: ?*const w.RECT, _: P) callconv(cc) HR {
    return E_HANDLE;
}

fn GetThemeFont(_: H, _: HDC, _: i32, _: i32, _: i32, _: P) callconv(cc) HR {
    return E_HANDLE;
}

// Without a theme: the system's colours, as Windows answers
fn GetThemeSysColor(_: H, i: i32) callconv(cc) u32 {
    const g = G() orelse return 0;
    return g.zdos_gdi_sys_color(i);
}

fn GetThemeSysColorBrush(_: H, i: i32) callconv(cc) w.HGDIOBJ {
    const g = G() orelse return 0;
    return g.zdos_gdi_sys_color_brush(i);
}

fn GetThemeSysFont(_: H, _: i32, _: P) callconv(cc) HR {
    return E_NOTIMPL;
}

fn GetThemeSysSize(_: H, _: i32) callconv(cc) i32 {
    return 0;
}

fn GetThemeSysBool(_: H, _: i32) callconv(cc) BOOL {
    return 0;
}

fn BufferedPaintInit() callconv(cc) HR {
    return S_OK;
}

fn BufferedPaintUnInit() callconv(cc) HR {
    return S_OK;
}

fn BeginBufferedPaint(_: HDC, _: ?*const w.RECT, _: u32, _: CP, out: ?*HDC) callconv(cc) H {
    if (out) |o| o.* = 0;
    return 0;
}

fn EndBufferedPaint(_: H, _: BOOL) callconv(cc) HR {
    return E_HANDLE;
}

fn BufferedPaintSetAlpha(_: H, _: ?*const w.RECT, _: u8) callconv(cc) HR {
    return E_HANDLE;
}

// Buffered animations: none (the program paints at once instead); a
// state change's transition: none (0 ms)
fn BeginBufferedAnimation(_: w.HWND, _: HDC, _: ?*const w.RECT, _: u32, _: CP, _: CP, from: ?*HDC, to: ?*HDC) callconv(cc) H {
    if (from) |f| f.* = 0;
    if (to) |t| t.* = 0;
    return 0;
}

fn EndBufferedAnimation(_: H, _: BOOL) callconv(cc) HR {
    return E_HANDLE;
}

fn BufferedPaintRenderAnimation(_: w.HWND, _: HDC) callconv(cc) BOOL {
    return 0;
}

fn BufferedPaintStopAllAnimations(_: w.HWND) callconv(cc) HR {
    return S_OK;
}

fn GetThemeTransitionDuration(_: H, _: i32, _: i32, _: i32, _: i32, out: ?*u32) callconv(cc) HR {
    if (out) |o| o.* = 0;
    return S_OK;
}

// No theme in use: E_FAIL, the names empty
fn GetCurrentThemeName(name: ?[*]u16, n1: i32, color: ?[*]u16, n2: i32, size: ?[*]u16, n3: i32) callconv(cc) HR {
    if (name) |p| if (n1 > 0) {
        p[0] = 0;
    };
    if (color) |p| if (n2 > 0) {
        p[0] = 0;
    };
    if (size) |p| if (n3 > 0) {
        p[0] = 0;
    };
    return @bitCast(@as(u32, 0x80004005));
}

// THE DESKTOP WINDOW MANAGER (DWMAPI's): ZWIN draws the frames; no
// composition, no effects. Attributes set: the dark mode's kept (its
// menus), the rest ignored. Asked for: the frame's bounds (the
// window's rectangle), never cloaked; others E_INVALIDARG.

var user: ?*const zdos.user_api.Api = null;

fn U() ?*const zdos.user_api.Api {
    if (user == null) user = zdos.library(zdos.user_api.Api, "USER") catch null;
    return user;
}

const E_INVALIDARG = w.E_INVALIDARG;
const DWMWA_EXTENDED_FRAME_BOUNDS = 9;
const DWMWA_CLOAKED = 14;

// DWMWA_USE_IMMERSIVE_DARK_MODE (20, and 19 before Windows 10 2004): a
// dark or light window's title bar, menu bar, and menus, whatever the
// system's theme
fn DwmSetWindowAttribute(h: HWND, attr: u32, value: CP, size: u32) callconv(cc) HR {
    if ((attr == 20 or attr == 19) and size >= 4) if (value) |v| if (U()) |u| {
        const on: *align(1) const u32 = @ptrCast(v);
        _ = u.zdos_user_dark(h, @as(BOOL, @intFromBool(on.* != 0)) | 4);
    };
    return S_OK;
}

fn DwmGetWindowAttribute(h: HWND, attr: u32, out: P, size: u32) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    switch (attr) {
        DWMWA_EXTENDED_FRAME_BOUNDS => {
            if (size < @sizeOf(w.RECT)) return E_INVALIDARG;
            const u = U() orelse return E_INVALIDARG;
            return if (u.GetWindowRect(h, @ptrCast(@alignCast(o))) != 0) S_OK else E_INVALIDARG;
        },
        DWMWA_CLOAKED => {
            if (size < 4) return E_INVALIDARG;
            @as(*align(1) u32, @ptrCast(o)).* = 0;
            return S_OK;
        },
        else => return E_INVALIDARG,
    }
}

fn DwmExtendFrameIntoClientArea(_: HWND, _: CP) callconv(cc) HR {
    return S_OK;
}

fn DwmIsCompositionEnabled(out: ?*BOOL) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = 0;
    return S_OK;
}

fn DwmEnableComposition(_: u32) callconv(cc) HR {
    return S_OK;
}

fn DwmFlush() callconv(cc) HR {
    return S_OK;
}

// The colour of the frames: the theme's accent (0xAARRGGBB)
fn DwmGetColorizationColor(color: ?*u32, opaque_: ?*BOOL) callconv(cc) HR {
    const c = color orelse return E_INVALIDARG;
    const g = G() orelse return E_INVALIDARG;
    const bgr = g.zdos_gdi_sys_color(13); // COLOR_HIGHLIGHT
    c.* = 0xFF000000 | (bgr & 0xFF) << 16 | (bgr & 0xFF00) | (bgr >> 16) & 0xFF;
    if (opaque_) |p| p.* = 1;
    return S_OK;
}

fn DwmEnableBlurBehindWindow(_: HWND, _: CP) callconv(cc) HR {
    return S_OK;
}

fn DwmDefWindowProc(_: HWND, _: u32, _: usize, _: isize, result: ?*isize) callconv(cc) BOOL {
    if (result) |r| r.* = 0;
    return 0;
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
