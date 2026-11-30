// LOCALES BY NAME, DATES AND TIMES AS TEXT: the one locale (en-US,
// text.zig's) by its name too;
// Windows' pictures (d, dd, ddd, dddd, M ... yyyy; h, hh, H, HH, m, mm,
// s, ss, t, tt; '...' as written) with en-US's formats;
// the UI's language: en-US
const std = @import("std");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const text = @import("text.zig");
const clock = @import("clock.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const E = kern.E;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const UINT = k.UINT;
const WORD = k.WORD;
const CW = ?[*:0]const u16;
const SYSTEMTIME = k.SYSTEMTIME;

const en_us = "en-US";

// LOCALES BY NAME: "en-US" (any case), "" (the invariant), null (user's)

fn known(name: CW) bool {
    const n = name orelse return true;
    var b: [86]u8 = undefined;
    const len = zdos.win32.wideLen(n);
    if (len >= b.len) return false;
    const s = zdos.win32.fromWide(n, @intCast(len), &b);
    return s.len == 0 or std.ascii.eqlIgnoreCase(s, en_us) or std.ascii.eqlIgnoreCase(s, "en") or
        std.ascii.eqlIgnoreCase(s, "!x-sys-default-locale");
}

fn nameOut(out: ?[*]u16, cap: i32) i32 {
    const need: i32 = en_us.len + 1;
    if (cap == 0) return need;
    if (cap < need) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    _ = zdos.win32.toWide(en_us, out.?[0..@intCast(need)]);
    return need;
}

pub fn IsValidLocaleName(name: CW) callconv(cc) BOOL {
    return @intFromBool(name != null and known(name));
}

pub fn GetLocaleInfoEx(name: CW, kind: DWORD, out: ?[*]u16, cap: i32) callconv(cc) i32 {
    if (!known(name)) return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return text.GetLocaleInfoW(0x409, kind, out, cap);
}

pub fn LCIDToLocaleName(lcid: DWORD, out: ?[*]u16, cap: i32, _: DWORD) callconv(cc) i32 {
    switch (lcid & 0xFFFF) {
        0x409, 0x400, 0x800, 0x9 => {},
        else => return @intCast(kern.failWith(E.INVALID_PARAMETER)),
    }
    return nameOut(out, cap);
}

pub fn LocaleNameToLCID(name: CW, _: DWORD) callconv(cc) DWORD {
    if (!known(name)) return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return 0x409;
}

pub fn ResolveLocaleName(name: CW, out: ?[*]u16, cap: i32) callconv(cc) i32 {
    if (!known(name)) return 0;
    return nameOut(out, cap);
}

pub fn GetUserDefaultLocaleName(out: ?[*]u16, cap: i32) callconv(cc) i32 {
    return nameOut(out, cap);
}

pub fn GetSystemDefaultLocaleName(out: ?[*]u16, cap: i32) callconv(cc) i32 {
    return nameOut(out, cap);
}

// THE UI'S LANGUAGES: en-US alone (MUI_LANGUAGE_NAME's "en-US\0\0",
// else its id "0409\0\0")

pub fn GetUserPreferredUILanguages(flags: DWORD, count: ?*u32, out: ?[*]u16, cap: ?*u32) callconv(cc) BOOL {
    const c = cap orelse return kern.failWith(E.INVALID_PARAMETER);
    // MUI_LANGUAGE_ID:
    const name: []const u8 = if (flags & 0x4 != 0) "0409" else en_us;
    const need: u32 = @intCast(name.len + 2);
    if (count) |n| n.* = 1;
    if (out == null or c.* == 0) {
        c.* = need;
        return 1;
    }
    if (c.* < need) {
        c.* = need;
        return kern.failWith(E.INSUFFICIENT_BUFFER);
    }
    _ = zdos.win32.toWide(name, out.?[0 .. name.len + 1]);
    out.?[name.len + 1] = 0;
    c.* = need;
    return 1;
}

pub fn GetSystemPreferredUILanguages(flags: DWORD, count: ?*u32, out: ?[*]u16, cap: ?*u32) callconv(cc) BOOL {
    return GetUserPreferredUILanguages(flags, count, out, cap);
}

pub fn GetThreadPreferredUILanguages(flags: DWORD, count: ?*u32, out: ?[*]u16, cap: ?*u32) callconv(cc) BOOL {
    return GetUserPreferredUILanguages(flags, count, out, cap);
}

// Asked for: taken (en-US is the one there is)
pub fn SetProcessPreferredUILanguages(_: DWORD, _: CW, count: ?*u32) callconv(cc) BOOL {
    if (count) |n| n.* = 1;
    return 1;
}

pub fn SetThreadPreferredUILanguages(_: DWORD, _: CW, count: ?*u32) callconv(cc) BOOL {
    if (count) |n| n.* = 1;
    return 1;
}

pub fn SetThreadUILanguage(_: WORD) callconv(cc) WORD {
    return 0x409;
}

pub fn GetThreadUILanguage() callconv(cc) WORD {
    return 0x409;
}

pub fn GetUserDefaultUILanguage() callconv(cc) WORD {
    return 0x409;
}

pub fn GetSystemDefaultUILanguage() callconv(cc) WORD {
    return 0x409;
}

// CODE PAGES: text.zig's, with the name and the replacement character

pub fn GetCPInfoExW(cp: UINT, _: DWORD, out: *k.CPINFOEXW) callconv(cc) BOOL {
    var base: k.CPINFO = undefined;
    if (text.GetCPInfo(cp, &base) == 0) return 0;
    out.* = .{ .MaxCharSize = base.MaxCharSize, .DefaultChar = base.DefaultChar, .LeadByte = base.LeadByte, .UnicodeDefaultChar = '?', .CodePage = text.resolved(cp), .CodePageName = @splat(0) };
    var b: [64]u8 = undefined;
    const name = std.fmt.bufPrint(&b, "{d}", .{out.CodePage}) catch "";
    _ = zdos.win32.toWide(name, out.CodePageName[0 .. name.len + 1]);
    return 1;
}

// DATES AND TIMES

const days = [_][]const u8{ "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" };
const months = [_][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };

const DATE_LONGDATE: DWORD = 0x2;
const DATE_YEARMONTH: DWORD = 0x8;
const TIME_NOMINUTESORSECONDS: DWORD = 0x1;
const TIME_NOSECONDS: DWORD = 0x2;
const TIME_NOTIMEMARKER: DWORD = 0x4;
const TIME_FORCE24HOURFORMAT: DWORD = 0x8;

// The picture's letters, a run of one at a time, as their values
fn picture(pic: []const u8, t: *const SYSTEMTIME, flags: DWORD, out: []u8) ?[]const u8 {
    var n: usize = 0;
    var i: usize = 0;
    while (i < pic.len) {
        const c = pic[i];
        if (c == '\'') { // as written, '' a quote
            i += 1;
            while (i < pic.len) : (i += 1) {
                if (pic[i] == '\'') {
                    if (i + 1 < pic.len and pic[i + 1] == '\'') {
                        i += 1;
                    } else break;
                }
                if (n >= out.len) return null;
                out[n] = pic[i];
                n += 1;
            }
            i += 1;
            continue;
        }
        var run: usize = 1;
        while (i + run < pic.len and pic[i + run] == c) run += 1;
        i += run;
        var b: [32]u8 = undefined;
        const piece: []const u8 = switch (c) {
            'd' => switch (run) {
                1 => std.fmt.bufPrint(&b, "{d}", .{t.wDay}) catch return null,
                2 => std.fmt.bufPrint(&b, "{d:0>2}", .{t.wDay}) catch return null,
                3 => days[t.wDayOfWeek % 7][0..3],
                else => days[t.wDayOfWeek % 7],
            },
            'M' => switch (run) {
                1 => std.fmt.bufPrint(&b, "{d}", .{t.wMonth}) catch return null,
                2 => std.fmt.bufPrint(&b, "{d:0>2}", .{t.wMonth}) catch return null,
                3 => months[(t.wMonth -% 1) % 12][0..3],
                else => months[(t.wMonth -% 1) % 12],
            },
            'y' => switch (run) {
                1 => std.fmt.bufPrint(&b, "{d}", .{t.wYear % 100}) catch return null,
                2 => std.fmt.bufPrint(&b, "{d:0>2}", .{t.wYear % 100}) catch return null,
                else => std.fmt.bufPrint(&b, "{d}", .{t.wYear}) catch return null,
            },
            'g' => "A.D.",
            'h', 'H' => blk: {
                const h24 = flags & TIME_FORCE24HOURFORMAT != 0 or c == 'H';
                const h = if (h24) t.wHour else if (t.wHour % 12 == 0) 12 else t.wHour % 12;
                break :blk if (run == 1) std.fmt.bufPrint(&b, "{d}", .{h}) catch return null else std.fmt.bufPrint(&b, "{d:0>2}", .{h}) catch return null;
            },
            'm' => if (run == 1) std.fmt.bufPrint(&b, "{d}", .{t.wMinute}) catch return null else std.fmt.bufPrint(&b, "{d:0>2}", .{t.wMinute}) catch return null,
            's' => if (run == 1) std.fmt.bufPrint(&b, "{d}", .{t.wSecond}) catch return null else std.fmt.bufPrint(&b, "{d:0>2}", .{t.wSecond}) catch return null,
            't' => if (flags & (TIME_NOTIMEMARKER | TIME_FORCE24HOURFORMAT) != 0) "" else if (run == 1) (if (t.wHour < 12) "A" else "P") else (if (t.wHour < 12) "AM" else "PM"),
            else => pic[i - run .. i],
        };
        if (n + piece.len > out.len) return null;
        @memcpy(out[n..][0..piece.len], piece);
        n += piece.len;
    }
    return out[0..n];
}

// The time's picture without what the flags leave out: from the first
// left-out letter's separator on, up to the next kept letter
fn timePicture(flags: DWORD, buf: []u8) []const u8 {
    const full = "h:mm:ss tt";
    if (flags & (TIME_NOSECONDS | TIME_NOMINUTESORSECONDS | TIME_NOTIMEMARKER | TIME_FORCE24HOURFORMAT) == 0) return full;
    var n: usize = 0;
    var parts = [_][]const u8{ "h", ":mm", ":ss", " tt" };
    if (flags & TIME_FORCE24HOURFORMAT != 0) parts[0] = "H";
    for (parts, 0..) |p, i| {
        if (i == 1 and flags & TIME_NOMINUTESORSECONDS != 0) continue;
        if (i == 2 and flags & (TIME_NOSECONDS | TIME_NOMINUTESORSECONDS) != 0) continue;
        if (i == 3 and flags & (TIME_NOTIMEMARKER | TIME_FORCE24HOURFORMAT) != 0) continue;
        @memcpy(buf[n..][0..p.len], p);
        n += p.len;
    }
    return buf[0..n];
}

fn now(t: ?*const SYSTEMTIME, buf: *SYSTEMTIME) *const SYSTEMTIME {
    if (t) |given| return given;
    clock.GetLocalTime(buf);
    return buf;
}

// Out as UTF-16 (cap 0: the length needed, its 0 counted)
fn wideOut(s: []const u8, out: ?[*]u16, cap: i32) i32 {
    const need: i32 = @intCast(s.len + 1);
    if (cap == 0) return need;
    if (cap < need) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    _ = zdos.win32.toWide(s, out.?[0..@intCast(need)]);
    return need;
}

fn formatted(pic: CW, default: []const u8, t: *const SYSTEMTIME, flags: DWORD, out: ?[*]u16, cap: i32) i32 {
    var pb: [256]u8 = undefined;
    const p = if (pic) |given| blk: {
        const len = zdos.win32.wideLen(given);
        if (len >= pb.len) return @intCast(kern.failWith(E.INVALID_PARAMETER));
        break :blk zdos.win32.fromWide(given, @intCast(len), &pb);
    } else default;
    var b: [512]u8 = undefined;
    const s = picture(p, t, flags, &b) orelse return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    return wideOut(s, out, cap);
}

pub fn GetDateFormatW(_: DWORD, flags: DWORD, t: ?*const SYSTEMTIME, pic: CW, out: ?[*]u16, cap: i32) callconv(cc) i32 {
    var buf: SYSTEMTIME = .{};
    const default: []const u8 = if (flags & DATE_LONGDATE != 0) "dddd, MMMM d, yyyy" else if (flags & DATE_YEARMONTH != 0) "MMMM yyyy" else "M/d/yyyy";
    return formatted(pic, default, now(t, &buf), 0, out, cap);
}

pub fn GetDateFormatEx(name: CW, flags: DWORD, t: ?*const SYSTEMTIME, pic: CW, out: ?[*]u16, cap: i32, _: CW) callconv(cc) i32 {
    if (!known(name)) return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return GetDateFormatW(0x409, flags, t, pic, out, cap);
}

pub fn GetTimeFormatW(_: DWORD, flags: DWORD, t: ?*const SYSTEMTIME, pic: CW, out: ?[*]u16, cap: i32) callconv(cc) i32 {
    var buf: SYSTEMTIME = .{};
    var tb: [16]u8 = undefined;
    return formatted(pic, timePicture(flags, &tb), now(t, &buf), flags, out, cap);
}

pub fn GetTimeFormatEx(name: CW, flags: DWORD, t: ?*const SYSTEMTIME, pic: CW, out: ?[*]u16, cap: i32) callconv(cc) i32 {
    if (!known(name)) return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return GetTimeFormatW(0x409, flags, t, pic, out, cap);
}

// THE CALENDAR: the Gregorian one alone; its texts the locale's

const CALINFO_W = *const fn (?[*:0]u16) callconv(cc) BOOL;
const CALINFO_A = *const fn (?[*:0]u8) callconv(cc) BOOL;
const ENUM_ALL_CALENDARS: DWORD = 0xFFFFFFFF;

// A CAL_ type's text into buf (null: not known)
fn calendarText(kind_in: DWORD, buf: []u16) ?[]const u16 {
    const kind = kind_in & 0xFFFF;
    const fixed: ?[]const u8 = switch (kind) {
        0x01 => "1",
        0x02 => "Gregorian Calendar",
        0x03 => "0",
        0x04 => "A.D.",
        0x30 => "2049",
        0x38 => "AD",
        0x39 => "MMMM d",
        else => null,
    };
    if (fixed) |s| return buf[0..zdos.win32.toWide(s, buf)];
    const lt: DWORD = switch (kind) {
        0x05 => 0x1F, // LOCALE_SSHORTDATE
        0x06 => 0x20, // LOCALE_SLONGDATE
        0x07...0x0D => 0x2A + kind - 0x07, // day names
        0x0E...0x14 => 0x31 + kind - 0x0E,
        0x15...0x20 => 0x38 + kind - 0x15, // month names
        0x21 => 0x100E,
        0x22...0x2D => 0x44 + kind - 0x22,
        0x2E => 0x100F,
        0x2F => 0x1006, // LOCALE_SYEARMONTH
        0x31...0x37 => 0x60 + kind - 0x31, // shortest day names
        else => return null,
    };
    const n = text.GetLocaleInfoW(0x409, lt, buf.ptr, @intCast(buf.len));
    if (n <= 0) return null;
    return buf[0..@intCast(n - 1)];
}

fn calendarOk(cal: DWORD, kind: DWORD) bool {
    return (cal == 1 or cal == ENUM_ALL_CALENDARS) and kind != 0;
}

pub fn EnumCalendarInfoW(f: ?CALINFO_W, _: DWORD, cal: DWORD, kind: DWORD) callconv(cc) BOOL {
    const call = f orelse return kern.failWith(E.INVALID_PARAMETER);
    if (!calendarOk(cal, kind)) return kern.failWith(E.INVALID_PARAMETER);
    var b: [128]u16 = undefined;
    // ERROR_INVALID_FLAGS:
    const s = calendarText(kind, b[0 .. b.len - 1]) orelse return kern.failWith(1004);
    b[s.len] = 0;
    _ = call(@ptrCast(&b));
    return 1;
}

pub fn EnumCalendarInfoA(f: ?CALINFO_A, _: DWORD, cal: DWORD, kind: DWORD) callconv(cc) BOOL {
    const call = f orelse return kern.failWith(E.INVALID_PARAMETER);
    if (!calendarOk(cal, kind)) return kern.failWith(E.INVALID_PARAMETER);
    var b: [128]u16 = undefined;
    const s = calendarText(kind, &b) orelse return kern.failWith(1004);
    var u: [400]u8 = undefined;
    const t = zdos.win32.fromWide(s.ptr, @intCast(s.len), u[0 .. u.len - 1]);
    u[t.len] = 0;
    _ = call(@ptrCast(&u));
    return 1;
}

// NUMBERS AND LOCALES BY NAME

pub fn GetNumberFormatEx(name: CW, flags: DWORD, value: CW, fmt: ?*const anyopaque, out: ?[*]u16, cap: i32) callconv(cc) i32 {
    if (!known(name)) return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return text.GetNumberFormatW(0x409, flags, value, fmt, out, cap);
}

pub fn GetCurrencyFormatEx(name: CW, flags: DWORD, value: CW, fmt: ?*const anyopaque, out: ?[*]u16, cap: i32) callconv(cc) i32 {
    if (!known(name)) return @intCast(kern.failWith(E.INVALID_PARAMETER));
    return text.GetCurrencyFormatW(0x409, flags, value, fmt, out, cap);
}

const LOCALE_ENUM_EX = *const fn (?[*:0]u16, DWORD, isize) callconv(cc) BOOL;
const LOCALE_WINDOWS: DWORD = 0x01;
const LOCALE_NEUTRALDATA: DWORD = 0x10;
const LOCALE_SPECIFICDATA: DWORD = 0x20;

// en (neutral), en-US (specific), as the flags ask
pub fn EnumSystemLocalesEx(f: ?LOCALE_ENUM_EX, flags: DWORD, param: isize, _: ?*anyopaque) callconv(cc) BOOL {
    const call = f orelse return kern.failWith(E.INVALID_PARAMETER);
    const all = flags & (LOCALE_WINDOWS | LOCALE_NEUTRALDATA | LOCALE_SPECIFICDATA) == 0;
    if (all or flags & (LOCALE_WINDOWS | LOCALE_NEUTRALDATA) != 0) {
        var n = [_:0]u16{ 'e', 'n' };
        if (call(&n, LOCALE_WINDOWS | LOCALE_NEUTRALDATA, param) == 0) return 1;
    }
    if (all or flags & (LOCALE_WINDOWS | LOCALE_SPECIFICDATA) != 0) {
        var n = [_:0]u16{ 'e', 'n', '-', 'U', 'S' };
        _ = call(&n, LOCALE_WINDOWS | LOCALE_SPECIFICDATA, param);
    }
    return 1;
}

// LGRPID_WESTERN_EUROPE: en-US's group
pub fn IsValidLanguageGroup(group: DWORD, _: DWORD) callconv(cc) BOOL {
    return @intFromBool(group == 1);
}

// The defaults, the neutral English: en-US
pub fn ConvertDefaultLocale(lcid: DWORD) callconv(cc) DWORD {
    return switch (lcid & 0xFFFF) {
        0, 0x400, 0x800, 0x09 => 0x409,
        else => lcid,
    };
}

// FOLDING: full-width forms to ASCII (MAP_FOLDCZONE), other scripts'
// digits to 0-9 (MAP_FOLDDIGITS); the rest as it is
const MAP_FOLDCZONE: DWORD = 0x10;
const MAP_FOLDDIGITS: DWORD = 0x80;

fn fold(c: u16, flags: DWORD) u16 {
    if (flags & MAP_FOLDCZONE != 0) {
        if (c >= 0xFF01 and c <= 0xFF5E) return c - 0xFF01 + 0x21;
        if (c == 0x3000) return ' ';
    }
    if (flags & MAP_FOLDDIGITS != 0) {
        const bases = [_]u16{ 0x0660, 0x06F0, 0x07C0, 0x0966, 0x09E6, 0x0A66, 0x0AE6, 0x0B66, 0x0BE6, 0x0C66, 0x0CE6, 0x0D66, 0x0E50, 0x0ED0, 0x0F20, 0x1040, 0x17E0, 0x1810, 0xFF10 };
        for (bases) |b| if (c >= b and c < b + 10) return '0' + c - b;
        switch (c) {
            0x00B2 => return '2',
            0x00B3 => return '3',
            0x00B9 => return '1',
            0x2070 => return '0',
            0x2074...0x2079 => return '4' + c - 0x2074,
            0x2080...0x2089 => return '0' + c - 0x2080,
            else => {},
        }
    }
    return c;
}

pub fn FoldStringW(flags: DWORD, src: ?[*]const u16, n_in: i32, dst: ?[*]u16, cap: i32) callconv(cc) i32 {
    const s = src orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    if (n_in == 0 or cap < 0) return @intCast(kern.failWith(E.INVALID_PARAMETER));
    const n: usize = if (n_in < 0) zdos.win32.wideLen(@ptrCast(s)) + 1 else @intCast(n_in);
    if (cap == 0) return @intCast(n);
    if (cap < n) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    const d = dst orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    for (0..n) |i| d[i] = fold(s[i], flags);
    return @intCast(n);
}

// GEOGRAPHY: the United States (GEOID 244)

const GEOCLASS_NATION: DWORD = 16;
const GEOCLASS_REGION: DWORD = 14;
const us: i32 = 244;

pub fn GetUserGeoID(class: DWORD) callconv(cc) i32 {
    return switch (class) {
        GEOCLASS_NATION => us,
        GEOCLASS_REGION => 39070, // the world
        else => -1, // GEOID_NOT_AVAILABLE
    };
}

fn geoText(kind: DWORD) ?[]const u8 {
    return switch (kind) {
        1 => "244", // GEO_NATION
        2 => "39.45", // GEO_LATITUDE
        3 => "-98.908", // GEO_LONGITUDE
        4 => "US", // GEO_ISO2
        5 => "USA", // GEO_ISO3
        6 => "en-us", // GEO_RFC1766
        7 => "00000409", // GEO_LCID
        8 => "United States", // GEO_FRIENDLYNAME
        9 => "United States", // GEO_OFFICIALNAME
        12 => "840", // GEO_ISO_UN_NUMBER
        13 => "19618", // GEO_PARENT
        15 => "USD", // GEO_CURRENCYCODE
        16 => "$", // GEO_CURRENCYSYMBOL
        17 => "US", // GEO_NAME
        else => null,
    };
}

pub fn GetGeoInfoW(id: i32, kind: DWORD, out: ?[*]u16, cap: i32, _: WORD) callconv(cc) i32 {
    if (id != us) return @intCast(kern.failWith(E.INVALID_PARAMETER));
    const s = geoText(kind) orelse return @intCast(kern.failWith(1004));
    const need: i32 = @intCast(s.len + 1);
    if (cap == 0) return need;
    if (cap < need) return @intCast(kern.failWith(E.INSUFFICIENT_BUFFER));
    _ = zdos.win32.toWide(s, out.?[0..@intCast(need)]);
    return need;
}

// LANGUAGES' NAMES (VERSIONINFO's translations): the common ones
const Lang = struct { id: u16, name: []const u8 };
const langs = [_]Lang{
    .{ .id = 0x0000, .name = "Language Neutral" },
    .{ .id = 0x007F, .name = "Invariant Language (Invariant Country)" },
    .{ .id = 0x0400, .name = "Process Default Language" },
    .{ .id = 0x0800, .name = "System Default Language" },
    .{ .id = 0x0401, .name = "Arabic (Saudi Arabia)" },
    .{ .id = 0x0402, .name = "Bulgarian (Bulgaria)" },
    .{ .id = 0x0403, .name = "Catalan (Catalan)" },
    .{ .id = 0x0404, .name = "Chinese (Traditional, Taiwan)" },
    .{ .id = 0x0405, .name = "Czech (Czech Republic)" },
    .{ .id = 0x0406, .name = "Danish (Denmark)" },
    .{ .id = 0x0407, .name = "German (Germany)" },
    .{ .id = 0x0408, .name = "Greek (Greece)" },
    .{ .id = 0x0409, .name = "English (United States)" },
    .{ .id = 0x040A, .name = "Spanish (Spain, Traditional Sort)" },
    .{ .id = 0x040B, .name = "Finnish (Finland)" },
    .{ .id = 0x040C, .name = "French (France)" },
    .{ .id = 0x040D, .name = "Hebrew (Israel)" },
    .{ .id = 0x040E, .name = "Hungarian (Hungary)" },
    .{ .id = 0x0410, .name = "Italian (Italy)" },
    .{ .id = 0x0411, .name = "Japanese (Japan)" },
    .{ .id = 0x0412, .name = "Korean (Korea)" },
    .{ .id = 0x0413, .name = "Dutch (Netherlands)" },
    .{ .id = 0x0414, .name = "Norwegian, Bokm\u{e5}l (Norway)" },
    .{ .id = 0x0415, .name = "Polish (Poland)" },
    .{ .id = 0x0416, .name = "Portuguese (Brazil)" },
    .{ .id = 0x0418, .name = "Romanian (Romania)" },
    .{ .id = 0x0419, .name = "Russian (Russia)" },
    .{ .id = 0x041A, .name = "Croatian (Croatia)" },
    .{ .id = 0x041B, .name = "Slovak (Slovakia)" },
    .{ .id = 0x041D, .name = "Swedish (Sweden)" },
    .{ .id = 0x041E, .name = "Thai (Thailand)" },
    .{ .id = 0x041F, .name = "Turkish (Turkey)" },
    .{ .id = 0x0422, .name = "Ukrainian (Ukraine)" },
    .{ .id = 0x0424, .name = "Slovenian (Slovenia)" },
    .{ .id = 0x0425, .name = "Estonian (Estonia)" },
    .{ .id = 0x0426, .name = "Latvian (Latvia)" },
    .{ .id = 0x0427, .name = "Lithuanian (Lithuania)" },
    .{ .id = 0x042A, .name = "Vietnamese (Vietnam)" },
    .{ .id = 0x0804, .name = "Chinese (Simplified, PRC)" },
    .{ .id = 0x0809, .name = "English (United Kingdom)" },
    .{ .id = 0x080A, .name = "Spanish (Mexico)" },
    .{ .id = 0x0816, .name = "Portuguese (Portugal)" },
    .{ .id = 0x0C0A, .name = "Spanish (Spain, International Sort)" },
};

pub fn VerLanguageNameW(id: DWORD, out: ?[*]u16, cap: DWORD) callconv(cc) DWORD {
    const name = for (langs) |l| {
        if (l.id == id & 0xFFFF) break l.name;
    } else "Unknown language";
    const o = out orelse return @intCast(kern.wideLen(name));
    if (cap == 0) return 0;
    var b: [128]u16 = undefined;
    const n = zdos.win32.toWide(name, &b);
    const m = @min(n, cap - 1);
    @memcpy(o[0..m], b[0..m]);
    o[m] = 0;
    return @intCast(m);
}
