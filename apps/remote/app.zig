// The window of a file client; its main file has the protocol (link)
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");
const uikit = @import("../zdos/ui.zig");
const filedialog = @import("../zdos/filedialog.zig");
const popup = @import("../zdos/popup.zig");
const win = @import("win.zig");
const dialog = @import("dialog.zig");
const worker = @import("worker.zig");
const servers = @import("servers.zig");
pub const local = @import("local.zig");
pub const link = @import("root").link;

pub const a = zdos.allocator;
pub const Rect = gdi.Rect;
const Theme = gdi.Theme;

pub var client: zwin.Client = undefined;
pub var fonts: gdi.Fonts = undefined;
pub var t: *const Theme = &gdi.dark;
pub var s: gdi.Scale = .{};
pub var info: zwin.Reply = .{};
pub var home_buf: [300]u8 = undefined;
pub var home: []const u8 = "";
pub var owner: u32 = 0; // the main window
pub var quit = false;

// address: opened first, or ""
pub fn run(address: []const u8) !void {
    client = try zwin.Client.connect();
    defer client.disconnect();
    fonts = gdi.Fonts.init(a);
    home = local.home(&home_buf);
    info = try client.info();
    if (client.look()) |lk| {
        t = if (lk.light) &gdi.light else &gdi.dark;
        s = .{ .dpi = lk.dpi };
    } else |_| {}
    servers.load();
    if (!worker.start()) return error.NoThreads;
    local.begin(&step);
    defer {
        worker.stop();
        local.end();
    }
    try win.open();
    if (address.len > 0) win.openAddress(address);
    while (!quit) {
        step();
        _ = client.waitAny(tickTime()) catch return;
    }
    dialog.closeAll();
}

var last_tick: u64 = 0;

fn tickTime() u32 {
    return if (worker.busy()) 150 else 500;
}

fn step() void {
    while (client.nextEvent()) |e| dispatch(e);
    while (worker.take()) |r| {
        var x = r;
        win.result(&x);
        x.deinit();
    }
    if (zdos.millis() - last_tick < tickTime()) return;
    last_tick = zdos.millis();
    win.tick();
    dialog.tick();
    filedialog.tick();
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

// The dialogs of the toolkit, modal to the main window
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

// Text at x, vertically centered in r and clipped to it
pub fn textIn(c: *gdi.Canvas, f: *gdi.Font, r: Rect, x: i32, text: []const u8, color: u32) void {
    var clip = gdi.Region.init(a);
    defer clip.deinit();
    clip.set(r) catch return;
    // The canvas may have a clip of its own:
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
    const last = dir.len > 0 and dir[dir.len - 1] == local.separator[0];
    return std.fmt.bufPrint(buf, "{s}{s}{s}", .{ dir, if (last) "" else local.separator, name }) catch dir;
}

pub fn trimLocal(path: []const u8) []const u8 {
    return std.mem.trimRight(u8, path, local.separator);
}

pub fn localBase(path: []const u8) []const u8 {
    const k = std.mem.lastIndexOfScalar(u8, path, local.separator[0]) orelse return path;
    return path[k + 1 ..];
}

pub fn localDir(path: []const u8) []const u8 {
    const k = std.mem.lastIndexOfScalar(u8, path, local.separator[0]) orelse return "";
    const top = k == 0 or path[k - 1] == ':';
    return path[0 .. k + @intFromBool(top)];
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

// Replaces what names on Windows can't have
pub fn localName(buf: []u8, name: []const u8) []const u8 {
    const n = @min(name.len, buf.len);
    for (name[0..n], 0..) |c, i| buf[i] = switch (c) {
        '\\', '/', ':', '*', '?', '"', '<', '>', '|' => '_',
        else => if (c < 0x20) '_' else c,
    };
    return buf[0..n];
}

pub fn makeDirs(path: []const u8) void {
    var i: usize = 3;
    while (i <= path.len) : (i += 1) {
        if (i == path.len or path[i] == local.separator[0]) zdos.makeDir(path[0..i]) catch {};
    }
}

// The first unused "name - Copy.ext"
pub fn freeLocal(path: []const u8, buf: []u8) []const u8 {
    const dir = localDir(path);
    const name = localBase(path);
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
    const tm = local.fromUnix(unix);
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
