// Ethernet output function - handles OUTGOING ethernet level traffic, implements
// ARP resolving.
// To be used in most low-level netif implementations
//
// Address Resolution Protocol module for IP over Ethernet
//
// Functionally, ARP is divided into two parts. The first maps an IP address
// to a physical address when sending a packet, and the second part answers
// requests from other machines for our physical address.
//
// This implementation complies with RFC 826 (Ethernet ARP). It supports
// Gratuitious ARP from RFC3220 (IP Mobility Support for IPv4) section 4.6
// if an interface calls etharp_gratuitous(our_netif) upon address change.
const std = @import("std");
const opt_z = @import("../../opt.zig");
const arch_z = @import("../../arch.zig");
const err_z = @import("../../err.zig");
const def_z = @import("../def.zig");
const pbuf_z = @import("../pbuf.zig");
const memp_z = @import("../memp.zig");
const netif_z = @import("../netif.zig");
const ip4_addr_z = @import("ip4_addr.zig");
const ip4_z = @import("ip4.zig");
const ethernet_z = @import("../../netif/ethernet.zig");
const stack_z = @import("../../../stack.zig");
const ethernet_p = @import("../../prot/ethernet.zig");
const etharp_p = @import("../../prot/etharp.zig");

const err_t = err_z.err_t;

// 1 seconds period
pub const ARP_TMR_INTERVAL = 1000;

// struct for queueing outgoing packets for unknown address
// defined here to be accessed by memp.h
pub const etharp_q_entry = struct {
    next: ?*etharp_q_entry,
    p: *pbuf_z.pbuf,
};

pub fn etharp_init() void {} // Compatibility define, no init needed.

// For Ethernet network interfaces, we might want to send "gratuitous ARP";
// this is an ARP packet sent by a node in order to spontaneously cause other
// nodes to update an entry in their ARP cache.
// From RFC 3220 "IP Mobility Support for IPv4" section 4.6.
pub fn etharp_gratuitous(netif: *netif_z.netif) void {
    _ = etharp_request(netif, netif_z.netif_ip4_addr(netif));
}

// Re-request a used ARP entry 1 minute before it would expire to prevent
// breaking a steadily used connection because the ARP entry timed out.
const ARP_AGE_REREQUEST_USED_UNICAST = (opt_z.ARP_MAXAGE - 30);
const ARP_AGE_REREQUEST_USED_BROADCAST = (opt_z.ARP_MAXAGE - 15);

// the time an ARP entry stays pending after first request,
// for ARP_TMR_INTERVAL = 1000, this is
// 10 seconds.
//
// @internal Keep this number at least 2, otherwise it might
// run out instantly if the timeout occurs directly after a request.
const ARP_MAXPENDING = 5;

// ARP states
const ETHARP_STATE_EMPTY = 0;
const ETHARP_STATE_PENDING = 1;
const ETHARP_STATE_STABLE = 2;
const ETHARP_STATE_STABLE_REREQUESTING_1 = 3;
const ETHARP_STATE_STABLE_REREQUESTING_2 = 4;
const ETHARP_STATE_STATIC = 5;

const etharp_entry = struct {
    // Pointer to queue of pending outgoing packets on this ARP entry.
    q: ?*etharp_q_entry,
    ipaddr: ip4_addr_z.ip4_addr_t,
    netif: ?*netif_z.netif,
    ethaddr: ethernet_p.eth_addr,
    ctime: u16,
    state: u8,
};

var arp_table: [opt_z.ARP_TABLE_SIZE]etharp_entry = std.mem.zeroes([opt_z.ARP_TABLE_SIZE]etharp_entry);

var etharp_cached_entry: u8 = 0;

// Try hard to create a new entry - we want the IP address to appear in
// the cache (even if this means removing an active entry or so).
const ETHARP_FLAG_TRY_HARD = 1;
const ETHARP_FLAG_FIND_ONLY = 2;
const ETHARP_FLAG_STATIC_ENTRY = 4;

fn ETHARP_SET_HINT(netif: *netif_z.netif, hint: u8) void {
    _ = netif;
    etharp_cached_entry = hint;
}

// Free a complete queue of etharp entries
//
// @param q a qeueue of etharp_q_entry's to free
fn free_etharp_q(q_: ?*etharp_q_entry) void {
    var q = q_;
    arch_z.LWIP_ASSERT("q != NULL", q != null, @src());
    arch_z.LWIP_ASSERT("q->p != NULL", true, @src());
    while (q != null) {
        const r = q.?;
        q = q.?.next;
        _ = pbuf_z.pbuf_free(r.p);
        memp_z.memp_free(memp_z.MEMP_ARP_QUEUE, r);
    }
}

// Clean up ARP table entries
fn etharp_free_entry(i: usize) void {
    // remove from SNMP ARP index tree
    // and empty packet queue
    if (arp_table[i].q != null) {
        // remove all queued packets
        free_etharp_q(arp_table[i].q);
        arp_table[i].q = null;
    }
    // recycle entry for re-use
    arp_table[i].state = ETHARP_STATE_EMPTY;
}

// Clears expired entries in the ARP table.
//
// This function should be called every ARP_TMR_INTERVAL milliseconds (1 second),
// in order to expire entries in the ARP table.
pub fn etharp_tmr() void {
    // remove expired entries from the ARP table
    var i: u8 = 0;
    while (i < opt_z.ARP_TABLE_SIZE) : (i += 1) {
        const state: u8 = arp_table[i].state;
        if (state != ETHARP_STATE_EMPTY and
            (state != ETHARP_STATE_STATIC))
        {
            arp_table[i].ctime +%= 1;
            if ((arp_table[i].ctime >= opt_z.ARP_MAXAGE) or
                ((arp_table[i].state == ETHARP_STATE_PENDING) and
                    (arp_table[i].ctime >= ARP_MAXPENDING)))
            {
                // pending or stable entry has become old!
                // clean up entries that have just been expired
                etharp_free_entry(i);
            } else if (arp_table[i].state == ETHARP_STATE_STABLE_REREQUESTING_1) {
                // Don't send more than one request every 2 seconds.
                arp_table[i].state = ETHARP_STATE_STABLE_REREQUESTING_2;
            } else if (arp_table[i].state == ETHARP_STATE_STABLE_REREQUESTING_2) {
                // Reset state to stable, so that the next transmitted packet will
                // re-send an ARP request.
                arp_table[i].state = ETHARP_STATE_STABLE;
            } else if (arp_table[i].state == ETHARP_STATE_PENDING) {
                // still pending, resend an ARP query
                _ = etharp_request(arp_table[i].netif.?, &arp_table[i].ipaddr);
            }
        }
    }
}

// Search the ARP table for a matching or new entry.
//
// If an IP address is given, return a pending or stable ARP entry that matches
// the address. If no match is found, create a new entry with this address set,
// but in state ETHARP_EMPTY. The caller must check and possibly change the
// state of the returned entry.
//
// If ipaddr is NULL, return a initialized new entry in state ETHARP_EMPTY.
//
// In all cases, attempt to create new entries from an empty entry. If no
// empty entries are available and ETHARP_FLAG_TRY_HARD flag is set, recycle
// old entries. Heuristic choose the least important entry for recycling.
//
// @param ipaddr IP address to find in ARP cache, or to add if not found.
// @param flags See @ref etharp_state
// @param netif netif related to this address (used for NETIF_HWADDRHINT)
//
// @return The ARP entry index that matched or is created, ERR_MEM if no
// entry is found or could be recycled.
fn etharp_find_entry(ipaddr: ?*const ip4_addr_z.ip4_addr_t, flags: u8, netif: ?*netif_z.netif) i8 {
    var old_pending: i8 = opt_z.ARP_TABLE_SIZE;
    var old_stable: i8 = opt_z.ARP_TABLE_SIZE;
    var empty: i8 = opt_z.ARP_TABLE_SIZE;
    var i: u8 = 0;
    // oldest entry with packets on queue
    var old_queue: i8 = opt_z.ARP_TABLE_SIZE;
    // its age
    var age_queue: u16 = 0;
    var age_pending: u16 = 0;
    var age_stable: u16 = 0;

    // a) do a search through the cache, remember candidates
    // b) select candidate entry
    // c) create new entry

    // a) in a single search sweep, do all of this
    // 1) remember the first empty entry (if any)
    // 2) remember the oldest stable entry (if any)
    // 3) remember the oldest pending entry without queued packets (if any)
    // 4) remember the oldest pending entry with queued packets (if any)
    // 5) search for a matching IP entry, either pending or stable
    //    until 5 matches, or all entries are searched for.

    i = 0;
    while (i < opt_z.ARP_TABLE_SIZE) : (i += 1) {
        const state: u8 = arp_table[i].state;
        // no empty entry found yet and now we do find one?
        if ((empty == opt_z.ARP_TABLE_SIZE) and (state == ETHARP_STATE_EMPTY)) {
            // remember first empty entry
            empty = @intCast(i);
        } else if (state != ETHARP_STATE_EMPTY) {
            arch_z.LWIP_ASSERT("state == ETHARP_STATE_PENDING || state >= ETHARP_STATE_STABLE", state == ETHARP_STATE_PENDING or state >= ETHARP_STATE_STABLE, @src());
            // if given, does IP address match IP address in ARP entry?
            if (ipaddr != null and ip4_addr_z.ip4_addr_cmp(ipaddr.?, &arp_table[i].ipaddr) and
                ((netif == null) or (netif == arp_table[i].netif)))
            {
                // found exact IP address match, simply bail out
                return @intCast(i);
            }
            // pending entry?
            if (state == ETHARP_STATE_PENDING) {
                // pending with queued packets?
                if (arp_table[i].q != null) {
                    if (arp_table[i].ctime >= age_queue) {
                        old_queue = @intCast(i);
                        age_queue = arp_table[i].ctime;
                    }
                } else
                // pending without queued packets?
                {
                    if (arp_table[i].ctime >= age_pending) {
                        old_pending = @intCast(i);
                        age_pending = arp_table[i].ctime;
                    }
                }
                // stable entry?
            } else if (state >= ETHARP_STATE_STABLE) {
                // don't record old_stable for static entries since they never expire
                if (state < ETHARP_STATE_STATIC) {
                    // remember entry with oldest stable entry in oldest, its age in maxtime
                    if (arp_table[i].ctime >= age_stable) {
                        old_stable = @intCast(i);
                        age_stable = arp_table[i].ctime;
                    }
                }
            }
        }
    }
    // { we have no match } => try to create a new entry

    // don't create new entry, only search?
    if (((flags & ETHARP_FLAG_FIND_ONLY) != 0) or
        // or no empty entry found and not allowed to recycle?
        ((empty == opt_z.ARP_TABLE_SIZE) and ((flags & ETHARP_FLAG_TRY_HARD) == 0)))
    {
        return err_z.ERR_MEM;
    }

    // b) choose the least destructive entry to recycle:
    // 1) empty entry
    // 2) oldest stable entry
    // 3) oldest pending entry without queued packets
    // 4) oldest pending entry with queued packets
    //
    // { ETHARP_FLAG_TRY_HARD is set at this point }

    // 1) empty entry available?
    if (empty < opt_z.ARP_TABLE_SIZE) {
        i = @intCast(empty);
    } else {
        // 2) found recyclable stable entry?
        if (old_stable < opt_z.ARP_TABLE_SIZE) {
            // recycle oldest stable
            i = @intCast(old_stable);
            // no queued packets should exist on stable entries
            arch_z.LWIP_ASSERT("arp_table[i].q == NULL", arp_table[i].q == null, @src());
            // 3) found recyclable pending entry without queued packets?
        } else if (old_pending < opt_z.ARP_TABLE_SIZE) {
            // recycle oldest pending
            i = @intCast(old_pending);
            // 4) found recyclable pending entry with queued packets?
        } else if (old_queue < opt_z.ARP_TABLE_SIZE) {
            // recycle oldest pending (queued packets are free in etharp_free_entry)
            i = @intCast(old_queue);
            // no empty or recyclable entries found
        } else {
            return err_z.ERR_MEM;
        }

        // { empty or recyclable entry found }
        arch_z.LWIP_ASSERT("i < ARP_TABLE_SIZE", i < opt_z.ARP_TABLE_SIZE, @src());
        etharp_free_entry(i);
    }

    arch_z.LWIP_ASSERT("i < ARP_TABLE_SIZE", i < opt_z.ARP_TABLE_SIZE, @src());
    arch_z.LWIP_ASSERT("arp_table[i].state == ETHARP_STATE_EMPTY", arp_table[i].state == ETHARP_STATE_EMPTY, @src());

    // IP address given?
    if (ipaddr != null) {
        // set IP address
        ip4_addr_z.ip4_addr_copy(&arp_table[i].ipaddr, ipaddr.?.*);
    }
    arp_table[i].ctime = 0;
    arp_table[i].netif = netif;
    return @intCast(i);
}

// Update (or insert) a IP/MAC address pair in the ARP cache.
//
// If a pending entry is resolved, any queued packets will be sent
// at this point.
//
// @param netif netif related to this entry (used for NETIF_ADDRHINT)
// @param ipaddr IP address of the inserted ARP entry.
// @param ethaddr Ethernet address of the inserted ARP entry.
// @param flags See @ref etharp_state
//
// @return
// - ERR_OK Successfully updated ARP cache.
// - ERR_MEM If we could not add a new ARP entry when ETHARP_FLAG_TRY_HARD was set.
// - ERR_ARG Non-unicast address given, those will not appear in ARP cache.
//
// @see pbuf_free()
fn etharp_update_arp_entry(netif: *netif_z.netif, ipaddr: *const ip4_addr_z.ip4_addr_t, ethaddr: *const ethernet_p.eth_addr, flags: u8) err_t {
    var i: i8 = undefined;
    arch_z.LWIP_ASSERT("netif->hwaddr_len == ETH_HWADDR_LEN", netif.hwaddr_len == ethernet_p.ETH_HWADDR_LEN, @src());
    // non-unicast address?
    if (ip4_addr_z.ip4_addr_isany(ipaddr) or
        ip4_addr_z.ip4_addr_isbroadcast(ipaddr, netif) or
        ip4_addr_z.ip4_addr_ismulticast(ipaddr))
    {
        return err_z.ERR_ARG;
    }
    // find or create ARP entry
    i = etharp_find_entry(ipaddr, flags, netif);
    // bail out if no entry could be found
    if (i < 0) {
        return i;
    }
    const idx: usize = @intCast(i);

    if ((flags & ETHARP_FLAG_STATIC_ENTRY) != 0) {
        // record static type
        arp_table[idx].state = ETHARP_STATE_STATIC;
    } else if (arp_table[idx].state == ETHARP_STATE_STATIC) {
        // found entry is a static type, don't overwrite it
        return err_z.ERR_VAL;
    } else {
        // mark it stable
        arp_table[idx].state = ETHARP_STATE_STABLE;
    }

    // record network interface
    arp_table[idx].netif = netif;
    // insert in SNMP ARP index tree

    // update address
    arch_z.SMEMCPY(&arp_table[idx].ethaddr, ethaddr, @sizeOf(ethernet_p.eth_addr));
    // reset time stamp
    arp_table[idx].ctime = 0;
    // this is where we will send out queued packets!
    while (arp_table[idx].q != null) {
        // remember remainder of queue
        const q = arp_table[idx].q.?;
        // pop first item off the queue
        arp_table[idx].q = q.next;
        // get the packet pointer
        const p = q.p;
        // now queue entry can be freed
        memp_z.memp_free(memp_z.MEMP_ARP_QUEUE, q);
        // send the queued IP packet
        _ = ethernet_z.ethernet_output(netif, p, @ptrCast(&netif.hwaddr), ethaddr, ethernet_p.ETHTYPE_IP);
        // free the queued IP packet
        _ = pbuf_z.pbuf_free(p);
    }
    return err_z.ERR_OK;
}

// Add a new static entry to the ARP table. If an entry exists for the
// specified IP address, this entry is overwritten.
// If packets are queued for the specified IP address, they are sent out.
//
// @param ipaddr IP address for the new static entry
// @param ethaddr ethernet address for the new static entry
// @return See return values of etharp_add_static_entry
pub fn etharp_add_static_entry(ipaddr: *const ip4_addr_z.ip4_addr_t, ethaddr: *const ethernet_p.eth_addr) err_t {
    const netif = ip4_z.ip4_route(ipaddr) orelse {
        return err_z.ERR_RTE;
    };

    return etharp_update_arp_entry(netif, ipaddr, ethaddr, ETHARP_FLAG_TRY_HARD | ETHARP_FLAG_STATIC_ENTRY);
}

// Remove a static entry from the ARP table previously added with a call to
// etharp_add_static_entry.
//
// @param ipaddr IP address of the static entry to remove
// @return ERR_OK: entry removed
//         ERR_MEM: entry wasn't found
//         ERR_ARG: entry wasn't a static entry but a dynamic one
pub fn etharp_remove_static_entry(ipaddr: *const ip4_addr_z.ip4_addr_t) err_t {
    var i: i8 = undefined;

    // find or create ARP entry
    i = etharp_find_entry(ipaddr, ETHARP_FLAG_FIND_ONLY, null);
    // bail out if no entry could be found
    if (i < 0) {
        return i;
    }

    if (arp_table[@intCast(i)].state != ETHARP_STATE_STATIC) {
        // entry wasn't a static entry, cannot remove it
        return err_z.ERR_ARG;
    }
    // entry found, free it
    etharp_free_entry(@intCast(i));
    return err_z.ERR_OK;
}

// Remove all ARP table entries of the specified netif.
//
// @param netif points to a network interface
pub fn etharp_cleanup_netif(netif: *netif_z.netif) void {
    var i: u8 = 0;
    while (i < opt_z.ARP_TABLE_SIZE) : (i += 1) {
        const state: u8 = arp_table[i].state;
        if ((state != ETHARP_STATE_EMPTY) and (arp_table[i].netif == netif)) {
            etharp_free_entry(i);
        }
    }
}

// Finds (stable) ethernet/IP address pair from ARP table
// using interface and IP address index.
// @note the addresses in the ARP table are in network order!
//
// @param netif points to interface index
// @param ipaddr points to the (network order) IP address index
// @param eth_ret points to return pointer
// @param ip_ret points to return pointer
// @return table index if found, -1 otherwise
pub fn etharp_find_addr(netif: ?*netif_z.netif, ipaddr: *const ip4_addr_z.ip4_addr_t, eth_ret: *?*ethernet_p.eth_addr, ip_ret: *?*const ip4_addr_z.ip4_addr_t) i8 {
    var i: i8 = undefined;

    i = etharp_find_entry(ipaddr, ETHARP_FLAG_FIND_ONLY, netif);
    if ((i >= 0) and (arp_table[@intCast(i)].state >= ETHARP_STATE_STABLE)) {
        eth_ret.* = &arp_table[@intCast(i)].ethaddr;
        ip_ret.* = &arp_table[@intCast(i)].ipaddr;
        return i;
    }
    return -1;
}

// Possibility to iterate over stable ARP table entries
//
// @param i entry number, 0 to ARP_TABLE_SIZE
// @param ipaddr return value: IP address
// @param netif return value: points to interface
// @param eth_ret return value: ETH address
// @return 1 on valid index, 0 otherwise
pub fn etharp_get_entry(i: u8, ipaddr: *?*ip4_addr_z.ip4_addr_t, netif: *?*netif_z.netif, eth_ret: *?*ethernet_p.eth_addr) u8 {
    if ((i < opt_z.ARP_TABLE_SIZE) and (arp_table[i].state >= ETHARP_STATE_STABLE)) {
        ipaddr.* = &arp_table[i].ipaddr;
        netif.* = arp_table[i].netif;
        eth_ret.* = &arp_table[i].ethaddr;
        return 1;
    } else {
        return 0;
    }
}

// Responds to ARP requests to us. Upon ARP replies to us, add entry to cache
// send out queued IP packets. Updates cache with snooped address pairs.
//
// Should be called for incoming ARP packets. The pbuf in the argument
// is freed by this function.
//
// @param p The ARP packet that arrived on netif. Is freed by this function.
// @param netif The lwIP network interface on which the ARP packet pbuf arrived.
//
// @see pbuf_free()
pub fn etharp_input(p: *pbuf_z.pbuf, netif: *netif_z.netif) void {
    var hdr: *etharp_p.etharp_hdr = undefined;
    // these are aligned properly, whereas the ARP header fields might not be
    var sipaddr: ip4_addr_z.ip4_addr_t = undefined;
    var dipaddr: ip4_addr_z.ip4_addr_t = undefined;
    var for_us: u8 = undefined;

    hdr = @ptrCast(p.payload);

    // RFC 826 "Packet Reception":
    if ((hdr.hwtype != def_z.PP_HTONS(etharp_p.HWTYPE_ETHERNET)) or
        (hdr.hwlen != ethernet_p.ETH_HWADDR_LEN) or
        (hdr.protolen != @sizeOf(ip4_addr_z.ip4_addr_t)) or
        (hdr.proto != def_z.PP_HTONS(ethernet_p.ETHTYPE_IP)))
    {
        _ = pbuf_z.pbuf_free(p);
        return;
    }

    // Copy struct ip4_addr_wordaligned to aligned ip4_addr, to support compilers without
    // structure packing (not using structure copy which breaks strict-aliasing rules).
    etharp_p.IPADDR_WORDALIGNED_COPY_TO_IP4_ADDR_T(&sipaddr, &hdr.sipaddr);
    etharp_p.IPADDR_WORDALIGNED_COPY_TO_IP4_ADDR_T(&dipaddr, &hdr.dipaddr);

    // this interface is not configured?
    if (ip4_addr_z.ip4_addr_isany_val(netif_z.netif_ip4_addr(netif).*)) {
        for_us = 0;
    } else {
        // ARP packet directed to us?
        for_us = @intFromBool(ip4_addr_z.ip4_addr_cmp(&dipaddr, netif_z.netif_ip4_addr(netif)));
    }

    // ARP message directed to us?
    //    -> add IP address in ARP cache; assume requester wants to talk to us,
    //       can result in directly sending the queued packets for this host.
    // ARP message not directed to us?
    //    ->  update the source IP address in the cache, if present
    _ = etharp_update_arp_entry(netif, &sipaddr, &hdr.shwaddr, if (for_us != 0) ETHARP_FLAG_TRY_HARD else ETHARP_FLAG_FIND_ONLY);

    // now act on the message itself
    switch (hdr.opcode) {
        // ARP request?
        def_z.PP_HTONS(etharp_p.ARP_REQUEST) => {
            // ARP request. If it asked for our address, we send out a
            // reply. In any case, we time-stamp any existing ARP entry,
            // and possibly send out an IP packet that was queued on it.

            // ARP request for our address?
            if (for_us != 0) {
                // send ARP response
                _ = etharp_raw(netif, @ptrCast(&netif.hwaddr), &hdr.shwaddr, @ptrCast(&netif.hwaddr), netif_z.netif_ip4_addr(netif), &hdr.shwaddr, &sipaddr, etharp_p.ARP_REPLY);
                // we are not configured?
            } else if (ip4_addr_z.ip4_addr_isany_val(netif_z.netif_ip4_addr(netif).*)) {
                // { for_us == 0 and netif->ip_addr.addr == 0 }
                // request was not directed to us
            } else {
                // { for_us == 0 and netif->ip_addr.addr != 0 }
            }
        },
        def_z.PP_HTONS(etharp_p.ARP_REPLY) => {
            // ARP reply. We already updated the ARP cache earlier.
        },
        else => {},
    }
    // free ARP packet
    _ = pbuf_z.pbuf_free(p);
}

// Just a small helper function that sends a pbuf to an ethernet address
// in the arp_table specified by the index 'arp_idx'.
fn etharp_output_to_arp_index(netif: *netif_z.netif, q: *pbuf_z.pbuf, arp_idx: u8) err_t {
    arch_z.LWIP_ASSERT("arp_table[arp_idx].state >= ETHARP_STATE_STABLE", arp_table[arp_idx].state >= ETHARP_STATE_STABLE, @src());
    // if arp table entry is about to expire: re-request it,
    // but only if its state is ETHARP_STATE_STABLE to prevent flooding the
    // network with ARP requests if this address is used frequently.
    if (arp_table[arp_idx].state == ETHARP_STATE_STABLE) {
        if (arp_table[arp_idx].ctime >= ARP_AGE_REREQUEST_USED_BROADCAST) {
            // issue a standard request using broadcast
            if (etharp_request(netif, &arp_table[arp_idx].ipaddr) == err_z.ERR_OK) {
                arp_table[arp_idx].state = ETHARP_STATE_STABLE_REREQUESTING_1;
            }
        } else if (arp_table[arp_idx].ctime >= ARP_AGE_REREQUEST_USED_UNICAST) {
            // issue a unicast request (for 15 seconds) to prevent unnecessary broadcast
            if (etharp_request_dst(netif, &arp_table[arp_idx].ipaddr, &arp_table[arp_idx].ethaddr) == err_z.ERR_OK) {
                arp_table[arp_idx].state = ETHARP_STATE_STABLE_REREQUESTING_1;
            }
        }
    }

    return ethernet_z.ethernet_output(netif, q, @ptrCast(&netif.hwaddr), &arp_table[arp_idx].ethaddr, ethernet_p.ETHTYPE_IP);
}

// Resolve and fill-in Ethernet address header for outgoing IP packet.
//
// For IP multicast and broadcast, corresponding Ethernet addresses
// are selected and the packet is transmitted on the link.
//
// For unicast addresses, the packet is submitted to etharp_query(). In
// case the IP address is outside the local network, the IP address of
// the gateway is used.
//
// @param netif The lwIP network interface which the IP packet will be sent on.
// @param q The pbuf(s) containing the IP packet to be sent.
// @param ipaddr The IP address of the packet destination.
//
// @return
// - ERR_RTE No route to destination (no gateway to external networks),
// or the return type of either etharp_query() or ethernet_output().
pub fn etharp_output(netif: *netif_z.netif, q: *pbuf_z.pbuf, ipaddr: *const ip4_addr_z.ip4_addr_t) err_t {
    var dest: *const ethernet_p.eth_addr = undefined;
    var mcastaddr: ethernet_p.eth_addr = undefined;
    var dst_addr: *const ip4_addr_z.ip4_addr_t = ipaddr;

    // Determine on destination hardware address. Broadcasts and multicasts
    // are special, other IP addresses are looked up in the ARP table.

    // broadcast destination IP address?
    if (ip4_addr_z.ip4_addr_isbroadcast(ipaddr, netif)) {
        // broadcast on Ethernet also
        dest = &ethernet_z.ethbroadcast;
        // multicast destination IP address?
    } else if (ip4_addr_z.ip4_addr_ismulticast(ipaddr)) {
        // Hash IP multicast address to MAC address.
        mcastaddr.addr[0] = ethernet_p.LL_IP4_MULTICAST_ADDR_0;
        mcastaddr.addr[1] = ethernet_p.LL_IP4_MULTICAST_ADDR_1;
        mcastaddr.addr[2] = ethernet_p.LL_IP4_MULTICAST_ADDR_2;
        mcastaddr.addr[3] = ip4_addr_z.ip4_addr2(ipaddr) & 0x7f;
        mcastaddr.addr[4] = ip4_addr_z.ip4_addr3(ipaddr);
        mcastaddr.addr[5] = ip4_addr_z.ip4_addr4(ipaddr);
        // destination Ethernet address is multicast
        dest = &mcastaddr;
        // unicast destination IP address?
    } else {
        var i: u8 = undefined;
        // outside local network? if so, this can neither be a global broadcast nor
        // a subnet broadcast.
        if (!ip4_addr_z.ip4_addr_netcmp(ipaddr, netif_z.netif_ip4_addr(netif), netif_z.netif_ip4_netmask(netif)) and
            !ip4_addr_z.ip4_addr_islinklocal(ipaddr))
        {
            // For advanced routing, a single default gateway might not be enough, so get
            // the IP address of the gateway to handle the current destination address.
            if (stack_z.gatewayHook(netif, ipaddr)) |gw| {
                dst_addr = gw;
            } else {
                // interface has default gateway?
                if (!ip4_addr_z.ip4_addr_isany_val(netif_z.netif_ip4_gw(netif).*)) {
                    // send to hardware address of default gateway IP address
                    dst_addr = netif_z.netif_ip4_gw(netif);
                    // no default gateway available
                } else {
                    // no route to destination error (default gateway missing)
                    return err_z.ERR_RTE;
                }
            }
        }
        if ((arp_table[etharp_cached_entry].state >= ETHARP_STATE_STABLE) and
            (arp_table[etharp_cached_entry].netif == netif) and
            (ip4_addr_z.ip4_addr_cmp(dst_addr, &arp_table[etharp_cached_entry].ipaddr)))
        {
            // the per-pcb-cached entry is stable and the right one!
            return etharp_output_to_arp_index(netif, q, etharp_cached_entry);
        }

        // find stable entry: do this here since this is a critical path for
        // throughput and etharp_find_entry() is kind of slow
        i = 0;
        while (i < opt_z.ARP_TABLE_SIZE) : (i += 1) {
            if ((arp_table[i].state >= ETHARP_STATE_STABLE) and
                (arp_table[i].netif == netif) and
                (ip4_addr_z.ip4_addr_cmp(dst_addr, &arp_table[i].ipaddr)))
            {
                // found an existing, stable entry
                ETHARP_SET_HINT(netif, i);
                return etharp_output_to_arp_index(netif, q, i);
            }
        }
        // no stable entry found, use the (slower) query function:
        // queue on destination Ethernet address belonging to ipaddr
        return etharp_query(netif, dst_addr, q);
    }

    // continuation for multicast/broadcast destinations
    // obtain source Ethernet address of the given interface
    // send packet directly on the link
    return ethernet_z.ethernet_output(netif, q, @ptrCast(&netif.hwaddr), dest, ethernet_p.ETHTYPE_IP);
}

// Send an ARP request for the given IP address and/or queue a packet.
//
// If the IP address was not yet in the cache, a pending ARP cache entry
// is added and an ARP request is sent for the given address. The packet
// is queued on this entry.
//
// If the IP address was already pending in the cache, a new ARP request
// is sent for the given address. The packet is queued on this entry.
//
// If the IP address was already stable in the cache, and a packet is
// given, it is directly sent and no ARP request is sent out.
//
// If the IP address was already stable in the cache, and no packet is
// given, an ARP request is sent out.
//
// @param netif The lwIP network interface on which ipaddr
// must be queried for.
// @param ipaddr The IP address to be resolved.
// @param q If non-NULL, a pbuf that must be delivered to the IP address.
// q is not freed by this function.
//
// @note q must only be ONE packet, not a packet queue!
//
// @return
// - ERR_BUF Could not make room for Ethernet header.
// - ERR_MEM Hardware address unknown, and no more ARP entries available
//   to query for address or queue the packet.
// - ERR_MEM Could not queue packet due to memory shortage.
// - ERR_RTE No route to destination (no gateway to external networks).
// - ERR_ARG Non-unicast address given, those will not appear in ARP cache.
pub fn etharp_query(netif: *netif_z.netif, ipaddr: *const ip4_addr_z.ip4_addr_t, q: ?*pbuf_z.pbuf) err_t {
    const srcaddr: *const ethernet_p.eth_addr = @ptrCast(&netif.hwaddr);
    var result: err_t = err_z.ERR_MEM;
    var is_new_entry: bool = false;
    var i: i8 = undefined; // ARP entry index

    // non-unicast address?
    if (ip4_addr_z.ip4_addr_isbroadcast(ipaddr, netif) or
        ip4_addr_z.ip4_addr_ismulticast(ipaddr) or
        ip4_addr_z.ip4_addr_isany(ipaddr))
    {
        return err_z.ERR_ARG;
    }

    // find entry in ARP cache, ask to create entry if queueing packet
    i = etharp_find_entry(ipaddr, ETHARP_FLAG_TRY_HARD, netif);

    // could not find or create entry?
    if (i < 0) {
        if (q != null) {}
        return i;
    }
    const idx: usize = @intCast(i);

    // mark a fresh entry as pending (we just sent a request)
    if (arp_table[idx].state == ETHARP_STATE_EMPTY) {
        is_new_entry = true;
        arp_table[idx].state = ETHARP_STATE_PENDING;
        // record network interface for re-sending arp request in etharp_tmr
        arp_table[idx].netif = netif;
    }

    // { i is either a STABLE or (new or existing) PENDING entry }
    arch_z.LWIP_ASSERT("arp_table[i].state == PENDING or STABLE", ((arp_table[idx].state == ETHARP_STATE_PENDING) or
        (arp_table[idx].state >= ETHARP_STATE_STABLE)), @src());

    // do we have a new entry? or an implicit query request?
    if (is_new_entry or (q == null)) {
        // try to resolve it; send out ARP request
        result = etharp_request(netif, ipaddr);
        if (result != err_z.ERR_OK) {
            // ARP request couldn't be sent
            // We don't re-send arp request in etharp_tmr, but we still queue packets,
            // since this failure could be temporary, and the next packet calling
            // etharp_query again could lead to sending the queued packets.
        }
        if (q == null) {
            return result;
        }
    }

    // packet given?
    arch_z.LWIP_ASSERT("q != NULL", q != null, @src());
    // stable entry?
    if (arp_table[idx].state >= ETHARP_STATE_STABLE) {
        // we have a valid IP->Ethernet address mapping
        ETHARP_SET_HINT(netif, @intCast(idx));
        // send the packet
        result = ethernet_z.ethernet_output(netif, q.?, srcaddr, &(arp_table[idx].ethaddr), ethernet_p.ETHTYPE_IP);
        // pending entry? (either just created or already pending
    } else if (arp_table[idx].state == ETHARP_STATE_PENDING) {
        // entry is still pending, queue the given packet 'q'
        var p: ?*pbuf_z.pbuf = undefined;
        var copy_needed = false;
        // IF q includes a pbuf that must be copied, copy the whole chain into a
        // new PBUF_RAM. See the definition of PBUF_NEEDS_COPY for details.
        p = q;
        while (p != null) {
            arch_z.LWIP_ASSERT("no packet queues allowed!", (p.?.len != p.?.tot_len) or (p.?.next == null), @src());
            if (pbuf_z.PBUF_NEEDS_COPY(p.?)) {
                copy_needed = true;
                break;
            }
            p = p.?.next;
        }
        if (copy_needed) {
            // copy the whole packet into new pbufs
            p = pbuf_z.pbuf_alloc(pbuf_z.PBUF_LINK, p.?.tot_len, pbuf_z.PBUF_RAM);
            if (p != null) {
                if (pbuf_z.pbuf_copy(p, q) != err_z.ERR_OK) {
                    _ = pbuf_z.pbuf_free(p);
                    p = null;
                }
            }
        } else {
            // referencing the old pbuf is enough
            p = q;
            pbuf_z.pbuf_ref(p);
        }
        // packet could be taken over?
        if (p != null) {
            // queue packet ...
            // allocate a new arp queue entry
            const new_entry: ?*etharp_q_entry = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_ARP_QUEUE)));
            if (new_entry != null) {
                var qlen: c_uint = 0;
                new_entry.?.next = null;
                new_entry.?.p = p.?;
                if (arp_table[idx].q != null) {
                    // queue was already existent, append the new entry to the end
                    var r = arp_table[idx].q.?;
                    qlen += 1;
                    while (r.next != null) {
                        r = r.next.?;
                        qlen += 1;
                    }
                    r.next = new_entry;
                } else {
                    // queue did not exist, first item in queue
                    arp_table[idx].q = new_entry;
                }
                if (qlen >= opt_z.ARP_QUEUE_LEN) {
                    const old = arp_table[idx].q.?;
                    arp_table[idx].q = arp_table[idx].q.?.next;
                    _ = pbuf_z.pbuf_free(old.p);
                    memp_z.memp_free(memp_z.MEMP_ARP_QUEUE, old);
                }
                result = err_z.ERR_OK;
            } else {
                // the pool MEMP_ARP_QUEUE is empty
                _ = pbuf_z.pbuf_free(p);
                result = err_z.ERR_MEM;
            }
        } else {
            result = err_z.ERR_MEM;
        }
    }
    return result;
}

// Send a raw ARP packet (opcode and all addresses can be modified)
//
// @param netif the lwip network interface on which to send the ARP packet
// @param ethsrc_addr the source MAC address for the ethernet header
// @param ethdst_addr the destination MAC address for the ethernet header
// @param hwsrc_addr the source MAC address for the ARP protocol header
// @param ipsrc_addr the source IP address for the ARP protocol header
// @param hwdst_addr the destination MAC address for the ARP protocol header
// @param ipdst_addr the destination IP address for the ARP protocol header
// @param opcode the type of the ARP packet
// @return ERR_OK if the ARP packet has been sent
//         ERR_MEM if the ARP packet couldn't be allocated
//         any other err_t on failure
fn etharp_raw(netif: *netif_z.netif, ethsrc_addr: *const ethernet_p.eth_addr, ethdst_addr: *const ethernet_p.eth_addr, hwsrc_addr: *const ethernet_p.eth_addr, ipsrc_addr: *const ip4_addr_z.ip4_addr_t, hwdst_addr: *const ethernet_p.eth_addr, ipdst_addr: *const ip4_addr_z.ip4_addr_t, opcode: u16) err_t {
    const result: err_t = err_z.ERR_OK;

    // allocate a pbuf for the outgoing ARP request packet
    const p = pbuf_z.pbuf_alloc(pbuf_z.PBUF_LINK, etharp_p.SIZEOF_ETHARP_HDR, pbuf_z.PBUF_RAM) orelse {
        // could allocate a pbuf for an ARP request?
        return err_z.ERR_MEM;
    };
    arch_z.LWIP_ASSERT("check that first pbuf can hold struct etharp_hdr", (p.len >= etharp_p.SIZEOF_ETHARP_HDR), @src());

    const hdr: *etharp_p.etharp_hdr = @ptrCast(p.payload);
    hdr.opcode = def_z.lwip_htons(opcode);

    arch_z.LWIP_ASSERT("netif->hwaddr_len must be the same as ETH_HWADDR_LEN for etharp!", (netif.hwaddr_len == ethernet_p.ETH_HWADDR_LEN), @src());

    // Write the ARP MAC-Addresses
    arch_z.SMEMCPY(&hdr.shwaddr, hwsrc_addr, @sizeOf(ethernet_p.eth_addr));
    arch_z.SMEMCPY(&hdr.dhwaddr, hwdst_addr, @sizeOf(ethernet_p.eth_addr));
    // Copy struct ip4_addr_wordaligned to aligned ip4_addr, to support compilers without
    // structure packing.
    etharp_p.IPADDR_WORDALIGNED_COPY_FROM_IP4_ADDR_T(&hdr.sipaddr, ipsrc_addr);
    etharp_p.IPADDR_WORDALIGNED_COPY_FROM_IP4_ADDR_T(&hdr.dipaddr, ipdst_addr);

    hdr.hwtype = def_z.PP_HTONS(etharp_p.HWTYPE_ETHERNET);
    hdr.proto = def_z.PP_HTONS(ethernet_p.ETHTYPE_IP);
    // set hwlen and protolen
    hdr.hwlen = ethernet_p.ETH_HWADDR_LEN;
    hdr.protolen = @sizeOf(ip4_addr_z.ip4_addr_t);

    // send ARP query
    {
        _ = ethernet_z.ethernet_output(netif, p, ethsrc_addr, ethdst_addr, ethernet_p.ETHTYPE_ARP);
    }

    // free ARP query packet
    _ = pbuf_z.pbuf_free(p);
    // could not allocate pbuf for ARP request

    return result;
}

// Send an ARP request packet asking for ipaddr to a specific eth address.
// Used to send unicast request to refresh the ARP table just before an entry
// times out
//
// @param netif the lwip network interface on which to send the request
// @param ipaddr the IP address for which to ask
// @param hw_dst_addr the ethernet address to send this packet to
// @return ERR_OK if the request has been sent
//         ERR_MEM if the ARP packet couldn't be allocated
//         any other err_t on failure
fn etharp_request_dst(netif: *netif_z.netif, ipaddr: *const ip4_addr_z.ip4_addr_t, hw_dst_addr: *const ethernet_p.eth_addr) err_t {
    return etharp_raw(netif, @ptrCast(&netif.hwaddr), hw_dst_addr, @ptrCast(&netif.hwaddr), netif_z.netif_ip4_addr(netif), &ethernet_z.ethzero, ipaddr, etharp_p.ARP_REQUEST);
}

// Send an ARP request packet asking for ipaddr.
//
// @param netif the lwip network interface on which to send the request
// @param ipaddr the IP address for which to ask
// @return ERR_OK if the request has been sent
//         ERR_MEM if the ARP packet couldn't be allocated
//         any other err_t on failure
pub fn etharp_request(netif: *netif_z.netif, ipaddr: *const ip4_addr_z.ip4_addr_t) err_t {
    return etharp_request_dst(netif, ipaddr, &ethernet_z.ethbroadcast);
}

// ZDOS: forgets an entry, learned or static (ARP -d)
pub fn etharp_zdos_remove(ipaddr: *const ip4_addr_z.ip4_addr_t) err_t {
    const i: i8 = etharp_find_entry(ipaddr, ETHARP_FLAG_FIND_ONLY, null);
    if (i < 0) {
        return err_z.ERR_VAL;
    }
    etharp_free_entry(@intCast(i));
    return err_z.ERR_OK;
}

// ZDOS: whether entry i was added by hand (ARP -s)
pub fn etharp_zdos_is_static(i: u8) u8 {
    return @intFromBool(i < opt_z.ARP_TABLE_SIZE and arp_table[i].state == ETHARP_STATE_STATIC);
}
