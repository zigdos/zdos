// IP protocol definitions

pub const IP_PROTO_ICMP = 1;
pub const IP_PROTO_IGMP = 2;
pub const IP_PROTO_UDP = 17;
pub const IP_PROTO_UDPLITE = 136;
pub const IP_PROTO_TCP = 6;

// This operates on a void* by loading the first byte
pub fn IP_HDR_GET_VERSION(ptr: *const anyopaque) u8 {
    return @as(*const u8, @ptrCast(ptr)).* >> 4;
}
