// PCI devices for .SYS drivers; the firmware keeps the rest
const std = @import("std");
const uefi = std.os.uefi;
const builtin = @import("builtin");
const pci = @import("../../drivers/pcie/pci.zig");

// EFI_PCI_IO_PROTOCOL
const PciIo = extern struct {
    const Config = *const fn (*const PciIo, width: u32, offset: u32, count: usize, buf: *u32) callconv(uefi.cc) uefi.Status;

    before: [6]*const anyopaque,
    read: Config,
    write: Config,
    between: [6]*const anyopaque,
    getLocation: *const fn (*const PciIo, segment: *usize, bus: *usize, slot: *usize, func: *usize) callconv(uefi.cc) uefi.Status,

    const guid align(8) = uefi.Guid{
        .time_low = 0x4cf5b200,
        .time_mid = 0x68b8,
        .time_high_and_version = 0x4ca5,
        .clock_seq_high_and_reserved = 0x9e,
        .clock_seq_low = 0xec,
        .node = [_]u8{ 0xb2, 0x3e, 0x3f, 0x50, 0x02, 0x9a },
    };
};
const width_32 = 2;

const Taken = struct { io: *const PciIo, bus: u8, slot: u8, func: u8 };
var taken: [16]Taken = undefined;
var count: usize = 0;

// virtio-9p, transitional and modern
fn ours(id: u32) bool {
    return id == 0x1009_1AF4 or id == 0x1049_1AF4;
}

pub fn scan(callback: *const fn (device: pci.PciDeviceLocation) void) void {
    const bs = uefi.system_table.boot_services.?;
    var n: usize = 0;
    var handles: [*]uefi.Handle = undefined;
    if (bs.locateHandleBuffer(.by_protocol, &PciIo.guid, null, &n, &handles) != .success) return;
    defer _ = bs.freePool(@ptrCast(handles));
    count = 0;
    for (handles[0..n]) |h| {
        var ptr: ?*anyopaque = null;
        if (bs.handleProtocol(h, &PciIo.guid, &ptr) != .success) continue;
        const io: *const PciIo = @ptrCast(@alignCast(ptr.?));
        var id: u32 = 0;
        if (io.read(io, width_32, 0, 1, &id) != .success or !ours(id) or count == taken.len) continue;
        var at: [4]usize = undefined;
        if (io.getLocation(io, &at[0], &at[1], &at[2], &at[3]) != .success or at[0] != 0) continue;
        taken[count] = .{ .io = io, .bus = @intCast(at[1]), .slot = @intCast(at[2]), .func = @intCast(at[3]) };
        count += 1;
    }
    if (count == 0) return;
    // x86 has ports for the configuration space:
    if (comptime !builtin.cpu.arch.isX86()) {
        _ = pci.registerEcamRegion(.{ .start_bus = 0, .end_bus = 255, .virtual_base = 1, .access = .{ .ctx = @ptrCast(&taken), .read = read, .write = write } });
    }
    for (taken[0..count]) |t| {
        callback(pci.makeDevice(0, t.bus, t.slot, t.func, pci.pciReadConfigDword(t.bus, t.slot, t.func, 0)));
    }
}

fn find(bus: u8, slot: u8, func: u8) ?*const PciIo {
    for (taken[0..count]) |t| {
        if (t.bus == bus and t.slot == slot and t.func == func) return t.io;
    }
    return null;
}

fn read(_: *anyopaque, bus: u8, slot: u8, func: u8, offset: u16) u32 {
    var v: u32 = 0xFFFF_FFFF;
    const io = find(bus, slot, func) orelse return v;
    if (io.read(io, width_32, offset, 1, &v) != .success) return 0xFFFF_FFFF;
    return v;
}

fn write(_: *anyopaque, bus: u8, slot: u8, func: u8, offset: u16, value: u32) void {
    var v = value;
    const io = find(bus, slot, func) orelse return;
    _ = io.write(io, width_32, offset, 1, &v);
}
