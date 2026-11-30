// Bitmap fonts (.zfn, tools/make-fonts.py): a fixed cell, glyphs in
// code point order.
const std = @import("std");
const zdos = @import("../zdos.zig");

pub const Zfn = struct {
    data: []u8,
    width: u8,
    height: u8,
    count: u32,
    baseline: u8, // rows above it, from 'H'

    const header = 16;

    pub fn load(allocator: std.mem.Allocator, path: []const u8) !Zfn {
        const f = try zdos.open(path, .read);
        defer f.close();
        const size: usize = @intCast(try f.size());
        if (size < header) return error.InvalidFont;
        const data = try allocator.alloc(u8, size);
        errdefer allocator.free(data);
        var done: usize = 0;
        while (done < size) {
            const n = try f.read(data[done..]);
            if (n == 0) return error.InvalidFont;
            done += n;
        }
        return parse(data);
    }

    pub fn parse(data: []u8) !Zfn {
        if (data.len < header or !std.mem.eql(u8, data[0..4], "ZFNT") or data[4] != 1) return error.InvalidFont;
        var z: Zfn = .{
            .data = data,
            .width = data[5],
            .height = data[6],
            .count = std.mem.readInt(u32, data[8..12], .little),
            .baseline = 0,
        };
        if (z.width == 0 or z.height == 0 or header + @as(usize, z.count) * z.stride() > data.len) return error.InvalidFont;
        z.baseline = z.height - z.height / 4;
        if (z.glyph('H')) |g| {
            var last: u8 = 0;
            for (0..z.height) |r| {
                if (std.mem.indexOfNone(u8, g[r * z.rowBytes() ..][0..z.rowBytes()], &.{0}) != null) last = @intCast(r);
            }
            if (last > 0) z.baseline = last + 1;
        }
        return z;
    }

    pub fn free(self: *Zfn, allocator: std.mem.Allocator) void {
        allocator.free(self.data);
    }

    pub fn rowBytes(self: *const Zfn) usize {
        return (@as(usize, self.width) + 7) / 8;
    }

    fn stride(self: *const Zfn) usize {
        return 4 + self.rowBytes() * self.height;
    }

    fn codeAt(self: *const Zfn, i: usize) u32 {
        return std.mem.readInt(u32, self.data[header + i * self.stride() ..][0..4], .little);
    }

    // Its rows, or null if the font lacks it
    pub fn glyph(self: *const Zfn, cp: u21) ?[]const u8 {
        var lo: usize = 0;
        var hi: usize = self.count;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            const c = self.codeAt(mid);
            if (c == cp) {
                const at = header + mid * self.stride() + 4;
                return self.data[at..][0 .. self.rowBytes() * self.height];
            }
            if (c < cp) lo = mid + 1 else hi = mid;
        }
        return null;
    }
};
