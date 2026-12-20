// RISC-V page tables for paging.zig: 4 KiB pages in 3 (Sv39),
// 4 (Sv48) or 5 levels (Sv57), larger blocks at every level.
// The fewest levels that reach all RAM and devices; more than
// 3 only if the firmware uses them, so the CPU has them.
// Physical attributes make devices uncached; with Svpbmt, or
// T-Head's bits, the screen is write-combined.
const memory = @import("memory.zig");
const machine = @import("machine_riscv64.zig");
const paging = @import("paging.zig");

pub const Layout = struct {
    page_shift: u6 = 12,
    index_bits: u6 = 9,
    levels: u3,
    block_from: u3 = 0,
    entries: usize = 512,
    table_bytes: usize = 4096,
    address_space: u64,
    nx: bool = false, // data isn't executable (set by paging.zig)
    // Memory types: T-Head's CPUs need each said
    ram: u64,
    device: u64,
    screen: u64, // and what allocDma gives
};

const valid = 1 << 0;
const read = 1 << 1;
const write = 1 << 2;
const execute = 1 << 3;
// Set here: not every CPU sets them by itself
const accessed_dirty = 3 << 6;
const non_cacheable = 1 << 61; // Svpbmt

// Bits 10-53: the page number; the rest are attributes
const number_mask: u64 = 0x003F_FFFF_FFFF_FC00;

pub fn supports(size: usize) bool {
    return size == 4096;
}

pub fn hasNx() bool {
    return true;
}

fn satp() u64 {
    return asm volatile ("csrr %[r], satp"
        : [r] "=r" (-> u64),
    );
}

// satp's mode: 8 Sv39, 9 Sv48, 10 Sv57
fn modeOf(levels: u64) u64 {
    return levels + 5;
}

pub fn prepare(size: usize) !Layout {
    if (!supports(size)) return error.UnsupportedPageSize;
    var top: u64 = 0;
    memory.forEachRange(&top, struct {
        fn f(t: *u64, _: u64, end: u64, _: memory.Kind) void {
            t.* = @max(t.*, end);
        }
    }.f);
    for (memory.devices[0..memory.device_count]) |d| top = @max(top, d.end);
    const firmware_mode = satp() >> 60;
    var levels: u3 = 3;
    while (levels < 5 and top > reach(levels) and modeOf(levels + 1) <= firmware_mode) levels += 1;
    return .{
        .levels = levels,
        .address_space = reach(levels),
        .ram = if (machine.thead) 7 << 60 else 0,
        .device = if (machine.thead) 9 << 60 else 0,
        .screen = if (machine.thead) 3 << 60 else if (machine.has_svpbmt) non_cacheable else 0,
    };
}

// Half of the virtual addresses: the others have their top
// bits set, so no physical address equals them
fn reach(levels: u3) u64 {
    return @as(u64, 1) << (11 + 9 * @as(u6, levels));
}

pub fn deviceDefaultTop(top: u64) u64 {
    return top;
}

// A page, or a block at an upper level: the same format
pub fn leaf(addr: u64, kind: paging.Kind, last: bool, l: Layout) u64 {
    _ = last;
    const e = addr >> 2 | valid | accessed_dirty;
    return switch (kind) {
        .guard => 0,
        .ram => e | l.ram | read | write | @as(u64, if (l.nx) 0 else execute),
        .ram_exec => e | l.ram | read | write | execute,
        .code => e | l.ram | read | execute,
        .device => e | l.device | read | write,
        .screen => e | read | write | l.screen,
    };
}

pub fn table(addr: u64) u64 {
    return addr >> 2 | valid;
}

pub fn leafAllows(e: u64, writing: bool, exec: bool) bool {
    return (!writing or e & write != 0) and (!exec or e & execute != 0);
}

pub fn isValid(e: u64) bool {
    return e & valid != 0;
}

// Without any permission: the next level's table
pub fn isTable(e: u64, last: bool) bool {
    return !last and e & (valid | read | write | execute) == valid;
}

pub fn tableOf(e: u64) [*]u64 {
    return @ptrFromInt((e & number_mask) << 2);
}

pub fn smaller(e: u64, addr: u64, child_last: bool, l: Layout) u64 {
    _ = .{ child_last, l };
    return addr >> 2 | (e & ~number_mask);
}

pub fn activate(root: [*]u64, l: Layout) void {
    asm volatile (
        \\fence rw, rw
        \\csrw satp, %[v]
        \\sfence.vma
        :
        : [v] "r" (modeOf(l.levels) << 60 | @intFromPtr(root) >> 12),
        : "memory"
    );
}

// Entries changed: this core's TLB dropped; the others follow
// at their next task switch (paging.syncTlb)
pub fn flush(l: Layout) void {
    _ = l;
    asm volatile (
        \\fence rw, rw
        \\sfence.vma
        ::: "memory");
}

// The trap entry is ZDOS's since startup (cpu_riscv64.zig)
pub fn ownCpuState() bool {
    return true;
}

pub fn stackPointer() u64 {
    return asm volatile ("mv %[r], sp"
        : [r] "=r" (-> u64),
    );
}
