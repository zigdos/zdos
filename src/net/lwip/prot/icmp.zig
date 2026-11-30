// ICMP protocol definitions

pub const ICMP_ER = 0; // echo reply
pub const ICMP_DUR = 3; // destination unreachable
pub const ICMP_SQ = 4; // source quench
pub const ICMP_RD = 5; // redirect
pub const ICMP_ECHO = 8; // echo
pub const ICMP_TE = 11; // time exceeded
pub const ICMP_PP = 12; // parameter problem
pub const ICMP_TS = 13; // timestamp
pub const ICMP_TSR = 14; // timestamp reply
pub const ICMP_IRQ = 15; // information request
pub const ICMP_IR = 16; // information reply
pub const ICMP_AM = 17; // address mask request
pub const ICMP_AMR = 18; // address mask reply

// This is the standard ICMP header only that the u32_t data
// is split to two u16_t like ICMP echo needs it.
// This header is also used for other ICMP types that do not
// use the data part.
pub const icmp_echo_hdr = extern struct {
    type: u8,
    code: u8,
    chksum: u16 align(1),
    id: u16 align(1),
    seqno: u16 align(1),
};

// Compatibility defines, old versions used to combine type and code to an u16_t
pub fn ICMPH_TYPE(hdr: *const icmp_echo_hdr) u8 {
    return hdr.type;
}
pub fn ICMPH_CODE(hdr: *const icmp_echo_hdr) u8 {
    return hdr.code;
}
pub fn ICMPH_TYPE_SET(hdr: *icmp_echo_hdr, t: u8) void {
    hdr.type = t;
}
pub fn ICMPH_CODE_SET(hdr: *icmp_echo_hdr, c: u8) void {
    hdr.code = c;
}
