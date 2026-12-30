// virtio 1.x over PCI: registers and polled queues
const std = @import("std");
const drv = @import("drv");
const mmio = @import("mmio.zig");

pub const Desc = extern struct { addr: u64, len: u32, flags: u16, next: u16 };
pub const desc_next = 1;
pub const desc_write = 2; // the device writes it

// Two pages: descriptors, then the rings
pub const Queue = struct {
    mem: [*]align(4096) u8 = undefined,
    size: u16 = 0,
    index: u16 = 0,
    notify: usize = 0,
    offered: u16 = 0,
    taken: u16 = 0,
    told: u16 = 0, // offered at the last ring()

    pub fn descs(q: *const Queue) [*]volatile Desc {
        return @ptrCast(q.mem);
    }

    fn avail(q: *const Queue) usize {
        return @intFromPtr(q.mem) + 4096;
    }

    pub fn used(q: *const Queue) usize {
        return @intFromPtr(q.mem) + 4096 + 1024;
    }

    pub fn offer(q: *Queue, head: u16) void {
        mmio.write16(q.avail() + 4 + @as(usize, q.offered % q.size) * 2, head);
        q.offered +%= 1;
        mmio.barrier();
        mmio.write16(q.avail() + 2, q.offered);
    }

    pub fn ring(q: *Queue) void {
        q.told = q.offered;
        mmio.barrier();
        if (mmio.read16(q.used()) & 1 == 0) mmio.write16(q.notify, q.index);
    }

    pub fn take(q: *Queue) ?u16 {
        if (mmio.read16(q.used() + 2) == q.taken) return null;
        mmio.barrier();
        const id = mmio.read32(q.used() + 4 + @as(usize, q.taken % q.size) * 8);
        q.taken +%= 1;
        return @truncate(id);
    }
};

pub const Device = struct {
    common: usize = 0,
    config: usize = 0,
    notify: usize = 0,
    notify_mul: u32 = 0,
    features: u32 = 0, // the low 32 agreed on

    fn cap(d: *Device, api: *const drv.Api, dev: *const drv.Device, at: u16) bool {
        const head = api.pci_read(dev, at);
        if (head & 0xFF != 9) return true;
        const kind = head >> 24;
        const bar = api.pci_read(dev, at + 4) & 0xFF;
        if (bar > 5 or kind < 1 or kind > 4) return true;
        const base = dev.bars[bar];
        if (base == 0 or base & 1 != 0) return true;
        const first = base + api.pci_read(dev, at + 8);
        const len = api.pci_read(dev, at + 12);
        if (len == 0) return true;
        const from = first & ~@as(u64, 4095);
        if (!api.map_device(from, std.mem.alignForward(u64, first + len, 4096) - from)) return false;
        const p: usize = @intCast(first);
        switch (kind) {
            1 => d.common = p,
            2 => {
                d.notify = p;
                d.notify_mul = api.pci_read(dev, at + 16);
            },
            4 => d.config = p,
            else => {},
        }
        return true;
    }

    // Reset and features; the queues and ready follow
    pub fn start(d: *Device, api: *const drv.Api, dev: *const drv.Device, wanted: u32) bool {
        d.* = .{};
        api.pci_enable(dev);
        var at: u16 = @truncate(api.pci_read(dev, 0x34) & 0xFC);
        var n: u32 = 0;
        while (at >= 0x40 and n < 48) : (n += 1) {
            if (!d.cap(api, dev, at)) return false;
            at = @truncate(api.pci_read(dev, at) >> 8 & 0xFC);
        }
        if (d.common == 0 or d.notify == 0 or d.config == 0) return false;

        mmio.write8(d.common + 0x14, 0);
        n = 0;
        while (mmio.read8(d.common + 0x14) != 0) : (n += 1) {
            if (n == 1000) return false;
            api.delay_us(100);
        }
        mmio.write8(d.common + 0x14, 1);
        mmio.write8(d.common + 0x14, 3);
        mmio.write32(d.common, 0);
        d.features = mmio.read32(d.common + 4) & wanted;
        mmio.write32(d.common, 1);
        // VERSION_1, and ACCESS_PLATFORM if offered:
        const high = mmio.read32(d.common + 4) & 3;
        if (high & 1 == 0) return false;
        mmio.write32(d.common + 8, 0);
        mmio.write32(d.common + 12, d.features);
        mmio.write32(d.common + 8, 1);
        mmio.write32(d.common + 12, high);
        mmio.write8(d.common + 0x14, 11);
        if (mmio.read8(d.common + 0x14) & 8 == 0) return false;
        mmio.write16(d.common + 0x10, 0xFFFF);
        return true;
    }

    // At most 128 entries
    pub fn addQueue(d: *const Device, api: *const drv.Api, q: *Queue, index: u16) bool {
        q.* = .{ .mem = api.alloc_pages(2) orelse return false, .index = index };
        mmio.write16(d.common + 0x16, index);
        const offered = mmio.read16(d.common + 0x18);
        if (offered < 16) return false;
        q.size = @as(u16, 1) << std.math.log2_int(u16, @min(offered, 128));
        mmio.write16(d.common + 0x18, q.size);
        mmio.write16(d.common + 0x1A, 0xFFFF);
        // No interrupts:
        mmio.write16(q.avail(), 1);
        q.notify = d.notify + @as(usize, mmio.read16(d.common + 0x1E)) * d.notify_mul;
        write64(d.common + 0x20, @intFromPtr(q.mem));
        write64(d.common + 0x28, q.avail());
        write64(d.common + 0x30, q.used());
        mmio.write16(d.common + 0x1C, 1);
        return true;
    }

    pub fn ready(d: *const Device) void {
        mmio.write8(d.common + 0x14, 15);
    }

    pub fn stop(d: *const Device) void {
        if (d.common != 0) mmio.write8(d.common + 0x14, 0);
    }
};

fn write64(at: usize, v: u64) void {
    mmio.write32(at, @truncate(v));
    mmio.write32(at + 4, @truncate(v >> 32));
}
