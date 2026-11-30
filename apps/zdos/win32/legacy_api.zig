// LEGACY.ZDL's export table (rarely used and outdated calls: TAPI32,
// USER32's DDE and WinHelp, KERNEL32's 16-bit era files, GDI32's old
// metafiles) in libs/legacy/exports.def's order.
// The library checks it; Windows' programs reach them through
// KERNEL, USER and GDI.
const w = @import("win32.zig");
const cc = w.cc;

const B = w.BOOL;
const BOOL = w.BOOL;
const D = w.DWORD;
const DWORD = w.DWORD;
const UINT = w.UINT;
const H = w.HANDLE;
const HWND = w.HWND;
const HDC = w.HDC;
const HGDIOBJ = w.HGDIOBJ;
const LPARAM = w.LPARAM;
const PV = ?*anyopaque;
const CA = ?[*:0]const u8;
const CW = ?[*:0]const u16;

pub const Api = extern struct {
    slots: usize,

    // TAPI32
    lineAnswer: *const fn (usize, CA, D) callconv(cc) D,
    lineClose: *const fn (usize) callconv(cc) D,
    lineDeallocateCall: *const fn (usize) callconv(cc) D,
    lineDrop: *const fn (usize, CA, D) callconv(cc) D,
    lineGetCallStatus: *const fn (usize, PV) callconv(cc) D,
    lineGetDevCaps: *const fn (usize, D, D, D, PV) callconv(cc) D,
    lineGetDevCapsA: *const fn (usize, D, D, D, PV) callconv(cc) D,
    lineGetDevCapsW: *const fn (usize, D, D, D, PV) callconv(cc) D,
    lineGetID: *const fn (usize, D, usize, D, PV, CA) callconv(cc) D,
    lineGetIDA: *const fn (usize, D, usize, D, PV, CA) callconv(cc) D,
    lineGetIDW: *const fn (usize, D, usize, D, PV, CW) callconv(cc) D,
    lineInitialize: *const fn (?*usize, H, PV, CA, ?*D) callconv(cc) D,
    lineInitializeExA: *const fn (?*usize, H, PV, CA, ?*D, ?*D, PV) callconv(cc) D,
    lineInitializeExW: *const fn (?*usize, H, PV, CW, ?*D, ?*D, PV) callconv(cc) D,
    lineMakeCall: *const fn (usize, ?*usize, CA, D, PV) callconv(cc) D,
    lineMakeCallA: *const fn (usize, ?*usize, CA, D, PV) callconv(cc) D,
    lineMakeCallW: *const fn (usize, ?*usize, CW, D, PV) callconv(cc) D,
    lineNegotiateAPIVersion: *const fn (usize, D, D, D, ?*D, PV) callconv(cc) D,
    lineOpen: *const fn (usize, D, ?*usize, D, D, usize, D, D, PV) callconv(cc) D,
    lineOpenA: *const fn (usize, D, ?*usize, D, D, usize, D, D, PV) callconv(cc) D,
    lineOpenW: *const fn (usize, D, ?*usize, D, D, usize, D, D, PV) callconv(cc) D,
    lineShutdown: *const fn (usize) callconv(cc) D,
    lineTranslateAddress: *const fn (usize, D, D, CA, D, D, PV) callconv(cc) D,
    lineTranslateAddressA: *const fn (usize, D, D, CA, D, D, PV) callconv(cc) D,
    lineTranslateAddressW: *const fn (usize, D, D, CW, D, D, PV) callconv(cc) D,

    // USER32
    DdeAbandonTransaction: *const fn (DWORD, usize, DWORD) callconv(cc) BOOL,
    DdeAccessData: *const fn (usize, ?*DWORD) callconv(cc) ?*u8,
    DdeClientTransaction: *const fn (?*const u8, DWORD, usize, usize, UINT, UINT, DWORD, ?*DWORD) callconv(cc) usize,
    DdeCmpStringHandles: *const fn (usize, usize) callconv(cc) i32,
    DdeConnect: *const fn (DWORD, usize, usize, ?*const anyopaque) callconv(cc) usize,
    DdeConnectList: *const fn (DWORD, usize, usize, usize, ?*const anyopaque) callconv(cc) usize,
    DdeCreateDataHandle: *const fn (DWORD, ?[*]const u8, DWORD, DWORD, usize, UINT, UINT) callconv(cc) usize,
    DdeCreateStringHandleA: *const fn (DWORD, ?[*:0]const u8, i32) callconv(cc) usize,
    DdeCreateStringHandleW: *const fn (DWORD, ?[*:0]const u16, i32) callconv(cc) usize,
    DdeDisconnect: *const fn (usize) callconv(cc) BOOL,
    DdeDisconnectList: *const fn (usize) callconv(cc) BOOL,
    DdeEnableCallback: *const fn (DWORD, usize, UINT) callconv(cc) BOOL,
    DdeFreeDataHandle: *const fn (usize) callconv(cc) BOOL,
    DdeFreeStringHandle: *const fn (DWORD, usize) callconv(cc) BOOL,
    DdeGetData: *const fn (usize, ?[*]u8, DWORD, DWORD) callconv(cc) DWORD,
    DdeGetLastError: *const fn (DWORD) callconv(cc) u32,
    DdeInitializeA: *const fn (?*DWORD, ?*const anyopaque, DWORD, DWORD) callconv(cc) u32,
    DdeInitializeW: *const fn (?*DWORD, ?*const anyopaque, DWORD, DWORD) callconv(cc) u32,
    DdeKeepStringHandle: *const fn (DWORD, usize) callconv(cc) BOOL,
    DdeNameService: *const fn (DWORD, usize, usize, UINT) callconv(cc) usize,
    DdePostAdvise: *const fn (DWORD, usize, usize) callconv(cc) BOOL,
    DdeQueryConvInfo: *const fn (usize, DWORD, ?*anyopaque) callconv(cc) UINT,
    DdeQueryNextServer: *const fn (usize, usize) callconv(cc) usize,
    DdeQueryStringA: *const fn (DWORD, usize, ?[*]u8, DWORD, i32) callconv(cc) DWORD,
    DdeQueryStringW: *const fn (DWORD, usize, ?[*]u16, DWORD, i32) callconv(cc) DWORD,
    DdeSetUserHandle: *const fn (usize, DWORD, usize) callconv(cc) BOOL,
    DdeUnaccessData: *const fn (usize) callconv(cc) BOOL,
    DdeUninitialize: *const fn (DWORD) callconv(cc) BOOL,
    FreeDDElParam: *const fn (UINT, LPARAM) callconv(cc) BOOL,
    PackDDElParam: *const fn (UINT, usize, usize) callconv(cc) LPARAM,
    ReuseDDElParam: *const fn (LPARAM, UINT, UINT, usize, usize) callconv(cc) LPARAM,
    UnpackDDElParam: *const fn (UINT, LPARAM, ?*usize, ?*usize) callconv(cc) BOOL,
    WinHelpA: *const fn (HWND, ?[*:0]const u8, UINT, usize) callconv(cc) BOOL,
    WinHelpW: *const fn (HWND, ?[*:0]const u16, UINT, usize) callconv(cc) BOOL,

    // KERNEL32
    OpenFile: *const fn (CA, PV, u32) callconv(cc) i32,
    _hread: *const fn (i32, PV, i32) callconv(cc) i32,
    _hwrite: *const fn (i32, ?*const anyopaque, i32) callconv(cc) i32,
    _lclose: *const fn (i32) callconv(cc) i32,
    _lcreat: *const fn (CA, i32) callconv(cc) i32,
    _llseek: *const fn (i32, i32, i32) callconv(cc) i32,
    _lopen: *const fn (CA, i32) callconv(cc) i32,
    _lread: *const fn (i32, PV, u32) callconv(cc) u32,
    _lwrite: *const fn (i32, ?*const anyopaque, u32) callconv(cc) u32,

    // GDI32
    CloseMetaFile: *const fn (HDC) callconv(cc) HGDIOBJ,
    CopyMetaFileA: *const fn (HGDIOBJ, ?[*:0]const u8) callconv(cc) HGDIOBJ,
    CopyMetaFileW: *const fn (HGDIOBJ, ?[*:0]const u16) callconv(cc) HGDIOBJ,
    CreateMetaFileA: *const fn (?[*:0]const u8) callconv(cc) HDC,
    CreateMetaFileW: *const fn (?[*:0]const u16) callconv(cc) HDC,
    DeleteMetaFile: *const fn (HGDIOBJ) callconv(cc) BOOL,
    EnumMetaFile: *const fn (HDC, HGDIOBJ, ?*const anyopaque, isize) callconv(cc) BOOL,
    GetMetaFileA: *const fn (?[*:0]const u8) callconv(cc) HGDIOBJ,
    GetMetaFileBitsEx: *const fn (HGDIOBJ, u32, ?*anyopaque) callconv(cc) u32,
    GetMetaFileW: *const fn (?[*:0]const u16) callconv(cc) HGDIOBJ,
    PlayMetaFile: *const fn (HDC, HGDIOBJ) callconv(cc) BOOL,
    PlayMetaFileRecord: *const fn (HDC, ?*anyopaque, ?*const anyopaque, UINT) callconv(cc) BOOL,
    SetMetaFileBitsEx: *const fn (u32, ?*const anyopaque) callconv(cc) HGDIOBJ,
};
