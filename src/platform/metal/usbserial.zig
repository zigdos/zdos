// USB serial adapters as COM ports (kernel/comports.zig): each
// gets the lowest COM number no 16550 has (so COM3 on most PCs),
// and the same one when it is plugged in again. The kernel lock
// is the caller's.
const std = @import("std");
const usb = @import("usb.zig");
const serial = @import("serial.zig");
const core = @import("../../drivers/usb/usbcore.zig");
const Driver = core.serial.UsbSerialDriver;

pub const max_com = 9; // COM1-COM9

// An adapter, while the same one stays plugged in
pub const Ref = struct {
    controller: usize,
    slot: u8,
    iface: u8,
    attach_id: u32,
};

const Found = struct {
    dev: *Driver,
    bufs: *core.serial.Buffers,
    drv: *core.xhci.XhciDriver,
    tracker: *core.DeviceSlotTracker,
};

fn at(ref: Ref) ?Found {
    const c = usb.controllerAt(ref.controller) orelse return null;
    const t = &c.mgr.slots[ref.slot];
    if (t.port == 0 or t.attach_id != ref.attach_id or ref.iface >= t.interface_count) return null;
    const i = &t.interfaces[ref.iface];
    if (i.* != .serial or i.serial.buf == Driver.none) return null;
    return .{ .dev = &i.serial, .bufs = &c.mgr.serial_bufs[i.serial.buf], .drv = c.drv, .tracker = t };
}

// Every adapter attached now, Found or not
fn each(comptime f: anytype, ctx: anytype) void {
    var ci: usize = 0;
    while (usb.controllerAt(ci)) |c| : (ci += 1) {
        var s: u8 = 1;
        while (s <= core.xhci.MaxSlots) : (s += 1) {
            const t = &c.mgr.slots[s];
            if (t.port == 0) continue;
            for (0..t.interface_count) |k| {
                const ref: Ref = .{ .controller = ci, .slot = s, .iface = @intCast(k), .attach_id = t.attach_id };
                if (at(ref)) |found| f(ctx, ref, found);
            }
        }
    }
}

// NUMBERS

// Who an adapter is: vendor, product, serial number
const Id = struct {
    vendor: u16 = 0,
    product: u16 = 0,
    serial: [32]u8 = @splat(0),
    iface: u8 = 0,
    com: u8 = 0,

    fn of(found: Found, iface: u8) Id {
        const t = found.tracker;
        var id: Id = .{ .vendor = t.vendor_id, .product = t.product_id, .iface = iface };
        const sn = std.mem.sliceTo(&t.serial_number, 0);
        const n = @min(sn.len, id.serial.len);
        @memcpy(id.serial[0..n], sn[0..n]);
        return id;
    }

    fn same(a: *const Id, b: *const Id) bool {
        return a.vendor == b.vendor and a.product == b.product and a.iface == b.iface and std.mem.eql(u8, &a.serial, &b.serial);
    }
};

var known: [16]Id = undefined;
var known_n: usize = 0;

fn taken(n: u8) bool {
    if (serial.uartAt(n)) return true;
    var used = false;
    const Ctx = struct { n: u8, used: *bool };
    each(struct {
        fn f(c: Ctx, _: Ref, found: Found) void {
            if (found.dev.com == c.n) c.used.* = true;
        }
    }.f, Ctx{ .n = n, .used = &used });
    return used;
}

fn knownHas(n: u8) bool {
    for (known[0..known_n]) |*k| {
        if (k.com == n) return true;
    }
    return false;
}

// The lowest free one, better not one a known adapter had
fn free() ?u8 {
    for (0..max_com) |m| {
        const n: u8 = @intCast(m);
        if (!taken(n) and !knownHas(n)) return n;
    }
    for (0..max_com) |m| {
        const n: u8 = @intCast(m);
        if (!taken(n)) return n;
    }
    return null;
}

fn number(_: void, ref: Ref, found: Found) void {
    if (found.dev.com != Driver.none) return;
    var id = Id.of(found, ref.iface);
    for (known[0..known_n]) |*k| {
        if (k.same(&id) and !taken(k.com)) {
            found.dev.com = k.com;
            return;
        }
    }
    id.com = free() orelse return;
    found.dev.com = id.com;
    if (known_n == known.len) {
        std.mem.copyForwards(Id, known[0 .. known.len - 1], known[1..]);
        known_n -= 1;
    }
    known[known_n] = id;
    known_n += 1;
}

// New adapters numbered
fn numberAll() void {
    each(number, {});
}

// The adapter that is COM n (0 = COM1)
pub fn find(n: u8) ?Ref {
    usb.enter();
    defer usb.leave();
    numberAll();
    var out: ?Ref = null;
    const Ctx = struct { n: u8, out: *?Ref };
    each(struct {
        fn f(c: Ctx, ref: Ref, found: Found) void {
            if (found.dev.com == c.n) c.out.* = ref;
        }
    }.f, Ctx{ .n = n, .out = &out });
    return out;
}

// The i-th adapter's COM number, by number (/dev/ttyUSBi)
pub fn nth(i: usize) ?u8 {
    usb.enter();
    defer usb.leave();
    numberAll();
    var has: [max_com]bool = @splat(false);
    each(struct {
        fn f(h: *[max_com]bool, _: Ref, found: Found) void {
            if (found.dev.com < max_com) h[found.dev.com] = true;
        }
    }.f, &has);
    var k: usize = 0;
    for (has, 0..) |b, n| {
        if (!b) continue;
        if (k == i) return @intCast(n);
        k += 1;
    }
    return null;
}

// What came and went since the last call, for the console: "COM3
// (FT232R USB UART)", "COM3 removed"
pub const News = struct { com: u8, came: bool, name: [48]u8 = @splat(0) };

const Shown = struct { attach_id: u32, slot: u8, controller: usize, com: u8 };
var shown: [8]Shown = undefined;
var shown_n: usize = 0;

pub fn news(out: []News) usize {
    usb.enter();
    defer usb.leave();
    numberAll();
    var n: usize = 0;
    // gone:
    var i: usize = 0;
    while (i < shown_n) {
        const s = shown[i];
        const c = usb.controllerAt(s.controller).?;
        const t = &c.mgr.slots[s.slot];
        if (t.port != 0 and t.attach_id == s.attach_id) {
            i += 1;
            continue;
        }
        if (n < out.len) {
            out[n] = .{ .com = s.com, .came = false };
            n += 1;
        }
        shown[i] = shown[shown_n - 1];
        shown_n -= 1;
    }
    // came:
    const Ctx = struct { out: []News, n: *usize };
    each(struct {
        fn f(c: Ctx, ref: Ref, found: Found) void {
            if (found.dev.com == Driver.none) return;
            for (shown[0..shown_n]) |s| {
                if (s.attach_id == ref.attach_id and s.slot == ref.slot and s.controller == ref.controller) return;
            }
            if (shown_n == shown.len or c.n.* == c.out.len) return;
            shown[shown_n] = .{ .attach_id = ref.attach_id, .slot = ref.slot, .controller = ref.controller, .com = found.dev.com };
            shown_n += 1;
            var item: News = .{ .com = found.dev.com, .came = true };
            const p = std.mem.sliceTo(&found.tracker.product, 0);
            const len = @min(p.len, item.name.len);
            @memcpy(item.name[0..len], p[0..len]);
            c.out[c.n.*] = item;
            c.n.* += 1;
        }
    }.f, Ctx{ .out = out, .n = &n });
    return n;
}

// THE PORT

// Called when an adapter received bytes or went
// away (from the interrupt too)
pub fn watch(f: *const fn () void) void {
    core.UsbCoreManager.on_serial = f;
}

pub fn present(ref: Ref) bool {
    return at(ref) != null;
}

pub fn open(ref: Ref) bool {
    usb.enter();
    defer usb.leave();
    const f = at(ref) orelse return false;
    if (f.dev.open) return false;
    f.dev.start(f.drv, f.bufs);
    return true;
}

pub fn close(ref: Ref) void {
    usb.enter();
    defer usb.leave();
    const f = at(ref) orelse return;
    f.dev.stop(f.drv, f.bufs);
}

pub fn setLine(ref: Ref, baud: u32, bits: u8, parity: u8, stops: u8) bool {
    usb.enter();
    defer usb.leave();
    const f = at(ref) orelse return false;
    f.dev.setLine(f.drv, f.bufs, baud, bits, parity, stops) catch return false;
    return true;
}

// DTR 1, RTS 2
pub fn setLines(ref: Ref, lines: u8) void {
    usb.enter();
    defer usb.leave();
    const f = at(ref) orelse return;
    f.dev.setLines(f.drv, f.bufs, lines) catch {};
}

// CTS 0x10, DSR 0x20, RI 0x40, DCD 0x80
pub fn status(ref: Ref) u8 {
    usb.enter();
    defer usb.leave();
    const f = at(ref) orelse return 0;
    return f.dev.status(f.drv, f.bufs);
}

pub fn setBreak(ref: Ref, on: bool) void {
    usb.enter();
    defer usb.leave();
    const f = at(ref) orelse return;
    f.dev.setBreak(f.drv, f.bufs, on) catch {};
}

pub fn purge(ref: Ref, rx: bool, tx: bool) void {
    usb.enter();
    defer usb.leave();
    const f = at(ref) orelse return;
    f.dev.purge(f.drv, f.bufs, rx, tx);
}

// The bytes received (no wait; the interrupt fills them in)
pub fn take(ref: Ref, out: []u8) usize {
    const f = at(ref) orelse return 0;
    return f.dev.take(f.bufs, out);
}

pub fn waiting(ref: Ref) u32 {
    const f = at(ref) orelse return 0;
    return f.dev.waiting();
}

// Sent before it returns; null: the adapter is gone or failed
pub fn write(ref: Ref, data: []const u8) ?usize {
    usb.enter();
    defer usb.leave();
    const f = at(ref) orelse return null;
    return f.dev.write(f.drv, f.bufs, data) catch null;
}
