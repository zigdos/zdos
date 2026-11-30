// SHELL.ZDL's export table (SHELL32, MPR's network resources, HTML
// Help), in libs/shell/exports.def's order (the library checks it).
const w = @import("win32.zig");
const cc = w.cc;

const B = w.BOOL;
const D = u32;
const U = w.UINT;
const H = w.HANDLE;
const HWND = w.HWND;
const HR = i32;
const CW = ?[*:0]const u16;
const CA = ?[*:0]const u8;
const PW = ?[*]u16;
const PA = ?[*]u8;
const P = ?*anyopaque;
const CP = ?*const anyopaque;

pub const MAX_PATH = 260;

pub const SHFILEINFOW = extern struct {
    hIcon: H,
    iIcon: i32,
    dwAttributes: D,
    szDisplayName: [MAX_PATH]u16,
    szTypeName: [80]u16,
};

pub const SHFILEINFOA = extern struct {
    hIcon: H,
    iIcon: i32,
    dwAttributes: D,
    szDisplayName: [MAX_PATH]u8,
    szTypeName: [80]u8,
};

pub fn FileOp(comptime C: type) type {
    return extern struct {
        hwnd: HWND,
        wFunc: U,
        pFrom: ?[*]const C,
        pTo: ?[*]const C,
        fFlags: u16,
        fAnyOperationsAborted: B,
        hNameMappings: P,
        lpszProgressTitle: ?[*:0]const C,
    };
}

pub const SHFILEOPSTRUCTW = FileOp(u16);
pub const SHFILEOPSTRUCTA = FileOp(u8);

pub const SHELLEXECUTEINFOW = extern struct {
    cbSize: D,
    fMask: u32,
    hwnd: HWND,
    lpVerb: CW,
    lpFile: CW,
    lpParameters: CW,
    lpDirectory: CW,
    nShow: i32,
    hInstApp: H,
    lpIDList: P,
    lpClass: CW,
    hkeyClass: H,
    dwHotKey: D,
    hIcon: H,
    hProcess: H,
};

pub const BROWSEINFOW = extern struct {
    hwndOwner: HWND,
    pidlRoot: CP,
    pszDisplayName: PW,
    lpszTitle: CW,
    ulFlags: U,
    lpfn: P,
    lParam: w.LPARAM,
    iImage: i32,
};

pub const GUID = w.GUID;

pub const Api = extern struct {
    slots: usize,

    // SHELL32
    SHDefExtractIconA: *const fn (CA, i32, U, ?*H, ?*H, U) callconv(cc) HR,
    SHDefExtractIconW: *const fn (CW, i32, U, ?*H, ?*H, U) callconv(cc) HR,
    Shell_GetImageLists: *const fn (?*usize, ?*usize) callconv(cc) w.BOOL,
    SHCreateStdEnumFmtEtc: *const fn (U, CP, ?*P) callconv(cc) HR,
    ILFree: *const fn (P) callconv(cc) void,
    SHCreateDirectory: *const fn (HWND, CW) callconv(cc) i32,
    SHGetNewLinkInfoW: *const fn (CW, CW, ?[*]u16, ?*B, U) callconv(cc) B,
    CommandLineToArgvW: *const fn (CW, ?*i32) callconv(cc) ?[*]?[*:0]u16,
    DllGetClassObject: *const fn (?*const GUID, ?*const GUID, ?*P) callconv(cc) HR,
    DragAcceptFiles: *const fn (HWND, B) callconv(cc) void,
    DragFinish: *const fn (H) callconv(cc) void,
    DragQueryFileA: *const fn (H, U, PA, U) callconv(cc) U,
    DragQueryFileW: *const fn (H, U, PW, U) callconv(cc) U,
    DragQueryPoint: *const fn (H, ?*w.POINT) callconv(cc) B,
    ExtractIconA: *const fn (H, ?[*:0]const u8, U) callconv(cc) H,
    ExtractIconExA: *const fn (?[*:0]const u8, i32, ?*H, ?*H, U) callconv(cc) U,
    ExtractIconExW: *const fn (CW, i32, ?*H, ?*H, U) callconv(cc) U,
    ExtractIconW: *const fn (H, CW, U) callconv(cc) H,
    FindExecutableA: *const fn (CA, CA, ?[*]u8) callconv(cc) w.HANDLE,
    FindExecutableW: *const fn (CW, CW, ?[*]u16) callconv(cc) w.HANDLE,
    GetCurrentProcessExplicitAppUserModelID: *const fn (?*?[*:0]u16) callconv(cc) HR,
    SHAddToRecentDocs: *const fn (U, ?*const anyopaque) callconv(cc) void,
    SHAppBarMessage: *const fn (D, ?*anyopaque) callconv(cc) usize,
    SHBindToParent: *const fn (?*anyopaque, ?*const GUID, ?*?*anyopaque, ?*?*anyopaque) callconv(cc) i32,
    SHBrowseForFolderA: *const fn (?*anyopaque) callconv(cc) ?*anyopaque,
    SHBrowseForFolderW: *const fn (?*BROWSEINFOW) callconv(cc) P,
    SHChangeNotify: *const fn (i32, U, CP, CP) callconv(cc) void,
    SHCreateDirectoryExW: *const fn (HWND, CW, P) callconv(cc) i32,
    SHCreateItemFromIDList: *const fn (?*const anyopaque, ?*const GUID, ?*?*anyopaque) callconv(cc) HR,
    SHCreateItemFromParsingName: *const fn (CW, P, ?*const GUID, ?*P) callconv(cc) HR,
    SHFileOperationA: *const fn (?*SHFILEOPSTRUCTA) callconv(cc) i32,
    SHFileOperationW: *const fn (?*SHFILEOPSTRUCTW) callconv(cc) i32,
    SHGetDataFromIDListW: *const fn (P, P, i32, ?*anyopaque, i32) callconv(cc) HR,
    SHGetDesktopFolder: *const fn (?*P) callconv(cc) HR,
    SHGetDiskFreeSpaceExA: *const fn (?[*:0]const u8, ?*u64, ?*u64, ?*u64) callconv(cc) B,
    SHGetDiskFreeSpaceExW: *const fn (?[*:0]const u16, ?*u64, ?*u64, ?*u64) callconv(cc) B,
    SHGetFileInfoA: *const fn (CA, D, ?*SHFILEINFOA, U, U) callconv(cc) usize,
    SHGetFileInfoW: *const fn (CW, D, ?*SHFILEINFOW, U, U) callconv(cc) usize,
    SHGetFolderPathA: *const fn (HWND, i32, H, D, PA) callconv(cc) HR,
    SHGetFolderPathEx: *const fn (?*const GUID, D, CW, ?[*]u16, u32) callconv(cc) HR,
    SHGetFolderPathW: *const fn (HWND, i32, H, D, PW) callconv(cc) HR,
    SHGetIDListFromObject: *const fn (?*anyopaque, ?*?*anyopaque) callconv(cc) HR,
    SHGetKnownFolderIDList: *const fn (?*const GUID, u32, H, ?*?*anyopaque) callconv(cc) HR,
    SHGetKnownFolderPath: *const fn (?*const GUID, D, H, ?*?[*:0]u16) callconv(cc) HR,
    SHGetMalloc: *const fn (?*P) callconv(cc) HR,
    SHGetPathFromIDListA: *const fn (CP, PA) callconv(cc) B,
    SHGetPathFromIDListEx: *const fn (CP, PW, D, i32) callconv(cc) B,
    SHGetPathFromIDListW: *const fn (CP, PW) callconv(cc) B,
    SHGetPropertyStoreForWindow: *const fn (HWND, ?*const GUID, ?*P) callconv(cc) HR,
    SHGetSpecialFolderLocation: *const fn (HWND, i32, ?*P) callconv(cc) HR,
    SHGetSpecialFolderPathA: *const fn (HWND, PA, i32, B) callconv(cc) B,
    SHGetSpecialFolderPathW: *const fn (HWND, PW, i32, B) callconv(cc) B,
    SHGetStockIconInfo: *const fn (i32, u32, ?*anyopaque) callconv(cc) HR,
    SHOpenFolderAndSelectItems: *const fn (P, U, ?[*]const P, u32) callconv(cc) HR,
    SHParseDisplayName: *const fn (CW, P, ?*P, u32, ?*u32) callconv(cc) HR,
    SetCurrentProcessExplicitAppUserModelID: *const fn (CW) callconv(cc) HR,
    ShellAboutA: *const fn (HWND, ?[*:0]const u8, ?[*:0]const u8, usize) callconv(cc) i32,
    ShellAboutW: *const fn (HWND, ?[*:0]const u16, ?[*:0]const u16, usize) callconv(cc) i32,
    ShellExecuteA: *const fn (HWND, CA, CA, CA, CA, i32) callconv(cc) H,
    ShellExecuteExA: *const fn (?*anyopaque) callconv(cc) B,
    ShellExecuteExW: *const fn (?*SHELLEXECUTEINFOW) callconv(cc) B,
    ShellExecuteW: *const fn (HWND, CW, CW, CW, CW, i32) callconv(cc) H,
    Shell_NotifyIconA: *const fn (D, ?*anyopaque) callconv(cc) B,
    Shell_NotifyIconGetRect: *const fn (?*const anyopaque, ?*anyopaque) callconv(cc) HR,
    Shell_NotifyIconW: *const fn (D, ?*anyopaque) callconv(cc) B,
    IsUserAnAdmin: *const fn () callconv(cc) w.BOOL,
    SHGetImageList: *const fn (i32, ?*const anyopaque, ?*?*anyopaque) callconv(cc) HR,

    // MPR
    WNetAddConnection2A: *const fn (?*anyopaque, ?[*:0]const u8, ?[*:0]const u8, u32) callconv(cc) u32,
    WNetAddConnection2W: *const fn (P, CW, CW, D) callconv(cc) D,
    WNetAddConnection3W: *const fn (HWND, ?*anyopaque, ?[*:0]const u16, ?[*:0]const u16, u32) callconv(cc) u32,
    WNetCancelConnection2A: *const fn (?[*:0]const u8, u32, B) callconv(cc) u32,
    WNetCancelConnection2W: *const fn (CW, D, B) callconv(cc) D,
    WNetCloseEnum: *const fn (H) callconv(cc) D,
    WNetEnumResourceA: *const fn (H, ?*D, P, ?*D) callconv(cc) D,
    WNetEnumResourceW: *const fn (H, ?*D, P, ?*D) callconv(cc) D,
    WNetGetConnectionA: *const fn (?[*:0]const u8, ?[*]u8, ?*u32) callconv(cc) u32,
    WNetGetConnectionW: *const fn (?[*:0]const u16, ?[*]u16, ?*u32) callconv(cc) u32,
    WNetGetResourceInformationA: *const fn (?*anyopaque, ?*anyopaque, ?*u32, ?*?[*]u8) callconv(cc) u32,
    WNetGetResourceInformationW: *const fn (P, P, ?*D, ?*PW) callconv(cc) D,
    WNetGetResourceParentA: *const fn (?*anyopaque, ?*anyopaque, ?*u32) callconv(cc) u32,
    WNetGetResourceParentW: *const fn (P, P, ?*D) callconv(cc) D,
    WNetGetUniversalNameA: *const fn (?[*:0]const u8, u32, ?*anyopaque, ?*u32) callconv(cc) u32,
    WNetGetUniversalNameW: *const fn (?[*:0]const u16, u32, ?*anyopaque, ?*u32) callconv(cc) u32,
    WNetGetUserW: *const fn (?[*:0]const u16, ?[*]u16, ?*u32) callconv(cc) u32,
    WNetOpenEnumA: *const fn (D, D, D, P, ?*H) callconv(cc) D,
    WNetOpenEnumW: *const fn (D, D, D, P, ?*H) callconv(cc) D,

    // HHCTRL
    HtmlHelpA: *const fn (HWND, CA, U, usize) callconv(cc) HWND,
    HtmlHelpW: *const fn (HWND, CW, U, usize) callconv(cc) HWND,

    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    FileIconInit: *const fn (w.BOOL) callconv(cc) w.BOOL,
};
