// Dynamic memory manager
//
// This is a lightweight replacement for the standard C library malloc().
const opt_z = @import("../opt.zig");
const arch_z = @import("../arch.zig");
const err_z = @import("../err.zig");

// MEM_SIZE would have to be aligned, but using 64000 here instead of
// 65535 leaves some room for alignment...
pub const mem_size_t = u32;

// The heap is made up as a list of structs of this type.
// This does not have to be aligned since for getting its size,
// we only use the macro SIZEOF_STRUCT_MEM, which automatically aligns.
const mem = extern struct {
    // index (-> ram[next]) of the next struct
    next: mem_size_t,
    // index (-> ram[prev]) of the previous struct
    prev: mem_size_t,
    // 1: this area is used; 0: this area is unused
    used: u8,
};

// All allocated blocks will be MIN_SIZE bytes big, at least!
// MIN_SIZE can be overridden to suit your needs. Smaller values save space,
// larger values could prevent too small blocks to fragment the RAM too much.
const MIN_SIZE = 12;
// some alignment macros: we define them here for better source code layout
const MIN_SIZE_ALIGNED: mem_size_t = arch_z.LWIP_MEM_ALIGN_SIZE(MIN_SIZE);
const SIZEOF_STRUCT_MEM: mem_size_t = arch_z.LWIP_MEM_ALIGN_SIZE(@sizeOf(mem));
const MEM_SIZE_ALIGNED: mem_size_t = arch_z.LWIP_MEM_ALIGN_SIZE(opt_z.MEM_SIZE);

var ram_heap: [MEM_SIZE_ALIGNED + (2 * SIZEOF_STRUCT_MEM) + opt_z.MEM_ALIGNMENT - 1]u8 align(opt_z.MEM_ALIGNMENT) = undefined;

// pointer to the heap (ram_heap): for alignment, ram is now a pointer instead of an array
var ram: [*]u8 = undefined;
// the last entry, always unused!
var ram_end: *mem = undefined;
// pointer to the lowest free block, this is used for faster search
var lfree: *mem = undefined;

fn mem_at(ptr: mem_size_t) *mem {
    return @ptrCast(@alignCast(&ram[ptr]));
}

fn mem_of(m: *mem) usize {
    return @intFromPtr(m);
}

// "Plug holes" by combining adjacent empty struct mems.
// After this function is through, there should not exist
// one empty struct mem pointing to another empty struct mem.
//
// @param mem this points to a struct mem which just has been freed
// @internal this function is only called by mem_free() and mem_trim()
//
// This assumes access to the heap is protected by the calling function
// already.
fn plug_holes(mem_: *mem) void {
    var nmem: *mem = undefined;
    var pmem: *mem = undefined;

    arch_z.LWIP_ASSERT("plug_holes: mem >= ram", mem_of(mem_) >= @intFromPtr(ram), @src());
    arch_z.LWIP_ASSERT("plug_holes: mem < ram_end", mem_of(mem_) < mem_of(ram_end), @src());
    arch_z.LWIP_ASSERT("plug_holes: mem->used == 0", mem_.used == 0, @src());

    // plug hole forward
    arch_z.LWIP_ASSERT("plug_holes: mem->next <= MEM_SIZE_ALIGNED", mem_.next <= MEM_SIZE_ALIGNED, @src());

    nmem = mem_at(mem_.next);
    if (mem_ != nmem and nmem.used == 0 and nmem != ram_end) {
        // if mem->next is unused and not end of ram, combine mem and mem->next
        if (lfree == nmem) {
            lfree = mem_;
        }
        mem_.next = nmem.next;
        mem_at(nmem.next).prev = @intCast(mem_of(mem_) - @intFromPtr(ram));
    }

    // plug hole backward
    pmem = mem_at(mem_.prev);
    if (pmem != mem_ and pmem.used == 0) {
        // if mem->prev is unused, combine mem and mem->prev
        if (lfree == mem_) {
            lfree = pmem;
        }
        pmem.next = mem_.next;
        mem_at(mem_.next).prev = @intCast(mem_of(pmem) - @intFromPtr(ram));
    }
}

// Zero the heap and initialize start, end and lowest-free
pub fn mem_init() void {
    var mem_: *mem = undefined;

    arch_z.LWIP_ASSERT("Sanity check alignment", (SIZEOF_STRUCT_MEM & (opt_z.MEM_ALIGNMENT - 1)) == 0, @src());

    // align the heap
    ram = arch_z.LWIP_MEM_ALIGN(@as([*]u8, &ram_heap));
    // initialize the start of the heap
    mem_ = @ptrCast(@alignCast(ram));
    mem_.next = MEM_SIZE_ALIGNED;
    mem_.prev = 0;
    mem_.used = 0;
    // initialize the end of the heap
    ram_end = mem_at(MEM_SIZE_ALIGNED);
    ram_end.used = 1;
    ram_end.next = MEM_SIZE_ALIGNED;
    ram_end.prev = MEM_SIZE_ALIGNED;

    // initialize the lowest-free pointer to the start of the heap
    lfree = @ptrCast(@alignCast(ram));
}

// Put a struct mem back on the heap
//
// @param rmem is the data portion of a struct mem as returned by a previous
//             call to mem_malloc()
pub fn mem_free(rmem: ?*anyopaque) void {
    var mem_: *mem = undefined;

    if (rmem == null) {
        return;
    }
    const addr = @intFromPtr(rmem.?);
    arch_z.LWIP_ASSERT("mem_free: sanity check alignment", (addr & (opt_z.MEM_ALIGNMENT - 1)) == 0, @src());

    arch_z.LWIP_ASSERT("mem_free: legal memory", addr >= @intFromPtr(ram) and
        addr < mem_of(ram_end), @src());

    if (addr < @intFromPtr(ram) or addr >= mem_of(ram_end)) {
        // protect mem stats from concurrent access
        return;
    }
    // protect the heap from concurrent access
    // Get the corresponding struct mem ...
    // cast through void* to get rid of alignment warnings
    mem_ = @ptrFromInt(addr - SIZEOF_STRUCT_MEM);
    // ... which has to be in a used state ...
    arch_z.LWIP_ASSERT("mem_free: mem->used", mem_.used != 0, @src());
    // ... and is now unused.
    mem_.used = 0;

    if (mem_of(mem_) < mem_of(lfree)) {
        // the newly freed struct is now the lowest
        lfree = mem_;
    }

    // finally, see if prev or next are free also
    plug_holes(mem_);
}

// Shrink memory returned by mem_malloc().
//
// @param rmem pointer to memory allocated by mem_malloc the is to be shrinked
// @param newsize required size after shrinking (needs to be smaller than or
//                equal to the previous size)
// @return for compatibility reasons: is always == rmem, at the moment
//         or NULL if newsize is > old size, in which case rmem is NOT touched
//         or freed!
pub fn mem_trim(rmem: *anyopaque, newsize_: mem_size_t) ?*anyopaque {
    var newsize = newsize_;
    var size: mem_size_t = undefined;
    var ptr: mem_size_t = undefined;
    var ptr2: mem_size_t = undefined;
    var mem_: *mem = undefined;
    var mem2: *mem = undefined;
    // use the FREE_PROTECT here: it protects with sem OR SYS_ARCH_PROTECT

    // Expand the size of the allocated memory region so that we can
    // adjust for alignment.
    newsize = @intCast(arch_z.LWIP_MEM_ALIGN_SIZE(newsize));

    if (newsize < MIN_SIZE_ALIGNED) {
        // every data block must be at least MIN_SIZE_ALIGNED long
        newsize = MIN_SIZE_ALIGNED;
    }

    if (newsize > MEM_SIZE_ALIGNED) {
        return null;
    }

    const addr = @intFromPtr(rmem);
    arch_z.LWIP_ASSERT("mem_trim: legal memory", addr >= @intFromPtr(ram) and
        addr < mem_of(ram_end), @src());

    if (addr < @intFromPtr(ram) or addr >= mem_of(ram_end)) {
        // protect mem stats from concurrent access
        return rmem;
    }
    // Get the corresponding struct mem ...
    // cast through void* to get rid of alignment warnings
    mem_ = @ptrFromInt(addr - SIZEOF_STRUCT_MEM);
    // ... and its offset pointer
    ptr = @intCast(mem_of(mem_) - @intFromPtr(ram));

    size = mem_.next - ptr - SIZEOF_STRUCT_MEM;
    arch_z.LWIP_ASSERT("mem_trim can only shrink memory", newsize <= size, @src());
    if (newsize > size) {
        // not supported
        return null;
    }
    if (newsize == size) {
        // No change in size, simply return
        return rmem;
    }

    // protect the heap from concurrent access

    mem2 = mem_at(mem_.next);
    if (mem2.used == 0) {
        // The next struct is unused, we can simply move it at little
        var next: mem_size_t = undefined;
        // remember the old next pointer
        next = mem2.next;
        // create new struct mem which is moved directly after the shrinked mem
        ptr2 = ptr + SIZEOF_STRUCT_MEM + newsize;
        if (lfree == mem2) {
            lfree = mem_at(ptr2);
        }
        mem2 = mem_at(ptr2);
        mem2.used = 0;
        // restore the next pointer
        mem2.next = next;
        // link it back to mem
        mem2.prev = ptr;
        // link mem to it
        mem_.next = ptr2;
        // last thing to restore linked list: as we have moved mem2,
        // let 'mem2->next->prev' point to mem2 again. but only if mem2->next is not
        // the end of the heap
        if (mem2.next != MEM_SIZE_ALIGNED) {
            mem_at(mem2.next).prev = ptr2;
        }
        // no need to plug holes, we've already done that
    } else if (newsize + SIZEOF_STRUCT_MEM + MIN_SIZE_ALIGNED <= size) {
        // Next struct is used but there's room for another struct mem with
        // at least MIN_SIZE_ALIGNED of data.
        // Old size ('size') must be big enough to contain at least 'newsize' plus a struct mem
        // ('SIZEOF_STRUCT_MEM') with some data ('MIN_SIZE_ALIGNED').
        // @todo we could leave out MIN_SIZE_ALIGNED. We would create an empty
        //       region that couldn't hold data, but when mem->next gets freed,
        //       the 2 regions would be combined, resulting in more free memory
        ptr2 = ptr + SIZEOF_STRUCT_MEM + newsize;
        mem2 = mem_at(ptr2);
        if (mem_of(mem2) < mem_of(lfree)) {
            lfree = mem2;
        }
        mem2.used = 0;
        mem2.next = mem_.next;
        mem2.prev = ptr;
        mem_.next = ptr2;
        if (mem2.next != MEM_SIZE_ALIGNED) {
            mem_at(mem2.next).prev = ptr2;
        }
        // the original mem->next is used, so no need to plug holes!
    }
    // else {
    //   next struct mem is used but size between mem and mem2 is not big enough
    //   to create another struct mem
    //   -> don't do anyhting.
    //   -> the remaining space stays unused since it is too small
    // }
    return rmem;
}

// Allocate a block of memory with a minimum of 'size' bytes.
//
// @param size is the minimum size of the requested block in bytes.
// @return pointer to allocated memory or NULL if no free memory was found.
//
// Note that the returned value will always be aligned (as defined by MEM_ALIGNMENT).
pub fn mem_malloc(size_: mem_size_t) ?*anyopaque {
    var size = size_;
    var ptr: mem_size_t = undefined;
    var ptr2: mem_size_t = undefined;
    var mem_: *mem = undefined;
    var mem2: *mem = undefined;

    if (size == 0) {
        return null;
    }

    // Expand the size of the allocated memory region so that we can
    // adjust for alignment.
    size = @intCast(arch_z.LWIP_MEM_ALIGN_SIZE(size));

    if (size < MIN_SIZE_ALIGNED) {
        // every data block must be at least MIN_SIZE_ALIGNED long
        size = MIN_SIZE_ALIGNED;
    }

    if (size > MEM_SIZE_ALIGNED) {
        return null;
    }

    // protect the heap from concurrent access

    // Scan through the heap searching for a free block that is big enough,
    // beginning with the lowest free block.
    ptr = @intCast(mem_of(lfree) - @intFromPtr(ram));
    while (ptr < MEM_SIZE_ALIGNED - size) : (ptr = mem_at(ptr).next) {
        mem_ = mem_at(ptr);

        if ((mem_.used == 0) and
            (mem_.next - (ptr + SIZEOF_STRUCT_MEM)) >= size)
        {
            // mem is not used and at least perfect fit is possible:
            // mem->next - (ptr + SIZEOF_STRUCT_MEM) gives us the 'user data size' of mem

            if (mem_.next - (ptr + SIZEOF_STRUCT_MEM) >= (size + SIZEOF_STRUCT_MEM + MIN_SIZE_ALIGNED)) {
                // (in addition to the above, we test if another struct mem (SIZEOF_STRUCT_MEM) containing
                // at least MIN_SIZE_ALIGNED of data also fits in the 'user data space' of 'mem')
                // -> split large block, create empty remainder,
                // remainder must be large enough to contain MIN_SIZE_ALIGNED data: if
                // mem->next - (ptr + (2*SIZEOF_STRUCT_MEM)) == size,
                // struct mem would fit in but no data between mem2 and mem2->next
                // @todo we could leave out MIN_SIZE_ALIGNED. We would create an empty
                //       region that couldn't hold data, but when mem->next gets freed,
                //       the 2 regions would be combined, resulting in more free memory
                ptr2 = ptr + SIZEOF_STRUCT_MEM + size;
                // create mem2 struct
                mem2 = mem_at(ptr2);
                mem2.used = 0;
                mem2.next = mem_.next;
                mem2.prev = ptr;
                // and insert it between mem and mem->next
                mem_.next = ptr2;
                mem_.used = 1;

                if (mem2.next != MEM_SIZE_ALIGNED) {
                    mem_at(mem2.next).prev = ptr2;
                }
            } else {
                // (a mem2 struct does no fit into the user data space of mem and mem->next will always
                // be used at this point: if not we have 2 unused structs in a row, plug_holes should have
                // take care of this).
                // -> near fit or exact fit: do not split, no mem2 creation
                // also can't move mem->next directly behind mem, since mem->next
                // will always be used at this point!
                mem_.used = 1;
            }
            if (mem_ == lfree) {
                var cur = lfree;
                // Find next free block after mem and update lowest free pointer
                while (cur.used != 0 and cur != ram_end) {
                    cur = mem_at(cur.next);
                }
                lfree = cur;
                arch_z.LWIP_ASSERT("mem_malloc: !lfree->used", ((lfree == ram_end) or (lfree.used == 0)), @src());
            }
            arch_z.LWIP_ASSERT("mem_malloc: allocated memory not above ram_end.", mem_of(mem_) + SIZEOF_STRUCT_MEM + size <= mem_of(ram_end), @src());
            arch_z.LWIP_ASSERT("mem_malloc: allocated memory properly aligned.", (mem_of(mem_) + SIZEOF_STRUCT_MEM) % opt_z.MEM_ALIGNMENT == 0, @src());
            arch_z.LWIP_ASSERT("mem_malloc: sanity check alignment", (mem_of(mem_) & (opt_z.MEM_ALIGNMENT - 1)) == 0, @src());

            return @as([*]u8, @ptrCast(mem_)) + SIZEOF_STRUCT_MEM;
        }
    }
    return null;
}

// Contiguously allocates enough space for count objects that are size bytes
// of memory each and returns a pointer to the allocated memory.
//
// The allocated memory is filled with bytes of value zero.
//
// @param count number of objects to allocate
// @param size size of the objects to allocate
// @return pointer to allocated memory / NULL pointer if there is an error
pub fn mem_calloc(count: mem_size_t, size: mem_size_t) ?*anyopaque {
    // allocate 'count' objects of size 'size'
    const p = mem_malloc(count * size);
    if (p != null) {
        // zero the memory
        arch_z.memset(p.?, 0, @as(usize, count) * @as(usize, size));
    }
    return p;
}
