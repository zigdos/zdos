// Task switching on RISC-V for tasks.zig. Every trap (timer,
// kicks, devices, faults) enters zdos_riscv64_trap_entry, and
// yield joins it as if it were one: the state is saved on the
// stack of the task, the scheduler called with sp, and the
// state it returns resumed.
// ZDOS and its programs run in supervisor mode.
//
// A saved state (528 bytes, from the stack pointer up): sepc,
// x1-x31 (8-255), sstatus (256), fcsr (264), f0-f31 (272-527).
// tp is saved but never restored: tasks.zig sets it.
//
// Vector registers (vector_riscv64.zig), only those of a task
// that was interrupted after using them (sstatus.VS dirty):
// above the state, vstart, vl, vtype, vcsr, and v0-v31. A
// yield drops them, as any call may.
//
// sscratch points to the core's record (Record), which also
// tells its number: tp is the programs'.
//
// Stack guards (memory.allocStack): the stub keeps what it
// needs in the record and touches both ends of the state's
// room before it uses it. If that faults, the stack ran into
// the guard: the trap inside the trap sees `saving` and puts
// the first state on the overflow stack of the core.
const cpu = @import("cpu_riscv64.zig");
const imsic = @import("imsic.zig");
const irq = @import("irq.zig");
const plic = @import("plic.zig");
const fault = @import("fault.zig");
const sbi = @import("../../arch/sbi.zig");
const smp = @import("smp.zig");
const memory = @import("memory.zig");
const paging = @import("paging.zig");
const serial = @import("serial.zig");
const vector = @import("../vector_riscv64.zig");
const Why = @import("switching.zig").Why;
const Callback = @import("switching.zig").Callback;
const platform = @import("../../platform.zig");
const abi = @import("../../kernel/abi.zig");

const frame_size = 528;
const Frame = extern struct {
    pc: u64,
    x: [31]u64, // x1 first
    status: u64,
    fcsr: u64,
    f: [32]u64,
};

// sstatus: interrupts on, on after sret, sret to supervisor
// mode, floating point on
const sie = 1 << 1;
const spie = 1 << 5;
const spp = 1 << 8;
const fs = 3 << 13;
// The vector registers on and clean; with the other: written
const vs_initial = 1 << 9;
const vs_dirty = 1 << 10;

// A cause the CPU never gives (24-31 are left to software)
const cause_yield = 24;

// The offsets are the stub's
const Record = extern struct {
    t0: u64 = 0, // 0
    t1: u64 = 0, // 8
    t1_first: u64 = 0, // 16: before `saving` is known
    sp: u64 = 0, // 24
    pc: u64 = 0, // 32
    status: u64 = 0, // 40
    cause: u64 = 0, // 48
    value: u64 = 0, // 56
    saving: u64 = 0, // 64: the try, 1 or 2
    overflow: u64 = 0, // 72: the overflow stack's top
    vector: u64 = 0, // 80: the room vector registers take
    pad: [5]u64 = @splat(0),
};

var records: [smp.max_cores]Record align(64) = [_]Record{.{}} ** smp.max_cores;

const overflow_size = 16 * 1024;
var overflow_stacks: [smp.max_cores][overflow_size]u8 align(16) = undefined;

comptime {
    if (@sizeOf(Frame) != frame_size or @sizeOf(Record) != 128) @compileError("switch_riscv64: the stub's offsets");
    asm (
        \\.text
        \\.balign 4
        \\.globl zdos_riscv64_trap_entry
        \\zdos_riscv64_trap_entry:
        \\    csrrw t0, sscratch, t0
        \\    sd t1, 16(t0)
        \\    ld t1, 64(t0)
        \\    bnez t1, 3f
        \\    ld t1, 16(t0)
        \\    sd t1, 8(t0)
        \\    csrrw t1, sscratch, t0
        \\    sd t1, 0(t0)
        \\    csrr t1, sepc
        \\    sd t1, 32(t0)
        \\    csrr t1, sstatus
        \\    sd t1, 40(t0)
        \\    csrr t1, scause
        \\    sd t1, 48(t0)
        \\    csrr t1, stval
        \\    sd t1, 56(t0)
        \\1:
        \\    // t0: the record, filled; the state's room touched:
        \\    sd sp, 24(t0)
        \\    li t1, 1
        \\2:
        \\    sd t1, 64(t0)
        \\    ld t1, 40(t0)
        \\    andi t1, t1, 0x400
        \\    beqz t1, 6f
        \\    ld t1, 80(t0)
        \\    sub sp, sp, t1
        \\6:
        \\    addi sp, sp, -528
        \\    sd zero, 520(sp)
        \\    sd zero, 0(sp)
        \\    sd zero, 64(t0)
        \\    j 5f
        \\3:
        \\    // It faulted: once more without old translations
        \\    addi t1, t1, -1
        \\    bnez t1, 4f
        \\    sfence.vma
        \\    ld sp, 24(t0)
        \\    li t1, 2
        \\    j 2b
        \\4:
        \\    // On the overflow stack, vector registers given up:
        \\    ld t1, 40(t0)
        \\    andi t1, t1, -1025
        \\    sd t1, 40(t0)
        \\    sd zero, 64(t0)
        \\    ld sp, 72(t0)
        \\    addi sp, sp, -528
        \\5:
        \\    sd ra, 8(sp)
        \\    ld t1, 24(t0)
        \\    sd t1, 16(sp)
        \\    sd gp, 24(sp)
        \\    sd tp, 32(sp)
        \\    ld t1, 0(t0)
        \\    sd t1, 40(sp)
        \\    ld t1, 8(t0)
        \\    sd t1, 48(sp)
        \\    sd t2, 56(sp)
        \\    sd s0, 64(sp)
        \\    sd s1, 72(sp)
        \\    sd a0, 80(sp)
        \\    sd a1, 88(sp)
        \\    sd a2, 96(sp)
        \\    sd a3, 104(sp)
        \\    sd a4, 112(sp)
        \\    sd a5, 120(sp)
        \\    sd a6, 128(sp)
        \\    sd a7, 136(sp)
        \\    sd s2, 144(sp)
        \\    sd s3, 152(sp)
        \\    sd s4, 160(sp)
        \\    sd s5, 168(sp)
        \\    sd s6, 176(sp)
        \\    sd s7, 184(sp)
        \\    sd s8, 192(sp)
        \\    sd s9, 200(sp)
        \\    sd s10, 208(sp)
        \\    sd s11, 216(sp)
        \\    sd t3, 224(sp)
        \\    sd t4, 232(sp)
        \\    sd t5, 240(sp)
        \\    sd t6, 248(sp)
        \\    ld t1, 32(t0)
        \\    sd t1, 0(sp)
        \\    ld t1, 40(t0)
        \\    sd t1, 256(sp)
        \\    frcsr t1
        \\    sd t1, 264(sp)
        \\    fsd f0, 272(sp)
        \\    fsd f1, 280(sp)
        \\    fsd f2, 288(sp)
        \\    fsd f3, 296(sp)
        \\    fsd f4, 304(sp)
        \\    fsd f5, 312(sp)
        \\    fsd f6, 320(sp)
        \\    fsd f7, 328(sp)
        \\    fsd f8, 336(sp)
        \\    fsd f9, 344(sp)
        \\    fsd f10, 352(sp)
        \\    fsd f11, 360(sp)
        \\    fsd f12, 368(sp)
        \\    fsd f13, 376(sp)
        \\    fsd f14, 384(sp)
        \\    fsd f15, 392(sp)
        \\    fsd f16, 400(sp)
        \\    fsd f17, 408(sp)
        \\    fsd f18, 416(sp)
        \\    fsd f19, 424(sp)
        \\    fsd f20, 432(sp)
        \\    fsd f21, 440(sp)
        \\    fsd f22, 448(sp)
        \\    fsd f23, 456(sp)
        \\    fsd f24, 464(sp)
        \\    fsd f25, 472(sp)
        \\    fsd f26, 480(sp)
        \\    fsd f27, 488(sp)
        \\    fsd f28, 496(sp)
        \\    fsd f29, 504(sp)
        \\    fsd f30, 512(sp)
        \\    fsd f31, 520(sp)
        \\    ld t1, 256(sp)
        \\    andi t1, t1, 0x400
        \\    beqz t1, 7f
        \\    .option push
        \\    .option arch, +v
        \\    csrr t1, vstart
        \\    sd t1, 528(sp)
        \\    csrr t1, vl
        \\    sd t1, 536(sp)
        \\    csrr t1, vtype
        \\    sd t1, 544(sp)
        \\    csrr t1, vcsr
        \\    sd t1, 552(sp)
        \\    csrw vstart, zero
        \\    csrr t1, vlenb
        \\    slli t1, t1, 3
        \\    addi t2, sp, 560
        \\    vs8r.v v0, (t2)
        \\    add t2, t2, t1
        \\    vs8r.v v8, (t2)
        \\    add t2, t2, t1
        \\    vs8r.v v16, (t2)
        \\    add t2, t2, t1
        \\    vs8r.v v24, (t2)
        \\    .option pop
        \\7:
        \\    mv a0, sp
        \\    ld a1, 48(t0)
        \\    ld a2, 56(t0)
        \\    call zdos_riscv64_trap
        \\    mv sp, a0
        \\    call zdos_riscv64_switch_finish
        \\// The state at sp, resumed (interrupts off: sepc is set)
        \\.globl zdos_riscv64_resume
        \\zdos_riscv64_resume:
        \\    fld f0, 272(sp)
        \\    fld f1, 280(sp)
        \\    fld f2, 288(sp)
        \\    fld f3, 296(sp)
        \\    fld f4, 304(sp)
        \\    fld f5, 312(sp)
        \\    fld f6, 320(sp)
        \\    fld f7, 328(sp)
        \\    fld f8, 336(sp)
        \\    fld f9, 344(sp)
        \\    fld f10, 352(sp)
        \\    fld f11, 360(sp)
        \\    fld f12, 368(sp)
        \\    fld f13, 376(sp)
        \\    fld f14, 384(sp)
        \\    fld f15, 392(sp)
        \\    fld f16, 400(sp)
        \\    fld f17, 408(sp)
        \\    fld f18, 416(sp)
        \\    fld f19, 424(sp)
        \\    fld f20, 432(sp)
        \\    fld f21, 440(sp)
        \\    fld f22, 448(sp)
        \\    fld f23, 456(sp)
        \\    fld f24, 464(sp)
        \\    fld f25, 472(sp)
        \\    fld f26, 480(sp)
        \\    fld f27, 488(sp)
        \\    fld f28, 496(sp)
        \\    fld f29, 504(sp)
        \\    fld f30, 512(sp)
        \\    fld f31, 520(sp)
        \\    ld t1, 264(sp)
        \\    fscsr t1
        \\    ld t1, 256(sp)
        \\    andi t2, t1, 0x400
        \\    beqz t2, 8f
        \\    .option push
        \\    .option arch, +v
        \\    csrw vstart, zero
        \\    csrr t3, vlenb
        \\    slli t3, t3, 3
        \\    addi t2, sp, 560
        \\    vl8re8.v v0, (t2)
        \\    add t2, t2, t3
        \\    vl8re8.v v8, (t2)
        \\    add t2, t2, t3
        \\    vl8re8.v v16, (t2)
        \\    add t2, t2, t3
        \\    vl8re8.v v24, (t2)
        \\    ld t2, 536(sp)
        \\    ld t3, 544(sp)
        \\    vsetvl zero, t2, t3
        \\    ld t2, 552(sp)
        \\    csrw vcsr, t2
        \\    ld t2, 528(sp)
        \\    csrw vstart, t2
        \\    .option pop
        \\8:
        \\    csrw sstatus, t1
        \\    ld t1, 0(sp)
        \\    csrw sepc, t1
        \\    // An interrupted lr / sc pair starts over:
        \\    sc.d zero, t1, (sp)
        \\    ld ra, 8(sp)
        \\    ld gp, 24(sp)
        \\    ld t0, 40(sp)
        \\    ld t1, 48(sp)
        \\    ld t2, 56(sp)
        \\    ld s0, 64(sp)
        \\    ld s1, 72(sp)
        \\    ld a0, 80(sp)
        \\    ld a1, 88(sp)
        \\    ld a2, 96(sp)
        \\    ld a3, 104(sp)
        \\    ld a4, 112(sp)
        \\    ld a5, 120(sp)
        \\    ld a6, 128(sp)
        \\    ld a7, 136(sp)
        \\    ld s2, 144(sp)
        \\    ld s3, 152(sp)
        \\    ld s4, 160(sp)
        \\    ld s5, 168(sp)
        \\    ld s6, 176(sp)
        \\    ld s7, 184(sp)
        \\    ld s8, 192(sp)
        \\    ld s9, 200(sp)
        \\    ld s10, 208(sp)
        \\    ld s11, 216(sp)
        \\    ld t3, 224(sp)
        \\    ld t4, 232(sp)
        \\    ld t5, 240(sp)
        \\    ld t6, 248(sp)
        \\    ld sp, 16(sp)
        \\    sret
        \\
        \\// yield: the record filled as a trap just after the call
        \\// would, the interrupts' state in sstatus.SPIE
        \\.balign 4
        \\.globl zdos_riscv64_yield
        \\zdos_riscv64_yield:
        \\    csrrci t2, sstatus, 2
        \\    csrr t0, sscratch
        \\    sd ra, 32(t0)
        \\    andi t1, t2, 2
        \\    slli t1, t1, 4
        \\    ori t1, t1, 0x100
        \\    andi t2, t2, -35
        \\    andi t2, t2, -1025
        \\    or t1, t1, t2
        \\    sd t1, 40(t0)
        \\    li t1, 24
        \\    sd t1, 48(t0)
        \\    sd zero, 56(t0)
        \\    j 1b
    );
}

extern const zdos_riscv64_trap_entry: u8;
extern fn zdos_riscv64_yield() callconv(.c) void;

// All traps to the stub (stvec, direct mode)
pub fn installVector() void {
    asm volatile ("csrw stvec, %[v]"
        :
        : [v] "r" (@intFromPtr(&zdos_riscv64_trap_entry)),
        : "memory"
    );
}

var callback: ?Callback = null;
var image_start: usize = 0;
var image_end: usize = 0;

pub fn setImage(start_addr: usize, size: usize) void {
    image_start = start_addr;
    image_end = start_addr + size;
}

// Code outside ZDOS's image is a program's (once the image is known)
pub fn inProgram(pc: usize) bool {
    return image_end != 0 and (pc < image_start or pc >= image_end);
}

// cause: scause (bit 63: an interrupt) or cause_yield; value:
// stval, the address a fault used
export fn zdos_riscv64_trap(frame: *Frame, cause: u64, value: u64) callconv(.c) usize {
    const sp = @intFromPtr(frame);
    const over = onOverflowStack(sp);
    if (cause == cause_yield) {
        if (over) return overflowed(frame, cause);
        const f = callback orelse return sp;
        return f(sp, .yield, false);
    }
    if (cause >> 63 == 0) return exception(frame, cause, value, over);
    var why: Why = .irq;
    switch (cause & 0xFF) {
        1 => cpu.clearKick(), // nothing to do: the switch below looks
        5 => {
            cpu.nextTick();
            if (coreIndex() == 0) serial.tick();
            why = .tick;
        },
        9 => takeExternal(),
        else => cpu.crash(cause, frame.pc, value),
    }
    if (over) return overflowed(frame, cause);
    const f = callback orelse return sp;
    return f(sp, why, inProgram(frame.pc));
}

// Devices' interrupts, until none waits
fn takeExternal() void {
    if (imsic.present()) {
        while (true) {
            const id = imsic.claim();
            if (id == 0) return;
            irq.dispatch(id);
        }
    }
    while (true) {
        const line = plic.claim();
        if (line == 0) return;
        irq.dispatch(line);
        plic.complete(line);
    }
}

// In a program's code it resumes in fault.entry, on the
// program's stack below the saved state and a gap; anywhere
// else (ZDOS's code) the crash screen
fn exception(frame: *Frame, cause: u64, value: u64, over: bool) usize {
    const page_fault = cause == 12 or cause == 13 or cause == 15;
    // Another core changed the entry and this TLB has the old one:
    if (page_fault and paging.allows(value, cause == 15, cause == 12)) {
        asm volatile ("sfence.vma %[a], zero"
            :
            : [a] "r" (value),
            : "memory"
        );
        if (!over) return @intFromPtr(frame);
    }
    if (over) return overflowed(frame, cause);
    const sig: u8 = switch (cause) {
        0, 4, 6 => 7, // SIGBUS
        2 => 4, // SIGILL
        3 => 5, // ebreak: SIGTRAP
        1, 5, 7, 12, 13, 15 => 11, // SIGSEGV
        else => cpu.crash(cause, frame.pc, value),
    };
    if (!fault.wanted(frame.pc, &inProgram)) cpu.crash(cause, frame.pc, value);
    const has_address = cause != 2 and cause != 3;
    // Far below the stack pointer into the guard (a big frame),
    // on the spare:
    const spare = if (has_address) memory.guardAt(value) else null;
    // The callers are read from sp; after an overflow from just
    // above the guard:
    const sp = if (spare) |g| g + memory.granule() else frame.x[1];
    // With a fault handler (abi.FaultContext): on the fault stack
    if (spare == null and platform.faults.resumable) if (platform.faults.stack.?(sig)) |top| {
        const ctx: *abi.FaultContext = @ptrFromInt((top - @sizeOf(abi.FaultContext)) & ~@as(usize, 15));
        ctx.signal = sig;
        ctx.kind = 0;
        ctx.addr = if (has_address) value else 0;
        @as(*Frame, @ptrCast(&ctx.pc)).* = frame.*;
        return newContext(@intFromPtr(ctx), &handlerEntry, @intFromPtr(ctx));
    };
    fault.last = .{ .signal = sig, .what = if (spare != null) "Stack overflow" else cpu.causeName(cause), .pc = frame.pc, .addr = if (has_address) value else 0, .sp = sp };
    const below = @intFromPtr(frame) - fault.gap;
    return newContext(spare orelse memory.guardAt(below) orelse below, &fault.entry, 0);
}

// Context signal (api.contextSignals): copies the trap Frame at
// saved into a FaultContext at the fault stack top and runs
// handlerEntry there (vector registers aren't carried)
fn redirect(saved: usize, sig: u8, top: usize) noreturn {
    const ctx: *abi.FaultContext = @ptrFromInt((top - @sizeOf(abi.FaultContext)) & ~@as(usize, 15));
    ctx.signal = sig;
    ctx.kind = 1;
    ctx.addr = 0;
    @as(*Frame, @ptrCast(&ctx.pc)).* = @as(*const Frame, @ptrFromInt(saved)).*;
    asm volatile (
        \\mv sp, %[s]
        \\jr %[f]
        :
        : [s] "r" (@intFromPtr(ctx)),
          [f] "r" (&handlerEntry),
          [ctx] "{a0}" (@intFromPtr(ctx)),
    );
    unreachable;
}

// On the fault stack: calls the fault handler and resumes the
// state it changed (status stays ZDOS's, no vector registers);
// a declined fault ends the program, a context signal resumes
fn handlerEntry(arg: usize) callconv(.c) noreturn {
    const ctx: *abi.FaultContext = @ptrFromInt(arg);
    if (platform.faults.call.?(ctx) or ctx.kind == 1) {
        const frame: *Frame = @ptrCast(&ctx.pc);
        frame.status = status() & ~@as(u64, sie | vs_dirty) | spie | spp | fs;
        // Interrupts off: one in the resume would change sepc
        asm volatile (
            \\csrci sstatus, 2
            \\mv sp, %[f]
            \\j zdos_riscv64_resume
            :
            : [f] "r" (@intFromPtr(frame)),
        );
        unreachable;
    }
    const f: platform.Fault = .{
        .signal = @intCast(ctx.signal),
        .what = "Fault",
        .pc = ctx.pc,
        .addr = ctx.addr,
        .sp = ctx.x[1],
    };
    platform.faults.handler.?(&f);
}

fn onOverflowStack(sp: usize) bool {
    const base = @intFromPtr(&overflow_stacks);
    return sp >= base and sp < base + @sizeOf(@TypeOf(overflow_stacks));
}

// The state didn't fit: its own stack ran into the guard.
// Program code goes on in fault.entry on the spare (SIGSEGV);
// ZDOS code can't: the crash screen.
fn overflowed(frame: *Frame, cause: u64) usize {
    const sp = frame.x[1];
    const spare = memory.guardAt(sp -% 1) orelse memory.guardAt(sp -% frame_size -% vector.room);
    if (spare == null or !fault.wanted(frame.pc, &inProgram)) {
        @import("console.zig").write("\n*** Stack overflow (ZDOS's code)");
        cpu.crash(cause, frame.pc, sp);
    }
    fault.last = .{ .signal = 11, .what = "Stack overflow", .pc = frame.pc, .addr = sp, .sp = spare.? + memory.granule() };
    return newContext(spare.?, &fault.entry, 0);
}

var finish: ?*const fn () void = null;

export fn zdos_riscv64_switch_finish() callconv(.c) void {
    if (finish) |f| f();
}

// SEVERAL CORES (tasks.zig)

pub fn setCoreIndex(i: usize) void {
    // The firmware may have left them on:
    asm volatile ("csrc sstatus, %[v]"
        :
        : [v] "r" (@as(u64, vs_initial | vs_dirty)),
    );
    if (vector.room != 0) asm volatile ("csrs sstatus, %[v]"
        :
        : [v] "r" (@as(u64, vs_initial)),
    );
    records[i].vector = vector.room;
    records[i].overflow = @intFromPtr(&overflow_stacks[i]) + overflow_size;
    asm volatile ("csrw sscratch, %[v]"
        :
        : [v] "r" (@intFromPtr(&records[i])),
        : "memory"
    );
}

// 0 while sscratch is the firmware's still
pub fn coreIndex() usize {
    const at = asm volatile ("csrr %[r], sscratch"
        : [r] "=r" (-> usize),
    );
    const base = @intFromPtr(&records);
    if (at < base or at >= base + @sizeOf(@TypeOf(records))) return 0;
    return (at - base) / @sizeOf(Record);
}

// Another core joins: its own timer ticking, interrupts on
pub fn startCore() bool {
    if (!smp.cores[coreIndex()].sleeps_on_timer) return false;
    cpu.nextTick();
    asm volatile ("csrsi sstatus, 2" ::: "memory");
    return true;
}

// An idle core with work: a software interrupt
pub fn kick(i: usize) void {
    sbi.sendIpi(smp.cores[i].hw_id);
}

// Switching on: the timer ticking, interrupts on for good.
// False if the image is unknown. done: after each switch, on
// the new stack.
pub fn start(f: Callback, done: *const fn () void) bool {
    if (image_end == 0) return false;
    setCoreIndex(0);
    paging.setFaultStacks(true);
    callback = f;
    finish = done;
    platform.faults.resumable = true; // handlerEntry
    platform.faults.redirect = &redirect;
    cpu.ticking = true;
    cpu.nextTick();
    asm volatile ("csrsi sstatus, 2" ::: "memory");
    return true;
}

// A new task's first state: as if interrupted just before
// entry(arg), on its stack, with interrupts on
pub fn newContext(top: usize, entry: *const fn (arg: usize) callconv(.c) noreturn, arg: usize) usize {
    const stack = top & ~@as(usize, 15);
    const frame: *Frame = @ptrFromInt(stack - frame_size);
    frame.* = .{ .pc = @intFromPtr(entry), .x = @splat(0), .status = status() & ~@as(u64, sie | vs_dirty) | spie | spp | fs, .fcsr = 0, .f = @splat(0) };
    frame.x[1] = stack; // sp
    frame.x[9] = arg; // a0
    return @intFromPtr(frame);
}

fn status() u64 {
    return asm volatile ("csrr %[r], sstatus"
        : [r] "=r" (-> u64),
    );
}

// A call of f(arg) as the state to resume, below the saved
// state at sp; f must not return:
// it resumes sp itself (tasks.zig)
pub fn pushCall(sp: usize, f: *const fn (arg: usize) callconv(.c) noreturn, arg: usize) usize {
    return newContext(sp, f, arg);
}

pub fn yield() void {
    zdos_riscv64_yield();
}

// This core's timer interrupt at nanos()
// == at (null: none; past: at once)
pub fn armTimer(at: ?u64) void {
    cpu.armDeadline(at);
}

pub fn disable() usize {
    return asm volatile ("csrrci %[r], sstatus, 2"
        : [r] "=r" (-> usize),
        :
        : "memory"
    ) & sie;
}

pub fn restore(state: usize) void {
    if (state & sie != 0) asm volatile ("csrsi sstatus, 2" ::: "memory") else asm volatile ("csrci sstatus, 2" ::: "memory");
}

// The idle task: until the next interrupt (/dev/latmode):
//   wfi: the core may stop its clock, the default
//   poll: a busy wait, waking at once
pub const IdleMode = enum(u8) { wfi, poll };

var idle_mode: IdleMode = .wfi;

pub fn idleMode() IdleMode {
    return @atomicLoad(IdleMode, &idle_mode, .monotonic);
}

pub fn setIdleMode(mode: IdleMode) IdleMode {
    @atomicStore(IdleMode, &idle_mode, mode, .monotonic);
    return mode;
}

pub fn idle() void {
    switch (idleMode()) {
        .wfi => asm volatile ("wfi" ::: "memory"),
        .poll => asm volatile (".4byte 0x0100000f" ::: "memory"), // pause
    }
}
