// The RISC-V incoming MSI controller (IMSIC): a PCIe device
// raises interrupt n on a hart by writing n to its page
// (machine_riscv64.zig has the pages).
// Every hart that takes interrupts lets numbers 1-63 through;
// each is given to one device.
// The registers are CSRs: siselect names one, sireg is it.
// Without an IMSIC: plic.zig.
const machine = @import("machine_riscv64.zig");
const smp = @import("smp.zig");

const eidelivery = 0x70;
const eithreshold = 0x72;
const eip0 = 0x80; // pending, numbers 0-63
const eie0 = 0xC0; // enabled, the same numbers

const last_id = 63;
var next_id: u32 = 1;

pub const Msi = struct { address: u64, data: u32 };

pub fn present() bool {
    return machine.message_ids >= last_id and machine.messagePage(machine.boot_hart) != null;
}

fn set(register: u64, value: u64) void {
    asm volatile (
        \\csrw 0x150, %[r] // siselect
        \\csrw 0x151, %[v] // sireg
        :
        : [r] "r" (register),
          [v] "r" (value),
        : "memory"
    );
}

// This hart takes messages (sie.SEIE is the caller's)
pub fn enableHart() void {
    set(eithreshold, 0);
    set(eip0, 0); // none of the firmware's
    set(eie0, ~@as(u64, 1));
    set(eidelivery, 1);
}

// The most urgent one waiting, which ends (0: none)
pub fn claim() u32 {
    const top = asm volatile ("csrrw %[r], 0x15C, zero" // stopei
        : [r] "=r" (-> u64),
        :
        : "memory"
    );
    return @truncate(top >> 16 & 0x7FF);
}

pub fn allocMsi() ?Msi {
    return messageFor(0);
}

// A number of its own on core `target`
pub fn messageFor(target: usize) ?Msi {
    if (!present() or target >= smp.cores.len) return null;
    const page = machine.messagePage(smp.cores[target].hw_id) orelse return null;
    const id = @atomicRmw(u32, &next_id, .Add, 1, .monotonic);
    if (id > last_id) return null;
    return .{ .address = page, .data = id };
}
