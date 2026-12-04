// LOGON [-a | -l | -u NAME]: the graphical logon (docs/GUI.md)
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const sys = @import("zdos/system.zig");
const users = @import("zdos/users.zig");
const gdi = @import("zdos/gdi/gdi.zig");
const zwin = @import("zdos/zwin.zig");
const uikit = @import("zdos/ui.zig");

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 3, 0, 0 };

pub const zdos_program_flags = zdos.ProgramFlags{ .kind = .gui, .dpi = .aware };
// ZDOS 0.3's: ZWIN and what came with it
pub const zdos_api_version: u32 = 2;

const a = zdos.allocator;
const Rect = gdi.Rect;
const Theme = gdi.Theme;

var client: zwin.Client = undefined;
var fonts: gdi.Fonts = undefined;
var ui: uikit.Ui = undefined;
var win: zwin.Window = undefined;
var list: users.List = .{};
var message: [96]u8 = undefined;
var message_len: usize = 0;
var lock_user: [64]u8 = undefined;
var lock_len: usize = 0;
var locking = false;

var name_i: usize = 0;
var pass_i: usize = 0;
var ok_i: usize = 0;
var off_i: usize = 0;
var restart_i: usize = 0;

pub fn main(args_in: []const u8) u8 {
    const args = std.mem.trim(u8, args_in, " ");
    if (std.mem.startsWith(u8, args, "-u ")) return session(std.mem.trim(u8, args[3..], " "));
    zdos.setCtrlC(true);
    client = zwin.Client.connect() catch {
        zdos.print("LOGON: ZWIN isn't running\n");
        return 1;
    };
    defer client.disconnect();
    fonts = gdi.Fonts.init(a);
    if (std.mem.eql(u8, args, "-l")) {
        locking = true;
        lock_len = (client.getSession(&lock_user) catch &.{}).len;
        if (lock_len == 0) return 0;
        _ = ask();
        return 0;
    }
    logonLoop(std.mem.eql(u8, args, "-a"));
    return 0;
}

// THE SESSION (as the user): the shell, waited for

fn session(name: []const u8) u8 {
    users.load(&list) catch {};
    const u = list.find(name) orelse return 1;
    var home_buf: [300]u8 = undefined;
    const home = users.makeHome(u, &home_buf);
    users.setUserVars(u, null);
    zdos.setCwd(home) catch {};
    users.become(u, u.uid) catch return 1;
    var shell_buf: [300]u8 = undefined;
    const shell = guiShell(u, &shell_buf);
    return zdos.exec(shell, "") catch 1;
}

// The user's shell if a GUI program, else GUISHELL, else EXPLORER
fn guiShell(u: *const users.User, buf: []u8) []const u8 {
    if (u.shell.len > 0 and isGui(u.shell)) return u.shell;
    if (zdos.getVar("GUISHELL", buf)) |g| return g;
    return std.fmt.bufPrint(buf, "{c}:\\APPS\\EXPLORER.APP", .{uikit.bootDrive()}) catch "C:\\APPS\\EXPLORER.APP";
}

fn isGui(path: []const u8) bool {
    const f = zdos.open(path, .read) catch return false;
    defer f.close();
    var h: [16]u8 = undefined;
    if ((f.read(&h) catch 0) < 16) return false;
    const flags: zdos.ProgramFlags = @bitCast(std.mem.readInt(u32, h[12..16], .little));
    return flags.kind == .gui;
}

// THE LOGON, AGAIN AFTER EACH SESSION

fn logonLoop(auto: bool) void {
    // AUTOEXEC.CMD once, as LOGIN.APP:
    var spec_buf: [300]u8 = undefined;
    if (!auto) if (zdos.getVar("COMSPEC", &spec_buf)) |spec| {
        if (std.ascii.eqlIgnoreCase(std.fs.path.basenameWindows(spec), "COMMAND.APP")) _ = zdos.exec(spec, "-a") catch {};
    };
    var vars: users.Snapshot = .{};
    users.takeSnapshot(&vars);
    // LOGIN=false: the first one USER's (root unless SYSTEM.CFG says)
    var first_buf: [64]u8 = undefined;
    var first: ?[]const u8 = if (auto) zdos.getVar("USER", &first_buf) orelse "ROOT" else null;
    var self_buf: [300]u8 = undefined;
    const self = zdos.programPath(&self_buf);
    const look = client.look() catch return;
    const dpi = look.dpi;
    while (true) {
        users.restoreSnapshot(&vars);
        client.setLook(false, systemScale(dpi)) catch {};
        const name = first orelse ask() orelse return;
        first = null;
        var arg_buf: [80]u8 = undefined;
        const arg = std.fmt.bufPrint(&arg_buf, "-u {s}", .{name}) catch continue;
        client.setSession(name) catch {};
        const task = sys.taskSpawn(self, arg) catch continue;
        watch(task);
        client.setSession("") catch {};
    }
}

// Until the session's first task ends; then all it started end
// too (a session: the tasks started from it, followed while it runs)
fn watch(first: u32) void {
    var tree: std.AutoHashMapUnmanaged(u32, void) = .empty;
    defer tree.deinit(a);
    tree.put(a, first, {}) catch {};
    while (sys.taskEnded(first) == null) {
        collect(&tree);
        while (client.nextEvent()) |_| {}
        zdos.sleep(300);
    }
    collect(&tree);
    var it = tree.keyIterator();
    while (it.next()) |id| {
        if (id.* != first) sys.signalSend(id.*, zdos.Signal.kill) catch {};
    }
}

fn collect(tree: *std.AutoHashMapUnmanaged(u32, void)) void {
    var grew = true;
    while (grew) {
        grew = false;
        const tasks = sys.taskList() catch return;
        defer tasks.deinit();
        for (tasks.items) |t| {
            if (tree.contains(t.parent) and !tree.contains(t.id)) {
                tree.put(a, t.id, {}) catch return;
                grew = true;
            }
        }
    }
}

// SYSTEM.CFG's GUISCALE as it is now (an admin's Settings may have
// changed it since startup), else dflt; gdi.dpis' steps only
fn systemScale(dflt: u32) u32 {
    var pb: [40]u8 = undefined;
    const path = std.fmt.bufPrint(&pb, "{c}:\\CONF\\SYSTEM.CFG", .{uikit.bootDrive()}) catch return dflt;
    const f = zdos.open(path, .read) catch return dflt;
    defer f.close();
    var text: [8192]u8 = undefined;
    const n = f.read(&text) catch return dflt;
    var value: ?[]const u8 = null;
    var it = std.mem.tokenizeAny(u8, text[0..n], "\r\n");
    while (it.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, line[0..eq], " \t"), "GUISCALE")) value = std.mem.trim(u8, line[eq + 1 ..], " \t");
    }
    const v = std.fmt.parseFloat(f32, value orelse return dflt) catch return dflt;
    const want: u32 = @intFromFloat(@round(v * 96));
    for (gdi.dpis) |d| if (d == want) return d;
    return dflt;
}

// THE SCREEN: a card in the middle of the secure layer; the name of
// who logged on (lock: when the password was right)

fn ask() ?[]const u8 {
    const info = client.info() catch return null;
    ui = .{ .fonts = &fonts, .s = .{ .dpi = info.dpi }, .clipboard = &client };
    win = client.create("", 0, 0, info.width, info.height, zwin.Flag.popup | zwin.Flag.secure) catch return null;
    defer client.destroy(&win);
    layout();
    paint();
    _ = client.activate(&win) catch {};
    var last_blink = zdos.millis();
    while (true) {
        const e = (client.waitEvent(500) catch return null) orelse {
            if (zdos.millis() - last_blink >= 500) {
                ui.blink = !ui.blink;
                last_blink = zdos.millis();
                paint();
            }
            continue;
        };
        if (e.kind == zwin.EventKind.close) continue;
        if (e.kind == zwin.EventKind.settings) {
            ui.s = .{ .dpi = e.b };
            client.refresh(&win) catch {};
            layout();
            paint();
            continue;
        }
        switch (ui.event(e)) {
            .none, .activate, .header => continue,
            .redraw, .changed => {},
            .enter => if (check()) |n| return n,
            .escape => if (!locking) {
                ui.get(pass_i).set("");
            },
            .pressed => |i| {
                if (i == ok_i) {
                    if (check()) |n| return n;
                } else if (i == off_i) {
                    zdos.table().system.shutdown();
                } else if (i == restart_i) {
                    zdos.table().system.restart();
                }
            },
        }
        paint();
    }
}

var name_out: [64]u8 = undefined;

// The name, if its password is right
fn check() ?[]const u8 {
    users.load(&list) catch {};
    const name = if (locking) lock_user[0..lock_len] else std.mem.trim(u8, ui.get(name_i).value(), " ");
    if (name.len == 0) return null;
    const u = list.find(name);
    var ok = u != null;
    if (u) |user| if (user.password.len > 0) {
        ok = users.checkPassword(user.password, ui.get(pass_i).value());
    };
    ui.get(pass_i).set("");
    if (!ok) {
        zdos.sleep(800);
        setMessage(if (locking) "The password is wrong" else "The name or the password is wrong");
        return null;
    }
    message_len = 0;
    const n = @min(name.len, name_out.len);
    @memcpy(name_out[0..n], name[0..n]);
    return name_out[0..n];
}

fn setMessage(m: []const u8) void {
    message_len = @min(m.len, message.len);
    @memcpy(message[0..message_len], m[0..message_len]);
}

fn card() Rect {
    const s = ui.s;
    const w = s.px(360);
    const h = s.px(if (locking) 230 else 290);
    return Rect.xywh(@divFloor(win.surface.width - w, 2), @divFloor(win.surface.height - h, 2), w, h);
}

fn layout() void {
    ui.widgets.clearRetainingCapacity();
    const s = ui.s;
    const c = card();
    const x = c.left + s.px(32);
    const fw = c.width() - s.px(64);
    var y = c.top + s.px(if (locking) 88 else 72);
    if (!locking) {
        name_i = ui.add(.{ .kind = .field, .rect = Rect.xywh(x, y + s.px(20), fw, s.px(Theme.field_height)) });
        y += s.px(60);
    }
    pass_i = ui.add(.{ .kind = .field, .password = true, .rect = Rect.xywh(x, y + s.px(20), fw, s.px(Theme.field_height)) });
    y += s.px(64);
    var ok: uikit.Widget = .{ .kind = .button, .default = true, .rect = Rect.xywh(c.right - s.px(32 + 120), y, s.px(120), s.px(Theme.button_height)) };
    ok.set(if (locking) "Unlock" else "Log on");
    ok_i = ui.add(ok);
    var off: uikit.Widget = .{ .kind = .button, .visible = !locking, .rect = Rect.xywh(win.surface.width - s.px(16 + 110), win.surface.height - s.px(16 + Theme.button_height), s.px(110), s.px(Theme.button_height)) };
    off.set("Shut down");
    off_i = ui.add(off);
    var rs: uikit.Widget = .{ .kind = .button, .visible = !locking, .rect = Rect.xywh(win.surface.width - s.px(16 + 110 + 8 + 110), win.surface.height - s.px(16 + Theme.button_height), s.px(110), s.px(Theme.button_height)) };
    rs.set("Restart");
    restart_i = ui.add(rs);
    ui.setFocus(if (locking) pass_i else name_i);
}

fn paint() void {
    const t = ui.t;
    const s = ui.s;
    var cv = gdi.Canvas.init(&win.surface, null);
    cv.fill(win.surface.bounds(), t.background);
    const c = card();
    cv.fillRound(c, @floatFromInt(s.px(10)), t.panel);
    cv.frameRound(c, @floatFromInt(s.px(10)), @floatFromInt(s.line(1)), t.border);
    var host_buf: [64]u8 = undefined;
    const host = zdos.getVar("HOSTNAME", &host_buf) orelse "ZDOS";
    const big = ui.font(Theme.heading_size, 600) orelse return;
    const f = ui.ui() orelse return;
    const x = c.left + s.px(32);
    var title_buf: [96]u8 = undefined;
    const title = if (locking) std.fmt.bufPrint(&title_buf, "Locked: {s}", .{lock_user[0..lock_len]}) catch "Locked" else host;
    big.drawTop(&cv, x, c.top + s.px(24), title, t.text);
    if (!locking) f.drawTop(&cv, x, ui.get(name_i).rect.top - s.px(20), "Name", t.text_dim);
    f.drawTop(&cv, x, ui.get(pass_i).rect.top - s.px(20), "Password", t.text_dim);
    // the error under the button, across the card:
    if (message_len > 0) f.drawTop(&cv, x, ui.get(ok_i).rect.bottom + s.px(12), message[0..message_len], t.error_);
    // the card's widgets on its colour:
    for ([_]usize{ name_i, pass_i, ok_i }) |i| {
        if (i < ui.widgets.items.len) ui.get(i).ground = t.panel;
    }
    ui.draw(&cv);
    // the time, bottom left:
    const now = zdos.getTime();
    var tb: [32]u8 = undefined;
    const time = std.fmt.bufPrint(&tb, "{d:0>2}:{d:0>2}", .{ now.hour, now.minute }) catch "";
    const clock = ui.font(32, 300) orelse f;
    clock.draw(&cv, s.px(24), win.surface.height - s.px(24), time, t.text);
    client.present(&win, win.surface.bounds()) catch {};
}
