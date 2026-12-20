//! SD host controllers of the standard kind (SDHCI), on PCI and
//! in many chips. Registers are used as 32-bit words only, as
//! some chips need.

const mmio = @import("../../arch/mmio.zig");
const card = @import("card.zig");
const Error = card.Error;

const r_block = 0x04; // size, count << 16
const r_argument = 0x08;
const r_command = 0x0C; // transfer mode, command << 16
const r_response = 0x10;
const r_data = 0x20;
const r_state = 0x24;
const r_control = 0x28; // bus, power << 8
const r_clock = 0x2C; // clock, timeout << 16, reset << 24
const r_status = 0x30;
const r_enable = 0x34;
const r_signal = 0x38;
const r_control2 = 0x3C; // its upper half
const r_capabilities = 0x40;
const r_version = 0xFC; // its upper half

const s_done = 1 << 0;
const s_transferred = 1 << 1;
const s_write_ready = 1 << 4;
const s_read_ready = 1 << 5;
const s_error = 1 << 15;
const s_timeout = 1 << 16;

pub const Sdhci = struct {
    base: usize,
    base_clock: u32 = 0, // Hz; 0: from its capabilities
    // As the firmware left it: no full reset (chips with
    // settings of their own in the controller)
    keep: bool = false,
    max_width: u8 = 4,
    status: u32 = 0,

    fn read(self: *const Sdhci, reg: usize) u32 {
        return mmio.read32(self.base + reg);
    }

    fn write(self: *const Sdhci, reg: usize, v: u32) void {
        mmio.write32(self.base + reg, v);
    }

    fn change(self: *const Sdhci, reg: usize, clear: u32, set: u32) void {
        self.write(reg, self.read(reg) & ~clear | set);
    }

    pub fn init(self: *Sdhci) Error!card.Host {
        if (self.read(r_capabilities) == 0xFFFF_FFFF) return error.NoCard;
        try self.reset(if (self.keep) 6 else 1);
        if (self.base_clock == 0) {
            const mask: u32 = if (self.version() >= 2) 0xFF else 0x3F;
            self.base_clock = (self.read(r_capabilities) >> 8 & mask) * 1_000_000;
            if (self.base_clock == 0) return error.Failed;
        }
        // Firmware's fast modes off (its 1.8 V signals, bit 19, stay)
        if (self.version() >= 2) self.change(r_control2, 1 << 31 | 1 << 23 | 1 << 22 | 7 << 16, 0);
        self.change(r_control, 0xFF, 0);
        if (self.read(r_control) & 1 << 8 == 0) self.change(r_control, 0xF << 8, 0xF << 8); // 3.3 V
        self.write(r_enable, 0x00FF_00FF);
        self.write(r_signal, 0);
        card.delayUs(10_000);
        return .{ .ctx = self, .run = run, .clock = clock, .width = width, .max_width = self.max_width };
    }

    fn version(self: *const Sdhci) u32 {
        return self.read(r_version) >> 16 & 0xFF;
    }

    // which: 1 all, 2 the command line, 4 the data lines
    fn reset(self: *Sdhci, which: u32) Error!void {
        self.change(r_clock, 0, which << 24);
        try card.waitFor(@as(*const Sdhci, self), struct {
            fn f(h: *const Sdhci) bool {
                return h.read(r_clock) >> 24 & 7 == 0;
            }
        }.f, 100);
    }

    fn clock(ctx: *anyopaque, hz: u32) Error!void {
        const self: *Sdhci = @ptrCast(@alignCast(ctx));
        self.change(r_clock, 1 << 2, 0); // the card's clock off
        var n: u32 = 0; // divides by 2n (0: by 1)
        if (self.base_clock > hz) n = (self.base_clock + 2 * hz - 1) / (2 * hz);
        if (self.version() >= 2) n = @min(n, 1023) else {
            var p: u32 = 1; // powers of two only
            while (p < n and p < 128) p *= 2;
            n = if (n == 0) 0 else p;
        }
        self.change(r_clock, 0x000F_FFE5, 0xE << 16 | (n & 0xFF) << 8 | n >> 8 << 6 | 1);
        try card.waitFor(@as(*const Sdhci, self), struct {
            fn f(h: *const Sdhci) bool {
                return h.read(r_clock) & 2 != 0; // stable
            }
        }.f, 100);
        self.change(r_control, 1 << 2, if (hz > 25_000_000) 1 << 2 else 0); // high speed
        self.change(r_clock, 0, 1 << 2);
        card.delayUs(1000);
    }

    fn width(ctx: *anyopaque, bits: u8) void {
        const self: *Sdhci = @ptrCast(@alignCast(ctx));
        self.change(r_control, 1 << 1 | 1 << 5, switch (bits) {
            8 => 1 << 5,
            4 => 1 << 1,
            else => 0,
        });
    }

    fn run(ctx: *anyopaque, c: *card.Command) Error!void {
        const self: *Sdhci = @ptrCast(@alignCast(ctx));
        self.issue(c) catch |err| {
            self.reset(6) catch {};
            return err;
        };
    }

    fn issue(self: *Sdhci, c: *card.Command) Error!void {
        // The lines free (an abort may go over busy data lines)
        const busy_mask: u32 = if (c.index == 12) 1 else 3;
        try card.waitFor(Busy{ .h = self, .mask = busy_mask }, Busy.over, 500);
        self.status = 0;
        self.write(r_status, 0xFFFF_FFFF);
        var mode: u32 = switch (c.kind) {
            .none => 0,
            .long => 1 << 16 | 1 << 19,
            .short => 2 << 16 | 1 << 19 | 1 << 20,
            .short_busy => 3 << 16 | 1 << 19 | 1 << 20,
            .short_no_crc => 2 << 16,
        };
        if (c.index == 12) mode |= 3 << 22; // an abort
        if (c.data.len != 0) {
            const n = c.blocks();
            self.write(r_block, n << 16 | c.block);
            mode |= 1 << 21;
            if (n > 1) mode |= 1 << 5 | 1 << 1; // many, counted
            if (!c.write) mode |= 1 << 4;
        }
        self.write(r_argument, c.arg);
        self.write(r_command, @as(u32, c.index) << 24 | mode);
        try self.until(s_done, 100);
        if (c.kind == .long) {
            // Without its check byte: moved up to the standard's bits
            var below: u32 = 0;
            for (&c.r, 0..) |*r, i| {
                const v = self.read(r_response + 4 * i);
                r.* = v << 8 | below;
                below = v >> 24;
            }
        } else if (c.kind != .none) c.r[0] = self.read(r_response);
        var at: usize = 0;
        while (at < c.data.len) : (at += c.block) {
            try self.until(if (c.write) s_write_ready else s_read_ready, 1000);
            const words: []align(1) u32 = @ptrCast(c.data[at..][0..c.block]);
            for (words) |*w| {
                if (c.write) self.write(r_data, w.*) else w.* = self.read(r_data);
            }
        }
        if (c.data.len != 0 or c.kind == .short_busy) try self.until(s_transferred, 1000);
    }

    // Until the controller raised `bit`, which ends
    fn until(self: *Sdhci, bit: u32, ms: u32) Error!void {
        const Wait = struct {
            h: *Sdhci,
            bit: u32,
            fn over(w: @This()) bool {
                const s = w.h.read(r_status);
                w.h.write(r_status, s);
                w.h.status |= s;
                return w.h.status & (w.bit | s_error) != 0;
            }
        };
        try card.waitFor(Wait{ .h = self, .bit = bit }, Wait.over, ms);
        if (self.status & s_error != 0) return if (self.status & s_timeout != 0) error.Timeout else error.Failed;
        self.status &= ~bit;
    }

    const Busy = struct {
        h: *const Sdhci,
        mask: u32,
        fn over(w: @This()) bool {
            return w.h.read(r_state) & w.mask == 0;
        }
    };
};
