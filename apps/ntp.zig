// NTP [-once [SERVER] | -reload | -stop]: the clock by the network's time
// (SNTP, RFC 4330), a service (NTP.CFG)
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const net = @import("zdos/net.zig");
const users = @import("zdos/users.zig");
const service = @import("zdos/service.zig");

comptime {
    _ = zdos;
}

const hour = 3600;
const from_1900 = 2208988800; // seconds from NTP's epoch to 1970
const from_2036 = 4294967296 - from_1900; // its next era

var server_buf: [128]u8 = undefined;
var server: []const u8 = "pool.ntp.org";
var zone: i64 = 0; // seconds the clock is ahead of UTC
var log: service.Log = .{};

pub fn main(args: []const u8) u8 {
    if (service.command("NTP", args)) |code| return code;
    var words = std.mem.tokenizeAny(u8, args, " \t");
    const first = words.next();
    const once = first != null and std.ascii.eqlIgnoreCase(first.?, "-once");
    const named = words.next();
    if ((first != null and !once) or words.next() != null) {
        zdos.print("NTP [-once [SERVER] | -reload | -stop]   (a service: NTP=true in \\CONF\\SERVICES.CFG; docs/NETWORK.md)\n");
        return 1;
    }
    if (!users.isRoot()) {
        zdos.printError("NTP: only root sets the clock\n");
        return 1;
    }
    var path_buf: [32]u8 = undefined;
    const path = std.fmt.bufPrint(&path_buf, "{c}:\\CONF\\NTP.CFG", .{service.drive()}) catch unreachable;
    load(path);
    if (once) {
        if (named) |n| server = n;
        const t = ask() catch |err| {
            zdos.eprintf("NTP: {s}: {s}\n", .{ server, reason(err) });
            return 1;
        };
        const by = set(t) orelse {
            zdos.printError("NTP: the clock can't be set\n");
            return 1;
        };
        zdos.printf("{s}: the clock was {d} s off\n", .{ server, @abs(by) });
        return 0;
    }
    service.catchSignals();
    run(path);
    log.line("stopped", .{});
    return 0;
}

// Every hour; until an answer came, and after a failure, sooner
fn run(path: []const u8) void {
    var watch: service.Watch = .{};
    _ = watch.changed(path);
    var next: u64 = 0;
    var failures: u64 = 0;
    while (!service.shouldStop()) {
        if (service.takeReload() or watch.changed(path)) {
            load(path);
            next = 0;
        }
        if (zdos.millis() >= next) {
            if (ask()) |t| {
                failures = 0;
                next = zdos.millis() + hour * 1000;
                if (set(t)) |by| {
                    if (by != 0) log.line("{s}: the clock was {d} s off", .{ server, @abs(by) });
                } else log.line("the clock can't be set", .{});
            } else |err| {
                if (failures == 0) log.line("{s}: {s}", .{ server, reason(err) });
                failures += 1;
                next = zdos.millis() + @min(failures * 10, 600) * 1000;
            }
        }
        zdos.sleep(1000);
    }
}

fn reason(err: anyerror) []const u8 {
    return switch (err) {
        error.NoAnswer => "no answer",
        error.BadAnswer => "not a usable answer",
        else => "not reached",
    };
}

// SERVER=, ZONE=, LOG=
fn load(path: []const u8) void {
    log.set("");
    const data = service.readAll(path, 64 * 1024) orelse return;
    defer zdos.allocator.free(data);
    var it = service.lines(data);
    while (it.next()) |line| switch (line) {
        .setting => |s| if (std.ascii.eqlIgnoreCase(s.name, "LOG")) {
            log.set(s.value);
        } else if (std.ascii.eqlIgnoreCase(s.name, "SERVER")) {
            if (s.value.len == 0 or s.value.len > server_buf.len) continue;
            @memcpy(server_buf[0..s.value.len], s.value);
            server = server_buf[0..s.value.len];
        } else if (std.ascii.eqlIgnoreCase(s.name, "ZONE")) {
            zone = parseZone(s.value) orelse {
                log.line("NTP.CFG: ZONE={s}: as +01:00 or -03:30", .{s.value});
                continue;
            };
        },
        .words => {},
    };
}

// "+1", "-03:30": seconds
fn parseZone(text: []const u8) ?i64 {
    if (text.len == 0) return null;
    const west = text[0] == '-';
    var parts = std.mem.splitScalar(u8, if (west or text[0] == '+') text[1..] else text, ':');
    const hours = std.fmt.parseInt(u8, parts.next().?, 10) catch return null;
    const minutes = if (parts.next()) |m| std.fmt.parseInt(u8, m, 10) catch return null else 0;
    if (hours > 14 or minutes > 59 or parts.next() != null) return null;
    const s = @as(i64, hours) * hour + @as(i64, minutes) * 60;
    return if (west) -s else s;
}

// The server's time, as seconds since 1970 (UTC)
fn ask() !i64 {
    const at = net.parseAddress(server) orelse try net.resolve(server);
    const sock = try net.Socket.open(net.SocketType.datagram);
    defer sock.close();
    try sock.bind(.{});
    var q: [48]u8 = @splat(0);
    q[0] = 4 << 3 | 3; // version 4, a client
    zdos.randomBytes(q[40..48]); // comes back: the answer is to this
    const sent = zdos.millis();
    _ = try sock.sendTo(&q, .{ .addr = at, .port = 123 });
    while (zdos.millis() - sent < 5000 and !service.shouldStop()) {
        var fds = [_]zdos.PollFd{.{ .handle = sock.handle, .events = zdos.Poll.in }};
        _ = zdos.table().files.poll(&fds, 1, 250);
        var a: [128]u8 = undefined;
        var from: net.Address = .{};
        const n = sock.recvVia(&a, net.SocketFlags.dont_wait, &from, null) catch continue;
        if (n < 48 or from.port != 123 or !std.mem.eql(u8, &from.addr, &at)) continue;
        if (!std.mem.eql(u8, a[24..32], q[40..48])) continue;
        // A server's, its clock set:
        if (a[0] & 7 != 4 or a[0] >> 6 == 3 or a[1] == 0 or a[1] > 15) return error.BadAnswer;
        const secs: i64 = std.mem.readInt(u32, a[40..44], .big);
        const t = if (secs >= 1 << 31) secs - from_1900 else secs + from_2036;
        // Half the way there and back, and the fraction, rounded:
        const ms = (zdos.millis() - sent) / 2 + (@as(u64, std.mem.readInt(u32, a[44..48], .big)) * 1000 >> 32);
        return t + @as(i64, @intCast((ms + 500) / 1000));
    }
    return error.NoAnswer;
}

// The clock to utc if it is off: by how many seconds; null: refused
fn set(utc: i64) ?i64 {
    const want = utc + zone;
    var now: zdos.Time = undefined;
    zdos.table().time.get(&now);
    const off = want - secondsOf(now);
    // It counts whole seconds: one is no difference
    if (@abs(off) <= 1) return 0;
    const t = timeOf(want);
    return if (zdos.table().time.set(&t)) off else null;
}

fn secondsOf(t: zdos.Time) i64 {
    if (t.year < 1970 or t.month == 0 or t.month > 12) return 0;
    var days: i64 = 0;
    for (1970..t.year) |y| days += std.time.epoch.getDaysInYear(@intCast(y));
    const leap: std.time.epoch.YearLeapKind = if (std.time.epoch.isLeapYear(t.year)) .leap else .not_leap;
    for (1..t.month) |m| days += std.time.epoch.getDaysInMonth(leap, @enumFromInt(m));
    days += t.day - 1;
    return days * 86400 + @as(i64, t.hour) * hour + @as(i64, t.minute) * 60 + t.second;
}

fn timeOf(secs: i64) zdos.Time {
    const e: std.time.epoch.EpochSeconds = .{ .secs = @intCast(secs) };
    const year = e.getEpochDay().calculateYearDay();
    const month = year.calculateMonthDay();
    const day = e.getDaySeconds();
    return .{
        .year = year.year,
        .month = month.month.numeric(),
        .day = month.day_index + 1,
        .hour = day.getHoursIntoDay(),
        .minute = day.getMinutesIntoHour(),
        .second = day.getSecondsIntoMinute(),
    };
}
