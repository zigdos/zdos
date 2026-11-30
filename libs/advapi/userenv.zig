// USERENV: the program's user only (a token is the program's own).
// An environment block is the program's variables with Windows'
// standard ones it lacks (USERPROFILE, APPDATA ... as KERNEL gives
// them, USERNAME, COMPUTERNAME), sorted by name. The profile is
// USERPROFILE (HOME), the profiles' folder the one holding it.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../advapi.zig");
const blocks = @import("netapi.zig");
const w = zdos.win32;
const cc = w.cc;
const a = zdos.allocator;

const ERROR_NOT_ENOUGH_MEMORY = 8;
const ERROR_INVALID_PARAMETER = 87;
const ERROR_INSUFFICIENT_BUFFER = 122;
const ERROR_FILE_NOT_FOUND = 2;

fn fail(e: u32) i32 {
    core.setLast(e);
    return 0;
}

// ENVIRONMENT BLOCKS

const standard = [_][]const u8{
    "ALLUSERSPROFILE", "APPDATA",    "LOCALAPPDATA", "ProgramData", "ProgramFiles",
    "SystemDrive",     "SystemRoot", "USERPROFILE",  "windir",
};

// "NAME=value": the name (a leading '=' is part of it: "=C:")
fn nameOf(e: []const u16) []const u16 {
    const from: usize = if (e.len > 0 and e[0] == '=') 1 else 0;
    const end = std.mem.indexOfScalarPos(u16, e, from, '=') orelse e.len;
    return e[0..end];
}

fn lessName(_: void, x: []const u16, y: []const u16) bool {
    const p = nameOf(x);
    const q = nameOf(y);
    for (0..@min(p.len, q.len)) |i| {
        const c = w.upper(p[i]);
        const d = w.upper(q[i]);
        if (c != d) return c < d;
    }
    return p.len < q.len;
}

fn sameName(x: []const u16, name: []const u8) bool {
    const p = nameOf(x);
    if (p.len != name.len) return false;
    for (p, name) |c, d| if (w.upper(c) != w.upper(d)) return false;
    return true;
}

// The entries sorted, each with its 0, a 0 after the last
pub fn makeBlock(entries: [][]const u16) ?[*]u16 {
    std.mem.sort([]const u16, entries, {}, lessName);
    var n: usize = 1;
    for (entries) |e| n += e.len + 1;
    const m = blocks.alloc(n * 2) orelse return null;
    const out: [*]u16 = @ptrCast(m);
    var at: usize = 0;
    for (entries) |e| {
        @memcpy(out[at..][0..e.len], e);
        out[at + e.len] = 0;
        at += e.len + 1;
    }
    out[at] = 0;
    return out;
}

fn entry(list: *std.ArrayListUnmanaged([]const u16), extra: *std.ArrayListUnmanaged([]u16), name: []const u8, value: []const u16) bool {
    const e = a.alloc(u16, name.len + 1 + value.len) catch return false;
    for (name, 0..) |c, i| e[i] = c;
    e[name.len] = '=';
    @memcpy(e[name.len + 1 ..], value);
    extra.append(a, e) catch {
        a.free(e);
        return false;
    };
    list.append(a, e) catch return false;
    return true;
}

fn lacks(list: []const []const u16, name: []const u8) bool {
    for (list) |e| if (sameName(e, name)) return false;
    return true;
}

fn environment() ?[*]u16 {
    const k = core.kernelTable() orelse return null;
    const env = k.GetEnvironmentStringsW() orelse return null;
    defer _ = k.FreeEnvironmentStringsW(env);
    var list: std.ArrayListUnmanaged([]const u16) = .empty;
    defer list.deinit(a);
    var extra: std.ArrayListUnmanaged([]u16) = .empty;
    defer {
        for (extra.items) |e| a.free(e);
        extra.deinit(a);
    }
    var at: usize = 0;
    while (env[at] != 0) {
        const len = w.wideLen(env + at);
        list.append(a, env[at..][0..len]) catch return null;
        at += len + 1;
    }
    var vb: [1024]u16 = undefined;
    for (standard) |name| {
        if (!lacks(list.items, name)) continue;
        var nb: [32]u16 = undefined;
        _ = w.toWide(name, &nb);
        const n = k.GetEnvironmentVariableW(@ptrCast(&nb), &vb, vb.len);
        if (n == 0 or n >= vb.len) continue;
        if (!entry(&list, &extra, name, vb[0..n])) return null;
    }
    var tb: [128]u8 = undefined;
    const more = [_]struct { []const u8, []const u8 }{
        .{ "USERNAME", core.userName(tb[0..64]) },
        .{ "COMPUTERNAME", core.computerName(tb[64..]) },
    };
    for (more) |m| {
        if (!lacks(list.items, m[0])) continue;
        const n = w.toWide(m[1], &vb);
        if (!entry(&list, &extra, m[0], vb[0..n])) return null;
    }
    return makeBlock(list.items);
}

pub fn CreateEnvironmentBlock(out: ?*?*anyopaque, _: usize, _: i32) callconv(cc) i32 {
    const o = out orelse return fail(ERROR_INVALID_PARAMETER);
    o.* = environment() orelse return fail(ERROR_NOT_ENOUGH_MEMORY);
    return 1;
}

pub fn DestroyEnvironmentBlock(p: ?*anyopaque) callconv(cc) i32 {
    if (p == null) return fail(ERROR_INVALID_PARAMETER);
    blocks.free(p);
    return 1;
}

pub fn ExpandEnvironmentStringsForUserW(_: usize, src: ?[*:0]const u16, out: ?[*]u16, size: u32) callconv(cc) i32 {
    const k = core.kernelTable() orelse return fail(ERROR_FILE_NOT_FOUND);
    if (src == null or out == null) return fail(ERROR_INVALID_PARAMETER);
    const need = k.ExpandEnvironmentStringsW(src, out, size);
    if (need == 0) return 0;
    if (need > size) return fail(ERROR_INSUFFICIENT_BUFFER);
    return 1;
}

pub fn ExpandEnvironmentStringsForUserA(_: usize, src: ?[*:0]const u8, out: ?[*]u8, size: u32) callconv(cc) i32 {
    const k = core.kernelTable() orelse return fail(ERROR_FILE_NOT_FOUND);
    if (src == null or out == null) return fail(ERROR_INVALID_PARAMETER);
    const need = k.ExpandEnvironmentStringsA(src, out, size);
    if (need == 0) return 0;
    if (need > size) return fail(ERROR_INSUFFICIENT_BUFFER);
    return 1;
}

// PROFILES

// KERNEL's variable (USERPROFILE, ALLUSERSPROFILE) as UTF-8
fn kernelVar(name: []const u8, buf: []u8) ?[]const u8 {
    const k = core.kernelTable() orelse return null;
    var nb: [32]u16 = undefined;
    _ = w.toWide(name, &nb);
    var vb: [512]u16 = undefined;
    const n = k.GetEnvironmentVariableW(@ptrCast(&nb), &vb, vb.len);
    if (n == 0 or n >= vb.len) return null;
    return w.fromWide(&vb, @intCast(n), buf);
}

fn profile(buf: []u8) ?[]const u8 {
    return kernelVar("USERPROFILE", buf);
}

// The profile's folder, else ZDOS's users' one
fn profiles(buf: []u8) ?[]const u8 {
    var hb: [512]u8 = undefined;
    const p = profile(&hb) orelse return null;
    const cut = std.mem.lastIndexOfScalar(u8, p, '\\') orelse return null;
    var ub: [300]u8 = undefined;
    const users = zdos.users.homeOf("x", &ub);
    const dir = if (cut > 2) p[0..cut] else users[0 .. users.len - 2];
    if (dir.len > buf.len) return null;
    @memcpy(buf[0..dir.len], dir);
    return buf[0..dir.len];
}

// Size in characters with the 0; too small ERROR_INSUFFICIENT_BUFFER
fn outW(text: ?[]const u8, out: ?[*]u16, size: ?*u32) i32 {
    const t = text orelse return fail(ERROR_FILE_NOT_FOUND);
    const l = size orelse return fail(ERROR_INVALID_PARAMETER);
    var wb: [520]u16 = undefined;
    const n = w.toWide(t, &wb);
    if (out == null or l.* < n + 1) {
        l.* = @intCast(n + 1);
        return fail(ERROR_INSUFFICIENT_BUFFER);
    }
    @memcpy(out.?[0 .. n + 1], wb[0 .. n + 1]);
    l.* = @intCast(n + 1);
    return 1;
}

fn outA(text: ?[]const u8, out: ?[*]u8, size: ?*u32) i32 {
    const t = text orelse return fail(ERROR_FILE_NOT_FOUND);
    const l = size orelse return fail(ERROR_INVALID_PARAMETER);
    if (out == null or l.* < t.len + 1) {
        l.* = @intCast(t.len + 1);
        return fail(ERROR_INSUFFICIENT_BUFFER);
    }
    @memcpy(out.?[0..t.len], t);
    out.?[t.len] = 0;
    l.* = @intCast(t.len + 1);
    return 1;
}

pub fn GetUserProfileDirectoryW(tok: usize, out: ?[*]u16, size: ?*u32) callconv(cc) i32 {
    if (tok == 0) return fail(ERROR_INVALID_PARAMETER);
    var b: [512]u8 = undefined;
    return outW(profile(&b), out, size);
}

pub fn GetUserProfileDirectoryA(tok: usize, out: ?[*]u8, size: ?*u32) callconv(cc) i32 {
    if (tok == 0) return fail(ERROR_INVALID_PARAMETER);
    var b: [512]u8 = undefined;
    return outA(profile(&b), out, size);
}

pub fn GetProfilesDirectoryW(out: ?[*]u16, size: ?*u32) callconv(cc) i32 {
    var b: [512]u8 = undefined;
    return outW(profiles(&b), out, size);
}

pub fn GetProfilesDirectoryA(out: ?[*]u8, size: ?*u32) callconv(cc) i32 {
    var b: [512]u8 = undefined;
    return outA(profiles(&b), out, size);
}

pub fn GetAllUsersProfileDirectoryW(out: ?[*]u16, size: ?*u32) callconv(cc) i32 {
    var b: [512]u8 = undefined;
    return outW(kernelVar("ALLUSERSPROFILE", &b), out, size);
}

pub fn GetAllUsersProfileDirectoryA(out: ?[*]u8, size: ?*u32) callconv(cc) i32 {
    var b: [512]u8 = undefined;
    return outA(kernelVar("ALLUSERSPROFILE", &b), out, size);
}
