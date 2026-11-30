// Common IPv4 and IPv6 code
//
// IP API
const std = @import("std");
const netif_z = @import("netif.zig");
const ip_addr_z = @import("ip_addr.zig");
const ip4_z = @import("ipv4/ip4.zig");
const ip4_p = @import("../prot/ip4.zig");

// This is passed as the destination address to ip_output_if (not
// to ip_output), meaning that an IP header already is constructed
// in the pbuf. This is used when TCP retransmits.
pub const LWIP_IP_HDRINCL = null;

// The common part of all PCB types (IP_PCB) is repeated at the
// beginning of each PCB type definition (local_ip, remote_ip,
// so_options, tos, ttl): local_ip and remote_ip are ip addresses in
// network byte order, so_options are the socket options, tos the Type
// Of Service, ttl the Time To Live.

// Option flags per-socket. These are the same like SO_XXX in sockets.h
pub const SOF_REUSEADDR = 0x04; // allow local address reuse
pub const SOF_KEEPALIVE = 0x08; // keep connections alive
pub const SOF_BROADCAST = 0x20; // permit to send and to receive broadcast messages (see IP_SOF_BROADCAST option)

// These flags are inherited (e.g. from a listen-pcb to a connection-pcb):
pub const SOF_INHERITED = (SOF_REUSEADDR | SOF_KEEPALIVE);

// Global variables of this module, kept in a struct for efficient access using base+index.
pub const ip_globals = struct {
    // The interface that accepted the packet for the current callback invocation.
    current_netif: ?*netif_z.netif,
    // The interface that received the packet for the current callback invocation.
    current_input_netif: ?*netif_z.netif,
    // Header of the input packet currently being processed.
    current_ip4_header: ?*ip4_p.ip_hdr,
    // Total header length of current_ip4/6_header (i.e. after this, the UDP/TCP header starts)
    current_ip_header_tot_len: u16,
    // Source IP address of current_header
    current_iphdr_src: ip_addr_z.ip_addr_t,
    // Destination IP address of current_header
    current_iphdr_dest: ip_addr_z.ip_addr_t,
};

// Global data for both IPv4 and IPv6
pub var ip_data: ip_globals = std.mem.zeroes(ip_globals);

// Get the interface that accepted the current packet.
// This may or may not be the receiving netif, depending on your netif/network setup.
// This function must only be called from a receive callback (udp_recv,
// raw_recv, tcp_accept). It will return NULL otherwise.
pub fn ip_current_netif() ?*netif_z.netif {
    return ip_data.current_netif;
}
// Get the interface that received the current packet.
// This function must only be called from a receive callback (udp_recv,
// raw_recv, tcp_accept). It will return NULL otherwise.
pub fn ip_current_input_netif() ?*netif_z.netif {
    return ip_data.current_input_netif;
}
// Total header length of ip(6)_current_header() (i.e. after this, the UDP/TCP header starts)
pub fn ip_current_header_tot_len() u16 {
    return ip_data.current_ip_header_tot_len;
}
// Source IP address of current_header
pub fn ip_current_src_addr() *ip_addr_z.ip_addr_t {
    return &ip_data.current_iphdr_src;
}
// Destination IP address of current_header
pub fn ip_current_dest_addr() *ip_addr_z.ip_addr_t {
    return &ip_data.current_iphdr_dest;
}

// Get the IPv4 header of the current packet.
// This function must only be called from a receive callback (udp_recv,
// raw_recv, tcp_accept). It will return NULL otherwise.
pub fn ip4_current_header() ?*const ip4_p.ip_hdr {
    return ip_data.current_ip4_header;
}
// Always returns FALSE when only supporting IPv4 only
pub fn ip_current_is_v6() bool {
    return false;
}
// Get the transport layer protocol
pub fn ip_current_header_proto() u8 {
    return ip4_p.IPH_PROTO(ip4_current_header().?);
}
// Get the transport layer header
pub fn ip_next_header_ptr() *const anyopaque {
    return @as([*]const u8, @ptrCast(ip4_current_header().?)) + ip_current_header_tot_len();
}
// Source IP4 address of current_header
pub fn ip4_current_src_addr() *ip_addr_z.ip_addr_t {
    return &ip_data.current_iphdr_src;
}
// Destination IP4 address of current_header
pub fn ip4_current_dest_addr() *ip_addr_z.ip_addr_t {
    return &ip_data.current_iphdr_dest;
}

// Gets an IP pcb option (SOF_* flags)
pub fn ip_get_option(pcb: anytype, opt: u8) u8 {
    return pcb.so_options & opt;
}
// Sets an IP pcb option (SOF_* flags)
pub fn ip_set_option(pcb: anytype, opt: u8) void {
    pcb.so_options |= opt;
}
// Resets an IP pcb option (SOF_* flags)
pub fn ip_reset_option(pcb: anytype, opt: u8) void {
    pcb.so_options &= ~opt;
}

pub const ip_output = ip4_z.ip4_output;
pub const ip_output_if = ip4_z.ip4_output_if;
pub const ip_output_if_src = ip4_z.ip4_output_if_src;
pub fn ip_output_if_hdrincl(p: *@import("pbuf.zig").pbuf, src: ?*const ip_addr_z.ip_addr_t, dest: ?*const ip_addr_z.ip_addr_t, netif: *netif_z.netif) @import("../err.zig").err_t {
    _ = dest;
    return ip4_z.ip4_output_if(p, src, LWIP_IP_HDRINCL, 0, 0, 0, netif);
}
pub fn ip_route(src: ?*const ip_addr_z.ip_addr_t, dest: *const ip_addr_z.ip_addr_t) ?*netif_z.netif {
    return ip4_z.ip4_route_src(dest, src);
}
pub fn ip_netif_get_local_ip(netif: ?*netif_z.netif, dest: *const ip_addr_z.ip_addr_t) ?*const ip_addr_z.ip_addr_t {
    _ = dest;
    return ip4_z.ip4_netif_get_local_ip(netif);
}

pub const ip_input = ip4_z.ip4_input;
