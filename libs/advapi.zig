// ADVAPI.ZDL: Win32's registry, security and hashes (advapi32's)
// for one machine, without ACLs. One copy per program.
const std = @import("std");
const builtin = @import("builtin");
const zdos = @import("zdos");
const abi = @import("abi");
const reg = @import("advapi/registry.zig");
const hashes = @import("advapi/hashes.zig");
const services = @import("advapi/services.zig");
const crypt = @import("advapi/crypt.zig");
const creds = @import("advapi/creds.zig");
const etw = @import("advapi/etw.zig");
const userenv = @import("advapi/userenv.zig");
const wts = @import("advapi/wts.zig");
const netapi = @import("advapi/netapi.zig");
const crypt32 = @import("advapi/crypt32.zig");
const r = zdos.advapi_api;
const Api = r.Api;
const HKEY = r.HKEY;
const LSTATUS = r.LSTATUS;
const Hive = reg.Hive;
const Key = reg.Key;

comptime {
    _ = zdos;
    zdos.win32.checkExports(Api, @embedFile("advapi/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

const cc = zdos.win32.cc;
const a = zdos.allocator;

pub const zdos_library: Api = blk: {
    @setEvalBranchQuota(10000);
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| {
        const M = for (.{ @This(), hashes, services, crypt, creds, etw, userenv, wts, netapi, crypt32 }) |m| {
            if (@hasDecl(m, f.name)) break m;
        } else @compileError("no " ++ f.name);
        @field(t, f.name) = &@field(M, f.name);
    }
    break :blk t;
};

const SUCCESS: LSTATUS = 0;
const FILE_NOT_FOUND: LSTATUS = 2;
const ACCESS_DENIED: LSTATUS = 5;
const INVALID_HANDLE: LSTATUS = 6;
const OUTOFMEMORY: LSTATUS = 14;
const INVALID_PARAMETER: LSTATUS = 87;
const MORE_DATA: LSTATUS = 234;
const NO_MORE_ITEMS: LSTATUS = 259;
const UNSUPPORTED_TYPE: LSTATUS = 1630;

// THE HIVES

const Which = enum { machine, user, classes };

var hives = [2]Hive{ .{ .root_name = "HKEY_LOCAL_MACHINE" }, .{ .root_name = "HKEY_CURRENT_USER" } };
var hives_set = false;

fn bootDrive() u8 {
    var buf: [300]u8 = undefined;
    const n = zdos.table().programs.get_var("COMSPEC", 7, &buf, buf.len);
    return if (n > 1 and buf[1] == ':') std.ascii.toUpper(buf[0]) else 'C';
}

fn setPaths() void {
    if (hives_set) return;
    hives_set = true;
    const m = &hives[0];
    m.path_len = (std.fmt.bufPrint(&m.path_buf, "{c}:\\SYSTEM\\REGISTRY.REG", .{bootDrive()}) catch "").len;
    const u = &hives[1];
    var hb: [300]u8 = undefined;
    const n = zdos.table().programs.get_var("HOME", 4, &hb, hb.len);
    const home: []const u8 = if (n > 0 and n < hb.len) hb[0..@intCast(n)] else "";
    const up = if (home.len > 0)
        std.fmt.bufPrint(&u.path_buf, "{s}\\REGISTRY.REG", .{home})
    else
        std.fmt.bufPrint(&u.path_buf, "{c}:\\USERS\\ROOT\\REGISTRY.REG", .{bootDrive()});
    u.path_len = (up catch "").len;
}

fn hiveOf(w: Which) *Hive {
    setPaths();
    return &hives[if (w == .machine) 0 else 1];
}

// OPEN KEYS: small handles (0x1000 up, by 4) naming a hive and a path

const Open = struct { which: Which, path: []u8 };

var table_lock: reg.Lock = .{};
var opens: std.ArrayListUnmanaged(?Open) = .empty;

fn newHandle(which: Which, path: []const u8) ?HKEY {
    const p = a.dupe(u8, path) catch return null;
    table_lock.take();
    defer table_lock.give();
    for (opens.items, 0..) |o, i| if (o == null) {
        opens.items[i] = .{ .which = which, .path = p };
        return 0x1000 + i * 4;
    };
    opens.append(a, .{ .which = which, .path = p }) catch {
        a.free(p);
        return null;
    };
    return 0x1000 + (opens.items.len - 1) * 4;
}

// What a handle stands for: a predefined root (its low 32 bits, sign
// extended or not) or an open key
fn openOf(h: HKEY, buf: []u8) ?Open {
    const low: u32 = @truncate(h);
    // 64-bit: the high half 0 or all ones (sign extended):
    const plain = if (@sizeOf(usize) == 8) (h >> 32 == 0 or h >> 32 == 0xFFFFFFFF) else true;
    if (low >= 0x80000000 and plain) {
        return switch (low) {
            r.HKEY_CLASSES_ROOT => .{ .which = .classes, .path = buf[0..0] },
            r.HKEY_CURRENT_USER => .{ .which = .user, .path = buf[0..0] },
            r.HKEY_LOCAL_MACHINE => .{ .which = .machine, .path = buf[0..0] },
            else => null,
        };
    }
    if (h < 0x1000 or h % 4 != 0) return null;
    table_lock.take();
    defer table_lock.give();
    const i = (h - 0x1000) / 4;
    if (i >= opens.items.len) return null;
    const o = opens.items[i] orelse return null;
    const n = @min(o.path.len, buf.len);
    @memcpy(buf[0..n], o.path[0..n]);
    return .{ .which = o.which, .path = buf[0..n] };
}

// A key's place: its hive and the path in it (classes: the user's
// Software\Classes first, else the machine's; written: the user's)
const Target = struct { hive: *Hive, path: []const u8 };

fn join(buf: []u8, base: []const u8, sub: []const u8) ?[]const u8 {
    const s = std.mem.trim(u8, sub, "\\");
    if (base.len == 0) return std.fmt.bufPrint(buf, "{s}", .{s}) catch null;
    if (s.len == 0) return std.fmt.bufPrint(buf, "{s}", .{base}) catch null;
    return std.fmt.bufPrint(buf, "{s}\\{s}", .{ base, s }) catch null;
}

fn target(o: Open, sub: []const u8, buf: []u8, for_write: bool) ?Target {
    var tb: [1024]u8 = undefined;
    const p = join(&tb, o.path, sub) orelse return null;
    if (o.which != .classes) {
        const full = std.fmt.bufPrint(buf, "{s}", .{p}) catch return null;
        return .{ .hive = hiveOf(o.which), .path = full };
    }
    const full = (if (p.len > 0) std.fmt.bufPrint(buf, "Software\\Classes\\{s}", .{p}) else std.fmt.bufPrint(buf, "Software\\Classes", .{})) catch return null;
    const user = hiveOf(.user);
    if (for_write) return .{ .hive = user, .path = full };
    user.lock.take();
    user.refresh();
    const there = user.find(full, false) != null;
    user.lock.give();
    return .{ .hive = if (there) user else hiveOf(.machine), .path = full };
}

fn narrow(p: ?[*:0]const u16, buf: []u8) []const u8 {
    return zdos.win32.fromWide(p orelse return "", -1, buf);
}

fn spanA(p: ?[*:0]const u8) []const u8 {
    return std.mem.span(p orelse return "");
}

// WINDOWS' THEME: HKEY_CURRENT_USER's Themes\Personalize key, its
// AppsUseLightTheme and SystemUsesLightTheme (0 dark, 1 light) as
// ZDOS's theme is now; the key there even when the hive lacks it

const personalize = "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";

fn isPersonalize(o: Open, sub: []const u8) bool {
    if (o.which != .user) return false;
    var tb: [1024]u8 = undefined;
    const p = join(&tb, o.path, sub) orelse return false;
    return std.ascii.eqlIgnoreCase(p, personalize);
}

fn themeValue(o: Open, sub: []const u8, name: []const u8) ?u32 {
    if (!isPersonalize(o, sub)) return null;
    if (!std.ascii.eqlIgnoreCase(name, "AppsUseLightTheme") and !std.ascii.eqlIgnoreCase(name, "SystemUsesLightTheme")) return null;
    const ux = zdos.library(zdos.uxtheme_api.Api, "UXTHEME") catch return 1;
    return if (ux.ShouldSystemUseDarkMode()) 0 else 1;
}

// A theme value asked for through h (and sub): given as a REG_DWORD
fn giveTheme(h: HKEY, sub: []const u8, name: []const u8, kind: ?*u32, out: ?[*]u8, size: ?*u32) ?LSTATUS {
    var ob: [1024]u8 = undefined;
    const o = openOf(h, &ob) orelse return null;
    const v = themeValue(o, sub, name) orelse return null;
    var data: [4]u8 = undefined;
    std.mem.writeInt(u32, &data, v, .little);
    return giveData(&data, reg.REG_DWORD, kind, out, size);
}

// WINDOWS' VERSION as programs read it from the machine's key: the
// Windows 10 (19045) GetVersionEx reports, whatever the hive holds
const version_key = "SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion";
const version_texts = [_][2][]const u8{
    .{ "ProductName", "Windows 10 Pro" },  .{ "EditionID", "Professional" },
    .{ "DisplayVersion", "22H2" },         .{ "ReleaseId", "2009" },
    .{ "CurrentBuild", "19045" },          .{ "CurrentBuildNumber", "19045" },
    .{ "CurrentVersion", "6.3" },          .{ "InstallationType", "Client" },
};
const version_numbers = [_]struct { []const u8, u32 }{ .{ "CurrentMajorVersionNumber", 10 }, .{ "CurrentMinorVersionNumber", 0 } };

fn isVersionKey(o: Open, sub: []const u8) bool {
    if (o.which != .machine) return false;
    var tb: [1024]u8 = undefined;
    const p = join(&tb, o.path, sub) orelse return false;
    return std.ascii.eqlIgnoreCase(p, version_key);
}

// One of those asked for through h (and sub): UTF-16, or UTF-8 for
// an A function; null: not one of them
fn giveVersion(h: HKEY, sub: []const u8, name: []const u8, kind: ?*u32, out: ?[*]u8, size: ?*u32, ansi: bool) ?LSTATUS {
    var ob: [1024]u8 = undefined;
    const o = openOf(h, &ob) orelse return null;
    if (!isVersionKey(o, sub)) return null;
    for (version_numbers) |v| if (std.ascii.eqlIgnoreCase(name, v[0])) {
        var data: [4]u8 = undefined;
        std.mem.writeInt(u32, &data, v[1], .little);
        return giveData(&data, reg.REG_DWORD, kind, out, size);
    };
    for (version_texts) |v| if (std.ascii.eqlIgnoreCase(name, v[0])) {
        if (ansi) {
            var t: [64]u8 = undefined;
            @memcpy(t[0..v[1].len], v[1]);
            t[v[1].len] = 0;
            return giveData(t[0 .. v[1].len + 1], reg.REG_SZ, kind, out, size);
        }
        var t: [64]u8 = undefined;
        for (v[1], 0..) |c, i| std.mem.writeInt(u16, t[i * 2 ..][0..2], c, .little);
        std.mem.writeInt(u16, t[v[1].len * 2 ..][0..2], 0, .little);
        return giveData(t[0 .. v[1].len * 2 + 2], reg.REG_SZ, kind, out, size);
    };
    return null;
}

// OPENING, CREATING, CLOSING

fn openKey(h: HKEY, sub: []const u8, out: *HKEY) LSTATUS {
    out.* = 0;
    var ob: [1024]u8 = undefined;
    const o = openOf(h, &ob) orelse return INVALID_HANDLE;
    var pb: [1100]u8 = undefined;
    const t = target(o, sub, &pb, false) orelse return INVALID_PARAMETER;
    t.hive.lock.take();
    t.hive.refresh();
    const there = t.hive.find(t.path, false) != null;
    t.hive.lock.give();
    if (!there and !isPersonalize(o, sub) and !isVersionKey(o, sub)) return FILE_NOT_FOUND;
    var jb: [1024]u8 = undefined;
    out.* = newHandle(o.which, join(&jb, o.path, sub) orelse return INVALID_PARAMETER) orelse return OUTOFMEMORY;
    return SUCCESS;
}

pub fn RegOpenKeyExW(h: HKEY, sub: ?[*:0]const u16, _: u32, _: u32, out: *HKEY) callconv(cc) LSTATUS {
    var b: [1024]u8 = undefined;
    return openKey(h, narrow(sub, &b), out);
}

pub fn RegOpenKeyExA(h: HKEY, sub: ?[*:0]const u8, _: u32, _: u32, out: *HKEY) callconv(cc) LSTATUS {
    return openKey(h, spanA(sub), out);
}

pub fn RegOpenKeyW(h: HKEY, sub: ?[*:0]const u16, out: *HKEY) callconv(cc) LSTATUS {
    return RegOpenKeyExW(h, sub, 0, 0, out);
}

pub fn RegOpenKeyA(h: HKEY, sub: ?[*:0]const u8, out: *HKEY) callconv(cc) LSTATUS {
    return RegOpenKeyExA(h, sub, 0, 0, out);
}

const REG_CREATED_NEW_KEY: u32 = 1;
const REG_OPENED_EXISTING_KEY: u32 = 2;
const REG_OPTION_VOLATILE: u32 = 1;

fn createKey(h: HKEY, sub: []const u8, out: *HKEY, disposition: ?*u32) LSTATUS {
    out.* = 0;
    var ob: [1024]u8 = undefined;
    const o = openOf(h, &ob) orelse return INVALID_HANDLE;
    var pb: [1100]u8 = undefined;
    const t = target(o, sub, &pb, true) orelse return INVALID_PARAMETER;
    const hv = t.hive;
    hv.lock.take();
    defer hv.lock.give();
    hv.refresh();
    var made = false;
    if (hv.find(t.path, false) == null) {
        const fd = hv.begin() orelse return ACCESS_DENIED;
        _ = hv.find(t.path, true) orelse {
            hv.load();
            return OUTOFMEMORY;
        };
        if (!hv.commit(fd)) {
            hv.load();
            return ACCESS_DENIED;
        }
        made = true;
    }
    if (disposition) |d| d.* = if (made) REG_CREATED_NEW_KEY else REG_OPENED_EXISTING_KEY;
    var jb: [1024]u8 = undefined;
    out.* = newHandle(o.which, join(&jb, o.path, sub) orelse return INVALID_PARAMETER) orelse return OUTOFMEMORY;
    return SUCCESS;
}

pub fn RegCreateKeyExW(h: HKEY, sub: ?[*:0]const u16, _: u32, _: ?[*:0]u16, _: u32, _: u32, _: ?*const anyopaque, out: *HKEY, disposition: ?*u32) callconv(cc) LSTATUS {
    var b: [1024]u8 = undefined;
    return createKey(h, narrow(sub, &b), out, disposition);
}

pub fn RegCreateKeyExA(h: HKEY, sub: ?[*:0]const u8, _: u32, _: ?[*:0]u8, _: u32, _: u32, _: ?*const anyopaque, out: *HKEY, disposition: ?*u32) callconv(cc) LSTATUS {
    return createKey(h, spanA(sub), out, disposition);
}

pub fn RegCreateKeyW(h: HKEY, sub: ?[*:0]const u16, out: *HKEY) callconv(cc) LSTATUS {
    return RegCreateKeyExW(h, sub, 0, null, 0, 0, null, out, null);
}

pub fn RegCreateKeyA(h: HKEY, sub: ?[*:0]const u8, out: *HKEY) callconv(cc) LSTATUS {
    return RegCreateKeyExA(h, sub, 0, null, 0, 0, null, out, null);
}

pub fn RegCloseKey(h: HKEY) callconv(cc) LSTATUS {
    if (h >= 0x1000 and h % 4 == 0 and @as(u32, @truncate(h)) < 0x80000000) {
        table_lock.take();
        defer table_lock.give();
        const i = (h - 0x1000) / 4;
        if (i < opens.items.len) if (opens.items[i]) |o| {
            a.free(o.path);
            opens.items[i] = null;
            return SUCCESS;
        };
        return INVALID_HANDLE;
    }
    return SUCCESS; // a predefined root
}

// Changes are written at once
pub fn RegFlushKey(_: HKEY) callconv(cc) LSTATUS {
    return SUCCESS;
}

// VALUES

// The key of h (and sub), its hive locked, read fresh; null: no key
const Held = struct { hive: *Hive, key: *Key };

fn hold(h: HKEY, sub: []const u8, st: *LSTATUS) ?Held {
    var ob: [1024]u8 = undefined;
    const o = openOf(h, &ob) orelse {
        st.* = INVALID_HANDLE;
        return null;
    };
    var pb: [1100]u8 = undefined;
    const t = target(o, sub, &pb, false) orelse {
        st.* = INVALID_PARAMETER;
        return null;
    };
    t.hive.lock.take();
    t.hive.refresh();
    const k = t.hive.find(t.path, false) orelse {
        t.hive.lock.give();
        st.* = FILE_NOT_FOUND;
        return null;
    };
    return .{ .hive = t.hive, .key = k };
}

fn isText(kind: u32) bool {
    return kind == reg.REG_SZ or kind == reg.REG_EXPAND_SZ or kind == reg.REG_MULTI_SZ;
}

fn giveData(data: []const u8, kind: u32, out_kind: ?*u32, out: ?[*]u8, size: ?*u32) LSTATUS {
    if (out_kind) |k| k.* = kind;
    const cap = if (size) |s| s.* else 0;
    if (size) |s| s.* = @intCast(data.len);
    const o = out orelse return SUCCESS;
    if (size == null) return INVALID_PARAMETER;
    if (data.len > cap) return MORE_DATA;
    @memcpy(o[0..data.len], data);
    return SUCCESS;
}

// A text value's data for an A function: UTF-8 (its 0s kept)
fn toUtf8(data: []const u8, buf: *std.ArrayListUnmanaged(u8)) void {
    var i: usize = 0;
    while (i + 1 < data.len) {
        var units: [256]u16 = undefined;
        var n: usize = 0;
        while (n < units.len and i + 1 < data.len) : (i += 2) {
            units[n] = std.mem.readInt(u16, data[i..][0..2], .little);
            n += 1;
        }
        var out: [800]u8 = undefined;
        // zeros, as UTF-8's zeros:
        var start: usize = 0;
        for (units[0..n], 0..) |u, j| if (u == 0) {
            buf.appendSlice(a, zdos.win32.fromWide(@ptrCast(units[start..].ptr), @intCast(j - start), &out)) catch return;
            buf.append(a, 0) catch return;
            start = j + 1;
        };
        buf.appendSlice(a, zdos.win32.fromWide(@ptrCast(units[start..].ptr), @intCast(n - start), &out)) catch return;
    }
}

fn queryValue(h: HKEY, name: []const u8, out_kind: ?*u32, out: ?[*]u8, size: ?*u32, ansi: bool) LSTATUS {
    if (giveTheme(h, "", name, out_kind, out, size)) |st| return st;
    if (giveVersion(h, "", name, out_kind, out, size, ansi)) |st| return st;
    var st: LSTATUS = SUCCESS;
    const held = hold(h, "", &st) orelse return st;
    defer held.hive.lock.give();
    const v = held.key.value(name) orelse return FILE_NOT_FOUND;
    if (ansi and isText(v.kind)) {
        var buf: std.ArrayListUnmanaged(u8) = .empty;
        defer buf.deinit(a);
        toUtf8(v.data, &buf);
        return giveData(buf.items, v.kind, out_kind, out, size);
    }
    return giveData(v.data, v.kind, out_kind, out, size);
}

pub fn RegQueryValueExW(h: HKEY, name: ?[*:0]const u16, _: ?*u32, kind: ?*u32, out: ?[*]u8, size: ?*u32) callconv(cc) LSTATUS {
    var b: [1024]u8 = undefined;
    return queryValue(h, narrow(name, &b), kind, out, size, false);
}

pub fn RegQueryValueExA(h: HKEY, name: ?[*:0]const u8, _: ?*u32, kind: ?*u32, out: ?[*]u8, size: ?*u32) callconv(cc) LSTATUS {
    return queryValue(h, spanA(name), kind, out, size, true);
}

fn setValue(h: HKEY, name: []const u8, kind: u32, data: []const u8) LSTATUS {
    var ob: [1024]u8 = undefined;
    const o = openOf(h, &ob) orelse return INVALID_HANDLE;
    var pb: [1100]u8 = undefined;
    const t = target(o, "", &pb, true) orelse return INVALID_PARAMETER;
    const hv = t.hive;
    hv.lock.take();
    defer hv.lock.give();
    const fd = hv.begin() orelse return ACCESS_DENIED;
    // classes write the user's, its key made if missing:
    const k = hv.find(t.path, o.which == .classes) orelse {
        hv.load();
        return FILE_NOT_FOUND;
    };
    if (!hv.setValue(k, name, kind, data)) {
        hv.load();
        return OUTOFMEMORY;
    }
    if (!hv.commit(fd)) {
        hv.load();
        return ACCESS_DENIED;
    }
    return SUCCESS;
}

// A REG_SZ without its 0 gets one (as Windows reads it back)
pub fn RegSetValueExW(h: HKEY, name: ?[*:0]const u16, _: u32, kind: u32, data: ?[*]const u8, size: u32) callconv(cc) LSTATUS {
    var b: [1024]u8 = undefined;
    const d: []const u8 = if (data) |p| p[0..size] else "";
    if (isText(kind) and (d.len < 2 or d[d.len - 1] != 0 or d[d.len - 2] != 0)) {
        var with: std.ArrayListUnmanaged(u8) = .empty;
        defer with.deinit(a);
        with.appendSlice(a, d[0 .. d.len & ~@as(usize, 1)]) catch return OUTOFMEMORY;
        with.appendSlice(a, &.{ 0, 0 }) catch return OUTOFMEMORY;
        return setValue(h, narrow(name, &b), kind, with.items);
    }
    return setValue(h, narrow(name, &b), kind, d);
}

// Text types' data in UTF-8, stored as UTF-16
pub fn RegSetValueExA(h: HKEY, name: ?[*:0]const u8, _: u32, kind: u32, data: ?[*]const u8, size: u32) callconv(cc) LSTATUS {
    const d: []const u8 = if (data) |p| p[0..size] else "";
    if (!isText(kind)) return setValue(h, spanA(name), kind, d);
    var w: std.ArrayListUnmanaged(u8) = .empty;
    defer w.deinit(a);
    var parts = std.mem.splitScalar(u8, std.mem.trimRight(u8, d, "\x00"), 0);
    while (parts.next()) |part| {
        reg.appendUtf16(&w, part) catch return OUTOFMEMORY;
    }
    if (kind == reg.REG_MULTI_SZ) w.appendSlice(a, &.{ 0, 0 }) catch return OUTOFMEMORY;
    return setValue(h, spanA(name), kind, w.items);
}

// RRF_RT_* flags: 1 << the type allowed (RRF_RT_ANY: all). A
// REG_EXPAND_SZ value expanded and given as REG_SZ unless
// RRF_NOEXPAND, as Windows
const RRF_NOEXPAND: u32 = 0x10000000;

fn kernelApi() ?*const zdos.kernel_api.Api {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return null;
    return kernel;
}

pub fn RegGetValueW(h: HKEY, sub: ?[*:0]const u16, name: ?[*:0]const u16, flags: u32, kind: ?*u32, out: ?*anyopaque, size: ?*u32) callconv(cc) LSTATUS {
    var sb: [1024]u8 = undefined;
    var nb: [1024]u8 = undefined;
    if (giveTheme(h, narrow(sub, &sb), narrow(name, &nb), kind, @ptrCast(out), size)) |st| return st;
    if (giveVersion(h, narrow(sub, &sb), narrow(name, &nb), kind, @ptrCast(out), size, false)) |st| return st;
    var st: LSTATUS = SUCCESS;
    const held = hold(h, narrow(sub, &sb), &st) orelse return st;
    defer held.hive.lock.give();
    const v = held.key.value(narrow(name, &nb)) orelse return FILE_NOT_FOUND;
    const expand = v.kind == reg.REG_EXPAND_SZ and flags & RRF_NOEXPAND == 0;
    const seen: u32 = if (expand) reg.REG_SZ else v.kind;
    const allowed = flags & 0xFFFF;
    if (allowed != 0xFFFF and (seen >= 16 or allowed & (@as(u32, 1) << @intCast(seen)) == 0)) {
        // RRF_RT_DWORD (0x18) takes a 4-byte REG_BINARY;
        // RRF_RT_QWORD (0x48) an 8-byte one:
        const ok = v.kind == reg.REG_BINARY and ((allowed & 0x10 != 0 and v.data.len == 4) or (allowed & 0x40 != 0 and v.data.len == 8));
        if (!ok) return UNSUPPORTED_TYPE;
    }
    if (expand) {
        const k32 = kernelApi() orelse return OUTOFMEMORY;
        var src: [2048:0]u16 = @splat(0);
        const n = @min(v.data.len / 2, src.len);
        for (0..n) |i| src[i] = std.mem.readInt(u16, v.data[i * 2 ..][0..2], .little);
        var full: [4096]u16 = undefined;
        const m = k32.ExpandEnvironmentStringsW(&src, &full, full.len);
        if (m == 0 or m > full.len) return MORE_DATA;
        return giveData(std.mem.sliceAsBytes(full[0..m]), reg.REG_SZ, kind, @ptrCast(out), size);
    }
    return giveData(v.data, v.kind, kind, @ptrCast(out), size);
}

fn deleteValue(h: HKEY, name: []const u8) LSTATUS {
    var ob: [1024]u8 = undefined;
    const o = openOf(h, &ob) orelse return INVALID_HANDLE;
    var pb: [1100]u8 = undefined;
    const t = target(o, "", &pb, o.which == .classes) orelse return INVALID_PARAMETER;
    const hv = t.hive;
    hv.lock.take();
    defer hv.lock.give();
    const fd = hv.begin() orelse return ACCESS_DENIED;
    const k = hv.find(t.path, false) orelse {
        _ = hv.commit(fd);
        return FILE_NOT_FOUND;
    };
    for (k.values.items, 0..) |v, i| if (reg.eql(v.name, name)) {
        _ = k.values.orderedRemove(i);
        if (!hv.commit(fd)) {
            hv.load();
            return ACCESS_DENIED;
        }
        return SUCCESS;
    };
    _ = hv.commit(fd);
    return FILE_NOT_FOUND;
}

pub fn RegDeleteValueW(h: HKEY, name: ?[*:0]const u16) callconv(cc) LSTATUS {
    var b: [1024]u8 = undefined;
    return deleteValue(h, narrow(name, &b));
}

pub fn RegDeleteValueA(h: HKEY, name: ?[*:0]const u8) callconv(cc) LSTATUS {
    return deleteValue(h, spanA(name));
}

// KEYS: deleting (one without subkeys; a tree), enumerating

fn deleteKey(h: HKEY, sub: []const u8, tree: bool) LSTATUS {
    var ob: [1024]u8 = undefined;
    const o = openOf(h, &ob) orelse return INVALID_HANDLE;
    var pb: [1100]u8 = undefined;
    const t = target(o, sub, &pb, o.which == .classes) orelse return INVALID_PARAMETER;
    const hv = t.hive;
    if (t.path.len == 0 and !tree) return ACCESS_DENIED; // a hive's root
    hv.lock.take();
    defer hv.lock.give();
    const fd = hv.begin() orelse return ACCESS_DENIED;
    const k = hv.find(t.path, false) orelse {
        _ = hv.commit(fd);
        return FILE_NOT_FOUND;
    };
    if (!tree and k.keys.items.len > 0) {
        _ = hv.commit(fd);
        return ACCESS_DENIED;
    }
    if (tree and std.mem.trim(u8, sub, "\\").len == 0) {
        // RegDeleteTree(key, NULL): what is in it, the key stays:
        k.keys.clearRetainingCapacity();
        k.values.clearRetainingCapacity();
    } else {
        const cut = std.mem.lastIndexOfScalar(u8, t.path, '\\');
        const parent = if (cut) |c| hv.find(t.path[0..c], false) else hv.root;
        if (parent) |p| for (p.keys.items, 0..) |c, i| if (c == k) {
            _ = p.keys.orderedRemove(i);
            break;
        };
    }
    if (!hv.commit(fd)) {
        hv.load();
        return ACCESS_DENIED;
    }
    return SUCCESS;
}

pub fn RegDeleteKeyW(h: HKEY, sub: ?[*:0]const u16) callconv(cc) LSTATUS {
    var b: [1024]u8 = undefined;
    return deleteKey(h, narrow(sub, &b), false);
}

pub fn RegDeleteKeyA(h: HKEY, sub: ?[*:0]const u8) callconv(cc) LSTATUS {
    return deleteKey(h, spanA(sub), false);
}

pub fn RegDeleteKeyExW(h: HKEY, sub: ?[*:0]const u16, _: u32, _: u32) callconv(cc) LSTATUS {
    return RegDeleteKeyW(h, sub);
}

pub fn RegDeleteKeyExA(h: HKEY, sub: ?[*:0]const u8, _: u32, _: u32) callconv(cc) LSTATUS {
    return RegDeleteKeyA(h, sub);
}

pub fn RegDeleteTreeA(h: HKEY, sub: ?[*:0]const u8) callconv(cc) LSTATUS {
    return deleteKey(h, spanA(sub), true);
}

pub fn RegDeleteTreeW(h: HKEY, sub: ?[*:0]const u16) callconv(cc) LSTATUS {
    var b: [1024]u8 = undefined;
    return deleteKey(h, narrow(sub, &b), true);
}

// A name into a W buffer of cap characters (cap: with the 0; out:
// without it); too small: ERROR_MORE_DATA
fn nameW(s: []const u8, out: ?[*]u16, cap: *u32) LSTATUS {
    var tmp: [512]u16 = undefined;
    const n = zdos.win32.toWide(s, &tmp);
    if (out == null or n + 1 > cap.*) {
        cap.* = @intCast(n);
        return MORE_DATA;
    }
    @memcpy(out.?[0 .. n + 1], tmp[0 .. n + 1]);
    cap.* = @intCast(n);
    return SUCCESS;
}

fn nameA(s: []const u8, out: ?[*]u8, cap: *u32) LSTATUS {
    if (out == null or s.len + 1 > cap.*) {
        cap.* = @intCast(s.len);
        return MORE_DATA;
    }
    @memcpy(out.?[0..s.len], s);
    out.?[s.len] = 0;
    cap.* = @intCast(s.len);
    return SUCCESS;
}

pub fn RegEnumKeyExW(h: HKEY, i: u32, name: ?[*]u16, cap: *u32, _: ?*u32, class: ?[*]u16, class_cap: ?*u32, time: ?*r.FILETIME) callconv(cc) LSTATUS {
    var st: LSTATUS = SUCCESS;
    const held = hold(h, "", &st) orelse return st;
    defer held.hive.lock.give();
    if (i >= held.key.keys.items.len) return NO_MORE_ITEMS;
    if (class) |c| if (class_cap) |cc_| if (cc_.* > 0) {
        c[0] = 0;
        cc_.* = 0;
    };
    if (time) |t| t.* = .{};
    return nameW(held.key.keys.items[i].name, name, cap);
}

pub fn RegEnumKeyExA(h: HKEY, i: u32, name: ?[*]u8, cap: *u32, _: ?*u32, class: ?[*]u8, class_cap: ?*u32, time: ?*r.FILETIME) callconv(cc) LSTATUS {
    var st: LSTATUS = SUCCESS;
    const held = hold(h, "", &st) orelse return st;
    defer held.hive.lock.give();
    if (i >= held.key.keys.items.len) return NO_MORE_ITEMS;
    if (class) |c| if (class_cap) |cc_| if (cc_.* > 0) {
        c[0] = 0;
        cc_.* = 0;
    };
    if (time) |t| t.* = .{};
    return nameA(held.key.keys.items[i].name, name, cap);
}

pub fn RegEnumKeyW(h: HKEY, i: u32, name: ?[*]u16, cap: u32) callconv(cc) LSTATUS {
    var c = cap;
    return RegEnumKeyExW(h, i, name, &c, null, null, null, null);
}

fn enumValue(h: HKEY, i: u32, out_name: anytype, cap: *u32, kind: ?*u32, data: ?[*]u8, size: ?*u32, comptime ansi: bool) LSTATUS {
    var st: LSTATUS = SUCCESS;
    const held = hold(h, "", &st) orelse return st;
    defer held.hive.lock.give();
    if (i >= held.key.values.items.len) return NO_MORE_ITEMS;
    const v = held.key.values.items[i];
    const ns = if (ansi) nameA(v.name, out_name, cap) else nameW(v.name, out_name, cap);
    if (ns != SUCCESS) return ns;
    if (ansi and isText(v.kind)) {
        var buf: std.ArrayListUnmanaged(u8) = .empty;
        defer buf.deinit(a);
        toUtf8(v.data, &buf);
        return giveData(buf.items, v.kind, kind, data, size);
    }
    return giveData(v.data, v.kind, kind, data, size);
}

pub fn RegEnumValueW(h: HKEY, i: u32, name: ?[*]u16, cap: *u32, _: ?*u32, kind: ?*u32, data: ?[*]u8, size: ?*u32) callconv(cc) LSTATUS {
    return enumValue(h, i, name, cap, kind, data, size, false);
}

pub fn RegEnumValueA(h: HKEY, i: u32, name: ?[*]u8, cap: *u32, _: ?*u32, kind: ?*u32, data: ?[*]u8, size: ?*u32) callconv(cc) LSTATUS {
    return enumValue(h, i, name, cap, kind, data, size, true);
}

pub fn RegQueryInfoKeyW(h: HKEY, class: ?[*]u16, class_cap: ?*u32, _: ?*u32, keys: ?*u32, max_key: ?*u32, max_class: ?*u32, values: ?*u32, max_name: ?*u32, max_data: ?*u32, security: ?*u32, time: ?*r.FILETIME) callconv(cc) LSTATUS {
    var st: LSTATUS = SUCCESS;
    const held = hold(h, "", &st) orelse return st;
    defer held.hive.lock.give();
    const k = held.key;
    if (class) |c| if (class_cap) |cp| if (cp.* > 0) {
        c[0] = 0;
        cp.* = 0;
    };
    var mk: usize = 0;
    for (k.keys.items) |c| mk = @max(mk, c.name.len);
    var mn: usize = 0;
    var md: usize = 0;
    for (k.values.items) |v| {
        mn = @max(mn, v.name.len);
        md = @max(md, v.data.len);
    }
    if (keys) |p| p.* = @intCast(k.keys.items.len);
    if (max_key) |p| p.* = @intCast(mk);
    if (max_class) |p| p.* = 0;
    if (values) |p| p.* = @intCast(k.values.items.len);
    if (max_name) |p| p.* = @intCast(mn);
    if (max_data) |p| p.* = @intCast(md);
    if (security) |p| p.* = 0;
    if (time) |t| t.* = .{};
    return SUCCESS;
}

// TOKENS AND PRIVILEGES: one token; root holds every privilege

pub const token: usize = 0x7FFE0000;
const ERROR_NOT_ALL_ASSIGNED: u32 = 1300;

fn isRoot() bool {
    var ids: abi.Ids = undefined;
    zdos.table().programs.get_ids(&ids);
    return ids.uid == 0;
}

// The thread's last error is KERNEL.ZDL's (the program's copy)
var kernel: ?*const zdos.kernel_api.Api = null;

pub fn setLast(e: u32) void {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return;
    kernel.?.SetLastError(e);
}

pub fn OpenProcessToken(_: usize, _: u32, out: *usize) callconv(cc) i32 {
    out.* = token;
    return 1;
}

pub fn OpenThreadToken(_: usize, _: u32, _: i32, out: *usize) callconv(cc) i32 {
    out.* = token;
    return 1;
}

pub fn AdjustTokenPrivileges(_: usize, _: i32, _: ?*anyopaque, _: u32, _: ?*anyopaque, ret: ?*u32) callconv(cc) i32 {
    if (ret) |p| p.* = 0;
    setLast(if (isRoot()) 0 else ERROR_NOT_ALL_ASSIGNED);
    return 1;
}

const privileges = [_][]const u8{
    "SeCreateTokenPrivilege",          "SeAssignPrimaryTokenPrivilege", "SeLockMemoryPrivilege",
    "SeIncreaseQuotaPrivilege",        "SeMachineAccountPrivilege",     "SeTcbPrivilege",
    "SeSecurityPrivilege",             "SeTakeOwnershipPrivilege",      "SeLoadDriverPrivilege",
    "SeSystemProfilePrivilege",        "SeSystemtimePrivilege",         "SeProfileSingleProcessPrivilege",
    "SeIncreaseBasePriorityPrivilege", "SeCreatePagefilePrivilege",     "SeCreatePermanentPrivilege",
    "SeBackupPrivilege",               "SeRestorePrivilege",            "SeShutdownPrivilege",
    "SeDebugPrivilege",                "SeAuditPrivilege",              "SeSystemEnvironmentPrivilege",
    "SeChangeNotifyPrivilege",         "SeRemoteShutdownPrivilege",     "SeUndockPrivilege",
    "SeSyncAgentPrivilege",            "SeEnableDelegationPrivilege",   "SeManageVolumePrivilege",
    "SeImpersonatePrivilege",          "SeCreateGlobalPrivilege",       "SeTrustedCredManAccessPrivilege",
    "SeRelabelPrivilege",              "SeIncreaseWorkingSetPrivilege", "SeTimeZonePrivilege",
    "SeCreateSymbolicLinkPrivilege",
};

// Windows' numbers: SeCreateTokenPrivilege is 2
fn privilege(name: []const u8, out: *r.LUID) i32 {
    for (privileges, 0..) |p, i| if (std.ascii.eqlIgnoreCase(p, name)) {
        out.* = .{ .LowPart = @intCast(i + 2), .HighPart = 0 };
        return 1;
    };
    setLast(1313); // ERROR_NO_SUCH_PRIVILEGE
    return 0;
}

pub fn LookupPrivilegeValueW(_: ?[*:0]const u16, name: ?[*:0]const u16, out: *r.LUID) callconv(cc) i32 {
    var b: [64]u8 = undefined;
    return privilege(narrow(name, &b), out);
}

pub fn LookupPrivilegeValueA(_: ?[*:0]const u8, name: ?[*:0]const u8, out: *r.LUID) callconv(cc) i32 {
    return privilege(spanA(name), out);
}

fn tokenOut(out: ?*anyopaque, size: u32, ret: ?*u32, need: u32) ?[*]u8 {
    if (ret) |p| p.* = need;
    if (out == null or size < need) {
        setLast(122); // ERROR_INSUFFICIENT_BUFFER
        return null;
    }
    return @ptrCast(out.?);
}

// The token's facts: not elevated (root is an administrator by its groups:
// CheckTokenMembership); elevation type Default (no split token, as
// Windows with UAC off); user S-1-5-21-0-0-0-uid; integrity medium;
// others ERROR_NOT_SUPPORTED
pub fn GetTokenInformation(_: usize, kind: i32, out: ?*anyopaque, size: u32, ret: ?*u32) callconv(cc) i32 {
    var ids: abi.Ids = undefined;
    zdos.table().programs.get_ids(&ids);
    switch (kind) {
        20 => { // TokenElevation: a DWORD
            const o = tokenOut(out, size, ret, 4) orelse return 0;
            std.mem.writeInt(u32, o[0..4], 0, .little);
        },
        18 => { // TokenElevationType: TokenElevationTypeDefault
            const o = tokenOut(out, size, ret, 4) orelse return 0;
            std.mem.writeInt(u32, o[0..4], 1, .little);
        },
        // TokenUser, TokenOwner: pointer (and attributes), SID:
        1, 4 => {
            const head: u32 = if (kind == 1) 2 * @sizeOf(usize) else @sizeOf(usize);
            const need = head + sidSize(5);
            const o = tokenOut(out, size, ret, need) orelse return 0;
            const sid = o + head;
            makeSid(sid, nt_authority, &.{ 21, 0, 0, 0, ids.uid });
            std.mem.writeInt(usize, o[0..@sizeOf(usize)], @intFromPtr(sid), .little);
            if (kind == 1) std.mem.writeInt(usize, o[@sizeOf(usize)..][0..@sizeOf(usize)], 0, .little);
        },
        8 => { // TokenType: TokenPrimary
            const o = tokenOut(out, size, ret, 4) orelse return 0;
            std.mem.writeInt(u32, o[0..4], 1, .little);
        },
        // TokenIntegrityLevel: SID and attributes, S-1-16-8192 medium:
        25 => {
            const head: u32 = 2 * @sizeOf(usize);
            const o = tokenOut(out, size, ret, head + sidSize(1)) orelse return 0;
            const sid = o + head;
            makeSid(sid, .{ 0, 0, 0, 0, 0, 16 }, &.{0x2000});
            std.mem.writeInt(usize, o[0..@sizeOf(usize)], @intFromPtr(sid), .little);
            std.mem.writeInt(usize, o[@sizeOf(usize)..][0..@sizeOf(usize)], 0x20, .little); // SE_GROUP_INTEGRITY
        },
        else => {
            if (ret) |p| p.* = 0;
            setLast(50); // ERROR_NOT_SUPPORTED
            return 0;
        },
    }
    return 1;
}

// SIDS AND ACCESS: root is the administrator (in
// BUILTIN\Administrators), everyone in Users and Everyone; every
// access asked for is granted (no security descriptors kept)

// A SID: revision 1, its count, the authority (6 bytes,
// big-endian), the subauthorities
fn sidSize(count: u8) u32 {
    return 8 + 4 * @as(u32, count);
}

pub fn GetSidSubAuthority(sid: ?*anyopaque, n: u32) callconv(cc) ?*u32 {
    const s: [*]u8 = @ptrCast(sid orelse return null);
    return @ptrCast(@alignCast(s + 8 + 4 * @as(usize, n)));
}

pub fn GetSidSubAuthorityCount(sid: ?*anyopaque) callconv(cc) ?*u8 {
    const s: [*]u8 = @ptrCast(sid orelse return null);
    return &s[1];
}

fn makeSid(out: [*]u8, authority: [6]u8, subs: []const u32) void {
    out[0] = 1;
    out[1] = @intCast(subs.len);
    @memcpy(out[2..8], &authority);
    for (subs, 0..) |v, i| std.mem.writeInt(u32, out[8 + 4 * i ..][0..4], v, .little);
}

pub fn AllocateAndInitializeSid(auth: *const [6]u8, count: u8, s0: u32, s1: u32, s2: u32, s3: u32, s4: u32, s5: u32, s6: u32, s7: u32, out: *?*anyopaque) callconv(cc) i32 {
    if (count > 8) {
        setLast(87); // ERROR_INVALID_PARAMETER
        return 0;
    }
    const mem = a.alignedAlloc(u8, 4, sidSize(count)) catch {
        setLast(8); // ERROR_NOT_ENOUGH_MEMORY
        return 0;
    };
    const all = [8]u32{ s0, s1, s2, s3, s4, s5, s6, s7 };
    makeSid(mem.ptr, auth.*, all[0..count]);
    out.* = mem.ptr;
    return 1;
}

pub fn FreeSid(sid: ?*anyopaque) callconv(cc) ?*anyopaque {
    const p: [*]align(4) u8 = @ptrCast(@alignCast(sid orelse return null));
    a.free(p[0..sidSize(p[1])]);
    return null;
}

const nt_authority = [6]u8{ 0, 0, 0, 0, 0, 5 };
const world_authority = [6]u8{ 0, 0, 0, 0, 0, 1 };

// Well-known: Everyone, LocalSystem, Builtin, Administrators, Users
pub fn CreateWellKnownSid(kind: i32, _: ?*anyopaque, out: ?*anyopaque, size: *u32) callconv(cc) i32 {
    var subs: [2]u32 = undefined;
    var auth = nt_authority;
    const n: usize = switch (kind) {
        1 => blk: { // WinWorldSid: S-1-1-0
            auth = world_authority;
            subs[0] = 0;
            break :blk 1;
        },
        22 => blk: { // WinLocalSystemSid: S-1-5-18
            subs[0] = 18;
            break :blk 1;
        },
        25 => blk: { // WinBuiltinDomainSid: S-1-5-32
            subs[0] = 32;
            break :blk 1;
        },
        // WinBuiltinAdministratorsSid, UsersSid: S-1-5-32-544/545:
        26, 27 => blk: {
            subs = .{ 32, if (kind == 26) 544 else 545 };
            break :blk 2;
        },
        else => {
            setLast(87);
            return 0;
        },
    };
    const need = sidSize(@intCast(n));
    if (out == null or size.* < need) {
        size.* = need;
        setLast(122); // ERROR_INSUFFICIENT_BUFFER
        return 0;
    }
    makeSid(@ptrCast(out.?), auth, subs[0..n]);
    size.* = need;
    return 1;
}

pub fn CheckTokenMembership(_: usize, sid: ?*const anyopaque, member: *i32) callconv(cc) i32 {
    const p: [*]const u8 = @ptrCast(sid orelse {
        setLast(87);
        return 0;
    });
    const subs = p[1];
    const admins = subs == 2 and std.mem.eql(u8, p[2..8], &nt_authority) and std.mem.readInt(u32, p[8..12], .little) == 32 and
        std.mem.readInt(u32, p[12..16], .little) == 544;
    member.* = @intFromBool(!admins or isRoot());
    return 1;
}

pub fn DuplicateToken(_: usize, _: i32, out: *usize) callconv(cc) i32 {
    out.* = token;
    return 1;
}

const GENERIC_READ: u32 = 0x80000000;
const GENERIC_WRITE: u32 = 0x40000000;
const GENERIC_EXECUTE: u32 = 0x20000000;
const GENERIC_ALL: u32 = 0x10000000;
const GenericMapping = r.GENERIC_MAPPING;

pub fn MapGenericMask(mask: *u32, m: *const GenericMapping) callconv(cc) void {
    var v = mask.*;
    if (v & GENERIC_READ != 0) v |= m.read;
    if (v & GENERIC_WRITE != 0) v |= m.write;
    if (v & GENERIC_EXECUTE != 0) v |= m.execute;
    if (v & GENERIC_ALL != 0) v |= m.all;
    mask.* = v & ~(GENERIC_READ | GENERIC_WRITE | GENERIC_EXECUTE | GENERIC_ALL);
}

pub fn AccessCheck(_: ?*anyopaque, _: usize, want: u32, m: *const GenericMapping, _: ?*anyopaque, set_len: ?*u32, granted: *u32, status: *i32) callconv(cc) i32 {
    var v = want;
    MapGenericMask(&v, m);
    if (set_len) |p| p.* = 0;
    granted.* = v;
    status.* = 1;
    return 1;
}

// IS IT UTF-16?: the byte-order mark, then how the bytes fall (Windows'
// tests by their flags; *tests in: those asked, out: those that held)
const IS_TEXT_UNICODE_ASCII16: i32 = 0x0001;
const IS_TEXT_UNICODE_STATISTICS: i32 = 0x0002;
const IS_TEXT_UNICODE_CONTROLS: i32 = 0x0004;
const IS_TEXT_UNICODE_SIGNATURE: i32 = 0x0008;
const IS_TEXT_UNICODE_REVERSE_ASCII16: i32 = 0x0010;
const IS_TEXT_UNICODE_REVERSE_STATISTICS: i32 = 0x0020;
const IS_TEXT_UNICODE_REVERSE_CONTROLS: i32 = 0x0040;
const IS_TEXT_UNICODE_REVERSE_SIGNATURE: i32 = 0x0080;
const IS_TEXT_UNICODE_ILLEGAL_CHARS: i32 = 0x0100;
const IS_TEXT_UNICODE_ODD_LENGTH: i32 = 0x0200;
const IS_TEXT_UNICODE_NULL_BYTES: i32 = 0x1000;
const unicode_mask: i32 = 0x000F;
const reverse_mask: i32 = 0x00F0;
const not_unicode_mask: i32 = 0x0F00;

pub fn IsTextUnicode(buf: ?*const anyopaque, len: i32, tests: ?*i32) callconv(cc) i32 {
    const asked: i32 = if (tests) |t| t.* else -1;
    var found: i32 = 0;
    const b: [*]const u8 = @ptrCast(buf orelse return 0);
    const n: usize = @intCast(@max(len, 0));
    if (n < 2) {
        if (tests) |t| t.* = 0;
        return 0;
    }
    if (n % 2 != 0) found |= IS_TEXT_UNICODE_ODD_LENGTH;
    if (b[0] == 0xFF and b[1] == 0xFE) found |= IS_TEXT_UNICODE_SIGNATURE;
    if (b[0] == 0xFE and b[1] == 0xFF) found |= IS_TEXT_UNICODE_REVERSE_SIGNATURE;
    // high bytes zero (little-endian ASCII), low ones (big-endian), and
    // bytes that are zero apart from those:
    var hi_zero: usize = 0;
    var lo_zero: usize = 0;
    var controls: usize = 0;
    var rcontrols: usize = 0;
    var i: usize = 0;
    while (i + 1 < n) : (i += 2) {
        if (b[i + 1] == 0 and b[i] != 0) hi_zero += 1;
        if (b[i] == 0 and b[i + 1] != 0) lo_zero += 1;
        const c = @as(u16, b[i]) | @as(u16, b[i + 1]) << 8;
        const rc = @as(u16, b[i + 1]) | @as(u16, b[i]) << 8;
        if (c == '\r' or c == '\n' or c == '\t' or c == ' ') controls += 1;
        if (rc == '\r' or rc == '\n' or rc == '\t' or rc == ' ') rcontrols += 1;
        if (c == 0xFFFF or c == 0xFFFE or c == 0) found |= IS_TEXT_UNICODE_ILLEGAL_CHARS;
    }
    const pairs = n / 2;
    if (hi_zero == pairs) found |= IS_TEXT_UNICODE_ASCII16;
    if (lo_zero == pairs) found |= IS_TEXT_UNICODE_REVERSE_ASCII16;
    if (hi_zero * 2 > pairs) found |= IS_TEXT_UNICODE_STATISTICS;
    if (lo_zero * 2 > pairs) found |= IS_TEXT_UNICODE_REVERSE_STATISTICS;
    if (controls > 0) found |= IS_TEXT_UNICODE_CONTROLS;
    if (rcontrols > 0) found |= IS_TEXT_UNICODE_REVERSE_CONTROLS;
    if (std.mem.indexOfScalar(u8, b[0..n], 0) == null) found |= IS_TEXT_UNICODE_NULL_BYTES; // none: not UTF-16
    if (found & (IS_TEXT_UNICODE_SIGNATURE | IS_TEXT_UNICODE_REVERSE_SIGNATURE) != 0) found &= ~IS_TEXT_UNICODE_ILLEGAL_CHARS;
    const held = found & asked;
    if (tests) |t| t.* = held;
    const unicode = found & (unicode_mask | reverse_mask) != 0 and found & (not_unicode_mask | IS_TEXT_UNICODE_NULL_BYTES) == 0;
    return @intFromBool(if (tests == null) unicode else held & (unicode_mask | reverse_mask) != 0 and found & not_unicode_mask == 0);
}

// THE USER: the USER variable (root if unset)

pub fn userName(buf: []u8) []const u8 {
    const n = zdos.table().programs.get_var("USER", 4, buf.ptr, buf.len);
    return if (n > 0 and n < buf.len) buf[0..@intCast(n)] else "root";
}

pub fn GetUserNameW(out: ?[*]u16, size: *u32) callconv(cc) i32 {
    var b: [64]u8 = undefined;
    const name = userName(&b);
    var tmp: [65]u16 = undefined;
    const n = zdos.win32.toWide(name, &tmp);
    if (out == null or size.* < n + 1) {
        size.* = @intCast(n + 1);
        setLast(122); // ERROR_INSUFFICIENT_BUFFER
        return 0;
    }
    @memcpy(out.?[0 .. n + 1], tmp[0 .. n + 1]);
    size.* = @intCast(n + 1);
    return 1;
}

pub fn GetUserNameA(out: ?[*]u8, size: *u32) callconv(cc) i32 {
    var b: [64]u8 = undefined;
    const name = userName(&b);
    if (out == null or size.* < name.len + 1) {
        size.* = @intCast(name.len + 1);
        setLast(122);
        return 0;
    }
    @memcpy(out.?[0..name.len], name);
    out.?[name.len] = 0;
    size.* = @intCast(name.len + 1);
    return 1;
}

// SECURITY DESCRIPTORS: none kept (as on FAT). A file's is
// self-relative with a NULL DACL (everyone, as Windows reads it);
// no file: ERROR_FILE_NOT_FOUND; too little room: the size needed,
// ERROR_INSUFFICIENT_BUFFER
const SECURITY_DESCRIPTOR_SIZE = 20; // revision, sbz1, control, 4 offsets
const SE_DACL_PRESENT: u16 = 0x0004;
const SE_SELF_RELATIVE: u16 = 0x8000;

pub fn GetFileSecurityW(name: ?[*:0]const u16, _: u32, out: ?*anyopaque, size: u32, need: ?*u32) callconv(cc) i32 {
    var b: [600]u8 = undefined;
    const path = narrow(name, &b);
    _ = zdos.stat(path) catch {
        setLast(2); // ERROR_FILE_NOT_FOUND
        return 0;
    };
    if (need) |p| p.* = SECURITY_DESCRIPTOR_SIZE;
    if (out == null or size < SECURITY_DESCRIPTOR_SIZE) {
        setLast(122); // ERROR_INSUFFICIENT_BUFFER
        return 0;
    }
    const d: [*]u8 = @ptrCast(out.?);
    @memset(d[0..SECURITY_DESCRIPTOR_SIZE], 0);
    d[0] = 1; // SECURITY_DESCRIPTOR_REVISION
    std.mem.writeInt(u16, d[2..4], SE_SELF_RELATIVE | SE_DACL_PRESENT, .little);
    return 1;
}

pub fn SetFileSecurityW(_: ?[*:0]const u16, _: u32, _: ?*anyopaque) callconv(cc) i32 {
    setLast(50);
    return 0;
}

const STATUS_NOT_IMPLEMENTED: i32 = @bitCast(@as(u32, 0xC0000002));

pub fn LsaOpenPolicy(_: ?*anyopaque, _: ?*anyopaque, _: u32, out: *?*anyopaque) callconv(cc) i32 {
    out.* = null;
    return STATUS_NOT_IMPLEMENTED;
}

pub fn LsaClose(_: ?*anyopaque) callconv(cc) i32 {
    return 0;
}

pub fn LsaAddAccountRights(_: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: u32) callconv(cc) i32 {
    return STATUS_NOT_IMPLEMENTED;
}

pub fn LsaEnumerateAccountRights(_: ?*anyopaque, _: ?*anyopaque, out: *?*anyopaque, n: *u32) callconv(cc) i32 {
    out.* = null;
    n.* = 0;
    return STATUS_NOT_IMPLEMENTED;
}

pub fn LsaEnumerateAccountsWithUserRight(_: ?*anyopaque, _: ?*anyopaque, out: *?*anyopaque, n: *u32) callconv(cc) i32 {
    out.* = null;
    n.* = 0;
    return STATUS_NOT_IMPLEMENTED;
}

pub fn LsaRemoveAccountRights(_: ?*anyopaque, _: ?*anyopaque, _: u8, _: ?*anyopaque, _: u32) callconv(cc) i32 {
    return STATUS_NOT_IMPLEMENTED;
}

pub fn LsaLookupSids(_: ?*anyopaque, _: u32, _: ?*anyopaque, domains: *?*anyopaque, names: *?*anyopaque) callconv(cc) i32 {
    domains.* = null;
    names.* = null;
    return STATUS_NOT_IMPLEMENTED;
}

pub fn LsaFreeMemory(_: ?*anyopaque) callconv(cc) i32 {
    return 0;
}

pub fn LsaNtStatusToWinError(status: i32) callconv(cc) u32 {
    return if (status == 0) 0 else if (status == STATUS_NOT_IMPLEMENTED) 120 else 317; // ERROR_CALL_NOT_IMPLEMENTED, ERROR_MR_MID_NOT_FOUND
}

// RANDOM BYTES: the CPU's RDRAND (x86-64) where there, else the
// clock mixed (splitmix64)

var mix_state: u64 = 0;

fn hardware() ?u64 {
    switch (builtin.cpu.arch) {
        .x86_64 => {
            var c: u32 = undefined;
            asm volatile ("cpuid"
                : [c] "={ecx}" (c),
                : [a] "{eax}" (@as(u32, 1)),
                : "ebx", "edx"
            );
            if (c & (1 << 30) == 0) return null;
            for (0..10) |_| {
                var v: u64 = undefined;
                var ok: u8 = undefined;
                asm volatile ("rdrand %[v]; setc %[ok]"
                    : [v] "=r" (v),
                      [ok] "=r" (ok),
                );
                if (ok != 0) return v;
            }
            return null;
        },
        else => return null,
    }
}

fn word() u64 {
    if (hardware()) |v| return v;
    mix_state +%= 0x9E3779B97F4A7C15 ^ zdos.table().time.nanos() ^ @intFromPtr(&mix_state);
    var z = mix_state;
    z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

pub fn SystemFunction036(buf: ?*anyopaque, len: u32) callconv(cc) u8 {
    const p: [*]u8 = @ptrCast(buf orelse return 0);
    var i: usize = 0;
    while (i < len) {
        const v = word();
        const n = @min(8, len - i);
        @memcpy(p[i .. i + n], std.mem.asBytes(&v)[0..n]);
        i += n;
    }
    return 1;
}

// The A form: the W one's counts (the class is always empty)
pub fn RegQueryInfoKeyA(h: HKEY, class: ?[*]u8, class_cap: ?*u32, reserved: ?*u32, keys: ?*u32, max_key: ?*u32, max_class: ?*u32, values: ?*u32, max_name: ?*u32, max_data: ?*u32, security: ?*u32, time: ?*r.FILETIME) callconv(cc) LSTATUS {
    const st = RegQueryInfoKeyW(h, null, null, reserved, keys, max_key, max_class, values, max_name, max_data, security, time);
    if (st != SUCCESS) return st;
    if (class) |c| if (class_cap) |cp| if (cp.* > 0) {
        c[0] = 0;
        cp.* = 0;
    };
    return SUCCESS;
}

// A provider's random bytes: RtlGenRandom's
pub fn CryptGenRandom(_: usize, len: u32, buf: ?[*]u8) callconv(cc) i32 {
    return SystemFunction036(buf, len);
}

// ACCESS CONTROL LISTS, as Windows lays them out: a header (revision,
// size, the entries' count), then the entries (type, flags, size, the
// access mask, the SID). Built and read as Windows does; ZDOS's files
// keep Unix permissions, so a list given to SetFileSecurityW only
// says what its owner may do

const AclHeader = extern struct { revision: u8, sbz1: u8 = 0, size: u16, count: u16 = 0, sbz2: u16 = 0 };
const AceHeader = extern struct { kind: u8, flags: u8, size: u16 };
const ACCESS_ALLOWED_ACE_TYPE: u8 = 0;
const ACCESS_DENIED_ACE_TYPE: u8 = 1;
const ERROR_ALLOTTED_SPACE_EXCEEDED: u32 = 1344;
const ERROR_INVALID_ACL: u32 = 1336;
const ERROR_INVALID_SID: u32 = 1337;

// A SID's bytes: 8, and 4 for each of its sub-authorities
pub fn GetLengthSid(sid: ?*const anyopaque) callconv(cc) u32 {
    const b: [*]const u8 = @ptrCast(sid orelse return 0);
    return 8 + 4 * @as(u32, b[1]);
}

pub fn IsValidSid(sid: ?*const anyopaque) callconv(cc) i32 {
    const b: [*]const u8 = @ptrCast(sid orelse return 0);
    return @intFromBool(b[0] == 1 and b[1] <= 15);
}

pub fn InitializeAcl(acl: ?*anyopaque, len: u32, revision: u32) callconv(cc) i32 {
    const p = acl orelse return fail(87);
    if (len < @sizeOf(AclHeader) or len > 0xFFFF or (revision != 2 and revision != 4)) return fail(87);
    const h: *align(1) AclHeader = @ptrCast(p);
    h.* = .{ .revision = @intCast(revision), .size = @intCast(len & ~@as(u32, 3)) };
    return 1;
}

pub fn IsValidAcl(acl: ?*const anyopaque) callconv(cc) i32 {
    return @intFromBool(aclEnd(acl) != null);
}

// The first free byte after the entries; null: not a valid list
fn aclEnd(acl: ?*const anyopaque) ?usize {
    const b: [*]const u8 = @ptrCast(acl orelse return null);
    const h: *align(1) const AclHeader = @ptrCast(b);
    if (h.revision < 2 or h.revision > 4 or h.size < @sizeOf(AclHeader)) return null;
    var at: usize = @sizeOf(AclHeader);
    for (0..h.count) |_| {
        if (at + @sizeOf(AceHeader) > h.size) return null;
        const e: *align(1) const AceHeader = @ptrCast(b + at);
        if (e.size < @sizeOf(AceHeader)) return null;
        at += e.size;
        if (at > h.size) return null;
    }
    return at;
}

fn addAce(acl: ?*anyopaque, revision: u32, flags: u32, mask: u32, sid: ?*const anyopaque, kind: u8) i32 {
    const p = acl orelse return fail(87);
    if (IsValidSid(sid) == 0) return fail(ERROR_INVALID_SID);
    const end = aclEnd(p) orelse return fail(ERROR_INVALID_ACL);
    const h: *align(1) AclHeader = @ptrCast(p);
    const sl = GetLengthSid(sid);
    const size = @sizeOf(AceHeader) + 4 + sl;
    if (end + size > h.size) return fail(ERROR_ALLOTTED_SPACE_EXCEEDED);
    const b: [*]u8 = @ptrCast(p);
    const e: *align(1) AceHeader = @ptrCast(b + end);
    e.* = .{ .kind = kind, .flags = @truncate(flags), .size = @intCast(size) };
    std.mem.writeInt(u32, (b + end + 4)[0..4], mask, .little);
    @memcpy(b[end + 8 .. end + 8 + sl], @as([*]const u8, @ptrCast(sid.?))[0..sl]);
    h.count += 1;
    if (revision > h.revision) h.revision = @intCast(revision);
    return 1;
}

pub fn AddAccessAllowedAce(acl: ?*anyopaque, revision: u32, mask: u32, sid: ?*const anyopaque) callconv(cc) i32 {
    return addAce(acl, revision, 0, mask, sid, ACCESS_ALLOWED_ACE_TYPE);
}

pub fn AddAccessAllowedAceEx(acl: ?*anyopaque, revision: u32, flags: u32, mask: u32, sid: ?*const anyopaque) callconv(cc) i32 {
    return addAce(acl, revision, flags, mask, sid, ACCESS_ALLOWED_ACE_TYPE);
}

pub fn AddAccessDeniedAce(acl: ?*anyopaque, revision: u32, mask: u32, sid: ?*const anyopaque) callconv(cc) i32 {
    return addAce(acl, revision, 0, mask, sid, ACCESS_DENIED_ACE_TYPE);
}

pub fn AddAccessDeniedAceEx(acl: ?*anyopaque, revision: u32, flags: u32, mask: u32, sid: ?*const anyopaque) callconv(cc) i32 {
    return addAce(acl, revision, flags, mask, sid, ACCESS_DENIED_ACE_TYPE);
}

// Entry i of the list
pub fn GetAce(acl: ?*const anyopaque, i: u32, out: ?*?*anyopaque) callconv(cc) i32 {
    const o = out orelse return fail(87);
    _ = aclEnd(acl) orelse return fail(ERROR_INVALID_ACL);
    const b: [*]u8 = @ptrCast(@constCast(acl.?));
    const h: *align(1) const AclHeader = @ptrCast(b);
    if (i >= h.count) return fail(87);
    var at: usize = @sizeOf(AclHeader);
    for (0..i) |_| at += @as(*align(1) const AceHeader, @ptrCast(b + at)).size;
    o.* = b + at;
    return 1;
}

// AclSizeInformation (2): the count, the bytes used and free;
// AclRevisionInformation (1): the revision
pub fn GetAclInformation(acl: ?*const anyopaque, out: ?*anyopaque, len: u32, class: u32) callconv(cc) i32 {
    const o: [*]u8 = @ptrCast(out orelse return fail(87));
    const end = aclEnd(acl) orelse return fail(ERROR_INVALID_ACL);
    const h: *align(1) const AclHeader = @ptrCast(acl.?);
    switch (class) {
        1 => {
            if (len < 4) return fail(122);
            std.mem.writeInt(u32, o[0..4], h.revision, .little);
        },
        2 => {
            if (len < 12) return fail(122);
            std.mem.writeInt(u32, o[0..4], h.count, .little);
            std.mem.writeInt(u32, o[4..8], @intCast(end), .little);
            std.mem.writeInt(u32, o[8..12], @intCast(h.size - end), .little);
        },
        else => return fail(87),
    }
    return 1;
}

fn fail(e: u32) i32 {
    setLast(e);
    return 0;
}

// SECURITY DESCRIPTORS' PARTS: absolute (pointers after the 4-byte
// head) or self-relative (offsets from its start)

const SE_OWNER_DEFAULTED: u16 = 0x0001;
const SE_GROUP_DEFAULTED: u16 = 0x0002;

fn descriptorPart(sd: ?*anyopaque, i: usize, out: ?*?*anyopaque, defaulted: ?*i32, flag: u16) i32 {
    const d: [*]u8 = @ptrCast(sd orelse return fail(87));
    const control = std.mem.readInt(u16, d[2..4], .little);
    var p: ?*anyopaque = null;
    if (control & SE_SELF_RELATIVE != 0) {
        const off = std.mem.readInt(u32, d[4 + 4 * i ..][0..4], .little);
        if (off != 0) p = d + off;
    } else {
        const at = std.mem.alignForward(usize, 4, @sizeOf(usize)) + @sizeOf(usize) * i;
        p = @ptrFromInt(std.mem.readInt(usize, d[at..][0..@sizeOf(usize)], .little));
    }
    (out orelse return fail(87)).* = p;
    if (defaulted) |x| x.* = @intFromBool(control & flag != 0);
    return 1;
}

pub fn GetSecurityDescriptorOwner(sd: ?*anyopaque, out: ?*?*anyopaque, defaulted: ?*i32) callconv(cc) i32 {
    return descriptorPart(sd, 0, out, defaulted, SE_OWNER_DEFAULTED);
}

pub fn GetSecurityDescriptorGroup(sd: ?*anyopaque, out: ?*?*anyopaque, defaulted: ?*i32) callconv(cc) i32 {
    return descriptorPart(sd, 1, out, defaulted, SE_GROUP_DEFAULTED);
}

// An object's: owned by the user (group: the user's too), a NULL
// DACL (everyone), no SACL.
// The self-relative descriptor is KERNEL's LocalAlloc's: the
// program LocalFrees it
pub fn GetSecurityInfo(_: usize, _: u32, _: u32, owner: ?*?*anyopaque, group: ?*?*anyopaque, dacl: ?*?*anyopaque, sacl: ?*?*anyopaque, out: ?*?*anyopaque) callconv(cc) u32 {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return 8;
    const size = SECURITY_DESCRIPTOR_SIZE + sidSize(5);
    const m = kernel.?.LocalAlloc(0x40, size); // LPTR: zeroed
    if (m == 0) return 8; // ERROR_NOT_ENOUGH_MEMORY
    const d: [*]u8 = @ptrFromInt(m);
    var ids: abi.Ids = undefined;
    zdos.table().programs.get_ids(&ids);
    d[0] = 1;
    std.mem.writeInt(u16, d[2..4], SE_SELF_RELATIVE | SE_DACL_PRESENT, .little);
    std.mem.writeInt(u32, d[4..8], SECURITY_DESCRIPTOR_SIZE, .little);
    std.mem.writeInt(u32, d[8..12], SECURITY_DESCRIPTOR_SIZE, .little);
    makeSid(d + SECURITY_DESCRIPTOR_SIZE, nt_authority, &.{ 21, 0, 0, 0, ids.uid });
    if (owner) |p| p.* = d + SECURITY_DESCRIPTOR_SIZE;
    if (group) |p| p.* = d + SECURITY_DESCRIPTOR_SIZE;
    if (dacl) |p| p.* = null;
    if (sacl) |p| p.* = null;
    if (out) |p| p.* = d else if (owner == null and group == null) _ = kernel.?.LocalFree(m);
    return 0;
}

// A SID's account: the well-known ones Windows names, the user's
// (S-1-5-21-0-0-0-uid) on this computer; others ERROR_NONE_MAPPED
pub fn LookupAccountSidW(_: ?[*:0]const u16, sid: ?*anyopaque, name: ?[*]u16, name_len: ?*u32, domain: ?[*]u16, domain_len: ?*u32, use: ?*u32) callconv(cc) i32 {
    const s: [*]const u8 = @ptrCast(sid orelse return fail(87));
    if (IsValidSid(sid) == 0) return fail(1337); // ERROR_INVALID_SID
    const count = s[1];
    const auth = s[2..8];
    const sub = struct {
        fn at(p: [*]const u8, i: usize) u32 {
            return std.mem.readInt(u32, p[8 + 4 * i ..][0..4], .little);
        }
    }.at;
    var nb: [64]u8 = undefined;
    var db: [64]u8 = undefined;
    var acct: []const u8 = "";
    var dom: []const u8 = "";
    var kind: u32 = 5; // SidTypeWellKnownGroup
    if (std.mem.eql(u8, auth, &world_authority) and count == 1 and sub(s, 0) == 0) {
        acct = "Everyone";
    } else if (std.mem.eql(u8, auth, &nt_authority) and count == 1 and sub(s, 0) == 18) {
        acct = "SYSTEM";
        dom = "NT AUTHORITY";
    } else if (std.mem.eql(u8, auth, &nt_authority) and count == 2 and sub(s, 0) == 32 and (sub(s, 1) == 544 or sub(s, 1) == 545)) {
        acct = if (sub(s, 1) == 544) "Administrators" else "Users";
        dom = "BUILTIN";
        kind = 4; // SidTypeAlias
    } else if (std.mem.eql(u8, auth, &nt_authority) and count == 5 and sub(s, 0) == 21) {
        var ids: abi.Ids = undefined;
        zdos.table().programs.get_ids(&ids);
        if (sub(s, 4) != ids.uid) return fail(1332); // ERROR_NONE_MAPPED
        acct = userName(&nb);
        dom = computerName(&db);
        kind = 1; // SidTypeUser
    } else return fail(1332);
    var wn: [65]u16 = undefined;
    var wd: [65]u16 = undefined;
    const n = zdos.win32.toWide(acct, &wn);
    const dn = zdos.win32.toWide(dom, &wd);
    const nl = name_len orelse return fail(87);
    const dl = domain_len orelse return fail(87);
    if (name == null or domain == null or nl.* < n + 1 or dl.* < dn + 1) {
        nl.* = @intCast(n + 1);
        dl.* = @intCast(dn + 1);
        return fail(122); // ERROR_INSUFFICIENT_BUFFER
    }
    @memcpy(name.?[0 .. n + 1], wn[0 .. n + 1]);
    @memcpy(domain.?[0 .. dn + 1], wd[0 .. dn + 1]);
    nl.* = @intCast(n);
    dl.* = @intCast(dn);
    if (use) |u| u.* = kind;
    return 1;
}

// KERNEL's GetComputerNameW, as UTF-8
pub fn computerName(buf: []u8) []const u8 {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return "ZDOS";
    var w: [64]u16 = undefined;
    var n: u32 = w.len;
    if (kernel.?.GetComputerNameW(&w, &n) == 0) return "ZDOS";
    w[@min(n, w.len - 1)] = 0;
    return zdos.win32.fromWide(@ptrCast(&w), -1, buf);
}

// THE EVENT LOG: ZDOS keeps none. A source is a handle that takes
// the reports and drops them

const event_source: usize = 0x7FFE0010;

pub fn RegisterEventSourceA(_: ?[*:0]const u8, _: ?[*:0]const u8) callconv(cc) usize {
    return event_source;
}

pub fn DeregisterEventSource(h: usize) callconv(cc) i32 {
    return if (h == event_source) 1 else fail(6);
}

pub fn ReportEventA(h: usize, _: u16, _: u16, _: u32, _: ?*anyopaque, _: u16, _: u32, _: ?[*]const ?[*:0]const u8, _: ?*anyopaque) callconv(cc) i32 {
    return if (h == event_source) 1 else fail(6);
}

// MORE OF THE REGISTRY

pub fn RegEnumKeyA(h: HKEY, i: u32, name: ?[*]u8, cap: u32) callconv(cc) LSTATUS {
    var c = cap;
    return RegEnumKeyExA(h, i, name, &c, null, null, null, null);
}

// The value as a string; an indirect one ("@file,-id": a string of
// a resource DLL's) isn't resolved: ERROR_FILE_NOT_FOUND
pub fn RegLoadMUIStringW(h: HKEY, name: ?[*:0]const u16, out: ?[*]u16, out_bytes: u32, got: ?*u32, _: u32, _: ?[*:0]const u16) callconv(cc) LSTATUS {
    var kind: u32 = 0;
    var size: u32 = 0;
    var st = RegQueryValueExW(h, name, null, &kind, null, &size);
    if (st != SUCCESS) return st;
    if (kind != 1 and kind != 2) return UNSUPPORTED_TYPE; // REG_SZ, REG_EXPAND_SZ
    const tmp = a.alignedAlloc(u8, 2, size + 2) catch return OUTOFMEMORY;
    defer a.free(tmp);
    st = RegQueryValueExW(h, name, null, null, tmp.ptr, &size);
    if (st != SUCCESS) return st;
    tmp[size] = 0;
    tmp[size + 1] = 0;
    const text: [*:0]const u16 = @ptrCast(tmp.ptr);
    const len = std.mem.len(text);
    if (len > 0 and text[0] == '@') return FILE_NOT_FOUND;
    const need: u32 = @intCast((len + 1) * 2);
    if (got) |g| g.* = need;
    const o = out orelse return if (out_bytes == 0) MORE_DATA else INVALID_PARAMETER;
    if (out_bytes < need) return MORE_DATA;
    @memcpy(o[0 .. len + 1], text[0 .. len + 1]);
    return SUCCESS;
}

// Changes aren't watched: a synchronous call returns at once (as if
// something had changed), an asynchronous one's event is never set
pub fn RegNotifyChangeKeyValue(h: HKEY, _: i32, _: u32, _: usize, _: i32) callconv(cc) LSTATUS {
    var b: [1024]u8 = undefined;
    _ = openOf(h, &b) orelse return INVALID_HANDLE;
    return SUCCESS;
}

// MORE OF THE EVENT LOG: W forms; a log to read is empty

const event_log: usize = 0x7FFE0020;

pub fn RegisterEventSourceW(_: ?[*:0]const u16, _: ?[*:0]const u16) callconv(cc) usize {
    return event_source;
}

pub fn ReportEventW(h: usize, _: u16, _: u16, _: u32, _: ?*anyopaque, _: u16, _: u32, _: ?[*]const ?[*:0]const u16, _: ?*anyopaque) callconv(cc) i32 {
    return if (h == event_source) 1 else fail(6);
}

pub fn OpenEventLogA(_: ?[*:0]const u8, _: ?[*:0]const u8) callconv(cc) usize {
    return event_log;
}

pub fn OpenEventLogW(_: ?[*:0]const u16, _: ?[*:0]const u16) callconv(cc) usize {
    return event_log;
}

pub fn CloseEventLog(h: usize) callconv(cc) i32 {
    return if (h == event_log) 1 else fail(6);
}

// No records: ERROR_HANDLE_EOF at once
fn readLog(h: usize, read: ?*u32, needed: ?*u32) i32 {
    if (h != event_log) return fail(6);
    if (read) |x| x.* = 0;
    if (needed) |x| x.* = 0;
    return fail(38);
}

pub fn ReadEventLogA(h: usize, _: u32, _: u32, _: ?*anyopaque, _: u32, read: ?*u32, needed: ?*u32) callconv(cc) i32 {
    return readLog(h, read, needed);
}

pub fn ReadEventLogW(h: usize, _: u32, _: u32, _: ?*anyopaque, _: u32, read: ?*u32, needed: ?*u32) callconv(cc) i32 {
    return readLog(h, read, needed);
}

fn logCount(h: usize, out: ?*u32) i32 {
    if (h != event_log) return fail(6);
    (out orelse return fail(87)).* = 0;
    return 1;
}

pub fn GetNumberOfEventLogRecords(h: usize, out: ?*u32) callconv(cc) i32 {
    return logCount(h, out);
}

pub fn GetOldestEventLogRecord(h: usize, out: ?*u32) callconv(cc) i32 {
    return logCount(h, out);
}

pub fn ClearEventLogA(h: usize, _: ?[*:0]const u8) callconv(cc) i32 {
    return if (h == event_log) 1 else fail(6);
}

pub fn ClearEventLogW(h: usize, _: ?[*:0]const u16) callconv(cc) i32 {
    return if (h == event_log) 1 else fail(6);
}

// SIDS AS TEXT: "S-1-5-21-..." (an authority above 32 bits in hex,
// as Windows writes it); SDDL's two-letter names read too. Results
// are KERNEL's LocalAlloc's: the program LocalFrees them

fn localAlloc(size: usize) ?[*]u8 {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return null;
    const m = kernel.?.LocalAlloc(0x40, size); // LPTR: zeroed
    return if (m == 0) null else @ptrFromInt(m);
}

fn sidText(sid: ?*anyopaque, buf: []u8) ?[]const u8 {
    if (IsValidSid(sid) == 0) return null;
    const p: [*]const u8 = @ptrCast(sid.?);
    var auth: u64 = 0;
    for (p[2..8]) |b| auth = auth << 8 | b;
    var w = std.io.fixedBufferStream(buf);
    const o = w.writer();
    if (auth >> 32 != 0) o.print("S-1-0x{X:0>12}", .{auth}) catch return null else o.print("S-1-{d}", .{auth}) catch return null;
    for (0..p[1]) |i| o.print("-{d}", .{std.mem.readInt(u32, p[8 + 4 * i ..][0..4], .little)}) catch return null;
    return w.getWritten();
}

pub fn ConvertSidToStringSidA(sid: ?*anyopaque, out: ?*?[*:0]u8) callconv(cc) i32 {
    const o = out orelse return fail(87);
    var b: [128]u8 = undefined;
    const t = sidText(sid, &b) orelse return fail(ERROR_INVALID_SID);
    const m = localAlloc(t.len + 1) orelse return fail(8);
    @memcpy(m[0..t.len], t);
    m[t.len] = 0;
    o.* = @ptrCast(m);
    return 1;
}

pub fn ConvertSidToStringSidW(sid: ?*anyopaque, out: ?*?[*:0]u16) callconv(cc) i32 {
    const o = out orelse return fail(87);
    var b: [128]u8 = undefined;
    const t = sidText(sid, &b) orelse return fail(ERROR_INVALID_SID);
    const m: [*]u16 = @ptrCast(@alignCast(localAlloc(2 * (t.len + 1)) orelse return fail(8)));
    for (t, 0..) |c, i| m[i] = c;
    m[t.len] = 0;
    o.* = @ptrCast(m);
    return 1;
}

const Alias = struct { name: []const u8, text: []const u8 };
const sddl_aliases = [_]Alias{
    .{ .name = "WD", .text = "S-1-1-0" },      .{ .name = "CO", .text = "S-1-3-0" },
    .{ .name = "CG", .text = "S-1-3-1" },      .{ .name = "AN", .text = "S-1-5-7" },
    .{ .name = "IU", .text = "S-1-5-4" },      .{ .name = "AU", .text = "S-1-5-11" },
    .{ .name = "SY", .text = "S-1-5-18" },     .{ .name = "LS", .text = "S-1-5-19" },
    .{ .name = "NS", .text = "S-1-5-20" },     .{ .name = "BA", .text = "S-1-5-32-544" },
    .{ .name = "BU", .text = "S-1-5-32-545" }, .{ .name = "BG", .text = "S-1-5-32-546" },
    .{ .name = "PU", .text = "S-1-5-32-547" }, .{ .name = "AO", .text = "S-1-5-32-548" },
    .{ .name = "SO", .text = "S-1-5-32-549" }, .{ .name = "PO", .text = "S-1-5-32-550" },
    .{ .name = "BO", .text = "S-1-5-32-551" }, .{ .name = "RD", .text = "S-1-5-32-555" },
};

// "S-1-..." or an SDDL name into a SID (LocalAlloc's); null: not one
fn parseSid(text_in: []const u8) ?[*]u8 {
    var text = text_in;
    for (sddl_aliases) |x| if (std.ascii.eqlIgnoreCase(text, x.name)) {
        text = x.text;
        break;
    };
    if (text.len < 5 or !std.ascii.startsWithIgnoreCase(text, "S-1-")) return null;
    var it = std.mem.splitScalar(u8, text[4..], '-');
    const auth_text = it.next() orelse return null;
    const auth: u64 = if (std.ascii.startsWithIgnoreCase(auth_text, "0x"))
        std.fmt.parseInt(u64, auth_text[2..], 16) catch return null
    else
        std.fmt.parseInt(u64, auth_text, 10) catch return null;
    if (auth >> 48 != 0) return null;
    var subs: [15]u32 = undefined;
    var n: usize = 0;
    while (it.next()) |part| {
        if (n == subs.len) return null;
        subs[n] = std.fmt.parseInt(u32, part, 10) catch return null;
        n += 1;
    }
    var ab: [6]u8 = undefined;
    for (0..6) |i| ab[i] = @truncate(auth >> @intCast(8 * (5 - i)));
    const m = localAlloc(sidSize(@intCast(n))) orelse return null;
    makeSid(m, ab, subs[0..n]);
    return m;
}

pub fn ConvertStringSidToSidA(text: ?[*:0]const u8, out: ?*?*anyopaque) callconv(cc) i32 {
    const o = out orelse return fail(87);
    o.* = parseSid(std.mem.span(text orelse return fail(87))) orelse return fail(ERROR_INVALID_SID);
    return 1;
}

pub fn ConvertStringSidToSidW(text: ?[*:0]const u16, out: ?*?*anyopaque) callconv(cc) i32 {
    var b: [256]u8 = undefined;
    const o = out orelse return fail(87);
    const t = zdos.win32.fromWide(text orelse return fail(87), -1, &b);
    o.* = parseSid(t) orelse return fail(ERROR_INVALID_SID);
    return 1;
}

// ACCOUNTS BY NAME: the well-known ones LookupAccountSidW knows, the
// user (also "COMPUTER\user"); others ERROR_NONE_MAPPED

fn accountSid(name_in: []const u8, sid: *[sidSize(5)]u8, domain_buf: []u8, kind: *u32) ?struct { sid_len: u32, domain: []const u8 } {
    var name = name_in;
    var nb: [64]u8 = undefined;
    const user = userName(&nb);
    if (std.mem.indexOfScalar(u8, name, '\\')) |k| name = name[k + 1 ..];
    if (std.ascii.eqlIgnoreCase(name, "Everyone")) {
        makeSid(sid, world_authority, &.{0});
        kind.* = 5;
        return .{ .sid_len = sidSize(1), .domain = "" };
    }
    if (std.ascii.eqlIgnoreCase(name, "SYSTEM")) {
        makeSid(sid, nt_authority, &.{18});
        kind.* = 5;
        return .{ .sid_len = sidSize(1), .domain = "NT AUTHORITY" };
    }
    if (std.ascii.eqlIgnoreCase(name, "Administrators") or std.ascii.eqlIgnoreCase(name, "Users")) {
        makeSid(sid, nt_authority, &.{ 32, if (std.ascii.eqlIgnoreCase(name, "Users")) 545 else 544 });
        kind.* = 4;
        return .{ .sid_len = sidSize(2), .domain = "BUILTIN" };
    }
    if (std.ascii.eqlIgnoreCase(name, user) or name.len == 0) {
        var ids: abi.Ids = undefined;
        zdos.table().programs.get_ids(&ids);
        makeSid(sid, nt_authority, &.{ 21, 0, 0, 0, ids.uid });
        kind.* = 1;
        return .{ .sid_len = sidSize(5), .domain = computerName(domain_buf) };
    }
    return null;
}

pub fn LookupAccountNameA(_: ?[*:0]const u8, name: ?[*:0]const u8, sid_out: ?*anyopaque, sid_len: ?*u32, domain: ?[*]u8, domain_len: ?*u32, use: ?*u32) callconv(cc) i32 {
    var sid: [sidSize(5)]u8 = undefined;
    var db: [64]u8 = undefined;
    var kind: u32 = 0;
    const found = accountSid(std.mem.span(name orelse return fail(87)), &sid, &db, &kind) orelse return fail(1332);
    const sl = sid_len orelse return fail(87);
    const dl = domain_len orelse return fail(87);
    const dn: u32 = @intCast(found.domain.len);
    if (sid_out == null or domain == null or sl.* < found.sid_len or dl.* < dn + 1) {
        sl.* = found.sid_len;
        dl.* = dn + 1;
        return fail(122); // ERROR_INSUFFICIENT_BUFFER
    }
    @memcpy(@as([*]u8, @ptrCast(sid_out.?))[0..found.sid_len], sid[0..found.sid_len]);
    @memcpy(domain.?[0..dn], found.domain);
    domain.?[dn] = 0;
    sl.* = found.sid_len;
    dl.* = dn;
    if (use) |u| u.* = kind;
    return 1;
}

pub fn LookupAccountNameW(_: ?[*:0]const u16, name: ?[*:0]const u16, sid_out: ?*anyopaque, sid_len: ?*u32, domain: ?[*]u16, domain_len: ?*u32, use: ?*u32) callconv(cc) i32 {
    var nb: [256]u8 = undefined;
    const n = zdos.win32.fromWide(name orelse return fail(87), -1, &nb);
    var sid: [sidSize(5)]u8 = undefined;
    var db: [64]u8 = undefined;
    var kind: u32 = 0;
    const found = accountSid(n, &sid, &db, &kind) orelse return fail(1332);
    var wd: [65]u16 = undefined;
    const dn = zdos.win32.toWide(found.domain, &wd);
    const sl = sid_len orelse return fail(87);
    const dl = domain_len orelse return fail(87);
    if (sid_out == null or domain == null or sl.* < found.sid_len or dl.* < dn + 1) {
        sl.* = found.sid_len;
        dl.* = @intCast(dn + 1);
        return fail(122);
    }
    @memcpy(@as([*]u8, @ptrCast(sid_out.?))[0..found.sid_len], sid[0..found.sid_len]);
    @memcpy(domain.?[0 .. dn + 1], wd[0 .. dn + 1]);
    sl.* = found.sid_len;
    dl.* = @intCast(dn);
    if (use) |u| u.* = kind;
    return 1;
}

pub fn LookupAccountSidA(sys: ?[*:0]const u8, sid: ?*anyopaque, name: ?[*]u8, name_len: ?*u32, domain: ?[*]u8, domain_len: ?*u32, use: ?*u32) callconv(cc) i32 {
    _ = sys;
    const nl = name_len orelse return fail(87);
    const dl = domain_len orelse return fail(87);
    var wn: [65]u16 = undefined;
    var wd: [65]u16 = undefined;
    var wnl: u32 = wn.len;
    var wdl: u32 = wd.len;
    if (LookupAccountSidW(null, sid, &wn, &wnl, &wd, &wdl, use) == 0) return 0;
    var nb: [256]u8 = undefined;
    var db: [256]u8 = undefined;
    const n = zdos.win32.fromWide(&wn, @intCast(wnl), &nb);
    const d = zdos.win32.fromWide(&wd, @intCast(wdl), &db);
    if (name == null or domain == null or nl.* < n.len + 1 or dl.* < d.len + 1) {
        nl.* = @intCast(n.len + 1);
        dl.* = @intCast(d.len + 1);
        return fail(122);
    }
    @memcpy(name.?[0..n.len], n);
    name.?[n.len] = 0;
    @memcpy(domain.?[0..d.len], d);
    domain.?[d.len] = 0;
    nl.* = @intCast(n.len);
    dl.* = @intCast(d.len);
    return 1;
}

// OBJECTS' SECURITY BY NAME: as GetSecurityInfo (owner and group
// the user, NULL DACL); a file (SE_FILE_OBJECT, 1) must be there.
// Setting changes nothing: ZDOS's files keep Unix permissions

fn namedInfo(exists: bool, owner: ?*?*anyopaque, group: ?*?*anyopaque, dacl: ?*?*anyopaque, sacl: ?*?*anyopaque, out: ?*?*anyopaque) u32 {
    if (!exists) return 2; // ERROR_FILE_NOT_FOUND
    return GetSecurityInfo(0, 0, 0, owner, group, dacl, sacl, out);
}

pub fn GetNamedSecurityInfoA(name: ?[*:0]const u8, kind: u32, _: u32, owner: ?*?*anyopaque, group: ?*?*anyopaque, dacl: ?*?*anyopaque, sacl: ?*?*anyopaque, out: ?*?*anyopaque) callconv(cc) u32 {
    const n = std.mem.span(name orelse return 87);
    const exists = kind != 1 or (if (zdos.stat(n)) |_| true else |_| false);
    return namedInfo(exists, owner, group, dacl, sacl, out);
}

pub fn GetNamedSecurityInfoW(name: ?[*:0]const u16, kind: u32, info: u32, owner: ?*?*anyopaque, group: ?*?*anyopaque, dacl: ?*?*anyopaque, sacl: ?*?*anyopaque, out: ?*?*anyopaque) callconv(cc) u32 {
    var b: [1024]u8 = undefined;
    const n = zdos.win32.fromWide(name orelse return 87, -1, &b);
    b[n.len] = 0;
    return GetNamedSecurityInfoA(@ptrCast(n.ptr), kind, info, owner, group, dacl, sacl, out);
}

pub fn SetNamedSecurityInfoA(name: ?[*:0]const u8, _: u32, _: u32, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque) callconv(cc) u32 {
    return if (name == null) 87 else 0;
}

pub fn SetNamedSecurityInfoW(name: ?[*:0]const u16, _: u32, _: u32, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque) callconv(cc) u32 {
    return if (name == null) 87 else 0;
}

pub fn SetSecurityInfo(_: usize, _: u32, _: u32, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque) callconv(cc) u32 {
    return 0;
}

// A new list (LocalAlloc's) from the old one and EXPLICIT_ACCESS
// entries, denials first, then the old entries (a SET or REVOKE
// trustee's dropped), then grants and sets. Trustees by SID or by
// name (TRUSTEE_IS_SID 0, TRUSTEE_IS_NAME 1)

const Trustee = extern struct { multiple: ?*anyopaque, multiple_op: u32, form: u32, kind: u32, name: ?*anyopaque };
const ExplicitAccess = extern struct { permissions: u32, mode: u32, inheritance: u32, trustee: Trustee };
const GRANT_ACCESS = 1;
const SET_ACCESS = 2;
const DENY_ACCESS = 3;
const REVOKE_ACCESS = 4;

fn trusteeSid(t: *const Trustee, wide_names: bool, buf: *[sidSize(5)]u8) ?[]const u8 {
    const p = t.name orelse return null;
    if (t.form == 0) {
        if (IsValidSid(p) == 0) return null;
        return @as([*]const u8, @ptrCast(p))[0..GetLengthSid(p)];
    }
    if (t.form != 1) return null;
    var nb: [256]u8 = undefined;
    const name = if (wide_names) zdos.win32.fromWide(@ptrCast(@alignCast(p)), -1, &nb) else std.mem.span(@as([*:0]const u8, @ptrCast(p)));
    var db: [64]u8 = undefined;
    var kind: u32 = 0;
    // "CURRENT_USER" is SetEntriesInAcl's name for the caller:
    const n = if (std.mem.eql(u8, name, "CURRENT_USER")) "" else name;
    const found = accountSid(n, buf, &db, &kind) orelse return null;
    return buf[0..found.sid_len];
}

fn setEntries(count: u32, entries: ?*const anyopaque, old: ?*const anyopaque, out: ?*?*anyopaque, wide_names: bool) u32 {
    const o = out orelse return 87;
    const list: [*]const ExplicitAccess = if (entries) |e| @ptrCast(@alignCast(e)) else @ptrFromInt(@alignOf(ExplicitAccess));
    if (count > 0 and entries == null) return 87;
    var sids: [64][sidSize(5)]u8 = undefined;
    var refs: [64][]const u8 = undefined;
    if (count > refs.len) return 87;
    var size: usize = @sizeOf(AclHeader);
    for (list[0..count], 0..) |*e, i| {
        refs[i] = trusteeSid(&e.trustee, wide_names, &sids[i]) orelse return 1332; // ERROR_NONE_MAPPED
        size += @sizeOf(AceHeader) + 4 + refs[i].len;
    }
    if (old) |ol| {
        const end = aclEnd(ol) orelse return ERROR_INVALID_ACL;
        size += end - @sizeOf(AclHeader);
    }
    const m = localAlloc(size) orelse return 8;
    _ = InitializeAcl(m, @intCast((size + 3) & ~@as(usize, 3)), 2);
    for (list[0..count], 0..) |*e, i| if (e.mode == DENY_ACCESS) {
        _ = addAce(m, 2, e.inheritance, e.permissions, refs[i].ptr, ACCESS_DENIED_ACE_TYPE);
    };
    if (old) |ol| {
        const b: [*]const u8 = @ptrCast(ol);
        const h: *align(1) const AclHeader = @ptrCast(b);
        var at: usize = @sizeOf(AclHeader);
        for (0..h.count) |_| {
            const e: *align(1) const AceHeader = @ptrCast(b + at);
            defer at += e.size;
            const sid = b + at + 8;
            const dropped = for (list[0..count], 0..) |*x, i| {
                if ((x.mode == SET_ACCESS or x.mode == REVOKE_ACCESS) and std.mem.eql(u8, refs[i], sid[0..GetLengthSid(sid)])) break true;
            } else false;
            if (dropped or (e.kind != ACCESS_ALLOWED_ACE_TYPE and e.kind != ACCESS_DENIED_ACE_TYPE)) continue;
            _ = addAce(m, h.revision, e.flags, std.mem.readInt(u32, (b + at + 4)[0..4], .little), sid, e.kind);
        }
    }
    for (list[0..count], 0..) |*e, i| if (e.mode == GRANT_ACCESS or e.mode == SET_ACCESS) {
        _ = addAce(m, 2, e.inheritance, e.permissions, refs[i].ptr, ACCESS_ALLOWED_ACE_TYPE);
    };
    o.* = m;
    return 0;
}

pub fn SetEntriesInAclA(count: u32, entries: ?*const anyopaque, old: ?*const anyopaque, out: ?*?*anyopaque) callconv(cc) u32 {
    return setEntries(count, entries, old, out, false);
}

pub fn SetEntriesInAclW(count: u32, entries: ?*const anyopaque, old: ?*const anyopaque, out: ?*?*anyopaque) callconv(cc) u32 {
    return setEntries(count, entries, old, out, true);
}

// MORE OF THE REGISTRY: A forms, values by subkey, copying a tree

pub fn RegOpenCurrentUser(_: u32, out: ?*HKEY) callconv(cc) LSTATUS {
    (out orelse return INVALID_PARAMETER).* = r.HKEY_CURRENT_USER;
    return SUCCESS;
}

// RRF_RT_* type check as RegGetValueW's; RRF_ZEROONFAILURE
// (0x20000000) clears the buffer when it fails
pub fn RegGetValueA(h: HKEY, sub: ?[*:0]const u8, name: ?[*:0]const u8, flags: u32, kind: ?*u32, out: ?*anyopaque, size: ?*u32) callconv(cc) LSTATUS {
    var k = h;
    var opened = false;
    if (sub) |s| if (s[0] != 0) {
        const st = RegOpenKeyExA(h, s, 0, 0, &k);
        if (st != SUCCESS) return st;
        opened = true;
    };
    defer if (opened) {
        _ = RegCloseKey(k);
    };
    var t: u32 = 0;
    var st = RegQueryValueExA(k, name, null, &t, null, null);
    const expand = st == SUCCESS and t == reg.REG_EXPAND_SZ and flags & RRF_NOEXPAND == 0;
    if (st == SUCCESS) {
        const seen: u32 = if (expand) reg.REG_SZ else t;
        const allowed = flags & 0xFFFF;
        if (allowed != 0xFFFF and (seen >= 16 or allowed & (@as(u32, 1) << @intCast(seen)) == 0)) st = UNSUPPORTED_TYPE;
    }
    if (st == SUCCESS and expand) {
        var raw: [2048]u8 = undefined;
        var raw_len: u32 = raw.len - 1;
        st = RegQueryValueExA(k, name, null, null, &raw, &raw_len);
        if (st == SUCCESS) {
            raw[@min(raw_len, raw.len - 1)] = 0;
            var full: [4096]u8 = undefined;
            const k32 = kernelApi() orelse return OUTOFMEMORY;
            const m = k32.ExpandEnvironmentStringsA(@ptrCast(&raw), &full, full.len);
            if (kind) |p| p.* = reg.REG_SZ;
            const cap = if (size) |sz| sz.* else 0;
            if (size) |sz| sz.* = m;
            if (out) |o| {
                if (m > cap) st = MORE_DATA else @memcpy(@as([*]u8, @ptrCast(o))[0..m], full[0..m]);
            }
        }
    } else if (st == SUCCESS) st = RegQueryValueExA(k, name, null, kind, @ptrCast(out), size);
    if (st != SUCCESS and flags & 0x20000000 != 0) if (out) |o| if (size) |sz| {
        @memset(@as([*]u8, @ptrCast(o))[0..sz.*], 0);
    };
    return st;
}

fn setKeyValue(h: HKEY, sub: ?[*:0]const u16, name: ?[*:0]const u16, kind: u32, data: ?[*]const u8, size: u32) LSTATUS {
    var k = h;
    var made = false;
    if (sub) |s| if (s[0] != 0) {
        const st = RegCreateKeyExW(h, s, 0, null, 0, 0, null, &k, null);
        if (st != SUCCESS) return st;
        made = true;
    };
    defer if (made) {
        _ = RegCloseKey(k);
    };
    return RegSetValueExW(k, name, 0, kind, data, size);
}

pub fn RegSetKeyValueW(h: HKEY, sub: ?[*:0]const u16, name: ?[*:0]const u16, kind: u32, data: ?*const anyopaque, size: u32) callconv(cc) LSTATUS {
    return setKeyValue(h, sub, name, kind, @ptrCast(data), size);
}

pub fn RegSetKeyValueA(h: HKEY, sub: ?[*:0]const u8, name: ?[*:0]const u8, kind: u32, data: ?*const anyopaque, size: u32) callconv(cc) LSTATUS {
    var k = h;
    var made = false;
    if (sub) |s| if (s[0] != 0) {
        const st = RegCreateKeyExA(h, s, 0, null, 0, 0, null, &k, null);
        if (st != SUCCESS) return st;
        made = true;
    };
    defer if (made) {
        _ = RegCloseKey(k);
    };
    return RegSetValueExA(k, name, 0, kind, @ptrCast(data), size);
}

// Every value and subkey of src\sub into dest, recursively
fn copyTree(src: HKEY, dest: HKEY, depth: u32) LSTATUS {
    if (depth > 32) return SUCCESS;
    var i: u32 = 0;
    var name: [260]u16 = undefined;
    var data: [16384]u8 align(2) = undefined;
    while (true) : (i += 1) {
        var nl: u32 = name.len;
        var dl: u32 = data.len;
        var kind: u32 = 0;
        const st = RegEnumValueW(src, i, &name, &nl, null, &kind, &data, &dl);
        if (st == NO_MORE_ITEMS) break;
        if (st != SUCCESS) return st;
        name[nl] = 0;
        const s2 = RegSetValueExW(dest, @ptrCast(&name), 0, kind, &data, dl);
        if (s2 != SUCCESS) return s2;
    }
    i = 0;
    while (true) : (i += 1) {
        var nl: u32 = name.len;
        const st = RegEnumKeyExW(src, i, &name, &nl, null, null, null, null);
        if (st == NO_MORE_ITEMS) break;
        if (st != SUCCESS) return st;
        name[nl] = 0;
        var from: HKEY = 0;
        var to: HKEY = 0;
        if (RegOpenKeyExW(src, @ptrCast(&name), 0, 0, &from) != SUCCESS) continue;
        defer _ = RegCloseKey(from);
        const s2 = RegCreateKeyExW(dest, @ptrCast(&name), 0, null, 0, 0, null, &to, null);
        if (s2 != SUCCESS) return s2;
        defer _ = RegCloseKey(to);
        const s3 = copyTree(from, to, depth + 1);
        if (s3 != SUCCESS) return s3;
    }
    return SUCCESS;
}

pub fn RegCopyTreeW(src: HKEY, sub: ?[*:0]const u16, dest: HKEY) callconv(cc) LSTATUS {
    var k = src;
    var opened = false;
    if (sub) |s| if (s[0] != 0) {
        const st = RegOpenKeyExW(src, s, 0, 0, &k);
        if (st != SUCCESS) return st;
        opened = true;
    };
    defer if (opened) {
        _ = RegCloseKey(k);
    };
    return copyTree(k, dest, 0);
}

pub fn RegCopyTreeA(src: HKEY, sub: ?[*:0]const u8, dest: HKEY) callconv(cc) LSTATUS {
    var k = src;
    var opened = false;
    if (sub) |s| if (s[0] != 0) {
        const st = RegOpenKeyExA(src, s, 0, 0, &k);
        if (st != SUCCESS) return st;
        opened = true;
    };
    defer if (opened) {
        _ = RegCloseKey(k);
    };
    return copyTree(k, dest, 0);
}

// The A form of RegLoadMUIStringW (an indirect string: not resolved)
pub fn RegLoadMUIStringA(h: HKEY, name: ?[*:0]const u8, out: ?[*]u8, out_bytes: u32, got: ?*u32, _: u32, _: ?[*:0]const u8) callconv(cc) LSTATUS {
    var kind: u32 = 0;
    var size: u32 = 0;
    var st = RegQueryValueExA(h, name, null, &kind, null, &size);
    if (st != SUCCESS) return st;
    if (kind != 1 and kind != 2) return UNSUPPORTED_TYPE;
    const tmp = a.alloc(u8, size + 1) catch return OUTOFMEMORY;
    defer a.free(tmp);
    st = RegQueryValueExA(h, name, null, null, tmp.ptr, &size);
    if (st != SUCCESS) return st;
    tmp[size] = 0;
    const text = std.mem.sliceTo(tmp, 0);
    if (text.len > 0 and text[0] == '@') return FILE_NOT_FOUND;
    const need: u32 = @intCast(text.len + 1);
    if (got) |g| g.* = need;
    const o = out orelse return if (out_bytes == 0) MORE_DATA else INVALID_PARAMETER;
    if (out_bytes < need) return MORE_DATA;
    @memcpy(o[0..text.len], text);
    o[text.len] = 0;
    return SUCCESS;
}

// SID BASICS: compared, copied, made in place

pub fn EqualSid(x: ?*anyopaque, y: ?*anyopaque) callconv(cc) i32 {
    if (IsValidSid(x) == 0 or IsValidSid(y) == 0) return fail(ERROR_INVALID_SID);
    const p: [*]const u8 = @ptrCast(x.?);
    const q: [*]const u8 = @ptrCast(y.?);
    const n = GetLengthSid(x);
    setLast(0);
    return @intFromBool(n == GetLengthSid(y) and std.mem.eql(u8, p[0..n], q[0..n]));
}

// All but the last subauthority
pub fn EqualPrefixSid(x: ?*anyopaque, y: ?*anyopaque) callconv(cc) i32 {
    if (IsValidSid(x) == 0 or IsValidSid(y) == 0) return fail(ERROR_INVALID_SID);
    const p: [*]const u8 = @ptrCast(x.?);
    const q: [*]const u8 = @ptrCast(y.?);
    if (p[1] != q[1] or p[1] == 0) return 0;
    const n = 8 + 4 * (@as(usize, p[1]) - 1);
    return @intFromBool(std.mem.eql(u8, p[0..n], q[0..n]));
}

pub fn CopySid(len: u32, dst: ?*anyopaque, src: ?*anyopaque) callconv(cc) i32 {
    if (IsValidSid(src) == 0) return fail(ERROR_INVALID_SID);
    const n = GetLengthSid(src);
    if (len < n) return fail(122); // ERROR_INSUFFICIENT_BUFFER
    @memcpy(@as([*]u8, @ptrCast(dst orelse return fail(87)))[0..n], @as([*]const u8, @ptrCast(src.?))[0..n]);
    return 1;
}

pub fn GetSidLengthRequired(count: u8) callconv(cc) u32 {
    return sidSize(count);
}

// The subauthorities are left for GetSidSubAuthority to set
pub fn InitializeSid(sid: ?*anyopaque, auth: ?*const [6]u8, count: u8) callconv(cc) i32 {
    if (count > 15) return fail(87);
    const p: [*]u8 = @ptrCast(sid orelse return fail(87));
    p[0] = 1;
    p[1] = count;
    @memcpy(p[2..8], auth orelse return fail(87));
    return 1;
}

pub fn GetSidIdentifierAuthority(sid: ?*anyopaque) callconv(cc) ?*[6]u8 {
    const p: [*]u8 = @ptrCast(sid orelse return null);
    return p[2..8];
}

// One of the well-known kinds CreateWellKnownSid makes
pub fn IsWellKnownSid(sid: ?*anyopaque, kind: i32) callconv(cc) i32 {
    var b: [sidSize(2)]u8 align(4) = undefined;
    var n: u32 = b.len;
    if (IsValidSid(sid) == 0 or CreateWellKnownSid(kind, null, &b, &n) == 0) return 0;
    const p: [*]const u8 = @ptrCast(sid.?);
    return @intFromBool(GetLengthSid(sid) == n and std.mem.eql(u8, p[0..n], b[0..n]));
}

// SECURITY DESCRIPTORS BUILT: absolute ones set part by part, made
// self-relative and back; SDDL text both ways (owner, group, DACL and
// SACL with allow, deny and audit entries). Parts are 0 owner,
// 1 group, 2 SACL, 3 DACL in both forms

const SE_DACL_DEFAULTED: u16 = 0x0008;
const SE_SACL_PRESENT: u16 = 0x0010;
const SE_SACL_DEFAULTED: u16 = 0x0020;
const SE_DACL_AUTO_INHERIT_REQ: u16 = 0x0100;
const SE_DACL_AUTO_INHERITED: u16 = 0x0400;
const SE_DACL_PROTECTED: u16 = 0x1000;
// what SetSecurityDescriptorControl may change:
const settable: u16 = 0x0100 | 0x0200 | 0x0400 | 0x0800 | 0x1000 | 0x2000 | 0x4000;
const ERROR_INVALID_SECURITY_DESCR: u32 = 1338;
const SYSTEM_AUDIT_ACE_TYPE: u8 = 2;
const ptr_size = @sizeOf(usize);
const abs_size = std.mem.alignForward(usize, 4, ptr_size) + 4 * ptr_size;

fn controlOf(d: [*]const u8) u16 {
    return std.mem.readInt(u16, d[2..4], .little);
}

fn setControl(d: [*]u8, c: u16) void {
    std.mem.writeInt(u16, d[2..4], c, .little);
}

fn partOf(sd: ?*const anyopaque, i: usize) ?[*]u8 {
    var p: ?*anyopaque = null;
    if (descriptorPart(@constCast(sd), i, &p, null, 0) == 0) return null;
    return @ptrCast(p);
}

// An absolute descriptor's part i set
fn setPart(sd: ?*anyopaque, i: usize, v: ?*anyopaque) i32 {
    const d: [*]u8 = @ptrCast(sd orelse return fail(87));
    if (d[0] != 1 or controlOf(d) & SE_SELF_RELATIVE != 0) return fail(ERROR_INVALID_SECURITY_DESCR);
    const at = std.mem.alignForward(usize, 4, ptr_size) + ptr_size * i;
    std.mem.writeInt(usize, d[at..][0..ptr_size], @intFromPtr(v), .little);
    return 1;
}

fn flagged(d: [*]u8, flag: u16, on: bool) void {
    setControl(d, if (on) controlOf(d) | flag else controlOf(d) & ~flag);
}

pub fn InitializeSecurityDescriptor(sd: ?*anyopaque, revision: u32) callconv(cc) i32 {
    const d: [*]u8 = @ptrCast(sd orelse return fail(87));
    if (revision != 1) return fail(1305); // ERROR_UNKNOWN_REVISION
    @memset(d[0..abs_size], 0);
    d[0] = 1;
    return 1;
}

pub fn SetSecurityDescriptorOwner(sd: ?*anyopaque, owner: ?*anyopaque, defaulted: i32) callconv(cc) i32 {
    if (setPart(sd, 0, owner) == 0) return 0;
    flagged(@ptrCast(sd.?), SE_OWNER_DEFAULTED, defaulted != 0);
    return 1;
}

pub fn SetSecurityDescriptorGroup(sd: ?*anyopaque, group: ?*anyopaque, defaulted: i32) callconv(cc) i32 {
    if (setPart(sd, 1, group) == 0) return 0;
    flagged(@ptrCast(sd.?), SE_GROUP_DEFAULTED, defaulted != 0);
    return 1;
}

pub fn SetSecurityDescriptorDacl(sd: ?*anyopaque, present: i32, dacl: ?*anyopaque, defaulted: i32) callconv(cc) i32 {
    if (setPart(sd, 3, if (present != 0) dacl else null) == 0) return 0;
    const d: [*]u8 = @ptrCast(sd.?);
    flagged(d, SE_DACL_PRESENT, present != 0);
    flagged(d, SE_DACL_DEFAULTED, present != 0 and defaulted != 0);
    return 1;
}

pub fn SetSecurityDescriptorSacl(sd: ?*anyopaque, present: i32, sacl: ?*anyopaque, defaulted: i32) callconv(cc) i32 {
    if (setPart(sd, 2, if (present != 0) sacl else null) == 0) return 0;
    const d: [*]u8 = @ptrCast(sd.?);
    flagged(d, SE_SACL_PRESENT, present != 0);
    flagged(d, SE_SACL_DEFAULTED, present != 0 and defaulted != 0);
    return 1;
}

fn getList(sd: ?*anyopaque, i: usize, flag: u16, dflag: u16, present: ?*i32, out: ?*?*anyopaque, defaulted: ?*i32) i32 {
    const d: [*]u8 = @ptrCast(sd orelse return fail(87));
    const c = controlOf(d);
    const p = present orelse return fail(87);
    p.* = @intFromBool(c & flag != 0);
    if (c & flag == 0) return 1;
    (out orelse return fail(87)).* = partOf(sd, i);
    if (defaulted) |x| x.* = @intFromBool(c & dflag != 0);
    return 1;
}

pub fn GetSecurityDescriptorDacl(sd: ?*anyopaque, present: ?*i32, out: ?*?*anyopaque, defaulted: ?*i32) callconv(cc) i32 {
    return getList(sd, 3, SE_DACL_PRESENT, SE_DACL_DEFAULTED, present, out, defaulted);
}

pub fn GetSecurityDescriptorSacl(sd: ?*anyopaque, present: ?*i32, out: ?*?*anyopaque, defaulted: ?*i32) callconv(cc) i32 {
    return getList(sd, 2, SE_SACL_PRESENT, SE_SACL_DEFAULTED, present, out, defaulted);
}

pub fn GetSecurityDescriptorControl(sd: ?*anyopaque, control: ?*u16, revision: ?*u32) callconv(cc) i32 {
    const d: [*]u8 = @ptrCast(sd orelse return fail(87));
    (control orelse return fail(87)).* = controlOf(d);
    (revision orelse return fail(87)).* = d[0];
    return 1;
}

pub fn SetSecurityDescriptorControl(sd: ?*anyopaque, mask: u16, bits: u16) callconv(cc) i32 {
    const d: [*]u8 = @ptrCast(sd orelse return fail(87));
    if (mask & ~settable != 0) return fail(87);
    setControl(d, (controlOf(d) & ~mask) | (bits & mask));
    return 1;
}

fn aclSize(acl: ?[*]const u8) usize {
    const p = acl orelse return 0;
    return std.mem.readInt(u16, p[2..4], .little);
}

fn sidLen(sid: ?[*]const u8) usize {
    return if (sid) |s| GetLengthSid(s) else 0;
}

// Bytes of the self-relative form of these parts
fn relSize(parts: [4]?[*]u8) usize {
    return SECURITY_DESCRIPTOR_SIZE + sidLen(parts[0]) + sidLen(parts[1]) + aclSize(parts[2]) + aclSize(parts[3]);
}

fn partsOf(sd: ?*anyopaque) [4]?[*]u8 {
    return .{ partOf(sd, 0), partOf(sd, 1), partOf(sd, 2), partOf(sd, 3) };
}

// The self-relative form into out (relSize bytes)
fn writeRel(out: [*]u8, control: u16, parts: [4]?[*]u8) void {
    @memset(out[0..SECURITY_DESCRIPTOR_SIZE], 0);
    out[0] = 1;
    setControl(out, control | SE_SELF_RELATIVE);
    var at: usize = SECURITY_DESCRIPTOR_SIZE;
    for (parts, 0..) |p, i| {
        const src = p orelse continue;
        const n = if (i < 2) sidLen(src) else aclSize(src);
        @memcpy(out[at .. at + n], src[0..n]);
        std.mem.writeInt(u32, out[4 + 4 * i ..][0..4], @intCast(at), .little);
        at += n;
    }
}

pub fn GetSecurityDescriptorLength(sd: ?*anyopaque) callconv(cc) u32 {
    const d: [*]u8 = @ptrCast(sd orelse return 0);
    const parts = partsOf(sd);
    if (controlOf(d) & SE_SELF_RELATIVE != 0) return @intCast(relSize(parts));
    return @intCast(abs_size + sidLen(parts[0]) + sidLen(parts[1]) + aclSize(parts[2]) + aclSize(parts[3]));
}

pub fn IsValidSecurityDescriptor(sd: ?*anyopaque) callconv(cc) i32 {
    const d: [*]u8 = @ptrCast(sd orelse return fail(87));
    if (d[0] != 1) return fail(ERROR_INVALID_SECURITY_DESCR);
    const parts = partsOf(sd);
    for (parts[0..2]) |p| if (p) |s| {
        if (IsValidSid(s) == 0) return fail(ERROR_INVALID_SECURITY_DESCR);
    };
    for (parts[2..4]) |p| if (p) |l| {
        if (aclEnd(l) == null) return fail(ERROR_INVALID_SECURITY_DESCR);
    };
    return 1;
}

pub fn MakeSelfRelativeSD(abs: ?*anyopaque, rel: ?*anyopaque, len: ?*u32) callconv(cc) i32 {
    const d: [*]u8 = @ptrCast(abs orelse return fail(87));
    const l = len orelse return fail(87);
    if (controlOf(d) & SE_SELF_RELATIVE != 0) return fail(ERROR_INVALID_SECURITY_DESCR);
    const parts = partsOf(abs);
    const need = relSize(parts);
    if (rel == null or l.* < need) {
        l.* = @intCast(need);
        return fail(122); // ERROR_INSUFFICIENT_BUFFER
    }
    writeRel(@ptrCast(rel.?), controlOf(d), parts);
    return 1;
}

// Each part into its own buffer; sizes too small: all sizes out
pub fn MakeAbsoluteSD(rel: ?*anyopaque, abs: ?*anyopaque, abs_len: ?*u32, dacl: ?*anyopaque, dacl_len: ?*u32, sacl: ?*anyopaque, sacl_len: ?*u32, owner: ?*anyopaque, owner_len: ?*u32, group: ?*anyopaque, group_len: ?*u32) callconv(cc) i32 {
    const d: [*]u8 = @ptrCast(rel orelse return fail(87));
    if (controlOf(d) & SE_SELF_RELATIVE == 0) return fail(ERROR_INVALID_SECURITY_DESCR);
    const parts = partsOf(rel);
    const needs = [_]usize{ abs_size, aclSize(parts[3]), aclSize(parts[2]), sidLen(parts[0]), sidLen(parts[1]) };
    const lens = [_]?*u32{ abs_len, dacl_len, sacl_len, owner_len, group_len };
    const bufs = [_]?*anyopaque{ abs, dacl, sacl, owner, group };
    var short = false;
    for (needs, lens, bufs) |n, l, b| {
        const x = l orelse return fail(87);
        if (x.* < n or (n > 0 and b == null)) short = true;
    }
    if (short) {
        for (needs, lens) |n, l| l.?.* = @intCast(n);
        return fail(122);
    }
    const out: [*]u8 = @ptrCast(abs.?);
    @memset(out[0..abs_size], 0);
    out[0] = 1;
    setControl(out, controlOf(d) & ~SE_SELF_RELATIVE);
    // in the buffers' order: DACL, SACL, owner, group:
    const order = [_]usize{ 3, 2, 0, 1 };
    for (order, bufs[1..], needs[1..]) |i, b, n| {
        const src = parts[i] orelse continue;
        const dst: [*]u8 = @ptrCast(b.?);
        @memcpy(dst[0..n], src[0..n]);
        _ = setPart(abs, i, dst);
    }
    return 1;
}

// SDDL

const Right = struct { code: []const u8, mask: u32 };
// whole names first (written back when the mask is one), then bits
const rights = [_]Right{
    .{ .code = "GA", .mask = 0x10000000 }, .{ .code = "GR", .mask = 0x80000000 },
    .{ .code = "GW", .mask = 0x40000000 }, .{ .code = "GX", .mask = 0x20000000 },
    .{ .code = "FA", .mask = 0x1F01FF },   .{ .code = "FR", .mask = 0x120089 },
    .{ .code = "FW", .mask = 0x120116 },   .{ .code = "FX", .mask = 0x1200A0 },
    .{ .code = "KA", .mask = 0xF003F },    .{ .code = "KR", .mask = 0x20019 },
    .{ .code = "KW", .mask = 0x20006 },    .{ .code = "KX", .mask = 0x20019 },
    .{ .code = "RC", .mask = 0x20000 },    .{ .code = "SD", .mask = 0x10000 },
    .{ .code = "WD", .mask = 0x40000 },    .{ .code = "WO", .mask = 0x80000 },
    .{ .code = "CC", .mask = 0x1 },        .{ .code = "DC", .mask = 0x2 },
    .{ .code = "LC", .mask = 0x4 },        .{ .code = "SW", .mask = 0x8 },
    .{ .code = "RP", .mask = 0x10 },       .{ .code = "WP", .mask = 0x20 },
    .{ .code = "DT", .mask = 0x40 },       .{ .code = "LO", .mask = 0x80 },
    .{ .code = "CR", .mask = 0x100 },
};
const single_bits = 12; // rights[12..]: one right each, and the four generic ones

const AceFlag = struct { code: []const u8, flag: u8 };
const ace_flags = [_]AceFlag{
    .{ .code = "OI", .flag = 0x1 },  .{ .code = "CI", .flag = 0x2 },
    .{ .code = "NP", .flag = 0x4 },  .{ .code = "IO", .flag = 0x8 },
    .{ .code = "ID", .flag = 0x10 }, .{ .code = "SA", .flag = 0x40 },
    .{ .code = "FA", .flag = 0x80 },
};

fn parseRights(t: []const u8) ?u32 {
    if (std.ascii.startsWithIgnoreCase(t, "0x")) return std.fmt.parseInt(u32, t[2..], 16) catch null;
    if (t.len > 0 and std.ascii.isDigit(t[0])) return std.fmt.parseInt(u32, t, 10) catch null;
    if (t.len % 2 != 0) return null;
    var m: u32 = 0;
    var i: usize = 0;
    while (i < t.len) : (i += 2) {
        const right = for (rights) |x| {
            if (std.ascii.eqlIgnoreCase(x.code, t[i .. i + 2])) break x;
        } else return null;
        m |= right.mask;
    }
    return m;
}

const Ace = struct { kind: u8, flags: u8, mask: u32, sid: [*]u8 };

fn freeLocal(p: ?[*]u8) void {
    const k = kernel orelse return;
    if (p) |x| _ = k.LocalFree(@intFromPtr(x));
}

// "(A;OICI;GA;;;SY)": one entry, its SID LocalAlloc'd
fn parseAce(t: []const u8, audit: bool) ?Ace {
    var f = std.mem.splitScalar(u8, t, ';');
    const kind_t = f.next() orelse return null;
    const kind: u8 = if (!audit and std.ascii.eqlIgnoreCase(kind_t, "A"))
        ACCESS_ALLOWED_ACE_TYPE
    else if (!audit and std.ascii.eqlIgnoreCase(kind_t, "D"))
        ACCESS_DENIED_ACE_TYPE
    else if (audit and std.ascii.eqlIgnoreCase(kind_t, "AU"))
        SYSTEM_AUDIT_ACE_TYPE
    else
        return null;
    const flags_t = f.next() orelse return null;
    var flags: u8 = 0;
    var i: usize = 0;
    while (i + 2 <= flags_t.len) : (i += 2) {
        const x = for (ace_flags) |y| {
            if (std.ascii.eqlIgnoreCase(y.code, flags_t[i .. i + 2])) break y;
        } else return null;
        flags |= x.flag;
    }
    if (i != flags_t.len) return null;
    const mask = parseRights(f.next() orelse return null) orelse return null;
    // object and inherited-object GUIDs, empty only:
    if ((f.next() orelse return null).len != 0) return null;
    if ((f.next() orelse return null).len != 0) return null;
    const sid = parseSid(f.next() orelse return null) orelse return null;
    if (f.next() != null) {
        freeLocal(sid);
        return null;
    }
    return .{ .kind = kind, .flags = flags, .mask = mask, .sid = sid };
}

// A list's flags and entries ("PAI(A;;GA;;;SY)..."), built in
// a LocalAlloc'd ACL; null list: "NO_ACCESS_CONTROL"
const ListText = struct { control: u16, acl: ?[*]u8 };

fn parseList(t: []const u8, audit: bool) ?ListText {
    var c: u16 = 0;
    var i: usize = 0;
    if (std.ascii.startsWithIgnoreCase(t, "NO_ACCESS_CONTROL")) {
        if (t.len != 17) return null;
        return .{ .control = 0, .acl = null };
    }
    while (i < t.len and t[i] != '(') {
        if (t[i] == 'P' or t[i] == 'p') {
            c |= if (audit) 0x2000 else SE_DACL_PROTECTED;
            i += 1;
        } else if (i + 2 <= t.len and std.ascii.eqlIgnoreCase(t[i .. i + 2], "AI")) {
            c |= if (audit) 0x0800 else SE_DACL_AUTO_INHERITED;
            i += 2;
        } else if (i + 2 <= t.len and std.ascii.eqlIgnoreCase(t[i .. i + 2], "AR")) {
            c |= if (audit) 0x0200 else SE_DACL_AUTO_INHERIT_REQ;
            i += 2;
        } else return null;
    }
    var aces: [64]Ace = undefined;
    var n: usize = 0;
    defer for (aces[0..n]) |x| freeLocal(x.sid);
    var size: usize = @sizeOf(AclHeader);
    while (i < t.len) {
        if (t[i] != '(' or n == aces.len) return null;
        const end = std.mem.indexOfScalarPos(u8, t, i, ')') orelse return null;
        aces[n] = parseAce(t[i + 1 .. end], audit) orelse return null;
        size += @sizeOf(AceHeader) + 4 + GetLengthSid(aces[n].sid);
        n += 1;
        i = end + 1;
    }
    const acl = localAlloc(size) orelse return null;
    _ = InitializeAcl(acl, @intCast((size + 3) & ~@as(usize, 3)), 2);
    for (aces[0..n]) |x| _ = addAce(acl, 2, x.flags, x.mask, x.sid, x.kind);
    return .{ .control = c, .acl = acl };
}

// Where the section starting at i ends: the next "O:", "G:", "D:" or
// "S:" outside an entry
fn sectionEnd(t: []const u8, i: usize) usize {
    var depth: usize = 0;
    var j = i;
    while (j < t.len) : (j += 1) {
        switch (t[j]) {
            '(' => depth += 1,
            ')' => depth -|= 1,
            'O', 'G', 'D', 'S' => if (depth == 0 and j + 1 < t.len and t[j + 1] == ':') return j,
            else => {},
        }
    }
    return t.len;
}

// The text into a self-relative descriptor (LocalAlloc'd) and its size
fn parseSddl(t: []const u8, size: ?*u32) ?*anyopaque {
    var parts: [4]?[*]u8 = .{ null, null, null, null };
    defer for (parts) |p| freeLocal(p);
    var control: u16 = 0;
    var i: usize = 0;
    while (i < t.len) {
        if (t[i] == ' ') {
            i += 1;
            continue;
        }
        if (i + 2 > t.len or t[i + 1] != ':') return null;
        const end = sectionEnd(t, i + 2);
        const v = std.mem.trim(u8, t[i + 2 .. end], " ");
        switch (std.ascii.toUpper(t[i])) {
            'O' => parts[0] = parseSid(v) orelse return null,
            'G' => parts[1] = parseSid(v) orelse return null,
            'D' => {
                const l = parseList(v, false) orelse return null;
                parts[3] = l.acl;
                control |= l.control | SE_DACL_PRESENT;
            },
            'S' => {
                const l = parseList(v, true) orelse return null;
                parts[2] = l.acl;
                control |= l.control | SE_SACL_PRESENT;
            },
            else => return null,
        }
        i = end;
    }
    const need = relSize(parts);
    const out = localAlloc(need) orelse return null;
    writeRel(out, control, parts);
    if (size) |s| s.* = @intCast(need);
    return out;
}

pub fn ConvertStringSecurityDescriptorToSecurityDescriptorA(text: ?[*:0]const u8, revision: u32, out: ?*?*anyopaque, size: ?*u32) callconv(cc) i32 {
    const o = out orelse return fail(87);
    if (revision != 1) return fail(1305);
    o.* = parseSddl(std.mem.span(text orelse return fail(87)), size) orelse return fail(1336);
    return 1;
}

pub fn ConvertStringSecurityDescriptorToSecurityDescriptorW(text: ?[*:0]const u16, revision: u32, out: ?*?*anyopaque, size: ?*u32) callconv(cc) i32 {
    const o = out orelse return fail(87);
    if (revision != 1) return fail(1305);
    const span = std.mem.span(text orelse return fail(87));
    const buf = a.alloc(u8, span.len * 3 + 1) catch return fail(8);
    defer a.free(buf);
    const t = zdos.win32.fromWide(span.ptr, @intCast(span.len), buf);
    o.* = parseSddl(t, size) orelse return fail(1336); // ERROR_INVALID_ACL
    return 1;
}

// THE TEXT OF A DESCRIPTOR: aliases for the SIDs SDDL names, rights
// by name where they make the mask up, else hexadecimal

fn writeSid(o: anytype, sid: [*]const u8) !void {
    var b: [128]u8 = undefined;
    const t = sidText(@constCast(sid), &b) orelse return error.Bad;
    for (sddl_aliases) |x| if (std.mem.eql(u8, x.text, t)) return o.writeAll(x.name);
    try o.writeAll(t);
}

fn writeRights(o: anytype, mask: u32) !void {
    for (rights[0..12]) |x| if (x.mask == mask) return o.writeAll(x.code);
    var left = mask;
    for (rights[0..4] ++ rights[single_bits..]) |x| {
        if (left & x.mask == x.mask) left &= ~x.mask;
    }
    if (left != 0 or mask == 0) return o.print("0x{x}", .{mask});
    for (rights[0..4] ++ rights[single_bits..]) |x| if (mask & x.mask == x.mask) try o.writeAll(x.code);
}

fn writeList(o: anytype, acl: ?[*]const u8, control: u16, sacl: bool) !void {
    const l = acl orelse return o.writeAll("NO_ACCESS_CONTROL");
    if (control & (if (sacl) @as(u16, 0x2000) else SE_DACL_PROTECTED) != 0) try o.writeAll("P");
    if (control & (if (sacl) @as(u16, 0x0200) else SE_DACL_AUTO_INHERIT_REQ) != 0) try o.writeAll("AR");
    if (control & (if (sacl) @as(u16, 0x0800) else SE_DACL_AUTO_INHERITED) != 0) try o.writeAll("AI");
    const h: *align(1) const AclHeader = @ptrCast(l);
    var at: usize = @sizeOf(AclHeader);
    for (0..h.count) |_| {
        const e: *align(1) const AceHeader = @ptrCast(l + at);
        const kind = switch (e.kind) {
            ACCESS_ALLOWED_ACE_TYPE => "A",
            ACCESS_DENIED_ACE_TYPE => "D",
            SYSTEM_AUDIT_ACE_TYPE => "AU",
            else => return error.Bad,
        };
        try o.print("({s};", .{kind});
        for (ace_flags) |f| if (e.flags & f.flag != 0) try o.writeAll(f.code);
        try o.writeAll(";");
        try writeRights(o, std.mem.readInt(u32, (l + at + 4)[0..4], .little));
        try o.writeAll(";;;");
        try writeSid(o, l + at + 8);
        try o.writeAll(")");
        at += e.size;
    }
}

const OWNER_SECURITY_INFORMATION = 1;
const GROUP_SECURITY_INFORMATION = 2;
const DACL_SECURITY_INFORMATION = 4;
const SACL_SECURITY_INFORMATION = 8;

fn sddlOf(sd: ?*anyopaque, info: u32, buf: []u8) ?[]const u8 {
    const d: [*]u8 = @ptrCast(sd orelse return null);
    const c = controlOf(d);
    const parts = partsOf(sd);
    var s = std.io.fixedBufferStream(buf);
    const o = s.writer();
    if (info & OWNER_SECURITY_INFORMATION != 0) if (parts[0]) |p| {
        o.writeAll("O:") catch return null;
        writeSid(o, p) catch return null;
    };
    if (info & GROUP_SECURITY_INFORMATION != 0) if (parts[1]) |p| {
        o.writeAll("G:") catch return null;
        writeSid(o, p) catch return null;
    };
    if (info & DACL_SECURITY_INFORMATION != 0 and c & SE_DACL_PRESENT != 0) {
        o.writeAll("D:") catch return null;
        writeList(o, parts[3], c, false) catch return null;
    }
    if (info & SACL_SECURITY_INFORMATION != 0 and c & SE_SACL_PRESENT != 0) {
        o.writeAll("S:") catch return null;
        writeList(o, parts[2], c, true) catch return null;
    }
    return s.getWritten();
}

// The text LocalAlloc'd; len: its characters with the terminator
pub fn ConvertSecurityDescriptorToStringSecurityDescriptorA(sd: ?*anyopaque, revision: u32, info: u32, out: ?*?[*:0]u8, len: ?*u32) callconv(cc) i32 {
    const o = out orelse return fail(87);
    if (revision != 1) return fail(1305);
    var b: [4096]u8 = undefined;
    const t = sddlOf(sd, info, &b) orelse return fail(ERROR_INVALID_SECURITY_DESCR);
    const m = localAlloc(t.len + 1) orelse return fail(8);
    @memcpy(m[0..t.len], t);
    m[t.len] = 0;
    o.* = @ptrCast(m);
    if (len) |l| l.* = @intCast(t.len + 1);
    return 1;
}

pub fn ConvertSecurityDescriptorToStringSecurityDescriptorW(sd: ?*anyopaque, revision: u32, info: u32, out: ?*?[*:0]u16, len: ?*u32) callconv(cc) i32 {
    const o = out orelse return fail(87);
    if (revision != 1) return fail(1305);
    var b: [4096]u8 = undefined;
    const t = sddlOf(sd, info, &b) orelse return fail(ERROR_INVALID_SECURITY_DESCR);
    const m: [*]u16 = @ptrCast(@alignCast(localAlloc(2 * (t.len + 1)) orelse return fail(8)));
    for (t, 0..) |c, i| m[i] = c;
    m[t.len] = 0;
    o.* = @ptrCast(m);
    if (len) |l| l.* = @intCast(t.len + 1);
    return 1;
}

// THE DEFAULT VALUE (Windows 3.1's calls): a key's unnamed REG_SZ;
// a key without one reads as an empty string

fn queryDefault(h: HKEY, sub: HKEY, out: ?[*]u8, size: ?*i32, ansi: bool) LSTATUS {
    defer if (sub != h) {
        _ = RegCloseKey(sub);
    };
    var n: u32 = if (size) |s| @intCast(@max(s.*, 0)) else 0;
    var kind: u32 = 0;
    const st = queryValue(sub, "", &kind, out, if (size != null) &n else null, ansi);
    const unit: u32 = if (ansi) 1 else 2;
    if (st == FILE_NOT_FOUND) {
        if (size) |s| {
            if (out) |o| if (s.* >= unit) @memset(o[0..unit], 0);
            s.* = @intCast(unit);
        }
        return SUCCESS;
    }
    if (size) |s| s.* = @intCast(n);
    return st;
}

pub fn RegQueryValueA(h: HKEY, sub: ?[*:0]const u8, out: ?[*]u8, size: ?*i32) callconv(cc) LSTATUS {
    var k = h;
    if (sub) |s| if (s[0] != 0) {
        const st = RegOpenKeyExA(h, s, 0, 0x20019, &k); // KEY_READ
        if (st != SUCCESS) return st;
    };
    return queryDefault(h, k, out, size, true);
}

pub fn RegQueryValueW(h: HKEY, sub: ?[*:0]const u16, out: ?[*]u8, size: ?*i32) callconv(cc) LSTATUS {
    var k = h;
    if (sub) |s| if (s[0] != 0) {
        const st = RegOpenKeyExW(h, s, 0, 0x20019, &k);
        if (st != SUCCESS) return st;
    };
    return queryDefault(h, k, out, size, false);
}

// REG_SZ only; the length given is ignored, as Windows does
pub fn RegSetValueA(h: HKEY, sub: ?[*:0]const u8, kind: u32, data: ?[*:0]const u8, _: u32) callconv(cc) LSTATUS {
    if (kind != reg.REG_SZ) return INVALID_PARAMETER;
    const d = data orelse return INVALID_PARAMETER;
    var k = h;
    if (sub) |s| if (s[0] != 0) {
        const st = RegCreateKeyA(h, s, &k);
        if (st != SUCCESS) return st;
    };
    defer if (k != h) {
        _ = RegCloseKey(k);
    };
    return RegSetValueExA(k, null, 0, reg.REG_SZ, @ptrCast(d), @intCast(std.mem.len(d) + 1));
}

pub fn RegSetValueW(h: HKEY, sub: ?[*:0]const u16, kind: u32, data: ?[*:0]const u16, _: u32) callconv(cc) LSTATUS {
    if (kind != reg.REG_SZ) return INVALID_PARAMETER;
    const d = data orelse return INVALID_PARAMETER;
    var k = h;
    if (sub) |s| if (s[0] != 0) {
        const st = RegCreateKeyW(h, s, &k);
        if (st != SUCCESS) return st;
    };
    defer if (k != h) {
        _ = RegCloseKey(k);
    };
    return RegSetValueExW(k, null, 0, reg.REG_SZ, @ptrCast(d), @intCast(2 * (std.mem.len(d) + 1)));
}

// FOR THE OTHER PARTS: KERNEL's table; a descriptor as a file's

pub fn kernelTable() ?*const zdos.kernel_api.Api {
    if (kernel == null) kernel = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return null;
    return kernel;
}

// Self-relative, a NULL DACL (everyone), as GetFileSecurityW's
pub fn openDescriptor(out: ?[*]u8, size: u32, need: ?*u32) i32 {
    if (need) |p| p.* = SECURITY_DESCRIPTOR_SIZE;
    const d = out orelse return fail(122);
    if (size < SECURITY_DESCRIPTOR_SIZE) return fail(122); // ERROR_INSUFFICIENT_BUFFER
    @memset(d[0..SECURITY_DESCRIPTOR_SIZE], 0);
    d[0] = 1; // SECURITY_DESCRIPTOR_REVISION
    std.mem.writeInt(u16, d[2..4], SE_SELF_RELATIVE | SE_DACL_PRESENT, .little);
    return 1;
}

// MORE OF SECURITY: ANSI files, kernel objects (handles: no
// descriptors kept, a set one accepted)

pub fn GetFileSecurityA(name: ?[*:0]const u8, _: u32, out: ?*anyopaque, size: u32, need: ?*u32) callconv(cc) i32 {
    _ = zdos.stat(spanA(name)) catch return fail(2);
    return openDescriptor(@ptrCast(out), size, need);
}

pub fn SetFileSecurityA(_: ?[*:0]const u8, _: u32, _: ?*anyopaque) callconv(cc) i32 {
    return fail(50); // ERROR_NOT_SUPPORTED
}

pub fn GetKernelObjectSecurity(h: usize, _: u32, out: ?*anyopaque, size: u32, need: ?*u32) callconv(cc) i32 {
    if (h == 0) return fail(6);
    return openDescriptor(@ptrCast(out), size, need);
}

pub fn SetKernelObjectSecurity(h: usize, _: u32, _: ?*anyopaque) callconv(cc) i32 {
    return if (h == 0) fail(6) else 1;
}

// Entries (whole ACEs, len bytes) put in at index (MAXDWORD: the end)
pub fn AddAce(acl: ?*anyopaque, revision: u32, index: u32, list: ?*const anyopaque, len: u32) callconv(cc) i32 {
    const p = acl orelse return fail(87);
    const src: [*]const u8 = @ptrCast(list orelse return fail(87));
    const end = aclEnd(p) orelse return fail(ERROR_INVALID_ACL);
    const h: *align(1) AclHeader = @ptrCast(p);
    if (end + len > h.size) return fail(ERROR_ALLOTTED_SPACE_EXCEEDED);
    // the entries in the list and where index falls:
    var n: u16 = 0;
    var at: usize = 0;
    while (at + @sizeOf(AceHeader) <= len) : (n += 1) {
        const e: *align(1) const AceHeader = @ptrCast(src + at);
        if (e.size < @sizeOf(AceHeader)) return fail(ERROR_INVALID_ACL);
        at += e.size;
    }
    if (at != len) return fail(ERROR_INVALID_ACL);
    const b: [*]u8 = @ptrCast(p);
    var place: usize = @sizeOf(AclHeader);
    var i: u32 = 0;
    while (i < index and i < h.count) : (i += 1) {
        const e: *align(1) const AceHeader = @ptrCast(b + place);
        place += e.size;
    }
    std.mem.copyBackwards(u8, b[place + len .. end + len], b[place..end]);
    @memcpy(b[place .. place + len], src[0..len]);
    h.count += n;
    if (revision > h.revision and revision <= 4) h.revision = @intCast(revision);
    return 1;
}

pub fn DeleteAce(acl: ?*anyopaque, index: u32) callconv(cc) i32 {
    const p = acl orelse return fail(87);
    const end = aclEnd(p) orelse return fail(ERROR_INVALID_ACL);
    const h: *align(1) AclHeader = @ptrCast(p);
    if (index >= h.count) return fail(87);
    const b: [*]u8 = @ptrCast(p);
    var place: usize = @sizeOf(AclHeader);
    for (0..index) |_| {
        const e: *align(1) const AceHeader = @ptrCast(b + place);
        place += e.size;
    }
    const e: *align(1) const AceHeader = @ptrCast(b + place);
    const size = e.size;
    std.mem.copyForwards(u8, b[place .. end - size], b[place + size .. end]);
    h.count -= 1;
    return 1;
}

// TRUSTEE_W: no multiple trustee, TRUSTEE_IS_SID, type unknown, the SID
pub fn BuildTrusteeWithSidW(t: ?*anyopaque, sid: ?*anyopaque) callconv(cc) void {
    const p: [*]u8 = @ptrCast(t orelse return);
    const w = @sizeOf(usize);
    @memset(p[0 .. w + 12], 0);
    const s = @intFromPtr(sid);
    @memcpy(p[std.mem.alignForward(usize, w + 12, w)..][0..w], std.mem.asBytes(&s));
}

pub fn BuildTrusteeWithSidA(t: ?*anyopaque, sid: ?*anyopaque) callconv(cc) void {
    BuildTrusteeWithSidW(t, sid);
}

// The rights a list grants a SID trustee (and Everyone's): allowed
// entries' masks, less denied ones met first; no list: all
pub fn GetEffectiveRightsFromAclW(acl: ?*anyopaque, t: ?*const anyopaque, out: ?*u32) callconv(cc) u32 {
    const o = out orelse return 87;
    const p = acl orelse {
        o.* = 0x1F01FF; // FILE_ALL_ACCESS, as Windows says of no DACL
        return 0;
    };
    _ = aclEnd(p) orelse return ERROR_INVALID_ACL;
    const w = @sizeOf(usize);
    const tb: [*]const u8 = @ptrCast(t orelse return 87);
    const form = std.mem.readInt(u32, tb[w + 4 ..][0..4], .little);
    var ptr: usize = undefined;
    @memcpy(std.mem.asBytes(&ptr), tb[std.mem.alignForward(usize, w + 12, w)..][0..w]);
    const sid: ?[*]const u8 = if (form == 0 and ptr != 0) @ptrFromInt(ptr) else null;
    const everyone = [_]u8{ 1, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0 };
    const h: *align(1) const AclHeader = @ptrCast(p);
    const b: [*]const u8 = @ptrCast(p);
    var at: usize = @sizeOf(AclHeader);
    var granted: u32 = 0;
    var denied: u32 = 0;
    for (0..h.count) |_| {
        const e: *align(1) const AceHeader = @ptrCast(b + at);
        defer at += e.size;
        if (e.kind > 1 or e.size < 16) continue;
        const es = b + at + 8;
        const el = GetLengthSid(es);
        const mine = std.mem.eql(u8, es[0..el], &everyone) or
            (sid != null and GetLengthSid(sid.?) == el and std.mem.eql(u8, es[0..el], sid.?[0..el]));
        if (!mine) continue;
        const mask = std.mem.readInt(u32, (b + at + 4)[0..4], .little);
        if (e.kind == ACCESS_DENIED_ACE_TYPE) denied |= mask & ~granted else granted |= mask & ~denied;
    }
    o.* = granted;
    return 0;
}

// No file is encrypted here: decrypted already
pub fn DecryptFileW(name: ?[*:0]const u16, _: u32) callconv(cc) i32 {
    var b: [600]u8 = undefined;
    _ = zdos.stat(narrow(name, &b)) catch return fail(2);
    return 1;
}

pub fn LookupPrivilegeNameW(_: ?[*:0]const u16, luid: ?*const anyopaque, out: ?[*]u16, len: ?*u32) callconv(cc) i32 {
    const l: *align(1) const r.LUID = @ptrCast(luid orelse return fail(87));
    const cap = len orelse return fail(87);
    if (l.HighPart != 0 or l.LowPart < 2 or l.LowPart - 2 >= privileges.len) return fail(1313);
    const name = privileges[l.LowPart - 2];
    if (out == null or cap.* <= name.len) {
        cap.* = @intCast(name.len + 1);
        return fail(122);
    }
    for (name, 0..) |c, i| out.?[i] = c;
    out.?[name.len] = 0;
    cap.* = @intCast(name.len);
    return 1;
}

pub fn LookupPrivilegeNameA(_: ?[*:0]const u8, luid: ?*const anyopaque, out: ?[*]u8, len: ?*u32) callconv(cc) i32 {
    const l: *align(1) const r.LUID = @ptrCast(luid orelse return fail(87));
    const cap = len orelse return fail(87);
    if (l.HighPart != 0 or l.LowPart < 2 or l.LowPart - 2 >= privileges.len) return fail(1313);
    const name = privileges[l.LowPart - 2];
    if (out == null or cap.* <= name.len) {
        cap.* = @intCast(name.len + 1);
        return fail(122);
    }
    @memcpy(out.?[0..name.len], name);
    out.?[name.len] = 0;
    cap.* = @intCast(name.len);
    return 1;
}

// TOKENS: the one token; impersonating is being who the program is
// already (one user per program)

pub fn DuplicateTokenEx(_: usize, _: u32, _: ?*anyopaque, _: i32, _: i32, out: ?*usize) callconv(cc) i32 {
    (out orelse return fail(87)).* = token;
    return 1;
}

pub fn RevertToSelf() callconv(cc) i32 {
    return 1;
}

pub fn ImpersonateLoggedOnUser(h: usize) callconv(cc) i32 {
    return if (h == token) 1 else fail(6);
}

pub fn ImpersonateSelf(_: i32) callconv(cc) i32 {
    return 1;
}

pub fn ImpersonateNamedPipeClient(h: usize) callconv(cc) i32 {
    return if (h == 0) fail(6) else 1;
}

pub fn SetThreadToken(_: ?*usize, h: usize) callconv(cc) i32 {
    return if (h == 0 or h == token) 1 else fail(6);
}

// Accepted, nothing of the token changes
pub fn SetTokenInformation(h: usize, _: i32, _: ?*anyopaque, _: u32) callconv(cc) i32 {
    return if (h == token) 1 else fail(6);
}

pub fn CreateRestrictedToken(h: usize, _: u32, _: u32, _: ?*anyopaque, _: u32, _: ?*anyopaque, _: u32, _: ?*anyopaque, out: ?*usize) callconv(cc) i32 {
    if (h != token) return fail(6);
    (out orelse return fail(87)).* = token;
    return 1;
}

pub fn IsTokenRestricted(_: usize) callconv(cc) i32 {
    setLast(0);
    return 0;
}

// The token is the program's own: KERNEL's CreateProcess
pub fn CreateProcessAsUserW(_: usize, app: ?[*:0]const u16, line: ?[*]u16, psa: ?*const anyopaque, tsa: ?*const anyopaque, inherit: i32, flags: u32, env: ?*anyopaque, dir: ?[*:0]const u16, si: ?*const anyopaque, pi: ?*anyopaque) callconv(cc) i32 {
    const k = kernelTable() orelse return fail(2);
    return k.CreateProcessW(app, line, @ptrCast(@alignCast(psa)), @ptrCast(@alignCast(tsa)), inherit, flags, env, dir, @ptrCast(@alignCast(si orelse return fail(87))), @ptrCast(@alignCast(pi orelse return fail(87))));
}

pub fn CreateProcessAsUserA(_: usize, app: ?[*:0]const u8, line: ?[*]u8, psa: ?*const anyopaque, tsa: ?*const anyopaque, inherit: i32, flags: u32, env: ?*anyopaque, dir: ?[*:0]const u8, si: ?*const anyopaque, pi: ?*anyopaque) callconv(cc) i32 {
    const k = kernelTable() orelse return fail(2);
    return k.CreateProcessA(app, line, @ptrCast(@alignCast(psa)), @ptrCast(@alignCast(tsa)), inherit, flags, env, dir, @ptrCast(@alignCast(si orelse return fail(87))), @ptrCast(@alignCast(pi orelse return fail(87))));
}

// A user of USERS.CFG with that password (passwords readable: root;
// others ERROR_LOGON_FAILURE); the token is the program's own
fn logon(user: []const u8, pw: []const u8, out: ?*usize) i32 {
    const o = out orelse return fail(87);
    const list = a.create(zdos.users.List) catch return fail(8);
    defer a.destroy(list);
    list.* = .{};
    zdos.users.load(list) catch return fail(1326);
    for (list.users[0..list.count]) |u| {
        if (!std.ascii.eqlIgnoreCase(u.name, user)) continue;
        if (!list.passwords_known or !zdos.users.checkPassword(u.password, pw)) break;
        o.* = token;
        return 1;
    }
    return fail(1326); // ERROR_LOGON_FAILURE
}

pub fn LogonUserW(user: ?[*:0]const u16, _: ?[*:0]const u16, pw: ?[*:0]const u16, _: u32, _: u32, out: ?*usize) callconv(cc) i32 {
    var ub: [128]u8 = undefined;
    var pb: [256]u8 = undefined;
    defer std.crypto.secureZero(u8, &pb);
    return logon(narrow(user, &ub), narrow(pw, &pb), out);
}

pub fn LogonUserA(user: ?[*:0]const u8, _: ?[*:0]const u8, pw: ?[*:0]const u8, _: u32, _: u32, out: ?*usize) callconv(cc) i32 {
    return logon(spanA(user), spanA(pw), out);
}

// SHUTTING DOWN is ZDOS's, as USER's ExitWindowsEx says

pub fn InitiateSystemShutdownW(_: ?[*:0]const u16, _: ?[*:0]const u16, _: u32, _: i32, _: i32) callconv(cc) i32 {
    return fail(1314); // ERROR_PRIVILEGE_NOT_HELD
}

pub fn InitiateSystemShutdownA(_: ?[*:0]const u8, _: ?[*:0]const u8, _: u32, _: i32, _: i32) callconv(cc) i32 {
    return fail(1314);
}

pub fn InitiateSystemShutdownExW(_: ?[*:0]const u16, _: ?[*:0]const u16, _: u32, _: i32, _: i32, _: u32) callconv(cc) i32 {
    return fail(1314);
}

pub fn InitiateSystemShutdownExA(_: ?[*:0]const u8, _: ?[*:0]const u8, _: u32, _: i32, _: i32, _: u32) callconv(cc) i32 {
    return fail(1314);
}

pub fn AbortSystemShutdownW(_: ?[*:0]const u16) callconv(cc) i32 {
    return fail(1116); // ERROR_NO_SHUTDOWN_IN_PROGRESS
}

pub fn AbortSystemShutdownA(_: ?[*:0]const u8) callconv(cc) i32 {
    return fail(1116);
}

// HW_PROFILE_INFO: undocked, a GUID of the computer's name (the same
// each boot), "Profile 1"
fn hwProfile(out: [*]u8, wide: bool) void {
    var nb: [64]u8 = undefined;
    const name = computerName(&nb);
    var d: [20]u8 = undefined;
    std.crypto.hash.Sha1.hash(name, &d, .{});
    var gb: [39]u8 = undefined;
    const g = std.fmt.bufPrint(&gb, "{{{X:0>8}-{X:0>4}-{X:0>4}-{X:0>4}-{X:0>12}}}", .{
        std.mem.readInt(u32, d[0..4], .big),
        std.mem.readInt(u16, d[4..6], .big),
        (std.mem.readInt(u16, d[6..8], .big) & 0x0FFF) | 0x5000,
        (std.mem.readInt(u16, d[8..10], .big) & 0x3FFF) | 0x8000,
        std.mem.readInt(u48, d[10..16], .big),
    }) catch unreachable;
    const prof = "Profile 1";
    const unit: usize = if (wide) 2 else 1;
    @memset(out[0 .. 4 + (39 + 80) * unit], 0);
    std.mem.writeInt(u32, out[0..4], 1, .little); // DOCKINFO_UNDOCKED
    for (g, 0..) |c, i| {
        if (wide) std.mem.writeInt(u16, out[4 + i * 2 ..][0..2], c, .little) else out[4 + i] = c;
    }
    for (prof, 0..) |c, i| {
        const at = 4 + 39 * unit + i * unit;
        if (wide) std.mem.writeInt(u16, out[at..][0..2], c, .little) else out[at] = c;
    }
}

pub fn GetCurrentHwProfileA(out: ?*anyopaque) callconv(cc) i32 {
    hwProfile(@ptrCast(out orelse return fail(87)), false);
    return 1;
}

pub fn GetCurrentHwProfileW(out: ?*anyopaque) callconv(cc) i32 {
    hwProfile(@ptrCast(out orelse return fail(87)), true);
    return 1;
}

// MORE OF THE REGISTRY: saved keys (ZDOS's .reg text, the key's own
// path in it), loaded under a key again; one machine's registry

fn saveKey(h: HKEY, file: []const u8) LSTATUS {
    var ob: [1024]u8 = undefined;
    const o = openOf(h, &ob) orelse return INVALID_HANDLE;
    var pb: [1100]u8 = undefined;
    const t = target(o, "", &pb, false) orelse return INVALID_PARAMETER;
    if (zdos.stat(file)) |_| return 183 else |_| {} // ERROR_ALREADY_EXISTS
    const hv = t.hive;
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(a);
    {
        hv.lock.take();
        defer hv.lock.give();
        hv.refresh();
        const k = hv.find(t.path, false) orelse return FILE_NOT_FOUND;
        var fb: [1200]u8 = undefined;
        const full = (if (t.path.len > 0) std.fmt.bufPrint(&fb, "{s}\\{s}", .{ hv.root_name, t.path }) else std.fmt.bufPrint(&fb, "{s}", .{hv.root_name})) catch return INVALID_PARAMETER;
        reg.writeTree(k, full, &out) catch return OUTOFMEMORY;
    }
    const F = zdos.table().files;
    const fd = F.open(file.ptr, file.len, .write);
    if (fd < 0) return ACCESS_DENIED;
    const n = F.write(fd, out.items.ptr, out.items.len);
    const ok = n == @as(i64, @intCast(out.items.len)) and F.commit(fd);
    F.close(fd);
    return if (ok) SUCCESS else ACCESS_DENIED;
}

pub fn RegSaveKeyW(h: HKEY, file: ?[*:0]const u16, _: ?*anyopaque) callconv(cc) LSTATUS {
    var b: [600]u8 = undefined;
    return saveKey(h, narrow(file, &b));
}

pub fn RegSaveKeyA(h: HKEY, file: ?[*:0]const u8, _: ?*anyopaque) callconv(cc) LSTATUS {
    return saveKey(h, spanA(file));
}

pub fn RegSaveKeyExW(h: HKEY, file: ?[*:0]const u16, _: ?*anyopaque, _: u32) callconv(cc) LSTATUS {
    var b: [600]u8 = undefined;
    return saveKey(h, narrow(file, &b));
}

fn merge(hv: *Hive, dst: *Key, src: *Key) bool {
    for (src.values.items) |v| if (!hv.setValue(dst, v.name, v.kind, v.data)) return false;
    for (src.keys.items) |c| {
        const d = dst.child(c.name) orelse blk: {
            const n = hv.newKey(c.name) orelse return false;
            dst.keys.append(hv.alloc(), n) catch return false;
            break :blk n;
        };
        if (!merge(hv, d, c)) return false;
    }
    return true;
}

fn loadKey(h: HKEY, sub: []const u8, file: []const u8) LSTATUS {
    if (std.mem.trim(u8, sub, "\\").len == 0) return INVALID_PARAMETER;
    var ob: [1024]u8 = undefined;
    const o = openOf(h, &ob) orelse return INVALID_HANDLE;
    var pb: [1100]u8 = undefined;
    const t = target(o, sub, &pb, true) orelse return INVALID_PARAMETER;
    const raw = reg.readFile(file) orelse return FILE_NOT_FOUND;
    defer a.free(raw);
    var saved: Hive = .{ .root_name = "" };
    defer saved.arena.deinit();
    if (!reg.readTree(&saved, raw)) return 1009; // ERROR_BADDB
    const hv = t.hive;
    hv.lock.take();
    defer hv.lock.give();
    const fd = hv.begin() orelse return ACCESS_DENIED;
    const k = hv.find(t.path, true) orelse {
        hv.load();
        return OUTOFMEMORY;
    };
    if (!merge(hv, k, saved.root.?) or !hv.commit(fd)) {
        hv.load();
        return ACCESS_DENIED;
    }
    return SUCCESS;
}

pub fn RegLoadKeyW(h: HKEY, sub: ?[*:0]const u16, file: ?[*:0]const u16) callconv(cc) LSTATUS {
    var sb: [512]u8 = undefined;
    var fb: [600]u8 = undefined;
    return loadKey(h, narrow(sub, &sb), narrow(file, &fb));
}

pub fn RegLoadKeyA(h: HKEY, sub: ?[*:0]const u8, file: ?[*:0]const u8) callconv(cc) LSTATUS {
    return loadKey(h, spanA(sub), spanA(file));
}

// The loaded copy taken out again
pub fn RegUnLoadKeyW(h: HKEY, sub: ?[*:0]const u16) callconv(cc) LSTATUS {
    var b: [512]u8 = undefined;
    const s = narrow(sub, &b);
    if (std.mem.trim(u8, s, "\\").len == 0) return INVALID_PARAMETER;
    return deleteKey(h, s, true);
}

pub fn RegUnLoadKeyA(h: HKEY, sub: ?[*:0]const u8) callconv(cc) LSTATUS {
    const s = spanA(sub);
    if (std.mem.trim(u8, s, "\\").len == 0) return INVALID_PARAMETER;
    return deleteKey(h, s, true);
}

// This computer's (no name, or its own); others: ERROR_BAD_NETPATH
fn connect(machine: []const u8, h: HKEY, out: ?*HKEY) LSTATUS {
    const o = out orelse return INVALID_PARAMETER;
    const m = std.mem.trimLeft(u8, machine, "\\");
    var nb: [64]u8 = undefined;
    if (m.len > 0 and !std.ascii.eqlIgnoreCase(m, computerName(&nb))) return 53;
    var ob: [8]u8 = undefined;
    _ = openOf(h, &ob) orelse return INVALID_HANDLE;
    o.* = h;
    return SUCCESS;
}

pub fn RegConnectRegistryW(machine: ?[*:0]const u16, h: HKEY, out: ?*HKEY) callconv(cc) LSTATUS {
    var b: [128]u8 = undefined;
    return connect(narrow(machine, &b), h, out);
}

pub fn RegConnectRegistryA(machine: ?[*:0]const u8, h: HKEY, out: ?*HKEY) callconv(cc) LSTATUS {
    return connect(spanA(machine), h, out);
}

pub fn RegGetKeySecurity(h: HKEY, _: u32, out: ?*anyopaque, size: ?*u32) callconv(cc) LSTATUS {
    var ob: [8]u8 = undefined;
    _ = openOf(h, &ob) orelse return INVALID_HANDLE;
    const s = size orelse return INVALID_PARAMETER;
    if (openDescriptor(@ptrCast(out), s.*, s) == 0) return 122;
    return SUCCESS;
}

pub fn RegSetKeySecurity(h: HKEY, _: u32, _: ?*anyopaque) callconv(cc) LSTATUS {
    var ob: [8]u8 = undefined;
    _ = openOf(h, &ob) orelse return INVALID_HANDLE;
    return SUCCESS;
}

// No predefined handles are cached per user
pub fn RegDisablePredefinedCache() callconv(cc) LSTATUS {
    return SUCCESS;
}

pub fn RegDisablePredefinedCacheEx() callconv(cc) LSTATUS {
    return SUCCESS;
}

pub fn RegDeleteKeyValueW(h: HKEY, sub: ?[*:0]const u16, name: ?[*:0]const u16) callconv(cc) LSTATUS {
    var k = h;
    if (sub) |s| if (s[0] != 0) {
        const st = RegOpenKeyExW(h, s, 0, 0, &k);
        if (st != SUCCESS) return st;
    };
    defer if (k != h) {
        _ = RegCloseKey(k);
    };
    return RegDeleteValueW(k, name);
}

pub fn RegDeleteKeyValueA(h: HKEY, sub: ?[*:0]const u8, name: ?[*:0]const u8) callconv(cc) LSTATUS {
    var k = h;
    if (sub) |s| if (s[0] != 0) {
        const st = RegOpenKeyExA(h, s, 0, 0, &k);
        if (st != SUCCESS) return st;
    };
    defer if (k != h) {
        _ = RegCloseKey(k);
    };
    return RegDeleteValueA(k, name);
}

// Transactions: none; each change is made at once
pub fn RegOpenKeyTransactedW(h: HKEY, sub: ?[*:0]const u16, opts: u32, sam: u32, out: *HKEY, _: usize, _: ?*anyopaque) callconv(cc) LSTATUS {
    return RegOpenKeyExW(h, sub, opts, sam, out);
}

pub fn RegCreateKeyTransactedW(h: HKEY, sub: ?[*:0]const u16, res: u32, class: ?[*:0]u16, opts: u32, sam: u32, sa: ?*const anyopaque, out: *HKEY, disposition: ?*u32, _: usize, _: ?*anyopaque) callconv(cc) LSTATUS {
    return RegCreateKeyExW(h, sub, res, class, opts, sam, sa, out, disposition);
}

pub fn RegDeleteKeyTransactedW(h: HKEY, sub: ?[*:0]const u16, _: u32, _: u32, _: usize, _: ?*anyopaque) callconv(cc) LSTATUS {
    return RegDeleteKeyW(h, sub);
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
