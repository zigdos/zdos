// Files, folders, and times of this computer
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const sys = @import("../zdos/system.zig");
const uikit = @import("../zdos/ui.zig");
const link = @import("root").link;

pub const separator = "\\";
pub const drags_end = true;

pub fn home(buf: []u8) []const u8 {
    return zdos.getVar("HOME", buf) orelse std.fmt.bufPrint(buf, "{c}:\\", .{uikit.bootDrive()}) catch "C:\\";
}

pub fn isPath(text: []const u8) bool {
    return text.len >= 3 and text[1] == ':';
}

pub fn openPrivate(path: []const u8) zdos.Error!zdos.File {
    return zdos.open(path, .write);
}

pub fn open(path: []const u8) void {
    var pb: [40]u8 = undefined;
    const explorer = std.fmt.bufPrint(&pb, "{c}:\\APPS\\EXPLORER.APP", .{uikit.bootDrive()}) catch return;
    var ab: [800]u8 = undefined;
    _ = sys.taskSpawn(explorer, std.fmt.bufPrint(&ab, "\"{s}\"", .{path}) catch return) catch {};
}

pub fn begin(step: *const fn () void) void {
    _ = step;
}

pub fn dragReady(ok: bool) void {
    _ = ok;
}

pub fn end() void {
    var tb: [300]u8 = undefined;
    zdos.deleteTree(ownTemp(&tb)) catch {};
}

fn temp(buf: []u8, sub: []const u8) []const u8 {
    var vb: [300]u8 = undefined;
    const v = std.mem.trimRight(u8, zdos.getVar("TEMP", &vb) orelse "\\TEMP", "\\");
    const whole = v.len == 0 or v[0] != '\\';
    return (if (whole)
        std.fmt.bufPrint(buf, "{s}\\{s}\\{s}", .{ v, link.name, sub })
    else
        std.fmt.bufPrint(buf, "{c}:{s}\\{s}\\{s}", .{ uikit.bootDrive(), v, link.name, sub })) catch "";
}

// For the files of a drag, deleted at the end
pub fn ownTemp(buf: []u8) []const u8 {
    var nb: [16]u8 = undefined;
    return temp(buf, std.fmt.bufPrint(&nb, "{d}", .{sys.taskId()}) catch "0");
}

// For opened files, kept as programs may still have them
pub fn openTemp(buf: []u8) []const u8 {
    return temp(buf, "OPEN");
}

// Seconds since 1970, taken as local time

pub fn fromUnix(secs: u32) zdos.Time {
    const days: i64 = @divFloor(@as(i64, secs), 86400);
    const rest: u32 = @intCast(@mod(@as(i64, secs), 86400));
    // Days to a date:
    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const d = doy - @divFloor(153 * mp + 2, 5) + 1;
    const m = if (mp < 10) mp + 3 else mp - 9;
    const y = yoe + era * 400 + @as(i64, if (m <= 2) 1 else 0);
    return .{ .year = @intCast(y), .month = @intCast(m), .day = @intCast(d), .hour = @intCast(rest / 3600), .minute = @intCast(rest / 60 % 60), .second = @intCast(rest % 60) };
}

pub fn unixTime(tm: zdos.Time) ?u32 {
    if (tm.year < 1970) return null;
    const y: i64 = if (tm.month <= 2) @as(i64, tm.year) - 1 else tm.year;
    const m: i64 = tm.month;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const doy = @divFloor(153 * (if (m > 2) m - 3 else m + 9) + 2, 5) + tm.day - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    const days = era * 146097 + doe - 719468;
    const secs = days * 86400 + @as(i64, tm.hour) * 3600 + @as(i64, tm.minute) * 60 + tm.second;
    if (secs < 0 or secs > std.math.maxInt(u32)) return null;
    return @intCast(secs);
}
