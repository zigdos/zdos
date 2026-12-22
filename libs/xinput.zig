// XINPUT.ZDL: XInput 1.1-1.4 and 9.1.0: the first four Xbox pads
// plugged in, one per user. No vibration, no headsets.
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

pub const zdos_file_version = [4]u8{ 0, 2, 0, 0 };

const cc = w.cc;
const D = w.DWORD;
const P = ?*anyopaque;
const Pad = abi.Gamepad;

pub const zdos_library: Api = blk: {
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| @field(t, f.name) = &@field(@This(), f.name);
    break :blk t;
};

const ERROR_SUCCESS = 0;
const ERROR_BAD_ARGUMENTS = 160;
const ERROR_EMPTY = 4306;
const ERROR_DEVICE_NOT_CONNECTED = 1167;
const XUSER_MAX_COUNT = 4;
const XUSER_INDEX_ANY = 0xFF;
const XINPUT_FLAG_GAMEPAD = 1;
const BATTERY_DEVTYPE_HEADSET = 1;

// The user-th Xbox pad, current state
fn padOf(user_i: D) ?Pad {
    var left = user_i;
    var i: u32 = 0;
    while (zdos.system.gamepad(i)) |p| : (i += 1) {
        if (!p.xbox) continue;
        if (left == 0) return p;
        left -= 1;
    }
    return null;
}

fn user(i: D) D {
    if (i >= XUSER_MAX_COUNT) return ERROR_BAD_ARGUMENTS;
    return if (padOf(i) != null) ERROR_SUCCESS else ERROR_DEVICE_NOT_CONNECTED;
}

// XINPUT_GAMEPAD
const Gamepad = extern struct {
    buttons: u16 = 0,
    left_trigger: u8 = 0,
    right_trigger: u8 = 0,
    lx: i16 = 0,
    ly: i16 = 0,
    rx: i16 = 0,
    ry: i16 = 0,
};
const State = extern struct { packet: u32 = 0, pad: Gamepad = .{} };

const START = 0x10;
const BACK = 0x20;
const GUIDE = 0x400;
// Button bits for A, B, X, Y, LB, RB, Back, Start, Guide, LS, RS
const bits = [11]u16{ 0x1000, 0x2000, 0x4000, 0x8000, 0x100, 0x200, BACK, START, GUIDE, 0x40, 0x80 };
// D-pad bits (up 1, down 2, left 4, right 8) per hat direction
const directions = [8]u16{ 1, 9, 8, 10, 2, 6, 4, 5 };

fn trigger(v: i16) u8 {
    return @intCast(@divTrunc((@as(i32, v) + 32767) * 255 + 32767, 65534));
}

fn convert(p: *const Pad) Gamepad {
    var g = Gamepad{
        .left_trigger = trigger(p.axes[2]),
        .right_trigger = trigger(p.axes[5]),
        .lx = p.axes[0],
        .ly = -p.axes[1], // up is positive
        .rx = p.axes[3],
        .ry = -p.axes[4],
    };
    for (bits, 0..) |bit, i| {
        if (p.buttons >> @intCast(i) & 1 != 0) g.buttons |= bit;
    }
    if (p.hat >= 0) g.buttons |= directions[@intCast(@divTrunc(@mod(p.hat, 36000), 4500))];
    return g;
}

test "a pad through XInput" {
    var p = Pad{ .buttons = 1 | 1 << 8 | 1 << 10, .hat = 13500 };
    p.axes = .{ 5, 32767, -32767, 0, -100, 32767, 0, 0 };
    const g = convert(&p);
    try std.testing.expectEqual(Gamepad{ .buttons = 0x1000 | GUIDE | 0x80 | 10, .right_trigger = 255, .lx = 5, .ly = -32767, .ry = 100 }, g);
}

// Last state returned; the packet number grows with each change
var last = [_]State{.{}} ** XUSER_MAX_COUNT;
var enabled = true;

fn stateOf(i: D, guide: bool, out: P) D {
    const o: *align(1) State = @ptrCast(out orelse return ERROR_BAD_ARGUMENTS);
    o.* = .{};
    if (i >= XUSER_MAX_COUNT) return ERROR_BAD_ARGUMENTS;
    const p = padOf(i) orelse return ERROR_DEVICE_NOT_CONNECTED;
    const g = if (enabled) convert(&p) else Gamepad{};
    const l = &last[i];
    if (!std.meta.eql(l.pad, g)) l.* = .{ .packet = l.packet +% 1, .pad = g };
    o.* = .{ .packet = l.packet, .pad = g };
    if (!guide) o.pad.buttons &= ~@as(u16, GUIDE);
    return ERROR_SUCCESS;
}

pub fn XInputGetState(i: D, state: P) callconv(cc) D {
    return stateOf(i, false, state);
}

// XInputGetState with the Guide button
pub fn XInputGetStateEx(i: D, state: P) callconv(cc) D {
    return stateOf(i, true, state);
}

// No vibration
pub fn XInputSetState(i: D, vibration: P) callconv(cc) D {
    if (vibration == null) return ERROR_BAD_ARGUMENTS;
    return user(i);
}

// XINPUT_CAPABILITIES: type and subtype (gamepad), flags, controls
// present, and motors; XINPUT_CAPABILITIES_EX adds the USB IDs
const Capabilities = extern struct {
    type: u8 = 1,
    subtype: u8 = 1,
    flags: u16 = 0,
    pad: Gamepad = .{ .buttons = 0xF3FF, .left_trigger = 255, .right_trigger = 255, .lx = -64, .ly = -64, .rx = -64, .ry = -64 },
    motors: [2]u16 = .{ 0, 0 },
    vendor: u16 = 0,
    product: u16 = 0,
    revision: u16 = 0,
    serial: u32 align(2) = 0,
};

fn capabilities(i: D, flags: D, caps: P, size: usize) D {
    if (caps == null or flags & ~@as(D, XINPUT_FLAG_GAMEPAD) != 0) return ERROR_BAD_ARGUMENTS;
    const o = @as([*]u8, @ptrCast(caps.?))[0..size];
    @memset(o, 0);
    if (i >= XUSER_MAX_COUNT) return ERROR_BAD_ARGUMENTS;
    const p = padOf(i) orelse return ERROR_DEVICE_NOT_CONNECTED;
    const c = Capabilities{ .vendor = p.vendor, .product = p.product };
    const n = @min(size, @as(usize, @sizeOf(Capabilities)));
    @memcpy(o[0..n], std.mem.asBytes(&c)[0..n]);
    return ERROR_SUCCESS;
}

pub fn XInputGetCapabilities(i: D, flags: D, caps: P) callconv(cc) D {
    return capabilities(i, flags, caps, 20);
}

pub fn XInputGetCapabilitiesEx(_: D, i: D, flags: D, caps: P) callconv(cc) D {
    return capabilities(i, flags, caps, 32);
}

// Off: every control at rest
pub fn XInputEnable(on: w.BOOL) callconv(cc) void {
    enabled = on != 0;
}

// XINPUT_BATTERY_INFORMATION: BATTERY_TYPE_WIRED, full; no headset
pub fn XInputGetBatteryInformation(i: D, kind: u8, info: P) callconv(cc) D {
    const o: [*]u8 = @ptrCast(info orelse return ERROR_BAD_ARGUMENTS);
    if (kind > BATTERY_DEVTYPE_HEADSET) return ERROR_BAD_ARGUMENTS;
    const r = user(i);
    const wired = r == ERROR_SUCCESS and kind != BATTERY_DEVTYPE_HEADSET;
    o[0] = @intFromBool(wired);
    o[1] = if (wired) 3 else 0;
    return r;
}

// KEYSTROKES: the buttons, triggers, and stick directions as keys

const Keystroke = extern struct { vk: u16, unicode: u16 = 0, flags: u16, user: u8, hid: u8 = 0 };
const KEYDOWN = 1;
const KEYUP = 2;
const REPEAT = 4;
// Key bits per user: 0-13 buttons, 14-15 triggers,
// 16-23 left stick directions, 24-31 right stick directions
const button_keys = [14][2]u16{
    .{ 0x1000, 0x5800 }, .{ 0x2000, 0x5801 }, .{ 0x4000, 0x5802 }, .{ 0x8000, 0x5803 },
    .{ 0x200, 0x5804 },  .{ 0x100, 0x5805 },  .{ 1, 0x5810 },      .{ 2, 0x5811 },
    .{ 4, 0x5812 },      .{ 8, 0x5813 },      .{ START, 0x5814 },  .{ BACK, 0x5815 },
    .{ 0x40, 0x5816 },   .{ 0x80, 0x5817 },
};
// Stick directions in VK_PAD_ order: up, down, right, left,
// up-left, up-right, down-right, down-left
const sides = [3][3]?u4{ .{ 7, 1, 6 }, .{ 3, null, 2 }, .{ 4, 0, 5 } };
var keys_were = [_]u32{0} ** XUSER_MAX_COUNT;
var repeat_bit: [XUSER_MAX_COUNT]u5 = @splat(0);
var repeat_at: [XUSER_MAX_COUNT]u64 = @splat(0);

fn side(x: i16, y: i16, dead: i16) ?u4 {
    const c: usize = if (x < -dead) 0 else if (x > dead) 2 else 1;
    const r: usize = if (y < -dead) 0 else if (y > dead) 2 else 1;
    return sides[r][c];
}

fn keysOf(g: Gamepad) u32 {
    var out: u32 = 0;
    for (button_keys, 0..) |k, i| {
        if (g.buttons & k[0] != 0) out |= @as(u32, 1) << @intCast(i);
    }
    // XINPUT_GAMEPAD_TRIGGER_THRESHOLD and *_THUMB_DEADZONE:
    if (g.left_trigger > 30) out |= 1 << 14;
    if (g.right_trigger > 30) out |= 1 << 15;
    if (side(g.lx, g.ly, 7849)) |s| out |= @as(u32, 1) << (16 + @as(u5, s));
    if (side(g.rx, g.ry, 8689)) |s| out |= @as(u32, 1) << (24 + @as(u5, s));
    return out;
}

fn virtualKey(bit: u5) u16 {
    if (bit < 14) return button_keys[bit][1];
    if (bit < 16) return 0x5806 + @as(u16, bit - 14);
    return if (bit < 24) 0x5820 + @as(u16, bit - 16) else 0x5830 + @as(u16, bit - 24);
}

test "keys of a pad" {
    const k = keysOf(.{ .buttons = 0x1000, .left_trigger = 200, .lx = -30000, .ry = 20000 });
    try std.testing.expectEqual(@as(u32, 1 | 1 << 14 | 1 << 19 | 1 << 24), k);
    try std.testing.expectEqual(@as(u16, 0x5823), virtualKey(19));
    try std.testing.expectEqual(@as(u16, 0x5830), virtualKey(24));
}

// Next key event of user i; ERROR_EMPTY: none
fn keystroke(i: D, out: *align(1) Keystroke) D {
    const p = padOf(i) orelse return ERROR_DEVICE_NOT_CONNECTED;
    const now = keysOf(convert(&p));
    const changed = now ^ keys_were[i];
    const ms = zdos.millis();
    if (changed != 0) {
        // releases first:
        const released = changed & ~now;
        const bit: u5 = @intCast(@ctz(if (released != 0) released else changed));
        keys_were[i] ^= @as(u32, 1) << bit;
        if (released == 0) {
            repeat_bit[i] = bit;
            repeat_at[i] = ms + 400;
        }
        out.* = .{ .vk = virtualKey(bit), .flags = if (released != 0) KEYUP else KEYDOWN, .user = @intCast(i) };
        return ERROR_SUCCESS;
    }
    if (now >> repeat_bit[i] & 1 == 0 or ms < repeat_at[i]) return ERROR_EMPTY;
    repeat_at[i] = ms + 100;
    out.* = .{ .vk = virtualKey(repeat_bit[i]), .flags = KEYDOWN | REPEAT, .user = @intCast(i) };
    return ERROR_SUCCESS;
}

// XUSER_INDEX_ANY: any user's
pub fn XInputGetKeystroke(i: D, _: D, key: P) callconv(cc) D {
    const out: *align(1) Keystroke = @ptrCast(key orelse return ERROR_BAD_ARGUMENTS);
    if (i < XUSER_MAX_COUNT) return keystroke(i, out);
    if (i != XUSER_INDEX_ANY) return ERROR_BAD_ARGUMENTS;
    var found: D = ERROR_DEVICE_NOT_CONNECTED;
    for (0..XUSER_MAX_COUNT) |u| {
        const r = keystroke(@intCast(u), out);
        if (r == ERROR_SUCCESS) return r;
        if (r == ERROR_EMPTY) found = r;
    }
    return found;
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
