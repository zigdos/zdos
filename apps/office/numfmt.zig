// Number formats and serial dates (ECMA-376 part 1, 18.8.30)
const std = @import("std");

// SERIAL DATES

pub const DateTime = struct {
    year: i32,
    month: u8,
    day: u8,
    hour: u8 = 0,
    minute: u8 = 0,
    second: u8 = 0,
    // Thousandths of a second:
    milli: u16 = 0,
    // 0 Sunday:
    weekday: u8 = 0,
};

// days_from_civil and civil_from_days (H. Hinnant, "chrono-Compatible
// Low-Level Date Algorithms"):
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
    return .{ .y = era * 400 + yoe + @as(i64, if (m <= 2) 1 else 0), .m = @intCast(m), .d = @intCast(d) };
}

const epoch = -25569; // 1899-12-30 from 1970-01-01

// The serial of a date, null outside 1900-9999. Months and days
// past their ends roll into the next; years 0-1899 count from 1900
pub fn serial(year_in: i64, month: i64, day: i64) ?f64 {
    var y = year_in;
    if (y >= 0 and y < 1900) y += 1900;
    y += @divFloor(month - 1, 12);
    const m = @mod(month - 1, 12) + 1;
    var start = daysFromCivil(y, m, 1) - epoch;
    // Before March 1900 one day less (the format's 29 February):
    if (start < 61) start -= 1;
    const s = start + day - 1;
    if (s < 0 or y > 9999) return null;
    return @floatFromInt(s);
}

pub fn fromSerial(v: f64) ?DateTime {
    if (!(v >= 0) or v >= 2958466) return null;
    var days: i64 = @intFromFloat(@floor(v));
    var ms: i64 = @intFromFloat(@round((v - @floor(v)) * 86400000.0));
    if (ms >= 86400000) {
        days += 1;
        ms -= 86400000;
    }
    var dt: DateTime = undefined;
    if (days == 60) {
        dt = .{ .year = 1900, .month = 2, .day = 29 };
    } else {
        const real = if (days < 60) days + 1 else days;
        const c = civilFromDays(real + epoch);
        dt = .{ .year = @intCast(c.y), .month = c.m, .day = c.d };
    }
    // Weekdays from serial 1, a Sunday:
    dt.weekday = @intCast(@mod(days + 6, 7));
    dt.hour = @intCast(@divFloor(ms, 3600000));
    dt.minute = @intCast(@mod(@divFloor(ms, 60000), 60));
    dt.second = @intCast(@mod(@divFloor(ms, 1000), 60));
    dt.milli = @intCast(@mod(ms, 1000));
    return dt;
}

// From the clock (UTC or local, as the system keeps it):
pub fn fromClock(year: i64, month: i64, day: i64, h: u32, m: u32, s: u32) f64 {
    const d = serial(year, month, day) orelse 0;
    return d + (@as(f64, @floatFromInt(h)) * 3600 + @as(f64, @floatFromInt(m)) * 60 + @as(f64, @floatFromInt(s))) / 86400.0;
}

// BUILT-IN FORMATS

pub fn builtin(id: u32) ?[]const u8 {
    return switch (id) {
        0 => "General",
        1 => "0",
        2 => "0.00",
        3 => "#,##0",
        4 => "#,##0.00",
        5 => "$#,##0_);($#,##0)",
        6 => "$#,##0_);[Red]($#,##0)",
        7 => "$#,##0.00_);($#,##0.00)",
        8 => "$#,##0.00_);[Red]($#,##0.00)",
        9 => "0%",
        10 => "0.00%",
        11 => "0.00E+00",
        12 => "# ?/?",
        13 => "# ??/??",
        14 => "yyyy-mm-dd",
        15 => "d-mmm-yy",
        16 => "d-mmm",
        17 => "mmm-yy",
        18 => "h:mm AM/PM",
        19 => "h:mm:ss AM/PM",
        20 => "h:mm",
        21 => "h:mm:ss",
        22 => "yyyy-mm-dd h:mm",
        37 => "#,##0 ;(#,##0)",
        38 => "#,##0 ;[Red](#,##0)",
        39 => "#,##0.00;(#,##0.00)",
        40 => "#,##0.00;[Red](#,##0.00)",
        45 => "mm:ss",
        46 => "[h]:mm:ss",
        47 => "mm:ss.0",
        48 => "##0.0E+0",
        49 => "@",
        else => null,
    };
}

pub fn isGeneral(code: []const u8) bool {
    return code.len == 0 or std.ascii.eqlIgnoreCase(code, "General");
}

// Has date or time parts (outside quotes and brackets):
pub fn isDate(code: []const u8) bool {
    var i: usize = 0;
    while (i < code.len) : (i += 1) {
        const c = code[i];
        switch (c) {
            '"' => i = std.mem.indexOfScalarPos(u8, code, i + 1, '"') orelse code.len,
            '\\', '_', '*' => i += 1,
            '[' => {
                const e = std.mem.indexOfScalarPos(u8, code, i, ']') orelse code.len;
                const inner = code[i + 1 .. @min(e, code.len)];
                if (inner.len > 0 and (inner[0] == 'h' or inner[0] == 'H' or inner[0] == 'm' or inner[0] == 'M' or inner[0] == 's' or inner[0] == 'S')) return true;
                i = e;
            },
            'y', 'Y', 'd', 'D', 'h', 'H', 's', 'S', 'm', 'M' => return true,
            ';' => return false,
            else => {},
        }
    }
    return false;
}

// FORMATTING

const Out = struct {
    buf: []u8,
    n: usize = 0,

    fn put(self: *Out, s: []const u8) void {
        const k = @min(s.len, self.buf.len - self.n);
        @memcpy(self.buf[self.n..][0..k], s[0..k]);
        self.n += k;
    }

    fn ch(self: *Out, c: u8) void {
        if (self.n < self.buf.len) {
            self.buf[self.n] = c;
            self.n += 1;
        }
    }

    fn num(self: *Out, v: anytype, width: usize) void {
        var b: [24]u8 = undefined;
        const s = std.fmt.bufPrint(&b, "{d}", .{v}) catch return;
        var k = s.len;
        while (k < width) : (k += 1) self.ch('0');
        self.put(s);
    }

    fn slice(self: *const Out) []const u8 {
        return self.buf[0..self.n];
    }
};

// The section for v and whether a minus sign is the section's:
fn section(code: []const u8, v: f64) struct { s: []const u8, signed: bool } {
    var parts: [4][]const u8 = undefined;
    var n: usize = 0;
    var start: usize = 0;
    var i: usize = 0;
    while (i < code.len) : (i += 1) {
        switch (code[i]) {
            '"' => i = std.mem.indexOfScalarPos(u8, code, i + 1, '"') orelse code.len,
            '\\' => i += 1,
            '[' => i = std.mem.indexOfScalarPos(u8, code, i, ']') orelse code.len,
            ';' => if (n < 3) {
                parts[n] = code[start..i];
                n += 1;
                start = i + 1;
            },
            else => {},
        }
    }
    parts[n] = code[@min(start, code.len)..];
    n += 1;
    if (v < 0 and n >= 2) return .{ .s = parts[1], .signed = true };
    if (v == 0 and n >= 3) return .{ .s = parts[2], .signed = true };
    return .{ .s = parts[0], .signed = false };
}

// v in format code, into buf:
pub fn format(buf: []u8, v: f64, code_in: []const u8) []const u8 {
    if (isGeneral(code_in)) return general(buf, v, 11);
    const sec = section(code_in, v);
    if (sec.s.len == 0) return buf[0..0];
    if (isGeneral(std.mem.trim(u8, sec.s, " "))) {
        return general(buf, if (sec.signed) @abs(v) else v, 11);
    }
    if (isDate(sec.s)) return dateFormat(buf, v, sec.s);
    return numberFormat(buf, if (sec.signed) @abs(v) else v, sec.s);
}

// The General format in at most width characters (15 significant
// digits at most; wider if nothing fits):
pub fn general(buf: []u8, v: f64, width: usize) []const u8 {
    if (v == 0) return std.fmt.bufPrint(buf, "0", .{}) catch buf[0..0];
    if (std.math.isNan(v) or std.math.isInf(v)) return std.fmt.bufPrint(buf, "#NUM!", .{}) catch buf[0..0];
    const exp10: i32 = @intFromFloat(@floor(std.math.log10(@abs(v))));
    var b: [128]u8 = undefined;
    var last: []const u8 = "";
    var sig: usize = 15;
    while (sig >= 1) : (sig -= 1) {
        // Plain digits where the integer part fits in sig:
        if (exp10 > -5 and exp10 < 15 and @as(i32, @intCast(sig)) >= exp10 + 1) {
            const decimals: usize = @intCast(@as(i32, @intCast(sig)) - 1 - exp10);
            var s = std.fmt.formatFloat(&b, v, .{ .mode = .decimal, .precision = @min(decimals, 30) }) catch return buf[0..0];
            if (std.mem.indexOfScalar(u8, s, '.') != null) {
                s = std.mem.trimRight(u8, s, "0");
                if (s[s.len - 1] == '.') s = s[0 .. s.len - 1];
            }
            if (s.len <= width) return copyOut(buf, s);
            if (last.len == 0) last = copyOut(buf, s);
            continue;
        }
        const s = std.fmt.formatFloat(&b, v, .{ .mode = .scientific, .precision = sig - 1 }) catch return buf[0..0];
        var tb: [64]u8 = undefined;
        const t = tidyScientific(&tb, s);
        if (t.len <= width) return copyOut(buf, t);
        last = copyOut(buf, t);
        if (sig == 1) break;
    }
    return last;
}

fn copyOut(buf: []u8, s: []const u8) []const u8 {
    const n = @min(s.len, buf.len);
    std.mem.copyForwards(u8, buf[0..n], s[0..n]);
    return buf[0..n];
}

// "1.50000e3" -> "1.5E+03"
fn tidyScientific(buf: []u8, s: []const u8) []const u8 {
    const e = std.mem.indexOfAny(u8, s, "eE") orelse s.len;
    var mant = s[0..e];
    if (std.mem.indexOfScalar(u8, mant, '.') != null) {
        mant = std.mem.trimRight(u8, mant, "0");
        if (mant[mant.len - 1] == '.') mant = mant[0 .. mant.len - 1];
    }
    const ex = std.fmt.parseInt(i32, s[@min(e + 1, s.len)..], 10) catch 0;
    const r = std.fmt.bufPrint(buf, "{s}E{c}{d:0>2}", .{ mant, @as(u8, if (ex < 0) '-' else '+'), @abs(ex) }) catch return buf[0..0];
    return r;
}

fn numberFormat(buf: []u8, v_in: f64, s: []const u8) []const u8 {
    // Literals before and after the digits, the digits' shape:
    var pre: [64]u8 = undefined;
    var post: [64]u8 = undefined;
    var pre_o = Out{ .buf = &pre };
    var post_o = Out{ .buf = &post };
    var int_zeros: usize = 0;
    var dec_zeros: usize = 0;
    var dec_opt: usize = 0;
    var dec_space: usize = 0;
    var grouping = false;
    var percent: usize = 0;
    var scale: usize = 0;
    var seen_digit = false;
    var in_dec = false;
    var after = false;
    var exp_zeros: usize = 0;
    var exp_plus = false;
    var exp = false;
    var text_only = true;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        const o = if (seen_digit) &post_o else &pre_o;
        switch (c) {
            '"' => {
                const e = std.mem.indexOfScalarPos(u8, s, i + 1, '"') orelse s.len;
                o.put(s[i + 1 .. e]);
                i = e;
            },
            '\\' => if (i + 1 < s.len) {
                o.ch(s[i + 1]);
                i += 1;
            },
            '_' => {
                o.ch(' ');
                i += 1;
            },
            '*' => i += 1,
            '[' => {
                const e = std.mem.indexOfScalarPos(u8, s, i, ']') orelse s.len;
                const inner = s[i + 1 .. @min(e, s.len)];
                // The symbol of [$sym-locale]:
                if (inner.len > 1 and inner[0] == '$') {
                    const dash = std.mem.indexOfScalar(u8, inner, '-') orelse inner.len;
                    o.put(inner[1..dash]);
                }
                i = e;
            },
            '0', '#', '?' => {
                text_only = false;
                if (after) continue;
                seen_digit = true;
                if (exp) {
                    if (c == '0') exp_zeros += 1;
                } else if (in_dec) {
                    if (c == '0') dec_zeros += 1 else if (c == '?') dec_space += 1 else dec_opt += 1;
                } else if (c == '0') int_zeros += 1;
            },
            '.' => {
                if (exp or after) {
                    o.ch(c);
                } else {
                    in_dec = true;
                    seen_digit = true;
                }
            },
            ',' => {
                if (!seen_digit) {
                    o.ch(c);
                } else if (i + 1 < s.len and (s[i + 1] == '0' or s[i + 1] == '#' or s[i + 1] == '?') and !in_dec) {
                    grouping = true;
                } else if (!in_dec) {
                    scale += 1;
                }
            },
            '%' => {
                percent += 1;
                o.ch('%');
                if (seen_digit) after = true;
            },
            'E', 'e' => if (seen_digit and i + 1 < s.len and (s[i + 1] == '+' or s[i + 1] == '-')) {
                exp = true;
                exp_plus = s[i + 1] == '+';
                i += 1;
            } else o.ch(c),
            '@' => o.ch('@'),
            else => {
                if (seen_digit) after = true;
                o.ch(c);
            },
        }
    }
    var out = Out{ .buf = buf };
    if (text_only) {
        if (v_in < 0) out.ch('-');
        out.put(pre_o.slice());
        out.put(post_o.slice());
        return out.slice();
    }
    var v = v_in;
    for (0..percent) |_| v *= 100;
    for (0..scale) |_| v /= 1000;
    const decimals = dec_zeros + dec_opt + dec_space;
    if (v < 0) out.ch('-');
    out.put(pre_o.slice());
    var a = @abs(v);
    var exponent: i32 = 0;
    if (exp and a != 0) {
        const ip = @max(int_zeros, 1);
        exponent = @as(i32, @intFromFloat(@floor(std.math.log10(a)))) - @as(i32, @intCast(ip - 1));
        a /= std.math.pow(f64, 10, @floatFromInt(exponent));
    }
    var b: [400]u8 = undefined;
    const digits = std.fmt.formatFloat(&b, a, .{ .mode = .decimal, .precision = @min(decimals, 30) }) catch return out.slice();
    const dot = std.mem.indexOfScalar(u8, digits, '.') orelse digits.len;
    var ip = digits[0..dot];
    if (std.mem.eql(u8, ip, "0") and int_zeros == 0) ip = "";
    var k = ip.len;
    while (k < int_zeros) : (k += 1) out.ch('0');
    for (ip, 0..) |d, j| {
        out.ch(d);
        const left = ip.len - j - 1;
        if (grouping and left > 0 and left % 3 == 0) out.ch(',');
    }
    if (decimals > 0) {
        const frac = if (dot < digits.len) digits[dot + 1 ..] else "";
        // Optional places drop their trailing zeros:
        var keep = frac.len;
        while (keep > dec_zeros and frac[keep - 1] == '0') keep -= 1;
        const shown = frac[0..keep];
        if (shown.len > 0 or dec_space > 0 or dec_zeros > 0) out.ch('.');
        out.put(shown);
        var pad = keep;
        while (pad < dec_zeros + dec_space + dec_opt and pad < frac.len) : (pad += 1) {
            if (pad >= dec_zeros + dec_opt) out.ch(' ');
        }
    }
    if (exp) {
        out.ch('E');
        if (exponent < 0) out.ch('-') else if (exp_plus) out.ch('+');
        out.num(@abs(exponent), exp_zeros);
    }
    out.put(post_o.slice());
    return out.slice();
}

const month_names = [_][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };
const day_names = [_][]const u8{ "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" };

fn lower(c: u8) u8 {
    return std.ascii.toLower(c);
}

fn dateFormat(buf: []u8, v_in: f64, s: []const u8) []const u8 {
    var out = Out{ .buf = buf };
    // Seconds rounded unless the format shows their fractions:
    const frac_digits: usize = if (std.mem.indexOf(u8, s, "s.0") != null or std.mem.indexOf(u8, s, "ss.0") != null) 3 else 0;
    var v = v_in;
    if (frac_digits == 0) v = @round(v * 86400.0) / 86400.0;
    const dt = fromSerial(v) orelse return std.fmt.bufPrint(buf, "#####", .{}) catch buf[0..0];
    const ampm = std.ascii.indexOfIgnoreCase(s, "AM/PM") != null or std.ascii.indexOfIgnoreCase(s, "A/P") != null;
    var i: usize = 0;
    // An m after h or before s is minutes:
    var last_h = false;
    while (i < s.len) {
        const c = s[i];
        var run: usize = 1;
        while (i + run < s.len and lower(s[i + run]) == lower(c)) run += 1;
        switch (lower(c)) {
            'y' => {
                if (run <= 2) out.num(@mod(dt.year, 100), 2) else out.num(dt.year, 4);
                last_h = false;
            },
            'm' => {
                // Minutes after h, or before an s:
                var j = i + run;
                while (j < s.len and (s[j] == ':' or s[j] == ' ')) j += 1;
                const before_s = j < s.len and lower(s[j]) == 's';
                if (last_h or before_s) {
                    out.num(dt.minute, if (run >= 2) 2 else 1);
                } else switch (run) {
                    1 => out.num(dt.month, 1),
                    2 => out.num(dt.month, 2),
                    3 => out.put(month_names[dt.month - 1][0..3]),
                    5 => out.put(month_names[dt.month - 1][0..1]),
                    else => out.put(month_names[dt.month - 1]),
                }
                last_h = false;
            },
            'd' => {
                switch (run) {
                    1 => out.num(dt.day, 1),
                    2 => out.num(dt.day, 2),
                    3 => out.put(day_names[dt.weekday][0..3]),
                    else => out.put(day_names[dt.weekday]),
                }
                last_h = false;
            },
            'h' => {
                var h: u32 = dt.hour;
                if (ampm) {
                    h %= 12;
                    if (h == 0) h = 12;
                }
                out.num(h, if (run >= 2) 2 else 1);
                last_h = true;
            },
            's' => {
                out.num(dt.second, if (run >= 2) 2 else 1);
                // Fractions of the second:
                if (i + run < s.len and s[i + run] == '.') {
                    var z: usize = 0;
                    while (i + run + 1 + z < s.len and s[i + run + 1 + z] == '0') z += 1;
                    if (z > 0) {
                        out.ch('.');
                        var b: [8]u8 = undefined;
                        const ms = std.fmt.bufPrint(&b, "{d:0>3}", .{dt.milli}) catch "000";
                        out.put(ms[0..@min(z, 3)]);
                        run += 1 + z;
                    }
                }
                last_h = false;
            },
            'a' => {
                if (std.ascii.startsWithIgnoreCase(s[i..], "AM/PM")) {
                    out.put(if (dt.hour < 12) "AM" else "PM");
                    run = 5;
                } else if (std.ascii.startsWithIgnoreCase(s[i..], "A/P")) {
                    out.ch(if (dt.hour < 12) 'A' else 'P');
                    run = 3;
                } else out.ch(c);
            },
            '"' => {
                const e = std.mem.indexOfScalarPos(u8, s, i + 1, '"') orelse s.len;
                out.put(s[i + 1 .. e]);
                run = e + 1 - i;
            },
            '\\' => {
                if (i + 1 < s.len) out.ch(s[i + 1]);
                run = 2;
            },
            '_' => {
                out.ch(' ');
                run = 2;
            },
            '*' => run = 2,
            '[' => {
                const e = std.mem.indexOfScalarPos(u8, s, i, ']') orelse s.len;
                const inner = s[i + 1 .. @min(e, s.len)];
                // Elapsed time:
                const total = v_in;
                if (inner.len > 0) switch (lower(inner[0])) {
                    'h' => {
                        out.num(@as(i64, @intFromFloat(@floor(total * 24))), inner.len);
                        last_h = true;
                    },
                    'm' => out.num(@as(i64, @intFromFloat(@floor(total * 1440))), inner.len),
                    's' => out.num(@as(i64, @intFromFloat(@floor(total * 86400))), inner.len),
                    '$' => {
                        const dash = std.mem.indexOfScalar(u8, inner, '-') orelse inner.len;
                        out.put(inner[1..dash]);
                    },
                    else => {},
                };
                run = @min(e, s.len) + 1 - i;
            },
            else => {
                for (0..run) |_| out.ch(c);
            },
        }
        i += run;
    }
    return out.slice();
}

// TESTS

// TYPED DATES AND TIMES, ZDOS's way (ISO 8601's order, nothing else,
// so none is read two ways): 2026-1-1, 2026-01-01 14:30 (or T),
// 14:30, seconds too (14:30:05). Their serial and the format they
// are shown in
pub const Typed = struct { value: f64, code: []const u8 };

pub const iso_date = "yyyy-mm-dd";
pub const iso_date_time = "yyyy-mm-dd hh:mm";
pub const iso_date_time_s = "yyyy-mm-dd hh:mm:ss";
pub const iso_time = "hh:mm";
pub const iso_time_s = "hh:mm:ss";

// Digits from s[i.*], at most max of them, at least one
fn number(s: []const u8, i: *usize, max: usize) ?u32 {
    var n: u32 = 0;
    var k: usize = 0;
    while (i.* < s.len and k < max and std.ascii.isDigit(s[i.*])) : ({
        i.* += 1;
        k += 1;
    }) n = n * 10 + (s[i.*] - '0');
    return if (k == 0) null else n;
}

// "H:MM" or "H:MM:SS" from s[i.*] to its end: the day's fraction
fn timeOf(s: []const u8, i: *usize, seconds: *bool) ?f64 {
    const h = number(s, i, 2) orelse return null;
    if (i.* >= s.len or s[i.*] != ':') return null;
    i.* += 1;
    const start = i.*;
    const m = number(s, i, 2) orelse return null;
    if (i.* - start != 2) return null;
    var sec: u32 = 0;
    if (i.* < s.len and s[i.*] == ':') {
        i.* += 1;
        const s0 = i.*;
        sec = number(s, i, 2) orelse return null;
        if (i.* - s0 != 2) return null;
        seconds.* = true;
    }
    if (i.* != s.len or h > 23 or m > 59 or sec > 59) return null;
    return (@as(f64, @floatFromInt(h)) * 3600 + @as(f64, @floatFromInt(m)) * 60 + @as(f64, @floatFromInt(sec))) / 86400;
}

pub fn parseTyped(s_in: []const u8) ?Typed {
    const s = std.mem.trim(u8, s_in, " ");
    var i: usize = 0;
    var seconds = false;
    // a time alone:
    if (std.mem.indexOfScalar(u8, s, '-') == null) {
        const t = timeOf(s, &i, &seconds) orelse return null;
        return .{ .value = t, .code = if (seconds) iso_time_s else iso_time };
    }
    const y = number(s, &i, 4) orelse return null;
    if (i != 4 or i >= s.len or s[i] != '-') return null;
    i += 1;
    const m = number(s, &i, 2) orelse return null;
    if (i >= s.len or s[i] != '-') return null;
    i += 1;
    const d = number(s, &i, 2) orelse return null;
    if (y < 1900 or m < 1 or m > 12 or d < 1) return null;
    const v = serial(y, m, d) orelse return null;
    // no day past the month's end (no rolling over, as DATE does):
    const back = fromSerial(v) orelse return null;
    if (back.day != d or back.month != m) return null;
    if (i == s.len) return .{ .value = v, .code = iso_date };
    if (s[i] != ' ' and s[i] != 'T') return null;
    i += 1;
    while (i < s.len and s[i] == ' ') i += 1;
    const t = timeOf(s, &i, &seconds) orelse return null;
    return .{ .value = v + t, .code = if (seconds) iso_date_time_s else iso_date_time };
}

test "typed dates and times" {
    const t = parseTyped("2026-1-1").?;
    try std.testing.expectEqual(@as(f64, 46023), t.value);
    try std.testing.expectEqualStrings(iso_date, t.code);
    try std.testing.expectEqual(@as(f64, 46023), parseTyped("2026-01-01").?.value);
    const dt = parseTyped("2026-01-01 14:30").?;
    try std.testing.expectApproxEqAbs(@as(f64, 46023.6041666), dt.value, 1e-6);
    try std.testing.expectEqualStrings(iso_date_time, dt.code);
    try std.testing.expectEqual(dt.value, parseTyped("2026-01-01T14:30").?.value);
    try std.testing.expectApproxEqAbs(@as(f64, 0.6041666), parseTyped("14:30").?.value, 1e-6);
    try std.testing.expectEqualStrings(iso_time_s, parseTyped("9:05:30").?.code);
    try std.testing.expectEqual(@as(?Typed, null), parseTyped("2026-2-30"));
    try std.testing.expectEqual(@as(?Typed, null), parseTyped("2026-13-1"));
    try std.testing.expectEqual(@as(?Typed, null), parseTyped("1-1-2026"));
    try std.testing.expectEqual(@as(?Typed, null), parseTyped("25:00"));
    try std.testing.expectEqual(@as(?Typed, null), parseTyped("12-5"));
    try std.testing.expectEqual(@as(?Typed, null), parseTyped("14:3"));
    var b: [64]u8 = undefined;
    try std.testing.expectEqualStrings("2026-01-03", format(&b, 46023 + 2, iso_date));
    try std.testing.expectEqualStrings("2026-01-01 14:30", format(&b, dt.value, iso_date_time));
    try std.testing.expectEqualStrings("14:30", format(&b, 0.6041666667, iso_time));
}

fn expectFmt(want: []const u8, v: f64, code: []const u8) !void {
    var b: [64]u8 = undefined;
    try std.testing.expectEqualStrings(want, format(&b, v, code));
}

test "serial dates" {
    try std.testing.expectEqual(@as(?f64, 1), serial(1900, 1, 1));
    try std.testing.expectEqual(@as(?f64, 59), serial(1900, 2, 28));
    try std.testing.expectEqual(@as(?f64, 60), serial(1900, 2, 29));
    try std.testing.expectEqual(@as(?f64, 61), serial(1900, 3, 1));
    try std.testing.expectEqual(@as(?f64, 45351), serial(2024, 2, 29));
    try std.testing.expectEqual(@as(?f64, 45292), serial(2023, 13, 1));
    try std.testing.expectEqual(@as(?f64, 45322), serial(2024, 1, 31));
    try std.testing.expectEqual(@as(?f64, 45323), serial(2024, 1, 32));
    const d = fromSerial(45351.75).?;
    try std.testing.expectEqual(@as(i32, 2024), d.year);
    try std.testing.expectEqual(@as(u8, 2), d.month);
    try std.testing.expectEqual(@as(u8, 29), d.day);
    try std.testing.expectEqual(@as(u8, 18), d.hour);
    try std.testing.expectEqual(@as(u8, 4), d.weekday); // Thursday
    try std.testing.expectEqual(@as(u8, 29), fromSerial(60).?.day);
    try std.testing.expectEqual(@as(u8, 1), fromSerial(61).?.day);
}

test "formats" {
    try expectFmt("1234.5", 1234.5, "General");
    try expectFmt("1,235", 1234.5, "#,##0");
    try expectFmt("1,234.50", 1234.5, "#,##0.00");
    try expectFmt("-1,234.50", -1234.5, "#,##0.00");
    try expectFmt("(1,234.50)", -1234.5, "#,##0.00;(#,##0.00)");
    try expectFmt("12.5%", 0.125, "0.0%");
    try expectFmt("13%", 0.125, "0%");
    try expectFmt("1.23E+04", 12345, "0.00E+00");
    try expectFmt("$5.00 ", 5, "$#,##0.00_);($#,##0.00)");
    try expectFmt("2024-02-29", 45351, "yyyy-mm-dd");
    try expectFmt("29-Feb-24", 45351, "d-mmm-yy");
    try expectFmt("6:00 PM", 45351.75, "h:mm AM/PM");
    try expectFmt("18:00:00", 45351.75, "hh:mm:ss");
    try expectFmt("Thursday, February 29, 2024", 45351, "dddd, mmmm d, yyyy");
    try expectFmt("36:00:00", 1.5, "[h]:mm:ss");
    try expectFmt("3.5 kg", 3.5, "0.0 \"kg\"");
    try expectFmt("1.5", 1.5, "0.0#");
    try expectFmt("1.25", 1.25, "0.0#");
    try expectFmt("1.2", 1.2, "#.##");
    try expectFmt("2k", 2000, "0,\"k\"");
    try expectFmt("\u{20ac}3", 3, "[$\u{20ac}-407]0");
}

test "general" {
    var b: [32]u8 = undefined;
    try std.testing.expectEqualStrings("0.1", general(&b, 0.1, 11));
    try std.testing.expectEqualStrings("0.3", general(&b, 0.1 + 0.2, 11));
    try std.testing.expectEqualStrings("123456789", general(&b, 123456789, 11));
    try std.testing.expectEqualStrings("1.23457E+11", general(&b, 123456789012, 11));
    try std.testing.expectEqualStrings("0.333333333", general(&b, 1.0 / 3.0, 11));
    try std.testing.expectEqualStrings("-2.5", general(&b, -2.5, 11));
    try std.testing.expectEqualStrings("1E-07", general(&b, 1e-7, 11));
    try std.testing.expectEqualStrings("0.333333333333333", general(&b, 1.0 / 3.0, 255));
    try std.testing.expectEqualStrings("12345678901234", general(&b, 12345678901234, 255));
    try std.testing.expectEqualStrings("1E+15", general(&b, 1e15, 255));
}
