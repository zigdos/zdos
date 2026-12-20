// K1EMAC.SYS: the gigabit Ethernet of SpacemiT's K1 (Banana Pi
// F3, Milk-V Jupiter, Orange Pi RV2). One ring each way.
// Written after OpenBSD's if_smte.c.
const drv = @import("drv");
const ether = @import("common/ether.zig");
const rd = ether.rd;
const wr = ether.wr;
const change = ether.change;

pub const zdos_file_version = [4]u8{ 1, 0, 0, 0 };

export const zdos_driver_ids = [_]drv.PciId{ drv.boardId("k1emac"), .{ .vendor = 0, .device = 0 } };

const DMA_CONFIG = 0x000; // reset 0, bursts of 16 5, strict 17, 64-bit bus 18
const DMA_CONTROL = 0x004; // send 0, receive 1
const DMA_STATUS = 0x008; // received 4, a frame missed 7
const DMA_IRQ_ON = 0x00C;
const TX_AUTO = 0x010;
const TX_POLL = 0x014;
const RX_POLL = 0x018;
const TX_RING = 0x01C;
const RX_RING = 0x020;
const CONTROL = 0x100; // speed 0-1, full duplex 2
const SEND = 0x104; // on 0, retries 3
const RECEIVE = 0x108; // on 0, whole frames 3
const LONGEST = 0x10C;
const TX_JABBER = 0x110;
const RX_JABBER = 0x114;
const FILTER = 0x118; // own address 0, all frames 8
const MAC = 0x120; // two bytes each in three
const HASHES = 0x150;
const MDIO = 0x1A0; // PHY 0-4, register 5-9, read 10, start 15
const MDIO_DATA = 0x1A4;
const TX_ALMOST_FULL = 0x1C0;
const TX_START = 0x1C4;
const RX_START = 0x1C8;
const IRQ_ON = 0x1E4;

const Descriptor = extern struct { status: u32, control: u32, buffer: u32, second: u32 };
const own = 1 << 31;
const ring_end = 1 << 26;
const tx_count = 64;
const rx_count = 256;
const page_count = 2 + (tx_count + rx_count) * ether.buffer_size / 4096;

const Emac = struct {
    base: usize,
    rx_ring: [*]volatile Descriptor,
    tx_ring: [*]volatile Descriptor,
    rx: [*]u8,
    tx: [*]u8,
    rx_next: usize = 0,
    tx_next: usize = 0,
    phy: ether.Phy,
    card: drv.NetCard,
};
var all: [2]Emac = undefined;
var started: usize = 0;

fn mdio(base: usize, phy: u5, reg: u5, v: u16, read: u32) bool {
    wr(base + MDIO_DATA, v);
    wr(base + MDIO, 1 << 15 | read | @as(u32, reg) << 5 | phy);
    return ether.untilClear(base + MDIO, 1 << 15, 10);
}

fn phyRead(base: usize, phy: u5, reg: u5) u16 {
    return if (mdio(base, phy, reg, 0, 1 << 10)) @truncate(rd(base + MDIO_DATA)) else 0xFFFF;
}

fn phyWrite(base: usize, phy: u5, reg: u5, v: u16) void {
    _ = mdio(base, phy, reg, v, 0);
}

export fn zdos_driver_init(api: *const drv.Api, dev: *const drv.Device) callconv(drv.cc) bool {
    ether.api = api;
    if (started == all.len or !api.map_device(dev.bars[0], dev.bars[1])) return false;
    const base: usize = @intCast(dev.bars[0]);
    var left: [6]u8 = undefined;
    for (0..3) |i| {
        const v = rd(base + MAC + 4 * i);
        left[2 * i] = @truncate(v);
        left[2 * i + 1] = @truncate(v >> 8);
    }
    const mac = ether.address(dev, left);
    for ([_]usize{ IRQ_ON, DMA_IRQ_ON, SEND, RECEIVE, DMA_CONTROL }) |r| wr(base + r, 0);
    wr(base + DMA_CONFIG, 1);
    api.delay_us(10_000);
    wr(base + DMA_CONFIG, 0);
    api.delay_us(10_000);
    wr(base + DMA_CONFIG, 1 << 18 | 1 << 17 | 0x10 << 1);

    const e = &all[started];
    e.phy = .{ .base = base, .read = phyRead, .write = phyWrite };
    if (!e.phy.start(dev, "rgmii-id")) {
        ether.log("K1EMAC: no PHY\n", .{});
        return false;
    }
    const pages = api.alloc_pages(page_count) orelse return false; // below 2 GiB
    e.* = .{
        .base = base,
        .rx_ring = @ptrCast(pages),
        .tx_ring = @ptrCast(pages + 4096),
        .rx = pages + 2 * 4096,
        .tx = pages + 2 * 4096 + rx_count * ether.buffer_size,
        .phy = e.phy,
        .card = ether.cardOf(mac, "SpacemiT K1 Ethernet", e, .{ .send = send, .receive = receive, .link_up = linkUp }),
    };
    setUp(e, mac);
    started += 1;
    return ether.register(&e.card, dev, control, promiscuous);
}

fn setUp(e: *Emac, mac: [6]u8) void {
    const base = e.base;
    for (0..3) |i| wr(base + MAC + 4 * i, @as(u32, mac[2 * i + 1]) << 8 | mac[2 * i]);
    wr(base + FILTER, 1);
    for (0..4) |i| wr(base + HASHES + 4 * i, 0);
    wr(base + TX_ALMOST_FULL, 0x1F8);
    wr(base + TX_START, 1518);
    wr(base + RX_START, 12);
    wr(base + LONGEST, 1518);
    wr(base + TX_JABBER, 1536);
    wr(base + RX_JABBER, 1536);
    for (0..rx_count) |i| give(e, i);
    wr(base + TX_RING, @intCast(@intFromPtr(e.tx_ring)));
    wr(base + RX_RING, @intCast(@intFromPtr(e.rx_ring)));
    change(base + SEND, 7 << 4, 1 << 3 | 1);
    change(base + RECEIVE, 0, 1 << 3 | 1);
    wr(base + TX_AUTO, 0);
    change(base + DMA_CONTROL, 0, 3);
}

fn give(e: *Emac, i: usize) void {
    const r = &e.rx_ring[i];
    r.buffer = @intCast(@intFromPtr(e.rx) + i * ether.buffer_size);
    r.control = ether.buffer_size | @as(u32, if (i == rx_count - 1) ring_end else 0);
    ether.barrier();
    r.status = own;
}

fn send(ctx: ?*anyopaque, frame: [*]const u8, len: usize) callconv(drv.cc) bool {
    const e: *Emac = @ptrCast(@alignCast(ctx.?));
    const i = e.tx_next;
    const t = &e.tx_ring[i];
    if (len == 0 or len > ether.frame_max or t.status & own != 0) return false;
    const buffer = e.tx + i * ether.buffer_size;
    const n = ether.fill(buffer, frame[0..len]);
    t.buffer = @intCast(@intFromPtr(buffer));
    t.control = n | 1 << 30 | 1 << 29 | @as(u32, if (i == tx_count - 1) ring_end else 0);
    ether.barrier();
    t.status = own;
    e.tx_next = (i + 1) % tx_count;
    wr(e.base + TX_POLL, 1);
    return true;
}

fn receive(ctx: ?*anyopaque, buf: [*]u8, max: usize) callconv(drv.cc) isize {
    const e: *Emac = @ptrCast(@alignCast(ctx.?));
    while (true) {
        const i = e.rx_next;
        const status = e.rx_ring[i].status;
        if (status & own != 0) return -1;
        ether.barrier();
        const whole = status & 0x3FFF; // with the CRC
        const good = status & (1 << 15 | 0xF << 20) == 0 and whole > 14 + 4 and whole - 4 <= max;
        if (good) @memcpy(buf[0 .. whole - 4], e.rx[i * ether.buffer_size ..][0 .. whole - 4]);
        give(e, i);
        e.rx_next = (i + 1) % rx_count;
        wr(e.base + RX_POLL, 1); // it may have run out of buffers
        if (good) return @intCast(whole - 4);
    }
}

fn linkUp(ctx: ?*anyopaque) callconv(drv.cc) bool {
    const e: *Emac = @ptrCast(@alignCast(ctx.?));
    if (e.phy.look() and e.phy.link.up) {
        const speed: u32 = switch (e.phy.link.speed) {
            1000 => 2,
            100 => 1,
            else => 0,
        };
        change(e.base + CONTROL, 7, speed | @as(u32, if (e.phy.link.full) 1 << 2 else 0));
    }
    return e.phy.link.up;
}

// Received frames interrupt; the cause stays until cleared,
// masked or not
fn control(ctx: ?*anyopaque, op: u32) callconv(drv.cc) bool {
    const e: *const Emac = @ptrCast(@alignCast(ctx.?));
    switch (op) {
        drv.NetIrq.enable, drv.NetIrq.rearm => wr(e.base + DMA_IRQ_ON, 1 << 7 | 1 << 4),
        drv.NetIrq.disable => wr(e.base + DMA_IRQ_ON, 0),
        drv.NetIrq.ack => {
            const came = rd(e.base + DMA_STATUS) & (1 << 7 | 1 << 4);
            if (came == 0) return false;
            wr(e.base + DMA_IRQ_ON, 0);
            wr(e.base + DMA_STATUS, came);
        },
        else => return false,
    }
    return true;
}

fn promiscuous(ctx: ?*anyopaque) callconv(drv.cc) bool {
    const e: *const Emac = @ptrCast(@alignCast(ctx.?));
    change(e.base + FILTER, 0, 1 << 8);
    return true;
}
