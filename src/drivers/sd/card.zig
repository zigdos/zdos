//! SD and eMMC cards on any host controller (Host): start,
//! 512-byte sectors. The CPU copies the data: no DMA, so any
//! memory will do. High speed (50 MHz), 3.3 V timings.

pub const Error = error{ Timeout, Failed, NoCard };

pub const Response = enum { none, short, short_busy, long, short_no_crc };

pub const Command = struct {
    index: u6,
    arg: u32 = 0,
    kind: Response = .short,
    // The card's answer: r[0] (short), or 128 bits, r[3] the top
    r: [4]u32 = @splat(0),
    // Blocks of `block` bytes, to the card (write) or from it
    data: []u8 = &.{},
    write: bool = false,
    block: u32 = 512,

    pub fn blocks(self: *const Command) u32 {
        return @intCast(self.data.len / self.block);
    }
};

// A controller (sdhci.zig, dwmmc.zig, sunxi.zig)
pub const Host = struct {
    ctx: *anyopaque,
    run: *const fn (ctx: *anyopaque, c: *Command) Error!void,
    clock: *const fn (ctx: *anyopaque, hz: u32) Error!void,
    width: *const fn (ctx: *anyopaque, bits: u8) void,
    max_width: u8 = 4,
};

// Waits: set by the OS; a longer one may sleep
pub var delayUs: *const fn (us: u32) void = undefined;
pub var nap: ?*const fn () void = null; // about a millisecond

// Polls done(ctx) for up to ms: closely at first, then napping
pub fn waitFor(ctx: anytype, comptime done: fn (@TypeOf(ctx)) bool, ms: u32) Error!void {
    for (0..2000) |_| {
        if (done(ctx)) return;
        delayUs(1);
    }
    for (0..ms) |_| {
        if (done(ctx)) return;
        if (nap) |f| f() else delayUs(1000);
    }
    return error.Timeout;
}

const ready_bit = 1 << 31; // ACMD41 / CMD1: started
const high_capacity = 1 << 30; // addresses are sectors
const volts = 0x00FF_8000; // 2.7-3.6 V

pub const Card = struct {
    host: Host,
    rca: u32 = 0, // its address on the bus, in the upper half
    by_sector: bool = false,
    emmc: bool = false,
    sectors: u64 = 0,
    read_only: bool = false,
    id: [4]u32 = @splat(0),

    fn send(self: *Card, index: u6, arg: u32, kind: Response) Error!Command {
        var c: Command = .{ .index = index, .arg = arg, .kind = kind };
        try self.host.run(self.host.ctx, &c);
        return c;
    }

    // An application command of SD cards
    fn sendApp(self: *Card, index: u6, arg: u32, kind: Response) Error!Command {
        _ = try self.send(55, self.rca, .short);
        return self.send(index, arg, kind);
    }

    pub fn start(self: *Card) Error!void {
        try self.host.clock(self.host.ctx, 400_000);
        self.host.width(self.host.ctx, 1);
        delayUs(1000);
        _ = self.send(0, 0, .none) catch return error.NoCard;
        delayUs(1000);
        // Version 2 answers with the pattern sent
        const v2 = if (self.send(8, 0x1AA, .short)) |c| c.r[0] & 0xFFF == 0x1AA else |_| false;
        self.startSd(v2) catch {
            self.rca = 0;
            try self.startEmmc();
        };
        self.id = (try self.send(2, 0, .long)).r;
        if (self.emmc) {
            self.rca = 1 << 16;
            _ = try self.send(3, self.rca, .short);
        } else self.rca = (try self.send(3, 0, .short)).r[0] & 0xFFFF_0000;
        const csd = (try self.send(9, self.rca, .long)).r;
        self.read_only = field(csd, 12, 2) != 0;
        self.sectors = sizeOf(csd);
        _ = try self.send(7, self.rca, .short_busy);
        if (self.emmc) try self.speedUpEmmc() else try self.speedUpSd();
        if (!self.by_sector) _ = try self.send(16, 512, .short);
    }

    fn startSd(self: *Card, v2: bool) Error!void {
        for (0..100) |_| {
            const c = try self.sendApp(41, volts | @as(u32, if (v2) high_capacity else 0), .short_no_crc);
            if (c.r[0] & ready_bit != 0) {
                self.by_sector = c.r[0] & high_capacity != 0;
                return;
            }
            delayUs(10_000);
        }
        return error.Timeout;
    }

    fn startEmmc(self: *Card) Error!void {
        _ = self.send(0, 0, .none) catch return error.NoCard;
        for (0..100) |_| {
            const c = self.send(1, volts | high_capacity, .short_no_crc) catch return error.NoCard;
            if (c.r[0] & ready_bit != 0) {
                self.by_sector = c.r[0] & high_capacity != 0;
                self.emmc = true;
                return;
            }
            delayUs(10_000);
        }
        return error.Timeout;
    }

    // 4 bits wide; 50 MHz if CMD6 switches to it (function
    // group 1, in the low four bits of its byte 16)
    fn speedUpSd(self: *Card) Error!void {
        _ = try self.sendApp(6, 2, .short);
        self.host.width(self.host.ctx, 4);
        try self.host.clock(self.host.ctx, 25_000_000);
        var status: [64]u8 align(8) = undefined;
        var c: Command = .{ .index = 6, .arg = 0x80FF_FFF1, .data = &status, .block = 64 };
        self.host.run(self.host.ctx, &c) catch return; // before version 1.10
        if (status[16] & 0xF != 1) return;
        delayUs(10);
        try self.host.clock(self.host.ctx, 50_000_000);
    }

    // High speed (EXT_CSD 185) and the widest bus (183)
    fn speedUpEmmc(self: *Card) Error!void {
        try self.host.clock(self.host.ctx, 25_000_000);
        var ext: [512]u8 align(8) = undefined;
        var c: Command = .{ .index = 8, .data = &ext };
        try self.host.run(self.host.ctx, &c);
        const n = @import("std").mem.readInt(u32, ext[212..216], .little);
        if (self.by_sector and n != 0) self.sectors = n;
        if (try self.set(185, 1)) try self.host.clock(self.host.ctx, 50_000_000);
        const wide = self.host.max_width;
        if (wide >= 4 and try self.set(183, if (wide == 8) 2 else 1)) self.host.width(self.host.ctx, wide);
    }

    // CMD6 of eMMC: a byte of EXT_CSD; false: refused
    fn set(self: *Card, byte: u32, value: u32) Error!bool {
        _ = try self.send(6, 3 << 24 | byte << 16 | value << 8, .short_busy);
        return try self.settled() & 1 << 7 == 0; // SWITCH_ERROR
    }

    // The card's status once it can take data again
    fn settled(self: *Card) Error!u32 {
        for (0..1000) |i| {
            const s = (try self.send(13, self.rca, .short)).r[0];
            if (s & 1 << 8 != 0 and s >> 9 & 0xF != 7) return s; // ready, not programming
            if (i > 20) if (nap) |f| {
                f();
                continue;
            };
            delayUs(if (i > 20) 1000 else 50);
        }
        return error.Timeout;
    }

    // `buf` whole sectors
    pub fn transfer(self: *Card, sector: u64, buf: []u8, write: bool) Error!void {
        const many = buf.len > 512;
        var c: Command = .{
            .index = if (write) (if (many) 25 else 24) else if (many) 18 else 17,
            .arg = @truncate(if (self.by_sector) sector else sector * 512),
            .data = buf,
            .write = write,
        };
        const r = self.host.run(self.host.ctx, &c);
        // The end of many, or of a failed one
        if (many or r == error.Failed) _ = self.send(12, 0, .short_busy) catch {};
        try r;
        if (write and try self.settled() & 0xFDF9_0008 != 0) return error.Failed; // its error bits
    }
};

// Bits of a 128-bit answer, numbered as in the standard
fn field(r: [4]u32, low: u7, bits: u6) u32 {
    const all = @as(u128, r[3]) << 96 | @as(u128, r[2]) << 64 | @as(u128, r[1]) << 32 | r[0];
    return @truncate(all >> low & (@as(u128, 1) << bits) - 1);
}

fn sizeOf(csd: [4]u32) u64 {
    if (field(csd, 126, 2) == 1) return (@as(u64, field(csd, 48, 22)) + 1) * 1024; // SD version 2
    const unit = @as(u64, 1) << @intCast(field(csd, 47, 3) + 2 + field(csd, 80, 4));
    return (@as(u64, field(csd, 62, 12)) + 1) * unit / 512;
}
