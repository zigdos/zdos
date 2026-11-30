// User Datagram Protocol module
// The code for the User Datagram Protocol UDP & UDPLite (RFC 3828).
// See also @ref udp_raw
//
// UDP API (to be used from TCPIP thread)
const opt_z = @import("../opt.zig");
const arch_z = @import("../arch.zig");
const err_z = @import("../err.zig");
const def_z = @import("def.zig");
const pbuf_z = @import("pbuf.zig");
const memp_z = @import("memp.zig");
const netif_z = @import("netif.zig");
const ip_z = @import("ip.zig");
const ip_addr_z = @import("ip_addr.zig");
const ip4_addr_z = @import("ipv4/ip4_addr.zig");
const icmp_z = @import("ipv4/icmp.zig");
const inet_chksum_z = @import("inet_chksum.zig");
const udp_p = @import("../prot/udp.zig");
const ip_p = @import("../prot/ip.zig");

const err_t = err_z.err_t;

pub const UDP_FLAGS_NOCHKSUM = 0x01;
pub const UDP_FLAGS_UDPLITE = 0x02;
pub const UDP_FLAGS_CONNECTED = 0x04;
pub const UDP_FLAGS_MULTICAST_LOOP = 0x08;

// Function prototype for udp pcb receive callback functions
// addr and port are in same byte order as in the pcb
// The callback is responsible for freeing the pbuf
// if it's not used any more.
//
// ATTENTION: Be aware that 'addr' might point into the pbuf 'p' so freeing this pbuf
//            can make 'addr' invalid, too.
//
// @param arg user supplied argument (udp_pcb.recv_arg)
// @param pcb the udp_pcb which received data
// @param p the packet buffer that was received
// @param addr the remote IP address from which the packet was received
// @param port the remote port from which the packet was received
pub const udp_recv_fn = *const fn (arg: ?*anyopaque, pcb: *udp_pcb, p: *pbuf_z.pbuf, addr: *const ip_addr_z.ip_addr_t, port: u16) void;

// the UDP protocol control block
pub const udp_pcb = struct {
    // Common members of all PCB types (IP_PCB)
    local_ip: ip_addr_z.ip_addr_t,
    remote_ip: ip_addr_z.ip_addr_t,
    so_options: u8,
    tos: u8,
    ttl: u8,

    // Protocol specific PCB members

    next: ?*udp_pcb,

    flags: u8,
    // ports are in host byte order
    local_port: u16,
    remote_port: u16,

    // receive callback function
    recv: ?udp_recv_fn,
    // user-supplied argument for the recv callback
    recv_arg: ?*anyopaque,
};

pub fn udp_flags(pcb: *udp_pcb) u8 {
    return pcb.flags;
}
pub fn udp_setflags(pcb: *udp_pcb, f: u8) void {
    pcb.flags = f;
}

pub fn udp_new_ip6() ?*udp_pcb {
    return udp_new_ip_type(ip_addr_z.IPADDR_TYPE_V6);
}

// @todo Check the use of '(struct udp_pcb).chksum_len_rx'!

pub const UDP_LOCAL_PORT_RANGE_START = 0xc000;
pub const UDP_LOCAL_PORT_RANGE_END = 0xffff;

// last local UDP port
var udp_port: u16 = UDP_LOCAL_PORT_RANGE_START;

// The list of UDP PCBs
// exported in udp.h (was static)
pub var udp_pcbs: ?*udp_pcb = null;

// Initialize this module.
pub fn udp_init() void {}

// Allocate a new local UDP port.
//
// @return a new (free) local UDP port number
fn udp_new_port() u16 {
    var n: u16 = 0;

    again: while (true) {
        const old = udp_port;
        udp_port +%= 1;
        if (old == UDP_LOCAL_PORT_RANGE_END) {
            udp_port = UDP_LOCAL_PORT_RANGE_START;
        }
        // Check all PCBs.
        var pcb = udp_pcbs;
        while (pcb != null) : (pcb = pcb.?.next) {
            if (pcb.?.local_port == udp_port) {
                n += 1;
                if (n > (UDP_LOCAL_PORT_RANGE_END - UDP_LOCAL_PORT_RANGE_START)) {
                    return 0;
                }
                continue :again;
            }
        }
        return udp_port;
    }
}

// Common code to see if the current input packet matches the pcb
// (current input packet is accessed via ip(4/6)_current_* macros)
//
// @param pcb pcb to check
// @param inp network interface on which the datagram was received (only used for IPv4)
// @param broadcast 1 if his is an IPv4 broadcast (global or subnet-only), 0 otherwise (only used for IPv4)
// @return 1 on match, 0 otherwise
fn udp_input_local_match(pcb: *udp_pcb, inp: *netif_z.netif, broadcast: bool) bool {
    // Dual-stack: PCBs listening to any IP type also listen to any IP address
    if (ip_addr_z.IP_IS_ANY_TYPE_VAL(pcb.local_ip)) {
        return true;
    }

    // Only need to check PCB if incoming IP version matches PCB IP version
    if (ip_addr_z.IP_ADDR_PCB_VERSION_MATCH_EXACT(pcb, ip_z.ip_current_dest_addr())) {
        // Special case: IPv4 broadcast: all or broadcasts in my subnet
        // Note: broadcast variable can only be 1 if it is an IPv4 broadcast
        if (broadcast) {
            {
                if (ip4_addr_z.ip4_addr_isany(ip_addr_z.ip_2_ip4(&pcb.local_ip)) or
                    ((ip_z.ip4_current_dest_addr().addr == ip4_addr_z.IPADDR_BROADCAST)) or
                    ip4_addr_z.ip4_addr_netcmp(ip_addr_z.ip_2_ip4(&pcb.local_ip), ip_z.ip4_current_dest_addr(), netif_z.netif_ip4_netmask(inp)))
                {
                    return true;
                }
            }
        } else
        // Handle IPv4 and IPv6: all or exact match
        if (ip_addr_z.ip_addr_isany(&pcb.local_ip) or ip_addr_z.ip_addr_cmp(&pcb.local_ip, ip_z.ip_current_dest_addr())) {
            return true;
        }
    }

    return false;
}

// Process an incoming UDP datagram.
//
// Given an incoming UDP datagram (as a chain of pbufs) this function
// finds a corresponding UDP PCB and hands over the pbuf to the pcbs
// recv function. If no pcb is found or the datagram is incorrect, the
// pbuf is freed.
//
// @param p pbuf to be demultiplexed to a UDP PCB (p->payload pointing to the UDP header)
// @param inp network interface on which the datagram was received.
pub fn udp_input(p: *pbuf_z.pbuf, inp: *netif_z.netif) void {
    var udphdr: *udp_p.udp_hdr = undefined;
    var pcb: ?*udp_pcb = undefined;
    var prev: ?*udp_pcb = undefined;
    var uncon_pcb: ?*udp_pcb = undefined;
    var src: u16 = undefined;
    var dest: u16 = undefined;
    var broadcast: bool = undefined;
    var for_us = false;

    // Check minimum length (UDP header)
    if (p.len < udp_p.UDP_HLEN) {
        // drop short packets
        _ = pbuf_z.pbuf_free(p);
        return; // end
    }

    udphdr = @ptrCast(p.payload);

    // is broadcast packet ?
    broadcast = ip_addr_z.ip_addr_isbroadcast(ip_z.ip_current_dest_addr(), ip_z.ip_current_netif().?);

    // convert src and dest ports to host byte order
    src = def_z.lwip_ntohs(udphdr.src);
    dest = def_z.lwip_ntohs(udphdr.dest);

    // print the UDP source and destination

    pcb = null;
    prev = null;
    uncon_pcb = null;
    // Iterate through the UDP pcb list for a matching pcb.
    // 'Perfect match' pcbs (connected to the remote port & ip address) are
    // preferred. If no perfect match is found, the first unconnected pcb that
    // matches the local port and ip address gets the datagram.
    pcb = udp_pcbs;
    while (pcb != null) : (pcb = pcb.?.next) {
        // print the PCB local and remote address

        // compare PCB local addr+port to UDP destination addr+port
        if ((pcb.?.local_port == dest) and
            udp_input_local_match(pcb.?, inp, broadcast))
        {
            if (((pcb.?.flags & UDP_FLAGS_CONNECTED) == 0) and
                ((uncon_pcb == null)
                // prefer specific IPs over cath-all
                or !ip_addr_z.ip_addr_isany(&pcb.?.local_ip)))
            {
                // the first unconnected matching PCB
                uncon_pcb = pcb;
            }

            // compare PCB remote addr+port to UDP source addr+port
            if ((pcb.?.remote_port == src) and
                (ip_addr_z.ip_addr_isany_val(pcb.?.remote_ip) or
                    ip_addr_z.ip_addr_cmp(&pcb.?.remote_ip, ip_z.ip_current_src_addr())))
            {
                // the first fully matching PCB
                if (prev != null) {
                    // move the pcb to the front of udp_pcbs so that is
                    // found faster next time
                    prev.?.next = pcb.?.next;
                    pcb.?.next = udp_pcbs;
                    udp_pcbs = pcb;
                } else {}
                break;
            }
        }

        prev = pcb;
    }
    // no fully matching pcb found? then look for an unconnected pcb
    if (pcb == null) {
        pcb = uncon_pcb;
    }

    // Check checksum if this is a match or if it was directed at us.
    if (pcb != null) {
        for_us = true;
    } else {
        if (!ip_z.ip_current_is_v6()) {
            for_us = ip4_addr_z.ip4_addr_cmp(netif_z.netif_ip4_addr(inp), ip_z.ip4_current_dest_addr());
        }
    }

    if (for_us) {
        chkerr: {
            {
                if (udphdr.chksum != 0) {
                    if (inet_chksum_z.ip_chksum_pseudo(p, ip_p.IP_PROTO_UDP, p.tot_len, ip_z.ip_current_src_addr(), ip_z.ip_current_dest_addr()) != 0) {
                        break :chkerr;
                    }
                }
            }
            if (pbuf_z.pbuf_header(p, -udp_p.UDP_HLEN) != 0) {
                // Can we cope with this failing? Just assert for now
                arch_z.LWIP_ASSERT("pbuf_header failed\n", false, @src());
                _ = pbuf_z.pbuf_free(p);
                return; // end
            }

            if (pcb != null) {
                // callback
                if (pcb.?.recv != null) {
                    // now the recv function is responsible for freeing p
                    pcb.?.recv.?(pcb.?.recv_arg, pcb.?, p, ip_z.ip_current_src_addr(), src);
                } else {
                    // no recv function registered? then we have to free the pbuf!
                    _ = pbuf_z.pbuf_free(p);
                    return; // end
                }
            } else {
                // No match was found, send ICMP destination port unreachable unless
                // destination address was broadcast/multicast.
                if (!broadcast and !ip_addr_z.ip_addr_ismulticast(ip_z.ip_current_dest_addr())) {
                    // move payload pointer back to ip header
                    _ = pbuf_z.pbuf_header_force(p, @intCast(ip_z.ip_current_header_tot_len() + udp_p.UDP_HLEN));
                    icmp_z.icmp_port_unreach(ip_z.ip_current_is_v6(), p);
                }
                _ = pbuf_z.pbuf_free(p);
            }
            return; // end
        }
        // chkerr:
        _ = pbuf_z.pbuf_free(p);
    } else {
        _ = pbuf_z.pbuf_free(p);
    }
}

// Send data using UDP.
//
// @param pcb UDP PCB used to send the data.
// @param p chain of pbuf's to be sent.
//
// The datagram will be sent to the current remote_ip & remote_port
// stored in pcb. If the pcb is not bound to a port, it will
// automatically be bound to a random port.
//
// @return lwIP error code.
// - ERR_OK. Successful. No error occurred.
// - ERR_MEM. Out of memory.
// - ERR_RTE. Could not find route to destination address.
// - ERR_VAL. No PCB or PCB is dual-stack
// - More errors could be returned by lower protocol layers.
//
// @see udp_disconnect() udp_sendto()
pub fn udp_send(pcb: ?*udp_pcb, p: *pbuf_z.pbuf) err_t {
    if ((pcb == null) or ip_addr_z.IP_IS_ANY_TYPE_VAL(pcb.?.remote_ip)) {
        return err_z.ERR_VAL;
    }

    // send to the packet using remote ip and port stored in the pcb
    return udp_sendto(pcb, p, &pcb.?.remote_ip, pcb.?.remote_port);
}

// Send data to a specified address using UDP.
//
// @param pcb UDP PCB used to send the data.
// @param p chain of pbuf's to be sent.
// @param dst_ip Destination IP address.
// @param dst_port Destination UDP port.
//
// dst_ip & dst_port are expected to be in the same byte order as in the pcb.
//
// If the PCB already has a remote address association, it will
// be restored after the data is sent.
//
// @return lwIP error code (@see udp_send for possible error codes)
//
// @see udp_disconnect() udp_send()
pub fn udp_sendto(pcb: ?*udp_pcb, p: *pbuf_z.pbuf, dst_ip: ?*const ip_addr_z.ip_addr_t, dst_port: u16) err_t {
    var src_ip_route: *const ip_addr_z.ip_addr_t = undefined;

    if ((pcb == null) or (dst_ip == null) or !ip_addr_z.IP_ADDR_PCB_VERSION_MATCH(pcb, dst_ip)) {
        return err_z.ERR_VAL;
    }

    if (ip_addr_z.IP_IS_ANY_TYPE_VAL(pcb.?.local_ip)) {
        // Don't call ip_route() with IP_ANY_TYPE
        src_ip_route = ip_addr_z.IP46_ADDR_ANY(ip_addr_z.IP_GET_TYPE(dst_ip));
    } else {
        src_ip_route = &pcb.?.local_ip;
    }

    // find the outgoing network interface for this packet
    const netif = ip_z.ip_route(src_ip_route, dst_ip.?);

    // no outgoing network interface could be found?
    if (netif == null) {
        return err_z.ERR_RTE;
    }
    return udp_sendto_if(pcb, p, dst_ip, dst_port, netif);
}

// Send data to a specified address using UDP.
// The netif used for sending can be specified.
//
// This function exists mainly for DHCP, to be able to send UDP packets
// on a netif that is still down.
//
// @param pcb UDP PCB used to send the data.
// @param p chain of pbuf's to be sent.
// @param dst_ip Destination IP address.
// @param dst_port Destination UDP port.
// @param netif the netif used for sending.
//
// dst_ip & dst_port are expected to be in the same byte order as in the pcb.
//
// @return lwIP error code (@see udp_send for possible error codes)
//
// @see udp_disconnect() udp_send()
pub fn udp_sendto_if(pcb: ?*udp_pcb, p: *pbuf_z.pbuf, dst_ip: ?*const ip_addr_z.ip_addr_t, dst_port: u16, netif: ?*netif_z.netif) err_t {
    var src_ip: *const ip_addr_z.ip_addr_t = undefined;

    if ((pcb == null) or (dst_ip == null) or !ip_addr_z.IP_ADDR_PCB_VERSION_MATCH(pcb, dst_ip)) {
        return err_z.ERR_VAL;
    }

    // PCB local address is IP_ANY_ADDR or multicast?
    if (ip4_addr_z.ip4_addr_isany(ip_addr_z.ip_2_ip4(&pcb.?.local_ip)) or
        ip4_addr_z.ip4_addr_ismulticast(ip_addr_z.ip_2_ip4(&pcb.?.local_ip)))
    {
        // if the local_ip is any or multicast
        // use the outgoing network interface IP address as source address
        src_ip = netif_z.netif_ip_addr4(netif.?);
    } else {
        // check if UDP PCB local IP address is correct
        // this could be an old address if netif->ip_addr has changed
        if (!ip4_addr_z.ip4_addr_cmp(ip_addr_z.ip_2_ip4(&(pcb.?.local_ip)), netif_z.netif_ip4_addr(netif.?))) {
            // local_ip doesn't match, drop the packet
            return err_z.ERR_RTE;
        }
        // use UDP PCB local IP address as source address
        src_ip = &pcb.?.local_ip;
    }
    return udp_sendto_if_src(pcb, p, dst_ip, dst_port, netif, src_ip);
}

// Same as @ref udp_sendto_if, but with source address
pub fn udp_sendto_if_src(pcb: ?*udp_pcb, p: *pbuf_z.pbuf, dst_ip: ?*const ip_addr_z.ip_addr_t, dst_port: u16, netif: ?*netif_z.netif, src_ip: ?*const ip_addr_z.ip_addr_t) err_t {
    var udphdr: *udp_p.udp_hdr = undefined;
    var err: err_t = undefined;
    var q: *pbuf_z.pbuf = undefined; // q will be sent down the stack
    var ip_proto: u8 = undefined;
    var ttl: u8 = undefined;

    if ((pcb == null) or (dst_ip == null) or !ip_addr_z.IP_ADDR_PCB_VERSION_MATCH(pcb, src_ip) or
        !ip_addr_z.IP_ADDR_PCB_VERSION_MATCH(pcb, dst_ip))
    {
        return err_z.ERR_VAL;
    }

    // if the PCB is not yet bound to a port, bind it here
    if (pcb.?.local_port == 0) {
        err = udp_bind(pcb, &pcb.?.local_ip, pcb.?.local_port);
        if (err != err_z.ERR_OK) {
            return err;
        }
    }

    // packet too large to add a UDP header without causing an overflow?
    if ((p.tot_len +% udp_p.UDP_HLEN) < p.tot_len) {
        return err_z.ERR_MEM;
    }
    // not enough space to add an UDP header to first pbuf in given p chain?
    if (pbuf_z.pbuf_header(p, udp_p.UDP_HLEN) != 0) {
        // allocate header in a separate new pbuf
        // new header pbuf could not be allocated?
        q = pbuf_z.pbuf_alloc(pbuf_z.PBUF_IP, udp_p.UDP_HLEN, pbuf_z.PBUF_RAM) orelse {
            return err_z.ERR_MEM;
        };
        if (p.tot_len != 0) {
            // chain header q in front of given pbuf p (only if p contains data)
            pbuf_z.pbuf_chain(q, p);
        }
        // first pbuf q points to header pbuf
    } else {
        // adding space for header within p succeeded
        // first pbuf q equals given pbuf
        q = p;
    }
    arch_z.LWIP_ASSERT("check that first pbuf can hold struct udp_hdr", (q.len >= @sizeOf(udp_p.udp_hdr)), @src());
    // q now represents the packet to be sent
    udphdr = @ptrCast(q.payload);
    udphdr.src = def_z.lwip_htons(pcb.?.local_port);
    udphdr.dest = def_z.lwip_htons(dst_port);
    // in UDP, 0 checksum means 'no checksum'
    udphdr.chksum = 0x0000;

    // Multicast Loop?

    { // UDP
        udphdr.len = def_z.lwip_htons(q.tot_len);
        // calculate checksum
        {
            // Checksum is mandatory over IPv6.
            if (ip_addr_z.IP_IS_V6(dst_ip) or (pcb.?.flags & UDP_FLAGS_NOCHKSUM) == 0) {
                var udpchksum: u16 = undefined;
                {
                    udpchksum = inet_chksum_z.ip_chksum_pseudo(q, ip_p.IP_PROTO_UDP, q.tot_len, src_ip.?, dst_ip.?);
                }

                // chksum zero must become 0xffff, as zero means 'no checksum'
                if (udpchksum == 0x0000) {
                    udpchksum = 0xffff;
                }
                udphdr.chksum = udpchksum;
            }
        }
        ip_proto = ip_p.IP_PROTO_UDP;
    }

    // Determine TTL to use
    ttl = pcb.?.ttl;

    // output to IP
    err = ip_z.ip_output_if_src(q, src_ip, dst_ip, ttl, pcb.?.tos, ip_proto, netif.?);

    // @todo: must this be increased even if error occurred?

    // did we chain a separate header pbuf earlier?
    if (q != p) {
        // free the header pbuf
        _ = pbuf_z.pbuf_free(q);
        // p is still referenced by the caller, and will live on
    }

    return err;
}

// Bind an UDP PCB.
//
// @param pcb UDP PCB to be bound with a local address ipaddr and port.
// @param ipaddr local IP address to bind with. Use IP4_ADDR_ANY to
// bind to all local interfaces.
// @param port local UDP port to bind with. Use 0 to automatically bind
// to a random port between UDP_LOCAL_PORT_RANGE_START and
// UDP_LOCAL_PORT_RANGE_END.
//
// ipaddr & port are expected to be in the same byte order as in the pcb.
//
// @return lwIP error code.
// - ERR_OK. Successful. No error occurred.
// - ERR_USE. The specified ipaddr and port are already bound to by
// another UDP PCB.
//
// @see udp_disconnect()
pub fn udp_bind(pcb: ?*udp_pcb, ipaddr_: ?*const ip_addr_z.ip_addr_t, port_: u16) err_t {
    var ipaddr = ipaddr_;
    var port = port_;
    var rebind: u8 = undefined;

    // Don't propagate NULL pointer (IPv4 ANY) to subsequent functions
    if (ipaddr == null) {
        ipaddr = ip_addr_z.IP4_ADDR_ANY;
    }

    // still need to check for ipaddr == NULL in IPv6 only case
    if ((pcb == null) or (ipaddr == null)) {
        return err_z.ERR_VAL;
    }

    rebind = 0;
    // Check for double bind and rebind of the same pcb
    var ipcb = udp_pcbs;
    while (ipcb != null) : (ipcb = ipcb.?.next) {
        // is this UDP PCB already on active list?
        if (pcb == ipcb) {
            rebind = 1;
            break;
        }
    }

    // no port specified?
    if (port == 0) {
        port = udp_new_port();
        if (port == 0) {
            // no more ports available in local range
            return err_z.ERR_USE;
        }
    } else {
        ipcb = udp_pcbs;
        while (ipcb != null) : (ipcb = ipcb.?.next) {
            if (pcb != ipcb) {
                // By default, we don't allow to bind to a port that any other udp
                // PCB is already bound to, unless *all* PCBs with that port have tha
                // REUSEADDR flag set.
                if (ip_z.ip_get_option(pcb.?, ip_z.SOF_REUSEADDR) == 0 or
                    ip_z.ip_get_option(ipcb.?, ip_z.SOF_REUSEADDR) == 0)
                {
                    // port matches that of PCB in list and REUSEADDR not set -> reject
                    if ((ipcb.?.local_port == port) and
                        // IP address matches?
                        ip_addr_z.ip_addr_cmp(&ipcb.?.local_ip, ipaddr.?))
                    {
                        // other PCB already binds to this local IP and port
                        return err_z.ERR_USE;
                    }
                }
            }
        }
    }

    ip_addr_z.ip_addr_set_ipaddr(&pcb.?.local_ip, ipaddr);

    pcb.?.local_port = port;
    // pcb not active yet?
    if (rebind == 0) {
        // place the PCB on the active list if not already there
        pcb.?.next = udp_pcbs;
        udp_pcbs = pcb;
    }
    return err_z.ERR_OK;
}

// Connect an UDP PCB.
//
// This will associate the UDP PCB with the remote address.
//
// @param pcb UDP PCB to be connected with remote address ipaddr and port.
// @param ipaddr remote IP address to connect with.
// @param port remote UDP port to connect with.
//
// @return lwIP error code
//
// ipaddr & port are expected to be in the same byte order as in the pcb.
//
// The udp pcb is bound to a random local port if not already bound.
//
// @see udp_disconnect()
pub fn udp_connect(pcb: ?*udp_pcb, ipaddr: ?*const ip_addr_z.ip_addr_t, port: u16) err_t {
    if ((pcb == null) or (ipaddr == null)) {
        return err_z.ERR_VAL;
    }

    if (pcb.?.local_port == 0) {
        const err = udp_bind(pcb, &pcb.?.local_ip, pcb.?.local_port);
        if (err != err_z.ERR_OK) {
            return err;
        }
    }

    ip_addr_z.ip_addr_set_ipaddr(&pcb.?.remote_ip, ipaddr);

    pcb.?.remote_port = port;
    pcb.?.flags |= UDP_FLAGS_CONNECTED;

    // Insert UDP PCB into the list of active UDP PCBs.
    var ipcb = udp_pcbs;
    while (ipcb != null) : (ipcb = ipcb.?.next) {
        if (pcb == ipcb) {
            // already on the list, just return
            return err_z.ERR_OK;
        }
    }
    // PCB not yet on the list, add PCB now
    pcb.?.next = udp_pcbs;
    udp_pcbs = pcb;
    return err_z.ERR_OK;
}

// Disconnect a UDP PCB
//
// @param pcb the udp pcb to disconnect.
pub fn udp_disconnect(pcb: *udp_pcb) void {
    // reset remote address association
    ip_addr_z.ip_addr_set_any(ip_addr_z.IP_IS_V6_VAL(pcb.remote_ip), &pcb.remote_ip);
    pcb.remote_port = 0;
    // mark PCB as unconnected
    pcb.flags &= ~@as(u8, UDP_FLAGS_CONNECTED);
}

// Set a receive callback for a UDP PCB
//
// This callback will be called when receiving a datagram for the pcb.
//
// @param pcb the pcb for which to set the recv callback
// @param recv function pointer of the callback function
// @param recv_arg additional argument to pass to the callback function
pub fn udp_recv(pcb: *udp_pcb, recv: ?udp_recv_fn, recv_arg: ?*anyopaque) void {
    // remember recv() callback and user data
    pcb.recv = recv;
    pcb.recv_arg = recv_arg;
}

// Remove an UDP PCB.
//
// @param pcb UDP PCB to be removed. The PCB is removed from the list of
// UDP PCB's and the data structure is freed from memory.
//
// @see udp_new()
pub fn udp_remove(pcb: *udp_pcb) void {
    // pcb to be removed is first in list?
    if (udp_pcbs == pcb) {
        // make list start at 2nd pcb
        udp_pcbs = udp_pcbs.?.next;
        // pcb not 1st in list
    } else {
        var pcb2 = udp_pcbs;
        while (pcb2 != null) : (pcb2 = pcb2.?.next) {
            // find pcb in udp_pcbs list
            if (pcb2.?.next != null and pcb2.?.next == pcb) {
                // remove pcb from list
                pcb2.?.next = pcb.next;
                break;
            }
        }
    }
    memp_z.memp_free(memp_z.MEMP_UDP_PCB, pcb);
}

// Create a UDP PCB.
//
// @return The UDP PCB which was created. NULL if the PCB data structure
// could not be allocated.
//
// @see udp_remove()
pub fn udp_new() ?*udp_pcb {
    const pcb: ?*udp_pcb = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_UDP_PCB)));
    // could allocate UDP PCB?
    if (pcb != null) {
        // UDP Lite: by initializing to all zeroes, chksum_len is set to 0
        // which means checksum is generated over the whole datagram per default
        // (recommended as default by RFC 3828).
        // initialize PCB to all zeroes
        arch_z.memset(pcb.?, 0, @sizeOf(udp_pcb));
        pcb.?.ttl = opt_z.UDP_TTL;
    }
    return pcb;
}

// Create a UDP PCB for specific IP type.
//
// @param type IP address type, see @ref lwip_ip_addr_type definitions.
// If you want to listen to IPv4 and IPv6 (dual-stack) packets,
// supply @ref IPADDR_TYPE_ANY as argument and bind to @ref IP_ANY_TYPE.
// @return The UDP PCB which was created. NULL if the PCB data structure
// could not be allocated.
//
// @see udp_remove()
pub fn udp_new_ip_type(type_: u8) ?*udp_pcb {
    const pcb = udp_new();
    _ = type_;
    return pcb;
}

// This function is called from netif.c when address is changed
//
// @param old_addr IP address of the netif before change
// @param new_addr IP address of the netif after change
pub fn udp_netif_ip_addr_changed(old_addr: ?*const ip_addr_z.ip_addr_t, new_addr: ?*const ip_addr_z.ip_addr_t) void {
    if (!ip_addr_z.ip_addr_isany(old_addr) and !ip_addr_z.ip_addr_isany(new_addr)) {
        var upcb = udp_pcbs;
        while (upcb != null) : (upcb = upcb.?.next) {
            // PCB bound to current local interface address?
            if (ip_addr_z.ip_addr_cmp(&upcb.?.local_ip, old_addr.?)) {
                // The PCB is bound to the old ipaddr and
                // is set to bound to the new one instead
                ip_addr_z.ip_addr_copy(&upcb.?.local_ip, new_addr.?.*);
            }
        }
    }
}
