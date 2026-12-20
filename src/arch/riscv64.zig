// RISC-V code (RV64GC); the contracts are in arch.zig.
const std = @import("std");
const sbi = @import("sbi.zig");

// The time CSR: a fixed rate (often 10-24 MHz) since power-on.
pub fn timestamp() u64 {
    return asm volatile ("rdtime %[ret]"
        : [ret] "=r" (-> u64),
    );
}

// None a supervisor may read
pub fn hardwareRandom() ?u64 {
    return null;
}

pub const timestamp_is_cpu_clock = false;

// "SiFive U74", from the IDs the SBI gives.
pub fn cpuName(buf: []u8) []const u8 {
    const vendor = sbi.vendorId();
    const id = sbi.archId();
    const maker: ?[]const u8 = switch (vendor) {
        0x029 => "Microchip",
        0x127 => "MIPS",
        0x31E => "Andes",
        0x489 => "SiFive",
        0x5B7 => "T-Head",
        0x61F => "Ventana",
        0x67E => "StarFive",
        0x710 => "SpacemiT",
        else => null,
    };
    if (vendor == 0x489 and id == 0x8000_0000_0000_0007) return print(buf, "SiFive U74", .{});
    if (vendor == 0 and id == 42) return print(buf, "QEMU RISC-V", .{});
    if (maker) |m| return print(buf, "{s} RISC-V, architecture 0x{x}", .{ m, id });
    return print(buf, "RISC-V, vendor 0x{x}, architecture 0x{x}", .{ vendor, id });
}

fn print(buf: []u8, comptime fmt: []const u8, args: anytype) []const u8 {
    return std.fmt.bufPrint(buf, fmt, args) catch buf[0..0];
}

// The standard convention (LP64D). UEFI firmware may be built
// without floating point arguments: UEFI calls have none.
pub const cc: std.builtin.CallingConvention = .{ .riscv64_lp64 = .{} };

pub const callOnStack: *const fn (arg: *const anyopaque, func: *const anyopaque, stack_top: usize, saved: *usize) callconv(cc) u8 = @ptrCast(&callOnStackAsm);

pub const exitTo: *const fn (saved: usize, code: u8) callconv(cc) noreturn = @ptrCast(&exitToAsm);

// What both ways back restore: ra, s0-s11, fs0-fs11, and the
// rounding mode, 208 bytes from sp
const restore_and_return =
    \\ld ra, 0(sp)
    \\ld s0, 8(sp)
    \\ld s1, 16(sp)
    \\ld s2, 24(sp)
    \\ld s3, 32(sp)
    \\ld s4, 40(sp)
    \\ld s5, 48(sp)
    \\ld s6, 56(sp)
    \\ld s7, 64(sp)
    \\ld s8, 72(sp)
    \\ld s9, 80(sp)
    \\ld s10, 88(sp)
    \\ld s11, 96(sp)
    \\fld fs0, 104(sp)
    \\fld fs1, 112(sp)
    \\fld fs2, 120(sp)
    \\fld fs3, 128(sp)
    \\fld fs4, 136(sp)
    \\fld fs5, 144(sp)
    \\fld fs6, 152(sp)
    \\fld fs7, 160(sp)
    \\fld fs8, 168(sp)
    \\fld fs9, 176(sp)
    \\fld fs10, 184(sp)
    \\fld fs11, 192(sp)
    \\ld t0, 200(sp)
    \\fscsr t0
    \\addi sp, sp, 208
    \\ret
;

// a0 arg, a1 func, a2 stack_top, a3 saved. s0 keeps the
// stack pointer of the caller while func runs.
// 16-byte aligned stack.
fn callOnStackAsm() callconv(.naked) void {
    asm volatile (
        \\addi sp, sp, -208
        \\sd ra, 0(sp)
        \\sd s0, 8(sp)
        \\sd s1, 16(sp)
        \\sd s2, 24(sp)
        \\sd s3, 32(sp)
        \\sd s4, 40(sp)
        \\sd s5, 48(sp)
        \\sd s6, 56(sp)
        \\sd s7, 64(sp)
        \\sd s8, 72(sp)
        \\sd s9, 80(sp)
        \\sd s10, 88(sp)
        \\sd s11, 96(sp)
        \\fsd fs0, 104(sp)
        \\fsd fs1, 112(sp)
        \\fsd fs2, 120(sp)
        \\fsd fs3, 128(sp)
        \\fsd fs4, 136(sp)
        \\fsd fs5, 144(sp)
        \\fsd fs6, 152(sp)
        \\fsd fs7, 160(sp)
        \\fsd fs8, 168(sp)
        \\fsd fs9, 176(sp)
        \\fsd fs10, 184(sp)
        \\fsd fs11, 192(sp)
        \\frcsr t0
        \\sd t0, 200(sp)
        \\sd sp, 0(a3)
        \\mv s0, sp
        \\andi sp, a2, -16
        \\jalr a1
        \\mv sp, s0
        \\
    ++ restore_and_return);
}

// a0: where callOnStack saved the registers, a1: the result;
// returns as callOnStack does.
fn exitToAsm() callconv(.naked) void {
    asm volatile (
        \\mv sp, a0
        \\andi a0, a1, 0xff
        \\
    ++ restore_and_return);
}

// tp: what thread_local accesses read.
pub fn setThreadPointer(tp: usize) void {
    asm volatile ("mv tp, %[v]"
        :
        : [v] "r" (tp),
        : "memory"
    );
}

// New code reaches the instruction fetch of every hart:
// fence.i works on this one only, the SBI asks the others.
pub fn syncCode(code: []const u8) void {
    if (code.len == 0) return;
    asm volatile (
        \\fence rw, rw
        \\.4byte 0x0000100f // fence.i
        ::: "memory");
    sbi.fenceCodeEverywhere();
}

// For registers the firmware's page tables leave out: address
// translation off (every address is its own), and interrupts
// too, until translated
pub const Untranslated = struct { satp: u64, sstatus: u64 };

pub inline fn untranslated() Untranslated {
    const sstatus = asm volatile ("csrrci %[r], sstatus, 2"
        : [r] "=r" (-> u64),
        :
        : "memory"
    );
    const satp = asm volatile ("csrrw %[r], satp, zero\nsfence.vma"
        : [r] "=&r" (-> u64),
        :
        : "memory"
    );
    return .{ .satp = satp, .sstatus = sstatus };
}

pub inline fn translated(s: Untranslated) void {
    asm volatile ("csrw satp, %[v]\nsfence.vma"
        :
        : [v] "r" (s.satp),
        : "memory"
    );
    if (s.sstatus & 2 != 0) asm volatile ("csrsi sstatus, 2" ::: "memory");
}
