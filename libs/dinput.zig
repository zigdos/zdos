// DINPUT.ZDL: DirectInput 1-8 (dinput's, dinput8's): the system
// keyboard and mouse from the program's own input as USER.ZDL
// takes it (keys by scan code, the mouse's own movement past the
// screen's edges), their state and buffered data in any data format.
// Gamepads, polled. No force feedback, no action maps.
// One copy per program.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
const Api = zdos.dinput_api.Api;
pub const input = @import("dinput/input.zig");
pub const device = @import("dinput/device.zig");
pub const objects = @import("dinput/objects.zig");

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("dinput/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 9, 0, 0 };

pub const cc = w.cc;
pub const a = zdos.allocator;
pub const GUID = zdos.ole_api.GUID;
pub const HR = i32;
pub const P = ?*anyopaque;
pub const BOOL = w.BOOL;
pub const HANDLE = w.HANDLE;
pub const HWND = w.HWND;

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(20000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| {
        const M = for (.{ @This(), input }) |m| {
            if (@hasDecl(m, f.name)) break m;
        } else @compileError("no " ++ f.name);
        @field(t, f.name) = &@field(M, f.name);
    }
    break :blk t;
};

// RESULTS: dinput.h's

pub fn hr(x: u32) HR {
    return @bitCast(x);
}

pub const DI_OK: HR = 0;
pub const DI_NOEFFECT: HR = 1; // DI_PROPNOEFFECT, DI_BUFFEROVERFLOW too
pub const S_FALSE = w.S_FALSE;
pub const DIERR_OLDDIRECTINPUTVERSION = hr(0x8007047E);
pub const DIERR_BETADIRECTINPUTVERSION = hr(0x80070481);
pub const DIERR_DEVICENOTREG = hr(0x80040154);
pub const DIERR_NOTFOUND = hr(0x80070002);
pub const DIERR_INVALIDPARAM = hr(0x80070057);
pub const DIERR_NOINTERFACE = hr(0x80004002);
pub const DIERR_UNSUPPORTED = hr(0x80004001);
pub const DIERR_NOTINITIALIZED = hr(0x80070015);
pub const DIERR_OUTOFMEMORY = hr(0x8007000E);
pub const DIERR_OTHERAPPHASPRIO = hr(0x80070005);
pub const DIERR_READONLY = hr(0x80070005);
pub const DIERR_INPUTLOST = hr(0x8007001E);
pub const DIERR_ACQUIRED = hr(0x800700AA);
pub const DIERR_NOTACQUIRED = hr(0x8007000C);
pub const DIERR_NOTBUFFERED = hr(0x80040207);
pub const DIERR_UNPLUGGED = hr(0x80040209);
pub const DI_POLLEDDEVICE = hr(2);
pub const DIERR_NOAGGREGATION = hr(0x80040110);
pub const E_POINTER = w.E_POINTER;
pub const E_HANDLE = hr(0x80070006);
pub const CLASS_E_CLASSNOTAVAILABLE = w.CLASS_E_CLASSNOTAVAILABLE;

// GUIDS: dinput.h's

fn g(d1: u32, d2: u16, d3: u16, d4: [8]u8) GUID {
    return .{ .Data1 = d1, .Data2 = d2, .Data3 = d3, .Data4 = d4 };
}

const bfc7 = [8]u8{ 0xBF, 0xC7, 0x44, 0x45, 0x53, 0x54, 0x00, 0x00 };
const di7 = [8]u8{ 0x8E, 0x9D, 0x00, 0xC0, 0x4F, 0x68, 0x44, 0xAE };

pub const CLSID_DirectInput = g(0x25E609E0, 0xB259, 0x11CF, bfc7);
pub const CLSID_DirectInputDevice = g(0x25E609E1, 0xB259, 0x11CF, bfc7);
pub const CLSID_DirectInput8 = g(0x25E609E4, 0xB259, 0x11CF, bfc7);
pub const CLSID_DirectInputDevice8 = g(0x25E609E5, 0xB259, 0x11CF, bfc7);
pub const IID_IUnknown = g(0, 0, 0, .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 });
pub const IID_IClassFactory = g(1, 0, 0, .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 });
pub const IID_IDirectInputA = g(0x89521360, 0xAA8A, 0x11CF, bfc7);
pub const IID_IDirectInputW = g(0x89521361, 0xAA8A, 0x11CF, bfc7);
pub const IID_IDirectInput2A = g(0x5944E662, 0xAA8A, 0x11CF, bfc7);
pub const IID_IDirectInput2W = g(0x5944E663, 0xAA8A, 0x11CF, bfc7);
pub const IID_IDirectInput7A = g(0x9A4CB684, 0x236D, 0x11D3, di7);
pub const IID_IDirectInput7W = g(0x9A4CB685, 0x236D, 0x11D3, di7);
pub const IID_IDirectInput8A = g(0xBF798030, 0x483A, 0x4DA2, .{ 0xAA, 0x99, 0x5D, 0x64, 0xED, 0x36, 0x97, 0x00 });
pub const IID_IDirectInput8W = g(0xBF798031, 0x483A, 0x4DA2, .{ 0xAA, 0x99, 0x5D, 0x64, 0xED, 0x36, 0x97, 0x00 });
pub const IID_IDirectInputDeviceA = g(0x5944E680, 0xC92E, 0x11CF, bfc7);
pub const IID_IDirectInputDeviceW = g(0x5944E681, 0xC92E, 0x11CF, bfc7);
pub const IID_IDirectInputDevice2A = g(0x5944E682, 0xC92E, 0x11CF, bfc7);
pub const IID_IDirectInputDevice2W = g(0x5944E683, 0xC92E, 0x11CF, bfc7);
pub const IID_IDirectInputDevice7A = g(0x57D7C6BC, 0x2356, 0x11D3, di7);
pub const IID_IDirectInputDevice7W = g(0x57D7C6BD, 0x2356, 0x11D3, di7);
pub const IID_IDirectInputDevice8A = g(0x54D41080, 0xDC15, 0x4833, .{ 0xA4, 0x1B, 0x74, 0x8F, 0x73, 0xA3, 0x81, 0x79 });
pub const IID_IDirectInputDevice8W = g(0x54D41081, 0xDC15, 0x4833, .{ 0xA4, 0x1B, 0x74, 0x8F, 0x73, 0xA3, 0x81, 0x79 });
pub const GUID_SysMouse = g(0x6F1D2B60, 0xD5A0, 0x11CF, bfc7);
pub const GUID_SysKeyboard = g(0x6F1D2B61, 0xD5A0, 0x11CF, bfc7);
pub const GUID_Joystick = g(0x6F1D2B70, 0xD5A0, 0x11CF, bfc7);
pub const GUID_SysMouseEm = g(0x6F1D2B80, 0xD5A0, 0x11CF, bfc7);
pub const GUID_SysMouseEm2 = g(0x6F1D2B81, 0xD5A0, 0x11CF, bfc7);
pub const GUID_SysKeyboardEm = g(0x6F1D2B82, 0xD5A0, 0x11CF, bfc7);
pub const GUID_SysKeyboardEm2 = g(0x6F1D2B83, 0xD5A0, 0x11CF, bfc7);
pub const GUID_XAxis = g(0xA36D02E0, 0xC9F3, 0x11CF, bfc7);
pub const GUID_YAxis = g(0xA36D02E1, 0xC9F3, 0x11CF, bfc7);
pub const GUID_ZAxis = g(0xA36D02E2, 0xC9F3, 0x11CF, bfc7);
pub const GUID_RxAxis = g(0xA36D02F4, 0xC9F3, 0x11CF, bfc7);
pub const GUID_RyAxis = g(0xA36D02F5, 0xC9F3, 0x11CF, bfc7);
pub const GUID_RzAxis = g(0xA36D02E3, 0xC9F3, 0x11CF, bfc7);
pub const GUID_Slider = g(0xA36D02E4, 0xC9F3, 0x11CF, bfc7);
pub const GUID_Button = g(0xA36D02F0, 0xC9F3, 0x11CF, bfc7);
pub const GUID_Key = g(0x55728220, 0xD33C, 0x11CF, bfc7);
pub const GUID_POV = g(0xA36D02F2, 0xC9F3, 0x11CF, bfc7);
// The device classes (DIPROP_GUIDANDPATH)
pub const GUID_KeyboardClass = g(0x4D36E96B, 0xE325, 0x11CE, .{ 0xBF, 0xC1, 0x08, 0x00, 0x2B, 0xE1, 0x03, 0x18 });
pub const GUID_HidClass = g(0x745A17A0, 0x74D3, 0x11D0, .{ 0xB6, 0xFE, 0x00, 0xA0, 0xC9, 0x0F, 0x57, 0xDA });
pub const GUID_MouseClass = g(0x4D36E96F, 0xE325, 0x11CE, .{ 0xBF, 0xC1, 0x08, 0x00, 0x2B, 0xE1, 0x03, 0x18 });

pub const same = w.sameGuid;

// COM: an interface pointer of an object with an A and a W one
// (the same methods: the pointer tells the strings' kind)
pub const Iface = extern struct { vtbl: *const anyopaque, owner: *anyopaque };

// THE LIBRARIES: USER.ZDL's input and windows, KERNEL.ZDL's events

var user_t: ?*const zdos.user_api.Api = null;
var kernel_t: ?*const zdos.kernel_api.Api = null;

pub fn U() ?*const zdos.user_api.Api {
    if (user_t == null) user_t = zdos.library(zdos.user_api.Api, "USER") catch null;
    return user_t;
}

pub fn K() ?*const zdos.kernel_api.Api {
    if (kernel_t == null) kernel_t = zdos.library(zdos.kernel_api.Api, "KERNEL") catch null;
    return kernel_t;
}

// THE LOCK: USER's message loop feeds the devices, the program's
// threads read them
var lock_word = std.atomic.Value(u32).init(0);

pub fn lock() void {
    while (lock_word.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
}

pub fn unlock() void {
    lock_word.store(0, .release);
}

// THE EXPORTS

// DirectInput8Create's: dinput8's interfaces only
pub fn DirectInput8Create(_: HANDLE, ver: u32, id: ?*const GUID, out: ?*P, outer: P) callconv(cc) HR {
    const o = out orelse return E_POINTER;
    o.* = null;
    if (outer != null) return DIERR_NOAGGREGATION;
    const x = input.new(true) orelse return DIERR_OUTOFMEMORY;
    var r = input.init(x, ver);
    if (r >= 0) r = input.query(x, id, o);
    input.drop(x);
    return r;
}

pub fn DirectInputCreateEx(_: HANDLE, ver: u32, id: ?*const GUID, out: ?*P, outer: P) callconv(cc) HR {
    const o = out orelse return E_POINTER;
    o.* = null;
    if (outer != null) return DIERR_NOAGGREGATION;
    const x = input.new(false) orelse return DIERR_OUTOFMEMORY;
    var r = input.init(x, ver);
    if (r >= 0) r = input.query(x, id, o);
    input.drop(x);
    return r;
}

pub fn DirectInputCreateA(h: HANDLE, ver: u32, out: ?*P, outer: P) callconv(cc) HR {
    return DirectInputCreateEx(h, ver, &IID_IDirectInputA, out, outer);
}

pub fn DirectInputCreateW(h: HANDLE, ver: u32, out: ?*P, outer: P) callconv(cc) HR {
    return DirectInputCreateEx(h, ver, &IID_IDirectInputW, out, outer);
}

pub fn GetdfDIJoystick() callconv(cc) ?*const anyopaque {
    return &objects.c_dfDIJoystick;
}

pub fn DllCanUnloadNow() callconv(cc) HR {
    return S_FALSE;
}

pub fn DllRegisterServer() callconv(cc) HR {
    return DI_OK;
}

pub fn DllUnregisterServer() callconv(cc) HR {
    return DI_OK;
}

// THE CLASSES (COM's CoCreateInstance): objects to Initialize

const FactoryVtbl = extern struct {
    QueryInterface: *const fn (*Factory, ?*const GUID, ?*P) callconv(cc) HR,
    AddRef: *const fn (*Factory) callconv(cc) u32,
    Release: *const fn (*Factory) callconv(cc) u32,
    CreateInstance: *const fn (*Factory, P, ?*const GUID, ?*P) callconv(cc) HR,
    LockServer: *const fn (*Factory, BOOL) callconv(cc) HR,
};
const Factory = extern struct { vtbl: *const FactoryVtbl, kind: u32 };

const factory_vtbl = FactoryVtbl{
    .QueryInterface = fQuery,
    .AddRef = fRef,
    .Release = fRef,
    .CreateInstance = fCreate,
    .LockServer = fLock,
};
var factories = [4]Factory{
    .{ .vtbl = &factory_vtbl, .kind = 0 },
    .{ .vtbl = &factory_vtbl, .kind = 1 },
    .{ .vtbl = &factory_vtbl, .kind = 2 },
    .{ .vtbl = &factory_vtbl, .kind = 3 },
};

fn fQuery(f: *Factory, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return E_POINTER;
    if (same(id, IID_IUnknown) or same(id, IID_IClassFactory)) {
        o.* = f;
        return DI_OK;
    }
    o.* = null;
    return DIERR_NOINTERFACE;
}

// Static: never freed
fn fRef(_: *Factory) callconv(cc) u32 {
    return 1;
}

fn fLock(_: *Factory, _: BOOL) callconv(cc) HR {
    return DI_OK;
}

fn fCreate(f: *Factory, outer: P, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return E_POINTER;
    o.* = null;
    if (outer != null) return DIERR_NOAGGREGATION;
    switch (f.kind) {
        0, 1 => {
            const x = input.new(f.kind == 1) orelse return DIERR_OUTOFMEMORY;
            const r = input.query(x, id, o);
            input.drop(x);
            return r;
        },
        else => {
            const d = device.new(null, f.kind == 3, 0) orelse return DIERR_OUTOFMEMORY;
            const r = device.query(d, id, o);
            device.drop(d);
            return r;
        },
    }
}

pub fn DllGetClassObject(clsid: ?*const GUID, id: ?*const GUID, out: ?*P) callconv(cc) HR {
    const o = out orelse return E_POINTER;
    o.* = null;
    const list = [_]GUID{ CLSID_DirectInput, CLSID_DirectInput8, CLSID_DirectInputDevice, CLSID_DirectInputDevice8 };
    for (list, 0..) |c, i| if (same(clsid, c)) return fQuery(&factories[i], id, o);
    return CLASS_E_CLASSNOTAVAILABLE;
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
