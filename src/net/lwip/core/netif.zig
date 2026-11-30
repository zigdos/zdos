// lwIP network interface abstraction
//
// netif API (to be used from TCPIP thread)
const std = @import("std");
const opt_z = @import("../opt.zig");
const arch_z = @import("../arch.zig");
const err_z = @import("../err.zig");
const def_z = @import("def.zig");
const pbuf_z = @import("pbuf.zig");
const ip_z = @import("ip.zig");
const ip_addr_z = @import("ip_addr.zig");
const ip4_addr_z = @import("ipv4/ip4_addr.zig");
const etharp_z = @import("ipv4/etharp.zig");
const dhcp_z = @import("ipv4/dhcp.zig");
const ethernet_z = @import("../netif/ethernet.zig");
const tcp_z = @import("tcp.zig");
const udp_z = @import("udp.zig");
const raw_z = @import("raw.zig");

const err_t = err_z.err_t;

// Throughout this file, IP addresses are expected to be in
// the same byte order as in IP_PCB.

// Must be the maximum of all used hardware address lengths
// across all types of interfaces in use.
// This does not have to be changed, normally.
pub const NETIF_MAX_HWADDR_LEN = 6;

// The size of a fully constructed netif name which the
// netif can be identified by in APIs. Composed of
// 2 chars, 3 (max) digits, and 1 \0
pub const NETIF_NAMESIZE = 6;

// Whether the network interface is 'up'. This is
// a software flag used to control whether this network
// interface is enabled and processes traffic.
// It must be set by the startup code before this netif can be used
// (also for dhcp/autoip).
pub const NETIF_FLAG_UP = 0x01;
// If set, the netif has broadcast capability.
// Set by the netif driver in its init function.
pub const NETIF_FLAG_BROADCAST = 0x02;
// If set, the interface has an active link
// (set by the network interface driver).
// Either set by the netif driver in its init function (if the link
// is up at that time) or at a later point once the link comes up
// (if link detection is supported by the hardware).
pub const NETIF_FLAG_LINK_UP = 0x04;
// If set, the netif is an ethernet device using ARP.
// Set by the netif driver in its init function.
// Used to check input packet types and use of DHCP.
pub const NETIF_FLAG_ETHARP = 0x08;
// If set, the netif is an ethernet device. It might not use
// ARP or TCP/IP if it is used for PPPoE only.
pub const NETIF_FLAG_ETHERNET = 0x10;
// If set, the netif has IGMP capability.
// Set by the netif driver in its init function.
pub const NETIF_FLAG_IGMP = 0x20;
// If set, the netif has MLD6 capability.
// Set by the netif driver in its init function.
pub const NETIF_FLAG_MLD6 = 0x40;

pub const LWIP_NETIF_CLIENT_DATA_INDEX_DHCP = 0;
pub const LWIP_NETIF_CLIENT_DATA_INDEX_MAX = 1;

// MAC Filter Actions, these are passed to a netif's igmp_mac_filter or
// mld_mac_filter callback function.
// Delete a filter entry
pub const NETIF_DEL_MAC_FILTER = 0;
// Add a filter entry
pub const NETIF_ADD_MAC_FILTER = 1;

// Function prototype for netif init functions. Set up flags and output/linkoutput
// callback functions in this function.
//
// @param netif The netif to initialize
pub const netif_init_fn = *const fn (netif_: *netif) err_t;
// Function prototype for netif->input functions. This function is saved as 'input'
// callback function in the netif struct. Call it when a packet has been received.
//
// @param p The received packet, copied into a pbuf
// @param inp The netif which received the packet
pub const netif_input_fn = *const fn (p: *pbuf_z.pbuf, inp: *netif) err_t;

// Function prototype for netif->output functions. Called by lwIP when a packet
// shall be sent. For ethernet netif, set this to 'etharp_output' and set
// 'linkoutput'.
//
// @param netif The netif which shall send a packet
// @param p The packet to send (p->payload points to IP header)
// @param ipaddr The IP address to which the packet shall be sent
pub const netif_output_fn = *const fn (netif_: *netif, p: *pbuf_z.pbuf, ipaddr: *const ip4_addr_z.ip4_addr_t) err_t;

// Function prototype for netif->linkoutput functions. Only used for ethernet
// netifs. This function is called by ARP when a packet shall be sent.
//
// @param netif The netif which shall send a packet
// @param p The packet to send (raw ethernet packet)
pub const netif_linkoutput_fn = *const fn (netif_: *netif, p: *pbuf_z.pbuf) err_t;
// Function prototype for netif status- or link-callback functions.
pub const netif_status_callback_fn = *const fn (netif_: *netif) void;

// Get client data. Obtain ID from netif_alloc_client_data_id().
pub fn netif_get_client_data(netif_: *netif, id: usize) *?*anyopaque {
    return &netif_.client_data[id];
}
// Set client data. Obtain ID from netif_alloc_client_data_id().
pub fn netif_set_client_data(netif_: *netif, id: usize, data: ?*anyopaque) void {
    netif_get_client_data(netif_, id).* = data;
}

// Generic data structure used for all lwIP network interfaces.
// The following fields should be filled in by the initialization
// function for the device driver: hwaddr_len, hwaddr[], mtu, flags
pub const netif = struct {
    // pointer to next in linked list
    next: ?*netif,

    // IP address configuration in network byte order
    ip_addr: ip_addr_z.ip_addr_t,
    netmask: ip_addr_z.ip_addr_t,
    gw: ip_addr_z.ip_addr_t,
    // This function is called by the network device driver
    // to pass a packet up the TCP/IP stack.
    input: ?netif_input_fn,
    // This function is called by the IP module when it wants
    // to send a packet on the interface. This function typically
    // first resolves the hardware address, then sends the packet.
    // For ethernet physical layer, this is usually etharp_output()
    output: ?netif_output_fn,
    // This function is called by ethernet_output() when it wants
    // to send a packet on the interface. This function outputs
    // the pbuf as-is on the link medium.
    linkoutput: ?netif_linkoutput_fn,
    // This function is called when the netif state is set to up or down
    status_callback: ?netif_status_callback_fn,
    // This function is called when the netif link is set to up or down
    link_callback: ?netif_status_callback_fn,
    // This field can be set by the device driver and could point
    // to state information for the device.
    state: ?*anyopaque,
    client_data: [LWIP_NETIF_CLIENT_DATA_INDEX_MAX]?*anyopaque,
    // the hostname for this netif, NULL is a valid value
    hostname: ?[*:0]const u8,
    // maximum transfer unit (in bytes)
    mtu: u16,
    // link level hardware address of this interface
    // Ensure hwaddr is 16-bit aligned by placing it behind u16_t value
    // because it is accessed via ETHADDR16_COPY() macro in etharp.c and autoip.c
    hwaddr: [NETIF_MAX_HWADDR_LEN]u8,
    // number of bytes used in hwaddr
    hwaddr_len: u8,
    // flags (@see @ref netif_flags)
    flags: u8,
    // descriptive abbreviation
    name: [2]u8,
    // number of this interface. Used for @ref if_api and @ref netifapi_netif,
    // as well as for IPv6 zones
    num: u8,
    // Number of Router Solicitation messages that remain to be sent.
    rs_count: u8,
    // List of packets to be queued for ourselves.
    loop_first: ?*pbuf_z.pbuf,
    loop_last: ?*pbuf_z.pbuf,
    loop_cnt_current: u16,
};

// The list of network interfaces.
pub var netif_list: ?*netif = null;
// The default network interface.
pub var netif_default: ?*netif = null;

pub fn netif_ip4_addr(netif_: *const netif) *const ip4_addr_z.ip4_addr_t {
    return ip_addr_z.ip_2_ip4(&netif_.ip_addr);
}
pub fn netif_ip4_netmask(netif_: *const netif) *const ip4_addr_z.ip4_addr_t {
    return ip_addr_z.ip_2_ip4(&netif_.netmask);
}
pub fn netif_ip4_gw(netif_: *const netif) *const ip4_addr_z.ip4_addr_t {
    return ip_addr_z.ip_2_ip4(&netif_.gw);
}
pub fn netif_ip_addr4(netif_: *const netif) *const ip_addr_z.ip_addr_t {
    return &netif_.ip_addr;
}
pub fn netif_ip_netmask4(netif_: *const netif) *const ip_addr_z.ip_addr_t {
    return &netif_.netmask;
}
pub fn netif_ip_gw4(netif_: *const netif) *const ip_addr_z.ip_addr_t {
    return &netif_.gw;
}

// Ask if an interface is up
pub fn netif_is_up(netif_: *const netif) u8 {
    return if ((netif_.flags & NETIF_FLAG_UP) != 0) 1 else 0;
}

// Ask if a link is up
pub fn netif_is_link_up(netif_: *const netif) u8 {
    return if ((netif_.flags & NETIF_FLAG_LINK_UP) != 0) 1 else 0;
}

pub fn netif_set_hostname(netif_: ?*netif, name: ?[*:0]const u8) void {
    if (netif_ != null) {
        netif_.?.hostname = name;
    }
}
pub fn netif_get_hostname(netif_: ?*const netif) ?[*:0]const u8 {
    return if (netif_ != null) netif_.?.hostname else null;
}

// Interface indexes always start at 1 per RFC 3493, section 4, num starts at 0
pub fn netif_get_index(netif_: *const netif) u8 {
    return netif_.num +% 1;
}
pub const NETIF_NO_INDEX = 0;

fn NETIF_STATUS_CALLBACK(n: *netif) void {
    if (n.status_callback) |cb| {
        cb(n);
    }
}

fn NETIF_LINK_CALLBACK(n: *netif) void {
    if (n.link_callback) |cb| {
        cb(n);
    }
}

fn netif_index_to_num(index: u8) i32 {
    return @as(i32, index) - 1;
}
var netif_num: u8 = 0;

const NETIF_REPORT_TYPE_IPV4 = 0x01;
const NETIF_REPORT_TYPE_IPV6 = 0x02;

var loop_netif: netif = std.mem.zeroes(netif);

// Initialize a lwip network interface structure for a loopback interface
//
// @param netif the lwip network interface structure for this loopif
// @return ERR_OK if the loopif is initialized
//         ERR_MEM if private data couldn't be allocated
fn netif_loopif_init(netif_: *netif) err_t {
    // initialize the snmp variables and counters inside the struct netif
    // ifSpeed: no assumption can be made!

    netif_.name[0] = 'l';
    netif_.name[1] = 'o';
    netif_.output = netif_loop_output_ipv4;
    return err_z.ERR_OK;
}

pub fn netif_init() void {
    var loop_ipaddr: ip4_addr_z.ip4_addr_t = undefined;
    var loop_netmask: ip4_addr_z.ip4_addr_t = undefined;
    var loop_gw: ip4_addr_z.ip4_addr_t = undefined;
    ip4_addr_z.IP4_ADDR(&loop_gw, 127, 0, 0, 1);
    ip4_addr_z.IP4_ADDR(&loop_ipaddr, 127, 0, 0, 1);
    ip4_addr_z.IP4_ADDR(&loop_netmask, 255, 0, 0, 0);

    _ = netif_add(&loop_netif, &loop_ipaddr, &loop_netmask, &loop_gw, null, netif_loopif_init, ip_z.ip_input);

    netif_set_link_up(&loop_netif);
    netif_set_up(&loop_netif);
}

// Forwards a received packet for input processing with
// ethernet_input() or ip_input() depending on netif flags.
// Don't call directly, pass to netif_add() and call
// netif->input().
// Only works if the netif driver correctly sets
// NETIF_FLAG_ETHARP and/or NETIF_FLAG_ETHERNET flag!
pub fn netif_input(p: *pbuf_z.pbuf, inp: *netif) err_t {
    if ((inp.flags & (NETIF_FLAG_ETHARP | NETIF_FLAG_ETHERNET)) != 0) {
        return ethernet_z.ethernet_input(p, inp);
    } else {
        return ip_z.ip_input(p, inp);
    }
}

// Add a network interface to the list of lwIP netifs.
//
// @param netif a pre-allocated netif structure
// @param ipaddr IP address for the new netif
// @param netmask network mask for the new netif
// @param gw default gateway IP address for the new netif
// @param state opaque data passed to the new netif
// @param init callback function that initializes the interface
// @param input callback function that is called to pass
// ingress packets up in the protocol layer stack.
// It is recommended to use a function that passes the input directly
// to the stack (netif_input(), NO_SYS=1 mode) or via sending a
// message to TCPIP thread (tcpip_input(), NO_SYS=0 mode).
// These functions use netif flags NETIF_FLAG_ETHARP and NETIF_FLAG_ETHERNET
// to decide whether to forward to ethernet_input() or ip_input().
// In other words, the functions only work when the netif
// driver is implemented correctly!
// Most members of struct netif should be be initialized by the
// netif init function = netif driver (init parameter of this function).
// IPv6: Don't forget to call netif_create_ip6_linklocal_address() after
// setting the MAC address in struct netif.hwaddr
// (IPv6 requires a link-local address).
//
// @return netif, or NULL if failed.
pub fn netif_add(netif_: *netif, ipaddr: ?*const ip4_addr_z.ip4_addr_t, netmask: ?*const ip4_addr_z.ip4_addr_t, gw: ?*const ip4_addr_z.ip4_addr_t, state: ?*anyopaque, init: netif_init_fn, input: netif_input_fn) ?*netif {
    // reset new interface configuration state
    ip_addr_z.ip_addr_set_zero_ip4(&netif_.ip_addr);
    ip_addr_z.ip_addr_set_zero_ip4(&netif_.netmask);
    ip_addr_z.ip_addr_set_zero_ip4(&netif_.gw);
    netif_.flags = 0;
    netif_.client_data = @splat(null);
    netif_.rs_count = 3;
    netif_.status_callback = null;
    netif_.link_callback = null;
    netif_.loop_first = null;
    netif_.loop_last = null;

    // remember netif specific state information data
    netif_.state = state;
    netif_.num = netif_num;
    netif_.input = input;

    netif_.loop_cnt_current = 0;

    netif_set_addr(netif_, ipaddr, netmask, gw);

    // call user specified initialization function for netif
    if (init(netif_) != err_z.ERR_OK) {
        return null;
    }

    // Assign a unique netif number in the range [0..254], so that (num+1) can
    // serve as an interface index that fits in a u8_t.
    // We assume that the new netif has not yet been added to the list here.
    // This algorithm is O(n^2), but that should be OK for lwIP.
    {
        var netif2: ?*netif = undefined;
        var num_netifs: i32 = undefined;
        while (true) {
            if (netif_.num == 255) {
                netif_.num = 0;
            }
            num_netifs = 0;
            netif2 = netif_list;
            while (netif2 != null) : (netif2 = netif2.?.next) {
                num_netifs += 1;
                arch_z.LWIP_ASSERT("too many netifs, max. supported number is 255", num_netifs <= 255, @src());
                if (netif2.?.num == netif_.num) {
                    netif_.num += 1;
                    break;
                }
            }
            if (netif2 == null) break;
        }
    }
    netif_num = netif_.num +% 1;

    // add this netif to the list
    netif_.next = netif_list;
    netif_list = netif_;

    return netif_;
}

// Change IP address configuration for a network interface (including netmask
// and default gateway).
//
// @param netif the network interface to change
// @param ipaddr the new IP address
// @param netmask the new netmask
// @param gw the new default gateway
pub fn netif_set_addr(netif_: *netif, ipaddr: ?*const ip4_addr_z.ip4_addr_t, netmask: ?*const ip4_addr_z.ip4_addr_t, gw: ?*const ip4_addr_z.ip4_addr_t) void {
    if (ip4_addr_z.ip4_addr_isany(ipaddr)) {
        // when removing an address, we have to remove it *before* changing netmask/gw
        // to ensure that tcp RST segment can be sent correctly
        netif_set_ipaddr(netif_, ipaddr);
        netif_set_netmask(netif_, netmask);
        netif_set_gw(netif_, gw);
    } else {
        netif_set_netmask(netif_, netmask);
        netif_set_gw(netif_, gw);
        // set ipaddr last to ensure netmask/gw have been set when status callback is called
        netif_set_ipaddr(netif_, ipaddr);
    }
}

// Remove a network interface from the list of lwIP netifs.
//
// @param netif the network interface to remove
pub fn netif_remove(netif_: ?*netif) void {
    if (netif_ == null) {
        return;
    }
    const n = netif_.?;

    if (!ip4_addr_z.ip4_addr_isany_val(netif_ip4_addr(n).*)) {
        tcp_z.tcp_netif_ip_addr_changed(netif_ip_addr4(n), null);
        udp_z.udp_netif_ip_addr_changed(netif_ip_addr4(n), null);
        raw_z.raw_netif_ip_addr_changed(netif_ip_addr4(n), null);
    }

    if (netif_is_up(n) != 0) {
        // set netif down before removing (call callback function)
        netif_set_down(n);
    }

    // this netif is default?
    if (netif_default == n) {
        // reset default netif
        netif_set_default(null);
    }
    // is it the first netif?
    if (netif_list == n) {
        netif_list = n.next;
    } else {
        // look for netif further down the list
        var tmp_netif = netif_list;
        while (tmp_netif != null) : (tmp_netif = tmp_netif.?.next) {
            if (tmp_netif.?.next == n) {
                tmp_netif.?.next = n.next;
                break;
            }
        }
        if (tmp_netif == null) {
            return; // netif is not on the list
        }
    }
}

// Change the IP address of a network interface
//
// @param netif the network interface to change
// @param ipaddr the new IP address
//
// @note call netif_set_addr() if you also want to change netmask and
// default gateway
pub fn netif_set_ipaddr(netif_: *netif, ipaddr: ?*const ip4_addr_z.ip4_addr_t) void {
    var new_addr: ip_addr_z.ip_addr_t = undefined;
    ip_addr_z.ip_2_ip4(&new_addr).* = if (ipaddr) |a| a.* else ip_addr_z.IP4_ADDR_ANY4.*;

    // address is actually being changed?
    if (!ip4_addr_z.ip4_addr_cmp(ip_addr_z.ip_2_ip4(&new_addr), netif_ip4_addr(netif_))) {
        var old_addr: ip_addr_z.ip_addr_t = undefined;
        ip_addr_z.ip_addr_copy(&old_addr, netif_ip_addr4(netif_).*);

        tcp_z.tcp_netif_ip_addr_changed(&old_addr, &new_addr);
        udp_z.udp_netif_ip_addr_changed(&old_addr, &new_addr);
        raw_z.raw_netif_ip_addr_changed(&old_addr, &new_addr);

        // set new IP address to netif
        ip4_addr_z.ip4_addr_set(ip_addr_z.ip_2_ip4(&netif_.ip_addr), ipaddr);

        netif_issue_reports(netif_, NETIF_REPORT_TYPE_IPV4);

        NETIF_STATUS_CALLBACK(netif_);
    }
}

// Change the default gateway for a network interface
//
// @param netif the network interface to change
// @param gw the new default gateway
//
// @note call netif_set_addr() if you also want to change ip address and netmask
pub fn netif_set_gw(netif_: *netif, gw: ?*const ip4_addr_z.ip4_addr_t) void {
    ip4_addr_z.ip4_addr_set(ip_addr_z.ip_2_ip4(&netif_.gw), gw);
}

// Change the netmask of a network interface
//
// @param netif the network interface to change
// @param netmask the new netmask
//
// @note call netif_set_addr() if you also want to change ip address and
// default gateway
pub fn netif_set_netmask(netif_: *netif, netmask: ?*const ip4_addr_z.ip4_addr_t) void {
    // set new netmask to netif
    ip4_addr_z.ip4_addr_set(ip_addr_z.ip_2_ip4(&netif_.netmask), netmask);
}

// Set a network interface as the default network interface
// (used to output all packets for which no specific route is found)
//
// @param netif the default network interface
pub fn netif_set_default(netif_: ?*netif) void {
    if (netif_ == null) {
        // remove default route
    } else {
        // install default route
    }
    netif_default = netif_;
}

// Bring an interface up, available for processing
// traffic.
pub fn netif_set_up(netif_: *netif) void {
    if ((netif_.flags & NETIF_FLAG_UP) == 0) {
        netif_.flags |= NETIF_FLAG_UP;

        NETIF_STATUS_CALLBACK(netif_);

        if ((netif_.flags & NETIF_FLAG_LINK_UP) != 0) {
            netif_issue_reports(netif_, NETIF_REPORT_TYPE_IPV4 | NETIF_REPORT_TYPE_IPV6);
        }
    }
}

// Send ARP/IGMP/MLD/RS events, e.g. on link-up/netif-up or addr-change
fn netif_issue_reports(netif_: *netif, report_type: u8) void {
    if (((report_type & NETIF_REPORT_TYPE_IPV4) != 0) and
        !ip4_addr_z.ip4_addr_isany_val(netif_ip4_addr(netif_).*))
    {
        // For Ethernet network interfaces, we would like to send a "gratuitous ARP"
        if ((netif_.flags & NETIF_FLAG_ETHARP) != 0) {
            etharp_z.etharp_gratuitous(netif_);
        }
    }
}

// Bring an interface down, disabling any traffic processing.
pub fn netif_set_down(netif_: *netif) void {
    if ((netif_.flags & NETIF_FLAG_UP) != 0) {
        netif_.flags &= ~@as(u8, NETIF_FLAG_UP);

        if ((netif_.flags & NETIF_FLAG_ETHARP) != 0) {
            etharp_z.etharp_cleanup_netif(netif_);
        }

        NETIF_STATUS_CALLBACK(netif_);
    }
}

// Set callback to be called when interface is brought up/down or address is changed while up
pub fn netif_set_status_callback(netif_: ?*netif, status_callback: ?netif_status_callback_fn) void {
    if (netif_ != null) {
        netif_.?.status_callback = status_callback;
    }
}

// Called by a driver when its link goes up
pub fn netif_set_link_up(netif_: *netif) void {
    if ((netif_.flags & NETIF_FLAG_LINK_UP) == 0) {
        netif_.flags |= NETIF_FLAG_LINK_UP;

        dhcp_z.dhcp_network_changed(netif_);

        if ((netif_.flags & NETIF_FLAG_UP) != 0) {
            netif_issue_reports(netif_, NETIF_REPORT_TYPE_IPV4 | NETIF_REPORT_TYPE_IPV6);
        }
        NETIF_LINK_CALLBACK(netif_);
    }
}

// Called by a driver when its link goes down
pub fn netif_set_link_down(netif_: *netif) void {
    if ((netif_.flags & NETIF_FLAG_LINK_UP) != 0) {
        netif_.flags &= ~@as(u8, NETIF_FLAG_LINK_UP);
        NETIF_LINK_CALLBACK(netif_);
    }
}

// Set callback to be called when link is brought up/down
pub fn netif_set_link_callback(netif_: ?*netif, link_callback: ?netif_status_callback_fn) void {
    if (netif_ != null) {
        netif_.?.link_callback = link_callback;
    }
}

// Send an IP packet to be received on the same netif (loopif-like).
// The pbuf is simply copied and handed back to netif->input.
// In multithreaded mode, this is done directly since netif->input must put
// the packet on a queue.
// In callback mode, the packet is put on an internal queue and is fed to
// netif->input by netif_poll().
//
// @param netif the lwip network interface structure
// @param p the (IP) packet to 'send'
// @return ERR_OK if the packet has been sent
//         ERR_MEM if the pbuf used to copy the packet couldn't be allocated
pub fn netif_loop_output(netif_: *netif, p: *pbuf_z.pbuf) err_t {
    var err: err_t = undefined;
    var last: *pbuf_z.pbuf = undefined;
    var clen: u16 = 0;
    // If we have a loopif, SNMP counters are adjusted for it,
    // if not they are adjusted for 'netif'.

    // Allocate a new pbuf
    const r = pbuf_z.pbuf_alloc(pbuf_z.PBUF_LINK, p.tot_len, pbuf_z.PBUF_RAM) orelse return err_z.ERR_MEM;
    clen = pbuf_z.pbuf_clen(r);
    // check for overflow or too many pbuf on queue
    if (((@as(u32, netif_.loop_cnt_current) + clen) < netif_.loop_cnt_current) or
        ((@as(u32, netif_.loop_cnt_current) + clen) > opt_z.LWIP_LOOPBACK_MAX_PBUFS))
    {
        _ = pbuf_z.pbuf_free(r);
        return err_z.ERR_MEM;
    }
    netif_.loop_cnt_current += clen;

    // Copy the whole pbuf queue p into the single pbuf r
    err = pbuf_z.pbuf_copy(r, p);
    if (err != err_z.ERR_OK) {
        _ = pbuf_z.pbuf_free(r);
        return err;
    }

    // Put the packet on a linked list which gets emptied through calling
    // netif_poll().

    // let last point to the last pbuf in chain r
    last = r;
    while (last.next != null) : (last = last.next.?) {}

    if (netif_.loop_first != null) {
        arch_z.LWIP_ASSERT("if first != NULL, last must also be != NULL", netif_.loop_last != null, @src());
        netif_.loop_last.?.next = r;
        netif_.loop_last = last;
    } else {
        netif_.loop_first = r;
        netif_.loop_last = last;
    }

    return err_z.ERR_OK;
}

fn netif_loop_output_ipv4(netif_: *netif, p: *pbuf_z.pbuf, addr: *const ip4_addr_z.ip4_addr_t) err_t {
    _ = addr;
    return netif_loop_output(netif_, p);
}

// Call netif_poll() in the main loop of your application. This is to prevent
// reentering non-reentrant functions like tcp_input(). Packets passed to
// netif_loop_output() are put on a list that is passed to netif->input() by
// netif_poll().
pub fn netif_poll(netif_: *netif) void {
    // If we have a loopif, SNMP counters are adjusted for it,
    // if not they are adjusted for 'netif'.

    // Get a packet from the list. With SYS_LIGHTWEIGHT_PROT=1, this is protected
    while (netif_.loop_first != null) {
        var in: *pbuf_z.pbuf = undefined;
        var in_end: *pbuf_z.pbuf = undefined;
        var clen: u8 = 1;

        in = netif_.loop_first.?;
        in_end = in;
        while (in_end.len != in_end.tot_len) {
            arch_z.LWIP_ASSERT("bogus pbuf: len != tot_len but next == NULL!", in_end.next != null, @src());
            in_end = in_end.next.?;
            clen += 1;
        }
        // adjust the number of pbufs on queue
        arch_z.LWIP_ASSERT("netif->loop_cnt_current underflow", ((@as(i32, netif_.loop_cnt_current) - clen) < netif_.loop_cnt_current), @src());
        netif_.loop_cnt_current -%= clen;

        // 'in_end' now points to the last pbuf from 'in'
        if (in_end == netif_.loop_last) {
            // this was the last pbuf in the list
            netif_.loop_first = null;
            netif_.loop_last = null;
        } else {
            // pop the pbuf off the list
            netif_.loop_first = in_end.next;
            arch_z.LWIP_ASSERT("should not be null since first != last!", netif_.loop_first != null, @src());
        }
        // De-queue the pbuf from its successors on the 'loop_' list.
        in_end.next = null;

        // loopback packets are always IP packets!
        if (ip_z.ip_input(in, netif_) != err_z.ERR_OK) {
            _ = pbuf_z.pbuf_free(in);
        }
    }
}

// Calls netif_poll() for every netif on the netif_list.
pub fn netif_poll_all() void {
    // loop through netifs
    var netif_ = netif_list;
    while (netif_ != null) : (netif_ = netif_.?.next) {
        netif_poll(netif_.?);
    }
}

// Return the interface index for the netif with name
// or 0 (invalid interface) if not found/on error
//
// @param name the name of the netif
pub fn netif_name_to_index(name: ?[*:0]const u8) u8 {
    const netif_ = netif_find(name);
    if (netif_ != null) {
        return netif_get_index(netif_.?);
    }
    // No name found, return invalid index
    return 0;
}

// Return the interface name for the netif matching index
// or NULL if not found/on error
//
// @param idx the interface index of the netif
// @param name char buffer of at least NETIF_NAMESIZE bytes
pub fn netif_index_to_name(idx: u8, name: [*]u8) ?[*]u8 {
    const netif_ = netif_get_by_index(idx);

    if (netif_ != null) {
        name[0] = netif_.?.name[0];
        name[1] = netif_.?.name[1];
        def_z.lwip_itoa(name + 2, NETIF_NAMESIZE - 2, netif_index_to_num(idx));
        return name;
    }
    return null;
}

// Return the interface for the netif index
//
// @param idx index of netif to find
pub fn netif_get_by_index(idx: u8) ?*netif {
    if (idx != NETIF_NO_INDEX) {
        var netif_ = netif_list;
        while (netif_ != null) : (netif_ = netif_.?.next) {
            if (idx == netif_get_index(netif_.?)) {
                return netif_; // found!
            }
        }
    }

    return null;
}

// Find a network interface by searching for its name
//
// @param name the name of the netif (like netif->name) plus concatenated number
// in ascii representation (e.g. 'en0')
pub fn netif_find(name: ?[*:0]const u8) ?*netif {
    if (name == null) {
        return null;
    }

    const num: u8 = @truncate(@as(u32, @bitCast(arch_z.atoi(name.? + 2))));

    var netif_ = netif_list;
    while (netif_ != null) : (netif_ = netif_.?.next) {
        if (num == netif_.?.num and
            name.?[0] == netif_.?.name[0] and
            name.?[1] == netif_.?.name[1])
        {
            return netif_;
        }
    }
    return null;
}
