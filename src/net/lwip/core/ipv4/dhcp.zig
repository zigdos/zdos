// Dynamic Host Configuration Protocol client
//
// DHCP (IPv4) related functions
// This is a DHCP client for the lwIP TCP/IP stack. It aims to conform
// with RFC 2131 and RFC 2132.
//
// @todo:
// - Support for interfaces other than Ethernet (SLIP, PPP, ...)
//
// Options:
// @ref DHCP_COARSE_TIMER_SECS (recommended 60 which is a minute)
// @ref DHCP_FINE_TIMER_MSECS (recommended 500 which equals TCP coarse timer)
//
// dhcp_start() starts a DHCP client instance which
// configures the interface by obtaining an IP address lease and maintaining it.
//
// Use dhcp_release() to end the lease and use dhcp_stop()
// to remove the DHCP client.
const opt_z = @import("../../opt.zig");
const arch_z = @import("../../arch.zig");
const err_z = @import("../../err.zig");
const def_z = @import("../def.zig");
const pbuf_z = @import("../pbuf.zig");
const mem_z = @import("../mem.zig");
const netif_z = @import("../netif.zig");
const ip_z = @import("../ip.zig");
const ip_addr_z = @import("../ip_addr.zig");
const udp_z = @import("../udp.zig");
const dns_z = @import("../dns.zig");
const ip4_addr_z = @import("ip4_addr.zig");
const dhcp_p = @import("../../prot/dhcp.zig");

const err_t = err_z.err_t;

// period (in seconds) of the application calling dhcp_coarse_tmr()
pub const DHCP_COARSE_TIMER_SECS = 60;
// period (in milliseconds) of the application calling dhcp_coarse_tmr()
pub const DHCP_COARSE_TIMER_MSECS = (DHCP_COARSE_TIMER_SECS * 1000);
// period (in milliseconds) of the application calling dhcp_fine_tmr()
pub const DHCP_FINE_TIMER_MSECS = 500;

pub const DHCP_BOOT_FILE_LEN = 128;

pub const DHCP_CLIENT_PORT = dhcp_p.DHCP_CLIENT_PORT;
pub const DHCP_SERVER_PORT = dhcp_p.DHCP_SERVER_PORT;

pub const dhcp = struct {
    // transaction identifier of last sent request
    xid: u32,
    // incoming msg
    msg_in: ?*dhcp_p.dhcp_msg,
    // track PCB allocation state
    pcb_allocated: u8,
    // current DHCP state machine state
    state: u8,
    // retries of current request
    tries: u8,
    subnet_mask_given: u8,

    p_out: ?*pbuf_z.pbuf, // pbuf of outcoming msg
    msg_out: ?*dhcp_p.dhcp_msg, // outgoing msg
    options_out_len: u16, // outgoing msg options length
    request_timeout: u16, // #ticks with period DHCP_FINE_TIMER_SECS for request timeout
    t1_timeout: u16, // #ticks with period DHCP_COARSE_TIMER_SECS for renewal time
    t2_timeout: u16, // #ticks with period DHCP_COARSE_TIMER_SECS for rebind time
    t1_renew_time: u16, // #ticks with period DHCP_COARSE_TIMER_SECS until next renew try
    t2_rebind_time: u16, // #ticks with period DHCP_COARSE_TIMER_SECS until next rebind try
    lease_used: u16, // #ticks with period DHCP_COARSE_TIMER_SECS since last received DHCP ack
    t0_timeout: u16, // #ticks with period DHCP_COARSE_TIMER_SECS for lease time
    server_ip_addr: ip_addr_z.ip_addr_t, // dhcp server address that offered this lease (ip_addr_t because passed to UDP)
    offered_ip_addr: ip4_addr_z.ip4_addr_t,
    offered_sn_mask: ip4_addr_z.ip4_addr_t,
    offered_gw_addr: ip4_addr_z.ip4_addr_t,

    offered_t0_lease: u32, // lease period (in seconds)
    offered_t1_renew: u32, // recommended renew time (usually 50% of lease period)
    offered_t2_rebind: u32, // recommended rebind time (usually 87.5 of lease period)
};

// Remove a struct dhcp previously set to the netif using dhcp_set_struct()
pub fn dhcp_remove_struct(netif: *netif_z.netif) void {
    netif.client_data[netif_z.LWIP_NETIF_CLIENT_DATA_INDEX_DHCP] = null;
}

pub fn netif_dhcp_data(netif: *const netif_z.netif) ?*dhcp {
    return @ptrCast(@alignCast(netif.client_data[netif_z.LWIP_NETIF_CLIENT_DATA_INDEX_DHCP]));
}

// DHCP_OPTION_MAX_MSG_SIZE is set to the MTU
// MTU is checked to be big enough in dhcp_start
fn DHCP_MAX_MSG_LEN(netif: *const netif_z.netif) u16 {
    return netif.mtu;
}
const DHCP_MAX_MSG_LEN_MIN_REQUIRED = 576;
// Minimum length for reply before packet is parsed
const DHCP_MIN_REPLY_LEN = 44;

const REBOOT_TRIES = 2;

const LWIP_DHCP_PROVIDE_DNS_SERVERS = opt_z.DNS_MAX_SERVERS;

// Option handling: options are parsed in dhcp_parse_reply
// and saved in an array where other functions can load them from.
// This might be moved into the struct dhcp (not necessarily since
// lwIP is single-threaded and the array is only used while in recv
// callback).
const DHCP_OPTION_IDX_OVERLOAD = 0;
const DHCP_OPTION_IDX_MSG_TYPE = 1;
const DHCP_OPTION_IDX_SERVER_ID = 2;
const DHCP_OPTION_IDX_LEASE_TIME = 3;
const DHCP_OPTION_IDX_T1 = 4;
const DHCP_OPTION_IDX_T2 = 5;
const DHCP_OPTION_IDX_SUBNET_MASK = 6;
const DHCP_OPTION_IDX_ROUTER = 7;
const DHCP_OPTION_IDX_DNS_SERVER = 8;
const DHCP_OPTION_IDX_DNS_SERVER_LAST = DHCP_OPTION_IDX_DNS_SERVER + LWIP_DHCP_PROVIDE_DNS_SERVERS - 1;
const DHCP_OPTION_IDX_MAX = DHCP_OPTION_IDX_DNS_SERVER_LAST + 1;

// Holds the decoded option values, only valid while in dhcp_recv.
// @todo: move this into struct dhcp?
pub var dhcp_rx_options_val: [DHCP_OPTION_IDX_MAX]u32 = [_]u32{0} ** DHCP_OPTION_IDX_MAX;
// Holds a flag which option was received and is contained in dhcp_rx_options_val,
// only valid while in dhcp_recv.
// @todo: move this into struct dhcp?
pub var dhcp_rx_options_given: [DHCP_OPTION_IDX_MAX]u8 = [_]u8{0} ** DHCP_OPTION_IDX_MAX;

const dhcp_discover_request_options = [_]u8{
    dhcp_p.DHCP_OPTION_SUBNET_MASK,
    dhcp_p.DHCP_OPTION_ROUTER,
    dhcp_p.DHCP_OPTION_BROADCAST,
    dhcp_p.DHCP_OPTION_DNS_SERVER,
};

fn dhcp_option_given(idx: usize) bool {
    return dhcp_rx_options_given[idx] != 0;
}
fn dhcp_got_option(idx: usize) void {
    dhcp_rx_options_given[idx] = 1;
}
fn dhcp_clear_option(idx: usize) void {
    dhcp_rx_options_given[idx] = 0;
}
fn dhcp_clear_all_options() void {
    arch_z.memset(&dhcp_rx_options_given, 0, @sizeOf(@TypeOf(dhcp_rx_options_given)));
}
fn dhcp_get_option_value(idx: usize) u32 {
    return dhcp_rx_options_val[idx];
}
fn dhcp_set_option_value(idx: usize, val: u32) void {
    dhcp_rx_options_val[idx] = val;
}

var dhcp_pcb: ?*udp_z.udp_pcb = null;
var dhcp_pcb_refcount: u8 = 0;

// Ensure DHCP PCB is allocated and bound
fn dhcp_inc_pcb_refcount() err_t {
    if (dhcp_pcb_refcount == 0) {
        arch_z.LWIP_ASSERT("dhcp_inc_pcb_refcount(): memory leak", dhcp_pcb == null, @src());

        // allocate UDP PCB
        dhcp_pcb = udp_z.udp_new();

        if (dhcp_pcb == null) {
            return err_z.ERR_MEM;
        }

        ip_z.ip_set_option(dhcp_pcb.?, ip_z.SOF_BROADCAST);

        // set up local and remote port for the pcb -> listen on all interfaces on all src/dest IPs
        _ = udp_z.udp_bind(dhcp_pcb, ip_addr_z.IP4_ADDR_ANY, DHCP_CLIENT_PORT);
        _ = udp_z.udp_connect(dhcp_pcb, ip_addr_z.IP4_ADDR_ANY, DHCP_SERVER_PORT);
        udp_z.udp_recv(dhcp_pcb.?, dhcp_recv, null);
    }

    dhcp_pcb_refcount += 1;

    return err_z.ERR_OK;
}

// Free DHCP PCB if the last netif stops using it
fn dhcp_dec_pcb_refcount() void {
    arch_z.LWIP_ASSERT("dhcp_pcb_refcount(): refcount error", (dhcp_pcb_refcount > 0), @src());
    dhcp_pcb_refcount -= 1;

    if (dhcp_pcb_refcount == 0) {
        udp_z.udp_remove(dhcp_pcb.?);
        dhcp_pcb = null;
    }
}

// Back-off the DHCP client (because of a received NAK response).
//
// Back-off the DHCP client because of a received NAK. Receiving a
// NAK means the client asked for something non-sensible, for
// example when it tries to renew a lease obtained on another network.
//
// We clear any existing set IP address and restart DHCP negotiation
// afresh (as per RFC2131 3.2.3).
//
// @param netif the netif under DHCP control
fn dhcp_handle_nak(netif: *netif_z.netif) void {
    const dhcp_ = netif_dhcp_data(netif).?;

    // Change to a defined state - set this before assigning the address
    // to ensure the callback can use dhcp_supplied_address()
    dhcp_set_state(dhcp_, dhcp_p.DHCP_STATE_BACKING_OFF);
    // remove IP address from interface (must no longer be used, as per RFC2131)
    netif_z.netif_set_addr(netif, ip_addr_z.IP4_ADDR_ANY4, ip_addr_z.IP4_ADDR_ANY4, ip_addr_z.IP4_ADDR_ANY4);
    // We can immediately restart discovery
    _ = dhcp_discover(netif);
}

// Remember the configuration offered by a DHCP server.
//
// @param netif the netif under DHCP control
fn dhcp_handle_offer(netif: *netif_z.netif) void {
    const dhcp_ = netif_dhcp_data(netif).?;

    // obtain the server address
    if (dhcp_option_given(DHCP_OPTION_IDX_SERVER_ID)) {
        ip_addr_z.ip_addr_set_ip4_u32(&dhcp_.server_ip_addr, def_z.lwip_htonl(dhcp_get_option_value(DHCP_OPTION_IDX_SERVER_ID)));
        // remember offered address
        ip4_addr_z.ip4_addr_copy(&dhcp_.offered_ip_addr, .{ .addr = dhcp_.msg_in.?.yiaddr.addr });

        _ = dhcp_select(netif);
    } else {}
}

// Select a DHCP server offer out of all offers.
//
// Simply select the first offer received.
//
// @param netif the netif under DHCP control
// @return lwIP specific error (see error.h)
fn dhcp_select(netif: *netif_z.netif) err_t {
    const dhcp_ = netif_dhcp_data(netif).?;
    var result: err_t = undefined;
    var msecs: u16 = undefined;
    var i: u8 = undefined;

    dhcp_set_state(dhcp_, dhcp_p.DHCP_STATE_REQUESTING);

    // create and initialize the DHCP message header
    result = dhcp_create_msg(netif, dhcp_, dhcp_p.DHCP_REQUEST);
    if (result == err_z.ERR_OK) {
        dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_MAX_MSG_SIZE, dhcp_p.DHCP_OPTION_MAX_MSG_SIZE_LEN);
        dhcp_option_short(dhcp_, DHCP_MAX_MSG_LEN(netif));

        // MUST request the offered IP address
        dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_REQUESTED_IP, 4);
        dhcp_option_long(dhcp_, def_z.lwip_ntohl(ip4_addr_z.ip4_addr_get_u32(&dhcp_.offered_ip_addr)));

        dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_SERVER_ID, 4);
        dhcp_option_long(dhcp_, def_z.lwip_ntohl(ip4_addr_z.ip4_addr_get_u32(ip_addr_z.ip_2_ip4(&dhcp_.server_ip_addr))));

        dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_PARAMETER_REQUEST_LIST, dhcp_discover_request_options.len);
        i = 0;
        while (i < dhcp_discover_request_options.len) : (i += 1) {
            dhcp_option_byte(dhcp_, dhcp_discover_request_options[i]);
        }

        dhcp_option_hostname(dhcp_, netif);

        dhcp_option_trailer(dhcp_);
        // shrink the pbuf to the actual content length
        pbuf_z.pbuf_realloc(dhcp_.p_out.?, @intCast(@sizeOf(dhcp_p.dhcp_msg) - dhcp_p.DHCP_OPTIONS_LEN + dhcp_.options_out_len));

        // send broadcast to any DHCP server
        _ = udp_z.udp_sendto_if_src(dhcp_pcb, dhcp_.p_out.?, ip_addr_z.IP_ADDR_BROADCAST, DHCP_SERVER_PORT, netif, ip_addr_z.IP4_ADDR_ANY);
        dhcp_delete_msg(dhcp_);
    } else {}
    if (dhcp_.tries < 255) {
        dhcp_.tries += 1;
    }
    msecs = (if (dhcp_.tries < 6) (@as(u16, 1) << @as(u4, @intCast(dhcp_.tries))) else @as(u16, 60)) * 1000;
    dhcp_.request_timeout = (msecs + DHCP_FINE_TIMER_MSECS - 1) / DHCP_FINE_TIMER_MSECS;
    return result;
}

fn preIncEq(x: *u16, y: u16) bool {
    x.* +%= 1;
    return x.* == y;
}

fn postDecEq1(x: *u16) bool {
    const old = x.*;
    x.* -%= 1;
    return old == 1;
}

// The DHCP timer that checks for lease renewal/rebind timeouts.
// Must be called once a minute (see @ref DHCP_COARSE_TIMER_SECS).
pub fn dhcp_coarse_tmr() void {
    // iterate through all network interfaces
    var netif = netif_z.netif_list;
    while (netif != null) : (netif = netif.?.next) {
        // only act on DHCP configured interfaces
        const dhcp_ = netif_dhcp_data(netif.?);
        if ((dhcp_ != null) and (dhcp_.?.state != dhcp_p.DHCP_STATE_OFF)) {
            // compare lease time to expire timeout
            if (dhcp_.?.t0_timeout != 0 and preIncEq(&dhcp_.?.lease_used, dhcp_.?.t0_timeout)) {
                // this clients' lease time has expired
                _ = dhcp_release(netif.?);
                _ = dhcp_discover(netif.?);
                // timer is active (non zero), and triggers (zeroes) now?
            } else if (dhcp_.?.t2_rebind_time != 0 and postDecEq1(&dhcp_.?.t2_rebind_time)) {
                // this clients' rebind timeout triggered
                dhcp_t2_timeout(netif.?);
                // timer is active (non zero), and triggers (zeroes) now
            } else if (dhcp_.?.t1_renew_time != 0 and postDecEq1(&dhcp_.?.t1_renew_time)) {
                // this clients' renewal timeout triggered
                dhcp_t1_timeout(netif.?);
            }
        }
    }
}

// DHCP transaction timeout handling (this function must be called every 500ms,
// see @ref DHCP_FINE_TIMER_MSECS).
//
// A DHCP server is expected to respond within a short period of time.
// This timer checks whether an outstanding DHCP request is timed out.
pub fn dhcp_fine_tmr() void {
    // loop through netif's
    var netif = netif_z.netif_list;
    while (netif != null) : (netif = netif.?.next) {
        const dhcp_ = netif_dhcp_data(netif.?);
        // only act on DHCP configured interfaces
        if (dhcp_ != null) {
            // timer is active (non zero), and is about to trigger now
            if (dhcp_.?.request_timeout > 1) {
                dhcp_.?.request_timeout -= 1;
            } else if (dhcp_.?.request_timeout == 1) {
                dhcp_.?.request_timeout -= 1;
                // { netif->dhcp->request_timeout == 0 }
                // this client's request timeout triggered
                dhcp_timeout(netif.?);
            }
        }
    }
}

// A DHCP negotiation transaction, or ARP request, has timed out.
//
// The timer that was started with the DHCP or ARP request has
// timed out, indicating no response was received in time.
//
// @param netif the netif under DHCP control
fn dhcp_timeout(netif: *netif_z.netif) void {
    const dhcp_ = netif_dhcp_data(netif).?;

    // back-off period has passed, or server selection timed out
    if ((dhcp_.state == dhcp_p.DHCP_STATE_BACKING_OFF) or (dhcp_.state == dhcp_p.DHCP_STATE_SELECTING)) {
        _ = dhcp_discover(netif);
        // receiving the requested lease timed out
    } else if (dhcp_.state == dhcp_p.DHCP_STATE_REQUESTING) {
        if (dhcp_.tries <= 5) {
            _ = dhcp_select(netif);
        } else {
            _ = dhcp_release(netif);
            _ = dhcp_discover(netif);
        }
    } else if (dhcp_.state == dhcp_p.DHCP_STATE_REBOOTING) {
        if (dhcp_.tries < REBOOT_TRIES) {
            _ = dhcp_reboot(netif);
        } else {
            _ = dhcp_discover(netif);
        }
    }
}

// The renewal period has timed out.
//
// @param netif the netif under DHCP control
fn dhcp_t1_timeout(netif: *netif_z.netif) void {
    const dhcp_ = netif_dhcp_data(netif).?;

    if ((dhcp_.state == dhcp_p.DHCP_STATE_REQUESTING) or (dhcp_.state == dhcp_p.DHCP_STATE_BOUND) or
        (dhcp_.state == dhcp_p.DHCP_STATE_RENEWING))
    {
        // just retry to renew - note that the rebind timer (t2) will
        // eventually time-out if renew tries fail.
        // This slightly different to RFC2131: DHCPREQUEST will be sent from state
        // DHCP_STATE_RENEWING, not DHCP_STATE_BOUND
        _ = dhcp_renew(netif);
        // Calculate next timeout
        if (@divTrunc(@as(i32, dhcp_.t2_timeout) - dhcp_.lease_used, 2) >= ((60 + DHCP_COARSE_TIMER_SECS / 2) / DHCP_COARSE_TIMER_SECS)) {
            dhcp_.t1_renew_time = @intCast(@divTrunc(@as(i32, dhcp_.t2_timeout) - dhcp_.lease_used, 2));
        }
    }
}

// The rebind period has timed out.
//
// @param netif the netif under DHCP control
fn dhcp_t2_timeout(netif: *netif_z.netif) void {
    const dhcp_ = netif_dhcp_data(netif).?;

    if ((dhcp_.state == dhcp_p.DHCP_STATE_REQUESTING) or (dhcp_.state == dhcp_p.DHCP_STATE_BOUND) or
        (dhcp_.state == dhcp_p.DHCP_STATE_RENEWING) or (dhcp_.state == dhcp_p.DHCP_STATE_REBINDING))
    {
        // just retry to rebind
        // This slightly different to RFC2131: DHCPREQUEST will be sent from state
        // DHCP_STATE_REBINDING, not DHCP_STATE_BOUND
        _ = dhcp_rebind(netif);
        // Calculate next timeout
        if (@divTrunc(@as(i32, dhcp_.t0_timeout) - dhcp_.lease_used, 2) >= ((60 + DHCP_COARSE_TIMER_SECS / 2) / DHCP_COARSE_TIMER_SECS)) {
            dhcp_.t2_rebind_time = @intCast(@divTrunc(@as(i32, dhcp_.t0_timeout) - dhcp_.lease_used, 2));
        }
    }
}

// Handle a DHCP ACK packet
//
// @param netif the netif under DHCP control
fn dhcp_handle_ack(netif: *netif_z.netif) void {
    const dhcp_ = netif_dhcp_data(netif).?;

    var n: u8 = undefined;

    // clear options we might not get from the ACK
    ip4_addr_z.ip4_addr_set_zero(&dhcp_.offered_sn_mask);
    ip4_addr_z.ip4_addr_set_zero(&dhcp_.offered_gw_addr);

    // lease time given?
    if (dhcp_option_given(DHCP_OPTION_IDX_LEASE_TIME)) {
        // remember offered lease time
        dhcp_.offered_t0_lease = dhcp_get_option_value(DHCP_OPTION_IDX_LEASE_TIME);
    }
    // renewal period given?
    if (dhcp_option_given(DHCP_OPTION_IDX_T1)) {
        // remember given renewal period
        dhcp_.offered_t1_renew = dhcp_get_option_value(DHCP_OPTION_IDX_T1);
    } else {
        // calculate safe periods for renewal
        dhcp_.offered_t1_renew = dhcp_.offered_t0_lease / 2;
    }

    // renewal period given?
    if (dhcp_option_given(DHCP_OPTION_IDX_T2)) {
        // remember given rebind period
        dhcp_.offered_t2_rebind = dhcp_get_option_value(DHCP_OPTION_IDX_T2);
    } else {
        // calculate safe periods for rebinding (offered_t0_lease * 0.875 -> 87.5%)
        dhcp_.offered_t2_rebind = (dhcp_.offered_t0_lease *% 7) / 8;
    }

    // (y)our internet address
    ip4_addr_z.ip4_addr_copy(&dhcp_.offered_ip_addr, .{ .addr = dhcp_.msg_in.?.yiaddr.addr });

    // subnet mask given?
    if (dhcp_option_given(DHCP_OPTION_IDX_SUBNET_MASK)) {
        // remember given subnet mask
        ip4_addr_z.ip4_addr_set_u32(&dhcp_.offered_sn_mask, def_z.lwip_htonl(dhcp_get_option_value(DHCP_OPTION_IDX_SUBNET_MASK)));
        dhcp_.subnet_mask_given = 1;
    } else {
        dhcp_.subnet_mask_given = 0;
    }

    // gateway router
    if (dhcp_option_given(DHCP_OPTION_IDX_ROUTER)) {
        ip4_addr_z.ip4_addr_set_u32(&dhcp_.offered_gw_addr, def_z.lwip_htonl(dhcp_get_option_value(DHCP_OPTION_IDX_ROUTER)));
    }

    // DNS servers
    n = 0;
    while ((n < LWIP_DHCP_PROVIDE_DNS_SERVERS) and dhcp_option_given(DHCP_OPTION_IDX_DNS_SERVER + n)) : (n += 1) {
        var dns_addr: ip_addr_z.ip_addr_t = undefined;
        ip_addr_z.ip_addr_set_ip4_u32(&dns_addr, def_z.lwip_htonl(dhcp_get_option_value(DHCP_OPTION_IDX_DNS_SERVER + n)));
        dns_z.dns_setserver(n, &dns_addr);
    }
}

// Set a statically allocated struct dhcp to work with.
// Using this prevents dhcp_start to allocate it using mem_malloc.
//
// @param netif the netif for which to set the struct dhcp
// @param dhcp (uninitialised) dhcp struct allocated by the application
pub fn dhcp_set_struct(netif: *netif_z.netif, dhcp_: *dhcp) void {
    arch_z.LWIP_ASSERT("netif already has a struct dhcp set", netif_dhcp_data(netif) == null, @src());

    // clear data structure
    arch_z.memset(dhcp_, 0, @sizeOf(dhcp));
    // dhcp_set_state(&dhcp, DHCP_STATE_OFF);
    netif_z.netif_set_client_data(netif, netif_z.LWIP_NETIF_CLIENT_DATA_INDEX_DHCP, dhcp_);
}

// Removes a struct dhcp from a netif.
//
// ATTENTION: Only use this when not using dhcp_set_struct() to allocate the
//            struct dhcp since the memory is passed back to the heap.
//
// @param netif the netif from which to remove the struct dhcp
pub fn dhcp_cleanup(netif: *netif_z.netif) void {
    if (netif_dhcp_data(netif) != null) {
        mem_z.mem_free(netif_dhcp_data(netif));
        netif_z.netif_set_client_data(netif, netif_z.LWIP_NETIF_CLIENT_DATA_INDEX_DHCP, null);
    }
}

// Start DHCP negotiation for a network interface.
//
// If no DHCP client instance was attached to this interface,
// a new client is created first. If a DHCP client instance
// was already present, it restarts negotiation.
//
// @param netif The lwIP network interface
// @return lwIP error code
// - ERR_OK - No error
// - ERR_MEM - Out of memory
pub fn dhcp_start(netif: *netif_z.netif) err_t {
    var dhcp_: *dhcp = undefined;
    var result: err_t = undefined;

    if (arch_z.LWIP_ERROR("netif is not up, old style port?", netif_z.netif_is_up(netif) != 0, @src())) return err_z.ERR_ARG;
    const existing = netif_dhcp_data(netif);

    // check MTU of the netif
    if (netif.mtu < DHCP_MAX_MSG_LEN_MIN_REQUIRED) {
        return err_z.ERR_MEM;
    }

    // no DHCP client attached yet?
    if (existing == null) {
        dhcp_ = @ptrCast(@alignCast(mem_z.mem_malloc(@sizeOf(dhcp)) orelse {
            return err_z.ERR_MEM;
        }));

        // store this dhcp client in the netif
        netif_z.netif_set_client_data(netif, netif_z.LWIP_NETIF_CLIENT_DATA_INDEX_DHCP, dhcp_);
        // already has DHCP client attached
    } else {
        dhcp_ = existing.?;
        arch_z.LWIP_ASSERT("pbuf p_out wasn't freed", dhcp_.p_out == null, @src());
        arch_z.LWIP_ASSERT("reply wasn't freed", dhcp_.msg_in == null, @src());

        if (dhcp_.pcb_allocated != 0) {
            dhcp_dec_pcb_refcount(); // free DHCP PCB if not needed any more
        }
        // dhcp is cleared below, no need to reset flag
    }

    // clear data structure
    arch_z.memset(dhcp_, 0, @sizeOf(dhcp));
    // dhcp_set_state(&dhcp, DHCP_STATE_OFF);

    if (dhcp_inc_pcb_refcount() != err_z.ERR_OK) { // ensure DHCP PCB is allocated
        return err_z.ERR_MEM;
    }
    dhcp_.pcb_allocated = 1;

    if (netif_z.netif_is_link_up(netif) == 0) {
        // set state INIT and wait for dhcp_network_changed() to call dhcp_discover()
        dhcp_set_state(dhcp_, dhcp_p.DHCP_STATE_INIT);
        return err_z.ERR_OK;
    }

    // (re)start the DHCP negotiation
    result = dhcp_discover(netif);
    if (result != err_z.ERR_OK) {
        // free resources allocated above
        dhcp_stop(netif);
        return err_z.ERR_MEM;
    }
    return result;
}

// Inform a DHCP server of our manual configuration.
//
// This informs DHCP servers of our fixed IP address configuration
// by sending an INFORM message. It does not involve DHCP address
// configuration, it is just here to be nice to the network.
//
// @param netif The lwIP network interface
pub fn dhcp_inform(netif: *netif_z.netif) void {
    var dhcp_: dhcp = undefined;
    var result: err_t = err_z.ERR_OK;

    if (dhcp_inc_pcb_refcount() != err_z.ERR_OK) { // ensure DHCP PCB is allocated
        return;
    }

    arch_z.memset(&dhcp_, 0, @sizeOf(dhcp));
    dhcp_set_state(&dhcp_, dhcp_p.DHCP_STATE_INFORMING);

    // create and initialize the DHCP message header
    result = dhcp_create_msg(netif, &dhcp_, dhcp_p.DHCP_INFORM);
    if (result == err_z.ERR_OK) {
        dhcp_option(&dhcp_, dhcp_p.DHCP_OPTION_MAX_MSG_SIZE, dhcp_p.DHCP_OPTION_MAX_MSG_SIZE_LEN);
        dhcp_option_short(&dhcp_, DHCP_MAX_MSG_LEN(netif));

        dhcp_option_trailer(&dhcp_);

        pbuf_z.pbuf_realloc(dhcp_.p_out.?, @intCast(@sizeOf(dhcp_p.dhcp_msg) - dhcp_p.DHCP_OPTIONS_LEN + dhcp_.options_out_len));

        _ = udp_z.udp_sendto_if(dhcp_pcb, dhcp_.p_out.?, ip_addr_z.IP_ADDR_BROADCAST, DHCP_SERVER_PORT, netif);

        dhcp_delete_msg(&dhcp_);
    } else {}

    dhcp_dec_pcb_refcount(); // delete DHCP PCB if not needed any more
}

// Handle a possible change in the network configuration.
//
// This enters the REBOOTING state to verify that the currently bound
// address is still valid.
pub fn dhcp_network_changed(netif: *netif_z.netif) void {
    const dhcp_ = netif_dhcp_data(netif);

    if (dhcp_ == null) {
        return;
    }
    switch (dhcp_.?.state) {
        dhcp_p.DHCP_STATE_REBINDING, dhcp_p.DHCP_STATE_RENEWING, dhcp_p.DHCP_STATE_BOUND, dhcp_p.DHCP_STATE_REBOOTING => {
            dhcp_.?.tries = 0;
            _ = dhcp_reboot(netif);
        },
        dhcp_p.DHCP_STATE_OFF => {
            // stay off
        },
        else => {
            arch_z.LWIP_ASSERT("invalid dhcp->state", dhcp_.?.state <= dhcp_p.DHCP_STATE_BACKING_OFF, @src());
            // INIT/REQUESTING/CHECKING/BACKING_OFF restart with new 'rid' because the
            // state changes, SELECTING: continue with current 'rid' as we stay in the
            // same state
            // ensure we start with short timeouts, even if already discovering
            dhcp_.?.tries = 0;
            _ = dhcp_discover(netif);
        },
    }
}

// Start the DHCP process, discover a DHCP server.
//
// @param netif the netif under DHCP control
fn dhcp_discover(netif: *netif_z.netif) err_t {
    const dhcp_ = netif_dhcp_data(netif).?;
    var result: err_t = err_z.ERR_OK;
    var msecs: u16 = undefined;
    var i: u8 = undefined;
    ip4_addr_z.ip4_addr_set_any(&dhcp_.offered_ip_addr);
    dhcp_set_state(dhcp_, dhcp_p.DHCP_STATE_SELECTING);
    // create and initialize the DHCP message header
    result = dhcp_create_msg(netif, dhcp_, dhcp_p.DHCP_DISCOVER);
    if (result == err_z.ERR_OK) {
        dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_MAX_MSG_SIZE, dhcp_p.DHCP_OPTION_MAX_MSG_SIZE_LEN);
        dhcp_option_short(dhcp_, DHCP_MAX_MSG_LEN(netif));

        dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_PARAMETER_REQUEST_LIST, dhcp_discover_request_options.len);
        i = 0;
        while (i < dhcp_discover_request_options.len) : (i += 1) {
            dhcp_option_byte(dhcp_, dhcp_discover_request_options[i]);
        }
        dhcp_option_trailer(dhcp_);

        pbuf_z.pbuf_realloc(dhcp_.p_out.?, @intCast(@sizeOf(dhcp_p.dhcp_msg) - dhcp_p.DHCP_OPTIONS_LEN + dhcp_.options_out_len));

        _ = udp_z.udp_sendto_if_src(dhcp_pcb, dhcp_.p_out.?, ip_addr_z.IP_ADDR_BROADCAST, DHCP_SERVER_PORT, netif, ip_addr_z.IP4_ADDR_ANY);
        dhcp_delete_msg(dhcp_);
    } else {}
    if (dhcp_.tries < 255) {
        dhcp_.tries += 1;
    }
    msecs = (if (dhcp_.tries < 6) (@as(u16, 1) << @as(u4, @intCast(dhcp_.tries))) else @as(u16, 60)) * 1000;
    dhcp_.request_timeout = (msecs + DHCP_FINE_TIMER_MSECS - 1) / DHCP_FINE_TIMER_MSECS;
    return result;
}

// Bind the interface to the offered IP address.
//
// @param netif network interface to bind to the offered address
fn dhcp_bind(netif: *netif_z.netif) void {
    var timeout: u32 = undefined;
    var sn_mask: ip4_addr_z.ip4_addr_t = undefined;
    var gw_addr: ip4_addr_z.ip4_addr_t = undefined;
    const dhcp_ = netif_dhcp_data(netif);
    if (arch_z.LWIP_ERROR("dhcp_bind: dhcp != NULL", (dhcp_ != null), @src())) return;
    const d = dhcp_.?;

    // reset time used of lease
    d.lease_used = 0;

    if (d.offered_t0_lease != 0xffffffff) {
        // set renewal period timer
        timeout = (d.offered_t0_lease +% DHCP_COARSE_TIMER_SECS / 2) / DHCP_COARSE_TIMER_SECS;
        if (timeout > 0xffff) {
            timeout = 0xffff;
        }
        d.t0_timeout = @intCast(timeout);
        if (d.t0_timeout == 0) {
            d.t0_timeout = 1;
        }
    }

    // temporary DHCP lease?
    if (d.offered_t1_renew != 0xffffffff) {
        // set renewal period timer
        timeout = (d.offered_t1_renew +% DHCP_COARSE_TIMER_SECS / 2) / DHCP_COARSE_TIMER_SECS;
        if (timeout > 0xffff) {
            timeout = 0xffff;
        }
        d.t1_timeout = @intCast(timeout);
        if (d.t1_timeout == 0) {
            d.t1_timeout = 1;
        }
        d.t1_renew_time = d.t1_timeout;
    }
    // set renewal period timer
    if (d.offered_t2_rebind != 0xffffffff) {
        timeout = (d.offered_t2_rebind +% DHCP_COARSE_TIMER_SECS / 2) / DHCP_COARSE_TIMER_SECS;
        if (timeout > 0xffff) {
            timeout = 0xffff;
        }
        d.t2_timeout = @intCast(timeout);
        if (d.t2_timeout == 0) {
            d.t2_timeout = 1;
        }
        d.t2_rebind_time = d.t2_timeout;
    }

    // If we have sub 1 minute lease, t2 and t1 will kick in at the same time.
    if ((d.t1_timeout >= d.t2_timeout) and (d.t2_timeout > 0)) {
        d.t1_timeout = 0;
    }

    if (d.subnet_mask_given != 0) {
        // copy offered network mask
        ip4_addr_z.ip4_addr_copy(&sn_mask, d.offered_sn_mask);
    } else {
        // subnet mask not given, choose a safe subnet mask given the network class
        const first_octet: u8 = ip4_addr_z.ip4_addr1(&d.offered_ip_addr);
        if (first_octet <= 127) {
            ip4_addr_z.ip4_addr_set_u32(&sn_mask, def_z.PP_HTONL(0xff000000));
        } else if (first_octet >= 192) {
            ip4_addr_z.ip4_addr_set_u32(&sn_mask, def_z.PP_HTONL(0xffffff00));
        } else {
            ip4_addr_z.ip4_addr_set_u32(&sn_mask, def_z.PP_HTONL(0xffff0000));
        }
    }

    ip4_addr_z.ip4_addr_copy(&gw_addr, d.offered_gw_addr);
    // gateway address not given?
    if (ip4_addr_z.ip4_addr_isany_val(gw_addr)) {
        // copy network address
        ip4_addr_z.ip4_addr_get_network(&gw_addr, &d.offered_ip_addr, &sn_mask);
        // use first host address on network as gateway
        ip4_addr_z.ip4_addr_set_u32(&gw_addr, ip4_addr_z.ip4_addr_get_u32(&gw_addr) | def_z.PP_HTONL(0x00000001));
    }

    // netif is now bound to DHCP leased address - set this before assigning the address
    // to ensure the callback can use dhcp_supplied_address()
    dhcp_set_state(d, dhcp_p.DHCP_STATE_BOUND);

    netif_z.netif_set_addr(netif, &d.offered_ip_addr, &sn_mask, &gw_addr);
    // interface is used by routing now that an address is set
}

// Renew an existing DHCP lease at the involved DHCP server.
//
// @param netif network interface which must renew its lease
pub fn dhcp_renew(netif: *netif_z.netif) err_t {
    const dhcp_ = netif_dhcp_data(netif).?;
    var result: err_t = undefined;
    var msecs: u16 = undefined;
    var i: u8 = undefined;
    dhcp_set_state(dhcp_, dhcp_p.DHCP_STATE_RENEWING);

    // create and initialize the DHCP message header
    result = dhcp_create_msg(netif, dhcp_, dhcp_p.DHCP_REQUEST);
    if (result == err_z.ERR_OK) {
        dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_MAX_MSG_SIZE, dhcp_p.DHCP_OPTION_MAX_MSG_SIZE_LEN);
        dhcp_option_short(dhcp_, DHCP_MAX_MSG_LEN(netif));

        dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_PARAMETER_REQUEST_LIST, dhcp_discover_request_options.len);
        i = 0;
        while (i < dhcp_discover_request_options.len) : (i += 1) {
            dhcp_option_byte(dhcp_, dhcp_discover_request_options[i]);
        }

        dhcp_option_hostname(dhcp_, netif);

        // append DHCP message trailer
        dhcp_option_trailer(dhcp_);

        pbuf_z.pbuf_realloc(dhcp_.p_out.?, @intCast(@sizeOf(dhcp_p.dhcp_msg) - dhcp_p.DHCP_OPTIONS_LEN + dhcp_.options_out_len));

        _ = udp_z.udp_sendto_if(dhcp_pcb, dhcp_.p_out.?, &dhcp_.server_ip_addr, DHCP_SERVER_PORT, netif);
        dhcp_delete_msg(dhcp_);
    } else {}
    if (dhcp_.tries < 255) {
        dhcp_.tries += 1;
    }
    // back-off on retries, but to a maximum of 20 seconds
    msecs = if (dhcp_.tries < 10) @as(u16, dhcp_.tries) * 2000 else 20 * 1000;
    dhcp_.request_timeout = (msecs + DHCP_FINE_TIMER_MSECS - 1) / DHCP_FINE_TIMER_MSECS;
    return result;
}

// Rebind with a DHCP server for an existing DHCP lease.
//
// @param netif network interface which must rebind with a DHCP server
fn dhcp_rebind(netif: *netif_z.netif) err_t {
    const dhcp_ = netif_dhcp_data(netif).?;
    var result: err_t = undefined;
    var msecs: u16 = undefined;
    var i: u8 = undefined;
    dhcp_set_state(dhcp_, dhcp_p.DHCP_STATE_REBINDING);

    // create and initialize the DHCP message header
    result = dhcp_create_msg(netif, dhcp_, dhcp_p.DHCP_REQUEST);
    if (result == err_z.ERR_OK) {
        dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_MAX_MSG_SIZE, dhcp_p.DHCP_OPTION_MAX_MSG_SIZE_LEN);
        dhcp_option_short(dhcp_, DHCP_MAX_MSG_LEN(netif));

        dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_PARAMETER_REQUEST_LIST, dhcp_discover_request_options.len);
        i = 0;
        while (i < dhcp_discover_request_options.len) : (i += 1) {
            dhcp_option_byte(dhcp_, dhcp_discover_request_options[i]);
        }

        dhcp_option_hostname(dhcp_, netif);

        dhcp_option_trailer(dhcp_);

        pbuf_z.pbuf_realloc(dhcp_.p_out.?, @intCast(@sizeOf(dhcp_p.dhcp_msg) - dhcp_p.DHCP_OPTIONS_LEN + dhcp_.options_out_len));

        // broadcast to server
        _ = udp_z.udp_sendto_if(dhcp_pcb, dhcp_.p_out.?, ip_addr_z.IP_ADDR_BROADCAST, DHCP_SERVER_PORT, netif);
        dhcp_delete_msg(dhcp_);
    } else {}
    if (dhcp_.tries < 255) {
        dhcp_.tries += 1;
    }
    msecs = if (dhcp_.tries < 10) @as(u16, dhcp_.tries) * 1000 else 10 * 1000;
    dhcp_.request_timeout = (msecs + DHCP_FINE_TIMER_MSECS - 1) / DHCP_FINE_TIMER_MSECS;
    return result;
}

// Enter REBOOTING state to verify an existing lease
//
// @param netif network interface which must reboot
fn dhcp_reboot(netif: *netif_z.netif) err_t {
    const dhcp_ = netif_dhcp_data(netif).?;
    var result: err_t = undefined;
    var msecs: u16 = undefined;
    var i: u8 = undefined;
    dhcp_set_state(dhcp_, dhcp_p.DHCP_STATE_REBOOTING);

    // create and initialize the DHCP message header
    result = dhcp_create_msg(netif, dhcp_, dhcp_p.DHCP_REQUEST);
    if (result == err_z.ERR_OK) {
        dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_MAX_MSG_SIZE, dhcp_p.DHCP_OPTION_MAX_MSG_SIZE_LEN);
        dhcp_option_short(dhcp_, DHCP_MAX_MSG_LEN_MIN_REQUIRED);

        dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_REQUESTED_IP, 4);
        dhcp_option_long(dhcp_, def_z.lwip_ntohl(ip4_addr_z.ip4_addr_get_u32(&dhcp_.offered_ip_addr)));

        dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_PARAMETER_REQUEST_LIST, dhcp_discover_request_options.len);
        i = 0;
        while (i < dhcp_discover_request_options.len) : (i += 1) {
            dhcp_option_byte(dhcp_, dhcp_discover_request_options[i]);
        }

        dhcp_option_trailer(dhcp_);

        pbuf_z.pbuf_realloc(dhcp_.p_out.?, @intCast(@sizeOf(dhcp_p.dhcp_msg) - dhcp_p.DHCP_OPTIONS_LEN + dhcp_.options_out_len));

        // broadcast to server
        _ = udp_z.udp_sendto_if(dhcp_pcb, dhcp_.p_out.?, ip_addr_z.IP_ADDR_BROADCAST, DHCP_SERVER_PORT, netif);
        dhcp_delete_msg(dhcp_);
    } else {}
    if (dhcp_.tries < 255) {
        dhcp_.tries += 1;
    }
    msecs = if (dhcp_.tries < 10) @as(u16, dhcp_.tries) * 1000 else 10 * 1000;
    dhcp_.request_timeout = (msecs + DHCP_FINE_TIMER_MSECS - 1) / DHCP_FINE_TIMER_MSECS;
    return result;
}

// Release a DHCP lease and stop DHCP statemachine (and AUTOIP if LWIP_DHCP_AUTOIP_COOP).
//
// @param netif network interface
pub fn dhcp_release_and_stop(netif: *netif_z.netif) void {
    const dhcp_ = netif_dhcp_data(netif);
    var server_ip_addr: ip_addr_z.ip_addr_t = undefined;

    if (dhcp_ == null) {
        return;
    }
    const d = dhcp_.?;

    // already off? -> nothing to do
    if (d.state == dhcp_p.DHCP_STATE_OFF) {
        return;
    }

    ip_addr_z.ip_addr_copy(&server_ip_addr, d.server_ip_addr);

    // clean old DHCP offer
    ip_addr_z.ip_addr_set_zero_ip4(&d.server_ip_addr);
    ip4_addr_z.ip4_addr_set_zero(&d.offered_ip_addr);
    ip4_addr_z.ip4_addr_set_zero(&d.offered_sn_mask);
    ip4_addr_z.ip4_addr_set_zero(&d.offered_gw_addr);
    d.offered_t2_rebind = 0;
    d.offered_t1_renew = 0;
    d.offered_t0_lease = 0;
    d.t0_timeout = 0;
    d.lease_used = 0;
    d.t2_rebind_time = 0;
    d.t1_renew_time = 0;

    // send release message when current IP was assigned via DHCP
    if (dhcp_supplied_address(netif) != 0) {
        // create and initialize the DHCP message header
        const result: err_t = dhcp_create_msg(netif, d, dhcp_p.DHCP_RELEASE);
        if (result == err_z.ERR_OK) {
            dhcp_option(d, dhcp_p.DHCP_OPTION_SERVER_ID, 4);
            dhcp_option_long(d, def_z.lwip_ntohl(ip4_addr_z.ip4_addr_get_u32(ip_addr_z.ip_2_ip4(&server_ip_addr))));

            dhcp_option_trailer(d);

            pbuf_z.pbuf_realloc(d.p_out.?, @intCast(@sizeOf(dhcp_p.dhcp_msg) - dhcp_p.DHCP_OPTIONS_LEN + d.options_out_len));

            _ = udp_z.udp_sendto_if(dhcp_pcb, d.p_out.?, &server_ip_addr, DHCP_SERVER_PORT, netif);
            dhcp_delete_msg(d);
        } else {
            // sending release failed, but that's not a problem since the correct behaviour of dhcp does not rely on release
        }
    }

    // remove IP address from interface (prevents routing from selecting this interface)
    netif_z.netif_set_addr(netif, ip_addr_z.IP4_ADDR_ANY4, ip_addr_z.IP4_ADDR_ANY4, ip_addr_z.IP4_ADDR_ANY4);

    arch_z.LWIP_ASSERT("reply wasn't freed", d.msg_in == null, @src());
    dhcp_set_state(d, dhcp_p.DHCP_STATE_OFF);

    if (d.pcb_allocated != 0) {
        dhcp_dec_pcb_refcount(); // free DHCP PCB if not needed any more
        d.pcb_allocated = 0;
    }
}

// @deprecated Use dhcp_release_and_stop() instead.
// This function calls dhcp_release_and_stop() internally.
pub fn dhcp_release(netif: *netif_z.netif) err_t {
    dhcp_release_and_stop(netif);
    return err_z.ERR_OK;
}

// @deprecated Use dhcp_release_and_stop() instead.
// This function calls dhcp_release_and_stop() internally.
pub fn dhcp_stop(netif: *netif_z.netif) void {
    dhcp_release_and_stop(netif);
}

// Set the DHCP state of a DHCP client.
//
// If the state changed, reset the number of tries.
fn dhcp_set_state(dhcp_: *dhcp, new_state: u8) void {
    if (new_state != dhcp_.state) {
        dhcp_.state = new_state;
        dhcp_.tries = 0;
        dhcp_.request_timeout = 0;
    }
}

// Concatenate an option type and length field to the outgoing
// DHCP message.
fn dhcp_option(dhcp_: *dhcp, option_type: u8, option_len: u8) void {
    arch_z.LWIP_ASSERT("dhcp_option: dhcp->options_out_len + 2 + option_len <= DHCP_OPTIONS_LEN", @as(u32, dhcp_.options_out_len) + 2 + option_len <= dhcp_p.DHCP_OPTIONS_LEN, @src());
    dhcp_.msg_out.?.options[dhcp_.options_out_len] = option_type;
    dhcp_.options_out_len += 1;
    dhcp_.msg_out.?.options[dhcp_.options_out_len] = option_len;
    dhcp_.options_out_len += 1;
}

// Concatenate a single byte to the outgoing DHCP message.
fn dhcp_option_byte(dhcp_: *dhcp, value: u8) void {
    arch_z.LWIP_ASSERT("dhcp_option_byte: dhcp->options_out_len < DHCP_OPTIONS_LEN", dhcp_.options_out_len < dhcp_p.DHCP_OPTIONS_LEN, @src());
    dhcp_.msg_out.?.options[dhcp_.options_out_len] = value;
    dhcp_.options_out_len += 1;
}

fn dhcp_option_short(dhcp_: *dhcp, value: u16) void {
    arch_z.LWIP_ASSERT("dhcp_option_short: dhcp->options_out_len + 2 <= DHCP_OPTIONS_LEN", @as(u32, dhcp_.options_out_len) + 2 <= dhcp_p.DHCP_OPTIONS_LEN, @src());
    dhcp_.msg_out.?.options[dhcp_.options_out_len] = @intCast((value & 0xff00) >> 8);
    dhcp_.options_out_len += 1;
    dhcp_.msg_out.?.options[dhcp_.options_out_len] = @intCast(value & 0x00ff);
    dhcp_.options_out_len += 1;
}

fn dhcp_option_long(dhcp_: *dhcp, value: u32) void {
    arch_z.LWIP_ASSERT("dhcp_option_long: dhcp->options_out_len + 4 <= DHCP_OPTIONS_LEN", @as(u32, dhcp_.options_out_len) + 4 <= dhcp_p.DHCP_OPTIONS_LEN, @src());
    dhcp_.msg_out.?.options[dhcp_.options_out_len] = @intCast((value & 0xff000000) >> 24);
    dhcp_.options_out_len += 1;
    dhcp_.msg_out.?.options[dhcp_.options_out_len] = @intCast((value & 0x00ff0000) >> 16);
    dhcp_.options_out_len += 1;
    dhcp_.msg_out.?.options[dhcp_.options_out_len] = @intCast((value & 0x0000ff00) >> 8);
    dhcp_.options_out_len += 1;
    dhcp_.msg_out.?.options[dhcp_.options_out_len] = @intCast(value & 0x000000ff);
    dhcp_.options_out_len += 1;
}

fn dhcp_option_hostname(dhcp_: *dhcp, netif: *netif_z.netif) void {
    if (netif.hostname != null) {
        const namelen = arch_z.strlen(netif.hostname.?);
        if (namelen > 0) {
            var len: usize = undefined;
            var p: [*:0]const u8 = netif.hostname.?;
            // Shrink len to available bytes (need 2 bytes for OPTION_HOSTNAME
            // and 1 byte for trailer)
            const available: usize = dhcp_p.DHCP_OPTIONS_LEN - dhcp_.options_out_len - 3;
            arch_z.LWIP_ASSERT("DHCP: hostname is too long!", namelen <= available, @src());
            len = @min(namelen, available);
            arch_z.LWIP_ASSERT("DHCP: hostname is too long!", len <= 0xFF, @src());
            dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_HOSTNAME, @intCast(len));
            while (len != 0) {
                len -= 1;
                dhcp_option_byte(dhcp_, p[0]);
                p += 1;
            }
        }
    }
}

// Extract the DHCP message and the DHCP options.
//
// Extract the DHCP message and the DHCP options, each into a contiguous
// piece of memory. As a DHCP message is variable sized by its options,
// and also allows overriding some fields for options, the easy approach
// is to first unfold the options into a contiguous piece of memory, and
// use that further on.
fn dhcp_parse_reply(dhcp_: *dhcp, p: *pbuf_z.pbuf) err_t {
    var options: [*]u8 = undefined;
    var offset: u16 = undefined;
    var offset_max: u16 = undefined;
    var options_idx: u16 = undefined;
    var options_idx_max: u16 = undefined;
    var q: ?*pbuf_z.pbuf = undefined;
    var parse_file_as_options: bool = false;
    var parse_sname_as_options: bool = false;

    // clear received options
    dhcp_clear_all_options();
    // check that beginning of dhcp_msg (up to and including chaddr) is in first pbuf
    if (p.len < dhcp_p.DHCP_SNAME_OFS) {
        return err_z.ERR_BUF;
    }
    dhcp_.msg_in = @ptrCast(p.payload);

    // parse options

    // start with options field
    options_idx = dhcp_p.DHCP_OPTIONS_OFS;
    // parse options to the end of the received packet
    options_idx_max = p.tot_len;
    again: while (true) {
        q = p;
        while ((q != null) and (options_idx >= q.?.len)) {
            options_idx -= q.?.len;
            options_idx_max -= q.?.len;
            q = q.?.next;
        }
        if (q == null) {
            return err_z.ERR_BUF;
        }
        offset = options_idx;
        offset_max = options_idx_max;
        options = q.?.payload;
        // at least 1 byte to read and no end marker, then at least 3 bytes to read?
        while ((q != null) and (options[offset] != dhcp_p.DHCP_OPTION_END) and (offset < offset_max)) {
            const op: u8 = options[offset];
            var len: u8 = undefined;
            var decode_len: u8 = 0;
            var decode_idx: i32 = -1;
            var val_offset: u16 = offset +% 2;
            // len byte might be in the next pbuf
            if ((offset + 1) < q.?.len) {
                len = options[offset + 1];
            } else {
                len = if (q.?.next != null) q.?.next.?.payload[0] else 0;
            }
            decode_len = len;
            switch (op) {
                // case(DHCP_OPTION_END): handled above
                dhcp_p.DHCP_OPTION_PAD => {
                    // special option: no len encoded
                    len = 0;
                    decode_len = 0;
                    // will be increased below
                    offset -%= 1;
                },
                dhcp_p.DHCP_OPTION_SUBNET_MASK => {
                    if (arch_z.LWIP_ERROR("len == 4", len == 4, @src())) return err_z.ERR_VAL;
                    decode_idx = DHCP_OPTION_IDX_SUBNET_MASK;
                },
                dhcp_p.DHCP_OPTION_ROUTER => {
                    decode_len = 4; // only copy the first given router
                    if (arch_z.LWIP_ERROR("len >= decode_len", len >= decode_len, @src())) return err_z.ERR_VAL;
                    decode_idx = DHCP_OPTION_IDX_ROUTER;
                },
                dhcp_p.DHCP_OPTION_DNS_SERVER => {
                    // special case: there might be more than one server
                    if (arch_z.LWIP_ERROR("len % 4 == 0", len % 4 == 0, @src())) return err_z.ERR_VAL;
                    // limit number of DNS servers
                    decode_len = @min(len, 4 * opt_z.DNS_MAX_SERVERS);
                    if (arch_z.LWIP_ERROR("len >= decode_len", len >= decode_len, @src())) return err_z.ERR_VAL;
                    decode_idx = DHCP_OPTION_IDX_DNS_SERVER;
                },
                dhcp_p.DHCP_OPTION_LEASE_TIME => {
                    if (arch_z.LWIP_ERROR("len == 4", len == 4, @src())) return err_z.ERR_VAL;
                    decode_idx = DHCP_OPTION_IDX_LEASE_TIME;
                },
                dhcp_p.DHCP_OPTION_OVERLOAD => {
                    if (arch_z.LWIP_ERROR("len == 1", len == 1, @src())) return err_z.ERR_VAL;
                    // decode overload only in options, not in file/sname: invalid packet
                    if (arch_z.LWIP_ERROR("overload in file/sname", options_idx == dhcp_p.DHCP_OPTIONS_OFS, @src())) return err_z.ERR_VAL;
                    decode_idx = DHCP_OPTION_IDX_OVERLOAD;
                },
                dhcp_p.DHCP_OPTION_MESSAGE_TYPE => {
                    if (arch_z.LWIP_ERROR("len == 1", len == 1, @src())) return err_z.ERR_VAL;
                    decode_idx = DHCP_OPTION_IDX_MSG_TYPE;
                },
                dhcp_p.DHCP_OPTION_SERVER_ID => {
                    if (arch_z.LWIP_ERROR("len == 4", len == 4, @src())) return err_z.ERR_VAL;
                    decode_idx = DHCP_OPTION_IDX_SERVER_ID;
                },
                dhcp_p.DHCP_OPTION_T1 => {
                    if (arch_z.LWIP_ERROR("len == 4", len == 4, @src())) return err_z.ERR_VAL;
                    decode_idx = DHCP_OPTION_IDX_T1;
                },
                dhcp_p.DHCP_OPTION_T2 => {
                    if (arch_z.LWIP_ERROR("len == 4", len == 4, @src())) return err_z.ERR_VAL;
                    decode_idx = DHCP_OPTION_IDX_T2;
                },
                else => {
                    decode_len = 0;
                },
            }
            offset +%= @as(u16, len) + 2;
            if (decode_len > 0) {
                var value: u32 = 0;
                var copy_len: u16 = undefined;
                while (true) { // decode_next
                    arch_z.LWIP_ASSERT("check decode_idx", decode_idx >= 0 and decode_idx < DHCP_OPTION_IDX_MAX, @src());
                    if (!dhcp_option_given(@intCast(decode_idx))) {
                        copy_len = @min(decode_len, 4);
                        if (pbuf_z.pbuf_copy_partial(q, @ptrCast(&value), copy_len, val_offset) != copy_len) {
                            return err_z.ERR_BUF;
                        }
                        if (decode_len > 4) {
                            // decode more than one u32_t
                            if (arch_z.LWIP_ERROR("decode_len % 4 == 0", decode_len % 4 == 0, @src())) return err_z.ERR_VAL;
                            dhcp_got_option(@intCast(decode_idx));
                            dhcp_set_option_value(@intCast(decode_idx), def_z.lwip_htonl(value));
                            decode_len -= 4;
                            val_offset += 4;
                            decode_idx += 1;
                            continue; // goto decode_next
                        } else if (decode_len == 4) {
                            value = def_z.lwip_ntohl(value);
                        } else {
                            if (arch_z.LWIP_ERROR("invalid decode_len", decode_len == 1, @src())) return err_z.ERR_VAL;
                            value = @as([*]u8, @ptrCast(&value))[0];
                        }
                        dhcp_got_option(@intCast(decode_idx));
                        dhcp_set_option_value(@intCast(decode_idx), value);
                    }
                    break;
                }
            }
            if (offset >= q.?.len) {
                offset -%= q.?.len;
                offset_max -= q.?.len;
                if ((offset < offset_max) and offset_max != 0) {
                    q = q.?.next;
                    arch_z.LWIP_ASSERT("next pbuf was null", q != null, @src());
                    options = q.?.payload;
                } else {
                    // We've run out of bytes, probably no end marker. Don't proceed.
                    break;
                }
            }
        }
        // is this an overloaded message?
        if (dhcp_option_given(DHCP_OPTION_IDX_OVERLOAD)) {
            const overload: u32 = dhcp_get_option_value(DHCP_OPTION_IDX_OVERLOAD);
            dhcp_clear_option(DHCP_OPTION_IDX_OVERLOAD);
            if (overload == dhcp_p.DHCP_OVERLOAD_FILE) {
                parse_file_as_options = true;
            } else if (overload == dhcp_p.DHCP_OVERLOAD_SNAME) {
                parse_sname_as_options = true;
            } else if (overload == dhcp_p.DHCP_OVERLOAD_SNAME_FILE) {
                parse_sname_as_options = true;
                parse_file_as_options = true;
            } else {}
        }
        if (parse_file_as_options) {
            // if both are overloaded, parse file first and then sname (RFC 2131 ch. 4.1)
            parse_file_as_options = false;
            options_idx = dhcp_p.DHCP_FILE_OFS;
            options_idx_max = dhcp_p.DHCP_FILE_OFS + dhcp_p.DHCP_FILE_LEN;
            continue :again;
        } else if (parse_sname_as_options) {
            parse_sname_as_options = false;
            options_idx = dhcp_p.DHCP_SNAME_OFS;
            options_idx_max = dhcp_p.DHCP_SNAME_OFS + dhcp_p.DHCP_SNAME_LEN;
            continue :again;
        }
        return err_z.ERR_OK;
    }
}

// If an incoming DHCP message is in response to us, then trigger the state machine
fn dhcp_recv(arg: ?*anyopaque, pcb: *udp_z.udp_pcb, p: *pbuf_z.pbuf, addr: *const ip_addr_z.ip_addr_t, port: u16) void {
    const netif = ip_z.ip_current_input_netif().?;
    const dhcp_ = netif_dhcp_data(netif);
    const reply_msg: *dhcp_p.dhcp_msg = @ptrCast(p.payload);
    var msg_type: u8 = undefined;
    var i: u8 = undefined;

    _ = arg;

    free_pbuf_and_return: {
        // Caught DHCP message from netif that does not have DHCP enabled? -> not interested
        if ((dhcp_ == null) or (dhcp_.?.pcb_allocated == 0)) {
            break :free_pbuf_and_return;
        }
        const d = dhcp_.?;

        arch_z.LWIP_ASSERT("invalid server address type", ip_addr_z.IP_IS_V4(addr), @src());

        // prevent warnings about unused arguments
        _ = pcb;
        _ = port;

        arch_z.LWIP_ASSERT("reply wasn't freed", d.msg_in == null, @src());

        if (p.len < DHCP_MIN_REPLY_LEN) {
            break :free_pbuf_and_return;
        }

        if (reply_msg.op != dhcp_p.DHCP_BOOTREPLY) {
            break :free_pbuf_and_return;
        }
        // iterate through hardware address and match against DHCP message
        i = 0;
        while (i < netif.hwaddr_len and i < netif_z.NETIF_MAX_HWADDR_LEN and i < dhcp_p.DHCP_CHADDR_LEN) : (i += 1) {
            if (netif.hwaddr[i] != reply_msg.chaddr[i]) {
                break :free_pbuf_and_return;
            }
        }
        // match transaction ID against what we expected
        if (def_z.lwip_ntohl(reply_msg.xid) != d.xid) {
            break :free_pbuf_and_return;
        }
        // option fields could be unfold?
        if (dhcp_parse_reply(d, p) != err_z.ERR_OK) {
            break :free_pbuf_and_return;
        }

        // obtain pointer to DHCP message type
        if (!dhcp_option_given(DHCP_OPTION_IDX_MSG_TYPE)) {
            break :free_pbuf_and_return;
        }

        // read DHCP message type
        msg_type = @truncate(dhcp_get_option_value(DHCP_OPTION_IDX_MSG_TYPE));
        // message type is DHCP ACK?
        if (msg_type == dhcp_p.DHCP_ACK) {
            // in requesting state?
            if (d.state == dhcp_p.DHCP_STATE_REQUESTING) {
                dhcp_handle_ack(netif);
                // bind interface to the acknowledged lease address
                dhcp_bind(netif);
            }
            // already bound to the given lease address?
            else if ((d.state == dhcp_p.DHCP_STATE_REBOOTING) or (d.state == dhcp_p.DHCP_STATE_REBINDING) or
                (d.state == dhcp_p.DHCP_STATE_RENEWING))
            {
                dhcp_handle_ack(netif);
                dhcp_bind(netif);
            }
        }
        // received a DHCP_NAK in appropriate state?
        else if ((msg_type == dhcp_p.DHCP_NAK) and
            ((d.state == dhcp_p.DHCP_STATE_REBOOTING) or (d.state == dhcp_p.DHCP_STATE_REQUESTING) or
            (d.state == dhcp_p.DHCP_STATE_REBINDING) or (d.state == dhcp_p.DHCP_STATE_RENEWING)))
        {
            dhcp_handle_nak(netif);
        }
        // received a DHCP_OFFER in DHCP_STATE_SELECTING state?
        else if ((msg_type == dhcp_p.DHCP_OFFER) and (d.state == dhcp_p.DHCP_STATE_SELECTING)) {
            d.request_timeout = 0;
            // remember offered lease
            dhcp_handle_offer(netif);
        }
    }

    // free_pbuf_and_return:
    if (dhcp_ != null) {
        dhcp_.?.msg_in = null;
    }
    _ = pbuf_z.pbuf_free(p);
}

// Create a DHCP request, fill in common headers
//
// @param netif the netif under DHCP control
// @param dhcp dhcp control struct
// @param message_type message type of the request
fn dhcp_create_msg(netif: *netif_z.netif, dhcp_: *dhcp, message_type: u8) err_t {
    var i: u16 = undefined;
    // default global transaction identifier starting value (easy to match
    // with a packet analyser). We simply increment for each new request.
    // Predefine DHCP_GLOBAL_XID to a better value or a function call to generate one
    // at runtime, any supporting function prototypes can be defined in DHCP_GLOBAL_XID_HEADER
    const S = struct {
        var xid: u32 = 0;
    };
    arch_z.LWIP_ASSERT("dhcp_create_msg: dhcp->p_out == NULL", dhcp_.p_out == null, @src());
    arch_z.LWIP_ASSERT("dhcp_create_msg: dhcp->msg_out == NULL", dhcp_.msg_out == null, @src());
    dhcp_.p_out = pbuf_z.pbuf_alloc(pbuf_z.PBUF_TRANSPORT, @sizeOf(dhcp_p.dhcp_msg), pbuf_z.PBUF_RAM);
    if (dhcp_.p_out == null) {
        return err_z.ERR_MEM;
    }
    arch_z.LWIP_ASSERT("dhcp_create_msg: check that first pbuf can hold struct dhcp_msg", (dhcp_.p_out.?.len >= @sizeOf(dhcp_p.dhcp_msg)), @src());

    // DHCP_REQUEST should reuse 'xid' from DHCPOFFER
    if (message_type != dhcp_p.DHCP_REQUEST) {
        // reuse transaction identifier in retransmissions
        if (dhcp_.tries == 0) {
            S.xid = arch_z.LWIP_RAND();
        }
        dhcp_.xid = S.xid;
    }

    dhcp_.msg_out = @ptrCast(dhcp_.p_out.?.payload);
    const msg = dhcp_.msg_out.?;

    msg.op = dhcp_p.DHCP_BOOTREQUEST;
    // @todo: make link layer independent
    msg.htype = dhcp_p.DHCP_HTYPE_ETH;
    msg.hlen = netif.hwaddr_len;
    msg.hops = 0;
    msg.xid = def_z.lwip_htonl(dhcp_.xid);
    msg.secs = 0;
    // we don't need the broadcast flag since we can receive unicast traffic
    // before being fully configured!
    msg.flags = 0;
    msg.ciaddr.addr = 0;
    // set ciaddr to netif->ip_addr based on message_type and state
    if ((message_type == dhcp_p.DHCP_INFORM) or (message_type == dhcp_p.DHCP_DECLINE) or (message_type == dhcp_p.DHCP_RELEASE) or
        ((message_type == dhcp_p.DHCP_REQUEST) and // DHCP_STATE_BOUND not used for sending!
            ((dhcp_.state == dhcp_p.DHCP_STATE_RENEWING) or dhcp_.state == dhcp_p.DHCP_STATE_REBINDING)))
    {
        msg.ciaddr.addr = netif_z.netif_ip4_addr(netif).addr;
    }
    msg.yiaddr.addr = 0;
    msg.siaddr.addr = 0;
    msg.giaddr.addr = 0;
    i = 0;
    while (i < dhcp_p.DHCP_CHADDR_LEN) : (i += 1) {
        // copy netif hardware address, pad with zeroes
        msg.chaddr[i] = if (i < netif.hwaddr_len and i < netif_z.NETIF_MAX_HWADDR_LEN) netif.hwaddr[i] else 0; // pad byte
    }
    i = 0;
    while (i < dhcp_p.DHCP_SNAME_LEN) : (i += 1) {
        msg.sname[i] = 0;
    }
    i = 0;
    while (i < dhcp_p.DHCP_FILE_LEN) : (i += 1) {
        msg.file[i] = 0;
    }
    msg.cookie = def_z.PP_HTONL(dhcp_p.DHCP_MAGIC_COOKIE);
    dhcp_.options_out_len = 0;
    // fill options field with an incrementing array (for debugging purposes)
    i = 0;
    while (i < dhcp_p.DHCP_OPTIONS_LEN) : (i += 1) {
        msg.options[i] = @truncate(i); // for debugging only, no matter if truncated
    }
    // Add option MESSAGE_TYPE
    dhcp_option(dhcp_, dhcp_p.DHCP_OPTION_MESSAGE_TYPE, dhcp_p.DHCP_OPTION_MESSAGE_TYPE_LEN);
    dhcp_option_byte(dhcp_, message_type);
    return err_z.ERR_OK;
}

// Free previously allocated memory used to send a DHCP request.
//
// @param dhcp the dhcp struct to free the request from
fn dhcp_delete_msg(dhcp_: *dhcp) void {
    arch_z.LWIP_ASSERT("dhcp_delete_msg: dhcp->p_out != NULL", dhcp_.p_out != null, @src());
    arch_z.LWIP_ASSERT("dhcp_delete_msg: dhcp->msg_out != NULL", dhcp_.msg_out != null, @src());
    if (dhcp_.p_out != null) {
        _ = pbuf_z.pbuf_free(dhcp_.p_out);
    }
    dhcp_.p_out = null;
    dhcp_.msg_out = null;
}

// Add a DHCP message trailer
//
// Adds the END option to the DHCP message, and if
// necessary, up to three padding bytes.
//
// @param dhcp DHCP state structure
fn dhcp_option_trailer(dhcp_: *dhcp) void {
    arch_z.LWIP_ASSERT("dhcp_option_trailer: dhcp->msg_out != NULL\n", dhcp_.msg_out != null, @src());
    arch_z.LWIP_ASSERT("dhcp_option_trailer: dhcp->options_out_len < DHCP_OPTIONS_LEN\n", dhcp_.options_out_len < dhcp_p.DHCP_OPTIONS_LEN, @src());
    dhcp_.msg_out.?.options[dhcp_.options_out_len] = dhcp_p.DHCP_OPTION_END;
    dhcp_.options_out_len += 1;
    // packet is too small, or not 4 byte aligned?
    while (((dhcp_.options_out_len < dhcp_p.DHCP_MIN_OPTIONS_LEN) or ((dhcp_.options_out_len & 3) != 0)) and
        (dhcp_.options_out_len < dhcp_p.DHCP_OPTIONS_LEN))
    {
        // add a fill/padding byte
        dhcp_.msg_out.?.options[dhcp_.options_out_len] = 0;
        dhcp_.options_out_len += 1;
    }
}

// check if DHCP supplied netif->ip_addr
//
// @param netif the netif to check
// @return 1 if DHCP supplied netif->ip_addr (states BOUND or RENEWING),
//         0 otherwise
pub fn dhcp_supplied_address(netif: ?*const netif_z.netif) u8 {
    if ((netif != null) and (netif_dhcp_data(netif.?) != null)) {
        const dhcp_ = netif_dhcp_data(netif.?).?;
        return @intFromBool((dhcp_.state == dhcp_p.DHCP_STATE_BOUND) or (dhcp_.state == dhcp_p.DHCP_STATE_RENEWING));
    }
    return 0;
}
