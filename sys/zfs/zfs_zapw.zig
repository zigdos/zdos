const std = @import("std");
const core = @import("zfs_core.zig");
const tree = @import("zfs_tree.zig");
const cow = @import("zfs_cow.zig");
const zap = @import("zfs_zap.zig");

const Error = core.Error;
const Dnode = core.DnodePhys;

// MICROZAP WRITING
//
// A microzap is a 64-byte header, then 64-byte entries: value 8, cd 4,
// pad 2, and name 50 with the terminating 0; an empty name is a free slot.
// Names over 49 bytes, or more entries than a 128 KB block holds, need
// a fat ZAP: error.NotSupported here (zfs_zap.zig reads both kinds).

const ZBT_MICRO: u64 = 0x8000000000000003;
const entry_size = 64;
const name_at = 14;
const name_room = 50;

/// The longest name a microzap holds
pub const max_name = name_room - 1;
const max_block = 128 * 1024;

fn blockSize(dn: *const Dnode) Error!usize {
    const size = @as(usize, dn.dn_datablkszsec) * 512;
    if (size < 512 or size > max_block) return error.DeviceError;
    return size;
}

fn slotName(image: []const u8, i: usize) []const u8 {
    return std.mem.sliceTo(image[i * entry_size + name_at ..][0..name_room], 0);
}

// The header of an empty microzap. The salt only has to be odd and vary.
fn initHeader(image: []u8, txg: u64) void {
    @memset(image, 0);
    const salt = ((core.unixTime() *% 0x9E3779B97F4A7C15) +% txg) | 1;
    std.mem.writeInt(u64, image[0..8], ZBT_MICRO, .little);
    std.mem.writeInt(u64, image[8..16], salt, .little);
}

// Loads block 0 of the ZAP, bs bytes, into core.block_buf. An object
// whose block is not written yet (a new directory) gets an empty microzap.
// error.NotSupported for a fat ZAP.
fn load(v: *core.Volume, dn: *const Dnode, bs: usize) Error!void {
    const image = core.block_buf[0..bs];
    if (dn.dn_nlevels == 1 and dn.dn_blkptr[0].isHole()) {
        initHeader(image, v.openTxg());
        return;
    }
    try tree.readObjectBlock(v, dn, 0, image);
    if (std.mem.readInt(u64, image[0..8], .little) != ZBT_MICRO) return error.NotSupported;
}

// The entry called name, as zap.lookup finds it: an exact match, else one
// that differs by case
fn find(image: []const u8, name: []const u8) ?usize {
    var folded: ?usize = null;
    var i: usize = 1;
    while (i < image.len / entry_size) : (i += 1) {
        const n = slotName(image, i);
        if (n.len == 0) continue;
        if (std.mem.eql(u8, n, name)) return i;
        if (folded == null and std.ascii.eqlIgnoreCase(n, name)) folded = i;
    }
    return folded;
}

fn freeSlot(image: []const u8) ?usize {
    var i: usize = 1;
    while (i < image.len / entry_size) : (i += 1) {
        if (slotName(image, i).len == 0) return i;
    }
    return null;
}

// A collision number no entry has, one more than the highest, so no two
// entries share one whatever their names hash to. One pass over the block.
fn unusedCd(image: []const u8) u32 {
    var next: u32 = 0;
    var i: usize = 1;
    while (i < image.len / entry_size) : (i += 1) {
        if (slotName(image, i).len == 0) continue;
        const cd = std.mem.readInt(u32, image[i * entry_size + 8 ..][0..4], .little);
        next = @max(next, cd +| 1);
    }
    return next;
}

/// Checks that the directory ZAP can be changed here: error.NotSupported
/// for a fat ZAP. Uses core.block_buf.
pub fn check(v: *core.Volume, dn: *const Dnode) Error!void {
    try load(v, dn, try blockSize(dn));
}

/// Writes the first block of a new directory: a microzap with no entries.
/// Uses core.block_buf and core.cow_buf.
pub fn initEmpty(v: *core.Volume, dn: *Dnode) Error!void {
    const bs = try blockSize(dn);
    try load(v, dn, bs);
    try cow.writeBlockAt(v, dn, 0, core.block_buf[0..bs], 1);
}

/// Adds name (case-sensitive) with value to directory dn, updating dn.
/// error.AlreadyExists when a name differing at most by case is there.
/// Uses core.block_buf and core.cow_buf.
pub fn add(v: *core.Volume, dn: *Dnode, name: []const u8, value: u64) Error!void {
    if (name.len == 0) return error.InvalidName;
    if (name.len > max_name) return error.NotSupported;
    var bs = try blockSize(dn);
    try load(v, dn, bs);
    if (find(core.block_buf[0..bs], name) != null) return error.AlreadyExists;

    var slot = freeSlot(core.block_buf[0..bs]);
    if (slot == null) {
        // When full, the block doubles as in ZFS, the new half free:
        if (bs * 2 > max_block) return error.NotSupported;
        try cow.setBlockSize(v, dn, bs * 2);
        slot = bs / entry_size;
        bs *= 2;
        @memset(core.block_buf[bs / 2 .. bs], 0);
    }

    const image = core.block_buf[0..bs];
    const e = image[slot.? * entry_size ..][0..entry_size];
    @memset(e, 0);
    std.mem.writeInt(u64, e[0..8], value, .little);
    std.mem.writeInt(u32, e[8..12], unusedCd(image), .little);
    @memcpy(e[name_at..][0..name.len], name);
    try cow.writeBlockAt(v, dn, 0, image, 1);
}

/// Removes the entry zap.lookup finds for name from directory dn and
/// returns its value; error.NotFound when there is none.
/// Uses core.block_buf and core.cow_buf.
pub fn remove(v: *core.Volume, dn: *Dnode, name: []const u8) Error!u64 {
    const bs = try blockSize(dn);
    try load(v, dn, bs);
    const image = core.block_buf[0..bs];
    const i = find(image, name) orelse return error.NotFound;
    const value = std.mem.readInt(u64, image[i * entry_size ..][0..8], .little);
    @memset(image[i * entry_size ..][0..entry_size], 0);
    try cow.writeBlockAt(v, dn, 0, image, 1);
    return value;
}

/// Whether the directory has no entries (a microzap or a fat ZAP)
pub fn isEmpty(v: *core.Volume, dn: *const Dnode) Error!bool {
    var cursor: u64 = 0;
    var e: zap.Entry = .{};
    return !(try zap.next(v, dn, &cursor, &e));
}
