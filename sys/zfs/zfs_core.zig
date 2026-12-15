const std = @import("std");
const platform = @import("../common/fscommon.zig").platform;

pub const Error = platform.Error;

// SYSTEM INTERFACE

// Sector source of a volume, as fat.Device; lba counts from the disk start
pub const Device = struct {
    ctx: *const anyopaque,
    read: *const fn (ctx: *const anyopaque, lba: u64, count: usize, buf: []u8) Error!void,
    write: *const fn (ctx: *const anyopaque, lba: u64, count: usize, data: []const u8) Error!void,
    // Cache flush: makes all writes so far durable. Null when writes are
    // ordered and durable on return.
    flush: ?*const fn (ctx: *const anyopaque) Error!void = null,
};

// Sector I/O with u64 counts (usize is 32 bits on x86)
pub fn devRead(dev: Device, lba: u64, count: u64, buf: []u8) Error!void {
    return dev.read(dev.ctx, lba, @intCast(count), buf);
}

pub fn devWrite(dev: Device, lba: u64, count: u64, data: []const u8) Error!void {
    return dev.write(dev.ctx, lba, @intCast(count), data);
}

pub fn devFlush(dev: Device) Error!void {
    if (dev.flush) |f| try f(dev.ctx);
}

// Seconds since 1970 for an uberblock, from the kernel clock (1980 if unset)
pub fn unixTime() u64 {
    const t = platform.clock.now() orelse return 315532800;
    // Days from civil (Howard Hinnant), March-based years:
    const y: i64 = @as(i64, t.year) - @intFromBool(t.month <= 2);
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const m: i64 = t.month;
    const doy = @divFloor(153 * (if (m > 2) m - 3 else m + 9) + 2, 5) + t.day - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    const days = era * 146097 + doe - 719468;
    return @intCast(days * 86400 + @as(i64, t.hour) * 3600 + @as(i64, t.minute) * 60 + t.second);
}

// Static block buffers: blocks of up to 128 KB are too big for a kernel
// or program stack (no guard page below it).
// One per role, as no function needs a buffer its caller still uses.
pub const max_block = 128 * 1024;
// tree.readBlock: the bytes on disk
pub var raw_buf: [max_block]u8 align(8) = undefined;
// tree.readObjectBlock: indirect blocks
pub var ind_buf: [max_block]u8 align(8) = undefined;
// The block a caller reads: ZAP, dnodes, and file data
pub var block_buf: [max_block]u8 align(8) = undefined;
// Commit: the MOS root while block_buf holds a dnode block
pub var mos_buf: [max_block]u8 align(8) = undefined;
// Private to one module each, so they never overwrite what a caller holds.
// zfs_alloc: space map blocks and the dnodes it looks up
pub var sm_buf: [max_block]u8 align(8) = undefined;
// zfs_cow: the indirect block or object set being rewritten
pub var cow_buf: [max_block]u8 align(8) = undefined;
// zfs_write: a block as it goes to disk, compressed
pub var zle_buf: [max_block]u8 align(8) = undefined;

// Date and time from seconds since 1970 (UTC, as ZFS stores them)
pub fn dateTime(secs: u64) platform.DateTime {
    if (secs == 0) return platform.no_date;
    const days: i64 = @intCast(secs / 86400);
    const rem = secs % 86400;
    // Civil from days (Howard Hinnant), March-based years:
    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const day = doy - @divFloor(153 * mp + 2, 5) + 1;
    const month = if (mp < 10) mp + 3 else mp - 9;
    const year = yoe + era * 400 + @intFromBool(month <= 2);
    return .{
        .year = @intCast(std.math.clamp(year, 0, 65535)),
        .month = @intCast(month),
        .day = @intCast(day),
        .hour = @intCast(rem / 3600),
        .minute = @intCast(rem / 60 % 60),
        .second = @intCast(rem % 60),
    };
}

// Free space is tracked as extents, one metaslab at a time (zfs_alloc.zig).
// Positions and lengths are 512-byte sectors, counted like a DVA offset:
// from the first allocatable byte of the vdev.
pub const max_extents = 512; // free extents kept for the loaded metaslab
pub const max_pending = 256; // extents allocated (or freed) per txg
pub const no_metaslab: u64 = std.math.maxInt(u64);

pub const Extent = struct {
    start: u64,
    len: u64,
};

/// Space a transaction group added to an object set, as the DSL counts it:
/// allocated bytes (all copies), bytes on disk, and bytes before compression
pub const Delta = struct {
    used: i64 = 0,
    comp: i64 = 0,
    uncomp: i64 = 0,
};

pub const AllocState = struct {
    ready: bool = false, // set up by alloc.init
    vdev_id: u64 = 0, // the top-level vdev, as its DVAs name it
    ashift: u8 = 9, // log2 of the allocation unit
    ms_shift: u8 = 0, // log2 of the metaslab size
    ms_count: u64 = 0,
    ms_array_obj: u64 = 0, // MOS object: space map object of each metaslab
    active: u64 = no_metaslab, // the metaslab free[] describes
    nfree: usize = 0,
    free: [max_extents]Extent = undefined, // sorted by start, none touching
    // Changes of this transaction group, for the space maps at commit
    nallocs: usize = 0,
    allocs: [max_pending]Extent = undefined,
    nfrees: usize = 0, // not reusable before the commit
    frees: [max_pending]Extent = undefined,
    // Commit flush (zfs_commit.zig): entries below these are already in
    // the space maps, never merged into
    flushed_allocs: usize = 0,
    flushed_frees: usize = 0,
    // During the flush, a block born in this transaction group and allocated
    // from allocs[rewrite_from] on is overwritten in place, not copied
    rewriting: bool = false,
    rewrite_from: usize = 0,
    // Sums of written and freed blocks: root dataset (0) and MOS (1);
    // mos selects the one being written now
    delta: [2]Delta = .{ .{}, .{} },
    mos: bool = false,
};

pub const Volume = struct {
    dev: Device,
    start: u64, // first sector of the partition
    total_sectors: u64,
    serial: u32,
    // Raised by storage on a disk change: older handles become invalid.
    // The pool txg is active_uberblock.ub_txg.
    generation: u32 = 0,
    pool_name: [32]u8,
    active_uberblock: Uberblock,
    mos_meta: DnodePhys, // meta-dnode of the MOS (pool metadata)
    fs_meta: DnodePhys, // meta-dnode of the root dataset object set (its files)
    root_obj: u64, // the root directory, in fs_meta
    alloc: AllocState = .{},
    has_snapshots: bool = false, // snapshot blocks must never be freed
    // The dataset ZIL holds records: ZFS would replay them over our changes
    has_intent_log: bool = false,
    // Set by mount: allocator ready, no snapshots, and no intent log
    writable: bool = false,
    // Tree: where the root dataset object set hangs (zfs_cow.zig)
    ds_obj: u64 = 0, // dataset object in the MOS; its bonus holds fs_bp
    dir_obj: u64 = 0, // the dataset DSL directory (the root one), in the MOS
    mos_dir_obj: u64 = 0, // DSL directory of $MOS (0: not found, not counted)
    // Raised on each object set change: directory handles reread their dnode
    tree_gen: u32 = 0,
    free_obj_hint: u64 = 0, // no free dnode below this object number
    // Block of the object set, as the tree has it now
    fs_bp: BlockPointer = std.mem.zeroes(BlockPointer),
    writers: u32 = 0, // files open for writing; the last to close commits
    has_template: bool = false,
    // A file dnode whose attributes (and ACL) new files copy
    template: DnodePhys = undefined,
    allocated: u64 = 0, // bytes in use in the space maps at the last commit

    // The transaction group being built, after the last committed one.
    // New blocks are born in it; the uberblock that commits it carries it.
    pub fn openTxg(self: *const Volume) u64 {
        return self.active_uberblock.ub_txg + 1;
    }
};

// Longest entry name (as zfs_zap.max_name)
pub const max_name = 256;

/// Object dnode to store, by reference
pub const FsRef = struct {
    id: u64,
    dn: *const DnodePhys,
};

pub const File = struct {
    in_use: bool = false,
    size: u64 = 0,
    v: *Volume = undefined,
    dnode: DnodePhys = undefined,
    cursor: u64 = 0,
    object_id: u64 = 0,
    name_len: u16 = 0, // name opened by (last path component), for fstat
    name_buf: [max_name]u8 = undefined,
    writable: bool = false, // opened for writing
    dirty: bool = false, // dnode (and size) changed, not yet in the object set

    pub fn default() File {
        return .{};
    }
};

pub const Dir = struct {
    in_use: bool = false,
    v: *Volume = undefined,
    dnode: DnodePhys = undefined,
    current_zap_cookie: u64 = 0,
    object_id: u64 = 0,
    tree_gen: u32 = 0, // Volume.tree_gen when dnode was read

    pub fn default() Dir {
        return .{};
    }
};

// ON-DISK STRUCTURES

// DVA offsets count from here: after the two front labels (2 x 256 KB)
// and the 3.5 MB boot area
pub const label_start_size: u64 = 4 << 20;

pub const Dva = extern struct {
    vdev_and_asize: u64,
    offset: u64,

    pub fn getAsBytes(self: Dva) u64 {
        return (self.vdev_and_asize & 0xFFFFFF) << 9;
    }
    pub fn getOffsetBytes(self: Dva) u64 {
        return (self.offset & 0x7FFFFFFFFFFFFFFF) << 9;
    }
    // First sector, counted from the vdev (partition) start
    pub fn sector(self: Dva) u64 {
        return (label_start_size + self.getOffsetBytes()) / 512;
    }
    pub fn isEmpty(self: Dva) bool {
        return self.vdev_and_asize == 0 and self.offset == 0;
    }

    // A DVA from sector counts (the on-disk fields count 512-byte sectors)
    pub fn make(vdev_id: u64, asize_sectors: u64, offset_sectors: u64) Dva {
        return .{
            .vdev_and_asize = (vdev_id << 32) | (asize_sectors & 0xFFFFFF),
            .offset = offset_sectors & 0x7FFFFFFFFFFFFFFF,
        };
    }
    pub fn vdevId(self: Dva) u64 {
        return self.vdev_and_asize >> 32;
    }
    pub fn asizeSectors(self: Dva) u64 {
        return self.vdev_and_asize & 0xFFFFFF;
    }
    pub fn offsetSectors(self: Dva) u64 {
        return self.offset & 0x7FFFFFFFFFFFFFFF;
    }
    // A gang block: the DVA names a header that lists the real pieces
    pub fn isGang(self: Dva) bool {
        return self.offset >> 63 != 0;
    }
};

pub const ZioCheckSum = extern struct {
    zc_word: [4]u64,
};

// Values of the blk_prop fields (zio_compress / zio_checksum)
pub const compress_off = 2;
pub const compress_lzjb = 3;
pub const compress_zle = 14;
pub const compress_lz4 = 15;
pub const checksum_off = 2;
pub const checksum_fletcher4 = 7;
pub const checksum_sha256 = 8;

// blkptr_t, 128 bytes
pub const BlockPointer = extern struct {
    blk_dva: [3]Dva, // up to three copies of the block
    blk_prop: u64,
    blk_prop2: u64,
    blk_pad: [2]u64,
    blk_birth: u64,
    blk_fill: u64,
    blk_cksum: ZioCheckSum,

    pub fn getCompressionType(self: BlockPointer) u8 {
        return @intCast((self.blk_prop >> 32) & 0x7F);
    }
    pub fn getChecksumType(self: BlockPointer) u8 {
        return @intCast((self.blk_prop >> 40) & 0xFF);
    }
    // Bytes after decompression
    pub fn logicalSize(self: BlockPointer) usize {
        return @intCast(((self.blk_prop & 0xFFFF) + 1) * 512);
    }
    // Bytes on disk
    pub fn physicalSize(self: BlockPointer) usize {
        return @intCast((((self.blk_prop >> 16) & 0xFFFF) + 1) * 512);
    }
    // Data stored inside the block pointer itself (feature embedded_data)
    pub fn isEmbedded(self: BlockPointer) bool {
        return (self.blk_prop >> 39) & 1 != 0;
    }
    // A block never written: reads as zeros
    pub fn isHole(self: BlockPointer) bool {
        return !self.isEmbedded() and self.blk_dva[0].isEmpty();
    }
    // DMU object type of the block contents
    pub fn getType(self: BlockPointer) u8 {
        return @intCast((self.blk_prop >> 48) & 0xFF);
    }
    // 0 for data, higher for indirect blocks
    pub fn getLevel(self: BlockPointer) u8 {
        return @intCast((self.blk_prop >> 56) & 0x1F);
    }
    // blk_prop of a new block from sizes in bytes (multiples of 512),
    // algorithms, object type, and indirection level.
    // The byte order bit (63) is set: all writes are little-endian.
    pub fn makeProp(lsize: usize, psize: usize, compress: u8, checksum: u8, dmu_type: u8, level: u8) u64 {
        const l: u64 = lsize / 512 - 1;
        const p: u64 = psize / 512 - 1;
        return l | (p << 16) | (@as(u64, compress) << 32) | (@as(u64, checksum) << 40) |
            (@as(u64, dmu_type) << 48) | (@as(u64, level & 0x1F) << 56) | (@as(u64, 1) << 63);
    }
};

// dnode_phys_t, 512 bytes: a 64-byte header, then dn_nblkptr pointers;
// the bonus buffer follows the last one, in unused pointers and dn_tail
pub const DnodePhys = extern struct {
    dn_type: u8,
    dn_indblkshift: u8,
    dn_nlevels: u8, // levels of the block tree (1: no indirect blocks)
    dn_nblkptr: u8,
    dn_bonustype: u8,
    dn_checksum: u8,
    dn_compress: u8,
    dn_flags: u8,
    dn_datablkszsec: u16, // data block size in 512-byte sectors
    dn_bonuslen: u16,
    dn_extra_slots: u8,
    dn_pad2: [3]u8,
    dn_maxblkid: u64,
    dn_used: u64,
    dn_pad3: [4]u64,
    dn_blkptr: [3]BlockPointer, // the first dn_nblkptr are in use
    dn_tail: [64]u8,

    // Bonus buffer: after the block pointers
    pub fn bonus(self: *const DnodePhys) []const u8 {
        const bytes = std.mem.asBytes(self);
        const at = 64 + 128 * @as(usize, @min(self.dn_nblkptr, 3));
        return bytes[at..@min(at + self.dn_bonuslen, bytes.len)];
    }
};

comptime {
    std.debug.assert(@sizeOf(BlockPointer) == 128);
    std.debug.assert(@sizeOf(DnodePhys) == 512);
}

pub const Uberblock = struct {
    ub_magic: u64,
    ub_version: u64,
    ub_txg: u64,
    ub_guid_sum: u64,
    ub_timestamp: u64,
    ub_rootbp: BlockPointer, // the MOS object set
};

// CHECKSUMS

/// SHA-256 as ZFS stores it: the hash as four big-endian words
pub fn zfsSha256(data: []const u8) ZioCheckSum {
    var out_hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &out_hash, .{});
    return ZioCheckSum{
        .zc_word = [4]u64{
            std.mem.readInt(u64, out_hash[0..8], .big),
            std.mem.readInt(u64, out_hash[8..16], .big),
            std.mem.readInt(u64, out_hash[16..24], .big),
            std.mem.readInt(u64, out_hash[24..32], .big),
        },
    };
}

/// Checksum of data (physical bytes) by the bp algorithm; null if unsupported
pub fn blockChecksum(bp: BlockPointer, data: []const u8) ?ZioCheckSum {
    return switch (bp.getChecksumType()) {
        checksum_fletcher4 => fletcher4(data),
        checksum_sha256 => zfsSha256(data),
        else => null,
    };
}

/// True for checksum off; false for an unsupported algorithm
pub fn checksumMatches(bp: BlockPointer, data: []const u8) bool {
    if (bp.getChecksumType() == checksum_off) return true;
    const c = blockChecksum(bp, data) orelse return false;
    return std.mem.eql(u64, &c.zc_word, &bp.blk_cksum.zc_word);
}

pub fn fletcher4(data: []const u8) ZioCheckSum {
    var a: u64 = 0;
    var b: u64 = 0;
    var c: u64 = 0;
    var d: u64 = 0;
    const chunks = data.len / 4;
    var i: usize = 0;
    while (i < chunks) : (i += 1) {
        const word = std.mem.readInt(u32, data[i * 4 ..][0..4], .little);
        a = a +% word;
        b = b +% a;
        c = c +% b;
        d = d +% c;
    }
    return ZioCheckSum{ .zc_word = [4]u64{ a, b, c, d } };
}
