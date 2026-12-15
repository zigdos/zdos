// DSL space counters (of the dataset, its DSL directory, and $MOS), kept as
// ZFS keeps them: ZFS subtracts what it frees, so every block written here
// must have been added.
const std = @import("std");
const core = @import("zfs_core.zig");
const tree = @import("zfs_tree.zig");
const cow = @import("zfs_cow.zig");

const Error = core.Error;
const Dnode = core.DnodePhys;

// dsl_dataset_phys_t: referenced, compressed, uncompressed, and unique bytes
const ds_referenced = 72;
// dsl_dir_phys_t: used, compressed, and uncompressed bytes; dd_flags; the
// used breakdown (head, snapshots, and children) when the flag says it is kept
const dd_used = 40;
const dd_flags = 96;
const dd_head = 104;
const dd_child = 120;
const dd_flag_breakdown: u64 = 1;

fn bonusAt(dn: *const Dnode) usize {
    return 64 + 128 * @as(usize, @min(dn.dn_nblkptr, 3));
}

fn add(dn: *Dnode, at: usize, delta: i64) void {
    const b = std.mem.asBytes(dn)[bonusAt(dn) + at ..][0..8];
    std.mem.writeInt(u64, b, std.mem.readInt(u64, b, .little) +% @as(u64, @bitCast(delta)), .little);
}

fn get(dn: *const Dnode, at: usize) u64 {
    return std.mem.readInt(u64, std.mem.asBytes(dn)[bonusAt(dn) + at ..][0..8], .little);
}

/// Dataset counters in the dataset dnode ds (dsl_dataset_phys_t in the bonus)
pub fn dataset(ds: *Dnode, d: core.Delta) Error!void {
    if (ds.dn_bonuslen < ds_referenced + 32) return error.DeviceError;
    add(ds, ds_referenced, d.used);
    add(ds, ds_referenced + 8, d.comp);
    add(ds, ds_referenced + 16, d.uncomp);
    add(ds, ds_referenced + 24, d.used); // unique: no snapshot shares them
}

fn dir(dn: *Dnode, total: core.Delta, head: i64, child: i64) Error!void {
    if (dn.dn_type != tree.DMU_OT_DSL_DIR or dn.dn_bonuslen < dd_child + 8) return error.DeviceError;
    add(dn, dd_used, total.used);
    add(dn, dd_used + 8, total.comp);
    add(dn, dd_used + 16, total.uncomp);
    if (get(dn, dd_flags) & dd_flag_breakdown != 0) {
        add(dn, dd_head, head);
        add(dn, dd_child, child);
    }
}

/// Dnodes of the two directories as the commit found them
pub const Base = struct {
    dir: Dnode = undefined,
    mos_dir: Dnode = undefined,
};

pub fn load(v: *core.Volume, mos: *const Dnode, base: *Base) Error!void {
    try tree.getObject(v, mos, v.dir_obj, &base.dir);
    if (v.mos_dir_obj != 0) try tree.getObject(v, mos, v.mos_dir_obj, &base.mos_dir);
}

/// Writes the directory counters into the working MOS mos: base plus what
/// the transaction group added to the dataset (fs) and to the MOS (meta)
pub fn store(v: *core.Volume, mos: *Dnode, base: *const Base, fs: core.Delta, meta: core.Delta) Error!void {
    var d = base.dir;
    const total = core.Delta{ .used = fs.used + meta.used, .comp = fs.comp + meta.comp, .uncomp = fs.uncomp + meta.uncomp };
    try dir(&d, if (v.mos_dir_obj != 0) total else fs, fs.used, if (v.mos_dir_obj != 0) meta.used else 0);
    try cow.putDnode(v, mos, v.dir_obj, &d);
    if (v.mos_dir_obj != 0) {
        var m = base.mos_dir;
        try dir(&m, meta, meta.used, 0);
        try cow.putDnode(v, mos, v.mos_dir_obj, &m);
    }
}
