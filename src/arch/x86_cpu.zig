// CPUID identification for 32- and 64-bit x86
const std = @import("std");

pub fn cpuid(leaf: u32, sub: u32) [4]u32 {
    var a: u32 = undefined;
    var b: u32 = undefined;
    var c: u32 = undefined;
    var d: u32 = undefined;
    asm volatile ("cpuid"
        : [a] "={eax}" (a),
          [b] "={ebx}" (b),
          [c] "={ecx}" (c),
          [d] "={edx}" (d),
        : [leaf] "{eax}" (leaf),
          [sub] "{ecx}" (sub),
    );
    return .{ a, b, c, d };
}

// AVX for programs, on the core it runs on: CR4.OSXSAVE and
// XCR0 = x87, SSE and AVX (not AVX-512) when the CPU has XSAVE
// and AVX. The bytes xsave then stores, 0 without AVX.
pub fn enableAvx() u32 {
    const ecx = cpuid(1, 0)[2];
    if (ecx & (1 << 26) == 0 or ecx & (1 << 28) == 0) return 0;
    var cr4 = asm volatile ("mov %%cr4, %[r]"
        : [r] "=r" (-> usize),
    );
    cr4 |= 1 << 18;
    asm volatile ("mov %[v], %%cr4"
        :
        : [v] "r" (cr4),
    );
    asm volatile ("xsetbv"
        :
        : [c] "{ecx}" (@as(u32, 0)),
          [a] "{eax}" (@as(u32, 7)),
          [d] "{edx}" (@as(u32, 0)),
    );
    return cpuid(0xD, 0)[1];
}

// "Intel(R) Pentium(R) 4 CPU 2.40GHz
// (family 15, model 2, stepping 7)"
pub fn name(buf: []u8) []const u8 {
    const v = cpuid(0, 0);
    var vendor: [12]u8 = undefined;
    std.mem.writeInt(u32, vendor[0..4], v[1], .little);
    std.mem.writeInt(u32, vendor[4..8], v[3], .little);
    std.mem.writeInt(u32, vendor[8..12], v[2], .little);

    var family: u32 = 0;
    var model: u32 = 0;
    var stepping: u32 = 0;
    if (v[0] >= 1) {
        const sig = cpuid(1, 0)[0];
        stepping = sig & 0xF;
        model = (sig >> 4) & 0xF;
        family = (sig >> 8) & 0xF;
        if (family == 0xF) family += (sig >> 20) & 0xFF;
        if (family == 0x6 or family >= 0xF) model += ((sig >> 16) & 0xF) << 4;
    }

    // The name string (Pentium 4 / Athlon and later):
    var brand_buf: [48]u8 = undefined;
    var brand: []const u8 = "";
    if (cpuid(0x8000_0000, 0)[0] >= 0x8000_0004) {
        for (0..3) |i| {
            const r = cpuid(0x8000_0002 + @as(u32, @intCast(i)), 0);
            for (r, 0..) |reg, j| std.mem.writeInt(u32, brand_buf[i * 16 + j * 4 ..][0..4], reg, .little);
        }
        brand = std.mem.trim(u8, std.mem.sliceTo(&brand_buf, 0), " ");
    }

    if (brand.len > 0) {
        return std.fmt.bufPrint(buf, "{s} (family {d}, model {d}, stepping {d})", .{ brand, family, model, stepping }) catch buf[0..0];
    }
    const known = if (std.mem.eql(u8, &vendor, "GenuineIntel")) intelName(family, model) else null;
    return std.fmt.bufPrint(buf, "{s}{s}{s} (family {d}, model {d}, stepping {d})", .{
        &vendor, if (known != null) " " else "", known orelse "", family, model, stepping,
    }) catch buf[0..0];
}

// Intel CPUs from before the name string.
fn intelName(family: u32, model: u32) ?[]const u8 {
    return switch (family) {
        4 => "486",
        5 => if (model == 4 or model == 8) "Pentium MMX" else "Pentium",
        6 => switch (model) {
            1 => "Pentium Pro",
            3, 5 => "Pentium II",
            6 => "Celeron",
            7, 8, 0xB => "Pentium III",
            0xA => "Pentium III Xeon",
            else => null,
        },
        else => null,
    };
}

// HOW IDLE CORES WAIT (/dev/latmode)
// hlt: the CPU may sleep deep, waking takes 20 us to about
// 1 ms; mwait: C1, a few us; poll: a busy wait, at once
// but the core never rests

pub const IdleMode = enum(u8) { hlt, mwait, poll };

var idle_mode: IdleMode = .hlt;
var idle_line: [64]u8 align(64) = undefined; // never written: only interrupts wake mwait

pub fn idleMode() IdleMode {
    return @atomicLoad(IdleMode, &idle_mode, .monotonic);
}

// The mode set (mwait without MONITOR/MWAIT: hlt)
pub fn setIdleMode(mode: IdleMode) IdleMode {
    const has_mwait = cpuid(1, 0)[2] & (1 << 3) != 0;
    const m: IdleMode = if (mode == .mwait and !has_mwait) .hlt else mode;
    @atomicStore(IdleMode, &idle_mode, m, .monotonic);
    return m;
}

// The idle task: until the next interrupt (poll: one pause)
pub fn idleWait() void {
    switch (idleMode()) {
        .hlt => asm volatile ("sti; hlt" ::: "memory"),
        .mwait => {
            const line = @intFromPtr(&idle_line);
            if (@import("builtin").cpu.arch == .x86_64) {
                asm volatile ("monitor"
                    :
                    : [a] "{rax}" (line),
                      [c] "{ecx}" (@as(u32, 0)),
                      [d] "{edx}" (@as(u32, 0)),
                    : "memory"
                );
            } else {
                asm volatile ("monitor"
                    :
                    : [a] "{eax}" (line),
                      [c] "{ecx}" (@as(u32, 0)),
                      [d] "{edx}" (@as(u32, 0)),
                    : "memory"
                );
            }
            // hint 0: C1; sti lets an interrupt end it
            asm volatile ("sti; mwait"
                :
                : [a] "{eax}" (@as(u32, 0)),
                  [c] "{ecx}" (@as(u32, 0)),
                : "memory"
            );
        },
        .poll => asm volatile ("sti; pause" ::: "memory"),
    }
}
