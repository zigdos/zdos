// VERSION.ZDL: Win32's file versions (version.dll's), from ZDOS's
// header (file_version at byte 8) and the file's name.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
const Api = zdos.version_api.Api;

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("version/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

const cc = w.cc;
const BOOL = w.BOOL;

pub const zdos_library: Api = blk: {
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| @field(t, f.name) = &@field(@This(), f.name);
    break :blk t;
};

const FIXED = extern struct {
    dwSignature: u32 = 0xFEEF04BD,
    dwStrucVersion: u32 = 0x00010000,
    dwFileVersionMS: u32 = 0,
    dwFileVersionLS: u32 = 0,
    dwProductVersionMS: u32 = 0,
    dwProductVersionLS: u32 = 0,
    dwFileFlagsMask: u32 = 0x3F,
    dwFileFlags: u32 = 0,
    dwFileOS: u32 = 0x40004, // VOS_NT_WINDOWS32
    dwFileType: u32 = 1, // VFT_APP
    dwFileSubtype: u32 = 0,
    dwFileDateMS: u32 = 0,
    dwFileDateLS: u32 = 0,
};

const keys = [_][]const u8{ "FileVersion", "ProductVersion", "FileDescription", "ProductName", "InternalName", "OriginalFilename", "CompanyName", "LegalCopyright" };

// The block, this library's own layout: "ZVER", the fixed part, the
// translation, then each key's value as UTF-16 and as bytes, 0-ended
const Block = extern struct {
    magic: [4]u8 = .{ 'Z', 'V', 'E', 'R' },
    fixed: FIXED = .{},
    translation: [2]u16 = .{ 0x0409, 1200 },
    wide: [keys.len][80]u16 = undefined,
    narrow: [keys.len][80]u8 = undefined,
};

const ERROR_FILE_NOT_FOUND = 2;
const ERROR_INSUFFICIENT_BUFFER = 122;
const ERROR_RESOURCE_TYPE_NOT_FOUND = 1813;

var kernel: ?*const zdos.kernel_api.Api = null;

fn fail(code: u32) void {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch null;
    if (kernel) |k| k.SetLastError(code);
}

// The header's version; null (the error set): none or not ZDOS's
fn versionOf(path: []const u8) ?u32 {
    const f = zdos.open(path, .read) catch {
        fail(ERROR_FILE_NOT_FOUND);
        return null;
    };
    defer f.close();
    var h: [12]u8 = undefined;
    if ((f.read(&h) catch 0) < 12 or h[0] != 'Z') {
        fail(ERROR_RESOURCE_TYPE_NOT_FOUND);
        return null;
    }
    const v = std.mem.readInt(u32, h[8..12], .little);
    if (v == 0) {
        fail(ERROR_RESOURCE_TYPE_NOT_FOUND);
        return null;
    }
    return v;
}

fn fill(b: *Block, path: []const u8, v: u32) void {
    b.* = .{};
    const major = v >> 24;
    const minor = (v >> 16) & 0xFF;
    const patch = (v >> 8) & 0xFF;
    const build = v & 0xFF;
    b.fixed.dwFileVersionMS = major << 16 | minor;
    b.fixed.dwFileVersionLS = patch << 16 | build;
    b.fixed.dwProductVersionMS = b.fixed.dwFileVersionMS;
    b.fixed.dwProductVersionLS = b.fixed.dwFileVersionLS;
    if (std.ascii.endsWithIgnoreCase(path, ".ZDL") or std.ascii.endsWithIgnoreCase(path, ".DLL")) b.fixed.dwFileType = 2; // VFT_DLL
    // VFT_DRV:
    if (std.ascii.endsWithIgnoreCase(path, ".SYS")) b.fixed.dwFileType = 3;
    var vb: [32]u8 = undefined;
    const ver = std.fmt.bufPrint(&vb, "{d}.{d}.{d}.{d}", .{ major, minor, patch, build }) catch "";
    const base = std.fs.path.basenameWindows(path);
    const stem = base[0 .. std.mem.lastIndexOfScalar(u8, base, '.') orelse base.len];
    const values = [keys.len][]const u8{ ver, ver, stem, stem, stem, base, "", "" };
    for (values, 0..) |val, i| {
        const n = @min(val.len, 79);
        @memcpy(b.narrow[i][0..n], val[0..n]);
        b.narrow[i][n] = 0;
        const k = w.toWide(val[0..n], b.wide[i][0..79]);
        b.wide[i][k] = 0;
    }
}

fn sizeOf(path: []const u8, handle: ?*u32) u32 {
    if (handle) |h| h.* = 0;
    _ = versionOf(path) orelse return 0;
    return @sizeOf(Block);
}

fn infoOf(path: []const u8, len: u32, data: ?*anyopaque) BOOL {
    const v = versionOf(path) orelse return 0;
    const d = data orelse return 0;
    if (len < @sizeOf(Block)) {
        fail(ERROR_INSUFFICIENT_BUFFER);
        return 0;
    }
    fill(@ptrCast(@alignCast(d)), path, v);
    return 1;
}

fn GetFileVersionInfoSizeW(path: ?[*:0]const u16, handle: ?*u32) callconv(cc) u32 {
    var buf: [600]u8 = undefined;
    return sizeOf(w.fromWide(path orelse return 0, -1, &buf), handle);
}

fn GetFileVersionInfoSizeA(path: ?[*:0]const u8, handle: ?*u32) callconv(cc) u32 {
    return sizeOf(std.mem.span(path orelse return 0), handle);
}

fn GetFileVersionInfoW(path: ?[*:0]const u16, _: u32, len: u32, data: ?*anyopaque) callconv(cc) BOOL {
    var buf: [600]u8 = undefined;
    return infoOf(w.fromWide(path orelse return 0, -1, &buf), len, data);
}

fn GetFileVersionInfoA(path: ?[*:0]const u8, _: u32, len: u32, data: ?*anyopaque) callconv(cc) BOOL {
    return infoOf(std.mem.span(path orelse return 0), len, data);
}

fn GetFileVersionInfoSizeExW(_: u32, path: ?[*:0]const u16, handle: ?*u32) callconv(cc) u32 {
    return GetFileVersionInfoSizeW(path, handle);
}

fn GetFileVersionInfoExW(_: u32, path: ?[*:0]const u16, handle: u32, len: u32, data: ?*anyopaque) callconv(cc) BOOL {
    return GetFileVersionInfoW(path, handle, len, data);
}

// "\", "\VarFileInfo\Translation", "\StringFileInfo\<any>\Key"
fn query(block: ?*const anyopaque, sub: []const u8, out: ?*?*anyopaque, len: ?*u32, wide: bool) BOOL {
    const b: *const Block = @ptrCast(@alignCast(block orelse return 0));
    if (!std.mem.eql(u8, &b.magic, "ZVER")) return 0;
    const o = out orelse return 0;
    const s = std.mem.trimLeft(u8, sub, "\\");
    if (s.len == 0) {
        o.* = @constCast(@ptrCast(&b.fixed));
        if (len) |l| l.* = @sizeOf(FIXED);
        return 1;
    }
    if (std.ascii.eqlIgnoreCase(s, "VarFileInfo\\Translation")) {
        o.* = @constCast(@ptrCast(&b.translation));
        if (len) |l| l.* = 4;
        return 1;
    }
    if (std.ascii.startsWithIgnoreCase(s, "StringFileInfo\\")) {
        const rest = s["StringFileInfo\\".len..];
        const key = rest[(std.mem.indexOfScalar(u8, rest, '\\') orelse return 0) + 1 ..];
        for (keys, 0..) |k, i| if (std.ascii.eqlIgnoreCase(k, key)) {
            if (wide) {
                o.* = @constCast(@ptrCast(&b.wide[i]));
                if (len) |l| l.* = @intCast(std.mem.indexOfScalar(u16, &b.wide[i], 0).? + 1);
            } else {
                o.* = @constCast(@ptrCast(&b.narrow[i]));
                if (len) |l| l.* = @intCast(std.mem.indexOfScalar(u8, &b.narrow[i], 0).? + 1);
            }
            return 1;
        };
    }
    return 0;
}

fn VerQueryValueW(block: ?*const anyopaque, sub: ?[*:0]const u16, out: ?*?*anyopaque, len: ?*u32) callconv(cc) BOOL {
    var buf: [256]u8 = undefined;
    return query(block, w.fromWide(sub orelse return 0, -1, &buf), out, len, true);
}

fn VerQueryValueA(block: ?*const anyopaque, sub: ?[*:0]const u8, out: ?*?*anyopaque, len: ?*u32) callconv(cc) BOOL {
    return query(block, std.mem.span(sub orelse return 0), out, len, false);
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
