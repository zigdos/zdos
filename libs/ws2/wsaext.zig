// WINSOCK 2'S EXTENSIONS: overlapped calls (done before they return:
// the OVERLAPPED filled, its event set, a completion routine queued
// to the thread as Windows does), scatter and gather, accept
// conditions, the catalog (MSAFD Tcpip's TCP and UDP), the DNS name
// space (one provider: its host lookups), GetAddrInfoEx.
const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const s = zdos.ws2_api;
const core = @import("../ws2.zig");
const cc = w.cc;
const a = zdos.allocator;

const SOCKET = usize;
const SOCKET_ERROR: i32 = -1;
const INVALID_SOCKET: SOCKET = std.math.maxInt(usize);
const WSA_IO_PENDING = 997;
const WSA_IO_INCOMPLETE = 996;
const WSA_INVALID_HANDLE = 6;
const WSA_E_NO_MORE = 10110;
const WSASERVICE_NOT_FOUND = 10108;
const NS_DNS = 12;
const NS_ALL = 0;

fn fail(e: u32) i32 {
    core.setError(e);
    return SOCKET_ERROR;
}

// OVERLAPPED: WSAOVERLAPPED, its Offset keeps the flags

const Ov = extern struct { internal: usize, high: usize, offset: u32, offset_high: u32, event: usize };
const Routine = *const fn (u32, u32, ?*anyopaque, u32) callconv(cc) void;
const Queued = struct { f: Routine, bytes: u32, flags: u32, ov: ?*anyopaque };

fn runQueued(p: usize) callconv(cc) void {
    const q: *Queued = @ptrFromInt(p);
    const x = q.*;
    a.destroy(q);
    x.f(0, x.bytes, x.ov, x.flags);
}

// r: the call done without one (0, or SOCKET_ERROR and its error)
pub fn complete(r: i32, bytes: u32, flags: u32, ov: ?*anyopaque, routine: ?*anyopaque) i32 {
    if (r != 0) return r;
    const o: *align(1) Ov = @ptrCast(ov orelse return 0);
    o.internal = 0;
    o.high = bytes;
    o.offset = flags;
    if (routine) |f| {
        const q = a.create(Queued) catch return fail(core.WSAENOBUFS);
        q.* = .{ .f = @ptrCast(@alignCast(f)), .bytes = bytes, .flags = flags, .ov = ov };
        const k = core.K();
        if (k.QueueUserAPC(&runQueued, k.GetCurrentThread(), @intFromPtr(q)) == 0) a.destroy(q);
    } else if (o.event != 0) _ = core.K().SetEvent(o.event);
    return 0;
}

pub fn WSAGetOverlappedResult(_: SOCKET, ov: ?*anyopaque, bytes: ?*u32, _: i32, flags: ?*u32) callconv(cc) i32 {
    const o: *align(1) Ov = @ptrCast(ov orelse {
        core.setError(core.WSAEFAULT);
        return 0;
    });
    if (o.internal != 0) {
        core.setError(if (o.internal == 0x103) WSA_IO_INCOMPLETE else @truncate(o.internal));
        return 0;
    }
    if (bytes) |p| p.* = @truncate(o.high);
    if (flags) |p| p.* = o.offset;
    return 1;
}

// DATAGRAMS FROM AND TO: buffers gathered into one, one scattered

fn total(bufs: [*]const s.WSABUF, n: u32) usize {
    var t: usize = 0;
    for (bufs[0..n]) |b| t += b.len;
    return t;
}

pub fn WSASendTo(sk: SOCKET, bufs: ?[*]const s.WSABUF, n: u32, sent: ?*u32, flags: u32, to: ?*const anyopaque, to_len: i32, ov: ?*anyopaque, routine: ?*anyopaque) callconv(cc) i32 {
    const b = bufs orelse return fail(core.WSAEFAULT);
    var r: i32 = undefined;
    if (n == 1) {
        r = core.sendto(sk, b[0].buf, @intCast(b[0].len), @bitCast(flags), to, to_len);
    } else {
        const t = total(b, n);
        const tmp = a.alloc(u8, t) catch return fail(core.WSAENOBUFS);
        defer a.free(tmp);
        var at: usize = 0;
        for (b[0..n]) |x| {
            if (x.len > 0) @memcpy(tmp[at .. at + x.len], x.buf.?[0..x.len]);
            at += x.len;
        }
        r = core.sendto(sk, tmp.ptr, @intCast(t), @bitCast(flags), to, to_len);
    }
    if (r < 0) return SOCKET_ERROR;
    if (sent) |p| p.* = @intCast(r);
    return complete(0, @intCast(r), 0, ov, routine);
}

pub fn WSARecvFrom(sk: SOCKET, bufs: ?[*]s.WSABUF, n: u32, got: ?*u32, flags: ?*u32, from: ?*anyopaque, from_len: ?*i32, ov: ?*anyopaque, routine: ?*anyopaque) callconv(cc) i32 {
    const b = bufs orelse return fail(core.WSAEFAULT);
    const fl: i32 = if (flags) |p| @bitCast(p.*) else 0;
    var r: i32 = undefined;
    if (n == 1) {
        r = core.recvfrom(sk, b[0].buf, @intCast(b[0].len), fl, from, from_len);
    } else {
        const t = total(b, n);
        const tmp = a.alloc(u8, t) catch return fail(core.WSAENOBUFS);
        defer a.free(tmp);
        r = core.recvfrom(sk, tmp.ptr, @intCast(t), fl, from, from_len);
        if (r > 0) {
            var at: usize = 0;
            for (b[0..n]) |x| {
                const k = @min(x.len, @as(usize, @intCast(r)) - at);
                if (k > 0) @memcpy(x.buf.?[0..k], tmp[at .. at + k]);
                at += k;
            }
        }
    }
    if (r < 0) return SOCKET_ERROR;
    if (got) |p| p.* = @intCast(r);
    if (flags) |p| p.* = 0;
    return complete(0, @intCast(r), 0, ov, routine);
}

// CONNECTIONS: the condition asked with the caller's and the
// socket's addresses (CF_ACCEPT 0, else the connection closed); no
// connect data or QOS

const Condition = *const fn (?*const s.WSABUF, ?*const s.WSABUF, ?*anyopaque, ?*anyopaque, ?*const s.WSABUF, ?*const s.WSABUF, ?*u32, usize) callconv(cc) i32;

pub fn WSAAccept(sk: SOCKET, sa: ?*anyopaque, len: ?*i32, cond: ?*const anyopaque, data: usize) callconv(cc) SOCKET {
    const c = core.accept(sk, sa, len);
    if (c == INVALID_SOCKET) return c;
    const f: Condition = @ptrCast(@alignCast(cond orelse return c));
    var peer: [16]u8 = undefined;
    var mine: [16]u8 = undefined;
    var pl: i32 = 16;
    var ml: i32 = 16;
    _ = core.getpeername(c, &peer, &pl);
    _ = core.getsockname(c, &mine, &ml);
    const caller: s.WSABUF = .{ .len = @intCast(pl), .buf = &peer };
    const callee: s.WSABUF = .{ .len = @intCast(ml), .buf = &mine };
    var group: u32 = 0;
    if (f(&caller, null, null, null, &callee, null, &group, data) == 0) return c;
    _ = core.closesocket(c);
    core.setError(core.WSAECONNREFUSED);
    return INVALID_SOCKET;
}

pub fn WSAConnect(sk: SOCKET, sa: ?*const anyopaque, len: i32, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque) callconv(cc) i32 {
    return core.connect(sk, sa, len);
}

// Another task's copy of a socket: ZDOS's sockets are the program's
pub fn WSADuplicateSocketW(_: SOCKET, _: u32, _: ?*anyopaque) callconv(cc) i32 {
    return fail(core.WSAEOPNOTSUPP);
}

pub fn WSADuplicateSocketA(_: SOCKET, _: u32, _: ?*anyopaque) callconv(cc) i32 {
    return fail(core.WSAEOPNOTSUPP);
}

// BYTE ORDER, for a socket

pub fn WSAHtonl(_: SOCKET, v: u32, out: ?*u32) callconv(cc) i32 {
    (out orelse return fail(core.WSAEFAULT)).* = std.mem.nativeToBig(u32, v);
    return 0;
}

pub fn WSAHtons(_: SOCKET, v: u16, out: ?*u16) callconv(cc) i32 {
    (out orelse return fail(core.WSAEFAULT)).* = std.mem.nativeToBig(u16, v);
    return 0;
}

pub fn WSANtohl(_: SOCKET, v: u32, out: ?*u32) callconv(cc) i32 {
    (out orelse return fail(core.WSAEFAULT)).* = std.mem.bigToNative(u32, v);
    return 0;
}

pub fn WSANtohs(_: SOCKET, v: u16, out: ?*u16) callconv(cc) i32 {
    (out orelse return fail(core.WSAEFAULT)).* = std.mem.bigToNative(u16, v);
    return 0;
}

// Winsock 1's blocking hooks: gone in Winsock 2
pub fn WSACancelBlockingCall() callconv(cc) i32 {
    return fail(core.WSAEOPNOTSUPP);
}

pub fn WSAIsBlocking() callconv(cc) i32 {
    return 0;
}

// THE CATALOG: WSAPROTOCOL_INFO (flags, the provider's GUID, its
// entry, a chain of one, the address and socket kinds, sizes, a
// 256-character name)

const Proto = struct { kind: i32, proto: i32, flags1: u32, entry: u32, msg: u32, name: []const u8 };
const protos = [_]Proto{
    .{ .kind = 1, .proto = 6, .flags1 = 0x20066, .entry = 1001, .msg = 0, .name = "MSAFD Tcpip [TCP/IP]" },
    .{ .kind = 2, .proto = 17, .flags1 = 0x20609, .entry = 1002, .msg = 0xFFBB, .name = "MSAFD Tcpip [UDP/IP]" },
};
// {E70F1AA0-AB8B-11CF-8CA3-00805F48A192}
const msafd = [16]u8{ 0xA0, 0x1A, 0x0F, 0xE7, 0x8B, 0xAB, 0xCF, 0x11, 0x8C, 0xA3, 0x00, 0x80, 0x5F, 0x48, 0xA1, 0x92 };

fn infoSize(wide: bool) usize {
    return 116 + @as(usize, if (wide) 512 else 256);
}

fn protoInfo(p: Proto, out: [*]u8, wide: bool) void {
    const n = infoSize(wide);
    @memset(out[0..n], 0);
    const put = struct {
        fn f(o: [*]u8, at: usize, v: u32) void {
            std.mem.writeInt(u32, o[at..][0..4], v, .little);
        }
    }.f;
    put(out, 0, p.flags1);
    put(out, 16, 0x8); // PFL_MATCHES_PROTOCOL_ZERO
    @memcpy(out[20..36], &msafd);
    put(out, 36, p.entry);
    put(out, 40, 1); // ChainLen: BASE_PROTOCOL
    put(out, 72, 2); // iVersion
    put(out, 76, 2); // AF_INET
    put(out, 80, 16);
    put(out, 84, 16);
    put(out, 88, @bitCast(p.kind));
    put(out, 92, @bitCast(p.proto));
    put(out, 108, p.msg);
    for (p.name, 0..) |c, i| {
        if (wide) std.mem.writeInt(u16, out[116 + i * 2 ..][0..2], c, .little) else out[116 + i] = c;
    }
}

// Those of the protocols asked for (null: all), or the room needed
fn enumProtocols(want: ?[*]const i32, out: ?[*]u8, len: ?*u32, wide: bool, err: *u32) i32 {
    const l = len orelse {
        err.* = core.WSAEFAULT;
        return SOCKET_ERROR;
    };
    var pick: [protos.len]Proto = undefined;
    var n: usize = 0;
    for (protos) |p| {
        if (want) |list| {
            var i: usize = 0;
            const hit = while (list[i] != 0) : (i += 1) {
                if (list[i] == p.proto) break true;
            } else false;
            if (!hit) continue;
        }
        pick[n] = p;
        n += 1;
    }
    const need: u32 = @intCast(n * infoSize(wide));
    if (out == null or l.* < need) {
        l.* = need;
        err.* = core.WSAENOBUFS;
        return SOCKET_ERROR;
    }
    for (pick[0..n], 0..) |p, i| protoInfo(p, out.? + i * infoSize(wide), wide);
    l.* = need;
    return @intCast(n);
}

pub fn WSAEnumProtocolsW(want: ?[*]const i32, out: ?[*]u8, len: ?*u32) callconv(cc) i32 {
    var e: u32 = 0;
    const r = enumProtocols(want, out, len, true, &e);
    if (r < 0) core.setError(e);
    return r;
}

pub fn WSAEnumProtocolsA(want: ?[*]const i32, out: ?[*]u8, len: ?*u32) callconv(cc) i32 {
    var e: u32 = 0;
    const r = enumProtocols(want, out, len, false, &e);
    if (r < 0) core.setError(e);
    return r;
}

pub fn WSCEnumProtocols(want: ?[*]const i32, out: ?[*]u8, len: ?*u32, err: ?*i32) callconv(cc) i32 {
    var e: u32 = 0;
    const r = enumProtocols(want, out, len, true, &e);
    if (r < 0) if (err) |p| {
        p.* = @intCast(e);
    };
    return r;
}

// The catalog's provider is mswsock's
pub fn WSCGetProviderPath(id: ?*const [16]u8, out: ?[*]u16, len: ?*i32, err: ?*i32) callconv(cc) i32 {
    const e = err orelse return SOCKET_ERROR;
    const l = len orelse {
        e.* = core.WSAEFAULT;
        return SOCKET_ERROR;
    };
    if (id == null or !std.mem.eql(u8, id.?, &msafd)) {
        e.* = core.WSAEINVAL;
        return SOCKET_ERROR;
    }
    const path = "%SystemRoot%\\system32\\mswsock.dll";
    if (out == null or l.* <= path.len) {
        l.* = path.len + 1;
        e.* = core.WSAEFAULT;
        return SOCKET_ERROR;
    }
    for (path, 0..) |c, i| out.?[i] = c;
    out.?[path.len] = 0;
    l.* = path.len;
    return 0;
}

// NAME SPACES: DNS's (WSANAMESPACE_INFO: the provider's GUID, NS_DNS,
// active, version 1, "Tcpip")

// {22059D40-7E9E-11CF-AE5A-00AA00A7112B}
const ns_tcpip = [16]u8{ 0x40, 0x9D, 0x05, 0x22, 0x9E, 0x7E, 0xCF, 0x11, 0xAE, 0x5A, 0x00, 0xAA, 0x00, 0xA7, 0x11, 0x2B };

fn enumNameSpaces(len: ?*u32, out: ?[*]u8, wide: bool) i32 {
    const l = len orelse return fail(core.WSAEFAULT);
    const p: usize = @sizeOf(usize);
    const entry = std.mem.alignForward(usize, 28, p) + p;
    const id = "Tcpip";
    const unit: usize = if (wide) 2 else 1;
    const need: u32 = @intCast(entry + (id.len + 1) * unit);
    if (out == null or l.* < need) {
        l.* = need;
        return fail(core.WSAEFAULT);
    }
    const o = out.?;
    @memset(o[0..need], 0);
    @memcpy(o[0..16], &ns_tcpip);
    std.mem.writeInt(u32, o[16..20], NS_DNS, .little);
    std.mem.writeInt(u32, o[20..24], 1, .little);
    std.mem.writeInt(u32, o[24..28], 1, .little);
    const text = @intFromPtr(o + entry);
    @memcpy(o[entry - p .. entry], std.mem.asBytes(&text));
    for (id, 0..) |c, i| {
        if (wide) std.mem.writeInt(u16, o[entry + i * 2 ..][0..2], c, .little) else o[entry + i] = c;
    }
    return 1;
}

pub fn WSAEnumNameSpaceProvidersW(len: ?*u32, out: ?[*]u8) callconv(cc) i32 {
    return enumNameSpaces(len, out, true);
}

pub fn WSAEnumNameSpaceProvidersA(len: ?*u32, out: ?[*]u8) callconv(cc) i32 {
    return enumNameSpaces(len, out, false);
}

// Registering services: no provider takes them
pub fn WSASetServiceW(_: ?*anyopaque, _: i32, _: u32) callconv(cc) i32 {
    return fail(WSASERVICE_NOT_FOUND);
}

pub fn WSASetServiceA(_: ?*anyopaque, _: i32, _: u32) callconv(cc) i32 {
    return fail(WSASERVICE_NOT_FOUND);
}

// LOOKUPS: a host's address (WSAQUERYSET's service instance name;
// none: this computer), one result: its name (LUP_RETURN_NAME) and a
// CSADDR_INFO (LUP_RETURN_ADDR) for TCP

const QuerySet = extern struct {
    dwSize: u32,
    lpszServiceInstanceName: ?[*:0]u16,
    lpServiceClassId: ?*anyopaque,
    lpVersion: ?*anyopaque,
    lpszComment: ?[*:0]u16,
    dwNameSpace: u32,
    lpNSProviderId: ?*anyopaque,
    lpszContext: ?[*:0]u16,
    dwNumberOfProtocols: u32,
    lpafpProtocols: ?*anyopaque,
    lpszQueryString: ?[*:0]u16,
    dwNumberOfCsAddrs: u32,
    lpcsaBuffer: ?*anyopaque,
    dwOutputFlags: u32,
    lpBlob: ?*anyopaque,
};
const CsAddr = extern struct { local: s.SOCKET_ADDRESS, remote: s.SOCKET_ADDRESS, kind: i32, proto: i32 };
const LUP_RETURN_NAME = 0x10;
const LUP_RETURN_ADDR = 0x100;

const lookup_tag: u32 = 0x50554B4C; // "LKUP"
const Lookup = struct { tag: u32 = lookup_tag, name: [256]u8 = undefined, len: usize, ip: [4]u8, done: bool = false };

pub fn WSALookupServiceBeginW(q: ?*const anyopaque, _: u32, out: ?*usize) callconv(cc) i32 {
    const qs: *align(1) const QuerySet = @ptrCast(q orelse return fail(core.WSAEFAULT));
    const o = out orelse return fail(core.WSAEFAULT);
    if (qs.dwNameSpace != NS_ALL and qs.dwNameSpace != NS_DNS) return fail(WSASERVICE_NOT_FOUND);
    const x = a.create(Lookup) catch return fail(core.WSAENOBUFS);
    x.* = .{ .len = 0, .ip = undefined };
    const name = if (qs.lpszServiceInstanceName) |n| w.fromWide(n, -1, &x.name) else core.hostName(&x.name);
    x.len = name.len;
    if (@intFromPtr(name.ptr) != @intFromPtr(&x.name)) std.mem.copyForwards(u8, x.name[0..name.len], name);
    x.ip = core.lookup(x.name[0..x.len]) orelse {
        a.destroy(x);
        return fail(core.WSAHOST_NOT_FOUND);
    };
    o.* = @intFromPtr(x);
    return 0;
}

fn lookupOf(h: usize) ?*Lookup {
    if (h == 0) return null;
    const x: *Lookup = @ptrFromInt(h);
    return if (x.tag == lookup_tag) x else null;
}

pub fn WSALookupServiceNextW(h: usize, flags: u32, len: ?*u32, out: ?*anyopaque) callconv(cc) i32 {
    const x = lookupOf(h) orelse return fail(WSA_INVALID_HANDLE);
    const l = len orelse return fail(core.WSAEFAULT);
    if (x.done) return fail(WSA_E_NO_MORE);
    const p: usize = @sizeOf(usize);
    const head = std.mem.alignForward(usize, @sizeOf(QuerySet), p);
    const addrs = head + @sizeOf(CsAddr) + 2 * @sizeOf(s.SOCKADDR_IN);
    const need: u32 = @intCast(addrs + (x.len + 1) * 2);
    if (out == null or l.* < need) {
        l.* = need;
        return fail(core.WSAEFAULT);
    }
    const o: [*]u8 = @ptrCast(out.?);
    @memset(o[0..need], 0);
    const qs: *align(1) QuerySet = @ptrCast(o);
    qs.dwSize = @sizeOf(QuerySet);
    qs.dwNameSpace = NS_DNS;
    if (flags & LUP_RETURN_ADDR != 0) {
        const c: *align(1) CsAddr = @ptrCast(o + head);
        const local: *align(1) s.SOCKADDR_IN = @ptrCast(o + head + @sizeOf(CsAddr));
        const remote: *align(1) s.SOCKADDR_IN = @ptrCast(o + head + @sizeOf(CsAddr) + @sizeOf(s.SOCKADDR_IN));
        local.* = .{ .sin_family = 2, .sin_port = 0, .sin_addr = .{ 0, 0, 0, 0 } };
        remote.* = .{ .sin_family = 2, .sin_port = 0, .sin_addr = x.ip };
        c.* = .{ .local = .{ .lpSockaddr = @ptrCast(local), .iSockaddrLength = 16 }, .remote = .{ .lpSockaddr = @ptrCast(remote), .iSockaddrLength = 16 }, .kind = 1, .proto = 6 };
        qs.dwNumberOfCsAddrs = 1;
        qs.lpcsaBuffer = @ptrCast(c);
    }
    if (flags & LUP_RETURN_NAME != 0) {
        const t: [*]u16 = @ptrCast(@alignCast(o + addrs));
        for (x.name[0..x.len], 0..) |ch, i| t[i] = ch;
        t[x.len] = 0;
        qs.lpszServiceInstanceName = @ptrCast(t);
    }
    x.done = true;
    l.* = need;
    return 0;
}

pub fn WSALookupServiceEnd(h: usize) callconv(cc) i32 {
    const x = lookupOf(h) orelse return fail(WSA_INVALID_HANDLE);
    x.tag = 0;
    a.destroy(x);
    return 0;
}

// GETADDRINFOEX: getaddrinfo's answer in ADDRINFOEXW; asked
// overlapped, the completion (routine or event) from a thread of
// its own after the call returned WSA_IO_PENDING


const ExRoutine = *const fn (u32, u32, ?*anyopaque) callconv(cc) void;
const Later = struct { f: ?ExRoutine, err: u32, ov: *align(1) Ov };

fn laterThread(arg: ?*anyopaque) callconv(cc) u32 {
    const l: *Later = @ptrCast(@alignCast(arg.?));
    const x = l.*;
    a.destroy(l);
    x.ov.internal = x.err;
    if (x.f) |f| f(x.err, 0, @ptrCast(x.ov)) else if (x.ov.event != 0) _ = core.K().SetEvent(x.ov.event);
    return 0;
}

pub fn GetAddrInfoExW(node: ?[*:0]const u16, service: ?[*:0]const u16, ns: u32, _: ?*const anyopaque, hints: ?*const s.ADDRINFOEXW, res: ?*?*s.ADDRINFOEXW, _: ?*const anyopaque, ov: ?*anyopaque, routine: ?*const anyopaque, cancel: ?*usize) callconv(cc) i32 {
    const r = res orelse return core.WSAEINVAL;
    if (ns != NS_ALL and ns != NS_DNS) return WSASERVICE_NOT_FOUND;
    if (node == null and service == null) return core.WSAHOST_NOT_FOUND;
    var nb: [256]u8 = undefined;
    var sb: [64]u8 = undefined;
    const n = if (node) |p| w.fromWide(p, -1, &nb) else "";
    const sv = if (service) |p| w.fromWide(p, -1, &sb) else "";
    const e = core.resolveInfo(s.ADDRINFOEXW, u16, n, node != null, sv, hints, r);
    const o: *align(1) Ov = @ptrCast(ov orelse return e);
    if (cancel) |c| c.* = 0;
    const l = a.create(Later) catch return core.WSAENOBUFS;
    l.* = .{ .f = if (routine) |f| @ptrCast(@alignCast(f)) else null, .err = @bitCast(e), .ov = o };
    o.internal = 0x103; // STATUS_PENDING
    const t = core.K().CreateThread(null, 0, &laterThread, l, 0, null);
    if (t == 0) {
        a.destroy(l);
        o.internal = @as(u32, @bitCast(e));
        return e;
    }
    _ = core.K().CloseHandle(t);
    return WSA_IO_PENDING;
}

pub fn FreeAddrInfoExW(info: ?*s.ADDRINFOEXW) callconv(cc) void {
    var p = info;
    while (p) |x| {
        p = x.ai_next;
        a.destroy(@as(*core.AddrBlock(s.ADDRINFOEXW, u16), @ptrCast(x)));
    }
}

// Done already by then: nothing to cancel
pub fn GetAddrInfoExCancel(_: ?*usize) callconv(cc) i32 {
    return WSA_INVALID_HANDLE;
}

pub fn GetAddrInfoExOverlappedResult(ov: ?*anyopaque) callconv(cc) i32 {
    const o: *align(1) Ov = @ptrCast(ov orelse return core.WSAEINVAL);
    return if (o.internal == 0x103) WSA_IO_INCOMPLETE else @bitCast(@as(u32, @truncate(o.internal)));
}
