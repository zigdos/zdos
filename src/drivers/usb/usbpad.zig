//! USB gamepads and joysticks: HID pads, read where the report
//! descriptor puts each field, and Xbox 360 pads (XInput).

const std = @import("std");
const xhci = @import("xhci.zig");
const mouse = @import("usbmouse.zig");
const Field = mouse.Field;

/// Axes from -32767 to 32767.
/// HID pads: X, Y, Z, RX, RY, RZ, slider, dial.
/// Xbox pads: left X, Y, trigger; right X, Y, trigger.
pub const State = struct {
    axes: [8]i16 = @splat(0),
    buttons: u32 = 0,
    hat: i32 = -1, // 1/100 deg. clockwise from up; -1: none
};

const Axis = struct { field: Field = .{}, min: i32 = 0, max: i32 = 0 };

pub const Layout = struct {
    report_id: u8 = 0, // 0: no report IDs
    axes: [8]Axis = @splat(.{}),
    hat: Axis = .{},
    buttons: [32]Field = @splat(.{}),
};

const InFlight = 4;

pub const UsbPadDriver = struct {
    slot_id: u8,
    xbox: bool,
    endpoint_id: u8 = 0,
    max_packet_size: u16 = 8,
    report_desc_len: u16 = 0,
    layout: Layout = .{},
    state: State = .{},

    /// Interrupt transfer buffers, used round-robin
    buffers: [InFlight][64]u8 align(16) = @splat(@splat(0)),
    next_queued: usize = 0,
    next_done: usize = 0,

    /// Axis bitmask, button count, and hat presence
    pub fn parts(self: *const UsbPadDriver) struct { axes: u8, buttons: u8, hat: bool } {
        if (self.xbox) return .{ .axes = 0x3F, .buttons = 11, .hat = true };
        var axes: u8 = 0;
        for (self.layout.axes, 0..) |x, i| {
            if (x.field.size != 0 and x.max > x.min) axes |= @as(u8, 1) << @intCast(i);
        }
        var buttons: u8 = 0;
        for (self.layout.buttons, 1..) |f, n| {
            if (f.size != 0) buttons = @intCast(n);
        }
        return .{ .axes = axes, .buttons = buttons, .hat = self.layout.hat.field.size != 0 };
    }

    pub fn queueInterruptTransfer(self: *UsbPadDriver, driver: anytype) !void {
        const buf = &self.buffers[self.next_queued];
        @memset(buf, 0);
        const len: u16 = @min(self.max_packet_size, @as(u16, buf.len));
        try driver.submitInterruptTransfer(self.slot_id, self.endpoint_id, xhci.virtToPhys(@intFromPtr(buf)), len);
        self.next_queued = (self.next_queued + 1) % InFlight;
    }

    pub fn queueAll(self: *UsbPadDriver, driver: anytype) !void {
        self.next_queued = 0;
        self.next_done = 0;
        for (0..InFlight) |_| try self.queueInterruptTransfer(driver);
    }

    /// Decodes the next completed report
    pub fn processInterruptPacket(self: *UsbPadDriver) void {
        const raw = &self.buffers[self.next_done];
        self.next_done = (self.next_done + 1) % InFlight;
        if (self.xbox) {
            if (raw[0] == 0 and raw[1] == 0x14) self.state = xboxState(raw);
            return;
        }
        const l = &self.layout;
        if (l.report_id != 0 and raw[0] != l.report_id) return;
        self.state = hidState(l, if (l.report_id != 0) raw[1..] else raw[0..]);
    }
};

/// State from an input report without its report ID byte
pub fn hidState(l: *const Layout, b: []const u8) State {
    var s: State = .{};
    for (l.axes, &s.axes) |x, *out| {
        if (x.field.size == 0 or x.max <= x.min) continue;
        const v: i64 = std.math.clamp(mouse.read(b, x.field), x.min, x.max);
        const span: i64 = @as(i64, x.max) - x.min;
        out.* = @intCast(@divTrunc((v - x.min) * 65534, span) - 32767);
    }
    const h = l.hat;
    if (h.field.size != 0 and h.max > h.min) {
        const v: i64 = mouse.read(b, h.field);
        // out of range: centered:
        if (v >= h.min and v <= h.max) s.hat = @intCast(@divTrunc((v - h.min) * 36000, @as(i64, h.max) - h.min + 1));
    }
    for (l.buttons, 0..) |f, i| {
        if (mouse.read(b, f) != 0) s.buttons |= @as(u32, 1) << @intCast(i);
    }
    return s;
}

/// Xbox 360 report; button order:
/// A, B, X, Y, LB, RB, Back, Start, Guide, LS, RS.
pub fn xboxState(b: []const u8) State {
    var s: State = .{};
    const keys = std.mem.readInt(u16, b[2..4], .little);
    for ([_]u4{ 12, 13, 14, 15, 8, 9, 5, 4, 10, 6, 7 }, 0..) |from, to| {
        if (keys >> from & 1 != 0) s.buttons |= @as(u32, 1) << @intCast(to);
    }
    const up_down = @as(i32, keys >> 1 & 1) - @as(i32, keys & 1);
    const left_right = @as(i32, keys >> 3 & 1) - @as(i32, keys >> 2 & 1);
    s.hat = switch (up_down * 3 + left_right) {
        -3 => 0,
        -2 => 4500,
        1 => 9000,
        4 => 13500,
        3 => 18000,
        2 => 22500,
        -1 => 27000,
        -4 => 31500,
        else => -1,
    };
    // Xbox Y axes point up, HID ones down:
    for ([_]usize{ 0, 1, 3, 4 }, 0..) |to, i| {
        const v = @max(-32767, std.mem.readInt(i16, b[6 + 2 * i ..][0..2], .little));
        s.axes[to] = if (i & 1 != 0) -v else v;
    }
    s.axes[2] = @intCast(@divTrunc(@as(i32, b[4]) * 65534, 255) - 32767);
    s.axes[5] = @intCast(@divTrunc(@as(i32, b[5]) * 65534, 255) - 32767);
    return s;
}

/// Layout of the first gamepad or joystick input report;
/// null: the descriptor has none
pub fn parseReportDescriptor(desc: []const u8) ?Layout {
    const id = scan(desc, null) orelse return null;
    var l: Layout = .{ .report_id = id };
    _ = scan(desc, &l);
    return l;
}

/// out == null: returns the report ID holding the pad X axis;
/// else fills out for out.report_id
fn scan(desc: []const u8, out: ?*Layout) ?u8 {
    var page: u32 = 0;
    var min: i32 = 0;
    var max: i32 = 0;
    var max_unsigned: u32 = 0;
    var size: u32 = 0;
    var count: u32 = 0;
    var id: u8 = 0;
    var bit_at = [_]u16{0} ** 256;
    var usages: [40]u32 = undefined;
    var n: usize = 0;
    var usage_min: u32 = 0;
    var usage_max: u32 = 0;
    var ranged = false;
    var depth: u32 = 0;
    var in_pad = false;

    var i: usize = 0;
    while (i < desc.len) {
        const prefix = desc[i];
        // long item, skipped:
        if (prefix == 0xFE) {
            if (i + 1 >= desc.len) break;
            i += 3 + @as(usize, desc[i + 1]);
            continue;
        }
        const len: usize = if (prefix & 3 == 3) 4 else prefix & 3;
        if (i + 1 + len > desc.len) break;
        var data: u32 = 0;
        for (desc[i + 1 ..][0..len], 0..) |b, k| data |= @as(u32, b) << @intCast(8 * k);
        i += 1 + len;
        const signed: i32 = switch (len) {
            1 => @as(i8, @bitCast(@as(u8, @truncate(data)))),
            2 => @as(i16, @bitCast(@as(u16, @truncate(data)))),
            else => @bitCast(data),
        };
        const full: u32 = if (len == 4) data else (page << 16) | (data & 0xFFFF);
        // HID items: global (page, min, max, size, count, ID),
        // local (usages), main (collections, fields):
        switch (prefix & 0xFC) {
            0x04 => page = data & 0xFFFF,
            0x14 => min = signed,
            0x24 => {
                max = signed;
                max_unsigned = data;
            },
            0x74 => size = data,
            0x94 => count = data,
            0x84 => id = @truncate(data),
            0x08 => {
                if (n < usages.len) usages[n] = full;
                n += 1;
            },
            0x18 => {
                usage_min = full;
                ranged = true;
            },
            0x28 => usage_max = full,
            0xA0 => {
                if (depth == 0) in_pad = n > 0 and (usages[0] == 0x0001_0004 or usages[0] == 0x0001_0005);
                depth += 1;
                n = 0;
                ranged = false;
            },
            0xC0 => {
                depth -|= 1;
                n = 0;
                ranged = false;
            },
            0x80, 0x90, 0xB0 => {
                if (prefix & 0xFC == 0x80) for (0..@min(count, 1024)) |f| {
                    const at = bit_at[id];
                    bit_at[id] +|= @intCast(@min(size, 0xFFFF));
                    // skip constant and relative fields:
                    if (!in_pad or data & 1 != 0 or data & 4 != 0 or size == 0 or size > 32) continue;
                    const usage: u32 = if (n > 0)
                        usages[@min(f, @min(n, usages.len) - 1)]
                    else if (ranged and usage_min + f <= usage_max)
                        usage_min + @as(u32, @intCast(f))
                    else
                        continue;
                    const l = out orelse {
                        if (usage == 0x0001_0030) return id;
                        continue;
                    };
                    if (id != l.report_id) continue;
                    // a max of 255 may be one byte, read as -1:
                    const top: i32 = if (min >= 0 and max < min) @intCast(@min(max_unsigned, std.math.maxInt(i32))) else max;
                    const a: Axis = .{ .field = .{ .offset = at, .size = @intCast(size), .signed = min < 0 }, .min = min, .max = top };
                    const to: *Axis = switch (usage) {
                        0x0001_0030...0x0001_0037 => &l.axes[usage - 0x0001_0030],
                        0x0002_00C4 => &l.axes[5], // accelerator
                        0x0002_00C5 => &l.axes[2], // brake
                        0x0001_0039 => &l.hat,
                        0x0009_0001...0x0009_0020 => {
                            const b = &l.buttons[usage - 0x0009_0001];
                            if (b.size == 0) b.* = a.field;
                            continue;
                        },
                        else => continue,
                    };
                    if (to.field.size == 0) to.* = a;
                };
                n = 0;
                ranged = false;
            },
            else => {},
        }
    }
    return null;
}

test "a pad report, and devices that are no pads" {
    // X, Y 0-255, 4-bit hat, 12 buttons:
    const pad = [_]u8{ 0x05, 1, 0x09, 5, 0xA1, 1, 0x15, 0, 0x26, 0xFF, 0, 0x75, 8, 0x95, 2, 0x09, 0x30, 0x09, 0x31, 0x81, 2, 0x25, 7, 0x75, 4, 0x95, 1, 0x09, 0x39, 0x81, 0x42, 0x05, 9, 0x19, 1, 0x29, 12, 0x25, 1, 0x75, 1, 0x95, 12, 0x81, 2, 0xC0 };
    const l = parseReportDescriptor(&pad).?;
    var s = hidState(&l, &.{ 255, 0, 0x12, 0x80 });
    try std.testing.expectEqual(@as(i16, 32767), s.axes[0]);
    try std.testing.expectEqual(@as(i16, -32767), s.axes[1]);
    try std.testing.expectEqual(@as(i32, 9000), s.hat);
    try std.testing.expectEqual(@as(u32, 0x801), s.buttons);
    s = hidState(&l, &.{ 128, 127, 0x0F, 0 });
    try std.testing.expect(@abs(s.axes[0]) < 200 and @abs(s.axes[1]) < 200 and s.hat == -1 and s.buttons == 0);
    // the same fields in a mouse collection:
    var tablet = pad;
    tablet[3] = 2;
    try std.testing.expect(parseReportDescriptor(&tablet) == null);
    // Xbox: A, D-pad right, left stick up, right trigger:
    s = xboxState(&([_]u8{ 0, 0x14, 8, 0x10, 0, 255, 0, 0, 0xFF, 0x7F } ++ [_]u8{0} ** 10));
    try std.testing.expect(s.buttons == 1 and s.hat == 9000 and s.axes[1] == -32767 and s.axes[2] == -32767 and s.axes[5] == 32767);
}
