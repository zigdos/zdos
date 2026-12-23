// The date without asking the hardware each time: the clock
// chip (BIOS) or the firmware (UEFI's GetTime) read once, then
// the milliseconds counted on from there. Read again every
// minute and after the date is set. Each read was a dozen
// slow I/O ports (a VM exit each): a program calling time()
// for every DOM event spent most of its time there.
//
// No clock, or one that is before ZDOS was built (an empty
// battery): the date is a guess, the day of the build or when
// the last run ended (notBefore), and counted on from there.
const std = @import("std");
const platform = @import("../platform.zig");
const DateTime = platform.DateTime;

const resync_ms = 60_000;
const build_secs = @import("build_options").build_day * 86400;
const day = 86400; // clocks may be behind UTC

const Source = enum {
    none, // not asked yet
    hardware,
    guess,
    kept, // set, but the hardware can't be
};
var lock = std.atomic.Value(bool).init(false);
var source: Source = .none;
var set_once = false; // by hand or NTP: any date goes
var earliest: i64 = build_secs; // for a guess
var base_secs: i64 = 0; // the date when read, as seconds from 1970
var base_ms: u64 = 0; // the counter then

fn take() void {
    while (lock.cmpxchgWeak(false, true, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
}

fn give() void {
    lock.store(false, .release);
}

// read: the hardware's date; ms: the counter now
pub fn now(read: *const fn () ?DateTime, ms: u64) ?DateTime {
    take();
    defer give();
    if (source == .none or (source == .hardware and (ms < base_ms or ms - base_ms >= resync_ms))) {
        if (read()) |t| {
            const secs = toSecs(t);
            if (set_once or secs >= build_secs - day) {
                start(.hardware, secs, ms);
                return t;
            }
        }
        if (source == .none) start(.guess, earliest, ms);
    }
    return fromSecs(base_secs + @as(i64, @intCast((ms -| base_ms) / 1000)));
}

fn start(from: Source, secs: i64, ms: u64) void {
    source = from;
    base_secs = secs;
    base_ms = ms;
}

// A guess is not before t: the computer ran then
pub fn notBefore(t: DateTime) void {
    if (t.year == 0) return;
    take();
    defer give();
    earliest = @max(earliest, toSecs(t));
    if (source == .guess) base_secs = @max(base_secs, earliest);
}

// Set where the hardware can't be, or is missing: counted on
// from t until the computer restarts
pub fn keep(t: DateTime, ms: u64) void {
    take();
    defer give();
    start(.kept, toSecs(t), ms);
    fine_valid = false;
}

// After the date is set: the hardware's read again
pub fn forget() void {
    take();
    defer give();
    source = .none;
    set_once = true;
    fine_valid = false;
}

// BELOW THE SECOND, one clock for all programs: anchored at the
// date (counted in ms), then the ns counter on. The hardware
// gives whole seconds, so each read moves the date by up to
// one: anchored again only when they part by more, or after
// the date is set.
var fine_valid = false;
var fine_ns: i64 = 0; // the date at the anchor, ns from 1970
var fine_count: u64 = 0; // the ns counter then

const ns_per_s = 1_000_000_000;

// The date in ns from 1970 (local time, as now's); ms, ns: the
// counters now
pub fn nanos(read: *const fn () ?DateTime, ms: u64, ns: u64) i64 {
    _ = now(read, ms); // the date read again when due
    take();
    defer give();
    const date = base_secs * ns_per_s + @as(i64, @intCast(ms -| base_ms)) * 1_000_000;
    if (fine_valid) {
        const fine = fine_ns + @as(i64, @intCast(ns -| fine_count));
        if (@abs(fine - date) <= 3 * ns_per_s / 2) return fine;
    }
    fine_valid = true;
    fine_ns = date;
    fine_count = ns;
    return date;
}

// DAYS (Hinnant's civil calendar algorithms)

fn daysFromCivil(y0: i64, m: i64, d: i64) i64 {
    const y = if (m <= 2) y0 - 1 else y0;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const mp = if (m > 2) m - 3 else m + 9;
    const doy = @divFloor(153 * mp + 2, 5) + d - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

pub fn toSecs(t: DateTime) i64 {
    const days = daysFromCivil(t.year, t.month, t.day);
    return days * 86400 + @as(i64, t.hour) * 3600 + @as(i64, t.minute) * 60 + t.second;
}

pub fn fromSecs(s: i64) DateTime {
    const days = @divFloor(s, 86400);
    const rest = s - days * 86400;
    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const d = doy - @divFloor(153 * mp + 2, 5) + 1;
    const m = if (mp < 10) mp + 3 else mp - 9;
    const y = yoe + era * 400 + (if (m <= 2) @as(i64, 1) else 0);
    return .{
        .year = @intCast(y),
        .month = @intCast(m),
        .day = @intCast(d),
        .hour = @intCast(@divFloor(rest, 3600)),
        .minute = @intCast(@divFloor(@mod(rest, 3600), 60)),
        .second = @intCast(@mod(rest, 60)),
    };
}
