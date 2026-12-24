//! USB serial adapters: FTDI's (FT232 and kin), CDC-ACM ones
//! (Arduinos, modems, most microcontrollers), WCH's CH340 /
//! CH341, Silicon Labs' CP210x (many ESP32 boards), and
//! Prolific's PL2303 (USB-RS232 cables).
//! While the port is open a bulk read is always queued: its
//! bytes go into rx as it completes (the controller's
//! interrupt); writes are bulk transfers that wait.

const std = @import("std");
const xhci = @import("xhci.zig");

pub const Kind = enum(u8) { ftdi, cdc, ch34x, cp210x, pl2303 };

/// The adapter an interface is (CDC: its control interface)
pub fn kindOf(vendor: u16, product: u16, class: u8, sub: u8) ?Kind {
    if (class == 0x02 and sub == 0x02) return .cdc;
    if (class != 0xFF) return null;
    if (vendor == 0x0403) return .ftdi;
    if (vendor == 0x1A86 and (product == 0x7523 or product == 0x5523 or product == 0x7522)) return .ch34x;
    // CP2102/2104/2109, CP2101, CP2103, CP2105, CP2108:
    if (vendor == 0x10C4) switch (product) {
        0xEA60, 0xEA61, 0xEA63, 0xEA70, 0xEA71 => return .cp210x,
        else => {},
    };
    // PL2303, its PL2303G family (HXN), and rebadged ones:
    if (vendor == 0x067B) switch (product) {
        0x2303, 0x04BB, 0xAAA0, 0xAAA2, 0x23A3, 0x23B3, 0x23C3, 0x23D3, 0x23E3, 0x23F3 => return .pl2303,
        else => {},
    };
    if (vendor == 0x0B8C and product == 0x2303) return .pl2303;
    return null;
}

pub const rx_size = 4096;
pub const io_size = 512;

/// One adapter's transfer buffers and the bytes received not read
/// yet: in the core manager's memory, which the controller reads
pub const Buffers = struct {
    in: [io_size]u8 align(64),
    out: [io_size]u8 align(64),
    ctl: [16]u8 align(16),
    rx: [rx_size]u8,
};

// Modem lines, as the kernel's SerialConfig
pub const cts = 0x10;
pub const dsr = 0x20;
pub const ri = 0x40;
pub const dcd = 0x80;

pub const UsbSerialDriver = struct {
    slot_id: u8,
    kind: Kind,
    /// CDC: the control interface; CP210x, PL2303: its
    /// interface; FTDI: the port of a chip with several (1 =
    /// A), 0 on the others
    iface: u8 = 0,
    in_dci: u8 = 0,
    out_dci: u8 = 0,
    in_mps: u16 = 64,
    /// Index of the manager's Buffers; none before setUp
    buf: u8 = none,
    ch_version: u8 = 0,
    /// FTDI: the data format word (its break bit is added)
    ftdi_data: u16 = 8,
    /// CH34x: the line control register
    ch_lcr: u8 = 0xC3,
    /// PL2303: the old one, HX (most), or HXN (PL2303G)
    pl: enum(u8) { old, hx, hxn } = .old,
    /// A program has it: reads are queued
    open: bool = false,
    reading: bool = false,
    modem: u8 = 0,
    /// The COM number the OS gave it (0 = COM1)
    com: u8 = none,
    rx_head: std.atomic.Value(u32) = .init(0),
    rx_tail: std.atomic.Value(u32) = .init(0),
    rx_lost: u32 = 0,

    pub const none = 0xFF;

    pub fn init(slot_id: u8, kind: Kind) UsbSerialDriver {
        return .{ .slot_id = slot_id, .kind = kind };
    }

    /// The bulk pair, as the endpoint descriptors came: true once
    /// both are there
    pub fn endpoint(self: *UsbSerialDriver, address: u8, mps: u16) bool {
        const dci = (address & 0x0F) * 2 + @as(u8, @intFromBool(address & 0x80 != 0));
        if (address & 0x80 != 0) {
            if (self.in_dci == 0) {
                self.in_dci = dci;
                self.in_mps = @max(mps, 8);
            }
        } else if (self.out_dci == 0) self.out_dci = dci;
        return self.in_dci != 0 and self.out_dci != 0;
    }

    fn control(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers, request_type: u8, request: u8, value: u16, index: u16, len: u16) !void {
        const data: ?*anyopaque = if (len > 0) &b.ctl else null;
        try drv.executeControlTransfer(self.slot_id, request_type, request, value, index, data, len);
    }

    fn vendorOut(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers, request: u8, value: u16, index: u16) !void {
        try self.control(drv, b, 0x40, request, value, index, 0);
    }

    // CP210x: vendor requests to the interface (AN571)
    fn cpOut(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers, request: u8, value: u16, len: u16) !void {
        try self.control(drv, b, 0x41, request, value, self.iface, len);
    }

    /// After SET_CONFIGURATION: the chip readied
    pub fn setUp(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers) !void {
        switch (self.kind) {
            .ftdi => {
                try self.vendorOut(drv, b, 0, 0, self.iface); // reset
                // the latency timer: a part-filled packet after 16 ms:
                self.vendorOut(drv, b, 9, 16, self.iface) catch {};
                try self.setLine(drv, b, 9600, 8, 0, 1);
            },
            .ch34x => {
                self.control(drv, b, 0xC0, 0x5F, 0, 0, 2) catch {};
                self.ch_version = b.ctl[0];
                try self.vendorOut(drv, b, 0xA1, 0, 0); // serial init
                try self.setLine(drv, b, 9600, 8, 0, 1);
            },
            .cdc => try self.setLine(drv, b, 9600, 8, 0, 1),
            .pl2303 => try self.plSetUp(drv, b),
            .cp210x => {
                try self.cpOut(drv, b, 0x00, 1, 0); // IFC_ENABLE
                // SET_FLOW: no handshake, DTR and RTS set by
                // SET_MHS (as programs want them):
                @memset(&b.ctl, 0);
                b.ctl[0] = 0x01;
                b.ctl[4] = 0x40;
                try self.cpOut(drv, b, 0x13, 0, 16);
                try self.setLine(drv, b, 9600, 8, 0, 1);
            },
        }
        self.setLines(drv, b, 0) catch {};
    }

    // PL2303 (as NetBSD's uplcom): its kind from the device
    // descriptor and a status read, then its vendor set-up;
    // the rest as CDC
    fn plSetUp(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers) !void {
        try self.control(drv, b, 0x80, 0x06, 0x0100, 0, 8);
        self.pl = if (b.ctl[4] != 0x02 and b.ctl[7] == 64) .hx else .old;
        if (self.pl == .hx) self.control(drv, b, 0xC0, 0x01, 0x8080, self.iface, 1) catch {
            self.pl = .hxn;
        };
        if (self.pl != .hxn) {
            try self.vendorOut(drv, b, 0x01, 0, self.iface); // reset
            self.vendorOut(drv, b, 0x01, 2, if (self.pl == .hx) 0x44 else 0x24) catch {};
        }
        if (self.pl == .hx) {
            // a value with bit 15: a 1-byte read, else a write:
            const steps = [_][2]u16{
                .{ 0x8484, 0 }, .{ 0x0404, 0 }, .{ 0x8484, 0 }, .{ 0x8383, 0 },
                .{ 0x8484, 0 }, .{ 0x0404, 1 }, .{ 0x8484, 0 }, .{ 0x8383, 0 },
                .{ 0, 1 },      .{ 1, 0 },      .{ 2, 0x44 },
            };
            for (steps) |st| {
                if (st[0] & 0x8000 != 0) {
                    try self.control(drv, b, 0xC0, 0x01, st[0], st[1], 1);
                } else try self.vendorOut(drv, b, 0x01, st[0], st[1]);
            }
        }
        try self.setLine(drv, b, 9600, 8, 0, 1);
    }

    /// Speed and framing: parity 0 none, 1 odd, 2 even, 3 mark,
    /// 4 space; stops 1 or 2
    pub fn setLine(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers, baud: u32, bits: u8, parity: u8, stops: u8) !void {
        const two = stops >= 2;
        switch (self.kind) {
            .ftdi => {
                const div = ftdiDivisor(baud);
                const index: u16 = if (self.iface != 0) @as(u16, @truncate((div >> 8) & 0xFF00)) | self.iface else @truncate(div >> 16);
                try self.vendorOut(drv, b, 3, @truncate(div), index);
                self.ftdi_data = @as(u16, bits) | @as(u16, @min(parity, 4)) << 8 | @as(u16, @intFromBool(two)) << 12;
                try self.vendorOut(drv, b, 4, self.ftdi_data, self.iface);
                try self.vendorOut(drv, b, 2, 0, self.iface); // no flow control
            },
            .cdc, .pl2303 => {
                std.mem.writeInt(u32, b.ctl[0..4], baud, .little);
                b.ctl[4] = if (two) 2 else 0;
                b.ctl[5] = @min(parity, 4);
                b.ctl[6] = bits;
                try self.control(drv, b, 0x21, 0x20, 0, self.iface, 7);
            },
            .ch34x => {
                var lcr: u8 = 0xC0 | (std.math.clamp(bits, 5, 8) - 5);
                if (two) lcr |= 0x04;
                lcr |= switch (parity) {
                    1 => 0x08,
                    2 => 0x18,
                    3 => 0x28,
                    4 => 0x38,
                    else => 0,
                };
                self.ch_lcr = lcr;
                var div = ch34xDivisor(baud);
                if (self.ch_version > 0x27) div |= 0x80; // send short packets
                try self.vendorOut(drv, b, 0x9A, 0x1312, div);
                if (self.ch_version >= 0x30) try self.vendorOut(drv, b, 0x9A, 0x2518, lcr);
            },
            .cp210x => {
                std.mem.writeInt(u32, b.ctl[0..4], baud, .little);
                try self.cpOut(drv, b, 0x1E, 0, 4); // SET_BAUDRATE
                // SET_LINE_CTL: bits, parity, stops (2: two):
                const line = @as(u16, std.math.clamp(bits, 5, 8)) << 8 | @as(u16, @min(parity, 4)) << 4 | @as(u16, if (two) 2 else 0);
                try self.cpOut(drv, b, 0x03, line, 0);
            },
        }
    }

    /// DTR 1, RTS 2
    pub fn setLines(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers, lines: u8) !void {
        const dtr = lines & 1 != 0;
        const rts = lines & 2 != 0;
        switch (self.kind) {
            .ftdi => {
                const v: u16 = 0x0300 | @as(u16, @intFromBool(dtr)) | @as(u16, @intFromBool(rts)) << 1;
                try self.vendorOut(drv, b, 1, v, self.iface);
            },
            .cdc, .pl2303 => try self.control(drv, b, 0x21, 0x22, @intFromBool(dtr) | @as(u16, @intFromBool(rts)) << 1, self.iface, 0),
            .ch34x => {
                const v: u8 = @as(u8, @intFromBool(dtr)) << 5 | @as(u8, @intFromBool(rts)) << 6;
                try self.vendorOut(drv, b, 0xA4, ~v, 0);
            },
            // SET_MHS: both lines, both set (the mask bits):
            .cp210x => try self.cpOut(drv, b, 0x07, 0x0300 | @as(u16, @intFromBool(dtr)) | @as(u16, @intFromBool(rts)) << 1, 0),
        }
    }

    pub fn setBreak(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers, on: bool) !void {
        switch (self.kind) {
            .ftdi => try self.vendorOut(drv, b, 4, self.ftdi_data | @as(u16, @intFromBool(on)) << 14, self.iface),
            .cdc, .pl2303 => try self.control(drv, b, 0x21, 0x23, if (on) 0xFFFF else 0, self.iface, 0),
            .ch34x => {
                try self.control(drv, b, 0xC0, 0x95, 0x1805, 0, 2);
                if (on) {
                    b.ctl[0] &= ~@as(u8, 0x01);
                    b.ctl[1] &= ~@as(u8, 0x40);
                } else {
                    b.ctl[0] |= 0x01;
                    b.ctl[1] |= 0x40;
                }
                try self.vendorOut(drv, b, 0x9A, 0x1805, std.mem.readInt(u16, b.ctl[0..2], .little));
            },
            .cp210x => try self.cpOut(drv, b, 0x05, @intFromBool(on), 0), // SET_BREAK
        }
    }

    /// CTS, DSR, RI, DCD; CDC ones and PL2303 don't say (their
    /// notifications aren't read): CTS and DSR
    pub fn status(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers) u8 {
        switch (self.kind) {
            .ftdi => return self.modem,
            .cdc, .pl2303 => return cts | dsr,
            .ch34x => {
                self.control(drv, b, 0xC0, 0x95, 0x0706, 0, 2) catch return self.modem;
                self.modem = (~b.ctl[0] & 0x0F) << 4;
                return self.modem;
            },
            .cp210x => {
                // GET_MDMSTS: CTS, DSR, RI, DCD, the top bits:
                self.control(drv, b, 0xC1, 0x08, 0, self.iface, 1) catch return self.modem;
                self.modem = b.ctl[0] & 0xF0;
                return self.modem;
            },
        }
    }

    /// What was received and not read, what the chip holds to send
    pub fn purge(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers, rx: bool, tx: bool) void {
        if (rx) self.rx_tail.store(self.rx_head.load(.acquire), .release);
        if (self.kind == .cp210x) {
            // PURGE: receiving bits 1 and 3, sending 0 and 2:
            const v: u16 = (if (rx) @as(u16, 0x0A) else 0) | (if (tx) @as(u16, 0x05) else 0);
            if (v != 0) self.cpOut(drv, b, 0x12, v, 0) catch {};
            return;
        }
        if (self.kind != .ftdi) return;
        if (rx) self.vendorOut(drv, b, 0, 1, self.iface) catch {};
        if (tx) self.vendorOut(drv, b, 0, 2, self.iface) catch {};
    }

    /// A program has it: reads queued, DTR and RTS on
    pub fn start(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers) void {
        self.rx_tail.store(self.rx_head.load(.acquire), .release);
        self.rx_lost = 0;
        self.open = true;
        self.queueRead(drv, b);
    }

    /// Let go: the queued read's bytes are dropped
    pub fn stop(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers) void {
        self.open = false;
        self.setLines(drv, b, 0) catch {};
    }

    pub fn queueRead(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers) void {
        if (!self.open or self.reading) return;
        const len: u16 = @intCast(io_size - io_size % self.in_mps);
        drv.submitInterruptTransfer(self.slot_id, self.in_dci, xhci.virtToPhys(@intFromPtr(&b.in)), len) catch return;
        self.reading = true;
    }

    /// The queued read completed (its bytes left untransferred:
    /// left), or failed (null): the next one queued
    pub fn received(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers, left: ?u32) void {
        self.reading = false;
        defer self.queueRead(drv, b);
        const l = left orelse return;
        if (!self.open) return;
        const asked: u32 = @intCast(io_size - io_size % self.in_mps);
        const n = asked -| l;
        if (self.kind != .ftdi) return self.keep(b, b.in[0..n]);
        // each packet starts with the modem and line status:
        var off: u32 = 0;
        while (off + 2 <= n) : (off += self.in_mps) {
            self.modem = b.in[off] & 0xF0;
            self.keep(b, b.in[off + 2 .. @min(off + self.in_mps, n)]);
        }
    }

    fn keep(self: *UsbSerialDriver, b: *Buffers, data: []const u8) void {
        var head = self.rx_head.load(.monotonic);
        const tail = self.rx_tail.load(.acquire);
        for (data) |c| {
            if (head -% tail >= rx_size) {
                self.rx_lost +%= 1;
                continue;
            }
            b.rx[head % rx_size] = c;
            head +%= 1;
        }
        self.rx_head.store(head, .release);
    }

    pub fn waiting(self: *const UsbSerialDriver) u32 {
        return self.rx_head.load(.acquire) -% self.rx_tail.load(.acquire);
    }

    /// Received bytes into out; how many
    pub fn take(self: *UsbSerialDriver, b: *Buffers, out: []u8) usize {
        var tail = self.rx_tail.load(.monotonic);
        const head = self.rx_head.load(.acquire);
        var n: usize = 0;
        while (n < out.len and tail != head) : (n += 1) {
            out[n] = b.rx[tail % rx_size];
            tail +%= 1;
        }
        self.rx_tail.store(tail, .release);
        return n;
    }

    /// Sent before it returns (all take the bytes as they are)
    pub fn write(self: *UsbSerialDriver, drv: *xhci.XhciDriver, b: *Buffers, data: []const u8) !usize {
        var done: usize = 0;
        while (done < data.len) {
            const n = @min(data.len - done, io_size);
            @memcpy(b.out[0..n], data[done..][0..n]);
            try drv.submitBulkTransfer(self.slot_id, self.out_dci, &b.out, n);
            done += n;
        }
        return done;
    }
};

// FT232BM and later: 3 MHz over a divisor with eighths (its
// fraction coded oddly); 1 and 1.5 are special
fn ftdiDivisor(baud: u32) u32 {
    const frac = [8]u32{ 0, 3, 2, 4, 1, 5, 6, 7 };
    const b = std.math.clamp(baud, 183, 3_000_000);
    const div3 = (48_000_000 / 2 + b / 2) / b; // in eighths
    var div = div3 >> 3 | frac[div3 & 7] << 14;
    if (div == 1) div = 0 else if (div == 0x4001) div = 1;
    return div;
}

// CH34x: 48 MHz through a prescaler (ps, fact) and a divisor
// under 256, as Linux works it out; register 0x13 (0x100 -
// divisor) and 0x12 (prescaler)
fn ch34xDivisor(baud: u32) u16 {
    const clk = 48_000_000;
    const speed = std.math.clamp(baud, 47, 2_000_000);
    var fact: u32 = 1;
    var ps: i32 = 3;
    while (ps >= 0) : (ps -= 1) {
        const min_rate = clk / (clkDiv(ps, 1) * 512);
        if (speed > min_rate) break;
    }
    if (ps < 0) ps = 0;
    var clk_div = clkDiv(ps, fact);
    var div = clk / (clk_div * speed);
    if (div < 9 or div > 255) {
        div /= 2;
        clk_div *= 2;
        fact = 0;
    }
    div = @max(div, 2);
    if (16 * clk / (clk_div * div) -| 16 * speed >= 16 * speed -| 16 * clk / (clk_div * (div + 1))) div += 1;
    if (fact == 1 and div % 2 == 0) {
        div /= 2;
        fact = 0;
    }
    const d: u32 = @min(div, 0xFF);
    return @intCast((0x100 - d) << 8 | fact << 2 | @as(u32, @intCast(ps)));
}

fn clkDiv(ps: i32, fact: u32) u32 {
    return @as(u32, 1) << @intCast(12 - 3 * ps - @as(i32, @intCast(fact)));
}
