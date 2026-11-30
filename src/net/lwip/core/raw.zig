// Implementation of raw protocol PCBs for low-level handling of
// different types of protocols besides (or overriding) those
// already available in lwIP.
// See also @ref raw_raw
//
// raw API (to be used from TCPIP thread)
const opt_z = @import("../opt.zig");
const arch_z = @import("../arch.zig");
const err_z = @import("../err.zig");
const pbuf_z = @import("pbuf.zig");
const memp_z = @import("memp.zig");
const netif_z = @import("netif.zig");
const ip_z = @import("ip.zig");
const ip_addr_z = @import("ip_addr.zig");
const ip4_p = @import("../prot/ip4.zig");

const err_t = err_z.err_t;

pub const RAW_FLAGS_CONNECTED = 0x01;
pub const RAW_FLAGS_HDRINCL = 0x02;
pub const RAW_FLAGS_MULTICAST_LOOP = 0x04;

// Function prototype for raw pcb receive callback functions.
// @param arg user supplied argument (raw_pcb.recv_arg)
// @param pcb the raw_pcb which received data
// @param p the packet buffer that was received
// @param addr the remote IP address from which the packet was received
// @return 1 if the packet was 'eaten' (aka. deleted),
//         0 if the packet lives on
// If returning 1, the callback is responsible for freeing the pbuf
// if it's not used any more.
pub const raw_recv_fn = *const fn (arg: ?*anyopaque, pcb: *raw_pcb, p: *pbuf_z.pbuf, addr: *const ip_addr_z.ip_addr_t) u8;

// the RAW protocol control block
pub const raw_pcb = struct {
    // Common members of all PCB types (IP_PCB)
    local_ip: ip_addr_z.ip_addr_t,
    remote_ip: ip_addr_z.ip_addr_t,
    so_options: u8,
    tos: u8,
    ttl: u8,

    next: ?*raw_pcb,

    protocol: u8,
    flags: u8,

    // receive callback function
    recv: ?raw_recv_fn,
    // user-supplied argument for the recv callback
    recv_arg: ?*anyopaque,
};

pub fn raw_flags(pcb: *raw_pcb) u8 {
    return pcb.flags;
}
pub fn raw_setflags(pcb: *raw_pcb, f: u8) void {
    pcb.flags = f;
}

pub fn raw_init() void {} // Compatibility define, no init needed.

// The list of RAW PCBs
var raw_pcbs: ?*raw_pcb = null;

fn raw_input_local_match(pcb: *raw_pcb, broadcast: u8) u8 {
    // Only need to check PCB if incoming IP version matches PCB IP version
    if (ip_addr_z.IP_ADDR_PCB_VERSION_MATCH_EXACT(pcb, ip_z.ip_current_dest_addr())) {
        // Special case: IPv4 broadcast: receive all broadcasts
        // Note: broadcast variable can only be 1 if it is an IPv4 broadcast
        if (broadcast != 0) {
            {
                if (ip_addr_z.ip_addr_isany(ip_addr_z.ip_2_ip4(&pcb.local_ip))) {
                    return 1;
                }
            }
        } else
        // Handle IPv4 and IPv6: catch all or exact match
        if (ip_addr_z.ip_addr_isany(&pcb.local_ip) or
            ip_addr_z.ip_addr_cmp(&pcb.local_ip, ip_z.ip_current_dest_addr()))
        {
            return 1;
        }
    }

    return 0;
}

// Determine if in incoming IP packet is covered by a RAW PCB
// and if so, pass it to a user-provided receive callback function.
//
// Given an incoming IP datagram (as a chain of pbufs) this function
// finds a corresponding RAW PCB and calls the corresponding receive
// callback function.
//
// @param p pbuf to be demultiplexed to a RAW PCB.
// @param inp network interface on which the datagram was received.
// @return - 1 if the packet has been eaten by a RAW PCB receive
//           callback function. The caller MAY NOT not reference the
//           packet any longer, and MAY NOT call pbuf_free().
// @return - 0 if packet is not eaten (pbuf is still referenced by the
//           caller).
pub fn raw_input(p: *pbuf_z.pbuf, inp: *netif_z.netif) u8 {
    var prev: ?*raw_pcb = undefined;
    var proto: i16 = undefined;
    var eaten: u8 = 0;
    const broadcast: u8 = @intFromBool(ip_addr_z.ip_addr_isbroadcast(ip_z.ip_current_dest_addr(), ip_z.ip_current_netif().?));

    _ = inp;

    {
        proto = ip4_p.IPH_PROTO(@ptrCast(p.payload));
    }

    prev = null;
    var pcb = raw_pcbs;
    // loop through all raw pcbs until the packet is eaten by one
    // this allows multiple pcbs to match against the packet by design
    while ((eaten == 0) and (pcb != null)) {
        if ((pcb.?.protocol == proto) and (raw_input_local_match(pcb.?, broadcast) != 0) and
            (((pcb.?.flags & RAW_FLAGS_CONNECTED) == 0) or
                ip_addr_z.ip_addr_cmp(&pcb.?.remote_ip, ip_z.ip_current_src_addr())))
        {
            // receive callback function available?
            if (pcb.?.recv != null) {
                const old_payload = p.payload;
                // the receive callback function did not eat the packet?
                eaten = pcb.?.recv.?(pcb.?.recv_arg, pcb.?, p, ip_z.ip_current_src_addr());
                if (eaten != 0) {
                    // receive function ate the packet
                    eaten = 1;
                    if (prev != null) {
                        // move the pcb to the front of raw_pcbs so that is
                        // found faster next time
                        prev.?.next = pcb.?.next;
                        pcb.?.next = raw_pcbs;
                        raw_pcbs = pcb;
                    }
                } else {
                    // sanity-check that the receive callback did not alter the pbuf
                    arch_z.LWIP_ASSERT("raw pcb recv callback altered pbuf payload pointer without eating packet", p.payload == old_payload, @src());
                }
            }
            // no receive callback function was set for this raw PCB
        }
        // drop the packet
        prev = pcb;
        pcb = pcb.?.next;
    }
    return eaten;
}

// Bind a RAW PCB.
//
// @param pcb RAW PCB to be bound with a local address ipaddr.
// @param ipaddr local IP address to bind with. Use IP4_ADDR_ANY to
// bind to all local interfaces.
//
// @return lwIP error code.
// - ERR_OK. Successful. No error occurred.
// - ERR_USE. The specified IP address is already bound to by
// another RAW PCB.
//
// @see raw_disconnect()
pub fn raw_bind(pcb: ?*raw_pcb, ipaddr: ?*const ip_addr_z.ip_addr_t) err_t {
    if ((pcb == null) or (ipaddr == null)) {
        return err_z.ERR_VAL;
    }
    ip_addr_z.ip_addr_set_ipaddr(&pcb.?.local_ip, ipaddr);
    return err_z.ERR_OK;
}

// Connect an RAW PCB. This function is required by upper layers
// of lwip. Using the raw api you could use raw_sendto() instead
//
// This will associate the RAW PCB with the remote address.
//
// @param pcb RAW PCB to be connected with remote address ipaddr and port.
// @param ipaddr remote IP address to connect with.
//
// @return lwIP error code
//
// @see raw_disconnect() and raw_sendto()
pub fn raw_connect(pcb: ?*raw_pcb, ipaddr: ?*const ip_addr_z.ip_addr_t) err_t {
    if ((pcb == null) or (ipaddr == null)) {
        return err_z.ERR_VAL;
    }
    ip_addr_z.ip_addr_set_ipaddr(&pcb.?.remote_ip, ipaddr);
    pcb.?.flags |= RAW_FLAGS_CONNECTED;
    return err_z.ERR_OK;
}

// Disconnect a RAW PCB.
//
// @param pcb the raw pcb to disconnect.
pub fn raw_disconnect(pcb: *raw_pcb) void {
    // reset remote address association
    ip_addr_z.ip_addr_set_any(ip_addr_z.IP_IS_V6_VAL(pcb.remote_ip), &pcb.remote_ip);
    // mark PCB as unconnected
    pcb.flags &= ~@as(u8, RAW_FLAGS_CONNECTED);
}

// Set the callback function for received packets that match the
// raw PCB's protocol and binding.
//
// The callback function MUST either
// - eat the packet by calling pbuf_free() and returning non-zero. The
//   packet will not be passed to other raw PCBs or other protocol layers.
// - not free the packet, and return zero. The packet will be matched
//   against further PCBs and/or forwarded to another protocol layers.
pub fn raw_recv(pcb: *raw_pcb, recv: ?raw_recv_fn, recv_arg: ?*anyopaque) void {
    // remember recv() callback and user data
    pcb.recv = recv;
    pcb.recv_arg = recv_arg;
}

// Send the raw IP packet to the given address. An IP header will be prepended
// to the packet, unless the RAW_FLAGS_HDRINCL flag is set on the PCB. In that
// case, the packet must include an IP header, which will then be sent as is.
//
// @param pcb the raw pcb which to send
// @param p the IP payload to send
// @param ipaddr the destination address of the IP packet
pub fn raw_sendto(pcb: ?*raw_pcb, p: *pbuf_z.pbuf, ipaddr: ?*const ip_addr_z.ip_addr_t) err_t {
    var netif: ?*netif_z.netif = undefined;
    var src_ip: ?*const ip_addr_z.ip_addr_t = undefined;

    if ((pcb == null) or (ipaddr == null) or !ip_addr_z.IP_ADDR_PCB_VERSION_MATCH(pcb, ipaddr)) {
        return err_z.ERR_VAL;
    }

    {
        if (ip_addr_z.IP_IS_ANY_TYPE_VAL(pcb.?.local_ip)) {
            // Don't call ip_route() with IP_ANY_TYPE
            netif = ip_z.ip_route(ip_addr_z.IP46_ADDR_ANY(ip_addr_z.IP_GET_TYPE(ipaddr)), ipaddr.?);
        } else {
            netif = ip_z.ip_route(&pcb.?.local_ip, ipaddr.?);
        }
    }

    if (netif == null) {
        return err_z.ERR_RTE;
    }

    if (ip_addr_z.ip_addr_isany(&pcb.?.local_ip) or ip_addr_z.ip_addr_ismulticast(&pcb.?.local_ip)) {
        // use outgoing network interface IP address as source address
        src_ip = ip_z.ip_netif_get_local_ip(netif, ipaddr.?);
    } else {
        // use RAW PCB local IP address as source address
        src_ip = &pcb.?.local_ip;
    }

    return raw_sendto_if_src(pcb, p, ipaddr, netif, src_ip);
}

// Send the raw IP packet to the given address, using a particular outgoing
// netif and source IP address. An IP header will be prepended to the packet,
// unless the RAW_FLAGS_HDRINCL flag is set on the PCB. In that case, the
// packet must include an IP header, which will then be sent as is.
//
// @param pcb RAW PCB used to send the data
// @param p chain of pbufs to be sent
// @param dst_ip destination IP address
// @param netif the netif used for sending
// @param src_ip source IP address
pub fn raw_sendto_if_src(pcb: ?*raw_pcb, p: *pbuf_z.pbuf, dst_ip: ?*const ip_addr_z.ip_addr_t, netif: ?*netif_z.netif, src_ip: ?*const ip_addr_z.ip_addr_t) err_t {
    var err: err_t = undefined;
    var q: *pbuf_z.pbuf = undefined; // q will be sent down the stack
    var header_size: i16 = undefined;
    var ttl: u8 = undefined;

    if ((pcb == null) or (dst_ip == null) or (netif == null) or (src_ip == null) or
        !ip_addr_z.IP_ADDR_PCB_VERSION_MATCH(pcb, src_ip) or !ip_addr_z.IP_ADDR_PCB_VERSION_MATCH(pcb, dst_ip))
    {
        return err_z.ERR_VAL;
    }

    header_size = ip4_p.IP_HLEN;

    // Handle the HDRINCL option as an exception: none of the code below applies
    // to this case, and sending the packet needs to be done differently too.
    if ((pcb.?.flags & RAW_FLAGS_HDRINCL) != 0) {
        // A full header *must* be present in the first pbuf of the chain, as the
        // output routines may access its fields directly.
        if (p.len < header_size) {
            return err_z.ERR_VAL;
        }
        // @todo multicast loop support, if at all desired for this scenario..
        err = ip_z.ip_output_if_hdrincl(p, src_ip, dst_ip, netif.?);
        return err;
    }

    // packet too large to add an IP header without causing an overflow?
    if ((p.tot_len +% @as(u16, @intCast(header_size))) < p.tot_len) {
        return err_z.ERR_MEM;
    }
    // not enough space to add an IP header to first pbuf in given p chain?
    if (pbuf_z.pbuf_header(p, header_size) != 0) {
        // allocate header in new pbuf
        // new header pbuf could not be allocated?
        q = pbuf_z.pbuf_alloc(pbuf_z.PBUF_IP, 0, pbuf_z.PBUF_RAM) orelse {
            return err_z.ERR_MEM;
        };
        if (p.tot_len != 0) {
            // chain header q in front of given pbuf p
            pbuf_z.pbuf_chain(q, p);
        }
        // { first pbuf q points to header pbuf }
    } else {
        // first pbuf q equals given pbuf
        q = p;
        if (pbuf_z.pbuf_header(q, -header_size) != 0) {
            arch_z.LWIP_ASSERT("Can't restore header we just removed!", false, @src());
            return err_z.ERR_MEM;
        }
    }

    // Multicast Loop?

    // Determine TTL to use
    ttl = pcb.?.ttl;

    err = ip_z.ip_output_if(q, src_ip, dst_ip, ttl, pcb.?.tos, pcb.?.protocol, netif.?);

    // did we chain a header earlier?
    if (q != p) {
        // free the header
        _ = pbuf_z.pbuf_free(q);
    }
    return err;
}

// Send the raw IP packet to the address given by raw_connect()
//
// @param pcb the raw pcb which to send
// @param p the IP payload to send
pub fn raw_send(pcb: *raw_pcb, p: *pbuf_z.pbuf) err_t {
    return raw_sendto(pcb, p, &pcb.remote_ip);
}

// Remove an RAW PCB.
//
// @param pcb RAW PCB to be removed. The PCB is removed from the list of
// RAW PCB's and the data structure is freed from memory.
//
// @see raw_new()
pub fn raw_remove(pcb: *raw_pcb) void {
    // pcb to be removed is first in list?
    if (raw_pcbs == pcb) {
        // make list start at 2nd pcb
        raw_pcbs = raw_pcbs.?.next;
        // pcb not 1st in list
    } else {
        var pcb2 = raw_pcbs;
        while (pcb2 != null) : (pcb2 = pcb2.?.next) {
            // find pcb in raw_pcbs list
            if (pcb2.?.next != null and pcb2.?.next == pcb) {
                // remove pcb from list
                pcb2.?.next = pcb.next;
                break;
            }
        }
    }
    memp_z.memp_free(memp_z.MEMP_RAW_PCB, pcb);
}

// Create a RAW PCB.
//
// @return The RAW PCB which was created. NULL if the PCB data structure
// could not be allocated.
//
// @param proto the protocol number of the IPs payload (e.g. IP_PROTO_ICMP)
//
// @see raw_remove()
pub fn raw_new(proto: u8) ?*raw_pcb {
    const pcb: ?*raw_pcb = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_RAW_PCB)));
    // could allocate RAW PCB?
    if (pcb != null) {
        // initialize PCB to all zeroes
        arch_z.memset(pcb.?, 0, @sizeOf(raw_pcb));
        pcb.?.protocol = proto;
        pcb.?.ttl = opt_z.RAW_TTL;
        pcb.?.next = raw_pcbs;
        raw_pcbs = pcb;
    }
    return pcb;
}

// Create a RAW PCB for specific IP type.
//
// @return The RAW PCB which was created. NULL if the PCB data structure
// could not be allocated.
//
// @param type IP address type, see @ref lwip_ip_addr_type definitions.
// If you want to listen to IPv4 and IPv6 (dual-stack) packets,
// supply @ref IPADDR_TYPE_ANY as argument and bind to @ref IP_ANY_TYPE.
// @param proto the protocol number (next header) of the IPv6 packet payload
//              (e.g. IP6_NEXTH_ICMP6)
//
// @see raw_remove()
pub fn raw_new_ip_type(type_: u8, proto: u8) ?*raw_pcb {
    const pcb = raw_new(proto);
    _ = type_;
    return pcb;
}

// This function is called from netif.c when address is changed
//
// @param old_addr IP address of the netif before change
// @param new_addr IP address of the netif after change
pub fn raw_netif_ip_addr_changed(old_addr: ?*const ip_addr_z.ip_addr_t, new_addr: ?*const ip_addr_z.ip_addr_t) void {
    if (!ip_addr_z.ip_addr_isany(old_addr) and !ip_addr_z.ip_addr_isany(new_addr)) {
        var rpcb = raw_pcbs;
        while (rpcb != null) : (rpcb = rpcb.?.next) {
            // PCB bound to current local interface address?
            if (ip_addr_z.ip_addr_cmp(&rpcb.?.local_ip, old_addr.?)) {
                // The PCB is bound to the old ipaddr and
                // is set to bound to the new one instead
                ip_addr_z.ip_addr_copy(&rpcb.?.local_ip, new_addr.?.*);
            }
        }
    }
}
