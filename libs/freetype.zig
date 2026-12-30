// FREETYPE.ZDL: FreeType 2.15 for TrueType, OpenType, and WOFF fonts,
// called with the C convention; one copy for every program
const std = @import("std");
const zdos = @import("zdos");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 2, 15, 0, 0 };
pub const zdos_optimize = .fast;

// What the library needs of ZDOS (memory and files of the caller):
pub const sys = struct {
    pub fn alloc(n: usize) ?[*]u8 {
        return zdos.alloc(n);
    }

    pub fn free(p: [*]u8) void {
        zdos.free(@alignCast(p));
    }

    pub const File = struct {
        f: zdos.File,

        pub fn size(self: *File) !u64 {
            return self.f.size();
        }

        pub fn readAt(self: *File, off: u64, buf: []u8) bool {
            self.f.seek(off) catch return false;
            var done: usize = 0;
            while (done < buf.len) {
                const n = self.f.read(buf[done..]) catch return false;
                if (n == 0) return false;
                done += n;
            }
            return true;
        }

        pub fn close(self: *File) void {
            self.f.close();
        }
    };

    pub fn openFile(path: []const u8) !File {
        return .{ .f = try zdos.open(path, .read) };
    }
};

const modules = .{
    @import("freetype/face.zig"),
    @import("freetype/calc.zig"),
    @import("freetype/outline.zig"),
    @import("freetype/info.zig"),
    @import("freetype/glyph.zig"),
    @import("freetype/stroke.zig"),
    @import("freetype/cache.zig"),
    @import("freetype/misc.zig"),
    @import("freetype/cpal.zig"),
    @import("freetype/colr.zig"),
};

// The slots: the list Zig programs call by (apps/zdos/freetype.zig),
// in the order of exports.def, which C import stubs come from
const names = zdos.freetype.names;

comptime {
    @setEvalBranchQuota(200000);
    const def = @embedFile("freetype/exports.def");
    var lines = std.mem.tokenizeAny(u8, def, "\r\n");
    var i: usize = 0;
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (!std.mem.startsWith(u8, line, "X(")) continue;
        const name = line[2 .. line.len - 1];
        if (i >= names.len or !std.mem.eql(u8, names[i], name)) @compileError("exports.def: " ++ name ++ " is not slot " ++ std.fmt.comptimePrint("{d}", .{i + 1}));
        i += 1;
    }
    if (i != names.len) @compileError("exports.def lacks slots of apps/zdos/freetype.zig");
}

fn find(comptime name: []const u8) *const anyopaque {
    inline for (modules) |m| {
        if (@hasDecl(m, name)) return @ptrCast(&@field(m, name));
    }
    @compileError("no " ++ name);
}

const Table = extern struct { slots: usize, fns: [names.len]*const anyopaque };

pub export const zdos_library_shared: u8 = 1;

const zdos_library: Table = blk: {
    @setEvalBranchQuota(100000);
    var tbl: Table = .{ .slots = names.len, .fns = undefined };
    for (names, 0..) |n, i| tbl.fns[i] = find(n);
    break :blk tbl;
};

// Exported with its names (zdos.namedAs):
comptime {
    if (!@import("builtin").is_test) @export(zdos.namedAs(Table, zdos_library, &names), .{ .name = "zdos_library" });
}
