// Transmission Control Protocol, incoming traffic
//
// The input processing functions of the TCP layer.
//
// These functions are generally called in the order (ip_input() ->)
// tcp_input() -> * tcp_process() -> tcp_receive() (-> application).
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
const tcp_out_z = @import("tcp_out.zig");
const ip_p = @import("../prot/ip.zig");
const tcp_p = @import("../prot/tcp.zig");

const err_t = err_z.err_t;
const tcp_pcb = tcp_z.tcp_pcb;
const tcp_pcb_listen = tcp_z.tcp_pcb_listen;
const tcp_seg = tcp_z.tcp_seg;
const SYN_SENT = tcp_z.SYN_SENT;
const SYN_RCVD = tcp_z.SYN_RCVD;
const ESTABLISHED = tcp_z.ESTABLISHED;
const FIN_WAIT_1 = tcp_z.FIN_WAIT_1;
const FIN_WAIT_2 = tcp_z.FIN_WAIT_2;
const CLOSE_WAIT = tcp_z.CLOSE_WAIT;
const CLOSING = tcp_z.CLOSING;
const LAST_ACK = tcp_z.LAST_ACK;
const TIME_WAIT = tcp_z.TIME_WAIT;
const CLOSED = tcp_z.CLOSED;
const LISTEN = tcp_z.LISTEN;
const TCP_FIN = tcp_p.TCP_FIN;
const TCP_SYN = tcp_p.TCP_SYN;
const TCP_RST = tcp_p.TCP_RST;
const TCP_PSH = tcp_p.TCP_PSH;
const TCP_ACK = tcp_p.TCP_ACK;
const TCP_HLEN = tcp_p.TCP_HLEN;

// Initial CWND calculation as defined RFC 2581
fn LWIP_TCP_CALC_INITIAL_CWND(mss: u16) u16 {
    return @intCast(@min(4 * @as(u32, mss), @max(2 * @as(u32, mss), 4380)));
}

// These variables are global to all functions involved in the input
// processing of TCP segments. They are set by the tcp_input()
// function.
var inseg: tcp_seg = undefined;
var tcphdr: *tcp_p.tcp_hdr = undefined;
var tcphdr_optlen: u16 = undefined;
var tcphdr_opt1len: u16 = undefined;
var tcphdr_opt2: ?[*]u8 = undefined;
var tcp_optidx: u16 = undefined;
var seqno: u32 = undefined;
var ackno: u32 = undefined;
var recv_acked: tcp_z.tcpwnd_size_t = undefined;
var tcplen: u16 = undefined;
var flags: u8 = undefined;

var recv_flags: u8 = undefined;
var recv_data: ?*pbuf_z.pbuf = undefined;

pub var tcp_input_pcb: ?*tcp_pcb = null;

// The initial input processing of TCP. It verifies the TCP header, demultiplexes
// the segment between the PCBs and passes it on to tcp_process(), which implements
// the TCP finite state machine. This function is called by the IP layer (in
// ip_input()).
//
// @param p received TCP segment to process (p->payload pointing to the TCP header)
// @param inp network interface on which this segment was received
pub fn tcp_input(p: *pbuf_z.pbuf, inp: *netif_z.netif) void {
    var pcb: ?*tcp_pcb = undefined;
    var prev: ?*tcp_pcb = undefined;
    var lpcb: ?*tcp_pcb_listen = undefined;
    var lpcb_prev: ?*tcp_pcb = null;
    var lpcb_any: ?*tcp_pcb_listen = null;
    var hdrlen_bytes: u8 = undefined;
    var err: err_t = undefined;

    _ = inp;

    dropped: {
        tcphdr = @ptrCast(p.payload);

        // Check that TCP header fits in payload
        if (p.len < TCP_HLEN) {
            // drop short packets
            break :dropped;
        }

        // Don't even process incoming broadcasts/multicasts.
        if (ip_addr_z.ip_addr_isbroadcast(ip_z.ip_current_dest_addr(), ip_z.ip_current_netif().?) or
            ip_addr_z.ip_addr_ismulticast(ip_z.ip_current_dest_addr()))
        {
            break :dropped;
        }

        {
            // Verify TCP checksum.
            const chksum: u16 = inet_chksum_z.ip_chksum_pseudo(p, ip_p.IP_PROTO_TCP, p.tot_len, ip_z.ip_current_src_addr(), ip_z.ip_current_dest_addr());
            if (chksum != 0) {
                break :dropped;
            }
        }

        // sanity-check header length
        hdrlen_bytes = @intCast(@as(u16, tcp_p.TCPH_HDRLEN(tcphdr)) * 4);
        if ((hdrlen_bytes < TCP_HLEN) or (hdrlen_bytes > p.tot_len)) {
            break :dropped;
        }

        // Move the payload pointer in the pbuf so that it points to the
        // TCP data instead of the TCP header.
        tcphdr_optlen = hdrlen_bytes - TCP_HLEN;
        tcphdr_opt2 = null;
        if (p.len >= hdrlen_bytes) {
            // all options are in the first pbuf
            tcphdr_opt1len = tcphdr_optlen;
            _ = pbuf_z.pbuf_header(p, -@as(i16, hdrlen_bytes)); // cannot fail
        } else {
            var opt2len: u16 = undefined;
            // TCP header fits into first pbuf, options don't - data is in the next pbuf
            // there must be a next pbuf, due to hdrlen_bytes sanity check above
            arch_z.LWIP_ASSERT("p->next != NULL", p.next != null, @src());

            // advance over the TCP header (cannot fail)
            _ = pbuf_z.pbuf_header(p, -TCP_HLEN);

            // determine how long the first and second parts of the options are
            tcphdr_opt1len = p.len;
            opt2len = tcphdr_optlen - tcphdr_opt1len;

            // options continue in the next pbuf: set p to zero length and hide the
            // options in the next pbuf (adjusting p->tot_len)
            _ = pbuf_z.pbuf_header(p, -@as(i16, @intCast(tcphdr_opt1len)));

            // check that the options fit in the second pbuf
            if (opt2len > p.next.?.len) {
                // drop short packets
                break :dropped;
            }

            // remember the pointer to the second part of the options
            tcphdr_opt2 = p.next.?.payload;

            // advance p->next to point after the options, and manually
            // adjust p->tot_len to keep it consistent with the changed p->next
            _ = pbuf_z.pbuf_header(p.next, -@as(i16, @intCast(opt2len)));
            p.tot_len -= opt2len;

            arch_z.LWIP_ASSERT("p->len == 0", p.len == 0, @src());
            arch_z.LWIP_ASSERT("p->tot_len == p->next->tot_len", p.tot_len == p.next.?.tot_len, @src());
        }

        // Convert fields in TCP header to host byte order.
        tcphdr.src = def_z.lwip_ntohs(tcphdr.src);
        tcphdr.dest = def_z.lwip_ntohs(tcphdr.dest);
        tcphdr.seqno = def_z.lwip_ntohl(tcphdr.seqno);
        seqno = tcphdr.seqno;
        tcphdr.ackno = def_z.lwip_ntohl(tcphdr.ackno);
        ackno = tcphdr.ackno;
        tcphdr.wnd = def_z.lwip_ntohs(tcphdr.wnd);

        flags = @truncate(tcp_p.TCPH_FLAGS(tcphdr));
        tcplen = p.tot_len +% (if ((flags & (TCP_FIN | TCP_SYN)) != 0) @as(u16, 1) else @as(u16, 0));

        // Demultiplex an incoming segment. First, we check if it is destined
        // for an active connection.
        prev = null;

        pcb = tcp_z.tcp_active_pcbs;
        while (pcb != null) : (pcb = pcb.?.next) {
            arch_z.LWIP_ASSERT("tcp_input: active pcb->state != CLOSED", pcb.?.state != CLOSED, @src());
            arch_z.LWIP_ASSERT("tcp_input: active pcb->state != TIME-WAIT", pcb.?.state != TIME_WAIT, @src());
            arch_z.LWIP_ASSERT("tcp_input: active pcb->state != LISTEN", pcb.?.state != LISTEN, @src());
            if (pcb.?.remote_port == tcphdr.src and
                pcb.?.local_port == tcphdr.dest and
                ip_addr_z.ip_addr_cmp(&pcb.?.remote_ip, ip_z.ip_current_src_addr()) and
                ip_addr_z.ip_addr_cmp(&pcb.?.local_ip, ip_z.ip_current_dest_addr()))
            {
                // Move this PCB to the front of the list so that subsequent
                // lookups will be faster (we exploit locality in TCP segment
                // arrivals).
                arch_z.LWIP_ASSERT("tcp_input: pcb->next != pcb (before cache)", pcb.?.next != pcb, @src());
                if (prev != null) {
                    prev.?.next = pcb.?.next;
                    pcb.?.next = tcp_z.tcp_active_pcbs;
                    tcp_z.tcp_active_pcbs = pcb;
                } else {}
                arch_z.LWIP_ASSERT("tcp_input: pcb->next != pcb (after cache)", pcb.?.next != pcb, @src());
                break;
            }
            prev = pcb;
        }

        if (pcb == null) {
            // If it did not go to an active connection, we check the connections
            // in the TIME-WAIT state.
            pcb = tcp_z.tcp_tw_pcbs;
            while (pcb != null) : (pcb = pcb.?.next) {
                arch_z.LWIP_ASSERT("tcp_input: TIME-WAIT pcb->state == TIME-WAIT", pcb.?.state == TIME_WAIT, @src());
                if (pcb.?.remote_port == tcphdr.src and
                    pcb.?.local_port == tcphdr.dest and
                    ip_addr_z.ip_addr_cmp(&pcb.?.remote_ip, ip_z.ip_current_src_addr()) and
                    ip_addr_z.ip_addr_cmp(&pcb.?.local_ip, ip_z.ip_current_dest_addr()))
                {
                    // We don't really care enough to move this PCB to the front
                    // of the list since we are not very likely to receive that
                    // many segments for connections in TIME-WAIT.
                    tcp_timewait_input(pcb.?);
                    _ = pbuf_z.pbuf_free(p);
                    return;
                }
            }

            // Finally, if we still did not get a match, we check all PCBs that
            // are LISTENing for incoming connections.
            prev = null;
            lpcb = tcp_z.tcp_listen_pcbs.listen_pcbs;
            while (lpcb != null) : (lpcb = lpcb.?.next) {
                if (lpcb.?.local_port == tcphdr.dest) {
                    if (ip_addr_z.IP_IS_ANY_TYPE_VAL(lpcb.?.local_ip)) {
                        // found an ANY TYPE (IPv4/IPv6) match
                        lpcb_any = lpcb;
                        lpcb_prev = prev;
                    } else if (ip_addr_z.IP_ADDR_PCB_VERSION_MATCH_EXACT(lpcb.?, ip_z.ip_current_dest_addr())) {
                        if (ip_addr_z.ip_addr_cmp(&lpcb.?.local_ip, ip_z.ip_current_dest_addr())) {
                            // found an exact match
                            break;
                        } else if (ip_addr_z.ip_addr_isany(&lpcb.?.local_ip)) {
                            // found an ANY-match
                            lpcb_any = lpcb;
                            lpcb_prev = prev;
                        }
                    }
                }
                prev = lpcb;
            }
            // first try specific local IP
            if (lpcb == null) {
                // only pass to ANY if no specific local IP has been found
                lpcb = lpcb_any;
                prev = lpcb_prev;
            }
            if (lpcb != null) {
                // Move this PCB to the front of the list so that subsequent
                // lookups will be faster (we exploit locality in TCP segment
                // arrivals).
                if (prev != null) {
                    prev.?.next = lpcb.?.next;
                    // our successor is the remainder of the listening list
                    lpcb.?.next = tcp_z.tcp_listen_pcbs.listen_pcbs;
                    // put this listening pcb at the head of the listening list
                    tcp_z.tcp_listen_pcbs.listen_pcbs = lpcb;
                } else {}

                tcp_listen_input(lpcb.?);
                _ = pbuf_z.pbuf_free(p);
                return;
            }
        }

        if (pcb != null) {
            // The incoming segment belongs to a connection.

            // Set up a tcp_seg structure.
            inseg.next = null;
            inseg.len = p.tot_len;
            inseg.p = p;
            inseg.tcphdr = tcphdr;

            recv_data = null;
            recv_flags = 0;
            recv_acked = 0;

            if ((flags & TCP_PSH) != 0) {
                p.flags |= pbuf_z.PBUF_FLAG_PUSH;
            }

            aborted: {
                // If there is data which was previously "refused" by upper layer
                if (pcb.?.refused_data != null) {
                    if ((tcp_z.tcp_process_refused_data(pcb.?) == err_z.ERR_ABRT) or
                        ((pcb.?.refused_data != null) and (tcplen > 0)))
                    {
                        // pcb has been aborted or refused data is still refused and the new
                        // segment contains data
                        if (pcb.?.rcv_ann_wnd == 0) {
                            // this is a zero-window probe, we respond to it with current RCV.NXT
                            // and drop the data segment
                            _ = tcp_out_z.tcp_send_empty_ack(pcb.?);
                        }
                        break :aborted;
                    }
                }
                tcp_input_pcb = pcb;
                err = tcp_process(pcb.?);
                // A return value of ERR_ABRT means that tcp_abort() was called
                // and that the pcb has been freed. If so, we don't do anything.
                if (err != err_z.ERR_ABRT) {
                    if ((recv_flags & tcp_z.TF_RESET) != 0) {
                        // TF_RESET means that the connection was reset by the other
                        // end. We then call the error callback to inform the
                        // application that the connection is dead before we
                        // deallocate the PCB.
                        tcp_z.TCP_EVENT_ERR(pcb.?.state, pcb.?.errf, pcb.?.callback_arg, err_z.ERR_RST);
                        tcp_z.tcp_pcb_remove(&tcp_z.tcp_active_pcbs, pcb.?);
                        memp_z.memp_free(memp_z.MEMP_TCP_PCB, pcb);
                    } else {
                        err = err_z.ERR_OK;
                        // If the application has registered a "sent" function to be
                        // called when new send buffer space is available, we call it
                        // now.
                        if (recv_acked > 0) {
                            var acked16: u16 = undefined;
                            {
                                acked16 = recv_acked;
                                err = tcp_z.TCP_EVENT_SENT(pcb.?, acked16);
                                if (err == err_z.ERR_ABRT) {
                                    break :aborted;
                                }
                            }
                            recv_acked = 0;
                        }
                        if ((recv_flags & tcp_z.TF_CLOSED) != 0) {
                            // The connection has been closed and we will deallocate the
                            // PCB.
                            if ((pcb.?.flags & tcp_z.TF_RXCLOSED) == 0) {
                                // Connection closed although the application has only shut down the
                                // tx side: call the PCB's err callback and indicate the closure to
                                // ensure the application doesn't continue using the PCB.
                                tcp_z.TCP_EVENT_ERR(pcb.?.state, pcb.?.errf, pcb.?.callback_arg, err_z.ERR_CLSD);
                            }
                            tcp_z.tcp_pcb_remove(&tcp_z.tcp_active_pcbs, pcb.?);
                            memp_z.memp_free(memp_z.MEMP_TCP_PCB, pcb);
                            break :aborted;
                        }
                        if (recv_data != null) {
                            arch_z.LWIP_ASSERT("pcb->refused_data == NULL", pcb.?.refused_data == null, @src());
                            if ((pcb.?.flags & tcp_z.TF_RXCLOSED) != 0) {
                                // received data although already closed -> abort (send RST) to
                                // notify the remote host that not all data has been processed
                                _ = pbuf_z.pbuf_free(recv_data);
                                tcp_z.tcp_abort(pcb.?);
                                break :aborted;
                            }

                            // Notify application that data has been received.
                            err = tcp_z.TCP_EVENT_RECV(pcb.?, recv_data, err_z.ERR_OK);
                            if (err == err_z.ERR_ABRT) {
                                break :aborted;
                            }

                            // If the upper layer can't receive this data, store it
                            if (err != err_z.ERR_OK) {
                                pcb.?.refused_data = recv_data;
                            }
                        }

                        // If a FIN segment was received, we call the callback
                        // function with a NULL buffer to indicate EOF.
                        if ((recv_flags & tcp_z.TF_GOT_FIN) != 0) {
                            if (pcb.?.refused_data != null) {
                                // Delay this if we have refused data.
                                pcb.?.refused_data.?.flags |= pbuf_z.PBUF_FLAG_TCP_FIN;
                            } else {
                                // correct rcv_wnd as the application won't call tcp_recved()
                                // for the FIN's seqno
                                if (pcb.?.rcv_wnd != tcp_z.TCP_WND_MAX(pcb.?)) {
                                    pcb.?.rcv_wnd += 1;
                                }
                                err = tcp_z.TCP_EVENT_CLOSED(pcb.?);
                                if (err == err_z.ERR_ABRT) {
                                    break :aborted;
                                }
                            }
                        }

                        tcp_input_pcb = null;
                        // Try to send something out.
                        _ = tcp_out_z.tcp_output(pcb.?);
                    }
                }
            }
            // Jump target if pcb has been aborted in a callback (by calling tcp_abort()).
            // Below this line, 'pcb' may not be dereferenced!
            tcp_input_pcb = null;
            recv_data = null;

            // give up our reference to inseg.p
            if (inseg.p != null) {
                _ = pbuf_z.pbuf_free(inseg.p);
                inseg.p = null;
            }
        } else {
            // If no matching PCB was found, send a TCP RST (reset) to the
            // sender.
            if ((tcp_p.TCPH_FLAGS(tcphdr) & TCP_RST) == 0) {
                tcp_out_z.tcp_rst(ackno, seqno +% tcplen, ip_z.ip_current_dest_addr(), ip_z.ip_current_src_addr(), tcphdr.dest, tcphdr.src);
            }
            _ = pbuf_z.pbuf_free(p);
        }

        return;
    }
    // dropped:
    _ = pbuf_z.pbuf_free(p);
}

// Called by tcp_input() when a segment arrives for a listening
// connection (from tcp_input()).
//
// @param pcb the tcp_pcb_listen for which a segment arrived
//
// @note the segment which arrived is saved in global variables, therefore only the pcb
//       involved is passed as a parameter to this function
// ZDOS: whether a listener (by callback_arg) has a full queue
pub var listen_full: ?*const fn (arg: ?*anyopaque) bool = null;

fn tcp_listen_input(pcb: *tcp_pcb_listen) void {
    var iss: u32 = undefined;
    var rc: err_t = undefined;

    if ((flags & TCP_RST) != 0) {
        // An incoming RST should be ignored. Return.
        return;
    }

    // In the LISTEN state, we check for incoming SYN segments,
    // creates a new PCB, and responds with a SYN|ACK.
    if ((flags & TCP_ACK) != 0) {
        // For incoming segments with the ACK flag set, respond with a
        // RST.
        tcp_out_z.tcp_rst(ackno, seqno +% tcplen, ip_z.ip_current_dest_addr(), ip_z.ip_current_src_addr(), tcphdr.dest, tcphdr.src);
    } else if ((flags & TCP_SYN) != 0) {
        const npcb = tcp_z.tcp_alloc(pcb.prio) orelse {
            // If a new PCB could not be created (probably due to lack of memory),
            // we don't do anything, but rely on the sender will retransmit the
            // SYN at a time when we have more memory available.
            _ = tcp_z.TCP_EVENT_ACCEPT(pcb, null, pcb.callback_arg, err_z.ERR_MEM); // err not useful here
            return;
        };
        // Set up the new PCB.
        ip_addr_z.ip_addr_copy(&npcb.local_ip, ip_z.ip_current_dest_addr().*);
        ip_addr_z.ip_addr_copy(&npcb.remote_ip, ip_z.ip_current_src_addr().*);
        npcb.local_port = pcb.local_port;
        npcb.remote_port = tcphdr.src;
        npcb.state = SYN_RCVD;
        npcb.rcv_nxt = seqno +% 1;
        npcb.rcv_ann_right_edge = npcb.rcv_nxt;
        iss = tcp_z.tcp_next_iss(npcb);
        npcb.snd_wl2 = iss;
        npcb.snd_nxt = iss;
        npcb.lastack = iss;
        npcb.snd_lbb = iss;
        npcb.snd_wl1 = seqno -% 1; // initialise to seqno-1 to force window update
        npcb.callback_arg = pcb.callback_arg;
        npcb.listener = pcb;
        // inherit socket options
        npcb.so_options = pcb.so_options & ip_z.SOF_INHERITED;
        // Register the new PCB so that we can begin receiving segments
        // for it.
        tcp_z.TCP_REG_ACTIVE(npcb);

        // Parse any options in the SYN.
        tcp_parseopt(npcb);
        npcb.snd_wnd = tcphdr.wnd;
        npcb.snd_wnd_max = npcb.snd_wnd;

        npcb.mss = tcp_z.tcp_eff_send_mss(npcb.mss, &npcb.local_ip, &npcb.remote_ip);

        // Send a SYN|ACK together with the MSS option.
        rc = tcp_out_z.tcp_enqueue_flags(npcb, TCP_SYN | TCP_ACK);
        if (rc != err_z.ERR_OK) {
            tcp_z.tcp_abandon(npcb, 0);
            return;
        }
        _ = tcp_out_z.tcp_output(npcb);
    }
    return;
}

// Called by tcp_input() when a segment arrives for a connection in
// TIME_WAIT.
//
// @param pcb the tcp_pcb for which a segment arrived
//
// @note the segment which arrived is saved in global variables, therefore only the pcb
//       involved is passed as a parameter to this function
fn tcp_timewait_input(pcb: *tcp_pcb) void {
    // RFC 1337: in TIME_WAIT, ignore RST and ACK FINs + any 'acceptable' segments
    // RFC 793 3.9 Event Processing - Segment Arrives:
    // - first check sequence number - we skip that one in TIME_WAIT (always
    //   acceptable since we only send ACKs)
    // - second check the RST bit (... return)
    if ((flags & TCP_RST) != 0) {
        return;
    }
    // - fourth, check the SYN bit,
    if ((flags & TCP_SYN) != 0) {
        // If an incoming segment is not acceptable, an acknowledgment
        // should be sent in reply
        if (tcp_z.TCP_SEQ_BETWEEN(seqno, pcb.rcv_nxt, pcb.rcv_nxt +% pcb.rcv_wnd)) {
            // If the SYN is in the window it is an error, send a reset
            tcp_out_z.tcp_rst(ackno, seqno +% tcplen, ip_z.ip_current_dest_addr(), ip_z.ip_current_src_addr(), tcphdr.dest, tcphdr.src);
            return;
        }
    } else if ((flags & TCP_FIN) != 0) {
        // - eighth, check the FIN bit: Remain in the TIME-WAIT state.
        //   Restart the 2 MSL time-wait timeout.
        pcb.tmr = tcp_z.tcp_ticks;
    }

    if ((tcplen > 0)) {
        // Acknowledge data, FIN or out-of-window SYN
        pcb.flags |= tcp_z.TF_ACK_NOW;
        _ = tcp_out_z.tcp_output(pcb);
    }
    return;
}

// Implements the TCP state machine. Called by tcp_input. In some
// states tcp_receive() is called to receive data. The tcp_seg
// argument will be freed by the caller (tcp_input()) unless the
// recv_data pointer in the pcb is set.
//
// @param pcb the tcp_pcb for which a segment arrived
//
// @note the segment which arrived is saved in global variables, therefore only the pcb
//       involved is passed as a parameter to this function
fn tcp_process(pcb: *tcp_pcb) err_t {
    var rseg: ?*tcp_seg = undefined;
    var acceptable: u8 = 0;
    var err: err_t = undefined;

    err = err_z.ERR_OK;

    // Process incoming RST segments.
    if ((flags & TCP_RST) != 0) {
        // First, determine if the reset is acceptable.
        if (pcb.state == SYN_SENT) {
            // "In the SYN-SENT state (a RST received in response to an initial SYN),
            //   the RST is acceptable if the ACK field acknowledges the SYN."
            if (ackno == pcb.snd_nxt) {
                acceptable = 1;
            }
        } else {
            // "In all states except SYN-SENT, all reset (RST) segments are validated
            //   by checking their SEQ-fields."
            if (seqno == pcb.rcv_nxt) {
                acceptable = 1;
            } else if (tcp_z.TCP_SEQ_BETWEEN(seqno, pcb.rcv_nxt, pcb.rcv_nxt +% pcb.rcv_wnd)) {
                // If the sequence number is inside the window, we only send an ACK
                // and wait for a re-send with matching sequence number.
                // This violates RFC 793, but is required to protection against
                // CVE-2004-0230 (RST spoofing attack).
                tcp_z.tcp_ack_now(pcb);
            }
        }

        if (acceptable != 0) {
            arch_z.LWIP_ASSERT("tcp_input: pcb->state != CLOSED", pcb.state != CLOSED, @src());
            recv_flags |= tcp_z.TF_RESET;
            pcb.flags &= ~@as(u8, tcp_z.TF_ACK_DELAY);
            return err_z.ERR_RST;
        } else {
            return err_z.ERR_OK;
        }
    }

    if ((flags & TCP_SYN) != 0 and (pcb.state != SYN_SENT and pcb.state != SYN_RCVD)) {
        // Cope with new connection attempt after remote end crashed
        tcp_z.tcp_ack_now(pcb);
        return err_z.ERR_OK;
    }

    if ((pcb.flags & tcp_z.TF_RXCLOSED) == 0) {
        // Update the PCB (in)activity timer unless rx is closed (see tcp_shutdown)
        pcb.tmr = tcp_z.tcp_ticks;
    }
    pcb.keep_cnt_sent = 0;

    tcp_parseopt(pcb);

    // Do different things depending on the TCP state.
    switch (pcb.state) {
        SYN_SENT => {
            // received SYN ACK with expected sequence number?
            if ((flags & TCP_ACK) != 0 and (flags & TCP_SYN) != 0 and
                (ackno == pcb.lastack +% 1))
            {
                pcb.rcv_nxt = seqno +% 1;
                pcb.rcv_ann_right_edge = pcb.rcv_nxt;
                pcb.lastack = ackno;
                pcb.snd_wnd = tcphdr.wnd;
                pcb.snd_wnd_max = pcb.snd_wnd;
                pcb.snd_wl1 = seqno -% 1; // initialise to seqno - 1 to force window update
                pcb.state = ESTABLISHED;

                pcb.mss = tcp_z.tcp_eff_send_mss(pcb.mss, &pcb.local_ip, &pcb.remote_ip);

                pcb.cwnd = LWIP_TCP_CALC_INITIAL_CWND(pcb.mss);
                arch_z.LWIP_ASSERT("pcb->snd_queuelen > 0", (pcb.snd_queuelen > 0), @src());
                pcb.snd_queuelen -= 1;
                rseg = pcb.unacked;
                if (rseg == null) {
                    // might happen if tcp_output fails in tcp_rexmit_rto()
                    // in which case the segment is on the unsent list
                    rseg = pcb.unsent;
                    arch_z.LWIP_ASSERT("no segment to free", rseg != null, @src());
                    pcb.unsent = rseg.?.next;
                } else {
                    pcb.unacked = rseg.?.next;
                }
                tcp_z.tcp_seg_free(rseg);

                // If there's nothing left to acknowledge, stop the retransmit
                // timer, otherwise reset it to start again
                if (pcb.unacked == null) {
                    pcb.rtime = -1;
                } else {
                    pcb.rtime = 0;
                    pcb.nrtx = 0;
                }

                // Call the user specified function to call when successfully
                // connected.
                err = tcp_z.TCP_EVENT_CONNECTED(pcb, err_z.ERR_OK);
                if (err == err_z.ERR_ABRT) {
                    return err_z.ERR_ABRT;
                }
                tcp_z.tcp_ack_now(pcb);
            }
            // received ACK? possibly a half-open connection
            else if ((flags & TCP_ACK) != 0) {
                // send a RST to bring the other side in a non-synchronized state.
                tcp_out_z.tcp_rst(ackno, seqno +% tcplen, ip_z.ip_current_dest_addr(), ip_z.ip_current_src_addr(), tcphdr.dest, tcphdr.src);
                // Resend SYN immediately (don't wait for rto timeout) to establish
                // connection faster, but do not send more SYNs than we otherwise would
                // have, or we might get caught in a loop on loopback interfaces.
                if (pcb.nrtx < opt_z.TCP_SYNMAXRTX) {
                    pcb.rtime = 0;
                    tcp_out_z.tcp_rexmit_rto(pcb);
                }
            }
        },
        SYN_RCVD => {
            if ((flags & TCP_ACK) != 0) {
                // expected ACK number?
                if (tcp_z.TCP_SEQ_BETWEEN(ackno, pcb.lastack +% 1, pcb.snd_nxt)) {
                    // ZDOS: full listener queue: ignore the ACK;
                    // SYN-ACK and ACK are resent (as Linux does):
                    if (pcb.listener) |l| if (listen_full) |full| if (full(l.callback_arg)) return err_z.ERR_OK;
                    pcb.state = ESTABLISHED;
                    if (pcb.listener == null) {
                        // listen pcb might be closed by now
                        err = err_z.ERR_VAL;
                    } else {
                        arch_z.LWIP_ASSERT("pcb->listener->accept != NULL", pcb.listener.?.accept != null, @src());
                        // Call the accept function.
                        err = tcp_z.TCP_EVENT_ACCEPT(pcb.listener.?, pcb, pcb.callback_arg, err_z.ERR_OK);
                    }
                    if (err != err_z.ERR_OK) {
                        // If the accept function returns with an error, we abort
                        // the connection.
                        // Already aborted?
                        if (err != err_z.ERR_ABRT) {
                            tcp_z.tcp_abort(pcb);
                        }
                        return err_z.ERR_ABRT;
                    }
                    // If there was any data contained within this ACK,
                    // we'd better pass it on to the application as well.
                    tcp_receive(pcb);

                    // Prevent ACK for SYN to generate a sent event
                    if (recv_acked != 0) {
                        recv_acked -= 1;
                    }

                    pcb.cwnd = LWIP_TCP_CALC_INITIAL_CWND(pcb.mss);

                    if ((recv_flags & tcp_z.TF_GOT_FIN) != 0) {
                        tcp_z.tcp_ack_now(pcb);
                        pcb.state = CLOSE_WAIT;
                    }
                } else {
                    // incorrect ACK number, send RST
                    tcp_out_z.tcp_rst(ackno, seqno +% tcplen, ip_z.ip_current_dest_addr(), ip_z.ip_current_src_addr(), tcphdr.dest, tcphdr.src);
                }
            } else if ((flags & TCP_SYN) != 0 and (seqno == pcb.rcv_nxt -% 1)) {
                // Looks like another copy of the SYN - retransmit our SYN-ACK
                tcp_out_z.tcp_rexmit(pcb);
            }
        },
        CLOSE_WAIT, ESTABLISHED => {
            tcp_receive(pcb);
            if ((recv_flags & tcp_z.TF_GOT_FIN) != 0) { // passive close
                tcp_z.tcp_ack_now(pcb);
                pcb.state = CLOSE_WAIT;
            }
        },
        FIN_WAIT_1 => {
            tcp_receive(pcb);
            if ((recv_flags & tcp_z.TF_GOT_FIN) != 0) {
                if ((flags & TCP_ACK) != 0 and (ackno == pcb.snd_nxt) and
                    pcb.unsent == null)
                {
                    tcp_z.tcp_ack_now(pcb);
                    tcp_z.tcp_pcb_purge(pcb);
                    tcp_z.TCP_RMV_ACTIVE(pcb);
                    pcb.state = TIME_WAIT;
                    tcp_z.TCP_REG(&tcp_z.tcp_tw_pcbs, pcb);
                } else {
                    tcp_z.tcp_ack_now(pcb);
                    pcb.state = CLOSING;
                }
            } else if ((flags & TCP_ACK) != 0 and (ackno == pcb.snd_nxt) and
                pcb.unsent == null)
            {
                pcb.state = FIN_WAIT_2;
            }
        },
        FIN_WAIT_2 => {
            tcp_receive(pcb);
            if ((recv_flags & tcp_z.TF_GOT_FIN) != 0) {
                tcp_z.tcp_ack_now(pcb);
                tcp_z.tcp_pcb_purge(pcb);
                tcp_z.TCP_RMV_ACTIVE(pcb);
                pcb.state = TIME_WAIT;
                tcp_z.TCP_REG(&tcp_z.tcp_tw_pcbs, pcb);
            }
        },
        CLOSING => {
            tcp_receive(pcb);
            if ((flags & TCP_ACK) != 0 and ackno == pcb.snd_nxt and pcb.unsent == null) {
                tcp_z.tcp_pcb_purge(pcb);
                tcp_z.TCP_RMV_ACTIVE(pcb);
                pcb.state = TIME_WAIT;
                tcp_z.TCP_REG(&tcp_z.tcp_tw_pcbs, pcb);
            }
        },
        LAST_ACK => {
            tcp_receive(pcb);
            if ((flags & TCP_ACK) != 0 and ackno == pcb.snd_nxt and pcb.unsent == null) {
                // bugfix #21699: don't set pcb->state to CLOSED here or we risk leaking segments
                recv_flags |= tcp_z.TF_CLOSED;
            }
        },
        else => {},
    }
    return err_z.ERR_OK;
}

// Insert segment into the list (segments covered with new one will be deleted)
//
// Called from tcp_receive()
fn tcp_oos_insert_segment(cseg: *tcp_seg, next_: ?*tcp_seg) void {
    var next = next_;

    if ((tcp_p.TCPH_FLAGS(cseg.tcphdr) & TCP_FIN) != 0) {
        // received segment overlaps all following segments
        tcp_z.tcp_segs_free(next);
        next = null;
    } else {
        // delete some following segments
        // oos queue may have segments with FIN flag
        while (next != null and
            tcp_z.TCP_SEQ_GEQ((seqno +% cseg.len), (next.?.tcphdr.seqno +% next.?.len)))
        {
            // cseg with FIN already processed
            if ((tcp_p.TCPH_FLAGS(next.?.tcphdr) & TCP_FIN) != 0) {
                tcp_p.TCPH_SET_FLAG(cseg.tcphdr, TCP_FIN);
            }
            const old_seg = next.?;
            next = next.?.next;
            tcp_z.tcp_seg_free(old_seg);
        }
        if (next != null and
            tcp_z.TCP_SEQ_GT(seqno +% cseg.len, next.?.tcphdr.seqno))
        {
            // We need to trim the incoming segment.
            cseg.len = @truncate(next.?.tcphdr.seqno -% seqno);
            pbuf_z.pbuf_realloc(cseg.p.?, cseg.len);
        }
    }
    cseg.next = next;
}

// Called by tcp_process. Checks if the given segment is an ACK for outstanding
// data, and if so frees the memory of the buffered data. Next, it places the
// segment on any of the receive queues (pcb->recved or pcb->ooseq). If the segment
// is buffered, the pbuf is referenced by pbuf_ref so that it will not be freed until
// it has been removed from the buffer.
//
// If the incoming segment constitutes an ACK for a segment that was used for RTT
// estimation, the RTT is estimated here as well.
//
// Called from tcp_process().
fn tcp_receive(pcb: *tcp_pcb) void {
    var next: ?*tcp_seg = undefined;
    var prev: ?*tcp_seg = undefined;
    var cseg: ?*tcp_seg = undefined;
    var off: i32 = undefined;
    var m: i16 = undefined;
    var right_wnd_edge: u32 = undefined;
    var new_tot_len: u16 = undefined;
    var found_dupack = false;

    arch_z.LWIP_ASSERT("tcp_receive: wrong state", pcb.state >= ESTABLISHED, @src());

    if ((flags & TCP_ACK) != 0) {
        right_wnd_edge = pcb.snd_wnd +% pcb.snd_wl2;

        // Update window.
        if (tcp_z.TCP_SEQ_LT(pcb.snd_wl1, seqno) or
            (pcb.snd_wl1 == seqno and tcp_z.TCP_SEQ_LT(pcb.snd_wl2, ackno)) or
            (pcb.snd_wl2 == ackno and @as(u32, tcp_z.SND_WND_SCALE(pcb, tcphdr.wnd)) > pcb.snd_wnd))
        {
            pcb.snd_wnd = @intCast(tcp_z.SND_WND_SCALE(pcb, tcphdr.wnd));
            // keep track of the biggest window announced by the remote host to calculate
            // the maximum segment size
            if (pcb.snd_wnd_max < pcb.snd_wnd) {
                pcb.snd_wnd_max = pcb.snd_wnd;
            }
            pcb.snd_wl1 = seqno;
            pcb.snd_wl2 = ackno;
            if (pcb.snd_wnd == 0) {
                if (pcb.persist_backoff == 0) {
                    // start persist timer
                    pcb.persist_cnt = 0;
                    pcb.persist_backoff = 1;
                }
            } else if (pcb.persist_backoff > 0) {
                // stop persist timer
                pcb.persist_backoff = 0;
            }
        }

        // (From Stevens TCP/IP Illustrated Vol II, p970.) Its only a
        // duplicate ack if:
        // 1) It doesn't ACK new data
        // 2) length of received packet is zero (i.e. no payload)
        // 3) the advertised window hasn't changed
        // 4) There is outstanding unacknowledged data (retransmission timer running)
        // 5) The ACK is == biggest ACK sequence number so far seen (snd_una)
        //
        // If it passes all five, should process as a dupack:
        // a) dupacks < 3: do nothing
        // b) dupacks == 3: fast retransmit
        // c) dupacks > 3: increase cwnd
        //
        // If it only passes 1-3, should reset dupack counter (and add to
        // stats, which we don't do in lwIP)
        //
        // If it only passes 1, should reset dupack counter

        // Clause 1
        if (tcp_z.TCP_SEQ_LEQ(ackno, pcb.lastack)) {
            // Clause 2
            if (tcplen == 0) {
                // Clause 3
                if (pcb.snd_wl2 +% pcb.snd_wnd == right_wnd_edge) {
                    // Clause 4
                    if (pcb.rtime >= 0) {
                        // Clause 5
                        if (pcb.lastack == ackno) {
                            found_dupack = true;
                            if ((pcb.dupacks +% 1) > pcb.dupacks) {
                                pcb.dupacks += 1;
                            }
                            if (pcb.dupacks > 3) {
                                // Inflate the congestion window, but not if it means that
                                // the value overflows.
                                if ((pcb.cwnd +% pcb.mss) > pcb.cwnd) {
                                    pcb.cwnd += pcb.mss;
                                }
                            } else if (pcb.dupacks == 3) {
                                // Do fast retransmit
                                tcp_out_z.tcp_rexmit_fast(pcb);
                            }
                        }
                    }
                }
            }
            // If Clause (1) or more is true, but not a duplicate ack, reset
            // count of consecutive duplicate acks
            if (!found_dupack) {
                pcb.dupacks = 0;
            }
        } else if (tcp_z.TCP_SEQ_BETWEEN(ackno, pcb.lastack +% 1, pcb.snd_nxt)) {
            // We come here when the ACK acknowledges new data.

            // Reset the "IN Fast Retransmit" flag, since we are no longer
            // in fast retransmit. Also reset the congestion window to the
            // slow start threshold.
            if ((pcb.flags & tcp_z.TF_INFR) != 0) {
                pcb.flags &= ~@as(u8, tcp_z.TF_INFR);
                pcb.cwnd = pcb.ssthresh;
            }

            // Reset the number of retransmissions.
            pcb.nrtx = 0;

            // Reset the retransmission time-out.
            pcb.rto = (pcb.sa >> 3) +% pcb.sv;

            // Reset the fast retransmit variables.
            pcb.dupacks = 0;
            pcb.lastack = ackno;

            // Update the congestion control variables (cwnd and
            // ssthresh).
            if (pcb.state >= ESTABLISHED) {
                if (pcb.cwnd < pcb.ssthresh) {
                    if ((pcb.cwnd +% pcb.mss) > pcb.cwnd) {
                        pcb.cwnd += pcb.mss;
                    }
                } else {
                    const new_cwnd: tcp_z.tcpwnd_size_t = @truncate(@as(u32, pcb.cwnd) + @as(u32, pcb.mss) * pcb.mss / pcb.cwnd);
                    if (new_cwnd > pcb.cwnd) {
                        pcb.cwnd = new_cwnd;
                    }
                }
            }

            // Remove segment from the unacknowledged list if the incoming
            // ACK acknowledges them.
            while (pcb.unacked != null and
                tcp_z.TCP_SEQ_LEQ(def_z.lwip_ntohl(pcb.unacked.?.tcphdr.seqno) +%
                    tcp_z.TCP_TCPLEN(pcb.unacked.?), ackno))
            {
                next = pcb.unacked;
                pcb.unacked = pcb.unacked.?.next;

                arch_z.LWIP_ASSERT("pcb->snd_queuelen >= pbuf_clen(next->p)", (pcb.snd_queuelen >= pbuf_z.pbuf_clen(next.?.p)), @src());

                pcb.snd_queuelen -= pbuf_z.pbuf_clen(next.?.p);
                recv_acked +%= next.?.len;
                tcp_z.tcp_seg_free(next);

                if (pcb.snd_queuelen != 0) {
                    arch_z.LWIP_ASSERT("tcp_receive: valid queue length", pcb.unacked != null or
                        pcb.unsent != null, @src());
                }
            }

            // If there's nothing left to acknowledge, stop the retransmit
            // timer, otherwise reset it to start again
            if (pcb.unacked == null) {
                pcb.rtime = -1;
            } else {
                pcb.rtime = 0;
            }

            pcb.polltmr = 0;
        } else {
            // Out of sequence ACK, didn't really ack anything
            _ = tcp_out_z.tcp_send_empty_ack(pcb);
        }

        // We go through the ->unsent list to see if any of the segments
        // on the list are acknowledged by the ACK. This may seem
        // strange since an "unsent" segment shouldn't be acked. The
        // rationale is that lwIP puts all outstanding segments on the
        // ->unsent list after a retransmission, so these segments may
        // in fact have been sent once.
        while (pcb.unsent != null and
            tcp_z.TCP_SEQ_BETWEEN(ackno, def_z.lwip_ntohl(pcb.unsent.?.tcphdr.seqno) +%
            tcp_z.TCP_TCPLEN(pcb.unsent.?), pcb.snd_nxt))
        {
            next = pcb.unsent;
            pcb.unsent = pcb.unsent.?.next;
            if (pcb.unsent == null) {
                pcb.unsent_oversize = 0;
            }
            arch_z.LWIP_ASSERT("pcb->snd_queuelen >= pbuf_clen(next->p)", (pcb.snd_queuelen >= pbuf_z.pbuf_clen(next.?.p)), @src());
            // Prevent ACK for FIN to generate a sent event
            pcb.snd_queuelen -= pbuf_z.pbuf_clen(next.?.p);
            recv_acked +%= next.?.len;
            tcp_z.tcp_seg_free(next);
            if (pcb.snd_queuelen != 0) {
                arch_z.LWIP_ASSERT("tcp_receive: valid queue length", pcb.unacked != null or pcb.unsent != null, @src());
            }
        }
        pcb.snd_buf +%= recv_acked;
        // End of ACK for new data processing.

        // RTT estimation calculations. This is done by checking if the
        // incoming segment acknowledges the segment we use to take a
        // round-trip time measurement.
        if (pcb.rttest != 0 and tcp_z.TCP_SEQ_LT(pcb.rtseq, ackno)) {
            // diff between this shouldn't exceed 32K since this are tcp timer ticks
            // and a round-trip shouldn't be that long...
            m = @bitCast(@as(u16, @truncate(tcp_z.tcp_ticks -% pcb.rttest)));

            // This is taken directly from VJs original code in his paper
            m = m -% (pcb.sa >> 3);
            pcb.sa +%= m;
            if (m < 0) {
                m = -%m;
            }
            m = m -% (pcb.sv >> 2);
            pcb.sv +%= m;
            pcb.rto = (pcb.sa >> 3) +% pcb.sv;

            pcb.rttest = 0;
        }
    }

    // If the incoming segment contains data, we must process it
    // further unless the pcb already received a FIN.
    // (RFC 793, chapter 3.9, "SEGMENT ARRIVES" in states CLOSE-WAIT, CLOSING,
    // LAST-ACK and TIME-WAIT: "Ignore the segment text.")
    if ((tcplen > 0) and (pcb.state < CLOSE_WAIT)) {
        // This code basically does three things:
        //
        // +) If the incoming segment contains data that is the next
        // in-sequence data, this data is passed to the application. This
        // might involve trimming the first edge of the data. The rcv_nxt
        // variable and the advertised window are adjusted.
        //
        // +) If the incoming segment has data that is above the next
        // sequence number expected (->rcv_nxt), the segment is placed on
        // the ->ooseq queue. This is done by finding the appropriate
        // place in the ->ooseq queue (which is ordered by sequence
        // number) and trim the segment in both ends if needed. An
        // immediate ACK is sent to indicate that we received an
        // out-of-sequence segment.
        //
        // +) Finally, we check if the first segment on the ->ooseq queue
        // now is in sequence (i.e., if rcv_nxt >= ooseq->seqno). If
        // rcv_nxt > ooseq->seqno, we must trim the first edge of the
        // segment on ->ooseq before we adjust rcv_nxt. The data in the
        // segments that are now on sequence are chained onto the
        // incoming segment so that we only need to call the application
        // once.

        // First, we check if we must trim the first edge. We have to do
        // this if the sequence number of the incoming segment is less
        // than rcv_nxt, and the sequence number plus the length of the
        // segment is larger than rcv_nxt.
        //    if (TCP_SEQ_LT(seqno, pcb->rcv_nxt)) {
        //      if (TCP_SEQ_LT(pcb->rcv_nxt, seqno + tcplen)) {
        if (tcp_z.TCP_SEQ_BETWEEN(pcb.rcv_nxt, seqno +% 1, seqno +% tcplen -% 1)) {
            // Trimming the first edge is done by pushing the payload
            // pointer in the pbuf downwards. This is somewhat tricky since
            // we do not want to discard the full contents of the pbuf up to
            // the new starting point of the data since we have to keep the
            // TCP header which is present in the first pbuf in the chain.
            //
            // What is done is really quite a nasty hack: the first pbuf in
            // the pbuf chain is pointed to by inseg.p. Since we need to be
            // able to deallocate the whole pbuf, we cannot change this
            // inseg.p pointer to point to any of the later pbufs in the
            // chain. Instead, we point the ->payload pointer in the first
            // pbuf to data in one of the later pbufs. We also set the
            // inseg.data pointer to point to the right place. This way, the
            // ->p pointer will still point to the first pbuf, but the
            // ->p->payload pointer will point to data in another pbuf.
            //
            // After we are done with adjusting the pbuf pointers we must
            // adjust the ->data pointer in the seg and the segment
            // length.

            var p: ?*pbuf_z.pbuf = inseg.p;
            off = @bitCast(pcb.rcv_nxt -% seqno);
            arch_z.LWIP_ASSERT("inseg.p != NULL", inseg.p != null, @src());
            arch_z.LWIP_ASSERT("insane offset!", (off < 0x7fff), @src());
            if (@as(i32, inseg.p.?.len) < off) {
                arch_z.LWIP_ASSERT("pbuf too short!", (@as(i32, inseg.p.?.tot_len) >= off), @src());
                new_tot_len = @intCast(@as(i32, inseg.p.?.tot_len) - off);
                while (@as(i32, p.?.len) < off) {
                    off -= p.?.len;
                    // KJM following line changed (with addition of new_tot_len var)
                    // to fix bug #9076
                    // inseg.p->tot_len -= p->len;
                    p.?.tot_len = new_tot_len;
                    p.?.len = 0;
                    p = p.?.next;
                }
                if (pbuf_z.pbuf_header(p, @intCast(-off)) != 0) {
                    // Do we need to cope with this failing?  Assert for now
                    arch_z.LWIP_ASSERT("pbuf_header failed", false, @src());
                }
            } else {
                if (pbuf_z.pbuf_header(inseg.p, @intCast(-off)) != 0) {
                    // Do we need to cope with this failing?  Assert for now
                    arch_z.LWIP_ASSERT("pbuf_header failed", false, @src());
                }
            }
            inseg.len -%= @as(u16, @truncate(pcb.rcv_nxt -% seqno));
            seqno = pcb.rcv_nxt;
            inseg.tcphdr.seqno = seqno;
        } else {
            if (tcp_z.TCP_SEQ_LT(seqno, pcb.rcv_nxt)) {
                // the whole segment is < rcv_nxt
                // must be a duplicate of a packet that has already been correctly handled

                tcp_z.tcp_ack_now(pcb);
            }
        }

        // The sequence number must be within the window (above rcv_nxt
        // and below rcv_nxt + rcv_wnd) in order to be further
        // processed.
        if (tcp_z.TCP_SEQ_BETWEEN(seqno, pcb.rcv_nxt, pcb.rcv_nxt +% pcb.rcv_wnd -% 1)) {
            if (pcb.rcv_nxt == seqno) {
                // The incoming segment is the next in sequence. We check if
                // we have to trim the end of the segment and update rcv_nxt
                // and pass the data to the application.
                tcplen = tcp_z.TCP_TCPLEN(&inseg);

                if (tcplen > pcb.rcv_wnd) {
                    if ((tcp_p.TCPH_FLAGS(inseg.tcphdr) & TCP_FIN) != 0) {
                        // Must remove the FIN from the header as we're trimming
                        // that byte of sequence-space from the packet
                        tcp_p.TCPH_FLAGS_SET(inseg.tcphdr, tcp_p.TCPH_FLAGS(inseg.tcphdr) & ~@as(u16, TCP_FIN));
                    }
                    // Adjust length of segment to fit in the window.
                    inseg.len = pcb.rcv_wnd;
                    if ((tcp_p.TCPH_FLAGS(inseg.tcphdr) & TCP_SYN) != 0) {
                        inseg.len -= 1;
                    }
                    pbuf_z.pbuf_realloc(inseg.p.?, inseg.len);
                    tcplen = tcp_z.TCP_TCPLEN(&inseg);
                    arch_z.LWIP_ASSERT("tcp_receive: segment not trimmed correctly to rcv_wnd\n", (seqno +% tcplen) == (pcb.rcv_nxt +% pcb.rcv_wnd), @src());
                }
                // Received in-sequence data, adjust ooseq data if:
                // - FIN has been received or
                // - inseq overlaps with ooseq
                if (pcb.ooseq != null) {
                    if ((tcp_p.TCPH_FLAGS(inseg.tcphdr) & TCP_FIN) != 0) {
                        // Received in-order FIN means anything that was received
                        // out of order must now have been received in-order, so
                        // bin the ooseq queue
                        while (pcb.ooseq != null) {
                            const old_ooseq = pcb.ooseq;
                            pcb.ooseq = pcb.ooseq.?.next;
                            tcp_z.tcp_seg_free(old_ooseq);
                        }
                    } else {
                        next = pcb.ooseq;
                        // Remove all segments on ooseq that are covered by inseg already.
                        // FIN is copied from ooseq to inseg if present.
                        while (next != null and
                            tcp_z.TCP_SEQ_GEQ(seqno +% tcplen, next.?.tcphdr.seqno +% next.?.len))
                        {
                            // inseg cannot have FIN here (already processed above)
                            if ((tcp_p.TCPH_FLAGS(next.?.tcphdr) & TCP_FIN) != 0 and
                                (tcp_p.TCPH_FLAGS(inseg.tcphdr) & TCP_SYN) == 0)
                            {
                                tcp_p.TCPH_SET_FLAG(inseg.tcphdr, TCP_FIN);
                                tcplen = tcp_z.TCP_TCPLEN(&inseg);
                            }
                            prev = next;
                            next = next.?.next;
                            tcp_z.tcp_seg_free(prev);
                        }
                        // Now trim right side of inseg if it overlaps with the first
                        // segment on ooseq
                        if (next != null and
                            tcp_z.TCP_SEQ_GT(seqno +% tcplen, next.?.tcphdr.seqno))
                        {
                            // inseg cannot have FIN here (already processed above)
                            inseg.len = @truncate(next.?.tcphdr.seqno -% seqno);
                            if ((tcp_p.TCPH_FLAGS(inseg.tcphdr) & TCP_SYN) != 0) {
                                inseg.len -= 1;
                            }
                            pbuf_z.pbuf_realloc(inseg.p.?, inseg.len);
                            tcplen = tcp_z.TCP_TCPLEN(&inseg);
                            arch_z.LWIP_ASSERT("tcp_receive: segment not trimmed correctly to ooseq queue\n", (seqno +% tcplen) == next.?.tcphdr.seqno, @src());
                        }
                        pcb.ooseq = next;
                    }
                }

                pcb.rcv_nxt = seqno +% tcplen;

                // Update the receiver's (our) window.
                arch_z.LWIP_ASSERT("tcp_receive: tcplen > rcv_wnd\n", pcb.rcv_wnd >= tcplen, @src());
                pcb.rcv_wnd -= tcplen;

                _ = tcp_z.tcp_update_rcv_ann_wnd(pcb);

                // If there is data in the segment, we make preparations to
                // pass this up to the application. The ->recv_data variable
                // is used for holding the pbuf that goes to the
                // application. The code for reassembling out-of-sequence data
                // chains its data on this pbuf as well.
                //
                // If the segment was a FIN, we set the TF_GOT_FIN flag that will
                // be used to indicate to the application that the remote side has
                // closed its end of the connection.
                if (inseg.p.?.tot_len > 0) {
                    recv_data = inseg.p;
                    // Since this pbuf now is the responsibility of the
                    // application, we delete our reference to it so that we won't
                    // (mistakingly) deallocate it.
                    inseg.p = null;
                }
                if ((tcp_p.TCPH_FLAGS(inseg.tcphdr) & TCP_FIN) != 0) {
                    recv_flags |= tcp_z.TF_GOT_FIN;
                }

                // We now check if we have segments on the ->ooseq queue that
                // are now in sequence.
                while (pcb.ooseq != null and
                    pcb.ooseq.?.tcphdr.seqno == pcb.rcv_nxt)
                {
                    cseg = pcb.ooseq;
                    seqno = pcb.ooseq.?.tcphdr.seqno;

                    pcb.rcv_nxt +%= tcp_z.TCP_TCPLEN(cseg.?);
                    arch_z.LWIP_ASSERT("tcp_receive: ooseq tcplen > rcv_wnd\n", pcb.rcv_wnd >= tcp_z.TCP_TCPLEN(cseg.?), @src());
                    pcb.rcv_wnd -= tcp_z.TCP_TCPLEN(cseg.?);

                    _ = tcp_z.tcp_update_rcv_ann_wnd(pcb);

                    if (cseg.?.p.?.tot_len > 0) {
                        // Chain this pbuf onto the pbuf that we will pass to
                        // the application.
                        // With window scaling, this can overflow recv_data->tot_len, but
                        // that's not a problem since we explicitly fix that before passing
                        // recv_data to the application.
                        if (recv_data != null) {
                            pbuf_z.pbuf_cat(recv_data, cseg.?.p);
                        } else {
                            recv_data = cseg.?.p;
                        }
                        cseg.?.p = null;
                    }
                    if ((tcp_p.TCPH_FLAGS(cseg.?.tcphdr) & TCP_FIN) != 0) {
                        recv_flags |= tcp_z.TF_GOT_FIN;
                        if (pcb.state == ESTABLISHED) { // force passive close or we can move to active close
                            pcb.state = CLOSE_WAIT;
                        }
                    }

                    pcb.ooseq = cseg.?.next;
                    tcp_z.tcp_seg_free(cseg);
                }

                // Acknowledge the segment(s).
                tcp_z.tcp_ack(pcb);
            } else {
                // We get here if the incoming segment is out-of-sequence.
                _ = tcp_out_z.tcp_send_empty_ack(pcb);
                // We queue the segment on the ->ooseq queue.
                if (pcb.ooseq == null) {
                    pcb.ooseq = tcp_z.tcp_seg_copy(&inseg);
                } else {
                    // If the queue is not empty, we walk through the queue and
                    // try to find a place where the sequence number of the
                    // incoming segment is between the sequence numbers of the
                    // previous and the next segment on the ->ooseq queue. That is
                    // the place where we put the incoming segment. If needed, we
                    // trim the second edges of the previous and the incoming
                    // segment so that it will fit into the sequence.
                    //
                    // If the incoming segment has the same sequence number as a
                    // segment on the ->ooseq queue, we discard the segment that
                    // contains less data.

                    prev = null;
                    next = pcb.ooseq;
                    while (next != null) : (next = next.?.next) {
                        if (seqno == next.?.tcphdr.seqno) {
                            // The sequence number of the incoming segment is the
                            // same as the sequence number of the segment on
                            // ->ooseq. We check the lengths to see which one to
                            // discard.
                            if (inseg.len > next.?.len) {
                                // The incoming segment is larger than the old
                                // segment. We replace some segments with the new
                                // one.
                                cseg = tcp_z.tcp_seg_copy(&inseg);
                                if (cseg != null) {
                                    if (prev != null) {
                                        prev.?.next = cseg;
                                    } else {
                                        pcb.ooseq = cseg;
                                    }
                                    tcp_oos_insert_segment(cseg.?, next);
                                }
                                break;
                            } else {
                                // Either the lengths are the same or the incoming
                                // segment was smaller than the old one; in either
                                // case, we ditch the incoming segment.
                                break;
                            }
                        } else {
                            if (prev == null) {
                                if (tcp_z.TCP_SEQ_LT(seqno, next.?.tcphdr.seqno)) {
                                    // The sequence number of the incoming segment is lower
                                    // than the sequence number of the first segment on the
                                    // queue. We put the incoming segment first on the
                                    // queue.
                                    cseg = tcp_z.tcp_seg_copy(&inseg);
                                    if (cseg != null) {
                                        pcb.ooseq = cseg;
                                        tcp_oos_insert_segment(cseg.?, next);
                                    }
                                    break;
                                }
                            } else {
                                //if (TCP_SEQ_LT(prev->tcphdr->seqno, seqno) &&
                                //  TCP_SEQ_LT(seqno, next->tcphdr->seqno)) {
                                if (tcp_z.TCP_SEQ_BETWEEN(seqno, prev.?.tcphdr.seqno +% 1, next.?.tcphdr.seqno -% 1)) {
                                    // The sequence number of the incoming segment is in
                                    // between the sequence numbers of the previous and
                                    // the next segment on ->ooseq. We trim trim the previous
                                    // segment, delete next segments that included in received segment
                                    // and trim received, if needed.
                                    cseg = tcp_z.tcp_seg_copy(&inseg);
                                    if (cseg != null) {
                                        if (tcp_z.TCP_SEQ_GT(prev.?.tcphdr.seqno +% prev.?.len, seqno)) {
                                            // We need to trim the prev segment.
                                            prev.?.len = @truncate(seqno -% prev.?.tcphdr.seqno);
                                            pbuf_z.pbuf_realloc(prev.?.p.?, prev.?.len);
                                        }
                                        prev.?.next = cseg;
                                        tcp_oos_insert_segment(cseg.?, next);
                                    }
                                    break;
                                }
                            }
                            // If the "next" segment is the last segment on the
                            // ooseq queue, we add the incoming segment to the end
                            // of the list.
                            if (next.?.next == null and
                                tcp_z.TCP_SEQ_GT(seqno, next.?.tcphdr.seqno))
                            {
                                if ((tcp_p.TCPH_FLAGS(next.?.tcphdr) & TCP_FIN) != 0) {
                                    // segment "next" already contains all data
                                    break;
                                }
                                next.?.next = tcp_z.tcp_seg_copy(&inseg);
                                if (next.?.next != null) {
                                    if (tcp_z.TCP_SEQ_GT(next.?.tcphdr.seqno +% next.?.len, seqno)) {
                                        // We need to trim the last segment.
                                        next.?.len = @truncate(seqno -% next.?.tcphdr.seqno);
                                        pbuf_z.pbuf_realloc(next.?.p.?, next.?.len);
                                    }
                                    // check if the remote side overruns our receive window
                                    if (tcp_z.TCP_SEQ_GT(@as(u32, tcplen) +% seqno, pcb.rcv_nxt +% @as(u32, pcb.rcv_wnd))) {
                                        if ((tcp_p.TCPH_FLAGS(next.?.next.?.tcphdr) & TCP_FIN) != 0) {
                                            // Must remove the FIN from the header as we're trimming
                                            // that byte of sequence-space from the packet
                                            tcp_p.TCPH_FLAGS_SET(next.?.next.?.tcphdr, tcp_p.TCPH_FLAGS(next.?.next.?.tcphdr) & ~@as(u16, TCP_FIN));
                                        }
                                        // Adjust length of segment to fit in the window.
                                        next.?.next.?.len = @truncate(pcb.rcv_nxt +% pcb.rcv_wnd -% seqno);
                                        pbuf_z.pbuf_realloc(next.?.next.?.p.?, next.?.next.?.len);
                                        tcplen = tcp_z.TCP_TCPLEN(next.?.next.?);
                                        arch_z.LWIP_ASSERT("tcp_receive: segment not trimmed correctly to rcv_wnd\n", (seqno +% tcplen) == (pcb.rcv_nxt +% pcb.rcv_wnd), @src());
                                    }
                                }
                                break;
                            }
                        }
                        prev = next;
                    }
                }
            }
        } else {
            // The incoming segment is not within the window.
            _ = tcp_out_z.tcp_send_empty_ack(pcb);
        }
    } else {
        // Segments with length 0 is taken care of here. Segments that
        // fall out of the window are ACKed.
        if (!tcp_z.TCP_SEQ_BETWEEN(seqno, pcb.rcv_nxt, pcb.rcv_nxt +% pcb.rcv_wnd -% 1)) {
            tcp_z.tcp_ack_now(pcb);
        }
    }
}

fn tcp_getoptbyte() u8 {
    if ((tcphdr_opt2 == null) or (tcp_optidx < tcphdr_opt1len)) {
        const opts = @as([*]u8, @ptrCast(tcphdr)) + TCP_HLEN;
        const b = opts[tcp_optidx];
        tcp_optidx += 1;
        return b;
    } else {
        const idx: u8 = @truncate(tcp_optidx -% tcphdr_opt1len);
        tcp_optidx += 1;
        return tcphdr_opt2.?[idx];
    }
}

// Parses the options contained in the incoming segment.
//
// Called from tcp_listen_input() and tcp_process().
// Currently, only the MSS option is supported!
//
// @param pcb the tcp_pcb for which a segment arrived
fn tcp_parseopt(pcb: *tcp_pcb) void {
    var data: u8 = undefined;
    var mss: u16 = undefined;

    // Parse the TCP MSS option, if present.
    if (tcphdr_optlen != 0) {
        tcp_optidx = 0;
        while (tcp_optidx < tcphdr_optlen) {
            const opt: u8 = tcp_getoptbyte();
            switch (opt) {
                tcp_z.LWIP_TCP_OPT_EOL => {
                    // End of options.
                    return;
                },
                tcp_z.LWIP_TCP_OPT_NOP => {
                    // NOP option.
                },
                tcp_z.LWIP_TCP_OPT_MSS => {
                    if (tcp_getoptbyte() != tcp_z.LWIP_TCP_OPT_LEN_MSS or (tcp_optidx - 2 + tcp_z.LWIP_TCP_OPT_LEN_MSS) > tcphdr_optlen) {
                        // Bad length
                        return;
                    }
                    // An MSS option with the right option length.
                    mss = @as(u16, tcp_getoptbyte()) << 8;
                    mss |= tcp_getoptbyte();
                    // Limit the mss to the configured TCP_MSS and prevent division by zero
                    pcb.mss = if ((mss > opt_z.TCP_MSS) or (mss == 0)) opt_z.TCP_MSS else mss;
                },
                else => {
                    data = tcp_getoptbyte();
                    if (data < 2) {
                        // If the length field is zero, the options are malformed
                        // and we don't process them further.
                        return;
                    }
                    // All other options have a length field, so that we easily
                    // can skip past them.
                    tcp_optidx += data - 2;
                },
            }
        }
    }
}

pub fn tcp_trigger_input_pcb_close() void {
    recv_flags |= tcp_z.TF_CLOSED;
}
