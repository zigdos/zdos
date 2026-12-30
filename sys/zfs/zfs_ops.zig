const std = @import("std");
const core = @import("zfs_core.zig");
const vdev = @import("zfs_vdev.zig");
const tree = @import("zfs_tree.zig");
const alloc = @import("zfs_alloc.zig");
const cow = @import("zfs_cow.zig");
const zap = @import("zfs_zap.zig");
const zapw = @import("zfs_zapw.zig");
const attr = @import("zfs_attr.zig");
const share = @import("zfs_share.zig");
const pool_commit = @import("zfs_commit.zig");
const pend = @import("zfs_pend.zig");

const Error = core.Error;
const Dnode = core.DnodePhys;

// DIRECTORY OPERATIONS
//
// Each operation changes copies of the dnodes and hands them to
// zfs_pend.zig as its last step, which cannot fail (makeRoom made sure).
// All or nothing; none commits (the caller does). A new object copies the
// attributes of a real one (attr.copyBonus) to get the ZPL ACL of the pool.

pub const Kind = enum { file, dir };

const object_mask: u64 = (1 << 48) - 1;
const dnode_flag_used_bytes: u8 = 1;
const dnode_flag_spill: u8 = 4;
const spill_offset = 384; // spill block pointer: last 128 bytes of a dnode
const template_scan_blocks = 8; // dnode blocks searched for a file to copy

// A directory entry: the object type (4 directory, 8 file) in the top
// four bits, the object number below
fn direntOf(kind: Kind, obj: u64) u64 {
    const t: u64 = if (kind == .dir) 4 else 8;
    return (t << 60) | obj;
}

/// A name a directory can hold: not empty, not . or .., no separators
pub fn validName(name: []const u8) Error!void {
    if (name.len == 0 or name.len >= core.max_name) return error.InvalidName;
    if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return error.InvalidName;
    for (name) |c| {
        if (c == 0 or c == '/' or c == '\\') return error.InvalidName;
    }
}

// NEW OBJECTS

// A regular file to copy among the first dnodes of the object set
fn scanForFile(v: *core.Volume, out: *Dnode) Error!bool {
    const meta = &v.fs_meta;
    const size = @as(usize, meta.dn_datablkszsec) * 512;
    if (size == 0 or size > core.max_block) return error.DeviceError;
    const image = core.block_buf[0..size];

    var blkid: u64 = 0;
    while (blkid <= meta.dn_maxblkid and blkid < template_scan_blocks) : (blkid += 1) {
        try tree.readObjectBlock(v, meta, blkid, image);
        var slot: usize = 0;
        while (slot < size / 512) : (slot += 1) {
            const dn = @as(*const Dnode, @ptrCast(@alignCast(&image[slot * 512])));
            if (dn.dn_type != tree.DMU_OT_PLAIN_FILE_CONTENTS) continue;
            const mode = attr.get(dn, .mode) catch continue;
            if (mode & attr.S_IFMT != attr.S_IFREG) continue;
            out.* = dn.*;
            return true;
        }
    }
    return false;
}

// The model for a new object: for a file, a file of the pool if there
// is one (found once), else the root directory, as for a directory
fn findTemplate(v: *core.Volume, kind: Kind, out: *Dnode) Error!void {
    if (kind == .file) {
        if (v.has_template) {
            out.* = v.template;
            return;
        }
        if (try scanForFile(v, out)) {
            v.template = out.*;
            v.has_template = true;
            return;
        }
    }
    try pend.get(v, v.root_obj, out);
    if (out.dn_type != tree.DMU_OT_DIRECTORY_CONTENTS) return error.DeviceError;
    try attr.checkTemplate(out);
}

// Whether object id is free: no type in its waiting dnode, else in the tree
fn isFree(v: *const core.Volume, id: u64, tree_type: u8) bool {
    if (pend.waiting(v, id)) |dn| return dn.dn_type == 0;
    return tree_type == 0;
}

// The first free object number (dnode without a type) from the hint on.
// Object 0 is the meta-dnode; extra slots of a large dnode are not free.
fn freeObjectId(v: *core.Volume) Error!u64 {
    const meta = &v.fs_meta;
    const size = @as(usize, meta.dn_datablkszsec) * 512;
    if (size == 0 or size > core.max_block) return error.DeviceError;
    const per_block: u64 = size / 512;
    const image = core.block_buf[0..size];

    var blkid = v.free_obj_hint / per_block;
    while (blkid <= meta.dn_maxblkid) : (blkid += 1) {
        try tree.readObjectBlock(v, meta, blkid, image);
        var slot: usize = 0;
        while (slot < per_block) {
            const id = blkid * per_block + slot;
            const t = image[slot * 512];
            if (id != 0 and isFree(v, id, t)) return id;
            slot += if (t != 0) 1 + @as(usize, image[slot * 512 + 12]) else 1;
        }
    }
    // Beyond the tree blocks only waiting dnodes exist:
    var id = (meta.dn_maxblkid + 1) * per_block;
    while (!isFree(v, id, 0)) id += 1;
    return id;
}

// The dnode of a new, empty object, its attributes copied from t.
// Its block size starts at 512 and grows with the file.
fn newDnode(t: *const Dnode, kind: Kind, parent_obj: u64, parent: *const Dnode, now: u64, txg: u64) Error!Dnode {
    var dn = std.mem.zeroes(Dnode);
    dn.dn_type = if (kind == .dir) tree.DMU_OT_DIRECTORY_CONTENTS else tree.DMU_OT_PLAIN_FILE_CONTENTS;
    dn.dn_indblkshift = 14;
    dn.dn_nlevels = 1;
    dn.dn_nblkptr = 1;
    dn.dn_flags = dnode_flag_used_bytes;
    dn.dn_datablkszsec = 1;
    try attr.copyBonus(&dn, t);

    // Permissions of the model, so that its ACL still matches the mode;
    // a file made from a directory gets no execute bits:
    const t_mode = try attr.get(t, .mode);
    var perm = t_mode & 0o777;
    if (kind == .file and t_mode & attr.S_IFMT == attr.S_IFDIR) perm &= ~@as(u64, 0o111);
    const type_bits: u64 = if (kind == .dir) attr.S_IFDIR else attr.S_IFREG;

    try attr.set(&dn, .mode, type_bits | perm);
    try attr.set(&dn, .size, if (kind == .dir) 2 else 0); // "." and ".."
    try attr.set(&dn, .gen, txg);
    try attr.set(&dn, .uid, try attr.get(parent, .uid));
    try attr.set(&dn, .gid, try attr.get(parent, .gid));
    try attr.set(&dn, .parent, parent_obj);
    try attr.set(&dn, .links, if (kind == .dir) 2 else 1);
    try attr.setTime(&dn, .atime, now);
    try attr.setTime(&dn, .mtime, now);
    try attr.setTime(&dn, .ctime, now);
    try attr.setTime(&dn, .crtime, now);
    return dn;
}

// The dnode of directory obj, checked to have attributes we can change
fn loadDir(v: *core.Volume, obj: u64, out: *Dnode) Error!void {
    try pend.get(v, obj, out);
    if (out.dn_type != tree.DMU_OT_DIRECTORY_CONTENTS) return error.NotADirectory;
    _ = try attr.get(out, .size); // attributes we can change
}

// Before a change that stores up to objects dnodes and records up to
// entries entries in the allocator lists: commits first what must be, so
// the change finds room in both (its last step, pend.putMany, can't fail)
pub fn makeRoom(v: *core.Volume, objects: usize, entries: usize) Error!void {
    while (pend.freeSlots() < objects) {
        const other = pend.anyVolume() orelse return error.OutOfMemory;
        try pool_commit.commit(other);
    }
    if (pool_commit.needsCommit(v, entries)) try pool_commit.commit(v);
}

// Entries a directory change records: the directory block, a bigger one,
// its indirect blocks, and the first block of a new directory
const dir_change_entries = 16;

// CREATING

pub const Created = struct {
    obj: u64,
    dn: Dnode,
};

/// Makes a file or directory called name in the directory parent_obj.
/// error.AlreadyExists when a name differing at most by case is there;
/// error.NotSupported when the directory is a fat ZAP or the name is too
/// long for a microzap.
/// Not committed. Uses core.block_buf and core.cow_buf.
pub fn create(v: *core.Volume, parent_obj: u64, name: []const u8, kind: Kind) Error!Created {
    if (!v.writable) return error.WriteProtected;
    try validName(name);
    try makeRoom(v, 2, dir_change_entries);

    var parent: Dnode = undefined;
    try loadDir(v, parent_obj, &parent);
    if (zap.lookup(v, &parent, name, true)) |_| {
        return error.AlreadyExists;
    } else |err| {
        if (err != error.NotFound) return err;
    }
    var model: Dnode = undefined;
    try findTemplate(v, kind, &model);

    const m = alloc.mark(v);
    errdefer alloc.rollbackTo(v, m);

    const obj = try freeObjectId(v);
    const now = core.unixTime();
    var dn = try newDnode(&model, kind, parent_obj, &parent, now, v.openTxg());
    if (kind == .dir) try zapw.initEmpty(v, &dn);

    try zapw.add(v, &parent, name, direntOf(kind, obj));
    try attr.add(&parent, .size, 1);
    if (kind == .dir) try attr.add(&parent, .links, 1);
    try attr.setTime(&parent, .mtime, now);
    try attr.setTime(&parent, .ctime, now);

    try pend.putMany(v, &.{
        .{ .id = obj, .dn = &dn },
        .{ .id = parent_obj, .dn = &parent },
    });
    v.free_obj_hint = obj + 1;
    return .{ .obj = obj, .dn = dn };
}

// REMOVING

// Stores and commits the dnode and its blocks as they are: each step of
// emptying a big file leaves it whole
fn persistObject(v: *core.Volume, obj: u64, dn: *const Dnode) Error!void {
    try pend.put(v, obj, dn);
    try pool_commit.commit(v);
}

// Frees every block of object obj, committing whenever the allocator
// lists fill up; dn, the object dnode, ends up without blocks
fn emptyObject(v: *core.Volume, obj: u64, dn: *Dnode) Error!void {
    var budget: u64 = 2048;
    while (true) {
        const more = cow.cutPass(v, dn, 0, budget) catch |err| {
            if (err != error.OutOfMemory or budget <= 16) return err;
            budget /= 2;
            try persistObject(v, obj, dn);
            continue;
        };
        if (!more) return;
        try persistObject(v, obj, dn);
    }
}

// The dnode of object obj; of a file open for writing, its handle's
fn currentDnode(v: *core.Volume, obj: u64, out: *Dnode) Error!void {
    if (share.writerOf(v, obj)) |f| out.* = f.dnode else try pend.get(v, obj, out);
}

fn freeSpill(v: *core.Volume, dn: *const Dnode) Error!void {
    if (dn.dn_flags & dnode_flag_spill == 0) return;
    const spill = vdev.parseBlockPointer(std.mem.asBytes(dn)[spill_offset..][0..vdev.BLOCK_POINTER_SIZE]);
    try alloc.freeBlock(v, spill);
}

// The pool's list of deleted objects not freed yet: ZFS frees what a
// crash left there
fn loadDeleteQueue(v: *core.Volume, out: *Dnode) Error!u64 {
    var master: Dnode = undefined;
    try pend.get(v, 1, &master);
    const id = try zap.lookup(v, &master, "DELETE_QUEUE", false);
    try pend.get(v, id, out);
    try zapw.check(v, out);
    return id;
}

fn queueName(buf: *[16]u8, obj: u64) []const u8 {
    return std.fmt.bufPrint(buf, "{x}", .{obj}) catch unreachable;
}

/// Frees a deleted object whose last handle closed. Not committed,
/// except while emptying a big file.
pub fn freeDeleted(v: *core.Volume, obj: u64) Error!void {
    if (!v.writable) return error.WriteProtected;
    try makeRoom(v, 2, dir_change_entries);
    var dn: Dnode = undefined;
    try pend.get(v, obj, &dn);
    try emptyObject(v, obj, &dn);
    try pend.put(v, obj, &dn);
    try makeRoom(v, 2, dir_change_entries);

    const m = alloc.mark(v);
    errdefer alloc.rollbackTo(v, m);
    try freeSpill(v, &dn);
    var queue: Dnode = undefined;
    const queue_obj = try loadDeleteQueue(v, &queue);
    var buf: [16]u8 = undefined;
    _ = try zapw.remove(v, &queue, queueName(&buf, obj));
    const gone = std.mem.zeroes(Dnode);
    try pend.putMany(v, &.{
        .{ .id = obj, .dn = &gone },
        .{ .id = queue_obj, .dn = &queue },
    });
    if (obj < v.free_obj_hint) v.free_obj_hint = obj;
}

/// Removes the file or empty directory called name from the directory
/// parent_obj and frees its blocks (an open file's: when it closes).
/// error.DirNotEmpty for a directory with entries.
/// Not committed, except while emptying a big file.
/// Uses core.block_buf and core.cow_buf.
pub fn remove(v: *core.Volume, parent_obj: u64, name: []const u8) Error!void {
    if (!v.writable) return error.WriteProtected;
    try makeRoom(v, 3, 2 * dir_change_entries);

    var parent: Dnode = undefined;
    try loadDir(v, parent_obj, &parent);
    try zapw.check(v, &parent); // before freeing: a fat ZAP can't lose a name
    const obj = (try zap.lookup(v, &parent, name, true)) & object_mask;
    if (obj == v.root_obj) return error.AccessDenied;

    var dn: Dnode = undefined;
    try currentDnode(v, obj, &dn);
    const is_dir = dn.dn_type == tree.DMU_OT_DIRECTORY_CONTENTS;
    if (!is_dir and dn.dn_type != tree.DMU_OT_PLAIN_FILE_CONTENTS) return error.AccessDenied;
    if (is_dir and !(try zapw.isEmpty(v, &dn))) return error.DirNotEmpty;

    // A file with another name stays; only this name goes, links drop by one:
    const linked = !is_dir and (try attr.get(&dn, .links)) > 1;
    const open = !is_dir and share.isOpen(v, obj);
    if (!linked and !open) {
        try emptyObject(v, obj, &dn);
        // The blocks are freed, so a commit must find the dnode saying so:
        try pend.put(v, obj, &dn);
        try makeRoom(v, 2, dir_change_entries); // emptying may have used it up
        try loadDir(v, parent_obj, &parent);
    }

    // The rest in one step: the name goes, and the dnode becomes free,
    // keeps its other name, or waits for the last handle:
    const m = alloc.mark(v);
    errdefer alloc.rollbackTo(v, m);
    const now = core.unixTime();
    var gone = std.mem.zeroes(Dnode);
    if (linked or open) {
        try attr.add(&dn, .links, -1);
        try attr.setTime(&dn, .ctime, now);
        gone = dn;
    } else try freeSpill(v, &dn);
    _ = try zapw.remove(v, &parent, name);
    try attr.add(&parent, .size, -1);
    if (is_dir) try attr.add(&parent, .links, -1);
    try attr.setTime(&parent, .mtime, now);
    try attr.setTime(&parent, .ctime, now);

    var queue: Dnode = undefined;
    var objects = [3]core.FsRef{
        .{ .id = obj, .dn = &gone },
        .{ .id = parent_obj, .dn = &parent },
        undefined,
    };
    const waits = open and !linked;
    if (waits) {
        const queue_obj = try loadDeleteQueue(v, &queue);
        var buf: [16]u8 = undefined;
        try zapw.add(v, &queue, queueName(&buf, obj), obj);
        objects[2] = .{ .id = queue_obj, .dn = &queue };
    }
    try pend.putMany(v, objects[0..if (waits) 3 else 2]);
    if (open) if (share.writerOf(v, obj)) |f| {
        f.dnode = dn;
    };
    if (waits) return share.markDeleted(v, obj);
    if (!linked and obj < v.free_obj_hint) v.free_obj_hint = obj;
}

// RENAMING

// Whether directory `ancestor` is `start` or one of the directories above it
fn isAncestor(v: *core.Volume, ancestor: u64, start: u64) Error!bool {
    var obj = start;
    var depth: u32 = 0;
    while (depth < 4096) : (depth += 1) {
        if (obj == ancestor) return true;
        if (obj == v.root_obj) return false;
        var dn: Dnode = undefined;
        try pend.get(v, obj, &dn);
        obj = try attr.get(&dn, .parent);
    }
    return error.DeviceError;
}

/// Moves the entry from_name of directory from_parent to to_name in
/// to_parent, the same directory or another one.
/// error.AlreadyExists when to_name is taken by another object;
/// error.InvalidArgument for a directory moved into itself.
/// Not committed.
/// Uses core.block_buf and core.cow_buf.
pub fn rename(v: *core.Volume, from_parent: u64, from_name: []const u8, to_parent: u64, to_name: []const u8) Error!void {
    if (!v.writable) return error.WriteProtected;
    try validName(to_name);
    try makeRoom(v, 3, 2 * dir_change_entries);

    const same = from_parent == to_parent;
    var src: Dnode = undefined;
    var other: Dnode = undefined; // the target directory, when it differs
    try loadDir(v, from_parent, &src);
    if (!same) try loadDir(v, to_parent, &other);
    const dst: *Dnode = if (same) &src else &other;

    const value = try zap.lookup(v, &src, from_name, true);
    const obj = value & object_mask;
    if (same and std.mem.eql(u8, from_name, to_name)) return;

    if (zap.lookup(v, dst, to_name, true)) |existing| {
        // A hit is fine only for the object itself, in the same directory:
        if (!(same and existing & object_mask == obj)) return error.AlreadyExists;
    } else |err| {
        if (err != error.NotFound) return err;
    }

    var moved: Dnode = undefined;
    try currentDnode(v, obj, &moved);
    const is_dir = moved.dn_type == tree.DMU_OT_DIRECTORY_CONTENTS;
    if (!is_dir and moved.dn_type != tree.DMU_OT_PLAIN_FILE_CONTENTS) return error.AccessDenied;
    if (is_dir and try isAncestor(v, obj, to_parent)) return error.InvalidArgument;
    _ = try attr.get(&moved, .parent); // attributes we can change

    const m = alloc.mark(v);
    errdefer alloc.rollbackTo(v, m);
    const now = core.unixTime();

    _ = try zapw.remove(v, &src, from_name);
    try zapw.add(v, dst, to_name, value);
    if (!same) {
        try attr.add(&src, .size, -1);
        try attr.add(dst, .size, 1);
        if (is_dir) {
            try attr.add(&src, .links, -1);
            try attr.add(dst, .links, 1);
        }
    }
    try attr.setTime(&src, .mtime, now);
    try attr.setTime(&src, .ctime, now);
    if (!same) {
        try attr.setTime(dst, .mtime, now);
        try attr.setTime(dst, .ctime, now);
    }
    try attr.set(&moved, .parent, to_parent);
    try attr.setTime(&moved, .ctime, now);

    var objects: [3]core.FsRef = undefined;
    objects[0] = .{ .id = obj, .dn = &moved };
    objects[1] = .{ .id = from_parent, .dn = &src };
    var count: usize = 2;
    if (!same) {
        objects[2] = .{ .id = to_parent, .dn = &other };
        count = 3;
    }
    try pend.putMany(v, objects[0..count]);
    if (share.writerOf(v, obj)) |f| f.dnode = moved;
}
