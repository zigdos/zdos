// lwIP's options for ZDOS: IPv4, raw API, single-threaded (the
// kernel lock keeps it to one caller), static pools
const arch_z = @import("arch.zig");

pub const ARP_MAXAGE = 300;
pub const ARP_QUEUE_LEN = 3;
pub const ARP_TABLE_SIZE = 16;

pub const DNS_MAX_NAME_LENGTH = 256;
pub const DNS_MAX_SERVERS = 8;
pub const DNS_TABLE_SIZE = 32; // names cached for their TTL (and lookups under way); ~270 bytes each

pub const ICMP_TTL = 255;
pub const RAW_TTL = 255;
pub const TCP_TTL = 255;
pub const UDP_TTL = 255;

pub const IP_REASS_MAXAGE = 3;
pub const IP_REASS_MAX_PBUFS = 10;

// Loopback: lwIP's lo (127.0.0.1/8), and packets to an
// interface's own address; queued
// until stack.zig's loop delivers them
pub const LWIP_LOOPBACK_MAX_PBUFS = 128;

// Memory: a 1 MiB heap for outgoing data, pools for the rest
pub const MEM_ALIGNMENT = 8;
pub const MEM_SIZE = 1024 * 1024;
pub const MEMP_NUM_PBUF = 64;
pub const MEMP_NUM_RAW_PCB = 8;
pub const MEMP_NUM_UDP_PCB = 24;
pub const MEMP_NUM_TCP_PCB = 48;
pub const MEMP_NUM_TCP_PCB_LISTEN = 16;
pub const MEMP_NUM_REASSDATA = 8;
pub const MEMP_NUM_ARP_QUEUE = 32;
pub const MEMP_NUM_FRAG_PBUF = 15;
pub const MEMP_NUM_SYS_TIMEOUT = 6; // TCP, IP_REASSEMBLY, ARP, DHCP (2), DNS
pub const PBUF_POOL_SIZE = 256;

pub const PBUF_LINK_HLEN = 14;
pub const PBUF_LINK_ENCAPSULATION_HLEN = 0;
pub const PBUF_POOL_BUFSIZE = arch_z.LWIP_MEM_ALIGN_SIZE(TCP_MSS + 40 + PBUF_LINK_ENCAPSULATION_HLEN + PBUF_LINK_HLEN);

pub const TCP_MSS = 1460;
pub const TCP_WND = 32 * TCP_MSS;
pub const TCP_SND_BUF = 32 * TCP_MSS;
pub const TCP_SND_QUEUELEN = (4 * (TCP_SND_BUF) + (TCP_MSS - 1)) / (TCP_MSS);
pub const MEMP_NUM_TCP_SEG = 512;

pub const TCP_SNDLOWAT = @min(@max((TCP_SND_BUF) / 2, (2 * TCP_MSS) + 1), (TCP_SND_BUF) - 1);
pub const TCP_SNDQUEUELOWAT = @max((TCP_SND_QUEUELEN) / 2, 5);
pub const TCP_WND_UPDATE_THRESHOLD = @min(TCP_WND / 4, TCP_MSS * 4);
pub const TCP_DEFAULT_LISTEN_BACKLOG = 255;
pub const TCP_MAXRTX = 12;
pub const TCP_SYNMAXRTX = 6;
