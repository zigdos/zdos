// Modules initialization
const opt_z = @import("../opt.zig");
const mem_z = @import("mem.zig");
const memp_z = @import("memp.zig");
const netif_z = @import("netif.zig");
const udp_z = @import("udp.zig");
const tcp_z = @import("tcp.zig");
const dns_z = @import("dns.zig");
const timeouts_z = @import("timeouts.zig");

// Compile-time sanity checks for configuration errors.
// These can be done independently of LWIP_DEBUG, without penalty.
comptime {
    // There must be sufficient timeouts, taking into account requirements of the subsystems.
    if (opt_z.MEMP_NUM_SYS_TIMEOUT < 6) {
        @compileError("MEMP_NUM_SYS_TIMEOUT is too low to accomodate all required timeouts");
    }
    if (opt_z.PBUF_POOL_BUFSIZE <= opt_z.MEM_ALIGNMENT) {
        @compileError("PBUF_POOL_BUFSIZE must be greater than MEM_ALIGNMENT or the offset may take the full first pbuf");
    }

    // TCP sanity checks
    if (opt_z.TCP_SNDLOWAT >= opt_z.TCP_SND_BUF) {
        @compileError("lwip_sanity_check: WARNING: TCP_SNDLOWAT must be less than TCP_SND_BUF.");
    }
    if (opt_z.TCP_SNDLOWAT > 0xFFFF - (4 * opt_z.TCP_MSS)) {
        @compileError("lwip_sanity_check: WARNING: TCP_SNDLOWAT must at least be 4*MSS below u16_t overflow!");
    }
    if (opt_z.TCP_SNDQUEUELOWAT >= opt_z.TCP_SND_QUEUELEN) {
        @compileError("lwip_sanity_check: WARNING: TCP_SNDQUEUELOWAT must be less than TCP_SND_QUEUELEN.");
    }
    if (opt_z.PBUF_POOL_BUFSIZE < opt_z.PBUF_LINK_ENCAPSULATION_HLEN + opt_z.PBUF_LINK_HLEN + 40) {
        @compileError("lwip_sanity_check: WARNING: PBUF_POOL_BUFSIZE does not provide enough space for protocol headers.");
    }
    if (opt_z.TCP_WND > opt_z.PBUF_POOL_SIZE * (opt_z.PBUF_POOL_BUFSIZE - (opt_z.PBUF_LINK_ENCAPSULATION_HLEN + opt_z.PBUF_LINK_HLEN + 40))) {
        @compileError("lwip_sanity_check: WARNING: TCP_WND is larger than space provided by PBUF_POOL_SIZE * (PBUF_POOL_BUFSIZE - protocol headers).");
    }
}

// Initialize all modules.
// Use this in NO_SYS mode. Use tcpip_init() otherwise.
pub fn lwip_init() void {
    // Modules initialization
    mem_z.mem_init();
    memp_z.memp_init();
    netif_z.netif_init();
    udp_z.udp_init();
    tcp_z.tcp_init();
    dns_z.dns_init();

    timeouts_z.sys_timeouts_init();
}
