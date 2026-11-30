// DINPUT.ZDL's export table, in libs/dinput/exports.def's order
// (the library checks it)
const w = @import("win32.zig");
const ole = @import("ole_api.zig");
const cc = w.cc;
const HR = ole.HRESULT;
const GUID = ole.GUID;
const P = ?*anyopaque;

pub const Api = extern struct {
    slots: usize,

    // DINPUT8
    DirectInput8Create: *const fn (w.HANDLE, u32, ?*const GUID, ?*P, P) callconv(cc) HR,
    DllCanUnloadNow: *const fn () callconv(cc) HR,
    DllGetClassObject: *const fn (?*const GUID, ?*const GUID, ?*P) callconv(cc) HR,
    DllRegisterServer: *const fn () callconv(cc) HR,
    DllUnregisterServer: *const fn () callconv(cc) HR,
    // c_dfDIJoystick, for programs without dinput8.lib's
    GetdfDIJoystick: *const fn () callconv(cc) ?*const anyopaque,

    // DINPUT
    DirectInputCreateA: *const fn (w.HANDLE, u32, ?*P, P) callconv(cc) HR,
    DirectInputCreateEx: *const fn (w.HANDLE, u32, ?*const GUID, ?*P, P) callconv(cc) HR,
    DirectInputCreateW: *const fn (w.HANDLE, u32, ?*P, P) callconv(cc) HR,
};
