// StarFive JH7110 (VisionFive 2, Milk-V Mars, Star64): its two
// PCIe hosts, one with the USB controller behind it, and the SD
// and eMMC controllers (DesignWare's).
// Written after OpenBSD's stfpcie.c, stfclock.c, stfpinctrl.c.
const std = @import("std");
const fdt = @import("../fdt.zig");
const clock = @import("../clock.zig");
const memory = @import("../memory.zig");
const pci = @import("../../../drivers/pcie/pci.zig");
const sd = @import("../../../drivers/sd/card.zig");
const dwmmc = @import("../../../drivers/sd/dwmmc.zig");
const pcibus = @import("pcibus.zig");
const plic = @import("../plic.zig");
const soc = @import("soc.zig");
const read = soc.read;
const write = soc.write;
const change = soc.change;

// CLOCKS AND RESETS
// A clock's register is 4 times its number into its unit, bit
// 31 lets it through. Resets are bits from `resets` on, set
// while the device is held.

const units = [_]struct { name: []const u8, resets: usize }{
    .{ .name = "starfive,jh7110-syscrg", .resets = 0x2F8 },
    .{ .name = "starfive,jh7110-stgcrg", .resets = 0x74 },
    .{ .name = "starfive,jh7110-aoncrg", .resets = 0x38 },
};

// Everything a node's clocks and resets name
fn powerOn(n: *const fdt.Node) void {
    for ([_][]const u8{ "clocks", "resets" }, 0..) |name, is_reset| {
        var i: usize = 0;
        while (n.cellAt(name, i + 1)) |number| : (i += 2) {
            const base = soc.tree.?.baseOf(n.cellAt(name, i).?) orelse continue;
            for (units) |u| {
                if (soc.tree.?.baseLike(u.name) != base) continue;
                memory.addDevice(base, 0x1_0000);
                if (is_reset == 0) {
                    change(base + 4 * @as(usize, number), 0, 1 << 31);
                } else change(base + u.resets + number / 32 * 4, @as(u32, 1) << @intCast(number % 32), 0);
            }
        }
    }
    clock.delayUs(100);
}

// Off if it runs: without its clock its registers don't answer
pub fn stopWatchdog(n: *const fdt.Node) void {
    const r = n.reg() orelse return;
    const unit = soc.tree.?.baseOf(n.cell("clocks") orelse return) orelse return;
    memory.addDevice(unit, 0x1_0000);
    for ([_]usize{ 1, 3 }) |i| {
        const number = n.cellAt("clocks", i) orelse return;
        if (read(unit + 4 * @as(usize, number)) >> 31 == 0) return;
    }
    memory.addDevice(r.start, 4096);
    const base: usize = @intCast(r.start);
    write(base + 0xC00, 0x1ACC_E551); // writable
    write(base + 0x008, 0);
    write(base + 0xC00, 0);
}

// PCIE (PLDA's core)

const settings = 0x80; // 0: a root port
const class = 0x9C;
const functions = 0xB4; // 15: this one off
const windows = 0xFC; // 3: 64-bit prefetchable ones
const irq_mask = 0x180;
const irq_status = 0x184;
const message = 1 << 28;
const message_address = 0x190;
const message_status = 0x194;
const receive = 0x3F0; // 2: LTR messages
const translation = 0x800; // 0x20 each

var hosts: [2]usize = undefined; // their registers
var host_count: usize = 0;

pub fn startPci(n: *const fdt.Node) void {
    if (host_count == hosts.len) return;
    const regs = n.regNamed("apb") orelse return;
    const config = n.regNamed("cfg") orelse return;
    const space = soc.pciSpace(n) orelse return;
    const control = soc.tree.?.baseOf(n.cell("starfive,stg-syscon") orelse return) orelse return;
    memory.addDevice(control, 4096);
    for ([_]fdt.Range{ regs, config, .{ .start = space.cpu, .len = space.len } }) |r| memory.addDevice(r.start, r.len);
    const base: usize = @intCast(regs.start);
    const second = config.start == 0x9_C000_0000;
    const own = control + @as(usize, if (second) 0x1F8 else 0x048);
    const segment: u16 = @truncate(n.cell("linux,pci-domain") orelse host_count);

    change(own + 0x0E8, 0, 1 << 8);
    change(own + 0x07C, 3 << 18, 2 << 18 | 1 << 22);
    powerOn(n);
    write(base + irq_mask, 0);
    write(base + irq_status, 0xFFFF_FFFF);
    perst(n, true);
    // The functions after the first don't exist
    for (1..4) |i| {
        const f: u32 = @intCast(i);
        change(own + 0x078, 0x7FFFF << 8, f << 9 << 8);
        change(own + 0x07C, 0x7FFFF, f << 9);
        change(base + functions, 0, 1 << 15);
    }
    change(own + 0x078, 0x7FFFF << 8, 0);
    change(own + 0x07C, 0x7FFFF, 0);
    change(base + settings, 0, 1);
    write(base + class, 0x0604_0000); // a PCI bridge
    change(base + windows, 0, 1 << 3);
    change(base + receive, 1 << 2, 0);
    translate(base, 0, config.start, 0, config.len, 1);
    translate(base, 1, space.cpu, space.pci, space.len, 0);
    clock.delayUs(100_000);
    perst(n, false);
    if (!soc.until(own + 0x170, 1 << 5, 1 << 5, 200)) return soc.say("PCIe {d}: no link\n", .{segment});
    clock.delayUs(100_000); // until its device answers

    hosts[host_count] = base;
    const buses = pcibus.addHost(.{
        .segment = segment,
        .start_bus = 0,
        .end_bus = 15,
        .virtual_base = @intCast(config.start),
        .memory_offset = space.cpu -% space.pci,
    }, .{ .next = space.pci, .end = space.pci + space.len }) orelse return;
    soc.addMsi(.{ .segment = segment, .address = read(base + message_address), .ctx = &hosts[host_count], .take = takeMessages }, plic.lineOfNode(n));
    write(base + irq_mask, message);
    host_count += 1;
    soc.say("PCIe {d}: link up, {d} bus(es)\n", .{ segment, buses });
}

// kind 1: configuration, 0: memory
fn translate(base: usize, i: usize, cpu: u64, to: u64, len: u64, kind: u32) void {
    const t = base + translation + 0x20 * i;
    const size: u32 = std.math.log2_int(u64, len) - 1; // 2 to size + 1
    write(t, @as(u32, @truncate(cpu)) | size << 1 | 1);
    write(t + 0x04, @truncate(cpu >> 32));
    write(t + 0x08, @truncate(to));
    write(t + 0x0C, @truncate(to >> 32));
    write(t + 0x10, kind);
}

fn takeMessages(ctx: *anyopaque) u32 {
    const base = @as(*const usize, @ptrCast(@alignCast(ctx))).*;
    write(base + irq_status, read(base + irq_status));
    const came = read(base + message_status);
    write(base + message_status, came);
    return came;
}

// The device's reset, on a pin: low while held
fn perst(n: *const fdt.Node, held: bool) void {
    const name = if (n.prop("perst-gpios") != null) "perst-gpios" else "reset-gpios";
    const base = soc.tree.?.baseOf(n.cell(name) orelse return) orelse return;
    const pin: usize = n.cellAt(name, 1) orelse return;
    const low = (n.cellAt(name, 2) orelse 1) & 1 != 0;
    if (pin > 63) return;
    memory.addDevice(base, 0x1000);
    const shift: u5 = @intCast(pin % 4 * 8);
    const level: u32 = @intFromBool(held != low);
    change(base + 0x40 + pin / 4 * 4, @as(u32, 0x7F) << shift, level << shift);
    change(base + pin / 4 * 4, @as(u32, 0x3F) << shift, 0); // an output
}

// ETHERNET

pub fn startEthernet(n: *const fdt.Node) bool {
    if (!std.mem.startsWith(u8, n.prop("phy-mode") orelse return false, "rgmii")) return false;
    const system = soc.tree.?.baseOf(n.cell("starfive,syscon") orelse return false) orelse return false;
    const shift = n.cellAt("starfive,syscon", 2) orelse return false;
    if (shift > 29) return false;
    memory.addDevice(system, 4096);
    powerOn(n);
    // The transmit clock is the PHY's: its second source
    if (n.cellAt("assigned-clocks", 1)) |number| if (n.prop("starfive,tx-use-rgmii-clk") != null) {
        if (soc.tree.?.baseOf(n.cell("assigned-clocks").?)) |unit| change(unit + 4 * @as(usize, number), 0x3F << 24, 1 << 24 | 1 << 31);
    };
    const mode = @as(u32, 7) << @intCast(shift);
    change(system + n.cellAt("starfive,syscon", 1).?, mode, @as(u32, 1) << @intCast(shift)); // RGMII
    return true;
}

// SD AND EMMC

var card_hosts: [2]dwmmc.DwMmc = undefined;
var card_count: usize = 0;

pub fn startCard(n: *const fdt.Node, base: usize, width: u8) sd.Error!sd.Host {
    if (card_count == card_hosts.len) return error.NoCard;
    powerOn(n);
    // The card's clock ("ciu", the second): 198 MHz / 4
    const unit = soc.tree.?.baseLike("starfive,jh7110-syscrg") orelse return error.Failed;
    if (n.cellAt("clocks", 3)) |number| write(unit + 4 * @as(usize, number), 1 << 31 | 4);
    const h = &card_hosts[card_count];
    card_count += 1;
    h.* = .{ .base = base, .base_clock = 50_000_000, .max_width = width, .depth = n.cell("fifo-depth") orelse 0 };
    return h.init();
}
