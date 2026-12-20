// RISC-V idling and traps (cpu.zig): `wfi`, woken by the timer
// armed 1 ms ahead, through stimecmp (Sstc) or the SBI. wfi
// wakes for any interrupt sie lets through, sstatus.SIE or not.
const std = @import("std");
const arch = @import("../../arch.zig");
const sbi = @import("../../arch/sbi.zig");
const clock = @import("clock.zig");
const machine = @import("machine_riscv64.zig");
const imsic = @import("imsic.zig");
const plic = @import("plic.zig");
const switching = @import("switch_riscv64.zig");

const never = std.math.maxInt(u64);

// sie and sip bits
const software = 1 << 1;
const timer = 1 << 5;
const external = 1 << 9;

var ticks_per_ms: u64 = 1;

pub fn init() bool {
    ticks_per_ms = @max(1, clock.timestampRate() / 1000);
    startTraps(0);
    return true;
}

// This core's traps to ZDOS, its three interrupts let through;
// sstatus.SIE stays off
fn startTraps(index: usize) void {
    switching.setCoreIndex(index);
    switching.installVector();
    setTimer(never);
    var on: u64 = software | timer;
    if (imsic.present()) {
        imsic.enableHart();
        on |= external;
    } else if (index == 0 and plic.present()) on |= external;
    asm volatile ("csrw sie, %[v]"
        :
        : [v] "r" (on),
    );
}

fn setTimer(at: u64) void {
    if (!machine.has_sstc) return sbi.setTimer(at);
    asm volatile ("csrw 0x14D, %[v]" // stimecmp
        :
        : [v] "r" (at),
    );
}

// Once tasks switch, the timer's interrupt is taken
// (switch_riscv64.zig) and wfi waits for it
pub var ticking = false;

pub fn wait() void {
    if (ticking) return asm volatile ("wfi" ::: "memory");
    nextTick();
    asm volatile ("wfi" ::: "memory");
    clearKick();
}

// FOR TASK SWITCHING (switch_riscv64.zig)

pub fn nextTick() void {
    setTimer(arch.timestamp() + ticks_per_ms);
}

// The next interrupt at nanos() == at (null: none; past: at once)
pub fn armDeadline(at: ?u64) void {
    setTimer(if (at) |ns| clock.timestampAt(ns) else never);
}

// A kick (another hart's software interrupt) ends
pub fn clearKick() void {
    asm volatile ("csrci sip, 2" ::: "memory");
}

// OTHER CORES (smp_riscv64.zig)

// True: it sleeps with its own timer
pub fn initOtherCore(index: usize) bool {
    startTraps(index);
    return true;
}

// For up to us; a kick or a device's message ends it sooner.
// Interrupts stay off here: what woke it is taken by hand.
pub fn sleepOtherCore(_: bool, us: u32) void {
    setTimer(arch.timestamp() + @max(1, ticks_per_ms * us / 1000));
    asm volatile ("wfi" ::: "memory");
    setTimer(never);
    clearKick();
    if (!imsic.present()) return;
    var n: u32 = 0;
    while (n < 8 and imsic.claim() != 0) n += 1;
}

// THE CRASH SCREEN

var crashed = std.atomic.Value(bool).init(false);

pub fn causeName(cause: u64) []const u8 {
    return switch (cause) {
        0 => "Instruction address misaligned",
        1 => "Instruction access fault",
        2 => "Illegal instruction",
        3 => "Breakpoint",
        4 => "Load address misaligned",
        5 => "Load access fault",
        6 => "Store address misaligned",
        7 => "Store access fault",
        12 => "Instruction page fault",
        13 => "Load page fault",
        15 => "Store page fault",
        else => "Trap",
    };
}

pub fn crash(cause: u64, pc: u64, value: u64) noreturn {
    // Once: not for a fault while it is shown, or another core's:
    if (!crashed.swap(true, .acq_rel)) {
        var buf: [256]u8 = undefined;
        const text = std.fmt.bufPrint(&buf,
            \\
            \\*** CPU exception: {s} (cause {x})
            \\PC={x:0>16} STVAL={x:0>16}
            \\System halted. Restart the computer.
            \\
        , .{ causeName(cause), cause, pc, value }) catch "\n*** CPU exception. System halted.\n";
        const console = @import("console.zig");
        console.setColor(15, 4);
        console.write(text);
    }
    while (true) asm volatile ("csrci sstatus, 2; wfi");
}
