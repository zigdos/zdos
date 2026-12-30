// The results: on the screen, and in a file after every group
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");

var text: [64 << 10]u8 = undefined;
var len: usize = 0;
pub var path: []const u8 = "C:\\GPUTEST.TXT";

pub fn print(comptime f: []const u8, args: anytype) void {
    const s = std.fmt.bufPrint(text[len..], f, args) catch return;
    zdos.print(s);
    len += s.len;
}

pub fn save() zdos.Error!void {
    const f = try zdos.open(path, .write);
    f.writeAll(text[0..len]) catch |err| {
        f.close();
        return err;
    };
    try f.closeChecked();
}

// A failed picture: every fourth pixel as a digit of the colors it
// has, red 4, green 2, blue 1
pub fn picture(name: []const u8, w: usize, h: usize, pixels: []const u32) void {
    if (w != 128 or std.mem.endsWith(u8, name, "CPU")) return;
    var y: usize = 2;
    while (y < h) : (y += 4) {
        var line: [32]u8 = undefined;
        for (&line, 0..) |*o, x| {
            const p = pixels[y * w + x * 4 + 2];
            const n: u8 = @intCast((p >> 23 & 1) << 2 | (p >> 15 & 1) << 1 | (p >> 7 & 1));
            o.* = if (n == 0) '.' else '0' + n;
        }
        print("  {s}\n", .{line});
    }
}

pub fn micros() u64 {
    return zdos.nanos() / 1000;
}

pub fn allocPages(count: usize) ?[*]align(4096) u8 {
    const all = zdos.allocator.alloc(u8, (count + 1) * 4096) catch return null;
    @memset(all, 0);
    return @ptrFromInt(std.mem.alignForward(usize, @intFromPtr(all.ptr), 4096));
}
