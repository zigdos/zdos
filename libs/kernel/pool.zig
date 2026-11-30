// THREAD POOL: timer queues, QueueUserWorkItem and registered waits,
// and Vista's pool objects (timers, work, waits, I/O, cleanup groups),
// BindIoCompletionCallback (I/O through one port of the pool's). One
// timer thread hands due timers to the workers (up to max_workers,
// started as work waits); each wait has a thread of its own. Pools
// and their limits are taken and ignored: there is one per process.
const std = @import("std");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const sync = @import("sync.zig");
const threads = @import("threads.zig");
const clock = @import("clock.zig");
const program = @import("program.zig");
const ports = @import("ports.zig");
const files = @import("files.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const PV = ?*anyopaque;

const INFINITE: DWORD = 0xFFFFFFFF;
const WAIT_OBJECT_0: DWORD = 0;
const WAIT_TIMEOUT: DWORD = 0x102;
const WT_EXECUTEONLYONCE: DWORD = 0x8;
const max_workers = 8;

pub const WAITORTIMER = *const fn (PV, u8) callconv(cc) void;
pub const TP_SIMPLE = *const fn (*Instance, PV) callconv(cc) void;
pub const TP_WORK = *const fn (*Instance, PV, *Obj) callconv(cc) void;
pub const TP_TIMER = *const fn (*Instance, PV, *Obj) callconv(cc) void;
pub const TP_WAIT = *const fn (*Instance, PV, *Obj, DWORD) callconv(cc) void;
pub const TP_IO = *const fn (*Instance, PV, PV, u32, usize, *Obj) callconv(cc) void;
// LPOVERLAPPED_COMPLETION_ROUTINE (BindIoCompletionCallback's)
pub const IO_DONE = *const fn (DWORD, DWORD, PV) callconv(cc) void;

const CB = ?*const anyopaque;
const FT = ?*const k.FILETIME;

fn objOf(p: PV) *Obj {
    return @ptrCast(@alignCast(p.?));
}

fn instOf(p: PV) *Instance {
    return @ptrCast(@alignCast(p.?));
}

fn envOf(p: ?*const anyopaque) ?*const Environ {
    return @ptrCast(@alignCast(p));
}

fn ticksOf(ft: FT) ?i64 {
    const f = ft orelse return null;
    return @bitCast(@as(u64, f.dwHighDateTime) << 32 | f.dwLowDateTime);
}

// TP_CALLBACK_ENVIRON's start, as winnt.h lays it out
const Environ = extern struct {
    version: DWORD,
    pool: PV,
    cleanup_group: ?*Group,
};

// What a callback asked to happen when it returns
pub const Instance = struct {
    event: HANDLE = 0,
    semaphore: HANDLE = 0,
    sem_count: DWORD = 0,
    mutex: HANDLE = 0,
    cs: ?*k.CRITICAL_SECTION = null,
    lib: HANDLE = 0,
    obj: ?*Obj = null,
    counted: bool = true,
};

// A timer, a piece of work or a wait (legacy ones too)
pub const Obj = struct {
    kind: enum { timer, work, wait, simple, io },
    legacy: bool = false,
    func: *const anyopaque,
    ctx: PV,
    group: ?*Group = null,
    next_member: ?*Obj = null,
    // timers: when (GetTickCount64 ms) and every how often
    due: u64 = 0,
    period: DWORD = 0,
    armed: bool = false,
    next_timer: ?*Obj = null,
    // waits: the object, the time limit, the thread's wake-up
    handle: HANDLE = 0,
    limit: DWORD = INFINITE,
    once: bool = true,
    rearm: HANDLE = 0,
    thread: bool = false,
    // I/O: completions expected (StartThreadpoolIo's), the file
    io_expected: u32 = 0,
    // callbacks queued, running; closed: freed once both are 0
    queued: u32 = 0,
    running: u32 = 0,
    closed: bool = false,
    // an event the legacy delete calls set when all is done
    done_event: HANDLE = 0,
};

pub const Group = struct {
    members: ?*Obj = null,
};

var lock: kern.Lock = .{};

fn allocObj(o: Obj) ?*Obj {
    const p = a.create(Obj) catch {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    p.* = o;
    return p;
}

// Freed once nothing refers to it (the lock held)
fn maybeFree(o: *Obj) void {
    if (!o.closed or o.queued != 0 or o.running != 0 or o.armed or o.thread) return;
    if (o.done_event != 0) _ = sync.SetEvent(o.done_event);
    if (o.rearm != 0) _ = kern.CloseHandle(o.rearm);
    a.destroy(o);
}

fn join(o: *Obj, env: ?*const Environ) void {
    const e = env orelse return;
    const g = e.cleanup_group orelse return;
    lock.take();
    defer lock.give();
    o.group = g;
    o.next_member = g.members;
    g.members = o;
}

fn leaveGroup(o: *Obj) void {
    const g = o.group orelse return;
    var at = &g.members;
    while (at.*) |m| : (at = &m.next_member) {
        if (m == o) {
            at.* = o.next_member;
            break;
        }
    }
    o.group = null;
}

// WORKERS

const Item = struct { obj: *Obj, result: DWORD, ov: PV = null, bytes: usize = 0, next: ?*Item = null };

var queue_head: ?*Item = null;
var queue_tail: ?*Item = null;
var work_sem: HANDLE = 0;
var workers: u32 = 0;
var idle: u32 = 0;

// The lock held: o's callback to run (result: a wait's)
fn enqueue(o: *Obj, result: DWORD) bool {
    return enqueueIo(o, result, null, 0);
}

// The lock held: with an I/O completion's OVERLAPPED and bytes
fn enqueueIo(o: *Obj, result: DWORD, ov: PV, bytes: usize) bool {
    if (work_sem == 0) {
        work_sem = sync.CreateSemaphoreW(null, 0, 0x7FFFFFFF, null);
        if (work_sem == 0) return false;
    }
    const it = a.create(Item) catch return false;
    it.* = .{ .obj = o, .result = result, .ov = ov, .bytes = bytes };
    if (queue_tail) |t| t.next = it else queue_head = it;
    queue_tail = it;
    o.queued += 1;
    if (idle == 0 and workers < max_workers) startWorker();
    _ = sync.ReleaseSemaphore(work_sem, 1, null);
    return true;
}

fn startWorker() void {
    const h = threads.CreateThread(null, 0, &workerMain, null, 0, null);
    if (h == 0) return;
    _ = kern.CloseHandle(h);
    workers += 1;
}

// The lock held: o's queued callbacks dropped
fn dropQueued(o: *Obj) void {
    var at = &queue_head;
    var last: ?*Item = null;
    while (at.*) |it| {
        if (it.obj == o) {
            at.* = it.next;
            o.queued -= 1;
            a.destroy(it);
            continue;
        }
        last = it;
        at = &it.next;
    }
    queue_tail = last;
}

fn workerMain(_: PV) callconv(cc) DWORD {
    while (true) {
        lock.take();
        idle += 1;
        lock.give();
        _ = sync.WaitForSingleObject(work_sem, INFINITE);
        lock.take();
        idle -= 1;
        const it = queue_head orelse {
            lock.give();
            continue;
        };
        queue_head = it.next;
        if (queue_head == null) queue_tail = null;
        const o = it.obj;
        const result = it.result;
        const ov = it.ov;
        const bytes = it.bytes;
        a.destroy(it);
        o.queued -= 1;
        o.running += 1;
        lock.give();
        call(o, result, ov, bytes);
    }
}

fn call(o: *Obj, result: DWORD, ov: PV, bytes: usize) void {
    var inst: Instance = .{ .obj = o };
    if (o.legacy) {
        switch (o.kind) {
            .work, .simple => _ = @as(k.THREAD_START, @ptrCast(@alignCast(o.func)))(o.ctx),
            .io => @as(IO_DONE, @ptrCast(@alignCast(o.func)))(result, @intCast(bytes), ov),
            else => @as(WAITORTIMER, @ptrCast(@alignCast(o.func)))(o.ctx, @intFromBool(o.kind == .timer or result == WAIT_TIMEOUT)),
        }
    } else switch (o.kind) {
        .simple => @as(TP_SIMPLE, @ptrCast(@alignCast(o.func)))(&inst, o.ctx),
        .work => @as(TP_WORK, @ptrCast(@alignCast(o.func)))(&inst, o.ctx, o),
        .timer => @as(TP_TIMER, @ptrCast(@alignCast(o.func)))(&inst, o.ctx, o),
        .wait => @as(TP_WAIT, @ptrCast(@alignCast(o.func)))(&inst, o.ctx, o, result),
        .io => @as(TP_IO, @ptrCast(@alignCast(o.func)))(&inst, o.ctx, ov, result, bytes, o),
    }
    finish(&inst);
}

// What the callback asked for; o no longer running
fn finish(inst: *Instance) void {
    if (inst.cs) |cs| sync.LeaveCriticalSection(cs);
    if (inst.mutex != 0) _ = sync.ReleaseMutex(inst.mutex);
    if (inst.semaphore != 0) _ = sync.ReleaseSemaphore(inst.semaphore, @intCast(inst.sem_count), null);
    if (inst.event != 0) _ = sync.SetEvent(inst.event);
    if (inst.lib != 0) _ = program.FreeLibrary(inst.lib);
    if (!inst.counted) return;
    const o = inst.obj.?;
    lock.take();
    defer lock.give();
    o.running -= 1;
    if (o.kind == .simple) o.closed = true;
    maybeFree(o);
}

// Until o has no callbacks queued (unless cancelled) or running
fn waitCallbacks(o: *Obj, cancel: bool) void {
    lock.take();
    if (cancel) dropQueued(o);
    while (o.queued != 0 or o.running != 0) {
        lock.give();
        clock.Sleep(1);
        lock.take();
    }
    lock.give();
}

// TIMERS: a list the timer thread sleeps on (until the
// earliest is due, or timers_changed)

var timers: ?*Obj = null;
var timers_changed: HANDLE = 0;
var timer_thread = false;

fn now() u64 {
    return clock.GetTickCount64();
}

// The lock held: o set to go off at due, again every period ms
fn arm(o: *Obj, due: u64, period: DWORD) bool {
    if (timers_changed == 0) {
        timers_changed = sync.CreateEventW(null, 0, 0, null);
        if (timers_changed == 0) return false;
    }
    if (!timer_thread) {
        const h = threads.CreateThread(null, 0, &timerMain, null, 0, null);
        if (h == 0) return false;
        _ = kern.CloseHandle(h);
        timer_thread = true;
    }
    if (!o.armed) {
        o.next_timer = timers;
        timers = o;
    }
    o.armed = true;
    o.due = due;
    o.period = period;
    _ = sync.SetEvent(timers_changed);
    return true;
}

// The lock held
fn disarm(o: *Obj) void {
    if (!o.armed) return;
    var at = &timers;
    while (at.*) |t| : (at = &t.next_timer) {
        if (t == o) {
            at.* = o.next_timer;
            break;
        }
    }
    o.armed = false;
}

fn timerMain(_: PV) callconv(cc) DWORD {
    while (true) {
        lock.take();
        const t = now();
        var next: u64 = std.math.maxInt(u64);
        var it = timers;
        while (it) |o| {
            it = o.next_timer;
            if (o.due <= t) {
                _ = enqueue(o, 0);
                if (o.period != 0) {
                    o.due = @max(o.due + o.period, t);
                } else disarm(o);
            }
            if (o.armed) next = @min(next, o.due);
        }
        lock.give();
        const ms: DWORD = if (next == std.math.maxInt(u64)) INFINITE else @intCast(@min(next -| now(), 0x7FFFFFFF));
        _ = sync.WaitForSingleObject(timers_changed, ms);
    }
}

// FILETIME due times: negative relative (100 ns), else absolute
fn dueOf(v: i64) u64 {
    if (v < 0) return now() + @as(u64, @intCast(@divTrunc(-v, 10_000)));
    var sys: k.FILETIME = undefined;
    clock.GetSystemTimeAsFileTime(&sys);
    const t: i64 = @bitCast(@as(u64, sys.dwHighDateTime) << 32 | sys.dwLowDateTime);
    return now() + @as(u64, @intCast(@divTrunc(@max(v - t, 0), 10_000)));
}

// WAITS: a thread for each, on the object and rearm

fn waitMain(arg: PV) callconv(cc) DWORD {
    const o: *Obj = @ptrCast(@alignCast(arg.?));
    while (true) {
        lock.take();
        if (o.closed and o.handle == 0) {
            o.thread = false;
            maybeFree(o);
            lock.give();
            return 0;
        }
        const h = o.handle;
        const limit = o.limit;
        lock.give();
        if (h == 0) {
            _ = sync.WaitForSingleObject(o.rearm, INFINITE);
            continue;
        }
        const hs = [2]HANDLE{ o.rearm, h };
        const r = sync.WaitForMultipleObjects(2, &hs, 0, limit);
        if (r == WAIT_OBJECT_0) continue; // changed or closed
        lock.take();
        if (o.handle == h) {
            const result: DWORD = if (r == WAIT_TIMEOUT) WAIT_TIMEOUT else WAIT_OBJECT_0;
            if (o.once) o.handle = 0;
            _ = enqueue(o, result);
        }
        lock.give();
        // a signalled event stays so: the callback first
        if (!o.once) waitCallbacks(o, false);
    }
}

// The lock held: o watches h (0: nothing)
fn watch(o: *Obj, h: HANDLE, limit: DWORD) bool {
    if (o.rearm == 0) {
        o.rearm = sync.CreateEventW(null, 0, 0, null);
        if (o.rearm == 0) return false;
    }
    o.handle = h;
    o.limit = limit;
    if (!o.thread and h != 0) {
        const t = threads.CreateThread(null, 0, &waitMain, o, 0, null);
        if (t == 0) return false;
        _ = kern.CloseHandle(t);
        o.thread = true;
    }
    _ = sync.SetEvent(o.rearm);
    return true;
}

fn close(o: *Obj) void {
    lock.take();
    defer lock.give();
    leaveGroup(o);
    disarm(o);
    o.closed = true;
    if (o.kind == .io) unbind(o);
    if (o.kind == .wait) {
        o.handle = 0;
        if (o.rearm != 0) _ = sync.SetEvent(o.rearm);
    }
    maybeFree(o);
}

// VISTA'S POOL

pub fn CreateThreadpool(_: PV) callconv(cc) PV {
    return @ptrCast(&lock);
}

pub fn CloseThreadpool(_: PV) callconv(cc) void {}

pub fn SetThreadpoolThreadMaximum(_: PV, _: DWORD) callconv(cc) void {}

pub fn SetThreadpoolThreadMinimum(_: PV, _: DWORD) callconv(cc) BOOL {
    return 1;
}

pub fn CreateThreadpoolWork(f: CB, ctx: PV, env: ?*const anyopaque) callconv(cc) PV {
    const o = allocObj(.{ .kind = .work, .func = f orelse return null, .ctx = ctx }) orelse return null;
    join(o, envOf(env));
    return o;
}

pub fn SubmitThreadpoolWork(o: PV) callconv(cc) void {
    lock.take();
    defer lock.give();
    _ = enqueue(objOf(o), 0);
}

pub fn WaitForThreadpoolWorkCallbacks(o: PV, cancel: BOOL) callconv(cc) void {
    waitCallbacks(objOf(o), cancel != 0);
}

pub fn CloseThreadpoolWork(o: PV) callconv(cc) void {
    close(objOf(o));
}

pub fn TrySubmitThreadpoolCallback(f: CB, ctx: PV, env: ?*const anyopaque) callconv(cc) BOOL {
    _ = env;
    const o = allocObj(.{ .kind = .simple, .func = f orelse return 0, .ctx = ctx }) orelse return 0;
    lock.take();
    defer lock.give();
    if (!enqueue(o, 0)) {
        a.destroy(o);
        return 0;
    }
    return 1;
}

pub fn CreateThreadpoolTimer(f: CB, ctx: PV, env: ?*const anyopaque) callconv(cc) PV {
    const o = allocObj(.{ .kind = .timer, .func = f orelse return null, .ctx = ctx }) orelse return null;
    join(o, envOf(env));
    return o;
}

// due null: stopped; window (coalescing) ignored
pub fn SetThreadpoolTimer(p: PV, due: FT, period: DWORD, _: DWORD) callconv(cc) void {
    const o = objOf(p);
    lock.take();
    defer lock.give();
    const d = ticksOf(due) orelse return disarm(o);
    _ = arm(o, dueOf(d), period);
}

pub fn SetThreadpoolTimerEx(o: PV, due: FT, period: DWORD, window: DWORD) callconv(cc) BOOL {
    const was = IsThreadpoolTimerSet(o);
    SetThreadpoolTimer(o, due, period, window);
    return was;
}

pub fn IsThreadpoolTimerSet(o: PV) callconv(cc) BOOL {
    lock.take();
    defer lock.give();
    return @intFromBool(objOf(o).armed);
}

pub fn WaitForThreadpoolTimerCallbacks(o: PV, cancel: BOOL) callconv(cc) void {
    waitCallbacks(objOf(o), cancel != 0);
}

pub fn CloseThreadpoolTimer(o: PV) callconv(cc) void {
    close(objOf(o));
}

pub fn CreateThreadpoolWait(f: CB, ctx: PV, env: ?*const anyopaque) callconv(cc) PV {
    const o = allocObj(.{ .kind = .wait, .func = f orelse return null, .ctx = ctx }) orelse return null;
    join(o, envOf(env));
    return o;
}

// One callback per call (handle 0: none); limit null: none
pub fn SetThreadpoolWait(p: PV, h: HANDLE, limit: FT) callconv(cc) void {
    const o = objOf(p);
    lock.take();
    defer lock.give();
    const ms: DWORD = if (ticksOf(limit)) |l| @intCast(@min(dueOf(l) -| now(), 0x7FFFFFFE)) else INFINITE;
    _ = watch(o, h, ms);
}

pub fn SetThreadpoolWaitEx(o: PV, h: HANDLE, limit: FT, _: PV) callconv(cc) BOOL {
    lock.take();
    const was = objOf(o).handle != 0;
    lock.give();
    SetThreadpoolWait(o, h, limit);
    return @intFromBool(was);
}

pub fn WaitForThreadpoolWaitCallbacks(o: PV, cancel: BOOL) callconv(cc) void {
    waitCallbacks(objOf(o), cancel != 0);
}

pub fn CloseThreadpoolWait(o: PV) callconv(cc) void {
    close(objOf(o));
}

pub fn CreateThreadpoolCleanupGroup() callconv(cc) PV {
    const g = a.create(Group) catch {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return null;
    };
    g.* = .{};
    return g;
}

// Every member's callbacks waited for (or dropped), then closed;
// the cancel callback isn't called
pub fn CloseThreadpoolCleanupGroupMembers(p: PV, cancel: BOOL, _: PV) callconv(cc) void {
    const g: *Group = @ptrCast(@alignCast(p.?));
    while (true) {
        lock.take();
        const o = g.members orelse {
            lock.give();
            return;
        };
        g.members = o.next_member;
        o.group = null;
        disarm(o);
        if (o.kind == .wait) o.handle = 0;
        lock.give();
        waitCallbacks(o, cancel != 0);
        close(o);
    }
}

pub fn CloseThreadpoolCleanupGroup(g: PV) callconv(cc) void {
    a.destroy(@as(*Group, @ptrCast(@alignCast(g.?))));
}

// WHAT A CALLBACK ASKS FOR

pub fn SetEventWhenCallbackReturns(i: PV, h: HANDLE) callconv(cc) void {
    instOf(i).event = h;
}

pub fn ReleaseSemaphoreWhenCallbackReturns(i: PV, h: HANDLE, n: DWORD) callconv(cc) void {
    instOf(i).semaphore = h;
    instOf(i).sem_count = n;
}

pub fn ReleaseMutexWhenCallbackReturns(i: PV, h: HANDLE) callconv(cc) void {
    instOf(i).mutex = h;
}

pub fn LeaveCriticalSectionWhenCallbackReturns(i: PV, cs: *k.CRITICAL_SECTION) callconv(cc) void {
    instOf(i).cs = cs;
}

pub fn FreeLibraryWhenCallbackReturns(i: PV, lib: HANDLE) callconv(cc) void {
    instOf(i).lib = lib;
}

// Another worker for the rest
pub fn CallbackMayRunLong(_: PV) callconv(cc) BOOL {
    lock.take();
    defer lock.give();
    if (idle == 0 and workers < max_workers) startWorker();
    return @intFromBool(workers < max_workers or idle > 0);
}

// Its object no longer waits for this callback
pub fn DisassociateCurrentThreadFromCallback(p: PV) callconv(cc) void {
    const i = instOf(p);
    if (!i.counted) return;
    i.counted = false;
    const o = i.obj.?;
    lock.take();
    defer lock.give();
    o.running -= 1;
    if (o.kind == .simple) o.closed = true;
    maybeFree(o);
}

// TIMER QUEUES (one: the queue handles all stand for it)

var default_queue: u8 = 0;

pub fn CreateTimerQueue() callconv(cc) HANDLE {
    return @intFromPtr(&default_queue);
}

pub fn CreateTimerQueueTimer(out: ?*HANDLE, _: HANDLE, f: CB, ctx: PV, due: DWORD, period: DWORD, _: DWORD) callconv(cc) BOOL {
    const p = out orelse return kern.failWith(E.INVALID_PARAMETER);
    const o = allocObj(.{ .kind = .timer, .legacy = true, .func = f orelse return kern.failWith(E.INVALID_PARAMETER), .ctx = ctx }) orelse return 0;
    lock.take();
    defer lock.give();
    if (!arm(o, now() + due, period)) {
        a.destroy(o);
        return kern.failWith(E.NOT_ENOUGH_MEMORY);
    }
    p.* = @intFromPtr(o);
    return 1;
}

pub fn ChangeTimerQueueTimer(_: HANDLE, t: HANDLE, due: DWORD, period: DWORD) callconv(cc) BOOL {
    const o: *Obj = @ptrFromInt(t);
    lock.take();
    defer lock.give();
    return @intFromBool(arm(o, now() + due, period));
}

// done: 0 don't wait, INVALID_HANDLE_VALUE wait, else an event
// set once the callbacks are over
fn deleteLegacy(o: *Obj, done: HANDLE) BOOL {
    lock.take();
    disarm(o);
    dropQueued(o);
    if (o.kind == .wait) {
        o.handle = 0;
        if (o.rearm != 0) _ = sync.SetEvent(o.rearm);
    }
    const busy = o.running != 0;
    lock.give();
    if (done == k.INVALID_HANDLE_VALUE) {
        waitCallbacks(o, true);
        close(o);
        return 1;
    }
    if (done != 0) {
        lock.take();
        o.done_event = done;
        lock.give();
    }
    close(o);
    if (busy and done == 0) return kern.failWith(E.IO_PENDING);
    return 1;
}

pub fn DeleteTimerQueueTimer(_: HANDLE, t: HANDLE, done: HANDLE) callconv(cc) BOOL {
    if (t == 0) return kern.failWith(E.INVALID_PARAMETER);
    return deleteLegacy(@ptrFromInt(t), done);
}

// Every legacy timer deleted
pub fn DeleteTimerQueueEx(_: HANDLE, done: HANDLE) callconv(cc) BOOL {
    while (true) {
        lock.take();
        var it = timers;
        const o = while (it) |t| : (it = t.next_timer) {
            if (t.legacy) break t;
        } else null;
        lock.give();
        const t = o orelse break;
        _ = deleteLegacy(t, k.INVALID_HANDLE_VALUE);
    }
    if (done != 0 and done != k.INVALID_HANDLE_VALUE) _ = sync.SetEvent(done);
    return 1;
}

pub fn DeleteTimerQueue(q: HANDLE) callconv(cc) BOOL {
    return DeleteTimerQueueEx(q, 0);
}

pub fn QueueUserWorkItem(f: CB, ctx: PV, _: DWORD) callconv(cc) BOOL {
    const o = allocObj(.{ .kind = .simple, .legacy = true, .func = f orelse return kern.failWith(E.INVALID_PARAMETER), .ctx = ctx }) orelse return 0;
    lock.take();
    defer lock.give();
    if (!enqueue(o, 0)) {
        a.destroy(o);
        return kern.failWith(E.NOT_ENOUGH_MEMORY);
    }
    return 1;
}

pub fn RegisterWaitForSingleObject(out: ?*HANDLE, h: HANDLE, f: CB, ctx: PV, ms: DWORD, flags: DWORD) callconv(cc) BOOL {
    const p = out orelse return kern.failWith(E.INVALID_PARAMETER);
    if (h == 0) return kern.failWith(E.INVALID_HANDLE);
    const o = allocObj(.{ .kind = .wait, .legacy = true, .func = f orelse return kern.failWith(E.INVALID_PARAMETER), .ctx = ctx, .once = flags & WT_EXECUTEONLYONCE != 0 }) orelse return 0;
    lock.take();
    defer lock.give();
    if (!watch(o, h, ms)) {
        a.destroy(o);
        return kern.failWith(E.NOT_ENOUGH_MEMORY);
    }
    p.* = @intFromPtr(o);
    return 1;
}

pub fn UnregisterWaitEx(w: HANDLE, done: HANDLE) callconv(cc) BOOL {
    if (w == 0) return kern.failWith(E.INVALID_HANDLE);
    return deleteLegacy(@ptrFromInt(w), done);
}

pub fn UnregisterWait(w: HANDLE) callconv(cc) BOOL {
    return UnregisterWaitEx(w, 0);
}

// I/O: files associated with the pool's port, the object their key;
// a thread hands each completion to the workers

var io_port: HANDLE = 0;

// The lock held
fn ioPort() HANDLE {
    if (io_port != 0) return io_port;
    const p = ports.CreateIoCompletionPort(kern.invalid, 0, 0, 0);
    if (p == 0) return 0;
    const t = threads.CreateThread(null, 0, &ioMain, null, 0, null);
    if (t == 0) {
        _ = kern.CloseHandle(p);
        return 0;
    }
    _ = kern.CloseHandle(t);
    io_port = p;
    return p;
}

fn ioMain(_: PV) callconv(cc) DWORD {
    while (true) {
        var bytes: DWORD = 0;
        var key: usize = 0;
        var ov: ?*k.OVERLAPPED = null;
        if (ports.GetQueuedCompletionStatus(io_port, &bytes, &key, &ov, INFINITE) == 0 and ov == null) continue;
        if (key == 0) continue;
        const o: *Obj = @ptrFromInt(key);
        lock.take();
        // the pool's I/O objects take only what StartThreadpoolIo said:
        if (!o.closed and (o.legacy or o.io_expected > 0)) {
            if (!o.legacy) o.io_expected -= 1;
            _ = enqueueIo(o, 0, @ptrCast(ov), bytes);
        }
        lock.give();
    }
}

// The lock held: a file of o's associated with the port
fn bind(o: *Obj, file: HANDLE) bool {
    const port = ioPort();
    if (port == 0) return false;
    const f = files.fileOf(file) orelse return false;
    if (f.port != 0 and f.port != port) {
        kern.setError(E.INVALID_PARAMETER);
        return false;
    }
    f.port = port;
    f.port_key = @intFromPtr(o);
    o.handle = file;
    return true;
}

// The lock held: no more completions for o
fn unbind(o: *Obj) void {
    const f = files.fileOf(o.handle) orelse return;
    if (f.port_key == @intFromPtr(o)) {
        f.port = 0;
        f.port_key = 0;
    }
    o.handle = 0;
    o.io_expected = 0;
}

pub fn BindIoCompletionCallback(file: HANDLE, f: CB, _: DWORD) callconv(cc) BOOL {
    const o = allocObj(.{ .kind = .io, .legacy = true, .func = f orelse return kern.failWith(E.INVALID_PARAMETER), .ctx = null }) orelse return 0;
    lock.take();
    defer lock.give();
    if (!bind(o, file)) {
        a.destroy(o);
        return 0;
    }
    return 1;
}

pub fn CreateThreadpoolIo(file: HANDLE, f: CB, ctx: PV, env: ?*const anyopaque) callconv(cc) PV {
    const o = allocObj(.{ .kind = .io, .func = f orelse return null, .ctx = ctx }) orelse return null;
    lock.take();
    const ok = bind(o, file);
    lock.give();
    if (!ok) {
        a.destroy(o);
        return null;
    }
    join(o, envOf(env));
    return o;
}

// Before each asynchronous read or write
pub fn StartThreadpoolIo(o: PV) callconv(cc) void {
    lock.take();
    defer lock.give();
    objOf(o).io_expected += 1;
}

// The operation failed at once: no completion comes
pub fn CancelThreadpoolIo(o: PV) callconv(cc) void {
    lock.take();
    defer lock.give();
    const x = objOf(o);
    if (x.io_expected > 0) x.io_expected -= 1;
}

pub fn WaitForThreadpoolIoCallbacks(o: PV, cancel: BOOL) callconv(cc) void {
    waitCallbacks(objOf(o), cancel != 0);
}

pub fn CloseThreadpoolIo(o: PV) callconv(cc) void {
    close(objOf(o));
}
