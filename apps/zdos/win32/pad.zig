// GAMEPADS AS WINDOWS SHOWS THEM (DINPUT, WINMM): Xbox pads with
// both triggers on the Z axis, ten buttons, and no Guide
const abi = @import("abi");
const system = @import("../system.zig");

pub const X = 0;
pub const Y = 1;
pub const Z = 2;
pub const RX = 3;
pub const RY = 4;
pub const RZ = 5;

pub fn get(index: u32) ?abi.Gamepad {
    var p = system.gamepad(index) orelse return null;
    if (p.xbox) asWindows(&p);
    return p;
}

pub fn asWindows(p: *abi.Gamepad) void {
    const left: i32 = p.axes[Z];
    p.axes[Z] = @intCast(@divTrunc(left - p.axes[RZ], 2));
    p.axes[RZ] = 0;
    p.has_axes &= ~@as(u8, 1 << RZ);
    p.buttons = (p.buttons & 0xFF) | ((p.buttons >> 1) & 0x300);
    p.button_count = 10;
}

pub fn name(p: *const abi.Gamepad) []const u8 {
    for (p.name, 0..) |c, i| if (c == 0) {
        return if (i > 0) p.name[0..i] else "Gamepad";
    };
    return &p.name;
}
