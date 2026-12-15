// NETAPI32: buffers, the workstation (KERNEL's computer name in
// the workgroup WORKGROUP, never in a domain), USERS.CFG's users.
// ZDOS shares no folders and maps no network drives:
// those lists are empty.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../advapi.zig");
const cc = zdos.win32.cc;
const a = zdos.allocator;

const NERR_Success = 0;
const ERROR_ACCESS_DENIED = 5;
const ERROR_NOT_ENOUGH_MEMORY = 8;
const ERROR_INVALID_PARAMETER = 87;
const ERROR_INVALID_LEVEL = 124;
const ERROR_BAD_NETPATH = 53;
const NERR_UserNotFound = 2221;
const NetSetupWorkgroupName = 2;
const PLATFORM_ID_NT = 500;
const USER_PRIV_USER = 1;
const USER_PRIV_ADMIN = 2;
const UF_SCRIPT = 0x0001;
const UF_NORMAL_ACCOUNT = 0x0200;
const UF_DONT_EXPIRE_PASSWD = 0x10000;

pub const workgroup = "WORKGROUP";

// BLOCKS for the program to free, their size before them
// (NetApiBufferFree, WTSFreeMemory, DestroyEnvironmentBlock,
// CryptMemFree)

pub fn alloc(size: usize) ?[*]align(16) u8 {
    const m = a.alignedAlloc(u8, 16, size + 16) catch return null;
    @memset(m, 0);
    std.mem.writeInt(usize, m[0..@sizeOf(usize)], size, .little);
    return @alignCast(m.ptr + 16);
}

fn base(p: *anyopaque) []align(16) u8 {
    const q: [*]align(16) u8 = @alignCast(@as([*]u8, @ptrCast(p)) - 16);
    return q[0 .. std.mem.readInt(usize, q[0..@sizeOf(usize)], .little) + 16];
}

pub fn free(p: ?*anyopaque) void {
    a.free(base(p orelse return));
}

pub fn sizeOf(p: *anyopaque) usize {
    return base(p).len - 16;
}

pub fn NetApiBufferAllocate(size: u32, out: ?*?*anyopaque) callconv(cc) u32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    o.* = alloc(size) orelse return ERROR_NOT_ENOUGH_MEMORY;
    return NERR_Success;
}

pub fn NetApiBufferFree(p: ?*anyopaque) callconv(cc) u32 {
    free(p);
    return NERR_Success;
}

pub fn NetApiBufferSize(p: ?*anyopaque, out: ?*u32) callconv(cc) u32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    o.* = @intCast(sizeOf(p orelse return ERROR_INVALID_PARAMETER));
    return NERR_Success;
}

// Structures followed by their strings, in one block
const Packer = struct {
    block: [*]align(16) u8,
    at: usize,

    fn init(fixed: usize, texts: []const []const u8) ?Packer {
        var n = std.mem.alignForward(usize, fixed, 2);
        for (texts) |t| n += (std.unicode.calcUtf16LeLen(t) catch t.len) * 2 + 2;
        const b = alloc(n) orelse return null;
        return .{ .block = b, .at = std.mem.alignForward(usize, fixed, 2) };
    }

    fn text(p: *Packer, t: []const u8) [*:0]u16 {
        const units: [*]u16 = @ptrCast(@alignCast(p.block + p.at));
        const n = std.unicode.calcUtf16LeLen(t) catch t.len;
        _ = zdos.win32.toWide(t, units[0 .. n + 1]);
        p.at += n * 2 + 2;
        return @ptrCast(units);
    }
};

// A server name other than this computer's: ERROR_BAD_NETPATH
fn local(server: ?[*:0]const u16) bool {
    const s = server orelse return true;
    var b: [128]u8 = undefined;
    var name = zdos.win32.fromWide(s, -1, &b);
    while (name.len > 0 and name[0] == '\\') name = name[1..];
    if (name.len == 0) return true;
    var cb: [64]u8 = undefined;
    return std.ascii.eqlIgnoreCase(name, core.computerName(&cb)) or std.ascii.eqlIgnoreCase(name, "localhost") or std.mem.eql(u8, name, "127.0.0.1");
}

// WORKSTATION

const WKSTA_INFO_100 = extern struct {
    wki100_platform_id: u32,
    wki100_computername: ?[*:0]u16,
    wki100_langroup: ?[*:0]u16,
    wki100_ver_major: u32,
    wki100_ver_minor: u32,
};

const WKSTA_INFO_102 = extern struct {
    wki102_platform_id: u32,
    wki102_computername: ?[*:0]u16,
    wki102_langroup: ?[*:0]u16,
    wki102_ver_major: u32,
    wki102_ver_minor: u32,
    wki102_lanroot: ?[*:0]u16,
    wki102_logged_on_users: u32,
};

// Windows 10's version, as KERNEL's GetVersionEx says
pub fn NetWkstaGetInfo(server: ?[*:0]const u16, level: u32, out: ?*?*anyopaque) callconv(cc) u32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    o.* = null;
    if (!local(server)) return ERROR_BAD_NETPATH;
    if (level != 100 and level != 102) return ERROR_INVALID_LEVEL;
    var cb: [64]u8 = undefined;
    const name = core.computerName(&cb);
    const fixed: usize = if (level == 100) @sizeOf(WKSTA_INFO_100) else @sizeOf(WKSTA_INFO_102);
    var p = Packer.init(fixed, &.{ name, workgroup, "" }) orelse return ERROR_NOT_ENOUGH_MEMORY;
    const head: WKSTA_INFO_100 = .{
        .wki100_platform_id = PLATFORM_ID_NT,
        .wki100_computername = p.text(name),
        .wki100_langroup = p.text(workgroup),
        .wki100_ver_major = 10,
        .wki100_ver_minor = 0,
    };
    if (level == 100) {
        @as(*WKSTA_INFO_100, @ptrCast(p.block)).* = head;
    } else {
        @as(*WKSTA_INFO_102, @ptrCast(p.block)).* = .{
            .wki102_platform_id = head.wki100_platform_id,
            .wki102_computername = head.wki100_computername,
            .wki102_langroup = head.wki100_langroup,
            .wki102_ver_major = head.wki100_ver_major,
            .wki102_ver_minor = head.wki100_ver_minor,
            .wki102_lanroot = p.text(""),
            .wki102_logged_on_users = 1,
        };
    }
    o.* = p.block;
    return NERR_Success;
}

pub fn NetGetJoinInformation(server: ?[*:0]const u16, name: ?*?[*:0]u16, status: ?*u32) callconv(cc) u32 {
    const n = name orelse return ERROR_INVALID_PARAMETER;
    const st = status orelse return ERROR_INVALID_PARAMETER;
    if (!local(server)) return ERROR_BAD_NETPATH;
    var p = Packer.init(0, &.{workgroup}) orelse return ERROR_NOT_ENOUGH_MEMORY;
    n.* = p.text(workgroup);
    st.* = NetSetupWorkgroupName;
    return NERR_Success;
}

// SHARES AND NETWORK DRIVES: none

fn none(out: ?*?*anyopaque, read: ?*u32, total: ?*u32, resume_at: ?*u32) u32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    o.* = null;
    (read orelse return ERROR_INVALID_PARAMETER).* = 0;
    (total orelse return ERROR_INVALID_PARAMETER).* = 0;
    if (resume_at) |r| r.* = 0;
    return NERR_Success;
}

pub fn NetShareEnum(server: ?[*:0]const u16, level: u32, out: ?*?*anyopaque, _: u32, read: ?*u32, total: ?*u32, resume_at: ?*u32) callconv(cc) u32 {
    if (!local(server)) return ERROR_BAD_NETPATH;
    switch (level) {
        0, 1, 2, 502, 503 => {},
        else => return ERROR_INVALID_LEVEL,
    }
    return none(out, read, total, resume_at);
}

pub fn NetUseEnum(server: ?[*:0]const u16, level: u32, out: ?*?*anyopaque, _: u32, read: ?*u32, total: ?*u32, resume_at: ?*u32) callconv(cc) u32 {
    if (!local(server)) return ERROR_BAD_NETPATH;
    if (level > 2) return ERROR_INVALID_LEVEL;
    return none(out, read, total, resume_at);
}

// USERS: level 0 the name, 1 also the home folder and whether an
// admin (ADMINS' member, or root); passwords never given

const USER_INFO_1 = extern struct {
    usri1_name: ?[*:0]u16,
    usri1_password: ?[*:0]u16,
    usri1_password_age: u32,
    usri1_priv: u32,
    usri1_home_dir: ?[*:0]u16,
    usri1_comment: ?[*:0]u16,
    usri1_flags: u32,
    usri1_script_path: ?[*:0]u16,
};

fn isAdmin(name: []const u8, uid: u32) bool {
    if (uid == 0) return true;
    const g = a.create(zdos.users.Groups) catch return false;
    defer a.destroy(g);
    g.* = .{};
    zdos.users.loadGroups(g) catch return false;
    return g.inGroup(zdos.users.admins, name, uid);
}

pub fn NetUserGetInfo(server: ?[*:0]const u16, user: ?[*:0]const u16, level: u32, out: ?*?*anyopaque) callconv(cc) u32 {
    const o = out orelse return ERROR_INVALID_PARAMETER;
    o.* = null;
    if (!local(server)) return ERROR_BAD_NETPATH;
    if (level != 0 and level != 1) return ERROR_INVALID_LEVEL;
    var nb: [128]u8 = undefined;
    const want = zdos.win32.fromWide(user orelse return ERROR_INVALID_PARAMETER, -1, &nb);
    const list = a.create(zdos.users.List) catch return ERROR_NOT_ENOUGH_MEMORY;
    defer a.destroy(list);
    list.* = .{};
    zdos.users.load(list) catch |err| return if (err == error.AccessDenied) ERROR_ACCESS_DENIED else NERR_UserNotFound;
    const u = list.find(want) orelse return NERR_UserNotFound;
    if (level == 0) {
        var p = Packer.init(@sizeOf(usize), &.{u.name}) orelse return ERROR_NOT_ENOUGH_MEMORY;
        @as(*?[*:0]u16, @ptrCast(p.block)).* = p.text(u.name);
        o.* = p.block;
        return NERR_Success;
    }
    var hb: [300]u8 = undefined;
    const home = zdos.users.homeOf(u.name, &hb);
    var p = Packer.init(@sizeOf(USER_INFO_1), &.{ u.name, home, "", "" }) orelse return ERROR_NOT_ENOUGH_MEMORY;
    @as(*USER_INFO_1, @ptrCast(p.block)).* = .{
        .usri1_name = p.text(u.name),
        .usri1_password = null,
        .usri1_password_age = 0,
        .usri1_priv = if (isAdmin(u.name, u.uid)) USER_PRIV_ADMIN else USER_PRIV_USER,
        .usri1_home_dir = p.text(home),
        .usri1_comment = p.text(""),
        .usri1_flags = UF_SCRIPT | UF_NORMAL_ACCOUNT | UF_DONT_EXPIRE_PASSWD,
        .usri1_script_path = p.text(""),
    };
    o.* = p.block;
    return NERR_Success;
}
