// ZLE (zero-length encoding, compression 14; no feature flag needed): a byte
// n below 64 is followed by n + 1 literal bytes; a byte n from 64 up stands
// for n - 63 zeros. Metadata is compressed with it: mostly empty blocks.
const core = @import("zfs_core.zig");

const lit_max = 64; // literal bytes one length byte covers
const zero_max = 256 - lit_max; // zeros one length byte covers

/// Compresses src into dst; null when the result does not fit in dst
pub fn compress(src: []const u8, dst: []u8) ?usize {
    var s: usize = 0;
    var d: usize = 0;
    while (s < src.len) {
        if (d >= dst.len) return null;
        if (src[s] == 0) {
            var n: usize = 1;
            while (n < zero_max and s + n < src.len and src[s + n] == 0) n += 1;
            dst[d] = @intCast(lit_max - 1 + n);
            d += 1;
            s += n;
            continue;
        }
        // Literals up to the next two zeros (a lone zero is cheaper inside):
        var n: usize = 1;
        while (n < lit_max and s + n < src.len) : (n += 1) {
            if (src[s + n] == 0 and (s + n + 1 >= src.len or src[s + n + 1] == 0)) break;
        }
        if (d + 1 + n > dst.len) return null;
        dst[d] = @intCast(n - 1);
        @memcpy(dst[d + 1 ..][0..n], src[s..][0..n]);
        d += 1 + n;
        s += n;
    }
    return d;
}

/// Fills dst from src; dst may be the first part of the block
pub fn decompress(src: []const u8, dst: []u8) core.Error!void {
    var s: usize = 0;
    var d: usize = 0;
    while (d < dst.len) {
        if (s >= src.len) return error.DeviceError;
        const len = @as(usize, src[s]) + 1;
        s += 1;
        if (len <= lit_max) {
            if (s + len > src.len) return error.DeviceError;
            const n = @min(len, dst.len - d);
            @memcpy(dst[d..][0..n], src[s..][0..n]);
            s += len;
            d += n;
        } else {
            const n = @min(len - lit_max, dst.len - d);
            @memset(dst[d..][0..n], 0);
            d += n;
        }
    }
}
