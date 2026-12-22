// Dynamic pool memory manager
//
// lwIP has dedicated pools for many structures (netconn, protocol control blocks,
// packet buffers, ...). All these pools are managed here.
const opt_z = @import("../opt.zig");
const arch_z = @import("../arch.zig");
const pbuf_z = @import("pbuf.zig");
const raw_z = @import("raw.zig");
const udp_z = @import("udp.zig");
const tcp_z = @import("tcp.zig");
const ip4_frag_z = @import("ipv4/ip4_frag.zig");
const etharp_z = @import("ipv4/etharp.zig");
const timeouts_z = @import("timeouts.zig");

// No sanity checks
// We don't need to preserve the struct memp while not allocated, so we
// can save a little space and set MEMP_SIZE to 0.
const MEMP_SIZE = 0;
fn MEMP_ALIGN_SIZE(x: usize) usize {
    return arch_z.LWIP_MEM_ALIGN_SIZE(x);
}

const memp = struct {
    next: ?*memp,
};

// Memory pool descriptor
pub const memp_desc = struct {
    // Element size
    size: u16,

    // Number of elements
    num: u16,

    // Base address
    base: [*]u8,

    // First free element of each pool. Elements form a linked list.
    tab: *?*memp,
};

// Create the pool of num elements of size bytes (LWIP_MEMPOOL_DECLARE)
fn LWIP_MEMPOOL_DECLARE(comptime num: u16, comptime size: usize) type {
    return struct {
        var base: [num * (MEMP_SIZE + MEMP_ALIGN_SIZE(size)) + opt_z.MEM_ALIGNMENT - 1]u8 align(opt_z.MEM_ALIGNMENT) = undefined;
        var tab: ?*memp = null;
        const desc: memp_desc = .{ .size = MEMP_ALIGN_SIZE(size), .num = num, .base = &base, .tab = &tab };
    };
}

// The pools, in the order of memp_std.h
pub const memp_t = u8;
pub const MEMP_RAW_PCB: memp_t = 0;
pub const MEMP_UDP_PCB: memp_t = 1;
pub const MEMP_TCP_PCB: memp_t = 2;
pub const MEMP_TCP_PCB_LISTEN: memp_t = 3;
pub const MEMP_TCP_SEG: memp_t = 4;
pub const MEMP_REASSDATA: memp_t = 5;
pub const MEMP_FRAG_PBUF: memp_t = 6;
pub const MEMP_ARP_QUEUE: memp_t = 7;
pub const MEMP_SYS_TIMEOUT: memp_t = 8;
pub const MEMP_PBUF: memp_t = 9;
pub const MEMP_PBUF_POOL: memp_t = 10;
// Number of memory pool types
pub const MEMP_MAX = 11;

const memp_RAW_PCB = LWIP_MEMPOOL_DECLARE(opt_z.MEMP_NUM_RAW_PCB, @sizeOf(raw_z.raw_pcb));
// ZDOS: TCP, listening, and UDP pcbs, one each per socket
// (SOCKETS=), in memory given at startup (give, before memp_init)
fn SizedPool(comptime T: type) type {
    return struct {
        var tab: ?*memp = null;
        var none: [opt_z.MEM_ALIGNMENT]u8 align(opt_z.MEM_ALIGNMENT) = undefined;
        var desc: memp_desc = .{ .size = MEMP_ALIGN_SIZE(@sizeOf(T)), .num = 0, .base = &none, .tab = &tab };

        // Bytes for num of them
        pub fn bytes(num: u16) usize {
            return @as(usize, num) * (MEMP_SIZE + MEMP_ALIGN_SIZE(@sizeOf(T))) + opt_z.MEM_ALIGNMENT - 1;
        }

        pub fn give(base: [*]u8, num: u16) void {
            desc.base = base;
            desc.num = num;
        }
    };
}
pub const memp_udp_pcb = SizedPool(udp_z.udp_pcb);
pub const memp_tcp_pcb = SizedPool(tcp_z.tcp_pcb);
pub const memp_tcp_listen = SizedPool(tcp_z.tcp_pcb_listen);
const memp_TCP_SEG = LWIP_MEMPOOL_DECLARE(opt_z.MEMP_NUM_TCP_SEG, @sizeOf(tcp_z.tcp_seg));
const memp_REASSDATA = LWIP_MEMPOOL_DECLARE(opt_z.MEMP_NUM_REASSDATA, @sizeOf(ip4_frag_z.ip_reassdata));
const memp_FRAG_PBUF = LWIP_MEMPOOL_DECLARE(opt_z.MEMP_NUM_FRAG_PBUF, @sizeOf(ip4_frag_z.pbuf_custom_ref));
const memp_ARP_QUEUE = LWIP_MEMPOOL_DECLARE(opt_z.MEMP_NUM_ARP_QUEUE, @sizeOf(etharp_z.etharp_q_entry));
const memp_SYS_TIMEOUT = LWIP_MEMPOOL_DECLARE(opt_z.MEMP_NUM_SYS_TIMEOUT, @sizeOf(timeouts_z.sys_timeo));
const memp_PBUF = LWIP_MEMPOOL_DECLARE(opt_z.MEMP_NUM_PBUF, MEMP_ALIGN_SIZE(@sizeOf(pbuf_z.pbuf)) + MEMP_ALIGN_SIZE(0));
const memp_PBUF_POOL = LWIP_MEMPOOL_DECLARE(opt_z.PBUF_POOL_SIZE, MEMP_ALIGN_SIZE(@sizeOf(pbuf_z.pbuf)) + MEMP_ALIGN_SIZE(opt_z.PBUF_POOL_BUFSIZE));

pub const memp_pools = [MEMP_MAX]*const memp_desc{
    &memp_RAW_PCB.desc,
    &memp_udp_pcb.desc,
    &memp_tcp_pcb.desc,
    &memp_tcp_listen.desc,
    &memp_TCP_SEG.desc,
    &memp_REASSDATA.desc,
    &memp_FRAG_PBUF.desc,
    &memp_ARP_QUEUE.desc,
    &memp_SYS_TIMEOUT.desc,
    &memp_PBUF.desc,
    &memp_PBUF_POOL.desc,
};

// Initialize custom memory pool.
// Related functions: memp_malloc_pool, memp_free_pool
//
// @param desc pool to initialize
pub fn memp_init_pool(desc: *const memp_desc) void {
    desc.tab.* = null;
    var memp_: *memp = @ptrCast(@alignCast(arch_z.LWIP_MEM_ALIGN(desc.base)));
    // create a linked list of memp elements
    var i: usize = 0;
    while (i < desc.num) : (i += 1) {
        memp_.next = desc.tab.*;
        desc.tab.* = memp_;
        // cast through void* to get rid of alignment warnings
        memp_ = @ptrCast(@alignCast(@as([*]u8, @ptrCast(memp_)) + MEMP_SIZE + desc.size));
    }
}

// Initializes lwIP built-in pools.
// Related functions: memp_malloc, memp_free
//
// Carves out memp_memory into linked lists for each pool-type.
pub fn memp_init() void {
    // for every pool:
    var i: u16 = 0;
    while (i < memp_pools.len) : (i += 1) {
        memp_init_pool(memp_pools[i]);
    }
}

fn do_memp_malloc_pool(desc: *const memp_desc) ?*anyopaque {
    const memp_ = desc.tab.*;

    if (memp_ != null) {
        desc.tab.* = memp_.?.next;
        arch_z.LWIP_ASSERT("memp_malloc: memp properly aligned", (@intFromPtr(memp_.?) % opt_z.MEM_ALIGNMENT) == 0, @src());
        // cast through u8_t* to get rid of alignment warnings
        return @as([*]u8, @ptrCast(memp_.?)) + MEMP_SIZE;
    }

    return null;
}

// Get an element from a custom pool.
//
// @param desc the pool to get an element from
//
// @return a pointer to the allocated memory or a NULL pointer on error
pub fn memp_malloc_pool(desc: ?*const memp_desc) ?*anyopaque {
    arch_z.LWIP_ASSERT("invalid pool desc", desc != null, @src());
    if (desc == null) {
        return null;
    }

    return do_memp_malloc_pool(desc.?);
}

// Get an element from a specific pool.
//
// @param type the pool to get an element from
//
// @return a pointer to the allocated memory or a NULL pointer on error
pub fn memp_malloc(type_: memp_t) ?*anyopaque {
    if (arch_z.LWIP_ERROR("memp_malloc: type < MEMP_MAX", (type_ < MEMP_MAX), @src())) return null;

    return do_memp_malloc_pool(memp_pools[type_]);
}

fn do_memp_free_pool(desc: *const memp_desc, mem: *anyopaque) void {
    arch_z.LWIP_ASSERT("memp_free: mem properly aligned", (@intFromPtr(mem) % opt_z.MEM_ALIGNMENT) == 0, @src());

    // cast through void* to get rid of alignment warnings
    const memp_: *memp = @ptrFromInt(@intFromPtr(mem) - MEMP_SIZE);

    memp_.next = desc.tab.*;
    desc.tab.* = memp_;
}

// Put a custom pool element back into its pool.
//
// @param desc the pool where to put mem
// @param mem the memp element to free
pub fn memp_free_pool(desc: ?*const memp_desc, mem: ?*anyopaque) void {
    arch_z.LWIP_ASSERT("invalid pool desc", desc != null, @src());
    if ((desc == null) or (mem == null)) {
        return;
    }

    do_memp_free_pool(desc.?, mem.?);
}

// Put an element back into its pool.
//
// @param type the pool where to put mem
// @param mem the memp element to free
pub fn memp_free(type_: memp_t, mem: ?*anyopaque) void {
    if (arch_z.LWIP_ERROR("memp_free: type < MEMP_MAX", (type_ < MEMP_MAX), @src())) return;

    if (mem == null) {
        return;
    }

    do_memp_free_pool(memp_pools[type_], mem.?);
}
