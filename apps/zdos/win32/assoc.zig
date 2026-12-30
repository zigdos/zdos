// FILE ASSOCIATIONS IN THE REGISTRY (ADVAPI.ZDL's), as Windows
// programs write them: Software\Classes\.ext names a class, the
// class's shell\open\command the command line ("C:\x\Prog.exe" "%1");
// an address's scheme (https) is a class of its own with a value
// named "URL Protocol". The user's keys (HKEY_CURRENT_USER) first,
// then every user's; EXPLORER and SHELL.ZDL's ShellExecute ask here first.
// Keys match without regard to case, whatever the file system.
const std = @import("std");
const zdos = @import("../zdos.zig");
const w = @import("win32.zig");
const advapi_api = @import("advapi_api.zig");

const KEY_READ = 0x20019;
const KEY_ALL_ACCESS = 0xF003F;
const REG_SZ: u32 = 1;
const REG_DWORD: u32 = 4;
const HKCU = advapi_api.HKEY_CURRENT_USER;
const HKLM = advapi_api.HKEY_LOCAL_MACHINE;

var advapi: ?*const advapi_api.Api = null;

fn A() ?*const advapi_api.Api {
    if (advapi == null) advapi = zdos.library(advapi_api.Api, "ADVAPI") catch null;
    return advapi;
}

// A key's default value (REG_SZ), as UTF-8
fn defaultValue(root: advapi_api.HKEY, sub: []const u8, out: []u8) ?[]const u8 {
    const api = A() orelse return null;
    var path: [400]u16 = undefined;
    const n = w.toWide(sub, path[0 .. path.len - 1]);
    path[n] = 0;
    var key: advapi_api.HKEY = 0;
    if (api.RegOpenKeyExW(root, @ptrCast(&path), 0, KEY_READ, &key) != 0) return null;
    defer _ = api.RegCloseKey(key);
    var data: [1024]u16 = undefined;
    var size: u32 = @sizeOf(@TypeOf(data));
    var kind: u32 = 0;
    if (api.RegQueryValueExW(key, null, null, &kind, @ptrCast(&data), &size) != 0) return null;
    if (kind != 1 and kind != 2) return null; // REG_SZ, REG_EXPAND_SZ
    const units = @min(size / 2, data.len);
    const len = std.mem.indexOfScalar(u16, data[0..units], 0) orelse units;
    if (len == 0) return null;
    return w.fromWide(@ptrCast(&data), @intCast(len), out);
}

// The command line registered for ext ("7z", no dot)
pub fn command(ext: []const u8, out: []u8) ?[]const u8 {
    const roots = [_]advapi_api.HKEY{ advapi_api.HKEY_CURRENT_USER, advapi_api.HKEY_LOCAL_MACHINE };
    for (roots) |root| {
        var kb: [300]u8 = undefined;
        var cb: [300]u8 = undefined;
        const ext_key = std.fmt.bufPrint(&kb, "Software\\Classes\\.{s}", .{ext}) catch continue;
        const class = defaultValue(root, ext_key, &cb) orelse continue;
        var pb: [400]u8 = undefined;
        const cmd_key = std.fmt.bufPrint(&pb, "Software\\Classes\\{s}\\shell\\open\\command", .{class}) catch continue;
        if (defaultValue(root, cmd_key, out)) |c| return c;
    }
    return null;
}

// Text by its first bytes, whatever the name (README, .gitignore)
pub fn isText(path: []const u8) bool {
    const f = zdos.open(path, .read) catch return false;
    defer f.close();
    var buf: [4096]u8 = undefined;
    const n = f.read(&buf) catch return false;
    return looksText(buf[0..n]);
}

// No NUL and hardly any control characters, or UTF-16 with its mark
pub fn looksText(b: []const u8) bool {
    if (std.mem.startsWith(u8, b, "\xFF\xFE") or std.mem.startsWith(u8, b, "\xFE\xFF")) return true;
    var odd: usize = 0;
    for (b) |c| switch (c) {
        0 => return false,
        '\t', '\n', '\r', 0x0C, 0x1A, 0x1B => {},
        else => odd += @intFromBool(c < 0x20 or c == 0x7F),
    };
    return odd * 50 <= b.len;
}

// The command line registered for an address's scheme ("https")
pub fn protocolCommand(scheme: []const u8, out: []u8) ?[]const u8 {
    for ([_]advapi_api.HKEY{ HKCU, HKLM }) |root| {
        var kb: [300]u8 = undefined;
        const key = std.fmt.bufPrint(&kb, "Software\\Classes\\{s}\\shell\\open\\command", .{scheme}) catch continue;
        if (defaultValue(root, key, out)) |c| return c;
    }
    return null;
}

// WRITING: the user's own (HKEY_CURRENT_USER); names in lower case

// Many changes: batch(true) before them, batch(false) writes them
pub fn batch(on: bool) bool {
    const api = A() orelse return false;
    return api.zdos_reg_batch(@intFromBool(on)) != 0;
}

fn wide(s: []const u8, buf: []u16) [*:0]const u16 {
    const n = w.toWide(s, buf[0 .. buf.len - 1]);
    buf[n] = 0;
    return @ptrCast(buf.ptr);
}

// name null: the default value
fn setValue(root: advapi_api.HKEY, sub: []const u8, name: ?[]const u8, kind: u32, data: []const u8) bool {
    const api = A() orelse return false;
    var pb: [400]u16 = undefined;
    var key: advapi_api.HKEY = 0;
    if (api.RegCreateKeyExW(root, wide(sub, &pb), 0, null, 0, KEY_ALL_ACCESS, null, &key, null) != 0) return false;
    defer _ = api.RegCloseKey(key);
    var nb: [64]u16 = undefined;
    const n: ?[*:0]const u16 = if (name) |x| wide(x, &nb) else null;
    if (kind == REG_SZ) {
        var vb: [600]u16 = undefined;
        const len = w.toWide(data, vb[0 .. vb.len - 1]);
        vb[len] = 0;
        return api.RegSetValueExW(key, n, 0, REG_SZ, @ptrCast(&vb), @intCast((len + 1) * 2)) == 0;
    }
    return api.RegSetValueExW(key, n, 0, kind, data.ptr, @intCast(data.len)) == 0;
}

fn deleteTree(root: advapi_api.HKEY, sub: []const u8) void {
    const api = A() orelse return;
    var pb: [400]u16 = undefined;
    _ = api.RegDeleteTreeW(root, wide(sub, &pb));
}

fn lower(name: []const u8, buf: []u8) []const u8 {
    const n = @min(name.len, buf.len);
    return std.ascii.lowerString(buf[0..n], name[0..n]);
}

// Our class for ext: "ZDOS.txt"
pub const own_prefix = "ZDOS.";

// ext's program: its own class ZDOS.ext (another's, maybe shared by
// other extensions, isn't changed); cmd as "C:\APPS\KILO.APP" "%1"
pub fn setExtension(ext_in: []const u8, cmd: []const u8) bool {
    var lb: [32]u8 = undefined;
    const ext = lower(ext_in, &lb);
    var kb: [300]u8 = undefined;
    var cb: [64]u8 = undefined;
    const class = std.fmt.bufPrint(&cb, own_prefix ++ "{s}", .{ext}) catch return false;
    const ck = std.fmt.bufPrint(&kb, "Software\\Classes\\{s}\\shell\\open\\command", .{class}) catch return false;
    if (!setValue(HKCU, ck, null, REG_SZ, cmd)) return false;
    const ek = std.fmt.bufPrint(&kb, "Software\\Classes\\.{s}", .{ext}) catch return false;
    return setValue(HKCU, ek, null, REG_SZ, class);
}

pub fn setProtocol(scheme_in: []const u8, cmd: []const u8) bool {
    var lb: [32]u8 = undefined;
    const scheme = lower(scheme_in, &lb);
    var kb: [300]u8 = undefined;
    var vb: [64]u8 = undefined;
    const k = std.fmt.bufPrint(&kb, "Software\\Classes\\{s}", .{scheme}) catch return false;
    if (!setValue(HKCU, k, null, REG_SZ, std.fmt.bufPrint(&vb, "URL:{s}", .{scheme}) catch return false)) return false;
    if (!setValue(HKCU, k, "URL Protocol", REG_SZ, "")) return false;
    const ck = std.fmt.bufPrint(&kb, "Software\\Classes\\{s}\\shell\\open\\command", .{scheme}) catch return false;
    return setValue(HKCU, ck, null, REG_SZ, cmd);
}

// The user's own only; every user's (HKEY_LOCAL_MACHINE) stays
pub fn removeExtension(ext: []const u8) void {
    var kb: [300]u8 = undefined;
    const k = std.fmt.bufPrint(&kb, "Software\\Classes\\.{s}", .{ext}) catch return;
    var cb: [64]u8 = undefined;
    const class = defaultValue(HKCU, k, &cb);
    deleteTree(HKCU, k);
    // our class, used by this extension alone:
    if (class) |c| if (std.ascii.startsWithIgnoreCase(c, own_prefix)) {
        var ck: [300]u8 = undefined;
        deleteTree(HKCU, std.fmt.bufPrint(&ck, "Software\\Classes\\{s}", .{c}) catch return);
    };
}

pub fn removeProtocol(scheme: []const u8) void {
    var kb: [300]u8 = undefined;
    deleteTree(HKCU, std.fmt.bufPrint(&kb, "Software\\Classes\\{s}", .{scheme}) catch return);
}

// A DWORD of the user's (EXPLORER's marks); null if none
pub fn userFlag(sub: []const u8, name: []const u8) ?u32 {
    const api = A() orelse return null;
    var pb: [400]u16 = undefined;
    var key: advapi_api.HKEY = 0;
    if (api.RegOpenKeyExW(HKCU, wide(sub, &pb), 0, KEY_READ, &key) != 0) return null;
    defer _ = api.RegCloseKey(key);
    var nb: [64]u16 = undefined;
    var v: u32 = 0;
    var size: u32 = 4;
    var kind: u32 = 0;
    if (api.RegQueryValueExW(key, wide(name, &nb), null, &kind, @ptrCast(&v), &size) != 0 or kind != REG_DWORD) return null;
    return v;
}

pub fn setUserFlag(sub: []const u8, name: []const u8, v: u32) bool {
    return setValue(HKCU, sub, name, REG_DWORD, std.mem.asBytes(&v));
}

// LISTING: every extension or protocol with a command, the user's
// winning over every user's

pub const Entry = struct {
    name: [32]u8 = undefined, // "txt", "https"
    name_len: usize = 0,
    command: [400]u8 = undefined,
    command_len: usize = 0,
    class: [64]u8 = undefined, // an extension's
    class_len: usize = 0,
    machine: bool = false, // every user's only: not the user's to remove
    foreign: bool = false, // another program's class

    pub fn label(e: *const Entry) []const u8 {
        return e.name[0..e.name_len];
    }

    pub fn cmd(e: *const Entry) []const u8 {
        return e.command[0..e.command_len];
    }

    pub fn className(e: *const Entry) []const u8 {
        return e.class[0..e.class_len];
    }
};

// key's index-th subkey's name
fn subkey(key: advapi_api.HKEY, i: u32, out: []u8) ?[]const u8 {
    const api = A() orelse return null;
    var nb: [260]u16 = undefined;
    var cap: u32 = nb.len;
    if (api.RegEnumKeyExW(key, i, &nb, &cap, null, null, null, null) != 0) return null;
    return w.fromWide(&nb, @intCast(cap), out);
}

fn hasValue(root: advapi_api.HKEY, sub: []const u8, name: []const u8) bool {
    const api = A() orelse return false;
    var pb: [400]u16 = undefined;
    var key: advapi_api.HKEY = 0;
    if (api.RegOpenKeyExW(root, wide(sub, &pb), 0, KEY_READ, &key) != 0) return false;
    defer _ = api.RegCloseKey(key);
    var nb: [64]u16 = undefined;
    var size: u32 = 0;
    return api.RegQueryValueExW(key, wide(name, &nb), null, null, null, &size) == 0;
}

// Into out: extensions (protocols false) or protocols; how many
pub fn list(out: []Entry, protocols: bool) usize {
    const api = A() orelse return 0;
    var n: usize = 0;
    for ([_]advapi_api.HKEY{ HKCU, HKLM }) |root| {
        var pb: [64]u16 = undefined;
        var key: advapi_api.HKEY = 0;
        if (api.RegOpenKeyExW(root, wide("Software\\Classes", &pb), 0, KEY_READ, &key) != 0) continue;
        defer _ = api.RegCloseKey(key);
        var i: u32 = 0;
        var nb: [260]u8 = undefined;
        while (subkey(key, i, &nb)) |name| : (i += 1) {
            if (n == out.len) return n;
            const is_ext = name.len > 1 and name[0] == '.';
            if (is_ext == protocols or name.len > 33) continue;
            const bare = if (is_ext) name[1..] else name;
            const seen = for (out[0..n]) |*e| {
                if (std.ascii.eqlIgnoreCase(e.label(), bare)) break true;
            } else false;
            if (seen) continue;
            var kb: [300]u8 = undefined;
            const k = std.fmt.bufPrint(&kb, "Software\\Classes\\{s}", .{name}) catch continue;
            if (protocols and !hasValue(root, k, "URL Protocol")) continue;
            var e: Entry = .{ .machine = root == HKLM };
            var cb: [400]u8 = undefined;
            const c = (if (is_ext) command(bare, &cb) else protocolCommand(bare, &cb)) orelse continue;
            e.command_len = @min(c.len, e.command.len);
            @memcpy(e.command[0..e.command_len], c[0..e.command_len]);
            if (is_ext) {
                var clb: [64]u8 = undefined;
                if (defaultValue(root, k, &clb)) |cl| {
                    e.class_len = @min(cl.len, e.class.len);
                    @memcpy(e.class[0..e.class_len], cl[0..e.class_len]);
                    e.foreign = !std.ascii.startsWithIgnoreCase(cl, own_prefix);
                }
            }
            e.name_len = bare.len;
            _ = std.ascii.lowerString(e.name[0..bare.len], bare);
            out[n] = e;
            n += 1;
        }
    }
    return n;
}

// A command line's program ("C:\APPS\KILO.APP")
pub fn programOf(cmd: []const u8, buf: []u8) []const u8 {
    var ab: [600]u8 = undefined;
    const l = split(cmd, "", buf, &ab) orelse return "";
    return l.program;
}

pub const Line = struct { program: []const u8, args: []const u8 };

// A Windows command line for file: its program (quoted, or up to
// the first blank; a .exe that isn't there as the .APP that is), the
// rest with %1, %L, %f (the file) and %* (nothing more here) filled in
pub fn split(cmd: []const u8, file: []const u8, prog_buf: []u8, args_buf: []u8) ?Line {
    const c = std.mem.trim(u8, cmd, " ");
    var prog: []const u8 = undefined;
    var rest: []const u8 = undefined;
    if (c.len > 0 and c[0] == '"') {
        const end = std.mem.indexOfScalarPos(u8, c, 1, '"') orelse return null;
        prog = c[1..end];
        rest = c[end + 1 ..];
    } else {
        const sp = std.mem.indexOfScalar(u8, c, ' ') orelse c.len;
        prog = c[0..sp];
        rest = c[sp..];
    }
    if (prog.len > prog_buf.len) return null;
    @memcpy(prog_buf[0..prog.len], prog);
    var p = prog_buf[0..prog.len];
    if (std.ascii.endsWithIgnoreCase(p, ".EXE")) {
        _ = zdos.stat(p) catch {
            @memcpy(p[p.len - 3 ..], "APP");
        };
    }
    var n: usize = 0;
    var i: usize = 0;
    const r = std.mem.trim(u8, rest, " ");
    var used = false;
    while (i < r.len) {
        if (r[i] == '%' and i + 1 < r.len) {
            const k = r[i + 1];
            if (k == '1' or k == 'L' or k == 'l' or k == 'f') {
                if (n + file.len > args_buf.len) return null;
                @memcpy(args_buf[n..][0..file.len], file);
                n += file.len;
                used = true;
                i += 2;
                continue;
            }
            if (k == '*') {
                i += 2;
                continue;
            }
        }
        if (n >= args_buf.len) return null;
        args_buf[n] = r[i];
        n += 1;
        i += 1;
    }
    // a command without %1: the file after it, quoted
    if (!used) {
        const extra = std.fmt.bufPrint(args_buf[n..], "{s}\"{s}\"", .{ if (n > 0) " " else "", file }) catch return null;
        n += extra.len;
    }
    p = prog_buf[0..p.len];
    return .{ .program = p, .args = args_buf[0..n] };
}
