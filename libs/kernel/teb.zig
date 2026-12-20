// WINDOWS' THREAD BLOCKS (TEB) and the program's block (PEB), for
// Windows' programs (the PE loader's: windows_program): each of their
// threads gets one, at FS (x86) or GS (x86_64), by set_windows_block.
// Their fields compiled code reads directly: the exception chain (x86),
// the stack's bounds, the block's own address, the ids, the TLS array
// (the loader's __declspec(thread) data), the PEB: image base, process
// heap, cores, Windows' version.
// x86_64's first word is ZDOS's (the core); ARM64, RISC-V: no blocks.
const std = @import("std");
const builtin = @import("builtin");
const kern = @import("../kernel.zig");
const memory = @import("memory.zig");
const threads = @import("threads.zig");

const x86 = builtin.cpu.arch == .x86;
pub const supported = x86 or builtin.cpu.arch == .x86_64;

// Set by the PE loader before the program's first thread runs
pub var windows_program = false;
pub var image_base: usize = 0;
pub var tls_array: ?*const fn () ?*anyopaque = null; // a new thread's TLS array

const block_size = 0x2000;

// Offsets: x86's, else x86_64's
const exception_list = 0x00; // x86 only
const stack_base: usize = if (x86) 0x04 else 0x08;
const stack_limit: usize = if (x86) 0x08 else 0x10;
const self_at: usize = if (x86) 0x18 else 0x30;
const pid_at: usize = if (x86) 0x20 else 0x40;
const tid_at: usize = if (x86) 0x24 else 0x48;
const tls_at: usize = if (x86) 0x2C else 0x58;
const peb_at: usize = if (x86) 0x30 else 0x60;

const peb_image: usize = if (x86) 0x08 else 0x10;
const peb_heap: usize = if (x86) 0x18 else 0x30;
const peb_cores: usize = if (x86) 0x64 else 0xB8;
const peb_major: usize = if (x86) 0xA4 else 0x118;
const peb_minor: usize = if (x86) 0xA8 else 0x11C;
const peb_build: usize = if (x86) 0xAC else 0x120;
const peb_platform: usize = if (x86) 0xB0 else 0x124;

var peb: ?[*]u8 = null;
var peb_lock: kern.Lock = .{};

fn put(b: [*]u8, at: usize, v: usize) void {
    @as(*align(1) usize, @ptrCast(b + at)).* = v;
}

fn put32(b: [*]u8, at: usize, v: u32) void {
    @as(*align(1) u32, @ptrCast(b + at)).* = v;
}

fn thePeb() ?[*]u8 {
    peb_lock.take();
    defer peb_lock.give();
    if (peb == null) {
        const p: [*]u8 = @ptrCast(memory.alloc(0x1000, true) orelse return null);
        put(p, peb_image, image_base);
        put(p, peb_heap, memory.GetProcessHeap());
        put32(p, peb_cores, @intCast(@max(1, kern.api().cores.count())));
        put32(p, peb_major, 10);
        put32(p, peb_minor, 0);
        @as(*align(1) u16, @ptrCast(p + peb_build)).* = 19045;
        put32(p, peb_platform, 2); // VER_PLATFORM_WIN32_NT
        peb = p;
    }
    return peb;
}

// The calling thread's block (once): for a thread of a Windows program
pub fn attach() void {
    if (!supported or !windows_program) return;
    const t = kern.self();
    if (t.teb != null) return;
    const b: [*]u8 = @ptrCast(memory.alloc(block_size, true) orelse return);
    // the stack: its top about here; its limit 0 (no __chkstk probes):
    put(b, stack_base, std.mem.alignForward(usize, @frameAddress(), 0x1000) + 0x1000);
    put(b, stack_limit, 0);
    if (x86) put(b, exception_list, std.math.maxInt(u32)); // the chain's end
    put(b, self_at, @intFromPtr(b));
    put(b, pid_at, threads.GetCurrentProcessId());
    put(b, tid_at, threads.GetCurrentThreadId());
    if (tls_array) |f| put(b, tls_at, @intFromPtr(f()));
    put(b, peb_at, @intFromPtr(thePeb()));
    if (!kern.api().threads.set_windows_block(@intFromPtr(b))) {
        memory.free(b);
        return;
    }
    t.teb = b;
}

// The thread ends: its block goes
pub fn detach(t: *kern.Thread) void {
    const b = t.teb orelse return;
    t.teb = null;
    if (t.id == kern.api().tasks.id()) _ = kern.api().threads.set_windows_block(0);
    memory.free(b);
}

// The calling thread's block, or null
pub fn current() ?[*]u8 {
    return kern.self().teb;
}

// x86's exception chain (its head, FS:[0]): 0xFFFFFFFF its end
pub fn chainHead() usize {
    if (!x86 or current() == null) return std.math.maxInt(u32);
    return asm volatile ("movl %%fs:0, %[r]"
        : [r] "=r" (-> usize),
    );
}

pub fn setChainHead(v: usize) void {
    if (!x86 or current() == null) return;
    asm volatile ("movl %[v], %%fs:0"
        :
        : [v] "r" (v),
        : "memory"
    );
}

// The PEB's address (NtQueryInformationProcess)
pub fn pebAddress() usize {
    return @intFromPtr(thePeb());
}

// The current fiber (NT_TIB's FiberData: GetCurrentFiber reads it)
const fiber_at: usize = if (x86) 0x10 else 0x20;

pub fn setFiber(v: usize) void {
    put(current() orelse return, fiber_at, v);
}

// The stack's bounds (NT_TIB's StackBase, StackLimit): null without
// a block
pub fn stack() ?[2]usize {
    const b = current() orelse return null;
    const at = struct {
        fn get(p: [*]u8, o: usize) usize {
            return @as(*align(1) usize, @ptrCast(p + o)).*;
        }
    }.get;
    return .{ at(b, stack_base), at(b, stack_limit) };
}

pub fn setStack(base: usize, limit: usize) void {
    const b = current() orelse return;
    put(b, stack_base, base);
    put(b, stack_limit, limit);
}
