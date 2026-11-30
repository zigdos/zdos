// VOLUMES: each drive one, named \\?\Volume{5a444f53-...-<letter>}\
// (its letter its one mount point).
// DOS device names: ZDOS's drives only.
// Mailslots: this process's own (nothing sent between programs).
// No tape drives. Paths as PathCch has them.
const std = @import("std");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const files = @import("files.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const CW = ?[*:0]const u16;
const CA = ?[*:0]const u8;

// THE VOLUMES' NAMES

const prefix = "\\\\?\\Volume{5a444f53-0000-0000-0000-0000000000";

fn volumeName(letter: u8, buf: *[50]u8) []const u8 {
    return std.fmt.bufPrint(buf, "{s}{X:0>2}}}\\", .{ prefix, letter }) catch unreachable;
}

// A volume name's drive letter
fn letterOf(name: []const u8) ?u8 {
    if (name.len < prefix.len + 4 or !std.ascii.startsWithIgnoreCase(name, prefix)) return null;
    const l = std.fmt.parseInt(u8, name[prefix.len .. prefix.len + 2], 16) catch return null;
    return if (files.GetLogicalDrives() & bit(l) != 0) l else null;
}

fn bit(l: u8) DWORD {
    if (l < 'A' or l > 'Z') return 0;
    return @as(DWORD, 1) << @intCast(l - 'A');
}

fn wideOut(s: []const u8, out: ?[*]u16, cap: DWORD) BOOL {
    if (out == null or cap < s.len + 1) return kern.failWith(E.FILENAME_EXCED_RANGE);
    _ = zdos.win32.toWide(s, out.?[0 .. s.len + 1]);
    return 1;
}

// "C:\" (a mount point) -> its volume's name
pub fn GetVolumeNameForVolumeMountPointW(point: CW, out: ?[*]u16, cap: DWORD) callconv(cc) BOOL {
    var pb: [kern.max_path]u8 = undefined;
    const p = zdos.win32.fromWide(point orelse return kern.failWith(E.INVALID_PARAMETER), -1, &pb);
    if (p.len != 3 or p[1] != ':' or p[2] != '\\') return kern.failWith(E.INVALID_NAME);
    const l = std.ascii.toUpper(p[0]);
    if (files.GetLogicalDrives() & bit(l) == 0) return kern.failWith(E.FILE_NOT_FOUND);
    var nb: [50]u8 = undefined;
    return wideOut(volumeName(l, &nb), out, cap);
}

// Its mount points: "X:\", then the second 0
pub fn GetVolumePathNamesForVolumeNameW(name: CW, out: ?[*]u16, cap: DWORD, len: ?*DWORD) callconv(cc) BOOL {
    var nb: [kern.max_path]u8 = undefined;
    const n = zdos.win32.fromWide(name orelse return kern.failWith(E.INVALID_PARAMETER), -1, &nb);
    const l = letterOf(n) orelse return kern.failWith(E.INVALID_NAME);
    if (len) |p| p.* = 5;
    if (out == null or cap < 5) return kern.failWith(E.MORE_DATA);
    const o = out.?;
    o[0] = l;
    o[1] = ':';
    o[2] = '\\';
    o[3] = 0;
    o[4] = 0;
    return 1;
}

const Enum = struct { next: u8 = 'A' };

fn closeEnum(p: *anyopaque) void {
    a.destroy(@as(*Enum, @ptrCast(@alignCast(p))));
}

fn nextVolume(e: *Enum, out: ?[*]u16, cap: DWORD) BOOL {
    const mask = files.GetLogicalDrives();
    while (e.next <= 'Z') {
        const l = e.next;
        e.next += 1;
        if (mask & bit(l) == 0) continue;
        var nb: [50]u8 = undefined;
        return wideOut(volumeName(l, &nb), out, cap);
    }
    return kern.failWith(E.NO_MORE_FILES);
}

pub fn FindFirstVolumeW(out: ?[*]u16, cap: DWORD) callconv(cc) HANDLE {
    const e = a.create(Enum) catch {
        kern.setError(E.NOT_ENOUGH_MEMORY);
        return kern.invalid;
    };
    e.* = .{};
    if (nextVolume(e, out, cap) == 0) {
        a.destroy(e);
        return kern.invalid;
    }
    const h = kern.newHandle(.volume, e, closeEnum);
    return if (h == 0) kern.invalid else h;
}

pub fn FindNextVolumeW(h: HANDLE, out: ?[*]u16, cap: DWORD) callconv(cc) BOOL {
    return nextVolume(kern.get(Enum, h, .volume) orelse return 0, out, cap);
}

pub fn FindVolumeClose(h: HANDLE) callconv(cc) BOOL {
    _ = kern.get(Enum, h, .volume) orelse return 0;
    return kern.CloseHandle(h);
}

// No names of its own for a device: ZDOS's drives are its letters
pub fn DefineDosDeviceW(_: DWORD, _: CW, _: CW) callconv(cc) BOOL {
    return kern.failWith(E.NOT_SUPPORTED);
}

// TAPES: no tape drive (not a tape's handle: ERROR_INVALID_FUNCTION)
pub fn GetTapeParameters(_: HANDLE, _: DWORD, _: ?*DWORD, _: ?*anyopaque) callconv(cc) DWORD {
    return E.INVALID_FUNCTION;
}

pub fn SetTapePosition(_: HANDLE, _: DWORD, _: DWORD, _: DWORD, _: DWORD, _: BOOL) callconv(cc) DWORD {
    return E.INVALID_FUNCTION;
}

// MAILSLOTS: \\.\mailslot\name, once per process; no messages come

const MAILSLOT_NO_MESSAGE: DWORD = 0xFFFFFFFF;

fn mailslot(name: []const u8) HANDLE {
    const pre = "\\\\.\\mailslot\\";
    if (name.len <= pre.len or !std.ascii.startsWithIgnoreCase(name, pre)) {
        kern.setError(E.INVALID_NAME);
        return kern.invalid;
    }
    if (kern.findNamed(.file, name)) |h| {
        _ = kern.CloseHandle(h);
        kern.setError(E.ALREADY_EXISTS);
        return kern.invalid;
    }
    const h = files.nulHandle();
    if (h != kern.invalid) kern.nameObject(h, name);
    return h;
}

pub fn CreateMailslotW(name: CW, _: DWORD, _: DWORD, _: ?*const anyopaque) callconv(cc) HANDLE {
    var b: [kern.max_path]u8 = undefined;
    return mailslot(zdos.win32.fromWide(name orelse return kern.invalid, -1, &b));
}

pub fn CreateMailslotA(name: CA, _: DWORD, _: DWORD, _: ?*const anyopaque) callconv(cc) HANDLE {
    return mailslot(std.mem.span(name orelse return kern.invalid));
}

pub fn GetMailslotInfo(h: HANDLE, max: ?*DWORD, next: ?*DWORD, count: ?*DWORD, timeout: ?*DWORD) callconv(cc) BOOL {
    const o = kern.objectOf(h) orelse return kern.failWith(E.INVALID_HANDLE);
    if (o.kind != .file or o.name == null) return kern.failWith(E.INVALID_HANDLE);
    if (max) |p| p.* = 0;
    if (next) |p| p.* = MAILSLOT_NO_MESSAGE;
    if (count) |p| p.* = 0;
    if (timeout) |p| p.* = 0;
    return 1;
}

// PATHS (Windows 8's PathCch): roots C:\, C:, \, \\server\share\,
// those after \\?\ (and \\?\UNC\); HRESULTs back

const S_OK = zdos.win32.S_OK;
const S_FALSE = zdos.win32.S_FALSE;
const E_INVALIDARG = zdos.win32.E_INVALIDARG;
// ERROR_INSUFFICIENT_BUFFER
const E_SMALL: i32 = @bitCast(@as(u32, 0x8007007A));
const max_cch = 0x8000;

fn isSep(c: u16) bool {
    return c == '\\' or c == '/';
}

// The root's length, null without one
fn rootLen(p: []const u16) ?usize {
    var at: usize = 0;
    var unc = false;
    const ext = [_]u16{ '\\', '\\', '?', '\\' };
    if (p.len >= 4 and std.mem.eql(u16, p[0..4], &ext)) {
        at = 4;
        if (p.len >= 8 and std.ascii.toUpper(@truncate(p[4])) == 'U' and std.ascii.toUpper(@truncate(p[5])) == 'N' and
            std.ascii.toUpper(@truncate(p[6])) == 'C' and isSep(p[7]))
        {
            at = 8;
            unc = true;
        }
    }
    const s = p[at..];
    if (!unc and s.len >= 2 and s[1] == ':' and s[0] < 128 and std.ascii.isAlphabetic(@truncate(s[0])))
        return at + if (s.len >= 3 and isSep(s[2])) @as(usize, 3) else 2;
    if (unc or (at == 0 and s.len >= 2 and isSep(s[0]) and isSep(s[1]))) {
        var i: usize = if (unc) 0 else 2;
        // the server, then the share:
        for (0..2) |_| {
            while (i < s.len and !isSep(s[i])) i += 1;
            if (i < s.len) i += 1;
        }
        return at + i;
    }
    if (at == 0 and s.len >= 1 and isSep(s[0])) return 1;
    return null;
}

pub fn PathCchSkipRoot(path: CW, end: ?*?[*:0]const u16) callconv(cc) i32 {
    const p = path orelse return E_INVALIDARG;
    const e = end orelse return E_INVALIDARG;
    const s = p[0..zdos.win32.wideLen(p)];
    const n = rootLen(s) orelse return E_INVALIDARG;
    e.* = p + n;
    return S_OK;
}

pub fn PathCchRemoveFileSpec(path: ?[*]u16, cch: usize) callconv(cc) i32 {
    const p = path orelse return E_INVALIDARG;
    if (cch == 0 or cch > max_cch) return E_INVALIDARG;
    var n: usize = 0;
    while (n < cch and p[n] != 0) n += 1;
    if (n == cch) return E_INVALIDARG;
    const root = rootLen(p[0..n]) orelse 0;
    if (n <= root) return S_FALSE;
    var i = n;
    while (i > root and !isSep(p[i - 1])) i -= 1;
    // the separator goes too, unless the root's:
    const cut = if (i > root) i - 1 else root;
    if (cut == n) return S_FALSE;
    p[cut] = 0;
    return S_OK;
}

// More than one, then canonical: "." gone, ".." takes the part before
pub fn PathCchCombineEx(out: ?[*]u16, cch: usize, x: CW, y: CW, _: u32) callconv(cc) i32 {
    const o = out orelse return E_INVALIDARG;
    if (cch == 0 or cch > max_cch or (x == null and y == null)) return E_INVALIDARG;
    var work: [8192]u16 = undefined;
    var n: usize = 0;
    const ys: []const u16 = if (y) |q| q[0..zdos.win32.wideLen(q)] else &.{};
    const xs: []const u16 = if (x) |q| q[0..zdos.win32.wideLen(q)] else &.{};
    const absolute = ys.len > 0 and rootLen(ys) != null and !(ys.len >= 1 and isSep(ys[0]) and !(ys.len >= 2 and isSep(ys[1])));
    if (absolute or xs.len == 0) {
        if (ys.len >= work.len) return E_SMALL;
        @memcpy(work[0..ys.len], ys);
        n = ys.len;
    } else if (ys.len > 0 and isSep(ys[0])) {
        // "\rest": the first's root, then it:
        const r = rootLen(xs) orelse 0;
        const rr = if (r > 0 and isSep(xs[r - 1])) r - 1 else r;
        if (rr + ys.len >= work.len) return E_SMALL;
        @memcpy(work[0..rr], xs[0..rr]);
        @memcpy(work[rr .. rr + ys.len], ys);
        n = rr + ys.len;
    } else {
        if (xs.len + 1 + ys.len >= work.len) return E_SMALL;
        @memcpy(work[0..xs.len], xs);
        n = xs.len;
        if (ys.len > 0) {
            if (n > 0 and !isSep(work[n - 1])) {
                work[n] = '\\';
                n += 1;
            }
            @memcpy(work[n .. n + ys.len], ys);
            n += ys.len;
        }
    }
    n = canonical(work[0..n]);
    if (n + 1 > cch) {
        o[0] = 0;
        return E_SMALL;
    }
    @memcpy(o[0..n], work[0..n]);
    o[n] = 0;
    return S_OK;
}

// "." and ".." parts resolved in place: the new length
fn canonical(p: []u16) usize {
    const root = rootLen(p) orelse 0;
    var out: usize = root;
    var i: usize = root;
    while (i < p.len) {
        var j = i;
        while (j < p.len and !isSep(p[j])) j += 1;
        const part = p[i..j];
        const dot = part.len == 1 and part[0] == '.';
        const dots = part.len == 2 and part[0] == '.' and part[1] == '.';
        if (dots) {
            // back over the last part (not the root):
            if (out > root and isSep(p[out - 1])) out -= 1;
            while (out > root and !isSep(p[out - 1])) out -= 1;
        } else if (!dot and part.len > 0) {
            if (out > root and !isSep(p[out - 1])) {
                p[out] = '\\';
                out += 1;
            }
            std.mem.copyForwards(u16, p[out .. out + part.len], part);
            out += part.len;
        }
        i = if (j < p.len) j + 1 else j;
    }
    // a trailing separator kept as given:
    if (p.len > 0 and isSep(p[p.len - 1]) and out > root and !isSep(p[out - 1]) and out < p.len) {
        p[out] = '\\';
        out += 1;
    }
    return out;
}
