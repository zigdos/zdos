// EVENT SOCKETS, as Windows': WSAEventSelect (an event set when a
// socket has news: KERNEL's waits ask, then sleep on the socket too)
// and WSAAsyncSelect (a window message, from a thread of WS2's).
// Each news comes once, again after the call that takes it: recv
// FD_READ, accept FD_ACCEPT, a send that would block FD_WRITE;
// FD_CONNECT and FD_CLOSE only once.
// Selecting makes the socket non-blocking.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const ws2 = @import("../ws2.zig");
const w = zdos.win32;
const s = zdos.ws2_api;
const k = zdos.kernel_api;

const cc = w.cc;
const HANDLE = w.HANDLE;
const HWND = w.HWND;
const SOCKET = usize;
const B = abi.QueueBits;

pub const FD_READ: u32 = 0x01;
pub const FD_WRITE: u32 = 0x02;
pub const FD_OOB: u32 = 0x04;
pub const FD_ACCEPT: u32 = 0x08;
pub const FD_CONNECT: u32 = 0x10;
pub const FD_CLOSE: u32 = 0x20;
const fd_all: u32 = 0x3F;

const max_sels = 64;
const max_kinds = 128;

// A socket's select: an event's or a window's
const Sel = struct {
    used: bool = false,
    sock: SOCKET = 0,
    event: HANDLE = 0,
    hwnd: HWND = 0,
    msg: u32 = 0,
    mask: u32 = 0, // the FD_ news wanted
    armed: u32 = 0, // those that may come now
    pending: u32 = 0, // come, not yet taken
    errors: [10]i32 = @splat(0), // by FD_ bit
};

// An event's source (KERNEL's waits ask it)
const Src = struct { used: bool = false, event: HANDLE = 0, source: k.EventSource = undefined };

// What a socket's news depend on: listening (FD_ACCEPT, not
// FD_READ), connecting (FD_CONNECT next)
const Kind = struct { handle: i32 = -1, listening: bool = false, connecting: bool = false };

var sels: [max_sels]Sel = @splat(.{});
var srcs: [max_sels]Src = @splat(.{});
var kinds: [max_kinds]Kind = @splat(.{});
// sels used; none: the hooks do nothing
var in_use = std.atomic.Value(u32).init(0);

// THE LOCK: a futex word (0 free, 1 held)
var word = std.atomic.Value(u32).init(0);

fn lock() void {
    while (word.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
        _ = zdos.table().threads.futex_wait(&word.raw, 1, -1, 0xFFFFFFFF);
    }
}

fn unlock() void {
    word.store(0, .release);
    _ = zdos.table().threads.futex_wake(&word.raw, 1, 0xFFFFFFFF);
}

fn kindOf(h: i32, make: bool) ?*Kind {
    var free: ?*Kind = null;
    for (&kinds) |*x| {
        if (x.handle == h) return x;
        if (x.handle == -1 and free == null) free = x;
    }
    if (!make) return null;
    const x = free orelse return null;
    x.* = .{ .handle = h };
    return x;
}

fn selOf(sk: SOCKET) ?*Sel {
    for (&sels) |*x| {
        if (x.used and x.sock == sk) return x;
    }
    return null;
}

fn bitIndex(bit: u32) usize {
    return @ctz(bit);
}

// THE NEWS: the socket looked at now, those armed and wanted
// pending (lock held)
fn look(x: *Sel) void {
    const h = ws2.handleOf(x.sock);
    var fd = [1]abi.PollFd{.{ .handle = h, .events = abi.Poll.in | abi.Poll.out }};
    if (zdos.table().files.poll(&fd, 1, 0) < 0) return;
    const r = fd[0].revents;
    const kd = kindOf(h, false);
    var news: u32 = 0;
    var connect_error: i32 = 0;
    var close_error: i32 = 0;
    if (kd != null and kd.?.connecting) {
        if (r & (abi.Poll.out | abi.Poll.err | abi.Poll.hup) != 0) {
            news |= FD_CONNECT;
            var e: u32 = 0;
            _ = ws2.net().get_option(h, abi.SocketOption.pending_error, &e);
            connect_error = if (e != 0) @intCast(ws2.wsaOf(@enumFromInt(e))) else if (r & (abi.Poll.err | abi.Poll.hup) != 0) @intCast(ws2.WSAECONNREFUSED) else 0;
            kd.?.connecting = false;
            // a failed connect: no FD_CLOSE after it:
            if (connect_error != 0) x.armed &= ~FD_CLOSE else if (r & abi.Poll.out != 0) news |= FD_WRITE;
        }
    } else {
        const listener = kd != null and kd.?.listening;
        if (r & abi.Poll.in != 0) news |= if (listener) FD_ACCEPT else FD_READ;
        if (r & abi.Poll.out != 0) news |= FD_WRITE;
        if (!listener and r & (abi.Poll.hup | abi.Poll.err) != 0) {
            news |= FD_CLOSE;
            if (r & abi.Poll.err != 0) close_error = @intCast(ws2.WSAECONNRESET);
        }
    }
    const got = news & x.mask & x.armed;
    if (got == 0) return;
    x.armed &= ~got;
    x.pending |= got;
    if (got & FD_CONNECT != 0) x.errors[bitIndex(FD_CONNECT)] = connect_error;
    if (got & FD_CLOSE != 0) x.errors[bitIndex(FD_CLOSE)] = close_error;
}

// What could bring news (QueueBits) to sleep on; 0: nothing can
// until a call re-arms it (lock held, after look)
fn sleepBits(x: *const Sel) u32 {
    const want = x.mask & x.armed;
    if (want == 0) return 0;
    const h = ws2.handleOf(x.sock);
    var fd = [1]abi.PollFd{.{ .handle = h, .events = abi.Poll.in | abi.Poll.out }};
    if (zdos.table().files.poll(&fd, 1, 0) < 0) return 0;
    // hung up or failed, and that told: it would wake at once, for nothing:
    if (fd[0].revents & (abi.Poll.hup | abi.Poll.err) != 0) return 0;
    var ev: u32 = 0;
    if (want & (FD_READ | FD_ACCEPT | FD_CLOSE) != 0) ev |= B.in;
    if (want & (FD_WRITE | FD_CONNECT) != 0) ev |= B.out;
    return ev;
}

// EVENTS' SOURCES (k.EventSource): KERNEL's waits call them

fn srcCheck(ctx: *anyopaque) callconv(cc) w.BOOL {
    const src: *Src = @ptrCast(@alignCast(ctx));
    lock();
    defer unlock();
    var any = false;
    for (&sels) |*x| {
        if (!x.used or x.event != src.event) continue;
        look(x);
        if (x.pending != 0) any = true;
    }
    return @intFromBool(any);
}

fn srcHandles(ctx: *anyopaque, out: [*]i32, events: [*]u32, max: u32) callconv(cc) u32 {
    const src: *Src = @ptrCast(@alignCast(ctx));
    lock();
    defer unlock();
    var n: u32 = 0;
    for (&sels) |*x| {
        if (n == max) break;
        if (!x.used or x.event != src.event) continue;
        const ev = sleepBits(x);
        if (ev == 0) continue;
        out[n] = ws2.handleOf(x.sock);
        events[n] = ev;
        n += 1;
    }
    return n;
}

// The event's source, made and given to KERNEL once (lock held)
fn srcFor(ev: HANDLE) ?*Src {
    var free: ?*Src = null;
    for (&srcs) |*x| {
        if (x.used and x.event == ev) return x;
        if (!x.used and free == null) free = x;
    }
    const x = free orelse return null;
    x.* = .{ .used = true, .event = ev, .source = .{ .ctx = x, .handles = srcHandles, .check = srcCheck } };
    return x;
}

// No select uses ev now: its source gone (lock held)
fn dropSrc(ev: HANDLE) void {
    if (ev == 0) return;
    for (sels[0..]) |x| {
        if (x.used and x.event == ev) return;
    }
    for (&srcs) |*x| {
        if (x.used and x.event == ev) {
            x.used = false;
            _ = ws2.K().zdos_event_source(ev, null);
        }
    }
}

fn drop(x: *Sel) void {
    const ev = x.event;
    x.used = false;
    _ = in_use.fetchSub(1, .release);
    dropSrc(ev);
}

fn newSel(sk: SOCKET) ?*Sel {
    if (selOf(sk)) |x| return x;
    for (&sels) |*x| {
        if (x.used) continue;
        x.* = .{ .used = true, .sock = sk };
        _ = in_use.fetchAdd(1, .release);
        return x;
    }
    return null;
}

fn nonblocking(sk: SOCKET) void {
    _ = ws2.net().set_option(ws2.handleOf(sk), abi.SocketOption.nonblocking, 1);
}

// WSAEventSelect: ev set at the news in mask (0 or no event: none)
pub fn WSAEventSelect(sk: SOCKET, ev: HANDLE, mask: i32) callconv(cc) i32 {
    if (ws2.handleOf(sk) < 0) return ws2.failedWith(ws2.WSAENOTSOCK);
    lock();
    if (ev == 0 or mask == 0) {
        if (selOf(sk)) |x| drop(x);
        unlock();
        return 0;
    }
    const x = newSel(sk) orelse {
        unlock();
        return ws2.failedWith(ws2.WSAENOBUFS);
    };
    const old = x.event;
    x.* = .{ .used = true, .sock = sk, .event = ev, .mask = @as(u32, @bitCast(mask)) & fd_all, .armed = fd_all };
    if (old != ev) dropSrc(old);
    const src = srcFor(ev);
    unlock();
    nonblocking(sk);
    if (src) |sr| _ = ws2.K().zdos_event_source(ev, &sr.source);
    return 0;
}

// The news since the last call, ev (if given) reset
pub fn WSAEnumNetworkEvents(sk: SOCKET, ev: HANDLE, out: ?*s.WSANETWORKEVENTS) callconv(cc) i32 {
    const o = out orelse return ws2.failedWith(ws2.WSAEFAULT);
    o.* = .{};
    lock();
    if (selOf(sk)) |x| {
        look(x);
        o.lNetworkEvents = @bitCast(x.pending);
        o.iErrorCode = x.errors;
        x.pending = 0;
        x.errors = @splat(0);
    }
    unlock();
    if (ev != 0) _ = ws2.K().ResetEvent(ev);
    return 0;
}

// THE CALLS THAT TAKE NEWS: the bits armed again, the waiters told

pub fn rearm(sk: SOCKET, bits: u32) void {
    if (in_use.load(.acquire) == 0) return;
    lock();
    const x = selOf(sk) orelse return unlock();
    const was = x.armed;
    x.armed |= bits & x.mask;
    const changed = x.armed != was;
    const ev = x.event;
    const window = x.hwnd != 0;
    const src = if (ev != 0) srcFor(ev) else null;
    unlock();
    if (!changed) return;
    // KERNEL's waiters on the event look again:
    if (src) |sr| _ = ws2.K().zdos_event_source(ev, &sr.source);
    if (window) pokeHelper();
}

pub fn listening(sk: SOCKET) void {
    lock();
    defer unlock();
    if (kindOf(ws2.handleOf(sk), true)) |kd| kd.listening = true;
}

pub fn connecting(sk: SOCKET) void {
    lock();
    defer unlock();
    if (kindOf(ws2.handleOf(sk), true)) |kd| kd.connecting = true;
}

// closesocket: its select and state gone
pub fn forget(sk: SOCKET) void {
    lock();
    defer unlock();
    if (kindOf(ws2.handleOf(sk), false)) |kd| kd.handle = -1;
    if (selOf(sk)) |x| drop(x);
}

// WINDOW MESSAGES (WSAAsyncSelect): a thread of WS2's sleeps on the
// sockets and on helper_word (bumped at each change), posts the news

var helper_word = std.atomic.Value(u32).init(0);
var helper_started = false;
var user: ?*const zdos.user_api.Api = null;

fn pokeHelper() void {
    _ = helper_word.fetchAdd(1, .release);
    _ = zdos.table().threads.futex_wake(&helper_word.raw, 1, 0xFFFFFFFF);
}

pub fn WSAAsyncSelect(sk: SOCKET, hwnd: HWND, msg: u32, mask: i32) callconv(cc) i32 {
    if (ws2.handleOf(sk) < 0) return ws2.failedWith(ws2.WSAENOTSOCK);
    if (user == null) user = zdos.library(zdos.user_api.Api, "USER") catch return ws2.failedWith(ws2.WSAEINVAL);
    lock();
    if (mask == 0 or hwnd == 0) {
        if (selOf(sk)) |x| drop(x);
        unlock();
        return 0;
    }
    const x = newSel(sk) orelse {
        unlock();
        return ws2.failedWith(ws2.WSAENOBUFS);
    };
    const old = x.event;
    x.* = .{ .used = true, .sock = sk, .hwnd = hwnd, .msg = msg, .mask = @as(u32, @bitCast(mask)) & fd_all, .armed = fd_all };
    dropSrc(old);
    const start = !helper_started;
    helper_started = true;
    unlock();
    nonblocking(sk);
    if (start) {
        const id = zdos.table().threads.create(&helper, null, 64 * 1024, -1);
        if (id < 0) return ws2.failedWith(ws2.WSAENOBUFS);
        _ = zdos.table().threads.detach(@intCast(id));
    }
    pokeHelper();
    return 0;
}

const Post = struct { hwnd: HWND, msg: u32, sock: SOCKET, bits: u32, errors: [10]i32 };

fn helper(_: ?*anyopaque) callconv(abi.cc) usize {
    const files = zdos.table().files;
    while (true) {
        const seen = helper_word.load(.acquire);
        // the news now, posted outside the lock:
        var posts: [max_sels]Post = undefined;
        var np: usize = 0;
        var chs: [max_sels]abi.QueueChange = undefined;
        var nc: u32 = 0;
        lock();
        for (&sels) |*x| {
            if (!x.used or x.hwnd == 0) continue;
            look(x);
            if (x.pending != 0) {
                posts[np] = .{ .hwnd = x.hwnd, .msg = x.msg, .sock = x.sock, .bits = x.pending, .errors = x.errors };
                np += 1;
                x.pending = 0;
                x.errors = @splat(0);
            }
            const ev = sleepBits(x);
            if (ev != 0) {
                chs[nc] = .{ .handle = ws2.handleOf(x.sock), .op = abi.QueueOp.add, .events = ev, .data = 0 };
                nc += 1;
            }
        }
        unlock();
        for (posts[0..np]) |p| {
            var bit: u32 = 1;
            while (bit <= FD_CLOSE) : (bit <<= 1) {
                if (p.bits & bit == 0) continue;
                // WSAMAKESELECTREPLY(event, error):
                const err: u32 = @bitCast(p.errors[bitIndex(bit)]);
                const lp: isize = @intCast((err & 0xFFFF) << 16 | bit);
                _ = user.?.PostMessageW(p.hwnd, p.msg, p.sock, lp);
            }
        }
        // the sleep: the sockets, and helper_word moving:
        const q = files.queue_create(0);
        if (q < 0) {
            _ = zdos.table().threads.futex_wait(&helper_word.raw, seen, 50, 0xFFFFFFFF);
            continue;
        }
        const ws = [1]abi.QueueWatch{.{ .kind = abi.QueueWatch.futex, .op = abi.QueueOp.add, .target = @intFromPtr(&helper_word.raw), .value = seen }};
        if (files.queue_watch(q, &ws, 1)) {
            var out: [8]abi.QueueEvent = undefined;
            _ = files.queue_events(q, &chs, nc, &out, out.len, -1);
        } else {
            // an older ZDOS: looked at every 50 ms:
            _ = zdos.table().threads.futex_wait(&helper_word.raw, seen, 50, 0xFFFFFFFF);
        }
        files.close(q);
    }
}

// EVENTS: KERNEL's

pub fn WSACreateEvent() callconv(cc) HANDLE {
    const h = ws2.K().CreateEventW(null, 1, 0, null);
    if (h == 0) ws2.setError(8); // WSA_NOT_ENOUGH_MEMORY
    return h;
}

pub fn WSACloseEvent(ev: HANDLE) callconv(cc) w.BOOL {
    return ws2.K().CloseHandle(ev);
}

pub fn WSASetEvent(ev: HANDLE) callconv(cc) w.BOOL {
    return ws2.K().SetEvent(ev);
}

pub fn WSAResetEvent(ev: HANDLE) callconv(cc) w.BOOL {
    return ws2.K().ResetEvent(ev);
}

const WSA_WAIT_FAILED: u32 = 0xFFFFFFFF;

pub fn WSAWaitForMultipleEvents(n: u32, evs: ?[*]const HANDLE, all: w.BOOL, ms: u32, alertable: w.BOOL) callconv(cc) u32 {
    const list = evs orelse {
        ws2.setError(87); // WSA_INVALID_PARAMETER
        return WSA_WAIT_FAILED;
    };
    if (n == 0 or n > 64) {
        ws2.setError(87);
        return WSA_WAIT_FAILED;
    }
    return ws2.K().WaitForMultipleObjectsEx(n, list, all, ms, alertable);
}
