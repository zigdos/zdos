// THE GAMEPADS: the pad a GUID names, pad objects (DIJOYSTATE
// axes, hat, and buttons), and their values
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const core = @import("../dinput.zig");
const objects = @import("objects.zig");
const pad = zdos.win32_pad;
const GUID = core.GUID;
const Obj = objects.Obj;
pub const Pad = abi.Gamepad;

pub const max_objects = 8 + 1 + 32;

// USB IDs; nth: index among the pads with the same IDs
pub const Id = struct { vendor: u16 = 0, product: u16 = 0, nth: u16 = 0 };

pub fn at(index: u32) ?Id {
    const p = pad.get(index) orelse return null;
    var id = Id{ .vendor = p.vendor, .product = p.product };
    for (0..index) |i| {
        const q = pad.get(@intCast(i)) orelse break;
        if (q.vendor == id.vendor and q.product == id.product) id.nth += 1;
    }
    return id;
}

// The pad an Id names, and its index
pub fn find(id: Id) ?struct { pad: Pad, index: u32 } {
    var left = id.nth;
    var i: u32 = 0;
    while (pad.get(i)) |p| : (i += 1) {
        if (p.vendor != id.vendor or p.product != id.product) continue;
        if (left == 0) return .{ .pad = p, .index = i };
        left -= 1;
    }
    return null;
}

// GUIDS: a product GUID holds the USB IDs, as on Windows

const pidvid = [8]u8{ 0, 0, 'P', 'I', 'D', 'V', 'I', 'D' };
const own = [8]u8{ 'Z', 'D', 'O', 'S', 0, 'P', 'A', 'D' };

pub fn product(id: Id) GUID {
    return .{ .Data1 = @as(u32, id.product) << 16 | id.vendor, .Data2 = 0, .Data3 = 0, .Data4 = pidvid };
}

pub fn instance(id: Id) GUID {
    return .{ .Data1 = @as(u32, id.product) << 16 | id.vendor, .Data2 = id.nth, .Data3 = 0, .Data4 = own };
}

// The pad a GUID names (GUID_Joystick: the first); null: none
pub fn named(guid: ?*const GUID) ?Id {
    const g = guid orelse return null;
    if (core.same(g, core.GUID_Joystick)) return at(0);
    const by_product = std.mem.eql(u8, &g.Data4, &pidvid) and g.Data2 == 0;
    if (!by_product and !std.mem.eql(u8, &g.Data4, &own)) return null;
    const id = Id{ .vendor = @truncate(g.Data1), .product = @truncate(g.Data1 >> 16), .nth = g.Data2 };
    return if (find(id) != null) id else null;
}

// OBJECTS

const axis_guids = [8]*const GUID{ &core.GUID_XAxis, &core.GUID_YAxis, &core.GUID_ZAxis, &core.GUID_RxAxis, &core.GUID_RyAxis, &core.GUID_RzAxis, &core.GUID_Slider, &core.GUID_Slider };
const axis_names = [8][]const u8{ "X Axis", "Y Axis", "Z Axis", "X Rotation", "Y Rotation", "Z Rotation", "Slider", "Dial" };
const button_names = blk: {
    var l: [32][]const u8 = undefined;
    for (&l, 0..) |*n, i| n.* = std.fmt.comptimePrint("Button {d}", .{i});
    break :blk l;
};

// Pad objects at their DIJOYSTATE offsets
pub fn objectsOf(p: *const Pad, out: *[max_objects]Obj) []Obj {
    var n: usize = 0;
    for (axis_guids, axis_names, 0..) |g, s, axis| {
        if (p.has_axes >> @intCast(axis) & 1 == 0) continue;
        const i: u32 = @intCast(axis);
        out[n] = .{ .guid = g, .ofs = 4 * i, .kind = objects.DIDFT_ABSAXIS | objects.instance(i), .flags = objects.DIDOI_ASPECTPOSITION, .name = s, .page = 1, .usage = @intCast(0x30 + i) };
        n += 1;
    }
    if (p.has_hat) {
        out[n] = .{ .guid = &core.GUID_POV, .ofs = 32, .kind = objects.DIDFT_POV | objects.instance(0), .name = "Hat Switch", .page = 1, .usage = 0x39 };
        n += 1;
    }
    for (button_names[0..@min(p.button_count, 32)], 0..) |s, button| {
        const i: u32 = @intCast(button);
        out[n] = .{ .guid = &core.GUID_Button, .ofs = 48 + i, .kind = objects.DIDFT_PSHBUTTON | objects.instance(i), .name = s, .page = 9, .usage = @intCast(i + 1) };
        n += 1;
    }
    return out[0..n];
}

// VALUES

// Axis range; dead zone and saturation in 1/10000 of deflection
pub const Axis = struct {
    min: i32 = 0,
    max: i32 = 65535,
    dead: u32 = 0,
    full: u32 = 10000,

    fn value(x: Axis, v: i16) i32 {
        const size: i64 = @as(i64, @abs(v)) * 10000;
        const dead: i64 = @as(i64, x.dead) * 32767;
        const span = @max(1, @as(i64, x.full) * 32767 - dead);
        const by = std.math.clamp(size - dead, 0, span);
        const all = @as(i64, x.max) - x.min;
        return @intCast(x.min + @divFloor((if (v < 0) span - by else span + by) * all, 2 * span));
    }
};

// GetDeviceState value: axis in its range, POV in 1/100 degree,
// button 0x80 when pressed
pub fn value(p: *const Pad, o: Obj, axes: *const [8]Axis) u32 {
    const i: u5 = @truncate(o.kind >> 8);
    if (o.isAxis()) return @bitCast(axes[i & 7].value(p.axes[i & 7]));
    if (o.kind & objects.DIDFT_POV != 0) return @bitCast(p.hat);
    return if (p.buttons >> i & 1 != 0) 0x80 else 0;
}

test "an axis in its range" {
    const t = std.testing;
    const plain = Axis{};
    try t.expectEqual(0, plain.value(-32767));
    try t.expectEqual(32767, plain.value(0));
    try t.expectEqual(65535, plain.value(32767));
    const own_range = Axis{ .min = -1000, .max = 1000, .dead = 1000, .full = 9000 };
    try t.expectEqual(0, own_range.value(3000));
    try t.expectEqual(1000, own_range.value(30000));
    try t.expectEqual(-1000, own_range.value(-29500));
    try t.expectEqual(500, own_range.value(16384));
    const whole = Axis{ .min = std.math.minInt(i32), .max = std.math.maxInt(i32) };
    try t.expectEqual(std.math.maxInt(i32), whole.value(32767));
}

test "an Xbox pad as Windows'" {
    var p = Pad{ .xbox = true, .has_axes = 0x3F, .button_count = 11, .buttons = 1 | 1 << 8 | 1 << 10 };
    p.axes[2] = 32767;
    p.axes[5] = -32767;
    pad.asWindows(&p);
    try std.testing.expectEqual(1 | 1 << 9, p.buttons);
    try std.testing.expectEqual(32767, p.axes[2]);
    try std.testing.expectEqual(0x1F, p.has_axes);
}

test "the objects of a pad" {
    var p = Pad{ .has_axes = 0x1F, .has_hat = true, .button_count = 10, .hat = 9000, .buttons = 2 };
    var l: [max_objects]Obj = undefined;
    const o = objectsOf(&p, &l);
    const axes = [_]Axis{.{}} ** 8;
    try std.testing.expectEqual(16, o.len);
    try std.testing.expectEqual(9000, value(&p, o[5], &axes));
    try std.testing.expectEqual(0x80, value(&p, o[7], &axes));
}
