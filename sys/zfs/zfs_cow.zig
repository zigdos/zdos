const std = @import("std");
const core = @import("zfs_core.zig");
const vdev = @import("zfs_vdev.zig");
const tree = @import("zfs_tree.zig");
const alloc = @import("zfs_alloc.zig");
const write = @import("zfs_write.zig");
const acct = @import("zfs_acct.zig");

const Error = core.Error;
const Dnode = core.DnodePhys;
const BlockPointer = core.BlockPointer;

// COPY-ON-WRITE
// A changed block goes to new space, so the pointer to it changes too, up
// through the dnode, object set, dataset (in the MOS), MOS, and uberblock.
//
// Functions here change the given dnodes in memory and write new blocks;
// syncFsObjects and zfs_commit.zig commit them.
// A failure halfway leaves a dnode in an unknown state: work on a copy, and
// wrap a multi-block operation in alloc.mark and alloc.rollbackTo.
//
// One exception to new space: during the commit flush (alloc.beginFlush),
// a block the flush made is overwritten in place, so the flush converges.
//
// Space counters: zfs_acct.zig; per-user space is not updated.

const bp_size = vdev.BLOCK_POINTER_SIZE;
const bp64: u64 = bp_size;
const max_levels = 6; // DN_MAX_LEVELS
const hole = std.mem.zeroes(BlockPointer);

const dnode_flag_used_bytes: u8 = 1; // dn_used in bytes, not sectors
const ds_bp_offset = 128; // ds_bp in dsl_dataset_phys_t (the bonus)
const zil_log_offset = 512 + 16; // zh_log in the header after the meta-dnode

// HELPERS

fn shl(x: u64, n: u32) u64 {
    return if (n >= 64) 0 else x << @as(u6, @intCast(n));
}

fn shr(x: u64, n: u32) u64 {
    return if (n >= 64) 0 else x >> @as(u6, @intCast(n));
}

// Fails unless the block pointers of the dnode can be walked
fn check(dn: *const Dnode) Error!void {
    if (dn.dn_nlevels == 0 or dn.dn_nlevels > max_levels) return error.DeviceError;
    if (dn.dn_nblkptr == 0 or dn.dn_nblkptr > 3) return error.DeviceError;
}

fn dataSize(dn: *const Dnode) Error!usize {
    const size = @as(usize, dn.dn_datablkszsec) * 512;
    if (size == 0 or size > core.max_block) return error.DeviceError;
    return size;
}

// log2 of the block pointers in one indirect block
fn epbsOf(dn: *const Dnode) Error!u32 {
    if (dn.dn_indblkshift < 12 or dn.dn_indblkshift > 17) return error.DeviceError;
    return @as(u32, dn.dn_indblkshift) - 7;
}

// Only after epbsOf accepted the dnode
fn indirectSize(dn: *const Dnode) usize {
    return @as(usize, 1) << @as(u5, @intCast(dn.dn_indblkshift));
}

// Fill of a block of block pointers: the sum over the pointers in use
fn sumFill(image: []const u8) u64 {
    var total: u64 = 0;
    var off: usize = 0;
    while (off + bp_size <= image.len) : (off += bp_size) {
        const word0 = std.mem.readInt(u64, image[off..][0..8], .little);
        const word1 = std.mem.readInt(u64, image[off + 8 ..][0..8], .little);
        if (word0 == 0 and word1 == 0) continue; // a hole
        total += std.mem.readInt(u64, image[off + 88 ..][0..8], .little);
    }
    return total;
}

// Dnodes in use in a block of dnodes.
// A dnode in use has a nonzero type (first byte); a large dnode also takes
// its extra slots (dn_extra_slots, at 12)
pub fn dnodesInUse(image: []const u8) u64 {
    var n: u64 = 0;
    var off: usize = 0;
    while (off < image.len) {
        if (image[off] != 0) {
            n += 1;
            off += 512 * (1 + @as(usize, image[off + 12]));
        } else off += 512;
    }
    return n;
}

// What a block adds to dn_used, in the unit of the dnode; every copy counts
fn usedOf(dn: *const Dnode, bp: BlockPointer) u64 {
    var bytes: u64 = 0;
    for (bp.blk_dva) |d| bytes += d.getAsBytes();
    return if (dn.dn_flags & dnode_flag_used_bytes != 0) bytes else bytes / 512;
}

fn addUsed(dn: *Dnode, bp: BlockPointer) void {
    dn.dn_used +%= usedOf(dn, bp);
}

// A block nothing points to any more: freed at the commit
pub fn release(v: *core.Volume, dn: *Dnode, bp: BlockPointer) Error!void {
    if (bp.isHole()) return;
    try alloc.freeBlock(v, bp);
    dn.dn_used -|= usedOf(dn, bp);
}

// Writes data in place of old (or of a hole) and updates dn_used.
// During the commit flush, a block the flush made is overwritten in place;
// any other gets new space, and old is released.
fn replace(v: *core.Volume, dn: *Dnode, old: BlockPointer, data: []const u8, info: write.BlockInfo) Error!BlockPointer {
    const r = try write.replaceBlock(v, old, data, info);
    if (!r.in_place) {
        addUsed(dn, r.bp);
        if (!old.isHole()) dn.dn_used -|= usedOf(dn, old);
    }
    return r.bp;
}

// OBJECT TREE
// Level 0 is the data (index blkid); block (L, I) points to the level
// L - 1 blocks I * epb .. I * epb + epb - 1. The dnode pointers are
// level nlevels - 1.

// The blocks on the way down to block (level, index): bps[l] is the current
// block of level l (a hole where the tree does not reach)
const Path = struct {
    bps: [max_levels]BlockPointer,
};

// Reads the indirect block bp points to into core.cow_buf; zeros for a hole
fn loadIndirect(v: *core.Volume, bp: BlockPointer, size: usize) Error!void {
    if (bp.isHole()) {
        @memset(core.cow_buf[0..size], 0);
        return;
    }
    if (bp.logicalSize() != size) return error.DeviceError;
    try tree.readBlock(v.dev, v.start, bp, &core.cow_buf);
}

// Fills path for block (level, index); reads into core.cow_buf
fn descend(v: *core.Volume, dn: *const Dnode, level: u32, index: u64, path: *Path) Error!void {
    const top: u32 = @as(u32, dn.dn_nlevels) - 1;
    if (level > top) return error.InvalidArgument;
    const epbs: u32 = if (top > 0) try epbsOf(dn) else 0;
    const epb_mask = shl(1, epbs) - 1;

    const top_index = shr(index, epbs * (top - level));
    if (top_index >= dn.dn_nblkptr) return error.InvalidArgument;
    path.bps[top] = dn.dn_blkptr[@intCast(top_index)];

    var l = top;
    while (l > level) : (l -= 1) {
        const bp = path.bps[l];
        if (bp.isHole()) {
            path.bps[l - 1] = hole;
            continue;
        }
        try loadIndirect(v, bp, indirectSize(dn));
        const entry: usize = @intCast(shr(index, epbs * (l - 1 - level)) & epb_mask);
        path.bps[l - 1] = vdev.parseBlockPointer(core.cow_buf[entry * bp_size ..][0..bp_size]);
    }
}

// After block (level, index) became new_bp, with the old one released:
// rewrites every block above it, up to the dnode. path is from descend.
// Uses core.cow_buf.
fn ascend(v: *core.Volume, dn: *Dnode, level: u32, index: u64, path: *const Path, new_bp: BlockPointer) Error!void {
    const top: u32 = @as(u32, dn.dn_nlevels) - 1;
    const epbs: u32 = if (top > 0) try epbsOf(dn) else 0;
    const epb_mask = shl(1, epbs) - 1;

    var child = new_bp;
    var l = level;
    while (l < top) : (l += 1) {
        const old = path.bps[l + 1];
        const size = indirectSize(dn);
        try loadIndirect(v, old, size);
        const entry: usize = @intCast(shr(index, epbs * (l - level)) & epb_mask);
        vdev.encodeBlockPointer(child, core.cow_buf[entry * bp_size ..][0..bp_size]);

        child = try replace(v, dn, old, core.cow_buf[0..size], .{
            .dmu_type = dn.dn_type,
            .level = @intCast(l + 1),
            .fill = sumFill(core.cow_buf[0..size]),
        });
    }
    const top_index: usize = @intCast(shr(index, epbs * (top - level)));
    dn.dn_blkptr[top_index] = child;
}

// Data blocks the dnode pointers can reach
fn capacity(dn: *const Dnode) Error!u64 {
    if (dn.dn_nlevels == 1) return dn.dn_nblkptr;
    const bits = (try epbsOf(dn)) * (@as(u32, dn.dn_nlevels) - 1);
    if (bits >= 60) return std.math.maxInt(u64);
    return @as(u64, dn.dn_nblkptr) << @as(u6, @intCast(bits));
}

// Adds a level on top: the dnode pointers move into a new indirect block,
// and the first of them points to it
fn increaseLevel(v: *core.Volume, dn: *Dnode) Error!void {
    // Too big for ZFS:
    if (dn.dn_nlevels >= max_levels) return error.InvalidArgument;
    _ = try epbsOf(dn);
    const n: usize = dn.dn_nblkptr;

    var any = false;
    for (dn.dn_blkptr[0..n]) |bp| {
        if (!bp.isHole()) any = true;
    }
    if (any) { // an empty object just gets taller
        const size = indirectSize(dn);
        @memset(core.cow_buf[0..size], 0);
        for (dn.dn_blkptr[0..n], 0..) |bp, i| {
            vdev.encodeBlockPointer(bp, core.cow_buf[i * bp_size ..][0..bp_size]);
        }
        const up = try write.writeBlock(v, core.cow_buf[0..size], .{
            .dmu_type = dn.dn_type,
            .level = dn.dn_nlevels,
            .fill = sumFill(core.cow_buf[0..size]),
        });
        addUsed(dn, up);
        dn.dn_blkptr[0] = up;
        for (dn.dn_blkptr[1..n]) |*slot| slot.* = hole;
    }
    dn.dn_nlevels += 1;
}

// Grows the tree until block blkid is inside it
fn ensureLevels(v: *core.Volume, dn: *Dnode, blkid: u64) Error!void {
    try check(dn);
    while (true) {
        if (blkid < try capacity(dn)) return;
        try increaseLevel(v, dn);
    }
}

/// Writes data (one data block of the object) as block blkid: the old block
/// is released, the indirect blocks above are rewritten, and dn (pointers,
/// dn_maxblkid, dn_used) changes to match.
/// Adds levels when blkid is beyond the tree.
/// fill: what the block counts for (1 for data, the dnodes in use for a
/// block of dnodes); data: any buffer but core.cow_buf.
pub fn writeBlockAt(v: *core.Volume, dn: *Dnode, blkid: u64, data: []const u8, fill: u64) Error!void {
    try check(dn);
    if (data.len != try dataSize(dn)) return error.InvalidArgument;
    try ensureLevels(v, dn, blkid);

    var path: Path = undefined;
    try descend(v, dn, 0, blkid, &path);
    const leaf = try replace(v, dn, path.bps[0], data, .{ .dmu_type = dn.dn_type, .fill = fill });
    try ascend(v, dn, 0, blkid, &path, leaf);
    if (blkid > dn.dn_maxblkid) dn.dn_maxblkid = blkid;
}

/// writeBlockAt for consecutive blocks from blkid, data holding all of them
/// (a multiple of the block size): their level-1 indirect block is rewritten
/// once, not once per block. For file data (fill 1 each).
/// data is any buffer but core.cow_buf.
pub fn writeBlocks(v: *core.Volume, dn: *Dnode, blkid: u64, data: []const u8) Error!void {
    try check(dn);
    const bs = try dataSize(dn);
    if (data.len == 0 or data.len % bs != 0) return error.InvalidArgument;
    const bs64: u64 = bs;
    const count: u64 = data.len / bs;
    try ensureLevels(v, dn, blkid + count - 1);
    const info = write.BlockInfo{ .dmu_type = dn.dn_type };

    if (dn.dn_nlevels == 1) {
        // The dnode pointers are the data blocks:
        var i: u64 = 0;
        while (i < count) : (i += 1) {
            const at: usize = @intCast(i * bs64);
            const slot: usize = @intCast(blkid + i);
            dn.dn_blkptr[slot] = try replace(v, dn, dn.dn_blkptr[slot], data[at..][0..bs], info);
        }
    } else {
        const epbs = try epbsOf(dn);
        const epb: u64 = shl(1, epbs);
        const size = indirectSize(dn);

        var b = blkid;
        var done: u64 = 0;
        while (done < count) {
            // Blocks under one level-1 indirect block go together:
            const group = shr(b, epbs);
            const first: u64 = b & (epb - 1);
            const n: u64 = @min(count - done, epb - first);

            var path: Path = undefined;
            try descend(v, dn, 1, group, &path);
            try loadIndirect(v, path.bps[1], size);

            var j: u64 = 0;
            while (j < n) : (j += 1) {
                const at: usize = @intCast((done + j) * bs64);
                const entry: usize = @intCast((first + j) * bp64);
                const old = vdev.parseBlockPointer(core.cow_buf[entry..][0..bp_size]);
                const bp = try replace(v, dn, old, data[at..][0..bs], info);
                vdev.encodeBlockPointer(bp, core.cow_buf[entry..][0..bp_size]);
            }
            const l1 = try replace(v, dn, path.bps[1], core.cow_buf[0..size], .{
                .dmu_type = dn.dn_type,
                .level = 1,
                .fill = sumFill(core.cow_buf[0..size]),
            });
            try ascend(v, dn, 1, group, &path, l1);

            b += n;
            done += n;
        }
    }
    if (blkid + count - 1 > dn.dn_maxblkid) dn.dn_maxblkid = blkid + count - 1;
}

// OBJECT SET

/// Stores dn as object object_id of the object set with meta-dnode meta: the
/// block of dnodes holding it is rewritten, and meta changes to match.
/// Uses core.block_buf and core.cow_buf; dn must be in neither.
pub fn putDnode(v: *core.Volume, meta: *Dnode, object_id: u64, dn: *const Dnode) Error!void {
    try check(meta);
    const size = try dataSize(meta);
    const per_block: u64 = size / 512;
    const blkid = object_id / per_block;
    const slot: usize = @intCast(object_id % per_block);

    // The dnode block as it is; zeros past the end of the object set:
    const image = core.block_buf[0..size];
    if (blkid <= meta.dn_maxblkid) {
        try tree.readObjectBlock(v, meta, blkid, image);
    } else {
        @memset(image, 0);
    }
    @memcpy(image[slot * 512 ..][0..512], std.mem.asBytes(dn));
    try writeBlockAt(v, meta, blkid, image, dnodesInUse(image));
}

/// Writes the object set block with meta as its meta-dnode and the rest (the
/// intent log header and so on) as in old. old is released, or overwritten
/// when the commit flush made it. Returns the new block pointer.
/// Uses core.cow_buf.
pub fn writeObjset(v: *core.Volume, old: BlockPointer, meta: *const Dnode) Error!BlockPointer {
    const size = old.logicalSize();
    if (old.isHole() or size < 1024 or size > core.max_block) return error.DeviceError;
    try tree.readBlock(v.dev, v.start, old, &core.cow_buf);
    const image = core.cow_buf[0..size];

    // Intent log records would be replayed over what is written:
    if (!vdev.parseBlockPointer(image[zil_log_offset..][0..bp_size]).isHole()) return error.WriteProtected;

    @memcpy(image[0..512], std.mem.asBytes(meta));
    var fill: u64 = 0;
    for (meta.dn_blkptr[0..meta.dn_nblkptr]) |child| fill += child.blk_fill;
    const r = try write.replaceBlock(v, old, image, .{ .dmu_type = tree.DMU_OT_OBJSET, .fill = fill });
    return r.bp;
}

// THE WHOLE CLIMB

/// Stores the dnodes (sorted by object number, each once) in the object set
/// of the root dataset, rewriting each block of dnodes once, and carries the
/// change up to the MOS, freeing what they replace. Afterwards v.fs_meta,
/// v.fs_bp, and v.mos_meta are the new ones; nothing is committed.
/// For the commit (zfs_commit.zig), which undoes it all on a failure.
/// Uses core.block_buf and core.cow_buf; the dnodes must be in neither.
pub fn syncFsObjects(v: *core.Volume, objects: []const core.FsRef) Error!void {
    if (!v.writable) return error.WriteProtected;
    if (objects.len == 0) return;

    var fs_meta = v.fs_meta;
    var mos_meta = v.mos_meta;
    try check(&fs_meta);
    const size = try dataSize(&fs_meta);
    const per_block: u64 = size / 512;

    var i: usize = 0;
    while (i < objects.len) {
        const blkid = objects[i].id / per_block;
        const image = core.block_buf[0..size];
        if (blkid <= fs_meta.dn_maxblkid) {
            try tree.readObjectBlock(v, &fs_meta, blkid, image);
        } else {
            @memset(image, 0);
        }
        while (i < objects.len and objects[i].id / per_block == blkid) : (i += 1) {
            const slot: usize = @intCast(objects[i].id % per_block);
            @memcpy(image[slot * 512 ..][0..512], std.mem.asBytes(objects[i].dn));
        }
        try writeBlockAt(v, &fs_meta, blkid, image, dnodesInUse(image));
    }
    const fs_bp = try writeObjset(v, v.fs_bp, &fs_meta);

    // The dataset dnode in the MOS holds the object set pointer in its bonus:
    var ds: Dnode = undefined;
    try tree.getObject(v, &mos_meta, v.ds_obj, &ds);
    if (ds.dn_type != tree.DMU_OT_DSL_DATASET or ds.dn_nblkptr > 3) return error.DeviceError;
    const at = 64 + 128 * @as(usize, ds.dn_nblkptr) + ds_bp_offset;
    if (ds.dn_bonuslen < ds_bp_offset + bp_size or at + bp_size > @sizeOf(Dnode)) return error.DeviceError;
    vdev.encodeBlockPointer(fs_bp, std.mem.asBytes(&ds)[at..][0..bp_size]);
    // All blocks of the dataset are written; now its counters:
    try acct.dataset(&ds, v.alloc.delta[0]);
    const was = alloc.setMos(v, true);
    defer _ = alloc.setMos(v, was);
    try putDnode(v, &mos_meta, v.ds_obj, &ds);

    v.fs_meta = fs_meta;
    v.fs_bp = fs_bp;
    v.mos_meta = mos_meta;
    v.tree_gen +%= 1;
}

// TRUNCATING

/// Levels above the data a cut can handle (each needs a buffer of its own)
pub const max_cut_levels = 3;

// Buffer for the indirect block of a level while the walk works below it.
// Not ind_buf or raw_buf: alloc reads space maps through them.
fn levelBuf(level: u32) []u8 {
    return switch (level) {
        1 => core.cow_buf[0..],
        2 => core.mos_buf[0..],
        else => core.block_buf[0..],
    };
}

// Reads the indirect block bp points to into buf; zeros for a hole
fn loadInto(v: *core.Volume, bp: BlockPointer, buf: []u8) Error!void {
    if (bp.isHole()) {
        @memset(buf, 0);
        return;
    }
    if (bp.logicalSize() != buf.len) return error.DeviceError;
    try tree.readBlock(v.dev, v.start, bp, buf);
}

fn allHoles(image: []const u8) bool {
    var off: usize = 0;
    while (off + bp_size <= image.len) : (off += bp_size) {
        if (std.mem.readInt(u64, image[off..][0..8], .little) != 0) return false;
        if (std.mem.readInt(u64, image[off + 8 ..][0..8], .little) != 0) return false;
    }
    return true;
}

fn sameBlock(a: BlockPointer, b: BlockPointer) bool {
    return a.blk_dva[0].offset == b.blk_dva[0].offset and
        std.mem.eql(u64, &a.blk_cksum.zc_word, &b.blk_cksum.zc_word);
}

const Cut = struct {
    budget: u64, // data blocks it may still free
    more: bool = false, // blocks left: the budget ran out
};

// Removes data blocks keep and up under bp, a block of the given level whose
// first data block is base; releases them and indirect blocks left empty.
// Returns the new bp: unchanged when nothing under it changed, a hole when
// nothing is left.
// Works from the lowest block up: what it frees together is contiguous.
fn cut(v: *core.Volume, dn: *Dnode, c: *Cut, level: u32, bp: BlockPointer, base: u64, keep: u64) Error!BlockPointer {
    if (bp.isHole()) return bp;
    if (level == 0) {
        if (base < keep) return bp;
        if (c.budget == 0) {
            c.more = true;
            return bp;
        }
        c.budget -= 1;
        try release(v, dn, bp);
        return hole;
    }

    const epbs = try epbsOf(dn);
    const child_span = shl(1, epbs * (level - 1));
    if (base + shl(child_span, epbs) <= keep) return bp; // all of it stays

    const size = indirectSize(dn);
    const buf = levelBuf(level)[0..size];
    try loadInto(v, bp, buf);

    const epb: usize = @intCast(shl(1, epbs));
    var changed = false;
    var i: usize = 0;
    while (i < epb) : (i += 1) {
        const child_base = base + @as(u64, i) * child_span;
        if (child_base + child_span <= keep) continue; // below the cut
        const at = i * bp_size;
        const old = vdev.parseBlockPointer(buf[at..][0..bp_size]);
        if (old.isHole()) continue;
        const new = try cut(v, dn, c, level - 1, old, child_base, keep);
        if (sameBlock(new, old)) continue;
        vdev.encodeBlockPointer(new, buf[at..][0..bp_size]);
        changed = true;
    }
    if (!changed) return bp;
    if (allHoles(buf)) {
        try release(v, dn, bp);
        return hole;
    }
    return replace(v, dn, bp, buf, .{
        .dmu_type = dn.dn_type,
        .level = @intCast(level),
        .fill = sumFill(buf),
    });
}

/// Frees data blocks keep and up, and indirect blocks left empty, at most
/// budget data blocks. True when blocks are left to free: go again, after a
/// commit if the allocator lists need it. When nothing is left, dn_maxblkid
/// drops to the last block kept. Uses core.cow_buf, mos_buf, and block_buf;
/// an object more than max_cut_levels levels deep is error.NotSupported.
/// dn is a working copy (see the top of the file).
pub fn cutBlocks(v: *core.Volume, dn: *Dnode, keep: u64, budget: u64) Error!bool {
    try check(dn);
    const top: u32 = @as(u32, dn.dn_nlevels) - 1;
    if (top > max_cut_levels) return error.NotSupported;
    const epbs: u32 = if (top > 0) try epbsOf(dn) else 0;
    const span = shl(1, epbs * top); // data blocks under one dnode pointer

    var c = Cut{ .budget = budget };
    var i: usize = 0;
    while (i < dn.dn_nblkptr) : (i += 1) {
        dn.dn_blkptr[i] = try cut(v, dn, &c, top, dn.dn_blkptr[i], @as(u64, i) * span, keep);
    }
    if (!c.more) dn.dn_maxblkid = if (keep > 0) @min(dn.dn_maxblkid, keep - 1) else 0;
    return c.more;
}

/// Gives an object with at most one block a larger block size, as ZFS does
/// while a file grows (only then can it change: all blocks of an object
/// have one size).
/// The block is rewritten at the new size, zero-filled past the old data.
/// Uses core.cow_buf.
pub fn setBlockSize(v: *core.Volume, dn: *Dnode, new_size: usize) Error!void {
    try check(dn);
    const old_size = try dataSize(dn);
    if (new_size == old_size) return;
    if (new_size < old_size or new_size > core.max_block or new_size % 512 != 0) return error.InvalidArgument;
    if (dn.dn_nlevels != 1 or dn.dn_maxblkid != 0) return error.InvalidArgument;

    const old = dn.dn_blkptr[0];
    if (!old.isHole()) {
        if (old.logicalSize() != old_size) return error.DeviceError;
        try tree.readBlock(v.dev, v.start, old, &core.cow_buf);
        const image = core.cow_buf[0..new_size];
        @memset(image[old_size..], 0);
        dn.dn_blkptr[0] = try replace(v, dn, old, image, .{ .dmu_type = dn.dn_type });
    }
    dn.dn_datablkszsec = @intCast(new_size / 512);
}

/// One cutBlocks pass, all or nothing: dn changes only when it succeeds, and
/// the allocator lists roll back when it fails. Returns what cutBlocks does.
pub fn cutPass(v: *core.Volume, dn: *Dnode, keep: u64, budget: u64) Error!bool {
    var work = dn.*;
    const m = alloc.mark(v);
    errdefer alloc.rollbackTo(v, m);
    const more = try cutBlocks(v, &work, keep, budget);
    dn.* = work;
    return more;
}
