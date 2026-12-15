const std = @import("std");
const core = @import("zfs_core.zig");

/// LZ4 block decompression for ZFS. A ZFS-LZ4 block starts with the 4-byte
/// big-endian length of the LZ4 stream that follows (the rest is padding).
/// Stops when decompressed is full: it may be the first part of the block.
pub fn decompress(block: []const u8, decompressed: []u8) core.Error!usize {
    if (block.len < 4) return error.DeviceError;
    const stream_len = std.mem.readInt(u32, block[0..4], .big);
    if (stream_len > block.len - 4) return error.DeviceError;
    const compressed = block[0 .. 4 + stream_len];

    var src_idx: usize = 4;
    var dst_idx: usize = 0;

    while (src_idx < compressed.len) {
        if (src_idx >= compressed.len) break;

        // Token: literal length (high nibble), match length (low nibble):
        const token = compressed[src_idx];
        src_idx += 1;

        var literal_len: usize = token >> 4;
        if (literal_len == 15) {
            while (src_idx < compressed.len) {
                const byte = compressed[src_idx];
                src_idx += 1;
                literal_len += byte;
                if (byte != 255) break;
            }
        }

        if (literal_len > 0) {
            if (src_idx + literal_len > compressed.len) return error.DeviceError;
            const n = @min(literal_len, decompressed.len - dst_idx);
            @memcpy(decompressed[dst_idx..][0..n], compressed[src_idx..][0..n]);
            src_idx += literal_len;
            dst_idx += n;
            if (dst_idx == decompressed.len) break;
        }

        if (src_idx >= compressed.len) break;

        // Match offset, 16-bit little-endian:
        if (src_idx + 2 > compressed.len) return error.DeviceError;
        const offset = std.mem.readInt(u16, compressed[src_idx..][0..2], .little);
        src_idx += 2;
        if (offset == 0) return error.DeviceError;

        var match_len: usize = token & 0x0F;
        if (match_len == 15) {
            while (src_idx < compressed.len) {
                const byte = compressed[src_idx];
                src_idx += 1;
                match_len += byte;
                if (byte != 255) break;
            }
        }
        match_len += 4; // minimum match length

        if (dst_idx < offset) return error.DeviceError;
        var match_idx = dst_idx - offset;

        const n = @min(match_len, decompressed.len - dst_idx);
        var i: usize = 0;
        while (i < n) : (i += 1) {
            decompressed[dst_idx] = decompressed[match_idx];
            dst_idx += 1;
            match_idx += 1;
        }
        if (dst_idx == decompressed.len) break;
    }

    return dst_idx;
}
