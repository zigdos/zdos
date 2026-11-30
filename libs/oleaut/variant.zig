// VARIANTS CHANGED AND COMPARED: one type into another (numbers,
// strings, dates, currency, booleans, objects through their value
// property), dates and times, the Var* conversions, active objects
// (OLE's Running Object Table), IDispatch's helpers over a type info.
// Strings read and written as en-US (the "C" locale).
// DECIMAL isn't converted (DISP_E_BADVARTYPE).
const std = @import("std");
const zdos = @import("zdos");
const ole = @import("../oleaut.zig");
const sa = @import("safearray.zig");
const o = zdos.ole_api;
const cc = zdos.win32.cc;
const VARIANT = o.VARIANT;
const HRESULT = o.HRESULT;
const GUID = o.GUID;
const BSTR = o.BSTR;
const SYSTEMTIME = o.SYSTEMTIME;

fn hr(x: u32) HRESULT {
    return @bitCast(x);
}
const S_OK = zdos.win32.S_OK;
const E_INVALIDARG = zdos.win32.E_INVALIDARG;
const E_OUTOFMEMORY = zdos.win32.E_OUTOFMEMORY;
const E_NOTIMPL = zdos.win32.E_NOTIMPL;
const E_POINTER = zdos.win32.E_POINTER;
const E_FAIL = zdos.win32.E_FAIL;
const DISP_E_TYPEMISMATCH = hr(0x80020005);
const DISP_E_BADVARTYPE = hr(0x80020008);
const DISP_E_OVERFLOW = hr(0x8002000A);
const MK_E_UNAVAILABLE = hr(0x800401E3);

const VARIANT_NOVALUEPROP = 0x1;
const VARIANT_ALPHABOOL = 0x2;
const VARIANT_LOCALBOOL = 0x10;

fn vcall(p: *anyopaque, slot: usize) u32 {
    const vt: [*]const usize = @as(*const [*]const usize, @ptrCast(@alignCast(p))).*;
    const f: *const fn (*anyopaque) callconv(cc) u32 = @ptrFromInt(vt[slot]);
    return f(p);
}

fn method(comptime F: type, p: *anyopaque, n: usize) F {
    const vt: [*]const usize = @as(*const [*]const usize, @ptrCast(@alignCast(p))).*;
    return @ptrFromInt(vt[n]);
}

fn query(p: *anyopaque, id: GUID, out: *?*anyopaque) HRESULT {
    return method(*const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(cc) HRESULT, p, 0)(p, &id, out);
}

const IID_IUnknown = GUID{ .Data1 = 0, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };
const IID_IDispatch = GUID{ .Data1 = 0x20400, .Data2 = 0, .Data3 = 0, .Data4 = .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };

fn bstrSlice(b: BSTR) []const u16 {
    const p = b orelse return &.{};
    return p[0..ole.SysStringLen(b)];
}

fn bstrOf(s: []const u8) BSTR {
    var w: [128]u16 = undefined;
    const n = zdos.win32.toWide(s, &w);
    return ole.SysAllocStringLen(&w, @intCast(n));
}

// VariantCopyInd: a BYREF variant's value copied as its own

pub fn VariantCopyInd(dst: ?*VARIANT, src: ?*const VARIANT) callconv(cc) HRESULT {
    const d = dst orelse return E_INVALIDARG;
    const s = src orelse return E_INVALIDARG;
    if (s.vt & o.VT_BYREF == 0) return ole.VariantCopy(d, s);
    var tmp: VARIANT = .{ .vt = o.VT_EMPTY, .value = .{ .i64 = 0 } };
    const r = deref(s, &tmp);
    if (r != S_OK) return r;
    if (@intFromPtr(d) != @intFromPtr(s)) _ = ole.VariantClear(d);
    d.* = tmp;
    return S_OK;
}

// A BYREF variant's value (copied) into out
fn deref(s: *const VARIANT, out: *VARIANT) HRESULT {
    const vt = s.vt & ~o.VT_BYREF;
    const p = s.value.ptr;
    if (p == 0) return E_INVALIDARG;
    out.* = .{ .vt = vt, .value = .{ .i64 = 0 } };
    if (vt & o.VT_ARRAY != 0) {
        const arr: *const ?*o.SAFEARRAY = @ptrFromInt(p);
        var c: ?*o.SAFEARRAY = null;
        const r = sa.SafeArrayCopy(arr.*, &c);
        if (r != S_OK) return r;
        out.value.ptr = @intFromPtr(c);
        return S_OK;
    }
    switch (vt) {
        o.VT_VARIANT => {
            const inner: *const VARIANT = @ptrFromInt(p);
            if (inner.vt & o.VT_BYREF != 0) return deref(inner, out);
            out.vt = o.VT_EMPTY;
            return ole.VariantCopy(out, inner);
        },
        o.VT_BSTR => {
            const b: *const BSTR = @ptrFromInt(p);
            out.value.ptr = 0;
            if (b.*) |x| out.value.ptr = @intFromPtr(ole.SysAllocStringByteLen(@ptrCast(x), ole.SysStringByteLen(x)) orelse return E_OUTOFMEMORY);
        },
        o.VT_UNKNOWN, o.VT_DISPATCH => {
            const x: *const ?*anyopaque = @ptrFromInt(p);
            out.value.ptr = @intFromPtr(x.*);
            if (x.*) |q| _ = vcall(q, 1);
        },
        o.VT_DECIMAL => {
            // the whole 16 bytes (its own vt word reserved):
            @memcpy(std.mem.asBytes(out)[0..16], @as([*]const u8, @ptrFromInt(p))[0..16]);
            out.vt = o.VT_DECIMAL;
        },
        else => {
            const n = sa.elemSize(vt);
            if (n == 0 or n > 8) return DISP_E_BADVARTYPE;
            @memcpy(std.mem.asBytes(&out.value)[0..n], @as([*]const u8, @ptrFromInt(p))[0..n]);
        },
    }
    return S_OK;
}

// A VALUE OF ANY KIND, between the source's type and the target's

const Val = union(enum) {
    empty,
    null,
    int: i64,
    uint: u64,
    real: f64,
    cy: i64,
    date: f64,
    boolean: bool,
    str: []const u16,
    obj: ?*anyopaque,
    err: i32,
};

fn read(v: *const VARIANT) ?Val {
    const x = v.value;
    return switch (v.vt) {
        o.VT_EMPTY => .empty,
        o.VT_NULL => .null,
        o.VT_I1 => .{ .int = @as(i8, @bitCast(@as(u8, @truncate(x.u32)))) },
        o.VT_UI1 => .{ .uint = @as(u8, @truncate(x.u32)) },
        o.VT_I2 => .{ .int = @as(i16, @bitCast(@as(u16, @truncate(x.u32)))) },
        o.VT_UI2 => .{ .uint = @as(u16, @truncate(x.u32)) },
        o.VT_I4, o.VT_INT => .{ .int = @as(i32, @bitCast(x.u32)) },
        o.VT_UI4, o.VT_UINT => .{ .uint = x.u32 },
        o.VT_I8 => .{ .int = x.i64 },
        o.VT_UI8 => .{ .uint = @bitCast(x.i64) },
        o.VT_R4 => .{ .real = @as(f32, @bitCast(x.u32)) },
        o.VT_R8 => .{ .real = @bitCast(x.i64) },
        o.VT_DATE => .{ .date = @bitCast(x.i64) },
        o.VT_CY => .{ .cy = x.i64 },
        o.VT_BOOL => .{ .boolean = @as(u16, @truncate(x.u32)) != 0 },
        o.VT_BSTR => .{ .str = bstrSlice(@ptrFromInt(x.ptr)) },
        o.VT_UNKNOWN, o.VT_DISPATCH => .{ .obj = @ptrFromInt(x.ptr) },
        o.VT_ERROR => .{ .err = @bitCast(x.u32) },
        else => null,
    };
}

// Round half to even (Automation's rounding)
fn bankers(x: f64) f64 {
    const r = @round(x);
    if (@abs(x - @trunc(x)) == 0.5) return 2 * @round(x / 2);
    return r;
}

const Num = union(enum) { int: i128, real: f64 };

fn asNumber(v: Val) ?Num {
    return switch (v) {
        .empty => .{ .int = 0 },
        .int => |i| .{ .int = i },
        .uint => |u| .{ .int = u },
        .real, .date => |r| .{ .real = r },
        .cy => |c| .{ .real = @as(f64, @floatFromInt(c)) / 10000 },
        .boolean => |b| .{ .int = if (b) -1 else 0 },
        .str => |s| parseNumber(s),
        .err => |e| .{ .int = e },
        else => null,
    };
}

fn asInt(n: Num, lo: i128, hi: i128) ?i128 {
    const i: i128 = switch (n) {
        .int => |i| i,
        .real => |r| blk: {
            if (std.math.isNan(r)) return null;
            const x = bankers(r);
            if (x < @as(f64, @floatFromInt(lo)) - 0.5 or x > @as(f64, @floatFromInt(hi)) + 0.5) return null;
            break :blk @intFromFloat(x);
        },
    };
    return if (i < lo or i > hi) null else i;
}

fn asReal(n: Num) f64 {
    return switch (n) {
        .int => |i| @floatFromInt(i),
        .real => |r| r,
    };
}

// NUMBERS FROM TEXT: spaces, a sign, digits with "," groups, ".", an
// exponent, or "&H" hex and "&O" octal
fn parseNumber(s: []const u16) ?Num {
    var b: [96]u8 = undefined;
    var n: usize = 0;
    var t = std.mem.trim(u16, s, &[_]u16{ ' ', '\t' });
    if (t.len >= 2 and t[0] == '&' and (t[1] == 'H' or t[1] == 'h' or t[1] == 'O' or t[1] == 'o')) {
        const base: u8 = if (t[1] == 'H' or t[1] == 'h') 16 else 8;
        t = t[2..];
        for (t) |c| {
            if (c > 127 or n >= b.len) return null;
            b[n] = @intCast(c);
            n += 1;
        }
        const v = std.fmt.parseInt(u32, b[0..n], base) catch return null;
        return .{ .int = @as(i32, @bitCast(v)) };
    }
    var real = false;
    for (t) |c| {
        if (c == ',') continue;
        if (c > 127 or n >= b.len) return null;
        if (c == '.' or c == 'e' or c == 'E') real = true;
        b[n] = @intCast(c);
        n += 1;
    }
    if (n == 0) return null;
    if (!real) {
        if (std.fmt.parseInt(i128, b[0..n], 10)) |i| return .{ .int = i } else |_| {}
    }
    for (b[0..n]) |c| switch (c) {
        '0'...'9', '.', '+', '-', 'e', 'E' => {},
        else => return null,
    };
    const f = std.fmt.parseFloat(f64, b[0..n]) catch return null;
    return .{ .real = f };
}

fn lowerEq(s: []const u16, word: []const u8) bool {
    if (s.len != word.len) return false;
    for (s, word) |c, w| {
        const l: u16 = if (c >= 'A' and c <= 'Z') c + 32 else c;
        if (l != w) return false;
    }
    return true;
}

fn parseBool(s: []const u16) ?bool {
    const t = std.mem.trim(u16, s, &[_]u16{ ' ', '\t' });
    for ([_][]const u8{ "true", "yes", "on", "#true#" }) |w| if (lowerEq(t, w)) return true;
    for ([_][]const u8{ "false", "no", "off", "#false#" }) |w| if (lowerEq(t, w)) return false;
    const n = parseNumber(t) orelse return null;
    return asReal(n) != 0;
}

// NUMBERS AS TEXT: printf's %G with digits significant ones (15 for
// doubles, 7 for floats)
fn formatReal(x: f64, digits: u8, out: []u8) []const u8 {
    if (std.math.isNan(x)) return "NaN";
    if (x == 0) return "0";
    var sci: [64]u8 = undefined;
    const t = (switch (digits) {
        7 => std.fmt.bufPrint(&sci, "{e:.6}", .{x}),
        else => std.fmt.bufPrint(&sci, "{e:.14}", .{x}),
    }) catch return "0";
    // "-d.ddddde-n": the digits and the exponent:
    var neg = false;
    var i: usize = 0;
    if (t[0] == '-') {
        neg = true;
        i = 1;
    }
    var ds: [24]u8 = undefined;
    var dn: usize = 0;
    while (i < t.len and t[i] != 'e') : (i += 1) {
        if (t[i] != '.') {
            ds[dn] = t[i];
            dn += 1;
        }
    }
    const exp = std.fmt.parseInt(i32, t[i + 1 ..], 10) catch 0;
    while (dn > 1 and ds[dn - 1] == '0') dn -= 1;
    var w = std.io.fixedBufferStream(out);
    const wr = w.writer();
    if (neg) wr.writeByte('-') catch {};
    if (exp < -4 or exp >= digits) {
        wr.writeByte(ds[0]) catch {};
        if (dn > 1) {
            wr.writeByte('.') catch {};
            wr.writeAll(ds[1..dn]) catch {};
        }
        wr.print("E{c}{d:0>2}", .{ @as(u8, if (exp < 0) '-' else '+'), @abs(exp) }) catch {};
    } else if (exp < 0) {
        wr.writeAll("0.") catch {};
        wr.writeByteNTimes('0', @intCast(-exp - 1)) catch {};
        wr.writeAll(ds[0..dn]) catch {};
    } else {
        const whole: usize = @intCast(exp + 1);
        if (dn <= whole) {
            wr.writeAll(ds[0..dn]) catch {};
            wr.writeByteNTimes('0', whole - dn) catch {};
        } else {
            wr.writeAll(ds[0..whole]) catch {};
            wr.writeByte('.') catch {};
            wr.writeAll(ds[whole..dn]) catch {};
        }
    }
    return w.getWritten();
}

fn formatCy(c: i64, out: []u8) []const u8 {
    const neg = c < 0;
    const m: u64 = @abs(c);
    var frac = m % 10000;
    var fd: usize = 4;
    while (fd > 0 and frac % 10 == 0) : (fd -= 1) frac /= 10;
    var w = std.io.fixedBufferStream(out);
    const wr = w.writer();
    if (neg) wr.writeByte('-') catch {};
    wr.print("{d}", .{m / 10000}) catch {};
    if (fd > 0) wr.print(".{d:0>[1]}", .{ frac, fd }) catch {};
    return w.getWritten();
}

// DATES: days since 30 December 1899, the fraction the time of day
// (a negative date's fraction counts forward too)

const epoch_days: i64 = -25569; // 30 December 1899 in days from 1970

// Days from 1970-01-01 of a civil date (proleptic Gregorian)
fn daysFromCivil(y0: i64, m: i64, d: i64) i64 {
    const y = if (m <= 2) y0 - 1 else y0;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const mp = @mod(m + 9, 12);
    const doy = @divFloor(153 * mp + 2, 5) + d - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

fn civilFromDays(z0: i64) [3]i64 {
    const z = z0 + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const d = doy - @divFloor(153 * mp + 2, 5) + 1;
    const m = if (mp < 10) mp + 3 else mp - 9;
    return .{ yoe + era * 400 + @as(i64, if (m <= 2) 1 else 0), m, d };
}

const Parts = struct { y: i64, m: i64, d: i64, hh: i64, mm: i64, ss: i64, dow: i64 };

const date_min = -657434.0; // 1 January 100
const date_max = 2958465.999999; // 31 December 9999

fn split(date: f64) ?Parts {
    if (!(date >= date_min and date <= date_max + 1)) return null;
    var day = @floor(date);
    var frac = date - day;
    if (date < 0) {
        // -1.25: the day before 30 December 1899, 6 o'clock:
        day = @ceil(date);
        frac = day - date;
    }
    var secs: i64 = @intFromFloat(@round(frac * 86400));
    var dn: i64 = @intFromFloat(day);
    if (secs >= 86400) {
        secs -= 86400;
        dn += if (date < 0) -1 else 1;
    }
    const c = civilFromDays(dn + epoch_days);
    return .{ .y = c[0], .m = c[1], .d = c[2], .hh = @divFloor(secs, 3600), .mm = @mod(@divFloor(secs, 60), 60), .ss = @mod(secs, 60), .dow = @mod(dn + epoch_days + 4, 7) };
}

fn join(y: i64, m: i64, d: i64, hh: i64, mm: i64, ss: i64) ?f64 {
    if (y < 100 or y > 9999 or m < 1 or m > 12 or d < 1 or d > 31 or hh < 0 or hh > 23 or mm < 0 or mm > 59 or ss < 0 or ss > 59) return null;
    const days: f64 = @floatFromInt(daysFromCivil(y, m, d) - epoch_days);
    const t = @as(f64, @floatFromInt(hh * 3600 + mm * 60 + ss)) / 86400;
    return if (days < 0) days - t else days + t;
}

pub fn VariantTimeToSystemTime(date: f64, out: ?*SYSTEMTIME) callconv(cc) i32 {
    const st = out orelse return 0;
    const p = split(date) orelse return 0;
    st.* = .{ .wYear = @intCast(p.y), .wMonth = @intCast(p.m), .wDayOfWeek = @intCast(p.dow), .wDay = @intCast(p.d), .wHour = @intCast(p.hh), .wMinute = @intCast(p.mm), .wSecond = @intCast(p.ss), .wMilliseconds = 0 };
    return 1;
}

pub fn SystemTimeToVariantTime(st: ?*const SYSTEMTIME, out: ?*f64) callconv(cc) i32 {
    const s = st orelse return 0;
    const r = out orelse return 0;
    r.* = join(s.wYear, s.wMonth, s.wDay, s.wHour, s.wMinute, s.wSecond) orelse return 0;
    return 1;
}

// MS-DOS's: date (year since 1980 << 9, month << 5, day), time (hour
// << 11, minute << 5, seconds / 2)
pub fn DosDateTimeToVariantTime(date: u16, time: u16, out: ?*f64) callconv(cc) i32 {
    const r = out orelse return 0;
    r.* = join(1980 + @as(i64, date >> 9), (date >> 5) & 15, date & 31, time >> 11, (time >> 5) & 63, @as(i64, time & 31) * 2) orelse return 0;
    return 1;
}

pub fn VariantTimeToDosDateTime(v: f64, date: ?*u16, time: ?*u16) callconv(cc) i32 {
    const d = date orelse return 0;
    const t = time orelse return 0;
    const p = split(v) orelse return 0;
    if (p.y < 1980 or p.y > 2107) return 0;
    d.* = @intCast(((p.y - 1980) << 9) | (p.m << 5) | p.d);
    t.* = @intCast((p.hh << 11) | (p.mm << 5) | @divFloor(p.ss, 2));
    return 1;
}

fn formatDate(date: f64, out: []u8) []const u8 {
    const p = split(date) orelse return "";
    var w = std.io.fixedBufferStream(out);
    const wr = w.writer();
    const whole = @trunc(date);
    const has_time = p.hh != 0 or p.mm != 0 or p.ss != 0;
    if (whole != 0) wr.print("{d}/{d}/{d}", .{ p.m, p.d, p.y }) catch {};
    if (has_time or whole == 0) {
        if (whole != 0) wr.writeByte(' ') catch {};
        const h12 = if (@mod(p.hh, 12) == 0) 12 else @mod(p.hh, 12);
        // unsigned: a signed one prints "+30":
        const mm: u8 = @intCast(p.mm);
        const ss: u8 = @intCast(p.ss);
        wr.print("{d}:{d:0>2}:{d:0>2} {s}", .{ h12, mm, ss, if (p.hh < 12) "AM" else "PM" }) catch {};
    }
    return w.getWritten();
}

// "2024-03-05", "3/5/2024", "3/5/24", then "14:30", "2:30:15 PM";
// a time alone is on 30 December 1899
fn parseDate(s: []const u16) ?f64 {
    var b: [64]u8 = undefined;
    const t = std.mem.trim(u16, s, &[_]u16{ ' ', '\t' });
    if (t.len == 0 or t.len > b.len) return null;
    for (t, 0..) |c, i| {
        if (c > 127) return null;
        b[i] = std.ascii.toLower(@intCast(c));
    }
    const text = b[0..t.len];
    var nums: [6]i64 = undefined;
    var seps: [6]u8 = undefined;
    var n: usize = 0;
    var i: usize = 0;
    var pm: ?bool = null;
    while (i < text.len) {
        const c = text[i];
        if (std.ascii.isDigit(c)) {
            if (n >= nums.len) return null;
            var v: i64 = 0;
            while (i < text.len and std.ascii.isDigit(text[i])) : (i += 1) v = v * 10 + (text[i] - '0');
            nums[n] = v;
            seps[n] = if (i < text.len) text[i] else 0;
            n += 1;
        } else if (std.mem.startsWith(u8, text[i..], "am")) {
            pm = false;
            i += 2;
        } else if (std.mem.startsWith(u8, text[i..], "pm")) {
            pm = true;
            i += 2;
        } else i += 1;
    }
    if (n == 0) return null;
    var y: i64 = 1899;
    var m: i64 = 12;
    var d: i64 = 30;
    var k: usize = 0;
    // a date: three numbers joined by "-", "/" or ".":
    if (n >= 3 and (seps[0] == '-' or seps[0] == '/' or seps[0] == '.') and seps[0] == seps[1]) {
        if (seps[0] == '-' and nums[0] > 31) {
            y = nums[0];
            m = nums[1];
            d = nums[2];
        } else {
            m = nums[0];
            d = nums[1];
            y = nums[2];
            if (y < 100) y += if (y < 30) 2000 else 1900;
        }
        k = 3;
    }
    var hh: i64 = 0;
    var mm: i64 = 0;
    var ss: i64 = 0;
    if (k < n) {
        hh = nums[k];
        if (k + 1 < n) mm = nums[k + 1];
        if (k + 2 < n) ss = nums[k + 2];
        if (k == 0 and seps[0] != ':' and pm == null) return null;
    }
    if (pm) |p| {
        if (hh < 1 or hh > 12) return null;
        if (hh == 12) hh = 0;
        if (p) hh += 12;
    }
    if (y == 1899 and m == 12 and d == 30) {
        if (hh > 23 or mm > 59 or ss > 59) return null;
        return @as(f64, @floatFromInt(hh * 3600 + mm * 60 + ss)) / 86400;
    }
    return join(y, m, d, hh, mm, ss);
}

// THE CHANGE

fn textOf(v: Val, flags: u32, buf: []u8) ?[]const u8 {
    return switch (v) {
        .empty => "",
        .int => |i| std.fmt.bufPrint(buf, "{d}", .{i}) catch null,
        .uint => |u| std.fmt.bufPrint(buf, "{d}", .{u}) catch null,
        .real => |r| formatReal(r, 15, buf),
        .cy => |c| formatCy(c, buf),
        .date => |d| formatDate(d, buf),
        .boolean => |x| if (flags & (VARIANT_ALPHABOOL | VARIANT_LOCALBOOL) != 0) (if (x) "True" else "False") else (if (x) "-1" else "0"),
        .err => |e| std.fmt.bufPrint(buf, "{d}", .{e}) catch null,
        else => null,
    };
}

fn setInt(out: *VARIANT, vt: u16, i: i128) void {
    out.* = .{ .vt = vt, .value = .{ .i64 = 0 } };
    out.value.i64 = @truncate(i);
}

fn change(out: *VARIANT, v: Val, vt: u16, flags: u32) HRESULT {
    out.* = .{ .vt = vt, .value = .{ .i64 = 0 } };
    if (v == .null) return if (vt == o.VT_NULL) S_OK else DISP_E_TYPEMISMATCH;
    switch (vt) {
        o.VT_EMPTY => {},
        o.VT_NULL => if (v != .empty) return DISP_E_TYPEMISMATCH,
        o.VT_I1, o.VT_UI1, o.VT_I2, o.VT_UI2, o.VT_I4, o.VT_UI4, o.VT_INT, o.VT_UINT, o.VT_I8, o.VT_UI8, o.VT_ERROR => {
            if (vt == o.VT_ERROR and v != .err and v != .int and v != .uint) return DISP_E_TYPEMISMATCH;
            const n = asNumber(v) orelse return DISP_E_TYPEMISMATCH;
            const range: [2]i128 = switch (vt) {
                o.VT_I1 => .{ -128, 127 },
                o.VT_UI1 => .{ 0, 255 },
                o.VT_I2 => .{ -32768, 32767 },
                o.VT_UI2 => .{ 0, 65535 },
                o.VT_I4, o.VT_INT, o.VT_ERROR => .{ std.math.minInt(i32), std.math.maxInt(i32) },
                o.VT_UI4, o.VT_UINT => .{ 0, std.math.maxInt(u32) },
                o.VT_I8 => .{ std.math.minInt(i64), std.math.maxInt(i64) },
                else => .{ 0, std.math.maxInt(u64) },
            };
            const i = asInt(n, range[0], range[1]) orelse return DISP_E_OVERFLOW;
            // the small ones kept in the low bytes, as Windows does:
            if (vt == o.VT_UI8) out.value.i64 = @bitCast(@as(u64, @intCast(i))) else if (vt == o.VT_I8) out.value.i64 = @intCast(i) else out.value.u32 = @truncate(@as(u64, @bitCast(@as(i64, @intCast(i)))));
        },
        o.VT_R4 => {
            const n = asNumber(v) orelse return DISP_E_TYPEMISMATCH;
            const r = asReal(n);
            if (@abs(r) > std.math.floatMax(f32)) return DISP_E_OVERFLOW;
            out.value.u32 = @bitCast(@as(f32, @floatCast(r)));
        },
        o.VT_R8 => {
            const n = asNumber(v) orelse return DISP_E_TYPEMISMATCH;
            out.value.i64 = @bitCast(asReal(n));
        },
        o.VT_DATE => {
            const d: f64 = switch (v) {
                .str => |s| parseDate(s) orelse return DISP_E_TYPEMISMATCH,
                else => asReal(asNumber(v) orelse return DISP_E_TYPEMISMATCH),
            };
            if (!(d >= date_min and d <= date_max + 1)) return DISP_E_OVERFLOW;
            out.value.i64 = @bitCast(d);
        },
        o.VT_CY => {
            const c: i128 = switch (v) {
                .cy => |c| c,
                else => switch (asNumber(v) orelse return DISP_E_TYPEMISMATCH) {
                    .int => |i| i * 10000,
                    .real => |r| asInt(.{ .real = r * 10000 }, std.math.minInt(i64), std.math.maxInt(i64)) orelse return DISP_E_OVERFLOW,
                },
            };
            if (c < std.math.minInt(i64) or c > std.math.maxInt(i64)) return DISP_E_OVERFLOW;
            out.value.i64 = @intCast(c);
        },
        o.VT_BOOL => {
            const x: bool = switch (v) {
                .boolean => |x| x,
                .str => |s| parseBool(s) orelse return DISP_E_TYPEMISMATCH,
                else => asReal(asNumber(v) orelse return DISP_E_TYPEMISMATCH) != 0,
            };
            out.value.u32 = if (x) 0xFFFF else 0;
        },
        o.VT_BSTR => {
            const b: BSTR = switch (v) {
                .str => |s| ole.SysAllocStringLen(s.ptr, @intCast(s.len)),
                else => blk: {
                    var buf: [96]u8 = undefined;
                    const t = textOf(v, flags, &buf) orelse return DISP_E_TYPEMISMATCH;
                    break :blk bstrOf(t);
                },
            };
            out.value.ptr = @intFromPtr(b orelse return E_OUTOFMEMORY);
        },
        o.VT_UNKNOWN, o.VT_DISPATCH => switch (v) {
            .empty => {},
            .obj => |p| if (p) |q| {
                var r: ?*anyopaque = null;
                const res = query(q, if (vt == o.VT_UNKNOWN) IID_IUnknown else IID_IDispatch, &r);
                if (res != S_OK) return if (res == hr(0x80004002)) DISP_E_TYPEMISMATCH else res;
                out.value.ptr = @intFromPtr(r);
            },
            else => return DISP_E_TYPEMISMATCH,
        },
        o.VT_DECIMAL, o.VT_VARIANT, o.VT_RECORD => return DISP_E_BADVARTYPE,
        else => return DISP_E_BADVARTYPE,
    }
    return S_OK;
}

// An object's value: IDispatch::Invoke (slot 6) of DISPID_VALUE (0)
// as a property get
const DISPPARAMS = extern struct { rgvarg: ?[*]VARIANT, rgdispidNamedArgs: ?[*]i32, cArgs: u32, cNamedArgs: u32 };

fn valueOf(obj: *anyopaque, lcid: u32, out: *VARIANT) HRESULT {
    var d: ?*anyopaque = null;
    if (query(obj, IID_IDispatch, &d) != S_OK) return DISP_E_TYPEMISMATCH;
    defer _ = vcall(d.?, 2);
    var params: DISPPARAMS = .{ .rgvarg = null, .rgdispidNamedArgs = null, .cArgs = 0, .cNamedArgs = 0 };
    const null_iid = std.mem.zeroes(GUID);
    const invoke = method(*const fn (*anyopaque, i32, *const GUID, u32, u16, *DISPPARAMS, *VARIANT, ?*anyopaque, ?*u32) callconv(cc) HRESULT, d.?, 6);
    out.* = .{ .vt = o.VT_EMPTY, .value = .{ .i64 = 0 } };
    const r = invoke(d.?, 0, &null_iid, lcid, 2, &params, out, null, null);
    return if (r < 0) DISP_E_TYPEMISMATCH else S_OK;
}

pub fn VariantChangeTypeEx(dst: ?*VARIANT, src: ?*const VARIANT, lcid: u32, flags: u16, vt: u16) callconv(cc) HRESULT {
    const d = dst orelse return E_INVALIDARG;
    const s0 = src orelse return E_INVALIDARG;
    if (vt & o.VT_BYREF != 0) return DISP_E_BADVARTYPE;
    // the source's value (a BYREF one's copied, an object's asked):
    var own: VARIANT = .{ .vt = o.VT_EMPTY, .value = .{ .i64 = 0 } };
    defer _ = ole.VariantClear(&own);
    var s = s0;
    if (s.vt & o.VT_BYREF != 0) {
        const r = deref(s, &own);
        if (r != S_OK) return r;
        s = &own;
    }
    if (s.vt == vt or vt & o.VT_ARRAY != 0) {
        if (s.vt != vt) return DISP_E_TYPEMISMATCH;
        var tmp: VARIANT = .{ .vt = o.VT_EMPTY, .value = .{ .i64 = 0 } };
        const r = ole.VariantCopy(&tmp, s);
        if (r != S_OK) return r;
        _ = ole.VariantClear(d);
        d.* = tmp;
        return S_OK;
    }
    if ((s.vt == o.VT_DISPATCH or s.vt == o.VT_UNKNOWN) and vt != o.VT_DISPATCH and vt != o.VT_UNKNOWN and s.value.ptr != 0) {
        if (flags & VARIANT_NOVALUEPROP != 0) return DISP_E_TYPEMISMATCH;
        var value: VARIANT = undefined;
        const r = valueOf(@ptrFromInt(s.value.ptr), lcid, &value);
        if (r != S_OK) return r;
        defer _ = ole.VariantClear(&value);
        if (value.vt == o.VT_DISPATCH or value.vt == o.VT_UNKNOWN) return DISP_E_TYPEMISMATCH;
        return VariantChangeTypeEx(d, &value, lcid, flags, vt);
    }
    const v = read(s) orelse return DISP_E_BADVARTYPE;
    var tmp: VARIANT = undefined;
    const r = change(&tmp, v, vt, flags);
    if (r != S_OK) return r;
    _ = ole.VariantClear(d);
    d.* = tmp;
    return S_OK;
}

pub fn VariantChangeType(dst: ?*VARIANT, src: ?*const VARIANT, flags: u16, vt: u16) callconv(cc) HRESULT {
    return VariantChangeTypeEx(dst, src, 0x0409, flags, vt);
}

// THE Var* CONVERSIONS (the same rules, one value at a time)

fn fromStr(s: ?[*:0]const u16, flags: u32, vt: u16, out: *VARIANT) HRESULT {
    const p = s orelse return E_INVALIDARG;
    return change(out, .{ .str = std.mem.span(p) }, vt, flags);
}

pub fn VarI4FromStr(s: ?[*:0]const u16, _: u32, flags: u32, out: ?*i32) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    var v: VARIANT = undefined;
    const res = fromStr(s, flags, o.VT_I4, &v);
    if (res == S_OK) r.* = @bitCast(v.value.u32);
    return res;
}

pub fn VarR8FromStr(s: ?[*:0]const u16, _: u32, flags: u32, out: ?*f64) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    var v: VARIANT = undefined;
    const res = fromStr(s, flags, o.VT_R8, &v);
    if (res == S_OK) r.* = @bitCast(v.value.i64);
    return res;
}

pub fn VarBoolFromStr(s: ?[*:0]const u16, _: u32, flags: u32, out: ?*i16) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    var v: VARIANT = undefined;
    const res = fromStr(s, flags, o.VT_BOOL, &v);
    if (res == S_OK) r.* = @bitCast(@as(u16, @truncate(v.value.u32)));
    return res;
}

// CURRENCY: an i64 of ten-thousandths (CY); doubles rounded half to
// even, DISP_E_OVERFLOW past its range
pub fn VarCyFromR8(x: f64, out: ?*i64) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    var v: VARIANT = undefined;
    const res = change(&v, .{ .real = x }, o.VT_CY, 0);
    if (res == S_OK) r.* = v.value.i64;
    return res;
}

pub fn VarCyFromI4(x: i32, out: ?*i64) callconv(cc) HRESULT {
    (out orelse return E_INVALIDARG).* = @as(i64, x) * 10000;
    return S_OK;
}

pub fn VarR8FromCy(c: i64, out: ?*f64) callconv(cc) HRESULT {
    (out orelse return E_INVALIDARG).* = @as(f64, @floatFromInt(c)) / 10000;
    return S_OK;
}

pub fn VarI4FromCy(c: i64, out: ?*i32) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    var v: VARIANT = undefined;
    const res = change(&v, .{ .cy = c }, o.VT_I4, 0);
    if (res == S_OK) r.* = @bitCast(v.value.u32);
    return res;
}

pub fn VarCyFromStr(s: ?[*:0]const u16, _: u32, flags: u32, out: ?*i64) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    var v: VARIANT = undefined;
    const res = fromStr(s, flags, o.VT_CY, &v);
    if (res == S_OK) r.* = v.value.i64;
    return res;
}

pub fn VarDateFromStr(s: ?[*:0]const u16, _: u32, flags: u32, out: ?*f64) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    var v: VARIANT = undefined;
    const res = fromStr(s, flags, o.VT_DATE, &v);
    if (res == S_OK) r.* = @bitCast(v.value.i64);
    return res;
}

fn toBstr(v: Val, flags: u32, out: ?*BSTR) HRESULT {
    const r = out orelse return E_INVALIDARG;
    r.* = null;
    var x: VARIANT = undefined;
    const res = change(&x, v, o.VT_BSTR, flags);
    if (res == S_OK) r.* = @ptrFromInt(x.value.ptr);
    return res;
}

// VarBstrFromBool says "True" or "False" (VariantChangeType: -1, 0)
pub fn VarBstrFromBool(x: i16, _: u32, flags: u32, out: ?*BSTR) callconv(cc) HRESULT {
    return toBstr(.{ .boolean = x != 0 }, flags | VARIANT_ALPHABOOL, out);
}

pub fn VarBstrFromCy(c: i64, _: u32, flags: u32, out: ?*BSTR) callconv(cc) HRESULT {
    return toBstr(.{ .cy = c }, flags, out);
}

pub fn VarBstrFromDate(d: f64, _: u32, flags: u32, out: ?*BSTR) callconv(cc) HRESULT {
    return toBstr(.{ .date = d }, flags, out);
}

pub fn VarBstrFromR8(x: f64, _: u32, flags: u32, out: ?*BSTR) callconv(cc) HRESULT {
    return toBstr(.{ .real = x }, flags, out);
}

pub fn VarBstrFromI4(x: i32, _: u32, flags: u32, out: ?*BSTR) callconv(cc) HRESULT {
    return toBstr(.{ .int = x }, flags, out);
}

// VARCMP_LT 0, EQ 1, GT 2, NULL 3 (NORM_IGNORECASE 1)
pub fn VarBstrCmp(x: BSTR, y: BSTR, _: u32, flags: u32) callconv(cc) HRESULT {
    const p = bstrSlice(x);
    const q = bstrSlice(y);
    const n = @min(p.len, q.len);
    for (p[0..n], q[0..n]) |c0, d0| {
        const c = if (flags & 1 != 0) zdos.win32.upper(c0) else c0;
        const d = if (flags & 1 != 0) zdos.win32.upper(d0) else d0;
        if (c != d) return if (c < d) 0 else 2;
    }
    return if (p.len == q.len) 1 else if (p.len < q.len) 0 else 2;
}

pub fn VarBstrCat(x: BSTR, y: BSTR, out: ?*BSTR) callconv(cc) HRESULT {
    const r = out orelse return E_INVALIDARG;
    const p = bstrSlice(x);
    const q = bstrSlice(y);
    const b = ole.SysAllocStringLen(null, @intCast(p.len + q.len)) orelse return E_OUTOFMEMORY;
    @memcpy(b[0..p.len], p);
    @memcpy(b[p.len..][0..q.len], q);
    r.* = b;
    return S_OK;
}

// VarNeg and VarNot: numbers, booleans and number text
pub fn VarNeg(in: ?*const VARIANT, out: ?*VARIANT) callconv(cc) HRESULT {
    const s = in orelse return E_INVALIDARG;
    const d = out orelse return E_INVALIDARG;
    const v = read(s) orelse return DISP_E_BADVARTYPE;
    var tmp: VARIANT = undefined;
    const r: HRESULT = switch (v) {
        .null => change(&tmp, .null, o.VT_NULL, 0),
        .empty => change(&tmp, .{ .int = 0 }, o.VT_I2, 0),
        .int => |i| if (s.vt == o.VT_UI1) change(&tmp, .{ .int = -i }, o.VT_I2, 0) else change(&tmp, .{ .int = -%i }, if (i == std.math.minInt(i32) and s.vt == o.VT_I4) o.VT_R8 else s.vt, 0),
        .uint => |u| change(&tmp, .{ .real = -@as(f64, @floatFromInt(u)) }, o.VT_R8, 0),
        .real => |x| change(&tmp, .{ .real = -x }, s.vt, 0),
        .date => |x| change(&tmp, .{ .real = -x }, o.VT_DATE, 0),
        .cy => |c| change(&tmp, .{ .cy = -%c }, o.VT_CY, 0),
        .boolean => |b| change(&tmp, .{ .int = if (b) 1 else 0 }, o.VT_I2, 0),
        .str => |t| change(&tmp, .{ .real = -asReal(parseNumber(t) orelse return DISP_E_TYPEMISMATCH) }, o.VT_R8, 0),
        else => DISP_E_TYPEMISMATCH,
    };
    if (r != S_OK) return r;
    d.* = tmp;
    return S_OK;
}

pub fn VarNot(in: ?*const VARIANT, out: ?*VARIANT) callconv(cc) HRESULT {
    const s = in orelse return E_INVALIDARG;
    const d = out orelse return E_INVALIDARG;
    const v = read(s) orelse return DISP_E_BADVARTYPE;
    var tmp: VARIANT = undefined;
    const r: HRESULT = switch (v) {
        .null => change(&tmp, .null, o.VT_NULL, 0),
        .empty => change(&tmp, .{ .int = -1 }, o.VT_I2, 0),
        .boolean => |b| change(&tmp, .{ .boolean = !b }, o.VT_BOOL, 0),
        .int, .uint => blk: {
            const n = asNumber(v).?.int;
            break :blk switch (s.vt) {
                o.VT_UI1 => change(&tmp, .{ .int = ~@as(u8, @intCast(n)) }, o.VT_UI1, 0),
                o.VT_I8 => change(&tmp, .{ .int = ~@as(i64, @intCast(n)) }, o.VT_I8, 0),
                o.VT_UI8 => change(&tmp, .{ .uint = ~@as(u64, @intCast(n)) }, o.VT_UI8, 0),
                o.VT_UI4, o.VT_UINT => change(&tmp, .{ .int = ~@as(u32, @intCast(n)) }, o.VT_UI4, 0),
                o.VT_I2 => change(&tmp, .{ .int = ~@as(i16, @intCast(n)) }, o.VT_I2, 0),
                else => change(&tmp, .{ .int = ~@as(i32, @intCast(@as(i64, @truncate(n)))) }, o.VT_I4, 0),
            };
        },
        .real, .date, .cy, .str => blk: {
            const n = asNumber(v) orelse break :blk DISP_E_TYPEMISMATCH;
            const i = asInt(n, std.math.minInt(i32), std.math.maxInt(i32)) orelse break :blk DISP_E_OVERFLOW;
            break :blk change(&tmp, .{ .int = ~@as(i32, @intCast(i)) }, o.VT_I4, 0);
        },
        else => DISP_E_TYPEMISMATCH,
    };
    if (r != S_OK) return r;
    d.* = tmp;
    return S_OK;
}

// IDISPATCH OVER A TYPE INFO: its own GetIDsOfNames (slot 10) and
// Invoke (slot 11)

pub fn DispGetIDsOfNames(info: ?*anyopaque, names: ?[*]const ?[*:0]const u16, n: u32, ids: ?[*]i32) callconv(cc) HRESULT {
    const t = info orelse return E_INVALIDARG;
    return method(*const fn (*anyopaque, ?[*]const ?[*:0]const u16, u32, ?[*]i32) callconv(cc) HRESULT, t, 10)(t, names, n, ids);
}

pub fn DispInvoke(this: ?*anyopaque, info: ?*anyopaque, id: i32, flags: u16, params: ?*anyopaque, result: ?*VARIANT, excep: ?*anyopaque, arg_err: ?*u32) callconv(cc) HRESULT {
    const t = info orelse return E_INVALIDARG;
    return method(*const fn (*anyopaque, ?*anyopaque, i32, u16, ?*anyopaque, ?*VARIANT, ?*anyopaque, ?*u32) callconv(cc) HRESULT, t, 11)(t, this, id, flags, params, result, excep, arg_err);
}

// ACTIVE OBJECTS: in OLE's Running Object Table under the item
// moniker "!{CLSID}"

var ole_t: ?*const zdos.ole_api.Api = null;

fn OLE() ?*const zdos.ole_api.Api {
    if (ole_t == null) ole_t = zdos.library(zdos.ole_api.Api, "OLE") catch return null;
    return ole_t;
}

fn activeMoniker(clsid: *const GUID, out: *?*anyopaque) HRESULT {
    const l = OLE() orelse return E_FAIL;
    var text: [39]u16 = undefined;
    _ = l.StringFromGUID2(clsid, &text, 39);
    const bang = [_:0]u16{'!'};
    return l.CreateItemMoniker(&bang, @ptrCast(&text), out);
}

fn rot() ?*anyopaque {
    const l = OLE() orelse return null;
    var r: ?*anyopaque = null;
    if (l.GetRunningObjectTable(0, &r) != S_OK) return null;
    return r;
}

pub fn RegisterActiveObject(obj: ?*anyopaque, clsid: ?*const GUID, flags: u32, cookie: ?*u32) callconv(cc) HRESULT {
    const p = obj orelse return E_INVALIDARG;
    const c = clsid orelse return E_INVALIDARG;
    const k = cookie orelse return E_INVALIDARG;
    var mk: ?*anyopaque = null;
    var r = activeMoniker(c, &mk);
    if (r < 0) return r;
    defer _ = vcall(mk.?, 2);
    const t = rot() orelse return E_FAIL;
    // ACTIVEOBJECT_WEAK 1: ROTFLAGS_REGISTRATIONKEEPSALIVE otherwise:
    r = method(*const fn (*anyopaque, u32, ?*anyopaque, ?*anyopaque, ?*u32) callconv(cc) HRESULT, t, 3)(t, if (flags & 1 != 0) 0 else 1, p, mk, k);
    return if (r < 0) r else S_OK;
}

pub fn RevokeActiveObject(cookie: u32, _: ?*anyopaque) callconv(cc) HRESULT {
    const t = rot() orelse return E_FAIL;
    return method(*const fn (*anyopaque, u32) callconv(cc) HRESULT, t, 4)(t, cookie);
}

pub fn GetActiveObject(clsid: ?*const GUID, _: ?*anyopaque, out: ?*?*anyopaque) callconv(cc) HRESULT {
    const r0 = out orelse return E_POINTER;
    r0.* = null;
    const c = clsid orelse return E_INVALIDARG;
    var mk: ?*anyopaque = null;
    const r = activeMoniker(c, &mk);
    if (r < 0) return r;
    defer _ = vcall(mk.?, 2);
    const t = rot() orelse return MK_E_UNAVAILABLE;
    return method(*const fn (*anyopaque, ?*anyopaque, ?*?*anyopaque) callconv(cc) HRESULT, t, 6)(t, mk, r0);
}

// Property pages (OLE controls' frames): not shown here
pub fn OleCreatePropertyFrame(_: usize, _: u32, _: u32, _: ?[*:0]const u16, _: u32, _: ?*anyopaque, _: u32, _: ?*const GUID, _: u32, _: u32, _: ?*anyopaque) callconv(cc) HRESULT {
    return E_NOTIMPL;
}
