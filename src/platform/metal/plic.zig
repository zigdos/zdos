// The RISC-V platform-level interrupt controller (PLIC): wired
// interrupts, for machines without an IMSIC. It and the lines of
// the PCI devices (interrupt-map) come from the device tree;
// ACPI would need AML (_PRT): devices are polled then.
// Only core 0 takes them. A line stays raised until its device
// is quiet, so the handlers acknowledge the device itself.
// Registers: priority of line n at 4n, a hart's enable bits at
// 0x2000 + 0x80 per context, its threshold at 0x200000 + 0x1000
// per context, claim (read) and complete (write) after it.
const std = @import("std");
const pci = @import("../../drivers/pcie/pci.zig");
const mmio = @import("../../arch/mmio.zig");
const riscv = @import("../../arch/riscv64.zig");
const fdt = @import("fdt.zig");
const imsic = @import("imsic.zig");
const machine = @import("machine_riscv64.zig");
const memory = @import("memory.zig");
const paging = @import("paging.zig");

const external = 9; // the supervisor's external interrupt

var base: usize = 0; // 0: none
var context: usize = 0; // core 0's
var handle: u32 = 0; // what other nodes call it
var address_cells: u32 = 0;
var interrupt_cells: u32 = 1;

// A PCI pin's line: device is the first cell of its address
// (bus << 16 | device << 11 | function << 8), as masked
const Line = struct { root: u8, device: u32, pin: u32, number: u32 };
var lines: [128]Line = undefined;
var line_count: usize = 0;
const Root = struct { segment: u16, first_bus: u8, device_mask: u32, pin_mask: u32 };
var roots: [8]Root = undefined;
var root_count: usize = 0;

// While the firmware runs, once the harts are known. Two
// walks: the PCI nodes refer to the controller's.
pub fn capture(t: *const fdt.Tree) void {
    t.walk(&visitController);
    if (base != 0) t.walk(&visitPci);
}

pub fn present() bool {
    return base != 0 and !imsic.present();
}

fn visitController(n: *const fdt.Node) void {
    if (base != 0 or !n.enabled()) return;
    if (!n.is("sifive,plic-1.0.0") and !n.is("thead,c900-plic") and !n.is("riscv,plic0")) return;
    const r = n.reg() orelse return;
    const pairs = n.prop("interrupts-extended") orelse return;
    const own = for (machine.harts()) |h| {
        if (h.id == machine.boot_hart) break h.controller;
    } else return;
    // A context per pair: a hart's own controller, the interrupt
    var i: usize = 0;
    while (8 * i + 8 <= pairs.len) : (i += 1) {
        if (cell(pairs, 2 * i) != own or cell(pairs, 2 * i + 1) != external) continue;
        base = @intCast(r.start);
        context = i;
        handle = n.cell("phandle") orelse 0;
        address_cells = n.cell("#address-cells") orelse 0;
        interrupt_cells = n.cell("#interrupt-cells") orelse 1;
        return memory.addDevice(r.start, r.len);
    }
}

// interrupt-map: the device's address (3 cells), its pin, the
// controller, an address and the line there
fn visitPci(n: *const fdt.Node) void {
    if (root_count == roots.len or !n.enabled()) return;
    const map = n.prop("interrupt-map") orelse return;
    const mask = n.prop("interrupt-map-mask") orelse return;
    if (mask.len < 16 or n.cell("#address-cells") != 3 or interrupt_cells == 0 or address_cells > 2 or interrupt_cells > 3) return;
    const buses = n.prop("bus-range");
    roots[root_count] = .{
        .segment = @truncate(n.cell("linux,pci-domain") orelse 0),
        .first_bus = if (buses != null and buses.?.len >= 4) @truncate(cell(buses.?, 0)) else 0,
        .device_mask = cell(mask, 0),
        .pin_mask = cell(mask, 3),
    };
    const step = 5 + address_cells + interrupt_cells;
    var at: usize = 0;
    while (4 * (at + step) <= map.len and line_count < lines.len) : (at += step) {
        if (cell(map, at + 4) != handle) break; // another controller's: of unknown length
        lines[line_count] = .{
            .root = @intCast(root_count),
            .device = cell(map, at),
            .pin = cell(map, at + 3),
            .number = cell(map, at + 5 + address_cells),
        };
        line_count += 1;
    }
    root_count += 1;
}

fn cell(p: []const u8, i: usize) u32 {
    return std.mem.readInt(u32, p[4 * i ..][0..4], .big);
}

// THE LINE OF A DEVICE

pub fn lineOf(d: pci.PciDeviceLocation) ?u32 {
    if (!present() or d.interrupt_pin < 1 or d.interrupt_pin > 4) return null;
    for (roots[0..root_count], 0..) |r, i| {
        if (r.segment != d.segment) continue;
        var bus = d.bus;
        var slot: u32 = d.slot;
        var func: u32 = d.func;
        var pin: u32 = d.interrupt_pin;
        // Each bridge above passes pin p of slot s on as p + s:
        while (bus != r.first_bus) {
            const b = bridgeTo(d.segment, r.first_bus, bus) orelse return null;
            pin = (pin - 1 + slot) % 4 + 1;
            bus = b.bus;
            slot = b.slot;
            func = b.func;
        }
        const device = @as(u32, bus) << 16 | slot << 11 | func << 8;
        for (lines[0..line_count]) |l| {
            if (l.root == i and l.device & r.device_mask == device & r.device_mask and l.pin & r.pin_mask == pin & r.pin_mask) return l.number;
        }
    }
    return null;
}

// The line of a device in the tree itself (its first interrupt)
pub fn lineOfNode(n: *const fdt.Node) ?u32 {
    if (!present()) return null;
    var at: ?*const fdt.Node = n;
    while (at) |a| : (at = a.parent) {
        const up = a.cell("interrupt-parent") orelse continue;
        return if (up == handle) n.cell("interrupts") else null;
    }
    return null;
}

const Bridge = struct { bus: u8, slot: u8, func: u8 };

// The bridge whose other side is `bus`: on a lower bus
fn bridgeTo(segment: u16, first: u8, bus: u8) ?Bridge {
    var b = first;
    while (b < bus) : (b += 1) {
        for (0..32) |slot| for (0..8) |func| {
            const s: u8 = @intCast(slot);
            const f: u8 = @intCast(func);
            if (pci.pciReadConfigDwordInSegment(segment, b, s, f, 0x00) & 0xFFFF == 0xFFFF) {
                if (f == 0) break;
                continue;
            }
            if (pci.pciReadConfigDwordInSegment(segment, b, s, f, 0x0C) >> 16 & 0x7F != 1) continue;
            if (pci.pciReadConfigDwordInSegment(segment, b, s, f, 0x18) >> 8 & 0xFF == bus) return .{ .bus = b, .slot = s, .func = f };
        };
    }
    return null;
}

// TAKING INTERRUPTS

pub fn enable(line: u32) void {
    const s = reach();
    defer unreach(s);
    const bits = base + 0x2000 + 0x80 * context + line / 32 * 4;
    mmio.write32(base + 4 * @as(usize, line), 1);
    mmio.write32(bits, mmio.read32(bits) | @as(u32, 1) << @intCast(line % 32));
    mmio.write32(base + 0x20_0000 + 0x1000 * context, 0);
}

// A raised line, held until complete (0: none)
pub fn claim() u32 {
    const s = reach();
    defer unreach(s);
    return mmio.read32(claimRegister());
}

pub fn complete(line: u32) void {
    const s = reach();
    defer unreach(s);
    mmio.write32(claimRegister(), line);
}

fn claimRegister() usize {
    return base + 0x20_0004 + 0x1000 * context;
}

// The firmware's page tables may leave it out
fn reach() ?riscv.Untranslated {
    return if (paging.own()) null else riscv.untranslated();
}

fn unreach(s: ?riscv.Untranslated) void {
    if (s) |u| riscv.translated(u);
}
