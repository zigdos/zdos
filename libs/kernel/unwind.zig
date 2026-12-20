// EXCEPTIONS AND UNWINDING on x86_64: the stack walked by the
// images' unwind data (RtlAddFunctionTable); RaiseException's
// search, then RtlUnwindEx (MSVC's C++ exceptions, __try / __except).
// Not here: unwinding inside an epilog, collided unwinds.
// x86: seh_x86.zig. ARM64, RISC-V: none, RaiseException ends the
// program there.
const std = @import("std");
const builtin = @import("builtin");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const program = @import("program.zig");
const threads = @import("threads.zig");
const seh_x86 = @import("seh_x86.zig");
const vectored = @import("vectored.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const RF = k.RUNTIME_FUNCTION;

const x64 = builtin.cpu.arch == .x86_64;

// THE RECORDS

// Windows' CONTEXT (AMD64), by offset
const Ctx = extern struct {
    bytes: [0x4D0]u8 align(16),

    fn q(c: *Ctx, at: usize) *align(1) u64 {
        return @ptrCast(&c.bytes[at]);
    }
    // the integer registers by unwind number: RAX RCX RDX RBX RSP RBP
    // RSI RDI R8 ... R15
    fn reg(c: *Ctx, n: usize) *align(1) u64 {
        return c.q(0x78 + n * 8);
    }
    fn rip(c: *Ctx) *align(1) u64 {
        return c.q(0xF8);
    }
    fn rsp(c: *Ctx) *align(1) u64 {
        return c.reg(4);
    }
    fn xmm(c: *Ctx, n: usize) *align(1) [16]u8 {
        return @ptrCast(&c.bytes[0x1A0 + n * 16]);
    }
};

const Rec = extern struct {
    code: u32,
    flags: u32,
    record: ?*Rec,
    address: usize,
    count: u32,
    info: [15]usize,
};

const Dispatch = extern struct {
    control_pc: usize,
    image_base: usize,
    function_entry: ?*const RF,
    establisher_frame: usize,
    target_ip: usize,
    context_record: ?*Ctx,
    language_handler: ?*const anyopaque, // a Handler
    handler_data: ?*anyopaque,
    history_table: ?*anyopaque,
    scope_index: u32,
    fill0: u32,
};

const Handler = *const fn (*Rec, usize, *Ctx, *Dispatch) callconv(cc) u32;

const continue_execution = 0;
const continue_search = 1;

const EXCEPTION_NONCONTINUABLE = 0x1;
const EXCEPTION_UNWINDING = 0x2;
const EXCEPTION_EXIT_UNWIND = 0x4;
const EXCEPTION_TARGET_UNWIND = 0x20;
const STATUS_UNWIND = 0xC0000027;
const STATUS_LONGJUMP = 0x80000026;
const STATUS_UNWIND_CONSOLIDATE = 0x80000029;
const STATUS_NONCONTINUABLE_EXCEPTION = 0xC0000025;

const UNW_FLAG_EHANDLER = 1;
const UNW_FLAG_UHANDLER = 2;
const UNW_FLAG_CHAININFO = 4;

// THE FUNCTION TABLES: an image's (or code made at run time)

const Table = struct { base: usize, list: [*]const RF, count: u32, lo: usize, hi: usize };
var tables: [256]?Table = @splat(null);
var tables_lock: kern.Lock = .{};

pub fn RtlAddFunctionTable(list: ?[*]const RF, count: DWORD, base: u64) callconv(cc) u8 {
    if (!x64) return 0;
    const l = list orelse return 0;
    if (count == 0) return 0;
    var lo: u32 = std.math.maxInt(u32);
    var hi: u32 = 0;
    for (l[0..count]) |f| {
        lo = @min(lo, f.BeginAddress);
        hi = @max(hi, f.EndAddress);
    }
    tables_lock.take();
    defer tables_lock.give();
    for (&tables) |*t| if (t.* == null) {
        t.* = .{ .base = @intCast(base), .list = l, .count = count, .lo = @as(usize, @intCast(base)) + lo, .hi = @as(usize, @intCast(base)) + hi };
        return 1;
    };
    return 0;
}

pub fn RtlDeleteFunctionTable(list: ?[*]const RF) callconv(cc) u8 {
    const l = list orelse return 0;
    tables_lock.take();
    defer tables_lock.give();
    for (&tables) |*t| if (t.*) |x| if (x.list == l) {
        t.* = null;
        return 1;
    };
    return 0;
}

fn tableOf(pc: usize) ?Table {
    tables_lock.take();
    defer tables_lock.give();
    for (tables[0..]) |t| if (t) |x| if (pc >= x.lo and pc < x.hi) return x;
    return null;
}

// The function holding pc and its image's base
fn lookup(pc: usize, base: *usize) ?*const RF {
    if (thunkEntry(pc, base)) |f| return f;
    const t = tableOf(pc) orelse return null;
    const rva: u32 = @intCast(pc - t.base);
    var lo: usize = 0;
    var hi: usize = t.count;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        const f = &t.list[mid];
        if (rva < f.BeginAddress) hi = mid else if (rva >= f.EndAddress) lo = mid + 1 else {
            base.* = t.base;
            return f;
        }
    }
    return null;
}

pub fn RtlLookupFunctionEntry(pc: u64, base: ?*u64, _: ?*anyopaque) callconv(cc) ?*const RF {
    if (!x64) return null;
    var b: usize = 0;
    const f = lookup(@intCast(pc), &b) orelse return null;
    if (base) |p| p.* = b;
    return f;
}

// The base of the image holding pc (the registered ones)
pub fn RtlPcToFileHeader(pc: ?*anyopaque, base: ?*?*anyopaque) callconv(cc) ?*anyopaque {
    const t = tableOf(@intFromPtr(pc)) orelse {
        if (base) |p| p.* = null;
        return null;
    };
    const b: ?*anyopaque = @ptrFromInt(t.base);
    if (base) |p| p.* = b;
    return b;
}

// THE UNWINDER: one frame's unwind codes undone on ctx (the frame's
// state) leave its caller's; the handler of the kind asked for

const UWOP_PUSH_NONVOL = 0;
const UWOP_ALLOC_LARGE = 1;
const UWOP_ALLOC_SMALL = 2;
const UWOP_SET_FPREG = 3;
const UWOP_SAVE_NONVOL = 4;
const UWOP_SAVE_NONVOL_FAR = 5;
const UWOP_EPILOG = 6;
const UWOP_SAVE_XMM128 = 8;
const UWOP_SAVE_XMM128_FAR = 9;
const UWOP_PUSH_MACHFRAME = 10;

fn opSlots(op: u16) usize {
    const code = (op >> 8) & 0xF;
    const info = op >> 12;
    return switch (code) {
        UWOP_ALLOC_LARGE => if (info != 0) 3 else 2,
        UWOP_SAVE_NONVOL, UWOP_SAVE_XMM128, UWOP_EPILOG => 2,
        UWOP_SAVE_NONVOL_FAR, UWOP_SAVE_XMM128_FAR => 3,
        else => 1,
    };
}

fn rd64(addr: usize) u64 {
    return @as(*align(1) const u64, @ptrFromInt(addr)).*;
}

// KNONVOLATILE_CONTEXT_POINTERS: 16 XMM pointers, 16 integer ones
fn note(ptrs: ?*anyopaque, xmm: bool, n: usize, at: usize) void {
    const p: [*]usize = @ptrCast(@alignCast(ptrs orelse return));
    p[@as(usize, if (xmm) 0 else 16) + n] = at;
}

fn virtualUnwind(kind: u32, base: usize, pc: usize, entry: *const RF, ctx: *Ctx, data: ?*?*anyopaque, frame: *usize, ptrs: ?*anyopaque) ?*anyopaque {
    var f = entry;
    var mach = false;
    frame.* = ctx.rsp().*;
    var first_flags: u32 = 0;
    var first_handler: ?usize = null;
    var in_prolog = false;
    var depth: usize = 0;
    while (depth < 32) : (depth += 1) {
        const info: [*]const u8 = @ptrFromInt(base + f.UnwindData);
        const version = info[0] & 7;
        const flags: u32 = info[0] >> 3;
        const prolog = info[1];
        const count = info[2];
        const fp_reg = info[3] & 0xF;
        const fp_off = info[3] >> 4;
        const ops: [*]align(1) const u16 = @ptrCast(info + 4);
        if (version != 1 and version != 2) return null;
        if (depth == 0) {
            first_flags = flags;
            if (flags & (UNW_FLAG_EHANDLER | UNW_FLAG_UHANDLER) != 0) first_handler = @intFromPtr(ops + ((@as(usize, count) + 1) & ~@as(usize, 1)));
        }
        if (fp_reg != 0) frame.* = ctx.reg(fp_reg).* -% @as(u64, fp_off) * 16;
        // in the prolog: only the codes already done:
        const begin = base + f.BeginAddress;
        var prolog_at: usize = std.math.maxInt(usize);
        if (pc >= begin and pc < begin + prolog) {
            prolog_at = pc - begin;
            if (depth == 0) in_prolog = true;
        }
        var i: usize = 0;
        while (i < count) : (i += opSlots(ops[i])) {
            const op = ops[i];
            const at: usize = op & 0xFF;
            const code = (op >> 8) & 0xF;
            const inf: usize = op >> 12;
            if (prolog_at < at) continue;
            switch (code) {
                UWOP_PUSH_NONVOL => {
                    note(ptrs, false, inf, ctx.rsp().*);
                    ctx.reg(inf).* = rd64(ctx.rsp().*);
                    ctx.rsp().* += 8;
                },
                UWOP_ALLOC_LARGE => ctx.rsp().* += if (inf != 0) @as(u64, ops[i + 1]) | @as(u64, ops[i + 2]) << 16 else @as(u64, ops[i + 1]) * 8,
                UWOP_ALLOC_SMALL => ctx.rsp().* += (inf + 1) * 8,
                UWOP_SET_FPREG => ctx.rsp().* = frame.*,
                UWOP_SAVE_NONVOL, UWOP_SAVE_NONVOL_FAR => {
                    const off: u64 = if (code == UWOP_SAVE_NONVOL) @as(u64, ops[i + 1]) * 8 else @as(u64, ops[i + 1]) | @as(u64, ops[i + 2]) << 16;
                    note(ptrs, false, inf, frame.* + off);
                    ctx.reg(inf).* = rd64(frame.* + off);
                },
                UWOP_SAVE_XMM128, UWOP_SAVE_XMM128_FAR => {
                    const off: u64 = if (code == UWOP_SAVE_XMM128) @as(u64, ops[i + 1]) * 16 else @as(u64, ops[i + 1]) | @as(u64, ops[i + 2]) << 16;
                    note(ptrs, true, inf, frame.* + off);
                    ctx.xmm(inf).* = @as(*align(1) const [16]u8, @ptrFromInt(frame.* + off)).*;
                },
                UWOP_PUSH_MACHFRAME => {
                    if (inf != 0) ctx.rsp().* += 8; // an error code pushed too
                    ctx.rip().* = rd64(ctx.rsp().*);
                    ctx.rsp().* = rd64(ctx.rsp().* + 24);
                    mach = true;
                },
                else => {}, // UWOP_EPILOG (version 2): nothing to undo
            }
        }
        if (flags & UNW_FLAG_CHAININFO == 0) break;
        // the chained function's codes next:
        f = @ptrFromInt(@intFromPtr(ops + ((@as(usize, count) + 1) & ~@as(usize, 1))));
    }
    if (!mach) {
        ctx.rip().* = rd64(ctx.rsp().*);
        ctx.rsp().* += 8;
    }
    if (first_flags & kind == 0 or in_prolog) return null;
    const h = first_handler orelse return null;
    if (data) |d| d.* = @ptrFromInt(h + 4);
    return @ptrFromInt(base + @as(*align(1) const u32, @ptrFromInt(h)).*);
}

pub fn RtlVirtualUnwind(kind: u32, base: u64, pc: u64, entry: ?*const RF, ctx: ?*anyopaque, data: ?*?*anyopaque, frame: ?*u64, ptrs: ?*anyopaque) callconv(cc) ?*anyopaque {
    if (!x64) return null;
    const e = entry orelse return null;
    var fr: usize = 0;
    const h = virtualUnwind(kind, @intCast(base), @intCast(pc), e, @ptrCast(@alignCast(ctx orelse return null)), data, &fr, ptrs);
    if (frame) |p| p.* = fr;
    return h;
}

// One frame up: by its unwind data, else as a leaf (return address on top);
// null: the walk ends there (no code ZDOS knows of, or the stack's top)
const Step = struct { handler: ?Handler, data: ?*anyopaque, frame: usize, base: usize, entry: ?*const RF };

fn step(kind: u32, ctx: *Ctx) ?Step {
    const pc: usize = @intCast(ctx.rip().*);
    if (pc == 0) return null;
    var base: usize = 0;
    if (lookup(pc, &base)) |f| {
        var data: ?*anyopaque = null;
        var frame: usize = 0;
        const h = virtualUnwind(kind, base, pc, f, ctx, &data, &frame, null);
        return .{ .handler = @ptrCast(@alignCast(h)), .data = data, .frame = frame, .base = base, .entry = f };
    }
    // a leaf: only if its caller is code with unwind data:
    const sp: usize = @intCast(ctx.rsp().*);
    const ret: usize = @intCast(rd64(sp));
    var b: usize = 0;
    if (lookup(ret, &b) == null) return null;
    ctx.rip().* = ret;
    ctx.rsp().* = sp + 8;
    return .{ .handler = null, .data = null, .frame = sp, .base = 0, .entry = null };
}

// THE DISPATCH: each thread's exception being handled (where it was raised:
// unwinding starts there, not in the handlers' frames)

const Current = struct { thread: u32, ctx: *Ctx };
var current: [64]?Current = @splat(null);
var current_lock: kern.Lock = .{};

fn setCurrent(ctx: ?*Ctx) ?*Ctx {
    const me = threads.GetCurrentThreadId();
    current_lock.take();
    defer current_lock.give();
    var free: ?usize = null;
    for (&current, 0..) |*c, i| {
        if (c.*) |x| if (x.thread == me) {
            const was = x.ctx;
            c.* = if (ctx) |n| .{ .thread = me, .ctx = n } else null;
            return was;
        };
        if (c.* == null and free == null) free = i;
    }
    if (ctx) |n| if (free) |i| {
        current[i] = .{ .thread = me, .ctx = n };
    };
    return null;
}

fn currentCtx() ?*Ctx {
    const me = threads.GetCurrentThreadId();
    current_lock.take();
    defer current_lock.give();
    for (current[0..]) |c| if (c) |x| if (x.thread == me) return x.ctx;
    return null;
}

// Search: the frames' exception handlers, from where it was raised up;
// true: one said continue (execution goes on at ctx)
fn dispatch(rec: *Rec, raised: *Ctx) bool {
    var ctx = raised.*;
    var n: usize = 0;
    while (n < 4096) : (n += 1) {
        var here = ctx; // this frame's state, the handler's context
        const s = step(UNW_FLAG_EHANDLER, &ctx) orelse return false;
        const h = s.handler orelse continue;
        var d: Dispatch = .{
            .control_pc = @intCast(here.rip().*),
            .image_base = s.base,
            .function_entry = s.entry,
            .establisher_frame = s.frame,
            .target_ip = 0,
            .context_record = &here,
            .language_handler = @ptrCast(h),
            .handler_data = s.data,
            .history_table = null,
            .scope_index = 0,
            .fill0 = 0,
        };
        const was = setCurrent(raised);
        const r = h(rec, s.frame, &here, &d);
        _ = setCurrent(was);
        switch (r) {
            continue_execution => {
                if (rec.flags & EXCEPTION_NONCONTINUABLE != 0) unhandled(STATUS_NONCONTINUABLE_EXCEPTION);
                return true;
            },
            else => {}, // continue search (nested, collided: as that)
        }
    }
    return false;
}

pub fn unhandled(code: u32) noreturn {
    var buf: [64]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, "Exception 0x{X:0>8}: the program ends\n", .{code}) catch "Exception\n";
    kern.api().console.print_error(msg.ptr, msg.len);
    kern.api().programs.exit(255);
}

// RaiseException's work: ctx is its caller's (the assembly's entry)
fn raiseCore(code: DWORD, flags: DWORD, n: DWORD, args: ?[*]const usize, ctx: *Ctx) callconv(cc) void {
    var rec: Rec = .{ .code = code, .flags = flags & EXCEPTION_NONCONTINUABLE, .record = null, .address = @intCast(ctx.rip().*), .count = @min(n, 15), .info = @splat(0) };
    if (args) |p| @memcpy(rec.info[0..rec.count], p[0..rec.count]);
    if (vectored.first(&rec, ctx)) return;
    if (dispatch(&rec, ctx)) {
        vectored.continued(&rec, ctx);
        return; // continued: back to the caller
    }
    // the program's last chance (SetUnhandledExceptionFilter's):
    if (program.filter) |f| {
        var ptrs = [2]usize{ @intFromPtr(&rec), @intFromPtr(ctx) };
        if (f(@ptrCast(&ptrs)) == -1) return; // EXCEPTION_CONTINUE_EXECUTION
    }
    unhandled(code);
}

// THE UNWIND: termination handlers from where the exception was raised
// (or RtlUnwindEx's caller) up to frame, then on at ip

fn unwindCore(frame: usize, ip: usize, rec_in: ?*Rec, retval: usize, out: ?*Ctx, caller: *Ctx) callconv(cc) noreturn {
    var ctx = (currentCtx() orelse caller).*;
    var local: Rec = .{ .code = STATUS_UNWIND, .flags = 0, .record = null, .address = @intCast(ctx.rip().*), .count = 0, .info = @splat(0) };
    const rec = rec_in orelse &local;
    rec.flags |= EXCEPTION_UNWINDING;
    if (frame == 0) rec.flags |= EXCEPTION_EXIT_UNWIND;
    var n: usize = 0;
    while (n < 4096) : (n += 1) {
        var next = ctx;
        const s = step(UNW_FLAG_UHANDLER, &next) orelse unhandled(rec.code);
        // passed the target:
        if (frame != 0 and s.frame > frame) unhandled(rec.code);
        if (s.frame == frame) rec.flags |= EXCEPTION_TARGET_UNWIND;
        if (s.handler) |h| {
            var d: Dispatch = .{
                .control_pc = @intCast(ctx.rip().*),
                .image_base = s.base,
                .function_entry = s.entry,
                .establisher_frame = s.frame,
                .target_ip = ip,
                .context_record = &ctx,
                .language_handler = @ptrCast(h),
                .handler_data = s.data,
                .history_table = null,
                .scope_index = 0,
                .fill0 = 0,
            };
            _ = h(rec, s.frame, &ctx, &d);
            rec.flags &= ~@as(u32, EXCEPTION_TARGET_UNWIND);
        }
        if (s.frame == frame) break;
        ctx = next;
    }
    ctx.reg(0).* = retval;
    ctx.rip().* = ip;
    if (out) |o| o.* = ctx;
    _ = setCurrent(null);
    restore(&ctx, rec);
}

// THE CONTEXT RESTORED: execution goes on there. A consolidation
// (MSVC's catch blocks) first calls its callback, on this stack (the
// thrower's frames, the exception's object, stay), under a machine
// frame whose caller is the target (unwinding through it goes there),
// and goes on where it returns; a longjmp takes its buffer's registers.
fn restore(ctx: *Ctx, rec: ?*Rec) noreturn {
    if (rec) |r| {
        if (r.code == STATUS_UNWIND_CONSOLIDATE and r.count >= 1) zk_consolidate(ctx, r.info[0], r);
        if (r.code == STATUS_LONGJUMP and r.count >= 1) {
            // MSVC's _JUMP_BUFFER: Frame Rbx Rsp Rbp Rsi Rdi R12-R15 Rip
            // MxCsr FpCsr Spare Xmm6-Xmm15:
            const jb: [*]const u8 = @ptrFromInt(r.info[0]);
            const at = struct {
                fn q(p: [*]const u8, o: usize) u64 {
                    return @as(*align(1) const u64, @ptrCast(p + o)).*;
                }
            }.q;
            ctx.reg(3).* = at(jb, 0x08);
            ctx.reg(4).* = at(jb, 0x10);
            ctx.reg(5).* = at(jb, 0x18);
            ctx.reg(6).* = at(jb, 0x20);
            ctx.reg(7).* = at(jb, 0x28);
            for (12..16, 0..) |reg, i| ctx.reg(reg).* = at(jb, 0x30 + i * 8);
            ctx.rip().* = at(jb, 0x50);
            for (6..16, 0..) |x, i| ctx.xmm(x).* = (jb + 0x60 + i * 16)[0..16].*;
        }
    }
    zk_restore(ctx);
}

pub fn RtlRestoreContext(ctx: ?*anyopaque, rec: ?*anyopaque) callconv(cc) void {
    if (!x64) return;
    restore(@ptrCast(@alignCast(ctx orelse return)), @ptrCast(@alignCast(rec)));
}

// THE ENTRIES IN ASSEMBLY: a context captured, the caller's made of it
// (its return address and stack), the Zig above called

extern fn zk_capture(ctx: *Ctx) callconv(cc) void;
extern fn zk_restore(ctx: *Ctx) callconv(cc) noreturn;
extern fn zk_consolidate(ctx: *Ctx, callback: usize, rec: *Rec) callconv(cc) noreturn;
extern fn zk_raise(code: DWORD, flags: DWORD, n: DWORD, args: ?[*]const usize) callconv(cc) void;
extern fn zk_unwind(frame: ?*anyopaque, ip: ?*anyopaque, rec: ?*anyopaque, retval: ?*anyopaque) callconv(cc) void;
extern fn zk_unwind_ex(frame: ?*anyopaque, ip: ?*anyopaque, rec: ?*anyopaque, retval: ?*anyopaque, ctx: ?*anyopaque, history: ?*anyopaque) callconv(cc) void;
extern const zk_consolidate_end: u8;

fn captureFallback(_: ?*anyopaque) callconv(cc) void {}

pub const RtlCaptureContext: *const fn (?*anyopaque) callconv(cc) void = if (x64) @ptrCast(&zk_capture) else if (builtin.cpu.arch == .x86) vectored.capture86 else &captureFallback;

// No frames' handlers (ARM64, RISC-V): the vectored ones asked, with a
// context of zeros (no registers read)
fn raiseFallback(code: DWORD, flags: DWORD, n: DWORD, args: ?[*]const usize) callconv(cc) void {
    var rec: Rec = .{ .code = code, .flags = flags & EXCEPTION_NONCONTINUABLE, .record = null, .address = @returnAddress(), .count = @min(n, 15), .info = @splat(0) };
    if (args) |p| @memcpy(rec.info[0..rec.count], p[0..rec.count]);
    var ctx: Ctx = .{ .bytes = @splat(0) };
    if (vectored.first(&rec, &ctx)) {
        if (rec.flags & EXCEPTION_NONCONTINUABLE != 0) unhandled(STATUS_NONCONTINUABLE_EXCEPTION);
        return;
    }
    unhandled(code);
}

pub const RaiseException: *const fn (DWORD, DWORD, DWORD, ?[*]const usize) callconv(cc) void = if (x64) &zk_raise else if (seh_x86.enabled) seh_x86.RaiseException else &raiseFallback;

fn unwindFallback(_: ?*anyopaque, _: ?*anyopaque, rec: ?*anyopaque, _: ?*anyopaque) callconv(cc) void {
    const r: ?*Rec = @ptrCast(@alignCast(rec));
    unhandled(if (r) |x| x.code else STATUS_UNWIND);
}

fn unwindExFallback(frame: ?*anyopaque, ip: ?*anyopaque, rec: ?*anyopaque, retval: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque) callconv(cc) void {
    unwindFallback(frame, ip, rec, retval);
}

pub const RtlUnwind: *const fn (?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque) callconv(cc) void = if (x64) &zk_unwind else if (seh_x86.enabled) @ptrCast(seh_x86.RtlUnwind) else &unwindFallback;
pub const RtlUnwindEx: *const fn (?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque) callconv(cc) void = if (x64) &zk_unwind_ex else &unwindExFallback;

comptime {
    if (x64) {
        @export(&raiseCore, .{ .name = "zk_raise_core", .visibility = .hidden });
        @export(&unwindCore, .{ .name = "zk_unwind_core", .visibility = .hidden });
    }
}

// The consolidation thunk's unwind data: a machine frame (the target's
// Rip, Rsp) under 0x20 bytes of the callee's home space. UNWIND_INFO:
// version 1, no prolog, 2 codes (ALLOC_SMALL 0x20, PUSH_MACHFRAME).
const thunk_info align(4) = [8]u8{ 0x01, 0x00, 0x02, 0x00, 0x00, 0x32, 0x00, 0x0A };
var thunk_rf: RF = undefined;
var thunk_base: usize = 0;

fn thunkEntry(pc: usize, base: *usize) ?*const RF {
    if (!x64) return null;
    const start = @intFromPtr(&zk_consolidate);
    const end = @intFromPtr(&zk_consolidate_end);
    if (pc < start or pc >= end) return null;
    if (thunk_base == 0) {
        const info = @intFromPtr(&thunk_info);
        const b = @min(start, info);
        thunk_rf = .{ .BeginAddress = @intCast(start - b), .EndAddress = @intCast(end - b), .UnwindData = @intCast(info - b) };
        thunk_base = b;
    }
    base.* = thunk_base;
    return &thunk_rf;
}

comptime {
    if (x64) asm (
        \\.text
        \\.p2align 4
        \\.globl zk_capture
        \\.hidden zk_capture
        \\zk_capture:
        \\  pushfq
        \\  movq %rax, 0x78(%rcx)
        \\  movq %rcx, 0x80(%rcx)
        \\  movq %rdx, 0x88(%rcx)
        \\  movq %rbx, 0x90(%rcx)
        \\  leaq 16(%rsp), %rax
        \\  movq %rax, 0x98(%rcx)
        \\  movq %rbp, 0xa0(%rcx)
        \\  movq %rsi, 0xa8(%rcx)
        \\  movq %rdi, 0xb0(%rcx)
        \\  movq %r8, 0xb8(%rcx)
        \\  movq %r9, 0xc0(%rcx)
        \\  movq %r10, 0xc8(%rcx)
        \\  movq %r11, 0xd0(%rcx)
        \\  movq %r12, 0xd8(%rcx)
        \\  movq %r13, 0xe0(%rcx)
        \\  movq %r14, 0xe8(%rcx)
        \\  movq %r15, 0xf0(%rcx)
        \\  movq 8(%rsp), %rax
        \\  movq %rax, 0xf8(%rcx)
        \\  movw %cs, 0x38(%rcx)
        \\  movw %ds, 0x3a(%rcx)
        \\  movw %es, 0x3c(%rcx)
        \\  movw %fs, 0x3e(%rcx)
        \\  movw %gs, 0x40(%rcx)
        \\  movw %ss, 0x42(%rcx)
        \\  popq %rax
        \\  movl %eax, 0x44(%rcx)
        \\  fxsaveq 0x100(%rcx)
        \\  stmxcsr 0x34(%rcx)
        \\  movl $0x10000f, 0x30(%rcx)
        \\  movq 0x78(%rcx), %rax
        \\  ret
        \\
        \\.p2align 4
        \\.globl zk_restore
        \\.hidden zk_restore
        \\zk_restore:
        \\  movq 0x98(%rcx), %rax
        \\  subq $32, %rax
        \\  movq 0x78(%rcx), %rdx
        \\  movq %rdx, 0(%rax)
        \\  movq 0x80(%rcx), %rdx
        \\  movq %rdx, 8(%rax)
        \\  movl 0x44(%rcx), %edx
        \\  andl $0xcd5, %edx
        \\  orl $0x202, %edx
        \\  movq %rdx, 16(%rax)
        \\  movq 0xf8(%rcx), %rdx
        \\  movq %rdx, 24(%rax)
        \\  fxrstorq 0x100(%rcx)
        \\  ldmxcsr 0x34(%rcx)
        \\  movq 0x88(%rcx), %rdx
        \\  movq 0x90(%rcx), %rbx
        \\  movq 0xa0(%rcx), %rbp
        \\  movq 0xa8(%rcx), %rsi
        \\  movq 0xb0(%rcx), %rdi
        \\  movq 0xb8(%rcx), %r8
        \\  movq 0xc0(%rcx), %r9
        \\  movq 0xc8(%rcx), %r10
        \\  movq 0xd0(%rcx), %r11
        \\  movq 0xd8(%rcx), %r12
        \\  movq 0xe0(%rcx), %r13
        \\  movq 0xe8(%rcx), %r14
        \\  movq 0xf0(%rcx), %r15
        \\  movq %rax, %rsp
        \\  popq %rax
        \\  popq %rcx
        \\  popfq
        \\  ret
        \\
        \\.p2align 4
        \\.globl zk_consolidate
        \\.hidden zk_consolidate
        \\zk_consolidate:
        \\  movq %rsp, %rax
        \\  subq $0x28, %rax
        \\  andq $-16, %rax
        \\  movq 0xf8(%rcx), %r9
        \\  movq %r9, 0(%rax)
        \\  movq %rcx, 8(%rax)
        \\  movq 0x98(%rcx), %r9
        \\  movq %r9, 24(%rax)
        \\  movq %rax, %rsp
        \\  subq $0x20, %rsp
        \\  movq 0x90(%rcx), %rbx
        \\  movq 0xa0(%rcx), %rbp
        \\  movq 0xa8(%rcx), %rsi
        \\  movq 0xb0(%rcx), %rdi
        \\  movq 0xd8(%rcx), %r12
        \\  movq 0xe0(%rcx), %r13
        \\  movq 0xe8(%rcx), %r14
        \\  movq 0xf0(%rcx), %r15
        \\  movdqu 0x200(%rcx), %xmm6
        \\  movdqu 0x210(%rcx), %xmm7
        \\  movdqu 0x220(%rcx), %xmm8
        \\  movdqu 0x230(%rcx), %xmm9
        \\  movdqu 0x240(%rcx), %xmm10
        \\  movdqu 0x250(%rcx), %xmm11
        \\  movdqu 0x260(%rcx), %xmm12
        \\  movdqu 0x270(%rcx), %xmm13
        \\  movdqu 0x280(%rcx), %xmm14
        \\  movdqu 0x290(%rcx), %xmm15
        \\  movq %r8, %rcx
        \\  callq *%rdx
        \\  movq 0x28(%rsp), %rcx
        \\  movq %rax, 0xf8(%rcx)
        \\  jmp zk_restore
        \\.globl zk_consolidate_end
        \\.hidden zk_consolidate_end
        \\zk_consolidate_end:
        \\  ud2
        \\
        \\.p2align 4
        \\.globl zk_raise
        \\.hidden zk_raise
        \\zk_raise:
        \\  subq $0x528, %rsp
        \\  movq %rcx, 0x500(%rsp)
        \\  movq %rdx, 0x508(%rsp)
        \\  movq %r8, 0x510(%rsp)
        \\  movq %r9, 0x518(%rsp)
        \\  leaq 0x30(%rsp), %rcx
        \\  callq zk_capture
        \\  movq 0x528(%rsp), %rax
        \\  movq %rax, 0x128(%rsp)
        \\  leaq 0x530(%rsp), %rax
        \\  movq %rax, 0xc8(%rsp)
        \\  movq 0x500(%rsp), %rcx
        \\  movq 0x508(%rsp), %rdx
        \\  movq 0x510(%rsp), %r8
        \\  movq 0x518(%rsp), %r9
        \\  leaq 0x30(%rsp), %rax
        \\  movq %rax, 0x20(%rsp)
        \\  callq zk_raise_core
        \\  addq $0x528, %rsp
        \\  ret
        \\
        \\.p2align 4
        \\.globl zk_unwind
        \\.hidden zk_unwind
        \\zk_unwind:
        \\  xorl %r10d, %r10d
        \\  jmp 1f
        \\.globl zk_unwind_ex
        \\.hidden zk_unwind_ex
        \\zk_unwind_ex:
        \\  movq 0x28(%rsp), %r10
        \\1:
        \\  subq $0x538, %rsp
        \\  movq %rcx, 0x500(%rsp)
        \\  movq %rdx, 0x508(%rsp)
        \\  movq %r8, 0x510(%rsp)
        \\  movq %r9, 0x518(%rsp)
        \\  movq %r10, 0x520(%rsp)
        \\  leaq 0x30(%rsp), %rcx
        \\  callq zk_capture
        \\  movq 0x538(%rsp), %rax
        \\  movq %rax, 0x128(%rsp)
        \\  leaq 0x540(%rsp), %rax
        \\  movq %rax, 0xc8(%rsp)
        \\  movq 0x500(%rsp), %rcx
        \\  movq 0x508(%rsp), %rdx
        \\  movq 0x510(%rsp), %r8
        \\  movq 0x518(%rsp), %r9
        \\  movq 0x520(%rsp), %rax
        \\  movq %rax, 0x20(%rsp)
        \\  leaq 0x30(%rsp), %rax
        \\  movq %rax, 0x28(%rsp)
        \\  callq zk_unwind_core
        \\  ud2
    );
}
