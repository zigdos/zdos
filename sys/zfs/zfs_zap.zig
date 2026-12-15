const std = @import("std");
const core = @import("zfs_core.zig");
const tree = @import("zfs_tree.zig");

// ZAP objects (name -> value tables): directories, the MOS object directory,
// and the master node. A microzap is one block of 64-byte entries.
// A fat ZAP is a header block, then leaf blocks of 24-byte chunks and
// pointer table blocks.
const ZBT_LEAF: u64 = 0x8000000000000000;
const ZBT_HEADER: u64 = 0x8000000000000001;
const ZBT_MICRO: u64 = 0x8000000000000003;
const ZAP_LEAF_MAGIC: u32 = 0x2AB1EAF;

const chunk_entry = 252;
const chunk_array = 251;
const chunk_size = 24;
const chunk_array_bytes = 21;

pub const max_name = 256;

pub const Entry = struct {
    name_buf: [max_name]u8 = undefined,
    name_len: usize = 0,
    value: u64 = 0, // the first integer of the value

    pub fn name(self: *const Entry) []const u8 {
        return self.name_buf[0..self.name_len];
    }
};

/// The entry at or after cursor (start with 0), null at the end; cursor then
/// points past it. The cursor is an entry index (microzap) or
/// block << 16 | chunk (fat ZAP).
/// A microzap is decoded only as far as the entry found.
pub fn next(v: *core.Volume, dn: *const core.DnodePhys, cursor: *u64, out: *Entry) core.Error!bool {
    const bs: usize = @as(usize, dn.dn_datablkszsec) * 512;
    if (bs == 0 or bs > core.max_block) return error.DeviceError;
    const buf = &core.block_buf;
    try tree.readObjectBlockPart(v, dn, 0, buf, 8);
    switch (std.mem.readInt(u64, buf[0..8], .little)) {
        ZBT_MICRO => {
            // A few entries at a time (each read decodes from the block start):
            const total = bs / 64;
            var end: usize = 1;
            while (end < total) {
                end = @min(total, @max(end * 2, @as(usize, @intCast(cursor.*)) + 16));
                try tree.readObjectBlockPart(v, dn, 0, buf, end * 64);
                if (nextMicro(buf[0 .. end * 64], cursor, out)) return true;
            }
            return false;
        },
        ZBT_HEADER => {},
        else => return error.DeviceError,
    }
    // Fat ZAP: every leaf block, every entry chunk in it:
    if (cursor.* == 0) cursor.* = 1 << 16;
    while (cursor.* >> 16 <= dn.dn_maxblkid) : (cursor.* = ((cursor.* >> 16) + 1) << 16) {
        try tree.readObjectBlock(v, dn, cursor.* >> 16, buf);
        if (try nextInLeaf(buf[0..bs], cursor, out)) return true;
    }
    return false;
}

fn nextMicro(b: []const u8, cursor: *u64, out: *Entry) bool {
    // Entry 0 is the header (block type, salt, and normflags):
    var i: usize = @intCast(@max(cursor.*, 1));
    while (i < b.len / 64) : (i += 1) {
        const e = b[i * 64 ..][0..64];
        const name = std.mem.sliceTo(e[14..64], 0);
        if (name.len == 0) continue;
        out.value = std.mem.readInt(u64, e[0..8], .little);
        @memcpy(out.name_buf[0..name.len], name);
        out.name_len = name.len;
        cursor.* = i + 1;
        return true;
    }
    cursor.* = i;
    return false;
}

// Leaf: a 48-byte header, a hash table of bs/32 u16s, then the chunks
fn nextInLeaf(b: []const u8, cursor: *u64, out: *Entry) core.Error!bool {
    if (std.mem.readInt(u64, b[0..8], .little) != ZBT_LEAF) return false;
    if (std.mem.readInt(u32, b[24..28], .little) != ZAP_LEAF_MAGIC) return false;
    const chunk0 = 48 + 2 * (b.len / 32);
    const nchunks = (b.len - chunk0) / chunk_size;
    var c: usize = @intCast(cursor.* & 0xFFFF);
    while (c < nchunks) : (c += 1) {
        const e = b[chunk0 + c * chunk_size ..][0..chunk_size];
        if (e[0] != chunk_entry) continue;
        const value_intlen = e[1];
        const name_chunk = std.mem.readInt(u16, e[4..6], .little);
        const name_numints = std.mem.readInt(u16, e[6..8], .little);
        const value_chunk = std.mem.readInt(u16, e[8..10], .little);
        const value_numints = std.mem.readInt(u16, e[10..12], .little);

        // The name, with its NUL:
        const n = @min(name_numints, out.name_buf.len);
        try readArray(b, chunk0, nchunks, name_chunk, out.name_buf[0..n]);
        out.name_len = std.mem.indexOfScalar(u8, out.name_buf[0..n], 0) orelse n;

        // Integers are big-endian; the first one is enough here:
        var value: [8]u8 = .{0} ** 8;
        const vlen = @min(@as(usize, value_intlen) * value_numints, 8);
        try readArray(b, chunk0, nchunks, value_chunk, value[0..vlen]);
        out.value = if (value_intlen == 8) std.mem.readInt(u64, &value, .big) else 0;

        cursor.* = (cursor.* & ~@as(u64, 0xFFFF)) | (c + 1);
        return true;
    }
    return false;
}

// The bytes of an array chunk chain, from chunk first
fn readArray(b: []const u8, chunk0: usize, nchunks: usize, first: u16, out: []u8) core.Error!void {
    var c = first;
    var done: usize = 0;
    while (done < out.len) {
        if (c >= nchunks) return error.DeviceError;
        const a = b[chunk0 + @as(usize, c) * chunk_size ..][0..chunk_size];
        if (a[0] != chunk_array) return error.DeviceError;
        const n = @min(out.len - done, chunk_array_bytes);
        @memcpy(out[done .. done + n], a[1 .. 1 + n]);
        done += n;
        c = std.mem.readInt(u16, a[22..24], .little);
    }
}

/// The value of name: an exact match, else (fold_case) one that differs
/// only in ASCII case, as DOS names do. Each block is read once.
pub fn lookup(v: *core.Volume, dn: *const core.DnodePhys, name: []const u8, fold_case: bool) core.Error!u64 {
    const bs: usize = @as(usize, dn.dn_datablkszsec) * 512;
    if (bs == 0 or bs > core.max_block) return error.DeviceError;
    const buf = core.block_buf[0..bs];
    try tree.readObjectBlock(v, dn, 0, buf);
    var folded: ?u64 = null;
    var e: Entry = .{};
    switch (std.mem.readInt(u64, buf[0..8], .little)) {
        ZBT_MICRO => {
            var cursor: u64 = 0;
            while (nextMicro(buf, &cursor, &e)) {
                if (std.mem.eql(u8, e.name(), name)) return e.value;
                if (fold_case and folded == null and std.ascii.eqlIgnoreCase(e.name(), name)) folded = e.value;
            }
        },
        ZBT_HEADER => {
            var blk: u64 = 1;
            while (blk <= dn.dn_maxblkid) : (blk += 1) {
                try tree.readObjectBlock(v, dn, blk, buf);
                var cursor: u64 = blk << 16;
                while (try nextInLeaf(buf, &cursor, &e)) {
                    if (std.mem.eql(u8, e.name(), name)) return e.value;
                    if (fold_case and folded == null and std.ascii.eqlIgnoreCase(e.name(), name)) folded = e.value;
                }
            }
        },
        else => return error.DeviceError,
    }
    return folded orelse error.NotFound;
}
