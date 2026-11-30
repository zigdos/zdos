// IPv4 address API
// This is the IPv4 address tools implementation.
const std = @import("std");
const arch_z = @import("../../arch.zig");
const def_z = @import("../def.zig");
const netif_z = @import("../netif.zig");

// This is the aligned version of ip4_addr_t,
// used as local variable, on the stack, etc.
pub const ip4_addr = extern struct {
    addr: u32,
};

// ip4_addr_t uses a struct for convenience only, so that the same defines can
// operate both on ip4_addr_t as well as on ip4_addr_p_t.
pub const ip4_addr_t = ip4_addr;

// 255.255.255.255
pub const IPADDR_NONE: u32 = 0xffffffff;
// 127.0.0.1
pub const IPADDR_LOOPBACK: u32 = 0x7f000001;
// 0.0.0.0
pub const IPADDR_ANY: u32 = 0x00000000;
// 255.255.255.255
pub const IPADDR_BROADCAST: u32 = 0xffffffff;

// Definitions of the bits in an Internet address integer.
//
// On subnets, host and network parts are found according to
// the subnet mask, not these masks.
pub fn IP_CLASSA(a: u32) bool {
    return (a & 0x80000000) == 0;
}
pub const IP_CLASSA_NET: u32 = 0xff000000;
pub const IP_CLASSA_NSHIFT = 24;
pub const IP_CLASSA_HOST: u32 = 0xffffffff & ~IP_CLASSA_NET;
pub const IP_CLASSA_MAX = 128;

pub fn IP_CLASSB(a: u32) bool {
    return (a & 0xc0000000) == 0x80000000;
}
pub const IP_CLASSB_NET: u32 = 0xffff0000;
pub const IP_CLASSB_NSHIFT = 16;
pub const IP_CLASSB_HOST: u32 = 0xffffffff & ~IP_CLASSB_NET;
pub const IP_CLASSB_MAX = 65536;

pub fn IP_CLASSC(a: u32) bool {
    return (a & 0xe0000000) == 0xc0000000;
}
pub const IP_CLASSC_NET: u32 = 0xffffff00;
pub const IP_CLASSC_NSHIFT = 8;
pub const IP_CLASSC_HOST: u32 = 0xffffffff & ~IP_CLASSC_NET;

pub fn IP_CLASSD(a: u32) bool {
    return (a & 0xf0000000) == 0xe0000000;
}
pub const IP_CLASSD_NET: u32 = 0xf0000000; // These ones aren't really
pub const IP_CLASSD_NSHIFT = 28; //   net and host fields, but
pub const IP_CLASSD_HOST: u32 = 0x0fffffff; //   routing needn't know.
pub fn IP_MULTICAST(a: u32) bool {
    return IP_CLASSD(a);
}

pub fn IP_EXPERIMENTAL(a: u32) bool {
    return (a & 0xf0000000) == 0xf0000000;
}
pub fn IP_BADCLASS(a: u32) bool {
    return (a & 0xf0000000) == 0xf0000000;
}

pub const IP_LOOPBACKNET = 127; // official!

// Set an IP address given by the four byte-parts
pub fn IP4_ADDR(ipaddr: *ip4_addr_t, a: u32, b: u32, c: u32, d: u32) void {
    ipaddr.addr = def_z.PP_HTONL(def_z.LWIP_MAKEU32(a, b, c, d));
}

// Copy IP address - faster than ip4_addr_set: no NULL check
pub fn ip4_addr_copy(dest: *ip4_addr_t, src: ip4_addr_t) void {
    dest.addr = src.addr;
}
// Safely copy one IP address to another (src may be NULL)
pub fn ip4_addr_set(dest: *ip4_addr_t, src: ?*const ip4_addr_t) void {
    dest.addr = if (src) |s| s.addr else 0;
}
// Set complete address to zero
pub fn ip4_addr_set_zero(ipaddr: *ip4_addr_t) void {
    ipaddr.addr = 0;
}
// Set address to IPADDR_ANY (no need for lwip_htonl())
pub fn ip4_addr_set_any(ipaddr: *ip4_addr_t) void {
    ipaddr.addr = IPADDR_ANY;
}
// Set address to loopback address
pub fn ip4_addr_set_loopback(ipaddr: *ip4_addr_t) void {
    ipaddr.addr = def_z.PP_HTONL(IPADDR_LOOPBACK);
}
// Check if an address is in the loopback region
pub fn ip4_addr_isloopback(ipaddr: *const ip4_addr_t) bool {
    return (ipaddr.addr & def_z.PP_HTONL(IP_CLASSA_NET)) == def_z.PP_HTONL(@as(u32, IP_LOOPBACKNET) << 24);
}
// Safely copy one IP address to another and change byte order
// from host- to network-order.
pub fn ip4_addr_set_hton(dest: *ip4_addr_t, src: ?*const ip4_addr_t) void {
    dest.addr = if (src) |s| def_z.lwip_htonl(s.addr) else 0;
}
// IPv4 only: set the IP address given as an u32_t
pub fn ip4_addr_set_u32(dest_ipaddr: *ip4_addr_t, src_u32: u32) void {
    dest_ipaddr.addr = src_u32;
}
// IPv4 only: get the IP address as an u32_t
pub fn ip4_addr_get_u32(src_ipaddr: *const ip4_addr_t) u32 {
    return src_ipaddr.addr;
}

// Get the network address by combining host address with netmask
pub fn ip4_addr_get_network(target: *ip4_addr_t, host: *const ip4_addr_t, netmask: *const ip4_addr_t) void {
    target.addr = host.addr & netmask.addr;
}

// Determine if two address are on the same network.
//
// @arg addr1 IP address 1
// @arg addr2 IP address 2
// @arg mask network identifier mask
// @return !0 if the network identifiers of both address match
pub fn ip4_addr_netcmp(addr1: *const ip4_addr_t, addr2: *const ip4_addr_t, mask: *const ip4_addr_t) bool {
    return (addr1.addr & mask.addr) == (addr2.addr & mask.addr);
}
pub fn ip4_addr_cmp(addr1: *const ip4_addr_t, addr2: *const ip4_addr_t) bool {
    return addr1.addr == addr2.addr;
}

pub fn ip4_addr_isany_val(addr1: ip4_addr_t) bool {
    return addr1.addr == IPADDR_ANY;
}
pub fn ip4_addr_isany(addr1: ?*const ip4_addr_t) bool {
    return addr1 == null or ip4_addr_isany_val(addr1.?.*);
}

pub fn ip4_addr_isbroadcast(addr1: *const ip4_addr_t, netif: *const netif_z.netif) bool {
    return ip4_addr_isbroadcast_u32(addr1.addr, netif);
}

pub fn ip_addr_netmask_valid(netmask: *const ip4_addr_t) bool {
    return ip4_addr_netmask_valid(netmask.addr);
}

pub fn ip4_addr_ismulticast(addr1: *const ip4_addr_t) bool {
    return (addr1.addr & def_z.PP_HTONL(0xf0000000)) == def_z.PP_HTONL(0xe0000000);
}

pub fn ip4_addr_islinklocal(addr1: *const ip4_addr_t) bool {
    return (addr1.addr & def_z.PP_HTONL(0xffff0000)) == def_z.PP_HTONL(0xa9fe0000);
}

// Get one byte from the 4-byte address
pub fn ip4_addr1(ipaddr: *const ip4_addr_t) u8 {
    return @as(*const [4]u8, @ptrCast(&ipaddr.addr))[0];
}
pub fn ip4_addr2(ipaddr: *const ip4_addr_t) u8 {
    return @as(*const [4]u8, @ptrCast(&ipaddr.addr))[1];
}
pub fn ip4_addr3(ipaddr: *const ip4_addr_t) u8 {
    return @as(*const [4]u8, @ptrCast(&ipaddr.addr))[2];
}
pub fn ip4_addr4(ipaddr: *const ip4_addr_t) u8 {
    return @as(*const [4]u8, @ptrCast(&ipaddr.addr))[3];
}
// These are cast to u16_t, with the intent that they are often arguments
// to printf using the U16_F format from cc.h.
pub fn ip4_addr1_16(ipaddr: *const ip4_addr_t) u16 {
    return ip4_addr1(ipaddr);
}
pub fn ip4_addr2_16(ipaddr: *const ip4_addr_t) u16 {
    return ip4_addr2(ipaddr);
}
pub fn ip4_addr3_16(ipaddr: *const ip4_addr_t) u16 {
    return ip4_addr3(ipaddr);
}
pub fn ip4_addr4_16(ipaddr: *const ip4_addr_t) u16 {
    return ip4_addr4(ipaddr);
}

pub const IP4ADDR_STRLEN_MAX = 16;

// used by IP4_ADDR_ANY and IP_ADDR_BROADCAST in ip_addr.h
pub const ip_addr_any: ip4_addr_t = .{ .addr = IPADDR_ANY };
pub const ip_addr_broadcast: ip4_addr_t = .{ .addr = IPADDR_BROADCAST };

// Determine if an address is a broadcast address on a network interface
//
// @param addr address to be checked
// @param netif the network interface against which the address is checked
// @return returns non-zero if the address is a broadcast address
pub fn ip4_addr_isbroadcast_u32(addr: u32, netif: *const netif_z.netif) bool {
    var ipaddr: ip4_addr_t = undefined;
    ip4_addr_set_u32(&ipaddr, addr);

    // all ones (broadcast) or all zeroes (old skool broadcast)
    if ((~addr == IPADDR_ANY) or
        (addr == IPADDR_ANY))
    {
        return true;
        // no broadcast support on this network interface?
    } else if ((netif.flags & netif_z.NETIF_FLAG_BROADCAST) == 0) {
        // the given address cannot be a broadcast address
        // nor can we check against any broadcast addresses
        return false;
        // address matches network interface address exactly? => no broadcast
    } else if (addr == ip4_addr_get_u32(netif_z.netif_ip4_addr(netif))) {
        return false;
        //  on the same (sub) network...
    } else if (ip4_addr_netcmp(&ipaddr, netif_z.netif_ip4_addr(netif), netif_z.netif_ip4_netmask(netif))
        // ...and host identifier bits are all ones? =>...
    and ((addr & ~ip4_addr_get_u32(netif_z.netif_ip4_netmask(netif))) ==
        (IPADDR_BROADCAST & ~ip4_addr_get_u32(netif_z.netif_ip4_netmask(netif)))))
    {
        // => network broadcast address
        return true;
    } else {
        return false;
    }
}

// Checks if a netmask is valid (starting with ones, then only zeros)
//
// @param netmask the IPv4 netmask to check (in network byte order!)
// @return 1 if the netmask is valid, 0 if it is not
pub fn ip4_addr_netmask_valid(netmask: u32) bool {
    var mask: u32 = undefined;
    const nm_hostorder: u32 = def_z.lwip_htonl(netmask);

    // first, check for the first zero
    mask = @as(u32, 1) << 31;
    while (mask != 0) : (mask >>= 1) {
        if ((nm_hostorder & mask) == 0) {
            break;
        }
    }
    // then check that there is no one
    while (mask != 0) : (mask >>= 1) {
        if ((nm_hostorder & mask) != 0) {
            // there is a one after the first zero -> invalid
            return false;
        }
    }
    // no one after the first zero -> valid
    return true;
}

// Here for now until needed in other places in lwIP

// Ascii internet address interpretation routine.
// The value returned is in network order.
//
// @param cp IP address in ascii representation (e.g. "127.0.0.1")
// @return ip address in network order
pub fn ipaddr_addr(cp: [*:0]const u8) u32 {
    var val: ip4_addr_t = undefined;

    if (ip4addr_aton(cp, &val)) {
        return ip4_addr_get_u32(&val);
    }
    return (IPADDR_NONE);
}

// Check whether "cp" is a valid ascii representation
// of an Internet address and convert to a binary address.
// Returns 1 if the address is valid, 0 if not.
// This replaces inet_addr, the return value from which
// cannot distinguish between failure and a local broadcast address.
//
// @param cp IP address in ascii representation (e.g. "127.0.0.1")
// @param addr pointer to which to save the ip address in network order
// @return 1 if cp could be converted to addr, 0 on failure
pub fn ip4addr_aton(cp: [*:0]const u8, addr: ?*ip4_addr_t) bool {
    var val: u32 = undefined;
    var base: u8 = undefined;
    var parts: [4]u32 = undefined;
    var pp: usize = 0;
    var at: usize = 0;

    var c: u8 = cp[at];
    while (true) {
        // Collect number up to ``.''.
        // Values are specified as for C:
        // 0x=hex, 0=octal, 1-9=decimal.
        if (!std.ascii.isDigit(c)) {
            return false;
        }
        val = 0;
        base = 10;
        if (c == '0') {
            at += 1;
            c = cp[at];
            if (c == 'x' or c == 'X') {
                base = 16;
                at += 1;
                c = cp[at];
            } else {
                base = 8;
            }
        }
        while (true) {
            if (std.ascii.isDigit(c)) {
                val = (val *% @as(u32, base)) +% @as(u32, c - '0');
                at += 1;
                c = cp[at];
            } else if (base == 16 and std.ascii.isHex(c)) {
                val = (val << 4) | @as(u32, c + 10 - (if (std.ascii.isLower(c)) @as(u8, 'a') else @as(u8, 'A')));
                at += 1;
                c = cp[at];
            } else {
                break;
            }
        }
        if (c == '.') {
            // Internet format:
            //  a.b.c.d
            //  a.b.c   (with c treated as 16 bits)
            //  a.b (with b treated as 24 bits)
            if (pp >= 3) {
                return false;
            }
            parts[pp] = val;
            pp += 1;
            at += 1;
            c = cp[at];
        } else {
            break;
        }
    }
    // Check for trailing characters.
    if (c != 0 and !std.ascii.isWhitespace(c)) {
        return false;
    }
    // Concoct the address according to
    // the number of parts specified.
    switch (pp + 1) {
        0 => return false, // initial nondigit

        1 => {}, // a -- 32 bits

        2 => { // a.b -- 8.24 bits
            if (val > 0xffffff) {
                return false;
            }
            if (parts[0] > 0xff) {
                return false;
            }
            val |= parts[0] << 24;
        },

        3 => { // a.b.c -- 8.8.16 bits
            if (val > 0xffff) {
                return false;
            }
            if ((parts[0] > 0xff) or (parts[1] > 0xff)) {
                return false;
            }
            val |= (parts[0] << 24) | (parts[1] << 16);
        },

        4 => { // a.b.c.d -- 8.8.8.8 bits
            if (val > 0xff) {
                return false;
            }
            if ((parts[0] > 0xff) or (parts[1] > 0xff) or (parts[2] > 0xff)) {
                return false;
            }
            val |= (parts[0] << 24) | (parts[1] << 16) | (parts[2] << 8);
        },
        else => {
            arch_z.LWIP_ASSERT("unhandled", false, @src());
        },
    }
    if (addr) |a| {
        ip4_addr_set_u32(a, def_z.lwip_htonl(val));
    }
    return true;
}

// Convert numeric IP address into decimal dotted ASCII representation.
// returns ptr to static buffer; not reentrant!
//
// @param addr ip address in network order to convert
// @return pointer to a global static (!) buffer that holds the ASCII
//         representation of addr
pub fn ip4addr_ntoa(addr: *const ip4_addr_t) ?[*]u8 {
    const S = struct {
        var str: [IP4ADDR_STRLEN_MAX]u8 = undefined;
    };
    return ip4addr_ntoa_r(addr, &S.str, IP4ADDR_STRLEN_MAX);
}

// Same as ipaddr_ntoa, but reentrant since a user-supplied buffer is used.
//
// @param addr ip address in network order to convert
// @param buf target buffer where the string is stored
// @param buflen length of buf
// @return either pointer to buf which now holds the ASCII
//         representation of addr or NULL if buf was too small
pub fn ip4addr_ntoa_r(addr: *const ip4_addr_t, buf: [*]u8, buflen: i32) ?[*]u8 {
    var s_addr: u32 = ip4_addr_get_u32(addr);
    var inv: [3]u8 = undefined;
    var rp: usize = 0;
    const ap: *[4]u8 = @ptrCast(&s_addr);
    var len: i32 = 0;

    var n: u8 = 0;
    while (n < 4) : (n += 1) {
        var i: u8 = 0;
        while (true) {
            const rem: u8 = ap[n] % 10;
            ap[n] /= 10;
            inv[i] = '0' + rem;
            i += 1;
            if (ap[n] == 0) break;
        }
        while (i != 0) {
            i -= 1;
            if (len >= buflen) {
                return null;
            }
            len += 1;
            buf[rp] = inv[i];
            rp += 1;
        }
        if (len >= buflen) {
            return null;
        }
        len += 1;
        buf[rp] = '.';
        rp += 1;
    }
    rp -= 1;
    buf[rp] = 0;
    return buf;
}
