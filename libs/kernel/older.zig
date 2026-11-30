// OLDER CALLS: what old C runtimes (MSVCRT.DLL's) still import: the A
// forms of text, environment, disk and console calls (A: UTF-8, as
// KERNEL's others), heap walking, pointer checks, SetHandleCount, the
// x86 Interlocked functions.
const std = @import("std");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const text = @import("text.zig");
const files = @import("files.zig");
const console = @import("console.zig");
const program = @import("program.zig");
const memory = @import("memory.zig");
const locale = @import("locale.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const WORD = u16;
const CA = ?[*:0]const u8;

// An A string (n < 0: to its 0) as UTF-16 in buf
fn wideOf(p: ?[*]const u8, n: i32, buf: []u16) []u16 {
    const s = p orelse return buf[0..0];
    const len: usize = if (n < 0) std.mem.len(@as([*:0]const u8, @ptrCast(s))) else @intCast(n);
    return buf[0..zdos.win32.toWide(s[0..len], buf)];
}

// TEXT

pub fn CompareStringA(lcid: DWORD, flags: DWORD, x: ?[*]const u8, nx: i32, y: ?[*]const u8, ny: i32) callconv(cc) i32 {
    var bx: [2048]u16 = undefined;
    var by: [2048]u16 = undefined;
    const wx = wideOf(x, nx, &bx);
    const wy = wideOf(y, ny, &by);
    return text.CompareStringW(lcid, flags, wx.ptr, @intCast(wx.len), wy.ptr, @intCast(wy.len));
}

const LCMAP_SORTKEY: DWORD = 0x400;

pub fn LCMapStringA(lcid: DWORD, flags: DWORD, src: ?[*]const u8, n: i32, dst: ?[*]u8, cap: i32) callconv(cc) i32 {
    var bs: [2048]u16 = undefined;
    const ws = wideOf(src, n, &bs);
    const zero = n < 0;
    if (flags & LCMAP_SORTKEY != 0)
        return text.LCMapStringW(lcid, flags, ws.ptr, @intCast(ws.len), @ptrCast(@alignCast(dst)), cap);
    var bd: [2048]u16 = undefined;
    const m = text.LCMapStringW(lcid, flags, ws.ptr, @intCast(ws.len), &bd, bd.len);
    if (m <= 0) return m;
    var ub: [6144]u8 = undefined;
    const u = std.unicode.utf16LeToUtf8(&ub, bd[0..@intCast(m)]) catch return @intCast(kern.failWith(E.INVALID_PARAMETER));
    const need = u + @intFromBool(zero);
    if (cap == 0) return @intCast(need);
    if (need > @as(usize, @intCast(cap))) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    @memcpy(dst.?[0..u], ub[0..u]);
    if (zero) dst.?[u] = 0;
    return @intCast(need);
}

// One type a byte (an A string's characters are its bytes here)
pub fn GetStringTypeA(_: DWORD, kind: DWORD, src: ?[*]const u8, n: i32, out: ?[*]WORD) callconv(cc) BOOL {
    const s = src orelse return kern.failWith(E.INVALID_PARAMETER);
    const len: usize = if (n < 0) std.mem.len(@as([*:0]const u8, @ptrCast(s))) else @intCast(n);
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    for (s[0..len], 0..) |c, i| {
        const u = [1]u16{c};
        _ = text.GetStringTypeW(kind, &u, 1, o + i);
    }
    return 1;
}

pub fn EnumSystemLocalesA(f: *const fn (?[*:0]u8) callconv(cc) BOOL, _: DWORD) callconv(cc) BOOL {
    var name = "00000409".*;
    _ = f(&name);
    return 1;
}

// THE ENVIRONMENT: name=value\0 ... \0

pub fn GetEnvironmentStringsA() callconv(cc) ?[*]u8 {
    const w = program.GetEnvironmentStringsW() orelse return null;
    defer _ = program.FreeEnvironmentStringsW(w);
    var n: usize = 0;
    while (w[n] != 0 or w[n + 1] != 0) n += 1;
    n += 2;
    const out: [*]u8 = @ptrCast(memory.alloc(n * 3, false) orelse return null);
    var o: usize = 0;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const c = w[i];
        var e: [4]u8 = undefined;
        const m = std.unicode.utf8Encode(if (c >= 0xD800 and c < 0xE000) '?' else c, &e) catch 1;
        @memcpy(out[o..][0..m], e[0..m]);
        o += m;
    }
    return out;
}

pub fn GetEnvironmentStrings() callconv(cc) ?[*]u8 {
    return GetEnvironmentStringsA();
}

pub fn FreeEnvironmentStringsA(p: ?[*]u8) callconv(cc) BOOL {
    memory.free(@ptrCast(p));
    return 1;
}

// DISKS

pub fn GetDiskFreeSpaceA(root: CA, spc: ?*DWORD, bps: ?*DWORD, free: ?*DWORD, total: ?*DWORD) callconv(cc) BOOL {
    var b: [kern.max_path]u16 = undefined;
    const w = wideOf(root, -1, b[0 .. b.len - 1]);
    b[w.len] = 0;
    return files.GetDiskFreeSpaceW(if (root == null) null else @ptrCast(&b), spc, bps, free, total);
}

// THE CONSOLE

pub fn ReadConsoleA(h: HANDLE, buf: ?*anyopaque, n: DWORD, got: *DWORD, ctl: ?*anyopaque) callconv(cc) BOOL {
    const out: [*]u8 = @ptrCast(buf orelse return kern.failWith(E.INVALID_PARAMETER));
    var w: [1024]u16 = undefined;
    var units: DWORD = 0;
    if (console.ReadConsoleW(h, &w, @min(n, w.len), &units, ctl) == 0) return 0;
    var u: [3072]u8 = undefined;
    const m = std.unicode.utf16LeToUtf8(&u, w[0..units]) catch 0;
    const take = @min(m, n);
    @memcpy(out[0..take], u[0..take]);
    got.* = @intCast(take);
    return 1;
}

// A key's character as its CHAR (beyond ASCII: '?')
pub fn ReadConsoleInputA(h: HANDLE, out: *k.INPUT_RECORD, n: DWORD, got: *DWORD) callconv(cc) BOOL {
    if (console.ReadConsoleInputW(h, out, n, got) == 0) return 0;
    const recs: [*]k.INPUT_RECORD = @ptrCast(out);
    for (recs[0..got.*]) |*r| {
        if (r.EventType == 1 and r.Event.UnicodeChar >= 0x80) r.Event.UnicodeChar = '?';
    }
    return 1;
}

// HEAPS: one memory, nothing to compact or walk

pub fn HeapCompact(_: HANDLE, _: DWORD) callconv(cc) usize {
    return 1 << 20;
}

pub fn HeapWalk(_: HANDLE, _: ?*anyopaque) callconv(cc) BOOL {
    return kern.failWith(E.NO_MORE_ITEMS);
}

// POINTER CHECKS: one address space, nothing unmapped to probe: only
// null is bad

pub fn IsBadCodePtr(p: ?*const anyopaque) callconv(cc) BOOL {
    return @intFromBool(p == null);
}

pub fn IsBadReadPtr(p: ?*const anyopaque, n: usize) callconv(cc) BOOL {
    return @intFromBool(p == null and n > 0);
}

pub fn IsBadWritePtr(p: ?*anyopaque, n: usize) callconv(cc) BOOL {
    return @intFromBool(p == null and n > 0);
}

// As IsBadReadPtr: only null is bad (nothing is probed)
pub fn IsBadStringPtrA(p: ?[*]const u8, n: usize) callconv(cc) BOOL {
    return @intFromBool(p == null and n > 0);
}

pub fn IsBadStringPtrW(p: ?[*]const u16, n: usize) callconv(cc) BOOL {
    return @intFromBool(p == null and n > 0);
}

// x86's Interlocked functions (elsewhere the compiler's own)

pub fn InterlockedIncrement(p: *i32) callconv(cc) i32 {
    return @atomicRmw(i32, p, .Add, 1, .seq_cst) +% 1;
}

pub fn InterlockedDecrement(p: *i32) callconv(cc) i32 {
    return @atomicRmw(i32, p, .Sub, 1, .seq_cst) -% 1;
}

pub fn SetHandleCount(n: UINT) callconv(cc) UINT {
    return n;
}

const UINT = u32;

// More A forms: the W ones, the text through UTF-16

pub fn GetDateFormatA(lcid: DWORD, flags: DWORD, t: ?*const k.SYSTEMTIME, pic: CA, out: ?[*]u8, cap: i32) callconv(cc) i32 {
    var pb: [128]u16 = undefined;
    var ob: [256]u16 = undefined;
    const m = locale.GetDateFormatW(lcid, flags, t, files.wideZ(pic, &pb), &ob, ob.len);
    return narrowCount(ob[0..@intCast(@max(m, 0))], out, cap);
}

pub fn GetTimeFormatA(lcid: DWORD, flags: DWORD, t: ?*const k.SYSTEMTIME, pic: CA, out: ?[*]u8, cap: i32) callconv(cc) i32 {
    var pb: [128]u16 = undefined;
    var ob: [256]u16 = undefined;
    const m = locale.GetTimeFormatW(lcid, flags, t, files.wideZ(pic, &pb), &ob, ob.len);
    return narrowCount(ob[0..@intCast(@max(m, 0))], out, cap);
}

// A W result of m units (its 0 counted) as UTF-8: its bytes with
// its 0 (cap 0: only counted)
fn narrowCount(src: []const u16, out: ?[*]u8, cap: i32) i32 {
    if (src.len == 0) return 0;
    var ub: [1024]u8 = undefined;
    const n = std.unicode.utf16LeToUtf8(&ub, src) catch return kern.failWith(E.NO_UNICODE_TRANSLATION);
    if (cap == 0) return @intCast(n);
    if (n > @as(usize, @intCast(cap))) return kern.failWith(E.INSUFFICIENT_BUFFER);
    @memcpy(out.?[0..n], ub[0..n]);
    return @intCast(n);
}

pub fn InterlockedExchange(p: *i32, v: i32) callconv(cc) i32 {
    return @atomicRmw(i32, p, .Xchg, v, .seq_cst);
}

pub fn InterlockedCompareExchange(p: *i32, v: i32, cmp: i32) callconv(cc) i32 {
    return @cmpxchgStrong(i32, p, cmp, v, .seq_cst, .seq_cst) orelse cmp;
}

pub fn InterlockedExchangeAdd(p: *i32, v: i32) callconv(cc) i32 {
    return @atomicRmw(i32, p, .Add, v, .seq_cst);
}

// The "ANSI" code page is UTF-8: no byte starts a double-byte one
pub fn IsDBCSLeadByte(_: u8) callconv(cc) BOOL {
    return 0;
}

pub fn IsDBCSLeadByteEx(_: UINT, _: u8) callconv(cc) BOOL {
    return 0;
}

// WIN.INI (in the Windows folder, GetWindowsDirectory): the number of
// key in [app], else def
pub fn GetProfileIntA(app: CA, key: CA, def: i32) callconv(cc) UINT {
    var db: [64]u8 = undefined;
    const d = db[0..program.GetWindowsDirectoryA(&db, db.len)];
    var pb: [96]u8 = undefined;
    const path = std.fmt.bufPrint(&pb, "{s}\\WIN.INI", .{d}) catch return @bitCast(def);
    var vb: [32]u8 = undefined;
    const v = iniValue(path, std.mem.span(app orelse return @bitCast(def)), std.mem.span(key orelse return @bitCast(def)), &vb) orelse return @bitCast(def);
    const num = std.fmt.parseInt(i32, std.mem.trim(u8, v, " \t"), 0) catch return @bitCast(def);
    return @bitCast(num);
}

pub fn GetProfileIntW(app: ?[*:0]const u16, key: ?[*:0]const u16, def: i32) callconv(cc) UINT {
    var ab: [128]u8 = undefined;
    var kb: [128]u8 = undefined;
    const ap = zdos.win32.fromWide(app orelse return @bitCast(def), -1, ab[0 .. ab.len - 1]);
    ab[ap.len] = 0;
    const kp = zdos.win32.fromWide(key orelse return @bitCast(def), -1, kb[0 .. kb.len - 1]);
    kb[kp.len] = 0;
    return GetProfileIntA(@ptrCast(&ab), @ptrCast(&kb), def);
}

// key=value under [section] of an INI file, cases ignored
fn iniValue(path: []const u8, section: []const u8, key: []const u8, out: []u8) ?[]const u8 {
    const f = zdos.open(path, .read) catch return null;
    defer f.close();
    var buf: [16384]u8 = undefined;
    const n = f.read(&buf) catch return null;
    var in = false;
    var lines = std.mem.tokenizeAny(u8, buf[0..n], "\r\n");
    while (lines.next()) |raw| {
        const l = std.mem.trim(u8, raw, " \t");
        if (l.len > 1 and l[0] == '[') {
            const end = std.mem.indexOfScalar(u8, l, ']') orelse continue;
            in = std.ascii.eqlIgnoreCase(std.mem.trim(u8, l[1..end], " "), section);
            continue;
        }
        if (!in) continue;
        const eq = std.mem.indexOfScalar(u8, l, '=') orelse continue;
        if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, l[0..eq], " \t"), key)) continue;
        const v = l[eq + 1 ..];
        const m = @min(v.len, out.len);
        @memcpy(out[0..m], v[0..m]);
        return out[0..m];
    }
    return null;
}

pub fn GetStringTypeExA(lcid: DWORD, kind: DWORD, src: ?[*]const u8, n: i32, out: ?[*]WORD) callconv(cc) BOOL {
    return GetStringTypeA(lcid, kind, src, n, out);
}

// PATHS AND THE ENVIRONMENT: the W calls' work, A in and out

const max_w = 4096;

// An A string as a W one in buf (null stays null)
fn wz(s: CA, buf: *[max_w]u16) ?[*:0]const u16 {
    const p = s orelse return null;
    _ = zdos.win32.toWide(std.mem.span(p), buf);
    return @ptrCast(buf);
}

// A W call's text (n units) into out: as outA counts
fn backA(w: []const u16, out: ?[*]u8, cap: DWORD) DWORD {
    var b: [3 * max_w]u8 = undefined;
    return kern.outA(zdos.win32.fromWide(w.ptr, @intCast(w.len), &b), out, cap);
}

pub fn ExpandEnvironmentStringsA(src: CA, out: ?[*]u8, cap: DWORD) callconv(cc) DWORD {
    var b: [max_w]u16 = undefined;
    var w: [max_w]u16 = undefined;
    const n = program.ExpandEnvironmentStringsW(wz(src, &b), &w, max_w);
    if (n == 0 or n > max_w) return n;
    // the length with its 0, as the W call's:
    const r = backA(w[0 .. n - 1], out, cap);
    return if (out != null and r + 1 <= cap) r + 1 else r;
}

fn pathCall(comptime f: anytype, name: CA, out: ?[*]u8, cap: DWORD) DWORD {
    var b: [max_w]u16 = undefined;
    var w: [max_w]u16 = undefined;
    const n = f(wz(name, &b), &w, max_w);
    if (n == 0 or n >= max_w) return n;
    return backA(w[0..n], out, cap);
}

pub fn GetShortPathNameA(name: CA, out: ?[*]u8, cap: DWORD) callconv(cc) DWORD {
    return pathCall(files.GetShortPathNameW, name, out, cap);
}

pub fn GetLongPathNameA(name: CA, out: ?[*]u8, cap: DWORD) callconv(cc) DWORD {
    return pathCall(files.GetLongPathNameW, name, out, cap);
}

pub fn MoveFileExA(from: CA, to: CA, flags: DWORD) callconv(cc) BOOL {
    var x: [max_w]u16 = undefined;
    var y: [max_w]u16 = undefined;
    return files.MoveFileExW(wz(from, &x), wz(to, &y), flags);
}

pub fn GetFileAttributesExA(name: CA, level: i32, out: *k.WIN32_FILE_ATTRIBUTE_DATA) callconv(cc) BOOL {
    var b: [max_w]u16 = undefined;
    return files.GetFileAttributesExW(wz(name, &b), level, out);
}

pub fn GetDiskFreeSpaceExA(root: CA, avail: ?*u64, total: ?*u64, free: ?*u64) callconv(cc) BOOL {
    var b: [max_w]u16 = undefined;
    return files.GetDiskFreeSpaceExW(wz(root, &b), avail, total, free);
}

pub fn FindFirstChangeNotificationA(path: CA, subtree: BOOL, filter: DWORD) callconv(cc) HANDLE {
    var b: [max_w]u16 = undefined;
    return files.FindFirstChangeNotificationW(wz(path, &b), subtree, filter);
}

pub fn wideA(s: CA, buf: *[max_w]u16) ?[*:0]const u16 {
    return wz(s, buf);
}
