// Transmission Control Protocol for IP
// See also @ref tcp_raw
//
// Common functions for the TCP implementation, such as functinos
// for manipulating the data structures and the TCP timer functions. TCP functions
// related to input and output is found in tcp_in.c and tcp_out.c respectively.
//
// TCP API (to be used from TCPIP thread)
// See also @ref tcp_raw
//
// TCP internal implementations (do not use in application code)
const opt_z = @import("../opt.zig");
const arch_z = @import("../arch.zig");
const err_z = @import("../err.zig");
const def_z = @import("def.zig");
const pbuf_z = @import("pbuf.zig");
const memp_z = @import("memp.zig");
const netif_z = @import("netif.zig");
const ip_z = @import("ip.zig");
const ip_addr_z = @import("ip_addr.zig");
const timeouts_z = @import("timeouts.zig");
const tcp_in_z = @import("tcp_in.zig");
const tcp_out_z = @import("tcp_out.zig");
const ip4_p = @import("../prot/ip4.zig");
const tcp_p = @import("../prot/tcp.zig");

const err_t = err_z.err_t;

// Function prototype for tcp accept callback functions. Called when a new
// connection can be accepted on a listening pcb.
//
// @param arg Additional argument to pass to the callback function (@see tcp_arg())
// @param newpcb The new connection pcb
// @param err An error code if there has been an error accepting.
//            Only return ERR_ABRT if you have called tcp_abort from within the
//            callback function!
pub const tcp_accept_fn = *const fn (arg: ?*anyopaque, newpcb: ?*tcp_pcb, err: err_t) err_t;

// Function prototype for tcp receive callback functions. Called when data has
// been received.
//
// @param arg Additional argument to pass to the callback function (@see tcp_arg())
// @param tpcb The connection pcb which received data
// @param p The received data (or NULL when the connection has been closed!)
// @param err An error code if there has been an error receiving
//            Only return ERR_ABRT if you have called tcp_abort from within the
//            callback function!
pub const tcp_recv_fn = *const fn (arg: ?*anyopaque, tpcb: *tcp_pcb, p: ?*pbuf_z.pbuf, err: err_t) err_t;

// Function prototype for tcp sent callback functions. Called when sent data has
// been acknowledged by the remote side. Use it to free corresponding resources.
// This also means that the pcb has now space available to send new data.
//
// @param arg Additional argument to pass to the callback function (@see tcp_arg())
// @param tpcb The connection pcb for which data has been acknowledged
// @param len The amount of bytes acknowledged
// @return ERR_OK: try to send some data by calling tcp_output
//            Only return ERR_ABRT if you have called tcp_abort from within the
//            callback function!
pub const tcp_sent_fn = *const fn (arg: ?*anyopaque, tpcb: *tcp_pcb, len: u16) err_t;

// Function prototype for tcp poll callback functions. Called periodically as
// specified by @see tcp_poll.
//
// @param arg Additional argument to pass to the callback function (@see tcp_arg())
// @param tpcb tcp pcb
// @return ERR_OK: try to send some data by calling tcp_output
//            Only return ERR_ABRT if you have called tcp_abort from within the
//            callback function!
pub const tcp_poll_fn = *const fn (arg: ?*anyopaque, tpcb: *tcp_pcb) err_t;

// Function prototype for tcp error callback functions. Called when the pcb
// receives a RST or is unexpectedly closed for any other reason.
//
// @note The corresponding pcb is already freed when this callback is called!
//
// @param arg Additional argument to pass to the callback function (@see tcp_arg())
// @param err Error code to indicate why the pcb has been closed
//            ERR_ABRT: aborted through tcp_abort or by a TCP timer
//            ERR_RST: the connection was reset by the remote host
pub const tcp_err_fn = *const fn (arg: ?*anyopaque, err: err_t) void;

// Function prototype for tcp connected callback functions. Called when a pcb
// is connected to the remote side after initiating a connection attempt by
// calling tcp_connect().
//
// @param arg Additional argument to pass to the callback function (@see tcp_arg())
// @param tpcb The connection pcb which is connected
// @param err An unused error code, always ERR_OK currently ;-) @todo!
//            Only return ERR_ABRT if you have called tcp_abort from within the
//            callback function!
//
// @note When a connection attempt fails, the error callback is currently called!
pub const tcp_connected_fn = *const fn (arg: ?*anyopaque, tpcb: *tcp_pcb, err: err_t) err_t;

pub fn RCV_WND_SCALE(pcb: anytype, wnd: u32) u32 {
    _ = pcb;
    return wnd;
}
pub fn SND_WND_SCALE(pcb: anytype, wnd: u32) u32 {
    _ = pcb;
    return wnd;
}
pub fn TCPWND16(x: u32) u16 {
    return @intCast(x);
}
pub fn TCP_WND_MAX(pcb: anytype) u32 {
    _ = pcb;
    return opt_z.TCP_WND;
}
pub const tcpwnd_size_t = u16;

pub const tcpflags_t = u8;

pub const tcp_state = u8;
pub const CLOSED: tcp_state = 0;
pub const LISTEN: tcp_state = 1;
pub const SYN_SENT: tcp_state = 2;
pub const SYN_RCVD: tcp_state = 3;
pub const ESTABLISHED: tcp_state = 4;
pub const FIN_WAIT_1: tcp_state = 5;
pub const FIN_WAIT_2: tcp_state = 6;
pub const CLOSE_WAIT: tcp_state = 7;
pub const CLOSING: tcp_state = 8;
pub const LAST_ACK: tcp_state = 9;
pub const TIME_WAIT: tcp_state = 10;

// the TCP protocol control block (for listening pcbs, which only use the
// common members and accept, a pcb from the LISTEN pool is the same
// structure, so that both can be passed as tcp_pcb)
pub const tcp_pcb = struct {
    // Common members of all PCB types (IP_PCB)
    local_ip: ip_addr_z.ip_addr_t,
    remote_ip: ip_addr_z.ip_addr_t,
    so_options: u8,
    tos: u8,
    ttl: u8,

    // members common to struct tcp_pcb and struct tcp_listen_pcb (TCP_PCB_COMMON)
    next: ?*tcp_pcb, // for the linked list
    callback_arg: ?*anyopaque,
    state: tcp_state, // TCP state
    prio: u8,
    // ports are in host byte order
    local_port: u16,

    // Function to call when a listener has been connected.
    accept: ?tcp_accept_fn,

    // ports are in host byte order
    remote_port: u16,

    flags: tcpflags_t,

    // the rest of the fields are in host byte order
    // as we have to do some math with them

    // Timers
    polltmr: u8,
    pollinterval: u8,
    last_timer: u8,
    tmr: u32,

    // receiver variables
    rcv_nxt: u32, // next seqno expected
    rcv_wnd: tcpwnd_size_t, // receiver window available
    rcv_ann_wnd: tcpwnd_size_t, // receiver window to announce
    rcv_ann_right_edge: u32, // announced right edge of window

    // Retransmission timer.
    rtime: i16,

    mss: u16, // maximum segment size

    // RTT (round trip time) estimation variables
    rttest: u32, // RTT estimate in 500ms ticks
    rtseq: u32, // sequence number being timed
    sa: i16,
    sv: i16, // @todo document this

    rto: i16, // retransmission time-out
    nrtx: u8, // number of retransmissions

    // fast retransmit/recovery
    dupacks: u8,
    lastack: u32, // Highest acknowledged seqno.

    // congestion avoidance/control variables
    cwnd: tcpwnd_size_t,
    ssthresh: tcpwnd_size_t,

    // sender variables
    snd_nxt: u32, // next new seqno to be sent
    snd_wl1: u32,
    snd_wl2: u32, // Sequence and acknowledgement numbers of last
    // window update.
    snd_lbb: u32, // Sequence number of next byte to be buffered.
    snd_wnd: tcpwnd_size_t, // sender window
    snd_wnd_max: tcpwnd_size_t, // the maximum sender window announced by the remote host

    snd_buf: tcpwnd_size_t, // Available buffer space for sending (in bytes).
    snd_queuelen: u16, // Number of pbufs currently in the send buffer.

    // Extra bytes available at the end of the last pbuf in unsent.
    unsent_oversize: u16,

    // These are ordered by sequence number:
    unsent: ?*tcp_seg, // Unsent (queued) segments.
    unacked: ?*tcp_seg, // Sent but unacknowledged segments.
    ooseq: ?*tcp_seg, // Received out of sequence segments.

    refused_data: ?*pbuf_z.pbuf, // Data previously received but not yet taken by upper layer

    listener: ?*tcp_pcb_listen,

    // Function to be called when more send buffer space is available.
    sent: ?tcp_sent_fn,
    // Function to be called when (in-sequence) data has arrived.
    recv: ?tcp_recv_fn,
    // Function to be called when a connection has been set up.
    connected: ?tcp_connected_fn,
    // Function which is called periodically.
    poll: ?tcp_poll_fn,
    // Function to be called whenever a fatal error occurs.
    errf: ?tcp_err_fn,

    // idle time before KEEPALIVE is sent
    keep_idle: u32,
    keep_intvl: u32,
    keep_cnt: u32,

    // Persist timer counter
    persist_cnt: u8,
    // Persist timer back-off
    persist_backoff: u8,

    // KEEPALIVE counter
    keep_cnt_sent: u8,
};

// the TCP protocol control block for listening pcbs
pub const tcp_pcb_listen = tcp_pcb;

pub const TF_ACK_DELAY = 0x01; // Delayed ACK.
pub const TF_ACK_NOW = 0x02; // Immediate ACK.
pub const TF_INFR = 0x04; // In fast recovery.
pub const TF_CLOSEPEND = 0x08; // If this is set, tcp_close failed to enqueue the FIN (retried in tcp_tmr)
pub const TF_RXCLOSED = 0x10; // rx closed by tcp_shutdown
pub const TF_FIN = 0x20; // Connection was closed locally (FIN segment enqueued).
pub const TF_NODELAY = 0x40; // Disable Nagle algorithm
pub const TF_NAGLEMEMERR = 0x80; // nagle enabled, memerr, try to output to prevent delayed ACK to happen

pub const TCP_SNDQUEUELEN_OVERFLOW = (0xffff - 3);

pub fn tcp_mss(pcb: *tcp_pcb) u16 {
    return pcb.mss;
}
pub fn tcp_sndbuf(pcb: *tcp_pcb) u16 {
    return TCPWND16(pcb.snd_buf);
}
pub fn tcp_sndqueuelen(pcb: *tcp_pcb) u16 {
    return pcb.snd_queuelen;
}
pub fn tcp_nagle_disable(pcb: *tcp_pcb) void {
    pcb.flags |= TF_NODELAY;
}
pub fn tcp_nagle_enable(pcb: *tcp_pcb) void {
    pcb.flags = pcb.flags & ~@as(u8, TF_NODELAY);
}
pub fn tcp_nagle_disabled(pcb: *tcp_pcb) bool {
    return (pcb.flags & TF_NODELAY) != 0;
}

pub fn tcp_backlog_set(pcb: *tcp_pcb, new_backlog: u8) void {
    _ = pcb;
    _ = new_backlog;
}
pub fn tcp_backlog_delayed(pcb: *tcp_pcb) void {
    _ = pcb;
}
pub fn tcp_backlog_accepted(pcb: *tcp_pcb) void {
    _ = pcb;
}
pub fn tcp_accepted(pcb: *tcp_pcb) void {
    _ = pcb; // compatibility define, not needed any more
}

pub fn tcp_listen(pcb: *tcp_pcb) ?*tcp_pcb {
    return tcp_listen_with_backlog(pcb, opt_z.TCP_DEFAULT_LISTEN_BACKLOG);
}

// Flags for "apiflags" parameter in tcp_write
pub const TCP_WRITE_FLAG_COPY = 0x01;
pub const TCP_WRITE_FLAG_MORE = 0x02;

pub const TCP_PRIO_MIN = 1;
pub const TCP_PRIO_NORMAL = 64;
pub const TCP_PRIO_MAX = 127;

pub fn tcp_new_ip6() ?*tcp_pcb {
    return tcp_new_ip_type(ip_addr_z.IPADDR_TYPE_V6);
}

// Functions for interfacing with TCP:

// Lower layer interface to TCP:

// This is the Nagle algorithm: try to combine user data to send as few TCP
// segments as possible. Only send if
// - no previously transmitted data on the connection remains unacknowledged or
// - the TF_NODELAY flag is set (nagle algorithm turned off for this pcb) or
// - the only unsent segment is at least pcb->mss bytes long (or there is more
//   than one unsent segment - with lwIP, this can happen although unsent->len < mss)
// - or if we are in fast-retransmit (TF_INFR)
pub fn tcp_do_output_nagle(tpcb: *tcp_pcb) bool {
    return (((tpcb.unacked == null) or
        ((tpcb.flags & (TF_NODELAY | TF_INFR)) != 0) or
        ((tpcb.unsent != null) and ((tpcb.unsent.?.next != null) or
        (tpcb.unsent.?.len >= tpcb.mss))) or
        ((tcp_sndbuf(tpcb) == 0) or (tcp_sndqueuelen(tpcb) >= opt_z.TCP_SND_QUEUELEN))));
}
pub fn tcp_output_nagle(tpcb: *tcp_pcb) err_t {
    return if (tcp_do_output_nagle(tpcb)) tcp_out_z.tcp_output(tpcb) else err_z.ERR_OK;
}

pub fn TCP_SEQ_LT(a: u32, b: u32) bool {
    return @as(i32, @bitCast(a -% b)) < 0;
}
pub fn TCP_SEQ_LEQ(a: u32, b: u32) bool {
    return @as(i32, @bitCast(a -% b)) <= 0;
}
pub fn TCP_SEQ_GT(a: u32, b: u32) bool {
    return @as(i32, @bitCast(a -% b)) > 0;
}
pub fn TCP_SEQ_GEQ(a: u32, b: u32) bool {
    return @as(i32, @bitCast(a -% b)) >= 0;
}
// is b<=a<=c?
pub fn TCP_SEQ_BETWEEN(a: u32, b: u32, c: u32) bool {
    return TCP_SEQ_GEQ(a, b) and TCP_SEQ_LEQ(a, c);
}

pub const TCP_FIN_WAIT_TIMEOUT = 20000; // milliseconds
pub const TCP_SYN_RCVD_TIMEOUT = 20000; // milliseconds

pub const TCP_OOSEQ_TIMEOUT = 6; // x RTO

// Keepalive values, compliant with RFC 1122. Don't change this unless you know what you're doing
pub const TCP_KEEPIDLE_DEFAULT = 7200000; // Default KEEPALIVE timer in milliseconds
pub const TCP_KEEPINTVL_DEFAULT = 75000; // Default Time between KEEPALIVE probes in milliseconds
pub const TCP_KEEPCNT_DEFAULT = 9; // Default Counter for KEEPALIVE probes

pub const TCP_MAXIDLE = TCP_KEEPCNT_DEFAULT * TCP_KEEPINTVL_DEFAULT; // Maximum KEEPALIVE probe time

// Maximum segment lifetime, TCP_TMR_INTERVAL and slow/fast intervals
pub const TCP_MSL = 60000; // The maximum segment lifetime in milliseconds
pub const TCP_TMR_INTERVAL = 250; // The TCP timer interval in milliseconds.
pub const TCP_FAST_INTERVAL = TCP_TMR_INTERVAL; // the fine grained timeout in milliseconds
pub const TCP_SLOW_INTERVAL = (2 * TCP_TMR_INTERVAL); // the coarse grained timeout in milliseconds

pub fn TCP_TCPLEN(seg: *const tcp_seg) u16 {
    return seg.len + (if ((tcp_p.TCPH_FLAGS(seg.tcphdr) & (tcp_p.TCP_FIN | tcp_p.TCP_SYN)) != 0) @as(u16, 1) else @as(u16, 0));
}

// Flags used on input processing, not on pcb->flags
pub const TF_RESET: u8 = 0x08; // Connection was reset.
pub const TF_CLOSED: u8 = 0x10; // Connection was successfully closed.
pub const TF_GOT_FIN: u8 = 0x20; // Connection was closed by the remote end.

pub fn TCP_EVENT_ACCEPT(lpcb: *tcp_pcb_listen, pcb: ?*tcp_pcb, arg: ?*anyopaque, err: err_t) err_t {
    if (lpcb.accept != null) {
        return lpcb.accept.?(arg, pcb, err);
    } else {
        return err_z.ERR_ARG;
    }
}

pub fn TCP_EVENT_SENT(pcb: *tcp_pcb, space: u16) err_t {
    if (pcb.sent != null) {
        return pcb.sent.?(pcb.callback_arg, pcb, space);
    } else {
        return err_z.ERR_OK;
    }
}

pub fn TCP_EVENT_RECV(pcb: *tcp_pcb, p: ?*pbuf_z.pbuf, err: err_t) err_t {
    if (pcb.recv != null) {
        return pcb.recv.?(pcb.callback_arg, pcb, p, err);
    } else {
        return tcp_recv_null(null, pcb, p, err);
    }
}

pub fn TCP_EVENT_CLOSED(pcb: *tcp_pcb) err_t {
    if ((pcb.recv != null)) {
        return pcb.recv.?(pcb.callback_arg, pcb, null, err_z.ERR_OK);
    } else {
        return err_z.ERR_OK;
    }
}

pub fn TCP_EVENT_CONNECTED(pcb: *tcp_pcb, err: err_t) err_t {
    if (pcb.connected != null) {
        return pcb.connected.?(pcb.callback_arg, pcb, err);
    } else {
        return err_z.ERR_OK;
    }
}

pub fn TCP_EVENT_POLL(pcb: *tcp_pcb) err_t {
    if (pcb.poll != null) {
        return pcb.poll.?(pcb.callback_arg, pcb);
    } else {
        return err_z.ERR_OK;
    }
}

pub fn TCP_EVENT_ERR(last_state: tcp_state, errf: ?tcp_err_fn, arg: ?*anyopaque, err: err_t) void {
    _ = last_state;
    if ((errf) != null) {
        (errf.?)((arg), (err));
    }
}

// This structure represents a TCP segment on the unsent, unacked and ooseq queues
pub const tcp_seg = struct {
    next: ?*tcp_seg, // used when putting segments on a queue
    p: ?*pbuf_z.pbuf, // buffer containing data + TCP header
    len: u16, // the TCP length of this segment
    flags: u8,
    tcphdr: *tcp_p.tcp_hdr, // the TCP header
};

pub const TF_SEG_OPTS_MSS: u8 = 0x01; // Include MSS option.
pub const TF_SEG_OPTS_TS: u8 = 0x02; // Include timestamp option.
pub const TF_SEG_DATA_CHECKSUMMED: u8 = 0x04; // ALL data (not the header) is
// checksummed into 'chksum'
pub const TF_SEG_OPTS_WND_SCALE: u8 = 0x08; // Include WND SCALE option

pub const LWIP_TCP_OPT_EOL = 0;
pub const LWIP_TCP_OPT_NOP = 1;
pub const LWIP_TCP_OPT_MSS = 2;
pub const LWIP_TCP_OPT_WS = 3;
pub const LWIP_TCP_OPT_TS = 8;

pub const LWIP_TCP_OPT_LEN_MSS = 4;
pub const LWIP_TCP_OPT_LEN_TS_OUT = 0;
pub const LWIP_TCP_OPT_LEN_WS_OUT = 0;

pub fn LWIP_TCP_OPT_LENGTH(flags: u8) u16 {
    return (if ((flags & TF_SEG_OPTS_MSS) != 0) @as(u16, LWIP_TCP_OPT_LEN_MSS) else 0) +
        (if ((flags & TF_SEG_OPTS_TS) != 0) @as(u16, LWIP_TCP_OPT_LEN_TS_OUT) else 0) +
        (if ((flags & TF_SEG_OPTS_WND_SCALE) != 0) @as(u16, LWIP_TCP_OPT_LEN_WS_OUT) else 0);
}

// This returns a TCP header option for MSS in an u32_t
pub fn TCP_BUILD_MSS_OPTION(mss: u16) u32 {
    return def_z.lwip_htonl(0x02040000 | (@as(u32, mss) & 0xFFFF));
}

pub const TCPWND_MAX = 0xFFFF;
pub fn TCPWND_MIN16(x: u32) u16 {
    return @intCast(x);
}

// The TCP PCB lists.
// List of all TCP PCBs in LISTEN state.
pub const tcp_listen_pcbs_t = extern union {
    listen_pcbs: ?*tcp_pcb_listen,
    pcbs: ?*tcp_pcb,
};

pub const NUM_TCP_PCB_LISTS_NO_TIME_WAIT = 3;
pub const NUM_TCP_PCB_LISTS = 4;

// Axioms about the above lists:
//   1) Every TCP PCB that is not CLOSED is in one of the lists.
//   2) A PCB is only in one of the lists.
//   3) All PCBs in the tcp_listen_pcbs list is in LISTEN state.
//   4) All PCBs in the tcp_tw_pcbs list is in TIME-WAIT state.
// Define two macros, TCP_REG and TCP_RMV that registers a TCP PCB
// with a PCB list or removes a PCB from a list, respectively.

pub fn TCP_REG(pcbs: *?*tcp_pcb, npcb: *tcp_pcb) void {
    npcb.next = pcbs.*;
    pcbs.* = npcb;
    timeouts_z.tcp_timer_needed();
}

pub fn TCP_RMV(pcbs: *?*tcp_pcb, npcb: *tcp_pcb) void {
    if (pcbs.* == npcb) {
        pcbs.* = pcbs.*.?.next;
    } else {
        var tcp_tmp_pcb = pcbs.*;
        while (tcp_tmp_pcb != null) : (tcp_tmp_pcb = tcp_tmp_pcb.?.next) {
            if (tcp_tmp_pcb.?.next == npcb) {
                tcp_tmp_pcb.?.next = npcb.next;
                break;
            }
        }
    }
    npcb.next = null;
}

pub fn TCP_REG_ACTIVE(npcb: *tcp_pcb) void {
    TCP_REG(&tcp_active_pcbs, npcb);
    tcp_active_pcbs_changed = 1;
}

pub fn TCP_RMV_ACTIVE(npcb: *tcp_pcb) void {
    TCP_RMV(&tcp_active_pcbs, npcb);
    tcp_active_pcbs_changed = 1;
}

pub fn TCP_PCB_REMOVE_ACTIVE(pcb: *tcp_pcb) void {
    tcp_pcb_remove(&tcp_active_pcbs, pcb);
    tcp_active_pcbs_changed = 1;
}

pub fn tcp_ack(pcb: *tcp_pcb) void {
    if ((pcb.flags & TF_ACK_DELAY) != 0) {
        pcb.flags &= ~@as(u8, TF_ACK_DELAY);
        pcb.flags |= TF_ACK_NOW;
    } else {
        pcb.flags |= TF_ACK_DELAY;
    }
}

pub fn tcp_ack_now(pcb: *tcp_pcb) void {
    pcb.flags |= TF_ACK_NOW;
}

pub fn tcp_eff_send_mss(sendmss: u16, src: ?*const ip_addr_z.ip_addr_t, dest: *const ip_addr_z.ip_addr_t) u16 {
    return tcp_eff_send_mss_netif(sendmss, ip_z.ip_route(src, dest), dest);
}

fn TCP_KEEP_DUR(pcb: *tcp_pcb) u32 {
    return pcb.keep_cnt *% pcb.keep_intvl;
}
fn TCP_KEEP_INTVL(pcb: *tcp_pcb) u32 {
    return pcb.keep_intvl;
}

// As initial send MSS, we use TCP_MSS but limit it to 536.
const INITIAL_MSS = 536;

const tcp_state_str = [_][*:0]const u8{
    "CLOSED",
    "LISTEN",
    "SYN_SENT",
    "SYN_RCVD",
    "ESTABLISHED",
    "FIN_WAIT_1",
    "FIN_WAIT_2",
    "CLOSE_WAIT",
    "CLOSING",
    "LAST_ACK",
    "TIME_WAIT",
};

pub const TCP_LOCAL_PORT_RANGE_START = 0xc000;
pub const TCP_LOCAL_PORT_RANGE_END = 0xffff;

// last local TCP port
var tcp_port: u16 = TCP_LOCAL_PORT_RANGE_START;

// Incremented every coarse grained timer shot (typically every 500 ms).
pub var tcp_ticks: u32 = 0;
const tcp_backoff = [13]u8{ 1, 2, 3, 4, 5, 6, 7, 7, 7, 7, 7, 7, 7 };
// Times per slowtmr hits
const tcp_persist_backoff = [7]u8{ 3, 6, 12, 24, 48, 96, 120 };

// The TCP PCB lists.

// List of all TCP PCBs bound but not yet (connected || listening)
pub var tcp_bound_pcbs: ?*tcp_pcb = null;
// List of all TCP PCBs in LISTEN state
pub var tcp_listen_pcbs: tcp_listen_pcbs_t = .{ .pcbs = null };
// List of all TCP PCBs that are in a state in which
// they accept or send data.
pub var tcp_active_pcbs: ?*tcp_pcb = null;
// List of all TCP PCBs in TIME-WAIT state
pub var tcp_tw_pcbs: ?*tcp_pcb = null;

// An array with all (non-temporary) PCB lists, mainly used for smaller code size
pub const tcp_pcb_lists = [NUM_TCP_PCB_LISTS]*?*tcp_pcb{ &tcp_listen_pcbs.pcbs, &tcp_bound_pcbs, &tcp_active_pcbs, &tcp_tw_pcbs };

pub var tcp_active_pcbs_changed: u8 = 0;

// Timer counter to handle calling slow-timer from tcp_tmr()
var tcp_timer: u8 = 0;
var tcp_timer_ctr: u8 = 0;

// Initialize this module.
pub fn tcp_init() void {}

// Called periodically to dispatch TCP timers.
pub fn tcp_tmr() void {
    // Call tcp_fasttmr() every 250 ms
    tcp_fasttmr();

    tcp_timer +%= 1;
    if ((tcp_timer & 1) != 0) {
        // Call tcp_slowtmr() every 500 ms, i.e., every other timer
        // tcp_tmr() is called.
        tcp_slowtmr();
    }
}

// Called when a listen pcb is closed. Iterates one pcb list and removes the
// closed listener pcb from pcb->listener if matching.
fn tcp_remove_listener(list: ?*tcp_pcb, lpcb: *tcp_pcb_listen) void {
    var pcb = list;
    while (pcb != null) : (pcb = pcb.?.next) {
        if (pcb.?.listener == lpcb) {
            pcb.?.listener = null;
        }
    }
}

// Called when a listen pcb is closed. Iterates all pcb lists and removes the
// closed listener pcb from pcb->listener if matching.
fn tcp_listen_closed(pcb: *tcp_pcb) void {
    arch_z.LWIP_ASSERT("pcb->state == LISTEN", pcb.state == LISTEN, @src());
    var i: usize = 1;
    while (i < tcp_pcb_lists.len) : (i += 1) {
        tcp_remove_listener(tcp_pcb_lists[i].*, pcb);
    }
}

// Closes the TX side of a connection held by the PCB.
// For tcp_close(), a RST is sent if the application didn't receive all data
// (tcp_recved() not called for all data passed to recv callback).
//
// Listening pcbs are freed and may not be referenced any more.
// Connection pcbs are freed if not yet connected and may not be referenced
// any more. If a connection is established (at least SYN received or in
// a closing state), the connection is closed, and put in a closing state.
// The pcb is then automatically freed in tcp_slowtmr(). It is therefore
// unsafe to reference it.
//
// @param pcb the tcp_pcb to close
// @return ERR_OK if connection has been closed
//         another err_t if closing failed and pcb is not freed
fn tcp_close_shutdown(pcb: *tcp_pcb, rst_on_unacked_data: u8) err_t {
    if (rst_on_unacked_data != 0 and ((pcb.state == ESTABLISHED) or (pcb.state == CLOSE_WAIT))) {
        if ((pcb.refused_data != null) or (pcb.rcv_wnd != TCP_WND_MAX(pcb))) {
            // Not all data received by application, send RST to tell the remote
            // side about this.
            arch_z.LWIP_ASSERT("pcb->flags & TF_RXCLOSED", (pcb.flags & TF_RXCLOSED) != 0, @src());

            // don't call tcp_abort here: we must not deallocate the pcb since
            // that might not be expected when calling tcp_close
            tcp_out_z.tcp_rst(pcb.snd_nxt, pcb.rcv_nxt, &pcb.local_ip, &pcb.remote_ip, pcb.local_port, pcb.remote_port);

            tcp_pcb_purge(pcb);
            TCP_RMV_ACTIVE(pcb);
            if (pcb.state == ESTABLISHED) {
                // move to TIME_WAIT since we close actively
                pcb.state = TIME_WAIT;
                TCP_REG(&tcp_tw_pcbs, pcb);
            } else {
                // CLOSE_WAIT: deallocate the pcb since we already sent a RST for it
                if (tcp_in_z.tcp_input_pcb == pcb) {
                    // prevent using a deallocated pcb: free it from tcp_input later
                    tcp_in_z.tcp_trigger_input_pcb_close();
                } else {
                    memp_z.memp_free(memp_z.MEMP_TCP_PCB, pcb);
                }
            }
            return err_z.ERR_OK;
        }
    }

    // - states which free the pcb are handled here,
    //   - states which send FIN and change state are handled in tcp_close_shutdown_fin()
    switch (pcb.state) {
        CLOSED => {
            // Closing a pcb in the CLOSED state might seem erroneous,
            // however, it is in this state once allocated and as yet unused
            // and the user needs some way to free it should the need arise.
            // Calling tcp_close() with a pcb that has already been closed, (i.e. twice)
            // or for a pcb that has been used and then entered the CLOSED state
            // is erroneous, but this should never happen as the pcb has in those cases
            // been freed, and so any remaining handles are bogus.
            if (pcb.local_port != 0) {
                TCP_RMV(&tcp_bound_pcbs, pcb);
            }
            memp_z.memp_free(memp_z.MEMP_TCP_PCB, pcb);
        },
        LISTEN => {
            tcp_listen_closed(pcb);
            tcp_pcb_remove(&tcp_listen_pcbs.pcbs, pcb);
            memp_z.memp_free(memp_z.MEMP_TCP_PCB_LISTEN, pcb);
        },
        SYN_SENT => {
            TCP_PCB_REMOVE_ACTIVE(pcb);
            memp_z.memp_free(memp_z.MEMP_TCP_PCB, pcb);
        },
        else => {
            return tcp_close_shutdown_fin(pcb);
        },
    }
    return err_z.ERR_OK;
}

fn tcp_close_shutdown_fin(pcb: *tcp_pcb) err_t {
    var err: err_t = undefined;

    switch (pcb.state) {
        SYN_RCVD => {
            err = tcp_out_z.tcp_send_fin(pcb);
            if (err == err_z.ERR_OK) {
                pcb.state = FIN_WAIT_1;
            }
        },
        ESTABLISHED => {
            err = tcp_out_z.tcp_send_fin(pcb);
            if (err == err_z.ERR_OK) {
                pcb.state = FIN_WAIT_1;
            }
        },
        CLOSE_WAIT => {
            err = tcp_out_z.tcp_send_fin(pcb);
            if (err == err_z.ERR_OK) {
                pcb.state = LAST_ACK;
            }
        },
        else => {
            // Has already been closed, do nothing.
            return err_z.ERR_OK;
        },
    }

    if (err == err_z.ERR_OK) {
        // To ensure all data has been sent when tcp_close returns, we have
        // to make sure tcp_output doesn't fail.
        // Since we don't really have to ensure all data has been sent when tcp_close
        // returns (unsent data is sent from tcp timer functions, also), we don't care
        // for the return value of tcp_output for now.
        _ = tcp_out_z.tcp_output(pcb);
    } else if (err == err_z.ERR_MEM) {
        // Mark this pcb for closing. Closing is retried from tcp_tmr.
        pcb.flags |= TF_CLOSEPEND;
    }
    return err;
}

// Closes the connection held by the PCB.
//
// Listening pcbs are freed and may not be referenced any more.
// Connection pcbs are freed if not yet connected and may not be referenced
// any more. If a connection is established (at least SYN received or in
// a closing state), the connection is closed, and put in a closing state.
// The pcb is then automatically freed in tcp_slowtmr(). It is therefore
// unsafe to reference it (unless an error is returned).
//
// @param pcb the tcp_pcb to close
// @return ERR_OK if connection has been closed
//         another err_t if closing failed and pcb is not freed
pub fn tcp_close(pcb: *tcp_pcb) err_t {
    if (pcb.state != LISTEN) {
        // Set a flag not to receive any more data...
        pcb.flags |= TF_RXCLOSED;
    }
    // ... and close
    return tcp_close_shutdown(pcb, 1);
}

// Causes all or part of a full-duplex connection of this PCB to be shut down.
// This doesn't deallocate the PCB unless shutting down both sides!
// Shutting down both sides is the same as calling tcp_close, so if it succeds,
// the PCB should not be referenced any more.
//
// @param pcb PCB to shutdown
// @param shut_rx shut down receive side if this is != 0
// @param shut_tx shut down send side if this is != 0
// @return ERR_OK if shutdown succeeded (or the PCB has already been shut down)
//         another err_t on error.
pub fn tcp_shutdown(pcb: *tcp_pcb, shut_rx: i32, shut_tx: i32) err_t {
    if (pcb.state == LISTEN) {
        return err_z.ERR_CONN;
    }
    if (shut_rx != 0) {
        // shut down the receive side: set a flag not to receive any more data...
        pcb.flags |= TF_RXCLOSED;
        if (shut_tx != 0) {
            // shutting down the tx AND rx side is the same as closing for the raw API
            return tcp_close_shutdown(pcb, 1);
        }
        // ... and free buffered data
        if (pcb.refused_data != null) {
            _ = pbuf_z.pbuf_free(pcb.refused_data);
            pcb.refused_data = null;
        }
    }
    if (shut_tx != 0) {
        // This can't happen twice since if it succeeds, the pcb's state is changed.
        // Only close in these states as the others directly deallocate the PCB
        switch (pcb.state) {
            SYN_RCVD, ESTABLISHED, CLOSE_WAIT => {
                return tcp_close_shutdown(pcb, @intCast(shut_rx));
            },
            else => {
                // Not (yet?) connected, cannot shutdown the TX side as that would bring us
                // into CLOSED state, where the PCB is deallocated.
                return err_z.ERR_CONN;
            },
        }
    }
    return err_z.ERR_OK;
}

// Abandons a connection and optionally sends a RST to the remote
// host.  Deletes the local protocol control block. This is done when
// a connection is killed because of shortage of memory.
//
// @param pcb the tcp_pcb to abort
// @param reset boolean to indicate whether a reset should be sent
pub fn tcp_abandon(pcb: *tcp_pcb, reset: i32) void {
    var seqno: u32 = undefined;
    var ackno: u32 = undefined;
    var errf: ?tcp_err_fn = undefined;
    var errf_arg: ?*anyopaque = undefined;

    // pcb->state LISTEN not allowed here
    arch_z.LWIP_ASSERT("don't call tcp_abort/tcp_abandon for listen-pcbs", pcb.state != LISTEN, @src());
    // Figure out on which TCP PCB list we are, and remove us. If we
    // are in an active state, call the receive function associated with
    // the PCB with a NULL argument, and send an RST to the remote end.
    if (pcb.state == TIME_WAIT) {
        tcp_pcb_remove(&tcp_tw_pcbs, pcb);
        memp_z.memp_free(memp_z.MEMP_TCP_PCB, pcb);
    } else {
        var send_rst: i32 = 0;
        var local_port: u16 = 0;
        var last_state: tcp_state = undefined;
        seqno = pcb.snd_nxt;
        ackno = pcb.rcv_nxt;
        errf = pcb.errf;
        errf_arg = pcb.callback_arg;
        if (pcb.state == CLOSED) {
            if (pcb.local_port != 0) {
                // bound, not yet opened
                TCP_RMV(&tcp_bound_pcbs, pcb);
            }
        } else {
            send_rst = reset;
            local_port = pcb.local_port;
            TCP_PCB_REMOVE_ACTIVE(pcb);
        }
        if (pcb.unacked != null) {
            tcp_segs_free(pcb.unacked);
        }
        if (pcb.unsent != null) {
            tcp_segs_free(pcb.unsent);
        }
        if (pcb.ooseq != null) {
            tcp_segs_free(pcb.ooseq);
        }
        if (send_rst != 0) {
            tcp_out_z.tcp_rst(seqno, ackno, &pcb.local_ip, &pcb.remote_ip, local_port, pcb.remote_port);
        }
        last_state = pcb.state;
        memp_z.memp_free(memp_z.MEMP_TCP_PCB, pcb);
        TCP_EVENT_ERR(last_state, errf, errf_arg, err_z.ERR_ABRT);
    }
}

// Aborts the connection by sending a RST (reset) segment to the remote
// host. The pcb is deallocated. This function never fails.
//
// ATTENTION: When calling this from one of the TCP callbacks, make
// sure you always return ERR_ABRT (and never return ERR_ABRT otherwise
// or you will risk accessing deallocated memory or memory leaks!
//
// @param pcb the tcp pcb to abort
pub fn tcp_abort(pcb: *tcp_pcb) void {
    tcp_abandon(pcb, 1);
}

// Binds the connection to a local port number and IP address. If the
// IP address is not given (i.e., ipaddr == NULL), the IP address of
// the outgoing network interface is used instead.
//
// @param pcb the tcp_pcb to bind (no check is done whether this pcb is
//        already bound!)
// @param ipaddr the local ip address to bind to (use IP4_ADDR_ANY to bind
//        to any local address
// @param port the local port to bind to
// @return ERR_USE if the port is already in use
//         ERR_VAL if bind failed because the PCB is not in a valid state
//         ERR_OK if bound
pub fn tcp_bind(pcb: ?*tcp_pcb, ipaddr_: ?*const ip_addr_z.ip_addr_t, port_: u16) err_t {
    var ipaddr = ipaddr_;
    var port = port_;
    var i: usize = undefined;
    var max_pcb_list: usize = NUM_TCP_PCB_LISTS;

    // Don't propagate NULL pointer (IPv4 ANY) to subsequent functions
    if (ipaddr == null) {
        ipaddr = ip_addr_z.IP4_ADDR_ANY;
    }

    // still need to check for ipaddr == NULL in IPv6 only case
    if ((pcb == null) or (ipaddr == null)) {
        return err_z.ERR_VAL;
    }

    if (arch_z.LWIP_ERROR("tcp_bind: can only bind in state CLOSED", pcb.?.state == CLOSED, @src())) return err_z.ERR_VAL;

    // Unless the REUSEADDR flag is set,
    // we have to check the pcbs in TIME-WAIT state, also.
    // We do not dump TIME_WAIT pcb's; they can still be matched by incoming
    // packets using both local and remote IP addresses and ports to distinguish.
    if (ip_z.ip_get_option(pcb.?, ip_z.SOF_REUSEADDR) != 0) {
        max_pcb_list = NUM_TCP_PCB_LISTS_NO_TIME_WAIT;
    }

    if (port == 0) {
        port = tcp_new_port();
        if (port == 0) {
            return err_z.ERR_BUF;
        }
    } else {
        // Check if the address already is in use (on all lists)
        i = 0;
        while (i < max_pcb_list) : (i += 1) {
            var cpcb = tcp_pcb_lists[i].*;
            while (cpcb != null) : (cpcb = cpcb.?.next) {
                if (cpcb.?.local_port == port) {
                    // Omit checking for the same port if both pcbs have REUSEADDR set.
                    // For SO_REUSEADDR, the duplicate-check for a 5-tuple is done in
                    // tcp_connect.
                    if (ip_z.ip_get_option(pcb.?, ip_z.SOF_REUSEADDR) == 0 or
                        ip_z.ip_get_option(cpcb.?, ip_z.SOF_REUSEADDR) == 0)
                    {
                        // @todo: check accept_any_ip_version
                        if ((ip_addr_z.IP_IS_V6(ipaddr) == ip_addr_z.IP_IS_V6_VAL(cpcb.?.local_ip)) and
                            (ip_addr_z.ip_addr_isany(&cpcb.?.local_ip) or
                                ip_addr_z.ip_addr_isany(ipaddr) or
                                ip_addr_z.ip_addr_cmp(&cpcb.?.local_ip, ipaddr.?)))
                        {
                            return err_z.ERR_USE;
                        }
                    }
                }
            }
        }
    }

    if (!ip_addr_z.ip_addr_isany(ipaddr)) {
        ip_addr_z.ip_addr_set(&pcb.?.local_ip, ipaddr);
    }
    pcb.?.local_port = port;
    TCP_REG(&tcp_bound_pcbs, pcb.?);
    return err_z.ERR_OK;
}

// Default accept callback if no accept callback is specified by the user.
fn tcp_accept_null(arg: ?*anyopaque, pcb: ?*tcp_pcb, err: err_t) err_t {
    _ = arg;
    _ = err;

    if (pcb != null) {
        tcp_abort(pcb.?);
    }

    return err_z.ERR_ABRT;
}

// Set the state of the connection to be LISTEN, which means that it
// is able to accept incoming connections. The protocol control block
// is reallocated in order to consume less memory. Setting the
// connection to LISTEN is an irreversible process.
//
// @param pcb the original tcp_pcb
// @param backlog the incoming connections queue limit
// @return tcp_pcb used for listening, consumes less memory.
//
// @note The original tcp_pcb is freed. This function therefore has to be
//       called like this:
//             tpcb = tcp_listen_with_backlog(tpcb, backlog);
pub fn tcp_listen_with_backlog(pcb: *tcp_pcb, backlog: u8) ?*tcp_pcb {
    return tcp_listen_with_backlog_and_err(pcb, backlog, null);
}

// Set the state of the connection to be LISTEN, which means that it
// is able to accept incoming connections. The protocol control block
// is reallocated in order to consume less memory. Setting the
// connection to LISTEN is an irreversible process.
//
// @param pcb the original tcp_pcb
// @param backlog the incoming connections queue limit
// @param err when NULL is returned, this contains the error reason
// @return tcp_pcb used for listening, consumes less memory.
//
// @note The original tcp_pcb is freed. This function therefore has to be
//       called like this:
//             tpcb = tcp_listen_with_backlog_and_err(tpcb, backlog, &err);
pub fn tcp_listen_with_backlog_and_err(pcb: *tcp_pcb, backlog: u8, err: ?*err_t) ?*tcp_pcb {
    var lpcb: ?*tcp_pcb_listen = null;
    var res: err_t = undefined;

    _ = backlog;
    done: {
        if (arch_z.LWIP_ERROR("tcp_listen: pcb already connected", pcb.state == CLOSED, @src())) {
            res = err_z.ERR_CLSD;
            break :done;
        }

        // already listening?
        if (pcb.state == LISTEN) {
            lpcb = pcb;
            res = err_z.ERR_ALREADY;
            break :done;
        }
        if (ip_z.ip_get_option(pcb, ip_z.SOF_REUSEADDR) != 0) {
            // Since SOF_REUSEADDR allows reusing a local address before the pcb's usage
            // is declared (listen-/connection-pcb), we have to make sure now that
            // this port is only used once for every local IP.
            lpcb = tcp_listen_pcbs.listen_pcbs;
            while (lpcb != null) : (lpcb = lpcb.?.next) {
                if ((lpcb.?.local_port == pcb.local_port) and
                    ip_addr_z.ip_addr_cmp(&lpcb.?.local_ip, &pcb.local_ip))
                {
                    // this address/port is already used
                    lpcb = null;
                    res = err_z.ERR_USE;
                    break :done;
                }
            }
        }
        lpcb = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_TCP_PCB_LISTEN)));
        if (lpcb == null) {
            res = err_z.ERR_MEM;
            break :done;
        }
        lpcb.?.callback_arg = pcb.callback_arg;
        lpcb.?.local_port = pcb.local_port;
        lpcb.?.state = LISTEN;
        lpcb.?.prio = pcb.prio;
        lpcb.?.so_options = pcb.so_options;
        lpcb.?.ttl = pcb.ttl;
        lpcb.?.tos = pcb.tos;
        ip_addr_z.ip_addr_copy(&lpcb.?.local_ip, pcb.local_ip);
        if (pcb.local_port != 0) {
            TCP_RMV(&tcp_bound_pcbs, pcb);
        }
        memp_z.memp_free(memp_z.MEMP_TCP_PCB, pcb);
        lpcb.?.accept = tcp_accept_null;
        TCP_REG(&tcp_listen_pcbs.pcbs, lpcb.?);
        res = err_z.ERR_OK;
    }
    if (err != null) {
        err.?.* = res;
    }
    return lpcb;
}

// Update the state that tracks the available window space to advertise.
//
// Returns how much extra window would be advertised if we sent an
// update now.
pub fn tcp_update_rcv_ann_wnd(pcb: *tcp_pcb) u32 {
    const new_right_edge: u32 = pcb.rcv_nxt +% pcb.rcv_wnd;

    if (TCP_SEQ_GEQ(new_right_edge, pcb.rcv_ann_right_edge +% @min(opt_z.TCP_WND / 2, pcb.mss))) {
        // we can advertise more window
        pcb.rcv_ann_wnd = pcb.rcv_wnd;
        return new_right_edge -% pcb.rcv_ann_right_edge;
    } else {
        if (TCP_SEQ_GT(pcb.rcv_nxt, pcb.rcv_ann_right_edge)) {
            // Can happen due to other end sending out of advertised window,
            // but within actual available (but not yet advertised) window
            pcb.rcv_ann_wnd = 0;
        } else {
            // keep the right edge of window constant
            const new_rcv_ann_wnd: u32 = pcb.rcv_ann_right_edge -% pcb.rcv_nxt;
            arch_z.LWIP_ASSERT("new_rcv_ann_wnd <= 0xffff", new_rcv_ann_wnd <= 0xffff, @src());
            pcb.rcv_ann_wnd = @intCast(new_rcv_ann_wnd);
        }
        return 0;
    }
}

// This function should be called by the application when it has
// processed the data. The purpose is to advertise a larger window
// when the data has been processed.
//
// @param pcb the tcp_pcb for which data is read
// @param len the amount of bytes that have been read by the application
pub fn tcp_recved(pcb: *tcp_pcb, len: u16) void {
    var wnd_inflation: i32 = undefined;

    // pcb->state LISTEN not allowed here
    arch_z.LWIP_ASSERT("don't call tcp_recved for listen-pcbs", pcb.state != LISTEN, @src());

    pcb.rcv_wnd +%= len;
    if (pcb.rcv_wnd > TCP_WND_MAX(pcb)) {
        pcb.rcv_wnd = @intCast(TCP_WND_MAX(pcb));
    } else if (pcb.rcv_wnd == 0) {
        // rcv_wnd overflowed
        if ((pcb.state == CLOSE_WAIT) or (pcb.state == LAST_ACK)) {
            // In passive close, we allow this, since the FIN bit is added to rcv_wnd
            // by the stack itself, since it is not mandatory for an application
            // to call tcp_recved() for the FIN bit, but e.g. the netconn API does so.
            pcb.rcv_wnd = @intCast(TCP_WND_MAX(pcb));
        } else {
            arch_z.LWIP_ASSERT("tcp_recved: len wrapped rcv_wnd\n", false, @src());
        }
    }

    wnd_inflation = @intCast(tcp_update_rcv_ann_wnd(pcb));

    // If the change in the right edge of window is significant (default
    // watermark is TCP_WND/4), then send an explicit update now.
    // Otherwise wait for a packet to be sent in the normal course of
    // events (or more window to be available later)
    if (wnd_inflation >= opt_z.TCP_WND_UPDATE_THRESHOLD) {
        tcp_ack_now(pcb);
        _ = tcp_out_z.tcp_output(pcb);
    }
}

// Allocate a new local TCP port.
//
// @return a new (free) local TCP port number
fn tcp_new_port() u16 {
    var n: u16 = 0;

    again: while (true) {
        const old = tcp_port;
        tcp_port +%= 1;
        if (old == TCP_LOCAL_PORT_RANGE_END) {
            tcp_port = TCP_LOCAL_PORT_RANGE_START;
        }
        // Check all PCB lists.
        var i: u8 = 0;
        while (i < NUM_TCP_PCB_LISTS) : (i += 1) {
            var pcb = tcp_pcb_lists[i].*;
            while (pcb != null) : (pcb = pcb.?.next) {
                if (pcb.?.local_port == tcp_port) {
                    n += 1;
                    if (n > (TCP_LOCAL_PORT_RANGE_END - TCP_LOCAL_PORT_RANGE_START)) {
                        return 0;
                    }
                    continue :again;
                }
            }
        }
        return tcp_port;
    }
}

// Connects to another host. The function given as the "connected"
// argument will be called when the connection has been established.
//
// @param pcb the tcp_pcb used to establish the connection
// @param ipaddr the remote ip address to connect to
// @param port the remote tcp port to connect to
// @param connected callback function to call when connected (on error,
//                    the err calback will be called)
// @return ERR_VAL if invalid arguments are given
//         ERR_OK if connect request has been sent
//         other err_t values if connect request couldn't be sent
pub fn tcp_connect(pcb: ?*tcp_pcb, ipaddr: ?*const ip_addr_z.ip_addr_t, port: u16, connected: ?tcp_connected_fn) err_t {
    var netif: ?*netif_z.netif = null;
    var ret: err_t = undefined;
    var iss: u32 = undefined;
    var old_local_port: u16 = undefined;

    if ((pcb == null) or (ipaddr == null)) {
        return err_z.ERR_VAL;
    }
    const p = pcb.?;

    if (arch_z.LWIP_ERROR("tcp_connect: can only connect from state CLOSED", p.state == CLOSED, @src())) return err_z.ERR_ISCONN;

    ip_addr_z.ip_addr_set(&p.remote_ip, ipaddr);
    p.remote_port = port;

    // check if we have a route to the remote host
    if (ip_addr_z.ip_addr_isany(&p.local_ip)) {
        // no local IP address set, yet.
        netif = ip_z.ip_route(&p.local_ip, &p.remote_ip);
        const local_ip: ?*const ip_addr_z.ip_addr_t = if (netif != null) netif_z.netif_ip_addr4(netif.?) else null;
        if ((netif == null) or (local_ip == null)) {
            // Don't even try to send a SYN packet if we have no route
            // since that will fail.
            return err_z.ERR_RTE;
        }
        // Use the address as local address of the pcb.
        ip_addr_z.ip_addr_copy(&p.local_ip, local_ip.?.*);
    } else {
        netif = ip_z.ip_route(&p.local_ip, &p.remote_ip);
        if (netif == null) {
            // Don't even try to send a SYN packet if we have no route
            // since that will fail.
            return err_z.ERR_RTE;
        }
    }
    arch_z.LWIP_ASSERT("netif != NULL", netif != null, @src());

    old_local_port = p.local_port;
    if (p.local_port == 0) {
        p.local_port = tcp_new_port();
        if (p.local_port == 0) {
            return err_z.ERR_BUF;
        }
    } else {
        if (ip_z.ip_get_option(p, ip_z.SOF_REUSEADDR) != 0) {
            // Since SOF_REUSEADDR allows reusing a local address, we have to make sure
            // now that the 5-tuple is unique.
            // Don't check listen- and bound-PCBs, check active- and TIME-WAIT PCBs.
            var i: usize = 2;
            while (i < NUM_TCP_PCB_LISTS) : (i += 1) {
                var cpcb = tcp_pcb_lists[i].*;
                while (cpcb != null) : (cpcb = cpcb.?.next) {
                    if ((cpcb.?.local_port == p.local_port) and
                        (cpcb.?.remote_port == port) and
                        ip_addr_z.ip_addr_cmp(&cpcb.?.local_ip, &p.local_ip) and
                        ip_addr_z.ip_addr_cmp(&cpcb.?.remote_ip, ipaddr.?))
                    {
                        // linux returns EISCONN here, but ERR_USE should be OK for us
                        return err_z.ERR_USE;
                    }
                }
            }
        }
    }

    iss = tcp_next_iss(p);
    p.rcv_nxt = 0;
    p.snd_nxt = iss;
    p.lastack = iss -% 1;
    p.snd_wl2 = iss -% 1;
    p.snd_lbb = iss -% 1;
    // Start with a window that does not need scaling. When window scaling is
    // enabled and used, the window is enlarged when both sides agree on scaling.
    p.rcv_ann_wnd = TCPWND_MIN16(opt_z.TCP_WND);
    p.rcv_wnd = p.rcv_ann_wnd;
    p.rcv_ann_right_edge = p.rcv_nxt;
    p.snd_wnd = opt_z.TCP_WND;
    // As initial send MSS, we use TCP_MSS but limit it to 536.
    // The send MSS is updated when an MSS option is received.
    p.mss = INITIAL_MSS;
    p.mss = tcp_eff_send_mss_netif(p.mss, netif, &p.remote_ip);
    p.cwnd = 1;
    p.connected = connected;

    // Send a SYN together with the MSS option.
    ret = tcp_out_z.tcp_enqueue_flags(p, tcp_p.TCP_SYN);
    if (ret == err_z.ERR_OK) {
        // SYN segment was enqueued, changed the pcbs state now
        p.state = SYN_SENT;
        if (old_local_port != 0) {
            TCP_RMV(&tcp_bound_pcbs, p);
        }
        TCP_REG_ACTIVE(p);

        _ = tcp_out_z.tcp_output(p);
    }
    return ret;
}

// Called every 500 ms and implements the retransmission timer and the timer that
// removes PCBs that have been in TIME-WAIT for enough time. It also increments
// various timers such as the inactivity timer in each PCB.
//
// Automatically called from tcp_tmr().
pub fn tcp_slowtmr() void {
    var pcb: ?*tcp_pcb = undefined;
    var prev: ?*tcp_pcb = undefined;
    var eff_wnd: tcpwnd_size_t = undefined;
    var pcb_remove: u8 = undefined; // flag if a PCB should be removed
    var pcb_reset: u8 = undefined; // flag if a RST should be sent when removing
    var err: err_t = undefined;

    err = err_z.ERR_OK;

    tcp_ticks +%= 1;
    tcp_timer_ctr +%= 1;

    tcp_slowtmr_start: while (true) {
        // Steps through all of the active PCBs.
        prev = null;
        pcb = tcp_active_pcbs;
        if (pcb == null) {}
        while (pcb != null) {
            arch_z.LWIP_ASSERT("tcp_slowtmr: active pcb->state != CLOSED\n", pcb.?.state != CLOSED, @src());
            arch_z.LWIP_ASSERT("tcp_slowtmr: active pcb->state != LISTEN\n", pcb.?.state != LISTEN, @src());
            arch_z.LWIP_ASSERT("tcp_slowtmr: active pcb->state != TIME-WAIT\n", pcb.?.state != TIME_WAIT, @src());
            if (pcb.?.last_timer == tcp_timer_ctr) {
                // skip this pcb, we have already processed it
                pcb = pcb.?.next;
                continue;
            }
            pcb.?.last_timer = tcp_timer_ctr;

            pcb_remove = 0;
            pcb_reset = 0;

            if (pcb.?.state == SYN_SENT and pcb.?.nrtx >= opt_z.TCP_SYNMAXRTX) {
                pcb_remove += 1;
            } else if (pcb.?.nrtx >= opt_z.TCP_MAXRTX) {
                pcb_remove += 1;
            } else {
                if (pcb.?.persist_backoff > 0) {
                    // If snd_wnd is zero, use persist timer to send 1 byte probes
                    // instead of using the standard retransmission mechanism.
                    const backoff_cnt: u8 = tcp_persist_backoff[pcb.?.persist_backoff - 1];
                    if (pcb.?.persist_cnt < backoff_cnt) {
                        pcb.?.persist_cnt += 1;
                    }
                    if (pcb.?.persist_cnt >= backoff_cnt) {
                        if (tcp_out_z.tcp_zero_window_probe(pcb.?) == err_z.ERR_OK) {
                            pcb.?.persist_cnt = 0;
                            if (pcb.?.persist_backoff < tcp_persist_backoff.len) {
                                pcb.?.persist_backoff += 1;
                            }
                        }
                    }
                } else {
                    // Increase the retransmission timer if it is running
                    if (pcb.?.rtime >= 0) {
                        pcb.?.rtime += 1;
                    }

                    if (pcb.?.unacked != null and pcb.?.rtime >= pcb.?.rto) {
                        // Time for a retransmission.

                        // Double retransmission time-out unless we are trying to
                        // connect to somebody (i.e., we are in SYN_SENT).
                        if (pcb.?.state != SYN_SENT) {
                            const backoff_idx: u8 = @min(pcb.?.nrtx, tcp_backoff.len - 1);
                            pcb.?.rto = @truncate(((@as(i32, pcb.?.sa) >> 3) + pcb.?.sv) << @as(u5, @intCast(tcp_backoff[backoff_idx])));
                        }

                        // Reset the retransmission timer.
                        pcb.?.rtime = 0;

                        // Reduce congestion window and ssthresh.
                        eff_wnd = @min(pcb.?.cwnd, pcb.?.snd_wnd);
                        pcb.?.ssthresh = eff_wnd >> 1;
                        if (pcb.?.ssthresh < (pcb.?.mss << 1)) {
                            pcb.?.ssthresh = (pcb.?.mss << 1);
                        }
                        pcb.?.cwnd = pcb.?.mss;

                        // The following needs to be called AFTER cwnd is set to one
                        // mss - STJ
                        tcp_out_z.tcp_rexmit_rto(pcb.?);
                    }
                }
            }
            // Check if this PCB has stayed too long in FIN-WAIT-2
            if (pcb.?.state == FIN_WAIT_2) {
                // If this PCB is in FIN_WAIT_2 because of SHUT_WR don't let it time out.
                if ((pcb.?.flags & TF_RXCLOSED) != 0) {
                    // PCB was fully closed (either through close() or SHUT_RDWR):
                    // normal FIN-WAIT timeout handling.
                    if ((tcp_ticks -% pcb.?.tmr) >
                        TCP_FIN_WAIT_TIMEOUT / TCP_SLOW_INTERVAL)
                    {
                        pcb_remove += 1;
                    }
                }
            }

            // Check if KEEPALIVE should be sent
            if (ip_z.ip_get_option(pcb.?, ip_z.SOF_KEEPALIVE) != 0 and
                ((pcb.?.state == ESTABLISHED) or
                    (pcb.?.state == CLOSE_WAIT)))
            {
                if ((tcp_ticks -% pcb.?.tmr) >
                    (pcb.?.keep_idle +% TCP_KEEP_DUR(pcb.?)) / TCP_SLOW_INTERVAL)
                {
                    pcb_remove += 1;
                    pcb_reset += 1;
                } else if ((tcp_ticks -% pcb.?.tmr) >
                    (pcb.?.keep_idle +% @as(u32, pcb.?.keep_cnt_sent) *% TCP_KEEP_INTVL(pcb.?)) / TCP_SLOW_INTERVAL)
                {
                    err = tcp_out_z.tcp_keepalive(pcb.?);
                    if (err == err_z.ERR_OK) {
                        pcb.?.keep_cnt_sent += 1;
                    }
                }
            }

            // If this PCB has queued out of sequence data, but has been
            // inactive for too long, will drop the data (it will eventually
            // be retransmitted).
            if (pcb.?.ooseq != null and
                tcp_ticks -% pcb.?.tmr >= @as(u32, @intCast(pcb.?.rto)) * TCP_OOSEQ_TIMEOUT)
            {
                tcp_segs_free(pcb.?.ooseq);
                pcb.?.ooseq = null;
            }

            // Check if this PCB has stayed too long in SYN-RCVD
            if (pcb.?.state == SYN_RCVD) {
                if ((tcp_ticks -% pcb.?.tmr) >
                    TCP_SYN_RCVD_TIMEOUT / TCP_SLOW_INTERVAL)
                {
                    pcb_remove += 1;
                }
            }

            // Check if this PCB has stayed too long in LAST-ACK
            if (pcb.?.state == LAST_ACK) {
                if ((tcp_ticks -% pcb.?.tmr) > 2 * TCP_MSL / TCP_SLOW_INTERVAL) {
                    pcb_remove += 1;
                }
            }

            // If the PCB should be removed, do it.
            if (pcb_remove != 0) {
                var pcb2: *tcp_pcb = undefined;
                const err_fn = pcb.?.errf;
                var err_arg: ?*anyopaque = undefined;
                var last_state: tcp_state = undefined;
                tcp_pcb_purge(pcb.?);
                // Remove PCB from tcp_active_pcbs list.
                if (prev != null) {
                    arch_z.LWIP_ASSERT("tcp_slowtmr: middle tcp != tcp_active_pcbs", pcb != tcp_active_pcbs, @src());
                    prev.?.next = pcb.?.next;
                } else {
                    // This PCB was the first.
                    arch_z.LWIP_ASSERT("tcp_slowtmr: first pcb == tcp_active_pcbs", tcp_active_pcbs == pcb, @src());
                    tcp_active_pcbs = pcb.?.next;
                }

                if (pcb_reset != 0) {
                    tcp_out_z.tcp_rst(pcb.?.snd_nxt, pcb.?.rcv_nxt, &pcb.?.local_ip, &pcb.?.remote_ip, pcb.?.local_port, pcb.?.remote_port);
                }

                err_arg = pcb.?.callback_arg;
                last_state = pcb.?.state;
                pcb2 = pcb.?;
                pcb = pcb.?.next;
                memp_z.memp_free(memp_z.MEMP_TCP_PCB, pcb2);

                tcp_active_pcbs_changed = 0;
                TCP_EVENT_ERR(last_state, err_fn, err_arg, err_z.ERR_ABRT);
                if (tcp_active_pcbs_changed != 0) {
                    continue :tcp_slowtmr_start;
                }
            } else {
                // get the 'next' element now and work with 'prev' below (in case of abort)
                prev = pcb;
                pcb = pcb.?.next;

                // We check if we should poll the connection.
                prev.?.polltmr +%= 1;
                if (prev.?.polltmr >= prev.?.pollinterval) {
                    prev.?.polltmr = 0;
                    tcp_active_pcbs_changed = 0;
                    err = TCP_EVENT_POLL(prev.?);
                    if (tcp_active_pcbs_changed != 0) {
                        continue :tcp_slowtmr_start;
                    }
                    // if err == ERR_ABRT, 'prev' is already deallocated
                    if (err == err_z.ERR_OK) {
                        _ = tcp_out_z.tcp_output(prev.?);
                    }
                }
            }
        }
        break;
    }

    // Steps through all of the TIME-WAIT PCBs.
    prev = null;
    pcb = tcp_tw_pcbs;
    while (pcb != null) {
        arch_z.LWIP_ASSERT("tcp_slowtmr: TIME-WAIT pcb->state == TIME-WAIT", pcb.?.state == TIME_WAIT, @src());
        pcb_remove = 0;

        // Check if this PCB has stayed long enough in TIME-WAIT
        if ((tcp_ticks -% pcb.?.tmr) > 2 * TCP_MSL / TCP_SLOW_INTERVAL) {
            pcb_remove += 1;
        }

        // If the PCB should be removed, do it.
        if (pcb_remove != 0) {
            var pcb2: *tcp_pcb = undefined;
            tcp_pcb_purge(pcb.?);
            // Remove PCB from tcp_tw_pcbs list.
            if (prev != null) {
                arch_z.LWIP_ASSERT("tcp_slowtmr: middle tcp != tcp_tw_pcbs", pcb != tcp_tw_pcbs, @src());
                prev.?.next = pcb.?.next;
            } else {
                // This PCB was the first.
                arch_z.LWIP_ASSERT("tcp_slowtmr: first pcb == tcp_tw_pcbs", tcp_tw_pcbs == pcb, @src());
                tcp_tw_pcbs = pcb.?.next;
            }
            pcb2 = pcb.?;
            pcb = pcb.?.next;
            memp_z.memp_free(memp_z.MEMP_TCP_PCB, pcb2);
        } else {
            prev = pcb;
            pcb = pcb.?.next;
        }
    }
}

// Is called every TCP_FAST_INTERVAL (250 ms) and process data previously
// "refused" by upper layer (application) and sends delayed ACKs.
//
// Automatically called from tcp_tmr().
pub fn tcp_fasttmr() void {
    tcp_timer_ctr +%= 1;

    tcp_fasttmr_start: while (true) {
        var pcb = tcp_active_pcbs;

        while (pcb != null) {
            if (pcb.?.last_timer != tcp_timer_ctr) {
                pcb.?.last_timer = tcp_timer_ctr;
                // send delayed ACKs
                if ((pcb.?.flags & TF_ACK_DELAY) != 0) {
                    tcp_ack_now(pcb.?);
                    _ = tcp_out_z.tcp_output(pcb.?);
                    pcb.?.flags &= ~@as(u8, TF_ACK_DELAY | TF_ACK_NOW);
                }
                // send pending FIN
                if ((pcb.?.flags & TF_CLOSEPEND) != 0) {
                    pcb.?.flags &= ~@as(u8, TF_CLOSEPEND);
                    _ = tcp_close_shutdown_fin(pcb.?);
                }

                const next = pcb.?.next;

                // If there is data which was previously "refused" by upper layer
                if (pcb.?.refused_data != null) {
                    tcp_active_pcbs_changed = 0;
                    _ = tcp_process_refused_data(pcb.?);
                    if (tcp_active_pcbs_changed != 0) {
                        // application callback has changed the pcb list: restart the loop
                        continue :tcp_fasttmr_start;
                    }
                }
                pcb = next;
            } else {
                pcb = pcb.?.next;
            }
        }
        break;
    }
}

// Call tcp_output for all active pcbs that have TF_NAGLEMEMERR set
pub fn tcp_txnow() void {
    var pcb = tcp_active_pcbs;
    while (pcb != null) : (pcb = pcb.?.next) {
        if ((pcb.?.flags & TF_NAGLEMEMERR) != 0) {
            _ = tcp_out_z.tcp_output(pcb.?);
        }
    }
}

// Pass pcb->refused_data to the recv callback
pub fn tcp_process_refused_data(pcb: *tcp_pcb) err_t {
    {
        var err: err_t = undefined;
        const refused_flags: u8 = pcb.refused_data.?.flags;
        // set pcb->refused_data to NULL in case the callback frees it and then
        // closes the pcb
        const refused_data = pcb.refused_data;
        pcb.refused_data = null;
        // Notify again application with data previously received.
        err = TCP_EVENT_RECV(pcb, refused_data, err_z.ERR_OK);
        if (err == err_z.ERR_OK) {
            // did refused_data include a FIN?
            if ((refused_flags & pbuf_z.PBUF_FLAG_TCP_FIN) != 0) {
                // correct rcv_wnd as the application won't call tcp_recved()
                // for the FIN's seqno
                if (pcb.rcv_wnd != TCP_WND_MAX(pcb)) {
                    pcb.rcv_wnd += 1;
                }
                err = TCP_EVENT_CLOSED(pcb);
                if (err == err_z.ERR_ABRT) {
                    return err_z.ERR_ABRT;
                }
            }
        } else if (err == err_z.ERR_ABRT) {
            // if err == ERR_ABRT, 'pcb' is already deallocated
            // Drop incoming packets because pcb is "full" (only if the incoming
            // segment contains data).
            return err_z.ERR_ABRT;
        } else {
            // data is still refused, pbuf is still valid (go on for ACK-only packets)
            pcb.refused_data = refused_data;
            return err_z.ERR_INPROGRESS;
        }
    }
    return err_z.ERR_OK;
}

// Deallocates a list of TCP segments (tcp_seg structures).
//
// @param seg tcp_seg list of TCP segments to free
pub fn tcp_segs_free(seg_: ?*tcp_seg) void {
    var seg = seg_;
    while (seg != null) {
        const next = seg.?.next;
        tcp_seg_free(seg);
        seg = next;
    }
}

// Frees a TCP segment (tcp_seg structure).
//
// @param seg single tcp_seg to free
pub fn tcp_seg_free(seg: ?*tcp_seg) void {
    if (seg != null) {
        if (seg.?.p != null) {
            _ = pbuf_z.pbuf_free(seg.?.p);
        }
        memp_z.memp_free(memp_z.MEMP_TCP_SEG, seg);
    }
}

// Sets the priority of a connection.
//
// @param pcb the tcp_pcb to manipulate
// @param prio new priority
pub fn tcp_setprio(pcb: *tcp_pcb, prio: u8) void {
    pcb.prio = prio;
}

// Returns a copy of the given TCP segment.
// The pbuf and data are not copied, only the pointers
//
// @param seg the old tcp_seg
// @return a copy of seg
pub fn tcp_seg_copy(seg: *tcp_seg) ?*tcp_seg {
    const cseg: *tcp_seg = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_TCP_SEG) orelse {
        return null;
    }));
    cseg.* = seg.*;
    pbuf_z.pbuf_ref(cseg.p);
    return cseg;
}

// Default receive callback that is called if the user didn't register
// a recv callback for the pcb.
pub fn tcp_recv_null(arg: ?*anyopaque, pcb: *tcp_pcb, p: ?*pbuf_z.pbuf, err: err_t) err_t {
    _ = arg;
    if (p != null) {
        tcp_recved(pcb, p.?.tot_len);
        _ = pbuf_z.pbuf_free(p);
    } else if (err == err_z.ERR_OK) {
        return tcp_close(pcb);
    }
    return err_z.ERR_OK;
}

// Kills the oldest active connection that has the same or lower priority than
// 'prio'.
//
// @param prio minimum priority
fn tcp_kill_prio(prio: u8) void {
    var inactive: ?*tcp_pcb = undefined;
    var inactivity: u32 = undefined;
    var mprio: u8 = undefined;

    mprio = @min(TCP_PRIO_MAX, prio);

    // We kill the oldest active connection that has lower priority than prio.
    inactivity = 0;
    inactive = null;
    var pcb = tcp_active_pcbs;
    while (pcb != null) : (pcb = pcb.?.next) {
        if (pcb.?.prio <= mprio and
            (tcp_ticks -% pcb.?.tmr) >= inactivity)
        {
            inactivity = tcp_ticks -% pcb.?.tmr;
            inactive = pcb;
            mprio = pcb.?.prio;
        }
    }
    if (inactive != null) {
        tcp_abort(inactive.?);
    }
}

// Kills the oldest connection that is in specific state.
// Called from tcp_alloc() for LAST_ACK and CLOSING if no more connections are available.
fn tcp_kill_state(state: tcp_state) void {
    var inactive: ?*tcp_pcb = undefined;
    var inactivity: u32 = undefined;

    arch_z.LWIP_ASSERT("invalid state", (state == CLOSING) or (state == LAST_ACK), @src());

    inactivity = 0;
    inactive = null;
    // Go through the list of active pcbs and get the oldest pcb that is in state
    // CLOSING/LAST_ACK.
    var pcb = tcp_active_pcbs;
    while (pcb != null) : (pcb = pcb.?.next) {
        if (pcb.?.state == state) {
            if ((tcp_ticks -% pcb.?.tmr) >= inactivity) {
                inactivity = tcp_ticks -% pcb.?.tmr;
                inactive = pcb;
            }
        }
    }
    if (inactive != null) {
        // Don't send a RST, since no data is lost.
        tcp_abandon(inactive.?, 0);
    }
}

// Kills the oldest connection that is in TIME_WAIT state.
// Called from tcp_alloc() if no more connections are available.
fn tcp_kill_timewait() void {
    var inactive: ?*tcp_pcb = undefined;
    var inactivity: u32 = undefined;

    inactivity = 0;
    inactive = null;
    // Go through the list of TIME_WAIT pcbs and get the oldest pcb.
    var pcb = tcp_tw_pcbs;
    while (pcb != null) : (pcb = pcb.?.next) {
        if ((tcp_ticks -% pcb.?.tmr) >= inactivity) {
            inactivity = tcp_ticks -% pcb.?.tmr;
            inactive = pcb;
        }
    }
    if (inactive != null) {
        tcp_abort(inactive.?);
    }
}

// Allocate a new tcp_pcb structure.
//
// @param prio priority for the new pcb
// @return a new tcp_pcb that initially is in state CLOSED
pub fn tcp_alloc(prio: u8) ?*tcp_pcb {
    var pcb: ?*tcp_pcb = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_TCP_PCB)));
    if (pcb == null) {
        // Try killing oldest connection in TIME-WAIT.
        tcp_kill_timewait();
        // Try to allocate a tcp_pcb again.
        pcb = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_TCP_PCB)));
        if (pcb == null) {
            // Try killing oldest connection in LAST-ACK (these wouldn't go to TIME-WAIT).
            tcp_kill_state(LAST_ACK);
            // Try to allocate a tcp_pcb again.
            pcb = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_TCP_PCB)));
            if (pcb == null) {
                // Try killing oldest connection in CLOSING.
                tcp_kill_state(CLOSING);
                // Try to allocate a tcp_pcb again.
                pcb = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_TCP_PCB)));
                if (pcb == null) {
                    // Try killing active connections with lower priority than the new one.
                    tcp_kill_prio(prio);
                    // Try to allocate a tcp_pcb again.
                    pcb = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_TCP_PCB)));
                    if (pcb != null) {
                        // adjust err stats: memp_malloc failed multiple times before
                    }
                }
                if (pcb != null) {
                    // adjust err stats: memp_malloc failed multiple times before
                }
            }
            if (pcb != null) {
                // adjust err stats: memp_malloc failed multiple times before
            }
        }
        if (pcb != null) {
            // adjust err stats: memp_malloc failed above
        }
    }
    if (pcb != null) {
        // zero out the whole pcb, so there is no need to initialize members to zero
        arch_z.memset(pcb.?, 0, @sizeOf(tcp_pcb));
        pcb.?.prio = prio;
        pcb.?.snd_buf = opt_z.TCP_SND_BUF;
        // Start with a window that does not need scaling. When window scaling is
        // enabled and used, the window is enlarged when both sides agree on scaling.
        pcb.?.rcv_ann_wnd = TCPWND_MIN16(opt_z.TCP_WND);
        pcb.?.rcv_wnd = pcb.?.rcv_ann_wnd;
        pcb.?.ttl = opt_z.TCP_TTL;
        // As initial send MSS, we use TCP_MSS but limit it to 536.
        // The send MSS is updated when an MSS option is received.
        pcb.?.mss = INITIAL_MSS;
        pcb.?.rto = 3000 / TCP_SLOW_INTERVAL;
        pcb.?.sv = 3000 / TCP_SLOW_INTERVAL;
        pcb.?.rtime = -1;
        pcb.?.cwnd = 1;
        pcb.?.tmr = tcp_ticks;
        pcb.?.last_timer = tcp_timer_ctr;

        // RFC 5681 recommends setting ssthresh abritrarily high and gives an example
        // of using the largest advertised receive window.  We've seen complications with
        // receiving TCPs that use window scaling and/or window auto-tuning where the
        // initial advertised window is very small and then grows rapidly once the
        // connection is established. To avoid these complications, we set ssthresh to the
        // largest effective cwnd (amount of in-flight data) that the sender can have.
        pcb.?.ssthresh = opt_z.TCP_SND_BUF;

        pcb.?.recv = tcp_recv_null;

        // Init KEEPALIVE timer
        pcb.?.keep_idle = TCP_KEEPIDLE_DEFAULT;

        pcb.?.keep_intvl = TCP_KEEPINTVL_DEFAULT;
        pcb.?.keep_cnt = TCP_KEEPCNT_DEFAULT;
    }
    return pcb;
}

// Creates a new TCP protocol control block but doesn't place it on
// any of the TCP PCB lists.
// The pcb is not put on any list until binding using tcp_bind().
//
// @internal: Maybe there should be a idle TCP PCB list where these
// PCBs are put on. Port reservation using tcp_bind() is implemented but
// allocated pcbs that are not bound can't be killed automatically if wanting
// to allocate a pcb with higher prio (@see tcp_kill_prio())
//
// @return a new tcp_pcb that initially is in state CLOSED
pub fn tcp_new() ?*tcp_pcb {
    return tcp_alloc(TCP_PRIO_NORMAL);
}

// Creates a new TCP protocol control block but doesn't
// place it on any of the TCP PCB lists.
// The pcb is not put on any list until binding using tcp_bind().
//
// @param type IP address type, see @ref lwip_ip_addr_type definitions.
// If you want to listen to IPv4 and IPv6 (dual-stack) connections,
// supply @ref IPADDR_TYPE_ANY as argument and bind to @ref IP_ANY_TYPE.
// @return a new tcp_pcb that initially is in state CLOSED
pub fn tcp_new_ip_type(type_: u8) ?*tcp_pcb {
    const pcb = tcp_alloc(TCP_PRIO_NORMAL);
    _ = type_;
    return pcb;
}

// Used to specify the argument that should be passed callback
// functions.
//
// @param pcb tcp_pcb to set the callback argument
// @param arg void pointer argument to pass to callback functions
pub fn tcp_arg(pcb: ?*tcp_pcb, arg: ?*anyopaque) void {
    // This function is allowed to be called for both listen pcbs and
    // connection pcbs.
    if (pcb != null) {
        pcb.?.callback_arg = arg;
    }
}

// Used to specify the function that should be called when a TCP
// connection receives data.
//
// @param pcb tcp_pcb to set the recv callback
// @param recv callback function to call for this pcb when data is received
pub fn tcp_recv(pcb: ?*tcp_pcb, recv: ?tcp_recv_fn) void {
    if (pcb != null) {
        arch_z.LWIP_ASSERT("invalid socket state for recv callback", pcb.?.state != LISTEN, @src());
        pcb.?.recv = recv;
    }
}

// Used to specify the function that should be called when TCP data
// has been successfully delivered to the remote host.
//
// @param pcb tcp_pcb to set the sent callback
// @param sent callback function to call for this pcb when data is successfully sent
pub fn tcp_sent(pcb: ?*tcp_pcb, sent: ?tcp_sent_fn) void {
    if (pcb != null) {
        arch_z.LWIP_ASSERT("invalid socket state for sent callback", pcb.?.state != LISTEN, @src());
        pcb.?.sent = sent;
    }
}

// Used to specify the function that should be called when a fatal error
// has occurred on the connection.
//
// @note The corresponding pcb is already freed when this callback is called!
//
// @param pcb tcp_pcb to set the err callback
// @param err callback function to call for this pcb when a fatal error
//        has occurred on the connection
pub fn tcp_err(pcb: ?*tcp_pcb, err: ?tcp_err_fn) void {
    if (pcb != null) {
        arch_z.LWIP_ASSERT("invalid socket state for err callback", pcb.?.state != LISTEN, @src());
        pcb.?.errf = err;
    }
}

// Used for specifying the function that should be called when a
// LISTENing connection has been connected to another host.
//
// @param pcb tcp_pcb to set the accept callback
// @param accept callback function to call for this pcb when LISTENing
//        connection has been connected to another host
pub fn tcp_accept(pcb: ?*tcp_pcb, accept: ?tcp_accept_fn) void {
    if ((pcb != null) and (pcb.?.state == LISTEN)) {
        pcb.?.accept = accept;
    }
}

// Used to specify the function that should be called periodically
// from TCP. The interval is specified in terms of the TCP coarse
// timer interval, which is called twice a second.
pub fn tcp_poll(pcb: *tcp_pcb, poll: ?tcp_poll_fn, interval: u8) void {
    arch_z.LWIP_ASSERT("invalid socket state for poll", pcb.state != LISTEN, @src());
    pcb.poll = poll;
    pcb.pollinterval = interval;
}

// Purges a TCP PCB. Removes any buffered data and frees the buffer memory
// (pcb->ooseq, pcb->unsent and pcb->unacked are freed).
//
// @param pcb tcp_pcb to purge. The pcb itself is not deallocated!
pub fn tcp_pcb_purge(pcb: *tcp_pcb) void {
    if (pcb.state != CLOSED and
        pcb.state != TIME_WAIT and
        pcb.state != LISTEN)
    {
        if (pcb.refused_data != null) {
            _ = pbuf_z.pbuf_free(pcb.refused_data);
            pcb.refused_data = null;
        }
        if (pcb.unsent != null) {}
        if (pcb.unacked != null) {}
        if (pcb.ooseq != null) {}
        tcp_segs_free(pcb.ooseq);
        pcb.ooseq = null;

        // Stop the retransmission timer as it will expect data on unacked
        // queue if it fires
        pcb.rtime = -1;

        tcp_segs_free(pcb.unsent);
        tcp_segs_free(pcb.unacked);
        pcb.unsent = null;
        pcb.unacked = null;
        pcb.unsent_oversize = 0;
    }
}

// Purges the PCB and removes it from a PCB list. Any delayed ACKs are sent first.
//
// @param pcblist PCB list to purge.
// @param pcb tcp_pcb to purge. The pcb itself is NOT deallocated!
pub fn tcp_pcb_remove(pcblist: *?*tcp_pcb, pcb: *tcp_pcb) void {
    TCP_RMV(pcblist, pcb);

    tcp_pcb_purge(pcb);

    // if there is an outstanding delayed ACKs, send it
    if ((pcb.state != TIME_WAIT) and
        (pcb.state != LISTEN) and
        ((pcb.flags & TF_ACK_DELAY) != 0))
    {
        pcb.flags |= TF_ACK_NOW;
        _ = tcp_out_z.tcp_output(pcb);
    }

    if (pcb.state != LISTEN) {
        arch_z.LWIP_ASSERT("unsent segments leaking", pcb.unsent == null, @src());
        arch_z.LWIP_ASSERT("unacked segments leaking", pcb.unacked == null, @src());
        arch_z.LWIP_ASSERT("ooseq segments leaking", pcb.ooseq == null, @src());
    }

    pcb.state = CLOSED;
    // reset the local port to prevent the pcb from being 'bound'
    pcb.local_port = 0;
}

// Calculates a new initial sequence number for new connections.
//
// @return u32_t pseudo random sequence number
pub fn tcp_next_iss(pcb: *tcp_pcb) u32 {
    const S = struct {
        var iss: u32 = 6510;
    };

    _ = pcb;

    S.iss +%= tcp_ticks; // XXX
    return S.iss;
}

// Calculates the effective send mss that can be used for a specific IP address
// by calculating the minimum of TCP_MSS and the mtu (if set) of the target
// netif (if not NULL).
pub fn tcp_eff_send_mss_netif(sendmss_: u16, outif: ?*netif_z.netif, dest: ?*const ip_addr_z.ip_addr_t) u16 {
    var sendmss = sendmss_;
    var mss_s: u16 = undefined;
    var mtu: i16 = undefined;

    _ = dest; // in case IPv6 is disabled

    {
        if (outif == null) {
            return sendmss;
        }
        mtu = @bitCast(outif.?.mtu);
    }

    if (mtu != 0) {
        {
            mss_s = @truncate(@as(u32, @bitCast(@as(i32, mtu) - ip4_p.IP_HLEN - tcp_p.TCP_HLEN)));
        }
        // RFC 1122, chap 4.2.2.6:
        // Eff.snd.MSS = min(SendMSS+20, MMS_S) - TCPhdrsize - IPoptionsize
        // We correct for TCP options in tcp_write(), and don't support IP options.
        sendmss = @min(sendmss, mss_s);
    }
    return sendmss;
}

// Helper function for tcp_netif_ip_addr_changed() that iterates a pcb list
fn tcp_netif_ip_addr_changed_pcblist(old_addr: *const ip_addr_z.ip_addr_t, pcb_list: ?*tcp_pcb) void {
    var pcb = pcb_list;
    while (pcb != null) {
        // PCB bound to current local interface address?
        if (ip_addr_z.ip_addr_cmp(&pcb.?.local_ip, old_addr)) {
            // this connection must be aborted
            const next = pcb.?.next;
            tcp_abort(pcb.?);
            pcb = next;
        } else {
            pcb = pcb.?.next;
        }
    }
}

// This function is called from netif.c when address is changed or netif is removed
//
// @param old_addr IP address of the netif before change
// @param new_addr IP address of the netif after change or NULL if netif has been removed
pub fn tcp_netif_ip_addr_changed(old_addr: ?*const ip_addr_z.ip_addr_t, new_addr: ?*const ip_addr_z.ip_addr_t) void {
    if (!ip_addr_z.ip_addr_isany(old_addr)) {
        tcp_netif_ip_addr_changed_pcblist(old_addr.?, tcp_active_pcbs);
        tcp_netif_ip_addr_changed_pcblist(old_addr.?, tcp_bound_pcbs);

        if (!ip_addr_z.ip_addr_isany(new_addr)) {
            // PCB bound to current local interface address?
            var lpcb = tcp_listen_pcbs.listen_pcbs;
            while (lpcb != null) {
                const next = lpcb.?.next;
                // PCB bound to current local interface address?
                if (ip_addr_z.ip_addr_cmp(&lpcb.?.local_ip, old_addr.?)) {
                    // The PCB is listening to the old ipaddr and
                    // is set to listen to the new one instead
                    ip_addr_z.ip_addr_copy(&lpcb.?.local_ip, new_addr.?.*);
                }
                lpcb = next;
            }
        }
    }
}

pub fn tcp_debug_state_str(s: tcp_state) [*:0]const u8 {
    return tcp_state_str[s];
}
