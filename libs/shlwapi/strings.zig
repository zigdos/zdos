// STRINGS (SHLWAPI's Str* functions, STRRET, SHStrDup); case
// ignored by Windows' simple upper case.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../shlwapi.zig");
const w = zdos.win32;
const cc = core.cc;
const BOOL = w.BOOL;

fn up(comptime C: type, c: C) C {
    return if (C == u16) w.upper(c) else std.ascii.toUpper(c);
}

fn cmp(comptime C: type, a: [*:0]const C, b: [*:0]const C, n: ?usize, fold: bool) i32 {
    var i: usize = 0;
    while (n == null or i < n.?) : (i += 1) {
        const x = if (fold) up(C, a[i]) else a[i];
        const y = if (fold) up(C, b[i]) else b[i];
        if (x != y) return if (x < y) -1 else 1;
        if (x == 0) return 0;
    }
    return 0;
}

pub fn StrCmpW(a: ?[*:0]const u16, b: ?[*:0]const u16) callconv(cc) i32 {
    return cmp(u16, a orelse return -1, b orelse return 1, null, false);
}

pub fn StrCmpIW(a: ?[*:0]const u16, b: ?[*:0]const u16) callconv(cc) i32 {
    return cmp(u16, a orelse return -1, b orelse return 1, null, true);
}

pub fn StrCmpNW(a: ?[*:0]const u16, b: ?[*:0]const u16, n: i32) callconv(cc) i32 {
    return cmp(u16, a orelse return -1, b orelse return 1, @intCast(@max(n, 0)), false);
}

pub fn StrCmpNIW(a: ?[*:0]const u16, b: ?[*:0]const u16, n: i32) callconv(cc) i32 {
    return cmp(u16, a orelse return -1, b orelse return 1, @intCast(@max(n, 0)), true);
}

pub fn StrCmpNA(a: ?[*:0]const u8, b: ?[*:0]const u8, n: i32) callconv(cc) i32 {
    return cmp(u8, a orelse return -1, b orelse return 1, @intCast(@max(n, 0)), false);
}

pub fn StrCmpNIA(a: ?[*:0]const u8, b: ?[*:0]const u8, n: i32) callconv(cc) i32 {
    return cmp(u8, a orelse return -1, b orelse return 1, @intCast(@max(n, 0)), true);
}

pub fn StrCmpA(a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(cc) i32 {
    return cmp(u8, a orelse return -1, b orelse return 1, null, false);
}

pub fn StrCmpIA(a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(cc) i32 {
    return cmp(u8, a orelse return -1, b orelse return 1, null, true);
}

// The C forms (ordinal, not the locale's order): the same here
pub fn StrCmpCA(a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(cc) i32 {
    return StrCmpA(a, b);
}

pub fn StrCmpICA(a: ?[*:0]const u8, b: ?[*:0]const u8) callconv(cc) i32 {
    return StrCmpIA(a, b);
}

pub fn StrCmpCW(a: ?[*:0]const u16, b: ?[*:0]const u16) callconv(cc) i32 {
    return StrCmpW(a, b);
}

pub fn StrCmpICW(a: ?[*:0]const u16, b: ?[*:0]const u16) callconv(cc) i32 {
    return StrCmpIW(a, b);
}

pub fn StrIsIntlEqualW(case: BOOL, a: ?[*:0]const u16, b: ?[*:0]const u16, n: i32) callconv(cc) BOOL {
    return @intFromBool(cmp(u16, a orelse return 0, b orelse return 0, @intCast(@max(n, 0)), case == 0) == 0);
}

pub fn ChrCmpIW(a: u16, b: u16) callconv(cc) BOOL {
    return @intFromBool(w.upper(a) != w.upper(b));
}

fn find(comptime C: type, hay: [*:0]const C, needle: [*:0]const C, fold: bool) ?[*:0]const C {
    const n = std.mem.span(needle);
    if (n.len == 0) return hay;
    var i: usize = 0;
    while (hay[i] != 0) : (i += 1) {
        if (cmp(C, hay + i, needle, n.len, fold) == 0) return hay + i;
    }
    return null;
}

pub fn StrStrW(h: ?[*:0]const u16, n: ?[*:0]const u16) callconv(cc) ?[*:0]const u16 {
    return find(u16, h orelse return null, n orelse return null, false);
}

pub fn StrStrIW(h: ?[*:0]const u16, n: ?[*:0]const u16) callconv(cc) ?[*:0]const u16 {
    return find(u16, h orelse return null, n orelse return null, true);
}

pub fn StrStrA(h: ?[*:0]const u8, n: ?[*:0]const u8) callconv(cc) ?[*:0]const u8 {
    return find(u8, h orelse return null, n orelse return null, false);
}

pub fn StrStrIA(h: ?[*:0]const u8, n: ?[*:0]const u8) callconv(cc) ?[*:0]const u8 {
    return find(u8, h orelse return null, n orelse return null, true);
}

fn chr(comptime C: type, s: [*:0]const C, c: C, fold: bool, last: bool) ?[*:0]const C {
    var found: ?[*:0]const C = null;
    var i: usize = 0;
    while (s[i] != 0) : (i += 1) {
        const hit = if (fold) up(C, s[i]) == up(C, c) else s[i] == c;
        if (hit) {
            if (!last) return s + i;
            found = s + i;
        }
    }
    return found;
}

pub fn StrChrW(s: ?[*:0]const u16, c: u16) callconv(cc) ?[*:0]const u16 {
    return chr(u16, s orelse return null, c, false, false);
}

pub fn StrChrIW(s: ?[*:0]const u16, c: u16) callconv(cc) ?[*:0]const u16 {
    return chr(u16, s orelse return null, c, true, false);
}

pub fn StrChrA(s: ?[*:0]const u8, c: u16) callconv(cc) ?[*:0]const u8 {
    return chr(u8, s orelse return null, @truncate(c), false, false);
}

pub fn StrChrIA(s: ?[*:0]const u8, c: u16) callconv(cc) ?[*:0]const u8 {
    return chr(u8, s orelse return null, @truncate(c), true, false);
}

// The last c before end (null: the string's end)
pub fn StrRChrW(s: ?[*:0]const u16, end: ?[*:0]const u16, c: u16) callconv(cc) ?[*:0]const u16 {
    const st = s orelse return null;
    var found: ?[*:0]const u16 = null;
    var i: usize = 0;
    while (st[i] != 0 and (end == null or @intFromPtr(st + i) < @intFromPtr(end.?))) : (i += 1) {
        if (st[i] == c) found = st + i;
    }
    return found;
}

pub fn StrRChrIW(s: ?[*:0]const u16, end: ?[*:0]const u16, c: u16) callconv(cc) ?[*:0]const u16 {
    const st = s orelse return null;
    var found: ?[*:0]const u16 = null;
    var i: usize = 0;
    while (st[i] != 0 and (end == null or @intFromPtr(st + i) < @intFromPtr(end.?))) : (i += 1) {
        if (w.upper(st[i]) == w.upper(c)) found = st + i;
    }
    return found;
}

pub fn StrPBrkW(s: ?[*:0]const u16, set: ?[*:0]const u16) callconv(cc) ?[*:0]const u16 {
    const st = s orelse return null;
    const chars = std.mem.span(set orelse return null);
    var i: usize = 0;
    while (st[i] != 0) : (i += 1) if (std.mem.indexOfScalar(u16, chars, st[i]) != null) return st + i;
    return null;
}

pub fn StrSpnW(s: ?[*:0]const u16, set: ?[*:0]const u16) callconv(cc) i32 {
    const st = std.mem.span(s orelse return 0);
    const chars = std.mem.span(set orelse return 0);
    var i: usize = 0;
    while (i < st.len and std.mem.indexOfScalar(u16, chars, st[i]) != null) i += 1;
    return @intCast(i);
}

pub fn StrCSpnW(s: ?[*:0]const u16, set: ?[*:0]const u16) callconv(cc) i32 {
    const st = std.mem.span(s orelse return 0);
    const chars = std.mem.span(set orelse return @intCast(st.len));
    var i: usize = 0;
    while (i < st.len and std.mem.indexOfScalar(u16, chars, st[i]) == null) i += 1;
    return @intCast(i);
}

pub fn StrSpnA(s: ?[*:0]const u8, set: ?[*:0]const u8) callconv(cc) i32 {
    const st = std.mem.span(s orelse return 0);
    return @intCast(std.mem.indexOfNone(u8, st, std.mem.span(set orelse return 0)) orelse st.len);
}

pub fn StrCSpnA(s: ?[*:0]const u8, set: ?[*:0]const u8) callconv(cc) i32 {
    const st = std.mem.span(s orelse return 0);
    return @intCast(std.mem.indexOfAny(u8, st, std.mem.span(set orelse return @intCast(st.len))) orelse st.len);
}

// COPYING

pub fn StrCpyW(d: ?[*]u16, s: ?[*:0]const u16) callconv(cc) ?[*]u16 {
    const dst = d orelse return null;
    const src = std.mem.span(s orelse return dst);
    @memcpy(dst[0..src.len], src);
    dst[src.len] = 0;
    return dst;
}

// At most n units with the 0
pub fn StrCpyNW(d: ?[*]u16, s: ?[*:0]const u16, n: i32) callconv(cc) ?[*]u16 {
    const dst = d orelse return null;
    if (n <= 0) return dst;
    const src = std.mem.span(s orelse return dst);
    const k = @min(src.len, @as(usize, @intCast(n - 1)));
    @memcpy(dst[0..k], src[0..k]);
    dst[k] = 0;
    return dst;
}

pub fn StrCatW(d: ?[*:0]u16, s: ?[*:0]const u16) callconv(cc) ?[*:0]u16 {
    const dst = d orelse return null;
    const n = std.mem.len(dst);
    _ = StrCpyW(dst + n, s);
    return dst;
}

// Into a buffer of n units in all
pub fn StrCatBuffW(d: ?[*:0]u16, s: ?[*:0]const u16, n: i32) callconv(cc) ?[*:0]u16 {
    const dst = d orelse return null;
    const used = std.mem.len(dst);
    if (n <= 0 or used >= @as(usize, @intCast(n))) return dst;
    _ = StrCpyNW(dst + used, s, n - @as(i32, @intCast(used)));
    return dst;
}

pub fn StrNCatW(d: ?[*:0]u16, s: ?[*:0]const u16, n: i32) callconv(cc) ?[*:0]u16 {
    const dst = d orelse return null;
    const used = std.mem.len(dst);
    const src = std.mem.span(s orelse return dst);
    const k = @min(src.len, @as(usize, @intCast(@max(n, 0))));
    @memcpy(dst[used..][0..k], src[0..k]);
    dst[used + k] = 0;
    return dst;
}

// LocalAlloc's (LocalFree frees it, as Windows)
pub fn StrDupW(s: ?[*:0]const u16) callconv(cc) ?[*:0]u16 {
    const src = std.mem.span(s orelse return null);
    const k = core.K() orelse return null;
    const h = k.LocalAlloc(0, (src.len + 1) * 2);
    if (h == 0) return null;
    const out: [*]u16 = @ptrFromInt(h);
    @memcpy(out[0..src.len], src);
    out[src.len] = 0;
    return @ptrCast(out);
}

pub fn StrDupA(s: ?[*:0]const u8) callconv(cc) ?[*:0]u8 {
    const src = std.mem.span(s orelse return null);
    const k = core.K() orelse return null;
    const h = k.LocalAlloc(0, src.len + 1);
    if (h == 0) return null;
    const out: [*]u8 = @ptrFromInt(h);
    @memcpy(out[0..src.len], src);
    out[src.len] = 0;
    return @ptrCast(out);
}

// CoTaskMemAlloc's
pub fn SHStrDupW(s: ?[*:0]const u16, out: ?*?[*:0]u16) callconv(cc) i32 {
    const o = out orelse return core.E_INVALIDARG;
    o.* = null;
    const src = std.mem.span(s orelse return core.E_INVALIDARG);
    const ole = core.O() orelse return core.E_OUTOFMEMORY;
    const p: [*]u16 = @ptrCast(@alignCast(ole.CoTaskMemAlloc((src.len + 1) * 2) orelse return core.E_OUTOFMEMORY));
    @memcpy(p[0..src.len], src);
    p[src.len] = 0;
    o.* = @ptrCast(p);
    return 0;
}

pub fn SHStrDupA(s: ?[*:0]const u8, out: ?*?[*:0]u16) callconv(cc) i32 {
    const src = std.mem.span(s orelse return core.E_INVALIDARG);
    var wide: [1024]u16 = undefined;
    const n = w.toWide(src, wide[0 .. wide.len - 1]);
    wide[n] = 0;
    return SHStrDupW(@ptrCast(&wide), out);
}

// NUMBERS

const STIF_SUPPORT_HEX = 1;

fn toInt(comptime C: type, s: [*:0]const C, hex_ok: bool) ?i64 {
    var i: usize = 0;
    while (s[i] == ' ' or s[i] == '\t') i += 1;
    var neg = false;
    if (s[i] == '-' or s[i] == '+') {
        neg = s[i] == '-';
        i += 1;
    }
    var base: u8 = 10;
    if (hex_ok and s[i] == '0' and (s[i + 1] == 'x' or s[i + 1] == 'X')) {
        base = 16;
        i += 2;
    }
    var v: i64 = 0;
    var any = false;
    while (true) : (i += 1) {
        const c = s[i];
        if (c > 127) break;
        const d = std.fmt.charToDigit(@intCast(c), base) catch break;
        v = v *% base +% d;
        any = true;
    }
    if (!any) return null;
    return if (neg) -v else v;
}

pub fn StrToIntW(s: ?[*:0]const u16) callconv(cc) i32 {
    return @truncate(toInt(u16, s orelse return 0, false) orelse 0);
}

pub fn StrToIntA(s: ?[*:0]const u8) callconv(cc) i32 {
    return @truncate(toInt(u8, s orelse return 0, false) orelse 0);
}

pub fn StrToIntExW(s: ?[*:0]const u16, flags: u32, out: ?*i32) callconv(cc) BOOL {
    const v = toInt(u16, s orelse return 0, flags & STIF_SUPPORT_HEX != 0) orelse return 0;
    (out orelse return 0).* = @truncate(v);
    return 1;
}

pub fn StrToIntExA(s: ?[*:0]const u8, flags: u32, out: ?*i32) callconv(cc) BOOL {
    const v = toInt(u8, s orelse return 0, flags & STIF_SUPPORT_HEX != 0) orelse return 0;
    (out orelse return 0).* = @truncate(v);
    return 1;
}

pub fn StrToInt64ExW(s: ?[*:0]const u16, flags: u32, out: ?*i64) callconv(cc) BOOL {
    const v = toInt(u16, s orelse return 0, flags & STIF_SUPPORT_HEX != 0) orelse return 0;
    (out orelse return 0).* = v;
    return 1;
}

// The characters in trim cut from both ends
pub fn StrTrimW(s: ?[*:0]u16, trim: ?[*:0]const u16) callconv(cc) BOOL {
    const st = s orelse return 0;
    const t = std.mem.span(st);
    const r = std.mem.trim(u16, t, std.mem.span(trim orelse return 0));
    if (r.len == t.len) return 0;
    std.mem.copyForwards(u16, st[0..r.len], r);
    st[r.len] = 0;
    return 1;
}

pub fn StrTrimA(s: ?[*:0]u8, trim: ?[*:0]const u8) callconv(cc) BOOL {
    const st = s orelse return 0;
    const t = std.mem.span(st);
    const r = std.mem.trim(u8, t, std.mem.span(trim orelse return 0));
    if (r.len == t.len) return 0;
    std.mem.copyForwards(u8, st[0..r.len], r);
    st[r.len] = 0;
    return 1;
}

// Explorer's order: digits as numbers, the rest case ignored
pub fn StrCmpLogicalW(a: ?[*:0]const u16, b: ?[*:0]const u16) callconv(cc) i32 {
    const x = a orelse return -1;
    const y = b orelse return 1;
    var i: usize = 0;
    var j: usize = 0;
    while (x[i] != 0 and y[j] != 0) {
        const dx = x[i] >= '0' and x[i] <= '9';
        const dy = y[j] >= '0' and y[j] <= '9';
        if (dx and dy) {
            var vx: u64 = 0;
            var vy: u64 = 0;
            while (x[i] >= '0' and x[i] <= '9') : (i += 1) vx = vx *% 10 +% (x[i] - '0');
            while (y[j] >= '0' and y[j] <= '9') : (j += 1) vy = vy *% 10 +% (y[j] - '0');
            if (vx != vy) return if (vx < vy) -1 else 1;
            continue;
        }
        const cx = w.upper(x[i]);
        const cy = w.upper(y[j]);
        if (cx != cy) return if (cx < cy) -1 else 1;
        i += 1;
        j += 1;
    }
    if (x[i] == 0 and y[j] == 0) return 0;
    return if (x[i] == 0) -1 else 1;
}

// "123 bytes", "1.50 KB", "12.3 MB", "123 GB" (three digits shown)
fn byteSize(v: u64, buf: []u8) []const u8 {
    if (v < 1024) return std.fmt.bufPrint(buf, "{d} bytes", .{v}) catch "";
    const units = [_][]const u8{ "KB", "MB", "GB", "TB", "PB", "EB" };
    var f: f64 = @floatFromInt(v);
    var u: usize = 0;
    f /= 1024;
    while (f >= 1000 and u + 1 < units.len) : (u += 1) f /= 1024;
    if (f < 10) return std.fmt.bufPrint(buf, "{d:.2} {s}", .{ @floor(f * 100) / 100, units[u] }) catch "";
    if (f < 100) return std.fmt.bufPrint(buf, "{d:.1} {s}", .{ @floor(f * 10) / 10, units[u] }) catch "";
    return std.fmt.bufPrint(buf, "{d} {s}", .{ @as(u64, @intFromFloat(@floor(f))), units[u] }) catch "";
}

pub fn StrFormatByteSizeW(v: i64, out: ?[*]u16, n: u32) callconv(cc) ?[*]u16 {
    const o = out orelse return null;
    if (n == 0) return o;
    var buf: [40]u8 = undefined;
    const t = byteSize(@intCast(@max(v, 0)), &buf);
    const k = w.toWide(t, o[0 .. n - 1]);
    o[k] = 0;
    return o;
}

pub fn StrFormatByteSize64A(v: i64, out: ?[*]u8, n: u32) callconv(cc) ?[*]u8 {
    const o = out orelse return null;
    if (n == 0) return o;
    var buf: [40]u8 = undefined;
    const t = byteSize(@intCast(@max(v, 0)), &buf);
    const k = @min(t.len, n - 1);
    @memcpy(o[0..k], t[0..k]);
    o[k] = 0;
    return o;
}

pub fn StrFormatByteSizeEx(v: u64, _: u32, out: ?[*]u16, n: u32) callconv(cc) i32 {
    _ = StrFormatByteSizeW(@intCast(@min(v, std.math.maxInt(i64))), out, n);
    return 0;
}

// "12 KB", rounded up, as Explorer's size column
pub fn StrFormatKBSizeW(v: i64, out: ?[*]u16, n: u32) callconv(cc) ?[*]u16 {
    const o = out orelse return null;
    if (n == 0) return o;
    var buf: [40]u8 = undefined;
    const kb = (@as(u64, @intCast(@max(v, 0))) + 1023) / 1024;
    const digits = std.fmt.bufPrint(&buf, "{d}", .{kb}) catch "";
    // thousands grouped, as Windows' English ("1,024 KB"):
    var grouped: [52]u8 = undefined;
    var g: usize = 0;
    for (digits, 0..) |d, i| {
        if (i > 0 and (digits.len - i) % 3 == 0) {
            grouped[g] = ',';
            g += 1;
        }
        grouped[g] = d;
        g += 1;
    }
    @memcpy(grouped[g..][0..3], " KB");
    const k = w.toWide(grouped[0 .. g + 3], o[0 .. n - 1]);
    o[k] = 0;
    return o;
}

// STRRET (the shell's names): to a buffer, or a COM copy

const STRRET = extern struct { uType: u32, data: extern union { pOleStr: ?[*:0]u16, uOffset: u32, cStr: [260]u8 } };

fn retText(sr: *STRRET, pidl: ?*const anyopaque, buf: []u16) ?[]const u16 {
    switch (sr.uType) {
        0 => { // STRRET_WSTR
            const p = sr.data.pOleStr orelse return null;
            const t = std.mem.span(p);
            const k = @min(t.len, buf.len);
            @memcpy(buf[0..k], t[0..k]);
            if (core.O()) |ole| ole.CoTaskMemFree(p);
            sr.data.pOleStr = null;
            return buf[0..k];
        },
        1 => { // STRRET_OFFSET: bytes into the item ID list
            const base: [*]const u8 = @ptrCast(pidl orelse return null);
            const t = std.mem.span(@as([*:0]const u8, @ptrCast(base + sr.data.uOffset)));
            const k = w.toWide(t, buf);
            return buf[0..k];
        },
        2 => { // STRRET_CSTR
            const t = std.mem.sliceTo(&sr.data.cStr, 0);
            const k = w.toWide(t, buf);
            return buf[0..k];
        },
        else => return null,
    }
}

pub fn StrRetToBufW(sr: ?*anyopaque, pidl: ?*const anyopaque, out: ?[*]u16, n: u32) callconv(cc) i32 {
    const r: *STRRET = @ptrCast(@alignCast(sr orelse return core.E_INVALIDARG));
    const o = out orelse return core.E_INVALIDARG;
    if (n == 0) return core.E_INVALIDARG;
    var buf: [1024]u16 = undefined;
    const t = retText(r, pidl, &buf) orelse return core.E_FAIL;
    const k = @min(t.len, n - 1);
    @memcpy(o[0..k], t[0..k]);
    o[k] = 0;
    return 0;
}

pub fn StrRetToStrW(sr: ?*anyopaque, pidl: ?*const anyopaque, out: ?*?[*:0]u16) callconv(cc) i32 {
    const r: *STRRET = @ptrCast(@alignCast(sr orelse return core.E_INVALIDARG));
    var buf: [1024]u16 = undefined;
    const t = retText(r, pidl, &buf) orelse return core.E_FAIL;
    buf[@min(t.len, buf.len - 1)] = 0;
    return SHStrDupW(@ptrCast(&buf), out);
}

// UNITS BETWEEN WIDTHS (Windows' SHAnsiToUnicode: UTF-8 here)

pub fn SHAnsiToUnicode(s: ?[*:0]const u8, out: ?[*]u16, n: i32) callconv(cc) i32 {
    const o = out orelse return 0;
    if (n <= 0) return 0;
    const k = w.toWide(std.mem.span(s orelse return 0), o[0..@intCast(n - 1)]);
    o[k] = 0;
    return @intCast(k + 1);
}

pub fn SHUnicodeToAnsi(s: ?[*:0]const u16, out: ?[*]u8, n: i32) callconv(cc) i32 {
    const o = out orelse return 0;
    if (n <= 0) return 0;
    const t = w.fromWide(s orelse return 0, -1, o[0..@intCast(n - 1)]);
    o[t.len] = 0;
    return @intCast(t.len + 1);
}
