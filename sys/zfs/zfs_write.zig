const std = @import("std");
const core = @import("zfs_core.zig");
const alloc = @import("zfs_alloc.zig");
const cache = @import("zfs_cache.zig");
const zle = @import("zfs_zle.zig");

// Writes one block (always to new space) and builds its pointer; the
// caller (zfs_cow.zig) climbs the tree.

// The last 512 KB of a vdev are two labels: no block may reach them
const labels_end_sectors: u64 = 1024;

const max_level = 31; // the level field of a block pointer is 5 bits
const plain_file = 19; // DMU_OT_PLAIN_FILE_CONTENTS

const zero_sector = [_]u8{0} ** 512;

/// What a new block is, for its block pointer
pub const BlockInfo = struct {
    // The dn_type of the object for its data and indirect blocks;
    // tree.DMU_OT_DNODE for a block of dnodes, tree.DMU_OT_OBJSET for an
    // object set
    dmu_type: u8,
    // 0 for data (and dnodes); an indirect block is one above its children
    level: u8 = 0,
    // Blocks in use below: 1 for data; a block of dnodes counts the
    // dnodes in use; an indirect block adds up the fill of its pointers
    fill: u64 = 1,
};

// What a block goes to disk as: metadata compressed (ZLE, when that saves
// a sector), file data uncompressed (written datasets have compression off)
const Encoded = struct {
    phys: []const u8,
    compress: u8,
};

fn encode(data: []const u8, info: BlockInfo) Encoded {
    const metadata = info.dmu_type != plain_file or info.level > 0;
    if (metadata and data.len > 512) {
        if (zle.compress(data, core.zle_buf[0 .. data.len - 512])) |n| {
            const psize = (n + 511) / 512 * 512;
            @memset(core.zle_buf[n..psize], 0);
            return .{ .phys = core.zle_buf[0..psize], .compress = core.compress_zle };
        }
    }
    return .{ .phys = data, .compress = core.compress_off };
}

fn check(v: *core.Volume, data: []const u8, info: BlockInfo) core.Error!void {
    if (!v.writable) return error.WriteProtected;
    if (data.len == 0 or data.len % 512 != 0 or data.len > core.max_block) return error.InvalidArgument;
    if (info.level > max_level) return error.InvalidArgument;
}

/// Writes data (a multiple of 512 bytes, up to 128 KB) as a new block with
/// a Fletcher-4 checksum (metadata compressed) and returns its block pointer.
/// Nothing points at the block until the caller stores the pointer; the
/// space belongs to the transaction group, as with alloc.alloc.
/// data can be in any buffer but core.zle_buf: finding space never
/// touches caller buffers.
pub fn writeBlock(v: *core.Volume, data: []const u8, info: BlockInfo) core.Error!core.BlockPointer {
    try check(v, data, info);
    const e = encode(data, info);
    const psize = e.phys.len;

    const dva = try alloc.alloc(v, psize);
    errdefer alloc.undoLast(v, dva);

    // The allocation can exceed the data (ashift 10 rounds 512 up to 1024):
    const first = dva.sector();
    const total: u64 = dva.getAsBytes() / 512;
    if (first + total + labels_end_sectors > v.total_sectors) return error.DeviceError;

    try core.devWrite(v.dev, v.start + first, psize / 512, e.phys);
    cache.put(v.dev, v.start + first, e.phys);
    var done: u64 = psize / 512;
    while (done < total) : (done += 1) {
        try core.devWrite(v.dev, v.start + first + done, 1, &zero_sector);
        cache.invalidate(v.dev.ctx, v.start + first + done, 512);
    }

    // One copy only; the second and third DVA stay empty.
    // Physical birth 0 means the same as the logical birth:
    var bp = std.mem.zeroes(core.BlockPointer);
    bp.blk_dva[0] = dva;
    bp.blk_prop = core.BlockPointer.makeProp(data.len, psize, e.compress, core.checksum_fletcher4, info.dmu_type, info.level);
    bp.blk_birth = v.openTxg();
    bp.blk_fill = info.fill;
    bp.blk_cksum = core.fletcher4(e.phys);
    alloc.account(v, bp, 1);
    return bp;
}

// Overwrites old with data when the flush of the commit made old
// (alloc.ownedByCommit) and data still fits its space: same place, new
// checksum, nothing allocated or freed. Null otherwise.
fn rewriteInPlace(v: *core.Volume, old: core.BlockPointer, data: []const u8, info: BlockInfo) core.Error!?core.BlockPointer {
    if (!alloc.ownedByCommit(v, old)) return null;
    try check(v, data, info);
    const e = encode(data, info);
    const psize = e.phys.len;
    if (psize > old.blk_dva[0].getAsBytes()) return null;

    const lba = v.start + old.blk_dva[0].sector();
    try core.devWrite(v.dev, lba, psize / 512, e.phys);
    cache.invalidate(v.dev.ctx, lba, @intCast(old.physicalSize()));
    cache.put(v.dev, lba, e.phys);

    var bp = old;
    bp.blk_prop = core.BlockPointer.makeProp(data.len, psize, e.compress, core.checksum_fletcher4, info.dmu_type, info.level);
    bp.blk_fill = info.fill;
    bp.blk_cksum = core.fletcher4(e.phys);
    alloc.account(v, old, -1);
    alloc.account(v, bp, 1);
    return bp;
}

pub const Replaced = struct {
    bp: core.BlockPointer,
    in_place: bool, // false: a new block, and old has been freed
};

/// Writes data as the block replacing old (a hole when there was none).
/// During the commit flush, a block that flush made is overwritten in place;
/// any other becomes a new block, and old is freed at the commit.
/// in_place tells which, for space accounting.
pub fn replaceBlock(v: *core.Volume, old: core.BlockPointer, data: []const u8, info: BlockInfo) core.Error!Replaced {
    if (try rewriteInPlace(v, old, data, info)) |bp| return .{ .bp = bp, .in_place = true };
    const bp = try writeBlock(v, data, info);
    try alloc.freeBlock(v, old);
    return .{ .bp = bp, .in_place = false };
}
