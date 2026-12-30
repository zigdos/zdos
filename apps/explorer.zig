// EXPLORER: the shell (docs/GUI.md)
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const sys = @import("zdos/system.zig");
const gdi = @import("zdos/gdi/gdi.zig");
const zwin = @import("zdos/zwin.zig");
const uikit = @import("zdos/ui.zig");
const panel = @import("explorer/panel.zig");
const desktop = @import("explorer/desktop.zig");
const files = @import("explorer/files.zig");
const menu = @import("explorer/menu.zig");
const popup = @import("explorer/popup.zig");
const dialog = @import("explorer/dialog.zig");
const openwith = @import("explorer/openwith.zig");
const filedialog = @import("zdos/filedialog.zig");
const colordialog = @import("zdos/colordialog.zig");
const ops = @import("explorer/ops.zig");
const wall = @import("explorer/wallpaper.zig");
const sound = @import("zdos/sound.zig");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 4, 3, 0 };

pub const zdos_program_flags = zdos.ProgramFlags{ .kind = .gui, .dpi = .aware };
// ZDOS 0.3's: ZWIN and what came with it
pub const zdos_api_version: u32 = 2;

pub const a = zdos.allocator;
pub const Rect = gdi.Rect;
pub const Theme = gdi.Theme;

pub var client: zwin.Client = undefined;
pub var fonts: gdi.Fonts = undefined;
pub var t: *const Theme = &gdi.dark;
pub var s: gdi.Scale = .{};
pub var info: zwin.Reply = .{};
pub var drive: u8 = 'C';
pub var home_buf: [300]u8 = undefined;
pub var home: []const u8 = "";
pub var user_buf: [64]u8 = undefined;
pub var user: []const u8 = "";
pub var quit = false;

pub fn main(args_in: []const u8) u8 {
    const args = std.mem.trim(u8, args_in, " ");
    (if (args.len > 0) filesOnly(args) else serve()) catch |err| {
        zdos.printf("EXPLORER: {s}\n", .{@errorName(err)});
        return 1;
    };
    return 0;
}

// EXPLORER FOLDER (Windows' explorer.exe's: /select,FILE /e,FOLDER):
// a Files window, no panel and desktop, until its windows are closed
// (SHELL.ZDL's ShellExecute of a folder, programs' "open the folder");
// EXPLORER FILE: the file opened by its program
pub var only_files = false;

fn filesOnly(args: []const u8) !void {
    only_files = true;
    var rest = args;
    var select = false;
    while (rest.len > 0 and rest[0] == '/') {
        const comma = std.mem.indexOfScalar(u8, rest, ',') orelse rest.len;
        if (std.ascii.eqlIgnoreCase(rest[0..comma], "/select")) select = true;
        rest = std.mem.trim(u8, rest[@min(comma + 1, rest.len)..], " ");
    }
    const path = std.mem.trim(u8, std.mem.trim(u8, rest, " "), "\"");
    client = try zwin.Client.connect();
    defer client.disconnect();
    fonts = gdi.Fonts.init(a);
    drive = uikit.bootDrive();
    findHome();
    config.load();
    info = try client.info();
    if (client.look()) |lk| {
        t = if (lk.light) &gdi.light else &gdi.dark;
        s = .{ .dpi = lk.dpi };
    } else |_| {}
    const st = zdos.stat(path) catch return error.NotFound;
    // a file: by its program (Windows' explorer FILE); /select: its
    // folder, the file picked out:
    if (!st.is_dir and !select) {
        open(path);
    } else if (st.is_dir and !select) {
        files.openWindowAt(path, null);
    } else {
        const dir = std.fs.path.dirnameWindows(path) orelse path;
        files.openWindowAt(if (dir.len == 2) path[0..3] else dir, std.fs.path.basenameWindows(path));
    }
    while (files.count() > 0 or ops.busy() or dialog.count() > 0 or openwith.isOpen()) {
        const working = ops.step(40);
        files.tick();
        files.refresh(files.changesMoved());
        filedialog.tick();
        dialog.tick();
        const e = (client.waitEvent(if (working) 0 else 500) catch return) orelse continue;
        dispatch(e);
        while (client.nextEvent()) |more| dispatch(more);
    }
}

fn serve() !void {
    client = try zwin.Client.connect();
    defer client.disconnect();
    fonts = gdi.Fonts.init(a);
    drive = uikit.bootDrive();
    findHome();
    config.load();
    config.migrate();
    info = try client.info();
    var light0 = false;
    var dpi0 = info.dpi;
    if (client.look()) |lk| {
        light0 = lk.light;
        dpi0 = lk.dpi;
    } else |_| {}
    s = .{ .dpi = dpi0 };
    t = if (light0) &gdi.light else &gdi.dark;
    // the user's look, if it differs (settings events follow):
    const want_dpi = config.dpi() orelse dpi0;
    if (config.light != light0 or want_dpi != dpi0) client.setLook(config.light, want_dpi) catch {};
    try client.subscribe();
    // Settings' messages (SETTINGS.APP): the session's shell's:
    client.listen("explorer") catch {};
    userPreferences();
    try panel.create();
    try desktop.create();
    startup();
    var last_minute: u8 = 99;
    var last_tick = zdos.millis();
    while (!quit) {
        // an operation runs between events, its progress shown:
        const working = ops.step(40);
        if (zdos.millis() - last_tick >= (if (working) @as(u64, 150) else 500)) {
            last_tick = zdos.millis();
            files.tick();
            const moved = files.changesMoved();
            files.refresh(moved);
            desktop.refresh(moved);
            filedialog.tick();
            dialog.tick();
            const now = zdos.getTime();
            if (now.minute != last_minute) {
                last_minute = now.minute;
                panel.paintClock();
            }
        }
        panel.keybTick();
        // a layout shown: a switch soon seen:
        const idle: u32 = if (panel.keybShown()) 200 else 500;
        const e = (client.waitEvent(if (working) 0 else idle) catch return) orelse continue;
        dispatch(e);
        while (client.nextEvent()) |more| dispatch(more);
    }
}

// The user's own mouse speed, volume and keyboard layouts (EXPLORER.CFG),
// over SYSTEM.CFG's defaults, at logon
fn userPreferences() void {
    // the defaults for what the user hasn't set: not the last user's:
    var pb: [40]u8 = undefined;
    var tb: [16 * 1024]u8 = undefined;
    const sys_path = std.fmt.bufPrint(&pb, "{c}:\\CONF\\SYSTEM.CFG", .{drive}) catch "";
    const text = readFile(sys_path, &tb) orelse "";
    const def = cfgValue;
    const speed = config.mouse_speed orelse std.fmt.parseInt(u32, def(text, "MOUSESPEED") orelse "100", 10) catch 100;
    _ = client.mouseSpeed(speed) catch {};
    const volume = config.volume orelse std.fmt.parseInt(u32, def(text, "VOLUME") orelse "80", 10) catch 80;
    sound.setVolume(volume) catch {};
    const keyb = if (config.keyb_len > 0) config.keyb() else def(text, "KEYB") orelse "";
    if (keyb.len > 0) sys.keybSetLoaded(keyb) catch {};
}

// A NAME= line's value (the last); none: null
fn cfgValue(text: []const u8, name: []const u8) ?[]const u8 {
    var found: ?[]const u8 = null;
    var it = std.mem.tokenizeAny(u8, text, "\r\n");
    while (it.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (line.len == 0 or line[0] == '#' or line[0] == ';' or line[0] == '[') continue;
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, line[0..eq], " \t"), name)) continue;
        found = std.mem.trim(u8, std.mem.trim(u8, line[eq + 1 ..], " \t"), "\"");
    }
    return found;
}

// After the look or the panel's place changed
pub fn relayout() void {
    files.relayoutAll();
    dialog.relayoutAll();
    openwith.relayout();
    filedialog.relayout(host());
    colordialog.relayout(host());
    popup.close();
    if (only_files) return; // no panel, desktop, menu here
    panel.relayout();
    desktop.relayout();
    menu.close();
}

// The window the user last pressed a key or button in: a dialog
// opened now is its (above it; a question modal to it)
var input_window: u32 = 0;

// What the kit's dialogs use: modal to the window last clicked or
// typed in (Settings)
pub fn host() uikit.Host {
    return .{ .client = &client, .fonts = &fonts, .theme = t, .scale = s, .screen_w = info.width, .screen_h = info.height, .owner = input_window };
}

pub fn ownBy(win: *const zwin.Window, modal: bool) void {
    if (input_window == 0 or input_window == win.id) return;
    client.setOwner(win, input_window, modal) catch {};
}

// SETTINGS' MESSAGES (ZWIN's, on "explorer"): "get", the options as
// EXPLORER.CFG has them; "set" and key=value lines: applied, saved,
// answered "ok" or "error TEXT". EXPLORER alone writes its file.
fn settingsMessage(id: u32, len: u32) void {
    var buf: [8192]u8 = undefined;
    if (len > buf.len) return client.answerMessage(id, "error Too long");
    const text = client.readMessage(id, &buf) catch return;
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    const req = std.mem.trim(u8, lines.next() orelse "", " ");
    if (std.ascii.eqlIgnoreCase(req, "get")) {
        var ob: [1024]u8 = undefined;
        return client.answerMessage(id, config.optionsText(&ob));
    }
    if (!std.ascii.eqlIgnoreCase(req, "set")) return client.answerMessage(id, "error Not a request EXPLORER knows");
    const was_light = config.light;
    const was_dpi = config.dpi();
    const was_top = config.panel_top;
    var walls = false;
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        const key = std.mem.trim(u8, line[0..eq], " ");
        if (!config.option(key, std.mem.trim(u8, line[eq + 1 ..], " "))) {
            var eb: [96]u8 = undefined;
            return client.answerMessage(id, std.fmt.bufPrint(&eb, "error No option {s}", .{key}) catch "error");
        }
        for ([_][]const u8{ "wallpaper", "wallcolor", "picture", "fit" }) |k| {
            if (std.ascii.eqlIgnoreCase(key, k)) walls = true;
        }
    }
    config.save();
    if (walls and !only_files) {
        wall.changed();
        desktop.paint();
    }
    // the look: ZWIN's settings event lays everything out again:
    if (config.light != was_light or config.dpi() != was_dpi) {
        client.setLook(config.light, config.dpi() orelse s.dpi) catch {};
    } else if (config.panel_top != was_top) relayout();
    if (walls and config.wallpaper == .picture and wall.failed()) return client.answerMessage(id, "error Cannot read the picture (BMP, PNG or JPEG)");
    client.answerMessage(id, "ok");
}

fn dispatch(e: zwin.Event) void {
    const K = zwin.EventKind;
    if (e.kind == K.message) return settingsMessage(e.a, e.b);
    if (e.kind == K.button_down or e.kind == K.key_down) input_window = e.window;
    if (e.kind == K.settings) {
        t = if (e.a != 0) &gdi.light else &gdi.dark;
        s = .{ .dpi = e.b };
        info = client.info() catch info;
        return relayout();
    }
    if (e.kind == K.start_menu) {
        if (only_files) return;
        menu.toggle();
        return panel.paintMenu();
    }
    if (e.kind == K.windows_changed) {
        panel.windowsChanged();
        // another window active: the menu closes:
        menu.windowsChanged();
        return;
    }
    if (dialog.owns(e.window)) |d| return dialog.event(d, e);
    if (openwith.owns(e.window)) return openwith.event(e);
    if (filedialog.owns(e.window)) return filedialog.event(e);
    if (colordialog.owns(e.window)) return colordialog.event(e);
    if (popup.owns(e.window)) return popup.event(e);
    if (uikit.menuOwns(e.window)) return uikit.menuEvent(e);
    if (only_files) return files.event(e);
    if (panel.owns(e.window)) return panel.event(e);
    if (desktop.owns(e.window)) return desktop.event(e);
    if (menu.owns(e.window)) return menu.event(e);
    files.event(e);
}

// HOME, else C:\USERS\<USER or ROOT>; its folders made
fn findHome() void {
    if (zdos.getVar("USER", &user_buf)) |u| user = u else user = "root";
    if (zdos.getVar("HOME", &home_buf)) |h| {
        home = h;
    } else {
        home = std.fmt.bufPrint(&home_buf, "{c}:\\USERS\\{s}", .{ drive, user }) catch "C:\\";
    }
    var buf: [400]u8 = undefined;
    zdos.makeDir(std.fmt.bufPrint(&buf, "{c}:\\USERS", .{drive}) catch return) catch {};
    zdos.makeDir(home) catch {};
    for ([_][]const u8{ "Desktop", "Menu", "Menu\\Programs", "Menu\\Startup" }) |sub| {
        zdos.makeDir(join(&buf, home, sub)) catch {};
    }
}

pub fn join(buf: []u8, dir: []const u8, name: []const u8) []const u8 {
    const sep = if (dir.len > 0 and dir[dir.len - 1] == '\\') "" else "\\";
    return std.fmt.bufPrint(buf, "{s}{s}{s}", .{ dir, sep, name }) catch dir;
}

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

// ICONS, drawn: a folder, a page, a program, a shortcut's arrow

pub const IconKind = gdi.icons.Kind;

pub fn icon(c: *gdi.Canvas, kind: IconKind, r: Rect, link: bool) void {
    gdi.icons.draw(c, t, kind, r, link);
}

// A shortcut's own picture (Icon=, a PNG ...), else its kind's
pub fn iconOr(c: *gdi.Canvas, path: []const u8, kind: IconKind, r: Rect, link: bool) void {
    if (path.len == 0 or !drawPicture(c, path, r)) return icon(c, kind, r, link);
    if (link) gdi.icons.arrow(c, r);
}

// PICTURES: each path at each size drawn, made once (averaged down
// from the file's), the oldest made again when all are taken
const Picture = struct {
    path: [300]u8 = undefined,
    len: usize = 0,
    size: i32 = 0,
    img: ?gdi.Surface = null, // null: the file couldn't be read
};
var pictures: [32]Picture = @splat(.{});
var next_picture: usize = 0;

fn drawPicture(c: *gdi.Canvas, path: []const u8, r: Rect) bool {
    const size = @min(r.width(), r.height());
    if (size <= 0 or path.len > 300) return false;
    const p = for (&pictures) |*q| {
        if (q.size == size and std.ascii.eqlIgnoreCase(q.path[0..q.len], path)) break q;
    } else blk: {
        const q = &pictures[next_picture];
        next_picture = (next_picture + 1) % pictures.len;
        if (q.img) |*m| m.free(a);
        q.* = .{ .len = path.len, .size = size };
        @memcpy(q.path[0..path.len], path);
        var src = wall.load(path) orelse break :blk q;
        defer src.free(a);
        q.img = shrink(&src, size);
        break :blk q;
    };
    const img = &(p.img orelse return false);
    c.copyAlpha(img, 0, 0, Rect.xywh(r.left + @divFloor(r.width() - size, 2), r.top + @divFloor(r.height() - size, 2), size, size));
    return true;
}

// src (wallpaper.load's: top byte see-through) averaged into size x
// size as 0xAARRGGBB (alpha weighted), its proportions kept
fn shrink(src: *const gdi.Surface, size: i32) ?gdi.Surface {
    var out = gdi.Surface.alloc(a, size, size) catch return null;
    @memset(out.slice(), 0);
    const big = @max(src.width, src.height);
    const ox = @divFloor(big - src.width, 2);
    const oy = @divFloor(big - src.height, 2);
    var y: i32 = 0;
    while (y < size) : (y += 1) {
        const y0 = @divFloor(y * big, size) - oy;
        const y1 = @max(y0 + 1, @divFloor((y + 1) * big, size) - oy);
        var x: i32 = 0;
        while (x < size) : (x += 1) {
            const x0 = @divFloor(x * big, size) - ox;
            const x1 = @max(x0 + 1, @divFloor((x + 1) * big, size) - ox);
            var sum = [4]u64{ 0, 0, 0, 0 };
            var n: u64 = 0;
            var sy = @max(0, y0);
            while (sy < @min(y1, src.height)) : (sy += 1) {
                var sx = @max(0, x0);
                while (sx < @min(x1, src.width)) : (sx += 1) {
                    const px = src.row(sy)[@intCast(sx)];
                    // the loader's top byte: see-through (0 opaque):
                    const al: u64 = 255 - (px >> 24);
                    sum[0] += al * ((px >> 16) & 255);
                    sum[1] += al * ((px >> 8) & 255);
                    sum[2] += al * (px & 255);
                    sum[3] += al;
                    n += 1;
                }
            }
            if (n == 0 or sum[3] == 0) continue;
            const rr: u32 = @intCast(sum[0] / sum[3]);
            const gg: u32 = @intCast(sum[1] / sum[3]);
            const bb: u32 = @intCast(sum[2] / sum[3]);
            const aa: u32 = @intCast(sum[3] / n);
            out.row(y)[@intCast(x)] = aa << 24 | rr << 16 | gg << 8 | bb;
        }
    }
    return out;
}

// What a directory entry is shown as
pub fn kindOf(name: []const u8, is_dir: bool) IconKind {
    if (is_dir) return .folder;
    return gdi.icons.kindOf(name);
}

// SHORTCUTS: .LNT files (docs/GUI.md)

pub const Shortcut = struct {
    name: [128]u8 = undefined,
    name_len: usize = 0,
    target: [300]u8 = undefined,
    target_len: usize = 0,
    args: [200]u8 = undefined,
    args_len: usize = 0,
    dir: [300]u8 = undefined,
    dir_len: usize = 0,
    icon: [300]u8 = undefined, // a picture (PNG ...), else the target's kind
    icon_len: usize = 0,
    close_on_exit: bool = true, // false: a text program's window kept (CONSOLE -k)

    pub fn iconPath(sc: *const Shortcut) []const u8 {
        return sc.icon[0..sc.icon_len];
    }

    pub fn label(sc: *const Shortcut) []const u8 {
        return sc.name[0..sc.name_len];
    }

    pub fn targetPath(sc: *const Shortcut) []const u8 {
        return sc.target[0..sc.target_len];
    }
};

fn setField(dst: []u8, len: *usize, v: []const u8) void {
    var buf: [400]u8 = undefined;
    const e = expand(v, &buf);
    len.* = @min(e.len, dst.len);
    @memcpy(dst[0..len.*], e[0..len.*]);
}

// %NAME% from the variables
pub fn expand(v: []const u8, buf: []u8) []const u8 {
    var n: usize = 0;
    var i: usize = 0;
    while (i < v.len and n < buf.len) {
        if (v[i] == '%') if (std.mem.indexOfScalarPos(u8, v, i + 1, '%')) |end| {
            var vb: [300]u8 = undefined;
            if (zdos.getVar(v[i + 1 .. end], &vb)) |val| {
                const k = @min(val.len, buf.len - n);
                @memcpy(buf[n..][0..k], val[0..k]);
                n += k;
                i = end + 1;
                continue;
            }
        };
        buf[n] = v[i];
        n += 1;
        i += 1;
    }
    return buf[0..n];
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

pub fn readShortcut(path: []const u8, out: *Shortcut) bool {
    var buf: [2048]u8 = undefined;
    const text = readFile(path, &buf) orelse return false;
    out.* = .{};
    const stem = std.fs.path.stem(std.fs.path.basenameWindows(path));
    setField(&out.name, &out.name_len, stem);
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |raw| {
        var line = std.mem.trim(u8, raw, " \t");
        if (std.mem.indexOfScalar(u8, line, ';')) |c| line = std.mem.trim(u8, line[0..c], " \t");
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        const key = std.mem.trim(u8, line[0..eq], " ");
        const val = std.mem.trim(u8, line[eq + 1 ..], " ");
        if (std.ascii.eqlIgnoreCase(key, "Name")) setField(&out.name, &out.name_len, val);
        if (std.ascii.eqlIgnoreCase(key, "Target")) setField(&out.target, &out.target_len, val);
        if (std.ascii.eqlIgnoreCase(key, "Args")) setField(&out.args, &out.args_len, val);
        if (std.ascii.eqlIgnoreCase(key, "Dir")) setField(&out.dir, &out.dir_len, val);
        if (std.ascii.eqlIgnoreCase(key, "Icon")) setField(&out.icon, &out.icon_len, val);
        if (std.ascii.eqlIgnoreCase(key, "CloseOnExit")) out.close_on_exit = !(std.ascii.eqlIgnoreCase(val, "false") or std.ascii.eqlIgnoreCase(val, "no") or std.mem.eql(u8, val, "0"));
    }
    // Its own folder:
    if (std.mem.eql(u8, out.dir[0..out.dir_len], ".")) setField(&out.dir, &out.dir_len, std.fs.path.dirnameWindows(path) orelse "");
    return out.target_len > 0;
}

// OPENING: a program started (a text one in a console window), a
// folder in a file manager, a document by its association in the
// registry (else an old [open]), a shortcut's target

pub fn open(path: []const u8) void {
    if (std.ascii.endsWithIgnoreCase(path, ".LNT")) {
        var sc: Shortcut = undefined;
        if (!readShortcut(path, &sc)) return;
        const target = sc.targetPath();
        if (std.ascii.endsWithIgnoreCase(target, ".APP")) {
            runKept(target, sc.args[0..sc.args_len], if (sc.dir_len > 0) sc.dir[0..sc.dir_len] else null, !sc.close_on_exit);
        } else open(target);
        return;
    }
    const st = zdos.stat(path) catch return;
    if (st.is_dir) {
        files.openWindow(path);
        return;
    }
    if (std.ascii.endsWithIgnoreCase(path, ".APP")) return run(path, "", null);
    const ext = std.fs.path.extension(path);
    var rb: [600]u8 = undefined;
    // the registry's program (Settings' File types):
    if (ext.len > 1) if (zdos.assoc.command(ext[1..], &rb)) |cmd| return openBy(cmd, path);
    // else an old EXPLORER.CFG's [open], not yet in the registry:
    if (ext.len > 1) if (config.opener(ext[1..])) |cmd| {
        // "KILO %f": the program, its arguments with the file:
        var cb: [600]u8 = undefined;
        const sp = std.mem.indexOfScalar(u8, cmd, ' ') orelse cmd.len;
        var pb: [300]u8 = undefined;
        const prog = findProgram(cmd[0..sp], &pb) orelse return openwith.open(path);
        var args = std.mem.trim(u8, cmd[sp..], " ");
        if (std.mem.indexOf(u8, args, "%f")) |at| {
            args = std.fmt.bufPrint(&cb, "{s}{s}{s}", .{ args[0..at], path, args[at + 2 ..] }) catch return;
        }
        run(prog, args, null);
        return;
    };
    // no program for it, but text: as .txt:
    if (zdos.assoc.isText(path)) if (zdos.assoc.command("txt", &rb)) |cmd| return openBy(cmd, path);
    openwith.open(path);
}

// A file by a registry command line; asks for another program if
// that one is missing
fn openBy(cmd: []const u8, path: []const u8) void {
    var pb: [300]u8 = undefined;
    var ab: [700]u8 = undefined;
    const line = zdos.assoc.split(cmd, path, &pb, &ab) orelse return openwith.open(path);
    _ = zdos.stat(line.program) catch {
        // the text editor port not built: Lite XL, else KILO:
        const npp = std.ascii.endsWithIgnoreCase(line.program, "\\Notepad++.APP");
        if (!npp and !std.ascii.endsWithIgnoreCase(line.program, "\\LITE.APP")) return openwith.open(path);
        var kb: [300]u8 = undefined;
        if (npp) if (findProgram("LITE", &kb)) |lite| return run(lite, line.args, null);
        const kilo = findProgram("KILO", &kb) orelse return openwith.open(path);
        return run(kilo, line.args, null);
    };
    run(line.program, line.args, null);
}

// A name on the PATH's \APPS (KILO: C:\APPS\KILO.APP)
pub fn findProgram(name: []const u8, buf: []u8) ?[]const u8 {
    if (std.mem.indexOfAny(u8, name, ":\\") != null) return name;
    const p = std.fmt.bufPrint(buf, "{c}:\\APPS\\{s}{s}", .{ drive, name, if (std.ascii.endsWithIgnoreCase(name, ".APP")) "" else ".APP" }) catch return null;
    _ = zdos.stat(p) catch return null;
    return p;
}

pub fn programKind(path: []const u8) zdos.ProgramFlags.Kind {
    const f = zdos.open(path, .read) catch return .text;
    defer f.close();
    var h: [16]u8 = undefined;
    if ((f.read(&h) catch 0) < 16) return .text;
    const flags: zdos.ProgramFlags = @bitCast(std.mem.readInt(u32, h[12..16], .little));
    return flags.kind;
}

pub fn run(path: []const u8, args: []const u8, dir: ?[]const u8) void {
    runKept(path, args, dir, false);
}

// keep: a text program's window kept after its end (CONSOLE -k)
pub fn runKept(path: []const u8, args: []const u8, dir: ?[]const u8, keep: bool) void {
    var cwd_buf: [300]u8 = undefined;
    const old = zdos.getCwd(&cwd_buf);
    // the program's own folder, as Windows' "Start in":
    zdos.setCwd(dir orelse (std.fs.path.dirnameWindows(path) orelse home)) catch {};
    defer zdos.setCwd(old) catch {};
    if (programKind(path) == .text) {
        var cb: [700]u8 = undefined;
        var con: [40]u8 = undefined;
        const console = std.fmt.bufPrint(&con, "{c}:\\APPS\\CONSOLE.APP", .{drive}) catch return;
        const line = std.fmt.bufPrint(&cb, "{s}{s} {s}", .{ if (keep) "-k " else "", path, args }) catch return;
        _ = sys.taskSpawn(console, line) catch {};
        return;
    }
    _ = sys.taskSpawn(path, args) catch {};
}

// Menu\Startup's, every user's then the user's
fn startup() void {
    var buf: [400]u8 = undefined;
    var sys_buf: [64]u8 = undefined;
    const sys_dir = std.fmt.bufPrint(&sys_buf, "{c}:\\SYSTEM\\Menu\\Startup", .{drive}) catch return;
    for ([_][]const u8{ sys_dir, join(&buf, home, "Menu\\Startup") }) |dir| {
        var copy: [400]u8 = undefined;
        @memcpy(copy[0..dir.len], dir);
        const d = zdos.openDir(copy[0..dir.len]) catch continue;
        defer d.close();
        var e: zdos.DirEntry = undefined;
        while (d.next(&e) catch false) {
            if (e.is_dir or e.name().len == 0 or e.name()[0] == '.') continue;
            var pb: [500]u8 = undefined;
            open(join(&pb, copy[0..dir.len], e.name()));
        }
    }
}

// EXPLORER.CFG (docs/GUI.md): an old file's [open] and [protocols]
// go to the registry once (migrate); until then they are read

pub const config = struct {
    pub var light = false;
    pub var scale: f32 = 0; // 0: as ZWIN
    pub var panel_top = false;
    pub var icons = false; // new file managers' view
    pub var wallpaper: Wallpaper = .theme;
    pub var wall_color: ?u32 = null; // the user's, kept for the theme's too
    pub var picture_buf: [300]u8 = undefined;
    pub var picture_len: usize = 0;
    pub var fit: Fit = .fill;
    // the user's own, applied at logon (SYSTEM.CFG's: the defaults)
    pub var mouse_speed: ?u32 = null; // percent
    pub var volume: ?u32 = null; // percent
    pub var keyb_buf: [64]u8 = undefined; // "EN,ES", the first active
    pub var keyb_len: usize = 0;

    pub fn keyb() []const u8 {
        return keyb_buf[0..keyb_len];
    }

    pub fn setKeyb(list: []const u8) void {
        keyb_len = @min(list.len, keyb_buf.len);
        @memcpy(keyb_buf[0..keyb_len], list[0..keyb_len]);
    }

    pub const Wallpaper = enum { theme, color, picture };
    pub const Fit = @import("zdos/picture.zig").Fit;

    pub fn picture() []const u8 {
        return picture_buf[0..picture_len];
    }

    pub fn setPicture(p: []const u8) void {
        picture_len = @min(p.len, picture_buf.len);
        @memcpy(picture_buf[0..picture_len], p[0..picture_len]);
    }

    // "#RRGGBB" or "RRGGBB"
    pub fn parseColor(v: []const u8) ?u32 {
        const hex = if (v.len > 0 and v[0] == '#') v[1..] else v;
        if (hex.len != 6) return null;
        return std.fmt.parseInt(u32, hex, 16) catch null;
    }
    // [open] and [protocols] of an old file, or the defaults: in the
    // registry once moved there (migrate), then empty
    var open_text: [4096]u8 = undefined;
    var open_len: usize = 0;
    var proto_text: [1024]u8 = undefined;
    var proto_len: usize = 0;

    const default_protocols =
        \\HTTP,HTTPS=NETSURF %u
        \\9P=P9CLIENT %u
        \\
    ;

    // Text and sources to Notepad++ (missing: Lite XL, then KILO)
    const default_open =
        \\TXT,CFG,INI,LOG,MD,CMD,ZIG,C,H,CPP,GO,JS,SH,LUA,RS,S,LD,PY,CSS,JSON=C:\PROGRAMS\Notepad++\Notepad++.APP %f
        \\CONF,TOML,YAML,YML,XML,REG,BAT,SQL,TS,CC,HPP,ASM,MAK,PATCH,DIFF=C:\PROGRAMS\Notepad++\Notepad++.APP %f
        \\BMP,GIF,PNG,JPG,JPEG=PICTVIEW %f
        \\WAV,MID=PLAY %f
        \\MP3,M4A,AVI,MKV,MOV,MP4=FFPLAY %f
        \\PDF,XPS,EPUB,CBZ,FB2=MUPDF %f
        \\HTM,HTML=NETSURF %f
        \\DOCX=DOCZ %f
        \\XLSX,CSV,TSV=NUMZ %f
        \\PSD=PAINTZ %f
        \\CADZ,STEP,STP,P21=CADZ %f
        \\X,3DS,OBJ,STL,GLB,GLTF=3DVIZOR %f
        \\SVG,DXF,AI=C:\PROGRAMS\VECTORZ\VECTORZ.APP %f
        \\DBA=BASICZ --edit %f
        \\WEZ,FLAC,AAC,OGG,OPUS=C:\PROGRAMS\WAVEZ\WAVEZ.APP %f
        \\VED,WEBM,M4V,MPG,MTS=C:\PROGRAMS\VIDED\VIDED.APP %f
        \\DB,DB3,SQLITE,SQLITE3=C:\PROGRAMS\SQLZBrowser\SQLZBROWSER.APP %f
        \\KDBX=C:\PROGRAMS\KEYZ\KEYZ.APP %f
        \\ZIP,TAR,TGZ,TXZ,7Z,RAR,R00,001,ARJ,CAB,LZH,LHA,GZ,XZ,BZ2,TBZ,TBZ2,ZST,TZST,LZMA,Z,ZIPX,Z01=C:\PROGRAMS\7-Zip\7zFM.APP %f
        \\CPIO,RPM,DEB,XAR,PKG,JAR,APK,IPA,XPI,WIM,SWM,ESD,SQUASHFS=C:\PROGRAMS\7-Zip\7zFM.APP %f
        \\ISO,IMG,DMG,VHD,VHDX,VDI,VMDK,QCOW,QCOW2,OVA=C:\PROGRAMS\7-Zip\7zFM.APP %f
        \\
    ;

    fn path(buf: []u8) []const u8 {
        return join(buf, home, "EXPLORER.CFG");
    }

    pub fn load() void {
        var pb: [400]u8 = undefined;
        var buf: [8192]u8 = undefined;
        const text = readFile(path(&pb), &buf) orelse {
            @memcpy(open_text[0..default_open.len], default_open);
            open_len = default_open.len;
            @memcpy(proto_text[0..default_protocols.len], default_protocols);
            proto_len = default_protocols.len;
            missing = true;
            return;
        };
        var section: enum { none, options, open, protocols } = .none;
        var had_protocols = false;
        var lines = std.mem.tokenizeAny(u8, text, "\r\n");
        while (lines.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \t");
            if (line.len == 0 or line[0] == ';') continue;
            if (std.ascii.eqlIgnoreCase(line, "[options]")) section = .options else if (std.ascii.eqlIgnoreCase(line, "[open]")) section = .open else if (std.ascii.eqlIgnoreCase(line, "[protocols]")) {
                section = .protocols;
                had_protocols = true;
            } else if (line[0] == '[') section = .none else switch (section) {
                .options => {
                    const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
                    _ = option(std.mem.trim(u8, line[0..eq], " "), std.mem.trim(u8, line[eq + 1 ..], " "));
                },
                .open => if (open_len + line.len + 1 <= open_text.len) {
                    @memcpy(open_text[open_len..][0..line.len], line);
                    open_text[open_len + line.len] = '\n';
                    open_len += line.len + 1;
                },
                .protocols => if (proto_len + line.len + 1 <= proto_text.len) {
                    @memcpy(proto_text[proto_len..][0..line.len], line);
                    proto_text[proto_len + line.len] = '\n';
                    proto_len += line.len + 1;
                },
                .none => {},
            }
        }
        // a file from before [protocols]: the defaults added:
        if (!had_protocols) {
            @memcpy(proto_text[0..default_protocols.len], default_protocols);
            proto_len = default_protocols.len;
        }
    }

    // An [options] line (and Settings' messages); false: no such key
    pub fn option(key: []const u8, val: []const u8) bool {
        const is = std.ascii.eqlIgnoreCase;
        if (is(key, "theme")) light = is(val, "light") else if (is(key, "scale")) {
            scale = std.fmt.parseFloat(f32, val) catch 0;
        } else if (is(key, "panel")) panel_top = is(val, "top") else if (is(key, "view")) {
            icons = is(val, "icons");
        } else if (is(key, "wallpaper")) wallpaper = std.meta.stringToEnum(Wallpaper, val) orelse .theme else if (is(key, "wallcolor")) {
            wall_color = parseColor(val);
        } else if (is(key, "picture")) setPicture(val) else if (is(key, "fit")) {
            fit = std.meta.stringToEnum(Fit, val) orelse .fill;
        } else if (is(key, "mousespeed")) mouse_speed = std.fmt.parseInt(u32, val, 10) catch null else if (is(key, "volume")) {
            volume = std.fmt.parseInt(u32, val, 10) catch null;
        } else if (is(key, "keyb")) setKeyb(val) else return false;
        return true;
    }

    // The [options] lines, as saved (and Settings' "get")
    pub fn optionsText(buf: []u8) []const u8 {
        var w = std.io.fixedBufferStream(buf);
        const o = w.writer();
        o.print("theme={s}\nscale={d:.2}\npanel={s}\nview={s}\nwallpaper={s}\n", .{
            if (light) "light" else "dark",
            if (scale > 0) scale else 1.0,
            if (panel_top) "top" else "bottom",
            if (icons) "icons" else "details",
            @tagName(wallpaper),
        }) catch {};
        // the user's color and picture, kept while unused:
        if (wall_color) |c| o.print("wallcolor=#{X:0>6}\n", .{c}) catch {};
        if (picture_len > 0) o.print("picture={s}\n", .{picture()}) catch {};
        o.print("fit={s}\n", .{@tagName(fit)}) catch {};
        if (mouse_speed) |v| o.print("mousespeed={d}\n", .{v}) catch {};
        if (volume) |v| o.print("volume={d}\n", .{v}) catch {};
        if (keyb_len > 0) o.print("keyb={s}\n", .{keyb()}) catch {};
        return w.getWritten();
    }

    var missing = false; // no EXPLORER.CFG yet
    pub var in_registry = false; // the file types moved there
    const flag_key = "Software\\ZDOS\\Explorer";

    // Once: [open], [protocols] and the defaults into the registry,
    // where they aren't yet ("KILO %f": "C:\APPS\KILO.APP" "%1")
    pub fn migrate() void {
        const batch = zdos.assoc.batch(true);
        if (zdos.assoc.userFlag(flag_key, "Associations") == 1) {
            in_registry = true;
            // defaults added since, where the registry lacks them:
            moveAll(default_open, false);
            moveAll(default_protocols, true);
            if (batch) _ = zdos.assoc.batch(false);
        } else {
            moveAll(open_text[0..open_len], false);
            moveAll(default_open, false);
            moveAll(proto_text[0..proto_len], true);
            moveAll(default_protocols, true);
            in_registry = zdos.assoc.setUserFlag(flag_key, "Associations", 1);
            if (batch and !zdos.assoc.batch(false)) in_registry = false;
            if (in_registry) missing = true; // the sections dropped
        }
        if (in_registry) {
            open_len = 0;
            proto_len = 0;
        }
        if (missing) save();
    }

    fn moveAll(text: []const u8, protocols: bool) void {
        var lines = std.mem.tokenizeScalar(u8, text, '\n');
        while (lines.next()) |line| {
            const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
            var cb: [400]u8 = undefined;
            const cmd = windowsCommand(std.mem.trim(u8, line[eq + 1 ..], " "), &cb) orelse continue;
            var names = std.mem.tokenizeAny(u8, line[0..eq], ", ");
            while (names.next()) |x| {
                var rb: [600]u8 = undefined;
                if (protocols) {
                    if (zdos.assoc.protocolCommand(x, &rb) == null) _ = zdos.assoc.setProtocol(x, cmd);
                } else if (zdos.assoc.command(x, &rb) == null) _ = zdos.assoc.setExtension(x, cmd);
            }
        }
    }

    // "KILO -x %f": "C:\APPS\KILO.APP" -x "%1" (%u too); a program
    // not there yet is named on \APPS all the same
    fn windowsCommand(cmd: []const u8, out: []u8) ?[]const u8 {
        const sp = std.mem.indexOfScalar(u8, cmd, ' ') orelse cmd.len;
        if (sp == 0) return null;
        var pb: [300]u8 = undefined;
        const name = cmd[0..sp];
        const prog = findProgram(name, &pb) orelse (if (std.mem.indexOfAny(u8, name, ":\\") != null) name else std.fmt.bufPrint(&pb, "{c}:\\APPS\\{s}{s}", .{ drive, name, if (std.ascii.endsWithIgnoreCase(name, ".APP")) "" else ".APP" }) catch return null);
        var n = (std.fmt.bufPrint(out, "\"{s}\"", .{prog}) catch return null).len;
        const rest = std.mem.trim(u8, cmd[sp..], " ");
        if (rest.len > 0 and n < out.len) {
            out[n] = ' ';
            n += 1;
        }
        var i: usize = 0;
        while (i < rest.len) {
            const file = rest[i] == '%' and i + 1 < rest.len and (rest[i + 1] == 'f' or rest[i + 1] == 'u');
            const piece = if (file) "\"%1\"" else rest[i .. i + 1];
            if (n + piece.len > out.len) return null;
            @memcpy(out[n..][0..piece.len], piece);
            n += piece.len;
            i += if (file) 2 else 1;
        }
        return out[0..n];
    }

    pub fn save() void {
        var pb: [400]u8 = undefined;
        const f = zdos.open(path(&pb), .write) catch return;
        defer f.close();
        var buf: [1024]u8 = undefined;
        f.writeAll("[options]\n") catch {};
        f.writeAll(optionsText(&buf)) catch {};
        if (in_registry) {
            f.writeAll("\n; file types and protocols: the registry's (Settings, File types)\n") catch {};
            return;
        }
        f.writeAll("\n; extensions=command (%f: the file)\n[open]\n") catch {};
        f.writeAll(open_text[0..open_len]) catch {};
        f.writeAll("\n; protocols=command (%u: the address)\n[protocols]\n") catch {};
        f.writeAll(proto_text[0..proto_len]) catch {};
    }

    pub fn dpi() ?u32 {
        if (scale <= 0) return null;
        const want: u32 = @intFromFloat(@round(scale * 96));
        for (gdi.dpis) |d| {
            if (d == want) return d;
        }
        return null;
    }

    pub fn opener(ext: []const u8) ?[]const u8 {
        var lines = std.mem.tokenizeScalar(u8, open_text[0..open_len], '\n');
        while (lines.next()) |line| {
            const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
            var exts = std.mem.tokenizeAny(u8, line[0..eq], ", ");
            while (exts.next()) |x| {
                if (std.ascii.eqlIgnoreCase(x, ext)) return std.mem.trim(u8, line[eq + 1 ..], " ");
            }
        }
        return null;
    }
};

pub fn setLook(light: bool, dpi: u32) void {
    config.light = light;
    config.scale = @as(f32, @floatFromInt(dpi)) / 96;
    config.save();
    client.setLook(light, dpi) catch {};
}
