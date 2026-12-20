// The data cache, for devices that don't see it: written back
// or dropped, a line at a time. ARM64's way, RISC-V's standard
// one (Zicbom), or T-Head's own (C906, C910), whose
// instructions take the address in a0.
const builtin = @import("builtin");
const arch = builtin.cpu.arch;

pub const Way = enum { none, standard, thead };
pub var way: Way = .none; // none: devices see the cache
pub var line: usize = 64;

pub inline fn apart() bool {
    return arch != .x86_64 and way != .none;
}

// Before a device reads or writes the range
pub fn flush(range: []const u8) void {
    if (!apart()) return;
    if (arch == .aarch64) return each(range, "dc civac, %[a]");
    switch (way) {
        .none => {},
        .standard => each(range, ".4byte 0x0025200F"), // cbo.flush
        .thead => each(range, ".4byte 0x0275000B"), // th.dcache.civa
    }
}

// After a device wrote it: whole lines only
pub fn drop(range: []const u8) void {
    if (!apart()) return;
    if (arch == .aarch64) return each(range, "dc ivac, %[a]");
    switch (way) {
        .none => {},
        .standard => each(range, ".4byte 0x0005200F"), // cbo.inval
        .thead => each(range, ".4byte 0x0265000B"), // th.dcache.iva
    }
}

inline fn each(range: []const u8, comptime code: []const u8) void {
    const step = if (arch == .aarch64) smallestLine() else line;
    var at = @intFromPtr(range.ptr) & ~(step - 1);
    const end = @intFromPtr(range.ptr) + range.len;
    while (at < end) : (at += step) {
        if (arch == .aarch64) asm volatile (code
            :
            : [a] "r" (at),
            : "memory"
        ) else asm volatile (code
            :
            : [a] "{a0}" (at),
            : "memory"
        );
    }
    if (arch == .aarch64) asm volatile ("dsb sy" ::: "memory") else {
        if (way == .thead) asm volatile (".4byte 0x0190000B" ::: "memory"); // th.sync.s
        asm volatile ("fence iorw, iorw" ::: "memory");
    }
}

fn smallestLine() usize {
    const type_register = asm ("mrs %[v], ctr_el0"
        : [v] "=r" (-> u64),
    );
    return @as(usize, 4) << @intCast(type_register >> 16 & 0xF);
}
