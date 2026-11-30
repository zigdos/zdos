// XINPUT.ZDL's export table, in libs/xinput/exports.def's order
// (the library checks it)
const w = @import("win32.zig");
const ole = @import("ole_api.zig");
const cc = w.cc;
const D = w.DWORD;
const P = ?*anyopaque;

pub const Api = extern struct {
    slots: usize,

    // XINPUT1_4
    XInputGetState: *const fn (D, P) callconv(cc) D,
    XInputSetState: *const fn (D, P) callconv(cc) D,
    XInputGetCapabilities: *const fn (D, D, P) callconv(cc) D,
    XInputEnable: *const fn (w.BOOL) callconv(cc) void,
    XInputGetBatteryInformation: *const fn (D, u8, P) callconv(cc) D,
    XInputGetKeystroke: *const fn (D, D, P) callconv(cc) D,
    XInputGetAudioDeviceIds: *const fn (D, ?[*]u16, ?*u32, ?[*]u16, ?*u32) callconv(cc) D,
    // by number only (100-104, 108): the guide button's state too,
    // its waits, the controller off, its bus, more capabilities
    XInputGetStateEx: *const fn (D, P) callconv(cc) D,
    XInputWaitForGuideButton: *const fn (D, D, P) callconv(cc) D,
    XInputCancelGuideButtonWait: *const fn (D) callconv(cc) D,
    XInputPowerOffController: *const fn (D) callconv(cc) D,
    XInputGetBaseBusInformation: *const fn (D, P) callconv(cc) D,
    XInputGetCapabilitiesEx: *const fn (D, D, D, P) callconv(cc) D,

    // XINPUT1_3
    XInputGetDSoundAudioDeviceGuids: *const fn (D, ?*ole.GUID, ?*ole.GUID) callconv(cc) D,
};
