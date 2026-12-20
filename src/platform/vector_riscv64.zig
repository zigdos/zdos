// RISC-V's vector registers (the V extension, 1.0): used if
// every core has them, all of one size, as tasks move between
// cores. ZDOS itself doesn't use them.
const std = @import("std");
const sbi = @import("../arch/sbi.zig");
const acpi = @import("metal/acpi.zig");
const fdt = @import("metal/fdt.zig");

// Bytes a saved state takes (switch_riscv64.zig), 0: no V
pub var room: usize = 0;

const vs = 3 << 9; // sstatus
const largest = 64; // bytes per register: the room must be less than a stack guard

// While the firmware runs, on the first core
pub fn find() void {
    // T-Head's older cores: the draft 0.7.1, which some call "v" too
    if (sbi.vendorId() == 0x5B7 and sbi.archId() == 0) return;
    if (!everyCoreHas()) return;
    const was = asm volatile ("csrrs %[r], sstatus, %[v]"
        : [r] "=r" (-> u64),
        : [v] "r" (@as(u64, 1 << 9)),
    );
    if (asm volatile ("csrr %[r], sstatus"
        : [r] "=r" (-> u64),
    ) & vs == 0) return;
    const size = asm volatile ("csrr %[r], 0xC22" // vlenb
        : [r] "=r" (-> usize),
    );
    asm volatile ("csrw sstatus, %[v]"
        :
        : [v] "r" (was),
    );
    if (size >= 16 and size <= largest) room = 32 + 32 * size;
}

// The UEFI edition: on for good. Its tasks switch only inside
// calls, which keep no vector registers.
pub fn useHere() void {
    acpi.capture();
    find();
    if (room != 0) asm volatile ("csrs sstatus, %[v]"
        :
        : [v] "r" (@as(u64, 1 << 9)),
    );
}

// abi.CpuFeature bits
pub fn features() u64 {
    return if (room != 0) 1 else 0;
}

fn everyCoreHas() bool {
    if (fromAcpi()) |has| return has;
    const t = fdt.find() orelse return false;
    const Cores = struct { all: usize = 0, with: usize = 0 };
    var cores: Cores = .{};
    t.each(&cores, struct {
        fn f(c: *Cores, n: *const fdt.Node) void {
            if (!std.mem.startsWith(u8, n.prop("device_type") orelse return, "cpu") or !n.enabled()) return;
            c.all += 1;
            if (n.prop("riscv,isa-extensions")) |names| {
                var each = std.mem.splitScalar(u8, names, 0);
                while (each.next()) |e| if (std.ascii.eqlIgnoreCase(e, "v")) {
                    c.with += 1;
                };
            } else if (inString(n.prop("riscv,isa") orelse return)) c.with += 1;
        }
    }.f);
    return cores.all != 0 and cores.all == cores.with;
}

// RHCT: each string a kind of core has; null: no such table
fn fromAcpi() ?bool {
    const t = acpi.find("RHCT") orelse return null;
    if (t.len < 56) return null;
    var off: usize = std.mem.readInt(u32, t[52..56], .little);
    var strings: usize = 0;
    while (off + 8 <= t.len) {
        const len = std.mem.readInt(u16, t[off + 2 ..][0..2], .little);
        if (len < 8 or off + len > t.len) break;
        if (std.mem.readInt(u16, t[off..][0..2], .little) == 0) {
            const n = @min(std.mem.readInt(u16, t[off + 6 ..][0..2], .little), len - 8);
            if (!inString(t[off + 8 ..][0..n])) return false;
            strings += 1;
        }
        off += len;
    }
    return if (strings == 0) null else true;
}

// "rv64imafdcv_zicsr...": single letters up to the first '_'
fn inString(isa: []const u8) bool {
    const letters = std.mem.sliceTo(std.mem.sliceTo(isa, 0), '_');
    return letters.len > 4 and std.ascii.indexOfIgnoreCase(letters[4..], "v") != null;
}
