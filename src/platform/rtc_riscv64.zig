// QEMU's clock chip on RISC-V (Goldfish RTC): its UEFI firmware
// doesn't use it and starts at the same date each time.
// The time is nanoseconds from 1970: the low half at 0 (reading
// it holds the high one), the high half at 4; written high first.
// The firmware's page tables leave it out: read untranslated.
const std = @import("std");
const platform = @import("../platform.zig");
const wallclock = @import("wallclock.zig");
const acpi = @import("metal/acpi.zig");
const fdt = @import("metal/fdt.zig");
const mmio = @import("../arch/mmio.zig");
const riscv = @import("../arch/riscv64.zig");

const qemu_base = 0x101000; // the virt machine's; ACPI doesn't list it
var base: usize = 0; // 0: no such chip

// While the firmware runs: from the device tree, else by the
// maker in QEMU's ACPI tables
pub fn find() void {
    if (fdt.find()) |t| t.walk(&visit);
    if (base != 0) return;
    acpi.capture();
    const t = acpi.find("RHCT") orelse return;
    if (std.mem.eql(u8, t[10..16], "BOCHS ")) base = qemu_base;
}

fn visit(n: *const fdt.Node) void {
    if (!n.is("google,goldfish-rtc") or !n.enabled()) return;
    const r = n.reg() orelse return;
    base = @intCast(r.start);
}

pub fn present() bool {
    return base != 0;
}

pub fn now() ?platform.DateTime {
    const s = riscv.untranslated();
    const low = mmio.read32(base);
    const high = mmio.read32(base + 4);
    riscv.translated(s);
    const ns = @as(u64, high) << 32 | low;
    if (ns == 0) return null;
    return wallclock.fromSecs(@intCast(ns / std.time.ns_per_s));
}

pub fn set(dt: platform.DateTime) bool {
    const secs = std.math.cast(u64, wallclock.toSecs(dt)) orelse return false;
    const ns = std.math.mul(u64, secs, std.time.ns_per_s) catch return false;
    const s = riscv.untranslated();
    mmio.write32(base + 4, @truncate(ns >> 32));
    mmio.write32(base, @truncate(ns));
    riscv.translated(s);
    return true;
}
