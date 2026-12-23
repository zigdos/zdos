// LOCAL SOCKETS (AF_UNIX streams) between programs: a
// connection is two channels, one each way; a listener is
// found by its name in a table, not in files; connections
// wait in its queue until accepted. Kernel lock held.

const std = @import("std");
const platform = @import("../platform.zig");
const abi = @import("abi.zig");
const stdio = @import("stdio.zig");
const tasks = @import("tasks.zig");
const events = @import("events.zig");

pub const name_max = 108; // sockaddr_un's sun_path

pub const Error = error{ OutOfMemory, InvalidArgument, AddressInUse, ConnectionRefused, NotConnected, IsConnected, WouldBlock, Interrupted, BrokenPipe };

pub const Socket = struct {
    refs: u32 = 1,
    nonblock: bool = false, // reads, writes, and accept don't wait
    state: enum { new, listening, connected } = .new,
    name: [name_max]u8 = undefined, // bound
    name_len: u8 = 0,
    peer: [name_max]u8 = undefined, // connected: the other side's
    peer_len: u8 = 0,
    rx: ?*stdio.Channel = null, // connected: read here
    tx: ?*stdio.Channel = null, // and write here
    // listening:
    backlog: u16 = 0,
    queued: u16 = 0,
    first: ?*Socket = null, // connections not yet accepted
    last: ?*Socket = null,
    next: ?*Socket = null, // in a listener's queue, or the table
    waiters: tasks.WaitQueue = .{}, // accept waiting
};

var listeners: ?*Socket = null;

pub fn create() ?*Socket {
    const mem = platform.memory.alloc(@sizeOf(Socket)) orelse return null;
    const s: *Socket = @ptrCast(@alignCast(mem));
    s.* = .{};
    return s;
}

// Names compare as paths do: \ as /, letters' case ignored
fn sameName(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| {
        const p = if (x == '\\') '/' else std.ascii.toLower(x);
        const q = if (y == '\\') '/' else std.ascii.toLower(y);
        if (p != q) return false;
    }
    return true;
}

fn listenerOf(name: []const u8) ?*Socket {
    var l = listeners;
    while (l) |s| : (l = s.next) {
        if (sameName(s.name[0..s.name_len], name)) return s;
    }
    return null;
}

pub fn bind(s: *Socket, name: []const u8) Error!void {
    if (name.len == 0 or name.len > name_max) return error.InvalidArgument;
    if (s.state != .new or s.name_len != 0) return error.InvalidArgument;
    if (listenerOf(name) != null) return error.AddressInUse;
    @memcpy(s.name[0..name.len], name);
    s.name_len = @intCast(name.len);
}

pub fn listen(s: *Socket, backlog: u32) Error!void {
    if (s.state == .listening) {
        s.backlog = @intCast(@max(1, @min(backlog, 4096)));
        return;
    }
    if (s.state != .new or s.name_len == 0) return error.InvalidArgument;
    if (listenerOf(s.name[0..s.name_len]) != null) return error.AddressInUse;
    s.state = .listening;
    s.backlog = @intCast(@max(1, @min(backlog, 4096)));
    s.next = listeners;
    listeners = s;
}

// Two channels, a's tx being b's rx and the other way round
fn join(a: *Socket, b: *Socket) Error!void {
    const ab = stdio.Channel.create() orelse return error.OutOfMemory;
    const ba = stdio.Channel.create() orelse {
        platform.memory.free(@ptrCast(@alignCast(ab)));
        return error.OutOfMemory;
    };
    ab.writers = 1;
    ab.readers = 1;
    ab.owners = .{ a, b };
    ba.writers = 1;
    ba.readers = 1;
    ba.owners = .{ b, a };
    a.tx = ab;
    a.rx = ba;
    b.tx = ba;
    b.rx = ab;
    a.state = .connected;
    b.state = .connected;
}

pub fn connect(s: *Socket, name: []const u8) Error!void {
    if (s.state == .connected) return error.IsConnected;
    if (s.state != .new) return error.InvalidArgument;
    const l = listenerOf(name) orelse return error.ConnectionRefused;
    if (l.queued >= l.backlog) return error.ConnectionRefused;
    const server = create() orelse return error.OutOfMemory;
    join(s, server) catch |err| {
        platform.memory.free(@ptrCast(@alignCast(server)));
        return err;
    };
    @memcpy(server.name[0..l.name_len], l.name[0..l.name_len]);
    server.name_len = l.name_len;
    @memcpy(server.peer[0..s.name_len], s.name[0..s.name_len]);
    server.peer_len = s.name_len;
    @memcpy(s.peer[0..name.len], name);
    s.peer_len = @intCast(name.len);
    if (l.last) |t| t.next = server else l.first = server;
    l.last = server;
    l.queued += 1;
    tasks.wake(l);
    events.notify(l);
}

// The next connection; wait: until one comes (else WouldBlock)
pub fn accept(l: *Socket, wait: bool) Error!*Socket {
    if (l.state != .listening) return error.InvalidArgument;
    while (l.first == null) {
        if (!wait or !tasks.active()) return error.WouldBlock;
        if (!tasks.waitObject(l, null)) return error.Interrupted;
    }
    const s = l.first.?;
    l.first = s.next;
    if (l.first == null) l.last = null;
    s.next = null;
    l.queued -= 1;
    return s;
}

pub fn pair() Error![2]*Socket {
    const a = create() orelse return error.OutOfMemory;
    const b = create() orelse {
        platform.memory.free(@ptrCast(@alignCast(a)));
        return error.OutOfMemory;
    };
    join(a, b) catch |err| {
        platform.memory.free(@ptrCast(@alignCast(a)));
        platform.memory.free(@ptrCast(@alignCast(b)));
        return err;
    };
    return .{ a, b };
}

// peek: the data stays; once: as if non-blocking
pub fn read(s: *Socket, out: []u8, peek: bool, once: bool) Error!usize {
    const rx = s.rx orelse return if (s.state == .connected) 0 else error.NotConnected;
    if (out.len == 0) return 0;
    while (rx.unread == 0 and rx.writers > 0) {
        if (s.nonblock or once or !tasks.active()) return error.WouldBlock;
        if (!tasks.waitObject(rx, null)) return error.Interrupted;
    }
    if (peek) return copyUnread(rx, out);
    return rx.read(out) catch return error.Interrupted;
}

fn copyUnread(rx: *stdio.Channel, out: []u8) usize {
    var done: usize = 0;
    var c = rx.first;
    var pos = rx.pos;
    while (c) |chunk| : (c = chunk.next) {
        const n = @min(out.len - done, chunk.used - pos);
        @memcpy(out[done..][0..n], chunk.data[pos..][0..n]);
        done += n;
        pos = 0;
        if (done == out.len) break;
    }
    return done;
}

// Non-blocking (or once): what fits now
pub fn write(s: *Socket, data: []const u8, once: bool) Error!usize {
    const tx = s.tx orelse return if (s.state == .connected) error.BrokenPipe else error.NotConnected;
    var part = data;
    if ((s.nonblock or once) and tx.readers > 0) {
        const room = stdio.Channel.capacity -| tx.unread;
        if (room == 0 and data.len > 0) return error.WouldBlock;
        part = data[0..@min(room, data.len)];
    }
    return tx.write(part) catch |err| return switch (err) {
        error.BrokenPipe => error.BrokenPipe,
        error.OutOfMemory => error.OutOfMemory,
        else => error.Interrupted,
    };
}

// how: 0 no more reading, 1 no more writing, 2 both
pub fn shutdown(s: *Socket, how: u32) Error!void {
    if (s.state != .connected) return error.NotConnected;
    if (how == 0 or how == 2) if (s.rx) |rx| {
        s.rx = null;
        rx.owners[1] = null;
        rx.closeReader();
    };
    if (how == 1 or how == 2) if (s.tx) |tx| {
        s.tx = null;
        tx.owners[0] = null;
        tx.closeWriter();
    };
}

pub fn release(s: *Socket) void {
    s.refs -= 1;
    if (s.refs > 0) return;
    if (s.state == .listening) {
        var p = &listeners;
        while (p.*) |l| : (p = &l.next) {
            if (l == s) {
                p.* = l.next;
                break;
            }
        }
        var q = s.first;
        while (q) |c| {
            q = c.next;
            release(c);
        }
    }
    shutdown(s, 2) catch {};
    platform.memory.free(@ptrCast(@alignCast(s)));
}

// Poll's bits for it (abi.Poll)
pub fn readiness(s: *Socket, want: u16) u16 {
    const P = abi.Poll;
    return switch (s.state) {
        .new => 0,
        .listening => if (s.first != null) want & P.in else 0,
        .connected => blk: {
            var r: u16 = 0;
            if (s.rx) |rx| {
                if (rx.unread > 0 or rx.writers == 0) r |= want & P.in;
                if (rx.writers == 0) r |= P.hup;
            } else r |= want & P.in; // shut: reads end at once
            if (s.tx) |tx| {
                if (tx.readers == 0) r |= P.err else if (tx.unread < stdio.Channel.capacity) r |= want & P.out;
            }
            break :blk r;
        },
    };
}

// The event queues' bits for it (abi.QueueBits)
pub fn queueReadiness(s: *Socket) u32 {
    const B = abi.QueueBits;
    return switch (s.state) {
        .new => 0,
        .listening => if (s.first != null) B.in else 0,
        .connected => blk: {
            var r: u32 = 0;
            if (s.rx) |rx| {
                if (rx.unread > 0) r |= B.in;
                if (rx.writers == 0) r |= B.in | B.hup;
            } else r |= B.in;
            if (s.tx) |tx| {
                if (tx.readers == 0) r |= B.err else if (tx.unread < stdio.Channel.capacity) r |= B.out;
            }
            break :blk r;
        },
    };
}

// Bytes waiting to be read (FIONREAD)
pub fn unread(s: *Socket) usize {
    return if (s.rx) |rx| rx.unread else 0;
}
