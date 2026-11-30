// Ethernet common functions
// Ethernet input function - handles INCOMING ethernet level traffic
// To be used in most low-level netif implementations
const arch_z = @import("../arch.zig");
const err_z = @import("../err.zig");
const def_z = @import("../core/def.zig");
const pbuf_z = @import("../core/pbuf.zig");
const netif_z = @import("../core/netif.zig");
const ip4_z = @import("../core/ipv4/ip4.zig");
const etharp_z = @import("../core/ipv4/etharp.zig");
const ethernet_p = @import("../prot/ethernet.zig");

const err_t = err_z.err_t;

pub const ethbroadcast: ethernet_p.eth_addr = .{ .addr = .{ 0xff, 0xff, 0xff, 0xff, 0xff, 0xff } };
pub const ethzero: ethernet_p.eth_addr = .{ .addr = .{ 0, 0, 0, 0, 0, 0 } };

// Process received ethernet frames. Using this function instead of directly
// calling ip_input and passing ARP frames through etharp in ethernetif_input,
// the ARP cache is protected from concurrent access.
// Don't call directly, pass to netif_add() and call netif->input().
//
// @param p the received packet, p->payload pointing to the ethernet header
// @param netif the network interface on which the packet was received
//
// @see LWIP_HOOK_UNKNOWN_ETH_PROTOCOL
// @see ETHARP_SUPPORT_VLAN
// @see LWIP_HOOK_VLAN_CHECK
pub fn ethernet_input(p: *pbuf_z.pbuf, netif: *netif_z.netif) err_t {
    var ethhdr: *ethernet_p.eth_hdr = undefined;
    var type_: u16 = undefined;
    const ip_hdr_offset: i16 = ethernet_p.SIZEOF_ETH_HDR;

    free_and_return: {
        if (p.len <= ethernet_p.SIZEOF_ETH_HDR) {
            // a packet with only an ethernet header (or less) is not valid for us
            break :free_and_return;
        }

        if (p.if_idx == netif_z.NETIF_NO_INDEX) {
            p.if_idx = netif_z.netif_get_index(netif);
        }

        // points to packet payload, which starts with an Ethernet header
        ethhdr = @ptrCast(p.payload);

        type_ = ethhdr.type;

        if ((ethhdr.dest.addr[0] & 1) != 0) {
            // this might be a multicast or broadcast packet
            if (ethhdr.dest.addr[0] == ethernet_p.LL_IP4_MULTICAST_ADDR_0) {
                if ((ethhdr.dest.addr[1] == ethernet_p.LL_IP4_MULTICAST_ADDR_1) and
                    (ethhdr.dest.addr[2] == ethernet_p.LL_IP4_MULTICAST_ADDR_2))
                {
                    // mark the pbuf as link-layer multicast
                    p.flags |= pbuf_z.PBUF_FLAG_LLMCAST;
                }
            } else if (ethernet_p.eth_addr_cmp(&ethhdr.dest, &ethbroadcast)) {
                // mark the pbuf as link-layer broadcast
                p.flags |= pbuf_z.PBUF_FLAG_LLBCAST;
            }
        }

        switch (type_) {
            // IP packet?
            def_z.PP_HTONS(ethernet_p.ETHTYPE_IP) => {
                if ((netif.flags & netif_z.NETIF_FLAG_ETHARP) == 0) {
                    break :free_and_return;
                }
                // skip Ethernet header
                if ((@as(i32, p.len) < ip_hdr_offset) or (pbuf_z.pbuf_header(p, -ip_hdr_offset) != 0)) {
                    break :free_and_return;
                } else {
                    // pass to IP layer
                    _ = ip4_z.ip4_input(p, netif);
                }
            },

            def_z.PP_HTONS(ethernet_p.ETHTYPE_ARP) => {
                if ((netif.flags & netif_z.NETIF_FLAG_ETHARP) == 0) {
                    break :free_and_return;
                }
                // skip Ethernet header
                if ((@as(i32, p.len) < ip_hdr_offset) or (pbuf_z.pbuf_header(p, -ip_hdr_offset) != 0)) {
                    break :free_and_return;
                } else {
                    // pass p to ARP module
                    etharp_z.etharp_input(p, netif);
                }
            },

            else => {
                break :free_and_return;
            },
        }

        // This means the pbuf is freed or consumed,
        // so the caller doesn't have to free it again
        return err_z.ERR_OK;
    }

    _ = pbuf_z.pbuf_free(p);
    return err_z.ERR_OK;
}

// Send an ethernet packet on the network using netif->linkoutput().
// The ethernet header is filled in before sending.
//
// @see LWIP_HOOK_VLAN_SET
//
// @param netif the lwIP network interface on which to send the packet
// @param p the packet to send. pbuf layer must be @ref PBUF_LINK.
// @param src the source MAC address to be copied into the ethernet header
// @param dst the destination MAC address to be copied into the ethernet header
// @param eth_type ethernet type (@ref eth_type)
// @return ERR_OK if the packet was sent, any other err_t on failure
pub fn ethernet_output(netif: *netif_z.netif, p: *pbuf_z.pbuf, src: *const ethernet_p.eth_addr, dst: *const ethernet_p.eth_addr, eth_type: u16) err_t {
    const eth_type_be: u16 = def_z.lwip_htons(eth_type);

    if (pbuf_z.pbuf_header(p, ethernet_p.SIZEOF_ETH_HDR) != 0) {
        // pbuf_header_failed:
        return err_z.ERR_BUF;
    }

    const ethhdr: *ethernet_p.eth_hdr = @ptrCast(p.payload);
    ethhdr.type = eth_type_be;
    arch_z.SMEMCPY(&ethhdr.dest, dst, @sizeOf(ethernet_p.eth_addr));
    arch_z.SMEMCPY(&ethhdr.src, src, @sizeOf(ethernet_p.eth_addr));

    arch_z.LWIP_ASSERT("netif->hwaddr_len must be 6 for ethernet_output!", (netif.hwaddr_len == ethernet_p.ETH_HWADDR_LEN), @src());

    // send the packet
    return netif.linkoutput.?(netif, p);
}
