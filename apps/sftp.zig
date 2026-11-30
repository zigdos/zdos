// SFTP: the folders of SSH servers in a window
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const sys = @import("zdos/system.zig");
const gdi = @import("zdos/gdi/gdi.zig");
const zwin = @import("zdos/zwin.zig");
const uikit = @import("zdos/ui.zig");
const filedialog = @import("zdos/filedialog.zig");
const popup = @import("zdos/popup.zig");
const win = @import("sftp/win.zig");
const dialog = @import("sftp/dialog.zig");
const worker = @import("sftp/worker.zig");
const servers = @import("sftp/servers.zig");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 6, 1, 0 };

pub const zdos_program_flags = zdos.ProgramFlags{ .kind = .gui, .dpi = .aware };
pub const zdos_api_version: u32 = 2;

pub const std_options: std.Options = .{
    .cryptoRandomSeed = zdos.randomBytes,
    .crypto_always_getrandom = true,
};

pub const a = zdos.allocator;
pub const Rect = gdi.Rect;
const Theme = gdi.Theme;

pub var client: zwin.Client = undefined;
pub var fonts: gdi.Fonts = undefined;
pub var t: *const Theme = &gdi.dark;
pub var s: gdi.Scale = .{};
pub var info: zwin.Reply = .{};
pub var drive: u8 = 'C';
pub var home_buf: [300]u8 = undefined;
pub var home: []const u8 = "C:\\";
pub var owner: u32 = 0; // the main window: dialogs over it
pub var quit = false;

pub fn main(args: []const u8) u8 {
    _ = args;
    run() catch |err| {
        zdos.printf("SFTP: {s}\n", .{@errorName(err)});
        return 1;
    };
    return 0;
}

fn run() !void {
    client = try zwin.Client.connect();
    defer client.disconnect();
    fonts = gdi.Fonts.init(a);
    drive = uikit.bootDrive();
    home = zdos.getVar("HOME", &home_buf) orelse std.fmt.bufPrint(&home_buf, "{c}:\\", .{drive}) catch "C:\\";
    info = try client.info();
    if (client.look()) |lk| {
        t = if (lk.light) &gdi.light else &gdi.dark;
        s = .{ .dpi = lk.dpi };
    } else |_| {}
    servers.load();
    if (!worker.start()) return error.NoThreads;
    defer {
        worker.stop();
        var tb: [300]u8 = undefined;
        zdos.deleteTree(ownTemp(&tb)) catch {};
    }
    try win.open();
    var last_tick = zdos.millis();
    while (!quit) {
        while (worker.take()) |r| {
            var x = r;
            win.result(&x);
            x.deinit();
        }
        const busy = worker.busy();
        if (zdos.millis() - last_tick >= (if (busy) @as(u64, 150) else 500)) {
            last_tick = zdos.millis();
            win.tick();
            dialog.tick();
            filedialog.tick();
        }
        // woken by an event, the worker's poke or the time:
        _ = client.waitAny(if (busy) 150 else 500) catch return;
        while (client.nextEvent()) |e| dispatch(e);
    }
    dialog.closeAll();
}

fn dispatch(e: zwin.Event) void {
    const K = zwin.EventKind;
    if (e.kind == K.settings) {
        t = if (e.a != 0) &gdi.light else &gdi.dark;
        s = .{ .dpi = e.b };
        info = client.info() catch info;
        menu.close();
        win.relayout();
        dialog.relayoutAll();
        filedialog.relayout(host());
        return;
    }
    if (dialog.owns(e.window)) |d| return dialog.event(d, e);
    if (filedialog.owns(e.window)) return filedialog.event(e);
    if (menu.owns(e.window)) return menu.event(e);
    if (uikit.menuOwns(e.window)) return uikit.menuEvent(e);
    win.event(e);
}

// What the kit's dialogs use: modal to the main window
pub fn host() uikit.Host {
    return .{ .client = &client, .fonts = &fonts, .theme = t, .scale = s, .screen_w = info.width, .screen_h = info.height, .owner = owner };
}

// CONTEXT MENUS

var menu: popup.Menu = .{};

pub fn openMenu(list: []const popup.Item, x: i32, y: i32, h: popup.Handler) void {
    const f = ui() orelse return;
    menu.open(.{
        .client = &client,
        .theme = t,
        .scale = s,
        .font = f,
        .bold = font(Theme.text_size, 600),
        .screen_w = info.width,
        .screen_h = info.height,
    }, list, x, y, h);
}

// DRAWING

pub fn ui() ?*gdi.Font {
    return font(Theme.text_size, t.text_weight);
}

pub fn font(size: f32, weight: u16) ?*gdi.Font {
    return fonts.get(.{ .size = size, .weight = weight }, s.dpi) catch null;
}

// Text centred in r's height at x, cut to r
pub fn textIn(c: *gdi.Canvas, f: *gdi.Font, r: Rect, x: i32, text: []const u8, color: u32) void {
    var clip = gdi.Region.init(a);
    defer clip.deinit();
    clip.set(r) catch return;
    // within c's own clip too (a part repainted):
    if (c.clip) |cc| {
        var both = gdi.Region.init(a);
        defer both.deinit();
        for (cc.items()) |q| both.add(q.intersect(r)) catch {};
        clip.copyFrom(&both) catch return;
    }
    var sub = gdi.Canvas.init(c.surface, &clip);
    const y = r.top + @divFloor(r.height() - (f.ascent + f.descent), 2) + f.ascent;
    f.draw(&sub, x, y, text, color);
}

// LOCAL PATHS

pub fn join(buf: []u8, dir: []const u8, name: []const u8) []const u8 {
    const sep = if (dir.len > 0 and dir[dir.len - 1] == '\\') "" else "\\";
    return std.fmt.bufPrint(buf, "{s}{s}{s}", .{ dir, sep, name }) catch dir;
}

pub fn readFile(path: []const u8, buf: []u8) ?[]u8 {
    const f = zdos.open(path, .read) catch return null;
    defer f.close();
    var n: usize = 0;
    while (n < buf.len) {
        const k = f.read(buf[n..]) catch return null;
        if (k == 0) break;
        n += k;
    }
    return buf[0..n];
}

// A remote name as a local one: what Windows names can't have
// replaced
pub fn localName(buf: []u8, name: []const u8) []const u8 {
    const n = @min(name.len, buf.len);
    for (name[0..n], 0..) |c, i| buf[i] = switch (c) {
        '\\', '/', ':', '*', '?', '"', '<', '>', '|' => '_',
        else => if (c < 0x20) '_' else c,
    };
    return buf[0..n];
}

// The folder and those above it
pub fn makeDirs(path: []const u8) void {
    var i: usize = 3;
    while (i <= path.len) : (i += 1) {
        if (i == path.len or path[i] == '\\') zdos.makeDir(path[0..i]) catch {};
    }
}

// "name - Copy.ext" ... one not there yet
pub fn freeLocal(path: []const u8, buf: []u8) []const u8 {
    const dir = std.fs.path.dirnameWindows(path) orelse return path;
    const name = std.fs.path.basenameWindows(path);
    const ext = std.fs.path.extension(name);
    const stem = name[0 .. name.len - ext.len];
    var n: u32 = 1;
    while (n < 1000) : (n += 1) {
        var cb: [300]u8 = undefined;
        const cand = if (n == 1) std.fmt.bufPrint(&cb, "{s} - Copy{s}", .{ stem, ext }) catch return path else std.fmt.bufPrint(&cb, "{s} - Copy ({d}){s}", .{ stem, n, ext }) catch return path;
        const full = join(buf, dir, cand);
        if (zdos.stat(full)) |_| {} else |_| return full;
    }
    return path;
}

// TEMP's folder of ours: a drag's files (gone at the end)
pub fn ownTemp(buf: []u8) []const u8 {
    var vb: [300]u8 = undefined;
    const v = zdos.getVar("TEMP", &vb) orelse "\\TEMP";
    var db: [310]u8 = undefined;
    const dir = if (v.len > 0 and v[0] == '\\') std.fmt.bufPrint(&db, "{c}:{s}", .{ drive, v }) catch v else v;
    return std.fmt.bufPrint(buf, "{s}\\SFTP\\{d}", .{ std.mem.trimRight(u8, dir, "\\"), sys.taskId() }) catch "";
}

// Opened files' (kept: their programs may still have them)
pub fn openTemp(buf: []u8) []const u8 {
    var vb: [300]u8 = undefined;
    const v = zdos.getVar("TEMP", &vb) orelse "\\TEMP";
    var db: [310]u8 = undefined;
    const dir = if (v.len > 0 and v[0] == '\\') std.fmt.bufPrint(&db, "{c}:{s}", .{ drive, v }) catch v else v;
    return std.fmt.bufPrint(buf, "{s}\\SFTP\\OPEN", .{std.mem.trimRight(u8, dir, "\\")}) catch "";
}

// A local file by the program its type opens with
pub fn openLocal(path: []const u8) void {
    var pb: [40]u8 = undefined;
    const explorer = std.fmt.bufPrint(&pb, "{c}:\\APPS\\EXPLORER.APP", .{drive}) catch return;
    var ab: [800]u8 = undefined;
    _ = sys.taskSpawn(explorer, std.fmt.bufPrint(&ab, "\"{s}\"", .{path}) catch return) catch {};
}

// REMOTE PATHS: '/' between names

pub fn remoteJoin(buf: []u8, dir: []const u8, name: []const u8) []const u8 {
    if (dir.len == 0) return std.fmt.bufPrint(buf, "{s}", .{name}) catch name;
    const sep = if (dir[dir.len - 1] == '/') "" else "/";
    return std.fmt.bufPrint(buf, "{s}{s}{s}", .{ dir, sep, name }) catch dir;
}

pub fn remoteBase(path: []const u8) []const u8 {
    const p = if (path.len > 1) std.mem.trimRight(u8, path, "/") else path;
    const k = std.mem.lastIndexOfScalar(u8, p, '/') orelse return p;
    return if (k + 1 < p.len) p[k + 1 ..] else p;
}

// The folder a path is in ("/" at the top)
pub fn remoteDir(path: []const u8) []const u8 {
    const p = if (path.len > 1) std.mem.trimRight(u8, path, "/") else path;
    const k = std.mem.lastIndexOfScalar(u8, p, '/') orelse return ".";
    return if (k == 0) "/" else p[0..k];
}

// TEXTS

// "12.3 KB (12 600 bytes)"
pub fn sizeText(buf: []u8, n: u64) []const u8 {
    const units = [_][]const u8{ "bytes", "KB", "MB", "GB", "TB" };
    var v: f64 = @floatFromInt(n);
    var u: usize = 0;
    while (v >= 1024 and u < units.len - 1) : (u += 1) v /= 1024;
    if (u == 0) return std.fmt.bufPrint(buf, "{d} bytes", .{n}) catch "";
    return std.fmt.bufPrint(buf, "{d:.1} {s} ({d} bytes)", .{ v, units[u], n }) catch "";
}

pub fn typeText(buf: []u8, name: []const u8) []const u8 {
    const ext = std.fs.path.extension(name);
    if (std.ascii.eqlIgnoreCase(ext, ".APP")) return "Program";
    if (ext.len <= 1 or ext.len == name.len) return "File";
    return std.fmt.bufPrint(buf, "{s} file", .{ext[1..]}) catch "File";
}

pub fn timeText(buf: []u8, unix: u32) []const u8 {
    const tm = fromUnix(unix);
    return std.fmt.bufPrint(buf, "{d}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}", .{ tm.year, tm.month, tm.day, tm.hour, tm.minute, tm.second }) catch "";
}

// "drwxr-xr-x"
pub fn modeText(buf: *[16]u8, mode: u32, is_dir: bool) []const u8 {
    const kind: u8 = switch (mode & 0o170000) {
        0o040000 => 'd',
        0o120000 => 'l',
        else => if (is_dir) 'd' else '-',
    };
    buf[0] = kind;
    const letters = "rwxrwxrwx";
    for (0..9) |i| {
        const bit: u32 = @as(u32, 1) << @intCast(8 - i);
        buf[1 + i] = if (mode & bit != 0) letters[i] else '-';
    }
    return buf[0..10];
}

// TIMES: SFTP's seconds since 1970, taken as ZDOS's local time

pub fn fromUnix(secs: u32) zdos.Time {
    const days: i64 = @divFloor(@as(i64, secs), 86400);
    const rest: u32 = @intCast(@mod(@as(i64, secs), 86400));
    // days to a date, after H. Hinnant's "chrono-Compatible
    // Low-Level Date Algorithms":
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
