// KERNEL.ZDL's text, locale and time functions as programs use them:
// UTF-8 and code pages at a program's edges, sorting and matching
// names, an archiver's DOS times, dates and numbers in a list
const std = @import("std");
const t = @import("../test_util.zig");
const lib = @import("../kernel.zig").zdos_library;
const win = @import("zdos").kernel_api;
const W = t.W;

const CP_UTF8 = 65001;
const en_US = 0x0409;

test "code pages: UTF-8 both ways, Windows-1252, 437" {
    t.host();
    const s = "héllo €";
    try t.eq(@as(i32, 8), lib.MultiByteToWideChar(CP_UTF8, 0, s, -1, null, 0));
    var wide: [16]u16 = undefined;
    try t.eq(@as(i32, 8), lib.MultiByteToWideChar(CP_UTF8, 0, s, -1, &wide, 16));
    try t.eqW("héllo €", &wide);
    var back: [16]u8 = undefined;
    try t.eq(@as(i32, 11), lib.WideCharToMultiByte(CP_UTF8, 0, &wide, -1, &back, 16, null, null));
    try t.eqA(s, &back);
    // a broken sequence refused with MB_ERR_INVALID_CHARS:
    try t.eq(@as(i32, 0), lib.MultiByteToWideChar(CP_UTF8, 8, "a\xC3", 2, &wide, 16));
    // Windows-1252: € is 0x80; what it lacks becomes ?, said so
    var used: i32 = 0;
    try t.eq(@as(i32, 3), lib.WideCharToMultiByte(1252, 0, W("€Ωa"), 3, &back, 16, null, &used));
    try t.eq(@as(u8, 0x80), back[0]);
    try t.eq(@as(u8, '?'), back[1]);
    try t.ok(used);
    _ = lib.WideCharToMultiByte(437, 0, W("é"), 1, &back, 16, null, null);
    try t.eq(@as(u8, 0x82), back[0]);
    try t.eq(@as(i32, 1), lib.MultiByteToWideChar(437, 0, "\xB3", 1, &wide, 16));
    try t.eq(@as(u16, 0x2502), wide[0]); // a box line
}

test "comparing: case, ordinal, sorting" {
    t.host();
    try t.eq(@as(i32, 2), lib.CompareStringW(0x7F, 1, W("abc"), -1, W("ABC"), -1)); // NORM_IGNORECASE: CSTR_EQUAL
    try t.eq(@as(i32, 1), lib.CompareStringOrdinal(W("a"), -1, W("B"), -1, 1)); // CSTR_LESS_THAN
    try t.eq(@as(i32, 3), lib.CompareStringOrdinal(W("a"), -1, W("B"), -1, 0)); // 'a' > 'B'
    try t.ok(lib.lstrcmpiW(W("apple"), W("Banana")) < 0);
    try t.ok(lib.lstrcmpW(W("a"), W("B")) < 0); // by words, not codes
    try t.ok(lib.lstrcmpW(W("a"), W("A")) < 0); // case last: a, A, b, B
    try t.ok(lib.lstrcmpW(W("A"), W("b")) < 0);
    try t.ok(lib.lstrcmpiW(W("_foo"), W("bar")) < 0); // punctuation first
    try t.ok(lib.lstrcmpW(W("file9"), W("fileA")) < 0); // digits before letters
    try t.eq(@as(i32, 1), lib.CompareStringW(en_US, 0, W("resume"), -1, W("résumé"), -1));
    try t.eq(@as(i32, 2), lib.CompareStringW(en_US, 2, W("resume"), -1, W("résumé"), -1)); // NORM_IGNORENONSPACE
    try t.eq(@as(i32, 1), lib.CompareStringW(en_US, 0, W("résumé"), -1, W("resumes"), -1)); // the letters first
    // sort keys order as CompareString does:
    var ka: [64]u8 align(2) = undefined;
    var kb: [64]u8 align(2) = undefined;
    const na = lib.LCMapStringW(en_US, 0x400, W("apple"), -1, @ptrCast(&ka), 64);
    const nb = lib.LCMapStringW(en_US, 0x400, W("Apple"), -1, @ptrCast(&kb), 64);
    try t.ok(na > 0 and nb > 0);
    try t.ok(std.mem.order(u8, std.mem.sliceTo(&ka, 0), std.mem.sliceTo(&kb, 0)) == .lt);
    try t.eq(@as(i32, 0), lib.lstrcmpiA("Readme.TXT", "README.txt"));
    try t.eq(@as(i32, 5), lib.lstrlenW(W("hello")));
}

test "case mapping" {
    t.host();
    var out: [16]u16 = undefined;
    const n = lib.LCMapStringW(en_US, 0x200, W("Straße é"), -1, &out, 16); // LCMAP_UPPERCASE
    try t.eq(@as(i32, 9), n);
    try t.eqW("STRAßE É", &out);
    _ = lib.LCMapStringW(en_US, 0x100, W("ÀBC"), -1, &out, 16); // LCMAP_LOWERCASE
    try t.eqW("àbc", &out);
}

test "times: FILETIME, SYSTEMTIME, DOS" {
    t.host();
    var st: win.SYSTEMTIME = undefined;
    const epoch: win.FILETIME = .{ .dwLowDateTime = 0xD53E8000, .dwHighDateTime = 0x019DB1DE }; // 1970-01-01
    try t.ok(lib.FileTimeToSystemTime(&epoch, &st));
    try t.eq(@as(u16, 1970), st.wYear);
    try t.eq(@as(u16, 1), st.wMonth);
    try t.eq(@as(u16, 4), st.wDayOfWeek); // a Thursday
    st = .{ .wYear = 2024, .wMonth = 6, .wDayOfWeek = 0, .wDay = 15, .wHour = 13, .wMinute = 45, .wSecond = 30, .wMilliseconds = 250 };
    var ft: win.FILETIME = undefined;
    try t.ok(lib.SystemTimeToFileTime(&st, &ft));
    var again: win.SYSTEMTIME = undefined;
    _ = lib.FileTimeToSystemTime(&ft, &again);
    try t.eq(@as(u16, 6), again.wDayOfWeek); // a Saturday
    try t.eq(@as(u16, 250), again.wMilliseconds);
    var date: u16 = 0;
    var time: u16 = 0;
    try t.ok(lib.FileTimeToDosDateTime(&ft, &date, &time));
    try t.eq(@as(u16, (44 << 9) | (6 << 5) | 15), date);
    try t.eq(@as(u16, (13 << 11) | (45 << 5) | 15), time);
    var ft2: win.FILETIME = undefined;
    try t.ok(lib.DosDateTimeToFileTime(date, time, &ft2));
    try t.eq(@as(i32, -1), lib.CompareFileTime(&ft2, &ft)); // the 250 ms gone
}

test "formats: numbers, dates, times (English)" {
    t.host();
    var out: [64]u16 = undefined;
    try t.ok(lib.GetNumberFormatW(en_US, 0, W("1234567.891"), null, &out, 64) > 0);
    try t.eqW("1,234,567.89", &out);
    try t.ok(lib.GetNumberFormatW(en_US, 0, W("-0.5"), null, &out, 64) > 0);
    try t.eqW("-0.50", &out);
    const st: win.SYSTEMTIME = .{ .wYear = 2024, .wMonth = 6, .wDayOfWeek = 3, .wDay = 5, .wHour = 13, .wMinute = 4, .wSecond = 9, .wMilliseconds = 0 };
    try t.ok(lib.GetDateFormatW(en_US, 0, &st, W("yyyy'-'MM'-'dd ddd MMM d"), &out, 64) > 0);
    try t.eqW("2024-06-05 Wed Jun 5", &out);
    try t.ok(lib.GetTimeFormatW(en_US, 0, &st, W("hh':'mm':'ss tt"), &out, 64) > 0);
    try t.eqW("01:04:09 PM", &out);
    try t.ok(lib.GetTimeFormatW(en_US, 0, &st, W("H:mm"), &out, 64) > 0);
    try t.eqW("13:04", &out);
}

test "Unicode: composed forms, character types" {
    t.host();
    var out: [8]u16 = undefined;
    try t.eq(@as(i32, 1), lib.NormalizeString(1, W("e\u{301}"), 2, &out, 8)); // NormalizationC
    try t.eq(@as(u16, 0xE9), out[0]);
    var types: [3]u16 = undefined;
    try t.ok(lib.GetStringTypeW(1, W("A1 "), 3, &types)); // CT_CTYPE1
    try t.ok(types[0] & 0x101 == 0x101); // C1_UPPER | C1_ALPHA
    try t.ok(types[1] & 0x4 != 0); // C1_DIGIT
    try t.ok(types[2] & 0x48 == 0x48); // C1_SPACE | C1_BLANK
}

test "names: functions found through the names in the library" {
    t.host();
    const h = lib.GetModuleHandleA("kernel32.dll");
    try t.ok(h != 0);
    // first, middle, and last names of the sorted index:
    try t.eq(@intFromPtr(lib.AcquireSRWLockExclusive), @intFromPtr(lib.GetProcAddress(h, "AcquireSRWLockExclusive")));
    try t.eq(@intFromPtr(lib.GetProcAddress), @intFromPtr(lib.GetProcAddress(h, "GetProcAddress")));
    try t.eq(@intFromPtr(lib.zdos_current_fiber), @intFromPtr(lib.GetProcAddress(h, "zdos_current_fiber")));
    // the same module through an API set:
    try t.eq(h, lib.GetModuleHandleA("api-ms-win-core-libraryloader-l1-2-0.dll"));
    // a name nowhere (no partner loaded for it):
    try t.ok(lib.GetProcAddress(h, "NoSuchFunctionAnywhere") == null);
}
