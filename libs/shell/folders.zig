// SPECIAL FOLDERS (CSIDL, known folder IDs) as ZDOS's folders:
// Program Files is %ProgramFiles% (start-up: C:\PROGRAMS), Windows'
// C:\SYSTEM, the user's own folders HOME, the Start menu HOME\Menu
// and its Startup.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../shell.zig");
const s = zdos.shell_api;
const w = zdos.win32;
const cc = core.cc;
const HR = i32;
const BOOL = w.BOOL;

const S_OK = w.S_OK;
const E_FAIL = w.E_FAIL;
const E_INVALIDARG = w.E_INVALIDARG;
const E_OUTOFMEMORY = w.E_OUTOFMEMORY;
const HR_NOT_FOUND: HR = @bitCast(@as(u32, 0x80070002));
const CSIDL_FLAG_CREATE = 0x8000;
const CSIDL_FLAG_MASK = 0xFF00;
const KF_FLAG_CREATE = 0x8000;

fn boot() u8 {
    var buf: [8]u8 = undefined;
    const d = zdos.getVar("SYSTEMDRIVE", &buf) orelse return 'C';
    return if (d.len > 0) d[0] else 'C';
}

fn varOr(name: []const u8, buf: []u8, comptime fallback: []const u8, tail: []const u8) ?[]const u8 {
    if (zdos.getVar(name, buf)) |v| if (v.len > 0) return v;
    return std.fmt.bufPrint(buf, "{c}:" ++ fallback ++ "{s}", .{ boot(), tail }) catch null;
}

// HOME and a folder in it ("" for HOME itself)
fn home(buf: []u8, sub: []const u8) ?[]const u8 {
    var hb: [300]u8 = undefined;
    var fb: [16]u8 = undefined;
    const h = zdos.getVar("HOME", &hb) orelse (std.fmt.bufPrint(&fb, "{c}:\\USERS\\ROOT", .{boot()}) catch return null);
    return std.fmt.bufPrint(buf, "{s}{s}{s}", .{ h, if (sub.len > 0) "\\" else "", sub }) catch null;
}

fn programs(buf: []u8, sub: []const u8) ?[]const u8 {
    var pb: [300]u8 = undefined;
    const p = varOr("ProgramFiles", &pb, "\\PROGRAMS", "") orelse return null;
    return std.fmt.bufPrint(buf, "{s}{s}", .{ p, sub }) catch null;
}

pub fn folderPath(csidl: i32, buf: []u8) ?[]const u8 {
    var tmp: [300]u8 = undefined;
    return switch (csidl & 0xFF) {
        0x26, 0x2A => programs(buf, ""), // PROGRAM_FILES (X86)
        0x2B, 0x2C => if (zdos.getVar("CommonProgramFiles", buf)) |v| v else programs(buf, "\\COMMON"),
        0x1A => if (zdos.getVar("APPDATA", buf)) |v| v else home(buf, "AppData"),
        0x1C => if (zdos.getVar("LOCALAPPDATA", buf)) |v| v else (if (zdos.getVar("APPDATA", &tmp)) |v| copy(buf, v) else home(buf, "AppData")),
        0x23 => if (zdos.getVar("ProgramData", buf)) |v| v else programs(buf, "\\DATA"), // COMMON_APPDATA
        // DESKTOP, PERSONAL, DESKTOPDIRECTORY, PROFILE, MYMUSIC, MYVIDEO,
        // MYPICTURES, TEMPLATES and FAVORITES:
        0x00, 0x05, 0x10, 0x28, 0x0D, 0x0E, 0x27, 0x15, 0x06 => home(buf, ""),
        0x02, 0x0B => home(buf, "Menu"), // PROGRAMS, STARTMENU
        0x07 => home(buf, "Menu\\Startup"),
        0x16, 0x17 => varOr("", buf, "\\SYSTEM\\Menu", ""),
        0x18 => varOr("", buf, "\\SYSTEM\\Menu\\Startup", ""),
        // WINDOWS, SYSTEM, SYSTEMX86:
        0x24, 0x25, 0x29 => varOr("SystemRoot", buf, "\\SYSTEM", ""),
        0x14 => varOr("", buf, "\\SYSTEM\\FONTS", ""),
        // COMMON_DOCUMENTS, COMMON_DESKTOPDIRECTORY, COMMON_TEMPLATES:
        0x2E, 0x19, 0x2D => varOr("PUBLIC", buf, "\\USERS", ""),
        0x20, 0x21, 0x22 => tempPath(buf), // INTERNET_CACHE, COOKIES, HISTORY
        else => null,
    };
}

fn copy(buf: []u8, v: []const u8) ?[]const u8 {
    if (v.len > buf.len) return null;
    @memcpy(buf[0..v.len], v);
    return buf[0..v.len];
}

// A folder with no drive (TEMP=\TEMP) is on the boot drive
fn tempPath(buf: []u8) ?[]const u8 {
    var vb: [300]u8 = undefined;
    const v = zdos.getVar("TEMP", &vb) orelse return varOr("", buf, "\\TEMP", "");
    if (v.len > 0 and (v[0] == '\\' or v[0] == '/')) return std.fmt.bufPrint(buf, "{c}:{s}", .{ boot(), v }) catch null;
    if (v.len > buf.len) return null;
    @memcpy(buf[0..v.len], v);
    return buf[0..v.len];
}

// Made, with the folders above it, when asked to
fn ensure(path: []const u8) void {
    var i: usize = 3;
    while (i <= path.len) : (i += 1) {
        if (i < path.len and path[i] != '\\') continue;
        zdos.makeDir(path[0..i]) catch {};
    }
}

// The user's and programs' data folders (APPDATA, LOCAL_APPDATA,
// COMMON_APPDATA) always there, as Windows' are; others when asked
fn pathFor(csidl: i32, buf: []u8) ?[]const u8 {
    const p = folderPath(csidl, buf) orelse return null;
    const data = switch (csidl & 0xFF) {
        0x1A, 0x1C, 0x23 => true,
        else => false,
    };
    if (data or csidl & CSIDL_FLAG_CREATE != 0) ensure(p);
    return p;
}

fn wideOut(p: []const u8, out: [*]u16, max: usize) bool {
    var wide: [s.MAX_PATH + 1]u16 = undefined;
    const n = w.toWide(p, &wide);
    if (n >= max) return false;
    @memcpy(out[0 .. n + 1], wide[0 .. n + 1]);
    return true;
}

fn ansiOut(p: []const u8, out: [*]u8, max: usize) bool {
    if (p.len >= max) return false;
    @memcpy(out[0..p.len], p);
    out[p.len] = 0;
    return true;
}

pub fn SHGetFolderPathW(_: w.HWND, csidl: i32, _: w.HANDLE, _: u32, out: ?[*]u16) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    var buf: [s.MAX_PATH]u8 = undefined;
    const p = pathFor(csidl, &buf) orelse return E_FAIL;
    return if (wideOut(p, o, s.MAX_PATH)) S_OK else E_FAIL;
}

pub fn SHGetFolderPathA(_: w.HWND, csidl: i32, _: w.HANDLE, _: u32, out: ?[*]u8) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    var buf: [s.MAX_PATH]u8 = undefined;
    const p = pathFor(csidl, &buf) orelse return E_FAIL;
    return if (ansiOut(p, o, s.MAX_PATH)) S_OK else E_FAIL;
}

pub fn SHGetSpecialFolderPathW(_: w.HWND, out: ?[*]u16, csidl: i32, create: BOOL) callconv(cc) BOOL {
    const o = out orelse return 0;
    var buf: [s.MAX_PATH]u8 = undefined;
    const p = pathFor(csidl | (if (create != 0) @as(i32, CSIDL_FLAG_CREATE) else 0), &buf) orelse return 0;
    return @intFromBool(wideOut(p, o, s.MAX_PATH));
}

pub fn SHGetSpecialFolderPathA(_: w.HWND, out: ?[*]u8, csidl: i32, create: BOOL) callconv(cc) BOOL {
    const o = out orelse return 0;
    var buf: [s.MAX_PATH]u8 = undefined;
    const p = pathFor(csidl | (if (create != 0) @as(i32, CSIDL_FLAG_CREATE) else 0), &buf) orelse return 0;
    return @intFromBool(ansiOut(p, o, s.MAX_PATH));
}

// KNOWN FOLDERS: their GUIDs as CSIDLs

const Known = struct { id: s.GUID, csidl: i32 };

fn g(a: u32, b: u16, c: u16, d: [8]u8) s.GUID {
    return .{ .Data1 = a, .Data2 = b, .Data3 = c, .Data4 = d };
}

const known = [_]Known{
    .{ .id = g(0x905e63b6, 0xc1bf, 0x494e, .{ 0xb2, 0x9c, 0x65, 0xb7, 0x32, 0xd3, 0xd2, 0x1a }), .csidl = 0x26 }, // ProgramFiles
    .{ .id = g(0x7c5a40ef, 0xa0fb, 0x4bfc, .{ 0x87, 0x4a, 0xc0, 0xf2, 0xe0, 0xb9, 0xfa, 0x8e }), .csidl = 0x2A }, // ProgramFilesX86
    .{ .id = g(0x6d809377, 0x6af0, 0x444b, .{ 0x89, 0x57, 0xa3, 0x77, 0x3f, 0x02, 0x20, 0x0e }), .csidl = 0x26 }, // ProgramFilesX64
    .{ .id = g(0xf7f1ed05, 0x9f6d, 0x47a2, .{ 0xaa, 0xae, 0x29, 0xd3, 0x17, 0xc6, 0xf0, 0x66 }), .csidl = 0x2B }, // ProgramFilesCommon
    .{ .id = g(0x3eb685db, 0x65f9, 0x4cf6, .{ 0xa0, 0x3a, 0xe3, 0xef, 0x65, 0x72, 0x9f, 0x3d }), .csidl = 0x1A }, // RoamingAppData
    .{ .id = g(0xf1b32785, 0x6fba, 0x4fcf, .{ 0x9d, 0x55, 0x7b, 0x8e, 0x7f, 0x15, 0x70, 0x91 }), .csidl = 0x1C }, // LocalAppData
    .{ .id = g(0x62ab5d82, 0xfdc1, 0x4dc3, .{ 0xa9, 0xdd, 0x07, 0x0d, 0x1d, 0x49, 0x5d, 0x97 }), .csidl = 0x23 }, // ProgramData
    .{ .id = g(0xfdd39ad0, 0x238f, 0x46af, .{ 0xad, 0xb4, 0x6c, 0x85, 0x48, 0x03, 0x69, 0xc7 }), .csidl = 0x05 }, // Documents
    .{ .id = g(0xb4bfcc3a, 0xdb2c, 0x424c, .{ 0xb0, 0x29, 0x7f, 0xe9, 0x9a, 0x87, 0xc6, 0x41 }), .csidl = 0x10 }, // Desktop
    .{ .id = g(0x5e6c858f, 0x0e22, 0x4760, .{ 0x9a, 0xfe, 0xea, 0x33, 0x17, 0xb6, 0x71, 0x73 }), .csidl = 0x28 }, // Profile
    .{ .id = g(0xf38bf404, 0x1d43, 0x42f2, .{ 0x93, 0x05, 0x67, 0xde, 0x0b, 0x28, 0xfc, 0x23 }), .csidl = 0x24 }, // Windows
    .{ .id = g(0x1ac14e77, 0x02e7, 0x4e5d, .{ 0xb7, 0x44, 0x2e, 0xb1, 0xae, 0x51, 0x98, 0xb7 }), .csidl = 0x25 }, // System
    .{ .id = g(0xfd228cb7, 0xae11, 0x4ae3, .{ 0x86, 0x4c, 0x16, 0xf3, 0x91, 0x0a, 0xb8, 0xfe }), .csidl = 0x14 }, // Fonts
    .{ .id = g(0x374de290, 0x123f, 0x4565, .{ 0x91, 0x64, 0x39, 0xc4, 0x92, 0x5e, 0x46, 0x7b }), .csidl = 0x05 }, // Downloads: the home folder
};

pub fn SHGetKnownFolderPath(id: ?*const s.GUID, flags: u32, _: w.HANDLE, out: ?*?[*:0]u16) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    const want = id orelse return E_INVALIDARG;
    const csidl = for (known) |k| {
        if (std.meta.eql(k.id, want.*)) break k.csidl;
    } else return HR_NOT_FOUND;
    var buf: [s.MAX_PATH]u8 = undefined;
    const p = pathFor(csidl | (if (flags & KF_FLAG_CREATE != 0) @as(i32, CSIDL_FLAG_CREATE) else 0), &buf) orelse return E_FAIL;
    var wide: [s.MAX_PATH + 1]u16 = undefined;
    const n = w.toWide(p, &wide);
    const ole = core.O() orelse return E_FAIL;
    const mem: [*]u16 = @ptrCast(@alignCast(ole.CoTaskMemAlloc((n + 1) * 2) orelse return E_OUTOFMEMORY));
    @memcpy(mem[0 .. n + 1], wide[0 .. n + 1]);
    o.* = @ptrCast(mem);
    return S_OK;
}

// ITEM ID LISTS: a path, one SHITEMID of a UTF-16 path and its 0,
// then the 0 ending

// A path's list, in COM's memory (ILFree, CoTaskMemFree)
pub fn pidlOf(path: []const u8) ?*anyopaque {
    var wide: [1024]u16 = undefined;
    const n = w.toWide(path, &wide);
    const bytes = 2 + (n + 1) * 2;
    const ole = core.O() orelse return null;
    const mem: [*]u8 = @ptrCast(ole.CoTaskMemAlloc(bytes + 2) orelse return null);
    std.mem.writeInt(u16, mem[0..2], @intCast(bytes), .little);
    @memcpy(mem[2..][0 .. (n + 1) * 2], std.mem.sliceAsBytes(wide[0 .. n + 1]));
    std.mem.writeInt(u16, mem[bytes..][0..2], 0, .little);
    return mem;
}

// The path a list holds (UTF-8)
pub fn pathOfPidl(pidl: ?*const anyopaque, buf: []u8) ?[]const u8 {
    const p: [*]const u8 = @ptrCast(pidl orelse return null);
    const cb = std.mem.readInt(u16, p[0..2], .little);
    if (cb < 4) return null;
    var wide: [1024]u16 = undefined;
    const n = @min((cb - 2) / 2, wide.len);
    @memcpy(std.mem.sliceAsBytes(wide[0..n]), p[2..][0 .. n * 2]);
    const len = std.mem.indexOfScalar(u16, wide[0..n], 0) orelse n;
    return w.fromWide(@ptrCast(&wide), @intCast(len), buf);
}

// The folders that aren't on a drive: their Windows parsing names
pub const computer = "::{20D04FE0-3AEA-1069-A2D8-08002B30309D}";
const network = "::{F02C1A0D-BE21-4350-88B0-7367FC96EF3C}";

// "Computer" for Computer's list ...; null for a path
pub fn virtualName(path: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, path, computer)) return "Computer";
    if (std.mem.eql(u8, path, network)) return "Network";
    return null;
}

pub fn SHGetSpecialFolderLocation(_: w.HWND, csidl: i32, out: ?*?*anyopaque) callconv(cc) HR {
    const o = out orelse return E_INVALIDARG;
    o.* = null;
    var buf: [s.MAX_PATH]u8 = undefined;
    const p = switch (csidl & 0xFF) {
        0x11 => computer, // CSIDL_DRIVES
        0x12, 0x13 => network, // CSIDL_NETWORK, CSIDL_NETHOOD
        else => folderPath(csidl, &buf) orelse return E_FAIL,
    };
    o.* = pidlOf(p) orelse return E_OUTOFMEMORY;
    return S_OK;
}

pub fn SHGetPathFromIDListW(pidl: ?*const anyopaque, out: ?[*]u16) callconv(cc) BOOL {
    return SHGetPathFromIDListEx(pidl, out, s.MAX_PATH, 0);
}

pub fn SHGetPathFromIDListEx(pidl: ?*const anyopaque, out: ?[*]u16, max: u32, _: i32) callconv(cc) BOOL {
    const o = out orelse return 0;
    var buf: [1024]u8 = undefined;
    const p = pathOfPidl(pidl, &buf) orelse {
        o[0] = 0;
        return 0;
    };
    // Computer and Network: no path (as Windows):
    if (virtualName(p) != null) {
        o[0] = 0;
        return 0;
    }
    return @intFromBool(wideOut(p, o, max));
}

pub fn SHGetPathFromIDListA(pidl: ?*const anyopaque, out: ?[*]u8) callconv(cc) BOOL {
    const o = out orelse return 0;
    var buf: [1024]u8 = undefined;
    const p = pathOfPidl(pidl, &buf) orelse {
        o[0] = 0;
        return 0;
    };
    if (virtualName(p) != null) {
        o[0] = 0;
        return 0;
    }
    return @intFromBool(ansiOut(p, o, s.MAX_PATH));
}

pub fn ILFree(pidl: ?*anyopaque) callconv(cc) void {
    const ole = core.O() orelse return;
    ole.CoTaskMemFree(pidl);
}
