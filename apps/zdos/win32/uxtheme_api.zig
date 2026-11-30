// UXTHEME.ZDL's export table (UXTHEME: visual styles), in
// libs/uxtheme/exports.def's order (the library checks it).
const w = @import("win32.zig");
const cc = w.cc;

const H = usize; // HTHEME
const HR = i32;
const HDC = w.HDC;
const HWND = w.HWND;
const BOOL = w.BOOL;
const P = ?*anyopaque;
const CP = ?*const anyopaque;
const CW = ?[*:0]const u16;

pub const Api = extern struct {
    slots: usize,

    // UXTHEME
    BeginBufferedAnimation: *const fn (w.HWND, HDC, ?*const w.RECT, u32, CP, CP, ?*HDC, ?*HDC) callconv(cc) H,
    BeginBufferedPaint: *const fn (HDC, ?*const w.RECT, u32, CP, ?*HDC) callconv(cc) H,
    BufferedPaintInit: *const fn () callconv(cc) HR,
    BufferedPaintRenderAnimation: *const fn (w.HWND, HDC) callconv(cc) BOOL,
    BufferedPaintSetAlpha: *const fn (H, ?*const w.RECT, u8) callconv(cc) HR,
    BufferedPaintStopAllAnimations: *const fn (w.HWND) callconv(cc) HR,
    BufferedPaintUnInit: *const fn () callconv(cc) HR,
    DrawThemeBackgroundEx: *const fn (H, HDC, i32, i32, ?*const w.RECT, CP) callconv(cc) HR,
    OpenNcThemeData: *const fn (HWND, CW) callconv(cc) H,
    CloseThemeData: *const fn (H) callconv(cc) HR,
    DrawThemeBackground: *const fn (H, HDC, i32, i32, ?*const w.RECT, ?*const w.RECT) callconv(cc) HR,
    DrawThemeEdge: *const fn (H, HDC, i32, i32, ?*const w.RECT, u32, u32, ?*w.RECT) callconv(cc) HR,
    DrawThemeIcon: *const fn (H, HDC, i32, i32, ?*const w.RECT, usize, i32) callconv(cc) HR,
    DrawThemeParentBackground: *const fn (HWND, HDC, ?*const w.RECT) callconv(cc) HR,
    OpenThemeDataEx: *const fn (HWND, CW, u32) callconv(cc) H,
    DrawThemeText: *const fn (H, HDC, i32, i32, CW, i32, u32, u32, ?*const w.RECT) callconv(cc) HR,
    DrawThemeTextEx: *const fn (H, HDC, i32, i32, CW, i32, u32, ?*w.RECT, CP) callconv(cc) HR,
    EnableThemeDialogTexture: *const fn (HWND, u32) callconv(cc) HR,
    RefreshImmersiveColorPolicyState: *const fn () callconv(cc) void,
    GetIsImmersiveColorUsingHighContrast: *const fn (u32) callconv(cc) bool,
    EndBufferedAnimation: *const fn (H, BOOL) callconv(cc) HR,
    EndBufferedPaint: *const fn (H, BOOL) callconv(cc) HR,
    ShouldAppsUseDarkMode: *const fn () callconv(cc) bool,
    AllowDarkModeForWindow: *const fn (HWND, bool) callconv(cc) bool,
    SetPreferredAppMode: *const fn (u8) callconv(cc) u32,
    AllowDarkModeForApp: *const fn (u8) callconv(cc) u32,
    FlushMenuThemes: *const fn () callconv(cc) void,
    IsDarkModeAllowedForWindow: *const fn (HWND) callconv(cc) bool,
    ShouldSystemUseDarkMode: *const fn () callconv(cc) bool,
    IsDarkModeAllowedForApp: *const fn () callconv(cc) bool,
    GetCurrentThemeName: *const fn (?[*]u16, i32, ?[*]u16, i32, ?[*]u16, i32) callconv(cc) HR,
    GetThemeAppProperties: *const fn () callconv(cc) u32,
    GetThemeBackgroundContentRect: *const fn (H, HDC, i32, i32, ?*const w.RECT, ?*w.RECT) callconv(cc) HR,
    GetThemeBackgroundExtent: *const fn (H, HDC, i32, i32, ?*const w.RECT, ?*w.RECT) callconv(cc) HR,
    GetThemeBool: *const fn (H, i32, i32, i32, ?*BOOL) callconv(cc) HR,
    GetThemeColor: *const fn (H, i32, i32, i32, ?*u32) callconv(cc) HR,
    GetThemeFont: *const fn (H, HDC, i32, i32, i32, P) callconv(cc) HR,
    GetThemeInt: *const fn (H, i32, i32, i32, ?*i32) callconv(cc) HR,
    GetThemeMargins: *const fn (H, HDC, i32, i32, i32, ?*const w.RECT, P) callconv(cc) HR,
    GetThemeMetric: *const fn (H, HDC, i32, i32, i32, ?*i32) callconv(cc) HR,
    GetThemePartSize: *const fn (H, HDC, i32, i32, ?*const w.RECT, i32, ?*w.SIZE) callconv(cc) HR,
    GetThemeSysBool: *const fn (H, i32) callconv(cc) BOOL,
    GetThemeSysColor: *const fn (H, i32) callconv(cc) u32,
    GetThemeSysColorBrush: *const fn (H, i32) callconv(cc) w.HGDIOBJ,
    GetThemeSysFont: *const fn (H, i32, P) callconv(cc) HR,
    GetThemeSysSize: *const fn (H, i32) callconv(cc) i32,
    GetThemeTextExtent: *const fn (H, HDC, i32, i32, CW, i32, u32, ?*const w.RECT, ?*w.RECT) callconv(cc) HR,
    GetThemeTransitionDuration: *const fn (H, i32, i32, i32, i32, ?*u32) callconv(cc) HR,
    GetWindowTheme: *const fn (HWND) callconv(cc) H,
    IsAppThemed: *const fn () callconv(cc) BOOL,
    IsCompositionActive: *const fn () callconv(cc) BOOL,
    IsThemeActive: *const fn () callconv(cc) BOOL,
    IsThemeBackgroundPartiallyTransparent: *const fn (H, i32, i32) callconv(cc) BOOL,
    IsThemeDialogTextureEnabled: *const fn (HWND) callconv(cc) BOOL,
    IsThemePartDefined: *const fn (H, i32, i32) callconv(cc) BOOL,
    OpenThemeData: *const fn (HWND, CW) callconv(cc) H,
    OpenThemeDataForDpi: *const fn (HWND, CW, u32) callconv(cc) H,
    SetThemeAppProperties: *const fn (u32) callconv(cc) void,
    SetWindowTheme: *const fn (HWND, CW, CW) callconv(cc) HR,

    // DWMAPI
    DwmEnableComposition: *const fn (u32) callconv(cc) HR,
    DwmDefWindowProc: *const fn (HWND, u32, usize, isize, ?*isize) callconv(cc) BOOL,
    DwmEnableBlurBehindWindow: *const fn (HWND, CP) callconv(cc) HR,
    DwmExtendFrameIntoClientArea: *const fn (HWND, CP) callconv(cc) HR,
    DwmFlush: *const fn () callconv(cc) HR,
    DwmGetColorizationColor: *const fn (?*u32, ?*BOOL) callconv(cc) HR,
    DwmGetWindowAttribute: *const fn (HWND, u32, P, u32) callconv(cc) HR,
    DwmIsCompositionEnabled: *const fn (?*BOOL) callconv(cc) HR,
    DwmSetWindowAttribute: *const fn (HWND, u32, CP, u32) callconv(cc) HR,
};
