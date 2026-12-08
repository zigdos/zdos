// zig build test's helpers for the libraries' tests.zig (not a
// library: build.zig leaves it out)
const std = @import("std");

// What a test needs of ZDOS before it calls a library: the host's
// heap, one task, the libraries it loads (zdos.hostTests)
pub fn host() void {
    @import("zdos").hostTests(load);
}

// A library by its ZDL name: this test program's own table of it
fn load(name: [*]const u8, len: usize) callconv(@import("abi").cc) ?*const anyopaque {
    const n = name[0..len];
    const all = .{
        .{ "KERNEL", @import("kernel.zig") }, .{ "USER", @import("user.zig") },
        .{ "GDI", @import("gdi.zig") },       .{ "ADVAPI", @import("advapi.zig") },
        .{ "OLE", @import("ole.zig") },       .{ "OLEAUT", @import("oleaut.zig") },
        .{ "SHELL", @import("shell.zig") },   .{ "SHLWAPI", @import("shlwapi.zig") },
        .{ "COMCTL", @import("comctl.zig") }, .{ "UXTHEME", @import("uxtheme.zig") },
    };
    inline for (all) |l| if (std.ascii.eqlIgnoreCase(n, l[0])) return @ptrCast(&l[1].zdos_library);
    return null;
}

pub fn W(comptime s: []const u8) [*:0]const u16 {
    return std.unicode.utf8ToUtf16LeStringLiteral(s);
}

// A 260-character buffer holding s, for the functions that change it
// zlint ok: tests only
pub fn buf(comptime s: []const u8) [260:0]u16 {
    var b: [260:0]u16 = @splat(0);
    const w = std.unicode.utf8ToUtf16LeStringLiteral(s);
    @memcpy(b[0..w.len], w);
    return b;
}

// The 0-ended text at p is s
pub fn eqW(comptime s: []const u8, p: anytype) !void {
    const want = std.unicode.utf8ToUtf16LeStringLiteral(s);
    const got: [*:0]const u16 = @ptrCast(p);
    const g = std.mem.span(got);
    if (!std.mem.eql(u16, want, g)) {
        std.debug.print("want \"{s}\", got \"{}\"\n", .{ s, std.unicode.fmtUtf16Le(g) });
        return error.TestExpectedEqual;
    }
}

// As 8-bit text
pub fn eqA(comptime s: []const u8, p: anytype) !void {
    const got: [*:0]const u8 = @ptrCast(p);
    try std.testing.expectEqualStrings(s, std.mem.span(got));
}

pub fn eq(want: anytype, got: @TypeOf(want)) !void {
    try std.testing.expectEqual(want, got);
}

// A BOOL (or bool) true; no: false
pub fn ok(v: anytype) !void {
    if (!truth(v)) return error.TestUnexpectedResult;
}

pub fn no(v: anytype) !void {
    if (truth(v)) return error.TestUnexpectedResult;
}

fn truth(v: anytype) bool {
    return switch (@typeInfo(@TypeOf(v))) {
        .bool => v,
        else => v != 0,
    };
}
