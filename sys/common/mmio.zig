// Registers and shared memory at their full width
const builtin = @import("builtin");

pub inline fn read8(at: usize) u8 {
    return @as(*const volatile u8, @ptrFromInt(at)).*;
}

pub inline fn read16(at: usize) u16 {
    return switch (builtin.cpu.arch) {
        .x86, .x86_64 => asm volatile ("movw (%[p]), %[r]"
            : [r] "=r" (-> u16),
            : [p] "r" (at),
            : "memory"
        ),
        else => @as(*const volatile u16, @ptrFromInt(at)).*,
    };
}

pub inline fn read32(at: usize) u32 {
    return switch (builtin.cpu.arch) {
        .x86, .x86_64 => asm volatile ("movl (%[p]), %[r]"
            : [r] "=r" (-> u32),
            : [p] "r" (at),
            : "memory"
        ),
        else => @as(*const volatile u32, @ptrFromInt(at)).*,
    };
}

pub inline fn write8(at: usize, v: u8) void {
    @as(*volatile u8, @ptrFromInt(at)).* = v;
}

pub inline fn write16(at: usize, v: u16) void {
    @as(*volatile u16, @ptrFromInt(at)).* = v;
}

pub inline fn write32(at: usize, v: u32) void {
    @as(*volatile u32, @ptrFromInt(at)).* = v;
}

pub inline fn barrier() void {
    switch (builtin.cpu.arch) {
        .x86 => asm volatile ("lock; addl $0, (%%esp)" ::: "memory"),
        .x86_64 => asm volatile ("mfence" ::: "memory"),
        .aarch64 => asm volatile ("dmb sy" ::: "memory"),
        .riscv64 => asm volatile ("fence iorw, iorw" ::: "memory"),
        else => @compileError("no barrier"),
    }
}
