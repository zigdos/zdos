// Dnodes of the root dataset changed since the last commit wait here (static,
// for all pools) and go into the tree together at the commit: a change costs
// no dnode block, indirect block, or MOS write of its own.
const core = @import("zfs_core.zig");
const tree = @import("zfs_tree.zig");

const Error = core.Error;
const Dnode = core.DnodePhys;

pub const max_entries = 32;

const Entry = struct {
    v: ?*core.Volume = null, // null: free
    id: u64 = 0,
    dn: Dnode = undefined,
};

var table = [_]Entry{.{}} ** max_entries;

fn find(v: *const core.Volume, id: u64) ?*Entry {
    for (&table) |*e| {
        if (e.v == v and e.id == id) return e;
    }
    return null;
}

/// The dnode of object id as it is now: changed and waiting, or in the tree
pub fn get(v: *core.Volume, id: u64, out: *Dnode) Error!void {
    if (find(v, id)) |e| {
        out.* = e.dn;
        return;
    }
    try tree.getObject(v, &v.fs_meta, id, out);
}

/// The waiting dnode of object id, if there is one
pub fn waiting(v: *const core.Volume, id: u64) ?*const Dnode {
    return if (find(v, id)) |e| &e.dn else null;
}

pub fn freeSlots() usize {
    var n: usize = 0;
    for (&table) |*e| {
        if (e.v == null) n += 1;
    }
    return n;
}

/// A volume with dnodes waiting (to commit when the table is short of room)
pub fn anyVolume() ?*core.Volume {
    for (&table) |*e| {
        if (e.v) |v| return v;
    }
    return null;
}

/// Stores the dnodes, all or none: error.OutOfMemory when the table can't
/// take them (makeRoom before a change sees that it can)
pub fn putMany(v: *core.Volume, objects: []const core.FsRef) Error!void {
    var need: usize = 0;
    for (objects) |o| {
        if (find(v, o.id) == null) need += 1;
    }
    if (need > freeSlots()) return error.OutOfMemory;
    for (objects) |o| {
        const e = find(v, o.id) orelse for (&table) |*f| {
            if (f.v == null) break f;
        } else unreachable;
        e.* = .{ .v = v, .id = o.id, .dn = o.dn.* };
    }
    v.tree_gen +%= 1;
}

pub fn put(v: *core.Volume, id: u64, dn: *const Dnode) Error!void {
    return putMany(v, &[1]core.FsRef{.{ .id = id, .dn = dn }});
}

/// The waiting dnodes of v, for the commit (refs into the table)
pub fn collect(v: *const core.Volume, out: []core.FsRef) usize {
    var n: usize = 0;
    for (&table) |*e| {
        if (e.v != v) continue;
        out[n] = .{ .id = e.id, .dn = &e.dn };
        n += 1;
    }
    return n;
}

/// After a commit: the dnodes of v are in the tree
pub fn drop(v: *const core.Volume) void {
    for (&table) |*e| {
        if (e.v == v) e.v = null;
    }
}

/// The disk went away
pub fn forget(ctx: *const anyopaque) void {
    for (&table) |*e| {
        if (e.v) |v| {
            if (v.dev.ctx == ctx) e.v = null;
        }
    }
}
