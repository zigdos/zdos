// Transmission Control Protocol, outgoing traffic
//
// The output functions of TCP.
const opt_z = @import("../opt.zig");
const arch_z = @import("../arch.zig");
const err_z = @import("../err.zig");
const def_z = @import("def.zig");
const pbuf_z = @import("pbuf.zig");
const memp_z = @import("memp.zig");
const netif_z = @import("netif.zig");
const ip_z = @import("ip.zig");
const ip_addr_z = @import("ip_addr.zig");
const inet_chksum_z = @import("inet_chksum.zig");
const tcp_z = @import("tcp.zig");
const tcp_in_z = @import("tcp_in.zig");
const ip_p = @import("../prot/ip.zig");
const tcp_p = @import("../prot/tcp.zig");

const err_t = err_z.err_t;
const tcp_pcb = tcp_z.tcp_pcb;
const tcp_seg = tcp_z.tcp_seg;
const TCP_FIN = tcp_p.TCP_FIN;
const TCP_SYN = tcp_p.TCP_SYN;
const TCP_RST = tcp_p.TCP_RST;
const TCP_PSH = tcp_p.TCP_PSH;
const TCP_ACK = tcp_p.TCP_ACK;
const TCP_HLEN = tcp_p.TCP_HLEN;

// Define some copy-macros for checksum-on-copy so that the code looks
// nicer by preventing too many ifdef's.
fn TCP_DATA_COPY(dst: anytype, src: anytype, len: usize) void {
    arch_z.MEMCPY(dst, src, len);
}

// The size of segment pbufs created when TCP_OVERSIZE is enabled
fn TCP_OVERSIZE_CALC_LENGTH(length: usize) usize {
    return length + opt_z.TCP_MSS;
}

// Allocate a pbuf and create a tcphdr at p->payload, used for output
// functions other than the default tcp_output -> tcp_output_segment
// (e.g. tcp_send_empty_ack, etc.)
//
// @param pcb tcp pcb for which to send a packet (used to initialize tcp_hdr)
// @param optlen length of header-options
// @param datalen length of tcp data to reserve in pbuf
// @param seqno_be seqno in network byte order (big-endian)
// @return pbuf with p->payload being the tcp_hdr
fn tcp_output_alloc_header(pcb: *tcp_pcb, optlen: u16, datalen: u16, seqno_be: u32) ?*pbuf_z.pbuf {
    const p = pbuf_z.pbuf_alloc(pbuf_z.PBUF_IP, TCP_HLEN + optlen + datalen, pbuf_z.PBUF_RAM);
    if (p != null) {
        arch_z.LWIP_ASSERT("check that first pbuf can hold struct tcp_hdr", (p.?.len >= TCP_HLEN + optlen), @src());
        const tcphdr: *tcp_p.tcp_hdr = @ptrCast(p.?.payload);
        tcphdr.src = def_z.lwip_htons(pcb.local_port);
        tcphdr.dest = def_z.lwip_htons(pcb.remote_port);
        tcphdr.seqno = seqno_be;
        tcphdr.ackno = def_z.lwip_htonl(pcb.rcv_nxt);
        tcp_p.TCPH_HDRLEN_FLAGS_SET(tcphdr, (5 + optlen / 4), TCP_ACK);
        tcphdr.wnd = def_z.lwip_htons(tcp_z.TCPWND_MIN16(tcp_z.RCV_WND_SCALE(pcb, pcb.rcv_ann_wnd)));
        tcphdr.chksum = 0;
        tcphdr.urgp = 0;

        // If we're sending a packet, update the announced right window edge
        pcb.rcv_ann_right_edge = pcb.rcv_nxt +% pcb.rcv_ann_wnd;
    }
    return p;
}

// Called by tcp_close() to send a segment including FIN flag but not data.
//
// @param pcb the tcp_pcb over which to send a segment
// @return ERR_OK if sent, another err_t otherwise
pub fn tcp_send_fin(pcb: *tcp_pcb) err_t {
    // first, try to add the fin to the last unsent segment
    if (pcb.unsent != null) {
        var last_unsent = pcb.unsent.?;
        while (last_unsent.next != null) : (last_unsent = last_unsent.next.?) {}

        if ((tcp_p.TCPH_FLAGS(last_unsent.tcphdr) & (TCP_SYN | TCP_FIN | TCP_RST)) == 0) {
            // no SYN/FIN/RST flag in the header, we can add the FIN flag
            tcp_p.TCPH_SET_FLAG(last_unsent.tcphdr, TCP_FIN);
            pcb.flags |= tcp_z.TF_FIN;
            return err_z.ERR_OK;
        }
    }
    // no data, no length, flags, copy=1, no optdata
    return tcp_enqueue_flags(pcb, TCP_FIN);
}

// Create a TCP segment with prefilled header.
//
// Called by tcp_write and tcp_enqueue_flags.
//
// @param pcb Protocol control block for the TCP connection.
// @param p pbuf that is used to hold the TCP header.
// @param flags TCP flags for header.
// @param seqno TCP sequence number of this packet
// @param optflags options to include in TCP header
// @return a new tcp_seg pointing to p, or NULL.
// The TCP header is filled in except ackno and wnd.
// p is freed on failure.
fn tcp_create_segment(pcb: *tcp_pcb, p: *pbuf_z.pbuf, flags: u8, seqno: u32, optflags: u8) ?*tcp_seg {
    const optlen: u8 = @intCast(tcp_z.LWIP_TCP_OPT_LENGTH(optflags));

    const seg: *tcp_seg = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_TCP_SEG) orelse {
        _ = pbuf_z.pbuf_free(p);
        return null;
    }));
    seg.flags = optflags;
    seg.next = null;
    seg.p = p;
    arch_z.LWIP_ASSERT("p->tot_len >= optlen", p.tot_len >= optlen, @src());
    seg.len = p.tot_len - optlen;

    // build TCP header
    if (pbuf_z.pbuf_header(p, TCP_HLEN) != 0) {
        tcp_z.tcp_seg_free(seg);
        return null;
    }
    seg.tcphdr = @ptrCast(seg.p.?.payload);
    seg.tcphdr.src = def_z.lwip_htons(pcb.local_port);
    seg.tcphdr.dest = def_z.lwip_htons(pcb.remote_port);
    seg.tcphdr.seqno = def_z.lwip_htonl(seqno);
    // ackno is set in tcp_output
    tcp_p.TCPH_HDRLEN_FLAGS_SET(seg.tcphdr, (5 + optlen / 4), flags);
    // wnd and chksum are set in tcp_output
    seg.tcphdr.urgp = 0;
    return seg;
}

// Allocate a PBUF_RAM pbuf, perhaps with extra space at the end.
//
// This function is like pbuf_alloc(layer, length, PBUF_RAM) except
// there may be extra bytes available at the end.
//
// @param layer flag to define header size.
// @param length size of the pbuf's payload.
// @param max_length maximum usable size of payload+oversize.
// @param oversize pointer to a u16_t that will receive the number of usable tail bytes.
// @param pcb The TCP connection that will enqueue the pbuf.
// @param apiflags API flags given to tcp_write.
// @param first_seg true when this pbuf will be used in the first enqueued segment.
fn tcp_pbuf_prealloc(layer: pbuf_z.pbuf_layer, length: u16, max_length: u16, oversize: *u16, pcb: *tcp_pcb, apiflags: u8, first_seg: bool) ?*pbuf_z.pbuf {
    var alloc: u16 = length;

    if (length < max_length) {
        // Should we allocate an oversized pbuf, or just the minimum
        // length required? If tcp_write is going to be called again
        // before this segment is transmitted, we want the oversized
        // buffer. If the segment will be transmitted immediately, we can
        // save memory by allocating only length. We use a simple
        // heuristic based on the following information:
        //
        // Did the user set TCP_WRITE_FLAG_MORE?
        //
        // Will the Nagle algorithm defer transmission of this segment?
        if ((apiflags & tcp_z.TCP_WRITE_FLAG_MORE) != 0 or
            ((pcb.flags & tcp_z.TF_NODELAY) == 0 and
                (!first_seg or
                    pcb.unsent != null or
                    pcb.unacked != null)))
        {
            alloc = @intCast(@min(@as(usize, max_length), arch_z.LWIP_MEM_ALIGN_SIZE(TCP_OVERSIZE_CALC_LENGTH(length))));
        }
    }
    const p = pbuf_z.pbuf_alloc(layer, alloc, pbuf_z.PBUF_RAM) orelse {
        return null;
    };
    arch_z.LWIP_ASSERT("need unchained pbuf", p.next == null, @src());
    oversize.* = p.len - length;
    // trim p->len to the currently used size
    p.len = length;
    p.tot_len = length;
    return p;
}

// Checks if tcp_write is allowed or not (checks state, snd_buf and snd_queuelen).
//
// @param pcb the tcp pcb to check for
// @param len length of data to send (checked agains snd_buf)
// @return ERR_OK if tcp_write is allowed to proceed, another err_t otherwise
fn tcp_write_checks(pcb: *tcp_pcb, len: u16) err_t {
    // connection is in invalid state for data transmission?
    if ((pcb.state != tcp_z.ESTABLISHED) and
        (pcb.state != tcp_z.CLOSE_WAIT) and
        (pcb.state != tcp_z.SYN_SENT) and
        (pcb.state != tcp_z.SYN_RCVD))
    {
        return err_z.ERR_CONN;
    } else if (len == 0) {
        return err_z.ERR_OK;
    }

    // fail on too much data
    if (len > pcb.snd_buf) {
        pcb.flags |= tcp_z.TF_NAGLEMEMERR;
        return err_z.ERR_MEM;
    }

    // If total number of pbufs on the unsent/unacked queues exceeds the
    // configured maximum, return an error
    // check for configured max queuelen and possible overflow
    if ((pcb.snd_queuelen >= opt_z.TCP_SND_QUEUELEN) or (pcb.snd_queuelen > tcp_z.TCP_SNDQUEUELEN_OVERFLOW)) {
        pcb.flags |= tcp_z.TF_NAGLEMEMERR;
        return err_z.ERR_MEM;
    }
    if (pcb.snd_queuelen != 0) {
        arch_z.LWIP_ASSERT("tcp_write: pbufs on queue => at least one queue non-empty", pcb.unacked != null or pcb.unsent != null, @src());
    } else {
        arch_z.LWIP_ASSERT("tcp_write: no pbufs on queue => both queues empty", pcb.unacked == null and pcb.unsent == null, @src());
    }
    return err_z.ERR_OK;
}

// Write data for sending (but does not send it immediately).
//
// It waits in the expectation of more data being sent soon (as
// it can send them more efficiently by combining them together).
// To prompt the system to send data now, call tcp_output() after
// calling tcp_write().
//
// @param pcb Protocol control block for the TCP connection to enqueue data for.
// @param arg Pointer to the data to be enqueued for sending.
// @param len Data length in bytes
// @param apiflags combination of following flags :
// - TCP_WRITE_FLAG_COPY (0x01) data will be copied into memory belonging to the stack
// - TCP_WRITE_FLAG_MORE (0x02) for TCP connection, PSH flag will not be set on last segment sent,
// @return ERR_OK if enqueued, another err_t on error
pub fn tcp_write(pcb: *tcp_pcb, arg: ?[*]const u8, len: u16, apiflags: u8) err_t {
    var concat_p: ?*pbuf_z.pbuf = null;
    var last_unsent: ?*tcp_seg = null;
    var seg: ?*tcp_seg = null;
    var prev_seg: ?*tcp_seg = null;
    var queue: ?*tcp_seg = null;
    var pos: u16 = 0; // position in 'arg' data
    var queuelen: u16 = undefined;
    const optlen: u8 = 0;
    const optflags: u8 = 0;
    var oversize: u16 = 0;
    var oversize_used: u16 = 0;
    var extendlen: u16 = 0;
    var err: err_t = undefined;
    // don't allocate segments bigger than half the maximum window we ever received
    var mss_local: u16 = @min(pcb.mss, tcp_z.TCPWND_MIN16(pcb.snd_wnd_max / 2));
    mss_local = if (mss_local != 0) mss_local else pcb.mss;

    if (arch_z.LWIP_ERROR("tcp_write: arg == NULL (programmer violates API)", arg != null, @src())) return err_z.ERR_ARG;

    err = tcp_write_checks(pcb, len);
    if (err != err_z.ERR_OK) {
        return err;
    }
    queuelen = pcb.snd_queuelen;

    // TCP segmentation is done in three phases with increasing complexity:
    //
    // 1. Copy data directly into an oversized pbuf.
    // 2. Chain a new pbuf to the end of pcb->unsent.
    // 3. Create new segments.
    //
    // We may run out of memory at any point. In that case we must
    // return ERR_MEM and not change anything in pcb. Therefore, all
    // changes are recorded in local variables and committed at the end
    // of the function. Some pcb fields are maintained in local copies:
    //
    // queuelen = pcb->snd_queuelen
    // oversize = pcb->unsent_oversize
    //
    // These variables are set consistently by the phases:
    //
    // seg points to the last segment tampered with.
    //
    // pos records progress as data is segmented.

    memerr: {
        // Find the tail of the unsent queue.
        if (pcb.unsent != null) {
            var space: u16 = undefined;
            var unsent_optlen: u16 = undefined;

            // @todo: this could be sped up by keeping last_unsent in the pcb
            last_unsent = pcb.unsent;
            while (last_unsent.?.next != null) : (last_unsent = last_unsent.?.next) {}

            // Usable space at the end of the last unsent segment
            unsent_optlen = tcp_z.LWIP_TCP_OPT_LENGTH(last_unsent.?.flags);
            arch_z.LWIP_ASSERT("mss_local is too small", mss_local >= last_unsent.?.len + unsent_optlen, @src());
            space = mss_local - (last_unsent.?.len + unsent_optlen);

            // Phase 1: Copy data directly into an oversized pbuf.
            //
            // The number of bytes copied is recorded in the oversize_used
            // variable. The actual copying is done at the bottom of the
            // function.
            oversize = pcb.unsent_oversize;
            if (oversize > 0) {
                arch_z.LWIP_ASSERT("inconsistent oversize vs. space", oversize <= space, @src());
                seg = last_unsent;
                oversize_used = @min(space, @min(oversize, len));
                pos += oversize_used;
                oversize -= oversize_used;
                space -= oversize_used;
            }
            // now we are either finished or oversize is zero
            arch_z.LWIP_ASSERT("inconsistent oversize vs. len", (oversize == 0) or (pos == len), @src());

            // Phase 2: Chain a new pbuf to the end of pcb->unsent.
            //
            // As an exception when NOT copying the data, if the given data buffer
            // directly follows the last unsent data buffer in memory, extend the last
            // ROM pbuf reference to the buffer, thus saving a ROM pbuf allocation.
            //
            // We don't extend segments containing SYN/FIN flags or options
            // (len==0). The new pbuf is kept in concat_p and pbuf_cat'ed at
            // the end.
            if ((pos < len) and (space > 0) and (last_unsent.?.len > 0)) {
                const seglen: u16 = @min(space, len - pos);
                seg = last_unsent;

                // Create a pbuf with a copy or reference to seglen bytes. We
                // can use PBUF_RAW here since the data appears in the middle of
                // a segment. A header will never be prepended.
                if ((apiflags & tcp_z.TCP_WRITE_FLAG_COPY) != 0) {
                    // Data is copied
                    concat_p = tcp_pbuf_prealloc(pbuf_z.PBUF_RAW, seglen, space, &oversize, pcb, apiflags, true);
                    if (concat_p == null) {
                        break :memerr;
                    }
                    TCP_DATA_COPY(concat_p.?.payload, arg.? + pos, seglen);
                    queuelen += pbuf_z.pbuf_clen(concat_p);
                } else {
                    // Data is not copied
                    // If the last unsent pbuf is of type PBUF_ROM, try to extend it.
                    var p = last_unsent.?.p.?;
                    while (p.next != null) : (p = p.next.?) {}
                    if (p.type == pbuf_z.PBUF_ROM and @intFromPtr(p.payload) + p.len == @intFromPtr(arg.?)) {
                        arch_z.LWIP_ASSERT("tcp_write: ROM pbufs cannot be oversized", pos == 0, @src());
                        extendlen = seglen;
                    } else {
                        concat_p = pbuf_z.pbuf_alloc(pbuf_z.PBUF_RAW, seglen, pbuf_z.PBUF_ROM);
                        if (concat_p == null) {
                            break :memerr;
                        }
                        // reference the non-volatile payload data
                        concat_p.?.payload = @constCast(arg.? + pos);
                        queuelen += pbuf_z.pbuf_clen(concat_p);
                    }
                }

                pos += seglen;
            }
        } else {
            arch_z.LWIP_ASSERT("unsent_oversize mismatch (pcb->unsent is NULL)", pcb.unsent_oversize == 0, @src());
        }

        // Phase 3: Create new segments.
        //
        // The new segments are chained together in the local 'queue'
        // variable, ready to be appended to pcb->unsent.
        while (pos < len) {
            var p: *pbuf_z.pbuf = undefined;
            const left: u16 = len - pos;
            const max_len: u16 = mss_local - optlen;
            const seglen: u16 = @min(left, max_len);

            if ((apiflags & tcp_z.TCP_WRITE_FLAG_COPY) != 0) {
                // If copy is set, memory should be allocated and data copied
                // into pbuf
                p = tcp_pbuf_prealloc(pbuf_z.PBUF_TRANSPORT, seglen + optlen, mss_local, &oversize, pcb, apiflags, queue == null) orelse {
                    break :memerr;
                };
                arch_z.LWIP_ASSERT("tcp_write: check that first pbuf can hold the complete seglen", (p.len >= seglen), @src());
                TCP_DATA_COPY(p.payload + optlen, arg.? + pos, seglen);
            } else {
                // Copy is not set: First allocate a pbuf for holding the data.
                // Since the referenced data is available at least until it is
                // sent out on the link (as it has to be ACKed by the remote
                // party) we can safely use PBUF_ROM instead of PBUF_REF here.
                arch_z.LWIP_ASSERT("oversize == 0", oversize == 0, @src());
                const p2 = pbuf_z.pbuf_alloc(pbuf_z.PBUF_TRANSPORT, seglen, pbuf_z.PBUF_ROM) orelse {
                    break :memerr;
                };
                // reference the non-volatile payload data
                p2.payload = @constCast(arg.? + pos);

                // Second, allocate a pbuf for the headers.
                p = pbuf_z.pbuf_alloc(pbuf_z.PBUF_TRANSPORT, optlen, pbuf_z.PBUF_RAM) orelse {
                    // If allocation fails, we have to deallocate the data pbuf as
                    // well.
                    _ = pbuf_z.pbuf_free(p2);
                    break :memerr;
                };
                // Concatenate the headers and data pbufs together.
                pbuf_z.pbuf_cat(p, p2); // header, data
            }

            queuelen += pbuf_z.pbuf_clen(p);

            // Now that there are more segments queued, we check again if the
            // length of the queue exceeds the configured maximum or
            // overflows.
            if ((queuelen > opt_z.TCP_SND_QUEUELEN) or (queuelen > tcp_z.TCP_SNDQUEUELEN_OVERFLOW)) {
                _ = pbuf_z.pbuf_free(p);
                break :memerr;
            }

            seg = tcp_create_segment(pcb, p, 0, pcb.snd_lbb +% pos, optflags);
            if (seg == null) {
                break :memerr;
            }

            // first segment of to-be-queued data?
            if (queue == null) {
                queue = seg;
            } else {
                // Attach the segment to the end of the queued segments
                arch_z.LWIP_ASSERT("prev_seg != NULL", prev_seg != null, @src());
                prev_seg.?.next = seg;
            }
            // remember last segment of to-be-queued data for next iteration
            prev_seg = seg;

            pos += seglen;
        }

        // All three segmentation phases were successful. We can commit the
        // transaction.

        // Phase 1: If data has been added to the preallocated tail of
        // last_unsent, we update the length fields of the pbuf chain.
        if (oversize_used > 0) {
            // Bump tot_len of whole chain, len of tail
            var p = last_unsent.?.p;
            while (p != null) : (p = p.?.next) {
                p.?.tot_len += oversize_used;
                if (p.?.next == null) {
                    TCP_DATA_COPY(p.?.payload + p.?.len, arg.?, oversize_used);
                    p.?.len += oversize_used;
                }
            }
            last_unsent.?.len += oversize_used;
        }
        pcb.unsent_oversize = oversize;

        // Phase 2: concat_p can be concatenated onto last_unsent->p, unless we
        // determined that the last ROM pbuf can be extended to include the new data.
        if (concat_p != null) {
            arch_z.LWIP_ASSERT("tcp_write: cannot concatenate when pcb->unsent is empty", (last_unsent != null), @src());
            pbuf_z.pbuf_cat(last_unsent.?.p, concat_p);
            last_unsent.?.len += concat_p.?.tot_len;
        } else if (extendlen > 0) {
            arch_z.LWIP_ASSERT("tcp_write: extension of reference requires reference", last_unsent != null and last_unsent.?.p != null, @src());
            var p = last_unsent.?.p.?;
            while (p.next != null) : (p = p.next.?) {
                p.tot_len += extendlen;
            }
            p.tot_len += extendlen;
            p.len += extendlen;
            last_unsent.?.len += extendlen;
        }

        // Phase 3: Append queue to pcb->unsent. Queue may be NULL, but that
        // is harmless
        if (last_unsent == null) {
            pcb.unsent = queue;
        } else {
            last_unsent.?.next = queue;
        }

        // Finally update the pcb state.
        pcb.snd_lbb +%= len;
        pcb.snd_buf -= len;
        pcb.snd_queuelen = queuelen;

        if (pcb.snd_queuelen != 0) {
            arch_z.LWIP_ASSERT("tcp_write: valid queue length", pcb.unacked != null or pcb.unsent != null, @src());
        }

        // Set the PSH flag in the last segment that we enqueued.
        if (seg != null and ((apiflags & tcp_z.TCP_WRITE_FLAG_MORE) == 0)) {
            tcp_p.TCPH_SET_FLAG(seg.?.tcphdr, TCP_PSH);
        }

        return err_z.ERR_OK;
    }
    // memerr:
    pcb.flags |= tcp_z.TF_NAGLEMEMERR;

    if (concat_p != null) {
        _ = pbuf_z.pbuf_free(concat_p);
    }
    if (queue != null) {
        tcp_z.tcp_segs_free(queue);
    }
    if (pcb.snd_queuelen != 0) {
        arch_z.LWIP_ASSERT("tcp_write: valid queue length", pcb.unacked != null or
            pcb.unsent != null, @src());
    }
    return err_z.ERR_MEM;
}

// Enqueue TCP options for transmission.
//
// Called by tcp_connect(), tcp_listen_input(), and tcp_send_ctrl().
//
// @param pcb Protocol control block for the TCP connection.
// @param flags TCP header flags to set in the outgoing segment.
pub fn tcp_enqueue_flags(pcb: *tcp_pcb, flags: u8) err_t {
    var optflags: u8 = 0;
    var optlen: u8 = 0;

    arch_z.LWIP_ASSERT("tcp_enqueue_flags: need either TCP_SYN or TCP_FIN in flags (programmer violates API)", (flags & (TCP_SYN | TCP_FIN)) != 0, @src());

    // check for configured max queuelen and possible overflow (FIN flag should always come through!)
    if (((pcb.snd_queuelen >= opt_z.TCP_SND_QUEUELEN) or (pcb.snd_queuelen > tcp_z.TCP_SNDQUEUELEN_OVERFLOW)) and
        ((flags & TCP_FIN) == 0))
    {
        pcb.flags |= tcp_z.TF_NAGLEMEMERR;
        return err_z.ERR_MEM;
    }

    if ((flags & TCP_SYN) != 0) {
        optflags = tcp_z.TF_SEG_OPTS_MSS;
    }
    optlen = @intCast(tcp_z.LWIP_TCP_OPT_LENGTH(optflags));

    // Allocate pbuf with room for TCP header + options
    const p = pbuf_z.pbuf_alloc(pbuf_z.PBUF_TRANSPORT, optlen, pbuf_z.PBUF_RAM) orelse {
        pcb.flags |= tcp_z.TF_NAGLEMEMERR;
        return err_z.ERR_MEM;
    };
    arch_z.LWIP_ASSERT("tcp_enqueue_flags: check that first pbuf can hold optlen", (p.len >= optlen), @src());

    // Allocate memory for tcp_seg, and fill in fields.
    const seg = tcp_create_segment(pcb, p, flags, pcb.snd_lbb, optflags) orelse {
        pcb.flags |= tcp_z.TF_NAGLEMEMERR;
        return err_z.ERR_MEM;
    };
    arch_z.LWIP_ASSERT("seg->tcphdr not aligned", (@intFromPtr(seg.tcphdr) % @min(opt_z.MEM_ALIGNMENT, 4)) == 0, @src());
    arch_z.LWIP_ASSERT("tcp_enqueue_flags: invalid segment length", seg.len == 0, @src());

    // Now append seg to pcb->unsent queue
    if (pcb.unsent == null) {
        pcb.unsent = seg;
    } else {
        var useg = pcb.unsent.?;
        while (useg.next != null) : (useg = useg.next.?) {}
        useg.next = seg;
    }
    // The new unsent tail has no space
    pcb.unsent_oversize = 0;

    // SYN and FIN bump the sequence number
    if (((flags & TCP_SYN) != 0) or ((flags & TCP_FIN) != 0)) {
        pcb.snd_lbb +%= 1;
        // optlen does not influence snd_buf
    }
    if ((flags & TCP_FIN) != 0) {
        pcb.flags |= tcp_z.TF_FIN;
    }

    // update number of segments on the queues
    pcb.snd_queuelen += pbuf_z.pbuf_clen(seg.p);
    if (pcb.snd_queuelen != 0) {
        arch_z.LWIP_ASSERT("tcp_enqueue_flags: invalid queue length", pcb.unacked != null or pcb.unsent != null, @src());
    }

    return err_z.ERR_OK;
}

// Send an ACK without data.
//
// @param pcb Protocol control block for the TCP connection to send the ACK
pub fn tcp_send_empty_ack(pcb: *tcp_pcb) err_t {
    var err: err_t = undefined;
    const optlen: u8 = 0;

    const p = tcp_output_alloc_header(pcb, optlen, 0, def_z.lwip_htonl(pcb.snd_nxt)) orelse {
        // let tcp_fasttmr retry sending this ACK
        pcb.flags |= (tcp_z.TF_ACK_DELAY | tcp_z.TF_ACK_NOW);
        return err_z.ERR_BUF;
    };
    const tcphdr: *tcp_p.tcp_hdr = @ptrCast(p.payload);

    // NB. MSS and window scale options are only sent on SYNs, so ignore them here

    const netif = ip_z.ip_route(&pcb.local_ip, &pcb.remote_ip);
    if (netif == null) {
        err = err_z.ERR_RTE;
    } else {
        {
            tcphdr.chksum = inet_chksum_z.ip_chksum_pseudo(p, ip_p.IP_PROTO_TCP, p.tot_len, &pcb.local_ip, &pcb.remote_ip);
        }
        err = ip_z.ip_output_if(p, &pcb.local_ip, &pcb.remote_ip, pcb.ttl, pcb.tos, ip_p.IP_PROTO_TCP, netif.?);
    }
    _ = pbuf_z.pbuf_free(p);

    if (err != err_z.ERR_OK) {
        // let tcp_fasttmr retry sending this ACK
        pcb.flags |= (tcp_z.TF_ACK_DELAY | tcp_z.TF_ACK_NOW);
    } else {
        // remove ACK flags from the PCB, as we sent an empty ACK now
        pcb.flags &= ~@as(u8, tcp_z.TF_ACK_DELAY | tcp_z.TF_ACK_NOW);
    }

    return err;
}

// Find out what we can send and send it
//
// @param pcb Protocol control block for the TCP connection to send data
// @return ERR_OK if data has been sent or nothing to send
//         another err_t on error
pub fn tcp_output(pcb: *tcp_pcb) err_t {
    var seg: ?*tcp_seg = undefined;
    var useg: ?*tcp_seg = undefined;
    var wnd: u32 = undefined;
    var snd_nxt: u32 = undefined;
    var err: err_t = undefined;

    // pcb->state LISTEN not allowed here
    arch_z.LWIP_ASSERT("don't call tcp_output for listen-pcbs", pcb.state != tcp_z.LISTEN, @src());

    // First, check if we are invoked by the TCP input processing
    // code. If so, we do not output anything. Instead, we rely on the
    // input processing code to call us when input processing is done
    // with.
    if (tcp_in_z.tcp_input_pcb == pcb) {
        return err_z.ERR_OK;
    }

    wnd = @min(pcb.snd_wnd, pcb.cwnd);

    seg = pcb.unsent;

    // If the TF_ACK_NOW flag is set and no data will be sent (either
    // because the ->unsent queue is empty or because the window does
    // not allow it), construct an empty ACK segment and send it.
    //
    // If data is to be sent, we will just piggyback the ACK (see below).
    if (((pcb.flags & tcp_z.TF_ACK_NOW) != 0) and
        (seg == null or
        def_z.lwip_ntohl(seg.?.tcphdr.seqno) -% pcb.lastack +% seg.?.len > wnd))
    {
        return tcp_send_empty_ack(pcb);
    }

    // useg should point to last segment on unacked queue
    useg = pcb.unacked;
    if (useg != null) {
        while (useg.?.next != null) : (useg = useg.?.next) {}
    }

    const netif = ip_z.ip_route(&pcb.local_ip, &pcb.remote_ip) orelse {
        return err_z.ERR_RTE;
    };

    // If we don't have a local IP address, we get one from netif
    if (ip_addr_z.ip_addr_isany(&pcb.local_ip)) {
        const local_ip = ip_z.ip_netif_get_local_ip(netif, &pcb.remote_ip) orelse {
            return err_z.ERR_RTE;
        };
        ip_addr_z.ip_addr_copy(&pcb.local_ip, local_ip.*);
    }

    output_done: {
        // Check if we need to start the persistent timer when the next unsent segment
        // does not fit within the remaining send window and RTO timer is not running (we
        // have no in-flight data). A traditional approach would fill the remaining window
        // with part of the unsent segment (which will engage zero-window probing upon
        // reception of the zero window update from the receiver). This ensures the
        // subsequent window update is reliably received. With the goal of being lightweight,
        // we avoid splitting the unsent segment and treat the window as already zero.
        if (seg != null and
            def_z.lwip_ntohl(seg.?.tcphdr.seqno) -% pcb.lastack +% seg.?.len > wnd and
            wnd > 0 and wnd == pcb.snd_wnd and pcb.unacked == null)
        {
            // Start the persist timer
            if (pcb.persist_backoff == 0) {
                pcb.persist_cnt = 0;
                pcb.persist_backoff = 1;
            }
            break :output_done;
        }
        // data available and window allows it to be sent?
        while (seg != null and
            def_z.lwip_ntohl(seg.?.tcphdr.seqno) -% pcb.lastack +% seg.?.len <= wnd)
        {
            arch_z.LWIP_ASSERT("RST not expected here!", (tcp_p.TCPH_FLAGS(seg.?.tcphdr) & TCP_RST) == 0, @src());
            // Stop sending if the nagle algorithm would prevent it
            // Don't stop:
            // - if tcp_write had a memory error before (prevent delayed ACK timeout) or
            // - if FIN was already enqueued for this PCB (SYN is always alone in a segment -
            //   either seg->next != NULL or pcb->unacked == NULL;
            //   RST is no sent using tcp_write/tcp_output.
            if ((!tcp_z.tcp_do_output_nagle(pcb)) and
                ((pcb.flags & (tcp_z.TF_NAGLEMEMERR | tcp_z.TF_FIN)) == 0))
            {
                break;
            }

            if (pcb.state != tcp_z.SYN_SENT) {
                tcp_p.TCPH_SET_FLAG(seg.?.tcphdr, TCP_ACK);
            }

            err = tcp_output_segment(seg.?, pcb, netif);
            if (err != err_z.ERR_OK) {
                // segment could not be sent, for whatever reason
                pcb.flags |= tcp_z.TF_NAGLEMEMERR;
                return err;
            }
            pcb.unsent = seg.?.next;
            if (pcb.state != tcp_z.SYN_SENT) {
                pcb.flags &= ~@as(u8, tcp_z.TF_ACK_DELAY | tcp_z.TF_ACK_NOW);
            }
            snd_nxt = def_z.lwip_ntohl(seg.?.tcphdr.seqno) +% tcp_z.TCP_TCPLEN(seg.?);
            if (tcp_z.TCP_SEQ_LT(pcb.snd_nxt, snd_nxt)) {
                pcb.snd_nxt = snd_nxt;
            }
            // put segment on unacknowledged list if length > 0
            if (tcp_z.TCP_TCPLEN(seg.?) > 0) {
                seg.?.next = null;
                // unacked list is empty?
                if (pcb.unacked == null) {
                    pcb.unacked = seg;
                    useg = seg;
                    // unacked list is not empty?
                } else {
                    // In the case of fast retransmit, the packet should not go to the tail
                    // of the unacked queue, but rather somewhere before it. We need to check for
                    // this case. -STJ Jul 27, 2004
                    if (tcp_z.TCP_SEQ_LT(def_z.lwip_ntohl(seg.?.tcphdr.seqno), def_z.lwip_ntohl(useg.?.tcphdr.seqno))) {
                        // add segment to before tail of unacked list, keeping the list sorted
                        var cur_seg: *?*tcp_seg = &pcb.unacked;
                        while (cur_seg.* != null and
                            tcp_z.TCP_SEQ_LT(def_z.lwip_ntohl(cur_seg.*.?.tcphdr.seqno), def_z.lwip_ntohl(seg.?.tcphdr.seqno)))
                        {
                            cur_seg = &cur_seg.*.?.next;
                        }
                        seg.?.next = cur_seg.*;
                        cur_seg.* = seg;
                    } else {
                        // add segment to tail of unacked list
                        useg.?.next = seg;
                        useg = useg.?.next;
                    }
                }
                // do not queue empty segments on the unacked list
            } else {
                tcp_z.tcp_seg_free(seg);
            }
            seg = pcb.unsent;
        }
    }
    // output_done:
    if (pcb.unsent == null) {
        // last unsent has been removed, reset unsent_oversize
        pcb.unsent_oversize = 0;
    }

    pcb.flags &= ~@as(u8, tcp_z.TF_NAGLEMEMERR);
    return err_z.ERR_OK;
}

// Called by tcp_output() to actually send a TCP segment over IP.
//
// @param seg the tcp_seg to send
// @param pcb the tcp_pcb for the TCP connection used to send the segment
// @param netif the netif used to send the segment
fn tcp_output_segment(seg: *tcp_seg, pcb: *tcp_pcb, netif: *netif_z.netif) err_t {
    var err: err_t = undefined;
    var len: u16 = undefined;

    if (seg.p.?.ref != 1) {
        // This can happen if the pbuf of this segment is still referenced by the
        // netif driver due to deferred transmission. Since this function modifies
        // p->len, we must not continue in this case.
        return err_z.ERR_OK;
    }

    // The TCP header has already been constructed, but the ackno and
    // wnd fields remain.
    seg.tcphdr.ackno = def_z.lwip_htonl(pcb.rcv_nxt);

    // advertise our receive window size in this TCP segment
    {
        seg.tcphdr.wnd = def_z.lwip_htons(tcp_z.TCPWND_MIN16(tcp_z.RCV_WND_SCALE(pcb, pcb.rcv_ann_wnd)));
    }

    pcb.rcv_ann_right_edge = pcb.rcv_nxt +% pcb.rcv_ann_wnd;

    // Add any requested options.  NB MSS option is only set on SYN
    // packets, so ignore it here
    // cast through void* to get rid of alignment warnings
    var opts: *align(1) u32 = @ptrCast(@as([*]u8, @ptrCast(seg.tcphdr)) + @sizeOf(tcp_p.tcp_hdr));
    if ((seg.flags & tcp_z.TF_SEG_OPTS_MSS) != 0) {
        var mss: u16 = undefined;
        mss = tcp_z.tcp_eff_send_mss_netif(opt_z.TCP_MSS, netif, &pcb.remote_ip);
        opts.* = tcp_z.TCP_BUILD_MSS_OPTION(mss);
        opts = @ptrFromInt(@intFromPtr(opts) + 4);
    }

    // Set retransmission timer running if it is not currently enabled
    // This must be set before checking the route.
    if (pcb.rtime < 0) {
        pcb.rtime = 0;
    }

    if (pcb.rttest == 0) {
        pcb.rttest = tcp_z.tcp_ticks;
        pcb.rtseq = def_z.lwip_ntohl(seg.tcphdr.seqno);
    }

    len = @truncate(@intFromPtr(seg.tcphdr) - @intFromPtr(seg.p.?.payload));
    if (len == 0) {
        // Exclude retransmitted segments from this count.
    }

    seg.p.?.len -= len;
    seg.p.?.tot_len -= len;

    seg.p.?.payload = @ptrCast(seg.tcphdr);

    seg.tcphdr.chksum = 0;
    {
        seg.tcphdr.chksum = inet_chksum_z.ip_chksum_pseudo(seg.p.?, ip_p.IP_PROTO_TCP, seg.p.?.tot_len, &pcb.local_ip, &pcb.remote_ip);
    }

    err = ip_z.ip_output_if(seg.p.?, &pcb.local_ip, &pcb.remote_ip, pcb.ttl, pcb.tos, ip_p.IP_PROTO_TCP, netif);
    return err;
}

// Send a TCP RESET packet (empty segment with RST flag set) either to
// abort a connection or to show that there is no matching local connection
// for a received segment.
//
// Called by tcp_abort() (to abort a local connection), tcp_input() (if no
// matching local pcb was found), tcp_listen_input() (if incoming segment
// has ACK flag set) and tcp_process() (received segment in the wrong state)
//
// Since a RST segment is in most cases not sent for an active connection,
// tcp_rst() has a number of arguments that are taken from a tcp_pcb for
// most other segment output functions.
//
// @param seqno the sequence number to use for the outgoing segment
// @param ackno the acknowledge number to use for the outgoing segment
// @param local_ip the local IP address to send the segment from
// @param remote_ip the remote IP address to send the segment to
// @param local_port the local TCP port to send the segment from
// @param remote_port the remote TCP port to send the segment to
pub fn tcp_rst(seqno: u32, ackno: u32, local_ip: *const ip_addr_z.ip_addr_t, remote_ip: *const ip_addr_z.ip_addr_t, local_port: u16, remote_port: u16) void {
    const p = pbuf_z.pbuf_alloc(pbuf_z.PBUF_IP, TCP_HLEN, pbuf_z.PBUF_RAM) orelse {
        return;
    };
    arch_z.LWIP_ASSERT("check that first pbuf can hold struct tcp_hdr", (p.len >= @sizeOf(tcp_p.tcp_hdr)), @src());

    const tcphdr: *tcp_p.tcp_hdr = @ptrCast(p.payload);
    tcphdr.src = def_z.lwip_htons(local_port);
    tcphdr.dest = def_z.lwip_htons(remote_port);
    tcphdr.seqno = def_z.lwip_htonl(seqno);
    tcphdr.ackno = def_z.lwip_htonl(ackno);
    tcp_p.TCPH_HDRLEN_FLAGS_SET(tcphdr, TCP_HLEN / 4, TCP_RST | TCP_ACK);
    tcphdr.wnd = def_z.PP_HTONS(opt_z.TCP_WND);
    tcphdr.chksum = 0;
    tcphdr.urgp = 0;

    const netif = ip_z.ip_route(local_ip, remote_ip);
    if (netif != null) {
        {
            tcphdr.chksum = inet_chksum_z.ip_chksum_pseudo(p, ip_p.IP_PROTO_TCP, p.tot_len, local_ip, remote_ip);
        }
        // Send output with hardcoded TTL/HL since we have no access to the pcb
        _ = ip_z.ip_output_if(p, local_ip, remote_ip, opt_z.TCP_TTL, 0, ip_p.IP_PROTO_TCP, netif.?);
    }
    _ = pbuf_z.pbuf_free(p);
}

// Requeue all unacked segments for retransmission
//
// Called by tcp_slowtmr() for slow retransmission.
//
// @param pcb the tcp_pcb for which to re-enqueue all unacked segments
pub fn tcp_rexmit_rto(pcb: *tcp_pcb) void {
    if (pcb.unacked == null) {
        return;
    }

    // Move all unacked segments to the head of the unsent queue
    var seg = pcb.unacked.?;
    while (seg.next != null) : (seg = seg.next.?) {}
    // concatenate unsent queue after unacked queue
    seg.next = pcb.unsent;
    // unsent queue is the concatenated queue (of unacked, unsent)
    pcb.unsent = pcb.unacked;
    // unacked queue is now empty
    pcb.unacked = null;

    // increment number of retransmissions
    if (pcb.nrtx < 0xFF) {
        pcb.nrtx += 1;
    }

    // Don't take any RTT measurements after retransmitting.
    pcb.rttest = 0;

    // Do the actual retransmission
    _ = tcp_output(pcb);
}

// Requeue the first unacked segment for retransmission
//
// Called by tcp_receive() for fast retransmit.
//
// @param pcb the tcp_pcb for which to retransmit the first unacked segment
pub fn tcp_rexmit(pcb: *tcp_pcb) void {
    if (pcb.unacked == null) {
        return;
    }

    // Move the first unacked segment to the unsent queue
    // Keep the unsent queue sorted.
    const seg = pcb.unacked.?;
    pcb.unacked = seg.next;

    var cur_seg: *?*tcp_seg = &pcb.unsent;
    while (cur_seg.* != null and
        tcp_z.TCP_SEQ_LT(def_z.lwip_ntohl(cur_seg.*.?.tcphdr.seqno), def_z.lwip_ntohl(seg.tcphdr.seqno)))
    {
        cur_seg = &cur_seg.*.?.next;
    }
    seg.next = cur_seg.*;
    cur_seg.* = seg;
    if (seg.next == null) {
        // the retransmitted segment is last in unsent, so reset unsent_oversize
        pcb.unsent_oversize = 0;
    }

    if (pcb.nrtx < 0xFF) {
        pcb.nrtx += 1;
    }

    // Don't take any rtt measurements after retransmitting.
    pcb.rttest = 0;

    // Do the actual retransmission.
    // No need to call tcp_output: we are always called from tcp_input()
    // and thus tcp_output directly returns.
}

// Handle retransmission after three dupacks received
//
// @param pcb the tcp_pcb for which to retransmit the first unacked segment
pub fn tcp_rexmit_fast(pcb: *tcp_pcb) void {
    if (pcb.unacked != null and (pcb.flags & tcp_z.TF_INFR) == 0) {
        // This is fast retransmit. Retransmit the first unacked segment.
        tcp_rexmit(pcb);

        // Set ssthresh to half of the minimum of the current
        // cwnd and the advertised window
        pcb.ssthresh = @min(pcb.cwnd, pcb.snd_wnd) / 2;

        // The minimum value for ssthresh should be 2 MSS
        if (pcb.ssthresh < (2 * @as(u32, pcb.mss))) {
            pcb.ssthresh = 2 * pcb.mss;
        }

        pcb.cwnd = pcb.ssthresh + 3 * pcb.mss;
        pcb.flags |= tcp_z.TF_INFR;

        // Reset the retransmission timer to prevent immediate rto retransmissions
        pcb.rtime = 0;
    }
}

// Send keepalive packets to keep a connection active although
// no data is sent over it.
//
// Called by tcp_slowtmr()
//
// @param pcb the tcp_pcb for which to send a keepalive packet
pub fn tcp_keepalive(pcb: *tcp_pcb) err_t {
    var err: err_t = undefined;

    const p = tcp_output_alloc_header(pcb, 0, 0, def_z.lwip_htonl(pcb.snd_nxt -% 1)) orelse {
        return err_z.ERR_MEM;
    };
    const netif = ip_z.ip_route(&pcb.local_ip, &pcb.remote_ip);
    if (netif == null) {
        err = err_z.ERR_RTE;
    } else {
        {
            const tcphdr: *tcp_p.tcp_hdr = @ptrCast(p.payload);
            tcphdr.chksum = inet_chksum_z.ip_chksum_pseudo(p, ip_p.IP_PROTO_TCP, p.tot_len, &pcb.local_ip, &pcb.remote_ip);
        }

        // Send output to IP
        err = ip_z.ip_output_if(p, &pcb.local_ip, &pcb.remote_ip, pcb.ttl, 0, ip_p.IP_PROTO_TCP, netif.?);
    }
    _ = pbuf_z.pbuf_free(p);

    return err;
}

// Send persist timer zero-window probes to keep a connection active
// when a window update is lost.
//
// Called by tcp_slowtmr()
//
// @param pcb the tcp_pcb for which to send a zero-window probe packet
pub fn tcp_zero_window_probe(pcb: *tcp_pcb) err_t {
    var err: err_t = undefined;
    var len: u16 = undefined;
    var is_fin: bool = undefined;
    var snd_nxt: u32 = undefined;

    var seg = pcb.unacked;

    if (seg == null) {
        seg = pcb.unsent;
    }
    if (seg == null) {
        // nothing to send, zero window probe not needed
        return err_z.ERR_OK;
    }

    is_fin = ((tcp_p.TCPH_FLAGS(seg.?.tcphdr) & TCP_FIN) != 0) and (seg.?.len == 0);
    // we want to send one seqno: either FIN or data (no options)
    len = if (is_fin) 0 else 1;

    const p = tcp_output_alloc_header(pcb, 0, len, seg.?.tcphdr.seqno) orelse {
        return err_z.ERR_MEM;
    };
    const tcphdr: *tcp_p.tcp_hdr = @ptrCast(p.payload);

    if (is_fin) {
        // FIN segment, no data
        tcp_p.TCPH_FLAGS_SET(tcphdr, TCP_ACK | TCP_FIN);
    } else {
        // Data segment, copy in one byte from the head of the unacked queue
        const d = p.payload + TCP_HLEN;
        // Depending on whether the segment has already been sent (unacked) or not
        // (unsent), seg->p->payload points to the IP header or TCP header.
        // Ensure we copy the first TCP data byte:
        _ = pbuf_z.pbuf_copy_partial(seg.?.p, d, 1, seg.?.p.?.tot_len - seg.?.len);
    }

    // The byte may be acknowledged without the window being opened.
    snd_nxt = def_z.lwip_ntohl(seg.?.tcphdr.seqno) +% 1;
    if (tcp_z.TCP_SEQ_LT(pcb.snd_nxt, snd_nxt)) {
        pcb.snd_nxt = snd_nxt;
    }

    const netif = ip_z.ip_route(&pcb.local_ip, &pcb.remote_ip);
    if (netif == null) {
        err = err_z.ERR_RTE;
    } else {
        {
            tcphdr.chksum = inet_chksum_z.ip_chksum_pseudo(p, ip_p.IP_PROTO_TCP, p.tot_len, &pcb.local_ip, &pcb.remote_ip);
        }

        // Send output to IP
        err = ip_z.ip_output_if(p, &pcb.local_ip, &pcb.remote_ip, pcb.ttl, 0, ip_p.IP_PROTO_TCP, netif.?);
    }

    _ = pbuf_z.pbuf_free(p);

    return err;
}
