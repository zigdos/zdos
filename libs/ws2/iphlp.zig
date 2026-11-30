// IP HELPER (IPHLPAPI): ZDOS's interfaces (its network cards, index
// n + 1, Ethernet) and the loopback after them, IPv4 only. Routes:
// each interface's subnet, the default one through its gateway.
// Tables from GetIfTable2 ... are FreeMibTable's to free. Change
// notices never come; the first (InitialNotification) does.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
const s = zdos.ws2_api;
const core = @import("../ws2.zig");
const cc = w.cc;
const a = zdos.allocator;

const AF_UNSPEC = 0;
const AF_INET = 2;
const AF_INET6 = 23;

const NO_ERROR = 0;
const ERROR_FILE_NOT_FOUND = 2;
const ERROR_NOT_ENOUGH_MEMORY = 8;
const ERROR_INVALID_PARAMETER = 87;
const ERROR_BUFFER_OVERFLOW = 111;
const ERROR_INSUFFICIENT_BUFFER = 122;
const ERROR_NO_DATA = 232;
const ERROR_CAN_NOT_COMPLETE = 1003;

const IF_TYPE_ETHERNET = 6;
const IF_TYPE_LOOPBACK = 24;

// INTERFACES

const NetInfo = abi.NetInfo;

const If = struct {
    index: u32,
    luid: u64,
    info: NetInfo,
    loopback: bool,
    // the k-th card, from 0 (its NetLuidIndex is k + 1):
    k: u32,

    fn kind(i: *const If) u32 {
        return if (i.loopback) IF_TYPE_LOOPBACK else IF_TYPE_ETHERNET;
    }

    fn up(i: *const If) bool {
        return i.loopback or i.info.flags & abi.NetFlags.link != 0;
    }

    fn mtu(i: *const If) u32 {
        return if (i.loopback) 0xFFFFFFFF else 1500;
    }

    fn speed(i: *const If) u64 {
        return if (i.loopback) 1073741824 else if (i.up()) 1_000_000_000 else 0;
    }

    fn metric(i: *const If) u32 {
        return if (i.loopback) 75 else 25;
    }

    fn dhcp(i: *const If) bool {
        return !i.loopback and i.info.flags & abi.NetFlags.dhcp != 0;
    }

    // "Ethernet", "Ethernet 2" ...; the loopback's as Windows'
    fn friendly(i: *const If, buf: []u8) []const u8 {
        if (i.loopback) return "Loopback Pseudo-Interface 1";
        if (i.k == 0) return "Ethernet";
        return std.fmt.bufPrint(buf, "Ethernet {d}", .{i.k + 1}) catch "Ethernet";
    }

    fn description(i: *const If) []const u8 {
        return if (i.loopback) "Software Loopback Interface 1" else i.info.card();
    }

    // GetAdaptersInfo's AdapterName: NETn (SYSTEM.CFG's)
    fn adapterName(i: *const If, buf: []u8) []const u8 {
        if (i.loopback) return "LOOPBACK";
        return std.fmt.bufPrint(buf, "NET{d}", .{i.info.number}) catch "NET";
    }

    // NDIS's name (ConvertInterfaceLuidToName, if_indextoname)
    fn ndisName(i: *const If, buf: []u8) []const u8 {
        if (i.loopback) return "loopback_0";
        return std.fmt.bufPrint(buf, "ethernet_{d}", .{i.k + 1}) catch "ethernet";
    }
};

fn cards() u32 {
    var n: u32 = 0;
    while (zdos.net.interface(n) != null) n += 1;
    return n;
}

fn loopbackInfo() NetInfo {
    return .{ .flags = abi.NetFlags.started | abi.NetFlags.link, .address = .{ 127, 0, 0, 1 }, .netmask = .{ 255, 0, 0, 0 } };
}

// The k-th interface: the cards, then the loopback
fn ifAt(k: u32) ?If {
    const n = cards();
    if (k < n) {
        const info = zdos.net.interface(k) orelse return null;
        return .{ .index = k + 1, .luid = @as(u64, IF_TYPE_ETHERNET) << 48 | @as(u64, k + 1) << 24, .info = info, .loopback = false, .k = k };
    }
    if (k == n) return .{ .index = n + 1, .luid = @as(u64, IF_TYPE_LOOPBACK) << 48, .info = loopbackInfo(), .loopback = true, .k = 0 };
    return null;
}

fn ifCount() u32 {
    return cards() + 1;
}

fn byIndex(index: u32) ?If {
    if (index == 0) return null;
    return ifAt(index - 1);
}

fn byLuid(luid: u64) ?If {
    var k: u32 = 0;
    while (ifAt(k)) |i| : (k += 1) if (i.luid == luid) return i;
    return null;
}

fn word(ip: [4]u8) u32 {
    return std.mem.readInt(u32, &ip, .little);
}

fn isZero(ip: [4]u8) bool {
    return word(ip) == 0;
}

fn sockaddrIn(ip: [4]u8) s.SOCKADDR_IN {
    return .{ .sin_family = AF_INET, .sin_port = 0, .sin_addr = ip };
}

fn wideInto(t: []const u8, out: []u16) void {
    const n = w.toWide(t, out[0 .. out.len - 1]);
    out[n] = 0;
}

// ROUTES

const Route = struct { dest: [4]u8, mask: [4]u8, gateway: [4]u8, i: If };

fn routes(out: []Route) usize {
    var n: usize = 0;
    var k: u32 = 0;
    while (ifAt(k)) |i| : (k += 1) {
        if (n + 2 > out.len) break;
        if (isZero(i.info.address)) continue;
        var subnet = i.info.address;
        for (&subnet, i.info.netmask) |*x, m| x.* &= m;
        out[n] = .{ .dest = subnet, .mask = i.info.netmask, .gateway = .{ 0, 0, 0, 0 }, .i = i };
        n += 1;
        if (!i.loopback and !isZero(i.info.gateway)) {
            out[n] = .{ .dest = .{ 0, 0, 0, 0 }, .mask = .{ 0, 0, 0, 0 }, .gateway = i.info.gateway, .i = i };
            n += 1;
        }
    }
    return n;
}

// The longest prefix that holds dest
fn bestRoute(dest: [4]u8) ?Route {
    var rs: [20]Route = undefined;
    var best: ?Route = null;
    var best_bits: i32 = -1;
    for (rs[0..routes(&rs)]) |r| {
        if (word(dest) & word(r.mask) != word(r.dest)) continue;
        const bits: i32 = core.maskBits(r.mask);
        if (bits > best_bits) {
            best = r;
            best_bits = bits;
        }
    }
    return best;
}

fn row2(r: Route) core.MibRow {
    return .{ .luid = r.i.luid, .index = r.i.index, .dest = core.inet(r.dest), .prefix_len = core.maskBits(r.mask), .next_hop = core.inet(r.gateway), .metric = 256, .loopback = @intFromBool(r.i.loopback) };
}

pub fn GetIpForwardTable2(family: u16, out: ?*?*anyopaque) callconv(cc) u32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    if (family != AF_UNSPEC and family != AF_INET and family != AF_INET6) return ERROR_INVALID_PARAMETER;
    var rs: [20]Route = undefined;
    const n = if (family == AF_INET6) 0 else routes(&rs);
    const size = @sizeOf(core.MibRow);
    const t = core.mibAlloc(8 + n * size) orelse return ERROR_NOT_ENOUGH_MEMORY;
    std.mem.writeInt(u32, t[0..4], @intCast(n), .little);
    for (rs[0..n], 0..) |r, k| {
        const row = row2(r);
        @memcpy(t[8 + k * size ..][0..size], std.mem.asBytes(&row));
    }
    o.* = t;
    return NO_ERROR;
}

fn row1(r: Route) s.MIB_IPFORWARDROW {
    const direct = isZero(r.gateway);
    return .{
        .dwForwardDest = word(r.dest),
        .dwForwardMask = word(r.mask),
        .dwForwardNextHop = if (direct) word(r.i.info.address) else word(r.gateway),
        .dwForwardIfIndex = r.i.index,
        .dwForwardType = if (direct) 3 else 4, // MIB_IPROUTE_TYPE_DIRECT, _INDIRECT
        .dwForwardProto = 3, // MIB_IPPROTO_NETMGMT
        .dwForwardMetric1 = r.i.metric(),
    };
}

pub fn GetIpForwardTable(out: ?*anyopaque, size: ?*u32, _: w.BOOL) callconv(cc) u32 {
    const l = size orelse return ERROR_INVALID_PARAMETER;
    var rs: [20]Route = undefined;
    const n = routes(&rs);
    const need: u32 = @intCast(4 + n * @sizeOf(s.MIB_IPFORWARDROW));
    if (out == null or l.* < need) {
        l.* = need;
        return ERROR_INSUFFICIENT_BUFFER;
    }
    const t: [*]u8 = @ptrCast(out.?);
    std.mem.writeInt(u32, t[0..4], @intCast(n), .little);
    const rows: [*]align(1) s.MIB_IPFORWARDROW = @ptrCast(t + 4);
    for (rs[0..n], 0..) |r, k| rows[k] = row1(r);
    return NO_ERROR;
}

pub fn GetBestRoute(dest: u32, _: u32, out: ?*s.MIB_IPFORWARDROW) callconv(cc) u32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    const r = bestRoute(@bitCast(dest)) orelse return ERROR_CAN_NOT_COMPLETE;
    o.* = row1(r);
    return NO_ERROR;
}

pub fn GetBestInterface(dest: u32, out: ?*u32) callconv(cc) u32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    const r = bestRoute(@bitCast(dest)) orelse return ERROR_CAN_NOT_COMPLETE;
    o.* = r.i.index;
    return NO_ERROR;
}

pub fn GetBestInterfaceEx(dest: ?*const anyopaque, out: ?*u32) callconv(cc) u32 {
    const d: *align(1) const s.SOCKADDR_IN = @ptrCast(dest orelse return ERROR_INVALID_PARAMETER);
    if (d.sin_family != AF_INET) return ERROR_INVALID_PARAMETER;
    return GetBestInterface(@bitCast(d.sin_addr), out);
}

// The route to dest (SOCKADDR_INET) and the source it would leave from
pub fn GetBestRoute2(_: ?*const u64, _: u32, _: ?*const anyopaque, dest: ?*const anyopaque, _: u32, out: ?*anyopaque, source: ?*anyopaque) callconv(cc) u32 {
    const d: *align(1) const s.SOCKADDR_IN = @ptrCast(dest orelse return ERROR_INVALID_PARAMETER);
    const o: *align(1) core.MibRow = @ptrCast(out orelse return ERROR_INVALID_PARAMETER);
    const src: *align(1) [28]u8 = @ptrCast(source orelse return ERROR_INVALID_PARAMETER);
    if (d.sin_family != AF_INET) return ERROR_INVALID_PARAMETER;
    const r = bestRoute(d.sin_addr) orelse return ERROR_CAN_NOT_COMPLETE;
    o.* = row2(r);
    src.* = core.inet(r.i.info.address);
    return NO_ERROR;
}

// ADAPTERS: every record laid out in the caller's buffer; a first
// pass with no buffer counts the bytes

const GAA_FLAG_SKIP_UNICAST = 0x1;
const GAA_FLAG_SKIP_DNS_SERVER = 0x8;
const GAA_FLAG_INCLUDE_PREFIX = 0x10;
const GAA_FLAG_SKIP_FRIENDLY_NAME = 0x20;
const GAA_FLAG_INCLUDE_GATEWAYS = 0x80;

const Lay = struct {
    buf: ?[*]u8,
    off: usize = 0,

    // room for T (aligned), null while counting
    fn take(l: *Lay, comptime T: type) ?*T {
        l.off = std.mem.alignForward(usize, l.off, @alignOf(T));
        defer l.off += @sizeOf(T);
        const b = l.buf orelse return null;
        const p: *T = @ptrCast(@alignCast(b + l.off));
        p.* = std.mem.zeroes(T);
        return p;
    }

    fn wide(l: *Lay, t: []const u8) ?[*:0]u16 {
        var tmp: [300]u16 = undefined;
        const n = w.toWide(t, tmp[0 .. tmp.len - 1]);
        l.off = std.mem.alignForward(usize, l.off, 2);
        defer l.off += (n + 1) * 2;
        const b = l.buf orelse return null;
        const p: [*]u16 = @ptrCast(@alignCast(b + l.off));
        @memcpy(p[0..n], tmp[0..n]);
        p[n] = 0;
        return @ptrCast(p);
    }

    fn narrow(l: *Lay, t: []const u8) ?[*:0]u8 {
        defer l.off += t.len + 1;
        const b = l.buf orelse return null;
        @memcpy(b[l.off..][0..t.len], t);
        b[l.off + t.len] = 0;
        return @ptrCast(b + l.off);
    }

    fn sockaddr(l: *Lay, ip: [4]u8) s.SOCKET_ADDRESS {
        const p = l.take(s.SOCKADDR_IN);
        if (p) |x| x.* = sockaddrIn(ip);
        return .{ .lpSockaddr = p, .iSockaddrLength = @sizeOf(s.SOCKADDR_IN) };
    }

    // a DNS server or gateway entry
    fn entry(l: *Lay, ip: [4]u8) ?*s.IP_ADAPTER_ADDRESS_ENTRY {
        const e = l.take(s.IP_ADAPTER_ADDRESS_ENTRY);
        const sa = l.sockaddr(ip);
        if (e) |x| {
            x.Length = @sizeOf(s.IP_ADAPTER_ADDRESS_ENTRY);
            x.Address = sa;
        }
        return e;
    }
};

fn adapter(l: *Lay, i: *const If, flags: u32) ?*s.IP_ADAPTER_ADDRESSES {
    const r = l.take(s.IP_ADAPTER_ADDRESSES);
    var nb: [32]u8 = undefined;
    var fb: [32]u8 = undefined;
    const name = l.narrow(i.adapterName(&nb));
    const suffix = l.wide("");
    const descr = l.wide(i.description());
    const friendly = if (flags & GAA_FLAG_SKIP_FRIENDLY_NAME == 0) l.wide(i.friendly(&fb)) else null;
    const info = &i.info;
    // its address:
    var uni: ?*s.IP_ADAPTER_UNICAST_ADDRESS = null;
    if (flags & GAA_FLAG_SKIP_UNICAST == 0 and !isZero(info.address)) {
        uni = l.take(s.IP_ADAPTER_UNICAST_ADDRESS);
        const sa = l.sockaddr(info.address);
        if (uni) |u| {
            const origin: i32 = if (i.loopback) 2 else if (i.dhcp()) 3 else 1; // WellKnown, Dhcp, Manual
            const life: u32 = if (i.dhcp() and info.lease_s != 0) info.lease_s else 0xFFFFFFFF;
            u.* = .{ .Length = @sizeOf(s.IP_ADAPTER_UNICAST_ADDRESS), .Flags = if (i.loopback) 0 else 1, .Next = null, .Address = sa, .PrefixOrigin = origin, .SuffixOrigin = origin, .DadState = 4, .ValidLifetime = life, .PreferredLifetime = life, .LeaseLifetime = life, .OnLinkPrefixLength = core.maskBits(info.netmask) };
        }
    }
    // its DNS servers, in order:
    var first_dns: ?*s.IP_ADAPTER_ADDRESS_ENTRY = null;
    var last_dns: ?*s.IP_ADAPTER_ADDRESS_ENTRY = null;
    if (flags & GAA_FLAG_SKIP_DNS_SERVER == 0 and !i.loopback) for (info.dns) |d| {
        if (isZero(d)) continue;
        const e = l.entry(d);
        if (last_dns) |p| p.Next = e else first_dns = e;
        if (e != null) last_dns = e;
    };
    var gw: ?*s.IP_ADAPTER_ADDRESS_ENTRY = null;
    if (flags & GAA_FLAG_INCLUDE_GATEWAYS != 0 and !i.loopback and !isZero(info.gateway)) gw = l.entry(info.gateway);
    var prefix: ?*s.IP_ADAPTER_PREFIX = null;
    if (flags & GAA_FLAG_INCLUDE_PREFIX != 0 and !isZero(info.address)) {
        prefix = l.take(s.IP_ADAPTER_PREFIX);
        var subnet = info.address;
        for (&subnet, info.netmask) |*x, m| x.* &= m;
        const sa = l.sockaddr(subnet);
        if (prefix) |p| {
            p.Length = @sizeOf(s.IP_ADAPTER_PREFIX);
            p.Address = sa;
            p.PrefixLength = core.maskBits(info.netmask);
        }
    }
    const dhcp_server: s.SOCKET_ADDRESS = if (i.dhcp() and !isZero(info.dhcp_server)) l.sockaddr(info.dhcp_server) else .{ .lpSockaddr = null, .iSockaddrLength = 0 };
    const x = r orelse return null;
    x.Length = @sizeOf(s.IP_ADAPTER_ADDRESSES);
    x.IfIndex = i.index;
    x.AdapterName = name;
    x.FirstUnicastAddress = uni;
    x.FirstDnsServerAddress = first_dns;
    x.DnsSuffix = suffix;
    x.Description = descr;
    x.FriendlyName = friendly orelse suffix;
    if (!i.loopback) {
        x.PhysicalAddress[0..6].* = info.mac;
        x.PhysicalAddressLength = 6;
    }
    // IP_ADAPTER_IPV4_ENABLED, _DHCP_ENABLED:
    x.Flags = 0x80 | @as(u32, if (i.dhcp()) 0x4 else 0);
    x.Mtu = i.mtu();
    x.IfType = i.kind();
    x.OperStatus = if (i.up()) 1 else 2; // IfOperStatusUp, _Down
    for (&x.ZoneIndices) |*z| z.* = i.index;
    x.FirstPrefix = prefix;
    x.TransmitLinkSpeed = i.speed();
    x.ReceiveLinkSpeed = i.speed();
    x.FirstGatewayAddress = gw;
    x.Ipv4Metric = i.metric();
    x.Luid = i.luid;
    x.Dhcpv4Server = dhcp_server;
    x.CompartmentId = 1;
    x.ConnectionType = 1; // NET_IF_CONNECTION_DEDICATED
    x.TunnelType = 0;
    return x;
}

pub fn GetAdaptersAddresses(family: u32, flags: u32, _: ?*anyopaque, out: ?*s.IP_ADAPTER_ADDRESSES, size: ?*u32) callconv(cc) u32 {
    const l = size orelse return ERROR_INVALID_PARAMETER;
    if (family != AF_UNSPEC and family != AF_INET and family != AF_INET6) return ERROR_INVALID_PARAMETER;
    // no IPv6:
    if (family == AF_INET6) return ERROR_NO_DATA;
    var count = Lay{ .buf = null };
    var k: u32 = 0;
    while (ifAt(k)) |i| : (k += 1) _ = adapter(&count, &i, flags);
    if (k == 0) return ERROR_NO_DATA;
    if (out == null or l.* < count.off) {
        l.* = @intCast(count.off);
        return ERROR_BUFFER_OVERFLOW;
    }
    var lay = Lay{ .buf = @ptrCast(out.?) };
    var prev: ?*s.IP_ADAPTER_ADDRESSES = null;
    k = 0;
    while (ifAt(k)) |i| : (k += 1) {
        const x = adapter(&lay, &i, flags);
        if (prev) |p| p.Next = x;
        prev = x;
    }
    return NO_ERROR;
}

// GetAdaptersInfo: the cards only (the loopback isn't one)
fn addrString(ip: [4]u8, mask: [4]u8) s.IP_ADDR_STRING {
    var r: s.IP_ADDR_STRING = .{ .Next = null, .IpAddress = @splat(0), .IpMask = @splat(0), .Context = 0 };
    _ = std.fmt.bufPrint(r.IpAddress[0..15], "{d}.{d}.{d}.{d}", .{ ip[0], ip[1], ip[2], ip[3] }) catch {};
    _ = std.fmt.bufPrint(r.IpMask[0..15], "{d}.{d}.{d}.{d}", .{ mask[0], mask[1], mask[2], mask[3] }) catch {};
    return r;
}

pub fn GetAdaptersInfo(out: ?[*]s.IP_ADAPTER_INFO, len: ?*u32) callconv(cc) u32 {
    const l = len orelse return ERROR_INVALID_PARAMETER;
    const n = cards();
    if (n == 0) return ERROR_NO_DATA;
    const need = n * @sizeOf(s.IP_ADAPTER_INFO);
    if (out == null or l.* < need) {
        l.* = need;
        return ERROR_BUFFER_OVERFLOW;
    }
    const o = out.?;
    for (0..n) |k| {
        const i = ifAt(@intCast(k)) orelse break;
        const info = &i.info;
        const r = &o[k];
        r.* = std.mem.zeroes(s.IP_ADAPTER_INFO);
        r.Next = if (k + 1 < n) &o[k + 1] else null;
        r.ComboIndex = i.index;
        r.Index = i.index;
        var nb: [32]u8 = undefined;
        const name = i.adapterName(&nb);
        @memcpy(r.AdapterName[0..name.len], name);
        const card = info.card();
        @memcpy(r.Description[0..@min(card.len, 131)], card[0..@min(card.len, 131)]);
        r.AddressLength = 6;
        r.Address[0..6].* = info.mac;
        r.Type = IF_TYPE_ETHERNET;
        r.DhcpEnabled = @intFromBool(i.dhcp());
        r.IpAddressList = addrString(info.address, info.netmask);
        r.CurrentIpAddress = &r.IpAddressList;
        r.GatewayList = addrString(info.gateway, .{ 255, 255, 255, 255 });
        r.DhcpServer = addrString(info.dhcp_server, .{ 255, 255, 255, 255 });
        r.PrimaryWinsServer = addrString(.{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 });
        r.SecondaryWinsServer = r.PrimaryWinsServer;
    }
    return NO_ERROR;
}

// The host name, DNS servers (the first card's), routing
pub fn GetNetworkParams(out: ?*s.FIXED_INFO, size: ?*u32) callconv(cc) u32 {
    const l = size orelse return ERROR_INVALID_PARAMETER;
    var dns: [8][4]u8 = undefined;
    var nd: usize = 0;
    var routing = false;
    if (ifAt(0)) |i| if (!i.loopback) {
        routing = i.info.flags & abi.NetFlags.routing != 0;
        for (i.info.dns) |d| if (!isZero(d)) {
            dns[nd] = d;
            nd += 1;
        };
    };
    const extra = if (nd > 1) nd - 1 else 0;
    const need: u32 = @intCast(@sizeOf(s.FIXED_INFO) + extra * @sizeOf(s.IP_ADDR_STRING));
    if (out == null or l.* < need) {
        l.* = need;
        return ERROR_BUFFER_OVERFLOW;
    }
    const o = out.?;
    o.* = std.mem.zeroes(s.FIXED_INFO);
    var hb: [64]u8 = undefined;
    const host = core.hostName(&hb);
    @memcpy(o.HostName[0..@min(host.len, 128)], host[0..@min(host.len, 128)]);
    o.NodeType = 1; // BROADCAST_NODETYPE
    o.EnableRouting = @intFromBool(routing);
    o.EnableDns = 1;
    if (nd > 0) {
        o.DnsServerList = addrString(dns[0], .{ 255, 255, 255, 255 });
        o.CurrentDnsServer = &o.DnsServerList;
        const more: [*]s.IP_ADDR_STRING = @ptrCast(@as([*]s.FIXED_INFO, @ptrCast(o)) + 1);
        var prev = &o.DnsServerList;
        for (dns[1..nd], 0..) |d, k| {
            more[k] = addrString(d, .{ 255, 255, 255, 255 });
            prev.Next = &more[k];
            prev = &more[k];
        }
    }
    return NO_ERROR;
}

pub fn GetNumberOfInterfaces(out: ?*u32) callconv(cc) u32 {
    (out orelse return ERROR_INVALID_PARAMETER).* = ifCount();
    return NO_ERROR;
}

pub fn GetFriendlyIfIndex(index: u32) callconv(cc) u32 {
    return index;
}

// INTERFACE TABLES

fn ifRow2(i: *const If, r: *s.MIB_IF_ROW2) void {
    r.* = std.mem.zeroes(s.MIB_IF_ROW2);
    r.InterfaceLuid = i.luid;
    r.InterfaceIndex = i.index;
    var fb: [32]u8 = undefined;
    wideInto(i.friendly(&fb), &r.Alias);
    wideInto(i.description(), &r.Description);
    if (!i.loopback) {
        r.PhysicalAddressLength = 6;
        r.PhysicalAddress[0..6].* = i.info.mac;
        r.PermanentPhysicalAddress[0..6].* = i.info.mac;
    }
    r.Mtu = i.mtu();
    r.Type = i.kind();
    // NdisMedium802_3 / NdisMediumLoopback, NdisPhysicalMedium802_3:
    r.MediaType = if (i.loopback) 0x11 else 0;
    r.PhysicalMediumType = if (i.loopback) 0 else 14;
    // NET_IF_ACCESS_LOOPBACK / _BROADCAST:
    r.AccessType = if (i.loopback) 1 else 2;
    // HardwareInterface, ConnectorPresent:
    r.InterfaceAndOperStatusFlags = if (i.loopback) 0 else 0x5;
    r.OperStatus = if (i.up()) 1 else 2;
    r.AdminStatus = 1;
    r.MediaConnectState = if (i.up()) 1 else 2;
    r.ConnectionType = 1;
    r.TransmitLinkSpeed = i.speed();
    r.ReceiveLinkSpeed = i.speed();
    // InUcastPkts, OutUcastPkts:
    r.counters[1] = i.info.rx_frames;
    r.counters[10] = i.info.tx_frames;
}

fn table(comptime Row: type, rows: usize, out: ?*?*anyopaque) ?[*]Row {
    const t = core.mibAlloc(8 + rows * @sizeOf(Row)) orelse return null;
    std.mem.writeInt(u32, t[0..4], @intCast(rows), .little);
    out.?.* = t;
    return @ptrCast(@alignCast(t + 8));
}

pub fn GetIfTable2(out: ?*?*anyopaque) callconv(cc) u32 {
    if (out == null) return ERROR_INVALID_PARAMETER;
    const n = ifCount();
    const rows = table(s.MIB_IF_ROW2, n, out) orelse return ERROR_NOT_ENOUGH_MEMORY;
    for (0..n) |k| {
        const i = ifAt(@intCast(k)) orelse break;
        ifRow2(&i, &rows[k]);
    }
    return NO_ERROR;
}

pub fn GetIfTable2Ex(_: u32, out: ?*?*anyopaque) callconv(cc) u32 {
    return GetIfTable2(out);
}

// By its InterfaceLuid, else its InterfaceIndex
pub fn GetIfEntry2(row: ?*s.MIB_IF_ROW2) callconv(cc) u32 {
    const r = row orelse return ERROR_INVALID_PARAMETER;
    const i = (if (r.InterfaceLuid != 0) byLuid(r.InterfaceLuid) else byIndex(r.InterfaceIndex)) orelse return ERROR_FILE_NOT_FOUND;
    ifRow2(&i, r);
    return NO_ERROR;
}

fn ifRow1(i: *const If, r: *s.MIB_IFROW) void {
    r.* = std.mem.zeroes(s.MIB_IFROW);
    var nb: [32]u8 = undefined;
    var name: [64]u8 = undefined;
    wideInto(std.fmt.bufPrint(&name, "\\DEVICE\\TCPIP_{s}", .{i.adapterName(&nb)}) catch "", &r.wszName);
    r.dwIndex = i.index;
    r.dwType = i.kind();
    r.dwMtu = i.mtu();
    r.dwSpeed = @intCast(@min(i.speed(), 0xFFFFFFFF));
    if (!i.loopback) {
        r.dwPhysAddrLen = 6;
        r.bPhysAddr[0..6].* = i.info.mac;
    }
    r.dwAdminStatus = 1;
    // MIB_IF_OPER_STATUS_OPERATIONAL / _NON_OPERATIONAL:
    r.dwOperStatus = if (i.up()) 5 else 0;
    r.counters[1] = @truncate(i.info.rx_frames);
    r.counters[7] = @truncate(i.info.tx_frames);
    const d = i.description();
    const n = @min(d.len, 255);
    @memcpy(r.bDescr[0..n], d[0..n]);
    r.dwDescrLen = @intCast(n + 1);
}

pub fn GetIfTable(out: ?*anyopaque, size: ?*u32, _: w.BOOL) callconv(cc) u32 {
    const l = size orelse return ERROR_INVALID_PARAMETER;
    const n = ifCount();
    const need: u32 = @intCast(4 + n * @sizeOf(s.MIB_IFROW));
    if (out == null or l.* < need) {
        l.* = need;
        return ERROR_INSUFFICIENT_BUFFER;
    }
    const t: [*]u8 = @ptrCast(out.?);
    std.mem.writeInt(u32, t[0..4], n, .little);
    const rows: [*]align(1) s.MIB_IFROW = @ptrCast(t + 4);
    for (0..n) |k| {
        const i = ifAt(@intCast(k)) orelse break;
        var r: s.MIB_IFROW = undefined;
        ifRow1(&i, &r);
        rows[k] = r;
    }
    return NO_ERROR;
}

// By its dwIndex
pub fn GetIfEntry(row: ?*s.MIB_IFROW) callconv(cc) u32 {
    const r = row orelse return ERROR_INVALID_PARAMETER;
    const i = byIndex(r.dwIndex) orelse return ERROR_INVALID_PARAMETER;
    ifRow1(&i, r);
    return NO_ERROR;
}

pub fn GetIpAddrTable(out: ?*anyopaque, size: ?*u32, _: w.BOOL) callconv(cc) u32 {
    const l = size orelse return ERROR_INVALID_PARAMETER;
    var rows: [16]s.MIB_IPADDRROW = undefined;
    var n: usize = 0;
    var k: u32 = 0;
    while (ifAt(k)) |i| : (k += 1) {
        if (isZero(i.info.address) or n == rows.len) continue;
        rows[n] = .{ .dwAddr = word(i.info.address), .dwIndex = i.index, .dwMask = word(i.info.netmask), .dwBCastAddr = 1, .dwReasmSize = 65535, .wType = 1 };
        n += 1;
    }
    const need: u32 = @intCast(4 + n * @sizeOf(s.MIB_IPADDRROW));
    if (out == null or l.* < need) {
        l.* = need;
        return ERROR_INSUFFICIENT_BUFFER;
    }
    const t: [*]u8 = @ptrCast(out.?);
    std.mem.writeInt(u32, t[0..4], @intCast(n), .little);
    @memcpy(t[4..][0 .. n * @sizeOf(s.MIB_IPADDRROW)], std.mem.sliceAsBytes(rows[0..n]));
    return NO_ERROR;
}

fn ipIfRow(i: *const If) s.MIB_IPINTERFACE_ROW {
    var r = std.mem.zeroes(s.MIB_IPINTERFACE_ROW);
    r.Family = AF_INET;
    r.InterfaceLuid = i.luid;
    r.InterfaceIndex = i.index;
    r.MaxReassemblySize = 65535;
    r.MinRouterAdvertisementInterval = 200;
    r.MaxRouterAdvertisementInterval = 600;
    // forwarding (flag 1), automatic metric (4), neighbour
    // unreachability detection (5):
    r.flags[1] = @intFromBool(i.info.flags & abi.NetFlags.routing != 0);
    r.flags[4] = 1;
    r.flags[5] = 1;
    r.RouterDiscoveryBehavior = 2; // RouterDiscoveryDhcp
    r.DadTransmits = if (i.loopback) 0 else 3;
    r.BaseReachableTime = 30000;
    r.RetransmitTime = 1000;
    r.PathMtuDiscoveryTimeout = 600000;
    r.LinkLocalAddressBehavior = 1; // LinkLocalDelayed
    r.LinkLocalAddressTimeout = 6000;
    for (&r.ZoneIndices) |*z| z.* = i.index;
    r.Metric = i.metric();
    r.NlMtu = i.mtu();
    r.Connected = @intFromBool(i.up());
    r.SupportsNeighborDiscovery = @intFromBool(!i.loopback);
    r.ReachableTime = 30000;
    return r;
}

pub fn GetIpInterfaceTable(family: u16, out: ?*?*anyopaque) callconv(cc) u32 {
    if (out == null) return ERROR_INVALID_PARAMETER;
    if (family != AF_UNSPEC and family != AF_INET and family != AF_INET6) return ERROR_INVALID_PARAMETER;
    const n: u32 = if (family == AF_INET6) 0 else ifCount();
    const rows = table(s.MIB_IPINTERFACE_ROW, n, out) orelse return ERROR_NOT_ENOUGH_MEMORY;
    for (0..n) |k| {
        const i = ifAt(@intCast(k)) orelse break;
        rows[k] = ipIfRow(&i);
    }
    return NO_ERROR;
}

pub fn GetUnicastIpAddressTable(family: u16, out: ?*?*anyopaque) callconv(cc) u32 {
    if (out == null) return ERROR_INVALID_PARAMETER;
    if (family != AF_UNSPEC and family != AF_INET and family != AF_INET6) return ERROR_INVALID_PARAMETER;
    var list: [16]If = undefined;
    var n: usize = 0;
    var k: u32 = 0;
    while (ifAt(k)) |i| : (k += 1) {
        if (family == AF_INET6 or isZero(i.info.address) or n == list.len) continue;
        list[n] = i;
        n += 1;
    }
    const rows = table(s.MIB_UNICASTIPADDRESS_ROW, n, out) orelse return ERROR_NOT_ENOUGH_MEMORY;
    for (list[0..n], 0..) |i, j| {
        var r = std.mem.zeroes(s.MIB_UNICASTIPADDRESS_ROW);
        r.Address = core.inet(i.info.address);
        r.InterfaceLuid = i.luid;
        r.InterfaceIndex = i.index;
        const origin: i32 = if (i.loopback) 2 else if (i.dhcp()) 3 else 1;
        r.PrefixOrigin = origin;
        r.SuffixOrigin = origin;
        r.ValidLifetime = 0xFFFFFFFF;
        r.PreferredLifetime = 0xFFFFFFFF;
        r.OnLinkPrefixLength = core.maskBits(i.info.netmask);
        r.DadState = 4; // IpDadStatePreferred
        rows[j] = r;
    }
    return NO_ERROR;
}

// The neighbours ZDOS knows (its ARP table), on the card whose
// subnet holds them
pub fn GetIpNetTable2(family: u16, out: ?*?*anyopaque) callconv(cc) u32 {
    if (out == null) return ERROR_INVALID_PARAMETER;
    if (family != AF_UNSPEC and family != AF_INET and family != AF_INET6) return ERROR_INVALID_PARAMETER;
    var arp: [64]abi.ArpEntry = undefined;
    var n: usize = 0;
    if (family != AF_INET6) while (n < arp.len) : (n += 1) {
        arp[n] = zdos.net.arpEntry(@intCast(n)) orelse break;
    };
    const rows = table(s.MIB_IPNET_ROW2, n, out) orelse return ERROR_NOT_ENOUGH_MEMORY;
    for (arp[0..n], 0..) |e, k| {
        var r = std.mem.zeroes(s.MIB_IPNET_ROW2);
        r.Address = core.inet(e.address);
        if (bestRoute(e.address)) |rt| {
            r.InterfaceIndex = rt.i.index;
            r.InterfaceLuid = rt.i.luid;
        }
        r.PhysicalAddress[0..6].* = e.mac;
        r.PhysicalAddressLength = 6;
        // NlnsPermanent / NlnsReachable:
        r.State = if (e.is_static) 6 else 4;
        rows[k] = r;
    }
    return NO_ERROR;
}

// NAMES AND NUMBERS

pub fn ConvertInterfaceLuidToIndex(luid: ?*const u64, out: ?*u32) callconv(cc) u32 {
    const l = luid orelse return ERROR_INVALID_PARAMETER;
    const o = out orelse return ERROR_INVALID_PARAMETER;
    o.* = (byLuid(l.*) orelse return ERROR_FILE_NOT_FOUND).index;
    return NO_ERROR;
}

pub fn ConvertInterfaceIndexToLuid(index: u32, out: ?*u64) callconv(cc) u32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    o.* = 0;
    o.* = (byIndex(index) orelse return ERROR_FILE_NOT_FOUND).luid;
    return NO_ERROR;
}

pub fn ConvertInterfaceLuidToNameA(luid: ?*const u64, out: ?[*]u8, len: usize) callconv(cc) u32 {
    const l = luid orelse return ERROR_INVALID_PARAMETER;
    const o = out orelse return ERROR_INVALID_PARAMETER;
    const i = byLuid(l.*) orelse return ERROR_INVALID_PARAMETER;
    var b: [32]u8 = undefined;
    const t = i.ndisName(&b);
    if (len < t.len + 1) return ERROR_NOT_ENOUGH_MEMORY;
    @memcpy(o[0..t.len], t);
    o[t.len] = 0;
    return NO_ERROR;
}

pub fn ConvertInterfaceLuidToNameW(luid: ?*const u64, out: ?[*]u16, len: usize) callconv(cc) u32 {
    const l = luid orelse return ERROR_INVALID_PARAMETER;
    const o = out orelse return ERROR_INVALID_PARAMETER;
    const i = byLuid(l.*) orelse return ERROR_INVALID_PARAMETER;
    var b: [32]u8 = undefined;
    const t = i.ndisName(&b);
    if (len < t.len + 1) return ERROR_NOT_ENOUGH_MEMORY;
    for (t, 0..) |c, k| o[k] = c;
    o[t.len] = 0;
    return NO_ERROR;
}

fn byName(name: []const u8) ?If {
    var b: [32]u8 = undefined;
    var k: u32 = 0;
    while (ifAt(k)) |i| : (k += 1) if (std.ascii.eqlIgnoreCase(i.ndisName(&b), name)) return i;
    return null;
}

pub fn ConvertInterfaceNameToLuidA(name: ?[*:0]const u8, out: ?*u64) callconv(cc) u32 {
    const n = name orelse return ERROR_INVALID_PARAMETER;
    const o = out orelse return ERROR_INVALID_PARAMETER;
    o.* = (byName(std.mem.span(n)) orelse return ERROR_INVALID_NAME).luid;
    return NO_ERROR;
}

const ERROR_INVALID_NAME = 123;

pub fn ConvertInterfaceNameToLuidW(name: ?[*:0]const u16, out: ?*u64) callconv(cc) u32 {
    var b: [64]u8 = undefined;
    const n = w.fromWide(name orelse return ERROR_INVALID_PARAMETER, -1, &b);
    const o = out orelse return ERROR_INVALID_PARAMETER;
    o.* = (byName(n) orelse return ERROR_INVALID_NAME).luid;
    return NO_ERROR;
}

// 0: no such interface
pub fn if_nametoindex(name: ?[*:0]const u8) callconv(cc) u32 {
    const n = name orelse return 0;
    return (byName(std.mem.span(n)) orelse return 0).index;
}

// Into buf (IF_NAMESIZE, 256): buf, or null
pub fn if_indextoname(index: u32, buf: ?[*]u8) callconv(cc) ?[*]u8 {
    const o = buf orelse return null;
    const i = byIndex(index) orelse return null;
    var b: [32]u8 = undefined;
    const t = i.ndisName(&b);
    @memcpy(o[0..t.len], t);
    o[t.len] = 0;
    return o;
}

// CHANGE NOTICES: none ever come; with InitialNotification the
// callback is called once (MibInitialNotification, no row) by a
// thread of its own, as Windows does. A notice is freed by the
// cancel, or by its thread if cancelled before it ran.

const Callback = *const fn (?*anyopaque, ?*anyopaque, i32) callconv(cc) void;
const notice_tag: u32 = 0x4E4F5443; // "NOTC"
const pending = 0;
const running = 1;
const finished = 2;
const cancelled = 3;

const Notice = struct {
    tag: u32 = notice_tag,
    cb: Callback,
    ctx: ?*anyopaque,
    state: std.atomic.Value(u32),
};

fn noticeThread(arg: ?*anyopaque) callconv(cc) u32 {
    const n: *Notice = @ptrCast(@alignCast(arg.?));
    if (n.state.cmpxchgStrong(pending, running, .acq_rel, .acquire) != null) {
        n.tag = 0;
        a.destroy(n);
        return 0;
    }
    n.cb(n.ctx, null, 3); // MibInitialNotification
    n.state.store(finished, .release);
    return 0;
}

fn notify(cb: ?*const anyopaque, ctx: ?*anyopaque, initial: u8, out: ?*usize) u32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    const f: Callback = @ptrCast(@alignCast(cb orelse return ERROR_INVALID_PARAMETER));
    const n = a.create(Notice) catch return ERROR_NOT_ENOUGH_MEMORY;
    n.* = .{ .cb = f, .ctx = ctx, .state = .init(if (initial != 0) pending else finished) };
    if (initial != 0) {
        const t = core.K().CreateThread(null, 0, &noticeThread, n, 0, null);
        if (t == 0) {
            a.destroy(n);
            return ERROR_NOT_ENOUGH_MEMORY;
        }
        _ = core.K().CloseHandle(t);
    }
    o.* = @intFromPtr(n);
    return NO_ERROR;
}

pub fn NotifyRouteChange2(_: u16, cb: ?*const anyopaque, ctx: ?*anyopaque, initial: u8, out: ?*usize) callconv(cc) u32 {
    return notify(cb, ctx, initial, out);
}

pub fn NotifyIpInterfaceChange(_: u16, cb: ?*const anyopaque, ctx: ?*anyopaque, initial: u8, out: ?*usize) callconv(cc) u32 {
    return notify(cb, ctx, initial, out);
}

pub fn NotifyUnicastIpAddressChange(_: u16, cb: ?*const anyopaque, ctx: ?*anyopaque, initial: u8, out: ?*usize) callconv(cc) u32 {
    return notify(cb, ctx, initial, out);
}

// No callback runs after it returns
pub fn CancelMibChangeNotify2(h: usize) callconv(cc) u32 {
    if (h == 0) return ERROR_INVALID_PARAMETER;
    const n: *Notice = @ptrFromInt(h);
    if (n.tag != notice_tag) return ERROR_INVALID_PARAMETER;
    // its thread hasn't run yet, it frees n:
    if (n.state.cmpxchgStrong(pending, cancelled, .acq_rel, .acquire) == null) return NO_ERROR;
    while (n.state.load(.acquire) == running) core.K().Sleep(1);
    n.tag = 0;
    a.destroy(n);
    return NO_ERROR;
}

// ADAPTERS BY NAME: IP_INTERFACE_INFO's maps ("\DEVICE\TCPIP_NETn",
// the cards only); DHCP's leases are ZDOS's (its DHCP service)

const map_size = 4 + 128 * 2; // IP_ADAPTER_INDEX_MAP
const tcpip = "\\DEVICE\\TCPIP_";

pub fn GetInterfaceInfo(out: ?[*]u8, len: ?*u32) callconv(cc) u32 {
    const l = len orelse return ERROR_INVALID_PARAMETER;
    const n = cards();
    const need: u32 = @intCast(4 + n * map_size);
    if (out == null or l.* < need) {
        l.* = need;
        return ERROR_INSUFFICIENT_BUFFER;
    }
    const o = out.?;
    @memset(o[0..need], 0);
    std.mem.writeInt(u32, o[0..4], n, .little);
    for (0..n) |k| {
        const i = ifAt(@intCast(k)) orelse break;
        const m = o + 4 + k * map_size;
        std.mem.writeInt(u32, m[0..4], i.index, .little);
        var nb: [32]u8 = undefined;
        var fb: [64]u8 = undefined;
        const full = std.fmt.bufPrint(&fb, "{s}{s}", .{ tcpip, i.adapterName(&nb) }) catch tcpip;
        for (full, 0..) |c, j| std.mem.writeInt(u16, m[4 + j * 2 ..][0..2], c, .little);
    }
    l.* = need;
    return NO_ERROR;
}

pub fn GetAdapterIndex(name: ?[*:0]const u16, out: ?*u32) callconv(cc) u32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    var b: [128]u8 = undefined;
    var t = w.fromWide(name orelse return ERROR_INVALID_PARAMETER, -1, &b);
    if (t.len >= tcpip.len and std.ascii.eqlIgnoreCase(t[0..tcpip.len], tcpip)) t = t[tcpip.len..];
    var k: u32 = 0;
    while (k < cards()) : (k += 1) {
        const i = ifAt(k) orelse break;
        var nb: [32]u8 = undefined;
        if (std.ascii.eqlIgnoreCase(i.adapterName(&nb), t)) {
            o.* = i.index;
            return NO_ERROR;
        }
    }
    return ERROR_INVALID_PARAMETER;
}

pub fn IpReleaseAddress(_: ?*anyopaque) callconv(cc) u32 {
    return 50; // ERROR_NOT_SUPPORTED
}

pub fn IpRenewAddress(_: ?*anyopaque) callconv(cc) u32 {
    return 50;
}

// ADDRESS CHANGES: none are told (as the MIB notices); waiting
// without an OVERLAPPED waits for good
pub fn NotifyAddrChange(h: ?*usize, ov: ?*anyopaque) callconv(cc) u32 {
    if (h == null and ov == null) {
        while (true) core.K().Sleep(0xFFFFFFFF);
    }
    if (h) |p| p.* = 0;
    return 997; // ERROR_IO_PENDING
}

pub fn NotifyRouteChange(h: ?*usize, ov: ?*anyopaque) callconv(cc) u32 {
    return NotifyAddrChange(h, ov);
}

pub fn CancelIPChangeNotify(ov: ?*anyopaque) callconv(cc) w.BOOL {
    return @intFromBool(ov != null);
}
