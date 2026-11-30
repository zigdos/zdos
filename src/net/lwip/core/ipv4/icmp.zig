// ICMP - Internet Control Message Protocol
//
// ICMP API
const opt_z = @import("../../opt.zig");
const arch_z = @import("../../arch.zig");
const err_z = @import("../../err.zig");
const def_z = @import("../def.zig");
const pbuf_z = @import("../pbuf.zig");
const netif_z = @import("../netif.zig");
const ip_z = @import("../ip.zig");
const ip4_addr_z = @import("ip4_addr.zig");
const ip4_z = @import("ip4.zig");
const inet_chksum_z = @import("../inet_chksum.zig");
const icmp_p = @import("../../prot/icmp.zig");
const ip4_p = @import("../../prot/ip4.zig");
const ip_p = @import("../../prot/ip.zig");

// ICMP destination unreachable codes
// net unreachable
pub const ICMP_DUR_NET = 0;
// host unreachable
pub const ICMP_DUR_HOST = 1;
// protocol unreachable
pub const ICMP_DUR_PROTO = 2;
// port unreachable
pub const ICMP_DUR_PORT = 3;
// fragmentation needed and DF set
pub const ICMP_DUR_FRAG = 4;
// source route failed
pub const ICMP_DUR_SR = 5;

// ICMP time exceeded codes
// time to live exceeded in transit
pub const ICMP_TE_TTL = 0;
// fragment reassembly time exceeded
pub const ICMP_TE_FRAG = 1;

pub fn icmp_port_unreach(isipv6: bool, p: *pbuf_z.pbuf) void {
    _ = isipv6;
    icmp_dest_unreach(p, ICMP_DUR_PORT);
}

// Some ICMP messages should be passed to the transport protocols. This
// is not implemented.

// The amount of data from the original packet to return in a dest-unreachable
const ICMP_DEST_UNREACH_DATASIZE = 8;

// Processes ICMP input packets, called from ip_input().
//
// Currently only processes icmp echo requests and sends
// out the echo response.
//
// @param p the icmp echo request packet, p->payload pointing to the icmp header
// @param inp the netif on which this packet was received
pub fn icmp_input(p_: *pbuf_z.pbuf, inp: *netif_z.netif) void {
    var p = p_;
    var type_: u8 = undefined;
    var iecho: *icmp_p.icmp_echo_hdr = undefined;
    var hlen: u16 = undefined;
    var src: *const ip4_addr_z.ip4_addr_t = undefined;

    const iphdr_in = ip_z.ip4_current_header().?;
    hlen = @as(u16, ip4_p.IPH_HL(iphdr_in)) * 4;

    done: {
        if (hlen < ip4_p.IP_HLEN) {
            break :done; // lenerr
        }
        if (p.len < @sizeOf(u16) * 2) {
            break :done; // lenerr
        }

        type_ = p.payload[0];
        switch (type_) {
            icmp_p.ICMP_ER => {
                // This is OK, echo reply might have been parsed by a raw PCB
                // (as obviously, an echo request has been sent, too).
            },
            icmp_p.ICMP_ECHO => {
                src = ip_z.ip4_current_dest_addr();
                // multicast destination address?
                if (ip4_addr_z.ip4_addr_ismulticast(ip_z.ip4_current_dest_addr())) {
                    break :done; // icmperr
                }
                // broadcast destination address?
                if (ip4_addr_z.ip4_addr_isbroadcast(ip_z.ip4_current_dest_addr(), ip_z.ip_current_netif().?)) {
                    break :done; // icmperr
                }
                if (p.tot_len < @sizeOf(icmp_p.icmp_echo_hdr)) {
                    break :done; // lenerr
                }
                {
                    if (inet_chksum_z.inet_chksum_pbuf(p) != 0) {
                        _ = pbuf_z.pbuf_free(p);
                        return;
                    }
                }
                if (pbuf_z.pbuf_header(p, @intCast(hlen + opt_z.PBUF_LINK_HLEN + opt_z.PBUF_LINK_ENCAPSULATION_HLEN)) != 0) {
                    // p is not big enough to contain link headers
                    // allocate a new one and copy p into it
                    // allocate new packet buffer with space for link headers
                    const r = pbuf_z.pbuf_alloc(pbuf_z.PBUF_LINK, p.tot_len + hlen, pbuf_z.PBUF_RAM) orelse {
                        break :done; // icmperr
                    };
                    if (r.len < hlen + @sizeOf(icmp_p.icmp_echo_hdr)) {
                        _ = pbuf_z.pbuf_free(r);
                        break :done; // icmperr
                    }
                    // copy the ip header
                    arch_z.MEMCPY(r.payload, iphdr_in, hlen);
                    // switch r->payload back to icmp header (cannot fail)
                    if (pbuf_z.pbuf_header(r, -@as(i16, @intCast(hlen))) != 0) {
                        arch_z.LWIP_ASSERT("icmp_input: moving r->payload to icmp header failed\n", false, @src());
                        _ = pbuf_z.pbuf_free(r);
                        break :done; // icmperr
                    }
                    // copy the rest of the packet without ip header
                    if (pbuf_z.pbuf_copy(r, p) != err_z.ERR_OK) {
                        _ = pbuf_z.pbuf_free(r);
                        break :done; // icmperr
                    }
                    // free the original p
                    _ = pbuf_z.pbuf_free(p);
                    // we now have an identical copy of p that has room for link headers
                    p = r;
                } else {
                    // restore p->payload to point to icmp header (cannot fail)
                    if (pbuf_z.pbuf_header(p, -@as(i16, @intCast(hlen + opt_z.PBUF_LINK_HLEN + opt_z.PBUF_LINK_ENCAPSULATION_HLEN))) != 0) {
                        arch_z.LWIP_ASSERT("icmp_input: restoring original p->payload failed\n", false, @src());
                        break :done; // icmperr
                    }
                }
                // At this point, all checks are OK.
                // We generate an answer by switching the dest and src ip addresses,
                // setting the icmp type to ECHO_RESPONSE and updating the checksum.
                iecho = @ptrCast(p.payload);
                if (pbuf_z.pbuf_header(p, @intCast(hlen)) != 0) {} else {
                    var ret: err_z.err_t = undefined;
                    const iphdr: *ip4_p.ip_hdr = @ptrCast(p.payload);
                    iphdr.src.addr = src.addr;
                    iphdr.dest.addr = ip_z.ip4_current_src_addr().addr;
                    icmp_p.ICMPH_TYPE_SET(iecho, icmp_p.ICMP_ER);
                    {
                        // adjust the checksum
                        if (iecho.chksum > def_z.PP_HTONS(0xffff - (icmp_p.ICMP_ECHO << 8))) {
                            iecho.chksum +%= def_z.PP_HTONS(icmp_p.ICMP_ECHO << 8) +% 1;
                        } else {
                            iecho.chksum +%= def_z.PP_HTONS(icmp_p.ICMP_ECHO << 8);
                        }
                    }

                    // Set the correct TTL and recalculate the header checksum.
                    ip4_p.IPH_TTL_SET(iphdr, opt_z.ICMP_TTL);
                    ip4_p.IPH_CHKSUM_SET(iphdr, 0);
                    {
                        ip4_p.IPH_CHKSUM_SET(iphdr, inet_chksum_z.inet_chksum(@ptrCast(iphdr), hlen));
                    }

                    // increase number of messages attempted to send
                    // increase number of echo replies attempted to send

                    // send an ICMP packet
                    ret = ip4_z.ip4_output_if(p, src, ip_z.LWIP_IP_HDRINCL, opt_z.ICMP_TTL, 0, ip_p.IP_PROTO_ICMP, inp);
                    if (ret != err_z.ERR_OK) {}
                }
            },
            else => {
                if (type_ == icmp_p.ICMP_DUR) {} else if (type_ == icmp_p.ICMP_TE) {} else if (type_ == icmp_p.ICMP_PP) {} else if (type_ == icmp_p.ICMP_SQ) {} else if (type_ == icmp_p.ICMP_RD) {} else if (type_ == icmp_p.ICMP_TS) {} else if (type_ == icmp_p.ICMP_TSR) {} else if (type_ == icmp_p.ICMP_AM) {} else if (type_ == icmp_p.ICMP_AMR) {}
            },
        }
    }
    // lenerr / icmperr
    _ = pbuf_z.pbuf_free(p);
}

// Send an icmp 'destination unreachable' packet, called from ip_input() if
// the transport layer protocol is unknown and from udp_input() if the local
// port is not bound.
//
// @param p the input packet for which the 'unreachable' should be sent,
//          p->payload pointing to the IP header
// @param t type of the 'unreachable' packet
pub fn icmp_dest_unreach(p: *pbuf_z.pbuf, t: u8) void {
    icmp_send_response(p, icmp_p.ICMP_DUR, t);
}

// Send a 'time exceeded' packet, called from ip_forward() if TTL is 0.
//
// @param p the input packet for which the 'time exceeded' should be sent,
//          p->payload pointing to the IP header
// @param t type of the 'time exceeded' packet
pub fn icmp_time_exceeded(p: *pbuf_z.pbuf, t: u8) void {
    icmp_send_response(p, icmp_p.ICMP_TE, t);
}

// Send an icmp packet in response to an incoming packet.
//
// @param p the input packet for which the 'unreachable' should be sent,
//          p->payload pointing to the IP header
// @param type Type of the ICMP header
// @param code Code of the ICMP header
fn icmp_send_response(p: *pbuf_z.pbuf, type_: u8, code: u8) void {
    var iphdr_src: ip4_addr_z.ip4_addr_t = undefined;

    // increase number of messages attempted to send

    // ICMP header + IP header + 8 bytes of data
    const q = pbuf_z.pbuf_alloc(pbuf_z.PBUF_IP, @sizeOf(icmp_p.icmp_echo_hdr) + ip4_p.IP_HLEN + ICMP_DEST_UNREACH_DATASIZE, pbuf_z.PBUF_RAM) orelse {
        return;
    };
    arch_z.LWIP_ASSERT("check that first pbuf can hold icmp message", (q.len >= (@sizeOf(icmp_p.icmp_echo_hdr) + ip4_p.IP_HLEN + ICMP_DEST_UNREACH_DATASIZE)), @src());

    const iphdr: *ip4_p.ip_hdr = @ptrCast(p.payload);

    // we can use the echo header here
    const icmphdr: *icmp_p.icmp_echo_hdr = @ptrCast(q.payload);
    icmphdr.type = type_;
    icmphdr.code = code;
    icmphdr.id = 0;
    icmphdr.seqno = 0;

    // copy fields from original packet
    arch_z.SMEMCPY(q.payload + @sizeOf(icmp_p.icmp_echo_hdr), p.payload, ip4_p.IP_HLEN + ICMP_DEST_UNREACH_DATASIZE);

    iphdr_src.addr = iphdr.src.addr;
    const netif = ip4_z.ip4_route(&iphdr_src);
    if (netif != null) {
        // calculate checksum
        icmphdr.chksum = 0;
        {
            icmphdr.chksum = inet_chksum_z.inet_chksum(@ptrCast(icmphdr), q.len);
        }
        _ = ip4_z.ip4_output_if(q, null, &iphdr_src, opt_z.ICMP_TTL, 0, ip_p.IP_PROTO_ICMP, netif.?);
    }
    _ = pbuf_z.pbuf_free(q);
}
