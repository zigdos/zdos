// The serial port, from ACPI's SPCR: a PL011 or a 16550 at I/O
// ports or in memory (Raspberry Pi mini UART: registers 4 bytes
// apart), left as the firmware set it up. Without SPCR: COM1 on
// x86_64 if it answers; on RISC-V the device tree's 16550, or
// the SBI's console. The I/O-port 16550 works by its
// interrupt once tasks run (drivers/serial/buffered.zig), the
// others are polled.
const std = @import("std");
const builtin = @import("builtin");
const acpi = @import("acpi.zig");
const mmio = @import("../../arch/mmio.zig");
const irq = @import("irq.zig");
const cpu_x86 = if (builtin.cpu.arch == .x86_64) @import("cpu_x86_64.zig") else struct {};
const uart = @import("../../drivers/serial/uart16550.zig");
const x86_port = if (builtin.cpu.arch == .x86_64) @import("../../arch/x86_port.zig") else struct {};

// I/O ports exist on x86_64 only
const has_ports = builtin.cpu.arch == .x86_64;
const riscv = builtin.cpu.arch == .riscv64;
const switching = @import("switching.zig");
const machine = if (riscv) @import("machine_riscv64.zig") else struct {};
const firmware = if (riscv) @import("../../arch/sbi.zig") else struct {};
const Com = @import("../../drivers/serial/buffered.zig").Buffered(uart.Uart);
var com: if (has_ports) Com else void = undefined;

const Kind = enum { none, io16550, mmio16550, pl011, sbi };

var kind: Kind = .none;
var base: usize = 0; // memory address
var stride: usize = 1; // bytes between a memory-mapped 16550's registers

// 16550 registers
const thr = 0; // transmit / receive
const lsr = 5; // line status: bit 0 data ready, bit 5 transmitter empty

// SERIAL= of SYSTEM.CFG: on (output and keys), out (output
// only, no key polling) or off (unused)
pub const Mode = enum { on, out, off };
pub var mode: Mode = .on;

pub fn setMode(value: ?[]const u8) void {
    const v = std.mem.trim(u8, value orelse return, " \t\r");
    mode = if (std.ascii.eqlIgnoreCase(v, "off")) .off else if (std.ascii.eqlIgnoreCase(v, "out")) .out else .on;
}

// Whether keys come from it
pub fn input() bool {
    return kind != .none and mode == .on;
}

// Whether the console must look for them (no interrupt)
pub fn polled() bool {
    return input() and !(has_ports and kind == .io16550 and com.irq);
}

// After acpi.capture
pub fn init() void {
    if (fromSpcr()) return;
    switch (builtin.cpu.arch) {
        .x86_64 => probeCom1(),
        .riscv64 => fromMachine(),
        else => {},
    }
}

fn fromMachine() void {
    if (machine.serial) |s| {
        kind = .mmio16550;
        base = s.base;
        stride = s.stride;
    } else if (firmware.has(.console)) kind = .sbi;
}

fn probeCom1() void {
    if (!has_ports) return;
    const u = uart.Uart.probe(0x3F8) orelse return;
    com = .{ .chip = u };
    kind = .io16550;
}

// SPCR: interface type at 36, the base address (a Generic
// Address Structure) at 40: address space, bit width, bit
// offset, access size, address
fn fromSpcr() bool {
    const t = acpi.find("SPCR") orelse return false;
    if (t.len < 52) return false;
    const space = t[40];
    const bit_width = t[41];
    const access_size = t[43];
    const address = std.mem.readInt(u64, t[44..52], .little);
    if (address == 0) return false;
    kind = switch (t[36]) {
        0x03, 0x0D, 0x0E => .pl011, // ARM PL011, ARM SBSA UARTs (a PL011 subset)
        0x00, 0x01, 0x10, 0x12 => switch (space) { // 16550 kinds, BCM2835 mini UART
            0 => .mmio16550,
            1 => if (has_ports) .io16550 else return false,
            else => return false,
        },
        else => return false,
    };
    if (kind == .pl011 and space != 0) {
        kind = .none;
        return false;
    }
    if (kind == .io16550) {
        if (has_ports) com = .{ .chip = .{ .base = @intCast(address) } };
        return true;
    }
    base = @intCast(address);
    // QEMU's RISC-V table: 32 bits wide, but byte access (size 1)
    stride = if (access_size == 3 or (access_size == 0 and bit_width == 32)) 4 else 1;
    return true;
}

// INTERRUPTS (kernel/serial.zig): COM1's IRQ 4 through the
// I/O APIC; its task's wake and work

pub fn startInterrupts(wake: *const fn () void) bool {
    if (!has_ports or kind != .io16550 or mode == .off) return false;
    const vector = irq.allocVector(&onIrq, null) orelse return false;
    com.keys = mode == .on;
    com.startInterrupts(wake);
    if (!cpu_x86.routeIsa(4, vector)) {
        com.irq = false; // polled, as before
        return false;
    }
    return true;
}

fn onIrq(_: ?*anyopaque) void {
    if (has_ports) _ = com.interrupt();
    if (has_ports) if (line_hooks[1]) |h| {
        _ = h();
    };
}

pub fn service() void {
    if (has_ports and kind == .io16550) com.service();
}

pub fn setInputWake(f: *const fn () void) void {
    if (has_ports) com.input_wake = f;
}

// A panic, or no task for it
pub fn toPolled() void {
    if (has_ports and kind == .io16550) com.toPolled();
}

pub fn put(c: u8) void {
    if (mode == .off) return;
    switch (kind) {
        .none => {},
        .io16550 => if (has_ports) com.put(c),
        .mmio16550 => {
            while (memIn(lsr) & 0x20 == 0) {}
            memOut(thr, c);
        },
        .pl011 => {
            while (mmio.read32(base + 0x18) & 0x20 != 0) {} // FR.TXFF: the FIFO is full
            mmio.write32(base, c);
        },
        .sbi => if (riscv) firmware.consolePut(c),
    }
}

// A received byte, if one is waiting
pub fn get() ?u8 {
    if (mode != .on) return null;
    if (kind == .io16550) return if (has_ports) com.get() else null;
    const was = switching.disable();
    defer switching.restore(was);
    while (held.cmpxchgWeak(false, true, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
    defer held.store(false, .release);
    fetch();
    if (kept_count == 0) return null;
    const c = kept[kept_first];
    kept_first = (kept_first + 1) % kept.len;
    kept_count -= 1;
    return c;
}

// WITHOUT ITS INTERRUPT
// The chip keeps 16 bytes, 1.4 ms at 115200: the timer's tick
// empties it, whatever runs.

var kept: [1024]u8 = undefined;
var kept_first: usize = 0;
var kept_count: usize = 0;
var held = std.atomic.Value(bool).init(false);

// Core 0's tick, interrupts off
pub fn tick() void {
    if (mode != .on or (kind != .mmio16550 and kind != .pl011)) return;
    if (held.cmpxchgStrong(false, true, .acquire, .monotonic) != null) return;
    fetch();
    held.store(false, .release);
}

fn fetch() void {
    while (kept_count < kept.len) : (kept_count += 1) kept[(kept_first + kept_count) % kept.len] = next() orelse return;
}

fn next() ?u8 {
    switch (kind) {
        .none, .io16550 => return null,
        .mmio16550 => {
            if (memIn(lsr) & 0x01 == 0) return null;
            return memIn(thr);
        },
        .pl011 => {
            if (mmio.read32(base + 0x18) & 0x10 != 0) return null; // FR.RXFE: nothing received
            return @truncate(mmio.read32(base));
        },
        .sbi => return if (riscv) firmware.consoleGet() else null,
    }
}

// A 16550 register in memory: 32-bit accesses
// where they are 4 bytes apart, else bytes
fn memIn(reg: usize) u8 {
    const at = base + reg * stride;
    return if (stride == 4) @truncate(mmio.read32(at)) else @as(*volatile u8, @ptrFromInt(at)).*;
}

fn memOut(reg: usize, value: u8) void {
    const at = base + reg * stride;
    if (stride == 4) mmio.write32(at, value) else @as(*volatile u8, @ptrFromInt(at)).* = value;
}

// PROGRAMS' COM PORTS (kernel/comports.zig, x86_64): whether the
// console keeps port n (0: COM1), and their interrupts (3: COM2 and
// COM4, 4: COM1 and COM3). The console's own line 4 calls the
// ports' hook too
pub fn consoleUses(n: u8) bool {
    return has_ports and n == 0 and kind == .io16550 and mode != .off;
}

// Whether COM n (0 = COM1) is a 16550 (x86's 0x3F8, 0x2F8,
// 0x3E8, 0x2E8); its scratch register tells, nothing else is
// touched
pub fn uartAt(n: u8) bool {
    if (comptime !has_ports) return false;
    return n < 4 and (consoleUses(n) or scratchAnswers(n));
}

fn scratchAnswers(n: u8) bool {
    const at = [4]u16{ 0x3F8, 0x2F8, 0x3E8, 0x2E8 };
    const scratch = at[n] + 7;
    const was = x86_port.inb(scratch);
    defer x86_port.outb(scratch, was);
    for ([_]u8{ 0x5A, 0xA5 }) |v| {
        x86_port.outb(scratch, v);
        if (x86_port.inb(scratch) != v) return false;
    }
    return true;
}

var line_hooks: [2]?*const fn () bool = .{ null, null };

pub fn routeComIrq(line: u4, hook: *const fn () bool) bool {
    if (!has_ports or (line != 3 and line != 4)) return false;
    const k: usize = line - 3;
    line_hooks[k] = hook;
    // line 4 already the console's: its handler calls the hook
    if (line == 4 and kind == .io16550 and com.irq) return true;
    const vector = irq.allocVector(&comLine, @ptrFromInt(line)) orelse return false;
    return cpu_x86.routeIsa(line, vector);
}

fn comLine(ctx: ?*anyopaque) void {
    const line = @intFromPtr(ctx);
    if (line_hooks[line - 3]) |h| _ = h();
}
