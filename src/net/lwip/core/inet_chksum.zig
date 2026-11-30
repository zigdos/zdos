// Incluse internet checksum functions.
//
// These are some reference implementations of the checksum algorithm, with the
// aim of being simple, correct and fully portable. Checksumming is the
// first thing you would want to optimize for your platform.
const std = @import("std");
const def_z = @import("def.zig");
const pbuf_z = @import("pbuf.zig");
const ip_addr_z = @import("ip_addr.zig");
const ip4_addr_z = @import("ipv4/ip4_addr.zig");

// Swap the bytes in an u16_t: much like lwip_htons() for little-endian
fn SWAP_BYTES_IN_WORD(w: u32) u32 {
    return ((w & 0xff) << 8) | ((w & 0xff00) >> 8);
}

// Split an u32_t in two u16_ts and add them up
fn FOLD_U32T(u: u32) u32 {
    return (u >> 16) + (u & 0x0000ffff);
}

const LWIP_CHKSUM = lwip_standard_chksum;

// Curt McDowell
// Broadcom Corp.
// csm@broadcom.com
//
// IP checksum two bytes at a time with support for
// unaligned buffer.
// Works for len up to and including 0x20000.
// by Curt McDowell, Broadcom Corp. 12/08/2005
//
// @param dataptr points to start of data to be summed at any boundary
// @param len length of data to be summed
// @return host order (!) lwip checksum (non-inverted Internet sum)
pub fn lwip_standard_chksum(dataptr: [*]const u8, len_: i32) u16 {
    var len = len_;
    var pb = dataptr;
    var t: u16 = 0;
    var sum: u32 = 0;
    const odd = (@intFromPtr(pb) & 1) != 0;

    // Get aligned to u16_t
    if (odd and len > 0) {
        std.mem.asBytes(&t)[1] = pb[0];
        pb += 1;
        len -= 1;
    }

    // Add the bulk of the data
    var ps: [*]const u8 = pb;
    while (len > 1) {
        sum +%= @as(*align(1) const u16, @ptrCast(ps)).*;
        ps += 2;
        len -= 2;
    }

    // Consume left-over byte, if any
    if (len > 0) {
        std.mem.asBytes(&t)[0] = ps[0];
    }

    // Add end bytes
    sum +%= t;

    // Fold 32-bit sum to 16 bits
    // calling this twice is probably faster than if statements...
    sum = FOLD_U32T(sum);
    sum = FOLD_U32T(sum);

    // Swap if alignment was odd
    if (odd) {
        sum = SWAP_BYTES_IN_WORD(sum);
    }

    return @truncate(sum);
}

// Parts of the pseudo checksum which are common to IPv4 and IPv6
fn inet_cksum_pseudo_base(p: *pbuf_z.pbuf, proto: u8, proto_len: u16, acc_: u32) u16 {
    var acc = acc_;
    var swapped: u8 = 0;

    // iterate through all pbuf in chain
    var q: ?*pbuf_z.pbuf = p;
    while (q != null) : (q = q.?.next) {
        acc +%= LWIP_CHKSUM(q.?.payload, q.?.len);
        // just executing this next line is probably faster that the if statement needed
        // to check whether we really need to execute it, and does no harm
        acc = FOLD_U32T(acc);
        if (q.?.len % 2 != 0) {
            swapped = 1 - swapped;
            acc = SWAP_BYTES_IN_WORD(acc);
        }
    }

    if (swapped != 0) {
        acc = SWAP_BYTES_IN_WORD(acc);
    }

    acc +%= @as(u32, def_z.lwip_htons(proto));
    acc +%= @as(u32, def_z.lwip_htons(proto_len));

    // Fold 32-bit sum to 16 bits
    // calling this twice is probably faster than if statements...
    acc = FOLD_U32T(acc);
    acc = FOLD_U32T(acc);
    return ~@as(u16, @truncate(acc & 0xffff));
}

// inet_chksum_pseudo:
//
// Calculates the IPv4 pseudo Internet checksum used by TCP and UDP for a pbuf chain.
// IP addresses are expected to be in network byte order.
//
// @param p chain of pbufs over that a checksum should be calculated (ip data part)
// @param src source ip address (used for checksum of pseudo header)
// @param dst destination ip address (used for checksum of pseudo header)
// @param proto ip protocol (used for checksum of pseudo header)
// @param proto_len length of the ip data part (used for checksum of pseudo header)
// @return checksum (as u16_t) to be saved directly in the protocol header
pub fn inet_chksum_pseudo(p: *pbuf_z.pbuf, proto: u8, proto_len: u16, src: *const ip4_addr_z.ip4_addr_t, dest: *const ip4_addr_z.ip4_addr_t) u16 {
    var acc: u32 = undefined;
    var addr: u32 = undefined;

    addr = ip4_addr_z.ip4_addr_get_u32(src);
    acc = (addr & 0xffff);
    acc += ((addr >> 16) & 0xffff);
    addr = ip4_addr_z.ip4_addr_get_u32(dest);
    acc += (addr & 0xffff);
    acc += ((addr >> 16) & 0xffff);
    // fold down to 16 bits
    acc = FOLD_U32T(acc);
    acc = FOLD_U32T(acc);

    return inet_cksum_pseudo_base(p, proto, proto_len, acc);
}

// ip_chksum_pseudo:
//
// Calculates the IPv4 or IPv6 pseudo Internet checksum used by TCP and UDP for a pbuf chain.
// IP addresses are expected to be in network byte order.
//
// @param p chain of pbufs over that a checksum should be calculated (ip data part)
// @param src source ip address (used for checksum of pseudo header)
// @param dst destination ip address (used for checksum of pseudo header)
// @param proto ip protocol (used for checksum of pseudo header)
// @param proto_len length of the ip data part (used for checksum of pseudo header)
// @return checksum (as u16_t) to be saved directly in the protocol header
pub fn ip_chksum_pseudo(p: *pbuf_z.pbuf, proto: u8, proto_len: u16, src: *const ip_addr_z.ip_addr_t, dest: *const ip_addr_z.ip_addr_t) u16 {
    return inet_chksum_pseudo(p, proto, proto_len, ip_addr_z.ip_2_ip4(src), ip_addr_z.ip_2_ip4(dest));
}

// Parts of the pseudo checksum which are common to IPv4 and IPv6
fn inet_cksum_pseudo_partial_base(p: *pbuf_z.pbuf, proto: u8, proto_len: u16, chksum_len_: u16, acc_: u32) u16 {
    var chksum_len = chksum_len_;
    var acc = acc_;
    var swapped: u8 = 0;
    var chklen: u16 = undefined;

    // iterate through all pbuf in chain
    var q: ?*pbuf_z.pbuf = p;
    while ((q != null) and (chksum_len > 0)) : (q = q.?.next) {
        chklen = q.?.len;
        if (chklen > chksum_len) {
            chklen = chksum_len;
        }
        acc +%= LWIP_CHKSUM(q.?.payload, chklen);
        chksum_len -= chklen;
        // fold the upper bit down
        acc = FOLD_U32T(acc);
        if (q.?.len % 2 != 0) {
            swapped = 1 - swapped;
            acc = SWAP_BYTES_IN_WORD(acc);
        }
    }

    if (swapped != 0) {
        acc = SWAP_BYTES_IN_WORD(acc);
    }

    acc +%= @as(u32, def_z.lwip_htons(proto));
    acc +%= @as(u32, def_z.lwip_htons(proto_len));

    // Fold 32-bit sum to 16 bits
    // calling this twice is probably faster than if statements...
    acc = FOLD_U32T(acc);
    acc = FOLD_U32T(acc);
    return ~@as(u16, @truncate(acc & 0xffff));
}

// inet_chksum_pseudo_partial:
//
// Calculates the IPv4 pseudo Internet checksum used by TCP and UDP for a pbuf chain.
// IP addresses are expected to be in network byte order.
//
// @param p chain of pbufs over that a checksum should be calculated (ip data part)
// @param src source ip address (used for checksum of pseudo header)
// @param dst destination ip address (used for checksum of pseudo header)
// @param proto ip protocol (used for checksum of pseudo header)
// @param proto_len length of the ip data part (used for checksum of pseudo header)
// @return checksum (as u16_t) to be saved directly in the protocol header
pub fn inet_chksum_pseudo_partial(p: *pbuf_z.pbuf, proto: u8, proto_len: u16, chksum_len: u16, src: *const ip4_addr_z.ip4_addr_t, dest: *const ip4_addr_z.ip4_addr_t) u16 {
    var acc: u32 = undefined;
    var addr: u32 = undefined;

    addr = ip4_addr_z.ip4_addr_get_u32(src);
    acc = (addr & 0xffff);
    acc += ((addr >> 16) & 0xffff);
    addr = ip4_addr_z.ip4_addr_get_u32(dest);
    acc += (addr & 0xffff);
    acc += ((addr >> 16) & 0xffff);
    // fold down to 16 bits
    acc = FOLD_U32T(acc);
    acc = FOLD_U32T(acc);

    return inet_cksum_pseudo_partial_base(p, proto, proto_len, chksum_len, acc);
}

// ip_chksum_pseudo_partial:
//
// Calculates the IPv4 or IPv6 pseudo Internet checksum used by TCP and UDP for a pbuf chain.
//
// @param p chain of pbufs over that a checksum should be calculated (ip data part)
// @param src source ip address (used for checksum of pseudo header)
// @param dst destination ip address (used for checksum of pseudo header)
// @param proto ip protocol (used for checksum of pseudo header)
// @param proto_len length of the ip data part (used for checksum of pseudo header)
// @return checksum (as u16_t) to be saved directly in the protocol header
pub fn ip_chksum_pseudo_partial(p: *pbuf_z.pbuf, proto: u8, proto_len: u16, chksum_len: u16, src: *const ip_addr_z.ip_addr_t, dest: *const ip_addr_z.ip_addr_t) u16 {
    return inet_chksum_pseudo_partial(p, proto, proto_len, chksum_len, ip_addr_z.ip_2_ip4(src), ip_addr_z.ip_2_ip4(dest));
}

// inet_chksum:
//
// Calculates the Internet checksum over a portion of memory. Used primarily for IP
// and ICMP.
//
// @param dataptr start of the buffer to calculate the checksum (no alignment needed)
// @param len length of the buffer to calculate the checksum
// @return checksum (as u16_t) to be saved directly in the protocol header
pub fn inet_chksum(dataptr: [*]const u8, len: u16) u16 {
    return ~LWIP_CHKSUM(dataptr, len);
}

// Calculate a checksum over a chain of pbufs (without pseudo-header, much like
// inet_chksum only pbufs are used).
//
// @param p pbuf chain over that the checksum should be calculated
// @return checksum (as u16_t) to be saved directly in the protocol header
pub fn inet_chksum_pbuf(p: *pbuf_z.pbuf) u16 {
    var acc: u32 = undefined;
    var swapped: u8 = undefined;

    acc = 0;
    swapped = 0;
    var q: ?*pbuf_z.pbuf = p;
    while (q != null) : (q = q.?.next) {
        acc +%= LWIP_CHKSUM(q.?.payload, q.?.len);
        acc = FOLD_U32T(acc);
        if (q.?.len % 2 != 0) {
            swapped = 1 - swapped;
            acc = SWAP_BYTES_IN_WORD(acc);
        }
    }

    if (swapped != 0) {
        acc = SWAP_BYTES_IN_WORD(acc);
    }
    return ~@as(u16, @truncate(acc & 0xffff));
}
