// OLE.ZDL: Win32's COM and OLE (ole32's, combase's): memory, GUIDs,
// PROPVARIANTs, drag and drop, Windows Runtime strings; in ole/:
// streams, compound files, monikers, the Running Object Table and
// the OLE clipboard.
// One copy per program; BSTRs and VARIANTs are OLEAUT.ZDL's.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const o = zdos.ole_api;
const Api = o.Api;
const GUID = o.GUID;
const VARIANT = o.VARIANT;
const BSTR = o.BSTR;
const HRESULT = o.HRESULT;

comptime {
    _ = zdos;
    zdos.win32.checkExports(Api, @embedFile("ole/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

const cc = zdos.win32.cc;

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(10000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| @field(t, f.name) = &@field(@This(), f.name);
    break :blk t;
};

// THE PARTS (their functions in the table by these names)
const streams = @import("ole/streams.zig");
const storage = @import("ole/storage.zig");
const com = @import("ole/com.zig");
const clip = @import("ole/clip.zig");
const winrt = @import("ole/winrt.zig");
const rpc = @import("ole/rpc.zig");
pub const UuidCreate = rpc.UuidCreate;
pub const UuidCreateSequential = rpc.UuidCreateSequential;
pub const UuidCreateNil = rpc.UuidCreateNil;
pub const UuidIsNil = rpc.UuidIsNil;
pub const UuidEqual = rpc.UuidEqual;
pub const UuidCompare = rpc.UuidCompare;
pub const UuidToStringW = rpc.UuidToStringW;
pub const UuidToStringA = rpc.UuidToStringA;
pub const UuidFromStringW = rpc.UuidFromStringW;
pub const UuidFromStringA = rpc.UuidFromStringA;
pub const RpcStringFreeW = rpc.RpcStringFreeW;
pub const RpcStringFreeA = rpc.RpcStringFreeA;
pub const CreateStdAccessibleObject = rpc.CreateStdAccessibleObject;
pub const AccessibleObjectFromWindow = rpc.AccessibleObjectFromWindow;
pub const AccessibleChildren = rpc.AccessibleChildren;
pub const LresultFromObject = rpc.LresultFromObject;
pub const ObjectFromLresult = rpc.ObjectFromLresult;
pub const CreateStreamOnHGlobal = streams.CreateStreamOnHGlobal;
pub const GetHGlobalFromStream = streams.GetHGlobalFromStream;
pub const CreateILockBytesOnHGlobal = streams.CreateILockBytesOnHGlobal;
pub const GetHGlobalFromILockBytes = streams.GetHGlobalFromILockBytes;
pub const WriteClassStm = streams.WriteClassStm;
pub const ReadClassStm = streams.ReadClassStm;
pub const OleSaveToStream = streams.OleSaveToStream;
pub const OleLoadFromStream = streams.OleLoadFromStream;
pub const StgCreateDocfileOnILockBytes = storage.StgCreateDocfileOnILockBytes;
pub const StgOpenStorageOnILockBytes = storage.StgOpenStorageOnILockBytes;
pub const StgCreateDocfile = storage.StgCreateDocfile;
pub const StgOpenStorage = storage.StgOpenStorage;
pub const StgIsStorageFile = storage.StgIsStorageFile;
pub const StgIsStorageILockBytes = storage.StgIsStorageILockBytes;
pub const ReadClassStg = storage.ReadClassStg;
pub const WriteClassStg = storage.WriteClassStg;
pub const WriteFmtUserTypeStg = storage.WriteFmtUserTypeStg;
pub const ReadFmtUserTypeStg = storage.ReadFmtUserTypeStg;
pub const SetConvertStg = storage.SetConvertStg;
pub const GetClassFile = storage.GetClassFile;
pub const CoRegisterClassObject = com.CoRegisterClassObject;
pub const CoRevokeClassObject = com.CoRevokeClassObject;
pub const CoResumeClassObjects = com.CoResumeClassObjects;
pub const CoSuspendClassObjects = com.CoSuspendClassObjects;
pub const CoAddRefServerProcess = com.CoAddRefServerProcess;
pub const CoReleaseServerProcess = com.CoReleaseServerProcess;
pub const CoGetTreatAsClass = com.CoGetTreatAsClass;
pub const CoTreatAsClass = com.CoTreatAsClass;
pub const CoLockObjectExternal = com.CoLockObjectExternal;
pub const CoDisconnectObject = com.CoDisconnectObject;
pub const CoFreeUnusedLibraries = com.CoFreeUnusedLibraries;
pub const CoFreeUnusedLibrariesEx = com.CoFreeUnusedLibrariesEx;
pub const CoFreeAllLibraries = com.CoFreeAllLibraries;
pub const IsEqualGUID = com.IsEqualGUID;
pub const GetRunningObjectTable = com.GetRunningObjectTable;
pub const CreateBindCtx = com.CreateBindCtx;
pub const CreateFileMoniker = com.CreateFileMoniker;
pub const CreateItemMoniker = com.CreateItemMoniker;
pub const CreateGenericComposite = com.CreateGenericComposite;
pub const MkParseDisplayName = com.MkParseDisplayName;
pub const CoGetObject = com.CoGetObject;
pub const CoGetMarshalSizeMax = com.CoGetMarshalSizeMax;
pub const CoMarshalInterface = com.CoMarshalInterface;
pub const CoUnmarshalInterface = com.CoUnmarshalInterface;
pub const CoReleaseMarshalData = com.CoReleaseMarshalData;
pub const CoMarshalInterThreadInterfaceInStream = com.CoMarshalInterThreadInterfaceInStream;
pub const CoGetInterfaceAndReleaseStream = com.CoGetInterfaceAndReleaseStream;
pub const CoGetApartmentType = com.CoGetApartmentType;
pub const CoGetObjectContext = com.CoGetObjectContext;
pub const CoGetContextToken = com.CoGetContextToken;
pub const CoGetCallContext = com.CoGetCallContext;
pub const CoSetProxyBlanket = com.CoSetProxyBlanket;
pub const CoQueryProxyBlanket = com.CoQueryProxyBlanket;
pub const CoAllowSetForegroundWindow = com.CoAllowSetForegroundWindow;
pub const CoFileTimeNow = com.CoFileTimeNow;
pub const CoWaitForMultipleHandles = com.CoWaitForMultipleHandles;
pub const CoIncrementMTAUsage = com.CoIncrementMTAUsage;
pub const CoDecrementMTAUsage = com.CoDecrementMTAUsage;
pub const CoRegisterInitializeSpy = com.CoRegisterInitializeSpy;
pub const CoRevokeInitializeSpy = com.CoRevokeInitializeSpy;
pub const SetErrorInfo = com.SetErrorInfo;
pub const GetErrorInfo = com.GetErrorInfo;
pub const CreateErrorInfo = com.CreateErrorInfo;
pub const OleRun = com.OleRun;
pub const OleIsRunning = com.OleIsRunning;
pub const OleLockRunning = com.OleLockRunning;
pub const OleSetContainedObject = com.OleSetContainedObject;
pub const OleDraw = com.OleDraw;
pub const OleSave = com.OleSave;
pub const OleLoad = com.OleLoad;
pub const OleCreate = com.OleCreate;
pub const OleCreateFromData = com.OleCreateFromData;
pub const OleCreateFromFile = com.OleCreateFromFile;
pub const OleCreateLinkToFile = com.OleCreateLinkToFile;
pub const OleCreateStaticFromData = com.OleCreateStaticFromData;
pub const OleCreateDefaultHandler = com.OleCreateDefaultHandler;
pub const CreateDataAdviseHolder = com.CreateDataAdviseHolder;
pub const CreateOleAdviseHolder = com.CreateOleAdviseHolder;
pub const OleRegGetUserType = com.OleRegGetUserType;
pub const OleRegGetMiscStatus = com.OleRegGetMiscStatus;
pub const OleRegEnumVerbs = com.OleRegEnumVerbs;
pub const OleGetIconOfClass = com.OleGetIconOfClass;
pub const OleCreateMenuDescriptor = com.OleCreateMenuDescriptor;
pub const OleDestroyMenuDescriptor = com.OleDestroyMenuDescriptor;
pub const OleSetMenuDescriptor = com.OleSetMenuDescriptor;
pub const IsAccelerator = com.IsAccelerator;
pub const OleTranslateAccelerator = com.OleTranslateAccelerator;
pub const OleSetClipboard = clip.OleSetClipboard;
pub const OleFlushClipboard = clip.OleFlushClipboard;
pub const OleIsCurrentClipboard = clip.OleIsCurrentClipboard;
pub const OleGetClipboard = clip.OleGetClipboard;
pub const OleDuplicateData = clip.OleDuplicateData;
pub const OleQueryCreateFromData = clip.OleQueryCreateFromData;
pub const OleQueryLinkFromData = clip.OleQueryLinkFromData;
pub const WindowsCreateString = winrt.WindowsCreateString;
pub const WindowsCreateStringReference = winrt.WindowsCreateStringReference;
pub const WindowsDeleteString = winrt.WindowsDeleteString;
pub const WindowsDuplicateString = winrt.WindowsDuplicateString;
pub const WindowsGetStringLen = winrt.WindowsGetStringLen;
pub const WindowsGetStringRawBuffer = winrt.WindowsGetStringRawBuffer;
pub const WindowsIsStringEmpty = winrt.WindowsIsStringEmpty;
pub const WindowsStringHasEmbeddedNull = winrt.WindowsStringHasEmbeddedNull;
pub const WindowsCompareStringOrdinal = winrt.WindowsCompareStringOrdinal;
pub const WindowsConcatString = winrt.WindowsConcatString;
pub const WindowsSubstring = winrt.WindowsSubstring;
pub const WindowsSubstringWithSpecifiedLength = winrt.WindowsSubstringWithSpecifiedLength;
pub const WindowsTrimStringStart = winrt.WindowsTrimStringStart;
pub const WindowsTrimStringEnd = winrt.WindowsTrimStringEnd;
pub const WindowsReplaceString = winrt.WindowsReplaceString;
pub const WindowsPreallocateStringBuffer = winrt.WindowsPreallocateStringBuffer;
pub const WindowsPromoteStringBuffer = winrt.WindowsPromoteStringBuffer;
pub const WindowsDeleteStringBuffer = winrt.WindowsDeleteStringBuffer;
pub const WindowsInspectString = winrt.WindowsInspectString;
pub const RoInitialize = winrt.RoInitialize;
pub const RoUninitialize = winrt.RoUninitialize;
pub const RoRegisterActivationFactories = winrt.RoRegisterActivationFactories;
pub const RoRevokeActivationFactories = winrt.RoRevokeActivationFactories;
pub const RoGetActivationFactory = winrt.RoGetActivationFactory;
pub const RoActivateInstance = winrt.RoActivateInstance;
pub const RoOriginateError = winrt.RoOriginateError;
pub const RoOriginateErrorW = winrt.RoOriginateErrorW;
pub const RoTransformError = winrt.RoTransformError;
pub const RoTransformErrorW = winrt.RoTransformErrorW;
pub const SetRestrictedErrorInfo = winrt.SetRestrictedErrorInfo;
pub const GetRestrictedErrorInfo = winrt.GetRestrictedErrorInfo;
pub const RoGetApartmentIdentifier = winrt.RoGetApartmentIdentifier;
pub const RoRegisterForApartmentShutdown = winrt.RoRegisterForApartmentShutdown;
pub const RoUnregisterForApartmentShutdown = winrt.RoUnregisterForApartmentShutdown;

const S_OK = zdos.win32.S_OK;
const S_FALSE = zdos.win32.S_FALSE;
const E_OUTOFMEMORY = zdos.win32.E_OUTOFMEMORY;
const E_INVALIDARG = zdos.win32.E_INVALIDARG;
const REGDB_E_CLASSNOTREG = zdos.win32.REGDB_E_CLASSNOTREG;
const CO_E_CLASSSTRING: HRESULT = @bitCast(@as(u32, 0x800401F3));
const DRAGDROP_S_CANCEL: HRESULT = 0x00040101;
const DISP_E_BADVARTYPE: HRESULT = @bitCast(@as(u32, 0x80020008));

fn M() *const abi.MemoryApi {
    return zdos.table().memory;
}

// MEMORY: 16 bytes before a block, its size first (as KERNEL's)
const header = 16;

fn alloc(size: usize) ?[*]u8 {
    const raw = M().alloc(size + header) orelse return null;
    @as(*usize, @ptrCast(raw)).* = size;
    return raw + header;
}

fn free(p: ?*anyopaque) void {
    const q: [*]u8 = @ptrCast(p orelse return);
    M().free(@alignCast(q - header));
}

// COM: started per thread on Windows; here one start serves all

pub var starts: u32 = 0;

pub fn CoInitialize(_: ?*anyopaque) callconv(cc) HRESULT {
    return CoInitializeEx(null, 0);
}

pub fn CoInitializeEx(_: ?*anyopaque, _: u32) callconv(cc) HRESULT {
    const n = @atomicRmw(u32, &starts, .Add, 1, .monotonic);
    return if (n == 0) S_OK else S_FALSE;
}

pub fn CoUninitialize() callconv(cc) void {
    _ = @atomicRmw(u32, &starts, .Sub, 1, .monotonic);
}

// THE CLASSES (Windows' InprocServer32s): the file dialogs and the
// taskbar list (SHELL), DirectInput (DINPUT), DirectSound (DSOUND),
// DirectDraw (DDRAW)
const Server = struct { clsid: GUID, lib: enum { shell, dinput, dsound, ddraw } };
const servers = [_]Server{
    .{ .clsid = .{ .Data1 = 0xDC1C5A9C, .Data2 = 0xE88A, .Data3 = 0x4dde, .Data4 = .{ 0xA5, 0xA1, 0x60, 0xF8, 0x2A, 0x20, 0xAE, 0xF7 } }, .lib = .shell }, // CLSID_FileOpenDialog
    .{ .clsid = .{ .Data1 = 0xC0B4E2F3, .Data2 = 0xBA21, .Data3 = 0x4773, .Data4 = .{ 0x8D, 0xBA, 0x33, 0x5E, 0xC9, 0x46, 0xEB, 0x8B } }, .lib = .shell }, // CLSID_FileSaveDialog
    .{ .clsid = .{ .Data1 = 0x56FDF344, .Data2 = 0xFD6D, .Data3 = 0x11D0, .Data4 = .{ 0x95, 0x8A, 0x00, 0x60, 0x97, 0xC9, 0xA0, 0x90 } }, .lib = .shell }, // CLSID_TaskbarList
    // CLSID_DirectInput, CLSID_DirectInputDevice, the 8s:
    .{ .clsid = .{ .Data1 = 0x25E609E0, .Data2 = 0xB259, .Data3 = 0x11CF, .Data4 = .{ 0xBF, 0xC7, 0x44, 0x45, 0x53, 0x54, 0, 0 } }, .lib = .dinput },
    .{ .clsid = .{ .Data1 = 0x25E609E1, .Data2 = 0xB259, .Data3 = 0x11CF, .Data4 = .{ 0xBF, 0xC7, 0x44, 0x45, 0x53, 0x54, 0, 0 } }, .lib = .dinput },
    .{ .clsid = .{ .Data1 = 0x25E609E4, .Data2 = 0xB259, .Data3 = 0x11CF, .Data4 = .{ 0xBF, 0xC7, 0x44, 0x45, 0x53, 0x54, 0, 0 } }, .lib = .dinput },
    .{ .clsid = .{ .Data1 = 0x25E609E5, .Data2 = 0xB259, .Data3 = 0x11CF, .Data4 = .{ 0xBF, 0xC7, 0x44, 0x45, 0x53, 0x54, 0, 0 } }, .lib = .dinput },
    // CLSID_DirectSound, CLSID_DirectSound8:
    .{ .clsid = .{ .Data1 = 0x47D4D946, .Data2 = 0x62E8, .Data3 = 0x11CF, .Data4 = .{ 0x93, 0xBC, 0x44, 0x45, 0x53, 0x54, 0, 0 } }, .lib = .dsound },
    .{ .clsid = .{ .Data1 = 0x3901CC3F, .Data2 = 0x84B5, .Data3 = 0x4FA4, .Data4 = .{ 0xBA, 0x35, 0xAA, 0x81, 0x72, 0xB8, 0xA0, 0x9B } }, .lib = .dsound },
    // CLSID_DirectDraw, CLSID_DirectDraw7, CLSID_DirectDrawClipper:
    .{ .clsid = .{ .Data1 = 0xD7B70EE0, .Data2 = 0x4340, .Data3 = 0x11CF, .Data4 = .{ 0xB0, 0x63, 0x00, 0x20, 0xAF, 0xC2, 0xCD, 0x35 } }, .lib = .ddraw },
    .{ .clsid = .{ .Data1 = 0x3C305196, .Data2 = 0x50DB, .Data3 = 0x11D3, .Data4 = .{ 0x9C, 0xFE, 0x00, 0xC0, 0x4F, 0xD9, 0x30, 0xC5 } }, .lib = .ddraw },
    .{ .clsid = .{ .Data1 = 0x593817A0, .Data2 = 0x7DB3, .Data3 = 0x11CF, .Data4 = .{ 0xA2, 0xDE, 0x00, 0xAA, 0x00, 0xB9, 0x33, 0x56 } }, .lib = .ddraw },
};

var shell: ?*const zdos.shell_api.Api = null;
var dinput: ?*const zdos.dinput_api.Api = null;
var dsound: ?*const zdos.dsound_api.Api = null;
var ddraw: ?*const zdos.ddraw_api.Api = null;

const IID_IClassFactory = GUID{ .Data1 = 1, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };

const FactoryVtbl = extern struct {
    QueryInterface: *const fn (*Factory, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*Factory) callconv(cc) u32,
    Release: *const fn (*Factory) callconv(cc) u32,
    CreateInstance: *const fn (*Factory, ?*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    LockServer: *const fn (*Factory, i32) callconv(cc) HRESULT,
};
const Factory = extern struct { vtbl: *const FactoryVtbl };

pub fn CoGetClassObject(asked: *const GUID, _: u32, _: ?*anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    out.* = null;
    // the program's own classes first, then the class it's treated as:
    if (com.registered(asked, id, out)) |r| return r;
    var treat: GUID = asked.*;
    const clsid: *const GUID = if (com.CoGetTreatAsClass(asked, &treat) == S_OK) &treat else asked;
    if (clsid != asked) if (com.registered(clsid, id, out)) |r| return r;
    for (servers) |sv| if (std.meta.eql(sv.clsid, clsid.*)) switch (sv.lib) {
        .shell => {
            if (shell == null) shell = zdos.library(zdos.shell_api.Api, "SHELL") catch return REGDB_E_CLASSNOTREG;
            return shell.?.DllGetClassObject(@ptrCast(clsid), @ptrCast(id), out);
        },
        .dinput => {
            if (dinput == null) dinput = zdos.library(zdos.dinput_api.Api, "DINPUT") catch return REGDB_E_CLASSNOTREG;
            return dinput.?.DllGetClassObject(clsid, id, out);
        },
        .dsound => {
            if (dsound == null) dsound = zdos.library(zdos.dsound_api.Api, "DSOUND") catch return REGDB_E_CLASSNOTREG;
            return dsound.?.DllGetClassObject(clsid, id, out);
        },
        .ddraw => {
            if (ddraw == null) ddraw = zdos.library(zdos.ddraw_api.Api, "DDRAW") catch return REGDB_E_CLASSNOTREG;
            return ddraw.?.DllGetClassObject(clsid, id, @ptrCast(out));
        },
    };
    return REGDB_E_CLASSNOTREG;
}

pub fn CoCreateInstance(clsid: *const GUID, outer: ?*anyopaque, ctx: u32, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    out.* = null;
    var f: ?*anyopaque = null;
    const r = CoGetClassObject(clsid, ctx, null, &IID_IClassFactory, &f);
    if (r != S_OK) return r;
    const factory: *Factory = @ptrCast(@alignCast(f.?));
    defer _ = factory.vtbl.Release(factory);
    return factory.vtbl.CreateInstance(factory, outer, id, out);
}

// ProgIDs ("Word.Application"): the registry's, HKEY_CLASSES_ROOT
// <ProgID>\CLSID and CLSID\{...}\ProgID (ADVAPI.ZDL's)

var advapi: ?*const zdos.advapi_api.Api = null;

// A REG_SZ of HKEY_CLASSES_ROOT\path into out, its length
fn classesText(path: []const u8, out: []u16) ?usize {
    if (advapi == null) advapi = zdos.library(zdos.advapi_api.Api, "ADVAPI") catch return null;
    var wp: [300]u16 = undefined;
    const n = zdos.win32.toWide(path, wp[0 .. wp.len - 1]);
    wp[n] = 0;
    var size: u32 = @intCast(out.len * 2);
    const RRF_RT_REG_SZ = 0x2;
    if (advapi.?.RegGetValueW(zdos.advapi_api.HKEY_CLASSES_ROOT, @ptrCast(&wp), null, RRF_RT_REG_SZ, null, out.ptr, &size) != 0) return null;
    return std.mem.indexOfScalar(u16, out[0 .. size / 2], 0) orelse size / 2;
}

pub fn CLSIDFromProgID(name: ?[*:0]const u16, out: *GUID) callconv(cc) HRESULT {
    out.* = std.mem.zeroes(GUID);
    var nb: [256]u8 = undefined;
    const prog = zdos.win32.fromWide(name orelse return E_INVALIDARG, -1, &nb);
    var pb: [300]u8 = undefined;
    const path = std.fmt.bufPrint(&pb, "{s}\\CLSID", .{prog}) catch return CO_E_CLASSSTRING;
    var t: [64]u16 = undefined;
    const n = classesText(path, &t) orelse return CO_E_CLASSSTRING;
    out.* = parseGuid(t[0..n]) orelse return CO_E_CLASSSTRING;
    return S_OK;
}

// The class's ProgID (CoTaskMemAlloc's)
pub fn ProgIDFromCLSID(clsid: ?*const GUID, out: ?*?[*:0]u16) callconv(cc) HRESULT {
    const to = out orelse return E_INVALIDARG;
    to.* = null;
    var g: [38]u8 = undefined;
    guidText(clsid orelse return E_INVALIDARG, &g);
    var pb: [64]u8 = undefined;
    const path = std.fmt.bufPrint(&pb, "CLSID\\{s}\\ProgID", .{g}) catch return REGDB_E_CLASSNOTREG;
    var t: [256]u16 = undefined;
    const n = classesText(path, &t) orelse return REGDB_E_CLASSNOTREG;
    const m: [*]u16 = @ptrCast(@alignCast(alloc((n + 1) * 2) orelse return E_OUTOFMEMORY));
    @memcpy(m[0..n], t[0..n]);
    m[n] = 0;
    to.* = @ptrCast(m);
    return S_OK;
}

pub fn CLSIDFromProgIDEx(name: ?[*:0]const u16, out: *GUID) callconv(cc) HRESULT {
    return CLSIDFromProgID(name, out);
}

var guid_state: u64 = 0;

// A version-4 GUID from the counter's nanoseconds, well mixed (splitmix64)
pub fn CoCreateGuid(out: *GUID) callconv(cc) HRESULT {
    if (guid_state == 0) guid_state = zdos.table().time.nanos() ^ 0x9E3779B97F4A7C15;
    var bytes: [16]u8 = undefined;
    for (0..2) |i| {
        guid_state +%= 0x9E3779B97F4A7C15 +% zdos.table().time.nanos();
        var z = guid_state;
        z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
        z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
        z ^= z >> 31;
        std.mem.writeInt(u64, bytes[i * 8 ..][0..8], z, .little);
    }
    bytes[7] = (bytes[7] & 0x0F) | 0x40; // version 4
    bytes[8] = (bytes[8] & 0x3F) | 0x80; // the variant
    out.* = .{
        .Data1 = std.mem.readInt(u32, bytes[0..4], .little),
        .Data2 = std.mem.readInt(u16, bytes[4..6], .little),
        .Data3 = std.mem.readInt(u16, bytes[6..8], .little),
        .Data4 = bytes[8..16].*,
    };
    return S_OK;
}

pub fn CoTaskMemAlloc(size: usize) callconv(cc) ?*anyopaque {
    return alloc(size);
}

pub fn CoTaskMemRealloc(p: ?*anyopaque, size: usize) callconv(cc) ?*anyopaque {
    const q: [*]u8 = @ptrCast(p orelse return alloc(size));
    const old = @as(*usize, @ptrCast(@alignCast(q - header))).*;
    if (size <= old) return q;
    const n = alloc(size) orelse return null;
    @memcpy(n[0..old], q[0..old]);
    free(q);
    return n;
}

pub fn CoTaskMemFree(p: ?*anyopaque) callconv(cc) void {
    free(p);
}

// GUIDS AS TEXT: {XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX}

fn guidText(g: *const GUID, out: *[38]u8) void {
    _ = std.fmt.bufPrint(out, "{{{X:0>8}-{X:0>4}-{X:0>4}-{X:0>2}{X:0>2}-{X:0>2}{X:0>2}{X:0>2}{X:0>2}{X:0>2}{X:0>2}}}", .{
        g.Data1,    g.Data2,    g.Data3,    g.Data4[0], g.Data4[1], g.Data4[2],
        g.Data4[3], g.Data4[4], g.Data4[5], g.Data4[6], g.Data4[7],
    }) catch unreachable;
}

fn parseGuid(s: []const u16) ?GUID {
    if (s.len != 38 or s[0] != '{' or s[37] != '}') return null;
    var t: [36]u8 = undefined;
    for (s[1..37], 0..) |c, i| t[i] = if (c < 128) @intCast(c) else return null;
    if (t[8] != '-' or t[13] != '-' or t[18] != '-' or t[23] != '-') return null;
    var g: GUID = undefined;
    g.Data1 = std.fmt.parseInt(u32, t[0..8], 16) catch return null;
    g.Data2 = std.fmt.parseInt(u16, t[9..13], 16) catch return null;
    g.Data3 = std.fmt.parseInt(u16, t[14..18], 16) catch return null;
    g.Data4[0] = std.fmt.parseInt(u8, t[19..21], 16) catch return null;
    g.Data4[1] = std.fmt.parseInt(u8, t[21..23], 16) catch return null;
    for (0..6) |i| g.Data4[2 + i] = std.fmt.parseInt(u8, t[24 + i * 2 ..][0..2], 16) catch return null;
    return g;
}

pub fn CLSIDFromString(s: ?[*:0]const u16, out: *GUID) callconv(cc) HRESULT {
    const str = std.mem.span(s orelse return E_INVALIDARG);
    out.* = parseGuid(str) orelse return CO_E_CLASSSTRING;
    return S_OK;
}

pub fn IIDFromString(s: ?[*:0]const u16, out: *GUID) callconv(cc) HRESULT {
    const str = std.mem.span(s orelse return E_INVALIDARG);
    out.* = parseGuid(str) orelse return E_INVALIDARG;
    return S_OK;
}

pub fn StringFromCLSID(g: *const GUID, out: *?[*:0]u16) callconv(cc) HRESULT {
    const p = alloc(39 * 2) orelse return E_OUTOFMEMORY;
    const wbuf: [*]u16 = @ptrCast(@alignCast(p));
    _ = StringFromGUID2(g, wbuf, 39);
    out.* = @ptrCast(wbuf);
    return S_OK;
}

pub fn StringFromIID(g: *const GUID, out: *?[*:0]u16) callconv(cc) HRESULT {
    return StringFromCLSID(g, out);
}

// The characters written with the 0 (39), or 0 if cap is too small
pub fn StringFromGUID2(g: *const GUID, out: ?[*]u16, cap: i32) callconv(cc) i32 {
    if (cap < 39) return 0;
    var t: [38]u8 = undefined;
    guidText(g, &t);
    for (t, 0..) |c, i| out.?[i] = c;
    out.?[38] = 0;
    return 39;
}

// OLE

pub fn OleInitialize(_: ?*anyopaque) callconv(cc) HRESULT {
    return CoInitializeEx(null, 2);
}

pub fn OleUninitialize() callconv(cc) void {
    CoUninitialize();
}

// DRAG AND DROP on ZWIN's, through USER.ZDL. A window's IDropTarget
// is its property "OleDropTargetInterface", as on Windows. USER.ZDL's
// drops on it come to zdos_ole_drop with a data object of ZWIN's
// data (the source's own one when the drag is this program's).
// DoDragDrop gives ZWIN the source's CF_HDROP (else its text) and
// runs USER.ZDL's loop.

const DRAGDROP_S_DROP: HRESULT = 0x00040100;
const DRAGDROP_E_NOTREGISTERED: HRESULT = @bitCast(@as(u32, 0x80040100));
const DRAGDROP_E_ALREADYREGISTERED: HRESULT = @bitCast(@as(u32, 0x80040101));
const DRAGDROP_E_INVALIDHWND: HRESULT = @bitCast(@as(u32, 0x80040102));
const E_NOTIMPL = zdos.win32.E_NOTIMPL;
const E_NOINTERFACE = zdos.win32.E_NOINTERFACE;
const DV_E_FORMATETC: HRESULT = @bitCast(@as(u32, 0x80040064));
const OLE_E_ADVISENOTSUPPORTED: HRESULT = @bitCast(@as(u32, 0x80040003));
const CF_TEXT: u16 = 1;
const CF_UNICODETEXT: u16 = 13;
const CF_HDROP: u16 = 15;
const drop_files: u32 = 1; // zwin.Drop's formats
const drop_text: u32 = 2;

const prop_name = std.unicode.utf8ToUtf16LeStringLiteral("OleDropTargetInterface");

var user: ?*const zdos.user_api.Api = null;

fn U() ?*const zdos.user_api.Api {
    if (user == null) user = zdos.library(zdos.user_api.Api, "USER") catch null;
    return user;
}

fn guid(d1: u32) GUID {
    return .{ .Data1 = d1, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };
}

const IID_IUnknown = guid(0);
const IID_IDataObject = guid(0x10E);
const IID_IEnumFORMATETC = guid(0x103);

pub fn RegisterDragDrop(h: usize, target: ?*anyopaque) callconv(cc) HRESULT {
    const t = target orelse return E_INVALIDARG;
    const u = U() orelse return E_OUTOFMEMORY;
    if (u.IsWindow(h) == 0) return DRAGDROP_E_INVALIDHWND;
    if (u.GetPropW(h, @intFromPtr(prop_name)) != 0) return DRAGDROP_E_ALREADYREGISTERED;
    if (u.SetPropW(h, @intFromPtr(prop_name), @intFromPtr(t)) == 0) return E_OUTOFMEMORY;
    _ = vcall(t, 1);
    return S_OK;
}

pub fn RevokeDragDrop(h: usize) callconv(cc) HRESULT {
    const u = U() orelse return DRAGDROP_E_NOTREGISTERED;
    const t = u.RemovePropW(h, @intFromPtr(prop_name));
    if (t == 0) return DRAGDROP_E_NOTREGISTERED;
    _ = vcall(@ptrFromInt(t), 2);
    return S_OK;
}

const POINTL = extern struct { x: i32, y: i32 };
pub const FORMATETC = extern struct { cfFormat: u16, ptd: ?*anyopaque, dwAspect: u32, lindex: i32, tymed: u32 };

const DropTargetVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    DragEnter: *const fn (*anyopaque, ?*anyopaque, u32, POINTL, *u32) callconv(cc) HRESULT,
    DragOver: *const fn (*anyopaque, u32, POINTL, *u32) callconv(cc) HRESULT,
    DragLeave: *const fn (*anyopaque) callconv(cc) HRESULT,
    Drop: *const fn (*anyopaque, ?*anyopaque, u32, POINTL, *u32) callconv(cc) HRESULT,
};

const DropSourceVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    QueryContinueDrag: *const fn (*anyopaque, i32, u32) callconv(cc) HRESULT,
    GiveFeedback: *const fn (*anyopaque, u32) callconv(cc) HRESULT,
};

const DataVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    GetData: *const fn (*anyopaque, *const FORMATETC, *o.STGMEDIUM) callconv(cc) HRESULT,
    GetDataHere: *const fn (*anyopaque, *const FORMATETC, *o.STGMEDIUM) callconv(cc) HRESULT,
    QueryGetData: *const fn (*anyopaque, *const FORMATETC) callconv(cc) HRESULT,
    GetCanonicalFormatEtc: *const fn (*anyopaque, *const FORMATETC, *FORMATETC) callconv(cc) HRESULT,
    SetData: *const fn (*anyopaque, *const FORMATETC, *o.STGMEDIUM, i32) callconv(cc) HRESULT,
    EnumFormatEtc: *const fn (*anyopaque, u32, *?*anyopaque) callconv(cc) HRESULT,
    DAdvise: *const fn (*anyopaque, *const FORMATETC, u32, ?*anyopaque, *u32) callconv(cc) HRESULT,
    DUnadvise: *const fn (*anyopaque, u32) callconv(cc) HRESULT,
    EnumDAdvise: *const fn (*anyopaque, *?*anyopaque) callconv(cc) HRESULT,
};

fn vtblOf(comptime V: type, p: *anyopaque) *const V {
    return @as(*const *const V, @ptrCast(@alignCast(p))).*;
}

// ZWIN'S DATA AS AN IDataObject: paths as CF_HDROP, text as
// CF_UNICODETEXT and CF_TEXT, in HGLOBALs (KERNEL's blocks)

const Data = struct {
    vtbl: *const DataVtbl = &data_vtbl,
    refs: u32 = 1,
    format: u32,
    bytes: []u8,

    fn of(p: *anyopaque) *Data {
        return @ptrCast(@alignCast(p));
    }

    fn formats(d: *const Data) []const u16 {
        return switch (d.format) {
            drop_files => &.{CF_HDROP},
            drop_text => &.{ CF_UNICODETEXT, CF_TEXT },
            else => &.{},
        };
    }

    fn has(d: *const Data, f: *const FORMATETC) bool {
        if (f.tymed & TYMED_HGLOBAL == 0) return false;
        for (d.formats()) |c| if (c == f.cfFormat) return true;
        return false;
    }
};

const data_vtbl: DataVtbl = .{
    .QueryInterface = dataQuery,
    .AddRef = dataAddRef,
    .Release = dataRelease,
    .GetData = dataGet,
    .GetDataHere = dataGetHere,
    .QueryGetData = dataQueryGet,
    .GetCanonicalFormatEtc = dataCanonical,
    .SetData = dataSet,
    .EnumFormatEtc = dataEnum,
    .DAdvise = dataAdvise,
    .DUnadvise = dataUnadvise,
    .EnumDAdvise = dataEnumAdvise,
};

fn newData(format: u32, bytes: []const u8) ?*Data {
    const d = zdos.allocator.create(Data) catch return null;
    const copy = zdos.allocator.dupe(u8, bytes) catch {
        zdos.allocator.destroy(d);
        return null;
    };
    d.* = .{ .format = format, .bytes = copy };
    return d;
}

fn dataQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (std.meta.eql(id.*, IID_IUnknown) or std.meta.eql(id.*, IID_IDataObject)) {
        _ = dataAddRef(p);
        out.* = p;
        return S_OK;
    }
    out.* = null;
    return E_NOINTERFACE;
}

fn dataAddRef(p: *anyopaque) callconv(cc) u32 {
    const d = Data.of(p);
    d.refs += 1;
    return d.refs;
}

fn dataRelease(p: *anyopaque) callconv(cc) u32 {
    const d = Data.of(p);
    d.refs -= 1;
    if (d.refs > 0) return d.refs;
    zdos.allocator.free(d.bytes);
    zdos.allocator.destroy(d);
    return 0;
}

fn utf16Len(s: []const u8) usize {
    var n: usize = 0;
    var it = std.unicode.Utf8View.initUnchecked(s).iterator();
    while (it.nextCodepoint()) |cp| n += if (cp >= 0x10000) 2 else 1;
    return n;
}

// UTF-8 into UTF-16 units at out (room for them all)
fn wideInto(s: []const u8, out: [*]align(1) u16) usize {
    var n: usize = 0;
    var it = std.unicode.Utf8View.initUnchecked(s).iterator();
    while (it.nextCodepoint()) |cp| {
        if (cp >= 0x10000) {
            const v = cp - 0x10000;
            out[n] = @intCast(0xD800 + (v >> 10));
            out[n + 1] = @intCast(0xDC00 + (v & 0x3FF));
            n += 2;
        } else {
            out[n] = @intCast(cp);
            n += 1;
        }
    }
    return n;
}

fn dataGet(p: *anyopaque, f: *const FORMATETC, m: *o.STGMEDIUM) callconv(cc) HRESULT {
    const d = Data.of(p);
    if (!d.has(f)) return DV_E_FORMATETC;
    const block: [*]u8 = switch (f.cfFormat) {
        CF_TEXT => blk: {
            const b = alloc(d.bytes.len + 1) orelse return E_OUTOFMEMORY;
            @memcpy(b[0..d.bytes.len], d.bytes);
            b[d.bytes.len] = 0;
            break :blk b;
        },
        CF_UNICODETEXT => blk: {
            const b = alloc(2 * (utf16Len(d.bytes) + 1)) orelse return E_OUTOFMEMORY;
            const out: [*]align(1) u16 = @ptrCast(b);
            out[wideInto(d.bytes, out)] = 0;
            break :blk b;
        },
        else => blk: {
            // DROPFILES (20 bytes), the paths, each with a 0, a 0:
            var units: usize = 1;
            var it = std.mem.tokenizeAny(u8, d.bytes, "\r\n");
            while (it.next()) |path| units += utf16Len(path) + 1;
            const b = alloc(20 + 2 * units) orelse return E_OUTOFMEMORY;
            @memset(b[0..20], 0);
            std.mem.writeInt(u32, b[0..4], 20, .little);
            std.mem.writeInt(u32, b[16..20], 1, .little); // wide
            const out: [*]align(1) u16 = @ptrCast(b + 20);
            var at: usize = 0;
            it.reset();
            while (it.next()) |path| {
                at += wideInto(path, out + at);
                out[at] = 0;
                at += 1;
            }
            out[at] = 0;
            break :blk b;
        },
    };
    m.* = .{ .tymed = TYMED_HGLOBAL, .data = @intFromPtr(block), .pUnkForRelease = null };
    return S_OK;
}

fn dataGetHere(_: *anyopaque, _: *const FORMATETC, _: *o.STGMEDIUM) callconv(cc) HRESULT {
    return E_NOTIMPL;
}

fn dataQueryGet(p: *anyopaque, f: *const FORMATETC) callconv(cc) HRESULT {
    return if (Data.of(p).has(f)) S_OK else DV_E_FORMATETC;
}

fn dataCanonical(_: *anyopaque, _: *const FORMATETC, out: *FORMATETC) callconv(cc) HRESULT {
    out.ptd = null;
    return E_NOTIMPL;
}

fn dataSet(_: *anyopaque, _: *const FORMATETC, _: *o.STGMEDIUM, _: i32) callconv(cc) HRESULT {
    return E_NOTIMPL;
}

fn dataAdvise(_: *anyopaque, _: *const FORMATETC, _: u32, _: ?*anyopaque, _: *u32) callconv(cc) HRESULT {
    return OLE_E_ADVISENOTSUPPORTED;
}

fn dataUnadvise(_: *anyopaque, _: u32) callconv(cc) HRESULT {
    return OLE_E_ADVISENOTSUPPORTED;
}

fn dataEnumAdvise(_: *anyopaque, out: *?*anyopaque) callconv(cc) HRESULT {
    out.* = null;
    return OLE_E_ADVISENOTSUPPORTED;
}

// IEnumFORMATETC over a data object's formats (DATADIR_GET only)

const EnumVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*anyopaque) callconv(cc) u32,
    Release: *const fn (*anyopaque) callconv(cc) u32,
    Next: *const fn (*anyopaque, u32, [*]FORMATETC, ?*u32) callconv(cc) HRESULT,
    Skip: *const fn (*anyopaque, u32) callconv(cc) HRESULT,
    Reset: *const fn (*anyopaque) callconv(cc) HRESULT,
    Clone: *const fn (*anyopaque, *?*anyopaque) callconv(cc) HRESULT,
};

const Enum = struct {
    vtbl: *const EnumVtbl = &enum_vtbl,
    refs: u32 = 1,
    data: *Data, // held
    at: u32 = 0,

    fn of(p: *anyopaque) *Enum {
        return @ptrCast(@alignCast(p));
    }
};

const enum_vtbl: EnumVtbl = .{
    .QueryInterface = enumQuery,
    .AddRef = enumAddRef,
    .Release = enumRelease,
    .Next = enumNext,
    .Skip = enumSkip,
    .Reset = enumReset,
    .Clone = enumClone,
};

fn newEnum(d: *Data, at: u32) ?*Enum {
    const e = zdos.allocator.create(Enum) catch return null;
    e.* = .{ .data = d, .at = at };
    _ = dataAddRef(d);
    return e;
}

fn dataEnum(p: *anyopaque, dir: u32, out: *?*anyopaque) callconv(cc) HRESULT {
    out.* = null;
    if (dir != 1) return E_NOTIMPL; // DATADIR_GET only
    out.* = newEnum(Data.of(p), 0) orelse return E_OUTOFMEMORY;
    return S_OK;
}

fn enumQuery(p: *anyopaque, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
    if (std.meta.eql(id.*, IID_IUnknown) or std.meta.eql(id.*, IID_IEnumFORMATETC)) {
        _ = enumAddRef(p);
        out.* = p;
        return S_OK;
    }
    out.* = null;
    return E_NOINTERFACE;
}

fn enumAddRef(p: *anyopaque) callconv(cc) u32 {
    const e = Enum.of(p);
    e.refs += 1;
    return e.refs;
}

fn enumRelease(p: *anyopaque) callconv(cc) u32 {
    const e = Enum.of(p);
    e.refs -= 1;
    if (e.refs > 0) return e.refs;
    _ = dataRelease(e.data);
    zdos.allocator.destroy(e);
    return 0;
}

fn enumNext(p: *anyopaque, n: u32, out: [*]FORMATETC, got: ?*u32) callconv(cc) HRESULT {
    const e = Enum.of(p);
    const fs = e.data.formats();
    var k: u32 = 0;
    while (k < n and e.at < fs.len) : (k += 1) {
        out[k] = .{ .cfFormat = fs[e.at], .ptd = null, .dwAspect = 1, .lindex = -1, .tymed = TYMED_HGLOBAL };
        e.at += 1;
    }
    if (got) |g| g.* = k;
    return if (k == n) S_OK else S_FALSE;
}

fn enumSkip(p: *anyopaque, n: u32) callconv(cc) HRESULT {
    const e = Enum.of(p);
    const len: u32 = @intCast(e.data.formats().len);
    e.at = @min(len, e.at + n);
    return if (e.at < len) S_OK else S_FALSE;
}

fn enumReset(p: *anyopaque) callconv(cc) HRESULT {
    Enum.of(p).at = 0;
    return S_OK;
}

fn enumClone(p: *anyopaque, out: *?*anyopaque) callconv(cc) HRESULT {
    const e = Enum.of(p);
    out.* = newEnum(e.data, e.at) orelse return E_OUTOFMEMORY;
    return S_OK;
}

// THE TARGET'S SIDE: USER.ZDL's drops on a registered window; the
// data object made on enter, released on leave and drop

var incoming: ?*Data = null;
var source_data: ?*anyopaque = null; // DoDragDrop's, while it runs

fn letGo() void {
    if (incoming) |d| _ = dataRelease(d);
    incoming = null;
}

pub fn zdos_ole_drop(what: u32, iface: usize, data: ?[*]const u8, len: usize, format: u32, keys: u32, x: i32, y: i32, effect: *u32) callconv(cc) HRESULT {
    const t: *anyopaque = @ptrFromInt(if (iface != 0) iface else return E_INVALIDARG);
    const v = vtblOf(DropTargetVtbl, t);
    const pt: POINTL = .{ .x = x, .y = y };
    switch (what) {
        0 => {
            letGo();
            if (source_data == null) incoming = newData(format, if (data) |p| p[0..len] else &.{});
            const obj: ?*anyopaque = source_data orelse @ptrCast(incoming);
            const r = v.DragEnter(t, obj, keys, pt, effect);
            if (r < 0) effect.* = 0;
            return r;
        },
        1 => {
            const r = v.DragOver(t, keys, pt, effect);
            if (r < 0) effect.* = 0;
            return r;
        },
        2 => {
            defer letGo();
            return v.DragLeave(t);
        },
        else => {
            defer letGo();
            const obj: ?*anyopaque = source_data orelse @ptrCast(incoming);
            return v.Drop(t, obj, keys, pt, effect);
        },
    }
}

// THE SOURCE'S SIDE

// What ZWIN carries of a data object: its CF_HDROP's paths, else
// its text (UTF-8, into out)
fn sourceData(obj: *anyopaque, out: *std.ArrayListUnmanaged(u8)) u32 {
    const v = vtblOf(DataVtbl, obj);
    var m: o.STGMEDIUM = .{ .tymed = 0, .data = 0, .pUnkForRelease = null };
    const a = zdos.allocator;
    for ([_]u16{ CF_HDROP, CF_UNICODETEXT, CF_TEXT }) |cf| {
        const f: FORMATETC = .{ .cfFormat = cf, .ptd = null, .dwAspect = 1, .lindex = -1, .tymed = TYMED_HGLOBAL };
        if (v.GetData(obj, &f, &m) != S_OK) continue;
        defer ReleaseStgMedium(&m);
        if (m.tymed != TYMED_HGLOBAL or m.data == 0) continue;
        const base: [*]const u8 = @ptrFromInt(m.data);
        var ub: [4 * 1024]u8 = undefined;
        switch (cf) {
            CF_HDROP => {
                const off = std.mem.readInt(u32, base[0..4], .little);
                const wide = std.mem.readInt(u32, base[16..20], .little) != 0;
                var at: usize = off;
                var n: usize = 0;
                while (true) {
                    var len: usize = 0;
                    if (wide) {
                        const units: [*]align(1) const u16 = @ptrCast(base + at);
                        while (units[len] != 0) len += 1;
                        if (len == 0) break;
                        var wb: [1000]u16 = undefined;
                        const k = @min(len, wb.len);
                        for (0..k) |j| wb[j] = units[j];
                        if (n > 0) out.append(a, '\n') catch return 0;
                        out.appendSlice(a, zdos.win32.fromWide(&wb, @intCast(k), &ub)) catch return 0;
                        at += 2 * (len + 1);
                    } else {
                        while (base[at + len] != 0) len += 1;
                        if (len == 0) break;
                        if (n > 0) out.append(a, '\n') catch return 0;
                        out.appendSlice(a, base[at..][0..len]) catch return 0;
                        at += len + 1;
                    }
                    n += 1;
                }
                return drop_files;
            },
            CF_UNICODETEXT => {
                const units: [*]align(1) const u16 = @ptrCast(base);
                var len: usize = 0;
                while (units[len] != 0) len += 1;
                // in pieces, the buffer's size:
                var i: usize = 0;
                while (i < len) {
                    var k = @min(len - i, 1000);
                    // not between a surrogate pair:
                    if (i + k < len and units[i + k - 1] >= 0xD800 and units[i + k - 1] < 0xDC00) k -= 1;
                    var wb: [1000]u16 = undefined;
                    for (0..k) |j| wb[j] = units[i + j];
                    out.appendSlice(a, zdos.win32.fromWide(&wb, @intCast(k), &ub)) catch return 0;
                    i += k;
                }
                return drop_text;
            },
            else => {
                out.appendSlice(a, std.mem.span(@as([*:0]const u8, @ptrCast(base)))) catch return 0;
                return drop_text;
            },
        }
    }
    return 0;
}

fn dragStep(ctx: ?*anyopaque, what: u32, value: u32) callconv(cc) i32 {
    const src = ctx orelse return 0;
    const v = vtblOf(DropSourceVtbl, src);
    if (what == 1) {
        _ = v.GiveFeedback(src, value);
        return 0;
    }
    return @intFromBool(v.QueryContinueDrag(src, 0, value) == DRAGDROP_S_CANCEL);
}

pub fn DoDragDrop(obj: ?*anyopaque, src: ?*anyopaque, allowed: u32, effect: *u32) callconv(cc) HRESULT {
    effect.* = 0; // DROPEFFECT_NONE
    const data = obj orelse return E_INVALIDARG;
    const s = src orelse return E_INVALIDARG;
    const u = U() orelse return DRAGDROP_S_CANCEL;
    if (source_data != null) return DRAGDROP_S_CANCEL;
    var bytes: std.ArrayListUnmanaged(u8) = .empty;
    defer bytes.deinit(zdos.allocator);
    const format = sourceData(data, &bytes);
    _ = vcall(data, 1);
    source_data = data;
    const got = u.zdos_user_drag(bytes.items.ptr, bytes.items.len, allowed & 7, format, s, dragStep);
    source_data = null;
    _ = vcall(data, 2);
    if (got == 0xFFFFFFFF or got == 0) return DRAGDROP_S_CANCEL;
    effect.* = got;
    return DRAGDROP_S_DROP;
}

// COM's own calls on an object: IUnknown's AddRef (1) and Release (2)
fn vcall(p: *anyopaque, slot: usize) u32 {
    const vtbl: [*]const usize = @as(*const [*]const usize, @ptrCast(@alignCast(p))).*;
    const f: *const fn (*anyopaque) callconv(cc) u32 = @ptrFromInt(vtbl[slot]);
    return f(p);
}

const TYMED_HGLOBAL: u32 = 1;

pub fn ReleaseStgMedium(m: *o.STGMEDIUM) callconv(cc) void {
    if (m.pUnkForRelease) |u| {
        _ = vcall(u, 2);
    } else if (m.tymed == TYMED_HGLOBAL and m.data != 0) {
        // KERNEL's GlobalAlloc block: the same layout:
        free(@ptrFromInt(m.data));
    } else if ((m.tymed == 4 or m.tymed == 8) and m.data != 0) {
        _ = vcall(@ptrFromInt(m.data), 2); // TYMED_ISTREAM, TYMED_ISTORAGE
    }
    m.* = .{ .tymed = 0, .data = 0, .pUnkForRelease = null };
}

// BSTRs and VARIANTs for the PropVariant calls, as OLEAUT.ZDL's
// (the same layout, the program's same heap). A BSTR: its length in
// bytes in the 4 before it, a 0 after, in a block with 16 bytes
// before the text (KERNEL's header)

fn bstrBlock(bytes: u32) BSTR {
    const raw = M().alloc(header + bytes + 2) orelse return null;
    @as(*align(1) u32, @ptrCast(raw + header - 4)).* = bytes;
    const p: [*]u16 = @ptrCast(@alignCast(raw + header));
    p[bytes / 2] = 0;
    @as([*]u8, @ptrCast(p))[bytes] = 0;
    return p;
}

fn bstrFree(b: BSTR) void {
    const p: [*]u8 = @ptrCast(b orelse return);
    M().free(@alignCast(p - header));
}

fn bstrBytes(b: BSTR) u32 {
    const p: [*]const u8 = @ptrCast(b orelse return 0);
    return @as(*align(1) const u32, @ptrCast(p - 4)).*;
}

// A BSTR of the units (COM's error info)
pub fn bstrOf(s: []const u16) BSTR {
    return SysAllocStringLen(s.ptr, @intCast(s.len));
}

fn SysAllocString(s: ?[*:0]const u16) callconv(cc) BSTR {
    const p = s orelse return null;
    return SysAllocStringLen(p, @intCast(zdos.win32.wideLen(p)));
}

fn SysAllocStringLen(s: ?[*]const u16, n: u32) callconv(cc) BSTR {
    const b = bstrBlock(n * 2) orelse return null;
    if (s) |src| @memcpy(b[0..n], src[0..n]) else @memset(b[0..n], 0);
    return b;
}

fn SysAllocStringByteLen(s: ?[*]const u8, n: u32) callconv(cc) BSTR {
    const b = bstrBlock(n) orelse return null;
    const bytes: [*]u8 = @ptrCast(b);
    if (s) |src| @memcpy(bytes[0..n], src[0..n]) else @memset(bytes[0..n], 0);
    return b;
}

fn SysReAllocString(b: *BSTR, s: ?[*:0]const u16) callconv(cc) i32 {
    const n = SysAllocString(s) orelse return 0;
    bstrFree(b.*);
    b.* = n;
    return 1;
}

fn SysReAllocStringLen(b: *BSTR, s: ?[*]const u16, len: u32) callconv(cc) i32 {
    const n = SysAllocStringLen(s, len) orelse return 0;
    bstrFree(b.*);
    b.* = n;
    return 1;
}

fn SysFreeString(b: BSTR) callconv(cc) void {
    bstrFree(b);
}

fn SysStringLen(b: BSTR) callconv(cc) u32 {
    return bstrBytes(b) / 2;
}

fn SysStringByteLen(b: BSTR) callconv(cc) u32 {
    return bstrBytes(b);
}

// VARIANTS: what they hold released or copied by its type

fn VariantInit(v: *VARIANT) callconv(cc) void {
    v.vt = o.VT_EMPTY;
    v.wReserved1 = 0;
    v.wReserved2 = 0;
    v.wReserved3 = 0;
}

fn clearValue(v: *VARIANT, prop: bool) HRESULT {
    const vt = v.vt;
    if (vt & o.VT_BYREF == 0) switch (vt) {
        o.VT_BSTR => bstrFree(@ptrFromInt(v.value.ptr)),
        o.VT_UNKNOWN, o.VT_DISPATCH => if (v.value.ptr != 0) {
            _ = vcall(@ptrFromInt(v.value.ptr), 2);
        },
        o.VT_LPSTR, o.VT_LPWSTR, o.VT_CLSID => if (prop) free(@ptrFromInt(v.value.ptr)),
        o.VT_BLOB => if (prop) free(@ptrFromInt(v.value.two[1])),
        else => if (vt & (o.VT_ARRAY | o.VT_VECTOR) != 0) return DISP_E_BADVARTYPE,
    };
    VariantInit(v);
    return S_OK;
}

fn VariantClear(v: *VARIANT) callconv(cc) HRESULT {
    return clearValue(v, false);
}

pub fn PropVariantClear(v: *o.PROPVARIANT) callconv(cc) HRESULT {
    return clearValue(v, true);
}

fn copyValue(dst: *VARIANT, src: *const VARIANT, prop: bool) HRESULT {
    if (dst == src) return S_OK;
    const r = clearValue(dst, prop);
    if (r != S_OK) return r;
    dst.* = src.*;
    if (src.vt & o.VT_BYREF != 0) return S_OK;
    switch (src.vt) {
        o.VT_BSTR => if (src.value.ptr != 0) {
            const b: BSTR = @ptrFromInt(src.value.ptr);
            const n = SysAllocStringByteLen(@ptrCast(b), bstrBytes(b)) orelse {
                VariantInit(dst);
                return E_OUTOFMEMORY;
            };
            dst.value.ptr = @intFromPtr(n);
        },
        o.VT_UNKNOWN, o.VT_DISPATCH => if (src.value.ptr != 0) {
            _ = vcall(@ptrFromInt(src.value.ptr), 1);
        },
        o.VT_LPWSTR => if (prop and src.value.ptr != 0) {
            const s: [*:0]const u16 = @ptrFromInt(src.value.ptr);
            const n = zdos.win32.wideLen(s) + 1;
            const p: [*]u16 = @ptrCast(@alignCast(alloc(n * 2) orelse return E_OUTOFMEMORY));
            @memcpy(p[0..n], s[0..n]);
            dst.value.ptr = @intFromPtr(p);
        },
        o.VT_LPSTR => if (prop and src.value.ptr != 0) {
            const s: [*:0]const u8 = @ptrFromInt(src.value.ptr);
            const n = std.mem.len(s) + 1;
            const p = alloc(n) orelse return E_OUTOFMEMORY;
            @memcpy(p[0..n], s[0..n]);
            dst.value.ptr = @intFromPtr(p);
        },
        else => {},
    }
    return S_OK;
}

fn VariantCopy(dst: *VARIANT, src: *const VARIANT) callconv(cc) HRESULT {
    return copyValue(dst, src, false);
}

pub fn PropVariantCopy(dst: *o.PROPVARIANT, src: *const o.PROPVARIANT) callconv(cc) HRESULT {
    VariantInit(dst); // PropVariantCopy's target isn't cleared first
    return copyValue(dst, src, true);
}

// THE TASK ALLOCATOR: one IMalloc, static, over CoTaskMem*

const Malloc = extern struct { vtbl: *const MallocVtbl };

const MallocVtbl = extern struct {
    QueryInterface: *const fn (*Malloc, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*Malloc) callconv(cc) u32,
    Release: *const fn (*Malloc) callconv(cc) u32,
    Alloc: *const fn (*Malloc, usize) callconv(cc) ?*anyopaque,
    Realloc: *const fn (*Malloc, ?*anyopaque, usize) callconv(cc) ?*anyopaque,
    Free: *const fn (*Malloc, ?*anyopaque) callconv(cc) void,
    GetSize: *const fn (*Malloc, ?*anyopaque) callconv(cc) usize,
    DidAlloc: *const fn (*Malloc, ?*anyopaque) callconv(cc) i32,
    HeapMinimize: *const fn (*Malloc) callconv(cc) void,
};

const malloc_impl = struct {
    // IUnknown {00000000-...} and IMalloc {00000002-...}, both
    // with OLE's own -0000-0000-C000-000000000046:
    fn queryInterface(m: *Malloc, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
        const tail = [8]u8{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 };
        if ((id.Data1 == 0 or id.Data1 == 2) and id.Data2 == 0 and id.Data3 == 0 and std.mem.eql(u8, &id.Data4, &tail)) {
            out.* = m;
            return S_OK;
        }
        out.* = null;
        return @bitCast(@as(u32, 0x80004002)); // E_NOINTERFACE
    }
    fn addRef(_: *Malloc) callconv(cc) u32 {
        return 1;
    }
    fn release(_: *Malloc) callconv(cc) u32 {
        return 1;
    }
    fn allocate(_: *Malloc, size: usize) callconv(cc) ?*anyopaque {
        return CoTaskMemAlloc(size);
    }
    fn reallocate(_: *Malloc, p: ?*anyopaque, size: usize) callconv(cc) ?*anyopaque {
        return CoTaskMemRealloc(p, size);
    }
    fn release_block(_: *Malloc, p: ?*anyopaque) callconv(cc) void {
        CoTaskMemFree(p);
    }
    // the size asked for; -1 for null
    fn getSize(_: *Malloc, p: ?*anyopaque) callconv(cc) usize {
        const q: [*]u8 = @ptrCast(p orelse return std.math.maxInt(usize));
        return @as(*usize, @ptrCast(@alignCast(q - header))).*;
    }
    // -1: can't tell
    fn didAlloc(_: *Malloc, _: ?*anyopaque) callconv(cc) i32 {
        return -1;
    }
    fn heapMinimize(_: *Malloc) callconv(cc) void {}
};

const malloc_vtbl = MallocVtbl{
    .QueryInterface = &malloc_impl.queryInterface,
    .AddRef = &malloc_impl.addRef,
    .Release = &malloc_impl.release,
    .Alloc = &malloc_impl.allocate,
    .Realloc = &malloc_impl.reallocate,
    .Free = &malloc_impl.release_block,
    .GetSize = &malloc_impl.getSize,
    .DidAlloc = &malloc_impl.didAlloc,
    .HeapMinimize = &malloc_impl.heapMinimize,
};
var task_malloc = Malloc{ .vtbl = &malloc_vtbl };

// dwMemContext: MEMCTX_TASK (1) only
pub fn CoGetMalloc(ctx: u32, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const to = out orelse return E_INVALIDARG;
    if (ctx != 1) {
        to.* = null;
        return E_INVALIDARG;
    }
    to.* = &task_malloc;
    return S_OK;
}

// MALLOC SPIES: one may be registered (AddRef'd, as Windows does);
// it is never called, the task allocator isn't watched

var spy: ?*anyopaque = null;
const CO_E_OBJNOTREG: HRESULT = @bitCast(@as(u32, 0x800401FB));
const CO_E_OBJISREG: HRESULT = @bitCast(@as(u32, 0x800401FC));

pub fn CoRegisterMallocSpy(p: ?*anyopaque) callconv(cc) HRESULT {
    const x = p orelse return E_INVALIDARG;
    if (spy != null) return CO_E_OBJISREG;
    _ = vcall(x, 1); // AddRef
    spy = x;
    return S_OK;
}

pub fn CoRevokeMallocSpy() callconv(cc) HRESULT {
    const x = spy orelse return CO_E_OBJNOTREG;
    _ = vcall(x, 2); // Release
    spy = null;
    return S_OK;
}

// THE FREE-THREADED MARSHALER: with one apartment nothing is
// marshaled, so it is an aggregatable object, only an IUnknown,
// and objects that make one (ATL's) still get made

const Ftm = extern struct { vtbl: *const FtmVtbl, refs: u32, outer: ?*anyopaque };
const FtmVtbl = extern struct {
    QueryInterface: *const fn (*Ftm, *const GUID, *?*anyopaque) callconv(cc) HRESULT,
    AddRef: *const fn (*Ftm) callconv(cc) u32,
    Release: *const fn (*Ftm) callconv(cc) u32,
};

const ftm_impl = struct {
    fn query(f: *Ftm, id: *const GUID, out: *?*anyopaque) callconv(cc) HRESULT {
        if (!std.meta.eql(id.*, IID_IUnknown)) {
            out.* = null;
            return E_NOINTERFACE;
        }
        f.refs += 1;
        out.* = f;
        return S_OK;
    }
    fn addRef(f: *Ftm) callconv(cc) u32 {
        f.refs += 1;
        return f.refs;
    }
    fn release(f: *Ftm) callconv(cc) u32 {
        f.refs -= 1;
        const n = f.refs;
        if (n == 0) free(f);
        return n;
    }
};

const ftm_vtbl = FtmVtbl{ .QueryInterface = &ftm_impl.query, .AddRef = &ftm_impl.addRef, .Release = &ftm_impl.release };

pub fn CoCreateFreeThreadedMarshaler(outer: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const to = out orelse return E_INVALIDARG;
    const f: *Ftm = @ptrCast(@alignCast(alloc(@sizeOf(Ftm)) orelse return E_OUTOFMEMORY));
    f.* = .{ .vtbl = &ftm_vtbl, .refs = 1, .outer = outer };
    to.* = f;
    return S_OK;
}

// One process, one apartment, no remote callers: the security set
// for them has nothing to apply to
pub fn CoInitializeSecurity(_: ?*anyopaque, _: i32, _: ?*anyopaque, _: ?*anyopaque, _: u32, _: u32, _: ?*anyopaque, _: u32, _: ?*anyopaque) callconv(cc) HRESULT {
    return 0;
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
