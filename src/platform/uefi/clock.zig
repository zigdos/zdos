// Clock: date and time from the firmware's runtime services
// (RISC-V on QEMU: from the clock chip, rtc_riscv64.zig)
const std = @import("std");
const builtin = @import("builtin");
const uefi = std.os.uefi;
const platform = @import("../../platform.zig");
const arch = @import("../../arch.zig");
const Counter = @import("../../arch/counter.zig").Counter;
const wallclock = @import("../wallclock.zig");

const riscv = builtin.cpu.arch == .riscv64;
const chip = if (riscv) @import("../rtc_riscv64.zig") else struct {};

// UEFI has no millisecond counter: the TSC is calibrated
// against a 10 ms firmware Stall at startup (RISC-V: the time
// CSR, its rate as stated)
var tsc_start: u64 = 0;
var tsc_per_ms: u64 = 1;

pub fn init() void {
    tsc_start = arch.timestamp();
    if (statedRate()) |r| {
        tsc_per_ms = r / 1000;
    } else {
        _ = uefi.system_table.boot_services.?.stall(10_000);
        tsc_per_ms = @max(1, (arch.timestamp() - tsc_start) / 10);
    }
    startCounter();
    if (riscv) chip.find();
}

// RISC-V: Stall may be wrong (timebase_riscv64.zig)
fn statedRate() ?u64 {
    return if (riscv) @import("../timebase_riscv64.zig").rate() else null;
}

// Nanoseconds since startup from the counter
// millis uses (ARM64: at the rate the generic
// timer states), and its step
var counter: Counter = .{};

fn startCounter() void {
    counter.start = tsc_start;
    const stated = if (@hasDecl(arch, "counterRate")) arch.counterRate() else null;
    counter.setRate(stated orelse tsc_per_ms * 1000);
}

pub fn nanos() u64 {
    return counter.nanos(arch.timestamp());
}

pub fn resolution() u64 {
    return counter.resolution();
}

pub fn timestampRate() u64 {
    return tsc_per_ms * 1000;
}

pub fn millis() u64 {
    return (arch.timestamp() - tsc_start) / tsc_per_ms;
}

// The firmware's Stall, or by the counter (statedRate)
pub fn stall(us: usize) void {
    if (!riscv) {
        _ = uefi.system_table.boot_services.?.stall(us);
        return;
    }
    const start = arch.timestamp();
    const ticks = @as(u64, us) * tsc_per_ms / 1000;
    while (arch.timestamp() - start < ticks) std.atomic.spinLoopHint();
}

// In 10 ms steps when devices are polled (platform.idle)
pub fn sleep(ms: u32) void {
    if (platform.idle.hook == null) {
        stall(@as(usize, ms) * 1000);
        return;
    }
    var left = ms;
    while (true) {
        platform.idle.run();
        if (left == 0) return;
        const step = @min(left, 10);
        stall(@as(usize, step) * 1000);
        left -= step;
    }
}

pub fn now() ?platform.DateTime {
    return wallclock.now(&firmwareNow, millis());
}

// The date in ns from 1970, the same for all programs
pub fn realNanos() i64 {
    return wallclock.nanos(&firmwareNow, millis(), nanos());
}

// UEFI's GetTime: slow (the clock chip's ports), so only now and then
fn firmwareNow() ?platform.DateTime {
    if (riscv) if (chip.present()) return chip.now();
    var t: uefi.Time = undefined;
    if (uefi.system_table.runtime_services.getTime(&t, null) != .success) return null;
    return .{ .year = t.year, .month = t.month, .day = t.day, .hour = t.hour, .minute = t.minute, .second = t.second };
}

pub fn set(dt: platform.DateTime) bool {
    // Boards without a clock: kept here
    if (setHardware(dt)) wallclock.forget() else wallclock.keep(dt, millis());
    return true;
}

fn setHardware(dt: platform.DateTime) bool {
    if (riscv) if (chip.present()) return chip.set(dt);
    const rs = uefi.system_table.runtime_services;
    // Start from the current record to keep
    // its time zone and daylight fields
    var t: uefi.Time = undefined;
    if (rs.getTime(&t, null) != .success) return false;
    t.year = dt.year;
    t.month = dt.month;
    t.day = dt.day;
    t.hour = dt.hour;
    t.minute = dt.minute;
    t.second = dt.second;
    t.nanosecond = 0;
    return rs.setTime(&t) == .success;
}
