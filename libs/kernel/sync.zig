// SYNCHRONIZATION: critical sections, SRW locks, condition variables and
// one-time initialization on futexes in the program's own records, which
// have Windows' sizes; events, mutexes and semaphores as handles.
// Waits sleep on one sequence word, advanced by each waitable's change.
// With a process or an event with a source (WS2's sockets) among the handles:
// on a queue of ZDOS's (files.queue_watch) of the word, the processes' ends
// and the sources' handles.
// An older ZDOS: the processes looked at every 20 ms.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const kern = @import("../kernel.zig");
const apc = @import("apc.zig");
const fschanges = @import("fschanges.zig");
const threads = @import("threads.zig");
const pool = @import("pool.zig");
const clock = @import("clock.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const SA = ?*const k.SECURITY_ATTRIBUTES;
const CW = ?[*:0]const u16;
const CA = ?[*:0]const u8;

const INFINITE: DWORD = 0xFFFFFFFF;
const all_bits: u32 = 0xFFFFFFFF;

fn futexWait(word: *const u32, expected: u32, ms: DWORD) bool {
    const t: i32 = if (ms == INFINITE) -1 else @intCast(@min(ms, 0x7FFFFFFF));
    return kern.api().threads.futex_wait(word, expected, t, all_bits) != .timed_out;
}

fn futexWake(word: *const u32, n: u32) void {
    _ = kern.api().threads.futex_wake(word, n, all_bits);
}

fn me() u32 {
    return kern.api().tasks.id();
}

// The 32-bit word at the start of a pointer-sized field
fn word32(p: *usize) *u32 {
    return @ptrCast(p);
}

// CRITICAL SECTIONS: LockCount the lock word (0 free, 1 taken, 2
// with waiters), OwningThread its thread, RecursionCount how often

fn csWord(cs: *k.CRITICAL_SECTION) *u32 {
    return @ptrCast(&cs.LockCount);
}

pub fn InitializeCriticalSection(cs: *k.CRITICAL_SECTION) callconv(cc) void {
    cs.* = std.mem.zeroes(k.CRITICAL_SECTION);
}

pub fn InitializeCriticalSectionAndSpinCount(cs: *k.CRITICAL_SECTION, spin: DWORD) callconv(cc) BOOL {
    InitializeCriticalSection(cs);
    cs.SpinCount = spin;
    return 1;
}

pub fn InitializeCriticalSectionEx(cs: *k.CRITICAL_SECTION, spin: DWORD, _: DWORD) callconv(cc) BOOL {
    return InitializeCriticalSectionAndSpinCount(cs, spin);
}

pub fn DeleteCriticalSection(_: *k.CRITICAL_SECTION) callconv(cc) void {}

pub fn EnterCriticalSection(cs: *k.CRITICAL_SECTION) callconv(cc) void {
    const id = me();
    if (@atomicLoad(usize, &cs.OwningThread, .monotonic) == id) {
        cs.RecursionCount += 1;
        return;
    }
    const w = csWord(cs);
    if (@cmpxchgStrong(u32, w, 0, 1, .acquire, .monotonic) != null) {
        while (@atomicRmw(u32, w, .Xchg, 2, .acquire) != 0) _ = futexWait(w, 2, INFINITE);
    }
    @atomicStore(usize, &cs.OwningThread, id, .monotonic);
    cs.RecursionCount = 1;
}

pub fn TryEnterCriticalSection(cs: *k.CRITICAL_SECTION) callconv(cc) BOOL {
    const id = me();
    if (@atomicLoad(usize, &cs.OwningThread, .monotonic) == id) {
        cs.RecursionCount += 1;
        return 1;
    }
    if (@cmpxchgStrong(u32, csWord(cs), 0, 1, .acquire, .monotonic) != null) return 0;
    @atomicStore(usize, &cs.OwningThread, id, .monotonic);
    cs.RecursionCount = 1;
    return 1;
}

pub fn LeaveCriticalSection(cs: *k.CRITICAL_SECTION) callconv(cc) void {
    cs.RecursionCount -= 1;
    if (cs.RecursionCount > 0) return;
    @atomicStore(usize, &cs.OwningThread, 0, .monotonic);
    const w = csWord(cs);
    if (@atomicRmw(u32, w, .Xchg, 0, .release) == 2) futexWake(w, 1);
}

// SRW LOCKS: a writer bit, a waiters bit, the readers' count

const writer: u32 = 0x80000000;
const waiters: u32 = 0x40000000;
const readers: u32 = 0x3FFFFFFF;

pub fn InitializeSRWLock(l: *k.SRWLOCK) callconv(cc) void {
    l.Ptr = 0;
}

fn sleepOn(w: *u32, s: u32) void {
    if (s & waiters == 0) {
        if (@cmpxchgWeak(u32, w, s, s | waiters, .monotonic, .monotonic) != null) return;
    }
    _ = futexWait(w, s | waiters, INFINITE);
}

pub fn AcquireSRWLockExclusive(l: *k.SRWLOCK) callconv(cc) void {
    const w = word32(&l.Ptr);
    while (true) {
        const s = @atomicLoad(u32, w, .monotonic);
        if (s & (writer | readers) == 0) {
            if (@cmpxchgWeak(u32, w, s, s | writer, .acquire, .monotonic) == null) return;
            continue;
        }
        sleepOn(w, s);
    }
}

pub fn AcquireSRWLockShared(l: *k.SRWLOCK) callconv(cc) void {
    const w = word32(&l.Ptr);
    while (true) {
        const s = @atomicLoad(u32, w, .monotonic);
        if (s & writer == 0) {
            if (@cmpxchgWeak(u32, w, s, s + 1, .acquire, .monotonic) == null) return;
            continue;
        }
        sleepOn(w, s);
    }
}

fn wakeAll(w: *u32) void {
    _ = @atomicRmw(u32, w, .And, ~waiters, .release);
    futexWake(w, 0x7FFFFFFF);
}

pub fn ReleaseSRWLockExclusive(l: *k.SRWLOCK) callconv(cc) void {
    const w = word32(&l.Ptr);
    const old = @atomicRmw(u32, w, .And, ~writer, .release);
    if (old & waiters != 0) wakeAll(w);
}

pub fn ReleaseSRWLockShared(l: *k.SRWLOCK) callconv(cc) void {
    const w = word32(&l.Ptr);
    const old = @atomicRmw(u32, w, .Sub, 1, .release);
    if (old & readers == 1 and old & waiters != 0) wakeAll(w);
}

pub fn TryAcquireSRWLockExclusive(l: *k.SRWLOCK) callconv(cc) u8 {
    const w = word32(&l.Ptr);
    const s = @atomicLoad(u32, w, .monotonic);
    if (s & (writer | readers) != 0) return 0;
    return @intFromBool(@cmpxchgStrong(u32, w, s, s | writer, .acquire, .monotonic) == null);
}

pub fn TryAcquireSRWLockShared(l: *k.SRWLOCK) callconv(cc) u8 {
    const w = word32(&l.Ptr);
    const s = @atomicLoad(u32, w, .monotonic);
    if (s & writer != 0) return 0;
    return @intFromBool(@cmpxchgStrong(u32, w, s, s + 1, .acquire, .monotonic) == null);
}

// CONDITION VARIABLES: a sequence that waking advances

pub fn InitializeConditionVariable(cv: *k.CONDITION_VARIABLE) callconv(cc) void {
    cv.Ptr = 0;
}

pub fn SleepConditionVariableCS(cv: *k.CONDITION_VARIABLE, cs: *k.CRITICAL_SECTION, ms: DWORD) callconv(cc) BOOL {
    const w = word32(&cv.Ptr);
    const s = @atomicLoad(u32, w, .acquire);
    const depth = cs.RecursionCount;
    cs.RecursionCount = 1;
    LeaveCriticalSection(cs);
    const woke = futexWait(w, s, ms);
    EnterCriticalSection(cs);
    cs.RecursionCount = depth;
    return if (woke) 1 else kern.failWith(E.TIMEOUT);
}

const CONDITION_VARIABLE_LOCKMODE_SHARED: u32 = 1;

pub fn SleepConditionVariableSRW(cv: *k.CONDITION_VARIABLE, l: *k.SRWLOCK, ms: DWORD, flags: u32) callconv(cc) BOOL {
    const w = word32(&cv.Ptr);
    const s = @atomicLoad(u32, w, .acquire);
    const shared = flags & CONDITION_VARIABLE_LOCKMODE_SHARED != 0;
    if (shared) ReleaseSRWLockShared(l) else ReleaseSRWLockExclusive(l);
    const woke = futexWait(w, s, ms);
    if (shared) AcquireSRWLockShared(l) else AcquireSRWLockExclusive(l);
    return if (woke) 1 else kern.failWith(E.TIMEOUT);
}

pub fn WakeConditionVariable(cv: *k.CONDITION_VARIABLE) callconv(cc) void {
    const w = word32(&cv.Ptr);
    _ = @atomicRmw(u32, w, .Add, 1, .release);
    futexWake(w, 1);
}

pub fn WakeAllConditionVariable(cv: *k.CONDITION_VARIABLE) callconv(cc) void {
    const w = word32(&cv.Ptr);
    _ = @atomicRmw(u32, w, .Add, 1, .release);
    futexWake(w, 0x7FFFFFFF);
}

// ONE-TIME INITIALIZATION: 0 not yet, 1 under way, the context | 2 done

const INIT_ONCE_CHECK_ONLY: DWORD = 1;
const INIT_ONCE_INIT_FAILED: DWORD = 4;

pub fn InitOnceBeginInitialize(io: *k.INIT_ONCE, flags: DWORD, pending: *BOOL, ctx: ?*?*anyopaque) callconv(cc) BOOL {
    while (true) {
        const v = @atomicLoad(usize, &io.Ptr, .acquire);
        if (v & 3 == 2) {
            pending.* = 0;
            if (ctx) |c| c.* = @ptrFromInt(v & ~@as(usize, 3));
            return 1;
        }
        if (flags & INIT_ONCE_CHECK_ONLY != 0) {
            pending.* = 1;
            return kern.failWith(E.GEN_FAILURE);
        }
        if (v == 0) {
            if (@cmpxchgWeak(usize, &io.Ptr, 0, 1, .acquire, .monotonic) == null) {
                pending.* = 1;
                return 1;
            }
            continue;
        }
        _ = futexWait(word32(&io.Ptr), 1, INFINITE);
    }
}

pub fn InitOnceComplete(io: *k.INIT_ONCE, flags: DWORD, ctx: ?*anyopaque) callconv(cc) BOOL {
    const v: usize = if (flags & INIT_ONCE_INIT_FAILED != 0) 0 else (@intFromPtr(ctx) & ~@as(usize, 3)) | 2;
    @atomicStore(usize, &io.Ptr, v, .release);
    futexWake(word32(&io.Ptr), 0x7FFFFFFF);
    return 1;
}

pub fn InitOnceExecuteOnce(io: *k.INIT_ONCE, f: k.INIT_ONCE_FN, param: ?*anyopaque, ctx: ?*?*anyopaque) callconv(cc) BOOL {
    var pending: BOOL = 0;
    if (InitOnceBeginInitialize(io, 0, &pending, ctx) == 0) return 0;
    if (pending == 0) return 1;
    var c: ?*anyopaque = null;
    const ok = f(io, param, &c);
    _ = InitOnceComplete(io, if (ok != 0) 0 else INIT_ONCE_INIT_FAILED, c);
    if (ok != 0) if (ctx) |p| {
        p.* = c;
    };
    return ok;
}

// WAITABLE OBJECTS, under one lock; changes advance seq

var lock: kern.Lock = .{};
var seq = std.atomic.Value(u32).init(0);

// Something waitable changed: the waiters look again
pub fn changed() void {
    _ = seq.fetchAdd(1, .release);
    futexWake(&seq.raw, 0x7FFFFFFF);
}

const Event = struct { manual: bool, set: bool, source: ?*const k.EventSource = null };

// WS2's WSAEventSelect: what else sets the event (null: nothing)
pub fn zdos_event_source(h: HANDLE, src: ?*const k.EventSource) callconv(cc) BOOL {
    const e = kern.get(Event, h, .event) orelse return 0;
    lock.take();
    e.source = src;
    lock.give();
    changed();
    return 1;
}

fn sourceOf(h: HANDLE) ?*const k.EventSource {
    const o = kern.objectOf(h) orelse return null;
    if (o.kind != .event) return null;
    return @as(*Event, @ptrCast(@alignCast(o.data))).source;
}

// The events' sources asked first: those ready set their events
fn askSources(hs: []const HANDLE) void {
    for (hs) |h| {
        lock.take();
        const src = sourceOf(h);
        lock.give();
        if (src) |x| if (x.check(x.ctx) != 0) {
            _ = setEvent(h, true);
        };
    }
}
const Mutex = struct { owner: u32 = 0, count: u32 = 0 };
const Semaphore = struct { count: i32, max: i32 };

fn closeEvent(p: *anyopaque) void {
    a.destroy(@as(*Event, @ptrCast(@alignCast(p))));
}

fn closeMutex(p: *anyopaque) void {
    a.destroy(@as(*Mutex, @ptrCast(@alignCast(p))));
}

fn closeSemaphore(p: *anyopaque) void {
    a.destroy(@as(*Semaphore, @ptrCast(@alignCast(p))));
}

fn wideName(name: CW, buf: []u8) ?[]const u8 {
    const n = name orelse return null;
    const s = zdos.win32.fromWide(n, -1, buf);
    return if (s.len == 0) null else s;
}

fn narrowName(name: CA) ?[]const u8 {
    const s = std.mem.span(name orelse return null);
    return if (s.len == 0) null else s;
}

// A new named object, or (ERROR_ALREADY_EXISTS) a handle for the one there
fn named(kind: kern.Kind, name: ?[]const u8) ?HANDLE {
    const n = name orelse return null;
    const h = kern.findNamed(kind, n) orelse return null;
    kern.setError(E.ALREADY_EXISTS);
    return h;
}

fn finish(h: HANDLE, name: ?[]const u8) HANDLE {
    if (h == 0) return 0;
    if (name) |n| kern.nameObject(h, n);
    kern.setError(0);
    return h;
}

fn createEvent(manual: BOOL, initial: BOOL, name: ?[]const u8) HANDLE {
    if (named(.event, name)) |h| return h;
    const e = a.create(Event) catch return @intCast(kern.failWith(E.NOT_ENOUGH_MEMORY));
    e.* = .{ .manual = manual != 0, .set = initial != 0 };
    return finish(kern.newHandle(.event, e, closeEvent), name);
}

pub fn CreateEventW(_: SA, manual: BOOL, initial: BOOL, name: CW) callconv(cc) HANDLE {
    var buf: [256]u8 = undefined;
    return createEvent(manual, initial, wideName(name, &buf));
}

pub fn CreateEventA(_: SA, manual: BOOL, initial: BOOL, name: CA) callconv(cc) HANDLE {
    return createEvent(manual, initial, narrowName(name));
}

pub fn OpenEventW(_: DWORD, _: BOOL, name: CW) callconv(cc) HANDLE {
    var buf: [256]u8 = undefined;
    const n = wideName(name, &buf) orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return kern.findNamed(.event, n) orelse @intCast(kern.failWith(E.FILE_NOT_FOUND));
}

fn setEvent(h: HANDLE, set: bool) BOOL {
    const e = kern.get(Event, h, .event) orelse return 0;
    lock.take();
    e.set = set;
    lock.give();
    if (set) changed();
    return 1;
}

pub fn SetEvent(h: HANDLE) callconv(cc) BOOL {
    return setEvent(h, true);
}

pub fn ResetEvent(h: HANDLE) callconv(cc) BOOL {
    return setEvent(h, false);
}

// Set, the waiters let go, reset (a waiter coming late misses it)
pub fn PulseEvent(h: HANDLE) callconv(cc) BOOL {
    if (setEvent(h, true) == 0) return 0;
    kern.api().tasks.yield();
    return setEvent(h, false);
}

fn createMutex(owned: BOOL, name: ?[]const u8) HANDLE {
    if (named(.mutex, name)) |h| return h;
    const m = a.create(Mutex) catch return @intCast(kern.failWith(E.NOT_ENOUGH_MEMORY));
    m.* = if (owned != 0) .{ .owner = me(), .count = 1 } else .{};
    return finish(kern.newHandle(.mutex, m, closeMutex), name);
}

pub fn CreateMutexW(_: SA, owned: BOOL, name: CW) callconv(cc) HANDLE {
    var buf: [256]u8 = undefined;
    return createMutex(owned, wideName(name, &buf));
}

pub fn CreateMutexA(_: SA, owned: BOOL, name: CA) callconv(cc) HANDLE {
    return createMutex(owned, narrowName(name));
}

pub fn OpenMutexW(_: DWORD, _: BOOL, name: CW) callconv(cc) HANDLE {
    var buf: [256]u8 = undefined;
    const n = wideName(name, &buf) orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return kern.findNamed(.mutex, n) orelse @intCast(kern.failWith(E.FILE_NOT_FOUND));
}

pub fn ReleaseMutex(h: HANDLE) callconv(cc) BOOL {
    const m = kern.get(Mutex, h, .mutex) orelse return 0;
    lock.take();
    if (m.owner != me() or m.count == 0) {
        lock.give();
        return kern.failWith(E.NOT_OWNER);
    }
    m.count -= 1;
    if (m.count == 0) m.owner = 0;
    lock.give();
    changed();
    return 1;
}

fn createSemaphore(initial: i32, max: i32, name: ?[]const u8) HANDLE {
    if (max <= 0 or initial < 0 or initial > max) return @intCast(kern.failWith(E.INVALID_PARAMETER));
    if (named(.semaphore, name)) |h| return h;
    const s = a.create(Semaphore) catch return @intCast(kern.failWith(E.NOT_ENOUGH_MEMORY));
    s.* = .{ .count = initial, .max = max };
    return finish(kern.newHandle(.semaphore, s, closeSemaphore), name);
}

pub fn CreateSemaphoreW(_: SA, initial: i32, max: i32, name: CW) callconv(cc) HANDLE {
    var buf: [256]u8 = undefined;
    return createSemaphore(initial, max, wideName(name, &buf));
}

pub fn CreateSemaphoreA(_: SA, initial: i32, max: i32, name: CA) callconv(cc) HANDLE {
    return createSemaphore(initial, max, narrowName(name));
}

pub fn ReleaseSemaphore(h: HANDLE, n: i32, prev: ?*i32) callconv(cc) BOOL {
    const s = kern.get(Semaphore, h, .semaphore) orelse return 0;
    lock.take();
    if (n <= 0 or s.count > s.max - n) {
        lock.give();
        return kern.failWith(298); // ERROR_TOO_MANY_POSTS
    }
    if (prev) |p| p.* = s.count;
    s.count += n;
    lock.give();
    changed();
    return 1;
}

// WAITING

pub const WAIT_OBJECT_0: DWORD = 0;
pub const WAIT_TIMEOUT: DWORD = 258;
pub const WAIT_FAILED: DWORD = 0xFFFFFFFF;

const State = enum { signaled, waiting, bad };

// Whether h is signaled for thread id (lock held)
fn stateOf(h: HANDLE, id: u32, polled: *bool) State {
    if (h == kern.current_process or h == kern.current_thread) return .waiting;
    if (@import("files.zig").isStd(h)) return .signaled;
    const o = kern.objectOf(h) orelse return .bad;
    return switch (o.kind) {
        .event => if (@as(*Event, @ptrCast(@alignCast(o.data))).set) .signaled else .waiting,
        .mutex => blk: {
            const m: *Mutex = @ptrCast(@alignCast(o.data));
            break :blk if (m.count == 0 or m.owner == id) .signaled else .waiting;
        },
        .semaphore => if (@as(*Semaphore, @ptrCast(@alignCast(o.data))).count > 0) .signaled else .waiting,
        .timer => if (@as(*Timer, @ptrCast(@alignCast(o.data))).set) .signaled else .waiting,
        .thread => if (threads.isDone(o.data)) .signaled else .waiting,
        .process => blk: {
            // looked at again only without the kernel's task watches:
            if (no_queue_watch) polled.* = true;
            break :blk if (threads.processEnded(o.data)) .signaled else .waiting;
        },
        .change => blk: {
            if (!fschanges.available()) polled.* = true;
            break :blk if (@as(*@import("files.zig").Change, @ptrCast(@alignCast(o.data))).changed()) .signaled else .waiting;
        },
        .file => .signaled,
        else => .bad,
    };
}

// A satisfied wait takes what it waited for (lock held)
fn take(h: HANDLE, id: u32) void {
    const o = kern.objectOf(h) orelse return;
    switch (o.kind) {
        .event => {
            const e: *Event = @ptrCast(@alignCast(o.data));
            if (!e.manual) e.set = false;
        },
        .mutex => {
            const m: *Mutex = @ptrCast(@alignCast(o.data));
            m.owner = id;
            m.count += 1;
        },
        .semaphore => @as(*Semaphore, @ptrCast(@alignCast(o.data))).count -= 1,
        .timer => {
            const t: *Timer = @ptrCast(@alignCast(o.data));
            if (!t.manual) t.set = false;
        },
        else => {},
    }
}

// What else ends a wait (zdos_wait_with): a futex word moving
// from value, a task ending
const Extra = struct { word: *const u32, value: u32, task: u32 };

fn extraFired(x: Extra) bool {
    if (@atomicLoad(u32, x.word, .acquire) != x.value) return true;
    var code: u8 = 0;
    return x.task != 0 and kern.api().tasks.ended(x.task, &code);
}

fn waitFor(hs: []const HANDLE, all: bool, ms: DWORD, alertable: bool) DWORD {
    return waitWith(hs, all, ms, alertable, null);
}

fn waitWith(hs: []const HANDLE, all: bool, ms: DWORD, alertable: bool, extra: ?Extra) DWORD {
    if (hs.len > 64 or (hs.len == 0 and !alertable)) {
        kern.setError(E.INVALID_PARAMETER);
        return WAIT_FAILED;
    }
    const id = me();
    const start = kern.api().time.millis();
    while (true) {
        const s = seq.load(.acquire);
        var polled = false;
        // alertable: the thread's APCs first (and its folder watches):
        if (alertable and apc.run()) return apc.WAIT_IO_COMPLETION;
        if (apc.polling()) {
            apc.poll();
            if (alertable and apc.run()) return apc.WAIT_IO_COMPLETION;
            if (!fschanges.available()) polled = true;
        }
        askSources(hs);
        lock.take();
        var ready: usize = 0;
        var first: ?usize = null;
        for (hs, 0..) |h, i| switch (stateOf(h, id, &polled)) {
            .bad => {
                lock.give();
                kern.setError(E.INVALID_HANDLE);
                return WAIT_FAILED;
            },
            .signaled => {
                ready += 1;
                if (first == null) first = i;
                if (!all) break;
            },
            .waiting => {},
        };
        if (all and hs.len > 0 and ready == hs.len) {
            for (hs) |h| take(h, id);
            lock.give();
            return WAIT_OBJECT_0;
        }
        if (!all) if (first) |i| {
            take(hs[i], id);
            lock.give();
            return WAIT_OBJECT_0 + @as(DWORD, @intCast(i));
        };
        lock.give();
        if (extra) |x| if (extraFired(x)) return WAIT_OBJECT_0 + @as(DWORD, @intCast(hs.len));
        var left: DWORD = INFINITE;
        if (ms != INFINITE) {
            const gone = kern.api().time.millis() - start;
            if (gone >= ms) return WAIT_TIMEOUT;
            left = @intCast(ms - gone);
        }
        if (polled) left = @min(left, if (hs.len == 0) @as(DWORD, 250) else 20);
        sleep(hs, s, left, extra);
    }
}

// THE SLEEP: on seq alone, else (processes, events with sources) on
// a queue of seq, the processes' ends and the sources' handles

var no_queue_watch = false; // an older ZDOS: processes looked at

fn needsQueue(hs: []const HANDLE, extra: ?Extra) bool {
    if (no_queue_watch) return false;
    if (extra != null) return true;
    lock.take();
    defer lock.give();
    for (hs) |h| {
        const o = kern.objectOf(h) orelse continue;
        if (o.kind == .process) return true;
        if (o.kind == .event and @as(*Event, @ptrCast(@alignCast(o.data))).source != null) return true;
    }
    return false;
}

fn sleep(hs: []const HANDLE, s: u32, left: DWORD, extra: ?Extra) void {
    if (!needsQueue(hs, extra)) {
        // an older ZDOS with something else to watch: looked at:
        _ = futexWait(&seq.raw, s, if (extra != null) @min(left, 10) else left);
        return;
    }
    const files = kern.api().files;
    const q = files.queue_create(0);
    if (q < 0) {
        _ = futexWait(&seq.raw, s, @min(left, 20));
        return;
    }
    defer files.close(q);
    var ws: [67]abi.QueueWatch = undefined;
    ws[0] = .{ .kind = abi.QueueWatch.futex, .op = abi.QueueOp.add, .target = @intFromPtr(&seq.raw), .value = s };
    var n: u32 = 1;
    if (extra) |x| {
        ws[n] = .{ .kind = abi.QueueWatch.futex, .op = abi.QueueOp.add, .target = @intFromPtr(x.word), .value = x.value };
        n += 1;
        if (x.task != 0) {
            ws[n] = .{ .kind = abi.QueueWatch.task, .op = abi.QueueOp.add, .target = x.task };
            n += 1;
        }
    }
    var chs: [64]abi.QueueChange = undefined;
    var m: u32 = 0;
    lock.take();
    for (hs) |h| {
        const o = kern.objectOf(h) orelse continue;
        if (o.kind == .process) {
            const id = threads.processIdOf(o.data);
            const dup = for (ws[1..n]) |w| {
                if (w.kind == abi.QueueWatch.task and w.target == id) break true;
            } else false;
            if (!dup) {
                ws[n] = .{ .kind = abi.QueueWatch.task, .op = abi.QueueOp.add, .target = id };
                n += 1;
            }
        }
    }
    lock.give();
    // the sources' handles, each once:
    for (hs) |h| {
        lock.take();
        const src = sourceOf(h);
        lock.give();
        const x = src orelse continue;
        var buf: [16]i32 = undefined;
        var evs: [16]u32 = undefined;
        const got = x.handles(x.ctx, &buf, &evs, buf.len);
        for (buf[0..@min(got, buf.len)], evs[0..@min(got, buf.len)]) |zh, ev| {
            const at = for (chs[0..m], 0..) |c, i| {
                if (c.handle == zh) break i;
            } else null;
            // one watch a handle: the events of all its sources:
            if (at) |i| {
                chs[i].events |= ev;
                continue;
            }
            if (m == chs.len) break;
            chs[m] = .{ .handle = zh, .op = abi.QueueOp.add, .events = ev, .data = 0 };
            m += 1;
        }
    }
    if (!files.queue_watch(q, &ws, n)) {
        // an older ZDOS: the processes looked at from now on:
        no_queue_watch = true;
        _ = futexWait(&seq.raw, s, @min(left, 20));
        return;
    }
    var out: [8]abi.QueueEvent = undefined;
    const timeout: i32 = if (left == INFINITE) -1 else @intCast(@min(left, std.math.maxInt(i32)));
    if (files.queue_events(q, &chs, m, &out, out.len, timeout) < 0) {
        // a handle it couldn't watch: a short look again:
        _ = futexWait(&seq.raw, s, @min(left, 20));
    }
}

pub fn zdos_wait_with(n: DWORD, hs: ?[*]const HANDLE, all: BOOL, ms: DWORD, word: *const u32, value: u32, task: u32) callconv(cc) DWORD {
    const list: []const HANDLE = if (hs) |p| p[0..n] else &.{};
    return waitWith(list, all != 0, ms, false, .{ .word = word, .value = value, .task = task });
}

pub fn WaitForSingleObject(h: HANDLE, ms: DWORD) callconv(cc) DWORD {
    return waitFor(&.{h}, false, ms, false);
}

pub fn WaitForSingleObjectEx(h: HANDLE, ms: DWORD, alertable: BOOL) callconv(cc) DWORD {
    return waitFor(&.{h}, false, ms, alertable != 0);
}

pub fn WaitForMultipleObjects(n: DWORD, hs: [*]const HANDLE, all: BOOL, ms: DWORD) callconv(cc) DWORD {
    return waitFor(hs[0..n], all != 0, ms, false);
}

pub fn WaitForMultipleObjectsEx(n: DWORD, hs: [*]const HANDLE, all: BOOL, ms: DWORD, alertable: BOOL) callconv(cc) DWORD {
    return waitFor(hs[0..n], all != 0, ms, alertable != 0);
}

// SleepEx's alertable sleep: a wait for nothing
pub fn alertableSleep(ms: DWORD) DWORD {
    const r = waitFor(&.{}, false, ms, true);
    return if (r == apc.WAIT_IO_COMPLETION) r else 0;
}

// SINGLY LINKED LISTS (SLIST): under one lock

var slist_lock: kern.Lock = .{};

pub fn InitializeSListHead(head: *k.SLIST_HEADER) callconv(cc) void {
    head.Next = 0;
    head.Depth = 0;
}

pub fn InterlockedPushEntrySList(head: *k.SLIST_HEADER, e: *k.SLIST_ENTRY) callconv(cc) ?*k.SLIST_ENTRY {
    slist_lock.take();
    defer slist_lock.give();
    const old: ?*k.SLIST_ENTRY = @ptrFromInt(head.Next);
    e.Next = old;
    head.Next = @intFromPtr(e);
    head.Depth += 1;
    return old;
}

pub fn InterlockedPopEntrySList(head: *k.SLIST_HEADER) callconv(cc) ?*k.SLIST_ENTRY {
    slist_lock.take();
    defer slist_lock.give();
    if (head.Next == 0) return null;
    const e: *k.SLIST_ENTRY = @ptrFromInt(head.Next);
    head.Next = @intFromPtr(e.Next);
    head.Depth -= 1;
    return e;
}

pub fn InterlockedFlushSList(head: *k.SLIST_HEADER) callconv(cc) ?*k.SLIST_ENTRY {
    slist_lock.take();
    defer slist_lock.give();
    const e: ?*k.SLIST_ENTRY = @ptrFromInt(head.Next);
    head.Next = 0;
    head.Depth = 0;
    return e;
}

pub fn QueryDepthSList(head: *k.SLIST_HEADER) callconv(cc) u16 {
    return @truncate(head.Depth);
}

// The Ex forms: flags in place of BOOLs, access rights all granted
// (CREATE_EVENT_MANUAL_RESET 1, CREATE_EVENT_INITIAL_SET 2)
pub fn CreateEventExW(sa: SA, name: CW, flags: DWORD, _: DWORD) callconv(cc) HANDLE {
    return CreateEventW(sa, @intFromBool(flags & 1 != 0), @intFromBool(flags & 2 != 0), name);
}

pub fn CreateEventExA(sa: SA, name: CA, flags: DWORD, _: DWORD) callconv(cc) HANDLE {
    return CreateEventA(sa, @intFromBool(flags & 1 != 0), @intFromBool(flags & 2 != 0), name);
}

pub fn CreateSemaphoreExW(sa: SA, initial: i32, max: i32, name: CW, _: DWORD, _: DWORD) callconv(cc) HANDLE {
    return CreateSemaphoreW(sa, initial, max, name);
}

pub fn CreateSemaphoreExA(sa: SA, initial: i32, max: i32, name: CA, _: DWORD, _: DWORD) callconv(cc) HANDLE {
    return CreateSemaphoreA(sa, initial, max, name);
}

// One object signalled (an event set, a mutex let go, a semaphore
// released once), then another waited for
pub fn SignalObjectAndWait(signal: HANDLE, wait: HANDLE, ms: DWORD, alertable: BOOL) callconv(cc) DWORD {
    const o = kern.objectOf(signal) orelse {
        kern.setError(E.INVALID_HANDLE);
        return 0xFFFFFFFF; // WAIT_FAILED
    };
    const ok = switch (o.kind) {
        .event => SetEvent(signal),
        .mutex => ReleaseMutex(signal),
        .semaphore => ReleaseSemaphore(signal, 1, null),
        else => kern.failWith(E.INVALID_HANDLE),
    };
    if (ok == 0) return 0xFFFFFFFF;
    return WaitForSingleObjectEx(wait, ms, alertable);
}

// OPEN BY NAME, MUTEXES' EX FORMS

pub fn OpenEventA(_: DWORD, _: BOOL, name: CA) callconv(cc) HANDLE {
    const n = narrowName(name) orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return kern.findNamed(.event, n) orelse @intCast(kern.failWith(E.FILE_NOT_FOUND));
}

pub fn OpenMutexA(_: DWORD, _: BOOL, name: CA) callconv(cc) HANDLE {
    const n = narrowName(name) orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return kern.findNamed(.mutex, n) orelse @intCast(kern.failWith(E.FILE_NOT_FOUND));
}

pub fn OpenSemaphoreW(_: DWORD, _: BOOL, name: CW) callconv(cc) HANDLE {
    var buf: [256]u8 = undefined;
    const n = wideName(name, &buf) orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return kern.findNamed(.semaphore, n) orelse @intCast(kern.failWith(E.FILE_NOT_FOUND));
}

pub fn OpenSemaphoreA(_: DWORD, _: BOOL, name: CA) callconv(cc) HANDLE {
    const n = narrowName(name) orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return kern.findNamed(.semaphore, n) orelse @intCast(kern.failWith(E.FILE_NOT_FOUND));
}

// CREATE_MUTEX_INITIAL_OWNER 1; access rights: every one
pub fn CreateMutexExW(sa: SA, name: CW, flags: DWORD, _: DWORD) callconv(cc) HANDLE {
    return CreateMutexW(sa, @intFromBool(flags & 1 != 0), name);
}

pub fn CreateMutexExA(sa: SA, name: CA, flags: DWORD, _: DWORD) callconv(cc) HANDLE {
    return CreateMutexA(sa, @intFromBool(flags & 1 != 0), name);
}

// WAITABLE TIMERS: signalled when due (a manual-reset one until set
// again, else a wait takes it), again every period ms; the
// completion routine an APC to the thread that set the timer, run in
// its alertable waits. The thread pool's timer thread fires them.

const Timer = struct {
    manual: bool,
    set: bool = false,
    pool: ?*anyopaque = null, // the pool's timer
    routine: ?apc.TIMERAPC = null,
    arg: ?*anyopaque = null,
    tid: u32 = 0,
};

// The pool's callback (its TP_TIMER form): signalled, the routine
// queued with the time
fn fireTimer(_: ?*anyopaque, ctx: ?*anyopaque, _: ?*anyopaque) callconv(cc) void {
    const t: *Timer = @ptrCast(@alignCast(ctx.?));
    lock.take();
    t.set = true;
    const routine = t.routine;
    const arg = t.arg;
    const tid = t.tid;
    lock.give();
    changed();
    const f = routine orelse return;
    var now: k.FILETIME = undefined;
    clock.GetSystemTimeAsFileTime(&now);
    _ = apc.queueTimer(tid, f, arg, now.dwLowDateTime, now.dwHighDateTime);
}

// Closed: stopped, its running callback awaited
fn closeTimer(p: *anyopaque) void {
    const t: *Timer = @ptrCast(@alignCast(p));
    if (t.pool) |x| {
        pool.SetThreadpoolTimer(x, null, 0, 0);
        pool.WaitForThreadpoolTimerCallbacks(x, 1);
        pool.CloseThreadpoolTimer(x);
    }
    a.destroy(t);
}

fn createTimer(manual: bool, name: ?[]const u8) HANDLE {
    if (named(.timer, name)) |h| return h;
    const t = a.create(Timer) catch return @intCast(kern.failWith(E.NOT_ENOUGH_MEMORY));
    t.* = .{ .manual = manual };
    t.pool = pool.CreateThreadpoolTimer(@ptrCast(&fireTimer), t, null) orelse {
        a.destroy(t);
        return @intCast(kern.failWith(E.NOT_ENOUGH_MEMORY));
    };
    return finish(kern.newHandle(.timer, t, closeTimer), name);
}

pub fn CreateWaitableTimerW(_: SA, manual: BOOL, name: CW) callconv(cc) HANDLE {
    var buf: [256]u8 = undefined;
    return createTimer(manual != 0, wideName(name, &buf));
}

pub fn CreateWaitableTimerA(_: SA, manual: BOOL, name: CA) callconv(cc) HANDLE {
    return createTimer(manual != 0, narrowName(name));
}

// CREATE_WAITABLE_TIMER_MANUAL_RESET 1 (HIGH_RESOLUTION 2: they all are)
pub fn CreateWaitableTimerExW(_: SA, name: CW, flags: DWORD, _: DWORD) callconv(cc) HANDLE {
    var buf: [256]u8 = undefined;
    return createTimer(flags & 1 != 0, wideName(name, &buf));
}

pub fn CreateWaitableTimerExA(_: SA, name: CA, flags: DWORD, _: DWORD) callconv(cc) HANDLE {
    return createTimer(flags & 1 != 0, narrowName(name));
}

pub fn OpenWaitableTimerW(_: DWORD, _: BOOL, name: CW) callconv(cc) HANDLE {
    var buf: [256]u8 = undefined;
    const n = wideName(name, &buf) orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return kern.findNamed(.timer, n) orelse @intCast(kern.failWith(E.FILE_NOT_FOUND));
}

pub fn OpenWaitableTimerA(_: DWORD, _: BOOL, name: CA) callconv(cc) HANDLE {
    const n = narrowName(name) orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return kern.findNamed(.timer, n) orelse @intCast(kern.failWith(E.FILE_NOT_FOUND));
}

// due: negative, from now in 100 ns; else an absolute FILETIME.
// Setting it resets it; resume (waking the machine) isn't there:
// ERROR_NOT_SUPPORTED, but set all the same, as Windows
pub fn SetWaitableTimer(h: HANDLE, due: ?*const i64, period: i32, routine: ?apc.TIMERAPC, arg: ?*anyopaque, wake: BOOL) callconv(cc) BOOL {
    const t = kern.get(Timer, h, .timer) orelse return 0;
    const d = due orelse return kern.failWith(E.INVALID_PARAMETER);
    if (period < 0) return kern.failWith(E.INVALID_PARAMETER);
    pool.SetThreadpoolTimer(t.pool, null, 0, 0);
    pool.WaitForThreadpoolTimerCallbacks(t.pool, 1);
    lock.take();
    t.set = false;
    t.routine = routine;
    t.arg = arg;
    t.tid = me();
    lock.give();
    const v: u64 = @bitCast(d.*);
    const ft: k.FILETIME = .{ .dwLowDateTime = @truncate(v), .dwHighDateTime = @truncate(v >> 32) };
    pool.SetThreadpoolTimer(t.pool, &ft, @intCast(period), 0);
    kern.setError(if (wake != 0) 50 else 0); // ERROR_NOT_SUPPORTED
    return 1;
}

pub fn SetWaitableTimerEx(h: HANDLE, due: ?*const i64, period: i32, routine: ?apc.TIMERAPC, arg: ?*anyopaque, _: ?*anyopaque, _: DWORD) callconv(cc) BOOL {
    return SetWaitableTimer(h, due, period, routine, arg, 0);
}

// Stopped; signalled or not, it stays so
pub fn CancelWaitableTimer(h: HANDLE) callconv(cc) BOOL {
    const t = kern.get(Timer, h, .timer) orelse return 0;
    pool.SetThreadpoolTimer(t.pool, null, 0, 0);
    pool.WaitForThreadpoolTimerCallbacks(t.pool, 1);
    return 1;
}
