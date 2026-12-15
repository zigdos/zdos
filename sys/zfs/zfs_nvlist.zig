const std = @import("std");
const core = @import("zfs_core.zig");

// Reads the parts of the pool configuration (an XDR nvlist in the label)
// that the allocator needs. Big-endian, 4-byte padded: a 4-byte header,
// version and flags, then pairs (encoded size, decoded size, name, type,
// count, and value), ended by 8 zero bytes. An embedded nvlist is version,
// flags, pairs, and 8 zero bytes.
const NV_ENCODE_XDR = 1;
const DATA_TYPE_UINT64 = 8;
const DATA_TYPE_STRING = 9;
const DATA_TYPE_NVLIST = 19;
const min_pair_size = 20; // two sizes, an empty name, type, and element count

/// What the label says about the top-level vdev (its "vdev_tree" entry)
pub const VdevTree = struct {
    id: u64 = 0,
    ashift: u64 = 0,
    asize: u64 = 0, // allocatable bytes, without the labels
    metaslab_array: u64 = 0, // MOS object listing metaslab space maps
    metaslab_shift: u64 = 0,
    has_children: bool = false, // a mirror or RAID-Z, not a single disk
    name: [32]u8 = [_]u8{0} ** 32, // pool "name" (top level), cut to 31 bytes
};

const Reader = struct {
    buf: []const u8,
    pos: usize,

    fn readU32(self: *Reader) core.Error!u32 {
        if (self.pos > self.buf.len or self.buf.len - self.pos < 4) return error.DeviceError;
        const value = std.mem.readInt(u32, self.buf[self.pos..][0..4], .big);
        self.pos += 4;
        return value;
    }

    fn readU64(self: *Reader) core.Error!u64 {
        const high: u64 = try self.readU32();
        const low: u64 = try self.readU32();
        return (high << 32) | low;
    }

    // len bytes, then the padding up to a multiple of 4
    fn readBytes(self: *Reader, len: u32) core.Error![]const u8 {
        const n: usize = len;
        const padded: u64 = (@as(u64, len) + 3) & ~@as(u64, 3);
        if (self.pos > self.buf.len or padded > self.buf.len - self.pos) return error.DeviceError;
        const bytes = self.buf[self.pos..][0..n];
        const pad: usize = @intCast(padded);
        self.pos += pad;
        return bytes;
    }
};

// The pairs of one nvlist (the reader is just past its header). The
// top-level list is searched for "vdev_tree"; inside it, the needed numbers
// are taken, and everything else, children included, is skipped by size.
fn scanList(r: *Reader, in_tree: bool, out: *VdevTree) core.Error!void {
    _ = try r.readU32(); // nvl_version
    _ = try r.readU32(); // nvl_nvflag
    while (true) {
        const start = r.pos;
        const size = try r.readU32();
        const mem_size = try r.readU32();
        if (size == 0 and mem_size == 0) return; // the end of the list
        if (size < min_pair_size or size > r.buf.len - start) return error.DeviceError;
        const end = start + @as(usize, size);

        const name = try r.readBytes(try r.readU32());
        const data_type = try r.readU32();
        const nelem = try r.readU32();

        if (!in_tree) {
            if (data_type == DATA_TYPE_NVLIST and std.mem.eql(u8, name, "vdev_tree")) {
                try scanList(r, true, out);
            } else if (data_type == DATA_TYPE_STRING and nelem == 1 and std.mem.eql(u8, name, "name")) {
                const s = try r.readBytes(try r.readU32());
                const n = @min(s.len, out.name.len - 1);
                @memcpy(out.name[0..n], s[0..n]);
            }
        } else if (data_type == DATA_TYPE_UINT64 and nelem == 1) {
            const value = try r.readU64();
            if (std.mem.eql(u8, name, "id")) {
                out.id = value;
            } else if (std.mem.eql(u8, name, "ashift")) {
                out.ashift = value;
            } else if (std.mem.eql(u8, name, "asize")) {
                out.asize = value;
            } else if (std.mem.eql(u8, name, "metaslab_array")) {
                out.metaslab_array = value;
            } else if (std.mem.eql(u8, name, "metaslab_shift")) {
                out.metaslab_shift = value;
            }
        } else if (std.mem.eql(u8, name, "children")) {
            out.has_children = true;
        }
        r.pos = end;
    }
}

/// The vdev_tree of a label configuration (buf: the nvlist bytes)
pub fn parseVdevTree(buf: []const u8) core.Error!VdevTree {
    if (buf.len < 4 or buf[0] != NV_ENCODE_XDR) return error.NotSupported;
    var r = Reader{ .buf = buf, .pos = 4 };
    var out = VdevTree{};
    try scanList(&r, false, &out);
    // id may be 0; the rest must be present:
    if (out.ashift == 0 or out.asize == 0 or out.metaslab_array == 0 or out.metaslab_shift == 0) {
        return error.DeviceError;
    }
    return out;
}
