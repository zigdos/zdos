// DHCP protocol definitions
const ip4_p = @import("ip4.zig");

pub const DHCP_CLIENT_PORT = 68;
pub const DHCP_SERVER_PORT = 67;

// DHCP message item offsets and length
pub const DHCP_CHADDR_LEN = 16;
pub const DHCP_SNAME_OFS = 44;
pub const DHCP_SNAME_LEN = 64;
pub const DHCP_FILE_OFS = 108;
pub const DHCP_FILE_LEN = 128;
pub const DHCP_MSG_LEN = 236;
pub const DHCP_OPTIONS_OFS = (DHCP_MSG_LEN + 4); // 4 byte: cookie

pub const DHCP_MIN_OPTIONS_LEN = 68;
// allow this to be configured in lwipopts.h, but not too small
pub const DHCP_OPTIONS_LEN = DHCP_MIN_OPTIONS_LEN;

// minimum set of fields of any DHCP message
pub const dhcp_msg = extern struct {
    op: u8,
    htype: u8,
    hlen: u8,
    hops: u8,
    xid: u32 align(1),
    secs: u16 align(1),
    flags: u16 align(1),
    ciaddr: ip4_p.ip4_addr_p_t,
    yiaddr: ip4_p.ip4_addr_p_t,
    siaddr: ip4_p.ip4_addr_p_t,
    giaddr: ip4_p.ip4_addr_p_t,
    chaddr: [DHCP_CHADDR_LEN]u8,
    sname: [DHCP_SNAME_LEN]u8,
    file: [DHCP_FILE_LEN]u8,
    cookie: u32 align(1),
    options: [DHCP_OPTIONS_LEN]u8,
};

// DHCP client states
pub const DHCP_STATE_OFF = 0;
pub const DHCP_STATE_REQUESTING = 1;
pub const DHCP_STATE_INIT = 2;
pub const DHCP_STATE_REBOOTING = 3;
pub const DHCP_STATE_REBINDING = 4;
pub const DHCP_STATE_RENEWING = 5;
pub const DHCP_STATE_SELECTING = 6;
pub const DHCP_STATE_INFORMING = 7;
pub const DHCP_STATE_CHECKING = 8;
pub const DHCP_STATE_PERMANENT = 9; // not yet implemented
pub const DHCP_STATE_BOUND = 10;
pub const DHCP_STATE_RELEASING = 11; // not yet implemented
pub const DHCP_STATE_BACKING_OFF = 12;

// DHCP op codes
pub const DHCP_BOOTREQUEST = 1;
pub const DHCP_BOOTREPLY = 2;

// DHCP message types
pub const DHCP_DISCOVER = 1;
pub const DHCP_OFFER = 2;
pub const DHCP_REQUEST = 3;
pub const DHCP_DECLINE = 4;
pub const DHCP_ACK = 5;
pub const DHCP_NAK = 6;
pub const DHCP_RELEASE = 7;
pub const DHCP_INFORM = 8;

// DHCP hardware type, currently only ethernet is supported
pub const DHCP_HTYPE_ETH = 1;

pub const DHCP_MAGIC_COOKIE = 0x63825363;

// This is a list of options for BOOTP and DHCP, see RFC 2132 for descriptions

// BootP options
pub const DHCP_OPTION_PAD = 0;
pub const DHCP_OPTION_SUBNET_MASK = 1; // RFC 2132 3.3
pub const DHCP_OPTION_ROUTER = 3;
pub const DHCP_OPTION_DNS_SERVER = 6;
pub const DHCP_OPTION_HOSTNAME = 12;
pub const DHCP_OPTION_IP_TTL = 23;
pub const DHCP_OPTION_MTU = 26;
pub const DHCP_OPTION_BROADCAST = 28;
pub const DHCP_OPTION_TCP_TTL = 37;
pub const DHCP_OPTION_NTP = 42;
pub const DHCP_OPTION_END = 255;

// DHCP options
pub const DHCP_OPTION_REQUESTED_IP = 50; // RFC 2132 9.1, requested IP address
pub const DHCP_OPTION_LEASE_TIME = 51; // RFC 2132 9.2, time in seconds, in 4 bytes
pub const DHCP_OPTION_OVERLOAD = 52; // RFC2132 9.3, use file and/or sname field for options

pub const DHCP_OPTION_MESSAGE_TYPE = 53; // RFC 2132 9.6, important for DHCP
pub const DHCP_OPTION_MESSAGE_TYPE_LEN = 1;

pub const DHCP_OPTION_SERVER_ID = 54; // RFC 2132 9.7, server IP address
pub const DHCP_OPTION_PARAMETER_REQUEST_LIST = 55; // RFC 2132 9.8, requested option types

pub const DHCP_OPTION_MAX_MSG_SIZE = 57; // RFC 2132 9.10, message size accepted >= 576
pub const DHCP_OPTION_MAX_MSG_SIZE_LEN = 2;

pub const DHCP_OPTION_T1 = 58; // T1 renewal time
pub const DHCP_OPTION_T2 = 59; // T2 rebinding time
pub const DHCP_OPTION_US = 60;
pub const DHCP_OPTION_CLIENT_ID = 61;
pub const DHCP_OPTION_TFTP_SERVERNAME = 66;
pub const DHCP_OPTION_BOOTFILE = 67;

// possible combinations of overloading the file and sname fields with options
pub const DHCP_OVERLOAD_NONE = 0;
pub const DHCP_OVERLOAD_FILE = 1;
pub const DHCP_OVERLOAD_SNAME = 2;
pub const DHCP_OVERLOAD_SNAME_FILE = 3;
