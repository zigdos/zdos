// Ethernet protocol definitions
const arch_z = @import("../arch.zig");
const def_z = @import("../core/def.zig");

pub const ETH_HWADDR_LEN = 6;

pub const eth_addr = extern struct {
    addr: [ETH_HWADDR_LEN]u8,
};

// Ethernet header
pub const eth_hdr = extern struct {
    dest: eth_addr,
    src: eth_addr,
    type: u16 align(1),
};

pub const SIZEOF_ETH_HDR = 14;

// VLAN header inserted between ethernet header and payload
// if 'type' in ethernet header is ETHTYPE_VLAN.
// See IEEE802.Q
pub const eth_vlan_hdr = extern struct {
    prio_vid: u16 align(1),
    tpid: u16 align(1),
};

pub const SIZEOF_VLAN_HDR = 4;
pub fn VLAN_ID(vlan_hdr: *const eth_vlan_hdr) u16 {
    return def_z.lwip_htons(vlan_hdr.prio_vid) & 0xFFF;
}

// A list of often ethtypes (although lwIP does not use all of them):
// Internet protocol v4
pub const ETHTYPE_IP = 0x0800;
// Address resolution protocol
pub const ETHTYPE_ARP = 0x0806;
// Wake on lan
pub const ETHTYPE_WOL = 0x0842;
// RARP
pub const ETHTYPE_RARP = 0x8035;
// Virtual local area network
pub const ETHTYPE_VLAN = 0x8100;
// Internet protocol v6
pub const ETHTYPE_IPV6 = 0x86DD;
// PPP Over Ethernet Discovery Stage
pub const ETHTYPE_PPPOEDISC = 0x8863;
// PPP Over Ethernet Session Stage
pub const ETHTYPE_PPPOE = 0x8864;
// Jumbo Frames
pub const ETHTYPE_JUMBO = 0x8870;
// Process field network
pub const ETHTYPE_PROFINET = 0x8892;
// Ethernet for control automation technology
pub const ETHTYPE_ETHERCAT = 0x88A4;
// Link layer discovery protocol
pub const ETHTYPE_LLDP = 0x88CC;
// Serial real-time communication system
pub const ETHTYPE_SERCOS = 0x88CD;
// Media redundancy protocol
pub const ETHTYPE_MRP = 0x88E3;
// Precision time protocol
pub const ETHTYPE_PTP = 0x88F7;
// Q-in-Q, 802.1ad
pub const ETHTYPE_QINQ = 0x9100;

// The 24-bit IANA IPv4-multicast OUI is 01-00-5e:
pub const LL_IP4_MULTICAST_ADDR_0 = 0x01;
pub const LL_IP4_MULTICAST_ADDR_1 = 0x00;
pub const LL_IP4_MULTICAST_ADDR_2 = 0x5e;

// IPv6 multicast uses this prefix
pub const LL_IP6_MULTICAST_ADDR_0 = 0x33;
pub const LL_IP6_MULTICAST_ADDR_1 = 0x33;

pub fn eth_addr_cmp(addr1: *const eth_addr, addr2: *const eth_addr) bool {
    return arch_z.memcmp(&addr1.addr, &addr2.addr, ETH_HWADDR_LEN) == 0;
}
