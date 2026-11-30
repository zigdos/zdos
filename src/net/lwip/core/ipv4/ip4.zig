// This is the IPv4 layer implementation for incoming and outgoing IP traffic.
//
// @see ip_frag.c
//
// IPv4 API
const std = @import("std");
const arch_z = @import("../../arch.zig");
const err_z = @import("../../err.zig");
const def_z = @import("../def.zig");
const pbuf_z = @import("../pbuf.zig");
const netif_z = @import("../netif.zig");
const ip_z = @import("../ip.zig");
const ip_addr_z = @import("../ip_addr.zig");
const ip4_addr_z = @import("ip4_addr.zig");
const ip4_frag_z = @import("ip4_frag.zig");
const icmp_z = @import("icmp.zig");
const dhcp_z = @import("dhcp.zig");
const inet_chksum_z = @import("../inet_chksum.zig");
const raw_z = @import("../raw.zig");
const udp_z = @import("../udp.zig");
const tcp_in_z = @import("../tcp_in.zig");
const stack_z = @import("../../../stack.zig");
const nat_z = @import("../../../nat.zig");
const ip4_p = @import("../../prot/ip4.zig");
const ip_p = @import("../../prot/ip.zig");
const icmp_p = @import("../../prot/icmp.zig");
const udp_p = @import("../../prot/udp.zig");

const err_t = err_z.err_t;

pub const LWIP_IPV4_SRC_ROUTING = 0;

pub fn ip_init() void {} // Compatibility define, no init needed.
pub fn ip4_route_src(dest: *const ip4_addr_z.ip4_addr_t, src: ?*const ip4_addr_z.ip4_addr_t) ?*netif_z.netif {
    _ = src;
    return ip4_route(dest);
}

pub fn ip4_netif_get_local_ip(netif: ?*netif_z.netif) ?*const ip_addr_z.ip_addr_t {
    return if (netif != null) netif_z.netif_ip_addr4(netif.?) else null;
}

// Some defines for DHCP to let link-layer-addressed packets through while the
// netif is down.
// To use this in your own application/protocol, define LWIP_IP_ACCEPT_UDP_PORT(port)
// to return 1 if the port is accepted and 0 if the port is not accepted.
// accept DHCP client port only
fn IP_ACCEPT_LINK_LAYER_ADDRESSED_PORT(port: u16) bool {
    return port == def_z.PP_NTOHS(dhcp_z.DHCP_CLIENT_PORT);
}

// The IP header ID of the next outgoing IP packet
var ip_id: u16 = 0;

// Finds the appropriate network interface for a given IP address. It
// searches the list of network interfaces linearly. A match is found
// if the masked IP address of the network interface equals the masked
// IP address given to the function.
//
// @param dest the destination IP address for which to find the route
// @return the netif on which to send to reach dest
pub fn ip4_route(dest: *const ip4_addr_z.ip4_addr_t) ?*netif_z.netif {
    var netif: ?*netif_z.netif = undefined;

    // iterate through netifs
    netif = netif_z.netif_list;
    while (netif != null) : (netif = netif.?.next) {
        const n = netif.?;
        // is the netif up, does it have a link and a valid address?
        if ((netif_z.netif_is_up(n) != 0) and (netif_z.netif_is_link_up(n) != 0) and !ip4_addr_z.ip4_addr_isany_val(netif_z.netif_ip4_addr(n).*)) {
            // network mask matches?
            if (ip4_addr_z.ip4_addr_netcmp(dest, netif_z.netif_ip4_addr(n), netif_z.netif_ip4_netmask(n))) {
                // return netif on which to forward IP packet
                return n;
            }
            // gateway matches on a non broadcast interface? (i.e. peer in a point to point interface)
            if (((n.flags & netif_z.NETIF_FLAG_BROADCAST) == 0) and ip4_addr_z.ip4_addr_cmp(dest, netif_z.netif_ip4_gw(n))) {
                // return netif on which to forward IP packet
                return n;
            }
        }
    }

    netif = stack_z.routeHook(dest);
    if (netif != null) {
        return netif;
    }

    if ((netif_z.netif_default == null) or (netif_z.netif_is_up(netif_z.netif_default.?) == 0) or (netif_z.netif_is_link_up(netif_z.netif_default.?) == 0) or
        ip4_addr_z.ip4_addr_isany_val(netif_z.netif_ip4_addr(netif_z.netif_default.?).*))
    {
        // No matching netif found and default netif is not usable.
        // If this is not good enough for you, use LWIP_HOOK_IP4_ROUTE()
        return null;
    }

    return netif_z.netif_default;
}

// Determine whether an IP address is in a reserved set of addresses
// that may not be forwarded, or whether datagrams to that destination
// may be forwarded.
// @param p the packet to forward
// @return 1: can forward 0: discard
fn ip4_canforward(p: *pbuf_z.pbuf) bool {
    const addr: u32 = def_z.lwip_htonl(ip4_addr_z.ip4_addr_get_u32(ip_z.ip4_current_dest_addr()));

    {
        const ret = stack_z.canForwardHook(p, addr);
        if (ret >= 0) {
            return ret != 0;
        }
    }

    if ((p.flags & pbuf_z.PBUF_FLAG_LLBCAST) != 0) {
        // don't route link-layer broadcasts
        return false;
    }
    if (((p.flags & pbuf_z.PBUF_FLAG_LLMCAST) != 0) and !ip4_addr_z.IP_MULTICAST(addr)) {
        // don't route link-layer multicasts unless the destination address is an IP
        // multicast address
        return false;
    }
    if (ip4_addr_z.IP_EXPERIMENTAL(addr)) {
        return false;
    }
    if (ip4_addr_z.IP_CLASSA(addr)) {
        const net: u32 = addr & ip4_addr_z.IP_CLASSA_NET;
        if ((net == 0) or (net == (@as(u32, ip4_addr_z.IP_LOOPBACKNET) << ip4_addr_z.IP_CLASSA_NSHIFT))) {
            // don't route loopback packets
            return false;
        }
    }
    return true;
}

// Forwards an IP packet. It finds an appropriate route for the
// packet, decrements the TTL value of the packet, adjusts the
// checksum and outputs the packet on the appropriate interface.
//
// @param p the packet to forward (p->payload points to IP header)
// @param iphdr the IP header of the input packet
// @param inp the netif on which this packet was received
fn ip4_forward(p: *pbuf_z.pbuf, iphdr: *ip4_p.ip_hdr, inp: *netif_z.netif) void {
    if (!ip4_canforward(p)) {
        return; // return_noroute
    }

    // RFC3927 2.7: do not forward link-local addresses
    if (ip4_addr_z.ip4_addr_islinklocal(ip_z.ip4_current_dest_addr())) {
        return; // return_noroute
    }

    // Find network interface where to forward this IP packet to.
    const netif = ip4_route_src(ip_z.ip4_current_dest_addr(), ip_z.ip4_current_src_addr()) orelse {
        // @todo: send ICMP_DUR_NET?
        return; // return_noroute
    };

    // decrement TTL
    ip4_p.IPH_TTL_SET(iphdr, ip4_p.IPH_TTL(iphdr) -% 1);
    // send ICMP if TTL == 0
    if (ip4_p.IPH_TTL(iphdr) == 0) {
        // Don't send ICMP messages in response to ICMP messages
        if (ip4_p.IPH_PROTO(iphdr) != ip_p.IP_PROTO_ICMP) {
            icmp_z.icmp_time_exceeded(p, icmp_z.ICMP_TE_TTL);
        }
        return;
    }

    // Incrementally update the IP checksum.
    if (ip4_p.IPH_CHKSUM(iphdr) >= def_z.PP_HTONS(0xffff - 0x100)) {
        ip4_p.IPH_CHKSUM_SET(iphdr, ip4_p.IPH_CHKSUM(iphdr) +% def_z.PP_HTONS(0x100) +% 1);
    } else {
        ip4_p.IPH_CHKSUM_SET(iphdr, ip4_p.IPH_CHKSUM(iphdr) +% def_z.PP_HTONS(0x100));
    }

    // ZDOS: the packet leaves on netif (NAT's place); 0: dropped
    if (!stack_z.forwardHook(p, inp, netif)) {
        return;
    }
    // don't fragment if interface has mtu set to 0 [loopif]
    if (netif.mtu != 0 and (p.tot_len > netif.mtu)) {
        if ((ip4_p.IPH_OFFSET(iphdr) & def_z.PP_NTOHS(ip4_p.IP_DF)) == 0) {
            _ = ip4_frag_z.ip4_frag(p, netif, ip_z.ip4_current_dest_addr());
        } else {
            // send ICMP Destination Unreachable code 4: "Fragmentation Needed and DF Set"
            icmp_z.icmp_dest_unreach(p, icmp_z.ICMP_DUR_FRAG);
        }
        return;
    }
    // transmit pbuf on chosen interface
    _ = netif.output.?(netif, p, ip_z.ip4_current_dest_addr());
}

// Return true if the current input packet should be accepted on this netif
fn ip4_input_accept(netif: *netif_z.netif) bool {
    // interface is up and configured?
    if ((netif_z.netif_is_up(netif) != 0) and (!ip4_addr_z.ip4_addr_isany_val(netif_z.netif_ip4_addr(netif).*))) {
        // unicast to this interface address?
        if (ip4_addr_z.ip4_addr_cmp(ip_z.ip4_current_dest_addr(), netif_z.netif_ip4_addr(netif)) or
            // or broadcast on this interface network address?
            ip4_addr_z.ip4_addr_isbroadcast(ip_z.ip4_current_dest_addr(), netif))
        {
            // accept on this netif
            return true;
        }
    }
    return false;
}

// This function is called by the network interface device driver when
// an IP packet is received. The function does the basic checks of the
// IP header such as packet size being at least larger than the header
// size etc. If the packet was not destined for us, the packet is
// forwarded (using ip_forward). The IP checksum is always checked.
//
// Finally, the packet is sent to the upper layer protocol input function.
//
// @param p the received IP packet (p->payload points to IP header)
// @param inp the netif on which this packet was received
// @return ERR_OK if the packet was processed (could return ERR_* if it wasn't
//         processed, but currently always returns ERR_OK)
pub fn ip4_input(p_: *pbuf_z.pbuf, inp: *netif_z.netif) err_t {
    var p = p_;
    var iphdr: *ip4_p.ip_hdr = undefined;
    var netif: ?*netif_z.netif = undefined;
    var iphdr_hlen: u16 = undefined;
    var iphdr_len: u16 = undefined;
    var check_ip_src = true;

    // identify the IP header
    iphdr = @ptrCast(p.payload);
    if (ip4_p.IPH_V(iphdr) != 4) {
        _ = pbuf_z.pbuf_free(p);
        return err_z.ERR_OK;
    }

    if (nat_z.inbound(p, inp)) {
        // the packet has been eaten
        return err_z.ERR_OK;
    }

    // obtain IP header length in number of 32-bit words
    iphdr_hlen = ip4_p.IPH_HL(iphdr);
    // calculate IP header length in bytes
    iphdr_hlen *= 4;
    // obtain ip length in bytes
    iphdr_len = def_z.lwip_ntohs(ip4_p.IPH_LEN(iphdr));

    // Trim pbuf. This is especially required for packets < 60 bytes.
    if (iphdr_len < p.tot_len) {
        pbuf_z.pbuf_realloc(p, iphdr_len);
    }

    // header length exceeds first pbuf length, or ip length exceeds total pbuf length?
    if ((iphdr_hlen > p.len) or (iphdr_len > p.tot_len) or (iphdr_hlen < ip4_p.IP_HLEN)) {
        if (iphdr_hlen < ip4_p.IP_HLEN) {}
        if (iphdr_hlen > p.len) {}
        if (iphdr_len > p.tot_len) {}
        // free (drop) packet pbufs
        _ = pbuf_z.pbuf_free(p);
        return err_z.ERR_OK;
    }

    // verify checksum
    {
        if (inet_chksum_z.inet_chksum(@ptrCast(iphdr), iphdr_hlen) != 0) {
            _ = pbuf_z.pbuf_free(p);
            return err_z.ERR_OK;
        }
    }

    // copy IP addresses to aligned ip_addr_t
    ip_addr_z.ip_addr_copy_from_ip4(&ip_z.ip_data.current_iphdr_dest, .{ .addr = iphdr.dest.addr });
    ip_addr_z.ip_addr_copy_from_ip4(&ip_z.ip_data.current_iphdr_src, .{ .addr = iphdr.src.addr });

    // match packet against an interface, i.e. is this packet for us?
    if (ip4_addr_z.ip4_addr_ismulticast(ip_z.ip4_current_dest_addr())) {
        if ((netif_z.netif_is_up(inp) != 0) and (!ip4_addr_z.ip4_addr_isany_val(netif_z.netif_ip4_addr(inp).*))) {
            netif = inp;
        } else {
            netif = null;
        }
    } else {
        // start trying with inp. if that's not acceptable, start walking the
        // list of configured netifs.
        if (ip4_input_accept(inp)) {
            netif = inp;
        } else {
            netif = null;
            // Packets sent to the loopback address must not be accepted on an
            // interface that does not have the loopback address assigned to it,
            // unless a non-loopback interface is used for loopback traffic.
            if (!ip4_addr_z.ip4_addr_isloopback(ip_z.ip4_current_dest_addr())) {
                netif = netif_z.netif_list;
                while (netif != null) : (netif = netif.?.next) {
                    if (netif == inp) {
                        // we checked that before already
                        continue;
                    }
                    if (ip4_input_accept(netif.?)) {
                        break;
                    }
                }
            }
        }
    }

    // Pass DHCP messages regardless of destination address. DHCP traffic is addressed
    // using link layer addressing (such as Ethernet MAC) so we must not filter on IP.
    // According to RFC 1542 section 3.1.1, referred by RFC 2131).
    //
    // If you want to accept private broadcast communication while a netif is down,
    // define LWIP_IP_ACCEPT_UDP_PORT(dst_port), e.g.:
    //
    // #define LWIP_IP_ACCEPT_UDP_PORT(dst_port) ((dst_port) == PP_NTOHS(12345))
    if (netif == null) {
        // remote port is DHCP server?
        if (ip4_p.IPH_PROTO(iphdr) == ip_p.IP_PROTO_UDP) {
            const udphdr: *udp_p.udp_hdr = @ptrCast(@as([*]u8, @ptrCast(iphdr)) + iphdr_hlen);
            if (IP_ACCEPT_LINK_LAYER_ADDRESSED_PORT(udphdr.dest)) {
                netif = inp;
                check_ip_src = false;
            }
        }
    }

    // broadcast or multicast packet source address? Compliant with RFC 1122: 3.2.1.3
    if (check_ip_src
        // DHCP servers need 0.0.0.0 to be allowed as source address (RFC 1.1.2.2: 3.2.1.3/a)
    and !ip4_addr_z.ip4_addr_isany_val(ip_z.ip4_current_src_addr().*))
    {
        if ((ip4_addr_z.ip4_addr_isbroadcast(ip_z.ip4_current_src_addr(), inp)) or
            (ip4_addr_z.ip4_addr_ismulticast(ip_z.ip4_current_src_addr())))
        {
            // packet source is not valid
            // free (drop) packet pbufs
            _ = pbuf_z.pbuf_free(p);
            return err_z.ERR_OK;
        }
    }

    // packet not for us?
    if (netif == null) {
        // packet not for us, route or discard
        // non-broadcast packet?
        if (!ip4_addr_z.ip4_addr_isbroadcast(ip_z.ip4_current_dest_addr(), inp)) {
            // try to forward IP packet on (other) interfaces
            ip4_forward(p, iphdr, inp);
        } else {}
        _ = pbuf_z.pbuf_free(p);
        return err_z.ERR_OK;
    }
    // packet consists of multiple fragments?
    if ((ip4_p.IPH_OFFSET(iphdr) & def_z.PP_HTONS(ip4_p.IP_OFFMASK | ip4_p.IP_MF)) != 0) {
        // reassemble the packet
        p = ip4_frag_z.ip4_reass(p) orelse {
            // packet not fully reassembled yet?
            return err_z.ERR_OK;
        };
        iphdr = @ptrCast(p.payload);
    }

    // send to upper layers

    ip_z.ip_data.current_netif = netif;
    ip_z.ip_data.current_input_netif = inp;
    ip_z.ip_data.current_ip4_header = iphdr;
    ip_z.ip_data.current_ip_header_tot_len = @as(u16, ip4_p.IPH_HL(iphdr)) * 4;

    // raw input did not eat the packet?
    if (raw_z.raw_input(p, inp) == 0) {
        _ = pbuf_z.pbuf_header(p, -@as(i16, @intCast(iphdr_hlen))); // Move to payload, no check necessary.

        switch (ip4_p.IPH_PROTO(iphdr)) {
            ip_p.IP_PROTO_UDP => {
                udp_z.udp_input(p, inp);
            },
            ip_p.IP_PROTO_TCP => {
                tcp_in_z.tcp_input(p, inp);
            },
            ip_p.IP_PROTO_ICMP => {
                icmp_z.icmp_input(p, inp);
            },
            else => {
                // send ICMP destination protocol unreachable unless is was a broadcast
                if (!ip4_addr_z.ip4_addr_isbroadcast(ip_z.ip4_current_dest_addr(), netif.?) and
                    !ip4_addr_z.ip4_addr_ismulticast(ip_z.ip4_current_dest_addr()))
                {
                    _ = pbuf_z.pbuf_header_force(p, @intCast(iphdr_hlen)); // Move to ip header, no check necessary.
                    p.payload = @ptrCast(iphdr);
                    icmp_z.icmp_dest_unreach(p, icmp_z.ICMP_DUR_PROTO);
                }
                _ = pbuf_z.pbuf_free(p);
            },
        }
    }

    // @todo: this is not really necessary...
    ip_z.ip_data.current_netif = null;
    ip_z.ip_data.current_input_netif = null;
    ip_z.ip_data.current_ip4_header = null;
    ip_z.ip_data.current_ip_header_tot_len = 0;
    ip4_addr_z.ip4_addr_set_any(ip_z.ip4_current_src_addr());
    ip4_addr_z.ip4_addr_set_any(ip_z.ip4_current_dest_addr());

    return err_z.ERR_OK;
}

// Sends an IP packet on a network interface. This function constructs
// the IP header and calculates the IP header checksum. If the source
// IP address is NULL, the IP address of the outgoing network
// interface is filled in as source address.
// If the destination IP address is LWIP_IP_HDRINCL, p is assumed to already
// include an IP header and p->payload points to it instead of the data.
//
// @param p the packet to send (p->payload points to the data, e.g. next
//            protocol header; if dest == LWIP_IP_HDRINCL, p already includes an
//            IP header and p->payload points to that IP header)
// @param src the source IP address to send from (if src == IP4_ADDR_ANY, the
//         IP  address of the netif used to send is used as source address)
// @param dest the destination IP address to send the packet to
// @param ttl the TTL value to be set in the IP header
// @param tos the TOS value to be set in the IP header
// @param proto the PROTOCOL to be set in the IP header
// @param netif the netif on which to send this packet
// @return ERR_OK if the packet was sent OK
//         ERR_BUF if p doesn't have enough space for IP/LINK headers
//         returns errors returned by netif->output
//
// @note ip_id: RFC791 "some host may be able to simply use
//  unique identifiers independent of destination"
pub fn ip4_output_if(p: *pbuf_z.pbuf, src: ?*const ip4_addr_z.ip4_addr_t, dest: ?*const ip4_addr_z.ip4_addr_t, ttl: u8, tos: u8, proto: u8, netif: *netif_z.netif) err_t {
    var src_used = src;
    if (dest != ip_z.LWIP_IP_HDRINCL) {
        if (ip4_addr_z.ip4_addr_isany(src)) {
            src_used = netif_z.netif_ip4_addr(netif);
        }
    }

    return ip4_output_if_src(p, src_used, dest, ttl, tos, proto, netif);
}

// Same as ip_output_if() but 'src' address is not replaced by netif address
// when it is 'any'.
pub fn ip4_output_if_src(p: *pbuf_z.pbuf, src: ?*const ip4_addr_z.ip4_addr_t, dest_: ?*const ip4_addr_z.ip4_addr_t, ttl: u8, tos: u8, proto: u8, netif: *netif_z.netif) err_t {
    var dest = dest_;
    var iphdr: *ip4_p.ip_hdr = undefined;
    var dest_addr: ip4_addr_z.ip4_addr_t = undefined;
    var chk_sum: u32 = 0;

    // Should the IP header be generated or is it already included in p?
    if (dest != ip_z.LWIP_IP_HDRINCL) {
        const ip_hlen: u16 = ip4_p.IP_HLEN;
        // generate IP header
        if (pbuf_z.pbuf_header(p, ip4_p.IP_HLEN) != 0) {
            return err_z.ERR_BUF;
        }

        iphdr = @ptrCast(p.payload);
        arch_z.LWIP_ASSERT("check that first pbuf can hold struct ip_hdr", (p.len >= @sizeOf(ip4_p.ip_hdr)), @src());

        ip4_p.IPH_TTL_SET(iphdr, ttl);
        ip4_p.IPH_PROTO_SET(iphdr, proto);
        chk_sum +%= def_z.PP_NTOHS(@as(u16, proto) | (@as(u16, ttl) << 8));

        // dest cannot be NULL here
        iphdr.dest.addr = dest.?.addr;
        chk_sum +%= iphdr.dest.addr & 0xFFFF;
        chk_sum +%= iphdr.dest.addr >> 16;

        ip4_p.IPH_VHL_SET(iphdr, 4, @intCast(ip_hlen / 4));
        ip4_p.IPH_TOS_SET(iphdr, tos);
        chk_sum +%= def_z.PP_NTOHS(@as(u16, tos) | (@as(u16, iphdr._v_hl) << 8));
        ip4_p.IPH_LEN_SET(iphdr, def_z.lwip_htons(p.tot_len));
        chk_sum +%= iphdr._len;
        ip4_p.IPH_OFFSET_SET(iphdr, 0);
        ip4_p.IPH_ID_SET(iphdr, def_z.lwip_htons(ip_id));
        chk_sum +%= iphdr._id;
        ip_id +%= 1;

        if (src == null) {
            iphdr.src.addr = ip_addr_z.IP4_ADDR_ANY4.addr;
        } else {
            // src cannot be NULL here
            iphdr.src.addr = src.?.addr;
        }

        chk_sum +%= iphdr.src.addr & 0xFFFF;
        chk_sum +%= iphdr.src.addr >> 16;
        chk_sum = (chk_sum >> 16) + (chk_sum & 0xFFFF);
        chk_sum = (chk_sum >> 16) + chk_sum;
        chk_sum = ~chk_sum;
        {
            iphdr._chksum = @truncate(chk_sum); // network order
        }
    } else {
        // IP header already included in p
        iphdr = @ptrCast(p.payload);
        dest_addr.addr = iphdr.dest.addr;
        dest = &dest_addr;
    }

    if (ip4_addr_z.ip4_addr_cmp(dest.?, netif_z.netif_ip4_addr(netif))) {
        // Packet to self, enqueue it for loopback
        return netif_z.netif_loop_output(netif, p);
    }
    // don't fragment if interface has mtu set to 0 [loopif]
    if (netif.mtu != 0 and (p.tot_len > netif.mtu)) {
        return ip4_frag_z.ip4_frag(p, netif, dest.?);
    }

    return netif.output.?(netif, p, dest.?);
}

// Simple interface to ip_output_if. It finds the outgoing network
// interface and calls upon ip_output_if to do the actual work.
//
// @param p the packet to send (p->payload points to the data, e.g. next
//            protocol header; if dest == LWIP_IP_HDRINCL, p already includes an
//            IP header and p->payload points to that IP header)
// @param src the source IP address to send from (if src == IP4_ADDR_ANY, the
//         IP  address of the netif used to send is used as source address)
// @param dest the destination IP address to send the packet to
// @param ttl the TTL value to be set in the IP header
// @param tos the TOS value to be set in the IP header
// @param proto the PROTOCOL to be set in the IP header
//
// @return ERR_RTE if no route is found
//         see ip_output_if() for more return values
pub fn ip4_output(p: *pbuf_z.pbuf, src: ?*const ip4_addr_z.ip4_addr_t, dest: *const ip4_addr_z.ip4_addr_t, ttl: u8, tos: u8, proto: u8) err_t {
    const netif = ip4_route_src(dest, src) orelse {
        return err_z.ERR_RTE;
    };

    return ip4_output_if(p, src, dest, ttl, tos, proto, netif);
}
