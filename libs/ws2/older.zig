// WINSOCK 1.1'S LOOKUPS BY MESSAGE, its blocking hooks (Winsock 2
// has none), MSWSOCK's AcceptEx and TransmitFile, and the small ones
// left: disconnects, WSASendMsg, connecting by name or list
const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const s = zdos.ws2_api;
const core = @import("../ws2.zig");
const cc = w.cc;
const a = zdos.allocator;

const SOCKET = usize;
const HANDLE = usize;
const BOOL = w.BOOL;
const SOCKET_ERROR: i32 = -1;
const INVALID_SOCKET: SOCKET = std.math.maxInt(usize);
const WSA_IO_PENDING = 997;
const WSAEINVAL = 10022;
const WSAENOBUFS = 10055;
const WSAEOPNOTSUPP = 10045;
const SD_RECEIVE = 0;
const SD_SEND = 1;

var user: ?*const zdos.user_api.Api = null;

fn fail(code: u32) BOOL {
    core.setError(code);
    return 0;
}

fn U() ?*const zdos.user_api.Api {
    if (user == null) user = zdos.library(zdos.user_api.Api, "USER") catch null;
    return user;
}

// THE LOOKUPS BY MESSAGE: a thread each; its answer packed into the
// program's buffer (every pointer into it), then the message: wParam
// the handle, lParam WSAMAKEASYNCREPLY(size, error)

const Kind = enum { host_name, host_addr, serv_name, serv_port, proto_name, proto_number };

const Job = struct {
    kind: Kind,
    hwnd: usize,
    msg: u32,
    buf: [*]u8,
    len: usize,
    name: [256:0]u8 = @splat(0), // a name, or an address's bytes
    proto: [16:0]u8 = @splat(0),
    number: i32 = 0,
    id: u32,
};

const max_jobs = 32;
var jobs: [max_jobs]?*Job = @splat(null);
var next_id: u32 = 1;
var word = std.atomic.Value(u32).init(0);
// the static records the lookups fill: one lookup at a time
var lookup_word = std.atomic.Value(u32).init(0);

fn take(x: *std.atomic.Value(u32)) void {
    while (x.cmpxchgWeak(0, 1, .acquire, .monotonic) != null)
        _ = zdos.table().threads.futex_wait(&x.raw, 1, -1, 0xFFFFFFFF);
}

fn give(x: *std.atomic.Value(u32)) void {
    x.store(0, .release);
    _ = zdos.table().threads.futex_wake(&x.raw, 1, 0xFFFFFFFF);
}

fn copyZ(dst: []u8, src: ?[*:0]const u8) void {
    const t = if (src) |p| std.mem.span(p) else "";
    const k = @min(t.len, dst.len - 1);
    @memcpy(dst[0..k], t[0..k]);
    dst[k] = 0;
}

fn start(kind: Kind, hwnd: usize, msg: u32, buf: ?[*]u8, len: i32) ?*Job {
    const b = buf orelse {
        core.setError(core.WSAEFAULT);
        return null;
    };
    if (len <= 0) {
        core.setError(core.WSAEFAULT);
        return null;
    }
    const j = a.create(Job) catch {
        core.setError(WSAENOBUFS);
        return null;
    };
    j.* = .{ .kind = kind, .hwnd = hwnd, .msg = msg, .buf = b, .len = @intCast(len), .id = 0 };
    return j;
}

// Its handle (never 0), the thread on its way
fn launch(j: *Job) HANDLE {
    take(&word);
    const slot = for (&jobs, 0..) |*x, i| {
        if (x.* == null) break i;
    } else null;
    if (slot == null) {
        give(&word);
        a.destroy(j);
        core.setError(WSAENOBUFS);
        return 0;
    }
    j.id = next_id;
    next_id +%= 1;
    if (next_id == 0) next_id = 1;
    jobs[slot.?] = j;
    give(&word);
    const t = core.K().CreateThread(null, 0, &run, j, 0, null);
    if (t == 0) {
        take(&word);
        jobs[slot.?] = null;
        give(&word);
        a.destroy(j);
        core.setError(WSAENOBUFS);
        return 0;
    }
    _ = core.K().CloseHandle(t);
    return j.id;
}

// The job off the list; false: cancelled meanwhile
fn finish(j: *Job) bool {
    take(&word);
    defer give(&word);
    for (&jobs) |*x| if (x.* == j) {
        x.* = null;
        return true;
    };
    return false;
}

// A record packed: its fixed part first, then what it points to
const Packer = struct {
    buf: []u8,
    at: usize,

    fn room(p: *Packer, n: usize, alignment: usize) ?[]u8 {
        const at = std.mem.alignForward(usize, p.at, alignment);
        if (at + n > p.buf.len) {
            p.at = at + n;
            return null;
        }
        p.at = at + n;
        return p.buf[at .. at + n];
    }

    fn str(p: *Packer, t: [*:0]const u8) usize {
        const z = std.mem.span(t);
        const r = p.room(z.len + 1, 1) orelse return 0;
        @memcpy(r[0..z.len], z);
        r[z.len] = 0;
        return @intFromPtr(r.ptr);
    }

    // A null-ended list of nothing (aliases)
    fn none(p: *Packer) usize {
        const r = p.room(@sizeOf(usize), @alignOf(usize)) orelse return 0;
        @memset(r, 0);
        return @intFromPtr(r.ptr);
    }
};

fn putWord(at: usize, v: usize) void {
    if (at != 0) @as(*align(1) usize, @ptrFromInt(at)).* = v;
}

// A HOSTENT: name, aliases, type, length, the address list
fn packHost(p: *Packer, h: *const s.HOSTENT) void {
    const rec = p.room(@sizeOf(s.HOSTENT), @alignOf(usize));
    const name = p.str(h.h_name orelse "");
    const al = p.none();
    const list = p.room(2 * @sizeOf(usize), @alignOf(usize));
    const addr = p.room(4, 4);
    if (rec == null or list == null or addr == null) return;
    @memcpy(addr.?, h.h_addr_list.?[0].?[0..4]);
    putWord(@intFromPtr(list.?.ptr), @intFromPtr(addr.?.ptr));
    putWord(@intFromPtr(list.?.ptr) + @sizeOf(usize), 0);
    const out: *align(1) s.HOSTENT = @ptrCast(rec.?.ptr);
    out.* = .{ .h_name = @ptrFromInt(name), .h_aliases = @ptrFromInt(al), .h_addrtype = h.h_addrtype, .h_length = 4, .h_addr_list = @ptrFromInt(@intFromPtr(list.?.ptr)) };
}

// SERVENT (4 words, the port and protocol name swapped on 64-bit) and
// PROTOENT (3 words) from the lookups' records: their strings moved
fn packWords(p: *Packer, rec: [*]const usize, n: usize, strings: []const usize) void {
    const r = p.room(n * @sizeOf(usize), @alignOf(usize)) orelse {
        for (strings) |i| _ = p.str(@ptrFromInt(rec[i]));
        _ = p.none();
        return;
    };
    const out: [*]align(1) usize = @ptrCast(r.ptr);
    for (0..n) |i| out[i] = rec[i];
    out[1] = p.none();
    for (strings) |i| out[i] = p.str(@ptrFromInt(rec[i]));
}

fn run(arg: ?*anyopaque) callconv(cc) u32 {
    const j: *Job = @ptrCast(@alignCast(arg.?));
    var p: Packer = .{ .buf = j.buf[0..j.len], .at = 0 };
    take(&lookup_word);
    const proto: ?[*:0]const u8 = if (j.proto[0] != 0) &j.proto else null;
    var err: u32 = 0;
    switch (j.kind) {
        .host_name, .host_addr => {
            const h = if (j.kind == .host_name) core.gethostbyname(&j.name) else core.gethostbyaddr(&j.name, 4, 2);
            if (h) |x| packHost(&p, x) else err = core.WSAHOST_NOT_FOUND;
        },
        .serv_name, .serv_port => {
            const r = if (j.kind == .serv_name) core.getservbyname(&j.name, proto) else core.getservbyport(j.number, proto);
            const strs: []const usize = if (@sizeOf(usize) == 8) &.{ 0, 2 } else &.{ 0, 3 };
            if (r) |x| packWords(&p, @ptrCast(@alignCast(x)), 4, strs) else err = core.WSANO_DATA;
        },
        .proto_name, .proto_number => {
            const r = if (j.kind == .proto_name) core.getprotobyname(&j.name) else core.getprotobynumber(j.number);
            if (r) |x| packWords(&p, @ptrCast(@alignCast(x)), 3, &.{0}) else err = core.WSANO_DATA;
        },
    }
    give(&lookup_word);
    if (err == 0 and p.at > j.len) err = WSAENOBUFS;
    const size: u32 = @intCast(@min(p.at, 0xFFFF));
    const id = j.id;
    const hwnd = j.hwnd;
    const msg = j.msg;
    const live = finish(j);
    a.destroy(j);
    if (live) if (U()) |u| {
        const lp: u32 = (if (err == 0) size else if (err == WSAENOBUFS) size else 0) | err << 16;
        _ = u.PostMessageW(hwnd, msg, id, @bitCast(@as(usize, lp)));
    };
    return 0;
}

pub fn WSAAsyncGetHostByName(hwnd: usize, msg: u32, name: ?[*:0]const u8, buf: ?[*]u8, len: i32) callconv(cc) HANDLE {
    const j = start(.host_name, hwnd, msg, buf, len) orelse return 0;
    copyZ(&j.name, name);
    return launch(j);
}

pub fn WSAAsyncGetHostByAddr(hwnd: usize, msg: u32, addr: ?[*]const u8, alen: i32, kind: i32, buf: ?[*]u8, len: i32) callconv(cc) HANDLE {
    const p = addr orelse {
        core.setError(core.WSAEFAULT);
        return 0;
    };
    if (alen < 4 or kind != 2) {
        core.setError(core.WSAEFAULT);
        return 0;
    }
    const j = start(.host_addr, hwnd, msg, buf, len) orelse return 0;
    @memcpy(j.name[0..4], p[0..4]);
    return launch(j);
}

pub fn WSAAsyncGetServByName(hwnd: usize, msg: u32, name: ?[*:0]const u8, proto: ?[*:0]const u8, buf: ?[*]u8, len: i32) callconv(cc) HANDLE {
    const j = start(.serv_name, hwnd, msg, buf, len) orelse return 0;
    copyZ(&j.name, name);
    copyZ(&j.proto, proto);
    return launch(j);
}

pub fn WSAAsyncGetServByPort(hwnd: usize, msg: u32, port: i32, proto: ?[*:0]const u8, buf: ?[*]u8, len: i32) callconv(cc) HANDLE {
    const j = start(.serv_port, hwnd, msg, buf, len) orelse return 0;
    j.number = port;
    copyZ(&j.proto, proto);
    return launch(j);
}

pub fn WSAAsyncGetProtoByName(hwnd: usize, msg: u32, name: ?[*:0]const u8, buf: ?[*]u8, len: i32) callconv(cc) HANDLE {
    const j = start(.proto_name, hwnd, msg, buf, len) orelse return 0;
    copyZ(&j.name, name);
    return launch(j);
}

pub fn WSAAsyncGetProtoByNumber(hwnd: usize, msg: u32, number: i32, buf: ?[*]u8, len: i32) callconv(cc) HANDLE {
    const j = start(.proto_number, hwnd, msg, buf, len) orelse return 0;
    j.number = number;
    return launch(j);
}

// No message after it; the lookup itself runs to its end
pub fn WSACancelAsyncRequest(h: HANDLE) callconv(cc) i32 {
    take(&word);
    defer give(&word);
    for (&jobs) |*x| if (x.*) |j| if (j.id == h) {
        x.* = null; // the thread frees it
        return 0;
    };
    return core.failedWith(WSAEINVAL);
}

// BLOCKING HOOKS: Winsock 1.1's, gone from Winsock 2
pub fn WSASetBlockingHook(_: ?*const anyopaque) callconv(cc) ?*const anyopaque {
    core.setError(WSAEOPNOTSUPP);
    return null;
}

pub fn WSAUnhookBlockingHook() callconv(cc) i32 {
    return core.failedWith(WSAEOPNOTSUPP);
}

// SMALLER ONES

pub fn WSARecvDisconnect(sk: SOCKET, _: ?*anyopaque) callconv(cc) i32 {
    return core.shutdown(sk, SD_RECEIVE);
}

pub fn WSASendDisconnect(sk: SOCKET, _: ?*anyopaque) callconv(cc) i32 {
    return core.shutdown(sk, SD_SEND);
}

// WSAMSG: name, its length, buffers, their count, control, flags
const WSAMSG = extern struct {
    name: ?*anyopaque,
    namelen: i32,
    lpBuffers: ?[*]s.WSABUF,
    dwBufferCount: u32,
    Control: s.WSABUF,
    dwFlags: u32,
};

// No control data sent (no ancillary data here)
pub fn WSASendMsg(sk: SOCKET, mp: ?*const anyopaque, flags: u32, sent: ?*u32, ov: ?*anyopaque, routine: ?*anyopaque) callconv(cc) i32 {
    const x: *align(1) const WSAMSG = @ptrCast(mp orelse return core.failedWith(core.WSAEFAULT));
    return core.WSASendTo(sk, x.lpBuffers, x.dwBufferCount, sent, flags, x.name, x.namelen, ov, routine);
}

fn connectTo(sk: SOCKET, ip: [4]u8, port: u16, local: ?*anyopaque, llen: ?*u32, remote: ?*anyopaque, rlen: ?*u32) BOOL {
    var sa: s.SOCKADDR_IN = .{ .sin_family = 2, .sin_port = std.mem.nativeToBig(u16, port), .sin_addr = ip };
    if (core.connect(sk, &sa, @sizeOf(s.SOCKADDR_IN)) != 0) return 0;
    if (remote) |r| if (rlen) |l| if (l.* >= @sizeOf(s.SOCKADDR_IN)) {
        @as(*align(1) s.SOCKADDR_IN, @ptrCast(r)).* = sa;
        l.* = @sizeOf(s.SOCKADDR_IN);
    };
    if (local) |r| if (llen) |l| {
        var n: i32 = @intCast(l.*);
        if (core.getsockname(sk, r, &n) == 0) l.* = @intCast(n);
    };
    return 1;
}

fn connectByName(sk: SOCKET, node: []const u8, service: []const u8, local: ?*anyopaque, llen: ?*u32, remote: ?*anyopaque, rlen: ?*u32) BOOL {
    const ip = core.lookup(node) orelse {
        core.setError(core.WSAHOST_NOT_FOUND);
        return 0;
    };
    const port = std.fmt.parseInt(u16, service, 10) catch blk: {
        var sb: [64:0]u8 = undefined;
        const k = @min(service.len, sb.len - 1);
        @memcpy(sb[0..k], service[0..k]);
        sb[k] = 0;
        const r = core.getservbyname(&sb, null) orelse {
            core.setError(core.WSATYPE_NOT_FOUND);
            return 0;
        };
        const words: [*]const usize = @ptrCast(@alignCast(r));
        const p = if (@sizeOf(usize) == 8) words[3] else words[2];
        break :blk std.mem.bigToNative(u16, @truncate(p));
    };
    return connectTo(sk, ip, port, local, llen, remote, rlen);
}

// A blocking connect (the timeout and the reserved one unused)
pub fn WSAConnectByNameA(sk: SOCKET, node: ?[*:0]const u8, service: ?[*:0]const u8, llen: ?*u32, local: ?*anyopaque, rlen: ?*u32, remote: ?*anyopaque, _: ?*const anyopaque, _: ?*anyopaque) callconv(cc) BOOL {
    const n = std.mem.span(node orelse return fail(WSAEINVAL));
    const sv = std.mem.span(service orelse return fail(WSAEINVAL));
    return connectByName(sk, n, sv, local, llen, remote, rlen);
}

pub fn WSAConnectByNameW(sk: SOCKET, node: ?[*:0]const u16, service: ?[*:0]const u16, llen: ?*u32, local: ?*anyopaque, rlen: ?*u32, remote: ?*anyopaque, _: ?*const anyopaque, _: ?*anyopaque) callconv(cc) BOOL {
    var nb: [256]u8 = undefined;
    var sb: [64]u8 = undefined;
    const n = w.fromWide(node orelse return fail(WSAEINVAL), -1, &nb);
    const sv = w.fromWide(service orelse return fail(WSAEINVAL), -1, &sb);
    return connectByName(sk, n, sv, local, llen, remote, rlen);
}

// SOCKET_ADDRESS_LIST: a count, then (sockaddr, length) pairs; the
// first that answers
pub fn WSAConnectByList(sk: SOCKET, list: ?*const anyopaque, llen: ?*u32, local: ?*anyopaque, rlen: ?*u32, remote: ?*anyopaque, _: ?*const anyopaque, _: ?*anyopaque) callconv(cc) BOOL {
    const p: [*]const usize = @ptrCast(@alignCast(list orelse return fail(core.WSAEFAULT)));
    const n: usize = @as(u32, @truncate(p[0]));
    for (0..n) |i| {
        if (p[1 + 2 * i] == 0) continue;
        const sa: *align(1) const s.SOCKADDR_IN = @ptrFromInt(p[1 + 2 * i]);
        if (sa.sin_family != 2) continue;
        if (connectTo(sk, sa.sin_addr, std.mem.bigToNative(u16, sa.sin_port), local, llen, remote, rlen) != 0) return 1;
    }
    core.setError(core.WSAECONNREFUSED);
    return 0;
}

// Multicast leaves: not here
pub fn WSAJoinLeaf(_: SOCKET, _: ?*const anyopaque, _: i32, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: u32) callconv(cc) SOCKET {
    core.setError(WSAEOPNOTSUPP);
    return INVALID_SOCKET;
}

// No QoS templates
pub fn WSAGetQOSByName(_: SOCKET, _: ?*anyopaque, _: ?*anyopaque) callconv(cc) BOOL {
    core.setError(WSAEINVAL);
    return 0;
}

// a.b.c.d in host order, each part shifted in ("10.1": 0x0A01)
pub fn inet_network(cp: ?[*:0]const u8) callconv(cc) u32 {
    const t = std.mem.span(cp orelse return 0xFFFFFFFF);
    var v: u32 = 0;
    var n: usize = 0;
    var it = std.mem.splitScalar(u8, t, '.');
    while (it.next()) |x| {
        if (n == 4) return 0xFFFFFFFF;
        const part = std.fmt.parseInt(u32, x, 0) catch return 0xFFFFFFFF;
        if (part > 255) return 0xFFFFFFFF;
        v = v << 8 | part;
        n += 1;
    }
    return if (n == 0) 0xFFFFFFFF else v;
}

pub fn getnetbyname(_: ?[*:0]const u8) callconv(cc) ?*anyopaque {
    core.setError(core.WSANO_DATA);
    return null;
}

// The name is ZDOS's (Settings)
pub fn sethostname(_: ?[*]const u8, _: i32) callconv(cc) i32 {
    return core.failedWith(WSAEOPNOTSUPP);
}

// MSWSOCK'S

// Datagrams cut to the buffer: MSG_PARTIAL in flags
pub fn WSARecvEx(sk: SOCKET, buf: ?[*]u8, len: i32, flags: ?*i32) callconv(cc) i32 {
    const f = if (flags) |p| p.* else 0;
    const r = core.recv(sk, buf, len, f);
    if (flags) |p| p.* = 0;
    return r;
}

const Ov = extern struct { internal: usize, high: usize, offset: u32, offset_high: u32, event: usize };

const Accept = struct {
    listen: SOCKET,
    sk: SOCKET,
    buf: ?[*]u8,
    data: u32,
    local: u32,
    remote: u32,
    got: ?*u32,
    ov: ?*align(1) Ov,
};

// An address's place in its part of the buffer: aligned for
// sockaddr_in (each part is 16 bytes larger than one)
fn addrAt(b: [*]u8, at: usize) [*]u8 {
    const p = @intFromPtr(b) + at;
    return @ptrFromInt(std.mem.alignForward(usize, p, 8));
}

// The connection on sk; the first data, then both addresses after
// it, each in its part (where GetAcceptExSockaddrs finds them)
fn acceptNow(x: *const Accept) u32 {
    var peer: s.SOCKADDR_IN = undefined;
    var plen: i32 = @sizeOf(s.SOCKADDR_IN);
    const nsk = core.accept(x.listen, &peer, &plen);
    if (nsk == INVALID_SOCKET) return @intCast(core.WSAGetLastError());
    if (!core.setAlias(x.sk, @intCast(nsk))) {
        _ = core.closesocket(nsk);
        return WSAENOBUFS;
    }
    var n: u32 = 0;
    if (x.buf) |b| {
        if (x.data > 0) {
            const r = core.recv(x.sk, b, @intCast(x.data), 0);
            if (r > 0) n = @intCast(r);
        }
        var me: s.SOCKADDR_IN = undefined;
        var mlen: i32 = @sizeOf(s.SOCKADDR_IN);
        _ = core.getsockname(x.sk, &me, &mlen);
        if (x.local >= @sizeOf(s.SOCKADDR_IN) + 8) @as(*align(1) s.SOCKADDR_IN, @ptrCast(addrAt(b, x.data))).* = me;
        if (x.remote >= @sizeOf(s.SOCKADDR_IN) + 8) @as(*align(1) s.SOCKADDR_IN, @ptrCast(addrAt(b, x.data + x.local))).* = peer;
    }
    if (x.got) |g| g.* = n;
    if (x.ov) |o| o.high = n;
    return 0;
}

fn acceptThread(arg: ?*anyopaque) callconv(cc) u32 {
    const x: *Accept = @ptrCast(@alignCast(arg.?));
    const e = acceptNow(x);
    const o = x.ov.?;
    a.destroy(x);
    o.internal = e;
    if (o.event != 0) _ = core.K().SetEvent(o.event);
    return 0;
}

// Overlapped: on a thread of its own (WSA_IO_PENDING), the event set
// when done; no completion port packet (WS2 has no link to them)
pub fn AcceptEx(listen: SOCKET, sk: SOCKET, buf: ?[*]u8, data: u32, local: u32, remote: u32, got: ?*u32, ov: ?*anyopaque) callconv(cc) BOOL {
    const x: Accept = .{ .listen = listen, .sk = sk, .buf = buf, .data = data, .local = local, .remote = remote, .got = got, .ov = @ptrCast(ov) };
    if (ov == null) {
        const e = acceptNow(&x);
        if (e != 0) core.setError(e);
        return @intFromBool(e == 0);
    }
    const p = a.create(Accept) catch return fail(WSAENOBUFS);
    p.* = x;
    x.ov.?.internal = 0x103; // STATUS_PENDING
    const t = core.K().CreateThread(null, 0, &acceptThread, p, 0, null);
    if (t == 0) {
        a.destroy(p);
        return fail(WSAENOBUFS);
    }
    _ = core.K().CloseHandle(t);
    core.setError(WSA_IO_PENDING);
    return 0;
}

pub fn GetAcceptExSockaddrs(buf: ?[*]u8, data: u32, local: u32, remote: u32, lp: ?*?*anyopaque, llen: ?*i32, rp: ?*?*anyopaque, rlen: ?*i32) callconv(cc) void {
    const b = buf orelse return;
    if (lp) |p| p.* = addrAt(b, data);
    if (llen) |p| p.* = @intCast(@min(local, @sizeOf(s.SOCKADDR_IN)));
    if (rp) |p| p.* = addrAt(b, data + local);
    if (rlen) |p| p.* = @intCast(@min(remote, @sizeOf(s.SOCKADDR_IN)));
}

// TRANSMIT_FILE_BUFFERS: a head and a tail around the file
const Buffers = extern struct { Head: ?[*]const u8, HeadLength: u32, Tail: ?[*]const u8, TailLength: u32 };

fn sendAll(sk: SOCKET, p: [*]const u8, n: usize) bool {
    var at: usize = 0;
    while (at < n) {
        const r = core.send(sk, p + at, @intCast(@min(n - at, 1 << 20)), 0);
        if (r <= 0) return false;
        at += @intCast(r);
    }
    return true;
}

// The file from its position (count 0: to its end), at once; an
// OVERLAPPED's event is set when done
pub fn TransmitFile(sk: SOCKET, file: HANDLE, count: u32, _: u32, ov: ?*anyopaque, bp: ?*const anyopaque, _: u32) callconv(cc) BOOL {
    const bufs: ?*align(1) const Buffers = @ptrCast(bp);
    if (bufs) |b| if (b.Head) |h| if (!sendAll(sk, h, b.HeadLength)) return 0;
    if (file != 0) {
        var chunk: [16384]u8 = undefined;
        var left: u64 = if (count == 0) std.math.maxInt(u64) else count;
        while (left > 0) {
            var got: u32 = 0;
            const want: u32 = @intCast(@min(left, chunk.len));
            if (core.K().ReadFile(file, &chunk, want, &got, null) == 0 or got == 0) break;
            if (!sendAll(sk, &chunk, got)) return 0;
            left -= got;
        }
    }
    if (bufs) |b| if (b.Tail) |t| if (!sendAll(sk, t, b.TailLength)) return 0;
    if (ov) |o| {
        const x: *align(1) Ov = @ptrCast(o);
        x.internal = 0;
        if (x.event != 0) _ = core.K().SetEvent(x.event);
    }
    return 1;
}

// RnR (Windows NT 3.5's names): none, as Windows today
pub fn GetAddressByNameA(_: u32, _: ?*const anyopaque, _: ?[*:0]const u8, _: ?*const i32, _: u32, _: ?*anyopaque, _: ?*anyopaque, _: ?*u32, _: ?[*]u8, _: ?*u32) callconv(cc) i32 {
    return core.failedWith(WSAEOPNOTSUPP);
}

pub fn GetAddressByNameW(_: u32, _: ?*const anyopaque, _: ?[*:0]const u16, _: ?*const i32, _: u32, _: ?*anyopaque, _: ?*anyopaque, _: ?*u32, _: ?[*]u16, _: ?*u32) callconv(cc) i32 {
    return core.failedWith(WSAEOPNOTSUPP);
}

pub fn EnumProtocolsA(_: ?*const i32, _: ?*anyopaque, len: ?*u32) callconv(cc) i32 {
    if (len) |l| l.* = 0;
    return 0;
}

pub fn EnumProtocolsW(_: ?*const i32, _: ?*anyopaque, len: ?*u32) callconv(cc) i32 {
    if (len) |l| l.* = 0;
    return 0;
}

pub fn SetAddrInfoExA(_: ?[*:0]const u8, _: ?[*:0]const u8, _: ?*anyopaque, _: u32, _: ?*anyopaque, _: u32, _: u32, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*usize) callconv(cc) i32 {
    return WSAEOPNOTSUPP;
}

pub fn SetAddrInfoExW(_: ?[*:0]const u16, _: ?[*:0]const u16, _: ?*anyopaque, _: u32, _: ?*anyopaque, _: u32, _: u32, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*usize) callconv(cc) i32 {
    return WSAEOPNOTSUPP;
}

// THE EXTENSIONS BY GUID (WSAIoctl's SIO_GET_EXTENSION_FUNCTION_POINTER)

// ConnectEx's: a connect, then its first data; overlapped, on a
// thread of its own as AcceptEx
const Connect = struct { sk: SOCKET, sa: s.SOCKADDR_IN, data: ?[*]const u8, len: u32, sent: ?*u32, ov: ?*align(1) Ov };

fn connectNow(x: *const Connect) u32 {
    if (core.connect(x.sk, &x.sa, @sizeOf(s.SOCKADDR_IN)) != 0) return @intCast(core.WSAGetLastError());
    var n: u32 = 0;
    if (x.data) |d| if (x.len > 0) {
        if (!sendAll(x.sk, d, x.len)) return @intCast(core.WSAGetLastError());
        n = x.len;
    };
    if (x.sent) |p| p.* = n;
    if (x.ov) |o| o.high = n;
    return 0;
}

fn connectThread(arg: ?*anyopaque) callconv(cc) u32 {
    const x: *Connect = @ptrCast(@alignCast(arg.?));
    const e = connectNow(x);
    const o = x.ov.?;
    a.destroy(x);
    o.internal = e;
    if (o.event != 0) _ = core.K().SetEvent(o.event);
    return 0;
}

pub fn ConnectEx(sk: SOCKET, name: ?*const anyopaque, len: i32, data: ?[*]const u8, dlen: u32, sent: ?*u32, ov: ?*anyopaque) callconv(cc) BOOL {
    const sa: *align(1) const s.SOCKADDR_IN = @ptrCast(name orelse return fail(core.WSAEFAULT));
    if (len < @sizeOf(s.SOCKADDR_IN)) return fail(core.WSAEFAULT);
    const x: Connect = .{ .sk = sk, .sa = sa.*, .data = data, .len = dlen, .sent = sent, .ov = @ptrCast(ov) };
    if (ov == null) {
        const e = connectNow(&x);
        if (e != 0) core.setError(e);
        return @intFromBool(e == 0);
    }
    const p = a.create(Connect) catch return fail(WSAENOBUFS);
    p.* = x;
    x.ov.?.internal = 0x103; // STATUS_PENDING
    const t = core.K().CreateThread(null, 0, &connectThread, p, 0, null);
    if (t == 0) {
        a.destroy(p);
        return fail(WSAENOBUFS);
    }
    _ = core.K().CloseHandle(t);
    core.setError(WSA_IO_PENDING);
    return 0;
}

// The sending side closed, at once (TF_REUSE_SOCKET: not reused)
pub fn DisconnectEx(sk: SOCKET, ov: ?*anyopaque, _: u32, _: u32) callconv(cc) BOOL {
    if (core.shutdown(sk, SD_SEND) != 0) return 0;
    if (ov) |o| {
        const x: *align(1) Ov = @ptrCast(o);
        x.internal = 0;
        x.high = 0;
        if (x.event != 0) _ = core.K().SetEvent(x.event);
    }
    return 1;
}

// No control data received (none here): Control.len 0
pub fn WSARecvMsg(sk: SOCKET, mp: ?*anyopaque, got: ?*u32, ov: ?*anyopaque, routine: ?*anyopaque) callconv(cc) i32 {
    const m: *align(1) WSAMSG = @ptrCast(mp orelse return core.failedWith(core.WSAEFAULT));
    var flags: u32 = 0;
    var nlen: i32 = m.namelen;
    const r = core.WSARecvFrom(sk, m.lpBuffers, m.dwBufferCount, got, &flags, m.name, if (m.name != null) &nlen else null, ov, routine);
    m.namelen = nlen;
    m.Control.len = 0;
    m.dwFlags = flags;
    return r;
}

const Guid = [16]u8;

fn guid(comptime d1: u32, comptime d2: u16, comptime d3: u16, comptime d4: [8]u8) Guid {
    var g: Guid = undefined;
    std.mem.writeInt(u32, g[0..4], d1, .little);
    std.mem.writeInt(u16, g[4..6], d2, .little);
    std.mem.writeInt(u16, g[6..8], d3, .little);
    g[8..16].* = d4;
    return g;
}

const extensions = [_]struct { id: Guid, f: *const anyopaque }{
    .{ .id = guid(0xb5367df1, 0xcbac, 0x11cf, .{ 0x95, 0xca, 0x00, 0x80, 0x5f, 0x48, 0xa1, 0x92 }), .f = &AcceptEx },
    .{ .id = guid(0xb5367df2, 0xcbac, 0x11cf, .{ 0x95, 0xca, 0x00, 0x80, 0x5f, 0x48, 0xa1, 0x92 }), .f = &GetAcceptExSockaddrs },
    .{ .id = guid(0xb5367df0, 0xcbac, 0x11cf, .{ 0x95, 0xca, 0x00, 0x80, 0x5f, 0x48, 0xa1, 0x92 }), .f = &TransmitFile },
    .{ .id = guid(0x25a207b9, 0xddf3, 0x4660, .{ 0x8e, 0xe9, 0x76, 0xe5, 0x8c, 0x74, 0x06, 0x3e }), .f = &ConnectEx },
    .{ .id = guid(0x7fda2e11, 0x8630, 0x436f, .{ 0xa0, 0x31, 0xf5, 0x36, 0xa6, 0xee, 0xc1, 0x57 }), .f = &DisconnectEx },
    .{ .id = guid(0xf689d7c8, 0x6f1f, 0x436b, .{ 0x8a, 0x53, 0xe5, 0x4f, 0xe3, 0x51, 0xc3, 0x22 }), .f = &WSARecvMsg },
    .{ .id = guid(0xa441e712, 0x754f, 0x43ca, .{ 0x84, 0xa7, 0x0d, 0xee, 0x44, 0xcf, 0x60, 0x6d }), .f = &WSASendMsg },
};

const SIO_GET_EXTENSION_FUNCTION_POINTER: u32 = 0xC8000006;
const SIO_KEEPALIVE_VALS: u32 = 0x98000004;
const SIO_UDP_CONNRESET: u32 = 0x9800000C;
const SIO_LOOPBACK_FAST_PATH: u32 = 0x98000010;
const FIONBIO: u32 = 0x8004667E;
const FIONREAD: u32 = 0x4004667F;
const WSAEFAULT = 10014;

fn done(ov: ?*anyopaque, bytes: u32, out: ?*u32) i32 {
    if (out) |p| p.* = bytes;
    if (ov) |o| {
        const x: *align(1) Ov = @ptrCast(o);
        x.internal = 0;
        x.high = bytes;
        if (x.event != 0) _ = core.K().SetEvent(x.event);
    }
    return 0;
}

// The extensions by GUID, FIONBIO and FIONREAD; keep-alive times, UDP
// connection resets and the loopback fast path taken (nothing to set)
pub fn WSAIoctl(sk: SOCKET, code: u32, in: ?*anyopaque, in_len: u32, out: ?*anyopaque, out_len: u32, got: ?*u32, ov: ?*anyopaque, _: ?*anyopaque) callconv(cc) i32 {
    switch (code) {
        SIO_GET_EXTENSION_FUNCTION_POINTER => {
            if (in_len < 16 or out_len < @sizeOf(usize)) return core.failedWith(WSAEFAULT);
            const id: *align(1) const Guid = @ptrCast(in orelse return core.failedWith(WSAEFAULT));
            for (extensions) |e| if (std.mem.eql(u8, &e.id, id)) {
                @as(*align(1) usize, @ptrCast(out orelse return core.failedWith(WSAEFAULT))).* = @intFromPtr(e.f);
                return done(ov, @sizeOf(usize), got);
            };
            return core.failedWith(WSAEINVAL);
        },
        FIONBIO, FIONREAD => {
            var v: u32 = if (in) |p| (if (in_len >= 4) @as(*align(1) const u32, @ptrCast(p)).* else 0) else 0;
            if (core.ioctlsocket(sk, @bitCast(code), &v) != 0) return SOCKET_ERROR;
            if (code == FIONREAD) {
                if (out_len < 4) return core.failedWith(WSAEFAULT);
                @as(*align(1) u32, @ptrCast(out orelse return core.failedWith(WSAEFAULT))).* = v;
                return done(ov, 4, got);
            }
            return done(ov, 0, got);
        },
        SIO_KEEPALIVE_VALS, SIO_UDP_CONNRESET, SIO_LOOPBACK_FAST_PATH => return done(ov, 0, got),
        else => return core.failedWith(WSAEOPNOTSUPP),
    }
}
