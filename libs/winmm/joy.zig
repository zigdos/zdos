// JOYSTICKS (joyGetPos, joyGetPosEx, joyGetDevCaps): 16 IDs, axes
// from 0 to 65535
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const pad = zdos.win32_pad;
const w = zdos.win32;
const cc = w.cc;
const UINT = w.UINT;
const MMRESULT = u32;

const count = 16;
const MMSYSERR_NOERROR = 0;
const MMSYSERR_INVALPARAM = 11;
const JOYERR_PARMS = 165;
const JOYERR_UNPLUGGED = 167;
const JOY_POVCENTERED = 0xFFFF;
const JOYCAPS_HASZ = 1;
const JOYCAPS_HASR = 2;
const JOYCAPS_HASU = 4;
const JOYCAPS_HASV = 8;
const JOYCAPS_HASPOV = 0x10;
const JOYCAPS_POV4DIR = 0x20;

// Pad axes behind X, Y, Z, R, U, and V; null: none.
// R is RZ, or RY on a pad without RZ.
fn axesOf(p: *const abi.Gamepad) [6]?u3 {
    const rz = p.has_axes >> pad.RZ & 1 != 0;
    var out = [6]?u3{ pad.X, pad.Y, pad.Z, if (rz) pad.RZ else pad.RY, pad.RX, if (rz) pad.RY else 6 };
    for (&out) |*x| {
        if (p.has_axes >> x.*.? & 1 == 0) x.* = null;
    }
    return out;
}

// 0 to 65535; a missing axis is centered
fn place(p: *const abi.Gamepad, axis: ?u3) u32 {
    const i = axis orelse return 32767;
    return @intCast(@as(i32, p.axes[i]) + 32767 + @intFromBool(p.axes[i] == 32767));
}

pub fn joyGetNumDevs() callconv(cc) UINT {
    return count;
}

// JOYINFO: X, Y, Z, buttons
pub fn joyGetPos(id: UINT, out: ?*anyopaque) callconv(cc) MMRESULT {
    const o: [*]align(1) u32 = @ptrCast(out orelse return MMSYSERR_INVALPARAM);
    if (id >= count) return JOYERR_PARMS;
    const p = pad.get(id) orelse return JOYERR_UNPLUGGED;
    for (axesOf(&p)[0..3], 0..) |x, i| o[i] = place(&p, x);
    o[3] = p.buttons;
    return MMSYSERR_NOERROR;
}

// JOYINFOEX: size, flags, six axes, buttons, pressed count, POV
pub fn joyGetPosEx(id: UINT, out: ?*anyopaque) callconv(cc) MMRESULT {
    const o: [*]align(1) u32 = @ptrCast(out orelse return MMSYSERR_INVALPARAM);
    if (id >= count or o[0] < 52) return JOYERR_PARMS;
    const p = pad.get(id) orelse return JOYERR_UNPLUGGED;
    for (axesOf(&p), 2..) |x, i| o[i] = place(&p, x);
    o[8] = p.buttons;
    o[9] = @popCount(p.buttons);
    o[10] = if (p.hat < 0) JOY_POVCENTERED else @intCast(p.hat);
    o[11] = 0;
    o[12] = 0;
    return MMSYSERR_NOERROR;
}

fn Caps(comptime C: type) type {
    return extern struct {
        wMid: u16,
        wPid: u16,
        szPname: [32]C,
        wXmin: u32 = 0,
        wXmax: u32 = 65535,
        wYmin: u32 = 0,
        wYmax: u32 = 65535,
        wZmin: u32 = 0,
        wZmax: u32 = 65535,
        wNumButtons: u32,
        wPeriodMin: u32 = 10,
        wPeriodMax: u32 = 1000,
        wRmin: u32 = 0,
        wRmax: u32 = 65535,
        wUmin: u32 = 0,
        wUmax: u32 = 65535,
        wVmin: u32 = 0,
        wVmax: u32 = 65535,
        wCaps: u32 = 0,
        wMaxAxes: u32 = 6,
        wNumAxes: u32 = 0,
        wMaxButtons: u32 = 32,
        szRegKey: [32]C = @splat(0),
        szOEMVxD: [260]C = @splat(0),
    };
}

fn caps(comptime C: type, id: usize, out: ?*anyopaque, size: UINT) MMRESULT {
    const o: [*]u8 = @ptrCast(out orelse return MMSYSERR_INVALPARAM);
    if (id >= count) return JOYERR_PARMS;
    const p = pad.get(@intCast(id)) orelse return JOYERR_UNPLUGGED;
    var c = Caps(C){ .wMid = p.vendor, .wPid = p.product, .szPname = @splat(0), .wNumButtons = p.button_count };
    const s = pad.name(&p);
    for (c.szPname[0..@min(s.len, 31)], s[0..@min(s.len, 31)]) |*to, from| to.* = from;
    const bits = [6]u32{ 0, 0, JOYCAPS_HASZ, JOYCAPS_HASR, JOYCAPS_HASU, JOYCAPS_HASV };
    for (axesOf(&p), bits) |x, bit| if (x != null) {
        c.wCaps |= bit;
        c.wNumAxes += 1;
    };
    if (p.has_hat) c.wCaps |= JOYCAPS_HASPOV | JOYCAPS_POV4DIR;
    const n = @min(size, @as(usize, @sizeOf(@TypeOf(c))));
    @memcpy(o[0..n], std.mem.asBytes(&c)[0..n]);
    return MMSYSERR_NOERROR;
}

pub fn joyGetDevCapsA(id: usize, out: ?*anyopaque, size: UINT) callconv(cc) MMRESULT {
    return caps(u8, id, out, size);
}

pub fn joyGetDevCapsW(id: usize, out: ?*anyopaque, size: UINT) callconv(cc) MMRESULT {
    return caps(u16, id, out, size);
}
