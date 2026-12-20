// FIBERS: stacks of their own a thread switches between; a fiber's
// first word its data (GetFiberData reads it), the current one in
// the thread block's FiberData (GetCurrentFiber reads it there). A
// switch keeps the callee-saved registers, x87's control word and
// MXCSR, x86's exception chain and the block's stack bounds. A fiber
// returning ends its thread. FLS stays the thread's.
const std = @import("std");
const builtin = @import("builtin");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const memory = @import("memory.zig");
const threads = @import("threads.zig");
const teb = @import("teb.zig");
const cc = kern.cc;
const E = kern.E;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const PV = ?*anyopaque;

const arch = builtin.cpu.arch;
const ERROR_ALREADY_FIBER: DWORD = 1280;
const ERROR_ALREADY_THREAD: DWORD = 1281;

pub const START = *const fn (PV) callconv(cc) void;

const Fiber = extern struct {
    param: usize,
    sp: usize = 0, // its saved stack pointer
    stack: usize = 0, // its stack's memory (0: the thread's own)
    proc: usize = 0,
    chain: usize = 0xFFFFFFFF, // x86's exception chain
    base: usize = 0, // the stack's bounds
    limit: usize = 0,
};

fn current() ?*Fiber {
    return @ptrFromInt(kern.self().fiber);
}

fn setCurrent(f: ?*Fiber) void {
    const v = @intFromPtr(f);
    kern.self().fiber = v;
    teb.setFiber(v);
}

fn convert(param: PV) PV {
    if (current() != null) {
        kern.setError(ERROR_ALREADY_FIBER);
        return null;
    }
    const f = kern.a.create(Fiber) catch {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    f.* = .{ .param = @intFromPtr(param) };
    if (teb.stack()) |s| {
        f.base = s[0];
        f.limit = s[1];
    }
    setCurrent(f);
    return f;
}

pub fn ConvertThreadToFiber(param: PV) callconv(cc) PV {
    return convert(param);
}

pub fn ConvertThreadToFiberEx(param: PV, _: DWORD) callconv(cc) PV {
    return convert(param);
}

pub fn ConvertFiberToThread() callconv(cc) BOOL {
    const f = current() orelse return kern.failWith(ERROR_ALREADY_THREAD);
    setCurrent(null);
    if (f.stack == 0) kern.a.destroy(f);
    return 1;
}

// GetCurrentFiber for programs built from source (no thread block)
pub fn zdos_current_fiber() callconv(cc) PV {
    return @ptrFromInt(kern.self().fiber);
}

pub fn IsThreadAFiber() callconv(cc) BOOL {
    return @intFromBool(current() != null);
}

// THE NEW STACK: its first switch "returns" into the start below,
// with the fiber in a callee-saved register

const default_stack = 256 * 1024;

pub fn CreateFiberEx(commit: usize, reserve: usize, _: DWORD, proc: ?START, param: PV) callconv(cc) PV {
    const p = proc orelse {
        kern.setError(E.INVALID_PARAMETER);
        return null;
    };
    var size = @max(commit, reserve);
    if (size == 0) size = default_stack;
    size = std.mem.alignForward(usize, @max(size, 64 * 1024), 4096);
    const mem = memory.alloc(size, false) orelse return null;
    const f = kern.a.create(Fiber) catch {
        memory.free(mem);
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    const lo = @intFromPtr(mem);
    const top = std.mem.alignBackward(usize, lo + size, 16);
    f.* = .{ .param = @intFromPtr(param), .stack = lo, .proc = @intFromPtr(p), .base = top, .limit = lo };
    f.sp = frame(top, f);
    return f;
}

pub fn CreateFiber(size: usize, proc: ?START, param: PV) callconv(cc) PV {
    return CreateFiberEx(size, size, 0, proc, param);
}

fn put(at: usize, v: usize) void {
    @as(*align(1) usize, @ptrFromInt(at)).* = v;
}

fn put32(at: usize, v: u32) void {
    @as(*align(1) u32, @ptrFromInt(at)).* = v;
}

// The registers' frame a switch pops: its stack pointer
fn frame(top: usize, f: *Fiber) usize {
    const start = @intFromPtr(&zk_fiber_start);
    switch (arch) {
        .x86_64 => {
            const sp = top - 16 - 0xF0;
            @memset(@as([*]u8, @ptrFromInt(sp))[0..0xF0], 0);
            put32(sp + 0xA0, 0x1F80); // MXCSR
            put32(sp + 0xA4, 0x027F); // x87's control word
            put(sp + 0xD8, @intFromPtr(f)); // RBX
            put(sp + 0xE8, start);
            return sp;
        },
        .x86 => {
            const sp = top - 44;
            @memset(@as([*]u8, @ptrFromInt(sp))[0..32], 0);
            put32(sp, 0x027F);
            put(sp + 12, @intFromPtr(f)); // EBX
            put(sp + 20, start);
            return sp;
        },
        .aarch64 => {
            const sp = top - 176;
            @memset(@as([*]u8, @ptrFromInt(sp))[0..176], 0);
            put(sp, @intFromPtr(f)); // X19
            put(sp + 88, start); // X30
            return sp;
        },
        .riscv64 => {
            const sp = top - 208;
            @memset(@as([*]u8, @ptrFromInt(sp))[0..208], 0);
            put(sp, start); // ra
            put(sp + 8, @intFromPtr(f)); // s0
            return sp;
        },
        else => @compileError("fibers: no switch for this CPU"),
    }
}

// The new fiber's first code: its routine, then the thread's end
// (x86's start pushes the fiber: C's convention there)
const run_cc: std.builtin.CallingConvention = if (arch == .x86) .c else cc;

fn run(f: *Fiber) callconv(run_cc) noreturn {
    const p: START = @ptrFromInt(f.proc);
    p(@ptrFromInt(f.param));
    threads.ExitThread(0);
}

pub fn SwitchToFiber(to: PV) callconv(cc) void {
    const next: *Fiber = @ptrCast(@alignCast(to orelse return));
    const cur = current() orelse return; // not a fiber: nothing to keep
    if (cur == next) return;
    cur.chain = teb.chainHead();
    teb.setChainHead(next.chain);
    teb.setStack(next.base, next.limit);
    setCurrent(next);
    zk_fiber_switch(&cur.sp, next.sp);
}

// The running fiber deleted: its thread ends
pub fn DeleteFiber(p: PV) callconv(cc) void {
    const f: *Fiber = @ptrCast(@alignCast(p orelse return));
    if (current() == f) threads.ExitThread(1);
    if (f.stack != 0) memory.free(@ptrFromInt(f.stack));
    kern.a.destroy(f);
}

// THE SWITCH: the callee-saved state pushed, the stack pointer kept in
// *save, the other stack's popped

extern fn zk_fiber_switch(save: *usize, sp: usize) callconv(cc) void;
extern const zk_fiber_start: u8;

comptime {
    @export(&run, .{ .name = "zk_fiber_run", .visibility = .hidden });
    switch (arch) {
        .x86_64 => asm (
            \\.text
            \\.p2align 4
            \\.globl zk_fiber_switch
            \\.hidden zk_fiber_switch
            \\zk_fiber_switch:
            \\  pushq %rbp
            \\  pushq %rbx
            \\  pushq %rdi
            \\  pushq %rsi
            \\  pushq %r12
            \\  pushq %r13
            \\  pushq %r14
            \\  pushq %r15
            \\  subq $0xA8, %rsp
            \\  movdqu %xmm6, 0x00(%rsp)
            \\  movdqu %xmm7, 0x10(%rsp)
            \\  movdqu %xmm8, 0x20(%rsp)
            \\  movdqu %xmm9, 0x30(%rsp)
            \\  movdqu %xmm10, 0x40(%rsp)
            \\  movdqu %xmm11, 0x50(%rsp)
            \\  movdqu %xmm12, 0x60(%rsp)
            \\  movdqu %xmm13, 0x70(%rsp)
            \\  movdqu %xmm14, 0x80(%rsp)
            \\  movdqu %xmm15, 0x90(%rsp)
            \\  stmxcsr 0xA0(%rsp)
            \\  fnstcw 0xA4(%rsp)
            \\  movq %rsp, (%rcx)
            \\  movq %rdx, %rsp
            \\  ldmxcsr 0xA0(%rsp)
            \\  fldcw 0xA4(%rsp)
            \\  movdqu 0x00(%rsp), %xmm6
            \\  movdqu 0x10(%rsp), %xmm7
            \\  movdqu 0x20(%rsp), %xmm8
            \\  movdqu 0x30(%rsp), %xmm9
            \\  movdqu 0x40(%rsp), %xmm10
            \\  movdqu 0x50(%rsp), %xmm11
            \\  movdqu 0x60(%rsp), %xmm12
            \\  movdqu 0x70(%rsp), %xmm13
            \\  movdqu 0x80(%rsp), %xmm14
            \\  movdqu 0x90(%rsp), %xmm15
            \\  addq $0xA8, %rsp
            \\  popq %r15
            \\  popq %r14
            \\  popq %r13
            \\  popq %r12
            \\  popq %rsi
            \\  popq %rdi
            \\  popq %rbx
            \\  popq %rbp
            \\  ret
            \\
            \\.globl zk_fiber_start
            \\.hidden zk_fiber_start
            \\zk_fiber_start:
            \\  movq %rbx, %rcx
            \\  subq $0x20, %rsp
            \\  callq zk_fiber_run
            \\  ud2
        ),
        .x86 => asm (
            \\.text
            \\.p2align 4
            \\.globl zk_fiber_switch
            \\.hidden zk_fiber_switch
            \\zk_fiber_switch:
            \\  movl 4(%esp), %eax
            \\  movl 8(%esp), %edx
            \\  pushl %ebp
            \\  pushl %ebx
            \\  pushl %esi
            \\  pushl %edi
            \\  subl $4, %esp
            \\  fnstcw (%esp)
            \\  movl %esp, (%eax)
            \\  movl %edx, %esp
            \\  fldcw (%esp)
            \\  addl $4, %esp
            \\  popl %edi
            \\  popl %esi
            \\  popl %ebx
            \\  popl %ebp
            \\  ret $8
            \\
            \\.globl zk_fiber_start
            \\.hidden zk_fiber_start
            \\zk_fiber_start:
            \\  pushl %ebx
            \\  calll zk_fiber_run
            \\  ud2
        ),
        .aarch64 => asm (
            \\.text
            \\.p2align 4
            \\.globl zk_fiber_switch
            \\.hidden zk_fiber_switch
            \\zk_fiber_switch:
            \\  sub sp, sp, #176
            \\  stp x19, x20, [sp, #0]
            \\  stp x21, x22, [sp, #16]
            \\  stp x23, x24, [sp, #32]
            \\  stp x25, x26, [sp, #48]
            \\  stp x27, x28, [sp, #64]
            \\  stp x29, x30, [sp, #80]
            \\  stp d8, d9, [sp, #96]
            \\  stp d10, d11, [sp, #112]
            \\  stp d12, d13, [sp, #128]
            \\  stp d14, d15, [sp, #144]
            \\  mrs x9, fpcr
            \\  str x9, [sp, #160]
            \\  mov x9, sp
            \\  str x9, [x0]
            \\  mov sp, x1
            \\  ldr x9, [sp, #160]
            \\  msr fpcr, x9
            \\  ldp x19, x20, [sp, #0]
            \\  ldp x21, x22, [sp, #16]
            \\  ldp x23, x24, [sp, #32]
            \\  ldp x25, x26, [sp, #48]
            \\  ldp x27, x28, [sp, #64]
            \\  ldp x29, x30, [sp, #80]
            \\  ldp d8, d9, [sp, #96]
            \\  ldp d10, d11, [sp, #112]
            \\  ldp d12, d13, [sp, #128]
            \\  ldp d14, d15, [sp, #144]
            \\  add sp, sp, #176
            \\  ret
            \\
            \\.globl zk_fiber_start
            \\.hidden zk_fiber_start
            \\zk_fiber_start:
            \\  mov x0, x19
            \\  bl zk_fiber_run
            \\  brk #0
        ),
        .riscv64 => asm (
            \\.text
            \\.p2align 4
            \\.globl zk_fiber_switch
            \\.hidden zk_fiber_switch
            \\zk_fiber_switch:
            \\  addi sp, sp, -208
            \\  sd ra, 0(sp)
            \\  sd s0, 8(sp)
            \\  sd s1, 16(sp)
            \\  sd s2, 24(sp)
            \\  sd s3, 32(sp)
            \\  sd s4, 40(sp)
            \\  sd s5, 48(sp)
            \\  sd s6, 56(sp)
            \\  sd s7, 64(sp)
            \\  sd s8, 72(sp)
            \\  sd s9, 80(sp)
            \\  sd s10, 88(sp)
            \\  sd s11, 96(sp)
            \\  fsd fs0, 104(sp)
            \\  fsd fs1, 112(sp)
            \\  fsd fs2, 120(sp)
            \\  fsd fs3, 128(sp)
            \\  fsd fs4, 136(sp)
            \\  fsd fs5, 144(sp)
            \\  fsd fs6, 152(sp)
            \\  fsd fs7, 160(sp)
            \\  fsd fs8, 168(sp)
            \\  fsd fs9, 176(sp)
            \\  fsd fs10, 184(sp)
            \\  fsd fs11, 192(sp)
            \\  frcsr t0
            \\  sd t0, 200(sp)
            \\  sd sp, 0(a0)
            \\  mv sp, a1
            \\  ld t0, 200(sp)
            \\  fscsr t0
            \\  ld ra, 0(sp)
            \\  ld s0, 8(sp)
            \\  ld s1, 16(sp)
            \\  ld s2, 24(sp)
            \\  ld s3, 32(sp)
            \\  ld s4, 40(sp)
            \\  ld s5, 48(sp)
            \\  ld s6, 56(sp)
            \\  ld s7, 64(sp)
            \\  ld s8, 72(sp)
            \\  ld s9, 80(sp)
            \\  ld s10, 88(sp)
            \\  ld s11, 96(sp)
            \\  fld fs0, 104(sp)
            \\  fld fs1, 112(sp)
            \\  fld fs2, 120(sp)
            \\  fld fs3, 128(sp)
            \\  fld fs4, 136(sp)
            \\  fld fs5, 144(sp)
            \\  fld fs6, 152(sp)
            \\  fld fs7, 160(sp)
            \\  fld fs8, 168(sp)
            \\  fld fs9, 176(sp)
            \\  fld fs10, 184(sp)
            \\  fld fs11, 192(sp)
            \\  addi sp, sp, 208
            \\  ret
            \\
            \\.globl zk_fiber_start
            \\.hidden zk_fiber_start
            \\zk_fiber_start:
            \\  mv a0, s0
            \\  call zk_fiber_run
            \\  ebreak
        ),
        else => {},
    }
}
