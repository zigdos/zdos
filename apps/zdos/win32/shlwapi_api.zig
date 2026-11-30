// SHLWAPI.ZDL's export table (SHLWAPI: paths, strings, the registry
// in one call, associations, colours, URLs), in
// libs/shlwapi/exports.def's order (the library checks it).
const w = @import("win32.zig");
const cc = w.cc;
const BOOL = w.BOOL;
const UINT = w.UINT;
const HR = i32;
const HKEY = usize;
pub fn PARSEDURL(comptime T: type) type {
    return extern struct { cbSize: u32, pszProtocol: ?[*]const T, cchProtocol: u32, pszSuffix: ?[*]const T, cchSuffix: u32, nScheme: u32 };
}

pub const GUID = w.GUID;
pub const QITAB = extern struct { piid: ?*const GUID, dwOffset: u32 };

pub const Api = extern struct {
    slots: usize,

    // SHLWAPI
    ParseURLA: *const fn (?[*:0]const u8, ?*PARSEDURL(u8)) callconv(cc) HR,
    ParseURLW: *const fn (?[*:0]const u16, ?*PARSEDURL(u16)) callconv(cc) HR,
    StrCmpCA: *const fn (?[*:0]const u8, ?[*:0]const u8) callconv(cc) i32,
    StrCmpCW: *const fn (?[*:0]const u16, ?[*:0]const u16) callconv(cc) i32,
    StrCmpICA: *const fn (?[*:0]const u8, ?[*:0]const u8) callconv(cc) i32,
    StrCmpICW: *const fn (?[*:0]const u16, ?[*:0]const u16) callconv(cc) i32,
    SHAnsiToUnicode: *const fn (?[*:0]const u8, ?[*]u16, i32) callconv(cc) i32,
    SHUnicodeToAnsi: *const fn (?[*:0]const u16, ?[*]u8, i32) callconv(cc) i32,
    QISearch: *const fn (?*anyopaque, ?[*]const QITAB, ?*const GUID, ?*?*anyopaque) callconv(cc) HR,
    IsOS: *const fn (u32) callconv(cc) BOOL,
    SHLoadIndirectString: *const fn (?[*:0]const u16, ?[*]u16, u32, ?*anyopaque) callconv(cc) HR,
    AssocQueryStringW: *const fn (u32, u32, ?[*:0]const u16, ?[*:0]const u16, ?[*]u16, ?*u32) callconv(cc) HR,
    ChrCmpIW: *const fn (u16, u16) callconv(cc) BOOL,
    ColorAdjustLuma: *const fn (u32, i32, BOOL) callconv(cc) u32,
    ColorHLSToRGB: *const fn (u16, u16, u16) callconv(cc) u32,
    ColorRGBToHLS: *const fn (u32, ?*u16, ?*u16, ?*u16) callconv(cc) void,
    GetMenuPosFromID: *const fn (w.HANDLE, UINT) callconv(cc) i32,
    HashData: *const fn (?[*]const u8, u32, ?[*]u8, u32) callconv(cc) HR,
    PathAddBackslashA: *const fn (?[*:0]u8) callconv(cc) ?[*:0]u8,
    PathAddBackslashW: *const fn (?[*:0]u16) callconv(cc) ?[*:0]u16,
    PathAddExtensionW: *const fn (?[*:0]u16, ?[*:0]const u16) callconv(cc) BOOL,
    PathAppendA: *const fn (?[*:0]u8, ?[*:0]const u8) callconv(cc) BOOL,
    PathAppendW: *const fn (?[*:0]u16, ?[*:0]const u16) callconv(cc) BOOL,
    PathBuildRootW: *const fn (?[*]u16, i32) callconv(cc) ?[*]u16,
    PathCanonicalizeA: *const fn (?[*]u8, ?[*:0]const u8) callconv(cc) BOOL,
    PathCanonicalizeW: *const fn (?[*]u16, ?[*:0]const u16) callconv(cc) BOOL,
    PathCombineA: *const fn (?[*]u8, ?[*:0]const u8, ?[*:0]const u8) callconv(cc) ?[*]u8,
    PathCombineW: *const fn (?[*]u16, ?[*:0]const u16, ?[*:0]const u16) callconv(cc) ?[*]u16,
    PathCommonPrefixW: *const fn (?[*:0]const u16, ?[*:0]const u16, ?[*]u16) callconv(cc) i32,
    PathCompactPathExW: *const fn (?[*]u16, ?[*:0]const u16, u32, u32) callconv(cc) BOOL,
    PathCreateFromUrlW: *const fn (?[*:0]const u16, ?[*]u16, ?*u32, u32) callconv(cc) i32,
    PathFileExistsA: *const fn (?[*:0]const u8) callconv(cc) BOOL,
    PathFileExistsW: *const fn (?[*:0]const u16) callconv(cc) BOOL,
    PathFindExtensionA: *const fn (?[*:0]const u8) callconv(cc) ?[*:0]const u8,
    PathFindExtensionW: *const fn (?[*:0]const u16) callconv(cc) ?[*:0]const u16,
    PathFindFileNameA: *const fn (?[*:0]const u8) callconv(cc) ?[*:0]const u8,
    PathFindFileNameW: *const fn (?[*:0]const u16) callconv(cc) ?[*:0]const u16,
    PathFindNextComponentW: *const fn (?[*:0]const u16) callconv(cc) ?[*:0]const u16,
    PathFindOnPathW: *const fn (?[*:0]u16, ?*const anyopaque) callconv(cc) BOOL,
    PathGetArgsW: *const fn (?[*:0]const u16) callconv(cc) ?[*:0]const u16,
    PathGetDriveNumberW: *const fn (?[*:0]const u16) callconv(cc) i32,
    PathIsDirectoryA: *const fn (?[*:0]const u8) callconv(cc) BOOL,
    PathIsDirectoryEmptyW: *const fn (?[*:0]const u16) callconv(cc) BOOL,
    PathIsDirectoryW: *const fn (?[*:0]const u16) callconv(cc) BOOL,
    PathIsNetworkPathW: *const fn (?[*:0]const u16) callconv(cc) BOOL,
    PathIsPrefixW: *const fn (?[*:0]const u16, ?[*:0]const u16) callconv(cc) BOOL,
    PathIsRelativeA: *const fn (?[*:0]const u8) callconv(cc) BOOL,
    PathIsRelativeW: *const fn (?[*:0]const u16) callconv(cc) BOOL,
    PathIsRootA: *const fn (?[*:0]const u8) callconv(cc) BOOL,
    PathIsRootW: *const fn (?[*:0]const u16) callconv(cc) BOOL,
    PathIsSameRootW: *const fn (?[*:0]const u16, ?[*:0]const u16) callconv(cc) BOOL,
    PathIsUNCW: *const fn (?[*:0]const u16) callconv(cc) BOOL,
    PathIsURLW: *const fn (?[*:0]const u16) callconv(cc) BOOL,
    PathMatchSpecA: *const fn (?[*:0]const u8, ?[*:0]const u8) callconv(cc) BOOL,
    PathMatchSpecW: *const fn (?[*:0]const u16, ?[*:0]const u16) callconv(cc) BOOL,
    PathQuoteSpacesW: *const fn (?[*:0]u16) callconv(cc) BOOL,
    PathRelativePathToW: *const fn (?[*]u16, ?[*:0]const u16, u32, ?[*:0]const u16, u32) callconv(cc) BOOL,
    PathRemoveArgsW: *const fn (?[*:0]u16) callconv(cc) void,
    PathRemoveBackslashA: *const fn (?[*:0]u8) callconv(cc) ?[*:0]u8,
    PathRemoveBackslashW: *const fn (?[*:0]u16) callconv(cc) ?[*:0]u16,
    PathRemoveBlanksW: *const fn (?[*:0]u16) callconv(cc) void,
    PathRemoveExtensionA: *const fn (?[*:0]u8) callconv(cc) void,
    PathRemoveExtensionW: *const fn (?[*:0]u16) callconv(cc) void,
    PathRemoveFileSpecA: *const fn (?[*:0]u8) callconv(cc) BOOL,
    PathRemoveFileSpecW: *const fn (?[*:0]u16) callconv(cc) BOOL,
    PathRenameExtensionA: *const fn (?[*:0]u8, ?[*:0]const u8) callconv(cc) BOOL,
    PathRenameExtensionW: *const fn (?[*:0]u16, ?[*:0]const u16) callconv(cc) BOOL,
    PathSkipRootW: *const fn (?[*:0]const u16) callconv(cc) ?[*:0]const u16,
    PathStripPathA: *const fn (?[*:0]u8) callconv(cc) void,
    PathStripPathW: *const fn (?[*:0]u16) callconv(cc) void,
    PathStripToRootW: *const fn (?[*:0]u16) callconv(cc) BOOL,
    PathUnquoteSpacesW: *const fn (?[*:0]u16) callconv(cc) BOOL,
    SHAutoComplete: *const fn (w.HWND, u32) callconv(cc) HR,
    SHCreateStreamOnFileEx: *const fn (?[*:0]const u16, u32, u32, BOOL, ?*anyopaque, ?*?*anyopaque) callconv(cc) HR,
    SHCreateStreamOnFileW: *const fn (?[*:0]const u16, u32, ?*?*anyopaque) callconv(cc) HR,
    SHDeleteKeyW: *const fn (HKEY, ?[*:0]const u16) callconv(cc) i32,
    SHDeleteValueW: *const fn (HKEY, ?[*:0]const u16, ?[*:0]const u16) callconv(cc) i32,
    SHGetValueA: *const fn (HKEY, ?[*:0]const u8, ?[*:0]const u8, ?*u32, ?*anyopaque, ?*u32) callconv(cc) i32,
    SHGetValueW: *const fn (HKEY, ?[*:0]const u16, ?[*:0]const u16, ?*u32, ?*anyopaque, ?*u32) callconv(cc) i32,
    SHQueryValueExW: *const fn (HKEY, ?[*:0]const u16, ?*u32, ?*u32, ?*anyopaque, ?*u32) callconv(cc) i32,
    SHRegGetValueW: *const fn (HKEY, ?[*:0]const u16, ?[*:0]const u16, u32, ?*u32, ?*anyopaque, ?*u32) callconv(cc) i32,
    SHSetValueW: *const fn (HKEY, ?[*:0]const u16, ?[*:0]const u16, u32, ?*const anyopaque, u32) callconv(cc) i32,
    SHStrDupA: *const fn (?[*:0]const u8, ?*?[*:0]u16) callconv(cc) i32,
    SHStrDupW: *const fn (?[*:0]const u16, ?*?[*:0]u16) callconv(cc) i32,
    StrCSpnA: *const fn (?[*:0]const u8, ?[*:0]const u8) callconv(cc) i32,
    StrCSpnW: *const fn (?[*:0]const u16, ?[*:0]const u16) callconv(cc) i32,
    StrCatBuffW: *const fn (?[*:0]u16, ?[*:0]const u16, i32) callconv(cc) ?[*:0]u16,
    StrCatW: *const fn (?[*:0]u16, ?[*:0]const u16) callconv(cc) ?[*:0]u16,
    StrChrA: *const fn (?[*:0]const u8, u16) callconv(cc) ?[*:0]const u8,
    StrChrIA: *const fn (?[*:0]const u8, u16) callconv(cc) ?[*:0]const u8,
    StrChrIW: *const fn (?[*:0]const u16, u16) callconv(cc) ?[*:0]const u16,
    StrChrW: *const fn (?[*:0]const u16, u16) callconv(cc) ?[*:0]const u16,
    StrCmpIW: *const fn (?[*:0]const u16, ?[*:0]const u16) callconv(cc) i32,
    StrCmpLogicalW: *const fn (?[*:0]const u16, ?[*:0]const u16) callconv(cc) i32,
    StrCmpNA: *const fn (?[*:0]const u8, ?[*:0]const u8, i32) callconv(cc) i32,
    StrCmpNIA: *const fn (?[*:0]const u8, ?[*:0]const u8, i32) callconv(cc) i32,
    StrCmpNIW: *const fn (?[*:0]const u16, ?[*:0]const u16, i32) callconv(cc) i32,
    StrCmpNW: *const fn (?[*:0]const u16, ?[*:0]const u16, i32) callconv(cc) i32,
    StrCmpW: *const fn (?[*:0]const u16, ?[*:0]const u16) callconv(cc) i32,
    StrCpyNW: *const fn (?[*]u16, ?[*:0]const u16, i32) callconv(cc) ?[*]u16,
    StrCpyW: *const fn (?[*]u16, ?[*:0]const u16) callconv(cc) ?[*]u16,
    StrDupA: *const fn (?[*:0]const u8) callconv(cc) ?[*:0]u8,
    StrDupW: *const fn (?[*:0]const u16) callconv(cc) ?[*:0]u16,
    StrFormatByteSize64A: *const fn (i64, ?[*]u8, u32) callconv(cc) ?[*]u8,
    StrFormatByteSizeEx: *const fn (u64, u32, ?[*]u16, u32) callconv(cc) i32,
    StrFormatByteSizeW: *const fn (i64, ?[*]u16, u32) callconv(cc) ?[*]u16,
    StrFormatKBSizeW: *const fn (i64, ?[*]u16, u32) callconv(cc) ?[*]u16,
    StrIsIntlEqualW: *const fn (BOOL, ?[*:0]const u16, ?[*:0]const u16, i32) callconv(cc) BOOL,
    StrNCatW: *const fn (?[*:0]u16, ?[*:0]const u16, i32) callconv(cc) ?[*:0]u16,
    StrPBrkW: *const fn (?[*:0]const u16, ?[*:0]const u16) callconv(cc) ?[*:0]const u16,
    StrRChrIW: *const fn (?[*:0]const u16, ?[*:0]const u16, u16) callconv(cc) ?[*:0]const u16,
    StrRChrW: *const fn (?[*:0]const u16, ?[*:0]const u16, u16) callconv(cc) ?[*:0]const u16,
    StrRetToBufW: *const fn (?*anyopaque, ?*const anyopaque, ?[*]u16, u32) callconv(cc) i32,
    StrRetToStrW: *const fn (?*anyopaque, ?*const anyopaque, ?*?[*:0]u16) callconv(cc) i32,
    StrSpnA: *const fn (?[*:0]const u8, ?[*:0]const u8) callconv(cc) i32,
    StrSpnW: *const fn (?[*:0]const u16, ?[*:0]const u16) callconv(cc) i32,
    StrStrA: *const fn (?[*:0]const u8, ?[*:0]const u8) callconv(cc) ?[*:0]const u8,
    StrStrIA: *const fn (?[*:0]const u8, ?[*:0]const u8) callconv(cc) ?[*:0]const u8,
    StrStrIW: *const fn (?[*:0]const u16, ?[*:0]const u16) callconv(cc) ?[*:0]const u16,
    StrStrW: *const fn (?[*:0]const u16, ?[*:0]const u16) callconv(cc) ?[*:0]const u16,
    StrToInt64ExW: *const fn (?[*:0]const u16, u32, ?*i64) callconv(cc) BOOL,
    StrToIntA: *const fn (?[*:0]const u8) callconv(cc) i32,
    StrToIntExA: *const fn (?[*:0]const u8, u32, ?*i32) callconv(cc) BOOL,
    StrToIntExW: *const fn (?[*:0]const u16, u32, ?*i32) callconv(cc) BOOL,
    StrToIntW: *const fn (?[*:0]const u16) callconv(cc) i32,
    StrTrimA: *const fn (?[*:0]u8, ?[*:0]const u8) callconv(cc) BOOL,
    StrTrimW: *const fn (?[*:0]u16, ?[*:0]const u16) callconv(cc) BOOL,
    UrlCreateFromPathW: *const fn (?[*:0]const u16, ?[*]u16, ?*u32, u32) callconv(cc) i32,
    UrlEscapeW: *const fn (?[*:0]const u16, ?[*]u16, ?*u32, u32) callconv(cc) HR,
    UrlIsW: *const fn (?[*:0]const u16, u32) callconv(cc) BOOL,
    UrlUnescapeW: *const fn (?[*:0]u16, ?[*]u16, ?*u32, u32) callconv(cc) HR,
    wnsprintfA: *const fn () callconv(.naked) void,
    wnsprintfW: *const fn () callconv(.naked) void,
    wvnsprintfA: *const fn ([*]u8, i32, [*:0]const u8, ?*const anyopaque) callconv(cc) i32,
    wvnsprintfW: *const fn ([*]u16, i32, [*:0]const u16, ?*const anyopaque) callconv(cc) i32,

    // SHCORE
    GetDpiForMonitor: *const fn (usize, u32, ?*UINT, ?*UINT) callconv(cc) HR,
    GetProcessDpiAwareness: *const fn (usize, ?*u32) callconv(cc) HR,
    GetScaleFactorForMonitor: *const fn (usize, ?*u32) callconv(cc) HR,
    SetProcessDpiAwareness: *const fn (u32) callconv(cc) HR,

    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    // ZDOS's own (no Windows DLL exports these)
    StrCmpA: *const fn (?[*:0]const u8, ?[*:0]const u8) callconv(cc) i32,
    StrCmpIA: *const fn (?[*:0]const u8, ?[*:0]const u8) callconv(cc) i32,
};
