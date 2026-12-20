// Starting the other RISC-V harts (smp.zig) through the SBI's
// hart state calls. A hart starts with translation off and
// takes the page tables of core 0.
// Idle harts are woken by a software interrupt.
const std = @import("std");
const smp = @import("smp.zig");
const cpu = @import("cpu_riscv64.zig");
const clock = @import("clock.zig");
const machine = @import("machine_riscv64.zig");
const sbi = @import("../../arch/sbi.zig");

// What a starting hart needs (the offsets below are the entry's)
const Boot = extern struct {
    stack: u64, // 0
    satp: u64, // 8
    index: u64, // 16
};

var boot: Boot = undefined;

// a0: the hart's number, a1: the record
comptime {
    asm (
        \\.text
        \\.balign 4
        \\.globl zdos_riscv64_ap_start
        \\zdos_riscv64_ap_start:
        \\    ld sp, 0(a1)
        \\    ld a0, 16(a1)
        \\    ld t0, 8(a1)
        \\    sfence.vma
        \\    csrw satp, t0
        \\    sfence.vma
        \\    li t0, 0x6000
        \\    csrs sstatus, t0
        \\    fscsr zero
        \\    tail zdos_riscv64_ap_main
    );
}

extern const zdos_riscv64_ap_start: u8;

// Right after leaving the firmware: core 0 is the hart it
// started ZDOS on
pub fn reserve() void {
    smp.cores[0].hw_id = machine.boot_hart;
}

pub fn startAll(add: *const fn (hw_id: u64) ?smp.Started) void {
    if (!sbi.has(.harts) or !sbi.has(.ipi)) return;
    boot.satp = asm volatile ("csrr %[r], satp"
        : [r] "=r" (-> u64),
    );
    for (machine.harts()) |h| {
        if (h.id == machine.boot_hart) continue;
        const s = add(h.id) orelse return;
        if (!startOne(h.id, s)) return;
    }
}

// Then up to a second for the hart to report (smp.coreOnline).
// False: it may still come, so its number, stack, and record
// stay its own, and no more harts are started.
fn startOne(hart: u64, s: smp.Started) bool {
    boot.stack = s.stack_top;
    boot.index = s.index;
    asm volatile ("fence rw, rw" ::: "memory");
    if (!sbi.startHart(hart, @intFromPtr(&zdos_riscv64_ap_start), @intFromPtr(&boot))) return true;
    const until = clock.millis() + 1000;
    while (clock.millis() < until) {
        if (smp.onlineCount() > s.index) return true;
        std.atomic.spinLoopHint();
    }
    return false;
}

// A new hart, translation and floating point on, on its stack:
// its traps and timer, then the worker loop
export fn zdos_riscv64_ap_main(index: usize) callconv(.c) noreturn {
    smp.cores[index].sleeps_on_timer = cpu.initOtherCore(index);
    smp.workerLoop(index);
}

pub fn wake(c: *smp.Core) void {
    sbi.sendIpi(c.hw_id);
}

pub fn jobDone() void {
    sbi.sendIpi(machine.boot_hart);
}

// Kicked cores look again within 50 ms at the latest:
pub fn sleep(c: *smp.Core) void {
    cpu.sleepOtherCore(c.sleeps_on_timer, 50_000);
}
