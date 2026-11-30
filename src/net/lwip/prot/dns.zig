// DNS - host name to IP address resolver.

// DNS field TYPE used for "Resource Records"
pub const DNS_RRTYPE_A = 1; // a host address
pub const DNS_RRTYPE_NS = 2; // an authoritative name server
pub const DNS_RRTYPE_MD = 3; // a mail destination (Obsolete - use MX)
pub const DNS_RRTYPE_MF = 4; // a mail forwarder (Obsolete - use MX)
pub const DNS_RRTYPE_CNAME = 5; // the canonical name for an alias
pub const DNS_RRTYPE_SOA = 6; // marks the start of a zone of authority
pub const DNS_RRTYPE_MB = 7; // a mailbox domain name (EXPERIMENTAL)
pub const DNS_RRTYPE_MG = 8; // a mail group member (EXPERIMENTAL)
pub const DNS_RRTYPE_MR = 9; // a mail rename domain name (EXPERIMENTAL)
pub const DNS_RRTYPE_NULL = 10; // a null RR (EXPERIMENTAL)
pub const DNS_RRTYPE_WKS = 11; // a well known service description
pub const DNS_RRTYPE_PTR = 12; // a domain name pointer
pub const DNS_RRTYPE_HINFO = 13; // host information
pub const DNS_RRTYPE_MINFO = 14; // mailbox or mail list information
pub const DNS_RRTYPE_MX = 15; // mail exchange
pub const DNS_RRTYPE_TXT = 16; // text strings
pub const DNS_RRTYPE_AAAA = 28; // IPv6 address
pub const DNS_RRTYPE_SRV = 33; // service location
pub const DNS_RRTYPE_ANY = 255; // any type

// DNS field CLASS used for "Resource Records"
pub const DNS_RRCLASS_IN = 1; // the Internet
pub const DNS_RRCLASS_CS = 2; // the CSNET class (Obsolete - used only for examples in some obsolete RFCs)
pub const DNS_RRCLASS_CH = 3; // the CHAOS class
pub const DNS_RRCLASS_HS = 4; // Hesiod [Dyer 87]
pub const DNS_RRCLASS_ANY = 255; // any class
pub const DNS_RRCLASS_FLUSH = 0x800; // Flush bit

// DNS protocol flags
pub const DNS_FLAG1_RESPONSE = 0x80;
pub const DNS_FLAG1_OPCODE_STATUS = 0x10;
pub const DNS_FLAG1_OPCODE_INVERSE = 0x08;
pub const DNS_FLAG1_OPCODE_STANDARD = 0x00;
pub const DNS_FLAG1_AUTHORATIVE = 0x04;
pub const DNS_FLAG1_TRUNC = 0x02;
pub const DNS_FLAG1_RD = 0x01;
pub const DNS_FLAG2_RA = 0x80;
pub const DNS_FLAG2_ERR_MASK = 0x0f;
pub const DNS_FLAG2_ERR_NONE = 0x00;
pub const DNS_FLAG2_ERR_NAME = 0x03;

pub fn DNS_HDR_GET_OPCODE(hdr: *const dns_hdr) u8 {
    return (hdr.flags1 >> 3) & 0xF;
}

// DNS message header
pub const dns_hdr = extern struct {
    id: u16 align(1),
    flags1: u8,
    flags2: u8,
    numquestions: u16 align(1),
    numanswers: u16 align(1),
    numauthrr: u16 align(1),
    numextrarr: u16 align(1),
};
pub const SIZEOF_DNS_HDR = 12;
