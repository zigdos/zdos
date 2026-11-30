// I/O COMPLETION PORTS: a queue of packets threads wait on.
// A file associated with a port gets a packet for each overlapped
// read or write, posted at once: ZDOS's are done when they return
// (none with FILE_SKIP_COMPLETION_PORT_ON_SUCCESS).
// The concurrency limit is taken and ignored.
const std = @import("std");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const files = @import("files.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;

const INFINITE: DWORD = 0xFFFFFFFF;
const ERROR_ABANDONED_WAIT_0 = 735;

const Packet = struct { bytes: DWORD, key: usize, ov: ?*k.OVERLAPPED, next: ?*Packet = null };

pub const Port = struct {
    lock: kern.Lock = .{},
    head: ?*Packet = null,
    tail: ?*Packet = null,
    // grows with each packet and at the close: waiters sleep on it
    seq: std.atomic.Value(u32) = .init(0),
    waiters: u32 = 0,
    closed: bool = false,
};

// Closed: freed by the last waiter, if any wait
fn closePort(p: *anyopaque) void {
    const port: *Port = @ptrCast(@alignCast(p));
    port.lock.take();
    port.closed = true;
    while (port.head) |pk| {
        port.head = pk.next;
        a.destroy(pk);
    }
    _ = port.seq.fetchAdd(1, .release);
    const free_now = port.waiters == 0;
    port.lock.give();
    _ = kern.api().threads.futex_wake(&port.seq.raw, std.math.maxInt(u32), 0xFFFFFFFF);
    if (free_now) a.destroy(port);
}

fn portOf(h: HANDLE) ?*Port {
    return kern.get(Port, h, .port);
}

fn newPort() HANDLE {
    const p = a.create(Port) catch {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return 0;
    };
    p.* = .{};
    return kern.newHandle(.port, p, closePort);
}

// A port (file INVALID_HANDLE_VALUE), or the file associated with
// one (existing, else a new one) under key
pub fn CreateIoCompletionPort(file: HANDLE, existing: HANDLE, key: usize, _: DWORD) callconv(cc) HANDLE {
    if (file == kern.invalid) {
        if (existing != 0) return @intCast(kern.failWith(E.INVALID_PARAMETER));
        return newPort();
    }
    const f = files.fileOf(file) orelse return 0;
    const port = if (existing != 0) existing else newPort();
    if (port == 0) return 0;
    _ = portOf(port) orelse return 0;
    f.port = port;
    f.port_key = key;
    return port;
}

pub fn post(h: HANDLE, bytes: DWORD, key: usize, ov: ?*k.OVERLAPPED) bool {
    const port = portOf(h) orelse return false;
    const pk = a.create(Packet) catch return false;
    pk.* = .{ .bytes = bytes, .key = key, .ov = ov };
    port.lock.take();
    if (port.tail) |t| t.next = pk else port.head = pk;
    port.tail = pk;
    _ = port.seq.fetchAdd(1, .release);
    port.lock.give();
    _ = kern.api().threads.futex_wake(&port.seq.raw, 1, 0xFFFFFFFF);
    return true;
}

pub fn PostQueuedCompletionStatus(h: HANDLE, bytes: DWORD, key: usize, ov: ?*k.OVERLAPPED) callconv(cc) BOOL {
    if (portOf(h) == null) return 0;
    return if (post(h, bytes, key, ov)) 1 else kern.failWith(E.NOT_ENOUGH_MEMORY);
}

// From an overlapped ReadFile / WriteFile that completed (files.zig)
pub fn completed(f: *files.File, bytes: DWORD, ov: *k.OVERLAPPED) void {
    if (f.port == 0 or f.skip_port_on_success) return;
    _ = post(f.port, bytes, f.port_key, ov);
}

// Up to n packets (at least one, or none at the time limit)
fn take(port: *Port, out: []Packet, ms: DWORD) union(enum) { got: usize, timeout, closed } {
    const start = kern.api().time.millis();
    port.lock.take();
    port.waiters += 1;
    defer {
        port.waiters -= 1;
        const free_now = port.closed and port.waiters == 0;
        port.lock.give();
        if (free_now) a.destroy(port);
    }
    while (true) {
        if (port.closed) return .closed;
        if (port.head != null) {
            var n: usize = 0;
            while (n < out.len) : (n += 1) {
                const pk = port.head orelse break;
                port.head = pk.next;
                if (port.head == null) port.tail = null;
                out[n] = pk.*;
                a.destroy(pk);
            }
            return .{ .got = n };
        }
        var left: i32 = -1;
        if (ms != INFINITE) {
            const gone = kern.api().time.millis() - start;
            if (gone >= ms) return .timeout;
            left = @intCast(@min(ms - gone, 0x7FFFFFFF));
        }
        const seen = port.seq.load(.acquire);
        port.lock.give();
        _ = kern.api().threads.futex_wait(&port.seq.raw, seen, left, 0xFFFFFFFF);
        port.lock.take();
    }
}

pub fn GetQueuedCompletionStatus(h: HANDLE, bytes: ?*DWORD, key: ?*usize, ov: ?*?*k.OVERLAPPED, ms: DWORD) callconv(cc) BOOL {
    const port = portOf(h) orelse return 0;
    var pk: [1]Packet = undefined;
    if (ov) |o| o.* = null;
    switch (take(port, &pk, ms)) {
        .got => {
            if (bytes) |b| b.* = pk[0].bytes;
            if (key) |kp| kp.* = pk[0].key;
            if (ov) |o| o.* = pk[0].ov;
            return 1;
        },
        .timeout => return kern.failWith(E.WAIT_TIMEOUT),
        .closed => return kern.failWith(ERROR_ABANDONED_WAIT_0),
    }
}

const Entry = k.OVERLAPPED_ENTRY;

// Alertable waits don't run APCs here: the packets only
pub fn GetQueuedCompletionStatusEx(h: HANDLE, entries: ?[*]Entry, n: u32, removed: ?*u32, ms: DWORD, _: BOOL) callconv(cc) BOOL {
    const port = portOf(h) orelse return 0;
    const e = entries orelse return kern.failWith(E.INVALID_PARAMETER);
    if (n == 0) return kern.failWith(E.INVALID_PARAMETER);
    var buf: [64]Packet = undefined;
    if (removed) |r| r.* = 0;
    switch (take(port, buf[0..@min(n, buf.len)], ms)) {
        .got => |got| {
            for (buf[0..got], 0..) |pk, i| e[i] = .{ .lpCompletionKey = pk.key, .lpOverlapped = pk.ov, .Internal = 0, .dwNumberOfBytesTransferred = pk.bytes };
            if (removed) |r| r.* = @intCast(got);
            return 1;
        },
        .timeout => return kern.failWith(E.WAIT_TIMEOUT),
        .closed => return kern.failWith(ERROR_ABANDONED_WAIT_0),
    }
}

// FILE_SKIP_COMPLETION_PORT_ON_SUCCESS (1); FILE_SKIP_SET_EVENT_ON_HANDLE
// (2) changes nothing here
pub fn SetFileCompletionNotificationModes(h: HANDLE, flags: u8) callconv(cc) BOOL {
    const f = files.fileOf(h) orelse return 0;
    f.skip_port_on_success = flags & 1 != 0;
    return 1;
}
