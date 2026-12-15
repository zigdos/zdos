const std = @import("std");
const core = @import("zfs_core.zig");
const tree = @import("zfs_tree.zig");
const alloc = @import("zfs_alloc.zig");
const cow = @import("zfs_cow.zig");

const Error = core.Error;
const Dnode = core.DnodePhys;
const Extent = core.Extent;

// SPACE MAPS
//
// The allocs and frees of a transaction group are appended to the logs
// of their metaslabs (format: zfs_alloc.zig); the header in the bonus
// buffer, space_map_phys_t, gets the new log length and allocated bytes.
// A metaslab never used (0 in the metaslab array) gets a new
// space map object. Works on a working copy of the MOS meta-dnode.

const sm_block_sectors = 8; // new space maps use 4 KB blocks, as in ZFS
const sm_indblkshift = 14; // 16 KB indirect blocks: 128 pointers
const sm_bonus_len = 24; // space_map_phys_t without the histogram
const sm_max_run: u64 = 1 << 15; // longest run of a one-word entry
const sm_free_bit: u64 = 1 << 15; // entry type bit: 0 alloc, 1 free
const dnode_flag_used_bytes: u8 = 1;

fn bonusAt(dn: *const Dnode) usize {
    return 64 + 128 * @as(usize, dn.dn_nblkptr);
}

// METASLAB ARRAY
//
// The space map object number of each metaslab

const Slot = struct {
    bs: usize, // block size of the array
    blkid: u64, // the block that holds the entry
    off: usize, // offset of the entry in it
};

fn arraySlot(arr: *const Dnode, ms_id: u64) Error!Slot {
    if (arr.dn_type != tree.DMU_OT_OBJECT_ARRAY) return error.DeviceError;
    const bs = @as(usize, arr.dn_datablkszsec) * 512;
    if (bs < 8 or bs > core.max_block) return error.DeviceError;
    const bs64: u64 = bs;
    const at = ms_id * 8;
    return .{ .bs = bs, .blkid = at / bs64, .off = @intCast(at % bs64) };
}

// The space map object of metaslab ms_id, 0 when it has none.
// Uses core.block_buf.
fn spaceMapObject(v: *core.Volume, mos: *const Dnode, ms_id: u64) Error!u64 {
    var arr: Dnode = undefined;
    try tree.getObject(v, mos, v.alloc.ms_array_obj, &arr);
    const s = try arraySlot(&arr, ms_id);
    if (s.blkid > arr.dn_maxblkid) return 0;
    try tree.readObjectBlock(v, &arr, s.blkid, core.block_buf[0..s.bs]);
    return std.mem.readInt(u64, core.block_buf[s.off..][0..8], .little);
}

// Sets the entry of metaslab ms_id. Uses core.block_buf.
fn setSpaceMapObject(v: *core.Volume, mos: *Dnode, ms_id: u64, object: u64) Error!void {
    var arr: Dnode = undefined;
    try tree.getObject(v, mos, v.alloc.ms_array_obj, &arr);
    const s = try arraySlot(&arr, ms_id);

    const image = core.block_buf[0..s.bs];
    if (s.blkid <= arr.dn_maxblkid) {
        try tree.readObjectBlock(v, &arr, s.blkid, image);
    } else {
        @memset(image, 0);
    }
    std.mem.writeInt(u64, image[s.off..][0..8], object, .little);
    try cow.writeBlockAt(v, &arr, s.blkid, image, 1);
    try cow.putDnode(v, mos, v.alloc.ms_array_obj, &arr);
}

// NEW SPACE MAPS

// The first free object number (dnode without a type).
// Object 0 is the meta-dnode. Uses core.block_buf.
fn freeObject(v: *core.Volume, mos: *const Dnode) Error!u64 {
    const size = @as(usize, mos.dn_datablkszsec) * 512;
    if (size == 0 or size > core.max_block) return error.DeviceError;
    const per_block: u64 = size / 512;
    const image = core.block_buf[0..size];

    var blkid: u64 = 0;
    while (blkid <= mos.dn_maxblkid) : (blkid += 1) {
        try tree.readObjectBlock(v, mos, blkid, image);
        var slot: usize = 0;
        while (slot < per_block) : (slot += 1) {
            if (blkid == 0 and slot == 0) continue;
            if (image[slot * 512] == 0) return blkid * per_block + slot;
        }
    }
    return (mos.dn_maxblkid + 1) * per_block;
}

// Makes an empty space map object for metaslab ms_id and enters it in
// the metaslab array. Uses core.block_buf.
fn createSpaceMap(v: *core.Volume, mos: *Dnode, ms_id: u64) Error!u64 {
    const object = try freeObject(v, mos);

    var dn = std.mem.zeroes(Dnode);
    dn.dn_type = tree.DMU_OT_SPACE_MAP;
    dn.dn_indblkshift = sm_indblkshift;
    dn.dn_nlevels = 1;
    dn.dn_nblkptr = 1;
    dn.dn_bonustype = tree.DMU_OT_SPACE_MAP_HEADER;
    dn.dn_flags = dnode_flag_used_bytes;
    dn.dn_datablkszsec = sm_block_sectors;
    dn.dn_bonuslen = sm_bonus_len;
    // smp_object at 0; smp_length at 8 and smp_alloc at 16 stay 0:
    std.mem.writeInt(u64, std.mem.asBytes(&dn)[bonusAt(&dn)..][0..8], object, .little);

    try cow.putDnode(v, mos, object, &dn); // fills the free dnode slot
    try setSpaceMapObject(v, mos, ms_id, object);
    return object;
}

// APPENDING

// The log of one space map as it grows: its last block stays in
// core.block_buf until it is full or the writer is closed.
const Writer = struct {
    dn: Dnode, // the space map dnode, as the writes change it
    bs: usize, // block size
    length: u64, // log length so far
    delta: i64 = 0, // change to smp_alloc, in bytes
    blkid: u64 = 0, // the block held
    open: bool = false,

    fn put(self: *Writer, v: *core.Volume, word: u64) Error!void {
        const bs64: u64 = self.bs;
        const off: usize = @intCast(self.length % bs64);
        if (!self.open) {
            self.blkid = self.length / bs64;
            const image = core.block_buf[0..self.bs];
            if (off == 0 or self.blkid > self.dn.dn_maxblkid) {
                @memset(image, 0); // a block not started yet
            } else {
                try tree.readObjectBlock(v, &self.dn, self.blkid, image);
            }
            self.open = true;
        }
        std.mem.writeInt(u64, core.block_buf[off..][0..8], word, .little);
        self.length += 8;
        if (self.length % bs64 == 0) try self.close(v);
    }

    // Writes the held block
    fn close(self: *Writer, v: *core.Volume) Error!void {
        if (!self.open) return;
        try cow.writeBlockAt(v, &self.dn, self.blkid, core.block_buf[0..self.bs], 1);
        self.open = false;
    }

    // The entries of an extent; a run of over 2^15 units takes several
    fn emit(self: *Writer, v: *core.Volume, ms_start: u64, e: Extent, is_free: bool) Error!void {
        const shift: u6 = @intCast(v.alloc.ashift - 9);
        var off = (e.start - ms_start) >> shift;
        var run = e.len >> shift;
        const kind: u64 = if (is_free) sm_free_bit else 0;
        while (run > 0) {
            const n = @min(run, sm_max_run);
            try self.put(v, (off << 16) | kind | (n - 1));
            off += n;
            run -= n;
        }
        const bytes: i64 = @intCast(e.len * 512);
        self.delta +%= if (is_free) -bytes else bytes;
    }
};

/// Allocator list entries to write: allocs[a0..a1] and frees[f0..f1]
pub const Range = struct {
    a0: usize,
    a1: usize,
    f0: usize,
    f1: usize,
};

// Appends the entries of metaslab ms_id in the range, those not done yet,
// to its space map: allocs first, then frees, as ZFS does
fn appendMetaslab(v: *core.Volume, mos: *Dnode, ms_id: u64, r: Range, done_a: []bool, done_f: []bool) Error!void {
    const st = &v.alloc;

    var object = try spaceMapObject(v, mos, ms_id);
    if (object == 0) object = try createSpaceMap(v, mos, ms_id);

    var dn: Dnode = undefined;
    try tree.getObject(v, mos, object, &dn);
    if (dn.dn_type != tree.DMU_OT_SPACE_MAP or dn.dn_bonustype != tree.DMU_OT_SPACE_MAP_HEADER or
        dn.dn_bonuslen < sm_bonus_len or dn.dn_nblkptr > 3) return error.DeviceError;
    const bonus_at = bonusAt(&dn);
    const length = std.mem.readInt(u64, std.mem.asBytes(&dn)[bonus_at + 8 ..][0..8], .little);
    const bs = @as(usize, dn.dn_datablkszsec) * 512;
    if (length % 8 != 0 or bs == 0 or bs > core.max_block) return error.DeviceError;

    var w = Writer{ .dn = dn, .bs = bs, .length = length };
    const ms_start = alloc.metaslabStart(v, ms_id);

    var i = r.a0;
    while (i < r.a1) : (i += 1) {
        if (done_a[i] or alloc.metaslabOf(v, st.allocs[i].start) != ms_id) continue;
        done_a[i] = true;
        try w.emit(v, ms_start, st.allocs[i], false);
    }
    i = r.f0;
    while (i < r.f1) : (i += 1) {
        if (done_f[i] or alloc.metaslabOf(v, st.frees[i].start) != ms_id) continue;
        done_f[i] = true;
        try w.emit(v, ms_start, st.frees[i], true);
    }
    try w.close(v);

    // Header with the log length and allocated bytes:
    const bytes = std.mem.asBytes(&w.dn);
    std.mem.writeInt(u64, bytes[bonus_at + 8 ..][0..8], w.length, .little);
    const allocated = std.mem.readInt(i64, bytes[bonus_at + 16 ..][0..8], .little);
    std.mem.writeInt(i64, bytes[bonus_at + 16 ..][0..8], allocated +% w.delta, .little);
    try cow.putDnode(v, mos, object, &w.dn);
}

/// Appends the entries in the range to their space maps, in the working
/// copy mos of the MOS. This allocates and frees blocks of the space maps
/// and the MOS too, which makes new entries for the caller to apply
/// in another pass (zfs_commit.zig). Uses core.block_buf and core.cow_buf.
pub fn apply(v: *core.Volume, mos: *Dnode, r: Range) Error!void {
    const st = &v.alloc;
    var done_a = [_]bool{false} ** core.max_pending;
    var done_f = [_]bool{false} ** core.max_pending;

    var i = r.a0;
    while (i < r.a1) : (i += 1) {
        if (done_a[i]) continue;
        try appendMetaslab(v, mos, alloc.metaslabOf(v, st.allocs[i].start), r, &done_a, &done_f);
    }
    i = r.f0;
    while (i < r.f1) : (i += 1) {
        if (done_f[i]) continue;
        try appendMetaslab(v, mos, alloc.metaslabOf(v, st.frees[i].start), r, &done_a, &done_f);
    }
}
