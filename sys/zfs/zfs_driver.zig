const std = @import("std");
const core = @import("zfs_core.zig");
const vdev = @import("zfs_vdev.zig");
const tree = @import("zfs_tree.zig");
const zap = @import("zfs_zap.zig");
const alloc = @import("zfs_alloc.zig");
const cow = @import("zfs_cow.zig");
const pool_commit = @import("zfs_commit.zig");
const share = @import("zfs_share.zig");
const ops = @import("zfs_ops.zig");
const attr = @import("zfs_attr.zig");
const cache = @import("zfs_cache.zig");
const pend = @import("zfs_pend.zig");
const platform = @import("../common/fscommon.zig").platform;

pub const Device = core.Device;
pub const Volume = core.Volume;
pub const File = core.File;
pub const Dir = core.Dir;
pub const Error = core.Error;

// Object types (dmu_object_type) of ZPL objects and their bonus buffers
const DMU_OT_ZNODE = 17;
const DMU_OT_PLAIN_FILE_CONTENTS = 19;
const DMU_OT_DIRECTORY_CONTENTS = 20;
const DMU_OT_SA = 44;

// Directory entry value: the object number, with the type in the top 4 bits
const dirent_object_mask: u64 = (1 << 48) - 1;

pub fn mount(dev: Device, start: u64, sectors: u64) ?Volume {
    const uber = vdev.bootstrapPool(dev, start) catch return null;

    var vol = Volume{
        .dev = dev,
        .start = start,
        .total_sectors = sectors,
        .serial = @intCast(uber.ub_guid_sum & 0xFFFFFFFF),
        .pool_name = std.mem.zeroes([32]u8),
        .active_uberblock = uber,
        .mos_meta = undefined,
        .fs_meta = undefined,
        .root_obj = 0,
    };
    tree.readObjsetMeta(dev, start, uber.ub_rootbp, &vol.mos_meta) catch return null;
    openRootDataset(&vol) catch return null;

    // Writing needs the allocator; a pool it can't handle stays readable:
    alloc.init(&vol) catch {};
    vol.writable = vol.alloc.ready and !vol.has_snapshots and !vol.has_intent_log and
        vdev.labelsFound(vol.dev, vol.start, vol.total_sectors) and !hasActiveFeatures(&vol);
    if (vol.alloc.ready) vol.allocated = alloc.allocatedBytes(&vol) catch 0;
    return vol;
}

// Whether a feature list of the MOS (a ZAP in the object directory:
// feature name to reference count) has a feature in use.
// Anything unreadable counts as in use.
fn featureListInUse(v: *Volume, list: []const u8) bool {
    var dn: core.DnodePhys = undefined;
    tree.getObject(v, &v.mos_meta, 1, &dn) catch return true;
    const object = zap.lookup(v, &dn, list, false) catch |err| return err != error.NotFound;
    tree.getObject(v, &v.mos_meta, object, &dn) catch return true;

    var cursor: u64 = 0;
    var e: zap.Entry = .{};
    while (zap.next(v, &dn, &cursor, &e) catch return true) {
        if (e.value != 0) return true;
    }
    return false;
}

// A pool with active features may need more than this driver does:
// a log space map holds allocations outside the space maps appended to,
// and space map histograms need updating. Such a pool is read only.
fn hasActiveFeatures(v: *Volume) bool {
    return featureListInUse(v, "features_for_read") or featureListInUse(v, "features_for_write");
}

// The MOS object directory (object 1) names the root DSL directory;
// that names the head dataset, whose block pointer leads to its object set.
// There the master node (object 1) names the root directory.
fn openRootDataset(v: *Volume) Error!void {
    var dn: core.DnodePhys = undefined;
    try tree.getObject(v, &v.mos_meta, 1, &dn);
    const dsl_dir = try zap.lookup(v, &dn, "root_dataset", false);

    // dsl_dir_phys_t, dd_head_dataset_obj at 8:
    try tree.getObject(v, &v.mos_meta, dsl_dir, &dn);
    const dir_bonus = bonus(&dn);
    if (dir_bonus.len < 16) return error.DeviceError;
    const head = std.mem.readInt(u64, dir_bonus[8..16], .little);

    // dsl_dataset_phys_t, ds_bp at 128:
    try tree.getObject(v, &v.mos_meta, head, &dn);
    const ds_bonus = bonus(&dn);
    if (ds_bonus.len < 256) return error.DeviceError;
    // ds_prev_snap_txg at 16: blocks born up to it belong to the previous
    // snapshot and must never be freed. Every dataset is a clone of
    // $ORIGIN@$ORIGIN (txg 1, no blocks of ours), so only a later one counts:
    v.has_snapshots = std.mem.readInt(u64, ds_bonus[16..24], .little) > 1;
    const fs_bp = vdev.parseBlockPointer(ds_bonus[128..256]);
    try tree.readObjsetMeta(v.dev, v.start, fs_bp, &v.fs_meta);
    v.ds_obj = head;
    v.dir_obj = dsl_dir;
    v.fs_bp = fs_bp;
    // The object set block is still in block_buf: after the meta-dnode
    // (512 bytes) comes the intent log header, whose zh_log (at 16) points at
    // records not yet in the tree.
    // The next ZFS to mount would replay them over our writes:
    v.has_intent_log = fs_bp.logicalSize() >= 656 and
        !vdev.parseBlockPointer(core.block_buf[528..656]).isHole();

    try tree.getObject(v, &v.fs_meta, 1, &dn);
    v.root_obj = try zap.lookup(v, &dn, "ROOT", false);

    // $MOS directory, child of the root one (dd_child_dir_zapobj at 32):
    try tree.getObject(v, &v.mos_meta, dsl_dir, &dn);
    if (bonus(&dn).len < 40) return error.DeviceError;
    const children = std.mem.readInt(u64, bonus(&dn)[32..40], .little);
    if (children != 0) {
        try tree.getObject(v, &v.mos_meta, children, &dn);
        v.mos_dir_obj = zap.lookup(v, &dn, "$MOS", false) catch 0;
    }
}

// Bonus buffer of a dnode: after its block pointers
fn bonus(dn: *const core.DnodePhys) []const u8 {
    const bytes = std.mem.asBytes(dn);
    const at = 64 + 128 * @as(usize, @min(dn.dn_nblkptr, 3));
    return bytes[at..@min(at + dn.dn_bonuslen, bytes.len)];
}

// ZPL attributes of a file that the DOS calls need
const Attrs = struct {
    mode: u64,
    size: u64,
    uid: u64,
    gid: u64,
    links: u64,
    atime: u64, // seconds since 1970
    mtime: u64,
    ctime: u64,
    crtime: u64,
};

// System attributes (bonus type SA): a header (magic, layout, header size),
// then the attributes in layout order. Files the ZPL creates start with
// MODE SIZE GEN UID GID PARENT FLAGS (8 bytes each), ATIME MTIME CTIME
// CRTIME (16 each), and LINKS.
// ZPL version 4 and older: znode_phys_t (bonus type ZNODE).
fn attrsOf(dn: *const core.DnodePhys) Error!Attrs {
    const b = bonus(dn);
    const rd = struct {
        fn u64At(bytes: []const u8, at: usize) u64 {
            return std.mem.readInt(u64, bytes[at..][0..8], .little);
        }
    }.u64At;
    switch (dn.dn_bonustype) {
        DMU_OT_SA => {
            if (b.len < 8 or std.mem.readInt(u32, b[0..4], .little) != 0x2F505A) return error.DeviceError;
            const hdr: usize = @as(usize, std.mem.readInt(u16, b[4..6], .little) >> 10) * 8;
            if (hdr < 8 or b.len < hdr + 128) return error.DeviceError;
            return .{
                .mode = rd(b, hdr),
                .size = rd(b, hdr + 8),
                .uid = rd(b, hdr + 24),
                .gid = rd(b, hdr + 32),
                .atime = rd(b, hdr + 56),
                .mtime = rd(b, hdr + 72),
                .ctime = rd(b, hdr + 88),
                .crtime = rd(b, hdr + 104),
                .links = rd(b, hdr + 120),
            };
        },
        DMU_OT_ZNODE => {
            if (b.len < 144) return error.DeviceError;
            return .{
                .mode = rd(b, 72),
                .size = rd(b, 80),
                .uid = rd(b, 128),
                .gid = rd(b, 136),
                .atime = rd(b, 0),
                .mtime = rd(b, 16),
                .ctime = rd(b, 32),
                .crtime = rd(b, 48),
                .links = rd(b, 96),
            };
        },
        else => return error.NotSupported,
    }
}

const dnode_flag_used_bytes: u8 = 1;

// Directory entry of object obj, as the DOS calls show it
fn fillInfo(name: []const u8, obj: u64, dn: *const core.DnodePhys, out: *platform.EntryInfo) Error!void {
    const a = try attrsOf(dn);
    out.* = .{};
    const n = @min(name.len, out.name_buf.len);
    @memcpy(out.name_buf[0..n], name[0..n]);
    out.name_len = n;
    out.is_dir = dn.dn_type == DMU_OT_DIRECTORY_CONTENTS;
    out.attrs = if (a.mode & 0o222 == 0) platform.Attr.read_only else 0;
    out.size = if (out.is_dir) 0 else a.size;
    out.modified = core.dateTime(a.mtime);
    out.created = core.dateTime(a.crtime);
    out.accessed = core.dateTime(a.atime);
    out.unix = .{
        .mode = @truncate(a.mode),
        .uid = @truncate(a.uid),
        .gid = @truncate(a.gid),
        .ino = obj,
        .links = @truncate(a.links),
        .blocks = if (dn.dn_flags & dnode_flag_used_bytes != 0) dn.dn_used / 512 else dn.dn_used,
        .changed = core.dateTime(a.ctime),
    };
}

const Node = struct {
    obj: u64,
    dn: core.DnodePhys,
};

// A path split into its directory and its own name
const Split = struct {
    parent: []const u8,
    leaf: []const u8,
};

fn splitPath(path: []const u8) Error!Split {
    var end = path.len;
    while (end > 0 and (path[end - 1] == '\\' or path[end - 1] == '/')) end -= 1;
    var start = end;
    while (start > 0 and path[start - 1] != '\\' and path[start - 1] != '/') start -= 1;
    if (start == end) return error.InvalidName;
    return .{ .parent = path[0..start], .leaf = path[start..end] };
}

// The last component of a path ("" for the root)
fn lastName(path: []const u8) []const u8 {
    var name: []const u8 = "";
    var it = std.mem.tokenizeAny(u8, path, "\\/");
    while (it.next()) |segment| name = segment;
    return name;
}

// The directory for a new name; PathNotFound if missing or not a directory
fn resolveParent(v: *Volume, parent_path: []const u8) Error!Node {
    const node = resolve(v, parent_path) catch |err| return if (err == error.NotFound) error.PathNotFound else err;
    if (node.dn.dn_type != DMU_OT_DIRECTORY_CONTENTS) return error.PathNotFound;
    return node;
}

// The object a path names, from the root directory ("" or "/" is the root)
fn resolve(v: *Volume, path: []const u8) Error!Node {
    var node: Node = .{ .obj = v.root_obj, .dn = undefined };
    try pend.get(v, node.obj, &node.dn);
    var it = std.mem.tokenizeAny(u8, path, "\\/");
    while (it.next()) |segment| {
        const last = it.peek() == null;
        if (node.dn.dn_type != DMU_OT_DIRECTORY_CONTENTS) return error.PathNotFound;
        const value = zap.lookup(v, &node.dn, segment, true) catch |err| {
            return if (err == error.NotFound and !last) error.PathNotFound else err;
        };
        node.obj = value & dirent_object_mask;
        try pend.get(v, node.obj, &node.dn);
    }
    return node;
}

// WHEN CHANGES REACH THE DISK
// A transaction group is committed when a change ends with no file open for
// writing (including when the last such file closes), on a file commit, and
// at sync (shutdown). Until then, changes wait in memory (zfs_pend.zig and
// the dnodes of open files) and in blocks not yet pointed to.

// After a change: commits unless a file is still open for writing
fn changeDone(v: *Volume) Error!void {
    if (v.writers == 0) try pool_commit.commit(v);
}

// Stores a changed dnode, then calls changeDone.
// Not for files open for writing: their handles store their own copy.
fn storeChanged(v: *Volume, obj: u64, dn: *const core.DnodePhys) Error!void {
    try ops.makeRoom(v, 1, 0);
    try pend.put(v, obj, dn);
    try changeDone(v);
}

// WRITING
// What the DOS calls need on top of zfs_cow.zig and zfs_commit.zig

// Blocks per write step, so it adds few entries to the allocator lists
const chunk_blocks = 64;

// Whether opening in this mode can change the file.
// The only read-only platform mode is the one named "read".
fn modeWrites(mode: platform.OpenMode) bool {
    return !std.mem.eql(u8, @tagName(mode), "read");
}

// Offsets of the size and times in the bonus buffer, as attrsOf reads them
const AttrAt = struct {
    size: usize,
    mtime: usize,
    ctime: usize,
};

fn attrAt(dn: *const core.DnodePhys) Error!AttrAt {
    const b = bonus(dn);
    switch (dn.dn_bonustype) {
        DMU_OT_SA => {
            if (b.len < 8 or std.mem.readInt(u32, b[0..4], .little) != 0x2F505A) return error.DeviceError;
            const hdr: usize = @as(usize, std.mem.readInt(u16, b[4..6], .little) >> 10) * 8;
            if (hdr < 8 or b.len < hdr + 120) return error.DeviceError;
            return .{ .size = hdr + 8, .mtime = hdr + 72, .ctime = hdr + 88 };
        },
        DMU_OT_ZNODE => {
            if (b.len < 88) return error.DeviceError;
            return .{ .size = 80, .mtime = 16, .ctime = 32 };
        },
        else => return error.NotSupported,
    }
}

// Sets the size and the modified and changed times of a content change
// (seconds, then 0 nanoseconds) in the bonus buffer of the dnode
fn touch(dn: *core.DnodePhys, size: u64, now: u64) Error!void {
    const at = try attrAt(dn);
    const base = 64 + 128 * @as(usize, @min(dn.dn_nblkptr, 3));
    const bytes = std.mem.asBytes(dn);
    std.mem.writeInt(u64, bytes[base + at.size ..][0..8], size, .little);
    std.mem.writeInt(u64, bytes[base + at.mtime ..][0..8], now, .little);
    std.mem.writeInt(u64, bytes[base + at.mtime + 8 ..][0..8], 0, .little);
    std.mem.writeInt(u64, bytes[base + at.ctime ..][0..8], now, .little);
    std.mem.writeInt(u64, bytes[base + at.ctime + 8 ..][0..8], 0, .little);
}

fn blockSize(dn: *const core.DnodePhys) Error!usize {
    const size = @as(usize, dn.dn_datablkszsec) * 512;
    if (size == 0 or size > core.max_block) return error.DeviceError;
    return size;
}

// Block blkid of the file into out (bs bytes); zeros past the last block
fn loadBlock(v: *Volume, dn: *const core.DnodePhys, blkid: u64, bs: usize, out: []u8) Error!void {
    const image = out[0..bs];
    if (blkid > dn.dn_maxblkid) {
        @memset(image, 0);
    } else {
        try tree.readObjectBlock(v, dn, blkid, image);
    }
}

// Commits the pool, including the changes of the open file
fn persist(f: *File) Error!void {
    try pool_commit.commit(f.v);
}

// A file of at most one block gets a bigger block as it grows (up to this),
// as in ZFS: a small file then needs no indirect block
const grow_limit = 128 * 1024;

// Block size for a file to hold end bytes
fn grownBlockSize(dn: *const core.DnodePhys, bs: usize, end: u64) usize {
    // Several blocks or levels, all blocks of one size:
    if (dn.dn_maxblkid != 0 or dn.dn_nlevels != 1) return bs;
    var size = bs;
    while (size < grow_limit and size < end) size *= 2;
    return size;
}

// HELD AND STAGED BLOCKS

// A data block only partly written so far (a 64 KiB write into a 128 KiB
// block) waits here until writes fill it or its file does anything else.
// It then goes to disk once, not written, read back, and written again.
// The file size already counts it; a commit meanwhile stores a size past
// the written blocks, which reads as zeros there (as a hole does).
var hold_buf: [core.max_block]u8 align(8) = undefined;
var held: struct { file: ?*File = null, blkid: u64 = 0, bs: usize = 0 } = .{};

// Writes the held block into the file tree, committed with the file.
// The block stays held on failure.
fn flushHeld() Error!void {
    const f = held.file orelse return;
    const v = f.v;
    if (!v.writable) return error.WriteProtected;
    if (pool_commit.needsCommit(v, 16)) try persist(f);
    var dn = f.dnode;
    const m = alloc.mark(v);
    errdefer alloc.rollbackTo(v, m);
    try cow.writeBlockAt(v, &dn, held.blkid, hold_buf[0..held.bs], 1);
    f.dnode = dn;
    f.dirty = true;
    held.file = null;
}

fn holds(f: *const File) bool {
    const hf = held.file orelse return false;
    return hf == f;
}

fn flushHeldOf(f: *const File) Error!void {
    if (holds(f)) try flushHeld();
}

// Before a write, flushes a held block the write does not continue:
// one of another file, another block of this file, or the single block
// of this file before it grows (setBlockSize reads that from disk)
fn settleHeld(f: *File, len: usize) Error!void {
    const hf = held.file orelse return;
    if (hf == f) {
        const bs = try blockSize(&f.dnode);
        const grows = grownBlockSize(&f.dnode, bs, f.cursor + @as(u64, len)) != bs;
        if (!grows and held.bs == bs and held.blkid == f.cursor / bs) return;
    }
    try flushHeld();
}

// The last data block read, for the next read inside it (a 64 KiB read of
// a 128 KiB block then reads the disk once). Keyed by its block pointer:
// a changed block is a new one (copy-on-write), so the copy never goes stale.
var stage_buf: [core.max_block]u8 align(8) = undefined;
var stage: struct { ctx: ?*const anyopaque = null, start: u64 = 0, bp: core.BlockPointer = undefined } = .{};

fn staged(v: *const Volume, bp: core.BlockPointer) bool {
    return stage.ctx == v.dev.ctx and stage.start == v.start and
        std.mem.eql(u8, std.mem.asBytes(&stage.bp), std.mem.asBytes(&bp));
}

// Writes part of data at the cursor, as at most chunk_blocks blocks:
// a partly covered block keeps its bytes around the new ones, and whole
// blocks go together (cow.writeBlocks). All or nothing.
// Returns the bytes taken.
fn writeOnce(f: *File, data: []const u8) Error!usize {
    const v = f.v;
    var dn = f.dnode;
    const m = alloc.mark(v);
    errdefer alloc.rollbackTo(v, m);

    var bs = try blockSize(&dn);
    const want = grownBlockSize(&dn, bs, f.cursor + @as(u64, data.len));
    if (want != bs) {
        try cow.setBlockSize(v, &dn, want);
        bs = want;
    }
    const bs64: u64 = bs;
    const first_off: usize = @intCast(f.cursor % bs64);
    const len = @min(data.len, chunk_blocks * bs - first_off);
    const src = data[0..len];

    const blkid0 = f.cursor / bs64;
    var blkid = blkid0;
    var pos: usize = 0;

    // A failure undoes the blocks written: a block held before is held
    // again (an earlier write took its bytes), one this call began is not:
    const was_held = holds(f);
    errdefer {
        if (was_held) {
            held = .{ .file = f, .blkid = blkid0, .bs = bs };
        } else if (holds(f)) held.file = null;
    }
    if (first_off != 0 or len < bs) {
        // Into the held block (settleHeld left only this one, at the cursor);
        // to disk once full:
        const n = @min(len, bs - first_off);
        if (!holds(f)) try loadBlock(v, &dn, blkid, bs, &hold_buf);
        @memcpy(hold_buf[first_off..][0..n], src[0..n]);
        if (first_off + n == bs) {
            try cow.writeBlockAt(v, &dn, blkid, hold_buf[0..bs], 1);
            held.file = null;
        } else held = .{ .file = f, .blkid = blkid, .bs = bs };
        pos = n;
        blkid += 1;
    }
    const whole = (len - pos) / bs;
    if (whole > 0) {
        try cow.writeBlocks(v, &dn, blkid, src[pos..][0 .. whole * bs]);
        pos += whole * bs;
        blkid += @as(u64, whole);
    }
    // The last block, only begun: built in block_buf and held once nothing
    // can fail, as the errdefer above may still need hold_buf:
    const tail = pos < len;
    if (tail) {
        try loadBlock(v, &dn, blkid, bs, &core.block_buf);
        @memcpy(core.block_buf[0 .. len - pos], src[pos..len]);
    }

    const end = f.cursor + len;
    const new_size = @max(f.size, end);
    try touch(&dn, new_size, core.unixTime());
    if (tail) {
        @memcpy(hold_buf[0..bs], core.block_buf[0..bs]);
        held = .{ .file = f, .blkid = blkid, .bs = bs };
    }

    f.dnode = dn;
    f.size = new_size;
    f.cursor = end;
    f.dirty = true;
    return len;
}

// Entries a write of chunk_blocks blocks records: the blocks, which mostly
// join into one, and the indirect blocks above them
const chunk_entries = chunk_blocks + 16;

// writeOnce, committing the pool first when the allocator lists have no
// room (and again if that was not enough)
fn writeSome(f: *File, data: []const u8) Error!usize {
    try settleHeld(f, data.len);
    if (pool_commit.needsCommit(f.v, chunk_entries)) try persist(f);
    return writeOnce(f, data) catch |err| {
        if (err != error.OutOfMemory) return err;
        try persist(f);
        return writeOnce(f, data);
    };
}

pub fn forget(dev_ctx: *const anyopaque) void {
    if (held.file) |f| {
        if (f.v.dev.ctx == dev_ctx) held.file = null; // the disk is gone
    }
    if (stage.ctx == dev_ctx) stage.ctx = null;
    share.forget(dev_ctx);
    pend.forget(dev_ctx);
    cache.forget(dev_ctx);
}

pub fn openFile(v: *Volume, path: []const u8, mode: platform.OpenMode, f: *File) Error!void {
    const writing = modeWrites(mode);
    if (writing and !v.writable) return error.WriteProtected;

    // A missing file is created by the modes that write:
    var created = false;
    const node = resolve(v, path) catch |err| blk: {
        if (err != error.NotFound or !writing) return err;
        const p = try splitPath(path);
        const parent = try resolveParent(v, p.parent);
        const c = try ops.create(v, parent.obj, p.leaf, .file);
        created = true;
        break :blk Node{ .obj = c.obj, .dn = c.dn };
    };
    if (node.dn.dn_type == DMU_OT_DIRECTORY_CONTENTS) return error.IsADirectory;
    if (node.dn.dn_type != DMU_OT_PLAIN_FILE_CONTENTS) return error.AccessDenied;
    const a = try attrsOf(&node.dn);
    // A read-only file:
    if (writing and !created and a.mode & 0o222 == 0) return error.AccessDenied;

    try share.acquire(v, node.obj, writing, if (writing) f else null);

    f.in_use = true;
    f.v = v;
    f.dnode = node.dn;
    f.cursor = 0;
    f.object_id = node.obj;
    f.size = a.size;
    f.writable = writing;
    f.dirty = false;
    if (writing) v.writers += 1;

    // The last path component, the name fstat shows:
    const name = lastName(path);
    const n = @min(name.len, core.max_name);
    @memcpy(f.name_buf[0..n], name[0..n]);
    f.name_len = @intCast(n);

    // Opening to write empties the file (a new one is empty already):
    if (mode == .write and !created and f.size > 0) {
        setSize(f, 0) catch |err| {
            close(f) catch {};
            return err;
        };
    }
}

pub fn read(f: *File, buf: []u8) Error!usize {
    if (!f.in_use) return error.InvalidHandle;
    try flushHeldOf(f); // own bytes of this handle, not yet in the tree
    if (f.cursor >= f.size) return 0;
    const v = f.v;
    const to_read: usize = @intCast(@min(buf.len, f.size - f.cursor));
    const bs = try blockSize(&f.dnode);
    const bs64: u64 = bs;

    // Block by block, whole ones straight into buf, parts through the stage:
    var done: usize = 0;
    while (done < to_read) {
        const blkid = f.cursor / bs64;
        const off: usize = @intCast(f.cursor % bs64);
        const n = @min(to_read - done, bs - off);
        const out = buf[done..][0..n];
        readPart(v, &f.dnode, blkid, off, out) catch |err| {
            if (done > 0) return done; // the next call has the error
            return err;
        };
        f.cursor += n;
        done += n;
    }
    return done;
}

fn readPart(v: *Volume, dn: *const core.DnodePhys, blkid: u64, off: usize, out: []u8) Error!void {
    const bs = try blockSize(dn);
    // Past the last block written (a file made longer), zeros:
    if (blkid > dn.dn_maxblkid) {
        @memset(out, 0);
        return;
    }
    const bp = try tree.blockOf(v, dn, blkid);
    if (bp.isHole()) {
        @memset(out, 0);
        return;
    }
    if (bp.logicalSize() != bs) return error.DeviceError;
    if (off == 0 and out.len == bs) return tree.readDataBlock(v, dn, bp, out, bs);
    if (!staged(v, bp)) {
        stage.ctx = null;
        try tree.readDataBlock(v, dn, bp, stage_buf[0..bs], bs);
        stage = .{ .ctx = v.dev.ctx, .start = v.start, .bp = bp };
    }
    @memcpy(out, stage_buf[off..][0..out.len]);
}

// Writes at the cursor; writing past the end leaves a hole.
// The data goes to new blocks, part of the pool from the next commit on.
// A short count means the next call has the error.
pub fn write(f: *File, data: []const u8) Error!usize {
    if (!f.in_use) return error.InvalidHandle;
    if (!f.writable) return error.AccessDenied;
    if (!f.v.writable) return error.WriteProtected;

    var done: usize = 0;
    while (done < data.len) {
        done += writeSome(f, data[done..]) catch |err| {
            if (done > 0) return done;
            return err;
        };
    }
    return done;
}

pub fn seek(f: *File, pos: u64) Error!void {
    if (!f.in_use) return error.InvalidHandle;
    try flushHeldOf(f);
    f.cursor = if (pos == platform.seek_end) f.size else pos;
}

// A handle open for writing hands its changed dnode to the volume
// (zfs_pend.zig) as it closes; the last one closing commits.
// The handle is closed even on failure.
pub fn close(f: *File) Error!void {
    if (!f.in_use) return;
    const v = f.v;
    var result: Error!void = {};
    if (f.writable) {
        const flushed = flushHeldOf(f);
        if (holds(f)) held.file = null; // not written: lost with the handle
        v.writers -|= 1;
        result = keepChanges(f);
        if (result) |_| {
            if (v.writable) result = changeDone(v);
        } else |_| {
            // Blocks it replaced are freed; committing without its dnode
            // would break the pool, so nothing more is written to it:
            if (f.dirty) v.writable = false;
        }
        if (result) |_| {
            result = flushed;
        } else |_| {}
    }
    f.in_use = false;
    if (share.release(v, f.object_id, f.writable) and v.writable) {
        if (result) |_| {
            result = ops.freeDeleted(v, f.object_id);
            if (result) |_| {
                result = changeDone(v);
            } else |_| {}
        } else |_| {}
    }
    f.writable = false;
    return result;
}

// Puts the handle dnode into the pending table (committing to make room)
fn keepChanges(f: *File) Error!void {
    if (!f.dirty) return;
    try ops.makeRoom(f.v, 1, 0); // a commit there stores the handle dnode too
    if (!f.dirty) return;
    try pend.put(f.v, f.object_id, &f.dnode);
    f.dirty = false;
}

// Makes all changes so far part of the pool, on disk
pub fn commit(f: *File) Error!void {
    if (!f.in_use) return error.InvalidHandle;
    if (!f.writable or !f.v.writable) return; // nothing of this handle to store
    try flushHeldOf(f);
    try persist(f);
}

// DIRECTORIES

pub fn openDir(v: *Volume, path: []const u8, d: *Dir) Error!void {
    const node = try resolve(v, path);
    if (node.dn.dn_type != DMU_OT_DIRECTORY_CONTENTS) return error.NotADirectory;

    d.in_use = true;
    d.v = v;
    d.dnode = node.dn;
    d.current_zap_cookie = 0;
    d.object_id = node.obj;
    d.tree_gen = v.tree_gen;
}

pub fn readDir(d: *Dir, out: *platform.EntryInfo) Error!bool {
    if (!d.in_use) return error.InvalidHandle;
    if (d.tree_gen != d.v.tree_gen) {
        // The pool changed since the directory was read: blocks its dnode copy
        // points to may be gone, so the current dnode is taken:
        try pend.get(d.v, d.object_id, &d.dnode);
        if (d.dnode.dn_type != DMU_OT_DIRECTORY_CONTENTS) return error.InvalidHandle;
        d.tree_gen = d.v.tree_gen;
    }
    var e: zap.Entry = .{};
    if (!try zap.next(d.v, &d.dnode, &d.current_zap_cookie, &e)) return false;
    var dn: core.DnodePhys = undefined;
    const obj = e.value & dirent_object_mask;
    try pend.get(d.v, obj, &dn);
    // An entry being written: the handle dnode, with the size so far:
    if (share.writerOf(d.v, obj)) |f| dn = f.dnode;
    try fillInfo(e.name(), obj, &dn, out);
    return true;
}

pub fn stat(v: *Volume, path: []const u8, out: *platform.EntryInfo) Error!void {
    var node = try resolve(v, path);
    if (share.writerOf(v, node.obj)) |f| node.dn = f.dnode;
    try fillInfo(lastName(path), node.obj, &node.dn, out);
}

// The entry of an open file, as stat gives it, with the current size:
// everything written counts, committed or not
pub fn fstat(f: *File, out: *platform.EntryInfo) Error!void {
    if (!f.in_use) return error.InvalidHandle;
    try fillInfo(f.name_buf[0..f.name_len], f.object_id, &f.dnode, out);
    out.size = f.size;
}

// Sets the modification time through an open file
pub fn setModifiedOpen(f: *File, when: platform.DateTime) Error!void {
    if (!f.in_use) return error.InvalidHandle;
    const v = f.v;
    if (!v.writable) return error.WriteProtected;
    var dn = f.dnode;
    try attr.setTime(&dn, .mtime, dateTimeToUnix(when));
    try attr.setTime(&dn, .ctime, core.unixTime());
    if (f.writable) {
        f.dnode = dn;
        f.dirty = true;
        return;
    }
    if (share.isWriting(v, f.object_id)) return error.AccessDenied;
    try storeChanged(v, f.object_id, &dn);
    f.dnode = dn;
}

// Makes the file longer (reads zeros, uses no blocks) or shorter (frees the
// blocks past the end, in as many commits as the allocator needs)
pub fn setSize(f: *File, new_size: u64) Error!void {
    if (!f.in_use) return error.InvalidHandle;
    if (!f.writable) return error.AccessDenied;
    const v = f.v;
    if (!v.writable) return error.WriteProtected;
    if (new_size == f.size) return;
    try flushHeldOf(f);
    if (pool_commit.needsCommit(v, 16)) try persist(f);

    const bs = try blockSize(&f.dnode);
    const bs64: u64 = bs;
    const keep = (new_size + bs64 - 1) / bs64; // blocks the new size reaches
    const shrinking = new_size < f.size;
    var dn = f.dnode;

    // The new size; the cut-off part of the last kept block is zeroed, as a
    // later longer size must not show it again:
    {
        const m = alloc.mark(v);
        errdefer alloc.rollbackTo(v, m);
        if (shrinking and new_size % bs64 != 0 and keep - 1 <= dn.dn_maxblkid) {
            try loadBlock(v, &dn, keep - 1, bs, &core.block_buf);
            const cut_at: usize = @intCast(new_size % bs64);
            const tail = core.block_buf[cut_at..bs];
            if (!std.mem.allEqual(u8, tail, 0)) {
                @memset(tail, 0);
                try cow.writeBlockAt(v, &dn, keep - 1, core.block_buf[0..bs], 1);
            }
        }
        try touch(&dn, new_size, core.unixTime());
    }
    f.dnode = dn;
    f.size = new_size;
    f.dirty = true;

    // Frees the blocks past the new end:
    if (!shrinking or keep > dn.dn_maxblkid) return;
    var budget: u64 = 2048;
    while (true) {
        const more = cow.cutPass(v, &f.dnode, keep, budget) catch |err| {
            // Allocator lists full: commit what is done and try less:
            if (err != error.OutOfMemory or budget <= 16) return err;
            budget /= 2;
            try persist(f);
            continue;
        };
        f.dirty = true;
        if (!more) return;
        try persist(f);
    }
}

pub fn makeDir(v: *Volume, path: []const u8) Error!void {
    if (!v.writable) return error.WriteProtected;
    const p = try splitPath(path);
    const parent = try resolveParent(v, p.parent);
    _ = try ops.create(v, parent.obj, p.leaf, .dir);
    try changeDone(v);
}

pub fn delete(v: *Volume, path: []const u8) Error!void {
    if (!v.writable) return error.WriteProtected;
    const p = try splitPath(path);
    const parent = try resolveParent(v, p.parent);
    try ops.remove(v, parent.obj, p.leaf);
    try changeDone(v);
}

pub fn rename(v: *Volume, from: []const u8, to: []const u8) Error!void {
    if (!v.writable) return error.WriteProtected;
    const a = try splitPath(from);
    const b = try splitPath(to);
    const from_parent = try resolveParent(v, a.parent);
    const to_parent = try resolveParent(v, b.parent);
    try ops.rename(v, from_parent.obj, a.leaf, to_parent.obj, b.leaf);
    try changeDone(v);
}

pub fn blockBytes(v: *const Volume) u32 {
    return @as(u32, 1) << @as(u5, @intCast(v.alloc.ashift));
}

pub fn sizeBytes(v: *const Volume) u64 {
    if (v.alloc.ready) return alloc.capacityBytes(v);
    return v.total_sectors * 512;
}

// What the space maps leave, less what this transaction group took
pub fn freeBytes(v: *Volume) u64 {
    if (!v.alloc.ready) return 0;
    var pending: u64 = 0;
    for (v.alloc.allocs[0..v.alloc.nallocs]) |e| pending += e.len * 512;
    return alloc.capacityBytes(v) -| v.allocated -| pending;
}

pub fn fsName(v: *const Volume) []const u8 {
    _ = v;
    return "ZFS";
}

// The pool name
pub fn label(v: *Volume, out: []u8) usize {
    const name = std.mem.sliceTo(&v.pool_name, 0);
    const n = @min(name.len, out.len);
    @memcpy(out[0..n], name[0..n]);
    return n;
}

pub fn setLabel(v: *Volume, new_label: []const u8) Error!void {
    _ = v;
    _ = new_label;
    return error.NotSupported;
}

// Read only clears the write permission bits;
// the other DOS attributes have no place in ZFS
pub fn setAttributes(v: *Volume, path: []const u8, attrs: u8) Error!void {
    if (attrs & (platform.Attr.hidden | platform.Attr.system | platform.Attr.archive) != 0) return error.NotSupported;
    if (!v.writable) return error.WriteProtected;
    var node = try changeable(v, path);
    var mode = try attr.get(&node.dn, .mode);
    if (attrs & platform.Attr.read_only != 0) {
        mode &= ~@as(u64, 0o222);
    } else if (mode & 0o222 == 0) mode |= 0o222;
    try attr.set(&node.dn, .mode, mode);
    try attr.setTime(&node.dn, .ctime, core.unixTime());
    try storeChanged(v, node.obj, &node.dn);
}

pub fn setModified(v: *Volume, path: []const u8, when: platform.DateTime) Error!void {
    if (!v.writable) return error.WriteProtected;
    var node = try changeable(v, path);
    try attr.setTime(&node.dn, .mtime, dateTimeToUnix(when));
    try attr.setTime(&node.dn, .ctime, core.unixTime());
    try storeChanged(v, node.obj, &node.dn);
}

// An object whose attributes a call by name may change: not the root, and
// not a file open for writing (its handle dnode would overwrite the change)
fn changeable(v: *Volume, path: []const u8) Error!Node {
    const node = try resolve(v, path);
    if (node.obj == v.root_obj) return error.AccessDenied;
    if (share.isWriting(v, node.obj)) return error.AccessDenied;
    return node;
}

// Seconds since 1970 from a DateTime (same civil calendar as core.unixTime)
fn dateTimeToUnix(when: platform.DateTime) u64 {
    const y: i64 = @as(i64, when.year) - @intFromBool(when.month <= 2);
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const m: i64 = when.month;
    const doy = @divFloor(153 * (if (m > 2) m - 3 else m + 9) + 2, 5) + when.day - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    const days = era * 146097 + doe - 719468;
    return @intCast(days * 86400 + @as(i64, when.hour) * 3600 + @as(i64, when.minute) * 60 + when.second);
}

// Mode (type and permission bits), owner, and group of the named object
pub fn permissions(v: *Volume, path: []const u8) Error!platform.Permissions {
    const node = try resolve(v, path);
    const a = try attrsOf(&node.dn);
    return .{
        .mode = @truncate(a.mode),
        .uid = @truncate(a.uid),
        .gid = @truncate(a.gid),
    };
}

// Sets the permission bits (0o7777 at most); the file type bits stay.
// Removing every write bit makes the entry read only for ZDOS too.
pub fn setMode(v: *Volume, path: []const u8, mode: u16) Error!void {
    if (mode & ~@as(u16, 0o7777) != 0) return error.InvalidArgument;
    if (!v.writable) return error.WriteProtected;
    var node = try changeable(v, path);
    const cur = try attr.get(&node.dn, .mode);
    try attr.set(&node.dn, .mode, (cur & attr.S_IFMT) | @as(u64, mode));
    try attr.setTime(&node.dn, .ctime, core.unixTime());
    try storeChanged(v, node.obj, &node.dn);
}

// Sets the owner and group; null keeps the current value
pub fn setOwner(v: *Volume, path: []const u8, uid: ?u32, gid: ?u32) Error!void {
    if (uid == null and gid == null) return;
    if (!v.writable) return error.WriteProtected;
    var node = try changeable(v, path);
    if (uid) |u| try attr.set(&node.dn, .uid, @as(u64, u));
    if (gid) |g| try attr.set(&node.dn, .gid, @as(u64, g));
    try attr.setTime(&node.dn, .ctime, core.unixTime());
    try storeChanged(v, node.obj, &node.dn);
}

/// Commits all changes so far, open files included (shutdown, restart)
pub fn sync(v: *Volume) Error!void {
    if (!v.writable) return;
    if (held.file) |f| {
        if (f.v == v) try flushHeld();
    }
    try pool_commit.commit(v);
}
