// FILE TIMES AND THE CLOCK: FILETIME (100 ns since 1601) from ZDOS's
// times and back; ZDOS keeps one time, taken as UTC (no zone: bias 0)
const std = @import("std");
const kern = @import("../kernel.zig");
const k = @import("zdos").kernel_api;
const abi = @import("abi");
const cc = kern.cc;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;
const FILETIME = k.FILETIME;
const SYSTEMTIME = k.SYSTEMTIME;

const ticks_per_second: u64 = 10_000_000;
const days_1601_to_1970: i64 = 134774;

// Days since 1970-01-01 (Howard Hinnant's days_from_civil)
fn daysFromCivil(y_in: i64, m: i64, d: i64) i64 {
    const y = if (m <= 2) y_in - 1 else y_in;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const mp = @mod(m + 9, 12);
    const doy = @divFloor(153 * mp + 2, 5) + d - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

fn civilFromDays(z_in: i64) struct { y: i64, m: u8, d: u8 } {
    const z = z_in + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const d = doy - @divFloor(153 * mp + 2, 5) + 1;
    const m = if (mp < 10) mp + 3 else mp - 9;
    return .{ .y = yoe + era * 400 + @as(i64, if (m <= 2) 1 else 0), .m = @intCast(m), .d = @intCast(d) };
}

pub fn ticksOf(t: abi.Time) u64 {
    if (t.year == 0) return 0;
    const days = daysFromCivil(t.year, t.month, t.day) + days_1601_to_1970;
    const secs = days * 86400 + @as(i64, t.hour) * 3600 + @as(i64, t.minute) * 60 + t.second;
    return @intCast(@max(0, secs) * @as(i64, ticks_per_second));
}

pub fn timeOf(ticks: u64) abi.Time {
    const secs: i64 = @intCast(ticks / ticks_per_second);
    const days = @divFloor(secs, 86400) - days_1601_to_1970;
    const rest = @mod(secs, 86400);
    const c = civilFromDays(days);
    return .{
        .year = @intCast(std.math.clamp(c.y, 0, 65535)),
        .month = c.m,
        .day = c.d,
        .hour = @intCast(@divFloor(rest, 3600)),
        .minute = @intCast(@divFloor(@mod(rest, 3600), 60)),
        .second = @intCast(@mod(rest, 60)),
    };
}

pub fn fileTime(t: abi.Time) FILETIME {
    return split(ticksOf(t));
}

pub fn split(v: u64) FILETIME {
    return .{ .dwLowDateTime = @truncate(v), .dwHighDateTime = @truncate(v >> 32) };
}

pub fn join(f: FILETIME) u64 {
    return @as(u64, f.dwHighDateTime) << 32 | f.dwLowDateTime;
}

fn now() u64 {
    var t: abi.Time = undefined;
    kern.api().time.get(&t);
    // the milliseconds from the counter, so times move within a second:
    const ms = (kern.api().time.millis() % 1000);
    return ticksOf(t) + ms * 10_000;
}

pub fn CompareFileTime(x: *const FILETIME, y: *const FILETIME) callconv(cc) i32 {
    const p = join(x.*);
    const q = join(y.*);
    return if (p < q) -1 else if (p > q) 1 else 0;
}

pub fn FileTimeToSystemTime(f: *const FILETIME, out: *SYSTEMTIME) callconv(cc) BOOL {
    const v = join(f.*);
    if (v >> 63 != 0) return kern.failWith(kern.E.INVALID_PARAMETER);
    const t = timeOf(v);
    const days = @divFloor(@as(i64, @intCast(v / ticks_per_second)), 86400);
    out.* = .{
        .wYear = t.year,
        .wMonth = t.month,
        .wDayOfWeek = @intCast(@mod(days + 1, 7)), // 1601-01-01 was a Monday
        .wDay = t.day,
        .wHour = t.hour,
        .wMinute = t.minute,
        .wSecond = t.second,
        .wMilliseconds = @intCast(v / 10_000 % 1000),
    };
    return 1;
}

pub fn SystemTimeToFileTime(s: *const SYSTEMTIME, out: *FILETIME) callconv(cc) BOOL {
    if (s.wMonth < 1 or s.wMonth > 12 or s.wDay < 1 or s.wDay > 31 or s.wHour > 23 or s.wMinute > 59 or s.wSecond > 59 or s.wMilliseconds > 999 or s.wYear < 1601)
        return kern.failWith(kern.E.INVALID_PARAMETER);
    const t: abi.Time = .{ .year = s.wYear, .month = @intCast(s.wMonth), .day = @intCast(s.wDay), .hour = @intCast(s.wHour), .minute = @intCast(s.wMinute), .second = @intCast(s.wSecond) };
    out.* = split(ticksOf(t) + @as(u64, s.wMilliseconds) * 10_000);
    return 1;
}

// No zone: local is UTC
pub fn FileTimeToLocalFileTime(f: *const FILETIME, out: *FILETIME) callconv(cc) BOOL {
    out.* = f.*;
    return 1;
}

pub fn LocalFileTimeToFileTime(f: *const FILETIME, out: *FILETIME) callconv(cc) BOOL {
    out.* = f.*;
    return 1;
}

pub fn FileTimeToDosDateTime(f: *const FILETIME, date: *u16, time: *u16) callconv(cc) BOOL {
    const t = timeOf(join(f.*));
    if (t.year < 1980 or t.year > 2107) return kern.failWith(kern.E.INVALID_PARAMETER);
    date.* = @intCast((@as(u32, t.year - 1980) << 9) | (@as(u32, t.month) << 5) | t.day);
    time.* = @intCast((@as(u32, t.hour) << 11) | (@as(u32, t.minute) << 5) | (t.second / 2));
    return 1;
}

pub fn DosDateTimeToFileTime(date: u16, time: u16, out: *FILETIME) callconv(cc) BOOL {
    const t: abi.Time = .{
        .year = 1980 + (date >> 9),
        .month = @intCast(@max(1, (date >> 5) & 15)),
        .day = @intCast(@max(1, date & 31)),
        .hour = @intCast(@min(23, time >> 11)),
        .minute = @intCast(@min(59, (time >> 5) & 63)),
        .second = @intCast(@min(59, (time & 31) * 2)),
    };
    out.* = fileTime(t);
    return 1;
}

pub fn GetSystemTime(out: *SYSTEMTIME) callconv(cc) void {
    const f = split(now());
    _ = FileTimeToSystemTime(&f, out);
}

pub fn GetLocalTime(out: *SYSTEMTIME) callconv(cc) void {
    GetSystemTime(out);
}

pub fn SetLocalTime(s: *const SYSTEMTIME) callconv(cc) BOOL {
    const t: abi.Time = .{ .year = s.wYear, .month = @intCast(s.wMonth), .day = @intCast(s.wDay), .hour = @intCast(s.wHour), .minute = @intCast(s.wMinute), .second = @intCast(s.wSecond) };
    return if (kern.api().time.set(&t)) 1 else kern.fail();
}

pub fn GetSystemTimeAsFileTime(out: *FILETIME) callconv(cc) void {
    out.* = split(now());
}

pub fn GetSystemTimePreciseAsFileTime(out: *FILETIME) callconv(cc) void {
    out.* = split(now());
}

const TIME_ZONE_ID_UNKNOWN = 0;

pub fn GetTimeZoneInformation(out: *k.TIME_ZONE_INFORMATION) callconv(cc) DWORD {
    out.* = std.mem.zeroes(k.TIME_ZONE_INFORMATION);
    _ = @import("zdos").win32.toWide("Coordinated Universal Time", &out.StandardName);
    _ = @import("zdos").win32.toWide("Coordinated Universal Time", &out.DaylightName);
    return TIME_ZONE_ID_UNKNOWN;
}

pub fn SystemTimeToTzSpecificLocalTime(_: ?*const k.TIME_ZONE_INFORMATION, s: *const SYSTEMTIME, out: *SYSTEMTIME) callconv(cc) BOOL {
    out.* = s.*;
    return 1;
}

pub fn TzSpecificLocalTimeToSystemTime(_: ?*const k.TIME_ZONE_INFORMATION, s: *const SYSTEMTIME, out: *SYSTEMTIME) callconv(cc) BOOL {
    out.* = s.*;
    return 1;
}

pub fn GetTickCount() callconv(cc) DWORD {
    return @truncate(kern.api().time.millis());
}

pub fn GetTickCount64() callconv(cc) u64 {
    return kern.api().time.millis();
}

// In nanoseconds: the frequency is 10^9
pub fn QueryPerformanceCounter(out: *i64) callconv(cc) BOOL {
    out.* = @intCast(kern.api().time.nanos());
    return 1;
}

pub fn QueryPerformanceFrequency(out: *i64) callconv(cc) BOOL {
    out.* = 1_000_000_000;
    return 1;
}

pub fn Sleep(ms: DWORD) callconv(cc) void {
    if (ms == 0) return kern.api().tasks.yield();
    var left = ms;
    // INFINITE:
    while (true) {
        kern.api().time.sleep(@min(left, 1 << 30));
        if (ms == 0xFFFFFFFF) continue;
        left -|= 1 << 30;
        if (left == 0) return;
    }
}

// Alertable: the thread's APCs run (WAIT_IO_COMPLETION, at once)
pub fn SleepEx(ms: DWORD, alertable: BOOL) callconv(cc) DWORD {
    if (alertable != 0) return @import("sync.zig").alertableSleep(ms);
    Sleep(ms);
    return 0;
}
