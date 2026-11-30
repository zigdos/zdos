// COMDLG.ZDL's export table (COMDLG32: the common dialogs), in
// libs/comdlg/exports.def's order (the library checks it).
const w = @import("win32.zig");
const cc = w.cc;

const P = ?*anyopaque;

pub const Api = extern struct {
    slots: usize,

    // COMDLG32
    ChooseColorA: *const fn (P) callconv(cc) w.BOOL,
    ChooseColorW: *const fn (P) callconv(cc) w.BOOL,
    ChooseFontA: *const fn (P) callconv(cc) w.BOOL,
    ChooseFontW: *const fn (P) callconv(cc) w.BOOL,
    CommDlgExtendedError: *const fn () callconv(cc) u32,
    FindTextA: *const fn (?*anyopaque) callconv(cc) w.HWND,
    FindTextW: *const fn (?*anyopaque) callconv(cc) w.HWND,
    GetFileTitleA: *const fn (?[*:0]const u8, ?[*]u8, u16) callconv(cc) i16,
    GetFileTitleW: *const fn (?[*:0]const u16, ?[*]u16, u16) callconv(cc) i16,
    GetOpenFileNameA: *const fn (P) callconv(cc) w.BOOL,
    GetOpenFileNameW: *const fn (P) callconv(cc) w.BOOL,
    GetSaveFileNameA: *const fn (P) callconv(cc) w.BOOL,
    GetSaveFileNameW: *const fn (P) callconv(cc) w.BOOL,
    PageSetupDlgW: *const fn (P) callconv(cc) w.BOOL,
    PrintDlgA: *const fn (P) callconv(cc) w.BOOL,
    // the Windows 2000 print dialog (cancelled)
    PrintDlgExW: *const fn (P) callconv(cc) i32,
    PrintDlgW: *const fn (P) callconv(cc) w.BOOL,
    ReplaceTextA: *const fn (?*anyopaque) callconv(cc) w.HWND,
    ReplaceTextW: *const fn (?*anyopaque) callconv(cc) w.HWND,
};
