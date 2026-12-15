const std = @import("std");
const core = @import("zfs_core.zig");

const MATCH_BITS = 6;
const MATCH_MIN = 3;

/// LZJB decompression (the original ZFS compression).
/// Stops when dst is full: dst may be the first part of the block.
pub fn decompress(src: []const u8, dst: []u8) core.Error!usize {
    var src_idx: usize = 0;
    var dst_idx: usize = 0;
    var copymap: u8 = 0;
    var copybit: u8 = 0;

    while (src_idx < src.len and dst_idx < dst.len) {
        // A control byte every 8 items; bit set = match, clear = literal:
        if (copybit == 0) {
            copymap = src[src_idx];
            src_idx += 1;
            copybit = 1;
        }

        if ((copymap & copybit) != 0) {
            if (src_idx + 2 > src.len) return error.DeviceError;

            const m_high = src[src_idx];
            const m_low = src[src_idx + 1];
            src_idx += 2;

            // 6-bit length (minus MATCH_MIN), 10-bit offset:
            const match_len = (m_high >> (8 - MATCH_BITS)) + MATCH_MIN;
            const offset = ((@as(u16, m_high) & ((1 << (8 - MATCH_BITS)) - 1)) << 8) | m_low;

            if (offset == 0 or dst_idx < offset) return error.DeviceError;
            var match_idx = dst_idx - offset;

            const n = @min(match_len, dst.len - dst_idx);
            var i: usize = 0;
            while (i < n) : (i += 1) {
                dst[dst_idx] = dst[match_idx];
                dst_idx += 1;
                match_idx += 1;
            }
        } else {
            if (src_idx >= src.len or dst_idx >= dst.len) break;
            dst[dst_idx] = src[src_idx];
            src_idx += 1;
            dst_idx += 1;
        }

        copybit <<= 1;
    }

    return dst_idx;
}
