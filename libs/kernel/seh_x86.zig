// EXCEPTIONS on x86: the thread's handler chain at FS:[0] (teb.zig);
// RaiseException calls the handlers until one continues or unwinds
// (RtlUnwind, for MSVC's C++ catch and __except).
// Not here: faults raised as exceptions, nested exceptions.
const std = @import("std");
const builtin = @import("builtin");
const kern = @import("../kernel.zig");
const program = @import("program.zig");
const teb = @import("teb.zig");
const unwind = @import("unwind.zig");
const vectored = @import("vectored.zig");
const cc = kern.cc;
const DWORD = kern.DWORD;

pub const enabled = builtin.cpu.arch == .x86;

const EXCEPTION_NONCONTINUABLE: u32 = 1;
const EXCEPTION_UNWINDING: u32 = 2;
const EXCEPTION_EXIT_UNWIND: u32 = 4;
const STATUS_UNWIND: u32 = 0xC0000027;
const STATUS_NONCONTINUABLE_EXCEPTION: u32 = 0xC0000025;
const chain_end: usize = 0xFFFFFFFF;

const Rec = extern struct {
    code: u32,
    flags: u32,
    record: ?*Rec,
    address: u32,
    count: u32,
    info: [15]u32,
};

// Windows' i386 CONTEXT: 0x2CC bytes; the registers by offset
const Ctx = extern struct {
    bytes: [0x2CC]u8 align(4),

    fn at(c: *Ctx, off: usize) *align(1) u32 {
        return @ptrCast(&c.bytes[off]);
    }
};
const ctx_eax = 0xB0;
const ctx_eip = 0xB8;

const Handler = *const fn (*Rec, *Registration, *Ctx, *usize) callconv(.c) u32;
const Registration = extern struct { next: usize, handler: Handler };

fn registration(at: usize) ?*Registration {
    if (at == chain_end or at == 0 or at % 4 != 0) return null;
    return @ptrFromInt(at);
}

// The search: true when a handler continues (EXCEPTION_CONTINUE_EXECUTION)
fn dispatch(rec: *Rec, ctx: *Ctx) bool {
    var at = teb.chainHead();
    while (registration(at)) |r| {
        var dc: usize = 0;
        switch (r.handler(rec, r, ctx, &dc)) {
            0 => {
                if (rec.flags & EXCEPTION_NONCONTINUABLE != 0) unwind.unhandled(STATUS_NONCONTINUABLE_EXCEPTION);
                return true;
            },
            else => {}, // continue search, nested, collided: on
        }
        at = r.next;
    }
    return false;
}

fn raiseCore(code: DWORD, flags: DWORD, n: DWORD, args: ?[*]const u32, ctx: *Ctx) callconv(.c) void {
    var rec: Rec = .{ .code = code, .flags = flags & EXCEPTION_NONCONTINUABLE, .record = null, .address = ctx.at(ctx_eip).*, .count = @min(n, 15), .info = @splat(0) };
    if (args) |p| @memcpy(rec.info[0..rec.count], p[0..rec.count]);
    if (vectored.first(&rec, ctx)) return;
    if (dispatch(&rec, ctx)) {
        vectored.continued(&rec, ctx);
        return; // continued: the context resumed
    }
    // the program's last chance (SetUnhandledExceptionFilter's):
    if (program.filter) |f| {
        var ptrs = [2]usize{ @intFromPtr(&rec), @intFromPtr(ctx) };
        if (f(@ptrCast(&ptrs)) == -1) return; // EXCEPTION_CONTINUE_EXECUTION
    }
    unwind.unhandled(code);
}

// RtlUnwind(frame, ip, rec, retval): the handlers above frame (all,
// frame null) unwind, off the chain; back to the caller, MSVC's ip
// being its return address
fn unwindCore(frame: ?*anyopaque, ip: ?*anyopaque, rec_in: ?*anyopaque, retval: ?*anyopaque) callconv(cc) usize {
    var local: Rec = .{ .code = STATUS_UNWIND, .flags = 0, .record = null, .address = @intCast(@intFromPtr(ip)), .count = 0, .info = @splat(0) };
    const rec: *Rec = if (rec_in) |p| @ptrCast(@alignCast(p)) else &local;
    rec.flags |= EXCEPTION_UNWINDING;
    if (frame == null) rec.flags |= EXCEPTION_EXIT_UNWIND;
    var ctx = std.mem.zeroes(Ctx);
    ctx.at(ctx_eip).* = @intCast(@intFromPtr(ip));
    ctx.at(ctx_eax).* = @intCast(@intFromPtr(retval));
    var at = teb.chainHead();
    while (registration(at)) |r| {
        if (frame != null and at == @intFromPtr(frame)) break;
        var dc: usize = 0;
        _ = r.handler(rec, r, &ctx, &dc);
        at = r.next;
        teb.setChainHead(at);
    }
    return @intFromPtr(retval);
}

// The entries: RaiseException captures its caller's registers as a
// CONTEXT (Esp past its stdcall arguments, Eip its return address);
// a continued exception resumes that context, changed or not
comptime {
    if (enabled) {
        @export(&raiseCore, .{ .name = "zk86_raise_core", .visibility = .hidden });
        asm (
            \\.text
            \\.globl zk86_raise
            \\.hidden zk86_raise
            \\zk86_raise:
            \\    subl $0x2CC, %esp
            \\    movl %eax, 0xB0(%esp)
            \\    movl %ebx, 0xA4(%esp)
            \\    movl %ecx, 0xAC(%esp)
            \\    movl %edx, 0xA8(%esp)
            \\    movl %esi, 0xA0(%esp)
            \\    movl %edi, 0x9C(%esp)
            \\    movl %ebp, 0xB4(%esp)
            \\    movl 0x2CC(%esp), %eax
            \\    movl %eax, 0xB8(%esp)
            \\    leal 0x2E0(%esp), %eax
            \\    movl %eax, 0xC4(%esp)
            \\    pushfl
            \\    popl %eax
            \\    movl %eax, 0xC0(%esp)
            \\    movl $0x10007, (%esp)
            \\    movl %esp, %eax
            \\    pushl %eax
            \\    pushl 0x2DC(%eax)
            \\    pushl 0x2D8(%eax)
            \\    pushl 0x2D4(%eax)
            \\    pushl 0x2D0(%eax)
            \\    call zk86_raise_core
            \\    addl $20, %esp
            \\    pushl %esp
            \\    call zk86_restore
            \\
            \\.globl zk86_restore
            \\.hidden zk86_restore
            \\zk86_restore:
            \\    movl 4(%esp), %ecx
            \\    movl 0xC4(%ecx), %esp
            \\    pushl 0xB8(%ecx)
            \\    pushl 0xC0(%ecx)
            \\    movl 0xB0(%ecx), %eax
            \\    movl 0xA4(%ecx), %ebx
            \\    movl 0xA8(%ecx), %edx
            \\    movl 0xA0(%ecx), %esi
            \\    movl 0x9C(%ecx), %edi
            \\    movl 0xB4(%ecx), %ebp
            \\    pushl 0xAC(%ecx)
            \\    popl %ecx
            \\    popfl
            \\    ret
        );
    }
}

extern fn zk86_raise(code: DWORD, flags: DWORD, n: DWORD, args: ?[*]const usize) callconv(cc) void;

// Without a thread block (a program built from source): no frames,
// the vectored handlers and the filter only
fn raise(code: DWORD, flags: DWORD, n: DWORD, args: ?[*]const usize) callconv(cc) void {
    zk86_raise(code, flags, n, args);
}

pub const RaiseException: *const fn (DWORD, DWORD, DWORD, ?[*]const usize) callconv(cc) void = &raise;
pub const RtlUnwind = &unwindCore;
