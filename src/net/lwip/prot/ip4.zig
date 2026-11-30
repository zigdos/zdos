// IPv4 protocol definitions
const def_z = @import("../core/def.zig");

// This is the packed version of ip4_addr_t,
// used in network headers that are itself packed
pub const ip4_addr_packed = extern struct {
    addr: u32 align(1),
};

pub const ip4_addr_p_t = ip4_addr_packed;

// Size of the IPv4 header. Same as 'sizeof(struct ip_hdr)'.
pub const IP_HLEN = 20;

// The IPv4 header
pub const ip_hdr = extern struct {
    // version / header length
    _v_hl: u8,
    // type of service
    _tos: u8,
    // total length
    _len: u16 align(1),
    // identification
    _id: u16 align(1),
    // fragment offset field
    _offset: u16 align(1),
    // time to live
    _ttl: u8,
    // protocol
    _proto: u8,
    // checksum
    _chksum: u16 align(1),
    // source and destination IP addresses
    src: ip4_addr_p_t,
    dest: ip4_addr_p_t,
};

pub const IP_RF = 0x8000; // reserved fragment flag
pub const IP_DF = 0x4000; // don't fragment flag
pub const IP_MF = 0x2000; // more fragments flag
pub const IP_OFFMASK = 0x1fff; // mask for fragmenting bits

// Macros to get struct ip_hdr fields:
pub fn IPH_V(hdr: *const ip_hdr) u8 {
    return hdr._v_hl >> 4;
}
pub fn IPH_HL(hdr: *const ip_hdr) u8 {
    return hdr._v_hl & 0x0f;
}
pub fn IPH_TOS(hdr: *const ip_hdr) u8 {
    return hdr._tos;
}
pub fn IPH_LEN(hdr: *const ip_hdr) u16 {
    return hdr._len;
}
pub fn IPH_ID(hdr: *const ip_hdr) u16 {
    return hdr._id;
}
pub fn IPH_OFFSET(hdr: *const ip_hdr) u16 {
    return hdr._offset;
}
pub fn IPH_TTL(hdr: *const ip_hdr) u8 {
    return hdr._ttl;
}
pub fn IPH_PROTO(hdr: *const ip_hdr) u8 {
    return hdr._proto;
}
pub fn IPH_CHKSUM(hdr: *const ip_hdr) u16 {
    return hdr._chksum;
}

// Macros to set struct ip_hdr fields:
pub fn IPH_VHL_SET(hdr: *ip_hdr, v: u8, hl: u8) void {
    hdr._v_hl = (v << 4) | hl;
}
pub fn IPH_TOS_SET(hdr: *ip_hdr, tos: u8) void {
    hdr._tos = tos;
}
pub fn IPH_LEN_SET(hdr: *ip_hdr, len: u16) void {
    hdr._len = len;
}
pub fn IPH_ID_SET(hdr: *ip_hdr, id: u16) void {
    hdr._id = id;
}
pub fn IPH_OFFSET_SET(hdr: *ip_hdr, off: u16) void {
    hdr._offset = off;
}
pub fn IPH_TTL_SET(hdr: *ip_hdr, ttl: u8) void {
    hdr._ttl = ttl;
}
pub fn IPH_PROTO_SET(hdr: *ip_hdr, proto: u8) void {
    hdr._proto = proto;
}
pub fn IPH_CHKSUM_SET(hdr: *ip_hdr, chksum: u16) void {
    hdr._chksum = chksum;
}
