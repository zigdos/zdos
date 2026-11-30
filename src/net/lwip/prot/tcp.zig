// TCP protocol definitions
const def_z = @import("../core/def.zig");

// Length of the TCP header, excluding options.
pub const TCP_HLEN = 20;

// Fields are (of course) in network byte order.
// Some fields are converted to host byte order in tcp_input().
pub const tcp_hdr = extern struct {
    src: u16 align(1),
    dest: u16 align(1),
    seqno: u32 align(1),
    ackno: u32 align(1),
    _hdrlen_rsvd_flags: u16 align(1),
    wnd: u16 align(1),
    chksum: u16 align(1),
    urgp: u16 align(1),
};

// TCP header flags bits
pub const TCP_FIN = 0x01;
pub const TCP_SYN = 0x02;
pub const TCP_RST = 0x04;
pub const TCP_PSH = 0x08;
pub const TCP_ACK = 0x10;
pub const TCP_URG = 0x20;
pub const TCP_ECE = 0x40;
pub const TCP_CWR = 0x80;
// Valid TCP header flags
pub const TCP_FLAGS = 0x3f;

pub fn TCPH_HDRLEN(phdr: *const tcp_hdr) u16 {
    return def_z.lwip_ntohs(phdr._hdrlen_rsvd_flags) >> 12;
}
pub fn TCPH_FLAGS(phdr: *const tcp_hdr) u16 {
    return def_z.lwip_ntohs(phdr._hdrlen_rsvd_flags) & TCP_FLAGS;
}

pub fn TCPH_HDRLEN_SET(phdr: *tcp_hdr, len: u16) void {
    phdr._hdrlen_rsvd_flags = def_z.lwip_htons((len << 12) | TCPH_FLAGS(phdr));
}
pub fn TCPH_FLAGS_SET(phdr: *tcp_hdr, flags: u16) void {
    phdr._hdrlen_rsvd_flags = (phdr._hdrlen_rsvd_flags & def_z.PP_HTONS(~@as(u16, TCP_FLAGS))) | def_z.lwip_htons(flags);
}
pub fn TCPH_HDRLEN_FLAGS_SET(phdr: *tcp_hdr, len: u16, flags: u16) void {
    phdr._hdrlen_rsvd_flags = def_z.lwip_htons((len << 12) | flags);
}

pub fn TCPH_SET_FLAG(phdr: *tcp_hdr, flags: u16) void {
    phdr._hdrlen_rsvd_flags = (phdr._hdrlen_rsvd_flags | def_z.lwip_htons(flags));
}
pub fn TCPH_UNSET_FLAG(phdr: *tcp_hdr, flags: u16) void {
    phdr._hdrlen_rsvd_flags = (phdr._hdrlen_rsvd_flags & ~def_z.lwip_htons(flags));
}
