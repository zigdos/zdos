// OLE.ZDL's export table (OLE32 and OLEAUT32) in the order of
// libs/ole/exports.def, which the library checks.
// The records it takes, in Windows' layouts.
const std = @import("std");
const w = @import("win32.zig");
const cc = w.cc;

pub const HRESULT = i32;
pub const BSTR = ?[*]u16;
pub const GUID = w.GUID;

// VARIANT and PROPVARIANT: vt, three reserved words, then the value
// (16 bytes in all on 32-bit CPUs, 24 on 64-bit)
pub const VARIANT = extern struct {
    vt: u16,
    wReserved1: u16 = 0,
    wReserved2: u16 = 0,
    wReserved3: u16 = 0,
    value: extern union {
        i64: i64,
        u32: u32,
        ptr: usize,
        two: [2]usize,
    } align(8),
};
pub const PROPVARIANT = VARIANT;

// STGMEDIUM: how the data is held; who releases it
pub const STGMEDIUM = extern struct { tymed: u32, data: usize, pUnkForRelease: ?*anyopaque };

// HSTRING: a Windows Runtime string (null: the empty one); a class's
// activation factory getter (RoRegisterActivationFactories)
pub const HSTRING = ?*anyopaque;
pub const PFNGETACTIVATIONFACTORY = ?*const fn (HSTRING, *?*anyopaque) callconv(cc) HRESULT;

// OLEINPLACEFRAMEINFO: size, MDI, the frame, its accelerators, count
pub const OLEINPLACEFRAMEINFO = extern struct { cb: u32, fMDIApp: i32, hwndFrame: usize, haccel: usize, cAccelEntries: u32 };

pub const FILETIME = @import("kernel_api.zig").FILETIME;

// SAFEARRAY: dimensions, features, element size, locks, the data,
// then the bounds (right-most dimension first)
pub const SAFEARRAYBOUND = extern struct { cElements: u32, lLbound: i32 };
pub const SAFEARRAY = extern struct { cDims: u16, fFeatures: u16, cbElements: u32, cLocks: u32, pvData: ?*anyopaque };

// SYSTEMTIME: year, month, day of the week, day, the time
pub const SYSTEMTIME = extern struct { wYear: u16, wMonth: u16, wDayOfWeek: u16, wDay: u16, wHour: u16, wMinute: u16, wSecond: u16, wMilliseconds: u16 };

pub const VT_EMPTY: u16 = 0;
pub const VT_NULL: u16 = 1;
pub const VT_I2: u16 = 2;
pub const VT_I4: u16 = 3;
pub const VT_R4: u16 = 4;
pub const VT_R8: u16 = 5;
pub const VT_CY: u16 = 6;
pub const VT_DATE: u16 = 7;
pub const VT_BSTR: u16 = 8;
pub const VT_DISPATCH: u16 = 9;
pub const VT_ERROR: u16 = 10;
pub const VT_BOOL: u16 = 11;
pub const VT_VARIANT: u16 = 12;
pub const VT_UNKNOWN: u16 = 13;
pub const VT_DECIMAL: u16 = 14;
pub const VT_I1: u16 = 16;
pub const VT_UI1: u16 = 17;
pub const VT_UI2: u16 = 18;
pub const VT_UI4: u16 = 19;
pub const VT_I8: u16 = 20;
pub const VT_UI8: u16 = 21;
pub const VT_INT: u16 = 22;
pub const VT_UINT: u16 = 23;
pub const VT_RECORD: u16 = 36;
pub const VT_LPSTR: u16 = 30;
pub const VT_LPWSTR: u16 = 31;
pub const VT_BLOB: u16 = 65;
pub const VT_CLSID: u16 = 72;
pub const VT_BYREF: u16 = 0x4000;
pub const VT_ARRAY: u16 = 0x2000;
pub const VT_VECTOR: u16 = 0x1000;

const P = ?*anyopaque;
const CP = ?*const anyopaque;
const CW = ?[*:0]const u16;

pub const Api = extern struct {
    slots: usize,

    // OLE32
    CLSIDFromProgID: *const fn (?[*:0]const u16, *GUID) callconv(cc) i32,
    CLSIDFromProgIDEx: *const fn (?[*:0]const u16, *GUID) callconv(cc) i32,
    CLSIDFromString: *const fn (CW, *GUID) callconv(cc) HRESULT,
    CoAddRefServerProcess: *const fn () callconv(cc) u32,
    CoAllowSetForegroundWindow: *const fn (?*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    CoCreateFreeThreadedMarshaler: *const fn (P, ?*P) callconv(cc) HRESULT,
    CoCreateGuid: *const fn (*GUID) callconv(cc) HRESULT,
    CoCreateInstance: *const fn (*const GUID, P, u32, *const GUID, *P) callconv(cc) HRESULT,
    CoDecrementMTAUsage: *const fn (usize) callconv(cc) HRESULT,
    CoDisconnectObject: *const fn (?*anyopaque, u32) callconv(cc) HRESULT,
    CoFileTimeNow: *const fn (?*FILETIME) callconv(cc) HRESULT,
    CoFreeAllLibraries: *const fn () callconv(cc) void,
    CoFreeUnusedLibraries: *const fn () callconv(cc) void,
    CoFreeUnusedLibrariesEx: *const fn (u32, u32) callconv(cc) void,
    CoGetApartmentType: *const fn (?*i32, ?*i32) callconv(cc) HRESULT,
    CoGetCallContext: *const fn (?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    CoGetClassObject: *const fn (*const GUID, u32, P, *const GUID, *P) callconv(cc) HRESULT,
    CoGetContextToken: *const fn (?*usize) callconv(cc) HRESULT,
    CoGetInterfaceAndReleaseStream: *const fn (?*anyopaque, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    CoGetMalloc: *const fn (u32, ?*?*anyopaque) callconv(cc) HRESULT,
    CoGetMarshalSizeMax: *const fn (?*u32, ?*const GUID, ?*anyopaque, u32, ?*anyopaque, u32) callconv(cc) HRESULT,
    CoGetObject: *const fn (?[*:0]const u16, ?*anyopaque, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    CoGetObjectContext: *const fn (?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    CoGetTreatAsClass: *const fn (?*const GUID, ?*GUID) callconv(cc) HRESULT,
    CoIncrementMTAUsage: *const fn (?*usize) callconv(cc) HRESULT,
    CoInitialize: *const fn (P) callconv(cc) HRESULT,
    CoInitializeEx: *const fn (P, u32) callconv(cc) HRESULT,
    CoInitializeSecurity: *const fn (?*anyopaque, i32, ?*anyopaque, ?*anyopaque, u32, u32, ?*anyopaque, u32, ?*anyopaque) callconv(cc) HRESULT,
    CoLockObjectExternal: *const fn (?*anyopaque, i32, i32) callconv(cc) HRESULT,
    CoMarshalInterThreadInterfaceInStream: *const fn (?*const GUID, ?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    CoMarshalInterface: *const fn (?*anyopaque, ?*const GUID, ?*anyopaque, u32, ?*anyopaque, u32) callconv(cc) HRESULT,
    CoQueryProxyBlanket: *const fn (?*anyopaque, ?*u32, ?*u32, ?*?[*:0]u16, ?*u32, ?*u32, ?*?*anyopaque, ?*u32) callconv(cc) HRESULT,
    CoRegisterClassObject: *const fn (?*const GUID, ?*anyopaque, u32, u32, ?*u32) callconv(cc) HRESULT,
    CoRegisterInitializeSpy: *const fn (?*anyopaque, ?*u64) callconv(cc) HRESULT,
    CoRegisterMallocSpy: *const fn (P) callconv(cc) HRESULT,
    CoReleaseMarshalData: *const fn (?*anyopaque) callconv(cc) HRESULT,
    CoReleaseServerProcess: *const fn () callconv(cc) u32,
    CoResumeClassObjects: *const fn () callconv(cc) HRESULT,
    CoRevokeClassObject: *const fn (u32) callconv(cc) HRESULT,
    CoRevokeInitializeSpy: *const fn (u64) callconv(cc) HRESULT,
    CoRevokeMallocSpy: *const fn () callconv(cc) HRESULT,
    CoSetProxyBlanket: *const fn (?*anyopaque, u32, u32, ?[*:0]const u16, u32, u32, ?*anyopaque, u32) callconv(cc) HRESULT,
    CoSuspendClassObjects: *const fn () callconv(cc) HRESULT,
    CoTaskMemAlloc: *const fn (usize) callconv(cc) P,
    CoTaskMemFree: *const fn (P) callconv(cc) void,
    CoTaskMemRealloc: *const fn (P, usize) callconv(cc) P,
    CoTreatAsClass: *const fn (?*const GUID, ?*const GUID) callconv(cc) HRESULT,
    CoUninitialize: *const fn () callconv(cc) void,
    CoUnmarshalInterface: *const fn (?*anyopaque, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    CoWaitForMultipleHandles: *const fn (u32, u32, u32, ?[*]const usize, ?*u32) callconv(cc) HRESULT,
    CreateBindCtx: *const fn (u32, ?*?*anyopaque) callconv(cc) HRESULT,
    CreateDataAdviseHolder: *const fn (?*?*anyopaque) callconv(cc) HRESULT,
    CreateErrorInfo: *const fn (?*?*anyopaque) callconv(cc) HRESULT,
    CreateFileMoniker: *const fn (?[*:0]const u16, ?*?*anyopaque) callconv(cc) HRESULT,
    CreateGenericComposite: *const fn (?*anyopaque, ?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    CreateILockBytesOnHGlobal: *const fn (?*anyopaque, i32, ?*?*anyopaque) callconv(cc) HRESULT,
    CreateItemMoniker: *const fn (?[*:0]const u16, ?[*:0]const u16, ?*?*anyopaque) callconv(cc) HRESULT,
    CreateOleAdviseHolder: *const fn (?*?*anyopaque) callconv(cc) HRESULT,
    CreateStreamOnHGlobal: *const fn (?*anyopaque, i32, ?*?*anyopaque) callconv(cc) HRESULT,
    DoDragDrop: *const fn (P, P, u32, *u32) callconv(cc) HRESULT,
    GetClassFile: *const fn (?[*:0]const u16, ?*GUID) callconv(cc) HRESULT,
    GetErrorInfo: *const fn (u32, ?*?*anyopaque) callconv(cc) HRESULT,
    GetHGlobalFromILockBytes: *const fn (?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    GetHGlobalFromStream: *const fn (?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    GetRunningObjectTable: *const fn (u32, ?*?*anyopaque) callconv(cc) HRESULT,
    IIDFromString: *const fn (CW, *GUID) callconv(cc) HRESULT,
    IsAccelerator: *const fn (usize, i32, ?*const w.MSG, ?*u16) callconv(cc) i32,
    IsEqualGUID: *const fn (?*const GUID, ?*const GUID) callconv(cc) i32,
    MkParseDisplayName: *const fn (?*anyopaque, ?[*:0]const u16, ?*u32, ?*?*anyopaque) callconv(cc) HRESULT,
    OleCreate: *const fn (?*const GUID, ?*const GUID, u32, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    OleCreateDefaultHandler: *const fn (?*const GUID, ?*anyopaque, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    OleCreateFromData: *const fn (?*anyopaque, ?*const GUID, u32, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    OleCreateFromFile: *const fn (?*const GUID, ?[*:0]const u16, ?*const GUID, u32, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    OleCreateLinkToFile: *const fn (?[*:0]const u16, ?*const GUID, u32, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    OleCreateMenuDescriptor: *const fn (usize, ?*const [6]i32) callconv(cc) usize,
    OleCreateStaticFromData: *const fn (?*anyopaque, ?*const GUID, u32, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    OleDestroyMenuDescriptor: *const fn (usize) callconv(cc) HRESULT,
    OleDraw: *const fn (?*anyopaque, u32, usize, ?*const [4]i32) callconv(cc) HRESULT,
    OleDuplicateData: *const fn (usize, u16, u32) callconv(cc) usize,
    OleFlushClipboard: *const fn () callconv(cc) HRESULT,
    OleGetClipboard: *const fn (?*?*anyopaque) callconv(cc) HRESULT,
    OleGetIconOfClass: *const fn (?*const GUID, ?[*:0]const u16, i32) callconv(cc) usize,
    OleInitialize: *const fn (P) callconv(cc) HRESULT,
    OleIsCurrentClipboard: *const fn (?*anyopaque) callconv(cc) HRESULT,
    OleIsRunning: *const fn (?*anyopaque) callconv(cc) i32,
    OleLoad: *const fn (?*anyopaque, ?*const GUID, ?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT,
    OleLoadFromStream: *const fn (?*anyopaque, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    OleLockRunning: *const fn (?*anyopaque, i32, i32) callconv(cc) HRESULT,
    OleQueryCreateFromData: *const fn (?*anyopaque) callconv(cc) HRESULT,
    OleQueryLinkFromData: *const fn (?*anyopaque) callconv(cc) HRESULT,
    OleRegEnumVerbs: *const fn (?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    OleRegGetMiscStatus: *const fn (?*const GUID, u32, ?*u32) callconv(cc) HRESULT,
    OleRegGetUserType: *const fn (?*const GUID, u32, ?*?[*:0]u16) callconv(cc) HRESULT,
    OleRun: *const fn (?*anyopaque) callconv(cc) HRESULT,
    OleSave: *const fn (?*anyopaque, ?*anyopaque, i32) callconv(cc) HRESULT,
    OleSaveToStream: *const fn (?*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    OleSetClipboard: *const fn (?*anyopaque) callconv(cc) HRESULT,
    OleSetContainedObject: *const fn (?*anyopaque, i32) callconv(cc) HRESULT,
    OleSetMenuDescriptor: *const fn (usize, usize, usize, ?*anyopaque, ?*anyopaque) callconv(cc) HRESULT,
    OleTranslateAccelerator: *const fn (?*anyopaque, ?*const OLEINPLACEFRAMEINFO, ?*const w.MSG) callconv(cc) HRESULT,
    OleUninitialize: *const fn () callconv(cc) void,
    ProgIDFromCLSID: *const fn (?*const GUID, ?*?[*:0]u16) callconv(cc) HRESULT,
    PropVariantClear: *const fn (*PROPVARIANT) callconv(cc) HRESULT,
    PropVariantCopy: *const fn (*PROPVARIANT, *const PROPVARIANT) callconv(cc) HRESULT,
    ReadClassStg: *const fn (?*anyopaque, ?*GUID) callconv(cc) HRESULT,
    ReadClassStm: *const fn (?*anyopaque, ?*GUID) callconv(cc) HRESULT,
    ReadFmtUserTypeStg: *const fn (?*anyopaque, ?*u32, ?*?[*:0]u16) callconv(cc) HRESULT,
    RegisterDragDrop: *const fn (usize, P) callconv(cc) HRESULT,
    ReleaseStgMedium: *const fn (*STGMEDIUM) callconv(cc) void,
    RevokeDragDrop: *const fn (usize) callconv(cc) HRESULT,
    SetConvertStg: *const fn (?*anyopaque, i32) callconv(cc) HRESULT,
    SetErrorInfo: *const fn (u32, ?*anyopaque) callconv(cc) HRESULT,
    StgCreateDocfile: *const fn (?[*:0]const u16, u32, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    StgCreateDocfileOnILockBytes: *const fn (?*anyopaque, u32, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    StgIsStorageFile: *const fn (?[*:0]const u16) callconv(cc) HRESULT,
    StgIsStorageILockBytes: *const fn (?*anyopaque) callconv(cc) HRESULT,
    StgOpenStorage: *const fn (?[*:0]const u16, ?*anyopaque, u32, ?*anyopaque, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    StgOpenStorageOnILockBytes: *const fn (?*anyopaque, ?*anyopaque, u32, ?*anyopaque, u32, ?*?*anyopaque) callconv(cc) HRESULT,
    StringFromCLSID: *const fn (*const GUID, *?[*:0]u16) callconv(cc) HRESULT,
    StringFromGUID2: *const fn (*const GUID, ?[*]u16, i32) callconv(cc) i32,
    StringFromIID: *const fn (*const GUID, *?[*:0]u16) callconv(cc) HRESULT,
    WriteClassStg: *const fn (?*anyopaque, ?*const GUID) callconv(cc) HRESULT,
    WriteClassStm: *const fn (?*anyopaque, ?*const GUID) callconv(cc) HRESULT,
    WriteFmtUserTypeStg: *const fn (?*anyopaque, u32, ?[*:0]const u16) callconv(cc) HRESULT,

    // COMBASE
    GetRestrictedErrorInfo: *const fn (?*?*anyopaque) callconv(cc) HRESULT,
    RoActivateInstance: *const fn (HSTRING, ?*?*anyopaque) callconv(cc) HRESULT,
    RoGetActivationFactory: *const fn (HSTRING, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    RoGetApartmentIdentifier: *const fn (?*u64) callconv(cc) HRESULT,
    RoInitialize: *const fn (u32) callconv(cc) HRESULT,
    RoOriginateError: *const fn (HRESULT, HSTRING) callconv(cc) i32,
    RoOriginateErrorW: *const fn (HRESULT, u32, ?[*]const u16) callconv(cc) i32,
    RoRegisterActivationFactories: *const fn (?[*]const HSTRING, ?[*]const PFNGETACTIVATIONFACTORY, u32, ?*usize) callconv(cc) HRESULT,
    RoRegisterForApartmentShutdown: *const fn (?*anyopaque, ?*u64, ?*usize) callconv(cc) HRESULT,
    RoRevokeActivationFactories: *const fn (usize) callconv(cc) void,
    RoTransformError: *const fn (HRESULT, HRESULT, HSTRING) callconv(cc) i32,
    RoTransformErrorW: *const fn (HRESULT, HRESULT, u32, ?[*]const u16) callconv(cc) i32,
    RoUninitialize: *const fn () callconv(cc) void,
    RoUnregisterForApartmentShutdown: *const fn (usize) callconv(cc) HRESULT,
    SetRestrictedErrorInfo: *const fn (?*anyopaque) callconv(cc) HRESULT,
    WindowsCompareStringOrdinal: *const fn (HSTRING, HSTRING, ?*i32) callconv(cc) HRESULT,
    WindowsConcatString: *const fn (HSTRING, HSTRING, ?*HSTRING) callconv(cc) HRESULT,
    WindowsCreateString: *const fn (?[*]const u16, u32, ?*HSTRING) callconv(cc) HRESULT,
    WindowsCreateStringReference: *const fn (?[*]const u16, u32, ?*anyopaque, ?*HSTRING) callconv(cc) HRESULT,
    WindowsDeleteString: *const fn (HSTRING) callconv(cc) HRESULT,
    WindowsDeleteStringBuffer: *const fn (?*anyopaque) callconv(cc) HRESULT,
    WindowsDuplicateString: *const fn (HSTRING, ?*HSTRING) callconv(cc) HRESULT,
    WindowsGetStringLen: *const fn (HSTRING) callconv(cc) u32,
    WindowsGetStringRawBuffer: *const fn (HSTRING, ?*u32) callconv(cc) [*:0]const u16,
    WindowsInspectString: *const fn (usize, u16, ?*anyopaque, ?*anyopaque, ?*u32, ?*usize) callconv(cc) HRESULT,
    WindowsIsStringEmpty: *const fn (HSTRING) callconv(cc) i32,
    WindowsPreallocateStringBuffer: *const fn (u32, ?*?[*]u16, ?*?*anyopaque) callconv(cc) HRESULT,
    WindowsPromoteStringBuffer: *const fn (?*anyopaque, ?*HSTRING) callconv(cc) HRESULT,
    WindowsReplaceString: *const fn (HSTRING, HSTRING, HSTRING, ?*HSTRING) callconv(cc) HRESULT,
    WindowsStringHasEmbeddedNull: *const fn (HSTRING, ?*i32) callconv(cc) HRESULT,
    WindowsSubstring: *const fn (HSTRING, u32, ?*HSTRING) callconv(cc) HRESULT,
    WindowsSubstringWithSpecifiedLength: *const fn (HSTRING, u32, u32, ?*HSTRING) callconv(cc) HRESULT,
    WindowsTrimStringEnd: *const fn (HSTRING, HSTRING, ?*HSTRING) callconv(cc) HRESULT,
    WindowsTrimStringStart: *const fn (HSTRING, HSTRING, ?*HSTRING) callconv(cc) HRESULT,

    // RPCRT4
    RpcStringFreeA: *const fn (?*?[*:0]u8) callconv(cc) i32,
    RpcStringFreeW: *const fn (?*?[*:0]u16) callconv(cc) i32,
    UuidCompare: *const fn (?*const GUID, ?*const GUID, ?*i32) callconv(cc) i32,
    UuidCreate: *const fn (?*GUID) callconv(cc) i32,
    UuidCreateNil: *const fn (?*GUID) callconv(cc) i32,
    UuidCreateSequential: *const fn (?*GUID) callconv(cc) i32,
    UuidEqual: *const fn (?*const GUID, ?*const GUID, ?*i32) callconv(cc) i32,
    UuidFromStringA: *const fn (?[*:0]const u8, ?*GUID) callconv(cc) i32,
    UuidFromStringW: *const fn (?[*:0]const u16, ?*GUID) callconv(cc) i32,
    UuidIsNil: *const fn (?*const GUID, ?*i32) callconv(cc) i32,
    UuidToStringA: *const fn (?*const GUID, ?*?[*:0]u8) callconv(cc) i32,
    UuidToStringW: *const fn (?*const GUID, ?*?[*:0]u16) callconv(cc) i32,

    // OLEACC
    AccessibleChildren: *const fn (?*anyopaque, i32, i32, ?*anyopaque, ?*i32) callconv(cc) HRESULT,
    AccessibleObjectFromWindow: *const fn (usize, u32, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    CreateStdAccessibleObject: *const fn (usize, i32, ?*const GUID, ?*?*anyopaque) callconv(cc) HRESULT,
    LresultFromObject: *const fn (?*const GUID, usize, ?*anyopaque) callconv(cc) isize,
    ObjectFromLresult: *const fn (isize, ?*const GUID, usize, ?*?*anyopaque) callconv(cc) HRESULT,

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
    // USER.ZDL's drops on a window registered with RegisterDragDrop:
    // what 0 enter, 1 over, 2 leave, 3 drop; its IDropTarget; ZWIN's
    // data and format (zwin.Drop); MK_* keys; the point on the screen;
    // the effects allowed in, the one taken out
    zdos_ole_drop: *const fn (u32, usize, ?[*]const u8, usize, u32, u32, i32, i32, *u32) callconv(cc) HRESULT,
};

comptime {
    std.debug.assert(@sizeOf(VARIANT) == if (@sizeOf(usize) == 8) 24 else 16);
    std.debug.assert(@sizeOf(GUID) == 16);
}
