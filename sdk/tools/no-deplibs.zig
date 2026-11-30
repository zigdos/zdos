// Clears #pragma comment(lib, "x.lib") from objects (run by bin/zdos-cc
// for Win32 sources): their .deplibs section (SHT_LLVM_DEPENDENT_LIBRARIES)
// made plain data, so the linker doesn't look for Windows' import
// libraries (the SDK's stubs are them):
//   no-deplibs OBJECT...
const std = @import("std");

const deplibs: u32 = 0x6fff4c04;
const progbits: u32 = 1;

pub fn main() !void {
    var gpa: std.heap.GeneralPurposeAllocator(.{}) = .init;
    const alloc = gpa.allocator();
    const args = try std.process.argsAlloc(alloc);
    for (args[1..]) |path| clear(path) catch |e| {
        std.debug.print("no-deplibs: {s}: {s}\n", .{ path, @errorName(e) });
        std.process.exit(1);
    };
}

fn clear(path: []const u8) !void {
    const f = try std.fs.cwd().openFile(path, .{ .mode = .read_write });
    defer f.close();
    var h: [64]u8 = undefined;
    if (try f.preadAll(&h, 0) < 52 or !std.mem.eql(u8, h[0..4], "\x7fELF")) return; // not ELF: as it is
    if (h[5] != 1) return error.BigEndian;
    const wide = h[4] == 2;
    const shoff: u64 = if (wide) std.mem.readInt(u64, h[0x28..0x30], .little) else std.mem.readInt(u32, h[0x20..0x24], .little);
    const shentsize: u64 = std.mem.readInt(u16, if (wide) h[0x3a..0x3c] else h[0x2e..0x30], .little);
    const shnum: u64 = std.mem.readInt(u16, if (wide) h[0x3c..0x3e] else h[0x30..0x32], .little);
    var i: u64 = 0;
    while (i < shnum) : (i += 1) {
        // sh_type: the second word of each section header
        const at = shoff + i * shentsize + 4;
        var t: [4]u8 = undefined;
        if (try f.preadAll(&t, at) != 4) return error.Truncated;
        if (std.mem.readInt(u32, &t, .little) == deplibs) {
            std.mem.writeInt(u32, &t, progbits, .little);
            try f.pwriteAll(&t, at);
        }
    }
}
