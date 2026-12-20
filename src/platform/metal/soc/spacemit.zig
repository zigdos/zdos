// SpacemiT K1 (Banana Pi F3, Milk-V Jupiter, Orange Pi RV2) and
// K3: PCIe ports (DesignWare's core), USB 3, pins.
// Written after OpenBSD's drivers (dwpcie.c, smtcomphy.c,
// smtclock.c, smtpinctrl.c, smtgpio.c) and the K1 User Manual.
const std = @import("std");
const fdt = @import("../fdt.zig");
const clock = @import("../clock.zig");
const memory = @import("../memory.zig");
const pci = @import("../../../drivers/pcie/pci.zig");
const pcibus = @import("pcibus.zig");
const plic = @import("../plic.zig");
const soc = @import("soc.zig");
const read = soc.read;
const write = soc.write;
const change = soc.change;

var k3 = false;
var power: usize = 0; // the power and clock unit (APMU)

pub fn capture() void {
    const t = soc.tree orelse return;
    const k1_power = t.baseLike("spacemit,k1-syscon-apmu");
    k3 = k1_power == null;
    power = k1_power orelse t.baseLike("spacemit,k3-syscon-apmu") orelse return;
    // Devices reach RAM above 2 GiB at other addresses or not at all
    memory.dma_limit = 2 << 30;
    memory.addDevice(power, 4096);
}

// PCIE
// The port's register in the power unit: clocks 0-2, out of
// reset 3-5, the PHY's reset 8 (K1), PERST# 12 (K1).
// Its second one: the core's reset 0, PERST# 24, 25, 31 (K3).

const start_link = 1 << 6;
const aux_power = 1 << 9;
const perst = 1 << 12;
const hold_phy = 1 << 30;
const root_port = 1 << 31; // K1; K3 wants it clear

// DesignWare's registers
const link_state = 0x72C; // up 4, training 29
const speed_change = 0x80C; // 17
const msi_address = 0x820;
const msi_enable = 0x828; // mask and status after it
const gen3_equalize = 0x8A8;
const unlock = 0x8BC; // 0: read-only registers writable

const Port = struct {
    core: usize,
    windows: usize, // address translation, 0x200 each
    config: usize,
    config_len: u32,
};
var ports: [5]Port = undefined;
var port_count: usize = 0;

pub fn startPci(n: *const fdt.Node) void {
    if (power == 0 or port_count == ports.len) return;
    const core = n.regNamed("dbi") orelse return;
    const windows = n.regNamed("atu") orelse return;
    const config = n.regNamed("config") orelse return;
    const space = soc.pciSpace(n) orelse return;
    const control = power + (n.cellAt("spacemit,apmu", 1) orelse return);
    for ([_]fdt.Range{ core, windows, config, .{ .start = space.cpu, .len = space.len } }) |r| memory.addDevice(r.start, r.len);
    const p = &ports[port_count];
    p.* = .{ .core = @intCast(core.start), .windows = @intCast(windows.start), .config = @intCast(config.start), .config_len = @truncate(config.len) };
    port_count += 1;
    const segment: u16 = @truncate(n.cell("linux,pci-domain") orelse port_count - 1);

    if (!linkUp(p, control) and !startLink(n, p, control)) return soc.say("PCIe {d}: no link\n", .{segment});
    for (0..8) |i| write(p.windows + 0x200 * i + 4, 0);
    window(p, 0, 0, space.cpu, space.pci, space.len);
    change(p.core + unlock, 0, 1);
    write(p.core + 0x08, 0x0604_0000); // a PCI bridge
    change(p.core + unlock, 1, 0);

    const buses = pcibus.addHost(.{
        .segment = segment,
        .start_bus = 0,
        .end_bus = 15,
        .virtual_base = p.core,
        .access = .{ .ctx = p, .read = configRead, .write = configWrite },
        .memory_offset = space.cpu -% space.pci,
    }, .{ .next = space.pci, .end = space.pci + space.len }) orelse return;
    startMessages(n, p, segment);
    soc.say("PCIe {d}: link up, {d} bus(es)\n", .{ segment, buses });
}

// Without its clocks a read of the core would never end
fn linkUp(p: *const Port, control: usize) bool {
    if (read(control) & 0x3F != 0x3F) return false;
    return read(p.core + link_state) & (1 << 4 | 1 << 29) == 1 << 4;
}

fn startLink(n: *const fdt.Node, p: *const Port, control: usize) bool {
    const logic = control + 4;
    pins(n);
    change(control, start_link, hold_phy);
    change(logic, 0, 1);
    clock.delayUs(2000);
    change(logic, 1, 0);
    change(control, if (k3) 0 else 1 << 8, 0x3F);
    if (k3) {
        change(control, hold_phy, 0);
        if (!startPhy(n)) return false;
        change(logic, 0, 1 << 24 | 1 << 25 | 1 << 31);
        clock.delayUs(2000);
        change(logic, 1 << 25, 0);
        clock.delayUs(100_000);
        change(control, root_port, aux_power);
        change(logic, 0, 1 << 25);
        change(p.core + gen3_equalize, 0xFFFF << 8, 1 << 15);
    } else {
        change(control, 0, perst);
        clock.delayUs(100_000);
        change(control, 0, root_port | aux_power);
        if (!startPhy(n)) return false;
        change(control, perst, 0);
    }
    // No power saving state L1 offered
    var at = read(p.core + 0x34) & 0xFC;
    for (0..16) |_| {
        if (at == 0) break;
        const c = read(p.core + at);
        if (c & 0xFF == 0x10) {
            change(p.core + unlock, 0, 1);
            change(p.core + at + 0x0C, 1 << 11, 0);
            change(p.core + unlock, 1, 0);
            break;
        }
        at = c >> 8 & 0xFC;
    }
    change(control, hold_phy, start_link);
    change(p.core + speed_change, 0, 1 << 17);
    for (0..2000) |_| {
        if (linkUp(p, control)) {
            clock.delayUs(100_000); // until its device answers
            return true;
        }
        clock.delayUs(100);
    }
    return false;
}

// Addresses from `cpu` on to the PCI side: memory (kind 0) or
// configuration (4: the next bus, 5: one further)
fn window(p: *const Port, i: usize, kind: u32, cpu: u64, to: u64, len: u64) void {
    const w = p.windows + 0x200 * i;
    write(w + 0x08, @truncate(cpu));
    write(w + 0x0C, @truncate(cpu >> 32));
    write(w + 0x10, @truncate(cpu + len - 1));
    write(w + 0x14, @truncate(to));
    write(w + 0x18, @truncate(to >> 32));
    write(w + 0x00, kind);
    write(w + 0x04, 1 << 31);
    _ = soc.until(w + 0x04, 1 << 31, 1 << 31, 10);
}

fn register(p: *const Port, bus: u8, slot: u8, func: u8, offset: u16) ?usize {
    if (bus <= 1 and slot != 0) return null;
    if (bus == 0) return if (func == 0) p.core + offset else null;
    const to = @as(u32, bus) << 24 | @as(u32, slot) << 19 | @as(u32, func) << 16;
    window(p, 1, if (bus == 1) 4 else 5, p.config, to, p.config_len);
    return p.config + offset;
}

fn configRead(ctx: *anyopaque, bus: u8, slot: u8, func: u8, offset: u16) u32 {
    return read(register(@ptrCast(@alignCast(ctx)), bus, slot, func, offset) orelse return 0xFFFF_FFFF);
}

fn configWrite(ctx: *anyopaque, bus: u8, slot: u8, func: u8, offset: u16, value: u32) void {
    write(register(@ptrCast(@alignCast(ctx)), bus, slot, func, offset) orelse return, value);
}

// The devices' messages: the core catches what is written to an
// address, a page nothing else uses
fn startMessages(n: *const fdt.Node, p: *Port, segment: u16) void {
    const glue = n.regNamed("link") orelse return;
    const page = memory.allocPages(1, false) orelse return;
    const address = @intFromPtr(page);
    memory.addDevice(glue.start, glue.len);
    write(p.core + msi_address, @truncate(address));
    write(p.core + msi_address + 4, @truncate(address >> 32));
    write(p.core + msi_enable + 4, 0);
    write(p.core + msi_enable, 0xFFFF_FFFF);
    const g: usize = @intCast(glue.start);
    write(g + 0x14, 1 << 11);
    change(g, 0, 1);
    soc.addMsi(.{ .segment = segment, .address = address, .ctx = p, .take = takeMessages }, plic.lineOfNode(n));
}

fn takeMessages(ctx: *anyopaque) u32 {
    const p: *const Port = @ptrCast(@alignCast(ctx));
    const came = read(p.core + msi_enable + 8);
    write(p.core + msi_enable + 8, came);
    return came;
}

// THE PHY
// K1: the first port's is shared with USB 3, and has measured
// the resistor values for all of them. K3: one block of lane
// groups for all.

const Phy = struct { base: usize = 0, combo: bool = false, pins: u32 = 0, lanes: u32 = 1 };

fn phyOf(handle: u32) Phy {
    const Look = struct {
        handle: u32,
        phy: Phy = .{},
        fn f(l: *@This(), n: *const fdt.Node) void {
            if (n.cell("phandle") != l.handle) return;
            const r = n.reg() orelse return;
            const combo = n.is("spacemit,k1-combo-phy");
            l.phy = .{ .base = @intCast(r.start), .combo = combo, .pins = n.cell("pinctrl-0") orelse 0, .lanes = if (combo) 1 else n.cell("num-lanes") orelse 2 };
            memory.addDevice(r.start, r.len);
        }
    };
    var l: Look = .{ .handle = handle };
    soc.tree.?.each(&l, Look.f);
    return l.phy;
}

// phys: in the port's own node or its child's, the bridge
var phy_cells: [3]u32 = undefined;

fn findPhy(host: *const fdt.Node) bool {
    const Look = struct {
        host: []const u8,
        found: bool = false,
        fn f(l: *@This(), n: *const fdt.Node) void {
            const own = n.name.ptr == l.host.ptr or (n.parent != null and n.parent.?.name.ptr == l.host.ptr);
            if (l.found or !own) return;
            phy_cells[0] = n.cellAt("phys", 0) orelse return;
            for (phy_cells[1..], 1..) |*c, i| c.* = n.cellAt("phys", i) orelse 0;
            l.found = true;
        }
    };
    var l: Look = .{ .host = host.name };
    soc.tree.?.each(&l, Look.f);
    return l.found;
}

fn startPhy(n: *const fdt.Node) bool {
    if (!findPhy(n)) return false;
    const phy = phyOf(phy_cells[0]);
    if (phy.base == 0) return false;
    applyPins(phy.pins);
    if (k3) return startPhyK3(phy.base, phy_cells[1]);
    const measured = resistors() orelse return false;
    if (phy.combo) change(power + 0x110, 1 << 3, 0); // PCIe, not USB
    for (0..phy.lanes) |i| {
        const lane = phy.base + 0x400 * i;
        change(lane + 0x50, 0xF << 8, (measured & 0xF) << 8 | 1 << 3);
        change(lane + 0x54, 1 << 5, 0);
        change(lane + 0x64, 0xF << 12, (measured >> 4 & 0xF) << 12 | 1 << 25);
        change(lane + 0x20, 7 << 29 | 1 << 22, 3 << 29);
        change(lane + 0x20, 0, 1 << 22);
        change(lane + 0x5C, 3 << 8, 1 << 8 | 1 << 10);
        change(lane + 0x08, 0xF << 7, 6 << 7);
    }
    change(phy.base + 0x18, 0, 1 << 10);
    change(phy.base + 0x48, 0xF << 16, 0);
    change(phy.base + 0x4C, 0, 1 << 4);
    return startPll(phy.base, phy.lanes);
}

fn startPll(base: usize, lanes: usize) bool {
    change(base + 0x48, 1 << 12 | 7 << 13, 1 << 13); // from 24 MHz
    for (0..lanes) |i| change(base + 0x400 * i + 0x08, 0, 1 << 11);
    return soc.until(base + 0x08, 1, 1, 500);
}

fn resistors() ?u32 {
    const combo = soc.tree.?.baseLike("spacemit,k1-combo-phy") orelse return null;
    memory.addDevice(combo, 4096);
    const port_a = power + 0x3CC;
    change(port_a, hold_phy | 1 << 8, 0);
    const result = combo + 0x84;
    if (read(result) & 1 << 10 == 0) {
        // Not measured by the firmware: it takes the PCIe side
        const was = read(port_a);
        change(power + 0x110, 1 << 3, 0);
        change(port_a, 0, 0x3F);
        const done = soc.until(result, 1 << 10, 1 << 10, 500);
        write(port_a, was);
        if (!done) return null;
    }
    return read(result) & 0xFF;
}

fn startPhyK3(phy: usize, group: u32) bool {
    if (group > 4) return false;
    const base = phy + 0x10_0000 * @as(usize, group);
    const lanes: usize = if (group < 2) 2 else 1;
    change(base + 0x58, 0xF << 12, 2 << 12);
    change(base + 0x5C, 1 << 21, 0);
    for (0..lanes) |i| change(base + 0x400 * i + 0x50, 3, 0);
    change(base + 0x5C, 0, 1 << 20);
    write(base + 0x50, 1 | 1 << 2 | 0x65 << 8);
    change(base + 0x58, 0xF << 24, 0);
    for (0..lanes) |i| {
        const lane = base + 0x400 * i;
        change(lane + 0x40, 0, 1 << 13);
        change(lane + 0x04, 1 << 6, 0);
        change(lane + 0x0C, 0, 1 << 2);
        write(lane + 0x60, 0xDF98_7810);
        change(lane + 0x64, 0x00FF_FFFF, 0x0028_88B4);
        change(lane + 0x08, 0, 1 << 11);
    }
    return soc.until(base + 0x08, 1, 1, 500);
}

// SD AND EMMC

// The controller's clock on and known. K1: 409.6 MHz / 2, the
// register of each at its place in the power unit. K3: as the
// firmware left it, at most 409.6 MHz.
pub fn startCard(n: *const fdt.Node, base: usize) ?u32 {
    if (power == 0) return null;
    if (k3) return 409_600_000;
    const own: usize = switch (base) {
        0xD428_0000 => 0x54,
        0xD428_0800 => 0x58,
        0xD428_1000 => 0xE0,
        else => return null,
    };
    change(power + 0x54, 0, 1 << 3 | 1); // the bus side of all three
    change(power + own, 7 << 8 | 7 << 5, 1 << 11 | 1 << 8 | 1 << 4 | 1 << 1);
    clock.delayUs(100);
    memory.addDevice(base, 4096);
    if (n.prop("no-sd") != null) change(base + 0x114, 0, 1 << 12); // eMMC
    return 204_800_000;
}

// ETHERNET
// Its register in the power unit: the bus clock 0, out of
// reset 1, RGMII 2 (K3: 3-4, with the transmit clock 8). The
// next: delays of receive and transmit clock in small steps.

pub fn startEthernet(n: *const fdt.Node) bool {
    if (power == 0 or !std.mem.startsWith(u8, n.prop("phy-mode") orelse return false, "rgmii")) return false;
    const control = power + (n.cellAt("spacemit,apmu", 1) orelse return false);
    const delays = if (k3) power + (n.cellAt("spacemit,apmu", 2) orelse return false) else control + 4;
    pins(n);
    change(control, if (k3) 3 << 3 else 0, 1 << 1 | 1 | @as(u32, if (k3) 1 << 3 | 1 << 8 else 1 << 2 | 1 << 13));
    var v: u32 = 1 | 1 << 16;
    for ([_][]const u8{ "rx-internal-delay-ps", "tx-internal-delay-ps" }, 0..) |name, i| {
        const tenths = 10 * @min(n.cell(name) orelse 0, 2800);
        const step: u32 = if (k3) 330 else 156; // tenths of a picosecond
        v |= @as(u32, @min((tenths + step / 2) / step, 255)) << @intCast(8 + 16 * i);
    }
    write(delays, v);
    const Look = struct {
        fn f(below: []const u8, c: *const fdt.Node) void { // the PHY's reset, on the bus or the PHY
            var up = c.parent;
            while (up) |u| : (up = u.parent) if (u.name.ptr == below.ptr) return letGo(c);
        }
    };
    soc.tree.?.each(n.name, Look.f);
    clock.delayUs(100_000);
    return true;
}

// USB 3 (K1: one port, a hub behind it on most boards)
// Its clock and resets: the power unit's 0x5C.

pub fn startUsb(n: *const fdt.Node) void {
    if (power == 0 or k3) return; // K3: as the firmware left it
    change(power + 0x5C, 0, 0xF << 8);
    clock.delayUs(2000);
    switches(n);
    const combo = phyOf(n.cellAt("phys", 1) orelse return);
    if (!combo.combo or resistors() == null) return;
    change(power + 0x110, 0, 1 << 3);
    write(combo.base + 0x68, 0);
    change(combo.base + 0x08, 0xF << 7, 2 << 7);
    change(combo.base + 0x48, 0xF << 16, 0xA << 16);
    if (!startPll(combo.base, 1)) soc.say("USB 3 PHY: not ready\n", .{});
}

// PINS

// The power switches on pins (regulator-fixed), and the resets
// of the hubs below `usb` let go
fn switches(usb: *const fdt.Node) void {
    const Look = struct {
        fn f(below: []const u8, n: *const fdt.Node) void {
            if (n.is("regulator-fixed")) {
                setPin(n, "gpio", n.prop("enable-active-high") != null);
            } else if (n.parent != null and n.parent.?.name.ptr == below.ptr) letGo(n);
        }
    };
    soc.tree.?.each(usb.name, Look.f);
    clock.delayUs(10_000);
}

// The reset pins (flag 1: active low) off
fn letGo(n: *const fdt.Node) void {
    setPin(n, "reset-gpios", (n.cellAt("reset-gpios", 3) orelse return) & 1 != 0);
}

// The property's cells: the controller, bank, pin, flags
fn setPin(n: *const fdt.Node, name: []const u8, high: bool) void {
    const t = soc.tree.?;
    const base = t.baseLike(if (k3) "spacemit,k3-gpio" else "spacemit,k1-gpio") orelse return;
    if (t.baseOf(n.cell(name) orelse return) != base) return;
    const bank = n.cellAt(name, 1) orelse return;
    const pin = n.cellAt(name, 2) orelse return;
    if (bank > 3 or pin > 31) return;
    memory.addDevice(base, 4096);
    // A bank's registers, `step` apart: level, direction, set, clear
    const at = base + if (bank == 3) 0x100 else @as(usize, if (k3) 0x40 else 4) * bank;
    const step: usize = if (k3) 4 else 0x0C;
    const bit = @as(u32, 1) << @intCast(pin);
    write(at + step * @as(usize, if (high) 2 else 3), bit);
    change(at + step, 0, bit); // an output
}

fn pins(n: *const fdt.Node) void {
    applyPins(n.cell("pinctrl-0") orelse return);
}

// The functions of a group of pins: in the children's pinmux,
// pin << 16 | function. Pulls and strengths stay as they are.
fn applyPins(group: u32) void {
    if (group == 0) return;
    const Look = struct {
        group: u32,
        base: usize,
        fn f(l: *@This(), n: *const fdt.Node) void {
            const up = n.parent orelse return;
            if (up.cell("phandle") != l.group) return;
            var i: usize = 0;
            while (n.cellAt("pinmux", i)) |m| : (i += 1) {
                const pin = m >> 16;
                const slot: usize = if (k3) (if (pin <= 130) pin else pin + 2) else if (pin <= 85) pin + 1 else if (pin <= 97) pin + 24 else continue;
                change(l.base + 4 * slot, 7, m & 7);
            }
        }
    };
    const base = soc.tree.?.baseLike(if (k3) "spacemit,k3-pinctrl" else "spacemit,k1-pinctrl") orelse return;
    memory.addDevice(base, 4096);
    var l: Look = .{ .group = group, .base = base };
    soc.tree.?.each(&l, Look.f);
}
