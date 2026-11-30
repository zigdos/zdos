// VECTORED HANDLERS: asked before the frames' handlers, the first
// added first (or last); continue handlers after a handler continued.
// Raised exceptions only (RaiseException's: ZDOS ends a program on
// a CPU fault).
// Thread contexts: the calling thread's alone (no other thread is
// stopped to read); no debug registers.
// A fail-fast exception ends the program, nothing asked.
const std = @import("std");
const builtin = @import("builtin");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const threads = @import("threads.zig");
const unwind = @import("unwind.zig");
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const PV = ?*anyopaque;

const arch = builtin.cpu.arch;

// PVECTORED_EXCEPTION_HANDLER: given EXCEPTION_POINTERS
pub const HANDLER = *const fn (*[2]usize) callconv(cc) i32;
const CONTINUE_EXECUTION: i32 = -1;

const Node = struct { f: HANDLER };

const List = struct {
    lock: kern.Lock = .{},
    items: std.ArrayListUnmanaged(*Node) = .empty,
};

var exceptions: List = .{};
var continues: List = .{};

fn add(l: *List, front: u32, f: ?HANDLER) PV {
    const h = f orelse {
        kern.setError(E.INVALID_PARAMETER);
        return null;
    };
    const n = a.create(Node) catch {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    n.* = .{ .f = h };
    l.lock.take();
    defer l.lock.give();
    (if (front != 0) l.items.insert(a, 0, n) else l.items.append(a, n)) catch {
        a.destroy(n);
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    return n;
}

fn remove(l: *List, p: PV) u32 {
    l.lock.take();
    defer l.lock.give();
    for (l.items.items, 0..) |n, i| if (@intFromPtr(n) == @intFromPtr(p)) {
        _ = l.items.orderedRemove(i);
        a.destroy(n);
        return 1;
    };
    return 0;
}

pub fn AddVectoredExceptionHandler(front: u32, f: ?HANDLER) callconv(cc) PV {
    return add(&exceptions, front, f);
}

pub fn RemoveVectoredExceptionHandler(h: PV) callconv(cc) u32 {
    return remove(&exceptions, h);
}

pub fn AddVectoredContinueHandler(front: u32, f: ?HANDLER) callconv(cc) PV {
    return add(&continues, front, f);
}

pub fn RemoveVectoredContinueHandler(h: PV) callconv(cc) u32 {
    return remove(&continues, h);
}

// The list's handlers, a copy (none called under its lock); true: one
// said continue
fn ask(l: *List, rec: *anyopaque, ctx: *anyopaque, stop: bool) bool {
    var copy: [64]HANDLER = undefined;
    l.lock.take();
    const n = @min(l.items.items.len, copy.len);
    for (l.items.items[0..n], 0..) |x, i| copy[i] = x.f;
    l.lock.give();
    var ptrs = [2]usize{ @intFromPtr(rec), @intFromPtr(ctx) };
    var said = false;
    for (copy[0..n]) |f| if (f(&ptrs) == CONTINUE_EXECUTION) {
        said = true;
        if (stop) return true;
    };
    return said;
}

// Before the frames' handlers (unwind.zig, seh_x86.zig): true when
// the exception is done with, execution going on at ctx
pub fn first(rec: *anyopaque, ctx: *anyopaque) bool {
    if (!ask(&exceptions, rec, ctx, true)) return false;
    continued(rec, ctx);
    return true;
}

// A handler continued: the continue handlers see it
pub fn continued(rec: *anyopaque, ctx: *anyopaque) void {
    _ = ask(&continues, rec, ctx, false);
}

// THREAD CONTEXTS: the flags asked kept in ContextFlags

const flags_at: usize = switch (arch) {
    .x86_64 => 0x30,
    .x86 => 0x00,
    else => 0,
};
// Dr0-Dr3, Dr6, Dr7
const debug_at: usize = if (arch == .x86) 0x04 else 0x48;
const debug_len: usize = if (arch == .x86) 24 else 48;
const CONTEXT_DEBUG: DWORD = 0x10;
const CONTEXT_CONTROL: DWORD = 0x1;
const CONTEXT_INTEGER: DWORD = 0x2;

fn mine(h: HANDLE) bool {
    return h == kern.current_thread or threads.GetThreadId(h) == threads.GetCurrentThreadId();
}

pub fn GetThreadContext(h: HANDLE, ctx: PV) callconv(cc) BOOL {
    const c: [*]u8 = @ptrCast(ctx orelse return kern.failWith(E.INVALID_PARAMETER));
    if (threads.GetThreadId(h) == 0) return kern.failWith(E.INVALID_HANDLE);
    if (!mine(h) or (arch != .x86_64 and arch != .x86)) return kern.failWith(E.NOT_SUPPORTED);
    const want = std.mem.readInt(u32, c[flags_at..][0..4], .little);
    unwind.RtlCaptureContext(ctx);
    if (want & CONTEXT_DEBUG != 0) @memset(c[debug_at .. debug_at + debug_len], 0);
    std.mem.writeInt(u32, c[flags_at..][0..4], want, .little);
    return 1;
}

// The calling thread's registers: execution goes on there (x86_64);
// debug registers alone: none kept
pub fn SetThreadContext(h: HANDLE, ctx: PV) callconv(cc) BOOL {
    const c: [*]u8 = @ptrCast(ctx orelse return kern.failWith(E.INVALID_PARAMETER));
    if (threads.GetThreadId(h) == 0) return kern.failWith(E.INVALID_HANDLE);
    if (!mine(h)) return kern.failWith(E.NOT_SUPPORTED);
    const want = std.mem.readInt(u32, c[flags_at..][0..4], .little);
    if (want & (CONTEXT_CONTROL | CONTEXT_INTEGER) == 0) return 1;
    if (arch != .x86_64) return kern.failWith(E.NOT_SUPPORTED);
    unwind.RtlRestoreContext(ctx, null);
    return 1;
}

// FAIL FAST: no handler asked, no filter
pub fn RaiseFailFastException(rec: ?*const u32, _: PV, _: DWORD) callconv(cc) void {
    const STATUS_FAIL_FAST_EXCEPTION: u32 = 0xC0000602;
    unwind.unhandled(if (rec) |r| r.* else STATUS_FAIL_FAST_EXCEPTION);
}

// x86's RtlCaptureContext: the caller's registers (Eip its return
// address, Esp past the argument), CONTEXT_FULL
extern fn zk86_capture(ctx: PV) callconv(cc) void;
pub const capture86: *const fn (PV) callconv(cc) void = if (arch == .x86) &zk86_capture else undefined;

comptime {
    if (arch == .x86) asm (
        \\.text
        \\.p2align 4
        \\.globl zk86_capture
        \\.hidden zk86_capture
        \\zk86_capture:
        \\  pushl %ecx
        \\  movl 8(%esp), %ecx
        \\  movl %eax, 0xB0(%ecx)
        \\  movl %ebx, 0xA4(%ecx)
        \\  movl %edx, 0xA8(%ecx)
        \\  movl %esi, 0xA0(%ecx)
        \\  movl %edi, 0x9C(%ecx)
        \\  movl %ebp, 0xB4(%ecx)
        \\  popl %eax
        \\  movl %eax, 0xAC(%ecx)
        \\  movl (%esp), %eax
        \\  movl %eax, 0xB8(%ecx)
        \\  leal 8(%esp), %eax
        \\  movl %eax, 0xC4(%ecx)
        \\  pushfl
        \\  popl %eax
        \\  movl %eax, 0xC0(%ecx)
        \\  xorl %eax, %eax
        \\  movl %eax, 0x8C(%ecx)
        \\  movl %eax, 0x90(%ecx)
        \\  movl %eax, 0x94(%ecx)
        \\  movl %eax, 0x98(%ecx)
        \\  movl %eax, 0xBC(%ecx)
        \\  movl %eax, 0xC8(%ecx)
        \\  movw %gs, 0x8C(%ecx)
        \\  movw %fs, 0x90(%ecx)
        \\  movw %es, 0x94(%ecx)
        \\  movw %ds, 0x98(%ecx)
        \\  movw %cs, 0xBC(%ecx)
        \\  movw %ss, 0xC8(%ecx)
        \\  movl $0x10007, (%ecx)
        \\  movl 0xB0(%ecx), %eax
        \\  movl 0xAC(%ecx), %ecx
        \\  ret $4
    );
}
