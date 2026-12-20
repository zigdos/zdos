// Devices on the chip itself, not on PCI: the device tree names
// them (RISC-V boards, ARM64 ones with a tree), or a known
// board's ACPI tables (Raspberry Pi 4). One module per chip
// family; each step has a time limit, and what doesn't start is
// reported and left out.
const std = @import("std");
const builtin = @import("builtin");
const mmio = @import("../../../arch/mmio.zig");
const sd = @import("../../../drivers/sd/card.zig");
const sdhci = @import("../../../drivers/sd/sdhci.zig");
const acpi = @import("../acpi.zig");
const clock = @import("../clock.zig");
const fdt = @import("../fdt.zig");
const irq = @import("../irq.zig");
const memory = @import("../memory.zig");
const bcm2711 = @import("bcm2711.zig");
const cache = @import("../../../arch/cache.zig");

const riscv = builtin.cpu.arch == .riscv64;
pub const spacemit = if (riscv) @import("spacemit.zig") else struct {};
pub const jh7110 = if (riscv) @import("jh7110.zig") else struct {};
const allwinner = if (riscv) @import("allwinner.zig") else struct {};
const gic = if (builtin.cpu.arch == .aarch64) @import("../gic.zig") else struct {};
const plic = if (riscv) @import("../plic.zig") else struct {};

// ZDOS's copy: good after leaving the firmware too
pub var tree: ?fdt.Tree = null;

pub const Report = *const fn (text: []const u8) void;
var report: Report = undefined;

// While the firmware runs, after acpi.capture
pub fn capture() void {
    if (fdt.find()) |t| tree = t.copied();
    if (riscv) return spacemit.capture();
    if (onPi4() or if (tree) |*t| t.baseLike("brcm,bcm2711-pcie") != null else false) {
        cache.way = .standard;
        memory.dma_limit = 3 << 30;
    }
}

// After leaving it: the board's name, and what must run before
// PCI is looked at
pub fn start(to: Report) void {
    report = to;
    if (memory.dma_off) say("No way to handle this chip's cache: only SD cards are used\n", .{});
    if (tree) |t| {
        t.walk(&visitRoot);
        if (riscv) t.walk(&visitWatchdog);
        t.walk(&visitPci);
    } else if (onPi4()) bcm2711.startPci(0xFD50_0000);
}

fn visitRoot(n: *const fdt.Node) void {
    if (n.parent == null) if (n.prop("model")) |m| say("Board: {s}\n", .{std.mem.sliceTo(m, 0)});
}

// The firmware's watchdog would restart the computer
fn visitWatchdog(n: *const fdt.Node) void {
    if (!n.enabled()) return;
    if (n.is("starfive,jh7110-wdt")) return jh7110.stopWatchdog(n);
    if (n.is("allwinner,sun20i-d1-wdt")) return allwinner.stopWatchdog(n);
}

fn visitPci(n: *const fdt.Node) void {
    if (!n.enabled()) return;
    if (riscv) {
        if (n.is("spacemit,k1-pcie") or n.is("spacemit,k3-pcie")) return spacemit.startPci(n);
        if (n.is("starfive,jh7110-pcie")) return jh7110.startPci(n);
    }
    if (n.is("brcm,bcm2711-pcie")) if (n.reg()) |r| bcm2711.startPci(@intCast(r.start));
}

pub fn onPi4() bool {
    const t = acpi.find("FACP") orelse return false;
    return std.mem.eql(u8, t[10..16], "RPIFDN") and std.mem.eql(u8, t[16..20], "RPI4");
}

pub fn say(comptime fmt: []const u8, args: anytype) void {
    var buf: [160]u8 = undefined;
    report(std.fmt.bufPrint(&buf, fmt, args) catch return);
}

// SD AND EMMC

pub const Found = *const fn (host: sd.Error!sd.Host) void;
var card_found: Found = undefined;

// Each controller, started, to found
pub fn cards(found: Found) void {
    card_found = found;
    if (tree) |t| return t.walk(&visitCard);
    if (onPi4()) standard(.{ .base = 0xFE34_0000 });
}

fn visitCard(n: *const fdt.Node) void {
    if (!n.enabled()) return;
    const r = n.reg() orelse return;
    const base: usize = @intCast(r.start);
    const widest: u8 = @truncate(n.cell("bus-width") orelse 1);
    const width = if (widest == 8 or widest == 4) widest else 1;
    if (n.is("brcm,bcm2711-emmc2") or n.is("brcm,bcm2712-sdhci")) {
        standard(.{ .base = base, .max_width = width });
    } else if (n.is("snps,dwcmshc-sdhci") or n.is("thead,th1520-dwcmshc") or n.is("sophgo,sg2042-dwcmshc") or n.is("sophgo,sg2002-dwcmshc") or n.is("sophgo,cv1800b-dwcmshc")) {
        standard(.{ .base = base, .max_width = width, .keep = true });
    } else if (riscv) {
        if (n.is("spacemit,k1-sdhci") or n.is("spacemit,k3-sdhci")) {
            const hz = spacemit.startCard(n, base) orelse return;
            standard(.{ .base = base, .max_width = width, .keep = true, .base_clock = hz });
        } else if (n.is("starfive,jh7110-mmc")) {
            memory.addDevice(r.start, r.len);
            card_found(jh7110.startCard(n, base, width));
        } else if (n.is("allwinner,sun20i-d1-mmc")) {
            memory.addDevice(r.start, r.len);
            card_found(allwinner.startCard(n, base));
        }
    }
}

var standard_hosts: [4]sdhci.Sdhci = undefined;
var standard_count: usize = 0;

fn standard(h: sdhci.Sdhci) void {
    if (standard_count == standard_hosts.len) return;
    const own = &standard_hosts[standard_count];
    standard_count += 1;
    own.* = h;
    memory.addDevice(h.base, 4096);
    card_found(own.init());
}

// USB: xHCI CONTROLLERS

pub const Usb = struct { base: usize, line: ?u32 };
var usb_found: *const fn (Usb) void = undefined;

pub fn usbControllers(found: *const fn (Usb) void) void {
    usb_found = found;
    if (tree) |t| t.walk(&visitUsb);
}

fn visitUsb(n: *const fdt.Node) void {
    if (!n.enabled()) return;
    const r = n.reg() orelse return;
    const own = n.is("spacemit,k1-dwc3") or n.is("spacemit,k3-dwc3");
    if (!own and !n.is("snps,dwc3") and !n.is("generic-xhci")) return;
    if (n.prop("dr_mode")) |mode| if (std.mem.startsWith(u8, mode, "peripheral")) return;
    memory.addDevice(r.start, r.len);
    if (riscv and own) spacemit.startUsb(n);
    if (!n.is("generic-xhci")) hostMode(@intCast(r.start));
    usb_found(.{ .base = @intCast(r.start), .line = if (riscv) plic.lineOfNode(n) else null });
}

// DesignWare's USB 3 core works both ways: as a host here
fn hostMode(base: usize) void {
    const gctl = base + 0xC110;
    mmio.write32(gctl, mmio.read32(gctl) & ~@as(u32, 3 << 12) | 1 << 12);
    // The USB 2 side: never asleep, its clock always there
    const phy = base + 0xC200;
    mmio.write32(phy, mmio.read32(phy) & ~@as(u32, 1 << 30 | 1 << 8 | 1 << 6));
}

// ETHERNET
// Its clocks, resets, and pins on; the rest is a .SYS's work
// (kernel/drivers.zig), by these names.

pub const FoundBoard = *const fn (name: []const u8, base: u64, len: u64) void;
var ethernet_found: FoundBoard = undefined;

pub fn ethernet(found: FoundBoard) void {
    ethernet_found = found;
    if (tree) |t| return t.walk(&visitEthernet);
    if (onPi4()) found("genet", pi4_ethernet, 0x1_0000);
}

const pi4_ethernet = 0xFD58_0000;

fn visitEthernet(n: *const fdt.Node) void {
    if (!n.enabled()) return;
    const r = n.reg() orelse return;
    const name = if (n.is("brcm,bcm2711-genet-v5")) "genet" else if (riscv) name: {
        if (n.is("starfive,jh7110-dwmac")) {
            if (jh7110.startEthernet(n)) break :name "dwmac";
        } else if (n.is("spacemit,k1-emac") or n.is("spacemit,k3-dwmac")) {
            if (spacemit.startEthernet(n)) break :name if (n.is("spacemit,k1-emac")) "k1emac" else "dwmac";
        }
        return;
    } else return;
    ethernet_found(name, r.start, r.len);
}

// The interrupt of the device with registers at `base`
pub fn lineOf(base: u64) ?u32 {
    const t = tree orelse return if (builtin.cpu.arch == .aarch64 and onPi4() and base == pi4_ethernet) 32 + 157 else null;
    const Look = struct {
        base: u64,
        line: ?u32 = null,
        fn f(l: *@This(), n: *const fdt.Node) void {
            const r = n.reg() orelse return;
            if (r.start != l.base or n.prop("compatible") == null) return;
            if (riscv) {
                l.line = plic.lineOfNode(n);
            } else if (n.cell("interrupts") == 0) { // the GIC's shared ones
                l.line = 32 + (n.cellAt("interrupts", 1) orelse return);
            }
        }
    };
    var l: Look = .{ .base = base };
    t.each(&l, Look.f);
    return l.line;
}

pub fn enableLine(line: u32) void {
    if (riscv) plic.enable(line) else if (builtin.cpu.arch == .aarch64) gic.enableSpi(line, 0, false);
}

// A property of the device with registers at `base`, or
// ("phy/NAME") of the PHY it names
pub fn property(base: u64, name: []const u8) ?[]const u8 {
    const t = tree orelse return null;
    const Look = struct {
        base: u64,
        handle: ?u32 = null,
        name: []const u8,
        value: ?[]const u8 = null,
        fn f(l: *@This(), n: *const fdt.Node) void {
            if (l.handle) |h| {
                if (n.cell("phandle") != h) return;
            } else {
                const r = n.reg() orelse return;
                if (r.start != l.base or n.prop("compatible") == null) return;
            }
            if (l.value == null) l.value = n.prop(l.name);
        }
    };
    var l: Look = .{ .base = base, .name = name };
    if (std.mem.startsWith(u8, name, "phy/")) {
        const p = property(base, "phy-handle") orelse return null;
        if (p.len != 4) return null;
        l = .{ .base = 0, .handle = std.mem.readInt(u32, p[0..4], .big), .name = name[4..] };
    }
    t.each(&l, Look.f);
    return l.value;
}

// A PCIE HOST'S OWN MESSAGES (no IMSIC)
// Its devices write them to `address`; the host raises its one
// wired line, and take() tells which came.

pub const HostMsi = struct {
    segment: u16,
    address: u64,
    ctx: *anyopaque,
    take: *const fn (ctx: *anyopaque) u32,
    used: u6 = 0,
};
var host_msis: [4]HostMsi = undefined;
var host_msi_count: usize = 0;
const first_id = 0x1_0000; // beyond every line's number

pub fn addMsi(h: HostMsi, line: ?u32) void {
    if (!riscv or host_msi_count == host_msis.len) return;
    const number = line orelse return;
    const own = &host_msis[host_msi_count];
    own.* = h;
    if (!irq.addLine(number, &onMsi, own)) return;
    host_msi_count += 1;
    plic.enable(number);
}

pub fn allocMsi(segment: u16) ?struct { address: u64, data: u32, id: u32 } {
    for (host_msis[0..host_msi_count], 0..) |*h, i| {
        if (h.segment != segment or h.used == 32) continue;
        const n: u32 = h.used;
        h.used += 1;
        return .{ .address = h.address, .data = n, .id = first_id + @as(u32, @intCast(i)) * 32 + n };
    }
    return null;
}

fn onMsi(ctx: ?*anyopaque) void {
    const h: *HostMsi = @ptrCast(@alignCast(ctx.?));
    const first = first_id + (@as(u32, @intCast(@intFromPtr(h) - @intFromPtr(&host_msis))) / @sizeOf(HostMsi)) * 32;
    var came = h.take(h.ctx);
    while (came != 0) : (came &= came - 1) irq.dispatch(first + @ctz(came));
}

// HELPERS

pub fn read(address: usize) u32 {
    return mmio.read32(address);
}

pub fn write(address: usize, value: u32) void {
    mmio.write32(address, value);
}

pub fn change(address: usize, clear: u32, set: u32) void {
    mmio.write32(address, mmio.read32(address) & ~clear | set);
}

// Until (register & mask) == want, up to ms
pub fn until(address: usize, mask: u32, want: u32, ms: u32) bool {
    for (0..ms * 10) |_| {
        if (read(address) & mask == want) return true;
        clock.delayUs(100);
    }
    return false;
}

// The memory below 4 GiB a PCI node's ranges give its devices
pub const Space = struct { pci: u64, cpu: u64, len: u64 };

pub fn pciSpace(n: *const fdt.Node) ?Space {
    const up = (n.parent orelse return null).cell("#address-cells") orelse 2;
    const step = 5 + up;
    var i: usize = 0;
    while (n.cellAt("ranges", i + step - 1) != null) : (i += step) {
        if (n.cellAt("ranges", i).? >> 24 & 3 != 2 or n.cellAt("ranges", i + 1).? != 0) continue;
        var cpu: u64 = 0;
        for (0..up) |k| cpu = cpu << 32 | n.cellAt("ranges", i + 3 + k).?;
        return .{ .pci = n.cellAt("ranges", i + 2).?, .cpu = cpu, .len = n.cellAt("ranges", i + step - 1).? };
    }
    return null;
}
