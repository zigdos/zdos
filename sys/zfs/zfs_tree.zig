const std = @import("std");
const core = @import("zfs_core.zig");
const lz4 = @import("zfs_lz4.zig");
const lzjb = @import("zfs_lzjb.zig");
const cache = @import("zfs_cache.zig");
const zle = @import("zfs_zle.zig");
const vdev = @import("zfs_vdev.zig");

// ZFS object types (dmu_object_type)
pub const DMU_OT_OBJECT_DIRECTORY: u8 = 1;
pub const DMU_OT_OBJECT_ARRAY: u8 = 2; // an array of u64
pub const DMU_OT_SPACE_MAP_HEADER: u8 = 7; // as a bonus type: space_map_phys_t
pub const DMU_OT_SPACE_MAP: u8 = 8;
pub const DMU_OT_DNODE: u8 = 10; // dnode blocks: the data type of an object set
pub const DMU_OT_OBJSET: u8 = 11; // type of a pointer to an object set
pub const DMU_OT_DSL_DIR: u8 = 12;
pub const DMU_OT_DSL_DATASET: u8 = 16;
pub const DMU_OT_PLAIN_FILE_CONTENTS: u8 = 19;
pub const DMU_OT_DIRECTORY_CONTENTS: u8 = 20;

// Object numbers in the MOS
pub const ZFS_OBJECT_DIRECTORY_ID: u64 = 1;

/// Reads the block bp points to into buf, at least its logical size: checks
/// the checksum over the bytes on disk, then decompresses.
pub fn readBlock(dev: core.Device, start_lba: u64, bp: core.BlockPointer, buf: []u8) core.Error!void {
    const lsize = bp.logicalSize();
    if (lsize > buf.len) return error.DeviceError;
    return readBlockPart(dev, start_lba, bp, buf[0..lsize]);
}

/// readBlock for only the first out.len bytes of the block, as an indirect
/// block lookup needs: a compressed block is decoded no further
pub fn readBlockPart(dev: core.Device, start_lba: u64, bp: core.BlockPointer, out: []u8) core.Error!void {
    if (out.len > bp.logicalSize()) return error.DeviceError;
    if (bp.isHole()) {
        @memset(out, 0);
        return;
    }
    if (bp.isEmbedded()) return error.NotSupported;
    const psize = bp.physicalSize();
    if (psize > core.max_block) return error.DeviceError;

    // Metadata usually has several copies; the next is tried when one fails:
    var result: core.Error!void = error.DeviceError;
    for (bp.blk_dva) |dva| {
        if (dva.isEmpty()) continue;
        if (dva.isGang()) return error.NotSupported;
        const raw = rawCopy(dev, start_lba + dva.sector(), bp, psize) catch |err| {
            result = err;
            continue;
        };
        return decode(bp, raw, out);
    }
    return result;
}

// The bytes of one copy, from the cache or the disk (checked before caching)
fn rawCopy(dev: core.Device, abs_lba: u64, bp: core.BlockPointer, psize: usize) core.Error![]const u8 {
    if (cache.cached(dev.ctx, abs_lba, @intCast(psize))) |s| {
        cache.touchCache(s);
        return cache.slotData(s);
    }
    const raw = core.raw_buf[0..psize];
    try core.devRead(dev, abs_lba, psize / 512, raw);
    if (!core.checksumMatches(bp, raw)) return error.DeviceError;
    _ = cache.store(dev, abs_lba, raw);
    return raw;
}

fn decode(bp: core.BlockPointer, raw: []const u8, out: []u8) core.Error!void {
    switch (bp.getCompressionType()) {
        core.compress_off => {
            if (out.len > raw.len) return error.DeviceError;
            @memcpy(out, raw[0..out.len]);
        },
        core.compress_zle => try zle.decompress(raw, out),
        core.compress_lzjb => {
            const n = try lzjb.decompress(raw, out);
            @memset(out[n..], 0);
        },
        core.compress_lz4 => {
            const n = try lz4.decompress(raw, out);
            @memset(out[n..], 0);
        },
        else => return error.NotSupported,
    }
}

/// Reads data block blkid of object dn into out_buf via its indirect blocks
pub fn readObjectBlock(v: *core.Volume, dn: *const core.DnodePhys, blkid: u64, out_buf: []u8) core.Error!void {
    return readObjectBlockPart(v, dn, blkid, out_buf, std.math.maxInt(usize));
}

/// The block pointer of data block blkid of object dn via the indirect
/// blocks above it; a hole (nothing written) when one of them is a hole
pub fn blockOf(v: *core.Volume, dn: *const core.DnodePhys, blkid: u64) core.Error!core.BlockPointer {
    if (dn.dn_nlevels == 0 or dn.dn_nblkptr == 0 or dn.dn_nblkptr > 3) return error.DeviceError;
    if (blkid > dn.dn_maxblkid) return error.InvalidArgument;
    // Block pointers per indirect block as a shift (128 bytes each):
    const epbs: u32 = if (dn.dn_nlevels > 1) @as(u32, dn.dn_indblkshift) -| 7 else 0;
    var level: u32 = dn.dn_nlevels - 1;
    if (epbs * level >= 64) return error.DeviceError;

    const top = blkid >> @intCast(epbs * level);
    if (top >= dn.dn_nblkptr) return error.DeviceError;
    var bp = dn.dn_blkptr[@intCast(top)];

    while (level > 0) : (level -= 1) {
        if (bp.isHole()) break; // nothing below it was ever written
        const index: usize = @intCast((blkid >> @intCast(epbs * (level - 1))) & ((@as(u64, 1) << @intCast(epbs)) - 1));
        const need = (index + 1) * 128;
        if (need > bp.logicalSize()) return error.DeviceError;
        try readBlockPart(v.dev, v.start, bp, core.ind_buf[0..need]);
        bp = vdev.parseBlockPointer(core.ind_buf[index * 128 ..][0..128]);
    }
    return bp;
}

/// readObjectBlock for only the first len bytes (or the whole block when
/// it is shorter): a compressed block is decoded no further
pub fn readObjectBlockPart(v: *core.Volume, dn: *const core.DnodePhys, blkid: u64, out_buf: []u8, len: usize) core.Error!void {
    const bp = try blockOf(v, dn, blkid);
    return readDataBlock(v, dn, bp, out_buf, len);
}

/// Reads the first len bytes of block bp (from blockOf) of dn into out_buf
pub fn readDataBlock(v: *core.Volume, dn: *const core.DnodePhys, bp: core.BlockPointer, out_buf: []u8, len: usize) core.Error!void {
    if (bp.isHole()) {
        // A hole reads as a whole block of zeros; an all-zero pointer, as
        // written for a hole, does not give the block size:
        const size = @as(usize, dn.dn_datablkszsec) * 512;
        @memset(out_buf[0..@min(size, out_buf.len, len)], 0);
        return;
    }
    const lsize = bp.logicalSize();
    if (lsize > out_buf.len) return error.DeviceError;
    try readBlockPart(v.dev, v.start, bp, out_buf[0..@min(lsize, len)]);
}

/// Reads dnode object_id of an object set, given its meta-dnode
/// (512-byte dnodes, dn_datablkszsec of them in each block)
pub fn getObject(v: *core.Volume, meta_dnode: *const core.DnodePhys, object_id: u64, out_dn: *core.DnodePhys) core.Error!void {
    return getObjectIn(v, meta_dnode, object_id, out_dn, &core.block_buf);
}

// getObject for callers that must keep core.block_buf: buf gets the dnode
// block and is 8-byte aligned, at least the meta-dnode block size
pub fn getObjectIn(v: *core.Volume, meta_dnode: *const core.DnodePhys, object_id: u64, out_dn: *core.DnodePhys, buf: []u8) core.Error!void {
    const dnodes_per_block: u64 = meta_dnode.dn_datablkszsec;
    if (dnodes_per_block == 0) return error.DeviceError;

    const inside_offset: usize = @intCast((object_id % dnodes_per_block) * 512);
    try readObjectBlockPart(v, meta_dnode, object_id / dnodes_per_block, buf, inside_offset + 512);

    out_dn.* = @as(*const core.DnodePhys, @ptrCast(@alignCast(&buf[inside_offset]))).*;
}

/// Reads dnode object_id of the MOS
pub fn lookupObjectFromMos(v: *core.Volume, object_id: u64, out_dn: *core.DnodePhys) core.Error!void {
    return getObject(v, &v.mos_meta, object_id, out_dn);
}

/// The meta-dnode of the object set bp points to (objset_phys_t starts with it)
pub fn readObjsetMeta(dev: core.Device, start_lba: u64, bp: core.BlockPointer, out_dn: *core.DnodePhys) core.Error!void {
    try readBlock(dev, start_lba, bp, &core.block_buf);
    out_dn.* = @as(*const core.DnodePhys, @ptrCast(&core.block_buf)).*;
}
