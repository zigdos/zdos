// UDP protocol definitions

pub const UDP_HLEN = 8;

// Fields are (of course) in network byte order.
pub const udp_hdr = extern struct {
    src: u16 align(1),
    dest: u16 align(1), // src/dest UDP ports
    len: u16 align(1),
    chksum: u16 align(1),
};
