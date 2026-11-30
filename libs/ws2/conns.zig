// TCP AND UDP TABLES (IPHLPAPI): ZDOS's connection list, IPv4 (an
// IPv6 table is empty). Owners aren't known: process ID 0. The
// statistics count what the list has now; counters ZDOS doesn't
// keep are 0.
const std = @import("std");
const zdos = @import("zdos");
const w = zdos.win32;
const s = zdos.ws2_api;
const cc = w.cc;
const a = zdos.allocator;

const AF_INET = 2;
const AF_INET6 = 23;
const NO_ERROR = 0;
const ERROR_NOT_ENOUGH_MEMORY = 8;
const ERROR_NOT_SUPPORTED = 50;
const ERROR_INVALID_PARAMETER = 87;
const ERROR_INSUFFICIENT_BUFFER = 122;

const TCP = 6;
const UDP = 17;
const listen_state = 1; // ZDOS's TcpState.listen

const Conn = zdos.net.Connection;

// The connections of one protocol: listeners, the others or both
const Which = enum { listeners, connected, all };

fn collect(proto: u8, which: Which, sorted: bool) ?[]Conn {
    var list: std.ArrayListUnmanaged(Conn) = .empty;
    var i: u32 = 0;
    while (zdos.net.connection(i)) |c| : (i += 1) {
        if (c.proto != proto) continue;
        const listening = proto == TCP and c.state == listen_state;
        if (which == .listeners and !listening) continue;
        if (which == .connected and listening) continue;
        list.append(a, c) catch {
            list.deinit(a);
            return null;
        };
    }
    if (sorted) std.mem.sort(Conn, list.items, {}, before);
    return list.toOwnedSlice(a) catch null;
}

fn key(c: Conn) u96 {
    const la = std.mem.readInt(u32, &c.local.addr, .big);
    const ra = std.mem.readInt(u32, &c.remote.addr, .big);
    return @as(u96, la) << 64 | @as(u96, c.local.port) << 48 | @as(u96, ra) << 16 | c.remote.port;
}

fn before(_: void, x: Conn, y: Conn) bool {
    return key(x) < key(y);
}

// An address as Windows' DWORD (its bytes in order), a port in
// network order in the low 16 bits
fn addr(b: [4]u8) u32 {
    return @bitCast(b);
}

fn port(p: u16) u32 {
    return std.mem.nativeToBig(u16, p);
}

// MIB_TCP_STATE_CLOSED is 1, ZDOS's closed 0, in the same order
fn state(c: Conn) u32 {
    return @as(u32, c.state) + 1;
}

pub const MIB_TCPROW = extern struct { dwState: u32, dwLocalAddr: u32, dwLocalPort: u32, dwRemoteAddr: u32, dwRemotePort: u32 };
pub const MIB_TCPROW2 = extern struct { dwState: u32, dwLocalAddr: u32, dwLocalPort: u32, dwRemoteAddr: u32, dwRemotePort: u32, dwOwningPid: u32, dwOffloadState: u32 };
pub const MIB_TCPROW_OWNER_PID = extern struct { dwState: u32, dwLocalAddr: u32, dwLocalPort: u32, dwRemoteAddr: u32, dwRemotePort: u32, dwOwningPid: u32 };
pub const MIB_UDPROW = extern struct { dwLocalAddr: u32, dwLocalPort: u32 };
pub const MIB_UDPROW_OWNER_PID = extern struct { dwLocalAddr: u32, dwLocalPort: u32, dwOwningPid: u32 };

fn row(comptime R: type, c: Conn) R {
    var r = std.mem.zeroes(R);
    if (@hasField(R, "dwState")) {
        r.dwState = state(c);
        r.dwRemoteAddr = addr(c.remote.addr);
        if (c.state != listen_state) r.dwRemotePort = port(c.remote.port);
    }
    r.dwLocalAddr = addr(c.local.addr);
    r.dwLocalPort = port(c.local.port);
    return r;
}

// dwNumEntries and the rows (a table's size: one row at least, as
// Windows' structures with ANY_SIZE)
fn table(comptime R: type, out: ?*anyopaque, size: ?*u32, list: []const Conn) u32 {
    const l = size orelse return ERROR_INVALID_PARAMETER;
    const head = @max(@alignOf(R), 4);
    const need: u32 = @intCast(head + @max(list.len, 1) * @sizeOf(R));
    if (out == null or l.* < need) {
        l.* = need;
        return ERROR_INSUFFICIENT_BUFFER;
    }
    const t: [*]u8 = @ptrCast(out.?);
    std.mem.writeInt(u32, t[0..4], @intCast(list.len), .little);
    const rows: [*]align(1) R = @ptrCast(t + head);
    for (list, 0..) |c, k| rows[k] = row(R, c);
    return NO_ERROR;
}

fn tcpTable(comptime R: type, out: ?*anyopaque, size: ?*u32, order: bool, which: Which) u32 {
    if (size == null) return ERROR_INVALID_PARAMETER;
    const list = collect(TCP, which, order) orelse return ERROR_NOT_ENOUGH_MEMORY;
    defer a.free(list);
    return table(R, out, size, list);
}

fn udpTable(comptime R: type, out: ?*anyopaque, size: ?*u32, order: bool) u32 {
    if (size == null) return ERROR_INVALID_PARAMETER;
    const list = collect(UDP, .all, order) orelse return ERROR_NOT_ENOUGH_MEMORY;
    defer a.free(list);
    return table(R, out, size, list);
}

// MIB_TCP6TABLE... and MIB_UDP6TABLE...: no rows
fn emptyTable(out: ?*anyopaque, size: ?*u32, row_size: u32) u32 {
    const l = size orelse return ERROR_INVALID_PARAMETER;
    const need = 4 + row_size;
    if (out == null or l.* < need) {
        l.* = need;
        return ERROR_INSUFFICIENT_BUFFER;
    }
    @as(*align(1) u32, @ptrCast(out.?)).* = 0;
    return NO_ERROR;
}

pub fn GetTcpTable(out: ?*anyopaque, size: ?*u32, order: w.BOOL) callconv(cc) u32 {
    return tcpTable(MIB_TCPROW, out, size, order != 0, .all);
}

pub fn GetTcpTable2(out: ?*anyopaque, size: ?*u32, order: w.BOOL) callconv(cc) u32 {
    return tcpTable(MIB_TCPROW2, out, size, order != 0, .all);
}

pub fn GetUdpTable(out: ?*anyopaque, size: ?*u32, order: w.BOOL) callconv(cc) u32 {
    return udpTable(MIB_UDPROW, out, size, order != 0);
}

// TCP_TABLE_BASIC_* and TCP_TABLE_OWNER_PID_*; the module classes
// (owners' file names) ERROR_NOT_SUPPORTED
pub fn GetExtendedTcpTable(out: ?*anyopaque, size: ?*u32, order: w.BOOL, af: u32, class: u32, _: u32) callconv(cc) u32 {
    if (af != AF_INET and af != AF_INET6) return ERROR_INVALID_PARAMETER;
    if (class > 8) return ERROR_INVALID_PARAMETER;
    if (class >= 6) return ERROR_NOT_SUPPORTED;
    // IPv6: MIB_TCP6TABLE_OWNER_PID only, its rows 56 bytes:
    if (af == AF_INET6) return if (class < 3) ERROR_INVALID_PARAMETER else emptyTable(out, size, 56);
    const which: Which = switch (class % 3) {
        0 => .listeners,
        1 => .connected,
        else => .all,
    };
    if (class < 3) return tcpTable(MIB_TCPROW, out, size, order != 0, which);
    return tcpTable(MIB_TCPROW_OWNER_PID, out, size, order != 0, which);
}

// UDP_TABLE_BASIC and UDP_TABLE_OWNER_PID; UDP_TABLE_OWNER_MODULE
// ERROR_NOT_SUPPORTED
pub fn GetExtendedUdpTable(out: ?*anyopaque, size: ?*u32, order: w.BOOL, af: u32, class: u32, _: u32) callconv(cc) u32 {
    if (af != AF_INET and af != AF_INET6) return ERROR_INVALID_PARAMETER;
    if (class > 2) return ERROR_INVALID_PARAMETER;
    if (class == 2) return ERROR_NOT_SUPPORTED;
    // MIB_UDP6ROW: address, scope, port (24); with the PID 28:
    if (af == AF_INET6) return emptyTable(out, size, if (class == 1) 28 else 24);
    if (class == 0) return udpTable(MIB_UDPROW, out, size, order != 0);
    return udpTable(MIB_UDPROW_OWNER_PID, out, size, order != 0);
}

// STATISTICS

const MIB_TCPSTATS = s.MIB_TCPSTATS;
const MIB_UDPSTATS = s.MIB_UDPSTATS;

const MIB_TCP_RTO_VANJ = 4;
const established = 4; // ZDOS's TcpState
const close_wait = 7;

fn tcpStats(out: ?*MIB_TCPSTATS, af: u32) u32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    if (af != AF_INET and af != AF_INET6) return ERROR_INVALID_PARAMETER;
    o.* = std.mem.zeroes(MIB_TCPSTATS);
    // lwIP's retransmission timer:
    o.dwRtoAlgorithm = MIB_TCP_RTO_VANJ;
    if (af == AF_INET6) return NO_ERROR;
    var i: u32 = 0;
    while (zdos.net.connection(i)) |c| : (i += 1) {
        if (c.proto != TCP) continue;
        o.dwNumConns += 1;
        if (c.state == established or c.state == close_wait) o.dwCurrEstab += 1;
    }
    return NO_ERROR;
}

fn udpStats(out: ?*MIB_UDPSTATS, af: u32) u32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    if (af != AF_INET and af != AF_INET6) return ERROR_INVALID_PARAMETER;
    o.* = std.mem.zeroes(MIB_UDPSTATS);
    if (af == AF_INET6) return NO_ERROR;
    var i: u32 = 0;
    while (zdos.net.connection(i)) |c| : (i += 1) {
        if (c.proto == UDP) o.dwNumAddrs += 1;
    }
    return NO_ERROR;
}

pub fn GetTcpStatistics(out: ?*MIB_TCPSTATS) callconv(cc) u32 {
    return tcpStats(out, AF_INET);
}

pub fn GetTcpStatisticsEx(out: ?*MIB_TCPSTATS, af: u32) callconv(cc) u32 {
    return tcpStats(out, af);
}

pub fn GetUdpStatistics(out: ?*MIB_UDPSTATS) callconv(cc) u32 {
    return udpStats(out, AF_INET);
}

pub fn GetUdpStatisticsEx(out: ?*MIB_UDPSTATS, af: u32) callconv(cc) u32 {
    return udpStats(out, af);
}
