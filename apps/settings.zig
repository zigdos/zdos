// SETTINGS: the settings window (settings/pages.zig). The user's
// options are EXPLORER's: asked for and changed through ZWIN's
// messages ("explorer"), EXPLORER applying and saving them; without
// EXPLORER, EXPLORER.CFG's [options] read and edited here.
// One at a time: a second one shows the first. SETTINGS PAGE opens
// at a page (names in common.Page).
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const gdi = @import("zdos/gdi/gdi.zig");
const zwin = @import("zdos/zwin.zig");
const uikit = @import("zdos/ui.zig");
const pictures = @import("zdos/picture.zig");
const filedialog = @import("zdos/filedialog.zig");
const colordialog = @import("zdos/colordialog.zig");
const pages = @import("settings/pages.zig");
const confirm = @import("settings/confirm.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 5, 2, 0 };

pub const zdos_program_flags = zdos.ProgramFlags{ .kind = .gui, .dpi = .aware };
pub const zdos_api_version: u32 = 2;

pub const a = zdos.allocator;
pub var client: zwin.Client = undefined;
pub var fonts: gdi.Fonts = undefined;
pub var t: *const Theme = &gdi.dark;
pub var s: gdi.Scale = .{};
pub var info: zwin.Reply = .{};
pub var drive: u8 = 'C';
pub var quit = false;
var home_buf: [300]u8 = undefined;
var home: []const u8 = "C:\\";

pub fn main(args: []const u8) u8 {
    run(std.mem.trim(u8, args, " ")) catch |err| {
        zdos.print("SETTINGS: ");
        zdos.print(@errorName(err));
        zdos.print("\n");
        return 1;
    };
    return 0;
}

fn run(page: []const u8) !void {
    client = try zwin.Client.connect();
    defer client.disconnect();
    // one at a time: the one running shown instead:
    var b: [64]u8 = undefined;
    const text = std.fmt.bufPrint(&b, "show {s}", .{page}) catch "show";
    if (client.postMessage("settings", text)) |_| return else |_| {}
    client.listen("settings") catch {};
    fonts = gdi.Fonts.init(a);
    drive = uikit.bootDrive();
    home = zdos.getVar("HOME", &home_buf) orelse "C:\\";
    info = try client.info();
    if (client.look()) |lk| {
        t = if (lk.light) &gdi.light else &gdi.dark;
        s = .{ .dpi = lk.dpi };
    } else |_| {}
    config.load();
    pages.open(page);
    while (!quit) {
        pages.tick();
        confirm.tick();
        filedialog.tick();
        if (later_len > 0) {
            const e = later[0];
            std.mem.copyForwards(zwin.Event, later[0 .. later_len - 1], later[1..later_len]);
            later_len -= 1;
            dispatch(e);
            continue;
        }
        const e = (client.waitEvent(500) catch return) orelse continue;
        dispatch(e);
        while (client.nextEvent()) |more| dispatch(more);
    }
}

fn dispatch(e: zwin.Event) void {
    const K = zwin.EventKind;
    if (e.kind == K.message) {
        var b: [64]u8 = undefined;
        const text = client.readMessage(e.a, &b) catch return;
        var words = std.mem.tokenizeAny(u8, text, " \r\n");
        if (std.mem.eql(u8, words.next() orelse "", "show")) pages.show(words.next() orelse "");
        return client.answerMessage(e.a, "ok");
    }
    if (e.kind == K.settings) {
        t = if (e.a != 0) &gdi.light else &gdi.dark;
        s = .{ .dpi = e.b };
        info = client.info() catch info;
        pages.relayout();
        filedialog.relayout(host());
        colordialog.relayout(host());
        confirm.relayout(host());
        return;
    }
    if (filedialog.owns(e.window)) return filedialog.event(e);
    if (colordialog.owns(e.window)) return colordialog.event(e);
    if (confirm.owns(e.window)) return confirm.event(e);
    if (uikit.menuOwns(e.window)) return uikit.menuEvent(e);
    if (pages.owns(e.window)) {
        if (e.kind == K.button_down or e.kind == K.key_down) input_window = e.window;
        return pages.event(e);
    }
}

// Events that came while waiting for EXPLORER's answer: after it
var later: [128]zwin.Event = undefined;
var later_len: usize = 0;
var input_window: u32 = 0;

// WHAT THE PAGES DRAW WITH

pub fn host() uikit.Host {
    return .{ .client = &client, .fonts = &fonts, .theme = t, .scale = s, .screen_w = info.width, .screen_h = info.height, .owner = input_window };
}

pub fn ui() ?*gdi.Font {
    return font(Theme.text_size, t.text_weight);
}

pub fn font(size: f32, weight: u16) ?*gdi.Font {
    return fonts.get(.{ .size = size, .weight = weight }, s.dpi) catch null;
}

// Text centred in r's height at x, cut to r (and c's clip)
pub fn textIn(c: *gdi.Canvas, f: *gdi.Font, r: Rect, x: i32, text: []const u8, color: u32) void {
    var clip = gdi.Region.init(a);
    defer clip.deinit();
    clip.set(r) catch return;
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

// The look: EXPLORER's to save and show (ZWIN tells every program)
pub fn setLook(light: bool, dpi: u32) ?[]const u8 {
    config.light = light;
    config.scale = @as(f32, @floatFromInt(dpi)) / 96;
    const saved = config.isSaved(0) and config.isSaved(1);
    if (config.save()) |err| return err;
    // saved before, but not what the screen shows:
    if (saved and (light != (t == &gdi.light) or dpi != s.dpi)) client.setLook(light, dpi) catch {};
    return null;
}

// EXPLORER's answer to text, into out; null: no EXPLORER listening.
// The events meanwhile wait in later.
fn ask(text: []const u8, out: []u8) ?Answer {
    const id = client.postMessage("explorer", text) catch |err| return if (err == error.NotFound) null else .{ .failed = "ZWIN refused the message" };
    defer client.endMessage(id);
    const until = zdos.millis() + 3000;
    while (zdos.millis() < until) {
        const e = (client.waitEvent(100) catch return .{ .failed = "ZWIN is gone" }) orelse continue;
        if (e.kind == zwin.EventKind.message_answer and e.a == id) {
            const got = client.readMessage(id, out) catch return .{ .failed = "EXPLORER's answer was lost" };
            return .{ .text = got };
        }
        if (later_len < later.len) {
            later[later_len] = e;
            later_len += 1;
        }
    }
    return .{ .failed = "EXPLORER didn't answer" };
}

const Answer = union(enum) { text: []const u8, failed: []const u8 };

// THE USER'S OPTIONS: EXPLORER.CFG's [options] (the keys Settings
// changes), as EXPLORER has them

pub const config = struct {
    pub var light = false;
    pub var scale: f32 = 0;
    pub var panel_top = false;
    pub var wallpaper: Wallpaper = .theme;
    pub var wall_color: ?u32 = null;
    pub var picture_buf: [300]u8 = undefined;
    pub var picture_len: usize = 0;
    pub var fit: Fit = .fill;
    pub var mouse_speed: ?u32 = null;
    pub var volume: ?u32 = null;
    var keyb_buf: [64]u8 = undefined;
    var keyb_len: usize = 0;

    pub const Wallpaper = enum { theme, color, picture };
    pub const Fit = pictures.Fit;

    const keys = [_][]const u8{ "theme", "scale", "panel", "wallpaper", "wallcolor", "picture", "fit", "mousespeed", "volume", "keyb" };
    // each key's line as last loaded or saved
    var sent: [keys.len][320]u8 = undefined;
    var sent_len: [keys.len]usize = @splat(0);
    var note_buf: [160]u8 = undefined;

    pub fn picture() []const u8 {
        return picture_buf[0..picture_len];
    }

    pub fn setPicture(p: []const u8) void {
        picture_len = @min(p.len, picture_buf.len);
        @memcpy(picture_buf[0..picture_len], p[0..picture_len]);
    }

    pub fn keyb() []const u8 {
        return keyb_buf[0..keyb_len];
    }

    pub fn setKeyb(list: []const u8) void {
        keyb_len = @min(list.len, keyb_buf.len);
        @memcpy(keyb_buf[0..keyb_len], list[0..keyb_len]);
    }

    pub const parseColor = colordialog.parse;

    fn option(key: []const u8, val: []const u8) void {
        const is = std.ascii.eqlIgnoreCase;
        if (is(key, "theme")) light = is(val, "light") else if (is(key, "scale")) {
            scale = std.fmt.parseFloat(f32, val) catch 0;
        } else if (is(key, "panel")) panel_top = is(val, "top") else if (is(key, "wallpaper")) {
            wallpaper = std.meta.stringToEnum(Wallpaper, val) orelse .theme;
        } else if (is(key, "wallcolor")) wall_color = parseColor(val) else if (is(key, "picture")) {
            setPicture(val);
        } else if (is(key, "fit")) fit = std.meta.stringToEnum(Fit, val) orelse .fill else if (is(key, "mousespeed")) {
            mouse_speed = std.fmt.parseInt(u32, val, 10) catch null;
        } else if (is(key, "volume")) volume = std.fmt.parseInt(u32, val, 10) catch null else if (is(key, "keyb")) setKeyb(val);
    }

    // key k's line now ("" for a value not set)
    fn line(k: usize, buf: []u8) []const u8 {
        return switch (k) {
            0 => std.fmt.bufPrint(buf, "theme={s}", .{if (light) "light" else "dark"}),
            1 => std.fmt.bufPrint(buf, "scale={d:.2}", .{if (scale > 0) scale else 1.0}),
            2 => std.fmt.bufPrint(buf, "panel={s}", .{if (panel_top) "top" else "bottom"}),
            3 => std.fmt.bufPrint(buf, "wallpaper={s}", .{@tagName(wallpaper)}),
            4 => if (wall_color) |c| std.fmt.bufPrint(buf, "wallcolor=#{X:0>6}", .{c}) else return "",
            5 => if (picture_len > 0) std.fmt.bufPrint(buf, "picture={s}", .{picture()}) else return "",
            6 => std.fmt.bufPrint(buf, "fit={s}", .{@tagName(fit)}),
            7 => if (mouse_speed) |v| std.fmt.bufPrint(buf, "mousespeed={d}", .{v}) else return "",
            8 => if (volume) |v| std.fmt.bufPrint(buf, "volume={d}", .{v}) else return "",
            else => if (keyb_len > 0) std.fmt.bufPrint(buf, "keyb={s}", .{keyb()}) else return "",
        } catch "";
    }

    fn remember() void {
        for (0..keys.len) |k| sent_len[k] = line(k, &sent[k]).len;
    }

    // Whether key k is as last loaded or saved
    fn isSaved(k: usize) bool {
        var b: [320]u8 = undefined;
        return std.mem.eql(u8, line(k, &b), sent[k][0..sent_len[k]]);
    }

    fn parse(text: []const u8, options_only: bool) void {
        var in_options = !options_only;
        var lines = std.mem.tokenizeAny(u8, text, "\r\n");
        while (lines.next()) |raw| {
            const l = std.mem.trim(u8, raw, " \t");
            if (l.len == 0 or l[0] == ';') continue;
            if (l[0] == '[') {
                in_options = std.ascii.eqlIgnoreCase(l, "[options]");
                continue;
            }
            if (!in_options) continue;
            const eq = std.mem.indexOfScalar(u8, l, '=') orelse continue;
            option(std.mem.trim(u8, l[0..eq], " "), std.mem.trim(u8, l[eq + 1 ..], " "));
        }
    }

    fn filePath(buf: []u8) []const u8 {
        const sep = if (home.len > 0 and home[home.len - 1] == '\\') "" else "\\";
        return std.fmt.bufPrint(buf, "{s}{s}EXPLORER.CFG", .{ home, sep }) catch "";
    }

    // EXPLORER's, else its file's
    pub fn load() void {
        var out: [2048]u8 = undefined;
        if (ask("get", &out)) |ans| switch (ans) {
            .text => |text| parse(text, false),
            .failed => {},
        } else {
            var pb: [340]u8 = undefined;
            var fb: [8192]u8 = undefined;
            if (readFile(filePath(&pb), &fb)) |text| parse(text, true);
        }
        remember();
    }

    // What changed since: to EXPLORER (else into its file);
    // null, or what went wrong
    pub fn save() ?[]const u8 {
        var msg: [4096]u8 = undefined;
        var w = std.io.fixedBufferStream(&msg);
        const o = w.writer();
        o.writeAll("set\n") catch {};
        var changed = false;
        var look = false;
        for (0..keys.len) |k| {
            var b: [320]u8 = undefined;
            const now = line(k, &b);
            if (now.len == 0 or std.mem.eql(u8, now, sent[k][0..sent_len[k]])) continue;
            o.print("{s}\n", .{now}) catch return "Too many changes";
            changed = true;
            if (k <= 1) look = true;
        }
        if (!changed) return null;
        var out: [256]u8 = undefined;
        if (ask(w.getWritten(), &out)) |ans| switch (ans) {
            .failed => |why| return why,
            .text => |reply| {
                const r = std.mem.trim(u8, reply, " \r\n");
                if (std.mem.startsWith(u8, r, "error")) {
                    remember();
                    const why = std.mem.trim(u8, r[5..], " ");
                    const n = @min(why.len, note_buf.len);
                    @memcpy(note_buf[0..n], why[0..n]);
                    return note_buf[0..n];
                }
            },
        } else {
            // no EXPLORER: its file, and the look at once:
            if (saveFile(w.getWritten()["set\n".len..])) |why| return why;
            if (look) client.setLook(light, dpiOf()) catch {};
        }
        remember();
        return null;
    }

    fn dpiOf() u32 {
        const want: u32 = @intFromFloat(@round((if (scale > 0) scale else 1.0) * 96));
        for (gdi.dpis) |d| if (d == want) return d;
        return s.dpi;
    }

    // changes: key=value lines, each replacing its key's line in
    // [options] (or added at its top); the rest as it was
    fn saveFile(changes: []const u8) ?[]const u8 {
        var pb: [340]u8 = undefined;
        const path = filePath(&pb);
        var fb: [16 * 1024]u8 = undefined;
        const old = readFile(path, &fb) orelse "";
        if (old.len == fb.len) return "EXPLORER.CFG is too big";
        var out: std.ArrayListUnmanaged(u8) = .empty;
        defer out.deinit(a);
        var in_options = false;
        var had_options = false;
        var lines = std.mem.splitScalar(u8, old, '\n');
        while (lines.next()) |raw| {
            const l = std.mem.trim(u8, raw, " \t\r");
            if (l.len > 0 and l[0] == '[') {
                in_options = std.ascii.eqlIgnoreCase(l, "[options]");
                out.appendSlice(a, raw) catch return "Out of memory";
                out.append(a, '\n') catch return "Out of memory";
                if (in_options) {
                    had_options = true;
                    addNew(&out, changes) catch return "Out of memory";
                }
                continue;
            }
            if (in_options) if (std.mem.indexOfScalar(u8, l, '=')) |eq| {
                const key = std.mem.trim(u8, l[0..eq], " ");
                if (keyIn(changes, key)) continue; // its new line is above
            };
            if (raw.len == 0 and lines.peek() == null) break;
            out.appendSlice(a, raw) catch return "Out of memory";
            out.append(a, '\n') catch return "Out of memory";
        }
        if (!had_options) {
            var head: std.ArrayListUnmanaged(u8) = .empty;
            defer head.deinit(a);
            head.appendSlice(a, "[options]\n") catch return "Out of memory";
            addNew(&head, changes) catch return "Out of memory";
            out.insertSlice(a, 0, head.items) catch return "Out of memory";
        }
        const f = zdos.open(path, .write) catch |err| return zdos.message(err);
        f.writeAll(out.items) catch |err| {
            f.close();
            return zdos.message(err);
        };
        f.closeChecked() catch |err| return zdos.message(err);
        return null;
    }

    fn addNew(out: *std.ArrayListUnmanaged(u8), changes: []const u8) !void {
        var it = std.mem.tokenizeScalar(u8, changes, '\n');
        while (it.next()) |l| {
            try out.appendSlice(a, l);
            try out.append(a, '\n');
        }
    }

    fn keyIn(changes: []const u8, key: []const u8) bool {
        var it = std.mem.tokenizeScalar(u8, changes, '\n');
        while (it.next()) |l| {
            const eq = std.mem.indexOfScalar(u8, l, '=') orelse continue;
            if (std.ascii.eqlIgnoreCase(l[0..eq], key)) return true;
        }
        return false;
    }
};
