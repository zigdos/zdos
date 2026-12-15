const core = @import("zfs_core.zig");
const vdev = @import("zfs_vdev.zig");
const alloc = @import("zfs_alloc.zig");
const cow = @import("zfs_cow.zig");
const smap = @import("zfs_smap.zig");
const cache = @import("zfs_cache.zig");
const pend = @import("zfs_pend.zig");
const share = @import("zfs_share.zig");
const acct = @import("zfs_acct.zig");
const std = @import("std");

const Error = core.Error;
const Dnode = core.DnodePhys;

// COMMIT
//
// Committing a transaction group:
//   0. store the changed dnodes (waiting ones and those of open files) in
//      the object set, and carry that up to the dataset in the MOS,
//   1. update the DSL space counters (zfs_acct.zig) and record the allocs
//      and frees in the space maps; these are in the MOS, so this makes
//      new blocks to record (from the second pass on, blocks the flush
//      made are overwritten in place, so the passes shrink and end); the
//      MOS block is written last in each pass,
//   2. Device.flush,
//   3. write the new uberblock to the four labels (the commit point),
//   4. only then replace the MOS meta-dnode, uberblock, and allocator
//      lists in memory.
// Until step 3 the pool of the old uberblock is untouched: a failure
// undoes the flush and the commit can be retried.

/// Entries of each allocator list kept free beyond what commitNeeds counts.
/// Before a change, commit first when needsCommit says so.
pub const headroom = 32;

const max_passes = 16;

/// Whether changes recording up to entries entries in the allocator lists
/// would leave too little room for the commit
pub fn needsCommit(v: *const core.Volume, entries: usize) bool {
    return alloc.room(v) < entries + commitNeeds(v) + headroom;
}

// Records the allocs and frees of the transaction group in the space maps
// and the space counters (working MOS mos) and writes the MOS block,
// pass after pass until one records nothing new. Returns the MOS block.
fn flush(v: *core.Volume, mos: *Dnode) Error!core.BlockPointer {
    const st = &v.alloc;
    const was = alloc.setMos(v, true);
    defer _ = alloc.setMos(v, was);
    var base: acct.Base = .{};
    try acct.load(v, mos, &base);

    var root = v.active_uberblock.ub_rootbp;
    var written = false;
    var counted: core.Delta = .{}; // MOS space as last written to the counters
    var settle: u32 = 0; // counter-only passes: in-place rewrites change sizes
    var pass: u32 = 0;
    while (true) {
        const r = smap.Range{
            .a0 = st.flushed_allocs,
            .a1 = st.nallocs,
            .f0 = st.flushed_frees,
            .f1 = st.nfrees,
        };
        const meta = st.delta[1];
        if (written and r.a0 == r.a1 and r.f0 == r.f1) {
            // Nothing new since the last pass:
            if (std.meta.eql(meta, counted) or settle == 3) return root;
            settle += 1;
        }

        pass += 1;
        if (pass > max_passes) return error.DeviceError;

        // These entries belong to this pass; what it makes comes after:
        st.flushed_allocs = r.a1;
        st.flushed_frees = r.f1;
        try acct.store(v, mos, &base, st.delta[0], meta);
        counted = meta;
        try smap.apply(v, mos, r);
        root = try cow.writeObjset(v, root, mos);
        written = true;
    }
}

// Writes the uberblock to its slot (txg mod 128) in each label. A mount
// reads the first label, so that write must succeed; others may fail.
fn writeUberblock(v: *core.Volume, ub: core.Uberblock) Error!void {
    const psize = vdev.vdevPsize(v.total_sectors);
    const slot: u64 = ub.ub_txg % vdev.UBERBLOCK_COUNT;
    var buf: [vdev.UBERBLOCK_SIZE]u8 = undefined;

    var l: u64 = 0;
    while (l < 4) : (l += 1) {
        const at = vdev.labelStart(psize, l) + vdev.UBERBLOCK_ARRAY_OFFSET + slot * @as(u64, vdev.UBERBLOCK_SIZE);
        vdev.encodeUberblock(ub, at, &buf);
        core.devWrite(v.dev, v.start + at / 512, vdev.UBERBLOCK_SIZE / 512, &buf) catch |err| {
            if (l == 0) return err;
            continue;
        };
        cache.invalidate(v.dev.ctx, v.start + at / 512, vdev.UBERBLOCK_SIZE);
    }
}

// Most handles open for writing: the open file limit of filesystems.zig
const max_writers = 128;

// Bytes of the extents of an allocator list
fn bytesOf(list: []const core.Extent) u64 {
    var n: u64 = 0;
    for (list) |e| n += e.len * 512;
    return n;
}

/// Room in the allocator lists the commit needs for what is waiting now:
/// an alloc and a free per dnode block (and an indirect block above it);
/// the rest of the tree, the MOS, and the space maps are blocks it
/// rewrites in place
pub fn commitNeeds(v: *const core.Volume) usize {
    var refs: [pend.max_entries]core.FsRef = undefined;
    const n = pend.collect(v, &refs);
    var files: [max_writers]*core.File = undefined;
    const nf = share.dirtyWriters(v, &files);
    const per_block: u64 = @max(1, v.fs_meta.dn_datablkszsec);
    var blocks: [pend.max_entries + max_writers]u64 = undefined;
    var nb: usize = 0;
    for (0..n + nf) |i| {
        const id = if (i < n) refs[i].id else files[i - n].object_id;
        const b = id / per_block;
        if (std.mem.indexOfScalar(u64, blocks[0..nb], b) == null) {
            blocks[nb] = b;
            nb += 1;
        }
    }
    return 40 + 2 * nb;
}

/// Commits everything changed since the last commit: the waiting dnodes
/// (zfs_pend.zig) and those of files open for writing go into the tree,
/// then the space maps, the MOS, and the uberblock. All or nothing: a
/// failure leaves the volume as it was, and the commit can be repeated.
/// Does nothing when nothing has changed.
/// Uses core.block_buf and core.cow_buf.
pub fn commit(v: *core.Volume) Error!void {
    if (!v.writable) return error.WriteProtected;
    const st = &v.alloc;

    var refs: [pend.max_entries + max_writers]core.FsRef = undefined;
    var n = pend.collect(v, &refs);
    var files: [max_writers]*core.File = undefined;
    const nf = share.dirtyWriters(v, &files);
    for (files[0..nf]) |f| {
        // The handle dnode is newer than a waiting one of the same object:
        for (refs[0..n]) |*r| {
            if (r.id == f.object_id) {
                r.dn = &f.dnode;
                break;
            }
        } else {
            refs[n] = .{ .id = f.object_id, .dn = &f.dnode };
            n += 1;
        }
    }
    if (n == 0 and st.nallocs == 0 and st.nfrees == 0) return;
    std.sort.insertion(core.FsRef, refs[0..n], {}, struct {
        fn less(_: void, a: core.FsRef, b: core.FsRef) bool {
            return a.id < b.id;
        }
    }.less);

    // From here on, blocks the commit makes are rewritten in place when it
    // touches them again; only its working copies point to them until the end:
    const saved = .{ v.fs_meta, v.fs_bp, v.mos_meta };
    const start = alloc.beginFlush(v);
    errdefer {
        alloc.abortFlush(v, start);
        v.fs_meta = saved[0];
        v.fs_bp = saved[1];
        v.mos_meta = saved[2];
        v.tree_gen +%= 1;
    }
    if (n > 0) try cow.syncFsObjects(v, refs[0..n]);

    var mos = v.mos_meta; // working copy, put in the volume at the end
    const root = try flush(v, &mos);
    try core.devFlush(v.dev);

    var ub = v.active_uberblock;
    ub.ub_txg = v.openTxg();
    ub.ub_timestamp = @max(core.unixTime(), v.active_uberblock.ub_timestamp + 1);
    ub.ub_rootbp = root;
    try writeUberblock(v, ub);

    // Committed; nothing below can fail:
    core.devFlush(v.dev) catch {};
    v.mos_meta = mos;
    v.active_uberblock = ub;
    v.allocated = (v.allocated + bytesOf(st.allocs[0..st.nallocs])) -| bytesOf(st.frees[0..st.nfrees]);
    alloc.commitDone(v);
    pend.drop(v);
    for (files[0..nf]) |f| f.dirty = false;
}
