// ARP protocol definitions
const arch_z = @import("../arch.zig");
const ethernet_z = @import("ethernet.zig");
const ip4_addr_z = @import("../core/ipv4/ip4_addr.zig");

// struct ip4_addr_wordaligned is used in the definition of the ARP packet format in
// order to support compilers that don't have structure packing.
pub const ip4_addr_wordaligned = extern struct {
    addrw: [2]u16 align(1),
};

// MEMCPY-like copying of IP addresses where addresses are known to be
// 16-bit-aligned if the port is correctly configured (so a port could define
// this to copying 2 u16_t's) - no NULL-pointer-checking needed.
pub fn IPADDR_WORDALIGNED_COPY_TO_IP4_ADDR_T(dest: *ip4_addr_z.ip4_addr_t, src: *const ip4_addr_wordaligned) void {
    arch_z.memcpy(dest, src, @sizeOf(ip4_addr_z.ip4_addr_t));
}

// MEMCPY-like copying of IP addresses where addresses are known to be
// 16-bit-aligned if the port is correctly configured (so a port could define
// this to copying 2 u16_t's) - no NULL-pointer-checking needed.
pub fn IPADDR_WORDALIGNED_COPY_FROM_IP4_ADDR_T(dest: *ip4_addr_wordaligned, src: *const ip4_addr_z.ip4_addr_t) void {
    arch_z.memcpy(dest, src, @sizeOf(ip4_addr_z.ip4_addr_t));
}

// the ARP message, see RFC 826 ("Packet format")
pub const etharp_hdr = extern struct {
    hwtype: u16 align(1),
    proto: u16 align(1),
    hwlen: u8,
    protolen: u8,
    opcode: u16 align(1),
    shwaddr: ethernet_z.eth_addr,
    sipaddr: ip4_addr_wordaligned,
    dhwaddr: ethernet_z.eth_addr,
    dipaddr: ip4_addr_wordaligned,
};

pub const SIZEOF_ETHARP_HDR = 28;

// ARP hwtype values
// others not used
pub const HWTYPE_ETHERNET = 1;

// ARP message types (opcodes)
pub const ARP_REQUEST = 1;
pub const ARP_REPLY = 2;
