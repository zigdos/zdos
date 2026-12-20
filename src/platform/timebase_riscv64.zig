// The rate of RISC-V's time CSR as the firmware states it: ACPI
// (RHCT: ticks per second at 40) or the device tree.
// QEMU's UEFI firmware returns from Stall(10 ms) within
// microseconds: no clock can be calibrated by it.
const std = @import("std");
const acpi = @import("metal/acpi.zig");
const fdt = @import("metal/fdt.zig");

var from_tree: ?u64 = null;

// While the firmware runs; null: not stated
pub fn rate() ?u64 {
    acpi.capture();
    if (acpi.find("RHCT")) |t| if (t.len >= 48) {
        const r = std.mem.readInt(u64, t[40..48], .little);
        if (r >= 1000) return r;
    };
    if (fdt.find()) |t| t.walk(&visit);
    return from_tree;
}

fn visit(n: *const fdt.Node) void {
    if (from_tree != null) return;
    const r = n.number("timebase-frequency") orelse return;
    if (r >= 1000) from_tree = r;
}
