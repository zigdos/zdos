// THE DEVICES' OBJECTS: the keyboard's keys (DIK_ codes: set-1
// scan codes, 0xE0's | 0x80), the mouse's axes and buttons;
// dinput.h's structures, the joystick data format
const std = @import("std");
const core = @import("../dinput.zig");
const GUID = core.GUID;

pub const Kind = enum { keyboard, mouse };

// DIDFT_: an object's type and instance
pub const DIDFT_RELAXIS: u32 = 0x1;
pub const DIDFT_ABSAXIS: u32 = 0x2;
pub const DIDFT_AXIS: u32 = 0x3;
pub const DIDFT_PSHBUTTON: u32 = 0x4;
pub const DIDFT_TGLBUTTON: u32 = 0x8;
pub const DIDFT_BUTTON: u32 = 0xC;
pub const DIDFT_POV: u32 = 0x10;
pub const DIDFT_ANYINSTANCE: u32 = 0x00FFFF00;
pub const DIDFT_OPTIONAL: u32 = 0x80000000;
pub const DIDOI_ASPECTPOSITION: u32 = 0x100;
pub const DIDF_ABSAXIS: u32 = 1;
pub const DIDF_RELAXIS: u32 = 2;

pub fn instance(n: u32) u32 {
    return (n & 0xFFFF) << 8;
}

pub const Obj = struct {
    guid: *const GUID,
    ofs: u32, // in the device's own format (DIMOUSESTATE2, 256 keys)
    kind: u32, // DIDFT_ type | instance
    flags: u32 = 0,
    name: []const u8,
    page: u16 = 0,
    usage: u16 = 0,

    pub fn isAxis(o: Obj) bool {
        return o.kind & DIDFT_AXIS != 0;
    }
};

// KEYS: a PC/AT enhanced keyboard's, Windows' names for them
const Key = struct { u8, []const u8 };
const keys = [_]Key{
    .{ 0x01, "Esc" },          .{ 0x02, "1" },              .{ 0x03, "2" },
    .{ 0x04, "3" },            .{ 0x05, "4" },              .{ 0x06, "5" },
    .{ 0x07, "6" },            .{ 0x08, "7" },              .{ 0x09, "8" },
    .{ 0x0A, "9" },            .{ 0x0B, "0" },              .{ 0x0C, "-" },
    .{ 0x0D, "=" },            .{ 0x0E, "Backspace" },      .{ 0x0F, "Tab" },
    .{ 0x10, "Q" },            .{ 0x11, "W" },              .{ 0x12, "E" },
    .{ 0x13, "R" },            .{ 0x14, "T" },              .{ 0x15, "Y" },
    .{ 0x16, "U" },            .{ 0x17, "I" },              .{ 0x18, "O" },
    .{ 0x19, "P" },            .{ 0x1A, "[" },              .{ 0x1B, "]" },
    .{ 0x1C, "Enter" },        .{ 0x1D, "Ctrl" },           .{ 0x1E, "A" },
    .{ 0x1F, "S" },            .{ 0x20, "D" },              .{ 0x21, "F" },
    .{ 0x22, "G" },            .{ 0x23, "H" },              .{ 0x24, "J" },
    .{ 0x25, "K" },            .{ 0x26, "L" },              .{ 0x27, ";" },
    .{ 0x28, "'" },            .{ 0x29, "`" },              .{ 0x2A, "Shift" },
    .{ 0x2B, "\\" },           .{ 0x2C, "Z" },              .{ 0x2D, "X" },
    .{ 0x2E, "C" },            .{ 0x2F, "V" },              .{ 0x30, "B" },
    .{ 0x31, "N" },            .{ 0x32, "M" },              .{ 0x33, "," },
    .{ 0x34, "." },            .{ 0x35, "/" },              .{ 0x36, "Right Shift" },
    .{ 0x37, "Num *" },        .{ 0x38, "Alt" },            .{ 0x39, "Space" },
    .{ 0x3A, "Caps Lock" },    .{ 0x3B, "F1" },             .{ 0x3C, "F2" },
    .{ 0x3D, "F3" },           .{ 0x3E, "F4" },             .{ 0x3F, "F5" },
    .{ 0x40, "F6" },           .{ 0x41, "F7" },             .{ 0x42, "F8" },
    .{ 0x43, "F9" },           .{ 0x44, "F10" },            .{ 0x45, "Num Lock" },
    .{ 0x46, "Scroll Lock" },  .{ 0x47, "Num 7" },          .{ 0x48, "Num 8" },
    .{ 0x49, "Num 9" },        .{ 0x4A, "Num -" },          .{ 0x4B, "Num 4" },
    .{ 0x4C, "Num 5" },        .{ 0x4D, "Num 6" },          .{ 0x4E, "Num +" },
    .{ 0x4F, "Num 1" },        .{ 0x50, "Num 2" },          .{ 0x51, "Num 3" },
    .{ 0x52, "Num 0" },        .{ 0x53, "Num Del" },        .{ 0x56, "\\" },
    .{ 0x57, "F11" },          .{ 0x58, "F12" },            .{ 0x9C, "Num Enter" },
    .{ 0x9D, "Right Ctrl" },   .{ 0xB5, "Num /" },          .{ 0xB7, "Prnt Scrn" },
    .{ 0xB8, "Right Alt" },    .{ 0xC5, "Pause" },          .{ 0xC7, "Home" },
    .{ 0xC8, "Up" },           .{ 0xC9, "Page Up" },        .{ 0xCB, "Left" },
    .{ 0xCD, "Right" },        .{ 0xCF, "End" },            .{ 0xD0, "Down" },
    .{ 0xD1, "Page Down" },    .{ 0xD2, "Insert" },         .{ 0xD3, "Delete" },
    .{ 0xDB, "Left Windows" }, .{ 0xDC, "Right Windows" },  .{ 0xDD, "Application" },
};

pub const keyboard = blk: {
    var l: [keys.len]Obj = undefined;
    for (keys, 0..) |k, i| l[i] = .{
        .guid = &core.GUID_Key,
        .ofs = k[0],
        .kind = DIDFT_PSHBUTTON | instance(k[0]),
        .name = k[1],
        .page = 7,
    };
    break :blk l;
};

// The key of a scan code (ZWIN's: 0xE0xx extended), its index
pub fn keyOf(code: u32) ?usize {
    const dik: u32 = if (code >> 8 == 0xE0) 0x80 | (code & 0x7F) else if (code < 0x80) code else return null;
    return keyIndex(dik);
}

pub fn keyIndex(dik: u32) ?usize {
    for (keyboard, 0..) |o, i| if (o.ofs == dik) return i;
    return null;
}

// The scan code of a key (DIPROP_SCANCODE)
pub fn scanOf(dik: u32) u32 {
    return if (dik & 0x80 != 0) 0xE000 | (dik & 0x7F) else dik;
}

// MOUSE: X, Y, the wheel, eight buttons (ZWIN's three pressed)
pub const mouse_buttons = 8;
pub const mouse = blk: {
    var l: [3 + mouse_buttons]Obj = undefined;
    l[0] = .{ .guid = &core.GUID_XAxis, .ofs = 0, .kind = DIDFT_RELAXIS | instance(0), .flags = DIDOI_ASPECTPOSITION, .name = "X-axis", .page = 1, .usage = 0x30 };
    l[1] = .{ .guid = &core.GUID_YAxis, .ofs = 4, .kind = DIDFT_RELAXIS | instance(1), .flags = DIDOI_ASPECTPOSITION, .name = "Y-axis", .page = 1, .usage = 0x31 };
    l[2] = .{ .guid = &core.GUID_ZAxis, .ofs = 8, .kind = DIDFT_RELAXIS | instance(2), .flags = DIDOI_ASPECTPOSITION, .name = "Wheel", .page = 1, .usage = 0x38 };
    const names = [mouse_buttons][]const u8{ "Button 0", "Button 1", "Button 2", "Button 3", "Button 4", "Button 5", "Button 6", "Button 7" };
    for (0..mouse_buttons) |i| l[3 + i] = .{
        .guid = &core.GUID_Button,
        .ofs = 12 + i,
        .kind = DIDFT_PSHBUTTON | instance(3 + i),
        .name = names[i],
        .page = 9,
        .usage = i + 1,
    };
    break :blk l;
};

pub fn list(k: Kind) []const Obj {
    return switch (k) {
        .keyboard => &keyboard,
        .mouse => &mouse,
    };
}

// The device's own data size (256 keys, DIMOUSESTATE2)
pub fn ownSize(k: Kind) u32 {
    return switch (k) {
        .keyboard => 256,
        .mouse => 20,
    };
}

// STRUCTURES

pub const DIOBJECTDATAFORMAT = extern struct { pguid: ?*const GUID, dwOfs: u32, dwType: u32, dwFlags: u32 };
pub const DIDATAFORMAT = extern struct {
    dwSize: u32,
    dwObjSize: u32,
    dwFlags: u32,
    dwDataSize: u32,
    dwNumObjs: u32,
    rgodf: ?[*]const DIOBJECTDATAFORMAT,
};
pub const DIPROPHEADER = extern struct { dwSize: u32, dwHeaderSize: u32, dwObj: u32, dwHow: u32 };

pub fn DeviceInstance(comptime C: type) type {
    return extern struct {
        dwSize: u32,
        guidInstance: GUID,
        guidProduct: GUID,
        dwDevType: u32,
        tszInstanceName: [260]C,
        tszProductName: [260]C,
        // DirectX 5 on:
        guidFFDriver: GUID,
        wUsagePage: u16,
        wUsage: u16,
    };
}

pub fn ObjectInstance(comptime C: type) type {
    return extern struct {
        dwSize: u32,
        guidType: GUID,
        dwOfs: u32,
        dwType: u32,
        dwFlags: u32,
        tszName: [260]C,
        // DirectX 5 on:
        dwFFMaxForce: u32,
        dwFFForceResolution: u32,
        wCollectionNumber: u16,
        wDesignatorIndex: u16,
        wUsagePage: u16,
        wUsage: u16,
        dwDimension: u32,
        wExponent: u16,
        wReportId: u16,
    };
}

// DirectX 3's sizes: up to the names
pub fn dx3Size(comptime T: type) u32 {
    return if (@hasField(T, "tszName")) @offsetOf(T, "dwFFMaxForce") else @offsetOf(T, "guidFFDriver");
}

pub fn putName(comptime C: type, out: []C, s: []const u8) void {
    const n = @min(s.len, out.len - 1);
    for (s[0..n], 0..) |c, i| out[i] = c;
    out[n] = 0;
}

// JOYSTICK FORMAT (GetdfDIJoystick's c_dfDIJoystick: DIJOYSTATE,
// every object optional)
const opt_axis = DIDFT_OPTIONAL | DIDFT_AXIS | DIDFT_ANYINSTANCE;
const joy_objs = blk: {
    var l: [44]DIOBJECTDATAFORMAT = undefined;
    const axes = [_]*const GUID{ &core.GUID_XAxis, &core.GUID_YAxis, &core.GUID_ZAxis, &core.GUID_RxAxis, &core.GUID_RyAxis, &core.GUID_RzAxis, &core.GUID_Slider, &core.GUID_Slider };
    for (axes, 0..) |x, i| l[i] = .{ .pguid = x, .dwOfs = 4 * i, .dwType = opt_axis, .dwFlags = DIDOI_ASPECTPOSITION };
    for (0..4) |i| l[8 + i] = .{ .pguid = &core.GUID_POV, .dwOfs = 32 + 4 * i, .dwType = DIDFT_OPTIONAL | DIDFT_POV | DIDFT_ANYINSTANCE, .dwFlags = 0 };
    for (0..32) |i| l[12 + i] = .{ .pguid = null, .dwOfs = 48 + i, .dwType = DIDFT_OPTIONAL | DIDFT_BUTTON | DIDFT_ANYINSTANCE, .dwFlags = 0 };
    break :blk l;
};

pub const c_dfDIJoystick = DIDATAFORMAT{
    .dwSize = @sizeOf(DIDATAFORMAT),
    .dwObjSize = @sizeOf(DIOBJECTDATAFORMAT),
    .dwFlags = DIDF_ABSAXIS,
    .dwDataSize = 80,
    .dwNumObjs = joy_objs.len,
    .rgodf = &joy_objs,
};
