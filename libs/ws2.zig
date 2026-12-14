// WS2.ZDL: Windows' sockets (ws2_32's and wsock32's) on ZDOS's:
// IPv4 TCP and UDP; no IPv6 or raw sockets, overlapped calls done at once.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
const s = zdos.ws2_api;
const Api = s.Api;
const sel = @import("ws2/select.zig");
const iphlp = @import("ws2/iphlp.zig");
const ext = @import("ws2/wsaext.zig");
const older = @import("ws2/older.zig");
const icmp = @import("ws2/icmp.zig");
const conns = @import("ws2/conns.zig");
const dns = @import("ws2/dns.zig");
pub const WSAAsyncGetHostByName = older.WSAAsyncGetHostByName;
pub const WSAAsyncGetHostByAddr = older.WSAAsyncGetHostByAddr;
pub const WSAAsyncGetServByName = older.WSAAsyncGetServByName;
pub const WSAAsyncGetServByPort = older.WSAAsyncGetServByPort;
pub const WSAAsyncGetProtoByName = older.WSAAsyncGetProtoByName;
pub const WSAAsyncGetProtoByNumber = older.WSAAsyncGetProtoByNumber;
pub const WSACancelAsyncRequest = older.WSACancelAsyncRequest;
pub const WSASetBlockingHook = older.WSASetBlockingHook;
pub const WSAUnhookBlockingHook = older.WSAUnhookBlockingHook;
pub const WSARecvDisconnect = older.WSARecvDisconnect;
pub const WSASendDisconnect = older.WSASendDisconnect;
pub const WSASendMsg = older.WSASendMsg;
pub const WSAConnectByNameA = older.WSAConnectByNameA;
pub const WSAConnectByNameW = older.WSAConnectByNameW;
pub const WSAConnectByList = older.WSAConnectByList;
pub const WSAJoinLeaf = older.WSAJoinLeaf;
pub const WSAGetQOSByName = older.WSAGetQOSByName;
pub const inet_network = older.inet_network;
pub const getnetbyname = older.getnetbyname;
pub const sethostname = older.sethostname;
pub const WSARecvEx = older.WSARecvEx;
pub const AcceptEx = older.AcceptEx;
pub const GetAcceptExSockaddrs = older.GetAcceptExSockaddrs;
pub const TransmitFile = older.TransmitFile;
pub const GetAddressByNameA = older.GetAddressByNameA;
pub const GetAddressByNameW = older.GetAddressByNameW;
pub const EnumProtocolsA = older.EnumProtocolsA;
pub const EnumProtocolsW = older.EnumProtocolsW;
pub const SetAddrInfoExA = older.SetAddrInfoExA;
pub const SetAddrInfoExW = older.SetAddrInfoExW;

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("ws2/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

pub const cc = w.cc;
const BOOL = w.BOOL;
const SOCKET = usize;
const a = zdos.allocator;

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(10000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| @field(t, f.name) = &@field(@This(), f.name);
    break :blk t;
};

const INVALID_SOCKET: SOCKET = std.math.maxInt(usize);
const SOCKET_ERROR: i32 = -1;
const AF_UNSPEC = 0;
const AF_INET = 2;
const AF_INET6 = 23;
const SOCK_STREAM = 1;
const SOCK_DGRAM = 2;
const IPPROTO_TCP = 6;
const IPPROTO_UDP = 17;

const WSAEINTR = 10004;
const WSAEACCES = 10013;
pub const WSAEFAULT = 10014;
pub const WSAEINVAL = 10022;
pub const WSAEWOULDBLOCK = 10035;
const WSAEINPROGRESS = 10036;
const WSAEALREADY = 10037;
pub const WSAENOTSOCK = 10038;
pub const WSAEMSGSIZE = 10040;
const WSAEPROTONOSUPPORT = 10043;
const WSAESOCKTNOSUPPORT = 10044;
pub const WSAEOPNOTSUPP = 10045;
const WSAEAFNOSUPPORT = 10047;
const WSAEADDRINUSE = 10048;
const WSAENETDOWN = 10050;
const WSAECONNABORTED = 10053;
pub const WSAECONNRESET = 10054;
pub const WSAENOBUFS = 10055;
const WSAEISCONN = 10056;
pub const WSAENOTCONN = 10057;
const WSAESHUTDOWN = 10058;
const WSAETIMEDOUT = 10060;
pub const WSAECONNREFUSED = 10061;
const WSAEHOSTUNREACH = 10065;
pub const WSAHOST_NOT_FOUND = 11001;
pub const WSANO_DATA = 11004;
pub const WSATYPE_NOT_FOUND = 10109;

var kernel: ?*const zdos.kernel_api.Api = null;

pub fn K() *const zdos.kernel_api.Api {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch @panic("KERNEL.ZDL");
    return kernel.?;
}

pub fn net() *const abi.NetApi {
    return zdos.table().net;
}

pub fn setError(code: u32) void {
    K().SetLastError(code);
}

pub fn wsaOf(e: abi.ErrorCode) u32 {
    return switch (e) {
        .would_block => WSAEWOULDBLOCK,
        .in_progress => WSAEWOULDBLOCK,
        .already => WSAEALREADY,
        .not_a_socket, .invalid_handle => WSAENOTSOCK,
        .address_in_use => WSAEADDRINUSE,
        .network_down => WSAENETDOWN,
        .host_unreachable => WSAEHOSTUNREACH,
        .connection_aborted => WSAECONNABORTED,
        .connection_reset => WSAECONNRESET,
        .is_connected => WSAEISCONN,
        .not_connected => WSAENOTCONN,
        .timed_out => WSAETIMEDOUT,
        .connection_refused => WSAECONNREFUSED,
        .host_not_found => WSAHOST_NOT_FOUND,
        .message_too_long => WSAEMSGSIZE,
        .broken_pipe => WSAESHUTDOWN,
        .out_of_memory => WSAENOBUFS,
        .not_supported => WSAEOPNOTSUPP,
        .interrupted => WSAEINTR,
        .access_denied => WSAEACCES,
        else => WSAEINVAL,
    };
}

// The failure ZDOS reported, as Windows': SOCKET_ERROR
fn failed() i32 {
    setError(wsaOf(zdos.lastErrorCode()));
    return SOCKET_ERROR;
}

pub fn handleOf(sk: SOCKET) i32 {
    if (alias_count.load(.acquire) != 0) if (aliasOf(sk)) |h| return h;
    return if (sk > std.math.maxInt(i32)) -1 else @intCast(sk);
}

// ALIASES (AcceptEx's): a socket the program made beforehand stands
// for the connection accepted on it
const Alias = struct { sk: SOCKET = INVALID_SOCKET, h: i32 = -1 };
var aliases: [32]Alias = @splat(.{});
var alias_count = std.atomic.Value(u32).init(0);
var alias_word = std.atomic.Value(u32).init(0);

fn aliasLock() void {
    while (alias_word.cmpxchgWeak(0, 1, .acquire, .monotonic) != null)
        _ = zdos.table().threads.futex_wait(&alias_word.raw, 1, -1, 0xFFFFFFFF);
}

fn aliasUnlock() void {
    alias_word.store(0, .release);
    _ = zdos.table().threads.futex_wake(&alias_word.raw, 1, 0xFFFFFFFF);
}

fn aliasOf(sk: SOCKET) ?i32 {
    aliasLock();
    defer aliasUnlock();
    for (aliases[0..]) |x| if (x.sk == sk) return x.h;
    return null;
}

// sk now means handle h; false: no room
pub fn setAlias(sk: SOCKET, h: i32) bool {
    aliasLock();
    defer aliasUnlock();
    for (&aliases) |*x| if (x.sk == sk or x.sk == INVALID_SOCKET) {
        if (x.sk == INVALID_SOCKET) _ = alias_count.fetchAdd(1, .release);
        x.* = .{ .sk = sk, .h = h };
        return true;
    };
    return false;
}

// The handle sk stood for, the alias gone
fn dropAlias(sk: SOCKET) ?i32 {
    aliasLock();
    defer aliasUnlock();
    for (&aliases) |*x| if (x.sk == sk) {
        const h = x.h;
        x.* = .{};
        _ = alias_count.fetchSub(1, .release);
        return h;
    };
    return null;
}

// ADDRESSES: sockaddr_in, port in network order

fn toNet(sa: ?*const anyopaque, len: i32) ?abi.NetAddress {
    const p: *align(1) const s.SOCKADDR_IN = @ptrCast(sa orelse return null);
    if (len < @sizeOf(s.SOCKADDR_IN) or p.sin_family != AF_INET) return null;
    return .{ .addr = p.sin_addr, .port = std.mem.bigToNative(u16, p.sin_port) };
}

fn fromNet(n: abi.NetAddress, sa: ?*anyopaque, len: ?*i32) void {
    const p: *align(1) s.SOCKADDR_IN = @ptrCast(sa orelse return);
    const l = len orelse return;
    if (l.* < @sizeOf(s.SOCKADDR_IN)) return;
    p.* = .{ .sin_family = AF_INET, .sin_port = std.mem.nativeToBig(u16, n.port), .sin_addr = n.addr };
    l.* = @sizeOf(s.SOCKADDR_IN);
}

// START AND END

fn WSAStartup(ver: u16, data: ?*anyopaque) callconv(cc) i32 {
    const p: [*]u8 = @ptrCast(data orelse return WSAEFAULT);
    const size: usize = if (@sizeOf(usize) == 8) 408 else 400;
    @memset(p[0..size], 0);
    const v: u16 = if (ver == 0x0101 or ver == 0x0001) ver else 0x0202;
    std.mem.writeInt(u16, p[0..2], v, .little);
    std.mem.writeInt(u16, p[2..4], 0x0202, .little);
    const desc_at: usize = if (@sizeOf(usize) == 8) 16 else 4;
    const desc = "ZDOS sockets";
    @memcpy(p[desc_at..][0..desc.len], desc);
    const status_at = desc_at + 257;
    @memcpy(p[status_at..][0..7], "Running");
    return 0;
}

fn WSACleanup() callconv(cc) i32 {
    return 0;
}

pub fn WSAGetLastError() callconv(cc) i32 {
    return @intCast(K().GetLastError());
}

fn WSASetLastError(e: i32) callconv(cc) void {
    setError(@bitCast(e));
}

// SOCKETS

pub fn socket(af: i32, kind: i32, proto: i32) callconv(cc) SOCKET {
    if (af == AF_INET6) {
        setError(WSAEAFNOSUPPORT);
        return INVALID_SOCKET;
    }
    if (af != AF_INET and af != AF_UNSPEC) {
        setError(WSAEAFNOSUPPORT);
        return INVALID_SOCKET;
    }
    const zk: u32 = switch (kind) {
        SOCK_STREAM => abi.SocketType.stream,
        SOCK_DGRAM => abi.SocketType.datagram,
        else => {
            setError(WSAESOCKTNOSUPPORT);
            return INVALID_SOCKET;
        },
    };
    if (proto != 0 and proto != IPPROTO_TCP and proto != IPPROTO_UDP) {
        setError(WSAEPROTONOSUPPORT);
        return INVALID_SOCKET;
    }
    const h = net().socket(zk);
    if (h < 0) {
        _ = failed();
        return INVALID_SOCKET;
    }
    return @intCast(h);
}

fn WSASocketW(af: i32, kind: i32, proto: i32, _: ?*anyopaque, _: u32, _: u32) callconv(cc) SOCKET {
    return socket(af, kind, proto);
}

fn WSASocketA(af: i32, kind: i32, proto: i32, _: ?*anyopaque, _: u32, _: u32) callconv(cc) SOCKET {
    return socket(af, kind, proto);
}

pub fn closesocket(sk: SOCKET) callconv(cc) i32 {
    // an AcceptEx socket: the connection and the socket it was:
    if (dropAlias(sk)) |h| {
        sel.forget(sk);
        zdos.table().files.close(h);
        if (sk <= std.math.maxInt(i32)) zdos.table().files.close(@intCast(sk));
        return 0;
    }
    const h = handleOf(sk);
    if (h < 0) {
        setError(WSAENOTSOCK);
        return SOCKET_ERROR;
    }
    sel.forget(sk);
    zdos.table().files.close(h);
    return 0;
}

fn bind(sk: SOCKET, sa: ?*const anyopaque, len: i32) callconv(cc) i32 {
    const n = toNet(sa, len) orelse {
        setError(WSAEFAULT);
        return SOCKET_ERROR;
    };
    return if (net().bind(handleOf(sk), &n)) 0 else failed();
}

pub fn listen(sk: SOCKET, backlog: i32) callconv(cc) i32 {
    if (!net().listen(handleOf(sk), @intCast(@max(backlog, 1)))) return failed();
    sel.listening(sk);
    return 0;
}

pub fn accept(sk: SOCKET, sa: ?*anyopaque, len: ?*i32) callconv(cc) SOCKET {
    var peer: abi.NetAddress = .{};
    const h = net().accept(handleOf(sk), &peer);
    sel.rearm(sk, sel.FD_ACCEPT);
    if (h < 0) {
        _ = failed();
        return INVALID_SOCKET;
    }
    fromNet(peer, sa, len);
    return @intCast(h);
}

pub fn connect(sk: SOCKET, sa: ?*const anyopaque, len: i32) callconv(cc) i32 {
    const n = toNet(sa, len) orelse {
        setError(WSAEFAULT);
        return SOCKET_ERROR;
    };
    if (net().connect(handleOf(sk), &n)) return 0;
    const r = failed();
    // non-blocking: FD_CONNECT once it's done:
    if (WSAGetLastError() == WSAEWOULDBLOCK) sel.connecting(sk);
    return r;
}

pub fn shutdown(sk: SOCKET, how: i32) callconv(cc) i32 {
    return if (net().shutdown(handleOf(sk), @intCast(std.math.clamp(how, 0, 2)))) 0 else failed();
}

const MSG_OOB = 0x1;
const MSG_PEEK = 0x2;
const MSG_WAITALL = 0x8;

pub fn send(sk: SOCKET, buf: ?[*]const u8, len: i32, _: i32) callconv(cc) i32 {
    const b = buf orelse return if (len == 0) 0 else failedWith(WSAEFAULT);
    const n = net().send(handleOf(sk), b, @intCast(@max(len, 0)), abi.SocketFlags.no_signal);
    return if (n < 0) sendFailed(sk) else @intCast(n);
}

// A send that would block: FD_WRITE again once it can
fn sendFailed(sk: SOCKET) i32 {
    const r = failed();
    if (WSAGetLastError() == WSAEWOULDBLOCK) sel.rearm(sk, sel.FD_WRITE);
    return r;
}

pub fn failedWith(code: u32) i32 {
    setError(code);
    return SOCKET_ERROR;
}

// A receive's failure: ZDOS's would_block on a blocking socket is
// SO_RCVTIMEO run out, Windows' WSAETIMEDOUT
fn recvFailed(sk: SOCKET) i32 {
    const e = zdos.lastErrorCode();
    if (e == .would_block) {
        var nb: u32 = 0;
        if (net().get_option(handleOf(sk), abi.SocketOption.nonblocking, &nb) and nb == 0) return failedWith(WSAETIMEDOUT);
    }
    setError(wsaOf(e));
    return SOCKET_ERROR;
}

pub fn recv(sk: SOCKET, buf: ?[*]u8, len: i32, flags: i32) callconv(cc) i32 {
    defer sel.rearm(sk, sel.FD_READ);
    const b = buf orelse return failedWith(WSAEFAULT);
    if (flags & MSG_OOB != 0) return failedWith(WSAEOPNOTSUPP);
    const zf: u32 = if (flags & MSG_PEEK != 0) abi.SocketFlags.peek else 0;
    const want: usize = @intCast(@max(len, 0));
    var got: usize = 0;
    while (true) {
        const n = net().recv(handleOf(sk), b + got, want - got, zf);
        if (n < 0) return if (got > 0) @intCast(got) else recvFailed(sk);
        got += @intCast(n);
        // MSG_WAITALL: until it's all there (or the peer closed):
        if (flags & MSG_WAITALL == 0 or n == 0 or got >= want or zf != 0) break;
    }
    return @intCast(got);
}

pub fn sendto(sk: SOCKET, buf: ?[*]const u8, len: i32, flags: i32, sa: ?*const anyopaque, salen: i32) callconv(cc) i32 {
    if (sa == null) return send(sk, buf, len, flags);
    const to = toNet(sa, salen) orelse return failedWith(WSAEFAULT);
    const b = buf orelse return failedWith(WSAEFAULT);
    const n = net().send_to(handleOf(sk), b, @intCast(@max(len, 0)), 0, &to);
    return if (n < 0) sendFailed(sk) else @intCast(n);
}

pub fn recvfrom(sk: SOCKET, buf: ?[*]u8, len: i32, flags: i32, sa: ?*anyopaque, salen: ?*i32) callconv(cc) i32 {
    defer sel.rearm(sk, sel.FD_READ);
    const b = buf orelse return failedWith(WSAEFAULT);
    var from: abi.NetAddress = .{};
    const zf: u32 = if (flags & MSG_PEEK != 0) abi.SocketFlags.peek else 0;
    const n = net().recv_from(handleOf(sk), b, @intCast(@max(len, 0)), zf, &from);
    if (n < 0) return recvFailed(sk);
    fromNet(from, sa, salen);
    return @intCast(n);
}

pub fn getsockname(sk: SOCKET, sa: ?*anyopaque, len: ?*i32) callconv(cc) i32 {
    var n: abi.NetAddress = .{};
    if (!net().address(handleOf(sk), false, &n)) return failed();
    fromNet(n, sa, len);
    return 0;
}

pub fn getpeername(sk: SOCKET, sa: ?*anyopaque, len: ?*i32) callconv(cc) i32 {
    var n: abi.NetAddress = .{};
    if (!net().address(handleOf(sk), true, &n)) return failed();
    fromNet(n, sa, len);
    return 0;
}

// OPTIONS

const SOL_SOCKET = 0xFFFF;
const SO_DEBUG = 0x0001;
const SO_REUSEADDR = 0x0004;
const SO_KEEPALIVE = 0x0008;
const SO_BROADCAST = 0x0020;
const SO_LINGER = 0x0080;
const SO_SNDBUF = 0x1001;
const SO_RCVBUF = 0x1002;
const SO_SNDTIMEO = 0x1005;
const SO_RCVTIMEO = 0x1006;
const SO_ERROR = 0x1007;
const SO_TYPE = 0x1008;
const SO_EXCLUSIVEADDRUSE: i32 = ~@as(i32, SO_REUSEADDR);
const TCP_NODELAY = 1;
const IP_TTL = 4;

fn optionValue(val: ?[*]const u8, len: i32) u32 {
    const v = val orelse return 0;
    if (len >= 4) return std.mem.readInt(u32, v[0..4], .little);
    if (len >= 1) return v[0];
    return 0;
}

fn setsockopt(sk: SOCKET, level: i32, opt: i32, val: ?[*]const u8, len: i32) callconv(cc) i32 {
    const v = optionValue(val, len);
    const h = handleOf(sk);
    const zo: ?u32 = switch (level) {
        SOL_SOCKET => switch (opt) {
            SO_REUSEADDR => abi.SocketOption.reuse_address,
            SO_KEEPALIVE => abi.SocketOption.keepalive,
            SO_BROADCAST => abi.SocketOption.broadcast,
            SO_RCVTIMEO => abi.SocketOption.recv_timeout,
            SO_SNDTIMEO => abi.SocketOption.send_timeout,
            else => null, // sizes, linger, debug: taken, nothing to do
        },
        IPPROTO_TCP => if (opt == TCP_NODELAY) abi.SocketOption.no_delay else null,
        0 => if (opt == IP_TTL) abi.SocketOption.ttl else null,
        else => null,
    };
    const o = zo orelse return 0;
    return if (net().set_option(h, o, v)) 0 else failed();
}

fn getsockopt(sk: SOCKET, level: i32, opt: i32, val: ?[*]u8, len: ?*i32) callconv(cc) i32 {
    const v = val orelse return failedWith(WSAEFAULT);
    const l = len orelse return failedWith(WSAEFAULT);
    if (l.* < 4) return failedWith(WSAEFAULT);
    const h = handleOf(sk);
    var out: u32 = 0;
    if (level == SOL_SOCKET) switch (opt) {
        SO_ERROR => {
            var e: u32 = 0;
            if (!net().get_option(h, abi.SocketOption.pending_error, &e)) return failed();
            out = if (e == 0) 0 else wsaOf(@enumFromInt(e));
        },
        SO_TYPE => {
            var t: u32 = 0;
            if (!net().get_option(h, abi.SocketOption.socket_type, &t)) return failed();
            out = if (t == abi.SocketType.datagram) SOCK_DGRAM else SOCK_STREAM;
        },
        SO_SNDBUF, SO_RCVBUF => out = 65536,
        SO_RCVTIMEO => _ = net().get_option(h, abi.SocketOption.recv_timeout, &out),
        SO_SNDTIMEO => _ = net().get_option(h, abi.SocketOption.send_timeout, &out),
        SO_REUSEADDR => _ = net().get_option(h, abi.SocketOption.reuse_address, &out),
        SO_KEEPALIVE => _ = net().get_option(h, abi.SocketOption.keepalive, &out),
        SO_BROADCAST => _ = net().get_option(h, abi.SocketOption.broadcast, &out),
        else => {},
    } else if (level == IPPROTO_TCP and opt == TCP_NODELAY) {
        _ = net().get_option(h, abi.SocketOption.no_delay, &out);
    } else if (level == 0 and opt == IP_TTL) {
        _ = net().get_option(h, abi.SocketOption.ttl, &out);
    }
    std.mem.writeInt(u32, v[0..4], out, .little);
    l.* = 4;
    return 0;
}

const FIONBIO: u32 = 0x8004667E;
const FIONREAD: u32 = 0x4004667F;

var peek_buf: [16384]u8 = undefined;

pub fn ioctlsocket(sk: SOCKET, cmd: i32, arg: ?*u32) callconv(cc) i32 {
    const p = arg orelse return failedWith(WSAEFAULT);
    const h = handleOf(sk);
    switch (@as(u32, @bitCast(cmd))) {
        FIONBIO => return if (net().set_option(h, abi.SocketOption.nonblocking, @intFromBool(p.* != 0))) 0 else failed(),
        FIONREAD => {
            // what a peek without waiting finds (up to its buffer):
            const n = net().recv(h, &peek_buf, peek_buf.len, abi.SocketFlags.peek | abi.SocketFlags.dont_wait);
            p.* = if (n > 0) @intCast(n) else 0;
            return 0;
        },
        else => return failedWith(WSAEINVAL),
    }
}

// WAITING: select and WSAPoll on ZDOS's poll

fn pollMs(t: ?*const s.TIMEVAL) i32 {
    const tv = t orelse return -1;
    return @intCast(@as(i64, tv.tv_sec) * 1000 + @divTrunc(tv.tv_usec + 999, 1000));
}

fn select(_: i32, rd: ?*s.FD_SET, wr: ?*s.FD_SET, ex: ?*s.FD_SET, t: ?*const s.TIMEVAL) callconv(cc) i32 {
    var fds: [192]abi.PollFd = undefined;
    var n: usize = 0;
    const sets = [_]?*s.FD_SET{ rd, wr, ex };
    const bits = [_]u16{ abi.Poll.in, abi.Poll.out, abi.Poll.err };
    for (sets, bits) |set, b| if (set) |st| for (st.fd_array[0..@min(st.fd_count, 64)]) |sk| {
        // one entry per socket, events together:
        const h = handleOf(sk);
        const at = for (fds[0..n], 0..) |f, i| {
            if (f.handle == h) break i;
        } else blk: {
            if (n == fds.len) break :blk null;
            fds[n] = .{ .handle = h, .events = 0 };
            n += 1;
            break :blk n - 1;
        };
        if (at) |i| fds[i].events |= b;
    };
    if (n == 0) {
        const ms = pollMs(t);
        if (ms > 0) K().Sleep(@intCast(ms));
        return 0;
    }
    const r = zdos.table().files.poll(&fds, @intCast(n), pollMs(t));
    if (r < 0) return failed();
    var total: i32 = 0;
    for (sets, bits) |set, b| if (set) |st| {
        var kept: u32 = 0;
        for (st.fd_array[0..@min(st.fd_count, 64)]) |sk| {
            const h = handleOf(sk);
            const hit = for (fds[0..n]) |f| {
                if (f.handle == h) break f.revents & (b | abi.Poll.err | abi.Poll.hup) != 0 and (b != abi.Poll.err or f.revents & abi.Poll.err != 0);
            } else false;
            if (hit) {
                st.fd_array[kept] = sk;
                kept += 1;
            }
        }
        st.fd_count = kept;
        total += @intCast(kept);
    };
    return total;
}

fn __WSAFDIsSet(sk: SOCKET, set: ?*s.FD_SET) callconv(cc) i32 {
    const st = set orelse return 0;
    for (st.fd_array[0..@min(st.fd_count, 64)]) |x| if (x == sk) return 1;
    return 0;
}

const POLLRDNORM = 0x0100;
const POLLRDBAND = 0x0200;
const POLLWRNORM = 0x0010;
const POLLERR = 0x0001;
const POLLHUP = 0x0002;
const POLLNVAL = 0x0004;

fn WSAPoll(fds: ?[*]s.WSAPOLLFD, n: u32, timeout: i32) callconv(cc) i32 {
    const f = fds orelse return failedWith(WSAEFAULT);
    var z: [128]abi.PollFd = undefined;
    const count = @min(n, z.len);
    for (f[0..count], 0..) |p, i| {
        var ev: u16 = 0;
        if (p.events & (POLLRDNORM | POLLRDBAND) != 0) ev |= abi.Poll.in;
        if (p.events & POLLWRNORM != 0) ev |= abi.Poll.out;
        z[i] = .{ .handle = handleOf(p.fd), .events = ev };
    }
    const r = zdos.table().files.poll(&z, @intCast(count), timeout);
    if (r < 0) return failed();
    var ready: i32 = 0;
    for (f[0..count], 0..) |*p, i| {
        var re: i16 = 0;
        if (z[i].revents & abi.Poll.in != 0) re |= POLLRDNORM;
        if (z[i].revents & abi.Poll.out != 0) re |= POLLWRNORM;
        if (z[i].revents & abi.Poll.err != 0) re |= POLLERR;
        if (z[i].revents & abi.Poll.hup != 0) re |= POLLHUP;
        if (z[i].revents & abi.Poll.nval != 0) re |= POLLNVAL;
        p.revents = re & (p.events | POLLERR | POLLHUP | POLLNVAL);
        if (p.revents != 0) ready += 1;
    }
    return ready;
}

// WSASend, WSARecv: buffers in turn, done at once (an OVERLAPPED
// completed before the call returns)

fn WSASend(sk: SOCKET, bufs: ?[*]const s.WSABUF, n: u32, sent: ?*u32, flags: u32, overlapped: ?*anyopaque, routine: ?*anyopaque) callconv(cc) i32 {
    if (overlapped != null) {
        var got: u32 = 0;
        const r = WSASend(sk, bufs, n, &got, flags, null, null);
        if (sent) |p| p.* = got;
        return ext.complete(r, got, 0, overlapped, routine);
    }
    const b = bufs orelse return failedWith(WSAEFAULT);
    var total: u32 = 0;
    for (b[0..n]) |x| {
        const r = send(sk, x.buf, @intCast(x.len), @bitCast(flags));
        if (r < 0) return SOCKET_ERROR;
        total += @intCast(r);
    }
    if (sent) |p| p.* = total;
    return 0;
}

fn WSARecv(sk: SOCKET, bufs: ?[*]s.WSABUF, n: u32, got: ?*u32, flags: ?*u32, overlapped: ?*anyopaque, routine: ?*anyopaque) callconv(cc) i32 {
    if (overlapped != null) {
        var g: u32 = 0;
        const r = WSARecv(sk, bufs, n, &g, flags, null, null);
        if (got) |p| p.* = g;
        return ext.complete(r, g, 0, overlapped, routine);
    }
    const b = bufs orelse return failedWith(WSAEFAULT);
    const fl: i32 = if (flags) |p| @bitCast(p.*) else 0;
    var total: u32 = 0;
    for (b[0..n]) |x| {
        const r = recv(sk, x.buf, @intCast(x.len), fl);
        if (r < 0) {
            if (total > 0) break;
            return SOCKET_ERROR;
        }
        total += @intCast(r);
        if (r < x.len) break;
    }
    if (got) |p| p.* = total;
    if (flags) |p| p.* = 0;
    return 0;
}

const WSAIoctl = older.WSAIoctl;

const WSAEventSelect = sel.WSAEventSelect;
const WSAAsyncSelect = sel.WSAAsyncSelect;
const WSAEnumNetworkEvents = sel.WSAEnumNetworkEvents;
const WSACreateEvent = sel.WSACreateEvent;
const WSACloseEvent = sel.WSACloseEvent;
const WSASetEvent = sel.WSASetEvent;
const WSAResetEvent = sel.WSAResetEvent;
const WSAWaitForMultipleEvents = sel.WSAWaitForMultipleEvents;

// NAMES AND ADDRESSES

pub fn htons(v: u16) callconv(cc) u16 {
    return std.mem.nativeToBig(u16, v);
}

pub fn ntohs(v: u16) callconv(cc) u16 {
    return std.mem.bigToNative(u16, v);
}

pub fn htonl(v: u32) callconv(cc) u32 {
    return std.mem.nativeToBig(u32, v);
}

pub fn ntohl(v: u32) callconv(cc) u32 {
    return std.mem.bigToNative(u32, v);
}

const INADDR_NONE: u32 = 0xFFFFFFFF;

// "a.b.c.d" as an in_addr (network order: the bytes as written)
fn inet_addr(cp: ?[*:0]const u8) callconv(cc) u32 {
    const t = std.mem.span(cp orelse return INADDR_NONE);
    const ip = zdos.net.parseAddress(t) orelse return INADDR_NONE;
    return @bitCast(ip);
}

var ntoa_buf: [16:0]u8 = undefined;

fn inet_ntoa(in: u32) callconv(cc) [*:0]const u8 {
    const b: [4]u8 = @bitCast(in);
    const t = std.fmt.bufPrint(&ntoa_buf, "{d}.{d}.{d}.{d}", .{ b[0], b[1], b[2], b[3] }) catch "";
    ntoa_buf[t.len] = 0;
    return &ntoa_buf;
}

// IPv6 AS TEXT (inet_pton, inet_ntop): as Windows', though ZDOS's
// sockets are IPv4's (programs ask whether a name is an address)

// "2001:db8::1", "::ffff:1.2.3.4": 16 bytes, or null
fn parse6(text: []const u8) ?[16]u8 {
    var groups: [8]u16 = @splat(0);
    var n: usize = 0; // groups read
    var gap: ?usize = null; // where "::" stands
    var i: usize = 0;
    if (std.mem.startsWith(u8, text, "::")) {
        gap = 0;
        i = 2;
    }
    while (i < text.len) {
        if (n == 8) return null;
        // a dotted IPv4 tail (the last group): two groups
        const rest = text[i..];
        if (std.mem.indexOfScalar(u8, rest, ':') == null and std.mem.indexOfScalar(u8, rest, '.') != null) {
            if (n > 6) return null;
            const ip = zdos.net.parseAddress(rest) orelse return null;
            groups[n] = @as(u16, ip[0]) << 8 | ip[1];
            groups[n + 1] = @as(u16, ip[2]) << 8 | ip[3];
            n += 2;
            i = text.len;
            break;
        }
        const end = std.mem.indexOfScalarPos(u8, text, i, ':') orelse text.len;
        if (end == i or end - i > 4) return null;
        groups[n] = std.fmt.parseInt(u16, text[i..end], 16) catch return null;
        n += 1;
        i = end;
        if (i == text.len) break;
        i += 1; // the ':'
        if (i < text.len and text[i] == ':') {
            if (gap != null) return null;
            gap = n;
            i += 1;
        } else if (i == text.len) return null; // a ':' at the end
    }
    if (gap) |g| {
        if (n == 8) return null;
        const tail = n - g;
        std.mem.copyBackwards(u16, groups[8 - tail ..], groups[g..n]);
        @memset(groups[g .. 8 - tail], 0);
    } else if (n != 8) return null;
    var out: [16]u8 = undefined;
    for (groups, 0..) |v, k| {
        out[k * 2] = @truncate(v >> 8);
        out[k * 2 + 1] = @truncate(v);
    }
    return out;
}

// RFC 5952's form: lower case, the longest run of 2+ zero groups as
// "::"
fn format6(b: *const [16]u8, out: []u8) ?[]const u8 {
    var groups: [8]u16 = undefined;
    for (&groups, 0..) |*v, k| v.* = @as(u16, b[k * 2]) << 8 | b[k * 2 + 1];
    var best: usize = 0;
    var best_len: usize = 0;
    var k: usize = 0;
    while (k < 8) {
        if (groups[k] != 0) {
            k += 1;
            continue;
        }
        var e = k;
        while (e < 8 and groups[e] == 0) e += 1;
        if (e - k > best_len) {
            best = k;
            best_len = e - k;
        }
        k = e;
    }
    if (best_len < 2) best_len = 0;
    var fbs = std.io.fixedBufferStream(out);
    const wr = fbs.writer();
    k = 0;
    while (k < 8) {
        if (best_len > 0 and k == best) {
            wr.writeAll(if (k == 0) "::" else ":") catch return null;
            k += best_len;
            continue;
        }
        wr.print("{x}", .{groups[k]}) catch return null;
        k += 1;
        if (k < 8) wr.writeAll(":") catch return null;
    }
    return fbs.getWritten();
}

fn inet_pton(af: i32, src: ?[*:0]const u8, dst: ?*anyopaque) callconv(cc) i32 {
    const text = std.mem.span(src orelse return 0);
    if (af == AF_INET6) {
        const b = parse6(text) orelse return 0;
        @as(*align(1) [16]u8, @ptrCast(dst orelse return 0)).* = b;
        return 1;
    }
    if (af != AF_INET) {
        setError(WSAEAFNOSUPPORT);
        return -1;
    }
    const ip = zdos.net.parseAddress(text) orelse return 0;
    @as(*align(1) [4]u8, @ptrCast(dst orelse return 0)).* = ip;
    return 1;
}

fn inet_ntop(af: i32, src: ?*const anyopaque, out: ?[*]u8, size: usize) callconv(cc) ?[*:0]const u8 {
    if (af == AF_INET6) {
        var tmp6: [48]u8 = undefined;
        const t = format6(@ptrCast(src orelse return null), &tmp6) orelse return null;
        const o = out orelse return null;
        if (t.len + 1 > size) {
            setError(WSAEINVAL);
            return null;
        }
        @memcpy(o[0..t.len], t);
        o[t.len] = 0;
        return @ptrCast(o);
    }
    if (af != AF_INET) {
        setError(WSAEAFNOSUPPORT);
        return null;
    }
    const b: *align(1) const [4]u8 = @ptrCast(src orelse return null);
    const o = out orelse return null;
    var tmp: [16]u8 = undefined;
    const t = std.fmt.bufPrint(&tmp, "{d}.{d}.{d}.{d}", .{ b[0], b[1], b[2], b[3] }) catch return null;
    if (t.len + 1 > size) {
        setError(WSAEINVAL);
        return null;
    }
    @memcpy(o[0..t.len], t);
    o[t.len] = 0;
    return @ptrCast(o);
}

fn InetPtonW(af: i32, src: ?[*:0]const u16, dst: ?*anyopaque) callconv(cc) i32 {
    var buf: [64]u8 = undefined;
    const t = w.fromWide(src orelse return 0, -1, buf[0..63]);
    buf[t.len] = 0;
    return inet_pton(af, @ptrCast(&buf), dst);
}

fn InetNtopW(af: i32, src: ?*const anyopaque, out: ?[*]u16, size: usize) callconv(cc) ?[*:0]const u16 {
    var buf: [64]u8 = undefined;
    const r = inet_ntop(af, src, &buf, buf.len) orelse return null;
    const o = out orelse return null;
    const t = std.mem.span(r);
    if (t.len + 1 > size) return null;
    for (t, 0..) |c, i| o[i] = c;
    o[t.len] = 0;
    return @ptrCast(o);
}

pub fn hostName(buf: []u8) []const u8 {
    if (zdos.getVar("COMPUTERNAME", buf)) |v| return v;
    if (zdos.getVar("HOSTNAME", buf)) |v| return v;
    @memcpy(buf[0..4], "zdos");
    return buf[0..4];
}

fn gethostname(out: ?[*]u8, n: i32) callconv(cc) i32 {
    const o = out orelse return failedWith(WSAEFAULT);
    var buf: [64]u8 = undefined;
    const name = hostName(&buf);
    if (n <= name.len) return failedWith(WSAEFAULT);
    @memcpy(o[0..name.len], name);
    o[name.len] = 0;
    return 0;
}

fn GetHostNameW(out: ?[*]u16, n: i32) callconv(cc) i32 {
    const o = out orelse return failedWith(WSAEFAULT);
    var buf: [64]u8 = undefined;
    const name = hostName(&buf);
    if (n <= name.len) return failedWith(WSAEFAULT);
    for (name, 0..) |c, i| o[i] = c;
    o[name.len] = 0;
    return 0;
}

// A name's address: "a.b.c.d" as it is, localhost, else ZDOS's DNS
pub fn lookup(name: []const u8) ?[4]u8 {
    if (zdos.net.parseAddress(name)) |ip| return ip;
    if (std.ascii.eqlIgnoreCase(name, "localhost")) return .{ 127, 0, 0, 1 };
    return zdos.net.resolve(name) catch null;
}

// gethostbyname's: one per program, as Windows' per thread
var host_name: [256:0]u8 = undefined;
var host_addr: [4]u8 = undefined;
var host_list: [2]?[*]u8 = undefined;
var host_aliases: [1]?[*:0]u8 = .{null};
var host: s.HOSTENT = undefined;

pub fn gethostbyname(name: ?[*:0]const u8) callconv(cc) ?*s.HOSTENT {
    const t = std.mem.span(name orelse return null);
    const ip = lookup(t) orelse {
        setError(WSAHOST_NOT_FOUND);
        return null;
    };
    const k = @min(t.len, host_name.len - 1);
    @memcpy(host_name[0..k], t[0..k]);
    host_name[k] = 0;
    host_addr = ip;
    host_list = .{ &host_addr, null };
    host = .{ .h_name = &host_name, .h_aliases = &host_aliases, .h_addrtype = AF_INET, .h_length = 4, .h_addr_list = &host_list };
    return &host;
}

// No reverse lookups: names for the loopback and this machine only
pub fn gethostbyaddr(addr: ?*const anyopaque, len: i32, kind: i32) callconv(cc) ?*s.HOSTENT {
    const p: [*]const u8 = @ptrCast(addr orelse {
        setError(WSAEFAULT);
        return null;
    });
    if (len < 4 or kind != AF_INET) {
        setError(WSAEFAULT);
        return null;
    }
    const ip = p[0..4].*;
    var nb: [256]u8 = undefined;
    const me = hostName(&nb);
    const name: []const u8 = if (ip[0] == 127) "localhost" else if (lookup(me)) |mine| (if (std.mem.eql(u8, &mine, &ip)) me else "") else "";
    if (name.len == 0) {
        setError(WSAHOST_NOT_FOUND);
        return null;
    }
    const k = @min(name.len, host_name.len - 1);
    @memcpy(host_name[0..k], name[0..k]);
    host_name[k] = 0;
    host_addr = ip;
    host_list = .{ &host_addr, null };
    host = .{ .h_name = &host_name, .h_aliases = &host_aliases, .h_addrtype = AF_INET, .h_length = 4, .h_addr_list = &host_list };
    return &host;
}

const services = [_]struct { name: []const u8, port: u16 }{
    .{ .name = "ftp", .port = 21 },     .{ .name = "ssh", .port = 22 },    .{ .name = "telnet", .port = 23 },
    .{ .name = "smtp", .port = 25 },    .{ .name = "domain", .port = 53 }, .{ .name = "http", .port = 80 },
    .{ .name = "pop3", .port = 110 },   .{ .name = "ntp", .port = 123 },   .{ .name = "imap", .port = 143 },
    .{ .name = "https", .port = 443 },  .{ .name = "imaps", .port = 993 }, .{ .name = "pop3s", .port = 995 },
};

fn portOf(service: []const u8) ?u16 {
    if (service.len == 0) return 0;
    if (std.fmt.parseInt(u16, service, 10)) |p| return p else |_| {}
    for (services) |sv| if (std.ascii.eqlIgnoreCase(sv.name, service)) return sv.port;
    return null;
}

const AI_PASSIVE = 0x1;
const AI_CANONNAME = 0x2;
const AI_NUMERICHOST = 0x4;
const EAI_NONAME: i32 = WSAHOST_NOT_FOUND;
const EAI_SERVICE: i32 = WSATYPE_NOT_FOUND;
const EAI_FAMILY: i32 = WSAEAFNOSUPPORT;

// One block: the record, its address, its canonical name
pub fn AddrBlock(comptime Info: type, comptime C: type) type {
    return extern struct { info: Info, addr: s.SOCKADDR_IN, name: [256]C };
}

pub fn resolveInfo(comptime Info: type, comptime C: type, node: []const u8, has_node: bool, service: []const u8, hints: ?*const Info, out: *?*Info) i32 {
    out.* = null;
    var family: i32 = AF_UNSPEC;
    var kind: i32 = SOCK_STREAM;
    var proto: i32 = 0;
    var flags: i32 = 0;
    if (hints) |h| {
        family = h.ai_family;
        if (h.ai_socktype != 0) kind = h.ai_socktype;
        proto = h.ai_protocol;
        flags = h.ai_flags;
    }
    if (family != AF_UNSPEC and family != AF_INET) return EAI_FAMILY;
    const port = portOf(service) orelse return EAI_SERVICE;
    var ip: [4]u8 = undefined;
    if (!has_node) {
        ip = if (flags & AI_PASSIVE != 0) .{ 0, 0, 0, 0 } else .{ 127, 0, 0, 1 };
    } else if (flags & AI_NUMERICHOST != 0) {
        ip = zdos.net.parseAddress(node) orelse return EAI_NONAME;
    } else ip = lookup(node) orelse return EAI_NONAME;
    const B = AddrBlock(Info, C);
    const b = a.create(B) catch return WSAENOBUFS;
    b.addr = .{ .sin_family = AF_INET, .sin_port = std.mem.nativeToBig(u16, port), .sin_addr = ip };
    const nk = @min(node.len, b.name.len - 1);
    for (node[0..nk], 0..) |c, i| b.name[i] = c;
    b.name[nk] = 0;
    b.info = .{
        .ai_flags = flags,
        .ai_family = AF_INET,
        .ai_socktype = kind,
        .ai_protocol = if (proto != 0) proto else if (kind == SOCK_DGRAM) IPPROTO_UDP else IPPROTO_TCP,
        .ai_addrlen = @sizeOf(s.SOCKADDR_IN),
        .ai_canonname = if (flags & AI_CANONNAME != 0 and has_node) @ptrCast(&b.name) else null,
        .ai_addr = &b.addr,
        .ai_next = null,
    };
    out.* = &b.info;
    return 0;
}

fn getaddrinfo(node: ?[*:0]const u8, service: ?[*:0]const u8, hints: ?*const s.ADDRINFOA, res: ?*?*s.ADDRINFOA) callconv(cc) i32 {
    const r = res orelse return WSAEINVAL;
    if (node == null and service == null) return EAI_NONAME;
    const n = if (node) |p| std.mem.span(p) else "";
    const sv = if (service) |p| std.mem.span(p) else "";
    return resolveInfo(s.ADDRINFOA, u8, n, node != null, sv, hints, r);
}

fn GetAddrInfoW(node: ?[*:0]const u16, service: ?[*:0]const u16, hints: ?*const s.ADDRINFOW, res: ?*?*s.ADDRINFOW) callconv(cc) i32 {
    const r = res orelse return WSAEINVAL;
    if (node == null and service == null) return EAI_NONAME;
    var nb: [256]u8 = undefined;
    var sb: [64]u8 = undefined;
    const n = if (node) |p| w.fromWide(p, -1, &nb) else "";
    const sv = if (service) |p| w.fromWide(p, -1, &sb) else "";
    return resolveInfo(s.ADDRINFOW, u16, n, node != null, sv, hints, r);
}

fn freeaddrinfo(info: ?*s.ADDRINFOA) callconv(cc) void {
    var p = info;
    while (p) |x| {
        p = x.ai_next;
        a.destroy(@as(*AddrBlock(s.ADDRINFOA, u8), @ptrCast(x)));
    }
}

fn FreeAddrInfoW(info: ?*s.ADDRINFOW) callconv(cc) void {
    var p = info;
    while (p) |x| {
        p = x.ai_next;
        a.destroy(@as(*AddrBlock(s.ADDRINFOW, u16), @ptrCast(x)));
    }
}

// Numbers only (no reverse lookups here)
fn getnameinfo(sa: ?*const anyopaque, len: i32, host_out: ?[*]u8, hlen: u32, serv: ?[*]u8, slen: u32, _: i32) callconv(cc) i32 {
    const n = toNet(sa, len) orelse return EAI_FAMILY;
    if (host_out) |h| {
        var tmp: [16]u8 = undefined;
        const t = std.fmt.bufPrint(&tmp, "{d}.{d}.{d}.{d}", .{ n.addr[0], n.addr[1], n.addr[2], n.addr[3] }) catch return EAI_NONAME;
        if (t.len + 1 > hlen) return WSAEFAULT;
        @memcpy(h[0..t.len], t);
        h[t.len] = 0;
    }
    if (serv) |sp| {
        var tmp: [8]u8 = undefined;
        const t = std.fmt.bufPrint(&tmp, "{d}", .{n.port}) catch return EAI_NONAME;
        if (t.len + 1 > slen) return WSAEFAULT;
        @memcpy(sp[0..t.len], t);
        sp[t.len] = 0;
    }
    return 0;
}

fn GetNameInfoW(sa: ?*const anyopaque, len: i32, host_out: ?[*]u16, hlen: u32, serv: ?[*]u16, slen: u32, flags: i32) callconv(cc) i32 {
    var hb: [64]u8 = undefined;
    var sb: [16]u8 = undefined;
    const r = getnameinfo(sa, len, if (host_out != null) &hb else null, hb.len, if (serv != null) &sb else null, sb.len, flags);
    if (r != 0) return r;
    if (host_out) |h| {
        const t = std.mem.sliceTo(&hb, 0);
        if (t.len + 1 > hlen) return WSAEFAULT;
        for (t, 0..) |c, i| h[i] = c;
        h[t.len] = 0;
    }
    if (serv) |sp| {
        const t = std.mem.sliceTo(&sb, 0);
        if (t.len + 1 > slen) return WSAEFAULT;
        for (t, 0..) |c, i| sp[i] = c;
        sp[t.len] = 0;
    }
    return 0;
}

// servent and protoent: Windows' layouts differ by width (64-bit:
// the protocol's name before the port)
var serv_name: [16:0]u8 = undefined;
var serv_proto: [8:0]u8 = undefined;
var serv_aliases: [1]?[*:0]u8 = .{null};
var serv_rec: [4]usize = undefined;

fn servent(name: []const u8, port: u16, proto: []const u8) *anyopaque {
    const nk = @min(name.len, serv_name.len - 1);
    @memcpy(serv_name[0..nk], name[0..nk]);
    serv_name[nk] = 0;
    const pk = @min(proto.len, serv_proto.len - 1);
    @memcpy(serv_proto[0..pk], proto[0..pk]);
    serv_proto[pk] = 0;
    serv_rec[0] = @intFromPtr(&serv_name);
    serv_rec[1] = @intFromPtr(&serv_aliases);
    const p = std.mem.nativeToBig(u16, port);
    if (@sizeOf(usize) == 8) {
        serv_rec[2] = @intFromPtr(&serv_proto);
        serv_rec[3] = p;
    } else {
        serv_rec[2] = p;
        serv_rec[3] = @intFromPtr(&serv_proto);
    }
    return &serv_rec;
}

pub fn getservbyname(name: ?[*:0]const u8, proto: ?[*:0]const u8) callconv(cc) ?*anyopaque {
    const n = std.mem.span(name orelse return null);
    for (services) |sv| if (std.ascii.eqlIgnoreCase(sv.name, n)) return servent(sv.name, sv.port, if (proto) |p| std.mem.span(p) else "tcp");
    setError(WSATYPE_NOT_FOUND);
    return null;
}

pub fn getservbyport(port: i32, proto: ?[*:0]const u8) callconv(cc) ?*anyopaque {
    const p = std.mem.bigToNative(u16, @truncate(@as(u32, @bitCast(port))));
    for (services) |sv| if (sv.port == p) return servent(sv.name, sv.port, if (proto) |x| std.mem.span(x) else "tcp");
    setError(WSATYPE_NOT_FOUND);
    return null;
}

var proto_name: [8:0]u8 = undefined;
var proto_aliases: [1]?[*:0]u8 = .{null};
var proto_rec: [3]usize = undefined;

pub fn getprotobyname(name: ?[*:0]const u8) callconv(cc) ?*anyopaque {
    const n = std.mem.span(name orelse return null);
    const num: usize = if (std.ascii.eqlIgnoreCase(n, "tcp")) IPPROTO_TCP else if (std.ascii.eqlIgnoreCase(n, "udp")) IPPROTO_UDP else if (std.ascii.eqlIgnoreCase(n, "ip")) 0 else {
        setError(WSATYPE_NOT_FOUND);
        return null;
    };
    const k = @min(n.len, proto_name.len - 1);
    @memcpy(proto_name[0..k], n[0..k]);
    proto_name[k] = 0;
    proto_rec = .{ @intFromPtr(&proto_name), @intFromPtr(&proto_aliases), num };
    return &proto_rec;
}

pub fn getprotobynumber(num: i32) callconv(cc) ?*anyopaque {
    const name: [:0]const u8 = switch (num) {
        0 => "ip",
        1 => "icmp",
        IPPROTO_TCP => "tcp",
        IPPROTO_UDP => "udp",
        else => {
            setError(WSANO_DATA);
            return null;
        },
    };
    @memcpy(proto_name[0..name.len], name);
    proto_name[name.len] = 0;
    proto_rec = .{ @intFromPtr(&proto_name), @intFromPtr(&proto_aliases), @intCast(num) };
    return &proto_rec;
}

// ADDRESSES AS TEXT: a.b.c.d[:port] and back (IPv4 only, as ZDOS's
// sockets)

fn parseAddress(text: []const u8, out: ?*anyopaque, len: ?*i32) i32 {
    const l = len orelse return failedWith(WSAEFAULT);
    if (l.* < @sizeOf(s.SOCKADDR_IN)) {
        l.* = @sizeOf(s.SOCKADDR_IN);
        return failedWith(WSAEFAULT);
    }
    const p: *align(1) s.SOCKADDR_IN = @ptrCast(out orelse return failedWith(WSAEFAULT));
    const t = std.mem.trim(u8, text, " ");
    const colon = std.mem.indexOfScalar(u8, t, ':');
    const name = t[0 .. colon orelse t.len];
    const port: u16 = if (colon) |c| std.fmt.parseInt(u16, t[c + 1 ..], 10) catch return failedWith(WSAEINVAL) else 0;
    const ip = zdos.net.parseAddress(name) orelse return failedWith(WSAEINVAL);
    p.* = .{ .sin_family = AF_INET, .sin_port = std.mem.nativeToBig(u16, port), .sin_addr = @bitCast(ip) };
    l.* = @sizeOf(s.SOCKADDR_IN);
    return 0;
}

pub fn WSAStringToAddressA(text: ?[*:0]const u8, family: i32, _: ?*anyopaque, out: ?*anyopaque, len: ?*i32) callconv(cc) i32 {
    if (family != AF_INET) return failedWith(WSAEINVAL);
    return parseAddress(std.mem.span(text orelse return failedWith(WSAEINVAL)), out, len);
}

pub fn WSAStringToAddressW(text: ?[*:0]const u16, family: i32, _: ?*anyopaque, out: ?*anyopaque, len: ?*i32) callconv(cc) i32 {
    if (family != AF_INET) return failedWith(WSAEINVAL);
    var b: [64]u8 = undefined;
    return parseAddress(w.fromWide(text orelse return failedWith(WSAEINVAL), -1, &b), out, len);
}

fn addressText(sa: ?*const anyopaque, len: u32, buf: []u8) ?[]const u8 {
    const p: *align(1) const s.SOCKADDR_IN = @ptrCast(sa orelse return null);
    if (len < @sizeOf(s.SOCKADDR_IN) or p.sin_family != AF_INET) return null;
    const a4 = p.sin_addr;
    const port = std.mem.bigToNative(u16, p.sin_port);
    if (port == 0) return std.fmt.bufPrint(buf, "{d}.{d}.{d}.{d}", .{ a4[0], a4[1], a4[2], a4[3] }) catch null;
    return std.fmt.bufPrint(buf, "{d}.{d}.{d}.{d}:{d}", .{ a4[0], a4[1], a4[2], a4[3], port }) catch null;
}

// out_len: the room in characters, given back as used with the 0
pub fn WSAAddressToStringA(sa: ?*const anyopaque, len: u32, _: ?*anyopaque, out: ?[*]u8, out_len: ?*u32) callconv(cc) i32 {
    const l = out_len orelse return failedWith(WSAEFAULT);
    var b: [32]u8 = undefined;
    const t = addressText(sa, len, &b) orelse return failedWith(WSAEINVAL);
    if (out == null or l.* < t.len + 1) {
        l.* = @intCast(t.len + 1);
        return failedWith(WSAEFAULT);
    }
    @memcpy(out.?[0..t.len], t);
    out.?[t.len] = 0;
    l.* = @intCast(t.len + 1);
    return 0;
}

pub fn WSAAddressToStringW(sa: ?*const anyopaque, len: u32, _: ?*anyopaque, out: ?[*]u16, out_len: ?*u32) callconv(cc) i32 {
    const l = out_len orelse return failedWith(WSAEFAULT);
    var b: [32]u8 = undefined;
    const t = addressText(sa, len, &b) orelse return failedWith(WSAEINVAL);
    if (out == null or l.* < t.len + 1) {
        l.* = @intCast(t.len + 1);
        return failedWith(WSAEFAULT);
    }
    for (t, 0..) |c, i| out.?[i] = c;
    out.?[t.len] = 0;
    l.* = @intCast(t.len + 1);
    return 0;
}

// IP HELPER (IPHLPAPI): iphlp.zig; its tables' rows and memory here

pub const MibRow = extern struct {
    luid: u64,
    index: u32,
    dest: [28]u8, // SOCKADDR_INET
    prefix_len: u8,
    pad1: [3]u8 = @splat(0),
    next_hop: [28]u8,
    site_prefix_len: u8 = 0,
    pad2: [3]u8 = @splat(0),
    valid_lifetime: u32 = 0xFFFFFFFF,
    preferred_lifetime: u32 = 0xFFFFFFFF,
    metric: u32,
    protocol: u32 = 3, // MIB_IPPROTO_NETMGMT
    loopback: u8 = 0,
    autoconfigure: u8 = 0,
    publish: u8 = 0,
    immortal: u8 = 0,
    age: u32 = 0,
    origin: u32 = 0, // NlroManual
};

comptime {
    std.debug.assert(@sizeOf(MibRow) == 104);
}

// SOCKADDR_INET of an IPv4 address
pub fn inet(ip: [4]u8) [28]u8 {
    var b: [28]u8 = @splat(0);
    std.mem.writeInt(u16, b[0..2], AF_INET, .little);
    b[4..8].* = ip;
    return b;
}

pub fn maskBits(m: [4]u8) u8 {
    return @intCast(@popCount(std.mem.readInt(u32, &m, .big)));
}

// A MIB table: its size before it, for FreeMibTable
pub fn mibAlloc(size: usize) ?[*]u8 {
    const m = a.alignedAlloc(u8, 16, size + 16) catch return null;
    @memset(m, 0);
    std.mem.writeInt(usize, m[0..@sizeOf(usize)], size + 16, .little);
    return m.ptr + 16;
}

pub fn FreeMibTable(p: ?*anyopaque) callconv(cc) void {
    const q: [*]align(16) u8 = @alignCast(@as([*]u8, @ptrCast(p orelse return)) - 16);
    a.free(q[0..std.mem.readInt(usize, q[0..@sizeOf(usize)], .little)]);
}


// IPHLPAPI's (iphlp.zig)
pub const GetAdaptersInfo = iphlp.GetAdaptersInfo;
pub const GetIpForwardTable2 = iphlp.GetIpForwardTable2;
pub const NotifyRouteChange2 = iphlp.NotifyRouteChange2;
pub const CancelMibChangeNotify2 = iphlp.CancelMibChangeNotify2;
pub const GetAdaptersAddresses = iphlp.GetAdaptersAddresses;
pub const GetNetworkParams = iphlp.GetNetworkParams;
pub const GetNumberOfInterfaces = iphlp.GetNumberOfInterfaces;
pub const GetFriendlyIfIndex = iphlp.GetFriendlyIfIndex;
pub const GetIfTable = iphlp.GetIfTable;
pub const GetIfEntry = iphlp.GetIfEntry;
pub const GetIfTable2 = iphlp.GetIfTable2;
pub const GetIfTable2Ex = iphlp.GetIfTable2Ex;
pub const GetIfEntry2 = iphlp.GetIfEntry2;
pub const GetIpAddrTable = iphlp.GetIpAddrTable;
pub const GetIpForwardTable = iphlp.GetIpForwardTable;
pub const GetBestRoute = iphlp.GetBestRoute;
pub const GetBestInterface = iphlp.GetBestInterface;
pub const GetBestInterfaceEx = iphlp.GetBestInterfaceEx;
pub const GetBestRoute2 = iphlp.GetBestRoute2;
pub const GetIpInterfaceTable = iphlp.GetIpInterfaceTable;
pub const GetUnicastIpAddressTable = iphlp.GetUnicastIpAddressTable;
pub const GetIpNetTable2 = iphlp.GetIpNetTable2;
pub const NotifyIpInterfaceChange = iphlp.NotifyIpInterfaceChange;
pub const NotifyUnicastIpAddressChange = iphlp.NotifyUnicastIpAddressChange;
pub const ConvertInterfaceLuidToIndex = iphlp.ConvertInterfaceLuidToIndex;
pub const ConvertInterfaceIndexToLuid = iphlp.ConvertInterfaceIndexToLuid;
pub const ConvertInterfaceLuidToNameA = iphlp.ConvertInterfaceLuidToNameA;
pub const ConvertInterfaceLuidToNameW = iphlp.ConvertInterfaceLuidToNameW;
pub const ConvertInterfaceNameToLuidA = iphlp.ConvertInterfaceNameToLuidA;
pub const ConvertInterfaceNameToLuidW = iphlp.ConvertInterfaceNameToLuidW;
pub const if_nametoindex = iphlp.if_nametoindex;
pub const if_indextoname = iphlp.if_indextoname;

// IPHLPAPI's ICMP echo, TCP and UDP tables (icmp.zig, conns.zig)
pub const IcmpCreateFile = icmp.IcmpCreateFile;
pub const Icmp6CreateFile = icmp.Icmp6CreateFile;
pub const IcmpCloseHandle = icmp.IcmpCloseHandle;
pub const IcmpSendEcho = icmp.IcmpSendEcho;
pub const IcmpSendEcho2 = icmp.IcmpSendEcho2;
pub const GetTcpTable = conns.GetTcpTable;
pub const GetTcpTable2 = conns.GetTcpTable2;
pub const GetExtendedTcpTable = conns.GetExtendedTcpTable;
pub const GetUdpTable = conns.GetUdpTable;
pub const GetExtendedUdpTable = conns.GetExtendedUdpTable;
pub const GetTcpStatistics = conns.GetTcpStatistics;
pub const GetTcpStatisticsEx = conns.GetTcpStatisticsEx;
pub const GetUdpStatistics = conns.GetUdpStatistics;
pub const GetUdpStatisticsEx = conns.GetUdpStatisticsEx;

// DNSAPI's (dns.zig)
pub const DnsQuery_W = dns.DnsQuery_W;
pub const DnsQuery_A = dns.DnsQuery_A;
pub const DnsQuery_UTF8 = dns.DnsQuery_UTF8;
pub const DnsRecordListFree = dns.DnsRecordListFree;
pub const DnsFree = dns.DnsFree;

// WINSOCK 2'S EXTENSIONS (wsaext.zig), MORE OF IPHLPAPI
pub const WSAGetOverlappedResult = ext.WSAGetOverlappedResult;
pub const WSASendTo = ext.WSASendTo;
pub const WSARecvFrom = ext.WSARecvFrom;
pub const WSAAccept = ext.WSAAccept;
pub const WSAConnect = ext.WSAConnect;
pub const WSADuplicateSocketW = ext.WSADuplicateSocketW;
pub const WSADuplicateSocketA = ext.WSADuplicateSocketA;
pub const WSAHtonl = ext.WSAHtonl;
pub const WSAHtons = ext.WSAHtons;
pub const WSANtohl = ext.WSANtohl;
pub const WSANtohs = ext.WSANtohs;
pub const WSACancelBlockingCall = ext.WSACancelBlockingCall;
pub const WSAIsBlocking = ext.WSAIsBlocking;
pub const WSAEnumProtocolsW = ext.WSAEnumProtocolsW;
pub const WSAEnumProtocolsA = ext.WSAEnumProtocolsA;
pub const WSCEnumProtocols = ext.WSCEnumProtocols;
pub const WSCGetProviderPath = ext.WSCGetProviderPath;
pub const WSAEnumNameSpaceProvidersW = ext.WSAEnumNameSpaceProvidersW;
pub const WSAEnumNameSpaceProvidersA = ext.WSAEnumNameSpaceProvidersA;
pub const WSASetServiceW = ext.WSASetServiceW;
pub const WSASetServiceA = ext.WSASetServiceA;
pub const WSALookupServiceBeginW = ext.WSALookupServiceBeginW;
pub const WSALookupServiceNextW = ext.WSALookupServiceNextW;
pub const WSALookupServiceEnd = ext.WSALookupServiceEnd;
pub const GetAddrInfoExW = ext.GetAddrInfoExW;
pub const FreeAddrInfoExW = ext.FreeAddrInfoExW;
pub const GetAddrInfoExCancel = ext.GetAddrInfoExCancel;
pub const GetAddrInfoExOverlappedResult = ext.GetAddrInfoExOverlappedResult;
pub const GetInterfaceInfo = iphlp.GetInterfaceInfo;
pub const GetAdapterIndex = iphlp.GetAdapterIndex;
pub const IpReleaseAddress = iphlp.IpReleaseAddress;
pub const IpRenewAddress = iphlp.IpRenewAddress;
pub const NotifyAddrChange = iphlp.NotifyAddrChange;
pub const NotifyRouteChange = iphlp.NotifyRouteChange;
pub const CancelIPChangeNotify = iphlp.CancelIPChangeNotify;

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
