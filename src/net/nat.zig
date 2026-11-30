// NAT (masquerading) for NAT=: packets forwarded out of an
// outside interface take its address and a port (ICMP echo: an
// identifier) of ours, and the answers are mapped back by it.
// FORWARD= sends a port of ours to an inside machine.
// Called from lwIP's forwarding (forwardHook) and input
// (ip4_input), under the
// network lock like the rest of lwIP.
const std = @import("std");
const arch_z = @import("lwip/arch.zig");
const pbuf_z = @import("lwip/core/pbuf.zig");
const netif_z = @import("lwip/core/netif.zig");
const udp_z = @import("lwip/core/udp.zig");
const tcp_z = @import("lwip/core/tcp.zig");
const inet_chksum_z = @import("lwip/core/inet_chksum.zig");
const ip4_addr_z = @import("lwip/core/ipv4/ip4_addr.zig");
const ip4_z = @import("lwip/core/ipv4/ip4.zig");
const ip4_frag_z = @import("lwip/core/ipv4/ip4_frag.zig");
const stack_z = @import("stack.zig");

const ENTRIES = 1024;
const FORWARDS = 16;
const OUTSIDES = 8;
// Our ports: below lwIP's own (0xC000 ...), so they don't meet
const PORT_FIRST = 0x8000;
const PORT_COUNT = 0x4000;

const P_ICMP = 1;
const P_TCP = 6;
const P_UDP = 17;

// TCP: what was seen of the connection, for its time-out
const T_REPLIED = 1;
const T_FIN_OUT = 2;
const T_FIN_IN = 4;
const T_RST = 8;

const Entry = struct {
    used: u8,
    proto: u8,
    tcp: u8,
    inside: [4]u8, // as in the packets
    remote: [4]u8,
    inside_port: u16,
    remote_port: u16,
    port: u16, // ICMP: identifiers, remote_port 0
    out: ?*netif_z.netif,
    last: u32,
};

var entries: [ENTRIES]Entry = std.mem.zeroes([ENTRIES]Entry);
var outsides: [OUTSIDES]?*netif_z.netif = [_]?*netif_z.netif{null} ** OUTSIDES;
var outside_count: i32 = 0;
const Forward = struct {
    proto: u8,
    port: u16,
    to_port: u16,
    to: [4]u8,
};
var forwards: [FORWARDS]Forward = std.mem.zeroes([FORWARDS]Forward);
var forward_count: i32 = 0;
var next_port: u16 = 0;

fn sysNow() u32 {
    return arch_z.sys_now();
}

pub fn enable(iface: i32) bool {
    const n = stack_z.netifOf(iface);
    if (n == null or outside_count == OUTSIDES) return false;
    outsides[@intCast(outside_count)] = n;
    outside_count += 1;
    return true;
}

pub fn addForward(proto: i32, port: u16, to: u32, to_port: u16) bool {
    if (forward_count == FORWARDS) return false;
    const f = &forwards[@intCast(forward_count)];
    f.proto = @intCast(proto);
    f.port = port;
    f.to_port = to_port;
    arch_z.memcpy(&f.to, &to, 4);
    forward_count += 1;
    return true;
}

pub fn isOn(n: ?*netif_z.netif) bool {
    var i: usize = 0;
    while (i < outside_count) : (i += 1) {
        if (outsides[i] == n) return true;
    }
    return false;
}

// Live entries (NETSTAT-like counts, tests)
pub fn entryCount() i32 {
    var k: i32 = 0;
    var i: usize = 0;
    while (i < ENTRIES) : (i += 1) k += entries[i].used;
    return k;
}

// CHECKSUMS: CHANGED IN PLACE (RFC 1624)

fn rd16(p: [*]const u8) u16 {
    return @as(u16, p[0]) << 8 | p[1];
}

fn wr16(p: [*]u8, v: u16) void {
    p[0] = @truncate(v >> 8);
    p[1] = @truncate(v);
}

fn fix16(sum: [*]u8, old: u16, new: u16) void {
    var s: u32 = @as(u32, ~rd16(sum)) + @as(u32, ~old) + new;
    s = (s & 0xFFFF) + (s >> 16);
    s = (s & 0xFFFF) + (s >> 16);
    wr16(sum, ~@as(u16, @truncate(s)));
}

fn fix32(sum: [*]u8, old: [*]const u8, new: [*]const u8) void {
    fix16(sum, rd16(old), rd16(new));
    fix16(sum, rd16(old + 2), rd16(new + 2));
}

// An address at a (IP header field) becomes to;
// sums that cover it follow
fn setAddr(a: [*]u8, to: [*]const u8, ip_sum: ?[*]u8, sum4: ?[*]u8, udp: bool) void {
    const l4 = sum4 != null and !(udp and rd16(sum4.?) == 0); // UDP: 0 is none
    if (ip_sum != null) fix32(ip_sum.?, a, to);
    if (l4) fix32(sum4.?, a, to);
    if (l4 and udp and rd16(sum4.?) == 0) wr16(sum4.?, 0xFFFF);
    arch_z.memcpy(a, to, 4);
}

fn setPort(at: [*]u8, to: u16, sum4: ?[*]u8, udp: bool) void {
    if (sum4 != null and !(udp and rd16(sum4.?) == 0)) {
        fix16(sum4.?, rd16(at), to);
        if (udp and rd16(sum4.?) == 0) wr16(sum4.?, 0xFFFF);
    }
    wr16(at, to);
}

fn lifetime(e: *const Entry) u32 {
    if (e.proto == P_TCP) {
        if ((e.tcp & T_RST) != 0 or (e.tcp & (T_FIN_OUT | T_FIN_IN)) == (T_FIN_OUT | T_FIN_IN)) return 10 * 1000;
        if ((e.tcp & T_REPLIED) == 0 or (e.tcp & (T_FIN_OUT | T_FIN_IN)) != 0) return 240 * 1000;
        return 7440 * 1000; // RFC 5382: 2 h 4 min at least
    }
    return if (e.proto == P_UDP) 180 * 1000 else 30 * 1000;
}

fn live(e: *Entry, now: u32) bool {
    if (e.used != 0 and now -% e.last > lifetime(e)) e.used = 0;
    return e.used != 0;
}

fn forwardedPort(proto: u8, port: u16) bool {
    var i: usize = 0;
    while (i < forward_count) : (i += 1) {
        if (forwards[i].proto == proto and forwards[i].port == port) return true;
    }
    return false;
}

// One of lwIP's own sockets has the
// port (the router's own connections)
fn localPort(proto: u8, port: u16) bool {
    if (proto == P_UDP) {
        var u = udp_z.udp_pcbs;
        while (u != null) : (u = u.?.next) {
            if (u.?.local_port == port) return true;
        }
    } else if (proto == P_TCP) {
        const lists = [_]?*tcp_z.tcp_pcb{ tcp_z.tcp_active_pcbs, tcp_z.tcp_tw_pcbs, tcp_z.tcp_bound_pcbs };
        var l: usize = 0;
        while (l < 3) : (l += 1) {
            var t = lists[l];
            while (t != null) : (t = t.?.next) {
                if (t.?.local_port == port) return true;
            }
        }
        var t = tcp_z.tcp_listen_pcbs.listen_pcbs;
        while (t != null) : (t = t.?.next) {
            if (t.?.local_port == port) return true;
        }
    }
    return false;
}

fn portFree(proto: u8, out: ?*netif_z.netif, port: u16, now: u32) bool {
    var i: usize = 0;
    while (i < ENTRIES) : (i += 1) {
        const e = &entries[i];
        if (e.used != 0 and e.proto == proto and e.port == port and e.out == out and live(e, now)) return false;
    }
    return !forwardedPort(proto, port) and !localPort(proto, port);
}

// A free slot: an unused or timed-out
// one, else the one quiet longest
fn newEntry(now: u32) *Entry {
    var old = &entries[0];
    var i: usize = 0;
    while (i < ENTRIES) : (i += 1) {
        const e = &entries[i];
        if (!live(e, now)) return e;
        if (now -% e.last > now -% old.last) old = e;
    }
    old.used = 0;
    return old;
}

fn findOut(proto: u8, out: ?*netif_z.netif, inside: [*]const u8, iport: u16, remote: [*]const u8, rport: u16, now: u32) ?*Entry {
    var i: usize = 0;
    while (i < ENTRIES) : (i += 1) {
        const e = &entries[i];
        if (e.used != 0 and e.proto == proto and e.out == out and e.inside_port == iport and e.remote_port == rport and
            arch_z.memcmp(&e.inside, inside, 4) == 0 and arch_z.memcmp(&e.remote, remote, 4) == 0 and live(e, now))
        {
            return e;
        }
    }
    return null;
}

fn findIn(proto: u8, in: ?*netif_z.netif, port: u16, remote: [*]const u8, rport: u16, now: u32) ?*Entry {
    var i: usize = 0;
    while (i < ENTRIES) : (i += 1) {
        const e = &entries[i];
        if (e.used != 0 and e.proto == proto and e.out == in and e.port == port and e.remote_port == rport and
            arch_z.memcmp(&e.remote, remote, 4) == 0 and live(e, now))
        {
            return e;
        }
    }
    return null;
}

fn add(proto: u8, out: ?*netif_z.netif, inside: [*]const u8, iport: u16, remote: [*]const u8, rport: u16, port_: i32, now: u32) ?*Entry {
    var port = port_;
    if (port < 0) {
        var k: u32 = 0;
        while (k < PORT_COUNT and port < 0) : (k += 1) {
            const p: u16 = PORT_FIRST + next_port;
            next_port = (next_port + 1) % PORT_COUNT;
            if (portFree(proto, out, p, now)) port = p;
        }
        if (port < 0) return null;
    }
    const e = newEntry(now);
    arch_z.memset(e, 0, @sizeOf(Entry));
    e.used = 1;
    e.proto = proto;
    e.out = out;
    arch_z.memcpy(&e.inside, inside, 4);
    arch_z.memcpy(&e.remote, remote, 4);
    e.inside_port = iport;
    e.remote_port = rport;
    e.port = @intCast(port);
    e.last = now;
    return e;
}

const IP_SRC = 12;
const IP_DST = 16;
const IP_SUM = 10;

fn l4_need(proto: u8) u16 {
    return if (proto == P_TCP) 20 else 8;
}

fn l4_sum(proto: u8, l4: [*]u8) [*]u8 {
    return if (proto == P_TCP) l4 + 16 else if (proto == P_UDP) l4 + 6 else l4 + 2;
}

// Forwarded out of `out`: true sends it, false drops it (no port left,
// headers not in the first buffer)
pub fn outbound(p: *pbuf_z.pbuf, in: *netif_z.netif, out: *netif_z.netif) bool {
    if (outside_count == 0 or in == out or !isOn(out)) return true;
    const ip: [*]u8 = p.payload;
    const hlen: u16 = @as(u16, ip[0] & 15) * 4;
    const ours: [*]const u8 = @ptrCast(netif_z.netif_ip4_addr(out));
    if (ip4_addr_z.ip4_addr_isany_val(netif_z.netif_ip4_addr(out).*) or arch_z.memcmp(ip + IP_SRC, ours, 4) == 0) return true;
    const proto: u8 = ip[9];
    const first = (rd16(ip + 6) & 0x1FFF) == 0;
    const now = sysNow();
    var e: ?*Entry = null;
    const l4 = ip + hlen;
    if (first and (proto == P_TCP or proto == P_UDP or (proto == P_ICMP and p.len >= hlen + 8 and l4[0] == 8))) {
        if (p.len < hlen + l4_need(proto)) return false;
        const icmp = proto == P_ICMP;
        const iport: u16 = if (icmp) rd16(l4 + 4) else rd16(l4);
        const rport: u16 = if (icmp) 0 else rd16(l4 + 2);
        e = findOut(proto, out, ip + IP_SRC, iport, ip + IP_DST, rport, now);
        if (e == null) e = add(proto, out, ip + IP_SRC, iport, ip + IP_DST, rport, -1, now);
        if (e == null) return false;
        e.?.last = now;
        if (proto == P_TCP) {
            const flags: u8 = l4[13];
            if ((flags & 0x12) == 0x02) e.?.tcp = 0; // a new SYN: a new connection on the same ports
            if ((flags & 0x01) != 0) e.?.tcp |= T_FIN_OUT;
            if ((flags & 0x04) != 0) e.?.tcp |= T_RST;
        }
        const sum = l4_sum(proto, l4);
        setPort(if (icmp) l4 + 4 else l4, e.?.port, sum, proto == P_UDP);
        setAddr(ip + IP_SRC, ours, ip + IP_SUM, if (icmp) null else sum, proto == P_UDP);
        return true;
    }
    // Later fragments, other protocols, other ICMP: the address alone
    setAddr(ip + IP_SRC, ours, ip + IP_SUM, null, false);
    return true;
}

// An ICMP error about a packet of ours (the original header and
// 8 bytes or more of it follow): to the
// inside machine that sent that packet
fn icmpErrorIn(p: *pbuf_z.pbuf, in: *netif_z.netif, ip: [*]u8, hlen: u16, len: u16, now: u32) void {
    const icmp = ip + hlen;
    const orig = icmp + 8;
    if (len < hlen + 8 + 20 or p.len < len) return;
    const ohlen: u16 = @as(u16, orig[0] & 15) * 4;
    const oproto: u8 = orig[9];
    const ol4 = orig + ohlen;
    const ol4_off: u32 = @as(u32, hlen) + 8 + ohlen;
    const quoted: i32 = @as(i32, len) - @as(i32, @intCast(ol4_off));
    if (ohlen < 20 or len < ol4_off + 8 or (rd16(orig + 6) & 0x1FFF) != 0) return;
    if (arch_z.memcmp(orig + IP_SRC, netif_z.netif_ip4_addr(in), 4) != 0) return;
    const oicmp = oproto == P_ICMP;
    if (!(oproto == P_TCP or oproto == P_UDP or (oicmp and ol4[0] == 8))) return;
    const e = findIn(oproto, in, if (oicmp) rd16(ol4 + 4) else rd16(ol4), orig + IP_DST, if (oicmp) 0 else rd16(ol4 + 2), now) orelse return;
    // The original's sum, if it is in the quoted part
    const osum: ?[*]u8 = if (oproto == P_TCP) (if (quoted >= 18) ol4 + 16 else null) else l4_sum(oproto, ol4);
    setPort(if (oicmp) ol4 + 4 else ol4, e.inside_port, osum, oproto == P_UDP);
    setAddr(orig + IP_SRC, &e.inside, orig + IP_SUM, if (oicmp) null else osum, oproto == P_UDP);
    setAddr(ip + IP_DST, &e.inside, ip + IP_SUM, null, false);
    // The ICMP sum covers all of it: anew
    wr16(icmp + 2, 0);
    const s: u16 = inet_chksum_z.inet_chksum(icmp, len - hlen);
    arch_z.memcpy(icmp + 2, &s, 2);
}

// ip4_input: answers to our ports become the inside
// machine's (lwIP then forwards them); true
// when the packet was taken (fragments)
pub fn inbound(p: *pbuf_z.pbuf, in: *netif_z.netif) bool {
    if (outside_count == 0 or !isOn(in) or p.len < 20) return false;
    const ip: [*]u8 = p.payload;
    const hlen: u16 = @as(u16, ip[0] & 15) * 4;
    const len: u16 = rd16(ip + 2);
    if (hlen < 20 or p.len < hlen or len < hlen or len > p.tot_len) return false;
    if (arch_z.memcmp(ip + IP_DST, netif_z.netif_ip4_addr(in), 4) != 0) return false;
    if (len < p.tot_len) pbuf_z.pbuf_realloc(p, len);
    if ((rd16(ip + 6) & 0x3FFF) != 0) {
        // A fragment: whole first (the ports
        // are in the first one), then in again
        if (inet_chksum_z.inet_chksum(ip, hlen) != 0) return false;
        const whole = ip4_frag_z.ip4_reass(p);
        if (whole != null) _ = ip4_z.ip4_input(whole.?, in);
        return true;
    }
    const proto: u8 = ip[9];
    const l4 = ip + hlen;
    const now = sysNow();
    if (p.len < hlen + l4_need(proto)) return false;
    if (proto == P_ICMP) {
        if (l4[0] == 3 or l4[0] == 11 or l4[0] == 12) {
            icmpErrorIn(p, in, ip, hlen, len, now);
            return false;
        }
        if (l4[0] != 0) return false; // echo replies only
        const ie = findIn(P_ICMP, in, rd16(l4 + 4), ip + IP_SRC, 0, now) orelse return false;
        ie.last = now;
        setPort(l4 + 4, ie.inside_port, l4 + 2, false);
        setAddr(ip + IP_DST, &ie.inside, ip + IP_SUM, null, false);
        return false;
    }
    if (proto != P_TCP and proto != P_UDP) return false;
    const port: u16 = rd16(l4 + 2);
    const rport: u16 = rd16(l4);
    var e = findIn(proto, in, port, ip + IP_SRC, rport, now);
    if (e == null) {
        var f: usize = 0;
        while (f < forward_count and !(forwards[f].proto == proto and forwards[f].port == port)) f += 1;
        if (f == forward_count) return false; // the router's own
        e = add(proto, in, &forwards[f].to, forwards[f].to_port, ip + IP_SRC, rport, port, now);
        if (e == null) return false;
    }
    e.?.last = now;
    if (proto == P_TCP) {
        const flags: u8 = l4[13];
        if ((flags & 0x12) == 0x02) e.?.tcp = 0; // FORWARD=: a new connection
        e.?.tcp |= T_REPLIED;
        if ((flags & 0x01) != 0) e.?.tcp |= T_FIN_IN;
        if ((flags & 0x04) != 0) e.?.tcp |= T_RST;
    }
    const sum = l4_sum(proto, l4);
    setPort(l4 + 2, e.?.inside_port, sum, proto == P_UDP);
    setAddr(ip + IP_DST, &e.?.inside, ip + IP_SUM, sum, proto == P_UDP);
    return false;
}
