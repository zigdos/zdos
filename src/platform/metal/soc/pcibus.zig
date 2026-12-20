// The devices behind a PCIe host no firmware set up: bus
// numbers, addresses from the host's memory window, bridges.
const pci = @import("../../../drivers/pcie/pci.zig");

// PCI addresses not given out yet
pub const Window = struct {
    next: u64,
    end: u64,

    // 0: no room
    fn take(self: *Window, size: u64) u32 {
        const start = align_(self.next, size);
        if (start + size > self.end) return 0;
        self.next = start + size;
        return @intCast(start);
    }
};

// The host's region known to pci.zig, its devices given
// addresses: how many buses there are
pub fn addHost(host: pci.EcamRegion, window: Window) ?u8 {
    if (!pci.registerEcamRegion(host)) return null;
    var bus: Bus = .{ .segment = host.segment, .last = 0, .max = host.end_bus, .window = window };
    bus.assign(0);
    var used = host;
    used.end_bus = bus.last;
    _ = pci.registerEcamRegion(used);
    return bus.last + 1;
}

const megabyte = 1 << 20; // what bridges pass on is in these

fn align_(a: u64, to: u64) u64 {
    return (a + to - 1) & ~(to - 1);
}

pub const Bus = struct {
    segment: u16,
    last: u8, // the last bus number given
    max: u8,
    window: Window, // below 4 GiB

    pub fn assign(self: *Bus, bus: u8) void {
        for (0..32) |s| for (0..8) |f| {
            const d: Device = .{ .b = self, .bus = bus, .slot = @intCast(s), .func = @intCast(f) };
            if (d.read(0x00) & 0xFFFF == 0xFFFF) {
                if (f == 0) break;
                continue;
            }
            const kind = d.read(0x0C) >> 16;
            d.write(0x04, 0); // off while its addresses change
            if (kind & 0x7F == 1) self.bridge(d) else {
                d.addresses();
                d.write(0x04, 2); // memory; its driver the rest
            }
            if (f == 0 and kind & 0x80 == 0) break;
        };
    }

    fn bridge(self: *Bus, d: Device) void {
        d.write(0x10, 0);
        d.write(0x14, 0);
        if (self.last == self.max) return;
        self.last += 1;
        const below = self.last;
        d.write(0x18, @as(u32, self.max) << 16 | @as(u32, below) << 8 | d.bus);
        self.window.next = align_(self.window.next, megabyte);
        const start: u32 = @intCast(self.window.next);
        self.assign(below);
        self.window.next = align_(self.window.next, megabyte);
        const end: u32 = @intCast(self.window.next - 1);
        d.write(0x18, @as(u32, self.last) << 16 | @as(u32, below) << 8 | d.bus);
        d.write(0x1C, 0x0000_00FF); // no I/O, no prefetchable window
        d.write(0x24, 0x0000_FFF0);
        d.write(0x20, if (end > start) end & 0xFFF0_0000 | start >> 16 else 0x0000_FFF0);
        d.write(0x04, 6); // memory, and the devices' own DMA
    }
};

const Device = struct {
    b: *Bus,
    bus: u8,
    slot: u8,
    func: u8,

    fn read(d: Device, offset: u16) u32 {
        return pci.pciReadConfigDwordInSegment(d.b.segment, d.bus, d.slot, d.func, offset);
    }

    fn write(d: Device, offset: u16, value: u32) void {
        pci.pciWriteConfigDwordInSegment(d.b.segment, d.bus, d.slot, d.func, offset, value);
    }

    fn addresses(d: Device) void {
        var at: u16 = 0x10;
        while (at < 0x28) : (at += 4) {
            d.write(at, 0xFFFF_FFFF);
            const v = d.read(at);
            const wide = v & 7 == 4;
            if (v == 0 or v & 1 != 0) { // none, or I/O ports
                d.write(at, 0);
                continue;
            }
            d.write(at, d.b.window.take(~(v & 0xFFFF_FFF0) +% 1));
            if (wide) {
                at += 4;
                d.write(at, 0);
            }
        }
    }
};
