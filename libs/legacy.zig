// LEGACY.ZDL: rarely used and outdated Windows calls, kept out of
// the libraries every program loads: TAPI32 (no telephone lines),
// USER32's DDE and WinHelp, KERNEL32's 16-bit era files, the old
// metafiles of GDI32. Windows' programs find USER32's, KERNEL32's and
// GDI32's here through those ZDLs (program.zig's partners).
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
const Api = zdos.legacy_api.Api;

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("legacy/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

const tapi = @import("legacy/tapi.zig");
const dde = @import("legacy/dde.zig");
const files = @import("legacy/files.zig");
const meta = @import("legacy/meta.zig");

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(10000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| {
        const M = for (.{ tapi, dde, files, meta }) |m| {
            if (@hasDecl(m, f.name)) break m;
        } else @compileError("no " ++ f.name);
        @field(t, f.name) = &@field(M, f.name);
    }
    break :blk t;
};

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
