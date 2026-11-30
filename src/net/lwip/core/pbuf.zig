// Packet buffer management
//
// Packets are built from the pbuf data structure. It supports dynamic
// memory allocation for packet contents or can reference externally
// managed packet contents both in RAM and ROM. Quick allocation for
// incoming packets is provided through pools with fixed sized pbufs.
//
// A packet may span over multiple pbufs, chained as a singly linked
// list. This is called a "pbuf chain".
//
// Multiple packets may be queued, also using this singly linked list.
// This is called a "packet queue".
//
// So, a packet queue consists of one or more pbuf chains, each of
// which consist of one or more pbufs. CURRENTLY, PACKET QUEUES ARE
// NOT SUPPORTED!!! Use helper structs to queue multiple packets.
//
// The differences between a pbuf chain and a packet queue are very
// precise but subtle.
//
// The last pbuf of a packet has a ->tot_len field that equals the
// ->len field. It can be found by traversing the list. If the last
// pbuf of a packet has a ->next field other than NULL, more packets
// are on the queue.
//
// Therefore, looping through a pbuf of a single packet, has an
// loop end condition (tot_len == p->len), NOT (next == NULL).
const opt_z = @import("../opt.zig");
const arch_z = @import("../arch.zig");
const err_z = @import("../err.zig");
const mem_z = @import("mem.zig");
const memp_z = @import("memp.zig");
const netif_z = @import("netif.zig");
const tcp_z = @import("tcp.zig");

const err_t = err_z.err_t;

pub const PBUF_TRANSPORT_HLEN = 20;
pub const PBUF_IP_HLEN = 20;

// Enumeration of pbuf layers
pub const pbuf_layer = u8;
// Includes spare room for transport layer header, e.g. UDP header.
// Use this if you intend to pass the pbuf to functions like udp_send().
pub const PBUF_TRANSPORT: pbuf_layer = 0;
// Includes spare room for IP header.
// Use this if you intend to pass the pbuf to functions like raw_send().
pub const PBUF_IP: pbuf_layer = 1;
// Includes spare room for link layer header (ethernet header).
// Use this if you intend to pass the pbuf to functions like ethernet_output().
// @see PBUF_LINK_HLEN
pub const PBUF_LINK: pbuf_layer = 2;
// Includes spare room for additional encapsulation header before ethernet
// headers (e.g. 802.11).
// Use this if you intend to pass the pbuf to functions like netif->linkoutput().
// @see PBUF_LINK_ENCAPSULATION_HLEN
pub const PBUF_RAW_TX: pbuf_layer = 3;
// Use this for input packets in a netif driver when calling netif->input()
// in the most common case - ethernet-layer netif driver.
pub const PBUF_RAW: pbuf_layer = 4;

// Enumeration of pbuf types
pub const pbuf_type = u8;
// pbuf data is stored in RAM, used for TX mostly, struct pbuf and its payload
// are allocated in one piece of contiguous memory (so the first payload byte
// can be calculated from struct pbuf).
// pbuf_alloc() allocates PBUF_RAM pbufs as unchained pbufs (although that might
// change in future versions).
// This should be used for all OUTGOING packets (TX).
pub const PBUF_RAM: pbuf_type = 0;
// pbuf data is stored in ROM, i.e. struct pbuf and its payload are located in
// totally different memory areas. Since it points to ROM, payload does not
// have to be copied when queued for transmission.
pub const PBUF_ROM: pbuf_type = 1;
// pbuf comes from the pbuf pool. Much like PBUF_ROM but payload might change
// so it has to be duplicated when queued before transmitting, depending on
// who has a 'ref' to it.
pub const PBUF_REF: pbuf_type = 2;
// pbuf payload refers to RAM. This one comes from a pool and should be used
// for RX. Payload can be chained (scatter-gather RX) but like PBUF_RAM, struct
// pbuf and its payload are allocated in one piece of contiguous memory (so
// the first payload byte can be calculated from struct pbuf).
// Don't use this for TX, if the pool becomes empty e.g. because of TCP queuing,
// you are unable to receive TCP acks!
pub const PBUF_POOL: pbuf_type = 3;

// indicates this packet's data should be immediately passed to the application
pub const PBUF_FLAG_PUSH = 0x01;
// indicates this is a custom pbuf: pbuf_free calls pbuf_custom->custom_free_function()
// when the last reference is released (plus custom PBUF_RAM cannot be trimmed)
pub const PBUF_FLAG_IS_CUSTOM = 0x02;
// indicates this pbuf is UDP multicast to be looped back
pub const PBUF_FLAG_MCASTLOOP = 0x04;
// indicates this pbuf was received as link-level broadcast
pub const PBUF_FLAG_LLBCAST = 0x08;
// indicates this pbuf was received as link-level multicast
pub const PBUF_FLAG_LLMCAST = 0x10;
// indicates this pbuf includes a TCP FIN flag
pub const PBUF_FLAG_TCP_FIN = 0x20;

// Main packet buffer struct
pub const pbuf = extern struct {
    // next pbuf in singly linked pbuf chain
    next: ?*pbuf,

    // pointer to the actual data in the buffer
    payload: [*]u8,

    // total length of this buffer and all next buffers in chain
    // belonging to the same packet.
    //
    // For non-queue packet chains this is the invariant:
    // p->tot_len == p->len + (p->next? p->next->tot_len: 0)
    tot_len: u16,

    // length of this buffer
    len: u16,

    // pbuf_type as u8_t instead of enum to save space
    type: u8,

    // misc flags
    flags: u8,

    // the reference count always equals the number of pointers
    // that refer to this pbuf. This can be pointers from an application,
    // the stack itself, or pbuf->next pointers from a chain.
    ref: u8,

    // For incoming packets, this contains the input netif's index
    if_idx: u8,
};

// Prototype for a function to free a custom pbuf
pub const pbuf_free_custom_fn = *const fn (p: *pbuf) void;

// A custom pbuf: like a pbuf, but following a function pointer to free it.
pub const pbuf_custom = struct {
    // The actual pbuf
    pbuf: pbuf,
    // This function is called when pbuf_free deallocates this pbuf(_custom)
    custom_free_function: ?pbuf_free_custom_fn,
};

// PBUF_NEEDS_COPY(p): return a boolean value indicating whether the given
// pbuf needs to be copied in order to be kept around beyond the current call
// stack without risking being corrupted. The default setting provides safety:
// it will make a copy iof any pbuf chain that does not consist entirely of
// PBUF_ROM type pbufs.
pub fn PBUF_NEEDS_COPY(p: *const pbuf) bool {
    return p.type != PBUF_ROM;
}

pub const SIZEOF_STRUCT_PBUF = arch_z.LWIP_MEM_ALIGN_SIZE(@sizeOf(pbuf));
// Since the pool is created in memp, PBUF_POOL_BUFSIZE will be automatically
// aligned there. Therefore, PBUF_POOL_BUFSIZE_ALIGNED can be used here.
pub const PBUF_POOL_BUFSIZE_ALIGNED = arch_z.LWIP_MEM_ALIGN_SIZE(opt_z.PBUF_POOL_BUFSIZE);

// Define this to 0 to prevent freeing ooseq pbufs when the PBUF_POOL is empty
pub var pbuf_free_ooseq_pending: u8 = 0;

// When not using sys_check_timeouts(), call PBUF_CHECK_FREE_OOSEQ()
// at regular intervals from main level to check if ooseq pbufs need to be
// freed!
pub fn PBUF_CHECK_FREE_OOSEQ() void {
    if (pbuf_free_ooseq_pending != 0) {
        // pbuf_alloc() reported PBUF_POOL to be empty -> try to free some
        // ooseq queued pbufs now
        pbuf_free_ooseq();
    }
}

// Initializes the pbuf module. This call is empty for now, but may not be in future.
pub fn pbuf_init() void {}

fn PBUF_POOL_IS_EMPTY() void {
    pbuf_pool_is_empty();
}

fn trunc16(x: i32) u16 {
    return @truncate(@as(u32, @bitCast(x)));
}

fn payload_minus(payload: [*]u8, inc: i16) [*]u8 {
    return @ptrFromInt(@intFromPtr(payload) -% @as(usize, @bitCast(@as(isize, inc))));
}

// Attempt to reclaim some memory from queued out-of-sequence TCP segments
// if we run out of pool pbufs. It's better to give priority to new packets
// if we're running out.
//
// This must be done in the correct thread context therefore this function
// can only be used with NO_SYS=0 and through tcpip_callback.
pub fn pbuf_free_ooseq() void {
    pbuf_free_ooseq_pending = 0;

    var pcb = tcp_z.tcp_active_pcbs;
    while (pcb != null) : (pcb = pcb.?.next) {
        if (null != pcb.?.ooseq) {
            // Free the ooseq pbufs of one PCB only
            tcp_z.tcp_segs_free(pcb.?.ooseq);
            pcb.?.ooseq = null;
            return;
        }
    }
}

// Queue a call to pbuf_free_ooseq if not already queued.
fn pbuf_pool_is_empty() void {
    pbuf_free_ooseq_pending = 1;
}

// Allocates a pbuf of the given type (possibly a chain for PBUF_POOL type).
//
// The actual memory allocated for the pbuf is determined by the
// layer at which the pbuf is allocated and the requested size
// (from the size parameter).
//
// @param layer flag to define header size
// @param length size of the pbuf's payload
// @param type this parameter decides how and where the pbuf
// should be allocated as follows:
//
// - PBUF_RAM: buffer memory for pbuf is allocated as one large
//             chunk. This includes protocol headers as well.
// - PBUF_ROM: no buffer memory is allocated for the pbuf, even for
//             protocol headers. Additional headers must be prepended
//             by allocating another pbuf and chain in to the front of
//             the ROM pbuf. It is assumed that the memory used is really
//             similar to ROM in that it is immutable and will not be
//             changed. Memory which is dynamic should generally not
//             be attached to PBUF_ROM pbufs. Use PBUF_REF instead.
// - PBUF_REF: no buffer memory is allocated for the pbuf, even for
//             protocol headers. It is assumed that the pbuf is only
//             being used in a single thread. If the pbuf gets queued,
//             then pbuf_take should be called to copy the buffer.
// - PBUF_POOL: the pbuf is allocated as a pbuf chain, with pbufs from
//              the pbuf pool that is allocated during pbuf_init().
//
// @return the allocated pbuf. If multiple pbufs where allocated, this
// is the first pbuf of a pbuf chain.
pub fn pbuf_alloc(layer: pbuf_layer, length: u16, type_: pbuf_type) ?*pbuf {
    var p: *pbuf = undefined;
    var q: *pbuf = undefined;
    var r: *pbuf = undefined;
    var offset: u16 = undefined;
    var rem_len: i32 = undefined; // remaining length

    // determine header offset
    switch (layer) {
        PBUF_TRANSPORT => {
            // add room for transport (often TCP) layer header
            offset = opt_z.PBUF_LINK_ENCAPSULATION_HLEN + opt_z.PBUF_LINK_HLEN + PBUF_IP_HLEN + PBUF_TRANSPORT_HLEN;
        },
        PBUF_IP => {
            // add room for IP layer header
            offset = opt_z.PBUF_LINK_ENCAPSULATION_HLEN + opt_z.PBUF_LINK_HLEN + PBUF_IP_HLEN;
        },
        PBUF_LINK => {
            // add room for link layer header
            offset = opt_z.PBUF_LINK_ENCAPSULATION_HLEN + opt_z.PBUF_LINK_HLEN;
        },
        PBUF_RAW_TX => {
            // add room for encapsulating link layer headers (e.g. 802.11)
            offset = opt_z.PBUF_LINK_ENCAPSULATION_HLEN;
        },
        PBUF_RAW => {
            // no offset (e.g. RX buffers or chain successors)
            offset = 0;
        },
        else => {
            arch_z.LWIP_ASSERT("pbuf_alloc: bad pbuf layer", false, @src());
            return null;
        },
    }

    switch (type_) {
        PBUF_POOL => {
            // allocate head of pbuf chain into p
            p = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_PBUF_POOL) orelse {
                PBUF_POOL_IS_EMPTY();
                return null;
            }));
            p.type = type_;
            p.next = null;
            p.if_idx = netif_z.NETIF_NO_INDEX;

            // make the payload pointer point 'offset' bytes into pbuf data memory
            p.payload = arch_z.LWIP_MEM_ALIGN(@as([*]u8, @ptrCast(p)) + (SIZEOF_STRUCT_PBUF + offset));
            arch_z.LWIP_ASSERT("pbuf_alloc: pbuf p->payload properly aligned", (@intFromPtr(p.payload) % opt_z.MEM_ALIGNMENT) == 0, @src());
            // the total length of the pbuf chain is the requested size
            p.tot_len = length;
            // set the length of the first pbuf in the chain
            p.len = @intCast(@min(@as(usize, length), PBUF_POOL_BUFSIZE_ALIGNED - arch_z.LWIP_MEM_ALIGN_SIZE(offset)));
            arch_z.LWIP_ASSERT("check p->payload + p->len does not overflow pbuf", (@intFromPtr(p.payload) + p.len <=
                @intFromPtr(p) + SIZEOF_STRUCT_PBUF + PBUF_POOL_BUFSIZE_ALIGNED), @src());
            arch_z.LWIP_ASSERT("PBUF_POOL_BUFSIZE must be bigger than MEM_ALIGNMENT", (PBUF_POOL_BUFSIZE_ALIGNED - arch_z.LWIP_MEM_ALIGN_SIZE(offset)) > 0, @src());
            // set reference count (needed here in case we fail)
            p.ref = 1;

            // now allocate the tail of the pbuf chain

            // remember first pbuf for linkage in next iteration
            r = p;
            // remaining length to be allocated
            rem_len = @as(i32, length) - @as(i32, p.len);
            // any remaining pbufs to be allocated?
            while (rem_len > 0) {
                q = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_PBUF_POOL) orelse {
                    PBUF_POOL_IS_EMPTY();
                    // free chain so far allocated
                    _ = pbuf_free(p);
                    // bail out unsuccessfully
                    return null;
                }));
                q.type = type_;
                q.flags = 0;
                q.next = null;
                // make previous pbuf point to this pbuf
                r.next = q;
                // set total length of this pbuf and next in chain
                arch_z.LWIP_ASSERT("rem_len < max_u16_t", rem_len < 0xffff, @src());
                q.tot_len = trunc16(rem_len);
                // this pbuf length is pool size, unless smaller sized tail
                q.len = @intCast(@min(@as(usize, trunc16(rem_len)), PBUF_POOL_BUFSIZE_ALIGNED));
                q.payload = @as([*]u8, @ptrCast(q)) + SIZEOF_STRUCT_PBUF;
                arch_z.LWIP_ASSERT("pbuf_alloc: pbuf q->payload properly aligned", (@intFromPtr(q.payload) % opt_z.MEM_ALIGNMENT) == 0, @src());
                arch_z.LWIP_ASSERT("check p->payload + p->len does not overflow pbuf", (@intFromPtr(p.payload) + p.len <=
                    @intFromPtr(p) + SIZEOF_STRUCT_PBUF + PBUF_POOL_BUFSIZE_ALIGNED), @src());
                q.ref = 1;
                // calculate remaining length to be allocated
                rem_len -= q.len;
                // remember this pbuf for linkage in next iteration
                r = q;
            }
            // end of chain
            //r->next = NULL;
        },
        PBUF_RAM => {
            const alloc_len: mem_z.mem_size_t = @truncate(arch_z.LWIP_MEM_ALIGN_SIZE(SIZEOF_STRUCT_PBUF + offset) + arch_z.LWIP_MEM_ALIGN_SIZE(length));

            // bug #50040: Check for integer overflow when calculating alloc_len
            if (alloc_len < arch_z.LWIP_MEM_ALIGN_SIZE(length)) {
                return null;
            }

            // If pbuf is to be allocated in RAM, allocate memory for it.
            p = @ptrCast(@alignCast(mem_z.mem_malloc(alloc_len) orelse return null));
            // Set up internal structure of the pbuf.
            p.payload = arch_z.LWIP_MEM_ALIGN(@as([*]u8, @ptrCast(p)) + SIZEOF_STRUCT_PBUF + offset);
            p.tot_len = length;
            p.len = length;
            p.next = null;
            p.type = type_;

            arch_z.LWIP_ASSERT("pbuf_alloc: pbuf->payload properly aligned", (@intFromPtr(p.payload) % opt_z.MEM_ALIGNMENT) == 0, @src());
        },
        // pbuf references existing (non-volatile static constant) ROM payload?
        // pbuf references existing (externally allocated) RAM payload?
        PBUF_ROM, PBUF_REF => {
            // only allocate memory for the pbuf structure
            p = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_PBUF) orelse return null));
            // caller must set this field properly, afterwards
            p.payload = undefined;
            p.tot_len = length;
            p.len = length;
            p.next = null;
            p.type = type_;
        },
        else => {
            arch_z.LWIP_ASSERT("pbuf_alloc: erroneous type", false, @src());
            return null;
        },
    }
    // set reference count
    p.ref = 1;
    // set flags
    p.flags = 0;
    return p;
}

// Initialize a custom pbuf (already allocated).
//
// @param l flag to define header size
// @param length size of the pbuf's payload
// @param type type of the pbuf (only used to treat the pbuf accordingly, as
//        this function allocates no memory)
// @param p pointer to the custom pbuf to initialize (already allocated)
// @param payload_mem pointer to the buffer that is used for payload and headers,
//        must be at least big enough to hold 'length' plus the header size,
//        may be NULL if set later.
//        ATTENTION: The caller is responsible for correct alignment of this buffer!!
// @param payload_mem_len the size of the 'payload_mem' buffer, must be at least
//        big enough to hold 'length' plus the header size
pub fn pbuf_alloced_custom(l: pbuf_layer, length: u16, type_: pbuf_type, p: *pbuf_custom, payload_mem: ?[*]u8, payload_mem_len: u16) ?*pbuf {
    var offset: u16 = undefined;

    // determine header offset
    switch (l) {
        PBUF_TRANSPORT => {
            // add room for transport (often TCP) layer header
            offset = opt_z.PBUF_LINK_ENCAPSULATION_HLEN + opt_z.PBUF_LINK_HLEN + PBUF_IP_HLEN + PBUF_TRANSPORT_HLEN;
        },
        PBUF_IP => {
            // add room for IP layer header
            offset = opt_z.PBUF_LINK_ENCAPSULATION_HLEN + opt_z.PBUF_LINK_HLEN + PBUF_IP_HLEN;
        },
        PBUF_LINK => {
            // add room for link layer header
            offset = opt_z.PBUF_LINK_ENCAPSULATION_HLEN + opt_z.PBUF_LINK_HLEN;
        },
        PBUF_RAW_TX => {
            // add room for encapsulating link layer headers (e.g. 802.11)
            offset = opt_z.PBUF_LINK_ENCAPSULATION_HLEN;
        },
        PBUF_RAW => {
            offset = 0;
        },
        else => {
            arch_z.LWIP_ASSERT("pbuf_alloced_custom: bad pbuf layer", false, @src());
            return null;
        },
    }

    if (arch_z.LWIP_MEM_ALIGN_SIZE(offset) + length > payload_mem_len) {
        return null;
    }

    p.pbuf.next = null;
    if (payload_mem) |mem| {
        p.pbuf.payload = mem + arch_z.LWIP_MEM_ALIGN_SIZE(offset);
    } else {
        p.pbuf.payload = undefined;
    }
    p.pbuf.flags = PBUF_FLAG_IS_CUSTOM;
    p.pbuf.tot_len = length;
    p.pbuf.len = length;
    p.pbuf.type = type_;
    p.pbuf.ref = 1;
    return &p.pbuf;
}

// Shrink a pbuf chain to a desired length.
//
// @param p pbuf to shrink.
// @param new_len desired new length of pbuf chain
//
// Depending on the desired length, the first few pbufs in a chain might
// be skipped and left unchanged. The new last pbuf in the chain will be
// resized, and any remaining pbufs will be freed.
//
// @note If the pbuf is ROM/REF, only the ->tot_len and ->len fields are adjusted.
// @note May not be called on a packet queue.
//
// @note Despite its name, pbuf_realloc cannot grow the size of a pbuf (chain).
pub fn pbuf_realloc(p: *pbuf, new_len: u16) void {
    var q: *pbuf = undefined;
    var rem_len: u16 = undefined; // remaining length
    var grow: i32 = undefined;

    arch_z.LWIP_ASSERT("pbuf_realloc: sane p->type", p.type == PBUF_POOL or
        p.type == PBUF_ROM or
        p.type == PBUF_RAM or
        p.type == PBUF_REF, @src());

    // desired length larger than current length?
    if (new_len >= p.tot_len) {
        // enlarging not yet supported
        return;
    }

    // the pbuf chain grows by (new_len - p->tot_len) bytes
    // (which may be negative in case of shrinking)
    grow = @as(i32, new_len) - @as(i32, p.tot_len);

    // first, step over any pbufs that should remain in the chain
    rem_len = new_len;
    q = p;
    // should this pbuf be kept?
    while (rem_len > q.len) {
        // decrease remaining length by pbuf length
        rem_len -= q.len;
        // decrease total length indicator
        arch_z.LWIP_ASSERT("grow < max_u16_t", grow < 0xffff, @src());
        q.tot_len +%= trunc16(grow);
        // proceed to next pbuf in chain
        arch_z.LWIP_ASSERT("pbuf_realloc: q != NULL", q.next != null, @src());
        q = q.next.?;
    }
    // we have now reached the new last pbuf (in q)
    // rem_len == desired length for pbuf q

    // shrink allocated memory for PBUF_RAM
    // (other types merely adjust their length fields
    if ((q.type == PBUF_RAM) and (rem_len != q.len) and ((q.flags & PBUF_FLAG_IS_CUSTOM) == 0)) {
        // reallocate and adjust the length of the pbuf that will be split
        const trimmed = mem_z.mem_trim(q, @as(u16, @truncate(@intFromPtr(q.payload) - @intFromPtr(q))) + @as(mem_z.mem_size_t, rem_len));
        arch_z.LWIP_ASSERT("mem_trim returned q == NULL", trimmed != null, @src());
        q = @ptrCast(@alignCast(trimmed.?));
    }
    // adjust length fields for new last pbuf
    q.len = rem_len;
    q.tot_len = q.len;

    // any remaining pbufs in chain?
    if (q.next != null) {
        // free remaining pbufs in chain
        _ = pbuf_free(q.next);
    }
    // q is last packet in chain
    q.next = null;
}

// Adjusts the payload pointer to hide or reveal headers in the payload.
// @see pbuf_header.
//
// @param p pbuf to change the header size.
// @param header_size_increment Number of bytes to increment header size.
// @param force Allow 'header_size_increment > 0' for PBUF_REF/PBUF_ROM types
//
// @return non-zero on failure, zero on success.
fn pbuf_header_impl(p: ?*pbuf, header_size_increment: i16, force: u8) u8 {
    var type_: u16 = undefined;
    var payload: [*]u8 = undefined;
    var increment_magnitude: u16 = undefined;

    arch_z.LWIP_ASSERT("p != NULL", p != null, @src());
    if ((header_size_increment == 0) or (p == null)) {
        return 0;
    }
    const pp = p.?;

    if (header_size_increment < 0) {
        increment_magnitude = @intCast(-@as(i32, header_size_increment));
        // Check that we aren't going to move off the end of the pbuf
        if (arch_z.LWIP_ERROR("increment_magnitude <= p->len", (increment_magnitude <= pp.len), @src())) return 1;
    } else {
        increment_magnitude = @intCast(header_size_increment);
        // Do not allow tot_len to wrap as a result.
        if ((increment_magnitude +% pp.tot_len) < increment_magnitude) {
            return 1;
        }
    }

    type_ = pp.type;
    // remember current payload pointer
    payload = pp.payload;

    // pbuf types containing payloads?
    if (type_ == PBUF_RAM or type_ == PBUF_POOL) {
        // set new payload pointer
        pp.payload = payload_minus(pp.payload, header_size_increment);
        // boundary check fails?
        if (@intFromPtr(pp.payload) < @intFromPtr(pp) + SIZEOF_STRUCT_PBUF) {
            // restore old payload pointer
            pp.payload = payload;
            // bail out unsuccessfully
            return 1;
        }
        // pbuf types referring to external payloads?
    } else if (type_ == PBUF_REF or type_ == PBUF_ROM) {
        // hide a header in the payload?
        if ((header_size_increment < 0) and (increment_magnitude <= pp.len)) {
            // increase payload pointer
            pp.payload = payload_minus(pp.payload, header_size_increment);
        } else if ((header_size_increment > 0) and force != 0) {
            pp.payload = payload_minus(pp.payload, header_size_increment);
        } else {
            // cannot expand payload to front (yet!)
            // bail out unsuccessfully
            return 1;
        }
    } else {
        // Unknown type
        arch_z.LWIP_ASSERT("bad pbuf type", false, @src());
        return 1;
    }
    // modify pbuf length fields
    pp.len +%= @as(u16, @bitCast(header_size_increment));
    pp.tot_len +%= @as(u16, @bitCast(header_size_increment));

    return 0;
}

// Adjusts the payload pointer to hide or reveal headers in the payload.
//
// Adjusts the ->payload pointer so that space for a header
// (dis)appears in the pbuf payload.
//
// The ->payload, ->tot_len and ->len fields are adjusted.
//
// @param p pbuf to change the header size.
// @param header_size_increment Number of bytes to increment header size which
// increases the size of the pbuf. New space is on the front.
// (Using a negative value decreases the header size.)
// If hdr_size_inc is 0, this function does nothing and returns successful.
//
// PBUF_ROM and PBUF_REF type buffers cannot have their sizes increased, so
// the call will fail. A check is made that the increase in header size does
// not move the payload pointer in front of the start of the buffer.
// @return non-zero on failure, zero on success.
pub fn pbuf_header(p: ?*pbuf, header_size_increment: i16) u8 {
    return pbuf_header_impl(p, header_size_increment, 0);
}

// Same as pbuf_header but does not check if 'header_size > 0' is allowed.
// This is used internally only, to allow PBUF_REF for RX.
pub fn pbuf_header_force(p: ?*pbuf, header_size_increment: i16) u8 {
    return pbuf_header_impl(p, header_size_increment, 1);
}

// Similar to pbuf_header(-size) but de-refs header pbufs for (size >= p->len)
//
// @param q pbufs to operate on
// @param size The number of bytes to remove from the beginning of the pbuf list.
//             While size >= p->len, pbufs are freed.
//        ATTENTION: this is the opposite direction as @ref pbuf_header, but
//                   takes an u16_t not s16_t!
// @return the new head pbuf
pub fn pbuf_free_header(q: ?*pbuf, size: u16) ?*pbuf {
    var p = q;
    var free_left = size;
    while (free_left != 0 and p != null) {
        const free_len: i16 = if (free_left > 0x7fff) 0x7fff else @intCast(free_left);
        if (free_len >= p.?.len) {
            const f = p.?;
            free_left -= p.?.len;
            p = p.?.next;
            f.next = null;
            _ = pbuf_free(f);
        } else {
            _ = pbuf_header(p, -free_len);
            free_left -= @intCast(free_len);
        }
    }
    return p;
}

// Dereference a pbuf chain or queue and deallocate any no-longer-used
// pbufs at the head of this chain or queue.
//
// Decrements the pbuf reference count. If it reaches zero, the pbuf is
// deallocated.
//
// For a pbuf chain, this is repeated for each pbuf in the chain,
// up to the first pbuf which has a non-zero reference count after
// decrementing. So, when all reference counts are one, the whole
// chain is free'd.
//
// @param p The pbuf (chain) to be dereferenced.
//
// @return the number of pbufs that were de-allocated
// from the head of the chain.
//
// @note MUST NOT be called on a packet queue (Not verified to work yet).
// @note the reference counter of a pbuf equals the number of pointers
// that refer to the pbuf (or into the pbuf).
//
// @internal examples:
//
// Assuming existing chains a->b->c with the following reference
// counts, calling pbuf_free(a) results in:
//
// 1->2->3 becomes ...1->3
// 3->3->3 becomes 2->3->3
// 1->1->2 becomes ......1
// 2->1->1 becomes 1->1->1
// 1->1->1 becomes .......
pub fn pbuf_free(p_: ?*pbuf) u8 {
    var p = p_;
    var type_: u16 = undefined;
    var q: ?*pbuf = undefined;
    var count: u8 = undefined;

    if (p == null) {
        arch_z.LWIP_ASSERT("p != NULL", p != null, @src());
        // if assertions are disabled, proceed with debug output
        return 0;
    }

    arch_z.LWIP_ASSERT("pbuf_free: sane type", p.?.type == PBUF_RAM or p.?.type == PBUF_ROM or
        p.?.type == PBUF_REF or p.?.type == PBUF_POOL, @src());

    count = 0;
    // de-allocate all consecutive pbufs from the head of the chain that
    // obtain a zero reference count after decrementing
    while (p != null) {
        var ref: u8 = undefined;
        // Since decrementing ref cannot be guaranteed to be a single machine operation
        // we must protect it. We put the new ref into a local variable to prevent
        // further protection.
        // all pbufs in a chain are referenced at least once
        arch_z.LWIP_ASSERT("pbuf_free: p->ref > 0", p.?.ref > 0, @src());
        // decrease reference count (number of pointers to pbuf)
        p.?.ref -= 1;
        ref = p.?.ref;
        // this pbuf is no longer referenced to?
        if (ref == 0) {
            // remember next pbuf in chain for next iteration
            q = p.?.next;
            type_ = p.?.type;
            // is this a custom pbuf?
            if ((p.?.flags & PBUF_FLAG_IS_CUSTOM) != 0) {
                const pc: *pbuf_custom = @fieldParentPtr("pbuf", p.?);
                arch_z.LWIP_ASSERT("pc->custom_free_function != NULL", pc.custom_free_function != null, @src());
                pc.custom_free_function.?(p.?);
            } else {
                // is this a pbuf from the pool?
                if (type_ == PBUF_POOL) {
                    memp_z.memp_free(memp_z.MEMP_PBUF_POOL, p.?);
                    // is this a ROM or RAM referencing pbuf?
                } else if (type_ == PBUF_ROM or type_ == PBUF_REF) {
                    memp_z.memp_free(memp_z.MEMP_PBUF, p.?);
                    // type == PBUF_RAM
                } else {
                    mem_z.mem_free(p.?);
                }
            }
            count += 1;
            // proceed to next pbuf
            p = q;
            // p->ref > 0, this pbuf is still referenced to
            // (and so the remaining pbufs in chain as well)
        } else {
            // stop walking through the chain
            p = null;
        }
    }
    // return number of de-allocated pbufs
    return count;
}

// Count number of pbufs in a chain
//
// @param p first pbuf of chain
// @return the number of pbufs in a chain
pub fn pbuf_clen(p_: ?*const pbuf) u16 {
    var p = p_;
    var len: u16 = undefined;

    len = 0;
    while (p != null) {
        len += 1;
        p = p.?.next;
    }
    return len;
}

// Increment the reference count of the pbuf.
//
// @param p pbuf to increase reference counter of
pub fn pbuf_ref(p: ?*pbuf) void {
    // pbuf given?
    if (p != null) {
        p.?.ref += 1;
        arch_z.LWIP_ASSERT("pbuf ref overflow", p.?.ref > 0, @src());
    }
}

// Concatenate two pbufs (each may be a pbuf chain) and take over
// the caller's reference of the tail pbuf.
//
// @note The caller MAY NOT reference the tail pbuf afterwards.
// Use pbuf_chain() for that purpose.
//
// @see pbuf_chain()
pub fn pbuf_cat(h: ?*pbuf, t: ?*pbuf) void {
    var p: *pbuf = undefined;

    if (arch_z.LWIP_ERROR("(h != NULL) && (t != NULL) (programmer violates API)", ((h != null) and (t != null)), @src())) return;

    // proceed to last pbuf of chain
    p = h.?;
    while (p.next != null) : (p = p.next.?) {
        // add total length of second chain to all totals of first chain
        p.tot_len += t.?.tot_len;
    }
    // { p is last pbuf of first h chain, p->next == NULL }
    arch_z.LWIP_ASSERT("p->tot_len == p->len (of last pbuf in chain)", p.tot_len == p.len, @src());
    arch_z.LWIP_ASSERT("p->next == NULL", p.next == null, @src());
    // add total length of second chain to last pbuf total of first chain
    p.tot_len += t.?.tot_len;
    // chain last pbuf of head (p) with first of tail (t)
    p.next = t;
    // p->next now references t, but the caller will drop its reference to t,
    // so netto there is no change to the reference count of t.
}

// Chain two pbufs (or pbuf chains) together.
//
// The caller MUST call pbuf_free(t) once it has stopped
// using it. Use pbuf_cat() instead if you no longer use t.
//
// @param h head pbuf (chain)
// @param t tail pbuf (chain)
// @note The pbufs MUST belong to the same packet.
// @note MAY NOT be called on a packet queue.
//
// The ->tot_len fields of all pbufs of the head chain are adjusted.
// The ->next field of the last pbuf of the head chain is adjusted.
// The ->ref field of the first pbuf of the tail chain is adjusted.
pub fn pbuf_chain(h: ?*pbuf, t: ?*pbuf) void {
    pbuf_cat(h, t);
    // t is now referenced by h
    pbuf_ref(t);
}

// Dechains the first pbuf from its succeeding pbufs in the chain.
//
// Makes p->tot_len field equal to p->len.
// @param p pbuf to dechain
// @return remainder of the pbuf chain, or NULL if it was de-allocated.
// @note May not be called on a packet queue.
pub fn pbuf_dechain(p: *pbuf) ?*pbuf {
    var q: ?*pbuf = undefined;
    var tail_gone: u8 = 1;
    // tail
    q = p.next;
    // pbuf has successor in chain?
    if (q != null) {
        // assert tot_len invariant: (p->tot_len == p->len + (p->next? p->next->tot_len: 0)
        arch_z.LWIP_ASSERT("p->tot_len == p->len + q->tot_len", q.?.tot_len == p.tot_len - p.len, @src());
        // enforce invariant if assertion is disabled
        q.?.tot_len = p.tot_len - p.len;
        // decouple pbuf from remainder
        p.next = null;
        // total length of pbuf p is its own length only
        p.tot_len = p.len;
        // q is no longer referenced by p, free it
        tail_gone = pbuf_free(q);
        if (tail_gone > 0) {}
        // return remaining tail or NULL if deallocated
    }
    // assert tot_len invariant: (p->tot_len == p->len + (p->next? p->next->tot_len: 0)
    arch_z.LWIP_ASSERT("p->tot_len == p->len", p.tot_len == p.len, @src());
    return if (tail_gone > 0) null else q;
}

// Create PBUF_RAM copies of pbufs.
//
// Used to queue packets on behalf of the lwIP stack, such as
// ARP based queueing.
//
// @note You MUST explicitly use p = pbuf_take(p);
//
// @note Only one packet is copied, no packet queue!
//
// @param p_to pbuf destination of the copy
// @param p_from pbuf source of the copy
//
// @return ERR_OK if pbuf was copied
//         ERR_ARG if one of the pbufs is NULL or p_to is not big
//                 enough to hold p_from
pub fn pbuf_copy(p_to_: ?*pbuf, p_from_: ?*const pbuf) err_t {
    var p_to = p_to_;
    var p_from = p_from_;
    var offset_to: u16 = 0;
    var offset_from: u16 = 0;
    var len: u16 = undefined;

    // is the target big enough to hold the source?
    if (arch_z.LWIP_ERROR("pbuf_copy: target not big enough to hold source", ((p_to != null) and
        (p_from != null) and (p_to.?.tot_len >= p_from.?.tot_len)), @src())) return err_z.ERR_ARG;

    // iterate through pbuf chain
    while (true) {
        // copy one part of the original chain
        if ((p_to.?.len - offset_to) >= (p_from.?.len - offset_from)) {
            // complete current p_from fits into current p_to
            len = p_from.?.len - offset_from;
        } else {
            // current p_from does not fit into current p_to
            len = p_to.?.len - offset_to;
        }
        arch_z.MEMCPY(p_to.?.payload + offset_to, p_from.?.payload + offset_from, len);
        offset_to += len;
        offset_from += len;
        arch_z.LWIP_ASSERT("offset_to <= p_to->len", offset_to <= p_to.?.len, @src());
        arch_z.LWIP_ASSERT("offset_from <= p_from->len", offset_from <= p_from.?.len, @src());
        if (offset_from >= p_from.?.len) {
            // on to next p_from (if any)
            offset_from = 0;
            p_from = p_from.?.next;
        }
        if (offset_to == p_to.?.len) {
            // on to next p_to (if any)
            offset_to = 0;
            p_to = p_to.?.next;
            if (arch_z.LWIP_ERROR("p_to != NULL", (p_to != null) or (p_from == null), @src())) return err_z.ERR_ARG;
        }

        if ((p_from != null) and (p_from.?.len == p_from.?.tot_len)) {
            // don't copy more than one packet!
            if (arch_z.LWIP_ERROR("pbuf_copy() does not allow packet queues!", (p_from.?.next == null), @src())) return err_z.ERR_VAL;
        }
        if ((p_to != null) and (p_to.?.len == p_to.?.tot_len)) {
            // don't copy more than one packet!
            if (arch_z.LWIP_ERROR("pbuf_copy() does not allow packet queues!", (p_to.?.next == null), @src())) return err_z.ERR_VAL;
        }
        if (p_from == null) break;
    }
    return err_z.ERR_OK;
}

// Copy (part of) the contents of a packet buffer
// to an application supplied buffer.
//
// @param buf the pbuf from which to copy data
// @param dataptr the application supplied buffer
// @param len length of data to copy (dataptr must be big enough). No more
// than buf->tot_len will be copied, irrespective of len
// @param offset offset into the packet buffer from where to begin copying len bytes
// @return the number of bytes copied, or 0 on failure
pub fn pbuf_copy_partial(buf: ?*const pbuf, dataptr: ?[*]u8, len_: u16, offset_: u16) u16 {
    var len = len_;
    var offset = offset_;
    var left: u16 = undefined;
    var buf_copy_len: u16 = undefined;
    var copied_total: u16 = 0;

    if (arch_z.LWIP_ERROR("pbuf_copy_partial: invalid buf", (buf != null), @src())) return 0;
    if (arch_z.LWIP_ERROR("pbuf_copy_partial: invalid dataptr", (dataptr != null), @src())) return 0;

    left = 0;

    if ((buf == null) or (dataptr == null)) {
        return 0;
    }

    // Note some systems use byte copy if dataptr or one of the pbuf payload pointers are unaligned.
    var p = buf;
    while (len != 0 and p != null) : (p = p.?.next) {
        if ((offset != 0) and (offset >= p.?.len)) {
            // don't copy from this buffer -> on to the next
            offset -= p.?.len;
        } else {
            // copy from this buffer. maybe only partially.
            buf_copy_len = p.?.len - offset;
            if (buf_copy_len > len) {
                buf_copy_len = len;
            }
            // copy the necessary parts of the buffer
            arch_z.MEMCPY(dataptr.? + left, p.?.payload + offset, buf_copy_len);
            copied_total += buf_copy_len;
            left += buf_copy_len;
            len -= buf_copy_len;
            offset = 0;
        }
    }
    return copied_total;
}

// Get part of a pbuf's payload as contiguous memory. The returned memory is
// either a pointer into the pbuf's payload or, if split over multiple pbufs,
// a copy into the user-supplied buffer.
//
// @param p the pbuf from which to copy data
// @param buffer the application supplied buffer
// @param bufsize size of the application supplied buffer
// @param len length of data to copy (dataptr must be big enough). No more
// than buf->tot_len will be copied, irrespective of len
// @param offset offset into the packet buffer from where to begin copying len bytes
// @return the number of bytes copied, or 0 on failure
pub fn pbuf_get_contiguous(p: ?*const pbuf, buffer: ?[*]u8, bufsize: usize, len: u16, offset_: u16) ?[*]u8 {
    var offset = offset_;

    if (arch_z.LWIP_ERROR("pbuf_get_contiguous: invalid buf", (p != null), @src())) return null;
    if (arch_z.LWIP_ERROR("pbuf_get_contiguous: invalid dataptr", (buffer != null), @src())) return null;
    if (arch_z.LWIP_ERROR("pbuf_get_contiguous: invalid dataptr", (bufsize >= len), @src())) return null;

    var q = p;
    while (q != null) : (q = q.?.next) {
        if ((offset != 0) and (offset >= q.?.len)) {
            // don't copy from this buffer -> on to the next
            offset -= q.?.len;
        } else {
            if (q.?.len >= (@as(u32, offset) + len)) {
                // all data in this pbuf, return zero-copy
                return q.?.payload + offset;
            }
            // need to copy
            if (pbuf_copy_partial(q, buffer, len, offset) != len) {
                // copying failed: pbuf is too short
                return null;
            }
            return buffer;
        }
    }
    // pbuf is too short (offset does not fit in)
    return null;
}

// Actual implementation of pbuf_skip() but returning const pointer...
fn pbuf_skip_const(in: ?*const pbuf, in_offset: u16, out_offset: ?*u16) ?*const pbuf {
    var offset_left = in_offset;
    var q = in;

    // get the correct pbuf
    while ((q != null) and (q.?.len <= offset_left)) {
        offset_left -= q.?.len;
        q = q.?.next;
    }
    if (out_offset != null) {
        out_offset.?.* = offset_left;
    }
    return q;
}

// Skip a number of bytes at the start of a pbuf
//
// @param in input pbuf
// @param in_offset offset to skip
// @param out_offset resulting offset in the returned pbuf
// @return the pbuf in the queue where the offset is
pub fn pbuf_skip(in: ?*pbuf, in_offset: u16, out_offset: ?*u16) ?*pbuf {
    const out = pbuf_skip_const(in, in_offset, out_offset);
    return @constCast(out);
}

// Copy application supplied data into a pbuf.
// This function can only be used to copy the equivalent of buf->tot_len data.
//
// @param buf pbuf to fill with data
// @param dataptr application supplied data buffer
// @param len length of the application supplied data buffer
//
// @return ERR_OK if successful, ERR_MEM if the pbuf is not big enough
pub fn pbuf_take(buf: ?*pbuf, dataptr: ?[*]const u8, len: u16) err_t {
    var buf_copy_len: u16 = undefined;
    var total_copy_len = len;
    var copied_total: u16 = 0;

    if (arch_z.LWIP_ERROR("pbuf_take: invalid buf", (buf != null), @src())) return err_z.ERR_ARG;
    if (arch_z.LWIP_ERROR("pbuf_take: invalid dataptr", (dataptr != null), @src())) return err_z.ERR_ARG;
    if (arch_z.LWIP_ERROR("pbuf_take: buf not large enough", (buf.?.tot_len >= len), @src())) return err_z.ERR_MEM;

    if ((buf == null) or (dataptr == null) or (buf.?.tot_len < len)) {
        return err_z.ERR_ARG;
    }

    // Note some systems use byte copy if dataptr or one of the pbuf payload pointers are unaligned.
    var p = buf;
    while (total_copy_len != 0) : (p = p.?.next) {
        arch_z.LWIP_ASSERT("pbuf_take: invalid pbuf", p != null, @src());
        buf_copy_len = total_copy_len;
        if (buf_copy_len > p.?.len) {
            // this pbuf cannot hold all remaining data
            buf_copy_len = p.?.len;
        }
        // copy the necessary parts of the buffer
        arch_z.MEMCPY(p.?.payload, dataptr.? + copied_total, buf_copy_len);
        total_copy_len -= buf_copy_len;
        copied_total += buf_copy_len;
    }
    arch_z.LWIP_ASSERT("did not copy all data", total_copy_len == 0 and copied_total == len, @src());
    return err_z.ERR_OK;
}

// Same as pbuf_take() but puts data at an offset
//
// @param buf pbuf to fill with data
// @param dataptr application supplied data buffer
// @param len length of the application supplied data buffer
// @param offset offset in pbuf where to copy dataptr to
//
// @return ERR_OK if successful, ERR_MEM if the pbuf is not big enough
pub fn pbuf_take_at(buf: ?*pbuf, dataptr: [*]const u8, len: u16, offset: u16) err_t {
    var target_offset: u16 = undefined;
    const q = pbuf_skip(buf, offset, &target_offset);

    // return requested data if pbuf is OK
    if ((q != null) and (q.?.tot_len >= @as(u32, target_offset) + len)) {
        var remaining_len = len;
        var src_ptr = dataptr;
        // copy the part that goes into the first pbuf
        const first_copy_len: u16 = @min(q.?.len - target_offset, len);
        arch_z.MEMCPY(q.?.payload + target_offset, dataptr, first_copy_len);
        remaining_len -= first_copy_len;
        src_ptr += first_copy_len;
        if (remaining_len > 0) {
            return pbuf_take(q.?.next, src_ptr, remaining_len);
        }
        return err_z.ERR_OK;
    }
    return err_z.ERR_MEM;
}

// Creates a single pbuf out of a queue of pbufs.
//
// @remark: Either the source pbuf 'p' is freed by this function or the original
//          pbuf 'p' is returned, therefore the caller has to check the result!
//
// @param p the source pbuf
// @param layer pbuf_layer of the new pbuf
//
// @return a new, single pbuf (p->next is NULL)
//         or the old pbuf if allocation fails
pub fn pbuf_coalesce(p: *pbuf, layer: pbuf_layer) *pbuf {
    var q: ?*pbuf = undefined;
    var err: err_t = undefined;
    if (p.next == null) {
        return p;
    }
    q = pbuf_alloc(layer, p.tot_len, PBUF_RAM);
    if (q == null) {
        // @todo: what do we do now?
        return p;
    }
    err = pbuf_copy(q, p);
    arch_z.LWIP_ASSERT("pbuf_copy failed", err == err_z.ERR_OK, @src());
    _ = pbuf_free(p);
    return q.?;
}

// Get one byte from the specified position in a pbuf
// WARNING: returns zero for offset >= p->tot_len
//
// @param p pbuf to parse
// @param offset offset into p of the byte to return
// @return byte at an offset into p OR ZERO IF 'offset' >= p->tot_len
pub fn pbuf_get_at(p: ?*const pbuf, offset: u16) u8 {
    const ret = pbuf_try_get_at(p, offset);
    if (ret >= 0) {
        return @intCast(ret);
    }
    return 0;
}

// Get one byte from the specified position in a pbuf
//
// @param p pbuf to parse
// @param offset offset into p of the byte to return
// @return byte at an offset into p [0..0xFF] OR negative if 'offset' >= p->tot_len
pub fn pbuf_try_get_at(p: ?*const pbuf, offset: u16) i32 {
    var q_idx: u16 = undefined;
    const q = pbuf_skip_const(p, offset, &q_idx);

    // return requested data if pbuf is OK
    if ((q != null) and (q.?.len > q_idx)) {
        return q.?.payload[q_idx];
    }
    return -1;
}

// Put one byte to the specified position in a pbuf
// WARNING: silently ignores offset >= p->tot_len
//
// @param p pbuf to fill
// @param offset offset into p of the byte to write
// @param data byte to write at an offset into p
pub fn pbuf_put_at(p: ?*pbuf, offset: u16, data: u8) void {
    var q_idx: u16 = undefined;
    const q = pbuf_skip(p, offset, &q_idx);

    // write requested data if pbuf is OK
    if ((q != null) and (q.?.len > q_idx)) {
        q.?.payload[q_idx] = data;
    }
}

// Compare pbuf contents at specified offset with memory s2, both of length n
//
// @param p pbuf to compare
// @param offset offset into p at which to start comparing
// @param s2 buffer to compare
// @param n length of buffer to compare
// @return zero if equal, nonzero otherwise
//         (0xffff if p is too short, diffoffset+1 otherwise)
pub fn pbuf_memcmp(p: *const pbuf, offset: u16, s2: [*]const u8, n: u16) u16 {
    var start = offset;
    var q: ?*const pbuf = p;
    var i: u16 = undefined;

    // pbuf long enough to perform check?
    if (p.tot_len < (@as(u32, offset) + n)) {
        return 0xffff;
    }

    // get the correct pbuf from chain. We know it succeeds because of p->tot_len check above.
    while ((q != null) and (q.?.len <= start)) {
        start -= q.?.len;
        q = q.?.next;
    }

    // return requested data if pbuf is OK
    i = 0;
    while (i < n) : (i += 1) {
        // We know pbuf_get_at() succeeds because of p->tot_len check above.
        const a: u8 = pbuf_get_at(q, start +% i);
        const b: u8 = s2[i];
        if (a != b) {
            return i + 1;
        }
    }
    return 0;
}

// Find occurrence of mem (with length mem_len) in pbuf p, starting at offset
// start_offset.
//
// @param p pbuf to search, maximum length is 0xFFFE since 0xFFFF is used as
//        return value 'not found'
// @param mem search for the contents of this buffer
// @param mem_len length of 'mem'
// @param start_offset offset into p at which to start searching
// @return 0xFFFF if substr was not found in p or the index where it was found
pub fn pbuf_memfind(p: *const pbuf, mem: [*]const u8, mem_len: u16, start_offset: u16) u16 {
    var i: u16 = undefined;
    const max: u16 = p.tot_len -% mem_len;
    if (p.tot_len >= @as(u32, mem_len) + start_offset) {
        i = start_offset;
        while (i <= max) : (i +%= 1) {
            const plus: u16 = pbuf_memcmp(p, i, mem, mem_len);
            if (plus == 0) {
                return i;
            }
        }
    }
    return 0xFFFF;
}

// Find occurrence of substr with length substr_len in pbuf p, start at offset
// start_offset
// WARNING: in contrast to strstr(), this one does not stop at the first \0 in
// the pbuf/source string!
//
// @param p pbuf to search, maximum length is 0xFFFE since 0xFFFF is used as
//        return value 'not found'
// @param substr string to search for in p, maximum length is 0xFFFE
// @return 0xFFFF if substr was not found in p or the index where it was found
pub fn pbuf_strstr(p: *const pbuf, substr: ?[*:0]const u8) u16 {
    var substr_len: usize = undefined;
    if ((substr == null) or (substr.?[0] == 0) or (p.tot_len == 0xFFFF)) {
        return 0xFFFF;
    }
    substr_len = arch_z.strlen(substr.?);
    if (substr_len >= 0xFFFF) {
        return 0xFFFF;
    }
    return pbuf_memfind(p, substr.?, @intCast(substr_len), 0);
}
