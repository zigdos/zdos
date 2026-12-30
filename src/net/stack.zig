// lwIP for the ZDOS kernel: the interfaces (a
// card each, or a bridge of several cards;
// lwIP's loopback), routes, DNS, ping, ARP, the
// connection list and sockets on lwIP's raw API.
// Everything here runs under net.zig's lock (the
// kernel lock, or the network core's spin lock):
// lwIP is never entered twice. Events wake the
// waiters of an object through net.wake.
const std = @import("std");
const net = @import("net.zig");
const platform = @import("../platform.zig");
const nat_z = @import("nat.zig");
const opt_z = @import("lwip/opt.zig");
const arch_z = @import("lwip/arch.zig");
const err_z = @import("lwip/err.zig");
const def_z = @import("lwip/core/def.zig");
const pbuf_z = @import("lwip/core/pbuf.zig");
const memp_z = @import("lwip/core/memp.zig");
const netif_z = @import("lwip/core/netif.zig");
const ip_z = @import("lwip/core/ip.zig");
const ip_addr_z = @import("lwip/core/ip_addr.zig");
const init_z = @import("lwip/core/init.zig");
const timeouts_z = @import("lwip/core/timeouts.zig");
const raw_z = @import("lwip/core/raw.zig");
const udp_z = @import("lwip/core/udp.zig");
const tcp_z = @import("lwip/core/tcp.zig");
const tcp_out_z = @import("lwip/core/tcp_out.zig");
const tcp_in_z = @import("lwip/core/tcp_in.zig");
const dns_z = @import("lwip/core/dns.zig");
const inet_chksum_z = @import("lwip/core/inet_chksum.zig");
const ip4_addr_z = @import("lwip/core/ipv4/ip4_addr.zig");
const ip4_z = @import("lwip/core/ipv4/ip4.zig");
const dhcp_z = @import("lwip/core/ipv4/dhcp.zig");
const etharp_z = @import("lwip/core/ipv4/etharp.zig");
const ethernet_z = @import("lwip/netif/ethernet.zig");
const ethernet_p = @import("lwip/prot/ethernet.zig");
const ip4_p = @import("lwip/prot/ip4.zig");
const ip_p = @import("lwip/prot/ip.zig");
const icmp_p = @import("lwip/prot/icmp.zig");

const err_t = err_z.err_t;

// Addresses as lwIP keeps them: network byte order in a 32-bit word
pub const max_cards = 8; // cards, and interfaces
pub const max_routes = 16;

// An interface: one card, or a bridge
// of several (its ports: card numbers)
pub const Setup = struct {
    mac: [6]u8,
    dhcp: u8,
    link_up: u8,
    ip: u32 = 0,
    mask: u32 = 0,
    gateway: u32 = 0,
    ports: [max_cards]u8 = @splat(0),
    port_count: u8 = 0,
};

pub const Config = struct {
    ip: u32,
    mask: u32,
    gateway: u32,
    dns: [8]u32,
    lease_s: u32,
    dhcp_server: u32,
    mac: [6]u8,
    link_up: u8,
    dhcp: u8,
    dhcp_bound: u8,
    is_default: u8, // the default route goes out here
};

pub const PingReply = struct {
    rtt: u32,
    from: u32,
    bytes: u16,
    ttl: u8,
};

// A ping result: waiting, or how it ended
pub const ping_state = struct {
    pub const waiting = 1;
    pub const reply = 2;
    pub const host_unreachable = 3;
    pub const ttl_expired = 4;
};

pub const Connection = struct {
    local: u32,
    remote: u32,
    local_port: u16,
    remote_port: u16,
    rx_queued: u32,
    tx_queued: u32,
    proto: u8, // 6 TCP, 17 UDP
    state: u8, // TCP: lwIP's enum tcp_state
};

pub const socket_kind = struct {
    pub const tcp = 1;
    pub const udp = 2;
};

// Results of the socket operations: >= 0 success (a count where
// one is due)
pub const status = struct {
    pub const ok = 0;
    pub const would_block = -1;
    pub const in_progress = -2;
    pub const already = -3;
    pub const no_memory = -4;
    pub const in_use = -5;
    pub const host_unreachable = -6;
    pub const is_connected = -7;
    pub const not_connected = -8;
    pub const reset = -9;
    pub const aborted = -10;
    pub const timed_out = -11;
    pub const invalid = -12;
    pub const shut_down = -13;
    pub const too_big = -14;
    pub const failed = -15;
    pub const refused = -16;
};

// socketState bits
pub const socket_event = struct {
    pub const readable = 1;
    pub const writable = 2;
    pub const hangup = 4;
    pub const failed = 8;
    pub const connecting = 16;
    pub const connected = 32;
};

pub const socket_option = struct {
    pub const reuse_address = 1;
    pub const keepalive = 2;
    pub const broadcast = 3;
    pub const no_delay = 4;
    pub const ttl = 5;
    pub const keep_idle = 6;
};

fn sysNow() u32 {
    return arch_z.sys_now();
}

fn ix(i: i32) usize {
    return @intCast(i);
}

// INTERFACES

// An interface: one card, or a bridge of several (its ports)
const Iface = struct {
    n: netif_z.netif,
    ports: [max_cards]u8,
    port_count: u8,
};

var ifaces: [max_cards]Iface = std.mem.zeroes([max_cards]Iface);
var iface_count: i32 = 0;
var card_iface: [max_cards]i8 = [_]i8{0} ** max_cards; // the interface a card belongs to, -1 none
var card_up: [max_cards]u8 = [_]u8{0} ** max_cards;
var forwarding: u8 = 0; // ROUTING=true
var static_dns: [opt_z.DNS_MAX_SERVERS]ip4_addr_z.ip4_addr_t = std.mem.zeroes([opt_z.DNS_MAX_SERVERS]ip4_addr_z.ip4_addr_t); // DNS= of SYSTEM.CFG: replaces DHCP's
var static_dns_count: u8 = 0;
var frame_out: [1536]u8 = undefined;

fn ifaceOf(n: *netif_z.netif) *Iface {
    return @ptrCast(@alignCast(n.state.?));
}

fn ifaceIndex(f: *const Iface) i32 {
    return @intCast((@intFromPtr(f) - @intFromPtr(&ifaces[0])) / @sizeOf(Iface));
}

// Short frames padded to Ethernet's 60 bytes: not every card
// does it (QEMU's e1000e doesn't), and some receivers drop
// runts (an ARP is 42 bytes)
const MIN_FRAME = 60;

fn linkOutput(n: *netif_z.netif, p: *pbuf_z.pbuf) err_t {
    const f = ifaceOf(n);
    if (p.tot_len > frame_out.len) return err_z.ERR_BUF;
    _ = pbuf_z.pbuf_copy_partial(p, &frame_out, p.tot_len, 0);
    var len: usize = p.tot_len;
    if (len < MIN_FRAME) {
        arch_z.memset(frame_out[len..].ptr, 0, MIN_FRAME - len);
        len = MIN_FRAME;
    }
    if (f.port_count > 1) {
        bridgeOutput(f, &frame_out, len);
        return err_z.ERR_OK;
    }
    return if (net.linkSend(f.ports[0], &frame_out, len)) err_z.ERR_OK else err_z.ERR_IF;
}

fn interfaceInit(n: *netif_z.netif) err_t {
    const f = ifaceOf(n);
    n.name[0] = if (f.port_count > 1) 'b' else 'e';
    n.name[1] = if (f.port_count > 1) 'r' else 'n';
    n.output = etharp_z.etharp_output;
    n.linkoutput = linkOutput;
    n.mtu = 1500;
    n.hwaddr_len = ethernet_p.ETH_HWADDR_LEN;
    n.flags = netif_z.NETIF_FLAG_BROADCAST | netif_z.NETIF_FLAG_ETHARP | netif_z.NETIF_FLAG_ETHERNET;
    n.hostname = "zdos";
    return err_z.ERR_OK;
}

fn useStaticDns() void {
    if (static_dns_count == 0) return;
    var i: u8 = 0;
    while (i < opt_z.DNS_MAX_SERVERS) : (i += 1) {
        var a: ip_addr_z.ip_addr_t = undefined;
        ip_addr_z.ip_addr_copy_from_ip4(&a, static_dns[i]);
        dns_z.dns_setserver(i, &a);
    }
}

// The default route: the first interface with a router and a
// link, else the first one with a router
fn chooseDefault() void {
    var first: ?*netif_z.netif = null;
    var i: i32 = 0;
    while (i < iface_count) : (i += 1) {
        const n = &ifaces[ix(i)].n;
        if (ip4_addr_z.ip4_addr_isany_val(netif_z.netif_ip4_gw(n).*)) continue;
        if (netif_z.netif_is_link_up(n) != 0) return netif_z.netif_set_default(n);
        if (first == null) first = n;
    }
    if (iface_count > 0) netif_z.netif_set_default(first orelse &ifaces[0].n);
}

// An address came or went (DHCP): DNS= stays
fn statusChanged(n: *netif_z.netif) void {
    useStaticDns();
    chooseDefault();
    net.wake(n);
}

pub fn start(dns: *const [8]u32, forward: bool) void {
    init_z.lwip_init();
    tcp_in_z.listen_full = listenFull;
    var i: u8 = 0;
    while (i < opt_z.DNS_MAX_SERVERS) : (i += 1) {
        ip4_addr_z.ip4_addr_set_u32(&static_dns[i], dns[i]);
        if (dns[i] != 0) static_dns_count += 1;
    }
    var c: usize = 0;
    while (c < max_cards) : (c += 1) card_iface[c] = -1;
    forwarding = if (forward) 1 else 0;
    useStaticDns();
}

// A new interface: its number (0 ...), -1 if there is no room
pub fn addInterface(s: *const Setup) i32 {
    if (iface_count == max_cards or s.port_count == 0 or s.port_count > max_cards) return -1;
    const f = &ifaces[ix(iface_count)];
    arch_z.memset(f, 0, @sizeOf(Iface));
    arch_z.MEMCPY(&f.ports, &s.ports, s.port_count);
    f.port_count = s.port_count;
    var i: usize = 0;
    while (i < s.port_count) : (i += 1) {
        if (s.ports[i] >= max_cards) return -1;
        card_iface[s.ports[i]] = @intCast(iface_count);
        card_up[s.ports[i]] = s.link_up;
    }
    var ip: ip4_addr_z.ip4_addr_t = undefined;
    var mask: ip4_addr_z.ip4_addr_t = undefined;
    var gw: ip4_addr_z.ip4_addr_t = undefined;
    ip4_addr_z.ip4_addr_set_u32(&ip, s.ip);
    ip4_addr_z.ip4_addr_set_u32(&mask, s.mask);
    ip4_addr_z.ip4_addr_set_u32(&gw, s.gateway);
    _ = netif_z.netif_add(&f.n, &ip, &mask, &gw, f, interfaceInit, ethernet_z.ethernet_input);
    arch_z.MEMCPY(&f.n.hwaddr, &s.mac, ethernet_p.ETH_HWADDR_LEN);
    netif_z.netif_set_status_callback(&f.n, statusChanged);
    netif_z.netif_set_up(&f.n);
    if (s.link_up != 0) netif_z.netif_set_link_up(&f.n);
    iface_count += 1;
    chooseDefault();
    if (s.dhcp != 0) _ = dhcp_z.dhcp_start(&f.n);
    return iface_count - 1;
}

// A card's cable: a bridge's link is up while one of its ports' is
pub fn setLink(card: i32, up: bool) void {
    if (card < 0 or card >= max_cards or card_iface[ix(card)] < 0) return;
    card_up[ix(card)] = if (up) 1 else 0;
    const f = &ifaces[@intCast(card_iface[ix(card)])];
    var any: u8 = 0;
    var i: usize = 0;
    while (i < f.port_count) : (i += 1) any |= card_up[f.ports[i]];
    if (any != 0 and netif_z.netif_is_link_up(&f.n) == 0) netif_z.netif_set_link_up(&f.n);
    if (any == 0 and netif_z.netif_is_link_up(&f.n) != 0) netif_z.netif_set_link_down(&f.n);
    chooseDefault();
}

fn deliver(f: *Iface, frame: [*]const u8, len: usize) void {
    const p = pbuf_z.pbuf_alloc(pbuf_z.PBUF_RAW, @intCast(len), pbuf_z.PBUF_POOL) orelse return; // out of buffers: dropped, as a busy card would
    _ = pbuf_z.pbuf_take(p, frame, @intCast(len));
    if (f.n.input.?(p, &f.n) != err_z.ERR_OK) _ = pbuf_z.pbuf_free(p);
}

// A frame a card received (copied: the driver keeps its buffer)
pub fn input(card: i32, frame: [*]const u8, len: usize) void {
    if (len < ethernet_p.SIZEOF_ETH_HDR or len > 0xFFFF or card < 0 or card >= max_cards or card_iface[ix(card)] < 0) return;
    const f = &ifaces[@intCast(card_iface[ix(card)])];
    if (f.port_count > 1) {
        bridgeInput(f, card, frame, len);
    } else {
        deliver(f, frame, len);
    }
}

pub fn timers() void {
    timeouts_z.sys_check_timeouts();
    wakeStarved();
}

// Whether lwIP sent itself packets (lo, an interface's own address)
pub fn loopWaiting() bool {
    var n = netif_z.netif_list;
    while (n != null) : (n = n.?.next) {
        if (n.?.loop_first != null) return true;
    }
    return false;
}

// Those packets delivered, and what they bring about (replies,
// ACKs): true if there were some
pub fn loop() bool {
    if (!loopWaiting()) return false;
    netif_z.netif_poll_all();
    return true;
}

// Milliseconds until a timer is due (0xFFFFFFFF: none)
pub fn sleepTime() u32 {
    return timeouts_z.sys_timeouts_sleeptime();
}

// Interface i's settings: false if there is none
pub fn interfaceConfig(i: i32, c: *Config) bool {
    if (i < 0 or i >= iface_count) return false;
    const n = &ifaces[ix(i)].n;
    c.ip = ip4_addr_z.ip4_addr_get_u32(netif_z.netif_ip4_addr(n));
    c.mask = ip4_addr_z.ip4_addr_get_u32(netif_z.netif_ip4_netmask(n));
    c.gateway = ip4_addr_z.ip4_addr_get_u32(netif_z.netif_ip4_gw(n));
    var k: u8 = 0;
    while (k < opt_z.DNS_MAX_SERVERS) : (k += 1) {
        const ds = dns_z.dns_getserver(k);
        c.dns[k] = ip4_addr_z.ip4_addr_get_u32(ip_addr_z.ip_2_ip4(ds));
    }
    arch_z.MEMCPY(&c.mac, &n.hwaddr, ethernet_p.ETH_HWADDR_LEN);
    c.link_up = if (netif_z.netif_is_link_up(n) != 0) 1 else 0;
    const d = dhcp_z.netif_dhcp_data(n);
    c.dhcp = if (d != null and d.?.state != 0) 1 else 0;
    c.dhcp_bound = if (dhcp_z.dhcp_supplied_address(n) != 0) 1 else 0;
    c.lease_s = if (c.dhcp_bound != 0) d.?.offered_t0_lease else 0;
    c.dhcp_server = if (c.dhcp_bound != 0) ip4_addr_z.ip4_addr_get_u32(ip_addr_z.ip_2_ip4(&d.?.server_ip_addr)) else 0;
    c.is_default = if (n == netif_z.netif_default) 1 else 0;
    return true;
}

// The object waited on for interface
// i's address changes (IPCONFIG -RENEW)
pub fn netifOf(i: i32) ?*netif_z.netif {
    return if (i >= 0 and i < iface_count) &ifaces[ix(i)].n else null;
}

pub fn interfaceObject(i: i32) *const anyopaque {
    return &ifaces[ix(i)].n;
}

pub fn dhcpRenew(i: i32) void {
    const n = &ifaces[ix(i)].n;
    if (dhcp_z.dhcp_supplied_address(n) != 0) {
        _ = dhcp_z.dhcp_renew(n);
    } else {
        _ = dhcp_z.dhcp_start(n);
    }
}

pub fn dhcpRelease(i: i32) void {
    const n = &ifaces[ix(i)].n;
    const d = dhcp_z.netif_dhcp_data(n);
    if (d != null and d.?.state != 0) _ = dhcp_z.dhcp_release(n);
}

// Interface i by DHCP, or at ip, mask, gateway (Settings);
// false: no such interface
pub fn setAddress(i: i32, dhcp: bool, ip: u32, mask: u32, gateway: u32) bool {
    if (i < 0 or i >= iface_count) return false;
    const n = &ifaces[ix(i)].n;
    const d = dhcp_z.netif_dhcp_data(n);
    const running = d != null and d.?.state != 0;
    if (dhcp) {
        if (!running) _ = dhcp_z.dhcp_start(n);
    } else {
        if (running) dhcp_z.dhcp_release_and_stop(n);
        var a: ip4_addr_z.ip4_addr_t = undefined;
        var m: ip4_addr_z.ip4_addr_t = undefined;
        var g: ip4_addr_z.ip4_addr_t = undefined;
        ip4_addr_z.ip4_addr_set_u32(&a, ip);
        ip4_addr_z.ip4_addr_set_u32(&m, mask);
        ip4_addr_z.ip4_addr_set_u32(&g, gateway);
        netif_z.netif_set_addr(n, &a, &m, &g);
    }
    chooseDefault();
    return true;
}

// DNS= now; none: DHCP's from its next answer
pub fn setDns(dns: *const [8]u32) void {
    static_dns_count = 0;
    var i: u8 = 0;
    while (i < opt_z.DNS_MAX_SERVERS and i < 8) : (i += 1) {
        ip4_addr_z.ip4_addr_set_u32(&static_dns[i], dns[i]);
        if (dns[i] != 0) static_dns_count += 1;
    }
    useStaticDns();
}

// THE BRIDGE: CARDS AS ONE ETHERNET SEGMENT

// Where each address was last seen (a port), for 5 minutes
const BRIDGE_MACS = 128;
const BRIDGE_AGE_MS = (300 * 1000);
const MacEntry = struct {
    used: u8,
    iface: u8,
    card: u8,
    mac: [ethernet_p.ETH_HWADDR_LEN]u8,
    seen: u32,
};
var macs: [BRIDGE_MACS]MacEntry = std.mem.zeroes([BRIDGE_MACS]MacEntry);

fn macSlot(ifc: i32, mac: [*]const u8) i32 {
    var i: usize = 0;
    while (i < BRIDGE_MACS) : (i += 1) {
        if (macs[i].used != 0 and @as(i32, macs[i].iface) == ifc and arch_z.memcmp(&macs[i].mac, mac, ethernet_p.ETH_HWADDR_LEN) == 0) return @intCast(i);
    }
    return -1;
}

fn macFind(ifc: i32, mac: [*]const u8) i32 {
    const i = macSlot(ifc, mac);
    if (i < 0) return -1;
    const k = ix(i); // macs[ix(i)] copies the table
    return if (sysNow() -% macs[k].seen < BRIDGE_AGE_MS) i else -1;
}

// Its slot, a free one, else the oldest
fn macLearn(ifc: i32, mac: [*]const u8, card: i32) void {
    const now = sysNow();
    var slot = macSlot(ifc, mac);
    var i: usize = 0;
    while (slot < 0 and i < BRIDGE_MACS) : (i += 1) {
        if (macs[i].used == 0) slot = @intCast(i);
    }
    if (slot < 0) {
        slot = 0;
        i = 1;
        while (i < BRIDGE_MACS) : (i += 1) {
            if (now -% macs[i].seen > now -% macs[@intCast(slot)].seen) slot = @intCast(i);
        }
    }
    const m = &macs[ix(slot)];
    arch_z.MEMCPY(&m.mac, mac, ethernet_p.ETH_HWADDR_LEN);
    m.used = 1;
    m.iface = @intCast(ifc);
    m.card = @intCast(card);
    m.seen = now;
}

// To every port but `from` (-1: all)
fn flood(b: *Iface, from: i32, frame: [*]const u8, len: usize) void {
    var i: usize = 0;
    while (i < b.port_count) : (i += 1) {
        if (@as(i32, b.ports[i]) != from and card_up[b.ports[i]] != 0) _ = net.linkSend(b.ports[i], frame, len);
    }
}

fn bridgeInput(b: *Iface, card: i32, frame: [*]const u8, len: usize) void {
    const self = ifaceIndex(b);
    const dst = frame;
    const src = frame + ethernet_p.ETH_HWADDR_LEN;
    if ((src[0] & 1) == 0 and arch_z.memcmp(src, &b.n.hwaddr, ethernet_p.ETH_HWADDR_LEN) != 0) macLearn(self, src, card);
    if ((dst[0] & 1) != 0) { // broadcast, multicast: everyone's
        flood(b, card, frame, len);
        deliver(b, frame, len);
        return;
    }
    if (arch_z.memcmp(dst, &b.n.hwaddr, ethernet_p.ETH_HWADDR_LEN) == 0) {
        deliver(b, frame, len);
        return;
    }
    const at = macFind(self, dst);
    if (at < 0) {
        flood(b, card, frame, len);
    } else {
        const to = macs[@intCast(at)].card;
        if (@as(i32, to) != card) _ = net.linkSend(to, frame, len);
    } // else: on the segment it came from
}

fn bridgeOutput(b: *Iface, frame: [*]const u8, len: usize) void {
    const at = if ((frame[0] & 1) != 0) -1 else macFind(ifaceIndex(b), frame);
    if (at < 0) {
        flood(b, -1, frame, len);
    } else {
        _ = net.linkSend(macs[@intCast(at)].card, frame, len);
    }
}

// ROUTES: STATIC ONES (ROUTE=), FORWARDING (ROUTING=)

const Route = struct {
    dest: ip4_addr_z.ip4_addr_t,
    mask: ip4_addr_z.ip4_addr_t,
    gateway: ip4_addr_z.ip4_addr_t,
};
var routes: [max_routes]Route = std.mem.zeroes([max_routes]Route);
var route_count: i32 = 0;

pub fn routeAdd(dest: u32, mask: u32, gateway: u32) bool {
    if (route_count == max_routes) return false;
    ip4_addr_z.ip4_addr_set_u32(&routes[ix(route_count)].dest, dest & mask);
    ip4_addr_z.ip4_addr_set_u32(&routes[ix(route_count)].mask, mask);
    ip4_addr_z.ip4_addr_set_u32(&routes[ix(route_count)].gateway, gateway);
    route_count += 1;
    return true;
}

// The interface that reaches a gateway: its subnet
fn linkTo(gw: *const ip4_addr_z.ip4_addr_t) ?*netif_z.netif {
    var i: i32 = 0;
    while (i < iface_count) : (i += 1) {
        const n = &ifaces[ix(i)].n;
        if (netif_z.netif_is_up(n) != 0 and netif_z.netif_is_link_up(n) != 0 and !ip4_addr_z.ip4_addr_isany_val(netif_z.netif_ip4_addr(n).*) and
            ip4_addr_z.ip4_addr_netcmp(gw, netif_z.netif_ip4_addr(n), netif_z.netif_ip4_netmask(n)))
        {
            return n;
        }
    }
    return null;
}

// The longest static route to dest that has a way out now: -1 none
fn bestRoute(dest: *const ip4_addr_z.ip4_addr_t) i32 {
    var best: i32 = -1;
    var i: i32 = 0;
    while (i < route_count) : (i += 1) {
        if (!ip4_addr_z.ip4_addr_netcmp(dest, &routes[ix(i)].dest, &routes[ix(i)].mask)) continue;
        if (linkTo(&routes[ix(i)].gateway) == null) continue;
        if (best < 0 or def_z.lwip_ntohl(ip4_addr_z.ip4_addr_get_u32(&routes[ix(i)].mask)) > def_z.lwip_ntohl(ip4_addr_z.ip4_addr_get_u32(&routes[ix(best)].mask))) best = i;
    }
    return best;
}

// ip4_route: after the interfaces' own subnets, before the default
pub fn routeHook(dest: *const ip4_addr_z.ip4_addr_t) ?*netif_z.netif {
    const r = bestRoute(dest);
    return if (r < 0) null else linkTo(&routes[ix(r)].gateway);
}

// etharp_output: a static route's gateway instead of the interface's
pub fn gatewayHook(n: *netif_z.netif, dest: *const ip4_addr_z.ip4_addr_t) ?*const ip4_addr_z.ip4_addr_t {
    const r = bestRoute(dest);
    if (r < 0 or linkTo(&routes[ix(r)].gateway) != n) return null;
    return &routes[ix(r)].gateway;
}

// -1: lwIP's own checks decide; 0: not forwarded (ROUTING=false)
pub fn canForwardHook(p: *pbuf_z.pbuf, dest: u32) i32 {
    _ = p;
    _ = dest;
    return if (forwarding != 0) -1 else 0;
}

// Each forwarded packet on its way out: true sends it (NAT=: nat.zig)
pub fn forwardHook(p: *pbuf_z.pbuf, in: *netif_z.netif, out: *netif_z.netif) bool {
    return nat_z.outbound(p, in, out);
}

// Static route i: true with it; *ifc the
// interface it leaves by now (-1: none)
pub fn routeEntry(i: i32, dest: *u32, mask: *u32, gateway: *u32, ifc: *i32) bool {
    if (i < 0 or i >= route_count) return false;
    dest.* = ip4_addr_z.ip4_addr_get_u32(&routes[ix(i)].dest);
    mask.* = ip4_addr_z.ip4_addr_get_u32(&routes[ix(i)].mask);
    gateway.* = ip4_addr_z.ip4_addr_get_u32(&routes[ix(i)].gateway);
    const n = linkTo(&routes[ix(i)].gateway);
    ifc.* = if (n == null) -1 else ifaceIndex(ifaceOf(n.?));
    return true;
}

// DNS

const DNS_QUERIES = 8;
const DnsQuery = struct {
    used: u8,
    abandoned: u8, // its waiter gave up: freed when lwIP answers
    state: i8, // 0 asking, 1 found, -1 not found
    addr: u32,
};
var queries: [DNS_QUERIES]DnsQuery = std.mem.zeroes([DNS_QUERIES]DnsQuery);

fn dnsFound(name: [*:0]const u8, addr: ?*const ip_addr_z.ip_addr_t, arg: ?*anyopaque) void {
    _ = name;
    const q: *DnsQuery = @ptrCast(@alignCast(arg.?));
    if (q.abandoned != 0) {
        q.used = 0;
        return;
    }
    q.state = if (addr != null) 1 else -1;
    if (addr != null) q.addr = ip4_addr_z.ip4_addr_get_u32(ip_addr_z.ip_2_ip4(addr.?));
    net.wake(q);
}

// A lookup of name: its number (dnsResult,
// dnsEnd), -1 if none is free
pub fn dnsStart(name: [*:0]const u8) i32 {
    var i: usize = 0;
    while (i < DNS_QUERIES and queries[i].used != 0) i += 1;
    if (i == DNS_QUERIES) return -1;
    queries[i].used = 1;
    queries[i].abandoned = 0;
    queries[i].state = 0;
    useStaticDns(); // a DHCP renewal may have set its own
    var a: ip_addr_z.ip_addr_t = undefined;
    const e = dns_z.dns_gethostbyname(name, &a, dnsFound, &queries[i]);
    if (e == err_z.ERR_OK) {
        queries[i].state = 1;
        queries[i].addr = ip4_addr_z.ip4_addr_get_u32(ip_addr_z.ip_2_ip4(&a));
    } else if (e != err_z.ERR_INPROGRESS) {
        queries[i].state = -1;
    }
    return @intCast(i);
}

pub fn dnsObject(q: i32) *const anyopaque {
    return &queries[ix(q)];
}

// 0 still asking, 1 found (*addr), -1 not found
pub fn dnsResult(q: i32, addr: *u32) i32 {
    if (queries[ix(q)].state == 1) addr.* = queries[ix(q)].addr;
    return queries[ix(q)].state;
}

pub fn dnsEnd(q: i32) void {
    if (queries[ix(q)].state == 0) {
        queries[ix(q)].abandoned = 1;
    } else {
        queries[ix(q)].used = 0;
    }
}

// PING (ICMP ECHO)

const PINGS = 4;
var icmp_pcb: ?*raw_z.raw_pcb = null;
const PingEntry = struct {
    used: u8,
    state: u8, // ping_state
    ttl: u8,
    id: u16,
    seq: u16,
    sent: u32,
    rtt: u32,
    from: u32,
    bytes: u16,
};
var pings: [PINGS]PingEntry = std.mem.zeroes([PINGS]PingEntry);

// An echo reply, or an error about an echo of ours (the
// original IP header and 8 bytes
// of it follow the ICMP header)
fn icmpReceived(arg: ?*anyopaque, pcb: *raw_z.raw_pcb, p: *pbuf_z.pbuf, addr: *const ip_addr_z.ip_addr_t) u8 {
    _ = arg;
    _ = pcb;
    var ip: ip4_p.ip_hdr = undefined;
    var icmp: icmp_p.icmp_echo_hdr = undefined;
    if (pbuf_z.pbuf_copy_partial(p, @ptrCast(&ip), @sizeOf(ip4_p.ip_hdr), 0) != @sizeOf(ip4_p.ip_hdr)) return 0;
    const hlen: u16 = @as(u16, ip4_p.IPH_HL(&ip)) * 4;
    if (pbuf_z.pbuf_copy_partial(p, @ptrCast(&icmp), @sizeOf(icmp_p.icmp_echo_hdr), hlen) != @sizeOf(icmp_p.icmp_echo_hdr)) return 0;
    const typ: u8 = icmp_p.ICMPH_TYPE(&icmp);
    var id: u16 = icmp.id;
    var seq: u16 = icmp.seqno;
    var state: u8 = undefined;
    if (typ == icmp_p.ICMP_ER) {
        state = ping_state.reply;
    } else if (typ == icmp_p.ICMP_DUR or typ == icmp_p.ICMP_TE) {
        // The echo it is about: its IP header, then its ICMP header
        var orig: ip4_p.ip_hdr = undefined;
        var oicmp: icmp_p.icmp_echo_hdr = undefined;
        var at: u16 = hlen + 8;
        if (pbuf_z.pbuf_copy_partial(p, @ptrCast(&orig), @sizeOf(ip4_p.ip_hdr), at) != @sizeOf(ip4_p.ip_hdr)) return 0;
        at = at + @as(u16, ip4_p.IPH_HL(&orig)) * 4;
        if (pbuf_z.pbuf_copy_partial(p, @ptrCast(&oicmp), @sizeOf(icmp_p.icmp_echo_hdr), at) != @sizeOf(icmp_p.icmp_echo_hdr)) return 0;
        if (icmp_p.ICMPH_TYPE(&oicmp) != icmp_p.ICMP_ECHO) return 0;
        id = oicmp.id;
        seq = oicmp.seqno;
        state = if (typ == icmp_p.ICMP_DUR) ping_state.host_unreachable else ping_state.ttl_expired;
    } else {
        return 0; // not ours: lwIP's ICMP goes on (answers echo requests)
    }
    var i: usize = 0;
    while (i < PINGS) : (i += 1) {
        if (pings[i].used != 0 and pings[i].state == ping_state.waiting and pings[i].id == id and pings[i].seq == seq) {
            pings[i].state = state;
            pings[i].rtt = sysNow() -% pings[i].sent;
            pings[i].from = ip4_addr_z.ip4_addr_get_u32(ip_addr_z.ip_2_ip4(addr));
            pings[i].ttl = ip4_p.IPH_TTL(&ip);
            pings[i].bytes = p.tot_len -% hlen -% @sizeOf(icmp_p.icmp_echo_hdr);
            net.wake(&pings[i]);
            _ = pbuf_z.pbuf_free(p);
            return 1;
        }
    }
    return 0;
}

// Sends an echo request of size data bytes: its number, -1
// (none free, no memory), -2 (no route)
pub fn pingSend(dst: u32, id: u16, seq: u16, size: u16, ttl: u8) i32 {
    if (icmp_pcb == null) {
        icmp_pcb = raw_z.raw_new(ip_p.IP_PROTO_ICMP);
        if (icmp_pcb == null) return -1;
        raw_z.raw_recv(icmp_pcb.?, icmpReceived, null);
        _ = raw_z.raw_bind(icmp_pcb, ip_addr_z.IP_ADDR_ANY);
    }
    var i: usize = 0;
    while (i < PINGS and pings[i].used != 0) i += 1;
    if (i == PINGS) return -1;
    const p = pbuf_z.pbuf_alloc(pbuf_z.PBUF_IP, @sizeOf(icmp_p.icmp_echo_hdr) + size, pbuf_z.PBUF_RAM) orelse return -1;
    const h: *icmp_p.icmp_echo_hdr = @ptrCast(p.payload);
    icmp_p.ICMPH_TYPE_SET(h, icmp_p.ICMP_ECHO);
    icmp_p.ICMPH_CODE_SET(h, 0);
    h.id = def_z.lwip_htons(id);
    h.seqno = def_z.lwip_htons(seq);
    const data = p.payload + @sizeOf(icmp_p.icmp_echo_hdr);
    var k: u16 = 0;
    while (k < size) : (k += 1) data[k] = 'a' + @as(u8, @intCast(k % 23));
    h.chksum = 0;
    h.chksum = inet_chksum_z.inet_chksum(@ptrCast(h), p.len);
    pings[i].used = 1;
    pings[i].state = ping_state.waiting;
    pings[i].id = h.id;
    pings[i].seq = h.seqno;
    pings[i].sent = sysNow();
    var a: ip_addr_z.ip_addr_t = undefined;
    ip_addr_z.ip_addr_set_ip4_u32(&a, dst);
    icmp_pcb.?.ttl = ttl;
    const e = raw_z.raw_sendto(icmp_pcb, p, &a);
    _ = pbuf_z.pbuf_free(p);
    if (e != err_z.ERR_OK) {
        pings[i].used = 0;
        return if (e == err_z.ERR_RTE) -2 else -1;
    }
    return @intCast(i);
}

pub fn pingObject(n: i32) *const anyopaque {
    return &pings[ix(n)];
}

// Its state; with an answer, what it says
pub fn pingResult(n: i32, out: *PingReply) i32 {
    const p = &pings[ix(n)]; // pings[ix(n)].x copies the table
    out.rtt = p.rtt;
    out.from = p.from;
    out.ttl = p.ttl;
    out.bytes = p.bytes;
    return p.state;
}

pub fn pingEnd(n: i32) void {
    pings[ix(n)].used = 0;
}

// ARP

// Entry i of the table: true with it, false if empty (i < arpSize)
pub fn arpEntry(i: i32, ip: *u32, mac: *[6]u8, is_static: *bool) bool {
    var a: ?*ip4_addr_z.ip4_addr_t = null;
    var n: ?*netif_z.netif = null;
    var e: ?*ethernet_p.eth_addr = null;
    if (i < 0 or i >= opt_z.ARP_TABLE_SIZE or etharp_z.etharp_get_entry(@intCast(i), &a, &n, &e) == 0) return false;
    ip.* = ip4_addr_z.ip4_addr_get_u32(a.?);
    arch_z.MEMCPY(mac, &e.?.addr, ethernet_p.ETH_HWADDR_LEN);
    is_static.* = etharp_z.etharp_zdos_is_static(@intCast(i)) != 0;
    return true;
}

pub fn arpSize() i32 {
    return opt_z.ARP_TABLE_SIZE;
}

pub fn arpAdd(ip: u32, mac: *const [6]u8) bool {
    var a: ip4_addr_z.ip4_addr_t = undefined;
    var e: ethernet_p.eth_addr = undefined;
    ip4_addr_z.ip4_addr_set_u32(&a, ip);
    arch_z.MEMCPY(&e.addr, mac, ethernet_p.ETH_HWADDR_LEN);
    return etharp_z.etharp_add_static_entry(&a, &e) == err_z.ERR_OK;
}

pub fn arpRemove(ip: u32) bool {
    var a: ip4_addr_z.ip4_addr_t = undefined;
    ip4_addr_z.ip4_addr_set_u32(&a, ip);
    return etharp_z.etharp_zdos_remove(&a) == err_z.ERR_OK;
}

pub fn arpClear() void {
    var i: u8 = 0;
    while (i < opt_z.ARP_TABLE_SIZE) : (i += 1) {
        var a: ?*ip4_addr_z.ip4_addr_t = null;
        var n: ?*netif_z.netif = null;
        var e: ?*ethernet_p.eth_addr = null;
        if (etharp_z.etharp_get_entry(i, &a, &n, &e) != 0) {
            const copy = a.?.*;
            _ = etharp_z.etharp_zdos_remove(&copy);
        }
    }
}

// SOCKETS

pub const default_sockets = 256; // SOCKETS=
const max_backlog = 128;
const no_socket = 0xFFFF; // acc_head, acc_next: none
const DATAGRAMS = 32;

const Datagram = struct {
    p: ?*pbuf_z.pbuf,
    addr: u32,
    local: u32, // local: the address it was sent to
    port: u16,
    iface: i8, // the interface it came in by, -1 the loopback
};

pub const Socket = struct {
    used: bool,
    kind: u8, // socket_kind.tcp, socket_kind.udp
    listening: bool,
    connecting: bool,
    connected: bool,
    eof: bool,
    shut_wr: bool,
    bound: bool,
    @"error": i8, // an lwIP err_t to report once (0: none)
    reset: bool, // the connection is gone (error, reset, aborted)
    refused: bool, // reset while connecting: nobody listens there
    want_output: bool, // deferring: for flush
    starved: bool, // no memory for tcp_write: not writable
    listed: bool, // in flush_list (kept when the slot is reused)
    recved: u32, // deferring: read, the window not yet opened for it
    pcb: extern union {
        tcp: ?*tcp_z.tcp_pcb,
        udp: ?*udp_z.udp_pcb,
    },
    rx: ?*pbuf_z.pbuf, // TCP: received, not yet read
    rx_off: u16, // read of the first pbuf
    // listening: accepted sockets, linked by acc_next
    acc_head: u16,
    acc_tail: u16,
    acc_count: u16,
    acc_next: u16,
    backlog: u16,
    dgrams: [DATAGRAMS]Datagram,
    dg_first: u8,
    dg_count: u8,
};

// Allocated once by sizeSockets: sockets, their wait queues,
// and the indexes of free slots and of slots to flush
var sockets: []Socket = &.{};
var socket_waiters: []platform.WaitQueue = &.{};
var free_sockets: []u16 = &.{};
var free_count: usize = 0;
var flush_list: []u16 = &.{};
var flush_count: usize = 0;
var starved_count: u32 = 0;

// SOCKETS= (16-4096): sockets, and as many TCP, listening, and
// UDP pcbs, allocated once at startup, never while running;
// false: no memory
pub fn sizeSockets(want: usize) bool {
    const n: u16 = @intCast(std.math.clamp(want, 16, 4096));
    const a = std.mem.alignForward;
    const waiters_at = a(usize, @as(usize, n) * @sizeOf(Socket), 8);
    const free_at = a(usize, waiters_at + @as(usize, n) * @sizeOf(platform.WaitQueue), 8);
    const flush_at = free_at + @as(usize, n) * 2;
    const tcp_at = a(usize, flush_at + @as(usize, n) * 2, 8);
    const listen_at = a(usize, tcp_at + memp_z.memp_tcp_pcb.bytes(n), 8);
    const udp_at = a(usize, listen_at + memp_z.memp_tcp_listen.bytes(n), 8);
    const total = udp_at + memp_z.memp_udp_pcb.bytes(n);
    const mem = platform.memory.alloc(total) orelse return false;
    @memset(mem[0..total], 0);
    sockets = @as([*]Socket, @ptrCast(mem))[0..n];
    socket_waiters = @as([*]platform.WaitQueue, @ptrCast(@alignCast(mem + waiters_at)))[0..n];
    for (socket_waiters) |*q| q.* = .{};
    free_sockets = @as([*]u16, @ptrCast(@alignCast(mem + free_at)))[0..n];
    for (free_sockets, 0..) |*f, i| f.* = @intCast(n - 1 - i); // the first on top
    free_count = n;
    flush_list = @as([*]u16, @ptrCast(@alignCast(mem + flush_at)))[0..n];
    memp_z.memp_tcp_pcb.give(mem + tcp_at, n);
    memp_z.memp_tcp_listen.give(mem + listen_at, n);
    memp_z.memp_udp_pcb.give(mem + udp_at, n);
    return true;
}

fn indexOf(s: *const Socket) u16 {
    return @intCast((@intFromPtr(s) - @intFromPtr(sockets.ptr)) / @sizeOf(Socket));
}

fn freeSocket(s: *Socket) void {
    s.used = false;
    free_sockets[free_count] = indexOf(s);
    free_count += 1;
}

// Output for flush (deferring)
fn wantOutput(s: *Socket) void {
    s.want_output = true;
    if (s.listed) return;
    s.listed = true;
    flush_list[flush_count] = indexOf(s);
    flush_count += 1;
}

// Memory may be free again: starved sockets retry
fn wakeStarved() void {
    if (starved_count == 0) return;
    starved_count = 0;
    for (sockets) |*s| if (s.used and s.starved) {
        s.starved = false;
        net.wake(s);
    };
}

// true: sending and window updates wait
// for flush (on the network core)
pub var deferring: bool = false;

fn newSocket(kind: u8) ?*Socket {
    if (free_count == 0) return null;
    free_count -= 1;
    const s = &sockets[free_sockets[free_count]];
    const listed = s.listed; // may still be in flush_list
    arch_z.memset(s, 0, @sizeOf(Socket));
    s.listed = listed;
    s.used = true;
    s.kind = kind;
    return s;
}

// TCP events

fn tcpReceived(arg: ?*anyopaque, pcb: *tcp_z.tcp_pcb, p: ?*pbuf_z.pbuf, err: err_t) err_t {
    _ = pcb;
    _ = err;
    const s: *Socket = @ptrCast(@alignCast(arg.?));
    if (p == null) {
        s.eof = true;
    } else if (s.rx == null) {
        s.rx = p;
    } else {
        pbuf_z.pbuf_cat(s.rx, p);
    }
    net.wake(s);
    return err_z.ERR_OK;
}

fn tcpSentSome(arg: ?*anyopaque, pcb: *tcp_z.tcp_pcb, len: u16) err_t {
    _ = pcb;
    _ = len;
    net.wake(arg.?);
    wakeStarved();
    return err_z.ERR_OK;
}

// Full accept queue: lwIP leaves the connection half open and
// the client retries
fn listenFull(arg: ?*anyopaque) bool {
    const l: *Socket = @ptrCast(@alignCast(arg orelse return false));
    return l.listening and l.acc_count >= l.backlog;
}

// The pcb is gone already (lwIP freed it)
fn tcpFailed(arg: ?*anyopaque, err: err_t) void {
    const s: *Socket = @ptrCast(@alignCast(arg.?));
    s.pcb.tcp = null;
    s.refused = s.connecting and err == err_z.ERR_RST;
    s.@"error" = err;
    s.reset = true;
    s.connecting = false;
    s.connected = false;
    s.eof = true;
    net.wake(s);
}

fn tcpConnectedNow(arg: ?*anyopaque, pcb: *tcp_z.tcp_pcb, err: err_t) err_t {
    _ = pcb;
    const s: *Socket = @ptrCast(@alignCast(arg.?));
    s.connecting = false;
    s.connected = err == err_z.ERR_OK;
    if (err != err_z.ERR_OK) s.@"error" = err;
    net.wake(s);
    return err_z.ERR_OK;
}

fn tcpEvents(s: *Socket, pcb: *tcp_z.tcp_pcb) void {
    tcp_z.tcp_arg(pcb, s);
    tcp_z.tcp_recv(pcb, tcpReceived);
    tcp_z.tcp_sent(pcb, tcpSentSome);
    tcp_z.tcp_err(pcb, tcpFailed);
}

fn tcpIncoming(arg: ?*anyopaque, pcb: ?*tcp_z.tcp_pcb, err: err_t) err_t {
    const l: *Socket = @ptrCast(@alignCast(arg.?));
    if (err != err_z.ERR_OK or pcb == null) return err_z.ERR_VAL;
    const s = (if (l.acc_count < l.backlog) newSocket(socket_kind.tcp) else null) orelse {
        tcp_z.tcp_abort(pcb.?);
        return err_z.ERR_ABRT;
    };
    s.pcb.tcp = pcb;
    s.connected = true;
    s.bound = true;
    tcpEvents(s, pcb.?);
    const i = indexOf(s);
    s.acc_next = no_socket;
    if (l.acc_count == 0) l.acc_head = i else sockets[l.acc_tail].acc_next = i;
    l.acc_tail = i;
    l.acc_count += 1;
    net.wake(l);
    return err_z.ERR_OK;
}

// UDP events

fn udpReceived(arg: ?*anyopaque, pcb: *udp_z.udp_pcb, p: *pbuf_z.pbuf, addr: *const ip_addr_z.ip_addr_t, port: u16) void {
    _ = pcb;
    const s: *Socket = @ptrCast(@alignCast(arg.?));
    if (s.dg_count == DATAGRAMS) {
        _ = pbuf_z.pbuf_free(p); // full: dropped, as UDP may
        return;
    }
    const d = &s.dgrams[(s.dg_first + s.dg_count) % DATAGRAMS];
    d.p = p;
    d.addr = ip4_addr_z.ip4_addr_get_u32(ip_addr_z.ip_2_ip4(addr));
    d.port = port;
    d.local = ip4_addr_z.ip4_addr_get_u32(ip_z.ip4_current_dest_addr());
    d.iface = -1;
    var i: i32 = 0;
    while (i < iface_count) : (i += 1) {
        if (ip_z.ip_current_input_netif() == &ifaces[ix(i)].n) d.iface = @intCast(i);
    }
    s.dg_count += 1;
    net.wake(s);
}

// Operations: none waits; net.zig
// waits on the socket and tries again

pub fn socketNew(kind: i32) ?*Socket {
    const s = newSocket(@intCast(kind)) orelse return null;
    if (kind == socket_kind.tcp) {
        s.pcb.tcp = tcp_z.tcp_new();
        if (s.pcb.tcp != null) tcpEvents(s, s.pcb.tcp.?);
    } else {
        s.pcb.udp = udp_z.udp_new();
        if (s.pcb.udp != null) udp_z.udp_recv(s.pcb.udp.?, udpReceived, s);
    }
    if (s.pcb.tcp == null) {
        freeSocket(s);
        return null;
    }
    return s;
}

fn result(e: err_t) i32 {
    switch (e) {
        err_z.ERR_OK => return status.ok,
        err_z.ERR_MEM, err_z.ERR_BUF => return status.no_memory,
        err_z.ERR_USE => return status.in_use,
        err_z.ERR_RTE => return status.host_unreachable,
        err_z.ERR_ISCONN => return status.is_connected,
        err_z.ERR_RST => return status.reset,
        err_z.ERR_ABRT => return status.aborted,
        err_z.ERR_CLSD, err_z.ERR_CONN => return status.not_connected,
        err_z.ERR_TIMEOUT => return status.timed_out,
        err_z.ERR_VAL, err_z.ERR_ARG => return status.invalid,
        else => return status.failed,
    }
}

// The error a failed connection left, once
pub fn socketError(s: *Socket) i32 {
    const r: i32 = if (s.refused) status.refused else if (s.@"error" != 0) result(s.@"error") else status.ok;
    s.@"error" = 0;
    s.refused = false;
    return r;
}

pub fn socketBind(s: *Socket, ip: u32, port: u16) i32 {
    var a: ip_addr_z.ip_addr_t = undefined;
    ip_addr_z.ip_addr_set_ip4_u32(&a, ip);
    if (s.kind == socket_kind.tcp) {
        if (s.pcb.tcp == null or s.listening) return status.invalid;
        const r = result(tcp_z.tcp_bind(s.pcb.tcp, &a, port));
        if (r == status.ok) s.bound = true;
        return r;
    }
    const r = result(udp_z.udp_bind(s.pcb.udp, &a, port));
    if (r == status.ok) s.bound = true;
    return r;
}

pub fn socketListen(s: *Socket, backlog: i32) i32 {
    if (s.kind != socket_kind.tcp or s.pcb.tcp == null or s.connected or s.connecting) return status.invalid;
    s.backlog = @intCast(std.math.clamp(backlog, 1, max_backlog));
    if (s.listening) return status.ok;
    if (!s.bound) {
        const r = result(tcp_z.tcp_bind(s.pcb.tcp, ip_addr_z.IP_ADDR_ANY, 0));
        if (r != status.ok) return r;
    }
    const l = tcp_z.tcp_listen(s.pcb.tcp.?) orelse return status.no_memory; // frees the old pcb if it worked
    s.pcb.tcp = l;
    s.listening = true;
    tcp_z.tcp_arg(l, s);
    tcp_z.tcp_accept(l, tcpIncoming);
    return status.ok;
}

// A connection that came in, or null (none yet)
pub fn socketAccept(s: *Socket) ?*Socket {
    if (!s.listening or s.acc_count == 0) return null;
    const c = &sockets[s.acc_head];
    s.acc_head = c.acc_next;
    s.acc_count -= 1;
    return c;
}

// TCP: starts connecting (status.in_progress); UDP: the default peer
pub fn socketConnect(s: *Socket, ip: u32, port: u16) i32 {
    var a: ip_addr_z.ip_addr_t = undefined;
    ip_addr_z.ip_addr_set_ip4_u32(&a, ip);
    if (s.kind == socket_kind.udp) return result(udp_z.udp_connect(s.pcb.udp, &a, port));
    if (s.listening or s.pcb.tcp == null) return status.invalid;
    if (s.connected) return status.is_connected;
    if (s.connecting) return status.already;
    const r = result(tcp_z.tcp_connect(s.pcb.tcp, &a, port, tcpConnectedNow));
    if (r != status.ok) return r;
    s.connecting = true;
    s.bound = true;
    return status.in_progress;
}

// A connection to this machine itself: nothing of it goes to a
// card, so deferring doesn't hold it
// back (the caller delivers it: loop)
fn toSelf(p: *const tcp_z.tcp_pcb) bool {
    return ip_addr_z.ip_addr_cmp(&p.local_ip, &p.remote_ip);
}

// TCP: what fits in the send buffer now (0:
// none fits), or a status error
pub fn socketSend(s: *Socket, buf: [*]const u8, len: i32) i32 {
    if (s.kind == socket_kind.udp) {
        if (len > 65507) return status.too_big;
        const p = pbuf_z.pbuf_alloc(pbuf_z.PBUF_TRANSPORT, @intCast(len), pbuf_z.PBUF_RAM) orelse return status.no_memory;
        _ = pbuf_z.pbuf_take(p, buf, @intCast(len));
        const e = udp_z.udp_send(s.pcb.udp, p);
        _ = pbuf_z.pbuf_free(p);
        return if (e == err_z.ERR_OK) len else result(e);
    }
    if (s.pcb.tcp == null) return if (s.reset) status.reset else status.not_connected;
    if (!s.connected) return status.not_connected;
    if (s.shut_wr) return status.shut_down;
    var room: u16 = tcp_z.tcp_sndbuf(s.pcb.tcp.?);
    if (tcp_z.tcp_sndqueuelen(s.pcb.tcp.?) >= opt_z.TCP_SND_QUEUELEN - 4) room = 0;
    const n: i32 = if (len < room) len else room;
    if (n == 0) return 0;
    const e = tcp_out_z.tcp_write(s.pcb.tcp.?, buf, @intCast(n), tcp_z.TCP_WRITE_FLAG_COPY);
    if (e == err_z.ERR_MEM) {
        // other connections hold the memory:
        if (!s.starved) starved_count += 1;
        s.starved = true;
        return 0;
    }
    if (e != err_z.ERR_OK) return result(e);
    if (deferring and !toSelf(s.pcb.tcp.?)) {
        wantOutput(s);
    } else {
        _ = tcp_out_z.tcp_output(s.pcb.tcp.?);
    }
    return n;
}

pub fn socketSendTo(s: *Socket, buf: [*]const u8, len: i32, ip: u32, port: u16) i32 {
    return socketSendVia(s, buf, len, ip, port, -1, 0);
}

// ifc >= 0: out of that interface (a
// broadcast too), from src (0: its address)
pub fn socketSendVia(s: *Socket, buf: [*]const u8, len: i32, ip: u32, port: u16, ifc: i32, src: u32) i32 {
    if (s.kind != socket_kind.udp) return status.is_connected;
    if (ifc >= iface_count) return status.host_unreachable;
    if (len > 65507) return status.too_big;
    const p = pbuf_z.pbuf_alloc(pbuf_z.PBUF_TRANSPORT, @intCast(len), pbuf_z.PBUF_RAM) orelse return status.no_memory;
    _ = pbuf_z.pbuf_take(p, buf, @intCast(len));
    var a: ip_addr_z.ip_addr_t = undefined;
    var from: ip_addr_z.ip_addr_t = undefined;
    ip_addr_z.ip_addr_set_ip4_u32(&a, ip);
    ip_addr_z.ip_addr_set_ip4_u32(&from, src);
    const e: err_t = if (ifc < 0)
        udp_z.udp_sendto(s.pcb.udp, p, &a, port)
    else if (src == 0)
        udp_z.udp_sendto_if(s.pcb.udp, p, &a, port, &ifaces[ix(ifc)].n)
    else
        udp_z.udp_sendto_if_src(s.pcb.udp, p, &a, port, &ifaces[ix(ifc)].n, &from);
    _ = pbuf_z.pbuf_free(p);
    return if (e == err_z.ERR_OK) len else result(e);
}

// TCP: bytes read (0: the peer closed), status.would_block, or an error
pub fn socketRecv(s: *Socket, buf: [*]u8, len: i32, peek: bool) i32 {
    if (s.kind == socket_kind.udp) return socketRecvFrom(s, buf, len, peek, null, null);
    if (s.listening) return status.not_connected;
    if (s.rx == null) {
        if (s.reset and s.@"error" != 0) return socketError(s);
        if (s.eof) return 0;
        if (!s.connected) return if (s.connecting) status.would_block else status.not_connected;
        return status.would_block;
    }
    const avail: u16 = s.rx.?.tot_len - s.rx_off;
    const n: u16 = @intCast(if (len < avail) len else avail);
    _ = pbuf_z.pbuf_copy_partial(s.rx, buf, n, s.rx_off);
    if (peek) return n;
    var off: u16 = s.rx_off + n;
    // Whole pbufs read go
    while (s.rx != null and off >= s.rx.?.len) {
        const p = s.rx.?;
        off = off - p.len;
        s.rx = p.next;
        if (s.rx != null) pbuf_z.pbuf_ref(s.rx);
        _ = pbuf_z.pbuf_free(p);
        wakeStarved();
    }
    s.rx_off = off;
    if (s.pcb.tcp != null) {
        if (deferring and !toSelf(s.pcb.tcp.?)) {
            s.recved += n;
            wantOutput(s);
        } else {
            tcp_z.tcp_recved(s.pcb.tcp.?, n);
        }
    }
    return n;
}

// deferring: what the sockets left for the network core
pub fn flush() void {
    while (flush_count > 0) {
        flush_count -= 1;
        const s = &sockets[flush_list[flush_count]];
        s.listed = false;
        if (!s.used or s.kind != socket_kind.tcp or !s.want_output) continue;
        s.want_output = false;
        if (s.pcb.tcp == null) continue;
        while (s.recved > 0) {
            const n: u16 = @intCast(if (s.recved > 0xFFFF) 0xFFFF else s.recved);
            tcp_z.tcp_recved(s.pcb.tcp.?, n);
            s.recved -= n;
        }
        _ = tcp_out_z.tcp_output(s.pcb.tcp.?);
    }
}

// Whether p is something net.wake wakes waiters of
pub fn isObject(p: *const anyopaque) bool {
    return queueOf(p) != null;
}

// The tasks waiting for each object, beside the objects (they
// are zeroed as they are reused, waiters or not)
var query_waiters: [DNS_QUERIES]platform.WaitQueue = @splat(.{});
var ping_waiters: [PINGS]platform.WaitQueue = @splat(.{});
var iface_waiters: [max_cards]platform.WaitQueue = @splat(.{});

// The wait queue of an object, from its address (an element
// of sockets, queries, pings, or an interface), or null
pub fn queueOf(p: *const anyopaque) ?*platform.WaitQueue {
    const c = @intFromPtr(p);
    if (sockets.len > 0 and c >= @intFromPtr(sockets.ptr) and c < @intFromPtr(sockets.ptr + sockets.len)) {
        return &socket_waiters[(c - @intFromPtr(sockets.ptr)) / @sizeOf(Socket)];
    }
    if (indexIn(&queries, c)) |i| return &query_waiters[i];
    if (indexIn(&pings, c)) |i| return &ping_waiters[i];
    var i: i32 = 0;
    while (i < iface_count) : (i += 1) {
        if (c == @intFromPtr(&ifaces[ix(i)].n)) return &iface_waiters[ix(i)];
    }
    return null;
}

fn indexIn(array: anytype, c: usize) ?usize {
    const E = @typeInfo(@TypeOf(array)).pointer.child;
    const elem = @typeInfo(E).array.child;
    const base = @intFromPtr(array);
    if (c < base or c >= base + @sizeOf(E)) return null;
    return (c - base) / @sizeOf(elem);
}

// The queues of all objects (the wake-up ring overflowed)
pub fn eachQueue(f: *const fn (q: *platform.WaitQueue) void) void {
    for (socket_waiters) |*q| f(q);
    for (&query_waiters) |*q| f(q);
    for (&ping_waiters) |*q| f(q);
    for (&iface_waiters) |*q| f(q);
}

// UDP: one datagram (cut to len), its sender in *ip, *port
pub fn socketRecvFrom(s: *Socket, buf: [*]u8, len: i32, peek: bool, ip: ?*u32, port: ?*u16) i32 {
    return socketRecvVia(s, buf, len, peek, ip, port, null, null);
}

// And the interface it came in by (-1: the loopback, TCP) and
// the address it was sent to
pub fn socketRecvVia(s: *Socket, buf: [*]u8, len: i32, peek: bool, ip: ?*u32, port: ?*u16, ifc: ?*i32, local: ?*u32) i32 {
    if (ifc != null) ifc.?.* = -1;
    if (local != null) local.?.* = 0;
    if (s.kind != socket_kind.udp) {
        const n = socketRecv(s, buf, len, peek);
        if (n >= 0 and ip != null) _ = socketAddress(s, true, ip.?, port.?);
        return n;
    }
    if (s.dg_count == 0) return status.would_block;
    const d = &s.dgrams[s.dg_first];
    const n: u16 = @intCast(if (len < d.p.?.tot_len) len else d.p.?.tot_len);
    _ = pbuf_z.pbuf_copy_partial(d.p, buf, n, 0);
    if (ip != null) ip.?.* = d.addr;
    if (port != null) port.?.* = d.port;
    if (ifc != null) ifc.?.* = d.iface;
    if (local != null) local.?.* = d.local;
    if (!peek) {
        _ = pbuf_z.pbuf_free(d.p);
        s.dg_first = (s.dg_first + 1) % DATAGRAMS;
        s.dg_count -= 1;
    }
    return n;
}

pub fn socketShutdown(s: *Socket, rd: bool, wr: bool) i32 {
    if (s.kind != socket_kind.tcp) return status.ok;
    if (s.pcb.tcp == null or !s.connected) return status.not_connected;
    if (rd) {
        if (s.rx != null) {
            tcp_z.tcp_recved(s.pcb.tcp.?, s.rx.?.tot_len - s.rx_off);
            _ = pbuf_z.pbuf_free(s.rx);
            s.rx = null;
            s.rx_off = 0;
        }
        s.eof = true;
    }
    if (wr) s.shut_wr = true;
    return result(tcp_z.tcp_shutdown(s.pcb.tcp.?, @intFromBool(rd), @intFromBool(wr)));
}

pub fn socketClose(s: *Socket) void {
    if (s.kind == socket_kind.tcp) {
        while (s.acc_count > 0) socketClose(socketAccept(s).?);
        // What was read (its window update perhaps still deferred) and
        // what is left unread both count as taken: lwIP resets a
        // connection closed with its receive window not all open, and
        // the reply just sent would be lost on its way
        var taken: u32 = s.recved;
        s.recved = 0;
        if (s.rx != null) {
            taken += s.rx.?.tot_len - s.rx_off;
            _ = pbuf_z.pbuf_free(s.rx);
            s.rx = null;
        }
        const pcb = s.pcb.tcp;
        if (pcb != null and !s.listening) {
            while (taken > 0) {
                const n: u16 = @intCast(if (taken > 0xFFFF) 0xFFFF else taken);
                tcp_z.tcp_recved(pcb.?, n);
                taken -= n;
            }
        }
        if (pcb != null) {
            tcp_z.tcp_arg(pcb, null);
            if (s.listening) {
                tcp_z.tcp_accept(pcb, null);
            } else {
                tcp_z.tcp_recv(pcb, null);
                tcp_z.tcp_sent(pcb, null);
                tcp_z.tcp_err(pcb, null);
            }
            // Unsent data still goes out; if it can't, the connection is reset
            if (tcp_z.tcp_close(pcb.?) != err_z.ERR_OK) tcp_z.tcp_abort(pcb.?);
        }
    } else {
        while (s.dg_count > 0) {
            _ = pbuf_z.pbuf_free(s.dgrams[s.dg_first].p);
            s.dg_first = (s.dg_first + 1) % DATAGRAMS;
            s.dg_count -= 1;
        }
        if (s.pcb.udp != null) udp_z.udp_remove(s.pcb.udp.?);
    }
    freeSocket(s);
    wakeStarved();
}

// socket_event.readable ... BITS
pub fn socketState(s: *Socket) i32 {
    var st: i32 = 0;
    if (s.kind == socket_kind.udp) {
        if (s.dg_count > 0) st |= socket_event.readable;
        return st | socket_event.writable;
    }
    if (s.listening) return if (s.acc_count > 0) socket_event.readable else 0;
    if (s.rx != null or s.eof or s.@"error" != 0) st |= socket_event.readable;
    if (s.eof) st |= socket_event.hangup;
    if (s.@"error" != 0) st |= socket_event.failed;
    if (s.connecting) st |= socket_event.connecting;
    if (s.connected) {
        st |= socket_event.connected;
        if (s.pcb.tcp != null and !s.shut_wr and !s.starved and tcp_z.tcp_sndbuf(s.pcb.tcp.?) > 0 and
            tcp_z.tcp_sndqueuelen(s.pcb.tcp.?) < opt_z.TCP_SND_QUEUELEN - 4)
        {
            st |= socket_event.writable;
        }
    }
    if (s.reset) st |= socket_event.writable | socket_event.hangup; // a write fails at once
    return st;
}

pub fn socketKind(s: *Socket) i32 {
    return s.kind;
}

// peer false: the local address; true if known
pub fn socketAddress(s: *Socket, peer: bool, ip: *u32, port: *u16) bool {
    var a: *const ip_addr_z.ip_addr_t = undefined;
    var p: u16 = 0;
    if (s.kind == socket_kind.tcp and s.pcb.tcp != null) {
        const t = s.pcb.tcp.?;
        if (peer and !s.connected) return false;
        a = if (peer) &t.remote_ip else &t.local_ip;
        p = if (peer) t.remote_port else t.local_port;
    } else if (s.kind == socket_kind.udp and s.pcb.udp != null) {
        const u = s.pcb.udp.?;
        if (peer and (u.flags & udp_z.UDP_FLAGS_CONNECTED) == 0) return false;
        a = if (peer) &u.remote_ip else &u.local_ip;
        p = if (peer) u.remote_port else u.local_port;
    } else {
        return false;
    }
    // Bound to any address: that of the interface towards the peer
    var v: u32 = ip4_addr_z.ip4_addr_get_u32(ip_addr_z.ip_2_ip4(a));
    const towards = if (s.kind == socket_kind.tcp) s.connected else (s.pcb.udp.?.flags & udp_z.UDP_FLAGS_CONNECTED) != 0;
    if (!peer and v == 0 and towards) {
        const r = if (s.kind == socket_kind.tcp) &s.pcb.tcp.?.remote_ip else &s.pcb.udp.?.remote_ip;
        const n = ip4_z.ip4_route(ip_addr_z.ip_2_ip4(r));
        if (n != null) v = ip4_addr_z.ip4_addr_get_u32(netif_z.netif_ip4_addr(n.?));
    }
    ip.* = v;
    port.* = p;
    return true;
}

pub fn socketOption(s: *Socket, option: i32, value: i32) i32 {
    const so_options: *u8 = if (s.kind == socket_kind.tcp)
        (if (s.pcb.tcp) |t| &t.so_options else return status.invalid)
    else
        (if (s.pcb.udp) |u| &u.so_options else return status.invalid);
    const ttl: *u8 = if (s.kind == socket_kind.tcp) &s.pcb.tcp.?.ttl else &s.pcb.udp.?.ttl;
    switch (option) {
        socket_option.reuse_address => {
            if (value != 0) so_options.* |= ip_z.SOF_REUSEADDR else so_options.* &= ~@as(u8, ip_z.SOF_REUSEADDR);
            return status.ok;
        },
        socket_option.keepalive => {
            if (value != 0) so_options.* |= ip_z.SOF_KEEPALIVE else so_options.* &= ~@as(u8, ip_z.SOF_KEEPALIVE);
            return status.ok;
        },
        socket_option.broadcast => {
            if (value != 0) so_options.* |= ip_z.SOF_BROADCAST else so_options.* &= ~@as(u8, ip_z.SOF_BROADCAST);
            return status.ok;
        },
        socket_option.no_delay => {
            if (s.kind != socket_kind.tcp) return status.invalid;
            if (value != 0) tcp_z.tcp_nagle_disable(s.pcb.tcp.?) else tcp_z.tcp_nagle_enable(s.pcb.tcp.?);
            return status.ok;
        },
        socket_option.ttl => {
            ttl.* = @truncate(@as(u32, @bitCast(value)));
            return status.ok;
        },
        socket_option.keep_idle => {
            if (s.kind != socket_kind.tcp) return status.invalid;
            const pcb = s.pcb.tcp.?;
            pcb.keep_idle = @as(u32, @intCast(value)) * 1000;
            pcb.keep_intvl = 15_000;
            pcb.keep_cnt = 4;
            return status.ok;
        },
        else => return status.invalid,
    }
}

// CONNECTIONS (NETSTAT)

// Connection number index (TCP listening,
// active, closing, then UDP): true with it
pub fn connection(index: i32, out: *Connection) bool {
    const lists = [3]?*tcp_z.tcp_pcb{ tcp_z.tcp_listen_pcbs.listen_pcbs, tcp_z.tcp_active_pcbs, tcp_z.tcp_tw_pcbs };
    var at: i32 = 0;
    var l: usize = 0;
    while (l < 3) : (l += 1) {
        var p = lists[l];
        while (p != null) : (p = p.?.next) {
            const pp = p.?;
            at += 1;
            if (at - 1 != index) continue;
            out.proto = 6;
            out.state = pp.state;
            out.local = ip4_addr_z.ip4_addr_get_u32(ip_addr_z.ip_2_ip4(&pp.local_ip));
            out.local_port = pp.local_port;
            if (l == 0) {
                out.remote = 0;
                out.remote_port = 0;
                out.rx_queued = 0;
                out.tx_queued = 0;
            } else {
                out.remote = ip4_addr_z.ip4_addr_get_u32(ip_addr_z.ip_2_ip4(&pp.remote_ip));
                out.remote_port = pp.remote_port;
                const s: ?*Socket = @ptrCast(@alignCast(pp.callback_arg));
                out.rx_queued = if (s != null and s.?.rx != null) s.?.rx.?.tot_len - s.?.rx_off else 0;
                out.tx_queued = opt_z.TCP_SND_BUF - pp.snd_buf;
            }
            return true;
        }
    }
    var u = udp_z.udp_pcbs;
    while (u != null) : (u = u.?.next) {
        at += 1;
        if (at - 1 != index) continue;
        out.proto = 17;
        out.state = 0;
        out.local = ip4_addr_z.ip4_addr_get_u32(ip_addr_z.ip_2_ip4(&u.?.local_ip));
        out.local_port = u.?.local_port;
        const connected = (u.?.flags & udp_z.UDP_FLAGS_CONNECTED) != 0;
        out.remote = if (connected) ip4_addr_z.ip4_addr_get_u32(ip_addr_z.ip_2_ip4(&u.?.remote_ip)) else 0;
        out.remote_port = if (connected) u.?.remote_port else 0;
        out.rx_queued = 0;
        out.tx_queued = 0;
        return true;
    }
    return false;
}
