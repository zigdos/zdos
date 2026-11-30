// TEXT: code pages (ANSI is UTF-8; OEM 437, as old archives' names are;
// also 1252, Latin-1, ASCII), Windows' string functions, case for Latin,
// Greek and Cyrillic, one locale: en-US
const std = @import("std");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const E = kern.E;
const a = kern.a;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const UINT = k.UINT;
const WORD = k.WORD;

pub const CP_UTF8: UINT = 65001;
const oem: UINT = 437;

// CP_ACP, CP_OEMCP ... as the code page they stand for
pub fn resolved(cp: UINT) UINT {
    return resolve(cp);
}

fn resolve(cp: UINT) UINT {
    return switch (cp) {
        0, 3 => CP_UTF8, // CP_ACP, CP_THREAD_ACP
        1 => oem, // CP_OEMCP
        2, 42 => 28591, // CP_MACCP, CP_SYMBOL: as Latin-1
        else => cp,
    };
}

const cp437_high = [128]u16{
    0x00C7, 0x00FC, 0x00E9, 0x00E2, 0x00E4, 0x00E0, 0x00E5, 0x00E7, 0x00EA, 0x00EB, 0x00E8, 0x00EF, 0x00EE, 0x00EC, 0x00C4, 0x00C5,
    0x00C9, 0x00E6, 0x00C6, 0x00F4, 0x00F6, 0x00F2, 0x00FB, 0x00F9, 0x00FF, 0x00D6, 0x00DC, 0x00A2, 0x00A3, 0x00A5, 0x20A7, 0x0192,
    0x00E1, 0x00ED, 0x00F3, 0x00FA, 0x00F1, 0x00D1, 0x00AA, 0x00BA, 0x00BF, 0x2310, 0x00AC, 0x00BD, 0x00BC, 0x00A1, 0x00AB, 0x00BB,
    0x2591, 0x2592, 0x2593, 0x2502, 0x2524, 0x2561, 0x2562, 0x2556, 0x2555, 0x2563, 0x2551, 0x2557, 0x255D, 0x255C, 0x255B, 0x2510,
    0x2514, 0x2534, 0x252C, 0x251C, 0x2500, 0x253C, 0x255E, 0x255F, 0x255A, 0x2554, 0x2569, 0x2566, 0x2560, 0x2550, 0x256C, 0x2567,
    0x2568, 0x2564, 0x2565, 0x2559, 0x2558, 0x2552, 0x2553, 0x256B, 0x256A, 0x2518, 0x250C, 0x2588, 0x2584, 0x258C, 0x2590, 0x2580,
    0x03B1, 0x00DF, 0x0393, 0x03C0, 0x03A3, 0x03C3, 0x00B5, 0x03C4, 0x03A6, 0x0398, 0x03A9, 0x03B4, 0x221E, 0x03C6, 0x03B5, 0x2229,
    0x2261, 0x00B1, 0x2265, 0x2264, 0x2320, 0x2321, 0x00F7, 0x2248, 0x00B0, 0x2219, 0x00B7, 0x221A, 0x207F, 0x00B2, 0x25A0, 0x00A0,
};

// 0x80-0x9F of 1252; the rest is Latin-1 (undefined ones as themselves)
const cp1252_80 = [32]u16{
    0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
    0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
};

fn singleByte(cp: UINT) bool {
    return cp == 437 or cp == 1252 or cp == 28591 or cp == 20127;
}

fn byteToUnit(cp: UINT, b: u8) u16 {
    if (b < 0x80) return b;
    return switch (cp) {
        437 => cp437_high[b - 0x80],
        1252 => if (b < 0xA0) cp1252_80[b - 0x80] else b,
        20127 => '?',
        else => b,
    };
}

fn unitToByte(cp: UINT, u: u16) ?u8 {
    if (u < 0x80) return @intCast(u);
    switch (cp) {
        437 => for (cp437_high, 0..) |v, i| {
            if (v == u) return @intCast(0x80 + i);
        },
        1252 => {
            if (u >= 0xA0 and u <= 0xFF) return @intCast(u);
            for (cp1252_80, 0..) |v, i| if (v == u) return @intCast(0x80 + i);
        },
        28591 => if (u <= 0xFF) return @intCast(u),
        else => {},
    }
    return null;
}

pub fn GetACP() callconv(cc) UINT {
    return CP_UTF8;
}

pub fn GetOEMCP() callconv(cc) UINT {
    return oem;
}

pub fn IsValidCodePage(cp: UINT) callconv(cc) BOOL {
    const r = resolve(cp);
    return @intFromBool(r == CP_UTF8 or singleByte(r));
}

pub fn GetCPInfo(cp: UINT, out: *k.CPINFO) callconv(cc) BOOL {
    const r = resolve(cp);
    if (r != CP_UTF8 and !singleByte(r)) return kern.failWith(E.INVALID_PARAMETER);
    out.* = .{ .MaxCharSize = if (r == CP_UTF8) 4 else 1, .DefaultChar = .{ '?', 0 }, .LeadByte = @splat(0) };
    return 1;
}

const MB_ERR_INVALID_CHARS: DWORD = 0x8;

pub fn MultiByteToWideChar(cp_in: UINT, flags: DWORD, src: ?[*]const u8, len_in: i32, dst: ?[*]u16, cap: i32) callconv(cc) i32 {
    const s = src orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    const len: usize = if (len_in < 0) std.mem.len(@as([*:0]const u8, @ptrCast(s))) + 1 else @intCast(len_in);
    const cp = resolve(cp_in);
    if (cp != CP_UTF8 and !singleByte(cp)) return @intCast(kern.failWith(E.INVALID_PARAMETER));
    const room: usize = if (cap > 0) @intCast(cap) else 0;
    var n: usize = 0;
    var i: usize = 0;
    while (i < len) {
        var units: [2]u16 = undefined;
        var count: usize = 1;
        if (cp != CP_UTF8) {
            units[0] = byteToUnit(cp, s[i]);
            i += 1;
        } else {
            const b = s[i];
            const want: usize = std.unicode.utf8ByteSequenceLength(b) catch 0;
            const cp_dec: ?u21 = if (want == 0 or i + want > len) null else std.unicode.utf8Decode(s[i .. i + want]) catch null;
            if (cp_dec) |c| {
                i += want;
                if (c >= 0x10000) {
                    units = .{ @intCast(0xD800 + ((c - 0x10000) >> 10)), @intCast(0xDC00 + ((c - 0x10000) & 0x3FF)) };
                    count = 2;
                } else units[0] = @intCast(c);
            } else {
                if (flags & MB_ERR_INVALID_CHARS != 0) return @intCast(kern.failWith(E.NO_UNICODE_TRANSLATION));
                units[0] = 0xFFFD;
                i += 1;
            }
        }
        if (room > 0) {
            if (n + count > room) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
            @memcpy(dst.?[n .. n + count], units[0..count]);
        }
        n += count;
    }
    return @intCast(n);
}

pub fn WideCharToMultiByte(cp_in: UINT, _: DWORD, src: ?[*]const u16, len_in: i32, dst: ?[*]u8, cap: i32, def: ?[*:0]const u8, used: ?*BOOL) callconv(cc) i32 {
    const s = src orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    const len: usize = if (len_in < 0) zdos.win32.wideLen(s) + 1 else @intCast(len_in);
    const cp = resolve(cp_in);
    if (cp != CP_UTF8 and !singleByte(cp)) return @intCast(kern.failWith(E.INVALID_PARAMETER));
    if (used) |u| u.* = 0;
    const room: usize = if (cap > 0) @intCast(cap) else 0;
    const dflt: u8 = if (def) |d| d[0] else '?';
    var n: usize = 0;
    var i: usize = 0;
    while (i < len) {
        var bytes: [4]u8 = undefined;
        var count: usize = 1;
        const u = s[i];
        i += 1;
        if (cp == CP_UTF8) {
            var c: u21 = u;
            if (u >= 0xD800 and u < 0xDC00 and i < len and s[i] >= 0xDC00 and s[i] < 0xE000) {
                c = 0x10000 + ((@as(u21, u) - 0xD800) << 10) + (s[i] - 0xDC00);
                i += 1;
            } else if (u >= 0xD800 and u < 0xE000) c = 0xFFFD;
            count = std.unicode.utf8Encode(c, &bytes) catch 1;
        } else {
            bytes[0] = unitToByte(cp, u) orelse blk: {
                if (used) |p| p.* = 1;
                break :blk dflt;
            };
        }
        if (room > 0) {
            if (n + count > room) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
            @memcpy(dst.?[n .. n + count], bytes[0..count]);
        }
        n += count;
    }
    return @intCast(n);
}

// CASE: win32.zig's (USER's CharUpper too)
pub const upper = zdos.win32.upper;
pub const lower = zdos.win32.lower;

// STRINGS: lstr*, comparisons, mapping

pub fn lstrlenW(s: ?[*:0]const u16) callconv(cc) i32 {
    return @intCast(zdos.win32.wideLen(s orelse return 0));
}

pub fn lstrlenA(s: ?[*:0]const u8) callconv(cc) i32 {
    return @intCast(std.mem.len(s orelse return 0));
}

pub fn lstrcpyW(d: ?[*]u16, s: ?[*:0]const u16) callconv(cc) ?[*]u16 {
    const src = s orelse return null;
    const n = zdos.win32.wideLen(src);
    @memcpy(d.?[0 .. n + 1], src[0 .. n + 1]);
    return d;
}

pub fn lstrcpyA(d: ?[*]u8, s: ?[*:0]const u8) callconv(cc) ?[*]u8 {
    const src = s orelse return null;
    const n = std.mem.len(src);
    @memcpy(d.?[0 .. n + 1], src[0 .. n + 1]);
    return d;
}

pub fn lstrcpynW(d: ?[*]u16, s: ?[*:0]const u16, max: i32) callconv(cc) ?[*]u16 {
    if (max <= 0) return d;
    const src = s orelse return null;
    const n = @min(zdos.win32.wideLen(src), @as(usize, @intCast(max)) - 1);
    @memcpy(d.?[0..n], src[0..n]);
    d.?[n] = 0;
    return d;
}

pub fn lstrcpynA(d: ?[*]u8, s: ?[*:0]const u8, max: i32) callconv(cc) ?[*]u8 {
    if (max <= 0) return d;
    const src = s orelse return null;
    const n = @min(std.mem.len(src), @as(usize, @intCast(max)) - 1);
    @memcpy(d.?[0..n], src[0..n]);
    d.?[n] = 0;
    return d;
}

pub fn lstrcatW(d: ?[*]u16, s: ?[*:0]const u16) callconv(cc) ?[*]u16 {
    const at = zdos.win32.wideLen(@ptrCast(d orelse return null));
    _ = lstrcpyW(d.? + at, s);
    return d;
}

pub fn lstrcatA(d: ?[*]u8, s: ?[*:0]const u8) callconv(cc) ?[*]u8 {
    const at = std.mem.len(@as([*:0]u8, @ptrCast(d orelse return null)));
    _ = lstrcpyA(d.? + at, s);
    return d;
}

// WORD SORT (CompareString, lstrcmp, sort keys), as Windows' default
// table: spaces and punctuation, then digits, then letters; a letter
// with an accent as its base letter (é as e), accents then case
// (a before A) deciding only between otherwise equal strings

const Weight = struct { main: u32, accent: u8 = 0, capital: bool = false };

// Latin-1's letters' base letters (À to ÿ): their accents in order
const latin1_base = "AAAAAAACEEEEIIIIDNOOOOO\x00OUUUUY\x00SAAAAAAACEEEEIIIIDNOOOOO\x00OUUUUY\x00Y";

fn weight(c: u16) Weight {
    var base = c;
    var accent: u8 = 0;
    if (c >= 0xC0 and c <= 0xFF and latin1_base[c - 0xC0] != 0) {
        base = latin1_base[c - 0xC0];
        accent = @intCast((c - 0xC0) % 32 % 8 + 1);
    }
    const up = upper(base);
    // letters without case too (Greek's block on):
    const letter = up != lower(base) or accent != 0 or c >= 0x370;
    if (letter) return .{ .main = 0x30000 | @as(u32, up), .accent = accent, .capital = upper(c) == c and lower(c) != c };
    if (c >= '0' and c <= '9') return .{ .main = 0x20000 | @as(u32, c) };
    return .{ .main = 0x10000 | @as(u32, c) };
}

const NORM_IGNORENONSPACE: DWORD = 0x2;

fn wordSort(x: []const u16, y: []const u16, flags: DWORD) i32 {
    const n = @min(x.len, y.len);
    for (0..n) |i| {
        const p = weight(x[i]).main;
        const q = weight(y[i]).main;
        if (p != q) return if (p < q) -1 else 1;
    }
    if (x.len != y.len) return if (x.len < y.len) -1 else 1;
    if (flags & NORM_IGNORENONSPACE == 0) for (0..n) |i| {
        const p = weight(x[i]).accent;
        const q = weight(y[i]).accent;
        if (p != q) return if (p < q) -1 else 1;
    };
    if (flags & (NORM_IGNORECASE | LINGUISTIC_IGNORECASE) == 0) for (0..n) |i| {
        const p = weight(x[i]).capital;
        const q = weight(y[i]).capital;
        if (p != q) return if (q) -1 else 1;
    };
    return 0;
}

// An 8-bit string's as Latin-1 (Windows-1252's letters)
fn wordSortA(x: []const u8, y: []const u8, flags: DWORD) i32 {
    var bx: [512]u16 = undefined;
    var by: [512]u16 = undefined;
    const nx = @min(x.len, bx.len);
    const ny = @min(y.len, by.len);
    for (x[0..nx], 0..) |c, i| bx[i] = c;
    for (y[0..ny], 0..) |c, i| by[i] = c;
    return wordSort(bx[0..nx], by[0..ny], flags);
}

// Code by code (CompareStringOrdinal)
fn order(x: []const u16, y: []const u16, fold: bool) i32 {
    const n = @min(x.len, y.len);
    for (0..n) |i| {
        const p = if (fold) upper(x[i]) else x[i];
        const q = if (fold) upper(y[i]) else y[i];
        if (p != q) return if (p < q) -1 else 1;
    }
    return if (x.len < y.len) -1 else if (x.len > y.len) 1 else 0;
}

pub fn lstrcmpW(x: ?[*:0]const u16, y: ?[*:0]const u16) callconv(cc) i32 {
    return wordSort(kern.spanW(x), kern.spanW(y), 0);
}

pub fn lstrcmpiW(x: ?[*:0]const u16, y: ?[*:0]const u16) callconv(cc) i32 {
    return wordSort(kern.spanW(x), kern.spanW(y), NORM_IGNORECASE);
}

pub fn lstrcmpA(x: ?[*:0]const u8, y: ?[*:0]const u8) callconv(cc) i32 {
    return wordSortA(if (x) |p| std.mem.span(p) else "", if (y) |p| std.mem.span(p) else "", 0);
}

pub fn lstrcmpiA(x: ?[*:0]const u8, y: ?[*:0]const u8) callconv(cc) i32 {
    return wordSortA(if (x) |p| std.mem.span(p) else "", if (y) |p| std.mem.span(p) else "", NORM_IGNORECASE);
}

fn sliceW(p: ?[*]const u16, n: i32) []const u16 {
    const s = p orelse return &.{};
    if (n < 0) return s[0..zdos.win32.wideLen(@ptrCast(s))];
    return s[0..@intCast(n)];
}

const NORM_IGNORECASE: DWORD = 0x1;
const LINGUISTIC_IGNORECASE: DWORD = 0x10;

// CSTR_LESS_THAN 1, CSTR_EQUAL 2, CSTR_GREATER_THAN 3
pub fn CompareStringW(_: DWORD, flags: DWORD, x: ?[*]const u16, nx: i32, y: ?[*]const u16, ny: i32) callconv(cc) i32 {
    return wordSort(sliceW(x, nx), sliceW(y, ny), flags) + 2;
}

pub fn CompareStringOrdinal(x: ?[*]const u16, nx: i32, y: ?[*]const u16, ny: i32, fold: BOOL) callconv(cc) i32 {
    return order(sliceW(x, nx), sliceW(y, ny), fold != 0) + 2;
}

const LCMAP_LOWERCASE: DWORD = 0x100;
const LCMAP_UPPERCASE: DWORD = 0x200;
const LCMAP_SORTKEY: DWORD = 0x400;

pub fn LCMapStringW(_: DWORD, flags: DWORD, src: ?[*]const u16, n: i32, dst: ?[*]u16, cap: i32) callconv(cc) i32 {
    const s = sliceW(src, n);
    const with_zero = n < 0;
    if (flags & LCMAP_SORTKEY != 0) {
        // the word sort's weights, compared as bytes in its order
        // and none 0 (programs strcmp them): main ones (4 bytes
        // each), 1, accents, 1, capitals, 0
        const need: usize = s.len * 6 + 3;
        if (cap == 0) return @intCast(need);
        if (need > @as(usize, @intCast(cap))) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
        const out: [*]u8 = @ptrCast(dst.?);
        var at: usize = 0;
        for (s) |c| {
            const m = weight(c).main;
            out[at] = @intCast(m >> 16); // the class, 1 to 3
            out[at + 1] = @intCast((m >> 9 & 0x7F) + 1);
            out[at + 2] = @intCast((m >> 2 & 0x7F) + 1);
            out[at + 3] = @intCast((m & 3) + 1);
            at += 4;
        }
        out[at] = 1;
        at += 1;
        for (s) |c| {
            out[at] = if (flags & NORM_IGNORENONSPACE != 0) 2 else weight(c).accent + 2;
            at += 1;
        }
        out[at] = 1;
        at += 1;
        for (s) |c| {
            out[at] = if (flags & (NORM_IGNORECASE | LINGUISTIC_IGNORECASE) == 0 and weight(c).capital) 3 else 2;
            at += 1;
        }
        out[at] = 0;
        return @intCast(need);
    }
    const need = s.len + @intFromBool(with_zero);
    if (cap == 0) return @intCast(need);
    if (need > @as(usize, @intCast(cap))) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    for (s, 0..) |c, i| dst.?[i] = if (flags & LCMAP_UPPERCASE != 0) upper(c) else if (flags & LCMAP_LOWERCASE != 0) lower(c) else c;
    if (with_zero) dst.?[s.len] = 0;
    return @intCast(need);
}

pub fn LCMapStringEx(_: ?[*:0]const u16, flags: DWORD, src: ?[*]const u16, n: i32, dst: ?[*]u16, cap: i32, _: ?*anyopaque, _: ?*anyopaque, _: usize) callconv(cc) i32 {
    return LCMapStringW(0x409, flags, src, n, dst, cap);
}

const C1_UPPER: WORD = 0x1;
const C1_LOWER: WORD = 0x2;
const C1_DIGIT: WORD = 0x4;
const C1_SPACE: WORD = 0x8;
const C1_PUNCT: WORD = 0x10;
const C1_CNTRL: WORD = 0x20;
const C1_BLANK: WORD = 0x40;
const C1_XDIGIT: WORD = 0x80;
const C1_ALPHA: WORD = 0x100;
const C1_DEFINED: WORD = 0x200;

fn ctype1(c: u16) WORD {
    var t: WORD = C1_DEFINED;
    if (c < 0x20 or c == 0x7F or (c >= 0x80 and c < 0xA0)) t |= C1_CNTRL;
    if (c == ' ' or c == '\t' or c == 0xA0 or c == 0x3000) t |= C1_BLANK | C1_SPACE;
    if (c >= 0x09 and c <= 0x0D) t |= C1_SPACE;
    if (c >= '0' and c <= '9') t |= C1_DIGIT | C1_XDIGIT;
    if ((c >= 'a' and c <= 'f') or (c >= 'A' and c <= 'F')) t |= C1_XDIGIT;
    if (upper(c) != c) t |= C1_LOWER | C1_ALPHA;
    if (lower(c) != c) t |= C1_UPPER | C1_ALPHA;
    if (c == 0xDF or c == 0xAA or c == 0xBA or (c >= 0x370 and c <= 0x3FF) or (c >= 0x400 and c <= 0x4FF) or (c >= 0x4E00 and c <= 0x9FFF) or (c >= 0x3040 and c <= 0x30FF) or (c >= 0xAC00 and c <= 0xD7A3)) t |= C1_ALPHA;
    if (c > 0x20 and c < 0x7F and t & (C1_ALPHA | C1_DIGIT) == 0) t |= C1_PUNCT;
    if (c >= 0xA1 and c <= 0xBF and c != 0xAA and c != 0xBA) t |= C1_PUNCT;
    return t;
}

// CT_CTYPE1; CT_CTYPE2 and 3 give 0
pub fn GetStringTypeW(kind: DWORD, src: ?[*]const u16, n: i32, out: ?[*]WORD) callconv(cc) BOOL {
    const s = sliceW(src, n);
    const o = out orelse return kern.failWith(E.INVALID_PARAMETER);
    for (s, 0..) |c, i| o[i] = if (kind == 1) ctype1(c) else 0;
    return 1;
}

// LOCALES: en-US (0x409) for all

const LOCALE_RETURN_NUMBER: DWORD = 0x20000000;

const days = [7][]const u8{ "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" };
const months = [12][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };

// Day and month names: LOCALE_SDAYNAME1 (Monday) ... LOCALE_SSHORTESTDAYNAME7
fn nameInfo(kind: DWORD) ?[]const u8 {
    return switch (kind) {
        0x2A...0x30 => days[kind - 0x2A],
        0x31...0x37 => days[kind - 0x31][0..3],
        0x38...0x43 => months[kind - 0x38],
        0x44...0x4F => months[kind - 0x44][0..3],
        0x60...0x66 => days[kind - 0x60][0..2],
        0x100E, 0x100F => "", // the 13th month
        else => null,
    };
}

fn localeInfo(kind: DWORD) ?[]const u8 {
    if (nameInfo(kind)) |n| return n;
    return switch (kind) {
        0x01 => "0409", // LOCALE_ILANGUAGE
        0x02 => "English (United States)", // LOCALE_SLANGUAGE
        0x03 => "ENU", // LOCALE_SABBREVLANGNAME
        0x04 => "English", // LOCALE_SNATIVELANGNAME
        0x05 => "1", // LOCALE_ICOUNTRY
        0x06 => "United States", // LOCALE_SCOUNTRY
        0x07 => "USA", // LOCALE_SABBREVCTRYNAME
        0x0B => "437", // LOCALE_IDEFAULTCODEPAGE
        0x0C => ",", // LOCALE_SLIST
        0x0D => "1", // LOCALE_IMEASURE
        0x0E => ".", // LOCALE_SDECIMAL
        0x0F => ",", // LOCALE_STHOUSAND
        0x10 => "3;0", // LOCALE_SGROUPING
        0x11 => "2", // LOCALE_IDIGITS
        0x12 => "1", // LOCALE_ILZERO
        0x13 => "0123456789", // LOCALE_SNATIVEDIGITS
        0x14 => "$", // LOCALE_SCURRENCY
        0x15 => "USD", // LOCALE_SINTLSYMBOL
        0x16 => ".", // LOCALE_SMONDECIMALSEP
        0x17 => ",", // LOCALE_SMONTHOUSANDSEP
        0x18 => "3;0", // LOCALE_SMONGROUPING
        0x19 => "2", // LOCALE_ICURRDIGITS
        0x1B => "0", // LOCALE_ICURRENCY
        0x1C => "0", // LOCALE_INEGCURR
        0x1D => "/", // LOCALE_SDATE
        0x1E => ":", // LOCALE_STIME
        0x1F => "M/d/yyyy", // LOCALE_SSHORTDATE
        0x20 => "dddd, MMMM d, yyyy", // LOCALE_SLONGDATE
        0x21 => "0", // LOCALE_IDATE
        0x23 => "0", // LOCALE_ITIME
        0x28 => "AM", // LOCALE_S1159
        0x29 => "PM", // LOCALE_S2359
        0x50 => "", // LOCALE_SPOSITIVESIGN
        0x51 => "-", // LOCALE_SNEGATIVESIGN
        0x79 => "h:mm tt", // LOCALE_SSHORTTIME
        0x1006 => "MMMM yyyy", // LOCALE_SYEARMONTH
        0x59 => "en", // LOCALE_SISO639LANGNAME
        0x5A => "US", // LOCALE_SISO3166CTRYNAME
        0x5C => "en-US", // LOCALE_SNAME
        0x1001 => "English", // LOCALE_SENGLANGUAGE
        0x1002 => "United States", // LOCALE_SENGCOUNTRY
        0x1003 => "h:mm:ss tt", // LOCALE_STIMEFORMAT
        0x1004 => "65001", // LOCALE_IDEFAULTANSICODEPAGE
        0x100C => "6", // LOCALE_IFIRSTDAYOFWEEK
        else => null,
    };
}

pub fn GetLocaleInfoW(_: DWORD, kind_in: DWORD, out: ?[*]u16, cap: i32) callconv(cc) i32 {
    const kind = kind_in & ~@as(DWORD, 0x80000000 | LOCALE_RETURN_NUMBER);
    // ERROR_INVALID_FLAGS:
    const v = localeInfo(kind) orelse return @intCast(kern.failWith(1004));
    if (kind_in & LOCALE_RETURN_NUMBER != 0) {
        if (cap == 0) return 2;
        if (cap < 2) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
        const n = std.fmt.parseInt(u32, v, if (kind == 0x01) 16 else 10) catch 0;
        @as(*align(1) u32, @ptrCast(out.?)).* = n;
        return 2;
    }
    const need: i32 = @intCast(v.len + 1);
    if (cap == 0) return need;
    if (cap < need) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    _ = zdos.win32.toWide(v, out.?[0..@intCast(need)]);
    return need;
}

pub fn GetLocaleInfoA(_: DWORD, kind_in: DWORD, out: ?[*]u8, cap: i32) callconv(cc) i32 {
    const kind = kind_in & ~@as(DWORD, 0x80000000 | LOCALE_RETURN_NUMBER);
    const v = localeInfo(kind) orelse return @intCast(kern.failWith(1004));
    const need: i32 = @intCast(v.len + 1);
    if (cap == 0) return need;
    if (cap < need) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    @memcpy(out.?[0..v.len], v);
    out.?[v.len] = 0;
    return need;
}

pub fn IsValidLocale(lcid: DWORD, _: DWORD) callconv(cc) BOOL {
    return @intFromBool(switch (lcid & 0xFFFF) {
        0x409, 0x7F, 0x400, 0x800, 0 => true,
        else => false,
    });
}

pub fn EnumSystemLocalesW(f: k.LOCALE_ENUM, _: DWORD) callconv(cc) BOOL {
    var name = [_:0]u16{ '0', '0', '0', '0', '0', '4', '0', '9' };
    _ = f(&name);
    return 1;
}

pub fn GetSystemDefaultLangID() callconv(cc) WORD {
    return 0x409;
}

pub fn GetUserDefaultLangID() callconv(cc) WORD {
    return 0x409;
}

pub fn GetSystemDefaultLCID() callconv(cc) DWORD {
    return 0x409;
}

pub fn GetUserDefaultLCID() callconv(cc) DWORD {
    return 0x409;
}

// The program's, not each thread's: what SetThreadLocale set
var thread_locale: DWORD = 0x409;

pub fn GetThreadLocale() callconv(cc) DWORD {
    return thread_locale;
}

pub fn SetThreadLocale(lcid: DWORD) callconv(cc) BOOL {
    if (IsValidLocale(lcid, 0) == 0) return kern.failWith(E.INVALID_PARAMETER);
    thread_locale = lcid;
    return 1;
}

// The locale's name counts no more than the LCID does here
pub fn CompareStringEx(_: ?[*:0]const u16, flags: DWORD, x: ?[*]const u16, nx: i32, y: ?[*]const u16, ny: i32, _: ?*anyopaque, _: ?*anyopaque, _: isize) callconv(cc) i32 {
    return CompareStringW(0, flags, x, nx, y, ny);
}

pub fn GetStringTypeExW(_: DWORD, kind: DWORD, src: ?[*]const u16, n: i32, out: ?[*]WORD) callconv(cc) BOOL {
    return GetStringTypeW(kind, src, n, out);
}

// NUMBERS AND MONEY AS TEXT (GetNumberFormat, GetCurrencyFormat):
// a plain number ("-1234.5") laid out as the locale's (en-US) or as
// NUMBERFMT / CURRENCYFMT say

fn Fmt(comptime S: type) type {
    return extern struct {
        NumDigits: u32,
        LeadingZero: u32,
        Grouping: u32,
        lpDecimalSep: S,
        lpThousandSep: S,
        NegativeOrder: u32,
    };
}

fn CurFmt(comptime S: type) type {
    return extern struct {
        NumDigits: u32,
        LeadingZero: u32,
        Grouping: u32,
        lpDecimalSep: S,
        lpThousandSep: S,
        NegativeOrder: u32,
        PositiveOrder: u32,
        lpCurrencySymbol: S,
    };
}

const Layout = struct {
    digits: u32 = 2,
    leading_zero: bool = true,
    grouping: u32 = 3,
    decimal: []const u8 = ".",
    thousand: []const u8 = ",",
    negative: u32 = 1,
    positive: u32 = 0,
    symbol: []const u8 = "$",
};

// The number's digits, rounded to n decimals, grouped; null: not a
// number
fn body(value: []const u8, l: Layout, out: *std.ArrayListUnmanaged(u8)) ?bool {
    var v = value;
    var neg = false;
    if (v.len > 0 and v[0] == '-') {
        neg = true;
        v = v[1..];
    }
    const dot = std.mem.indexOfScalar(u8, v, '.');
    const int = if (dot) |d| v[0..d] else v;
    const frac = if (dot) |d| v[d + 1 ..] else "";
    if (int.len == 0 and frac.len == 0) return null;
    for (int) |c| if (!std.ascii.isDigit(c)) return null;
    for (frac) |c| if (!std.ascii.isDigit(c)) return null;
    // digits (integer part then l.digits of the fraction), rounded:
    var ds: [96]u8 = undefined;
    if (int.len + l.digits + 1 > ds.len) return null;
    var n: usize = 0;
    for (int) |c| {
        ds[n] = c;
        n += 1;
    }
    for (0..l.digits) |i| {
        ds[n] = if (i < frac.len) frac[i] else '0';
        n += 1;
    }
    if (frac.len > l.digits and frac[l.digits] >= '5') {
        var i = n;
        while (i > 0) {
            i -= 1;
            if (ds[i] == '9') {
                ds[i] = '0';
                continue;
            }
            ds[i] += 1;
            break;
        } else {
            std.mem.copyBackwards(u8, ds[1 .. n + 1], ds[0..n]);
            ds[0] = '1';
            n += 1;
        }
    }
    var int_len = n - l.digits;
    // leading zeros away (one kept per LeadingZero):
    var start: usize = 0;
    while (start + 1 < int_len and ds[start] == '0') start += 1;
    int_len -= start;
    var all_zero = true;
    for (ds[start..n]) |c| if (c != '0') {
        all_zero = false;
    };
    const idig = ds[start .. start + int_len];
    // groups from the right, Grouping's digits ("32": 3, then 2s;
    // a last 0: no repeat):
    var sizes: [8]u32 = undefined;
    var ns: usize = 0;
    var g = l.grouping;
    var gd: [10]u32 = undefined;
    var ng: usize = 0;
    if (g == 0) gd[0] = 0 else while (g > 0) : (g /= 10) {
        gd[ng] = g % 10;
        ng += 1;
    }
    if (ng == 0) ng = 1;
    var i = ng;
    while (i > 0 and ns < sizes.len) {
        i -= 1;
        sizes[ns] = gd[i];
        ns += 1;
    }
    const repeat = sizes[ns - 1] != 0;
    // the integer part's group marks, left to right:
    var marks: [96]bool = @splat(false);
    var pos = idig.len;
    var si: usize = 0;
    while (true) {
        const size = if (si < ns) sizes[si] else if (repeat) sizes[ns - 1] else 0;
        if (size == 0 or pos <= size) break;
        pos -= size;
        marks[pos] = true;
        si += 1;
    }
    if (!(idig.len == 1 and idig[0] == '0' and !l.leading_zero and l.digits > 0)) {
        for (idig, 0..) |c, k_| {
            if (marks[k_]) out.appendSlice(a, l.thousand) catch return null;
            out.append(a, c) catch return null;
        }
    }
    if (l.digits > 0) {
        out.appendSlice(a, l.decimal) catch return null;
        out.appendSlice(a, ds[n - l.digits .. n]) catch return null;
    }
    return neg and !all_zero;
}

fn numberText(value: []const u8, l: Layout, out: *std.ArrayListUnmanaged(u8)) bool {
    var num: std.ArrayListUnmanaged(u8) = .empty;
    defer num.deinit(a);
    const neg = body(value, l, &num) orelse return false;
    const w = out.writer(a);
    if (!neg) {
        w.writeAll(num.items) catch return false;
        return true;
    }
    // NegativeOrder's forms, (1.1) -1.1 - 1.1 1.1- 1.1 -:
    const pats = [_][]const u8{ "(#)", "-#", "- #", "#-", "# -" };
    const pat = pats[@min(l.negative, pats.len - 1)];
    for (pat) |c| if (c == '#') (w.writeAll(num.items) catch return false) else (w.writeByte(c) catch return false);
    return true;
}

fn currencyText(value: []const u8, l: Layout, out: *std.ArrayListUnmanaged(u8)) bool {
    var num: std.ArrayListUnmanaged(u8) = .empty;
    defer num.deinit(a);
    const neg = body(value, l, &num) orelse return false;
    // # the number, $ the symbol:
    const pos_pats = [_][]const u8{ "$#", "#$", "$ #", "# $" };
    const neg_pats = [_][]const u8{
        "($#)", "-$#",   "$-#",   "$#-",   "(#$)",  "-#$",  "#-$", "#$-",
        "-# $", "-$ #",  "# $-",  "$ #-",  "$ -#",  "#- $", "($ #)", "(# $)",
    };
    const pat = if (neg) neg_pats[@min(l.negative, neg_pats.len - 1)] else pos_pats[@min(l.positive, pos_pats.len - 1)];
    const w = out.writer(a);
    for (pat) |c| switch (c) {
        '#' => w.writeAll(num.items) catch return false,
        '$' => w.writeAll(l.symbol) catch return false,
        else => w.writeByte(c) catch return false,
    };
    return true;
}

// The result into out (cap 0: the size wanted), its 0 counted
fn give(comptime T: type, text: []const u8, out: ?[*]T, cap: i32) i32 {
    var wb: [512]u16 = undefined;
    const n: usize = if (T == u16) zdos.win32.toWide(text, &wb) else text.len;
    const need: i32 = @intCast(n + 1);
    if (cap == 0) return need;
    if (cap < need) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    const o = out orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    if (T == u16) @memcpy(o[0..n], wb[0..n]) else @memcpy(o[0..n], text);
    o[n] = 0;
    return need;
}

fn str(comptime T: type, p: anytype, buf: []u8) []const u8 {
    if (T == u16) return zdos.win32.fromWide(p orelse return "", -1, buf);
    return std.mem.span(p orelse return "");
}

fn numberFormat(comptime T: type, value: ?[*:0]const T, fmt: ?*const Fmt(?[*:0]const T), out: ?[*]T, cap: i32) i32 {
    var vb: [128]u8 = undefined;
    var db: [8]u8 = undefined;
    var tb: [8]u8 = undefined;
    const v = str(T, value, &vb);
    var l: Layout = .{};
    if (fmt) |f| l = .{ .digits = @min(f.NumDigits, 9), .leading_zero = f.LeadingZero != 0, .grouping = f.Grouping, .decimal = str(T, f.lpDecimalSep, &db), .thousand = str(T, f.lpThousandSep, &tb), .negative = f.NegativeOrder };
    var o: std.ArrayListUnmanaged(u8) = .empty;
    defer o.deinit(a);
    if (!numberText(v, l, &o)) return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return give(T, o.items, out, cap);
}

fn currencyFormat(comptime T: type, value: ?[*:0]const T, fmt: ?*const CurFmt(?[*:0]const T), out: ?[*]T, cap: i32) i32 {
    var vb: [128]u8 = undefined;
    var db: [8]u8 = undefined;
    var tb: [8]u8 = undefined;
    var sb: [16]u8 = undefined;
    const v = str(T, value, &vb);
    // en-US: 2 decimals, "$1.1", "($1.1)":
    var l: Layout = .{ .negative = 0 };
    if (fmt) |f| l = .{ .digits = @min(f.NumDigits, 9), .leading_zero = f.LeadingZero != 0, .grouping = f.Grouping, .decimal = str(T, f.lpDecimalSep, &db), .thousand = str(T, f.lpThousandSep, &tb), .negative = f.NegativeOrder, .positive = f.PositiveOrder, .symbol = str(T, f.lpCurrencySymbol, &sb) };
    var o: std.ArrayListUnmanaged(u8) = .empty;
    defer o.deinit(a);
    if (!currencyText(v, l, &o)) return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return give(T, o.items, out, cap);
}

pub fn GetNumberFormatW(_: DWORD, _: DWORD, value: ?[*:0]const u16, fmt: ?*const anyopaque, out: ?[*]u16, cap: i32) callconv(cc) i32 {
    return numberFormat(u16, value, @ptrCast(@alignCast(fmt)), out, cap);
}

pub fn GetNumberFormatA(_: DWORD, _: DWORD, value: ?[*:0]const u8, fmt: ?*const anyopaque, out: ?[*]u8, cap: i32) callconv(cc) i32 {
    return numberFormat(u8, value, @ptrCast(@alignCast(fmt)), out, cap);
}

pub fn GetCurrencyFormatW(_: DWORD, _: DWORD, value: ?[*:0]const u16, fmt: ?*const anyopaque, out: ?[*]u16, cap: i32) callconv(cc) i32 {
    return currencyFormat(u16, value, @ptrCast(@alignCast(fmt)), out, cap);
}

pub fn GetCurrencyFormatA(_: DWORD, _: DWORD, value: ?[*:0]const u8, fmt: ?*const anyopaque, out: ?[*]u8, cap: i32) callconv(cc) i32 {
    return currencyFormat(u8, value, @ptrCast(@alignCast(fmt)), out, cap);
}
