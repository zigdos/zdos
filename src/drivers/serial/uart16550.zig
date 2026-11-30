// A 16550 UART at I/O ports: the PC's COM1-4 (x86: BIOS,
// metal). Polled, or its interrupt through buffered.zig.
const std = @import("std");
const port = @import("../../arch/x86_port.zig");

// REGISTERS
const data = 0; // transmit / receive
const ier = 1; // interrupt enable: bit 0 received, bit 1 room to send
const iir = 2; // interrupt identification (read) / FIFO control (write)
const lcr = 3; // line control: bit 7 DLAB, the divisor follows
const mcr = 4; // modem control: DTR, RTS, OUT2
const lsr = 5; // line status: bit 0 data ready, bit 5 room to send
const scratch = 7;

// MCR: DTR, RTS; OUT2 gates the IRQ line on PCs
const mcr_lines = 0x03;
const mcr_out2 = 0x08;

pub const Uart = struct {
    base: u16,

    pub const fifo_size = 16;

    // One answering at base (its scratch register keeps what
    // is written): 115200 baud, 8 bits, no parity, 1 stop bit,
    // FIFOs on, interrupts off
    pub fn probe(base: u16) ?Uart {
        for ([_]u8{ 0x5A, 0xA5 }) |v| {
            port.outb(base + scratch, v);
            if (port.inb(base + scratch) != v) return null;
        }
        port.outb(base + ier, 0x00);
        port.outb(base + lcr, 0x80);
        port.outb(base + data, 0x01); // divisor 1: 115200 baud
        port.outb(base + ier, 0x00);
        port.outb(base + lcr, 0x03);
        port.outb(base + iir, 0xC7); // FIFOs on and cleared
        port.outb(base + mcr, mcr_lines);
        return .{ .base = base };
    }

    pub fn canSend(u: Uart) bool {
        return port.inb(u.base + lsr) & 0x20 != 0;
    }

    pub fn send(u: Uart, c: u8) void {
        port.outb(u.base + data, c);
    }

    pub fn putPolled(u: Uart, c: u8) void {
        while (!u.canSend()) std.atomic.spinLoopHint();
        u.send(c);
    }

    // A received byte, if one is waiting
    pub fn received(u: Uart) ?u8 {
        if (port.inb(u.base + lsr) & 0x01 == 0) return null;
        return port.inb(u.base + data);
    }

    // OUT2 on for good: the UART drives its line (low while
    // nothing is pending), a gated one could float
    pub fn connectLine(u: Uart) void {
        port.outb(u.base + mcr, mcr_lines | mcr_out2);
    }

    // Enabling "room to send" while the FIFO is empty raises the
    // interrupt at once
    pub fn setInterrupts(u: Uart, rx: bool, tx: bool) void {
        port.outb(u.base + ier, @as(u8, @intFromBool(rx)) | @as(u8, @intFromBool(tx)) << 1);
    }

    // Whether it raises its interrupt now
    pub fn pending(u: Uart) bool {
        return port.inb(u.base + iir) & 0x01 == 0;
    }

    // A PROGRAM'S PORT (kernel/comports.zig): speed and framing,
    // the modem's lines

    pub const Parity = enum(u8) { none, odd, even, mark, space };

    // The speed (divisor of 115200, 50 at least) and framing: 5 to
    // 8 data bits, stop bits 1 or 2 (2 with 5 bits: 1.5)
    pub fn setLine(u: Uart, baud: u32, data_bits: u8, parity: Parity, two_stops: bool) void {
        const div: u16 = @intCast(std.math.clamp(115200 / @max(baud, 50), 1, 0xFFFF));
        var l: u8 = @intCast(std.math.clamp(data_bits, 5, 8) - 5);
        if (two_stops) l |= 0x04;
        l |= switch (parity) {
            .none => 0x00,
            .odd => 0x08,
            .even => 0x18,
            .mark => 0x28,
            .space => 0x38,
        };
        const was_ier = port.inb(u.base + ier);
        port.outb(u.base + lcr, 0x80 | l);
        port.outb(u.base + data, @truncate(div));
        port.outb(u.base + ier, @truncate(div >> 8));
        port.outb(u.base + lcr, l);
        port.outb(u.base + ier, was_ier);
    }

    // DTR (bit 0), RTS (bit 1); OUT2 kept on (the line driven)
    pub fn setLines(u: Uart, lines: u8) void {
        port.outb(u.base + mcr, (lines & mcr_lines) | mcr_out2);
    }

    // The modem's status lines: CTS 0x10, DSR 0x20, RI 0x40, DCD 0x80
    pub fn status(u: Uart) u8 {
        return port.inb(u.base + 6) & 0xF0;
    }

    // A break on the line (TX held low), or not
    pub fn setBreak(u: Uart, on: bool) void {
        const l = port.inb(u.base + lcr);
        port.outb(u.base + lcr, if (on) l | 0x40 else l & ~@as(u8, 0x40));
    }

    // The FIFOs emptied
    pub fn clearFifos(u: Uart, rx: bool, tx: bool) void {
        port.outb(u.base + iir, 0xC1 | @as(u8, @intFromBool(rx)) << 1 | @as(u8, @intFromBool(tx)) << 2);
    }
};
