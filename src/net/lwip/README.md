lwIP 2.0.2's IPv4 parts (MINIX 3's minix/lib/liblwip/dist), translated to Zig (BSD license: COPYING, and docs/COPYING/LWIP.TXT on drive C:). The kernel runs it single-threaded (NO_SYS) under its kernel lock; ZDOS's settings are in opt.zig and arch.zig, the glue in src/net.

Changed: ip4_route in core/ipv4/ip4.zig is no longer weak (a MINIX patch);
core/ipv4/etharp.zig gets etharp_zdos_remove and etharp_zdos_is_static
(ARP -d, ARP's listing). ip4_forward in core/ipv4/ip4.zig gets two hooks:
LWIP_HOOK_IP4_CANFORWARD (as in lwIP 2.1: ROUTING=) and
ZDOS_HOOK_IP4_FORWARD (each forwarded packet, its way out: for NAT).
