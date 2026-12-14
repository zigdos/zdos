// XINPUT.ZDL: XInput 1.1-1.4 and 9.1.0 (Xbox controllers): ZDOS has
// no drivers for game controllers, so the four users' controllers
// are never connected, as Windows' with none plugged in.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
const Api = zdos.xinput_api.Api;
const GUID = zdos.ole_api.GUID;

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("xinput/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

const cc = w.cc;
const D = w.DWORD;
const P = ?*anyopaque;

pub const zdos_library: Api = blk: {
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| @field(t, f.name) = &@field(@This(), f.name);
    break :blk t;
};

const ERROR_SUCCESS = 0;
const ERROR_BAD_ARGUMENTS = 160;
const ERROR_DEVICE_NOT_CONNECTED = 1167;
const XUSER_MAX_COUNT = 4;
const XUSER_INDEX_ANY = 0xFF;
const XINPUT_FLAG_GAMEPAD = 1;
const BATTERY_DEVTYPE_HEADSET = 1;

// A user's controller: none (0-3), else a wrong number
fn user(i: D) D {
    return if (i < XUSER_MAX_COUNT) ERROR_DEVICE_NOT_CONNECTED else ERROR_BAD_ARGUMENTS;
}

// XINPUT_STATE (packet number, XINPUT_GAMEPAD): zeros
pub fn XInputGetState(i: D, state: P) callconv(cc) D {
    if (state == null) return ERROR_BAD_ARGUMENTS;
    @memset(@as([*]u8, @ptrCast(state.?))[0..16], 0);
    return user(i);
}

pub fn XInputGetStateEx(i: D, state: P) callconv(cc) D {
    return XInputGetState(i, state);
}

pub fn XInputSetState(i: D, vibration: P) callconv(cc) D {
    if (vibration == null) return ERROR_BAD_ARGUMENTS;
    return user(i);
}

pub fn XInputGetCapabilities(i: D, flags: D, caps: P) callconv(cc) D {
    if (caps == null or flags & ~@as(D, XINPUT_FLAG_GAMEPAD) != 0) return ERROR_BAD_ARGUMENTS;
    // XINPUT_CAPABILITIES: zeros:
    @memset(@as([*]u8, @ptrCast(caps.?))[0..20], 0);
    return user(i);
}

// XINPUT_CAPABILITIES_EX: the capabilities, vendor, product,
// revision, serial
pub fn XInputGetCapabilitiesEx(_: D, i: D, flags: D, caps: P) callconv(cc) D {
    if (caps == null or flags & ~@as(D, XINPUT_FLAG_GAMEPAD) != 0) return ERROR_BAD_ARGUMENTS;
    @memset(@as([*]u8, @ptrCast(caps.?))[0..32], 0);
    return user(i);
}

// Reports off or on again: none to report
pub fn XInputEnable(_: w.BOOL) callconv(cc) void {}

// XINPUT_BATTERY_INFORMATION: BATTERY_TYPE_DISCONNECTED, empty
pub fn XInputGetBatteryInformation(i: D, kind: u8, info: P) callconv(cc) D {
    const o: [*]u8 = @ptrCast(info orelse return ERROR_BAD_ARGUMENTS);
    if (kind > BATTERY_DEVTYPE_HEADSET) return ERROR_BAD_ARGUMENTS;
    o[0] = 0;
    o[1] = 0;
    return user(i);
}

// XUSER_INDEX_ANY: any user's
pub fn XInputGetKeystroke(i: D, _: D, key: P) callconv(cc) D {
    if (key == null) return ERROR_BAD_ARGUMENTS;
    if (i == XUSER_INDEX_ANY) return ERROR_DEVICE_NOT_CONNECTED;
    return user(i);
}

pub fn XInputGetAudioDeviceIds(i: D, _: ?[*]u16, render_n: ?*u32, _: ?[*]u16, capture_n: ?*u32) callconv(cc) D {
    if (render_n) |n| n.* = 0;
    if (capture_n) |n| n.* = 0;
    return user(i);
}

pub fn XInputGetDSoundAudioDeviceGuids(i: D, render: ?*GUID, capture: ?*GUID) callconv(cc) D {
    const none = std.mem.zeroes(GUID);
    if (render) |g| g.* = none;
    if (capture) |g| g.* = none;
    return user(i);
}

pub fn XInputWaitForGuideButton(i: D, _: D, _: P) callconv(cc) D {
    return user(i);
}

pub fn XInputCancelGuideButtonWait(i: D) callconv(cc) D {
    return user(i);
}

pub fn XInputPowerOffController(i: D) callconv(cc) D {
    return user(i);
}

pub fn XInputGetBaseBusInformation(i: D, info: P) callconv(cc) D {
    if (info == null) return ERROR_BAD_ARGUMENTS;
    return user(i);
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
