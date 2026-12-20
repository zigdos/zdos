// DWMAC.SYS: Synopsys DesignWare's gigabit Ethernet 5.x
// (StarFive JH7110, SpacemiT K3). One ring each way.
// Written after OpenBSD's dwqe.c and if_dwqe_fdt.c.
const drv = @import("drv");
const ether = @import("common/ether.zig");
const rd = ether.rd;
const wr = ether.wr;
const change = ether.change;

pub const zdos_file_version = [4]u8{ 1, 0, 0, 0 };

export const zdos_driver_ids = [_]drv.PciId{ drv.boardId("dwmac"), .{ .vendor = 0, .device = 0 } };

const CONFIG = 0x0000; // receive 0, send 1, full duplex 13, speed 14-15
const FILTER = 0x0008; // all frames 0
const TX_PAUSE = 0x0070;
const RX_PAUSE = 0x0090;
const RX_QUEUES = 0x00A0;
const IRQ_ON = 0x00B4;
const FEATURES = 0x0120; // FIFO sizes 0-4, 6-10, address bits 14-15
const MDIO = 0x0200;
const MDIO_DATA = 0x0204;
const MAC_HIGH = 0x0300;
const MAC_LOW = 0x0304;
const COUNTERS_RX = 0x070C;
const COUNTERS_TX = 0x0710;
const TX_MODE = 0x0D00;
const RX_MODE = 0x0D30;
const BUS = 0x1000; // reset 0
const SYSTEM_BUS = 0x1004;
const CHANNEL = 0x1100;
const TX_CONTROL = 0x1104;
const RX_CONTROL = 0x1108;
const TX_RING = 0x1110; // high, low
const RX_RING = 0x1118;
const TX_END = 0x1120;
const RX_END = 0x1128;
const TX_LENGTH = 0x112C;
const RX_LENGTH = 0x1130;
const CHANNEL_IRQ = 0x1134; // received 6, any of the normal ones 15
const CHANNEL_STATUS = 0x1160;

const Descriptor = extern struct { low: u32, high: u32, control: u32, status: u32 };
const own = 1 << 31;
const first_last = 1 << 29 | 1 << 28;
const tx_count = 64;
const rx_count = 256;
const page_count = 2 + (tx_count + rx_count) * ether.buffer_size / 4096;

const Dwmac = struct {
    base: usize,
    rx_ring: [*]volatile Descriptor,
    tx_ring: [*]volatile Descriptor,
    rx: [*]u8,
    tx: [*]u8,
    rx_next: usize = 0,
    rx_free: usize = 0, // the one descriptor the controller hasn't
    tx_next: usize = 0,
    phy: ether.Phy,
    card: drv.NetCard,
};
var all: [3]Dwmac = undefined;
var started: usize = 0;

const mdio_clock = 4 << 8; // the bus's, 150-250 MHz, / 102

fn phyRead(base: usize, phy: u5, reg: u5) u16 {
    wr(base + MDIO, @as(u32, phy) << 21 | @as(u32, reg) << 16 | mdio_clock | 3 << 2 | 1);
    return if (ether.untilClear(base + MDIO, 1, 20)) @truncate(rd(base + MDIO_DATA)) else 0xFFFF;
}

fn phyWrite(base: usize, phy: u5, reg: u5, v: u16) void {
    wr(base + MDIO_DATA, v);
    wr(base + MDIO, @as(u32, phy) << 21 | @as(u32, reg) << 16 | mdio_clock | 1 << 2 | 1);
    _ = ether.untilClear(base + MDIO, 1, 20);
}

export fn zdos_driver_init(api: *const drv.Api, dev: *const drv.Device) callconv(drv.cc) bool {
    ether.api = api;
    if (started == all.len or !api.map_device(dev.bars[0], dev.bars[1])) return false;
    const base: usize = @intCast(dev.bars[0]);
    const low = rd(base + MAC_LOW);
    const high = rd(base + MAC_HIGH);
    const left: [6]u8 = if (low == 0xFFFF_FFFF) @splat(0) else .{ @truncate(low), @truncate(low >> 8), @truncate(low >> 16), @truncate(low >> 24), @truncate(high), @truncate(high >> 8) };
    const mac = ether.address(dev, left);
    const d = &all[started];
    d.phy = .{ .base = base, .read = phyRead, .write = phyWrite };
    // Its reset needs the PHY's clock: the PHY first
    if (!d.phy.start(dev, "rgmii-id")) {
        ether.log("DWMAC: no PHY\n", .{});
        return false;
    }
    change(base + BUS, 0, 1);
    if (!ether.untilClear(base + BUS, 1, 300)) {
        ether.log("DWMAC: no reset\n", .{});
        return false;
    }
    const pages = api.alloc_pages(page_count) orelse return false;
    const wide = rd(base + FEATURES) >> 14 & 3 != 0;
    if (!wide and @as(u64, @intFromPtr(pages)) + page_count * 4096 > 1 << 32) {
        api.free_pages(pages, page_count);
        return false;
    }
    d.* = .{
        .base = base,
        .rx_ring = @ptrCast(pages),
        .tx_ring = @ptrCast(pages + 4096),
        .rx = pages + 2 * 4096,
        .tx = pages + 2 * 4096 + rx_count * ether.buffer_size,
        .phy = d.phy,
        .card = ether.cardOf(mac, "DesignWare Ethernet", d, .{ .send = send, .receive = receive, .link_up = linkUp }),
    };
    setUp(d, dev, mac, wide);
    started += 1;
    return ether.register(&d.card, dev, control, promiscuous);
}

fn setUp(d: *Dwmac, dev: *const drv.Device, mac: [6]u8, wide: bool) void {
    const base = d.base;
    // Bursts of up to 256, 16 waiting each way
    wr(base + SYSTEM_BUS, 0xF << 24 | 0xF << 16 | 0xF << 4 | 1 << 3 | bit(wide, 11) | bit(ether.has(dev, "snps,aal"), 12) | bit(ether.has(dev, "snps,fixed-burst"), 0));
    change(base + CHANNEL, 0, bit(!ether.has(dev, "snps,no-pbl-x8"), 16));
    change(base + TX_CONTROL, 0x3F << 16, (ether.cell(dev, "snps,txpbl") orelse 8) << 16 | 1 << 4);
    change(base + RX_CONTROL, 0x3F << 16 | 0x3FFF << 1, (ether.cell(dev, "snps,rxpbl") orelse 8) << 16 | ether.buffer_size << 1);
    wr(base + IRQ_ON, 0);
    wr(base + CHANNEL_IRQ, 0);
    wr(base + COUNTERS_RX, 0xFFFF_FFFF);
    wr(base + COUNTERS_TX, 0xFFFF_FFFF);
    wr(base + MAC_HIGH, @as(u32, mac[5]) << 8 | mac[4]);
    wr(base + MAC_LOW, @as(u32, mac[3]) << 24 | @as(u32, mac[2]) << 16 | @as(u32, mac[1]) << 8 | mac[0]);
    wr(base + FILTER, 0); // own address and broadcasts

    const tx_ring = @intFromPtr(d.tx_ring);
    const rx_ring = @intFromPtr(d.rx_ring);
    wr(base + TX_RING, @intCast(tx_ring >> 32));
    wr(base + TX_RING + 4, @truncate(tx_ring));
    wr(base + TX_LENGTH, tx_count - 1);
    wr(base + TX_END, @truncate(tx_ring));
    wr(base + RX_RING, @intCast(rx_ring >> 32));
    wr(base + RX_RING + 4, @truncate(rx_ring));
    wr(base + RX_LENGTH, rx_count - 1);
    for (0..rx_count - 1) |_| give(d);
    change(base + RX_CONTROL, 0, 1);
    change(base + TX_CONTROL, 0, 1);

    // The FIFOs: whole frames, or from a threshold on
    const early = ether.has(dev, "snps,force_thresh_dma_mode");
    const sizes = rd(base + FEATURES);
    const rx_fifo = ether.cell(dev, "rx-fifo-depth") orelse @as(u32, 128) << @intCast(sizes & 0x1F);
    const tx_fifo = ether.cell(dev, "tx-fifo-depth") orelse @as(u32, 128) << @intCast(sizes >> 6 & 0x1F);
    const pause: u32 = if (rx_fifo >= 4096) 1 << 7 | 3 << 14 | 1 << 8 else 0;
    change(base + RX_MODE, 0x3FF << 20 | 0x3F << 14 | 0x3F << 8 | 1 << 7 | 1 << 5 | 3 << 3, (rx_fifo / 256 - 1) << 20 | pause | @as(u32, if (early) 3 << 3 else 1 << 5));
    change(base + TX_MODE, 0x1FF << 16 | 7 << 4 | 3 << 2 | 1 << 1, (tx_fifo / 256 - 1) << 16 | 2 << 2 | @as(u32, if (early) 7 << 4 else 1 << 1));
    change(base + TX_PAUSE, 0, 0xFFFF << 16 | 1 << 1);
    change(base + RX_PAUSE, 0, 1);
    wr(base + RX_QUEUES, 2);
    change(base + CONFIG, 0, 1 << 18 | 1 << 9 | 3);
}

fn bit(on: bool, n: u5) u32 {
    return @as(u32, @intFromBool(on)) << n;
}

// The free descriptor, and its buffer, to the controller
fn give(d: *Dwmac) void {
    const at = @intFromPtr(d.rx) + d.rx_free * ether.buffer_size;
    const r = &d.rx_ring[d.rx_free];
    r.low = @truncate(at);
    r.high = @intCast(at >> 32);
    r.control = 0;
    ether.barrier();
    r.status = own | 1 << 30 | 1 << 24;
    d.rx_free = (d.rx_free + 1) % rx_count;
    wr(d.base + RX_END, @truncate(@intFromPtr(&d.rx_ring[d.rx_free])));
}

fn send(ctx: ?*anyopaque, frame: [*]const u8, len: usize) callconv(drv.cc) bool {
    const d: *Dwmac = @ptrCast(@alignCast(ctx.?));
    if (len == 0 or len > ether.frame_max) return false;
    const next = (d.tx_next + 1) % tx_count;
    if (d.tx_ring[next].status & own != 0) return false; // one stays free
    const buffer = d.tx + d.tx_next * ether.buffer_size;
    const n = ether.fill(buffer, frame[0..len]);
    const t = &d.tx_ring[d.tx_next];
    t.low = @truncate(@intFromPtr(buffer));
    t.high = @intCast(@intFromPtr(buffer) >> 32);
    t.control = n;
    ether.barrier();
    t.status = own | first_last | n;
    d.tx_next = next;
    wr(d.base + TX_END, @truncate(@intFromPtr(&d.tx_ring[next])));
    return true;
}

fn receive(ctx: ?*anyopaque, buf: [*]u8, max: usize) callconv(drv.cc) isize {
    const d: *Dwmac = @ptrCast(@alignCast(ctx.?));
    while (d.rx_next != d.rx_free) {
        const status = d.rx_ring[d.rx_next].status;
        if (status & own != 0) break;
        ether.barrier();
        const whole = status & 0x7FFF; // with the CRC
        const good = status & first_last == first_last and status & (1 << 15 | 1 << 30) == 0 and whole > 14 + 4 and whole - 4 <= max;
        if (good) @memcpy(buf[0 .. whole - 4], d.rx[d.rx_next * ether.buffer_size ..][0 .. whole - 4]);
        d.rx_next = (d.rx_next + 1) % rx_count;
        give(d);
        if (good) return @intCast(whole - 4);
    }
    return -1;
}

fn linkUp(ctx: ?*anyopaque) callconv(drv.cc) bool {
    const d: *Dwmac = @ptrCast(@alignCast(ctx.?));
    if (d.phy.look() and d.phy.link.up) {
        const speed: u32 = switch (d.phy.link.speed) {
            1000 => 0,
            100 => 3 << 14,
            else => 2 << 14,
        };
        change(d.base + CONFIG, 3 << 14 | 1 << 13, speed | bit(d.phy.link.full, 13));
    }
    return d.phy.link.up;
}

// Received frames interrupt; the cause stays until cleared,
// masked or not
fn control(ctx: ?*anyopaque, op: u32) callconv(drv.cc) bool {
    const d: *const Dwmac = @ptrCast(@alignCast(ctx.?));
    switch (op) {
        drv.NetIrq.enable, drv.NetIrq.rearm => wr(d.base + CHANNEL_IRQ, 1 << 15 | 1 << 6),
        drv.NetIrq.disable => wr(d.base + CHANNEL_IRQ, 0),
        drv.NetIrq.ack => {
            const came = rd(d.base + CHANNEL_STATUS) & (1 << 15 | 1 << 6);
            if (came == 0) return false;
            wr(d.base + CHANNEL_IRQ, 0);
            wr(d.base + CHANNEL_STATUS, came);
        },
        else => return false,
    }
    return true;
}

fn promiscuous(ctx: ?*anyopaque) callconv(drv.cc) bool {
    const d: *const Dwmac = @ptrCast(@alignCast(ctx.?));
    wr(d.base + FILTER, 1);
    return true;
}
