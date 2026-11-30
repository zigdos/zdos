// This is the IPv4 packet segmentation and reassembly implementation.
//
// IP fragmentation/reassembly
const opt_z = @import("../../opt.zig");
const arch_z = @import("../../arch.zig");
const err_z = @import("../../err.zig");
const def_z = @import("../def.zig");
const pbuf_z = @import("../pbuf.zig");
const memp_z = @import("../memp.zig");
const netif_z = @import("../netif.zig");
const ip4_addr_z = @import("ip4_addr.zig");
const icmp_z = @import("icmp.zig");
const inet_chksum_z = @import("../inet_chksum.zig");
const ip4_p = @import("../../prot/ip4.zig");

const err_t = err_z.err_t;

// The IP reassembly timer interval in milliseconds.
pub const IP_TMR_INTERVAL = 1000;

// The IP reassembly code currently has the following limitations:
// - IP header options are not supported
// - fragments must not overlap (e.g. due to different routes),
//   currently, overlapping or duplicate fragments are thrown away
//   if IP_REASS_CHECK_OVERLAP=1 (the default)!
//
// @todo: work with IP header options

const IP_REASS_FLAG_LASTFRAG = 0x01;

// IP reassembly helper struct.
// This is exported because memp needs to know the size.
pub const ip_reassdata = struct {
    next: ?*ip_reassdata,
    p: ?*pbuf_z.pbuf,
    iphdr: ip4_p.ip_hdr,
    datagram_len: u16,
    flags: u8,
    timer: u8,
};

// This is a helper struct which holds the starting
// offset and the ending offset of this fragment to
// easily chain the fragments.
// It has the same packing requirements as the IP header, since it replaces
// the IP header in memory in incoming fragments (after copying it) to keep
// track of the various fragments. (-> If the IP header doesn't need packing,
// this struct doesn't need packing, too.)
const ip_reass_helper = extern struct {
    next_pbuf: ?*pbuf_z.pbuf align(1),
    start: u16 align(1),
    end: u16 align(1),
};

fn IP_ADDRESSES_AND_ID_MATCH(iphdrA: *const ip4_p.ip_hdr, iphdrB: *const ip4_p.ip_hdr) bool {
    return iphdrA.src.addr == iphdrB.src.addr and
        iphdrA.dest.addr == iphdrB.dest.addr and
        ip4_p.IPH_ID(iphdrA) == ip4_p.IPH_ID(iphdrB);
}

// global variables
var reassdatagrams: ?*ip_reassdata = null;
var ip_reass_pbufcount: u16 = 0;

// Reassembly timer base function
// for both NO_SYS == 0 and 1 (!).
//
// Should be called every 1000 msec (defined by IP_TMR_INTERVAL).
pub fn ip_reass_tmr() void {
    var prev: ?*ip_reassdata = null;

    var r = reassdatagrams;
    while (r != null) {
        // Decrement the timer. Once it reaches 0,
        // clean up the incomplete fragment assembly
        if (r.?.timer > 0) {
            r.?.timer -= 1;
            prev = r;
            r = r.?.next;
        } else {
            // reassembly timed out
            // get the next pointer before freeing
            const tmp = r.?;
            r = r.?.next;
            // free the helper struct and all enqueued pbufs
            _ = ip_reass_free_complete_datagram(tmp, prev);
        }
    }
}

// Free a datagram (struct ip_reassdata) and all its pbufs.
// Updates the total count of enqueued pbufs (ip_reass_pbufcount),
// SNMP counters and sends an ICMP time exceeded packet.
//
// @param ipr datagram to free
// @param prev the previous datagram in the linked list
// @return the number of pbufs freed
fn ip_reass_free_complete_datagram(ipr: *ip_reassdata, prev: ?*ip_reassdata) i32 {
    var pbufs_freed: u16 = 0;
    var clen: u16 = undefined;
    var iprh: *ip_reass_helper = undefined;

    arch_z.LWIP_ASSERT("prev != ipr", prev != ipr, @src());
    if (prev != null) {
        arch_z.LWIP_ASSERT("prev->next == ipr", prev.?.next == ipr, @src());
    }

    iprh = @ptrCast(ipr.p.?.payload);
    if (iprh.start == 0) {
        // The first fragment was received, send ICMP time exceeded.
        // First, de-queue the first pbuf from r->p.
        const p = ipr.p.?;
        ipr.p = iprh.next_pbuf;
        // Then, copy the original header into it.
        arch_z.SMEMCPY(p.payload, &ipr.iphdr, ip4_p.IP_HLEN);
        icmp_z.icmp_time_exceeded(p, icmp_z.ICMP_TE_FRAG);
        clen = pbuf_z.pbuf_clen(p);
        arch_z.LWIP_ASSERT("pbufs_freed + clen <= 0xffff", @as(u32, pbufs_freed) + clen <= 0xffff, @src());
        pbufs_freed += clen;
        _ = pbuf_z.pbuf_free(p);
    }

    // First, free all received pbufs.  The individual pbufs need to be released
    // separately as they have not yet been chained
    var p = ipr.p;
    while (p != null) {
        iprh = @ptrCast(p.?.payload);
        const pcur = p.?;
        // get the next pointer before freeing
        p = iprh.next_pbuf;
        clen = pbuf_z.pbuf_clen(pcur);
        arch_z.LWIP_ASSERT("pbufs_freed + clen <= 0xffff", @as(u32, pbufs_freed) + clen <= 0xffff, @src());
        pbufs_freed += clen;
        _ = pbuf_z.pbuf_free(pcur);
    }
    // Then, unchain the struct ip_reassdata from the list and free it.
    ip_reass_dequeue_datagram(ipr, prev);
    arch_z.LWIP_ASSERT("ip_reass_pbufcount >= clen", ip_reass_pbufcount >= pbufs_freed, @src());
    ip_reass_pbufcount -= pbufs_freed;

    return pbufs_freed;
}

// Free the oldest datagram to make room for enqueueing new fragments.
// The datagram 'fraghdr' belongs to is not freed!
//
// @param fraghdr IP header of the current fragment
// @param pbufs_needed number of pbufs needed to enqueue
//        (used for freeing other datagrams if not enough space)
// @return the number of pbufs freed
fn ip_reass_remove_oldest_datagram(fraghdr: *ip4_p.ip_hdr, pbufs_needed: i32) i32 {
    // @todo Can't we simply remove the last datagram in the
    //       linked list behind reassdatagrams?
    var r: ?*ip_reassdata = undefined;
    var oldest: ?*ip_reassdata = undefined;
    var prev: ?*ip_reassdata = undefined;
    var oldest_prev: ?*ip_reassdata = undefined;
    var pbufs_freed: i32 = 0;
    var pbufs_freed_current: i32 = undefined;
    var other_datagrams: i32 = undefined;

    // Free datagrams until being allowed to enqueue 'pbufs_needed' pbufs,
    // but don't free the datagram that 'fraghdr' belongs to!
    while (true) {
        oldest = null;
        prev = null;
        oldest_prev = null;
        other_datagrams = 0;
        r = reassdatagrams;
        while (r != null) {
            if (!IP_ADDRESSES_AND_ID_MATCH(&r.?.iphdr, fraghdr)) {
                // Not the same datagram as fraghdr
                other_datagrams += 1;
                if (oldest == null) {
                    oldest = r;
                    oldest_prev = prev;
                } else if (r.?.timer <= oldest.?.timer) {
                    // older than the previous oldest
                    oldest = r;
                    oldest_prev = prev;
                }
            }
            if (r.?.next != null) {
                prev = r;
            }
            r = r.?.next;
        }
        if (oldest != null) {
            pbufs_freed_current = ip_reass_free_complete_datagram(oldest.?, oldest_prev);
            pbufs_freed += pbufs_freed_current;
        }
        if (!((pbufs_freed < pbufs_needed) and (other_datagrams > 1))) break;
    }
    return pbufs_freed;
}

// Enqueues a new fragment into the fragment queue
// @param fraghdr points to the new fragments IP hdr
// @param clen number of pbufs needed to enqueue (used for freeing other datagrams if not enough space)
// @return A pointer to the queue location into which the fragment was enqueued
fn ip_reass_enqueue_new_datagram(fraghdr: *ip4_p.ip_hdr, clen: i32) ?*ip_reassdata {
    // No matching previous fragment found, allocate a new reassdata struct
    var ipr: ?*ip_reassdata = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_REASSDATA)));
    if (ipr == null) {
        if (ip_reass_remove_oldest_datagram(fraghdr, clen) >= clen) {
            ipr = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_REASSDATA)));
        }
        if (ipr == null) {
            return null;
        }
    }
    arch_z.memset(ipr.?, 0, @sizeOf(ip_reassdata));
    ipr.?.timer = opt_z.IP_REASS_MAXAGE;

    // enqueue the new structure to the front of the list
    ipr.?.next = reassdatagrams;
    reassdatagrams = ipr;
    // copy the ip header for later tests and input
    // @todo: no ip options supported?
    arch_z.SMEMCPY(&(ipr.?.iphdr), fraghdr, ip4_p.IP_HLEN);
    return ipr;
}

// Dequeues a datagram from the datagram queue. Doesn't deallocate the pbufs.
// @param ipr points to the queue entry to dequeue
fn ip_reass_dequeue_datagram(ipr: *ip_reassdata, prev: ?*ip_reassdata) void {
    // dequeue the reass struct
    if (reassdatagrams == ipr) {
        // it was the first in the list
        reassdatagrams = ipr.next;
    } else {
        // it wasn't the first, so it must have a valid 'prev'
        arch_z.LWIP_ASSERT("sanity check linked list", prev != null, @src());
        prev.?.next = ipr.next;
    }

    // now we can free the ip_reassdata struct
    memp_z.memp_free(memp_z.MEMP_REASSDATA, ipr);
}

// Chain a new pbuf into the pbuf list that composes the datagram.  The pbuf list
// will grow over time as  new pbufs are rx.
// Also checks that the datagram passes basic continuity checks (if the last
// fragment was received at least once).
// @param ipr points to the reassembly state
// @param new_p points to the pbuf for the current fragment
// @return 0 if invalid, >0 otherwise
fn ip_reass_chain_frag_into_datagram_and_validate(ipr: *ip_reassdata, new_p: *pbuf_z.pbuf) bool {
    var iprh: *ip_reass_helper = undefined;
    var iprh_tmp: *ip_reass_helper = undefined;
    var iprh_prev: ?*ip_reass_helper = null;
    var q: ?*pbuf_z.pbuf = undefined;
    var offset: u16 = undefined;
    var len: u16 = undefined;
    var valid = true;

    freepbuf: {
        // Extract length and fragment offset from current fragment
        const fraghdr: *ip4_p.ip_hdr = @ptrCast(new_p.payload);
        len = def_z.lwip_ntohs(ip4_p.IPH_LEN(fraghdr)) -% (@as(u16, ip4_p.IPH_HL(fraghdr)) * 4);
        offset = (def_z.lwip_ntohs(ip4_p.IPH_OFFSET(fraghdr)) & ip4_p.IP_OFFMASK) * 8;

        // overwrite the fragment's ip header from the pbuf with our helper struct,
        // and setup the embedded helper structure.
        // make sure the struct ip_reass_helper fits into the IP header
        arch_z.LWIP_ASSERT("sizeof(struct ip_reass_helper) <= IP_HLEN", @sizeOf(ip_reass_helper) <= ip4_p.IP_HLEN, @src());
        iprh = @ptrCast(new_p.payload);
        iprh.next_pbuf = null;
        iprh.start = offset;
        iprh.end = offset +% len;

        // Iterate through until we either get to the end of the list (append),
        // or we find one with a larger offset (insert).
        q = ipr.p;
        while (q != null) {
            iprh_tmp = @ptrCast(q.?.payload);
            if (iprh.start < iprh_tmp.start) {
                // the new pbuf should be inserted before this
                iprh.next_pbuf = q;
                if (iprh_prev != null) {
                    // not the fragment with the lowest offset
                    if ((iprh.start < iprh_prev.?.end) or (iprh.end > iprh_tmp.start)) {
                        // fragment overlaps with previous or following, throw away
                        break :freepbuf;
                    }
                    iprh_prev.?.next_pbuf = new_p;
                } else {
                    // fragment with the lowest offset
                    ipr.p = new_p;
                }
                break;
            } else if (iprh.start == iprh_tmp.start) {
                // received the same datagram twice: no need to keep the datagram
                break :freepbuf;
            } else if (iprh.start < iprh_tmp.end) {
                // overlap: no need to keep the new datagram
                break :freepbuf;
            } else {
                // Check if the fragments received so far have no holes.
                if (iprh_prev != null) {
                    if (iprh_prev.?.end != iprh_tmp.start) {
                        // There is a fragment missing between the current
                        // and the previous fragment
                        valid = false;
                    }
                }
            }
            q = iprh_tmp.next_pbuf;
            iprh_prev = iprh_tmp;
        }

        // If q is NULL, then we made it to the end of the list. Determine what to do now
        if (q == null) {
            if (iprh_prev != null) {
                // this is (for now), the fragment with the highest offset:
                // chain it to the last fragment
                arch_z.LWIP_ASSERT("check fragments don't overlap", iprh_prev.?.end <= iprh.start, @src());
                iprh_prev.?.next_pbuf = new_p;
                if (iprh_prev.?.end != iprh.start) {
                    valid = false;
                }
            } else {
                arch_z.LWIP_ASSERT("no previous fragment, this must be the first fragment!", ipr.p == null, @src());
                // this is the first fragment we ever received for this ip datagram
                ipr.p = new_p;
            }
        }

        // At this point, the validation part begins:
        // If we already received the last fragment
        if ((ipr.flags & IP_REASS_FLAG_LASTFRAG) != 0) {
            // and had no holes so far
            if (valid) {
                // then check if the rest of the fragments is here
                // Check if the queue starts with the first datagram
                if ((ipr.p == null) or (@as(*ip_reass_helper, @ptrCast(ipr.p.?.payload)).start != 0)) {
                    valid = false;
                } else {
                    // and check that there are no holes after this datagram
                    iprh_prev = iprh;
                    q = iprh.next_pbuf;
                    while (q != null) {
                        iprh = @ptrCast(q.?.payload);
                        if (iprh_prev.?.end != iprh.start) {
                            valid = false;
                            break;
                        }
                        iprh_prev = iprh;
                        q = iprh.next_pbuf;
                    }
                    // if still valid, all fragments are received
                    // (because to the MF==0 already arrived
                    if (valid) {
                        arch_z.LWIP_ASSERT("sanity check", ipr.p != null, @src());
                        arch_z.LWIP_ASSERT("sanity check", @as(*ip_reass_helper, @ptrCast(ipr.p.?.payload)) != iprh, @src());
                        arch_z.LWIP_ASSERT("validate_datagram:next_pbuf!=NULL", iprh.next_pbuf == null, @src());
                        arch_z.LWIP_ASSERT("validate_datagram:datagram end!=datagram len", iprh.end == ipr.datagram_len, @src());
                    }
                }
            }
            // If valid is 0 here, there are some fragments missing in the middle
            // (since MF == 0 has already arrived). Such datagrams simply time out if
            // no more fragments are received...
            return valid;
        }
        // If we come here, not all fragments were received, yet!
        return false; // not yet valid!
    }
    ip_reass_pbufcount -= pbuf_z.pbuf_clen(new_p);
    _ = pbuf_z.pbuf_free(new_p);
    return false;
}

// Reassembles incoming IP fragments into an IP datagram.
//
// @param p points to a pbuf chain of the fragment
// @return NULL if reassembly is incomplete, ? otherwise
pub fn ip4_reass(p_: *pbuf_z.pbuf) ?*pbuf_z.pbuf {
    var p = p_;
    var r: ?*pbuf_z.pbuf = undefined;
    var fraghdr: *ip4_p.ip_hdr = undefined;
    var ipr: ?*ip_reassdata = undefined;
    var iprh: *ip_reass_helper = undefined;
    var offset: u16 = undefined;
    var len: u16 = undefined;
    var clen: u16 = undefined;

    nullreturn: {
        fraghdr = @ptrCast(p.payload);

        if ((@as(u16, ip4_p.IPH_HL(fraghdr)) * 4) != ip4_p.IP_HLEN) {
            break :nullreturn;
        }

        offset = (def_z.lwip_ntohs(ip4_p.IPH_OFFSET(fraghdr)) & ip4_p.IP_OFFMASK) * 8;
        len = def_z.lwip_ntohs(ip4_p.IPH_LEN(fraghdr)) -% (@as(u16, ip4_p.IPH_HL(fraghdr)) * 4);

        // Check if we are allowed to enqueue more datagrams.
        clen = pbuf_z.pbuf_clen(p);
        if ((@as(u32, ip_reass_pbufcount) + clen) > opt_z.IP_REASS_MAX_PBUFS) {
            if ((ip_reass_remove_oldest_datagram(fraghdr, clen) == 0) or
                ((@as(u32, ip_reass_pbufcount) + clen) > opt_z.IP_REASS_MAX_PBUFS))
            {
                // No datagram could be freed and still too many pbufs enqueued
                // @todo: send ICMP time exceeded here?
                // drop this pbuf
                break :nullreturn;
            }
        }

        // Look for the datagram the fragment belongs to in the current datagram queue,
        // remembering the previous in the queue for later dequeueing.
        ipr = reassdatagrams;
        while (ipr != null) : (ipr = ipr.?.next) {
            // Check if the incoming fragment matches the one currently present
            // in the reassembly buffer. If so, we proceed with copying the
            // fragment into the buffer.
            if (IP_ADDRESSES_AND_ID_MATCH(&ipr.?.iphdr, fraghdr)) {
                break;
            }
        }

        if (ipr == null) {
            // Enqueue a new datagram into the datagram queue
            ipr = ip_reass_enqueue_new_datagram(fraghdr, clen);
            // Bail if unable to enqueue
            if (ipr == null) {
                break :nullreturn;
            }
        } else {
            if (((def_z.lwip_ntohs(ip4_p.IPH_OFFSET(fraghdr)) & ip4_p.IP_OFFMASK) == 0) and
                ((def_z.lwip_ntohs(ip4_p.IPH_OFFSET(&ipr.?.iphdr)) & ip4_p.IP_OFFMASK) != 0))
            {
                // ipr->iphdr is not the header from the first fragment, but fraghdr is
                // -> copy fraghdr into ipr->iphdr since we want to have the header
                // of the first fragment (for ICMP time exceeded and later, for copying
                // all options, if supported)
                arch_z.SMEMCPY(&ipr.?.iphdr, fraghdr, ip4_p.IP_HLEN);
            }
        }
        // Track the current number of pbufs current 'in-flight', in order to limit
        // the number of fragments that may be enqueued at any one time
        ip_reass_pbufcount += clen;

        // At this point, we have either created a new entry or pointing
        // to an existing one

        // check for 'no more fragments', and update queue entry
        if ((ip4_p.IPH_OFFSET(fraghdr) & def_z.PP_NTOHS(ip4_p.IP_MF)) == 0) {
            ipr.?.flags |= IP_REASS_FLAG_LASTFRAG;
            ipr.?.datagram_len = offset +% len;
        }
        // find the right place to insert this pbuf
        // @todo: trim pbufs if fragments are overlapping
        if (ip_reass_chain_frag_into_datagram_and_validate(ipr.?, p)) {
            var ipr_prev: ?*ip_reassdata = undefined;
            // the totally last fragment (flag more fragments = 0) was received at least
            // once AND all fragments are received
            ipr.?.datagram_len += ip4_p.IP_HLEN;

            // save the second pbuf before copying the header over the pointer
            r = @as(*ip_reass_helper, @ptrCast(ipr.?.p.?.payload)).next_pbuf;

            // copy the original ip header back to the first pbuf
            fraghdr = @ptrCast(ipr.?.p.?.payload);
            arch_z.SMEMCPY(fraghdr, &ipr.?.iphdr, ip4_p.IP_HLEN);
            ip4_p.IPH_LEN_SET(fraghdr, def_z.lwip_htons(ipr.?.datagram_len));
            ip4_p.IPH_OFFSET_SET(fraghdr, 0);
            ip4_p.IPH_CHKSUM_SET(fraghdr, 0);
            // @todo: do we need to set/calculate the correct checksum?
            {
                ip4_p.IPH_CHKSUM_SET(fraghdr, inet_chksum_z.inet_chksum(@ptrCast(fraghdr), ip4_p.IP_HLEN));
            }

            p = ipr.?.p.?;

            // chain together the pbufs contained within the reass_data list.
            while (r != null) {
                iprh = @ptrCast(r.?.payload);

                // hide the ip header for every succeeding fragment
                _ = pbuf_z.pbuf_header(r, -ip4_p.IP_HLEN);
                pbuf_z.pbuf_cat(p, r);
                r = iprh.next_pbuf;
            }

            // find the previous entry in the linked list
            if (ipr == reassdatagrams) {
                ipr_prev = null;
            } else {
                ipr_prev = reassdatagrams;
                while (ipr_prev != null) : (ipr_prev = ipr_prev.?.next) {
                    if (ipr_prev.?.next == ipr) {
                        break;
                    }
                }
            }

            // release the sources allocate for the fragment queue entry
            ip_reass_dequeue_datagram(ipr.?, ipr_prev);

            // and adjust the number of pbufs currently queued for reassembly.
            ip_reass_pbufcount -= pbuf_z.pbuf_clen(p);

            // Return the pbuf chain
            return p;
        }
        // the datagram is not (yet?) reassembled completely
        return null;
    }

    _ = pbuf_z.pbuf_free(p);
    return null;
}

// pbuf_custom_ref: a custom pbuf mirroring part of an original pbuf
pub const pbuf_custom_ref = struct {
    // 'base class'
    pc: pbuf_z.pbuf_custom,
    // pointer to the original pbuf that is referenced
    original: ?*pbuf_z.pbuf,
};

// Allocate a new struct pbuf_custom_ref
fn ip_frag_alloc_pbuf_custom_ref() ?*pbuf_custom_ref {
    return @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_FRAG_PBUF)));
}

// Free a struct pbuf_custom_ref
fn ip_frag_free_pbuf_custom_ref(p: *pbuf_custom_ref) void {
    memp_z.memp_free(memp_z.MEMP_FRAG_PBUF, p);
}

// Free-callback function to free a 'struct pbuf_custom_ref', called by
// pbuf_free.
fn ipfrag_free_pbuf_custom(p: *pbuf_z.pbuf) void {
    const pc: *pbuf_z.pbuf_custom = @fieldParentPtr("pbuf", p);
    const pcr: *pbuf_custom_ref = @fieldParentPtr("pc", pc);
    if (pcr.original != null) {
        _ = pbuf_z.pbuf_free(pcr.original);
    }
    ip_frag_free_pbuf_custom_ref(pcr);
}

// Fragment an IP datagram if too large for the netif.
//
// Chop the datagram in MTU sized chunks and send them in order
// by pointing PBUF_REFs into p.
//
// @param p ip packet to send
// @param netif the netif on which to send
// @param dest destination ip address to which to send
//
// @return ERR_OK if sent successfully, err_t otherwise
pub fn ip4_frag(p_: *pbuf_z.pbuf, netif: *netif_z.netif, dest: *const ip4_addr_z.ip4_addr_t) err_t {
    var p = p_;
    var rambuf: *pbuf_z.pbuf = undefined;
    var newpbuf: ?*pbuf_z.pbuf = undefined;
    var newpbuflen: u16 = 0;
    var left_to_copy: u16 = undefined;
    const nfb: u16 = (netif.mtu - ip4_p.IP_HLEN) / 8;
    var left: u16 = undefined;
    var fragsize: u16 = undefined;
    var ofo: u16 = undefined;
    var last: bool = undefined;
    var poff: u16 = ip4_p.IP_HLEN;
    var tmp: u16 = undefined;

    const original_iphdr: *ip4_p.ip_hdr = @ptrCast(p.payload);
    var iphdr = original_iphdr;
    if (arch_z.LWIP_ERROR("ip4_frag() does not support IP options", @as(u16, ip4_p.IPH_HL(iphdr)) * 4 == ip4_p.IP_HLEN, @src())) return err_z.ERR_VAL;

    // Save original offset
    tmp = def_z.lwip_ntohs(ip4_p.IPH_OFFSET(iphdr));
    ofo = tmp & ip4_p.IP_OFFMASK;
    if (arch_z.LWIP_ERROR("ip_frag(): MF already set", (tmp & ip4_p.IP_MF) == 0, @src())) return err_z.ERR_VAL;

    left = p.tot_len - ip4_p.IP_HLEN;

    while (left != 0) {
        // Fill this fragment
        fragsize = @min(left, nfb * 8);

        // When not using a static buffer, create a chain of pbufs.
        // The first will be a PBUF_RAM holding the link and IP header.
        // The rest will be PBUF_REFs mirroring the pbuf chain to be fragged,
        // but limited to the size of an mtu.
        rambuf = pbuf_z.pbuf_alloc(pbuf_z.PBUF_LINK, ip4_p.IP_HLEN, pbuf_z.PBUF_RAM) orelse {
            return err_z.ERR_MEM; // memerr
        };
        arch_z.LWIP_ASSERT("this needs a pbuf in one piece!", (p.len >= (ip4_p.IP_HLEN)), @src());
        arch_z.SMEMCPY(rambuf.payload, original_iphdr, ip4_p.IP_HLEN);
        iphdr = @ptrCast(rambuf.payload);

        left_to_copy = fragsize;
        while (left_to_copy != 0) {
            const plen: u16 = p.len - poff;
            newpbuflen = @min(left_to_copy, plen);
            // Is this pbuf already empty?
            if (newpbuflen == 0) {
                poff = 0;
                p = p.next.?;
                continue;
            }
            const pcr = ip_frag_alloc_pbuf_custom_ref() orelse {
                _ = pbuf_z.pbuf_free(rambuf);
                return err_z.ERR_MEM; // memerr
            };
            // Mirror this pbuf, although we might not need all of it.
            newpbuf = pbuf_z.pbuf_alloced_custom(pbuf_z.PBUF_RAW, newpbuflen, pbuf_z.PBUF_REF, &pcr.pc, p.payload + poff, newpbuflen);
            if (newpbuf == null) {
                ip_frag_free_pbuf_custom_ref(pcr);
                _ = pbuf_z.pbuf_free(rambuf);
                return err_z.ERR_MEM; // memerr
            }
            pbuf_z.pbuf_ref(p);
            pcr.original = p;
            pcr.pc.custom_free_function = ipfrag_free_pbuf_custom;

            // Add it to end of rambuf's chain, but using pbuf_cat, not pbuf_chain
            // so that it is removed when pbuf_dechain is later called on rambuf.
            pbuf_z.pbuf_cat(rambuf, newpbuf);
            left_to_copy -= newpbuflen;
            if (left_to_copy != 0) {
                poff = 0;
                p = p.next.?;
            }
        }
        poff += newpbuflen;

        // Correct header
        last = (left <= netif.mtu - ip4_p.IP_HLEN);

        // Set new offset and MF flag
        tmp = (ip4_p.IP_OFFMASK & (ofo));
        if (!last) {
            tmp = tmp | ip4_p.IP_MF;
        }
        ip4_p.IPH_OFFSET_SET(iphdr, def_z.lwip_htons(tmp));
        ip4_p.IPH_LEN_SET(iphdr, def_z.lwip_htons(fragsize + ip4_p.IP_HLEN));
        ip4_p.IPH_CHKSUM_SET(iphdr, 0);
        {
            ip4_p.IPH_CHKSUM_SET(iphdr, inet_chksum_z.inet_chksum(@ptrCast(iphdr), ip4_p.IP_HLEN));
        }

        // No need for separate header pbuf - we allowed room for it in rambuf
        // when allocated.
        _ = netif.output.?(netif, rambuf, dest);

        // Unfortunately we can't reuse rambuf - the hardware may still be
        // using the buffer. Instead we free it (and the ensuing chain) and
        // recreate it next time round the loop. If we're lucky the hardware
        // will have already sent the packet, the free will really free, and
        // there will be zero memory penalty.

        _ = pbuf_z.pbuf_free(rambuf);
        left -= fragsize;
        ofo += nfb;
    }
    return err_z.ERR_OK;
}
