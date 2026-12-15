const std = @import("std");
const core = @import("zfs_core.zig");
const vdev = @import("zfs_vdev.zig");
const tree = @import("zfs_tree.zig");
const nvlist = @import("zfs_nvlist.zig");

const Error = core.Error;
const Extent = core.Extent;
const State = core.AllocState;

// The transaction group lists are full: commit, then try again.
// Unlike a device error, the driver handles it; programs never see it.
const txg_full: Error = error.OutOfMemory;

// ALLOCATOR
// One metaslab is loaded at a time (state.free: its space map log replayed
// over "all free"). The allocs and frees of the txg are kept in state.allocs
// and state.frees until the commit; freed space is not reusable before then
// (the old uberblock still points at it).
//
// Only one-word space map entries are understood (no spacemap_v2); anything
// else is refused, not guessed at.

const sm_offset_mask: u64 = (1 << 47) - 1;
const sm_run_mask: u64 = (1 << 15) - 1;
const max_asize_sectors: u64 = 0xFFFFFF; // the asize field of a DVA: 24 bits

fn shl(x: u64, n: u32) u64 {
    return x << @as(u6, @intCast(n));
}

fn msSectors(st: *const State) u64 {
    return shl(1, st.ms_shift - 9);
}

// Rounded up to whole allocation units (1 << ashift bytes)
fn sectorsFor(st: *const State, bytes: u64) u64 {
    const unit = shl(1, st.ashift - 9);
    const sectors = (bytes + 511) / 512;
    return (sectors + unit - 1) / unit * unit;
}

// FREE EXTENT LIST
// Sorted by start; extents never overlap or touch. When full, the smallest
// extent is forgotten: its space is lost until the metaslab is loaded again,
// but never handed out twice.

fn insertAt(st: *State, at: usize, e: Extent) void {
    var i = st.nfree;
    while (i > at) : (i -= 1) st.free[i] = st.free[i - 1];
    st.free[at] = e;
    st.nfree += 1;
}

// Drops n extents starting at index at
fn removeRun(st: *State, at: usize, n: usize) void {
    var i = at;
    while (i + n < st.nfree) : (i += 1) st.free[i] = st.free[i + n];
    st.nfree -= n;
}

// Marks [start, start + len) free, merging with what it touches
fn insertRange(st: *State, start: u64, len: u64) void {
    if (len == 0) return;
    var new_start = start;
    var new_end = start + len;

    // The first extent reaching the new one, then all it covers or touches:
    var i: usize = 0;
    while (i < st.nfree and st.free[i].start + st.free[i].len < new_start) i += 1;
    var j = i;
    while (j < st.nfree and st.free[j].start <= new_end) : (j += 1) {
        new_start = @min(new_start, st.free[j].start);
        new_end = @max(new_end, st.free[j].start + st.free[j].len);
    }
    const merged = Extent{ .start = new_start, .len = new_end - new_start };

    if (j > i) {
        st.free[i] = merged;
        removeRun(st, i + 1, j - i - 1);
        return;
    }

    if (st.nfree == core.max_extents) {
        var smallest: usize = 0;
        for (st.free[0..st.nfree], 0..) |e, k| {
            if (e.len < st.free[smallest].len) smallest = k;
        }
        // The new one is the least useful:
        if (merged.len <= st.free[smallest].len) return;
        removeRun(st, smallest, 1);
        if (smallest < i) i -= 1;
    }
    insertAt(st, i, merged);
}

// Marks [start, start + len) in use: whatever part of it was free is cut out
fn removeRange(st: *State, start: u64, len: u64) void {
    const end = start + len;
    var i: usize = 0;
    while (i < st.nfree) {
        const e = st.free[i];
        const e_end = e.start + e.len;
        if (e_end <= start) {
            i += 1;
            continue;
        }
        if (e.start >= end) break;

        const keep_left = e.start < start;
        const keep_right = e_end > end;
        if (keep_left and keep_right) {
            // The range is inside this extent; two pieces remain:
            const left = Extent{ .start = e.start, .len = start - e.start };
            const right = Extent{ .start = end, .len = e_end - end };
            if (st.nfree < core.max_extents) {
                insertAt(st, i + 1, right);
                st.free[i] = left;
            } else {
                st.free[i] = if (left.len >= right.len) left else right;
            }
            break;
        } else if (keep_left) {
            st.free[i].len = start - e.start;
            i += 1;
        } else if (keep_right) {
            st.free[i] = .{ .start = end, .len = e_end - end };
            break;
        } else {
            removeRun(st, i, 1);
        }
    }
}

// First fit, so the lowest addresses fill first: takes sectors from the
// first extent big enough and returns where they start
fn takeFree(st: *State, sectors: u64) ?u64 {
    var i: usize = 0;
    while (i < st.nfree) : (i += 1) {
        const e = st.free[i];
        if (e.len < sectors) continue;
        if (e.len == sectors) {
            removeRun(st, i, 1);
        } else {
            st.free[i] = .{ .start = e.start + sectors, .len = e.len - sectors };
        }
        return e.start;
    }
    return null;
}

// LOADING A METASLAB

// The space map object of metaslab id, from the metaslab array in the MOS;
// 0 when the metaslab was never used
fn metaslabObject(v: *core.Volume, id: u64) Error!u64 {
    var dn: core.DnodePhys = undefined;
    try tree.getObjectIn(v, &v.mos_meta, v.alloc.ms_array_obj, &dn, &core.sm_buf);
    if (dn.dn_type != tree.DMU_OT_OBJECT_ARRAY) return error.DeviceError;
    const bs = @as(u64, dn.dn_datablkszsec) * 512;
    if (bs < 8 or bs > core.max_block) return error.DeviceError;

    const at = id * 8;
    const blkid = at / bs;
    if (blkid > dn.dn_maxblkid) return 0; // past the end of the array
    try tree.readObjectBlock(v, &dn, blkid, &core.sm_buf);
    const off: usize = @intCast(at % bs);
    return std.mem.readInt(u64, core.sm_buf[off..][0..8], .little);
}

// Applies the entries in bytes (whole 8-byte words) to the free list.
// One-word entry: bit 63 clear, offset in bits 16..62, type in bit 15
// (0 alloc, 1 free), run - 1 in bits 0..14. Offset and run are in
// allocation units, the offset from the start of the metaslab.
// Bits 63:62 = 2 is a debug entry (skipped), 3 a two-word entry.
fn applyEntries(st: *State, bytes: []const u8, ms_start: u64) Error!void {
    const unit_shift: u32 = st.ashift - 9;
    var i: usize = 0;
    while (i + 8 <= bytes.len) : (i += 8) {
        const w = std.mem.readInt(u64, bytes[i..][0..8], .little);
        switch (w >> 62) {
            2 => continue,
            3 => return error.NotSupported,
            else => {},
        }
        const start = ms_start + shl((w >> 16) & sm_offset_mask, unit_shift);
        const len = shl((w & sm_run_mask) + 1, unit_shift);
        if ((w >> 15) & 1 == 0) {
            removeRange(st, start, len);
        } else {
            insertRange(st, start, len);
        }
    }
}

fn replaySpaceMap(v: *core.Volume, object: u64, ms_start: u64) Error!void {
    var dn: core.DnodePhys = undefined;
    try tree.getObjectIn(v, &v.mos_meta, object, &dn, &core.sm_buf);
    if (dn.dn_type != tree.DMU_OT_SPACE_MAP or dn.dn_bonustype != tree.DMU_OT_SPACE_MAP_HEADER) {
        return error.DeviceError;
    }
    // space_map_phys_t: smp_length (log bytes) at 8, smp_alloc at 16:
    const b = dn.bonus();
    if (b.len < 24) return error.DeviceError;
    const length = std.mem.readInt(u64, b[8..16], .little);
    const bs = @as(u64, dn.dn_datablkszsec) * 512;
    if (bs == 0 or bs > core.max_block) return error.DeviceError;

    var done: u64 = 0;
    var blkid: u64 = 0;
    while (done < length) : (blkid += 1) {
        try tree.readObjectBlock(v, &dn, blkid, &core.sm_buf);
        const n: usize = @intCast(@min(bs, length - done));
        try applyEntries(&v.alloc, core.sm_buf[0..n], ms_start);
        done += n;
    }
}

// Makes metaslab id the loaded one: all free, minus the allocs of its space
// map, minus what this transaction group allocated and has not yet logged
fn loadMetaslab(v: *core.Volume, id: u64) Error!void {
    const st = &v.alloc;
    const sectors = msSectors(st);
    const ms_start = id * sectors;

    st.active = core.no_metaslab; // not usable until the replay is done
    st.free[0] = .{ .start = ms_start, .len = sectors };
    st.nfree = 1;

    const object = try metaslabObject(v, id);
    if (object != 0) try replaySpaceMap(v, object, ms_start);

    for (st.allocs[0..st.nallocs]) |a| {
        if (a.start >= ms_start and a.start < ms_start + sectors) removeRange(st, a.start, a.len);
    }
    st.active = id;
}

// INTERFACE

/// Readies the allocator from the pool configuration in the first label.
/// No metaslab is read yet: the first alloc loads one.
/// Fails (leaving the allocator not ready) for pools it can't allocate in:
/// mirrors, RAID-Z, and ashift above 10.
pub fn init(v: *core.Volume) Error!void {
    const st = &v.alloc;
    st.ready = false;
    st.active = core.no_metaslab;
    st.nfree = 0;
    st.nallocs = 0;
    st.nfrees = 0;

    // The static buffer is free at mount time:
    const raw = core.mos_buf[0..vdev.NVLIST_SIZE];
    try core.devRead(v.dev, v.start + vdev.NVLIST_OFFSET / 512, vdev.NVLIST_SIZE / 512, raw);
    const info = try nvlist.parseVdevTree(raw);

    if (info.has_children) return error.NotSupported;
    if (info.ashift < 9 or info.ashift > 10) return error.NotSupported;
    if (info.metaslab_shift < 17 or info.metaslab_shift > 40) return error.DeviceError;
    if (info.asize / 512 > v.total_sectors) return error.DeviceError;
    const ms_count = info.asize >> @as(u6, @intCast(info.metaslab_shift));
    if (ms_count == 0) return error.DeviceError;

    v.pool_name = info.name;
    st.vdev_id = info.id;
    st.ashift = @intCast(info.ashift);
    st.ms_shift = @intCast(info.metaslab_shift);
    st.ms_count = ms_count;
    st.ms_array_obj = info.metaslab_array;
    st.ready = true;
}

/// Bytes in use: the sum of smp_alloc in the space map headers
pub fn allocatedBytes(v: *core.Volume) Error!u64 {
    var total: u64 = 0;
    var id: u64 = 0;
    while (id < v.alloc.ms_count) : (id += 1) {
        const object = try metaslabObject(v, id);
        if (object == 0) continue;
        var dn: core.DnodePhys = undefined;
        try tree.getObjectIn(v, &v.mos_meta, object, &dn, &core.sm_buf);
        const b = dn.bonus();
        if (dn.dn_type != tree.DMU_OT_SPACE_MAP or b.len < 24) return error.DeviceError;
        total +%= std.mem.readInt(u64, b[16..24], .little);
    }
    return total;
}

/// Bytes the metaslabs hold
pub fn capacityBytes(v: *const core.Volume) u64 {
    return v.alloc.ms_count << @as(u6, @intCast(v.alloc.ms_shift));
}

/// Finds free space for a block of bytes (rounded up to whole allocation
/// units) and returns its address.
/// The space belongs to the transaction group until commitDone; rollbackTo
/// gives it back.
/// When the loaded metaslab is full, may read space maps into core.sm_buf,
/// a buffer of its own: the caller buffers are safe.
pub fn alloc(v: *core.Volume, bytes: u64) Error!core.Dva {
    const st = &v.alloc;
    if (!st.ready) return error.NotSupported;
    if (bytes == 0) return error.InvalidArgument;
    const sectors = sectorsFor(st, bytes);
    if (sectors > max_asize_sectors) return error.InvalidArgument;

    // The loaded metaslab first, then each of the others in turn:
    var id: u64 = if (st.active == core.no_metaslab) 0 else st.active;
    var tried: u64 = 0;
    while (tried < st.ms_count) : (tried += 1) {
        if (st.active != id) try loadMetaslab(v, id);
        if (takeFree(st, sectors)) |start| {
            if (!record(st, &st.allocs, &st.nallocs, st.flushed_allocs, .{ .start = start, .len = sectors })) {
                // No room to record it, so it goes back:
                insertRange(st, start, sectors);
                return txg_full;
            }
            return core.Dva.make(st.vdev_id, sectors, start);
        }
        id = (id + 1) % st.ms_count;
    }
    return error.DiskFull;
}

// Adds an extent to a transaction group list: onto the last entry when it
// follows it in the same metaslab (consecutive blocks make one entry), else
// as an entry of its own. False when the list is full. The first flushed
// entries are in the space maps already and stay as they are.
fn record(st: *const State, list: []Extent, count: *usize, flushed: usize, e: Extent) bool {
    if (count.* > flushed) {
        const last = &list[count.* - 1];
        const per = msSectors(st);
        if (last.start + last.len == e.start and last.start / per == e.start / per) {
            last.len += e.len;
            return true;
        }
    }
    if (count.* >= list.len) return false;
    list[count.*] = e;
    count.* += 1;
    return true;
}

/// Gives back the block alloc just returned, when it could not be used
pub fn undoLast(v: *core.Volume, dva: core.Dva) void {
    const st = &v.alloc;
    if (st.nallocs == 0) return;
    const start = dva.offsetSectors();
    const len = dva.asizeSectors();
    const last = &st.allocs[st.nallocs - 1];
    // Not the latest:
    if (last.start + last.len != start + len or last.len < len) return;
    last.len -= len;
    if (last.len == 0) st.nallocs -= 1;
    if (inLoaded(st, .{ .start = start, .len = len })) insertRange(st, start, len);
}

/// Records that the block dva names is no longer used. The space comes back
/// at commitDone, not before: the previous uberblock still points at it.
pub fn free(v: *core.Volume, dva: core.Dva) Error!void {
    if (dva.isEmpty()) return; // a hole
    const st = &v.alloc;
    if (!st.ready or dva.isGang() or dva.vdevId() != st.vdev_id) return error.NotSupported;

    const start = dva.offsetSectors();
    const len = dva.asizeSectors();
    if (len == 0 or start + len > st.ms_count * msSectors(st)) return error.DeviceError;
    if (!record(st, &st.frees, &st.nfrees, st.flushed_frees, .{ .start = start, .len = len })) return txg_full;
}

/// Frees every copy of the block bp points to (metadata usually has two)
pub fn freeBlock(v: *core.Volume, bp: core.BlockPointer) Error!void {
    if (bp.isEmbedded()) return; // its data is in the pointer
    var copies: usize = 0;
    for (bp.blk_dva) |d| {
        if (!d.isEmpty()) copies += 1;
    }
    if (v.alloc.nfrees + copies > core.max_pending) return txg_full;
    for (bp.blk_dva) |d| try free(v, d);
    account(v, bp, -1);
}

/// How many more entries this transaction group can record, allocating or
/// freeing, before it has to commit. Blocks written one after another share
/// an entry, so this is a floor.
pub fn room(v: *const core.Volume) usize {
    return core.max_pending - @max(v.alloc.nallocs, v.alloc.nfrees);
}

fn inLoaded(st: *const State, e: Extent) bool {
    if (st.active == core.no_metaslab) return false;
    const lo = st.active * msSectors(st);
    return e.start >= lo and e.start < lo + msSectors(st);
}

/// Call once the transaction group, with its space map changes, is on disk:
/// what it freed becomes usable and the lists start over
pub fn commitDone(v: *core.Volume) void {
    const st = &v.alloc;
    for (st.frees[0..st.nfrees]) |f| {
        // Frees in other metaslabs are in their space maps by now:
        if (inLoaded(st, f)) insertRange(st, f.start, f.len);
    }
    st.nallocs = 0;
    st.nfrees = 0;
    st.flushed_allocs = 0;
    st.flushed_frees = 0;
    st.rewriting = false;
    st.rewrite_from = 0;
    st.delta = .{ .{}, .{} };
}

/// Counts a block written (sign 1) or freed (-1) in the object set being
/// written, as allocated bytes (all copies), physical, and uncompressed size
pub fn account(v: *core.Volume, bp: core.BlockPointer, sign: i64) void {
    if (bp.isHole() or bp.isEmbedded()) return;
    var used: u64 = 0;
    for (bp.blk_dva) |d| used += d.getAsBytes();
    const d = &v.alloc.delta[@intFromBool(v.alloc.mos)];
    d.used += sign * @as(i64, @intCast(used));
    d.comp += sign * @as(i64, @intCast(bp.physicalSize()));
    // "Uncompressed": logical size for file data, physical for metadata:
    const data = bp.getLevel() == 0 and bp.getType() == tree.DMU_OT_PLAIN_FILE_CONTENTS;
    d.uncomp += sign * @as(i64, @intCast(if (data) bp.logicalSize() else bp.physicalSize()));
}

/// Whether blocks written from now on belong to the MOS; returns the old value
pub fn setMos(v: *core.Volume, mos: bool) bool {
    const was = v.alloc.mos;
    v.alloc.mos = mos;
    return was;
}

/// What the transaction group had recorded at one moment
pub const Mark = struct {
    delta: [2]core.Delta = .{ .{}, .{} },
    nallocs: usize,
    last_alloc_len: u64, // the last entry can grow after the mark by joining
    nfrees: usize,
    last_free_len: u64,
};

pub fn mark(v: *const core.Volume) Mark {
    const st = &v.alloc;
    return .{
        .delta = st.delta,
        .nallocs = st.nallocs,
        .last_alloc_len = if (st.nallocs > 0) st.allocs[st.nallocs - 1].len else 0,
        .nfrees = st.nfrees,
        .last_free_len = if (st.nfrees > 0) st.frees[st.nfrees - 1].len else 0,
    };
}

/// Undoes what was allocated and freed since the mark: the space allocated is
/// free again and the frees never happened.
/// For an operation that failed halfway; what earlier operations of the
/// group did stays.
pub fn rollbackTo(v: *core.Volume, m: Mark) void {
    const st = &v.alloc;
    st.delta = m.delta;

    while (st.nallocs > m.nallocs) {
        st.nallocs -= 1;
        const a = st.allocs[st.nallocs];
        if (inLoaded(st, a)) insertRange(st, a.start, a.len);
    }
    if (st.nallocs > 0) {
        const last = &st.allocs[st.nallocs - 1];
        if (last.len > m.last_alloc_len) {
            const extra = Extent{ .start = last.start + m.last_alloc_len, .len = last.len - m.last_alloc_len };
            last.len = m.last_alloc_len;
            if (inLoaded(st, extra)) insertRange(st, extra.start, extra.len);
        }
    }

    if (st.nfrees > m.nfrees) st.nfrees = m.nfrees;
    if (st.nfrees > 0) {
        const last = &st.frees[st.nfrees - 1];
        if (last.len > m.last_free_len) last.len = m.last_free_len;
    }
}

/// Gives up the whole transaction group before its commit
pub fn rollback(v: *core.Volume) void {
    rollbackTo(v, .{ .nallocs = 0, .last_alloc_len = 0, .nfrees = 0, .last_free_len = 0 });
}

// FOR THE COMMIT
// Used by zfs_commit.zig.

/// The metaslab a sector (counted like a DVA offset) is in
pub fn metaslabOf(v: *const core.Volume, sector: u64) u64 {
    return sector / msSectors(&v.alloc);
}

pub fn metaslabStart(v: *const core.Volume, id: u64) u64 {
    return id * msSectors(&v.alloc);
}

/// Whether bp is a block the commit flush made itself, and so can be
/// overwritten in place: born in this transaction group, one copy, and
/// allocated since the flush began. Only working copies of the tree point to
/// such a block, never the tree the volume holds, so a failed flush leaves
/// nothing pointing to a block with the wrong checksum.
pub fn ownedByCommit(v: *const core.Volume, bp: core.BlockPointer) bool {
    const st = &v.alloc;
    if (!st.rewriting or bp.isHole() or bp.isEmbedded()) return false;
    if (bp.blk_birth != v.openTxg()) return false;
    if (!bp.blk_dva[1].isEmpty() or !bp.blk_dva[2].isEmpty()) return false;
    const dva = bp.blk_dva[0];
    if (dva.isGang() or dva.vdevId() != st.vdev_id) return false;

    const start = dva.offsetSectors();
    const end = start + dva.asizeSectors();
    var i = st.rewrite_from;
    while (i < st.nallocs) : (i += 1) {
        const e = st.allocs[i];
        if (start >= e.start and end <= e.start + e.len) return true;
    }
    return false;
}

/// The state a flush started from, to return to on failure
pub const Flush = struct {
    start: Mark,
    flushed_allocs: usize,
    flushed_frees: usize,
};

/// Starts the commit flush: from now on, blocks it allocates are
/// overwritten in place when it touches them again
pub fn beginFlush(v: *core.Volume) Flush {
    const st = &v.alloc;
    const f = Flush{
        .start = mark(v),
        .flushed_allocs = st.flushed_allocs,
        .flushed_frees = st.flushed_frees,
    };
    st.rewriting = true;
    st.rewrite_from = st.nallocs;
    return f;
}

/// Undoes everything a failed flush allocated and freed
pub fn abortFlush(v: *core.Volume, f: Flush) void {
    const st = &v.alloc;
    rollbackTo(v, f.start);
    st.flushed_allocs = f.flushed_allocs;
    st.flushed_frees = f.flushed_frees;
    st.rewriting = false;
    st.rewrite_from = 0;
}
