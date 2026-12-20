//! Allwinner's SD host controller (D1; from the A31 on alike).
//! Written after OpenBSD's sximmc.c and sxiccmu.c.

const mmio = @import("../../arch/mmio.zig");
const card = @import("card.zig");
const Error = card.Error;

const r_control = 0x00; // resets 0-2, the CPU at the FIFO 31
const r_clock = 0x04; // on 16
const r_timeout = 0x08;
const r_width = 0x0C;
const r_block = 0x10;
const r_bytes = 0x14;
const r_command = 0x18;
const r_argument = 0x1C;
const r_response = 0x20;
const r_irq_mask = 0x30;
const r_status = 0x38;
const r_state = 0x3C; // the FIFO empty 2, full 3, the card busy 9
const r_fifo = 0x200;

const s_error = 1 << 1 | 1 << 6 | 1 << 7 | 1 << 11 | 1 << 12 | 1 << 13 | 1 << 15;
const s_timeout = 1 << 8 | 1 << 9;
const s_done = 1 << 2;
const s_over = 1 << 3;

pub const SunxiMmc = struct {
    base: usize,
    module_clock: usize, // its register: 24 MHz / 2^(8-9) / (0-3 plus 1)

    fn read(self: *const SunxiMmc, reg: usize) u32 {
        return mmio.read32(self.base + reg);
    }

    fn write(self: *const SunxiMmc, reg: usize, v: u32) void {
        mmio.write32(self.base + reg, v);
    }

    pub fn init(self: *SunxiMmc) Error!card.Host {
        mmio.write32(self.module_clock, 1 << 31);
        try self.reset(7);
        self.write(r_timeout, 0xFFFF_FFFF);
        self.write(r_irq_mask, 0);
        return .{ .ctx = self, .run = run, .clock = clock, .width = width };
    }

    fn reset(self: *const SunxiMmc, which: u32) Error!void {
        self.write(r_control, self.read(r_control) | 1 << 31 | which);
        try self.wait(r_control, which, 0, 100);
    }

    // Until none of the bits (want 0) or any of them is set
    fn wait(self: *const SunxiMmc, reg: usize, bits: u32, want: u1, ms: u32) Error!void {
        const W = struct {
            h: *const SunxiMmc,
            reg: usize,
            bits: u32,
            want: u1,
            fn over(w: @This()) bool {
                return @intFromBool(w.h.read(w.reg) & w.bits != 0) == w.want;
            }
        };
        return card.waitFor(W{ .h = self, .reg = reg, .bits = bits, .want = want }, W.over, ms);
    }

    // 400 kHz, or the crystal's 24 MHz
    fn clock(ctx: *anyopaque, hz: u32) Error!void {
        const self: *SunxiMmc = @ptrCast(@alignCast(ctx));
        self.write(r_clock, 0);
        try self.takeClock();
        mmio.write32(self.module_clock, if (hz < 24_000_000) 1 << 31 | 2 << 8 | 14 else 1 << 31);
        card.delayUs(1000);
        self.write(r_clock, 1 << 16);
        try self.takeClock();
        card.delayUs(1000);
    }

    fn takeClock(self: *const SunxiMmc) Error!void {
        self.write(r_command, 1 << 31 | 1 << 21 | 1 << 13);
        try self.wait(r_command, 1 << 31, 0, 100);
    }

    fn width(ctx: *anyopaque, bits: u8) void {
        const self: *SunxiMmc = @ptrCast(@alignCast(ctx));
        self.write(r_width, bits / 4); // 0, 1, 2
    }

    fn run(ctx: *anyopaque, c: *card.Command) Error!void {
        const self: *SunxiMmc = @ptrCast(@alignCast(ctx));
        self.issue(c) catch |err| {
            self.reset(7) catch {};
            self.takeClock() catch {};
            return err;
        };
    }

    fn issue(self: *SunxiMmc, c: *card.Command) Error!void {
        if (c.index != 12) try self.wait(r_state, 1 << 9, 0, 1000);
        var flags: u32 = 1 << 31;
        switch (c.kind) {
            .none => {},
            .long => flags |= 1 << 6 | 1 << 7 | 1 << 8,
            .short, .short_busy => flags |= 1 << 6 | 1 << 8,
            .short_no_crc => flags |= 1 << 6,
        }
        if (c.index == 0) flags |= 1 << 15; // 80 clocks first
        if (c.index == 12) flags |= 1 << 14;
        if (c.data.len != 0) {
            try self.reset(2);
            self.write(r_block, c.block);
            self.write(r_bytes, @intCast(c.data.len));
            flags |= 1 << 9 | 1 << 13 | @as(u32, if (c.write) 1 << 10 else 0);
        }
        self.write(r_status, 0xFFFF_FFFF);
        self.write(r_argument, c.arg);
        self.write(r_command, flags | c.index);
        try self.wait(r_status, s_done | s_error | s_timeout, 1, 200);
        try self.check();
        var at: usize = 0;
        while (at < c.data.len) : (at += 4) {
            if (self.read(r_state) & @as(u32, if (c.write) 1 << 3 else 1 << 2) != 0) {
                self.wait(r_state, if (c.write) 1 << 3 else 1 << 2, 0, 500) catch |err| {
                    try self.check();
                    return err;
                };
            }
            const w: *align(1) u32 = @ptrCast(c.data[at..][0..4]);
            if (c.write) self.write(r_fifo, w.*) else w.* = self.read(r_fifo);
        }
        if (c.data.len != 0) {
            try self.wait(r_status, s_over | s_error | s_timeout, 1, 1000);
            try self.check();
        }
        if (c.kind == .short_busy) try self.wait(r_state, 1 << 9, 0, 1000);
        if (c.kind == .long) {
            for (&c.r, 0..) |*r, i| r.* = self.read(r_response + 4 * i);
        } else if (c.kind != .none) c.r[0] = self.read(r_response);
    }

    fn check(self: *const SunxiMmc) Error!void {
        const s = self.read(r_status);
        if (s & s_timeout != 0) return error.Timeout;
        if (s & s_error != 0) return error.Failed;
    }
};
