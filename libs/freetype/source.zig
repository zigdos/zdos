// The bytes of a font: all in memory, or read from a file or stream when used
const std = @import("std");

pub const ReadFn = *const fn (?*anyopaque, u64, []u8) bool;

pub const Bytes = struct {
    data: []const u8,
    owned: bool,

    pub fn free(self: Bytes, a: std.mem.Allocator) void {
        if (self.owned) a.free(@constCast(self.data));
    }
};

pub const Source = struct {
    size: u64,
    mem: ?[]const u8 = null,
    ctx: ?*anyopaque = null,
    read: ?ReadFn = null,

    pub fn memory(m: []const u8) Source {
        return .{ .size = m.len, .mem = m };
    }

    // [off, off + len): a slice of the memory, or read into a new block
    pub fn get(self: *const Source, a: std.mem.Allocator, off: u64, len: usize) !Bytes {
        if (off > self.size or len > self.size - off) return error.InvalidFormat;
        if (self.mem) |m| return .{ .data = m[@intCast(off)..][0..len], .owned = false };
        const buf = try a.alloc(u8, len);
        errdefer a.free(buf);
        if (len != 0 and !self.read.?(self.ctx, off, buf)) return error.ReadFailed;
        return .{ .data = buf, .owned = true };
    }
};
