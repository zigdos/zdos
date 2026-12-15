const std = @import("std");
const core = @import("zfs_core.zig");

pub const VDEV_LABEL_SIZE: u64 = 262144; // 256 KB
pub const UBERBLOCK_ARRAY_OFFSET: u64 = 131072; // 128 KB
pub const UBERBLOCK_SIZE: usize = 1024; // 1 KB
pub const UBERBLOCK_COUNT: u32 = 128;
pub const ZFS_UBERBLOCK_MAGIC: u64 = 0x00bab10c;
// zio_eck_t: the last 40 bytes of a label block, this magic, then checksum
pub const ZEC_MAGIC: u64 = 0x0210da7ab10c7a11;
// A label: 8 KB pad, 8 KB boot environment, the 112 KB pool configuration
// (an XDR nvlist ending in a 40-byte checksum trailer), and the uberblock ring
pub const NVLIST_OFFSET: u64 = 16384;
pub const NVLIST_SIZE: usize = 114688;

/// The valid uberblock with the highest txg in the ring of label 0.
/// Slots are 1 KB (pools with ashift up to 10). A partition whose label has
/// no configuration block is not looked at further.
pub fn bootstrapPool(dev: core.Device, start_lba: u64) core.Error!core.Uberblock {
    var sector: [512]u8 = undefined;
    const trailer = NVLIST_OFFSET + @as(u64, NVLIST_SIZE) - 40;
    try core.devRead(dev, start_lba + trailer / 512, 1, &sector);
    if (std.mem.readInt(u64, sector[trailer % 512 ..][0..8], .little) != ZEC_MAGIC) return error.DeviceError;

    // The whole ring at once (the buffer is free while mounting):
    const ring = core.mos_buf[0 .. UBERBLOCK_COUNT * UBERBLOCK_SIZE];
    try core.devRead(dev, start_lba + UBERBLOCK_ARRAY_OFFSET / 512, ring.len / 512, ring);

    var newest_uberblock: ?core.Uberblock = null;
    var slot: u32 = 0;
    while (slot < UBERBLOCK_COUNT) : (slot += 1) {
        const b = ring[slot * UBERBLOCK_SIZE ..][0..UBERBLOCK_SIZE];
        const ub = decodeUberblock(b) orelse continue;
        if (!labelChecksumMatches(b, UBERBLOCK_ARRAY_OFFSET + slot * UBERBLOCK_SIZE)) continue;
        if (newest_uberblock == null or ub.ub_txg > newest_uberblock.?.ub_txg) newest_uberblock = ub;
    }

    return newest_uberblock orelse error.DeviceError;
}

// uberblock_t: magic, version, txg, guid_sum, timestamp, then rootbp at 40
fn decodeUberblock(b: *const [UBERBLOCK_SIZE]u8) ?core.Uberblock {
    const magic = std.mem.readInt(u64, b[0..8], .little);
    if (magic != ZFS_UBERBLOCK_MAGIC) return null;
    return .{
        .ub_magic = magic,
        .ub_version = std.mem.readInt(u64, b[8..16], .little),
        .ub_txg = std.mem.readInt(u64, b[16..24], .little),
        .ub_guid_sum = std.mem.readInt(u64, b[24..32], .little),
        .ub_timestamp = std.mem.readInt(u64, b[32..40], .little),
        .ub_rootbp = parseBlockPointer(b[40..168]),
    };
}

/// An uberblock for slot byte_offset (from the start of the vdev), sealed
/// with its label checksum
pub fn encodeUberblock(ub: core.Uberblock, byte_offset: u64, b: *[UBERBLOCK_SIZE]u8) void {
    @memset(b, 0);
    std.mem.writeInt(u64, b[0..8], ZFS_UBERBLOCK_MAGIC, .little);
    std.mem.writeInt(u64, b[8..16], ub.ub_version, .little);
    std.mem.writeInt(u64, b[16..24], ub.ub_txg, .little);
    std.mem.writeInt(u64, b[24..32], ub.ub_guid_sum, .little);
    std.mem.writeInt(u64, b[32..40], ub.ub_timestamp, .little);
    @memcpy(b[40..168], std.mem.asBytes(&ub.ub_rootbp));
    std.mem.writeInt(u64, b[UBERBLOCK_SIZE - 40 ..][0..8], ZEC_MAGIC, .little);
    const c = labelChecksum(b, byte_offset);
    for (c.zc_word, 0..) |w, i| std.mem.writeInt(u64, b[UBERBLOCK_SIZE - 32 + i * 8 ..][0..8], w, .little);
}

// Label blocks carry their checksum in their last 32 bytes: SHA-256 of the
// block with those bytes set to { byte offset in the vdev, 0, 0, 0 }
fn labelChecksum(b: *const [UBERBLOCK_SIZE]u8, byte_offset: u64) core.ZioCheckSum {
    var v: [UBERBLOCK_SIZE]u8 = b.*;
    @memset(v[UBERBLOCK_SIZE - 32 ..], 0);
    std.mem.writeInt(u64, v[UBERBLOCK_SIZE - 32 ..][0..8], byte_offset, .little);
    return core.zfsSha256(&v);
}

fn labelChecksumMatches(b: *const [UBERBLOCK_SIZE]u8, byte_offset: u64) bool {
    if (std.mem.readInt(u64, b[UBERBLOCK_SIZE - 40 ..][0..8], .little) != ZEC_MAGIC) return false;
    const c = labelChecksum(b, byte_offset);
    for (c.zc_word, 0..) |w, i| {
        if (std.mem.readInt(u64, b[UBERBLOCK_SIZE - 32 + i * 8 ..][0..8], .little) != w) return false;
    }
    return true;
}

// blkptr_t: dva[3] 0, prop 48, prop2 56, pad 64, birth 80, fill 88, cksum 96
pub fn parseBlockPointer(slice: []const u8) core.BlockPointer {
    var bp: core.BlockPointer = undefined;
    for (&bp.blk_dva, 0..) |*dva, i| {
        dva.* = .{
            .vdev_and_asize = std.mem.readInt(u64, slice[i * 16 ..][0..8], .little),
            .offset = std.mem.readInt(u64, slice[i * 16 + 8 ..][0..8], .little),
        };
    }
    bp.blk_prop = std.mem.readInt(u64, slice[48..56], .little);
    bp.blk_prop2 = std.mem.readInt(u64, slice[56..64], .little);
    bp.blk_pad = .{ std.mem.readInt(u64, slice[64..72], .little), std.mem.readInt(u64, slice[72..80], .little) };
    bp.blk_birth = std.mem.readInt(u64, slice[80..88], .little);
    bp.blk_fill = std.mem.readInt(u64, slice[88..96], .little);
    for (&bp.blk_cksum.zc_word, 0..) |*w, i| w.* = std.mem.readInt(u64, slice[96 + i * 8 ..][0..8], .little);
    return bp;
}

pub const BLOCK_POINTER_SIZE: usize = 128;

/// The 128 bytes blkptr_t takes on disk (the inverse of parseBlockPointer),
/// for block pointers in a buffer: indirect blocks, dnodes, and uberblocks
pub fn encodeBlockPointer(bp: core.BlockPointer, out: *[BLOCK_POINTER_SIZE]u8) void {
    for (bp.blk_dva, 0..) |dva, i| {
        std.mem.writeInt(u64, out[i * 16 ..][0..8], dva.vdev_and_asize, .little);
        std.mem.writeInt(u64, out[i * 16 + 8 ..][0..8], dva.offset, .little);
    }
    std.mem.writeInt(u64, out[48..56], bp.blk_prop, .little);
    std.mem.writeInt(u64, out[56..64], bp.blk_prop2, .little);
    std.mem.writeInt(u64, out[64..72], bp.blk_pad[0], .little);
    std.mem.writeInt(u64, out[72..80], bp.blk_pad[1], .little);
    std.mem.writeInt(u64, out[80..88], bp.blk_birth, .little);
    std.mem.writeInt(u64, out[88..96], bp.blk_fill, .little);
    for (bp.blk_cksum.zc_word, 0..) |w, i| std.mem.writeInt(u64, out[96 + i * 8 ..][0..8], w, .little);
}

// LABEL LOCATIONS
// Two labels at the start of the vdev, two at its end.

/// Vdev size as ZFS counts it: the device size rounded down to whole labels
pub fn vdevPsize(total_sectors: u64) u64 {
    return (total_sectors * 512) & ~(VDEV_LABEL_SIZE - 1);
}

/// Where label l (0 to 3) starts, counted from the start of the vdev
pub fn labelStart(psize: u64, l: u64) u64 {
    return if (l < 2) l * VDEV_LABEL_SIZE else psize - (4 - l) * VDEV_LABEL_SIZE;
}

/// Whether labels 1 to 3 are where vdevPsize puts them: each ends its
/// configuration block with the magic of the checksum trailer. Label 0 is
/// the one mounted from. A pool for which this fails is not written to: an
/// uberblock written to a wrong place would overwrite something else.
pub fn labelsFound(dev: core.Device, start_lba: u64, total_sectors: u64) bool {
    const psize = vdevPsize(total_sectors);
    if (psize < 4 * VDEV_LABEL_SIZE) return false;

    var sector: [512]u8 = undefined;
    var l: u64 = 1;
    while (l < 4) : (l += 1) {
        const at = labelStart(psize, l) + NVLIST_OFFSET + @as(u64, NVLIST_SIZE) - 40;
        core.devRead(dev, start_lba + at / 512, 1, &sector) catch return false;
        const inside: usize = @intCast(at % 512);
        if (std.mem.readInt(u64, sector[inside..][0..8], .little) != ZEC_MAGIC) return false;
    }
    return true;
}
