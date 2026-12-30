// Win32's types, constants and calling convention, as windows.h has
// them, for USER.ZDL and GDI.ZDL (sdk/win/windows.h is the C side).
const std = @import("std");
const builtin = @import("builtin");

// WINAPI and CALLBACK
pub const cc: std.builtin.CallingConvention = switch (builtin.cpu.arch) {
    .x86_64 => .{ .x86_64_win = .{} },
    .x86 => .{ .x86_stdcall = .{} },
    else => .c,
};

// Handles are pointer-sized; C sees them as pointers
pub const HANDLE = usize;
pub const HWND = usize;
pub const HDC = usize;
pub const HGDIOBJ = usize;
pub const BOOL = i32;
pub const UINT = u32;
pub const LONG = i32;
pub const DWORD = u32;
pub const WORD = u16;
pub const ATOM = u16;
pub const WPARAM = usize;
pub const LPARAM = isize;
pub const LRESULT = isize;
pub const COLORREF = u32; // 0x00BBGGRR
pub const WCHAR = u16;

pub const WNDPROC = *const fn (HWND, UINT, WPARAM, LPARAM) callconv(cc) LRESULT;

// COM: GUIDs and the common HRESULTs, one definition for every ZDL
pub const GUID = extern struct { Data1: u32, Data2: u16, Data3: u16, Data4: [8]u8 };

pub fn guid(d1: u32, d2: u16, d3: u16, d4: [8]u8) GUID {
    return .{ .Data1 = d1, .Data2 = d2, .Data3 = d3, .Data4 = d4 };
}

pub fn sameGuid(p: ?*const GUID, g: GUID) bool {
    const x = p orelse return false;
    return std.meta.eql(x.*, g);
}

pub const HRESULT = i32;

fn hr(v: u32) HRESULT {
    return @bitCast(v);
}

pub const S_OK: HRESULT = 0;
pub const S_FALSE: HRESULT = 1;
pub const E_NOTIMPL = hr(0x80004001);
pub const E_NOINTERFACE = hr(0x80004002);
pub const E_POINTER = hr(0x80004003);
pub const E_FAIL = hr(0x80004005);
pub const E_PENDING = hr(0x8000000A);
pub const E_UNEXPECTED = hr(0x8000FFFF);
pub const E_OUTOFMEMORY = hr(0x8007000E);
pub const E_INVALIDARG = hr(0x80070057);
pub const CLASS_E_NOAGGREGATION = hr(0x80040110);
pub const CLASS_E_CLASSNOTAVAILABLE = hr(0x80040111);
pub const REGDB_E_CLASSNOTREG = hr(0x80040154);
pub const TIMERPROC = *const fn (HWND, UINT, usize, DWORD) callconv(cc) void;

pub const RECT = @import("../gdi/region.zig").Rect;

pub const SCROLLINFO = extern struct {
    cbSize: u32,
    fMask: u32,
    nMin: i32,
    nMax: i32,
    nPage: u32,
    nPos: i32,
    nTrackPos: i32,
};
pub const POINT = extern struct { x: LONG = 0, y: LONG = 0 };
pub const SIZE = extern struct { cx: LONG = 0, cy: LONG = 0 };
pub const DLLVERSIONINFO = extern struct { cbSize: DWORD, dwMajorVersion: DWORD, dwMinorVersion: DWORD, dwBuildNumber: DWORD, dwPlatformID: DWORD };
pub const MONITORINFO = extern struct { cbSize: DWORD, rcMonitor: RECT, rcWork: RECT, dwFlags: DWORD };
pub const WINDOWPLACEMENT = extern struct {
    length: UINT,
    flags: UINT,
    showCmd: UINT,
    ptMinPosition: POINT,
    ptMaxPosition: POINT,
    rcNormalPosition: RECT,
};

pub const COMBOBOXINFO = extern struct { cbSize: DWORD, rcItem: RECT, rcButton: RECT, stateButton: DWORD, hwndCombo: HWND, hwndItem: HWND, hwndList: HWND };
pub const MENUBARINFO = extern struct { cbSize: DWORD, rcBar: RECT, hMenu: HANDLE, hwndMenu: HWND, focus: DWORD };

pub const MSG = extern struct {
    hwnd: HWND = 0,
    message: UINT = 0,
    wParam: WPARAM = 0,
    lParam: LPARAM = 0,
    time: DWORD = 0,
    pt: POINT = .{},
};

pub const WNDCLASSEXW = extern struct {
    cbSize: UINT,
    style: UINT,
    lpfnWndProc: ?WNDPROC,
    cbClsExtra: i32,
    cbWndExtra: i32,
    hInstance: HANDLE,
    hIcon: HANDLE,
    hCursor: HANDLE,
    hbrBackground: HANDLE,
    lpszMenuName: usize,
    lpszClassName: usize, // a string, or an atom below 0x10000
    hIconSm: HANDLE,
};

pub const WNDCLASSW = extern struct {
    style: UINT,
    lpfnWndProc: ?WNDPROC,
    cbClsExtra: i32,
    cbWndExtra: i32,
    hInstance: HANDLE,
    hIcon: HANDLE,
    hCursor: HANDLE,
    hbrBackground: HANDLE,
    lpszMenuName: usize,
    lpszClassName: usize,
};

pub const CREATESTRUCTW = extern struct {
    lpCreateParams: usize,
    hInstance: HANDLE,
    hMenu: HANDLE,
    hwndParent: HWND,
    cy: i32,
    cx: i32,
    y: i32,
    x: i32,
    style: LONG,
    lpszName: usize,
    lpszClass: usize,
    dwExStyle: DWORD,
};

pub const PAINTSTRUCT = extern struct {
    hdc: HDC,
    fErase: BOOL,
    rcPaint: RECT,
    fRestore: BOOL,
    fIncUpdate: BOOL,
    rgbReserved: [32]u8,
};

pub fn TextMetric(comptime Char: type) type {
    return extern struct {
        tmHeight: LONG,
        tmAscent: LONG,
        tmDescent: LONG,
        tmInternalLeading: LONG,
        tmExternalLeading: LONG,
        tmAveCharWidth: LONG,
        tmMaxCharWidth: LONG,
        tmWeight: LONG,
        tmOverhang: LONG,
        tmDigitizedAspectX: LONG,
        tmDigitizedAspectY: LONG,
        tmFirstChar: Char,
        tmLastChar: Char,
        tmDefaultChar: Char,
        tmBreakChar: Char,
        tmItalic: u8,
        tmUnderlined: u8,
        tmStruckOut: u8,
        tmPitchAndFamily: u8,
        tmCharSet: u8,
    };
}
pub const TEXTMETRICW = TextMetric(WCHAR);
pub const TEXTMETRICA = TextMetric(u8);

pub fn LogFont(comptime Char: type) type {
    return extern struct {
        lfHeight: LONG = 0,
        lfWidth: LONG = 0,
        lfEscapement: LONG = 0,
        lfOrientation: LONG = 0,
        lfWeight: LONG = 0,
        lfItalic: u8 = 0,
        lfUnderline: u8 = 0,
        lfStrikeOut: u8 = 0,
        lfCharSet: u8 = 0,
        lfOutPrecision: u8 = 0,
        lfClipPrecision: u8 = 0,
        lfQuality: u8 = 0,
        lfPitchAndFamily: u8 = 0,
        lfFaceName: [32]Char = @splat(0),
    };
}
pub const LOGFONTW = LogFont(WCHAR);
pub const LOGFONTA = LogFont(u8);

pub const TRACKMOUSEEVENT = extern struct {
    cbSize: DWORD,
    dwFlags: DWORD,
    hwndTrack: HWND,
    dwHoverTime: DWORD,
};

// For GDI.ZDL's zdos_gdi_begin: a DC on a picture, cut to the
// rectangles (picture coordinates), 0, 0 of the DC at ox, oy
pub const DcSetup = extern struct {
    pixels: usize,
    width: i32,
    height: i32,
    stride: i32,
    ox: i32,
    oy: i32,
    dpi: u32,
    clip_count: u32,
    clip: [*]const RECT,
    // the window's look: 0 the system's, 1 dark, 2 light (its system
    // colours' brushes drawn so)
    look: u32 = 0,
};

// MESSAGES

pub const WM_NULL = 0x0000;
pub const WM_CREATE = 0x0001;
pub const WM_DESTROY = 0x0002;
pub const WM_MOVE = 0x0003;
pub const WM_SIZE = 0x0005;
pub const WM_ACTIVATE = 0x0006;
pub const WM_SETFOCUS = 0x0007;
pub const WM_KILLFOCUS = 0x0008;
pub const WM_ENABLE = 0x000A;
pub const WM_SETTEXT = 0x000C;
pub const WM_GETTEXT = 0x000D;
pub const WM_GETTEXTLENGTH = 0x000E;
pub const WM_PAINT = 0x000F;
pub const WM_CLOSE = 0x0010;
pub const WM_QUIT = 0x0012;
pub const WM_ERASEBKGND = 0x0014;
pub const WM_SHOWWINDOW = 0x0018;
pub const WM_SETCURSOR = 0x0020;
pub const WM_MOUSEACTIVATE = 0x0021;
pub const WM_NOTIFY = 0x004E;
pub const WM_SETFONT = 0x0030;
pub const WM_GETFONT = 0x0031;
pub const WM_GETDLGCODE = 0x0087;
pub const WM_INITDIALOG = 0x0110;
pub const WM_INITMENUPOPUP = 0x0117;
pub const WM_MENUSELECT = 0x011F;
pub const WM_CTLCOLORSTATIC = 0x0138;
pub const WM_CUT = 0x0300;
pub const WM_COPY = 0x0301;
pub const WM_PASTE = 0x0302;
pub const WM_CLEAR = 0x0303;
pub const WM_UNDO = 0x0304;
pub const WM_GETMINMAXINFO = 0x0024;
// WM_GETMINMAXINFO's: outer sizes, the window's units
pub const MINMAXINFO = extern struct {
    ptReserved: POINT = .{},
    ptMaxSize: POINT = .{},
    ptMaxPosition: POINT = .{},
    ptMinTrackSize: POINT = .{},
    ptMaxTrackSize: POINT = .{},
};
pub const WM_WINDOWPOSCHANGING = 0x0046;
pub const WM_WINDOWPOSCHANGED = 0x0047;
pub const WINDOWPOS = extern struct {
    hwnd: HWND = 0,
    hwndInsertAfter: HWND = 0,
    x: i32 = 0,
    y: i32 = 0,
    cx: i32 = 0,
    cy: i32 = 0,
    flags: UINT = 0,
};
pub const WM_NCCREATE = 0x0081;
pub const WM_NCDESTROY = 0x0082;
pub const WM_NCCALCSIZE = 0x0083;
pub const WM_NCHITTEST = 0x0084;
pub const WM_NCACTIVATE = 0x0086;
pub const WM_KEYDOWN = 0x0100;
pub const WM_KEYUP = 0x0101;
pub const WM_CHAR = 0x0102;
pub const WM_SYSKEYDOWN = 0x0104;
pub const WM_SYSKEYUP = 0x0105;
pub const WM_SYSCHAR = 0x0106;
pub const WM_COMMAND = 0x0111;
pub const WM_SYSCOMMAND = 0x0112;
pub const WM_TIMER = 0x0113;
pub const WM_MOUSEMOVE = 0x0200;
pub const WM_LBUTTONDOWN = 0x0201;
pub const WM_LBUTTONUP = 0x0202;
pub const WM_LBUTTONDBLCLK = 0x0203;
pub const WM_RBUTTONDOWN = 0x0204;
pub const WM_RBUTTONUP = 0x0205;
pub const WM_RBUTTONDBLCLK = 0x0206;
pub const WM_MBUTTONDOWN = 0x0207;
pub const WM_MBUTTONUP = 0x0208;
pub const WM_MBUTTONDBLCLK = 0x0209;
pub const WM_MOUSEWHEEL = 0x020A;
pub const WM_MOUSELEAVE = 0x02A3;
pub const WM_DPICHANGED = 0x02E0;
pub const WM_USER = 0x0400;
pub const WM_APP = 0x8000;

// BUTTONS
pub const BS_PUSHBUTTON = 0;
pub const BS_DEFPUSHBUTTON = 1;
pub const BS_CHECKBOX = 2;
pub const BS_AUTOCHECKBOX = 3;
pub const BS_RADIOBUTTON = 4;
pub const BS_3STATE = 5;
pub const BS_AUTO3STATE = 6;
pub const BS_GROUPBOX = 7;
pub const BS_AUTORADIOBUTTON = 9;
pub const BS_TYPEMASK = 0xF;
pub const BST_UNCHECKED = 0;
pub const BST_CHECKED = 1;
pub const BST_INDETERMINATE = 2;
pub const BST_PUSHED = 4;
pub const BST_FOCUS = 8;
pub const BM_GETCHECK = 0x00F0;
pub const BM_SETCHECK = 0x00F1;
pub const BM_GETSTATE = 0x00F2;
pub const BM_SETSTATE = 0x00F3;
pub const BM_SETSTYLE = 0x00F4;
pub const BM_CLICK = 0x00F5;
pub const BN_CLICKED = 0;

// STATICS
pub const SS_LEFT = 0;
pub const SS_CENTER = 1;
pub const SS_RIGHT = 2;
pub const SS_ETCHEDHORZ = 0x10;
pub const SS_TYPEMASK = 0x1F;
pub const SS_NOPREFIX = 0x80;
pub const SS_NOTIFY = 0x100;
pub const SS_CENTERIMAGE = 0x200;

// EDITS
pub const ES_CENTER = 1;
pub const ES_AUTOHSCROLL = 0x80;
pub const ES_RIGHT = 2;
pub const ES_MULTILINE = 4;
pub const ES_PASSWORD = 0x20;
pub const ES_READONLY = 0x800;
pub const ES_WANTRETURN = 0x1000;
pub const ES_NUMBER = 0x2000;
pub const EM_GETSEL = 0x00B0;
pub const EM_SETSEL = 0x00B1;
pub const EM_GETLINECOUNT = 0x00BA;
pub const EM_REPLACESEL = 0x00C2;
pub const EM_LIMITTEXT = 0x00C5;
pub const EM_SETREADONLY = 0x00CF;
pub const EN_SETFOCUS = 0x0100;
pub const EN_KILLFOCUS = 0x0200;
pub const EN_CHANGE = 0x0300;

// LIST BOXES
pub const LBS_NOTIFY = 1;
pub const LBS_SORT = 2;
pub const LB_ADDSTRING = 0x0180;
pub const LB_INSERTSTRING = 0x0181;
pub const LB_DELETESTRING = 0x0182;
pub const LB_RESETCONTENT = 0x0184;
pub const LB_SETCURSEL = 0x0186;
pub const LB_GETCURSEL = 0x0188;
pub const LB_GETTEXT = 0x0189;
pub const LB_GETTEXTLEN = 0x018A;
pub const LB_GETCOUNT = 0x018B;
pub const LB_GETTOPINDEX = 0x018E;
pub const LB_FINDSTRING = 0x018F;
pub const LB_SETTOPINDEX = 0x0197;
pub const LB_GETITEMDATA = 0x0199;
pub const LB_SETITEMDATA = 0x019A;
pub const LB_ERR = -1;
pub const CB_ERR = -1;
pub const LBN_SELCHANGE = 1;
pub const LBN_DBLCLK = 2;

// COMBO BOXES
pub const CBS_DROPDOWN = 2;
pub const CBS_DROPDOWNLIST = 3;
pub const CBS_SORT = 0x100;
pub const CB_ADDSTRING = 0x0143;
pub const CB_DELETESTRING = 0x0144;
pub const CB_GETCOUNT = 0x0146;
pub const CB_GETCURSEL = 0x0147;
pub const CB_GETLBTEXT = 0x0148;
pub const CB_GETLBTEXTLEN = 0x0149;
pub const CB_INSERTSTRING = 0x014A;
pub const CB_RESETCONTENT = 0x014B;
pub const CB_FINDSTRING = 0x014C;
pub const CB_SETCURSEL = 0x014E;
pub const CB_SHOWDROPDOWN = 0x014F;
pub const CB_GETITEMDATA = 0x0150;
pub const CB_SETITEMDATA = 0x0151;
pub const CB_GETDROPPEDSTATE = 0x0157;
pub const CB_GETEDITSEL = 0x0140;
pub const CB_LIMITTEXT = 0x0141;
pub const CB_SETEDITSEL = 0x0142;
pub const CB_SELECTSTRING = 0x014D;
pub const CB_FINDSTRINGEXACT = 0x0158;
pub const CBN_SELCHANGE = 1;
pub const CBN_SETFOCUS = 3;
pub const CBN_KILLFOCUS = 4;
pub const CBN_EDITCHANGE = 5;
pub const CBN_EDITUPDATE = 6;
pub const CBN_DROPDOWN = 7;
pub const CBN_CLOSEUP = 8;

// DIALOGS
pub const DLGC_WANTARROWS = 0x0001;
pub const DLGC_WANTTAB = 0x0002;
pub const DLGC_WANTALLKEYS = 0x0004;
pub const DLGC_HASSETSEL = 0x0008;
pub const DLGC_DEFPUSHBUTTON = 0x0010;
pub const DLGC_UNDEFPUSHBUTTON = 0x0020;
pub const DLGC_RADIOBUTTON = 0x0040;
pub const DLGC_WANTCHARS = 0x0080;
pub const DLGC_STATIC = 0x0100;
pub const DLGC_BUTTON = 0x2000;
pub const DM_GETDEFID = 0x0400;
pub const DM_SETDEFID = 0x0401;
pub const DC_HASDEFID = 0x534B;
pub const DS_SETFONT = 0x40;
pub const DS_MODALFRAME = 0x80;
pub const DS_CENTER = 0x800;
pub const DS_CONTROL = 0x400;
// Tab steps into its controls (a page, a child dialog):
pub const WS_EX_CONTROLPARENT = 0x10000;
pub const IDOK = 1;
pub const IDCANCEL = 2;
pub const IDABORT = 3;
pub const IDRETRY = 4;
pub const IDIGNORE = 5;
pub const IDYES = 6;
pub const IDNO = 7;
pub const WS_GROUP: u32 = 0x00020000;
pub const DLGPROC = *const fn (HWND, UINT, WPARAM, LPARAM) callconv(cc) isize;

// MESSAGE BOXES
pub const MB_OK = 0;
pub const MB_OKCANCEL = 1;
pub const MB_ABORTRETRYIGNORE = 2;
pub const MB_YESNOCANCEL = 3;
pub const MB_YESNO = 4;
pub const MB_RETRYCANCEL = 5;
pub const MB_ICONERROR = 0x10;
pub const MB_ICONQUESTION = 0x20;
pub const MB_ICONWARNING = 0x30;
pub const MB_ICONINFORMATION = 0x40;
pub const MB_DEFBUTTON2 = 0x100;
pub const MB_DEFBUTTON3 = 0x200;

// MENUS
pub const MF_STRING = 0;
pub const MF_GRAYED = 1;
pub const MF_DISABLED = 2;
pub const MF_CHECKED = 8;
pub const MF_POPUP = 0x10;
pub const MF_BYPOSITION = 0x400;
pub const MF_SEPARATOR = 0x800;
pub const TPM_RIGHTALIGN = 0x0008;
pub const TPM_BOTTOMALIGN = 0x0020;
pub const TPM_NONOTIFY = 0x0080;
pub const TPM_RETURNCMD = 0x0100;

// THE CLIPBOARD
pub const CF_TEXT = 1;
pub const CF_UNICODETEXT = 13;
pub const GMEM_ZEROINIT = 0x40;

pub const SC_CLOSE = 0xF060;
pub const SC_MOVE = 0xF010;
pub const SC_SIZE = 0xF000;
pub const SC_MINIMIZE = 0xF020;
pub const SC_MAXIMIZE = 0xF030;
pub const SC_RESTORE = 0xF120;

pub const MK_LBUTTON = 0x0001;
pub const MK_RBUTTON = 0x0002;
pub const MK_SHIFT = 0x0004;
pub const MK_CONTROL = 0x0008;
pub const MK_MBUTTON = 0x0010;

pub const WA_INACTIVE = 0;
pub const WA_ACTIVE = 1;
pub const WA_CLICKACTIVE = 2;

pub const SIZE_RESTORED = 0;
pub const SIZE_MINIMIZED = 1;
pub const SIZE_MAXIMIZED = 2;

pub const HTCLIENT = 1;
pub const HTCAPTION = 2;

pub const PM_NOREMOVE = 0;
pub const PM_REMOVE = 1;

pub const TME_LEAVE = 0x2;
pub const TME_CANCEL = 0x80000000;

// STYLES

pub const WS_OVERLAPPED: u32 = 0x00000000;
pub const WS_POPUP: u32 = 0x80000000;
pub const WS_CHILD: u32 = 0x40000000;
pub const WS_MINIMIZE: u32 = 0x20000000;
pub const WS_VISIBLE: u32 = 0x10000000;
pub const WS_DISABLED: u32 = 0x08000000;
pub const WS_CLIPSIBLINGS: u32 = 0x04000000;
pub const WS_CLIPCHILDREN: u32 = 0x02000000;
pub const WS_MAXIMIZE: u32 = 0x01000000;
pub const WS_CAPTION: u32 = 0x00C00000;
pub const WS_BORDER: u32 = 0x00800000;
pub const WS_DLGFRAME: u32 = 0x00400000;
pub const WS_VSCROLL: u32 = 0x00200000;
pub const WS_HSCROLL: u32 = 0x00100000;
pub const WS_SYSMENU: u32 = 0x00080000;
pub const WS_THICKFRAME: u32 = 0x00040000;
pub const WS_MINIMIZEBOX: u32 = 0x00020000;
pub const WS_MAXIMIZEBOX: u32 = 0x00010000;
pub const WS_TABSTOP: u32 = 0x00010000;
pub const WS_EX_DLGMODALFRAME: u32 = 0x00000001;

pub const WS_EX_TOPMOST: u32 = 0x00000008;
pub const WS_EX_TOOLWINDOW: u32 = 0x00000080;
pub const WS_EX_APPWINDOW: u32 = 0x00040000;

pub const CS_DBLCLKS: u32 = 0x0008;

pub const CW_USEDEFAULT: i32 = @bitCast(@as(u32, 0x80000000));

pub const SW_HIDE = 0;
pub const SW_SHOWNORMAL = 1;
pub const SW_SHOWMINIMIZED = 2;
pub const SW_SHOWMAXIMIZED = 3;
pub const SW_SHOWNOACTIVATE = 4;
pub const SW_SHOW = 5;
pub const SW_MINIMIZE = 6;
pub const SW_SHOWMINNOACTIVE = 7;
pub const SW_SHOWNA = 8;
pub const SW_RESTORE = 9;
pub const SW_SHOWDEFAULT = 10;

pub const SWP_NOSIZE = 0x0001;
pub const SWP_NOMOVE = 0x0002;
pub const SWP_NOZORDER = 0x0004;
pub const SWP_NOACTIVATE = 0x0010;
pub const SWP_SHOWWINDOW = 0x0040;
pub const SWP_HIDEWINDOW = 0x0080;

pub const GWL_STYLE: i32 = -16;
pub const GWL_EXSTYLE: i32 = -20;
pub const GWLP_WNDPROC: i32 = -4;
pub const GWLP_HINSTANCE: i32 = -6;
pub const GWLP_HWNDPARENT: i32 = -8;
pub const GWLP_USERDATA: i32 = -21;
pub const GWLP_ID: i32 = -12;

// SYSTEM METRICS AND COLORS

pub const SM_CXSCREEN = 0;
pub const SM_CYSCREEN = 1;
pub const SM_CXVSCROLL = 2;
pub const SM_CYHSCROLL = 3;
pub const SM_CYCAPTION = 4;
pub const SM_CXBORDER = 5;
pub const SM_CYBORDER = 6;
pub const SM_CXDLGFRAME = 7;
pub const SM_CYDLGFRAME = 8;
pub const SM_CXICON = 11;
pub const SM_CYICON = 12;
pub const SM_CXCURSOR = 13;
pub const SM_CYCURSOR = 14;
pub const SM_CYMENU = 15;
pub const SM_CXFULLSCREEN = 16;
pub const SM_CYFULLSCREEN = 17;
pub const SM_MOUSEPRESENT = 19;
pub const SM_CXMIN = 28;
pub const SM_CYMIN = 29;
pub const SM_CXSIZE = 30;
pub const SM_CYSIZE = 31;
pub const SM_CXFRAME = 32;
pub const SM_CYFRAME = 33;
pub const SM_CXDOUBLECLK = 36;
pub const SM_CYDOUBLECLK = 37;
pub const SM_CXSMICON = 49;
pub const SM_CYSMICON = 50;
pub const SM_CXMAXIMIZED = 61;
pub const SM_CYMAXIMIZED = 62;
pub const SM_CMOUSEBUTTONS = 43;

pub const COLOR_SCROLLBAR = 0;
pub const COLOR_BACKGROUND = 1;
pub const COLOR_ACTIVECAPTION = 2;
pub const COLOR_INACTIVECAPTION = 3;
pub const COLOR_MENU = 4;
pub const COLOR_WINDOW = 5;
pub const COLOR_WINDOWFRAME = 6;
pub const COLOR_MENUTEXT = 7;
pub const COLOR_WINDOWTEXT = 8;
pub const COLOR_CAPTIONTEXT = 9;
pub const COLOR_ACTIVEBORDER = 10;
pub const COLOR_INACTIVEBORDER = 11;
pub const COLOR_APPWORKSPACE = 12;
pub const COLOR_HIGHLIGHT = 13;
pub const COLOR_HIGHLIGHTTEXT = 14;
pub const COLOR_BTNFACE = 15;
pub const COLOR_BTNSHADOW = 16;
pub const COLOR_GRAYTEXT = 17;
pub const COLOR_BTNTEXT = 18;
pub const COLOR_INACTIVECAPTIONTEXT = 19;
pub const COLOR_BTNHIGHLIGHT = 20;
pub const COLOR_3DDKSHADOW = 21;
pub const COLOR_3DLIGHT = 22;
pub const COLOR_INFOTEXT = 23;
pub const COLOR_INFOBK = 24;
pub const COLOR_HOTLIGHT = 26;
pub const COLOR_GRADIENTACTIVECAPTION = 27;
pub const COLOR_GRADIENTINACTIVECAPTION = 28;
pub const COLOR_MENUHILIGHT = 29;
pub const COLOR_MENUBAR = 30;
pub const colors = 31;

// GDI

pub const WHITE_BRUSH = 0;
pub const LTGRAY_BRUSH = 1;
pub const GRAY_BRUSH = 2;
pub const DKGRAY_BRUSH = 3;
pub const BLACK_BRUSH = 4;
pub const NULL_BRUSH = 5;
pub const WHITE_PEN = 6;
pub const BLACK_PEN = 7;
pub const NULL_PEN = 8;
pub const OEM_FIXED_FONT = 10;
pub const ANSI_FIXED_FONT = 11;
pub const ANSI_VAR_FONT = 12;
pub const SYSTEM_FONT = 13;
pub const DEVICE_DEFAULT_FONT = 14;
pub const DEFAULT_PALETTE = 15;
pub const SYSTEM_FIXED_FONT = 16;
pub const DEFAULT_GUI_FONT = 17;
pub const DC_BRUSH = 18;
pub const DC_PEN = 19;
pub const stock_objects = 20;

pub const PS_SOLID = 0;
pub const PS_NULL = 5;

pub const TRANSPARENT = 1;
pub const OPAQUE = 2;

pub const DT_TOP = 0x0000;
pub const DT_LEFT = 0x0000;
pub const DT_CENTER = 0x0001;
pub const DT_RIGHT = 0x0002;
pub const DT_VCENTER = 0x0004;
pub const DT_BOTTOM = 0x0008;
pub const DT_WORDBREAK = 0x0010;
pub const DT_SINGLELINE = 0x0020;
pub const DT_NOCLIP = 0x0100;
pub const DT_CALCRECT = 0x0400;
pub const DT_NOPREFIX = 0x0800;

pub const HORZRES = 8;
pub const VERTRES = 10;
pub const BITSPIXEL = 12;
pub const PLANES = 14;
pub const VREFRESH = 116;
pub const LOGPIXELSX = 88;
pub const LOGPIXELSY = 90;

pub const FW_NORMAL = 400;
pub const FW_BOLD = 700;

pub const CLR_INVALID: COLORREF = 0xFFFFFFFF;

// (& and | are one level in Zig: each term in parentheses)
pub fn rgb(c: COLORREF) u32 {
    return ((c & 0xFF) << 16) | (c & 0xFF00) | ((c >> 16) & 0xFF);
}

pub fn colorref(c: u32) COLORREF {
    return rgb(c);
}

// MulDiv: a * b / c rounded
pub fn mulDiv(x: i32, b: i32, c: i32) i32 {
    if (c == 0) return -1;
    const v = @as(i64, x) * b;
    const half = @divTrunc(@as(i64, c), 2);
    const q = if ((v >= 0) == (c > 0)) @divTrunc(v + half, c) else @divTrunc(v - half, c);
    return @intCast(q);
}

pub fn loword(v: usize) u16 {
    return @truncate(v);
}

pub fn hiword(v: usize) u16 {
    return @truncate(v >> 16);
}

pub fn makelparam(lo: i32, hi: i32) LPARAM {
    const v: u32 = @as(u32, @as(u16, @bitCast(@as(i16, @truncate(lo))))) | @as(u32, @as(u16, @bitCast(@as(i16, @truncate(hi))))) << 16;
    return @intCast(v);
}

// TEXT: wide strings and code page strings (UTF-8) to UTF-8

pub fn wideLen(p: [*]const u16) usize {
    var n: usize = 0;
    while (p[n] != 0) n += 1;
    return n;
}

// UTF-16 (len -1: up to the 0) to UTF-8 in buf, cut to fit
pub fn fromWide(p: [*]const u16, len: i32, buf: []u8) []u8 {
    const n: usize = if (len < 0) wideLen(p) else @intCast(len);
    var out: usize = 0;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        var cp: u21 = p[i];
        if (cp >= 0xD800 and cp < 0xDC00 and i + 1 < n and p[i + 1] >= 0xDC00 and p[i + 1] < 0xE000) {
            cp = 0x10000 + ((cp - 0xD800) << 10) + (p[i + 1] - 0xDC00);
            i += 1;
        } else if (cp >= 0xD800 and cp < 0xE000) cp = 0xFFFD;
        var tmp: [4]u8 = undefined;
        const k = std.unicode.utf8Encode(cp, &tmp) catch continue;
        if (out + k > buf.len) break;
        @memcpy(buf[out..][0..k], tmp[0..k]);
        out += k;
    }
    return buf[0..out];
}

// UTF-8 to UTF-16 with a 0 (cut to fit); the units without it
pub fn toWide(s: []const u8, buf: []u16) usize {
    if (buf.len == 0) return 0;
    var out: usize = 0;
    var it = std.unicode.Utf8View.initUnchecked(s).iterator();
    while (it.nextCodepoint()) |cp| {
        if (cp >= 0x10000) {
            if (out + 2 >= buf.len) break;
            const v = cp - 0x10000;
            buf[out] = @intCast(0xD800 + (v >> 10));
            buf[out + 1] = @intCast(0xDC00 + (v & 0x3FF));
            out += 2;
        } else {
            if (out + 1 >= buf.len) break;
            buf[out] = @intCast(cp);
            out += 1;
        }
    }
    buf[out] = 0;
    return out;
}

pub fn strLen(p: [*]const u8) usize {
    var n: usize = 0;
    while (p[n] != 0) n += 1;
    return n;
}

// Code page text (UTF-8, len -1: up to the 0)
pub fn fromAnsi(p: [*]const u8, len: i32) []const u8 {
    const n: usize = if (len < 0) strLen(p) else @intCast(len);
    return p[0..n];
}

// Set 1 scan codes (E0 keys as 0xE000 | code) to virtual keys
pub fn virtualKey(code: u16) u8 {
    return switch (code) {
        0x01 => 0x1B,
        0x02...0x0A => @intCast('1' + code - 0x02),
        0x0B => '0',
        0x0C => 0xBD,
        0x0D => 0xBB,
        0x0E => 0x08,
        0x0F => 0x09,
        0x10 => 'Q',
        0x11 => 'W',
        0x12 => 'E',
        0x13 => 'R',
        0x14 => 'T',
        0x15 => 'Y',
        0x16 => 'U',
        0x17 => 'I',
        0x18 => 'O',
        0x19 => 'P',
        0x1A => 0xDB,
        0x1B => 0xDD,
        0x1C, 0xE01C => 0x0D,
        0x1D, 0xE01D => 0x11,
        0x1E => 'A',
        0x1F => 'S',
        0x20 => 'D',
        0x21 => 'F',
        0x22 => 'G',
        0x23 => 'H',
        0x24 => 'J',
        0x25 => 'K',
        0x26 => 'L',
        0x27 => 0xBA,
        0x28 => 0xDE,
        0x29 => 0xC0,
        0x2A, 0x36 => 0x10,
        0x2B => 0xDC,
        0x2C => 'Z',
        0x2D => 'X',
        0x2E => 'C',
        0x2F => 'V',
        0x30 => 'B',
        0x31 => 'N',
        0x32 => 'M',
        0x33 => 0xBC,
        0x34 => 0xBE,
        0x35 => 0xBF,
        0x37 => 0x6A,
        0x38, 0xE038 => 0x12,
        0x39 => 0x20,
        0x3A => 0x14,
        0x3B...0x44 => @intCast(0x70 + code - 0x3B),
        0x45 => 0x90,
        0x46 => 0x91,
        0x47 => 0x67,
        0x48 => 0x68,
        0x49 => 0x69,
        0x4A => 0x6D,
        0x4B => 0x64,
        0x4C => 0x65,
        0x4D => 0x66,
        0x4E => 0x6B,
        0x4F => 0x61,
        0x50 => 0x62,
        0x51 => 0x63,
        0x52 => 0x60,
        0x53 => 0x6E,
        0x57 => 0x7A,
        0x58 => 0x7B,
        0xE035 => 0x6F,
        0xE047 => 0x24,
        0xE048 => 0x26,
        0xE049 => 0x21,
        0xE04B => 0x25,
        0xE04D => 0x27,
        0xE04F => 0x23,
        0xE050 => 0x28,
        0xE051 => 0x22,
        0xE052 => 0x2D,
        0xE053 => 0x2E,
        0xE05B => 0x5B,
        0xE05C => 0x5C,
        0xE05D => 0x5D,
        else => 0,
    };
}

// The export table's fields against a library's exports.def (X(name)
// lines in slot order), at compile time
pub fn checkExports(comptime Api: type, comptime def: []const u8) void {
    @setEvalBranchQuota(200000);
    const fields = @typeInfo(Api).@"struct".fields;
    comptime var i: usize = 1; // after slots
    comptime var lines = std.mem.tokenizeAny(u8, def, "\r\n");
    inline while (comptime lines.next()) |raw| {
        const line = comptime std.mem.trim(u8, raw, " \t");
        // X(name), or P(name): for Windows' own programs only (no stub)
        if (comptime !std.mem.startsWith(u8, line, "X(") and !std.mem.startsWith(u8, line, "P(")) continue;
        const name = line[2 .. line.len - 1];
        if (i >= fields.len or !std.mem.eql(u8, fields[i].name, name)) @compileError("exports.def's " ++ name ++ " is not the table's next field");
        i += 1;
    }
    if (i != fields.len) @compileError("the table has fields exports.def lacks");
}

// CASE of UTF-16 units (Latin-1, Latin Extended-A, Greek, Cyrillic):
// KERNEL's string functions, USER's CharUpper
pub fn upper(c: u16) u16 {
    return switch (c) {
        'a'...'z' => c - 32,
        0xE0...0xFE => if (c == 0xF7) c else c - 32,
        0xFF => 0x178,
        0x100...0x137, 0x14A...0x177 => c & ~@as(u16, 1),
        0x139...0x148, 0x179...0x17E => if (c & 1 == 0) c - 1 else c,
        0x3B1...0x3C9 => if (c == 0x3C2) 0x3A3 else c - 32,
        0x430...0x44F => c - 32,
        0x450...0x45F => c - 80,
        else => c,
    };
}

pub fn lower(c: u16) u16 {
    return switch (c) {
        'A'...'Z' => c + 32,
        0xC0...0xDE => if (c == 0xD7) c else c + 32,
        0x178 => 0xFF,
        0x100...0x137, 0x14A...0x177 => c | 1,
        0x139...0x148, 0x179...0x17E => if (c & 1 == 1) c + 1 else c,
        0x391...0x3A9 => if (c == 0x3A2) c else c + 32,
        0x410...0x42F => c + 32,
        0x400...0x40F => c + 80,
        else => c,
    };
}

// USER's records that its table names
pub const ACCEL = extern struct { fVirt: u8, key: u16, cmd: u16 };
pub const MENUITEMINFOW = extern struct {
    cbSize: UINT,
    fMask: UINT,
    fType: UINT,
    fState: UINT,
    wID: UINT,
    hSubMenu: HANDLE,
    hbmpChecked: HANDLE,
    hbmpUnchecked: HANDLE,
    dwItemData: usize,
    dwTypeData: ?[*]u16,
    cch: UINT,
    hbmpItem: HANDLE,
};
