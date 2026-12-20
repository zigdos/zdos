// GENET.SYS: Broadcom's GENET v5, the Raspberry Pi 4's gigabit
// Ethernet. One ring each way (16, the default one), whose
// descriptors are in the controller.
// Written after OpenBSD's bcmgenet.c.
const drv = @import("drv");
const ether = @import("common/ether.zig");
const rd = ether.rd;
const wr = ether.wr;
const change = ether.change;

pub const zdos_file_version = [4]u8{ 1, 0, 0, 0 };

export const zdos_driver_ids = [_]drv.PciId{ drv.boardId("genet"), .{ .vendor = 0, .device = 0 } };

const PORT = 0x004;
const FLUSH = 0x008;
const RGMII = 0x08C; // link 4, its own signals off 5, on 6, no delay 16
const IRQ_STATUS = 0x200; // frames received 13
const IRQ_CLEAR = 0x208;
const IRQ_MASK = 0x210;
const IRQ_UNMASK = 0x214;
const RBUF = 0x300; // frames start 2 bytes in: 1
const TBUF_SIZE = 0x3B4;
const COMMAND = 0x808; // send 0, receive 1, speed 2-3, all frames 4, reset 13, loop 15
const MAC0 = 0x80C;
const MAC1 = 0x810;
const LONGEST = 0x814;
const TX_FLUSH = 0xB34;
const COUNTERS = 0xD80;
const MDIO = 0xE14;
const FILTER = 0xE50; // 17 addresses, bit 16 the first
const FILTERS = 0xE54;

const RX = 0x2000; // descriptors: status, address; then the rings
const TX = 0x4000;
const ring = 0xC00 + 0x40 * 16;
const CONFIG = 0x1040; // which rings
const CONTROL = 0x1044; // on 0, ring n 1 + n
const BURST = 0x104C;

const count = 256; // descriptors each way
const first_last = 1 << 14 | 1 << 13;

const Genet = struct {
    base: usize,
    rx: [*]u8,
    tx: [*]u8,
    taken: u16 = 0, // frames, as the controller counts
    sent: u16 = 0,
    phy: ether.Phy,
    card: drv.NetCard,
};
var one: Genet = undefined;

fn mdio(base: usize, v: u32) u32 {
    wr(base + MDIO, v | 1 << 29);
    return if (ether.untilClear(base + MDIO, 1 << 29, 10)) rd(base + MDIO) else 0xFFFF;
}

fn phyRead(base: usize, phy: u5, reg: u5) u16 {
    return @truncate(mdio(base, 1 << 27 | @as(u32, phy) << 21 | @as(u32, reg) << 16));
}

fn phyWrite(base: usize, phy: u5, reg: u5, v: u16) void {
    _ = mdio(base, 1 << 26 | @as(u32, phy) << 21 | @as(u32, reg) << 16 | v);
}

export fn zdos_driver_init(api: *const drv.Api, dev: *const drv.Device) callconv(drv.cc) bool {
    ether.api = api;
    if (!api.map_device(dev.bars[0], dev.bars[1])) return false;
    const base: usize = @intCast(dev.bars[0]);
    const high = rd(base + MAC0);
    const low = rd(base + MAC1);
    const mac = ether.address(dev, .{ @truncate(high >> 24), @truncate(high >> 16), @truncate(high >> 8), @truncate(high), @truncate(low >> 8), @truncate(low) });
    const pages = api.alloc_pages(2 * count * ether.buffer_size / 4096) orelse return false;
    stop(base);
    wr(base + PORT, 3); // a gigabit PHY outside
    one = .{
        .base = base,
        .rx = pages,
        .tx = pages + count * ether.buffer_size,
        .phy = .{ .base = base, .read = phyRead, .write = phyWrite },
        .card = ether.cardOf(mac, "Broadcom GENET", &one, .{ .send = send, .receive = receive, .link_up = linkUp }),
    };
    if (!one.phy.start(dev, "rgmii-rxid")) {
        api.free_pages(pages, 2 * count * ether.buffer_size / 4096);
        ether.log("GENET: no PHY\n", .{});
        return false;
    }
    const delayed = ether.property(dev, "phy-mode", &mode) orelse "rgmii-rxid";
    change(base + RGMII, 1 << 16 | 1 << 5, @as(u32, if (delayed.len == 6) 1 << 16 else 0) | 1 << 6); // "rgmii" and its 0
    address(base, mac);
    startRings(&one);
    change(base + COMMAND, 0, 3);
    return ether.register(&one.card, dev, control, promiscuous);
}
var mode: [16]u8 = undefined;

// The controller as after power-on, whatever the firmware did
fn stop(base: usize) void {
    change(base + COMMAND, 1 << 1, 0);
    change(base + RX + CONTROL, 1 << 17 | 1, 0);
    change(base + TX + CONTROL, 1 << 17 | 1, 0);
    wr(base + TX_FLUSH, 1);
    ether.api.delay_us(10);
    wr(base + TX_FLUSH, 0);
    wr(base + IRQ_MASK, 0xFFFF_FFFF);
    change(base + FLUSH, 0, 1 << 1);
    ether.api.delay_us(10);
    wr(base + FLUSH, 0);
    ether.api.delay_us(10);
    wr(base + COMMAND, 0);
    wr(base + COMMAND, 1 << 15 | 1 << 13);
    ether.api.delay_us(10);
    wr(base + COMMAND, 0);
    wr(base + COUNTERS, 7);
    wr(base + COUNTERS, 0);
    wr(base + LONGEST, 1536);
    change(base + RBUF, 0, 1 << 1);
    wr(base + TBUF_SIZE, 1);
}

// Own address and broadcasts
fn address(base: usize, mac: [6]u8) void {
    const all: [6]u8 = @splat(0xFF);
    wr(base + MAC0, word(mac[0..4]));
    wr(base + MAC1, @as(u32, mac[4]) << 8 | mac[5]);
    for ([_][6]u8{ all, mac }, 0..) |a, i| {
        wr(base + FILTERS + 8 * i, @as(u32, a[0]) << 8 | a[1]);
        wr(base + FILTERS + 8 * i + 4, word(a[2..6]));
    }
    wr(base + FILTER, 3 << 15);
}

fn word(b: *const [4]u8) u32 {
    return @byteSwap(@as(u32, @bitCast(b.*)));
}

fn startRings(g: *Genet) void {
    for (0..count) |i| {
        const at = @intFromPtr(g.rx) + i * ether.buffer_size;
        wr(g.base + RX + 12 * i + 4, @truncate(at));
        wr(g.base + RX + 12 * i + 8, @intCast(at >> 32));
    }
    // Both alike but for the order of the indexes: 8 the
    // controller's, 12 ZDOS's. Its own may not take a 0:
    // whatever it reads is where both begin.
    for ([_]usize{ RX, TX }, [_]*u16{ &g.taken, &g.sent }) |side, mine| {
        const r = g.base + side + ring;
        wr(g.base + side + BURST, 8);
        wr(r + 8, 0);
        const begin: u16 = @truncate(rd(r + 8));
        mine.* = begin;
        const at = @as(u32, begin % count) * 3; // in words
        wr(r + 12, begin);
        wr(r, at);
        wr(r + 4, 0);
        wr(r + 0x10, count << 16 | ether.buffer_size);
        wr(r + 0x14, 0);
        wr(r + 0x18, 0);
        wr(r + 0x1C, count * 3 - 1);
        wr(r + 0x20, 0);
        wr(r + 0x24, 1); // an interrupt each
        wr(r + 0x28, if (side == TX) 0 else 5 << 16 | count >> 4);
        wr(r + 0x2C, at);
        wr(r + 0x30, 0);
        wr(g.base + side + CONFIG, 1 << 16);
        change(g.base + side + CONTROL, 0, 1 << 17 | 1);
    }
}

fn send(ctx: ?*anyopaque, frame: [*]const u8, len: usize) callconv(drv.cc) bool {
    const g: *Genet = @ptrCast(@alignCast(ctx.?));
    if (len == 0 or len > ether.frame_max) return false;
    const done: u16 = @truncate(rd(g.base + TX + ring + 8));
    if (g.sent -% done >= count - 1) return false;
    const i: usize = g.sent % count;
    const buffer = g.tx + i * ether.buffer_size;
    const n = ether.fill(buffer, frame[0..len]);
    const d = g.base + TX + 12 * i;
    wr(d + 4, @truncate(@intFromPtr(buffer)));
    wr(d + 8, @intCast(@intFromPtr(buffer) >> 32));
    wr(d, n << 16 | first_last | 0x3F << 7 | 1 << 6); // with a CRC
    g.sent +%= 1;
    wr(g.base + TX + ring + 12, g.sent);
    return true;
}

fn receive(ctx: ?*anyopaque, buf: [*]u8, max: usize) callconv(drv.cc) isize {
    const g: *Genet = @ptrCast(@alignCast(ctx.?));
    while (@as(u16, @truncate(rd(g.base + RX + ring + 8))) != g.taken) {
        const i: usize = g.taken % count;
        const status = rd(g.base + RX + 12 * i);
        const whole = status >> 16 & 0xFFF;
        const good = status & first_last == first_last and status & 0x1F == 0 and whole > 2 + 14 and whole - 2 <= max;
        if (good) @memcpy(buf[0 .. whole - 2], g.rx[i * ether.buffer_size + 2 ..][0 .. whole - 2]);
        g.taken +%= 1;
        wr(g.base + RX + ring + 12, g.taken);
        if (good) return @intCast(whole - 2);
    }
    return -1;
}

fn linkUp(ctx: ?*anyopaque) callconv(drv.cc) bool {
    const g: *Genet = @ptrCast(@alignCast(ctx.?));
    if (g.phy.look() and g.phy.link.up) {
        change(g.base + RGMII, 1 << 5, 1 << 4 | 1 << 6);
        change(g.base + COMMAND, 3 << 2, @as(u32, switch (g.phy.link.speed) {
            1000 => 2,
            100 => 1,
            else => 0,
        }) << 2);
    }
    return g.phy.link.up;
}

// Received frames interrupt; the cause stays until cleared,
// masked or not
fn control(ctx: ?*anyopaque, op: u32) callconv(drv.cc) bool {
    const g: *const Genet = @ptrCast(@alignCast(ctx.?));
    switch (op) {
        drv.NetIrq.enable, drv.NetIrq.rearm => wr(g.base + IRQ_UNMASK, 1 << 13),
        drv.NetIrq.disable => wr(g.base + IRQ_MASK, 1 << 13),
        drv.NetIrq.ack => {
            const came = rd(g.base + IRQ_STATUS) & 1 << 13;
            if (came == 0) return false;
            wr(g.base + IRQ_MASK, 1 << 13);
            wr(g.base + IRQ_CLEAR, came);
        },
        else => return false,
    }
    return true;
}

fn promiscuous(ctx: ?*anyopaque) callconv(drv.cc) bool {
    const g: *const Genet = @ptrCast(@alignCast(ctx.?));
    change(g.base + COMMAND, 0, 1 << 4);
    wr(g.base + FILTER, 0);
    return true;
}
