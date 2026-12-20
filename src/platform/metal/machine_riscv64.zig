// The RISC-V machine as its firmware describes it: the harts,
// their interrupt pages, and the CPU's extensions from ACPI
// (MADT, RHCT), or all of it from the device tree. The tree
// also gives what ACPI leaves out: PCIe configuration space
// and the serial port. Copied, as ZDOS reuses the memory.
//   MADT 0x18  hart: flags at 4, hart ID at 8, IMSIC page at 24
//   MADT 0x19  IMSIC: interrupt numbers per hart at 8
//   RHCT 0     ISA string: length at 6, text at 8
const std = @import("std");
const uefi = std.os.uefi;
const acpi = @import("acpi.zig");
const fdt = @import("fdt.zig");
const cache = @import("../../arch/cache.zig");
const memory = @import("memory.zig");
const plic = @import("plic.zig");
const soc = @import("soc/soc.zig");
const vector = @import("../vector_riscv64.zig");
const sbi = @import("../../arch/sbi.zig");
const max_cores = @import("smp.zig").max_cores;

// imsic: where devices write the hart's interrupts (0: nowhere)
pub const Hart = struct { id: u64, imsic: u64 = 0, controller: u32 = 0 };

var list: [max_cores]Hart = undefined;
var count: usize = 0;
pub var boot_hart: u64 = 0;

// IMSIC interrupt numbers 1 to this (0: no IMSIC)
pub var message_ids: u32 = 0;

pub var has_sstc = false; // the timer without the SBI (stimecmp)
pub var has_svpbmt = false; // memory types in page table entries
pub var thead = false; // T-Head's memory types instead

pub const Serial = struct { base: usize, stride: usize };
pub var serial: ?Serial = null;

const Ecam = struct { base: u64, segment: u16, first_bus: u8, last_bus: u8 };
var ecam: [8]Ecam = undefined;
var ecam_count: usize = 0;

pub fn harts() []const Hart {
    return list[0..count];
}

pub fn messagePage(id: u64) ?u64 {
    for (harts()) |h| if (h.id == id and h.imsic != 0) return h.imsic;
    return null;
}

pub fn ecamRegions(callback: *const fn (base: u64, segment: u16, start_bus: u8, end_bus: u8) void) void {
    for (ecam[0..ecam_count]) |e| callback(e.base, e.segment, e.first_bus, e.last_bus);
}

// While the firmware runs, after acpi.capture
pub fn capture() void {
    fromAcpi();
    const tree = soc.tree;
    if (tree) |t| fromTree(&t);
    boot_hart = protocolHart() orelse tree_boot_hart orelse runningHart();
    if (tree) |t| plic.capture(&t);
    if (apart) findCache();
    vector.find();
}

// THE HART ZDOS STARTS ON

const BootProtocol = extern struct {
    revision: u64,
    get_boot_hart: *const fn (self: *const BootProtocol, hart: *usize) callconv(uefi.cc) uefi.Status,

    const guid align(8) = uefi.Guid{
        .time_low = 0xccd15fec,
        .time_mid = 0x6f73,
        .time_high_and_version = 0x4eec,
        .clock_seq_high_and_reserved = 0x83,
        .clock_seq_low = 0x95,
        .node = .{ 0x3e, 0x69, 0xe4, 0xb9, 0x40, 0xbf },
    };
};

fn protocolHart() ?u64 {
    const bs = uefi.system_table.boot_services orelse return null;
    var ptr: ?*anyopaque = null;
    if (bs.locateProtocol(&BootProtocol.guid, null, &ptr) != .success) return null;
    const p: *const BootProtocol = @ptrCast(@alignCast(ptr orelse return null));
    var hart: usize = 0;
    return if (p.get_boot_hart(p, &hart) == .success) hart else null;
}

// Only ZDOS's own is started yet
fn runningHart() u64 {
    for (harts()) |h| if (sbi.hartRuns(h.id)) return h.id;
    return 0;
}

// ACPI

fn fromAcpi() void {
    const madt = acpi.find("APIC") orelse return;
    var off: usize = 44;
    while (off + 2 <= madt.len) {
        const len = madt[off + 1];
        if (len < 2 or off + len > madt.len) break;
        const e = madt[off .. off + len];
        off += len;
        switch (e[0]) {
            0x18 => if (len >= 20 and count < list.len) {
                if (std.mem.readInt(u32, e[4..8], .little) & 1 == 0) continue; // not enabled
                list[count] = .{
                    .id = std.mem.readInt(u64, e[8..16], .little),
                    .imsic = if (len >= 36) std.mem.readInt(u64, e[24..32], .little) else 0,
                };
                count += 1;
            },
            0x19 => if (len >= 16) {
                message_ids = std.mem.readInt(u16, e[8..10], .little);
            },
            else => {},
        }
    }
    isaFromAcpi();
}

fn isaFromAcpi() void {
    const t = acpi.find("RHCT") orelse return;
    if (t.len < 56) return;
    var off: usize = std.mem.readInt(u32, t[52..56], .little);
    while (off + 8 <= t.len) {
        const len = std.mem.readInt(u16, t[off + 2 ..][0..2], .little);
        if (len < 8 or off + len > t.len) return;
        if (std.mem.readInt(u16, t[off..][0..2], .little) == 0) {
            const n = @min(std.mem.readInt(u16, t[off + 6 ..][0..2], .little), len - 8);
            return extensions(t[off + 8 ..][0..n]);
        }
        off += len;
    }
}

// "rv64imafdc_zicsr_sstc", or the tree's list of names
fn extensions(isa: []const u8) void {
    var names = std.mem.tokenizeAny(u8, isa, "_\x00");
    while (names.next()) |n| {
        if (std.ascii.eqlIgnoreCase(n, "sstc")) has_sstc = true;
        if (std.ascii.eqlIgnoreCase(n, "svpbmt")) has_svpbmt = true;
        if (std.ascii.eqlIgnoreCase(n, "zicbom")) has_zicbom = true;
    }
}

// DEVICES THAT DON'T SEE THE CACHE
// (dma-noncoherent in the tree): ZDOS's own page tables are used
// from the start then, for uncached memory.

var apart = false;
var has_zicbom = false;

fn findCache() void {
    const standard_ids = sbi.vendorId() != 0x5B7 or sbi.archId() != 0 or sbi.implementationId() != 0;
    thead = !standard_ids;
    cache.way = if (thead) .thead else if (has_zicbom and has_svpbmt) .standard else .none;
    memory.dma_off = cache.way == .none;
}

// THE DEVICE TREE

var tree_boot_hart: ?u64 = null;
var tree_cpus = false; // the harts come from the tree

// Two walks: the interrupt controllers refer to the harts,
// which may come after them
fn fromTree(t: *const fdt.Tree) void {
    tree_cpus = count == 0;
    t.walk(&visitCpu);
    t.walk(&visitDevice);
}

fn visitCpu(n: *const fdt.Node) void {
    if (n.prop("dma-noncoherent") != null) apart = true;
    if (n.cell("riscv,cbom-block-size")) |size| {
        if (std.math.isPowerOfTwo(size)) cache.line = size;
    }
    const up = n.parent orelse return;
    if (std.mem.eql(u8, n.name, "chosen")) tree_boot_hart = n.number("boot-hartid");
    // The hart's own interrupt controller, a child of its node:
    if (isCpu(up) and n.is("riscv,cpu-intc")) {
        const id = up.number("reg") orelse return;
        for (list[0..count]) |*h| {
            if (h.id == id) h.controller = n.cell("phandle") orelse 0;
        }
    }
    if (!tree_cpus) return;
    if (isCpu(n) and n.enabled() and count < list.len) {
        list[count] = .{ .id = n.number("reg") orelse return };
        count += 1;
        if (n.prop("riscv,isa-extensions") orelse n.prop("riscv,isa")) |isa| extensions(isa);
    }
}

fn isCpu(n: *const fdt.Node) bool {
    return std.mem.startsWith(u8, n.prop("device_type") orelse return false, "cpu");
}

fn visitDevice(n: *const fdt.Node) void {
    if (n.parent == null or !n.enabled()) return;
    if (tree_cpus and n.is("riscv,imsics")) return addImsic(n);
    if (n.is("pci-host-ecam-generic")) return addEcam(n);
    if (serial == null and (n.is("ns16550a") or n.is("snps,dw-apb-uart"))) {
        const r = n.reg() orelse return;
        const shift = n.cell("reg-shift") orelse 0;
        if (shift > 2) return;
        serial = .{ .base = @intCast(r.start), .stride = @as(usize, 1) << @intCast(shift) };
    }
}

// interrupts-extended: a pair per hart, its controller and the
// interrupt (9: supervisor mode, 11: machine mode);
// the pages follow in that order
fn addImsic(n: *const fdt.Node) void {
    const pairs = n.prop("interrupts-extended") orelse return;
    const r = n.reg() orelse return;
    if (pairs.len < 8 or std.mem.readInt(u32, pairs[4..8], .big) != 9) return;
    message_ids = n.cell("riscv,num-ids") orelse return;
    const page = @as(u64, 4096) << @intCast(@min(n.cell("riscv,guest-index-bits") orelse 0, 12));
    var i: usize = 0;
    while (8 * i + 8 <= pairs.len and (i + 1) * page <= r.len) : (i += 1) {
        const controller = std.mem.readInt(u32, pairs[8 * i ..][0..4], .big);
        for (list[0..count]) |*h| {
            if (h.controller == controller) h.imsic = r.start + i * page;
        }
    }
}

fn addEcam(n: *const fdt.Node) void {
    const r = n.reg() orelse return;
    if (ecam_count == ecam.len) return;
    var first: u32 = 0;
    var last: u32 = 255;
    if (n.prop("bus-range")) |b| if (b.len >= 8) {
        first = std.mem.readInt(u32, b[0..4], .big);
        last = std.mem.readInt(u32, b[4..8], .big);
    };
    ecam[ecam_count] = .{
        .base = r.start,
        .segment = @truncate(n.cell("linux,pci-domain") orelse 0),
        .first_bus = @truncate(first),
        .last_bus = @truncate(last),
    };
    ecam_count += 1;
}
