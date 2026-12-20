// The Raspberry Pi 4's PCIe host (BCM2711), which the USB ports
// hang on. The firmware has started it and its USB controller
// (which needs a program loaded after each reset): it is used
// as it is.
const pci = @import("../../../drivers/pcie/pci.zig");
const memory = @import("../memory.zig");
const soc = @import("soc.zig");

const window_pci = 0x400C; // the memory window: PCI side, 64 bits
const inbound = 0x4034; // where devices see RAM
const status = 0x4068; // 4: the link, 5: its data layer
const window_cpu = 0x4070; // CPU side: megabytes from bit 4 on
const window_cpu_high = 0x4080;
const config_data = 0x8000;
const config_index = 0x9000;

var base: usize = 0;

pub fn startPci(at: usize) void {
    memory.addDevice(at, 0x9310);
    if (soc.read(at + status) & 0x30 != 0x30) return soc.say("PCIe: no link\n", .{});
    if (soc.read(at + inbound) & 0xFFFF_FFE0 != 0 or soc.read(at + inbound + 4) != 0) return soc.say("PCIe: RAM isn't at 0 for its devices: not used\n", .{});
    base = at;
    const from = @as(u64, soc.read(at + window_pci + 4)) << 32 | soc.read(at + window_pci);
    const to = @as(u64, soc.read(at + window_cpu_high)) << 32 | (soc.read(at + window_cpu) & 0xFFF0) << 16;
    memory.addDevice(to, 64 << 20);
    _ = pci.registerEcamRegion(.{
        .segment = 0,
        .start_bus = 0,
        .end_bus = 1,
        .virtual_base = at,
        .access = .{ .ctx = &base, .read = read, .write = write },
        .memory_offset = to -% from,
    });
}

fn register(bus: u8, slot: u8, func: u8, offset: u16) ?usize {
    if (slot != 0) return null; // one device on each side
    if (bus == 0) return if (func == 0) base + offset else null;
    soc.write(base + config_index, @as(u32, bus) << 20 | @as(u32, func) << 12);
    return base + config_data + offset;
}

fn read(_: *anyopaque, bus: u8, slot: u8, func: u8, offset: u16) u32 {
    return soc.read(register(bus, slot, func, offset) orelse return 0xFFFF_FFFF);
}

fn write(_: *anyopaque, bus: u8, slot: u8, func: u8, offset: u16, value: u32) void {
    soc.write(register(bus, slot, func, offset) orelse return, value);
}
