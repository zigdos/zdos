//! Synopsys DesignWare's SD host controller, in many chips
//! (StarFive JH7110). Written after OpenBSD's dwmmc.c.

const mmio = @import("../../arch/mmio.zig");
const card = @import("card.zig");
const Error = card.Error;

const r_control = 0x00; // resets 0-2, DMA 5 and 25
const r_power = 0x04;
const r_divider = 0x08;
const r_source = 0x0C;
const r_clock_on = 0x10;
const r_timeout = 0x14;
const r_width = 0x18; // 4 bits: 0, 8 bits: 16
const r_block = 0x1C;
const r_bytes = 0x20;
const r_irq_mask = 0x24;
const r_argument = 0x28;
const r_command = 0x2C;
const r_response = 0x30;
const r_status = 0x44;
const r_state = 0x48; // the card busy 9, words in the FIFO 17-29
const r_watermarks = 0x4C;
const r_config = 0x70; // the FIFO's width 7-9
const r_fifo = 0x200;

const s_error = 1 << 1 | 1 << 6 | 1 << 7 | 1 << 11 | 1 << 12 | 1 << 13 | 1 << 15;
const s_timeout = 1 << 8 | 1 << 9 | 1 << 10;
const s_done = 1 << 2;
const s_over = 1 << 3;

pub const DwMmc = struct {
    base: usize,
    base_clock: u32, // Hz
    max_width: u8 = 4,
    depth: u32 = 0, // words in the FIFO; 0: from its watermark
    wide: bool = false, // words of 64 bits

    fn read(self: *const DwMmc, reg: usize) u32 {
        return mmio.read32(self.base + reg);
    }

    fn write(self: *const DwMmc, reg: usize, v: u32) void {
        mmio.write32(self.base + reg, v);
    }

    pub fn init(self: *DwMmc) Error!card.Host {
        self.wide = switch (self.read(r_config) >> 7 & 7) {
            1 => false,
            2 => true,
            else => return error.Failed,
        };
        if (self.depth == 0) self.depth = (self.read(r_watermarks) >> 16 & 0xFFF) + 1;
        try self.reset(7);
        self.write(r_power, 1);
        self.write(r_irq_mask, 0);
        self.write(r_status, 0xFFFF_FFFF);
        self.write(r_timeout, 0xFFFF_FFFF);
        self.write(r_watermarks, 2 << 28 | (self.depth / 2 - 1) << 16 | self.depth / 2);
        return .{ .ctx = self, .run = run, .clock = clock, .width = width, .max_width = self.max_width };
    }

    // which: 1 the controller, 2 its FIFO, 4 its DMA
    fn reset(self: *const DwMmc, which: u32) Error!void {
        self.write(r_control, self.read(r_control) & ~@as(u32, 1 << 25 | 1 << 5) | which);
        try self.wait(r_control, which, 0, 500);
    }

    // Until none of the bits (want 0) or any of them is set
    fn wait(self: *const DwMmc, reg: usize, bits: u32, want: u1, ms: u32) Error!void {
        const W = struct {
            h: *const DwMmc,
            reg: usize,
            bits: u32,
            want: u1,
            fn over(w: @This()) bool {
                return @intFromBool(w.h.read(w.reg) & w.bits != 0) == w.want;
            }
        };
        return card.waitFor(W{ .h = self, .reg = reg, .bits = bits, .want = want }, W.over, ms);
    }

    fn clock(ctx: *anyopaque, hz: u32) Error!void {
        const self: *DwMmc = @ptrCast(@alignCast(ctx));
        self.write(r_clock_on, 0);
        try self.takeClock();
        self.write(r_source, 0);
        // Divides by 2n (0: by 1)
        self.write(r_divider, if (self.base_clock <= hz) 0 else @min((self.base_clock + 2 * hz - 1) / (2 * hz), 255));
        try self.takeClock();
        self.write(r_clock_on, 1);
        try self.takeClock();
        card.delayUs(1000);
    }

    // The clock's registers count from this command on
    fn takeClock(self: *const DwMmc) Error!void {
        self.write(r_command, 1 << 31 | 1 << 21 | 1 << 13);
        try self.wait(r_command, 1 << 31, 0, 100);
    }

    fn width(ctx: *anyopaque, bits: u8) void {
        const self: *DwMmc = @ptrCast(@alignCast(ctx));
        self.write(r_width, switch (bits) {
            8 => 1 << 16,
            4 => 1,
            else => 0,
        });
    }

    fn run(ctx: *anyopaque, c: *card.Command) Error!void {
        const self: *DwMmc = @ptrCast(@alignCast(ctx));
        self.issue(c) catch |err| {
            self.reset(2) catch {};
            return err;
        };
    }

    fn issue(self: *DwMmc, c: *card.Command) Error!void {
        if (c.index != 12) try self.wait(r_state, 1 << 9, 0, 1000);
        var flags: u32 = 1 << 31 | 1 << 29; // start, signals held
        switch (c.kind) {
            .none => {},
            .long => flags |= 1 << 6 | 1 << 7 | 1 << 8,
            .short, .short_busy => flags |= 1 << 6 | 1 << 8,
            .short_no_crc => flags |= 1 << 6,
        }
        if (c.index == 0) flags |= 1 << 15; // 80 clocks first
        if (c.index == 12) flags |= 1 << 14 else if (c.index != 13) flags |= 1 << 13;
        if (c.data.len != 0) {
            try self.reset(2);
            self.write(r_block, c.block);
            self.write(r_bytes, @intCast(c.data.len));
            flags |= 1 << 9 | @as(u32, if (c.write) 1 << 10 else 0);
        }
        self.write(r_status, 0xFFFF_FFFF);
        self.write(r_argument, c.arg);
        self.write(r_command, flags | c.index);
        try self.wait(r_status, s_done | s_error | s_timeout, 1, 200);
        try self.check();
        if (c.kind == .long) {
            for (&c.r, 0..) |*r, i| r.* = self.read(r_response + 4 * i);
        } else if (c.kind != .none) c.r[0] = self.read(r_response);
        if (c.data.len != 0) {
            try self.copy(c);
            try self.wait(r_status, s_over | s_error | s_timeout, 1, 1000);
            try self.check();
        }
        if (c.kind == .short_busy) try self.wait(r_state, 1 << 9, 0, 1000);
    }

    fn check(self: *const DwMmc) Error!void {
        const s = self.read(r_status);
        if (s & s_timeout != 0) return error.Timeout;
        if (s & s_error != 0) return error.Failed;
    }

    fn copy(self: *const DwMmc, c: *card.Command) Error!void {
        const Room = struct {
            h: *const DwMmc,
            write: bool,
            fn words(w: @This()) u32 {
                const held = w.h.read(r_state) >> 17 & 0x1FFF;
                return if (w.write) w.h.depth -| held else held;
            }
            fn some(w: @This()) bool {
                return w.words() != 0 or w.h.read(r_status) & (s_error | s_timeout) != 0;
            }
        };
        const room: Room = .{ .h = self, .write = c.write };
        const step: usize = if (self.wide) 8 else 4;
        const fifo = self.base + r_fifo;
        var at: usize = 0;
        while (at < c.data.len) {
            try card.waitFor(room, Room.some, 1000);
            try self.check();
            var n = room.words();
            while (n != 0 and at < c.data.len) : (n -= 1) {
                if (self.wide) {
                    const w: *align(1) u64 = @ptrCast(c.data[at..][0..8]);
                    const port: *volatile u64 = @ptrFromInt(fifo);
                    if (c.write) port.* = w.* else w.* = port.*;
                } else {
                    const w: *align(1) u32 = @ptrCast(c.data[at..][0..4]);
                    if (c.write) mmio.write32(fifo, w.*) else w.* = mmio.read32(fifo);
                }
                at += step;
            }
        }
    }
};
