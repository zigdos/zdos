const std = @import("std");
const core = @import("zfs_core.zig");

const Error = core.Error;
const Dnode = core.DnodePhys;

// SYSTEM ATTRIBUTES
// ZPL object attributes as system attributes in the dnode bonus buffer.
// An 8-byte header (magic, layout number, variable-length size) comes first,
// then the attributes in layout order.
// Only the standard ZPL layout is handled: its first 128 bytes are Field;
// the ACL after them is left alone (copyBonus copies it to new objects).
// Other layouts (spill block, non-standard header) are never guessed at:
// error.NotSupported.

const sa_magic: u32 = 0x2F505A;
const dmu_ot_sa: u8 = 44;
const dnode_flag_spill: u8 = 4;

pub const header_size = 8;
pub const fixed_size = 128; // the attributes of Field
pub const min_bonus_len = header_size + fixed_size;

pub const S_IFMT: u64 = 0o170000;
pub const S_IFDIR: u64 = 0o040000;
pub const S_IFREG: u64 = 0o100000;

pub const Field = enum { mode, size, gen, uid, gid, parent, flags, atime, mtime, ctime, crtime, links };

// Where a field is, from the end of the header
fn rel(f: Field) usize {
    return switch (f) {
        .mode => 0,
        .size => 8,
        .gen => 16,
        .uid => 24,
        .gid => 32,
        .parent => 40,
        .flags => 48,
        .atime => 56, // 16 bytes: seconds, nanoseconds
        .mtime => 72,
        .ctime => 88,
        .crtime => 104,
        .links => 120,
    };
}

// Where the bonus buffer starts in the 512 bytes of the dnode
fn bonusStart(dn: *const Dnode) usize {
    return 64 + 128 * @as(usize, dn.dn_nblkptr);
}

// Where the attributes start (after the header); standard layout only
fn attrsStart(dn: *const Dnode) Error!usize {
    if (dn.dn_bonustype != dmu_ot_sa or dn.dn_nblkptr == 0 or dn.dn_nblkptr > 3) return error.NotSupported;
    if (dn.dn_flags & dnode_flag_spill != 0) return error.NotSupported;
    const start = bonusStart(dn);
    const bytes = std.mem.asBytes(dn);
    if (dn.dn_bonuslen < min_bonus_len or start + dn.dn_bonuslen > bytes.len) return error.NotSupported;
    if (std.mem.readInt(u32, bytes[start..][0..4], .little) != sa_magic) return error.NotSupported;
    const hdr = @as(usize, std.mem.readInt(u16, bytes[start + 4 ..][0..2], .little) >> 10) * 8;
    if (hdr != header_size) return error.NotSupported;
    return start + header_size;
}

pub fn get(dn: *const Dnode, f: Field) Error!u64 {
    const at = (try attrsStart(dn)) + rel(f);
    return std.mem.readInt(u64, std.mem.asBytes(dn)[at..][0..8], .little);
}

pub fn set(dn: *Dnode, f: Field, value: u64) Error!void {
    const at = (try attrsStart(dn)) + rel(f);
    std.mem.writeInt(u64, std.mem.asBytes(dn)[at..][0..8], value, .little);
}

/// A time field: seconds, 0 nanoseconds
pub fn setTime(dn: *Dnode, f: Field, secs: u64) Error!void {
    const at = (try attrsStart(dn)) + rel(f);
    const bytes = std.mem.asBytes(dn);
    std.mem.writeInt(u64, bytes[at..][0..8], secs, .little);
    std.mem.writeInt(u64, bytes[at + 8 ..][0..8], 0, .little);
}

/// A field (size, links) made larger or smaller by delta
pub fn add(dn: *Dnode, f: Field, delta: i64) Error!void {
    const value = try get(dn, f);
    const by: u64 = @intCast(if (delta < 0) -delta else delta);
    try set(dn, f, if (delta < 0) value -| by else value +% by);
}

/// Whether an object can be the model of a new one: a file or a directory
/// whose attributes are as above
pub fn checkTemplate(dn: *const Dnode) Error!void {
    const kind = (try get(dn, .mode)) & S_IFMT;
    if (kind != S_IFDIR and kind != S_IFREG) return error.NotSupported;
}

/// Copies the bonus buffer of src, ACL included, to dst (whose block
/// pointer count is set)
pub fn copyBonus(dst: *Dnode, src: *const Dnode) Error!void {
    _ = try attrsStart(src);
    const from = bonusStart(src);
    const to = bonusStart(dst);
    const len: usize = src.dn_bonuslen;
    if (dst.dn_nblkptr == 0 or dst.dn_nblkptr > 3 or to + len > @sizeOf(Dnode)) return error.NotSupported;
    @memcpy(std.mem.asBytes(dst)[to..][0..len], std.mem.asBytes(src)[from..][0..len]);
    dst.dn_bonustype = dmu_ot_sa;
    dst.dn_bonuslen = src.dn_bonuslen;
}
