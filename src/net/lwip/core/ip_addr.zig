// IP address API (common IPv4 and IPv6)
const ip4_addr_z = @import("ipv4/ip4_addr.zig");

// IP address types for use in ip_addr_t.type member.
// IPv4
pub const IPADDR_TYPE_V4 = 0;
// IPv6
pub const IPADDR_TYPE_V6 = 6;
// IPv4+IPv6 ("dual-stack")
pub const IPADDR_TYPE_ANY = 46;

pub fn IP_ADDR_PCB_VERSION_MATCH(addr: anytype, pcb: anytype) bool {
    _ = addr;
    _ = pcb;
    return true;
}
pub fn IP_ADDR_PCB_VERSION_MATCH_EXACT(pcb: anytype, ipaddr: anytype) bool {
    _ = pcb;
    _ = ipaddr;
    return true;
}

pub const ip_addr_t = ip4_addr_z.ip4_addr_t;
pub fn IPADDR4_INIT(u32val: u32) ip_addr_t {
    return .{ .addr = u32val };
}
pub fn IPADDR4_INIT_BYTES(a: u32, b: u32, c: u32, d: u32) ip_addr_t {
    const def_z = @import("def.zig");
    return IPADDR4_INIT(def_z.PP_HTONL(def_z.LWIP_MAKEU32(a, b, c, d)));
}
pub fn IP_IS_V4_VAL(ipaddr: anytype) bool {
    _ = ipaddr;
    return true;
}
pub fn IP_IS_V6_VAL(ipaddr: anytype) bool {
    _ = ipaddr;
    return false;
}
pub fn IP_IS_V4(ipaddr: anytype) bool {
    _ = ipaddr;
    return true;
}
pub fn IP_IS_V6(ipaddr: anytype) bool {
    _ = ipaddr;
    return false;
}
pub fn IP_IS_ANY_TYPE_VAL(ipaddr: anytype) bool {
    _ = ipaddr;
    return false;
}
pub fn IP_GET_TYPE(ipaddr: anytype) u8 {
    _ = ipaddr;
    return IPADDR_TYPE_V4;
}
pub fn ip_2_ip4(ipaddr: anytype) @TypeOf(ipaddr) {
    return ipaddr;
}
pub const IP_ADDR4 = ip4_addr_z.IP4_ADDR;

pub const ip_addr_copy = ip4_addr_z.ip4_addr_copy;
pub const ip_addr_copy_from_ip4 = ip4_addr_z.ip4_addr_copy;
pub fn ip_addr_set_ip4_u32(ipaddr: *ip_addr_t, val: u32) void {
    ip4_addr_z.ip4_addr_set_u32(ip_2_ip4(ipaddr), val);
}
pub fn ip_addr_get_ip4_u32(ipaddr: *const ip_addr_t) u32 {
    return ip4_addr_z.ip4_addr_get_u32(ip_2_ip4(ipaddr));
}
pub const ip_addr_set = ip4_addr_z.ip4_addr_set;
pub const ip_addr_set_ipaddr = ip4_addr_z.ip4_addr_set;
pub const ip_addr_set_zero = ip4_addr_z.ip4_addr_set_zero;
pub const ip_addr_set_zero_ip4 = ip4_addr_z.ip4_addr_set_zero;
pub fn ip_addr_set_any(is_ipv6: bool, ipaddr: *ip_addr_t) void {
    _ = is_ipv6;
    ip4_addr_z.ip4_addr_set_any(ipaddr);
}
pub fn ip_addr_set_loopback(is_ipv6: bool, ipaddr: *ip_addr_t) void {
    _ = is_ipv6;
    ip4_addr_z.ip4_addr_set_loopback(ipaddr);
}
pub const ip_addr_set_hton = ip4_addr_z.ip4_addr_set_hton;
pub const ip_addr_get_network = ip4_addr_z.ip4_addr_get_network;
pub const ip_addr_netcmp = ip4_addr_z.ip4_addr_netcmp;
pub const ip_addr_cmp = ip4_addr_z.ip4_addr_cmp;
pub const ip_addr_isany = ip4_addr_z.ip4_addr_isany;
pub const ip_addr_isany_val = ip4_addr_z.ip4_addr_isany_val;
pub const ip_addr_isloopback = ip4_addr_z.ip4_addr_isloopback;
pub const ip_addr_islinklocal = ip4_addr_z.ip4_addr_islinklocal;
pub const ip_addr_isbroadcast = ip4_addr_z.ip4_addr_isbroadcast;
pub const ip_addr_ismulticast = ip4_addr_z.ip4_addr_ismulticast;
pub const ipaddr_ntoa = ip4_addr_z.ip4addr_ntoa;
pub const ipaddr_ntoa_r = ip4_addr_z.ip4addr_ntoa_r;
pub const ipaddr_aton = ip4_addr_z.ip4addr_aton;

pub const IPADDR_STRLEN_MAX = ip4_addr_z.IP4ADDR_STRLEN_MAX;

pub fn IP46_ADDR_ANY(typ: anytype) *const ip_addr_t {
    _ = typ;
    return IP4_ADDR_ANY;
}

pub const ip_addr_any = ip4_addr_z.ip_addr_any;
pub const ip_addr_broadcast = ip4_addr_z.ip_addr_broadcast;

// Can be used as a fixed/const ip_addr_t
// for the IP wildcard.
// Defined to @ref IP4_ADDR_ANY when IPv4 is enabled.
// Defined to @ref IP6_ADDR_ANY in IPv6 only systems.
// Use this if you can handle IPv4 _AND_ IPv6 addresses.
// Use @ref IP4_ADDR_ANY or @ref IP6_ADDR_ANY when the IP
// type matters.
pub const IP_ADDR_ANY = IP4_ADDR_ANY;
// Can be used as a fixed/const ip_addr_t
// for the IPv4 wildcard and the broadcast address
pub const IP4_ADDR_ANY = &ip_addr_any;
// Can be used as a fixed/const ip4_addr_t
// for the wildcard and the broadcast address
pub const IP4_ADDR_ANY4 = ip_2_ip4(&ip_addr_any);

pub const IP_ADDR_BROADCAST = &ip_addr_broadcast;
pub const IP4_ADDR_BROADCAST = ip_2_ip4(&ip_addr_broadcast);

pub const IP_ANY_TYPE = IP_ADDR_ANY;
