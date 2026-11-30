// COMCTL.ZDL's export table, in libs/comctl/exports.def's order;
// the library checks it.
const w = @import("win32.zig");
const cc = w.cc;
const HWND = w.HWND;
const HANDLE = w.HANDLE;
const BOOL = w.BOOL;
const UINT = w.UINT;
const WPARAM = w.WPARAM;
const LPARAM = w.LPARAM;
const LRESULT = w.LRESULT;

pub const INITCOMMONCONTROLSEX = extern struct { dwSize: u32, dwICC: u32 };
pub const IMAGEINFO = extern struct { hbmImage: w.HANDLE, hbmMask: w.HANDLE, Unused1: i32, Unused2: i32, rcImage: w.RECT };

pub const COLORMAP = extern struct { from: w.COLORREF, to: w.COLORREF };

// IMAGELISTDRAWPARAMS: size, list, image, DC, place, size, the
// image's offset, colours, style, ROP, state, frame, effect
pub const IMAGELISTDRAWPARAMS = extern struct { cbSize: u32, himl: usize, i: i32, hdcDst: w.HDC, x: i32, y: i32, cx: i32, cy: i32, xBitmap: i32, yBitmap: i32, rgbBk: w.COLORREF, rgbFg: w.COLORREF, fStyle: u32, dwRop: u32, fState: u32 = 0, Frame: u32 = 0, crEffect: w.COLORREF = 0 };

pub const Api = extern struct {
    slots: usize,

    // COMCTL32
    CreateStatusWindowA: *const fn (i32, ?[*:0]const u8, w.HWND, w.UINT) callconv(cc) w.HWND,
    CreateMappedBitmap: *const fn (HANDLE, isize, UINT, ?[*]const COLORMAP, i32) callconv(cc) HANDLE,
    CreateUpDownControl: *const fn (u32, i32, i32, i32, i32, HWND, i32, usize, HWND, i32, i32, i32) callconv(cc) HWND,
    InitCommonControls: *const fn () callconv(cc) void,
    CreatePropertySheetPageA: *const fn (?*const anyopaque) callconv(cc) usize,
    CreatePropertySheetPageW: *const fn (?*const anyopaque) callconv(cc) usize,
    CreateStatusWindowW: *const fn (i32, ?[*:0]const u16, w.HWND, w.UINT) callconv(cc) w.HWND,
    CreateToolbarEx: *const fn (w.HWND, u32, w.UINT, i32, w.HANDLE, usize, ?*const anyopaque, i32, i32, i32, i32, i32, w.UINT) callconv(cc) w.HWND,
    DestroyPropertySheetPage: *const fn (usize) callconv(cc) w.BOOL,
    DllGetVersion: *const fn (?*w.DLLVERSIONINFO) callconv(cc) i32,
    FlatSB_EnableScrollBar: *const fn (w.HWND, i32, w.UINT) callconv(cc) w.BOOL,
    FlatSB_GetScrollInfo: *const fn (w.HWND, i32, ?*w.SCROLLINFO) callconv(cc) w.BOOL,
    FlatSB_GetScrollPos: *const fn (w.HWND, i32) callconv(cc) i32,
    FlatSB_GetScrollProp: *const fn (w.HWND, i32, ?*i32) callconv(cc) w.BOOL,
    FlatSB_GetScrollPropPtr: *const fn (w.HWND, i32, ?*usize) callconv(cc) w.BOOL,
    FlatSB_GetScrollRange: *const fn (w.HWND, i32, ?*i32, ?*i32) callconv(cc) w.BOOL,
    FlatSB_SetScrollInfo: *const fn (w.HWND, i32, ?*const w.SCROLLINFO, w.BOOL) callconv(cc) i32,
    FlatSB_SetScrollPos: *const fn (w.HWND, i32, i32, w.BOOL) callconv(cc) i32,
    FlatSB_SetScrollProp: *const fn (w.HWND, w.UINT, isize, w.BOOL) callconv(cc) w.BOOL,
    FlatSB_SetScrollRange: *const fn (w.HWND, i32, i32, i32, w.BOOL) callconv(cc) i32,
    FlatSB_ShowScrollBar: *const fn (w.HWND, i32, w.BOOL) callconv(cc) w.BOOL,
    HIMAGELIST_QueryInterface: *const fn (usize, ?*const anyopaque, ?*?*anyopaque) callconv(cc) i32,
    ImageList_Add: *const fn (usize, w.HANDLE, w.HANDLE) callconv(cc) i32,
    ImageList_AddMasked: *const fn (usize, w.HANDLE, w.COLORREF) callconv(cc) i32,
    ImageList_BeginDrag: *const fn (usize, i32, i32, i32) callconv(cc) BOOL,
    ImageList_CoCreateInstance: *const fn (?*const anyopaque, ?*anyopaque, ?*const anyopaque, ?*?*anyopaque) callconv(cc) i32,
    ImageList_Copy: *const fn (usize, i32, usize, i32, w.UINT) callconv(cc) w.BOOL,
    ImageList_Create: *const fn (i32, i32, w.UINT, i32, i32) callconv(cc) usize,
    ImageList_Destroy: *const fn (usize) callconv(cc) w.BOOL,
    ImageList_DragEnter: *const fn (HWND, i32, i32) callconv(cc) BOOL,
    ImageList_DragLeave: *const fn (HWND) callconv(cc) BOOL,
    ImageList_DragMove: *const fn (i32, i32) callconv(cc) BOOL,
    ImageList_DragShowNolock: *const fn (BOOL) callconv(cc) BOOL,
    ImageList_Draw: *const fn (usize, i32, w.HDC, i32, i32, w.UINT) callconv(cc) w.BOOL,
    ImageList_DrawEx: *const fn (usize, i32, w.HDC, i32, i32, i32, i32, w.COLORREF, w.COLORREF, w.UINT) callconv(cc) w.BOOL,
    ImageList_DrawIndirect: *const fn (?*const IMAGELISTDRAWPARAMS) callconv(cc) w.BOOL,
    ImageList_Duplicate: *const fn (usize) callconv(cc) usize,
    ImageList_EndDrag: *const fn () callconv(cc) void,
    ImageList_GetBkColor: *const fn (usize) callconv(cc) w.COLORREF,
    ImageList_GetDragImage: *const fn (?*w.POINT, ?*w.POINT) callconv(cc) usize,
    ImageList_GetFlags: *const fn (usize) callconv(cc) w.UINT,
    ImageList_GetIcon: *const fn (usize, i32, w.UINT) callconv(cc) w.HANDLE,
    ImageList_GetIconSize: *const fn (usize, ?*i32, ?*i32) callconv(cc) w.BOOL,
    ImageList_GetImageCount: *const fn (usize) callconv(cc) i32,
    ImageList_GetImageInfo: *const fn (usize, i32, ?*IMAGEINFO) callconv(cc) w.BOOL,
    ImageList_LoadImage: *const fn (w.HANDLE, usize, i32, i32, w.COLORREF, w.UINT, w.UINT) callconv(cc) usize,
    ImageList_LoadImageA: *const fn (w.HANDLE, usize, i32, i32, w.COLORREF, w.UINT, w.UINT) callconv(cc) usize,
    ImageList_LoadImageW: *const fn (w.HANDLE, usize, i32, i32, w.COLORREF, w.UINT, w.UINT) callconv(cc) usize,
    ImageList_Merge: *const fn (usize, i32, usize, i32, i32, i32) callconv(cc) usize,
    ImageList_Read: *const fn (?*anyopaque) callconv(cc) usize,
    ImageList_ReadEx: *const fn (u32, ?*anyopaque, ?*const anyopaque, ?*?*anyopaque) callconv(cc) i32,
    ImageList_Remove: *const fn (usize, i32) callconv(cc) w.BOOL,
    ImageList_Replace: *const fn (usize, i32, w.HANDLE, w.HANDLE) callconv(cc) w.BOOL,
    ImageList_ReplaceIcon: *const fn (usize, i32, w.HANDLE) callconv(cc) i32,
    ImageList_SetBkColor: *const fn (usize, w.COLORREF) callconv(cc) w.COLORREF,
    ImageList_SetDragCursorImage: *const fn (usize, i32, i32, i32) callconv(cc) w.BOOL,
    ImageList_SetFlags: *const fn (usize, w.UINT) callconv(cc) w.BOOL,
    ImageList_SetIconSize: *const fn (usize, i32, i32) callconv(cc) w.BOOL,
    ImageList_SetImageCount: *const fn (usize, w.UINT) callconv(cc) w.BOOL,
    ImageList_SetOverlayImage: *const fn (usize, i32, i32) callconv(cc) w.BOOL,
    ImageList_Write: *const fn (usize, ?*anyopaque) callconv(cc) w.BOOL,
    ImageList_WriteEx: *const fn (usize, u32, ?*anyopaque) callconv(cc) i32,
    InitCommonControlsEx: *const fn (*const INITCOMMONCONTROLSEX) callconv(cc) w.BOOL,
    InitMUILanguage: *const fn (u16) callconv(cc) void,
    InitializeFlatSB: *const fn (w.HWND) callconv(cc) w.BOOL,
    PropertySheetA: *const fn (?*const anyopaque) callconv(cc) isize,
    PropertySheetW: *const fn (?*const anyopaque) callconv(cc) isize,
    UninitializeFlatSB: *const fn (w.HWND) callconv(cc) i32,
    _TrackMouseEvent: *const fn (?*w.TRACKMOUSEEVENT) callconv(cc) BOOL,
    TaskDialog: *const fn (HWND, HANDLE, usize, usize, usize, u32, usize, ?*i32) callconv(cc) i32,
    TaskDialogIndirect: *const fn (?*const TASKDIALOGCONFIG, ?*i32, ?*i32, ?*BOOL) callconv(cc) i32,
    LoadIconMetric: *const fn (HANDLE, usize, i32, ?*HANDLE) callconv(cc) i32,
    LoadIconWithScaleDown: *const fn (HANDLE, usize, i32, i32, ?*HANDLE) callconv(cc) i32,
    SetWindowSubclass: *const fn (HWND, ?SUBCLASSPROC, usize, usize) callconv(cc) BOOL,
    GetWindowSubclass: *const fn (HWND, ?SUBCLASSPROC, usize, ?*usize) callconv(cc) BOOL,
    RemoveWindowSubclass: *const fn (HWND, ?SUBCLASSPROC, usize) callconv(cc) BOOL,
    DefSubclassProc: *const fn (HWND, UINT, WPARAM, LPARAM) callconv(cc) LRESULT,
};

pub const SUBCLASSPROC = *const fn (w.HWND, w.UINT, w.WPARAM, w.LPARAM, usize, usize) callconv(cc) w.LRESULT;

// Windows packs these (pshpack1)
pub const TASKDIALOG_BUTTON = extern struct { nButtonID: i32 align(1), pszButtonText: usize align(1) };
pub const TASKDIALOGCONFIG = extern struct {
    cbSize: u32 align(1),
    hwndParent: w.HWND align(1),
    hInstance: w.HANDLE align(1),
    dwFlags: u32 align(1),
    dwCommonButtons: u32 align(1),
    pszWindowTitle: usize align(1),
    pszMainIcon: usize align(1),
    pszMainInstruction: usize align(1),
    pszContent: usize align(1),
    cButtons: u32 align(1),
    pButtons: ?[*]align(1) const TASKDIALOG_BUTTON align(1),
    nDefaultButton: i32 align(1),
    cRadioButtons: u32 align(1),
    pRadioButtons: ?[*]align(1) const TASKDIALOG_BUTTON align(1),
    nDefaultRadioButton: i32 align(1),
    pszVerificationText: usize align(1),
    pszExpandedInformation: usize align(1),
    pszExpandedControlText: usize align(1),
    pszCollapsedControlText: usize align(1),
    pszFooterIcon: usize align(1),
    pszFooter: usize align(1),
    pfCallback: usize align(1),
    lpCallbackData: isize align(1),
    cxWidth: u32 align(1),
};
