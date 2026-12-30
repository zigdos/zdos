// ZWIN [COMMAND;...]: the window server (docs/GUI.md)
const std = @import("std");
const zdos = @import("zdos/zdos.zig");
const gfx = @import("zdos/gfx.zig");
const display = @import("zdos/display.zig");
const system = @import("zdos/system.zig");
const gdi = @import("zdos/gdi/gdi.zig");
const zwin = @import("zdos/zwin.zig");
// UEFI's keys (the UEFI edition's ZWIN only):
const uefi = @import("edition").uefi;
const keys_uefi = if (uefi) @import("zwin/keys.zig") else struct {};

comptime {
    _ = zdos;
}

pub const zdos_file_version = [4]u8{ 0, 4, 2, 0 };
pub const zdos_optimize = .fast;

pub const zdos_program_flags = zdos.ProgramFlags{ .kind = .gui, .dpi = .aware };
// ZDOS 0.3's: ZWIN and what came with it
pub const zdos_api_version: u32 = 2;

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const frame = gdi.frame;
const a = zdos.allocator;

const Win = struct {
    id: u32,
    slot: usize,
    flags: u32,
    frame: Rect, // with border and title bar (popup: the client area)
    surface: gdi.Surface, // the client area's picture
    known: usize = 0, // the picture the client was last given
    retired: ?gdi.Surface = null, // that one, until it asks again
    title: [zwin.max_title]u8 = undefined,
    title_len: usize = 0,
    visible: bool = true,
    painted: bool = false, // its first picture came (Op.present)
    minimized: bool = false,
    maximized: bool = false,
    // Op.limits: the client area's least and most, in the
    // window's units (0: none)
    min_w: i32 = 0,
    min_h: i32 = 0,
    max_w: i32 = 0,
    max_h: i32 = 0,
    restore: Rect = .{}, // the frame before maximizing
    // full screen: no frame, the whole screen;
    // over the panel while active; windowed: the frame to go back to
    fullscreen: bool = false,
    windowed: Rect = .{},
    // Op.set_owner's: above its owner (the client's window), modal:
    // the owner's clicks and activation its
    owner: u32 = 0,
    modal: bool = false,
    // Op.shape's: the parts of the frame shown (screen pixels), from
    // its top left; null: all of it
    shape: ?[]Rect = null,
    // Op.layered's: zwin.Layer flags (0: opaque), alpha, color key
    layer_flags: u32 = 0,
    alpha: u8 = 255,
    key: u32 = 0,
    look: ?*const Theme = null, // Op.frame_look's, null: the theme
    // Op.picture: the client area is this texture; copied: the
    // surface has it too
    texture: u32 = 0,
    copied: bool = false,
    no_texture: bool = false, // the GPU failed: present only

    // A DPI-unaware window's picture is in 96 DPI pixels
    fn num(w: *const Win) i32 {
        return if (w.flags & zwin.Flag.unaware != 0 and s.dpi > 96) @intCast(s.dpi) else 96;
    }

    fn up(w: *const Win, v: i32) i32 {
        return @divFloor(v * w.num() + 95, 96);
    }

    fn down(w: *const Win, v: i32) i32 {
        return @divFloor(v * 96, w.num());
    }

    fn framed(w: *const Win) bool {
        return w.flags & zwin.Flag.popup == 0 and !w.fullscreen;
    }

    // Full screen: asked for, or a frameless window as big as the screen
    fn covers(w: *const Win) bool {
        if (w.fullscreen) return true;
        const f = zwin.Flag;
        if (w.flags & (f.popup | f.top | f.bottom | f.secure | f.no_panel) != f.popup) return false;
        return w.frame.left <= 0 and w.frame.top <= 0 and w.frame.right >= screen.width and w.frame.bottom >= screen.height;
    }

    // On the panel and in Alt+Tab
    fn listed(w: *const Win) bool {
        if (w.flags & (zwin.Flag.top | zwin.Flag.bottom | zwin.Flag.secure) != 0) return false;
        return w.framed() or w.covers();
    }

    fn shown(w: *const Win) bool {
        return w.visible and !w.minimized;
    }

    // What shows of what is below it: it covers nothing then
    fn seeThrough(w: *const Win) bool {
        return w.layer_flags != 0;
    }

    // Its shape's i-th rectangle on the screen
    fn shapeRect(w: *const Win, r: Rect) Rect {
        return r.offset(w.frame.left, w.frame.top).intersect(w.frame);
    }

    // Whether point x, y is of it: in its shape, not see-through there
    fn holds(w: *const Win, x: i32, y: i32) bool {
        if (w.shape) |rects| {
            for (rects) |r| {
                if (w.shapeRect(r).contains(x, y)) break;
            } else return false;
        }
        if (w.layer_flags & (zwin.Layer.pixel_alpha | zwin.Layer.color_key) == 0) return true;
        const cr = clientOf(w);
        if (!cr.contains(x, y)) return true;
        const sx = w.down(x - cr.left);
        const sy = w.down(y - cr.top);
        if (!w.surface.bounds().contains(sx, sy)) return true;
        const px_ = w.surface.row(sy)[@intCast(sx)];
        if (w.layer_flags & zwin.Layer.pixel_alpha != 0 and px_ >> 24 == 0) return false;
        if (w.layer_flags & zwin.Layer.color_key != 0 and px_ & 0xFFFFFF == w.key) return false;
        return true;
    }

    fn layer(w: *const Win) u2 {
        if (w.flags & zwin.Flag.secure != 0) return 3;
        if (w.flags & zwin.Flag.bottom != 0) return 0;
        if (w.flags & zwin.Flag.top != 0) return 2;
        if (w == active and w.covers()) return 2; // over the panel
        return 1;
    }
};

var wins: std.ArrayListUnmanaged(*Win) = .empty; // bottom first
var next_id: u32 = 1;
var clipboard: std.ArrayListUnmanaged(u8) = .empty; // its text
var shared: *zwin.Shared = undefined;
var owners: [zwin.max_clients]u32 = @splat(0); // as last seen
// presents answered after the screen is composed (the client
// draws on only then, not into what is being composed):
var presenting: [zwin.max_clients]bool = @splat(false);
var screen: gdi.Surface = undefined; // what is shown
var fonts: gdi.Fonts = undefined;
var s: gdi.Scale = .{};
var t: *const Theme = &gdi.dark;
var dirty: gdi.Region = undefined;
var remaining: gdi.Region = undefined;
var part: gdi.Region = undefined;
var active: ?*Win = null;
var px: i32 = 0; // the pointer
var py: i32 = 0;
// The pointer drawn over the composed screen, what it covers kept: a
// move puts that back and draws it anew, no window composed again
var pointer_at: ?Rect = null; // where it is drawn now
var behind: std.ArrayListUnmanaged(u32) = .empty; // what it covers there
var pointer_moved = false;
var flush: gdi.Region = undefined; // shown again, not composed
var buttons: u32 = 0;
var mods: u16 = 0; // held after the last key: the mouse's
var under: ?*Win = null; // whose client area the pointer is in
var hover: ?struct { win: *Win, kind: frame.Caption } = null;
var last_click: struct { win: ?*Win = null, at: u64 = 0 } = .{};
var subscribed: [zwin.max_clients]bool = @splat(false); // the shell's slots
// Each client's pointer over its client areas (Op.pointer's flags):
// 0 none (it draws its own), 1 the arrow, 2 ... resizing's, 8 its
// own picture (Op.pointer_image), 9 the arrow mirrored
var pointer_shape: [zwin.max_clients]u32 = @splat(1);
const Picture = struct { px: []u32, w: i32, h: i32, hot_x: i32, hot_y: i32 };
var pointer_picture: [zwin.max_clients]?Picture = @splat(null);
// Clients that asked for the mouse's own movement (Op.raw_input)
var raw_mouse: [zwin.max_clients]bool = @splat(false);
var held_mouse: [zwin.max_clients]bool = @splat(false); // pointer confined
var shell_dirty = false; // windows_changed to send
var logo_alone = false; // Win pressed, no other key since
var session_user: [64]u8 = undefined; // logged on (LOGON.APP)
var session_len: usize = 0;
var light = false;
// The turning disk while the first program or a session starts:
// until millis() reaches this, 0 none; the time it was last drawn for
var loading_until: u64 = 0;
var disk_time: u64 = 0;
// The programs of the command line that still run, and what is said
// without windows once none does
var started: [16]u32 = undefined;
var started_len: usize = 0;
var ended_text: [160]u8 = undefined;
var ended_len: usize = 0;
var held = false; // display's hold, while a secure window is shown
// Each slot's events last taken: a client with events waiting longer
// than 5 s doesn't answer
var taken: [zwin.max_clients]struct { tail: u32 = 0, at: u64 = 0 } = @splat(.{});
var stuck: [zwin.max_clients]bool = @splat(false);

const Drag = union(enum) {
    none,
    move: struct { win: *Win, dx: i32, dy: i32 },
    size: struct { win: *Win, edges: u4, start: Rect, x: i32, y: i32 },
    button: struct { win: *Win, kind: frame.Caption },
    client: *Win, // the mouse captured while a button is down
};
var drag: Drag = .none;

const edge_left = 1;
const edge_right = 2;
const edge_top = 4;
const edge_bottom = 8;

pub fn main(args: []const u8) u8 {
    run(args) catch |err| {
        zdos.printf("ZWIN: {s}\n", .{@errorName(err)});
        return 1;
    };
    return 0;
}

fn run(args: []const u8) !void {
    try display.claim();
    zdos.setCtrlC(true);
    s.dpi = scaleSetting();
    if (std.mem.trim(u8, args, " ").len > 0) userLook();
    const info = try gfx.screen();
    screen = try gdi.Surface.alloc(a, @intCast(info.width), @intCast(info.height));
    dirty = gdi.Region.init(a);
    remaining = gdi.Region.init(a);
    part = gdi.Region.init(a);
    flush = gdi.Region.init(a);
    fonts = gdi.Fonts.init(a);
    shared = try a.create(zwin.Shared);
    // its task: clients' waits end when it does:
    shared.* = .{ .server_task = system.taskId() };
    try gfx.beginRgb(info.width, info.height);
    defer gfx.end();
    try display.publish(shared);
    defer {
        @atomicStore(u32, &shared.alive, 0, .seq_cst);
        display.publish(null) catch {};
        endClients();
    }
    px = @divFloor(screen.width, 2);
    py = @divFloor(screen.height, 2);
    tellPointer();
    try dirty.add(screen.bounds());
    startLoading();
    compose();
    startPrograms(args);
    while (true) {
        const most: u32 = if (diskTurns()) gdi.disk.step_ms else 1000;
        const wait: u32 = if (uefi) keys_uefi.waitMs(most) else most;
        _ = gfx.waitInput(wait) catch {};
        watchClients();
        watchStarted();
        displayEvents();
        requests();
        if (!keys()) return;
        mouse();
        afterChanges();
        diskTick();
        compose();
        answerHeld();
    }
}

fn notResponding(w: *const Win) bool {
    return stuck[w.slot];
}

fn watchClients() void {
    const now = zdos.millis();
    for (&shared.slots, 0..) |*slot, i| {
        if (owners[i] == 0) continue;
        const tail = @atomicLoad(u32, &slot.ev_tail, .acquire);
        const head = @atomicLoad(u32, &slot.ev_head, .acquire);
        if (tail != taken[i].tail or tail == head) taken[i] = .{ .tail = tail, .at = now };
        const is_stuck = now - taken[i].at > 5000;
        if (is_stuck == stuck[i]) continue;
        stuck[i] = is_stuck;
        for (wins.items) |w| {
            if (w.slot == i) damage(w.frame);
        }
    }
}

// ZWIN ends: its clients end with it (their windows are gone)
fn endClients() void {
    for (&shared.slots, 0..) |*slot, i| {
        if (owners[i] != 0 and slot.task != 0) system.signalSend(slot.task, zdos.Signal.hup) catch {};
    }
}

fn afterChanges() void {
    const hold = secureShown() != null;
    if (hold != held) {
        held = hold;
        display.setHold(hold);
    }
    if (!shell_dirty) return;
    shell_dirty = false;
    for (&shared.slots, 0..) |*slot, i| {
        if (subscribed[i] and owners[i] != 0) zwin.post(slot, .{ .kind = zwin.EventKind.windows_changed });
    }
}

// The secure window on top (logon, lock), if one is shown
fn secureShown() ?*Win {
    var i = wins.items.len;
    while (i > 0) {
        i -= 1;
        const w = wins.items[i];
        if (w.layer() == 3 and w.shown()) return w;
    }
    return null;
}

fn bootDrive() u8 {
    var buf: [300]u8 = undefined;
    const spec = zdos.getVar("COMSPEC", &buf) orelse return 'C';
    return if (spec.len > 1 and spec[1] == ':') spec[0] else 'C';
}

fn lockScreen() void {
    if (session_len == 0 or secureShown() != null) return;
    var buf: [40]u8 = undefined;
    const path = std.fmt.bufPrint(&buf, "{c}:\\SYSTEM\\LOGON.APP", .{bootDrive()}) catch return;
    _ = system.taskSpawn(path, "-l") catch {};
}

// GUISCALE=1.25: 120 DPI; the steps of gdi.dpis only
fn scaleSetting() u32 {
    var buf: [16]u8 = undefined;
    const v = zdos.getVar("GUISCALE", &buf) orelse return 96;
    return dpiOf(v) orelse 96;
}

fn dpiOf(v: []const u8) ?u32 {
    const f = std.fmt.parseFloat(f32, v) catch return null;
    for (gdi.dpis) |d| {
        if (@round(f * 96) == @as(f32, @floatFromInt(d))) return d;
    }
    return null;
}

// Programs without EXPLORER: the user's theme and scale, from the
// [options] of EXPLORER.CFG
fn userLook() void {
    var home_buf: [300]u8 = undefined;
    var path_buf: [320]u8 = undefined;
    const home = std.mem.trimRight(u8, zdos.getVar("HOME", &home_buf) orelse return, "\\");
    const path = std.fmt.bufPrint(&path_buf, "{s}\\EXPLORER.CFG", .{home}) catch return;
    const f = zdos.open(path, .read) catch return;
    defer f.close();
    var text: [8192]u8 = undefined;
    const n = f.read(&text) catch return;
    var in_options = false;
    var lines = std.mem.tokenizeAny(u8, text[0..n], "\r\n");
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (line.len > 0 and line[0] == '[') in_options = std.ascii.eqlIgnoreCase(line, "[options]");
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        if (!in_options) continue;
        const key = std.mem.trim(u8, line[0..eq], " ");
        const val = std.mem.trim(u8, line[eq + 1 ..], " ");
        if (std.ascii.eqlIgnoreCase(key, "scale")) s.dpi = dpiOf(val) orelse s.dpi;
        if (std.ascii.eqlIgnoreCase(key, "theme")) light = std.ascii.eqlIgnoreCase(val, "light");
    }
    if (light) t = &gdi.light;
}

fn startPrograms(args: []const u8) void {
    var buf: [300]u8 = undefined;
    var dflt: [64]u8 = undefined;
    const login = if (zdos.getVar("LOGIN", &buf)) |v| std.ascii.eqlIgnoreCase(v, "true") else false;
    if (std.mem.trim(u8, args, " ").len == 0) {
        // every desktop a session (Lock, Log off):
        const logon = std.fmt.bufPrint(&dflt, "{c}:\\SYSTEM\\LOGON.APP", .{bootDrive()}) catch return;
        if (system.taskSpawn(logon, if (login) "" else "-a")) |_| return else |err| {
            zdos.printf("ZWIN: {s}: {s}\n", .{ logon, zdos.message(err) });
        }
    }
    const list = if (std.mem.trim(u8, args, " ").len > 0)
        args
    else
        zdos.getVar("GUISHELL", &buf) orelse (std.fmt.bufPrint(&dflt, "{c}:\\APPS\\EXPLORER.APP", .{bootDrive()}) catch return);
    var it = std.mem.splitScalar(u8, list, ';');
    while (it.next()) |cmd_| {
        const cmd = std.mem.trim(u8, cmd_, " ");
        if (cmd.len == 0) continue;
        const sp = std.mem.indexOfScalar(u8, cmd, ' ') orelse cmd.len;
        const id = system.taskSpawn(cmd[0..sp], std.mem.trim(u8, cmd[sp..], " ")) catch |err| {
            zdos.printf("ZWIN: {s}: {s}\n", .{ cmd[0..sp], zdos.message(err) });
            sayEnded("{s}: {s}", .{ cmd[0..sp], zdos.message(err) });
            continue;
        };
        if (started_len < started.len) {
            started[started_len] = id;
            started_len += 1;
        }
    }
    if (started_len == 0) stopLoading();
}

// The programs that ended leave the list; with the last one there
// is nothing to wait for
fn watchStarted() void {
    if (started_len == 0) return;
    var i: usize = 0;
    while (i < started_len) {
        const code = system.taskEnded(started[i]) orelse {
            i += 1;
            continue;
        };
        _ = system.taskWait(started[i]) catch {};
        started_len -= 1;
        started[i] = started[started_len];
        if (code != 0) sayEnded("The program ended with code {d}", .{code});
    }
    if (started_len > 0) return;
    if (ended_len == 0) sayEnded("The program has ended", .{});
    stopLoading();
}

fn sayEnded(comptime text: []const u8, args: anytype) void {
    ended_len = (std.fmt.bufPrint(&ended_text, text, args) catch return).len;
    damage(hintRect());
}

// GEOMETRY

fn clientOf(w: *const Win) Rect {
    if (!w.framed()) return w.frame;
    const b = frame.border(s);
    return .{ .left = w.frame.left + b, .top = w.frame.top + b + frame.titleHeight(s), .right = w.frame.right - b, .bottom = w.frame.bottom - b };
}

fn frameFor(client: Rect, flags: u32) Rect {
    if (flags & zwin.Flag.popup != 0) return client;
    const b = frame.border(s);
    return .{ .left = client.left - b, .top = client.top - b - frame.titleHeight(s), .right = client.right + b, .bottom = client.bottom + b };
}

fn barOf(w: *const Win) Rect {
    const b = frame.border(s);
    return Rect.xywh(w.frame.left + b, w.frame.top + b, w.frame.width() - 2 * b, frame.titleHeight(s));
}

// The screen less the top windows along its top or bottom edge
// (the panel)
fn workArea() Rect {
    var r = screen.bounds();
    for (wins.items) |w| {
        if (w.layer() != 2 or w.covers() or !w.shown() or w.frame.width() < @divFloor(screen.width, 2)) continue;
        if (w.frame.top <= 0) r.top = @max(r.top, w.frame.bottom);
        if (w.frame.bottom >= screen.height) r.bottom = @min(r.bottom, w.frame.top);
    }
    return r;
}

fn find(id: u32) ?*Win {
    for (wins.items) |w| {
        if (w.id == id) return w;
    }
    return null;
}

fn indexOf(w: *const Win) usize {
    for (wins.items, 0..) |x, i| {
        if (x == w) return i;
    }
    unreachable;
}

fn damage(r: Rect) void {
    dirty.add(r.intersect(screen.bounds())) catch {
        dirty.set(screen.bounds()) catch {};
    };
}

// THE SCREEN: dirty parts composed from the top window down, the
// pointer over them, only they shown

fn compose() void {
    if (dirty.isEmpty() and !pointer_moved) return;
    pointer_moved = false;
    // the pointer off (the screen as composed), the changes, back on:
    liftPointer();
    // what is under it must be in memory:
    if (!pointerHidden()) for (wins.items) |w| if (w.texture != 0) {
        damage(pointerRect().intersect(clientOf(w)));
    };
    composeDirty();
    dropPointer();
    for (flush.items()) |r| dirty.add(r) catch {};
    flush.clear();
    for (direct.items) |d| dirty.subtract(d.rect) catch {};
    waitUnseen();
    for (dirty.items()) |r| upload(r);
    dirty.clear();
    showDirect();
}

// Large changes between two pictures of the display
fn waitUnseen() void {
    var top = screen.height;
    var bottom: i32 = 0;
    for (dirty.items()) |r| {
        top = @min(top, r.top);
        bottom = @max(bottom, r.bottom);
    }
    for (direct.items) |d| {
        top = @min(top, d.rect.top);
        bottom = @max(bottom, d.rect.bottom);
    }
    if (bottom - top < @divFloor(screen.height, 12)) return;
    if (direct.items.len > 0) if (gpuTable()) |g| {
        if (g.features & system.gpu.Feature.beam != 0) _ = g.finish(g.ctx);
    };
    system.waitUnseen(top, bottom);
}

fn upload(r: Rect) void {
    gfx.drawRgbRect(screen.slice(), @intCast(r.left), @intCast(r.top), @intCast(r.width()), @intCast(r.height()));
}

// PICTURES ON THE GPU (Op.picture): the GPU copies them to the screen.
// Parts with something drawn over them are read back and composed.

const Direct = struct { win: *Win, rect: Rect };
var direct: std.ArrayListUnmanaged(Direct) = .empty; // of this compose

fn gpuTable() ?*const system.gpu.Gpu {
    const g = zdos.table().gpu;
    if (g.count() == 0) return null;
    const table = g.get(0) orelse return null;
    return if (table.present != null and table.features & system.gpu.Feature.present != 0) table else null;
}

fn setTexture(w: *Win, texture: u32, width: i32, height: i32) bool {
    if (w.no_texture or w.num() != 96 or texture == 0 or gpuTable() == null) return false;
    if (width != w.surface.width or height != w.surface.height) return false;
    w.texture = texture;
    w.copied = false;
    return true;
}

// Part r of the picture, in client coordinates, into the surface
fn readTexture(w: *Win, r_: Rect) bool {
    const r = r_.intersect(w.surface.bounds());
    if (r.isEmpty() or w.copied) return true;
    const g = gpuTable() orelse return false;
    const to = w.surface.row(r.top) + @as(usize, @intCast(r.left));
    return g.texture_read(g.ctx, w.texture, &.{ .x = @intCast(r.left), .y = @intCast(r.top), .w = @intCast(r.width()), .h = @intCast(r.height()) }, @ptrCast(to), @as(usize, @intCast(w.surface.stride)) * 4);
}

// The whole picture into the surface
fn copyTexture(w: *Win) void {
    if (w.texture == 0 or w.copied) return;
    w.copied = readTexture(w, w.surface.bounds());
    if (!w.copied) failTexture(w);
}

fn failTexture(w: *Win) void {
    w.texture = 0;
    w.no_texture = true;
}

// The client drew r of the surface: the rest is read back first
fn leaveTexture(w: *Win, r: Rect) void {
    if (w.texture == 0) return;
    var rest: [4]Rect = undefined;
    for (gdi.cut(w.surface.bounds(), r, &rest)) |q| _ = readTexture(w, q);
    w.texture = 0;
    damage(clientOf(w));
}

fn blendedOver(w: *const Win) bool {
    for (wins.items[indexOf(w) + 1 ..]) |x| {
        if (x.shown() and x.seeThrough() and x.frame.overlaps(clientOf(w))) return true;
    }
    return false;
}

// Clipped parts of the client area left to the GPU, all but those
// under the pointer; false: draw everything from the surface
fn leaveDirect(w: *Win, c: *gdi.Canvas) bool {
    if (w.texture == 0) return false;
    if (switching or loading_until != 0 or notResponding(w) or w.seeThrough() or blendedOver(w)) {
        copyTexture(w);
        return false;
    }
    const cr = clientOf(w);
    const at = if (pointerHidden()) Rect{} else pointerRect();
    var under_it = gdi.Region.init(a);
    defer under_it.deinit();
    for (c.clips()) |clip| {
        const r = clip.intersect(cr);
        if (r.isEmpty()) continue;
        under_it.add(r.intersect(at)) catch {};
        var rest: [4]Rect = undefined;
        for (gdi.cut(r, at, &rest)) |q| direct.append(a, .{ .win = w, .rect = q }) catch {};
    }
    for (under_it.items()) |r| {
        if (!readTexture(w, r.offset(-cr.left, -cr.top))) failTexture(w);
    }
    var pc = gdi.Canvas.init(&screen, &under_it);
    pc.copy(&w.surface, 0, 0, cr);
    return true;
}

fn showDirect() void {
    defer direct.clearRetainingCapacity();
    for (direct.items) |d| {
        const w = d.win;
        const cr = clientOf(w);
        const from: system.gpu.Rect = .{ .x = d.rect.left - cr.left, .y = d.rect.top - cr.top, .w = d.rect.width(), .h = d.rect.height() };
        if (w.texture != 0 and zdos.table().gpu.show(0, w.texture, &from, d.rect.left, d.rect.top)) continue;
        copyTexture(w);
        failTexture(w);
        screen.copy(&w.surface, from.x, from.y, d.rect, screen.bounds());
        upload(d.rect);
    }
}

// THE TURNING DISK: over the empty desktop until a window other than
// the panel is drawn, and over windows not responding

const loading_most = 120_000; // if no window comes

fn startLoading() void {
    loading_until = zdos.millis() + loading_most;
    damage(diskIn(screen.bounds()));
}

fn stopLoading() void {
    loading_until = 0;
    damage(diskIn(screen.bounds()));
    damage(hintRect());
}

// In the middle of r; empty if r is too small
fn diskIn(r: Rect) Rect {
    const n = @min(s.px(56), @divFloor(@min(r.width(), r.height()), 2));
    if (n < 12) return .{};
    return Rect.xywh(r.left + @divFloor(r.width() - n, 2), r.top + @divFloor(r.height() - n, 2), n, n);
}

fn diskTurns() bool {
    if (loading_until != 0) return true;
    for (wins.items) |w| if (w.shown() and notResponding(w)) return true;
    return false;
}

fn diskTick() void {
    const now = zdos.millis();
    if (loading_until != 0) {
        const done = now >= loading_until or for (wins.items) |w| {
            if (w.painted and w.shown() and (w.layer() != 2 or w.covers())) break true;
        } else false;
        if (done) stopLoading();
    }
    if (now - disk_time < gdi.disk.step_ms) return;
    disk_time = now;
    if (loading_until != 0) damage(diskIn(screen.bounds()));
    for (wins.items) |w| if (w.shown() and notResponding(w)) damage(diskIn(clientOf(w)));
}

fn drawDisk(r: Rect, clips: []const Rect) void {
    for (clips) |c| gdi.disk.draw(&screen, diskIn(r), t, disk_time, c);
}

// What changed, composed from the windows (the pointer off): each
// window's part found from the top down (what is left of it in its
// shape, see-through windows covering nothing), then drawn from the
// bottom up, so a see-through one blends over what is below it
const Part = struct { win: *Win, region: gdi.Region };
var parts: std.ArrayListUnmanaged(Part) = .empty;

fn composeDirty() void {
    if (dirty.isEmpty()) return;
    dirty.intersect(screen.bounds());
    remaining.copyFrom(&dirty) catch return;
    defer {
        for (parts.items) |*p| p.region.deinit();
        parts.clearRetainingCapacity();
    }
    var i = wins.items.len;
    while (i > 0) {
        i -= 1;
        const w = wins.items[i];
        if (!w.shown()) continue;
        var r = gdi.Region.init(a);
        if (w.shape) |rects| {
            for (rects) |sr| {
                part.copyFrom(&remaining) catch return;
                part.intersect(w.shapeRect(sr));
                r.addRegion(&part) catch {};
            }
        } else {
            r.copyFrom(&remaining) catch return;
            r.intersect(w.frame);
        }
        if (r.isEmpty()) {
            r.deinit();
            continue;
        }
        parts.append(a, .{ .win = w, .region = r }) catch {
            r.deinit();
            return;
        };
        if (w.seeThrough()) continue;
        if (w.shape) |rects| {
            for (rects) |sr| remaining.subtract(w.shapeRect(sr)) catch {};
        } else remaining.subtract(w.frame) catch {};
    }
    var c = gdi.Canvas.init(&screen, &remaining);
    c.fill(screen.bounds(), t.background);
    if (hintShown()) drawHint(&c);
    var k = parts.items.len;
    while (k > 0) {
        k -= 1;
        const p = &parts.items[k];
        var pc = gdi.Canvas.init(&screen, &p.region);
        drawWindow(p.win, &pc);
        if (p.win.seeThrough()) blendClient(p.win, &p.region);
    }
    if (loading_until != 0) drawDisk(screen.bounds(), dirty.items());
    if (switching) {
        var sc = gdi.Canvas.init(&screen, &dirty);
        drawSwitcher(&sc);
    }
}

// A see-through window's client area over what is below it: its
// pixels' alpha (premultiplied), the window's alpha, the color key
fn blendClient(w: *Win, region: *const gdi.Region) void {
    const cr = clientOf(w);
    const pixel = w.layer_flags & zwin.Layer.pixel_alpha != 0;
    const keyed = w.layer_flags & zwin.Layer.color_key != 0;
    const whole: u32 = if (w.layer_flags & zwin.Layer.alpha != 0) w.alpha else 255;
    for (region.items()) |r0| {
        const r = r0.intersect(cr);
        if (r.isEmpty()) continue;
        var y = r.top;
        while (y < r.bottom) : (y += 1) {
            const sy = w.down(y - cr.top);
            if (sy < 0 or sy >= w.surface.height) continue;
            const from = w.surface.row(sy);
            const to = screen.row(y);
            var x = r.left;
            while (x < r.right) : (x += 1) {
                const sx = w.down(x - cr.left);
                if (sx < 0 or sx >= w.surface.width) continue;
                const src = from[@intCast(sx)];
                const d = &to[@intCast(x)];
                // the key's pixels left out (what is below stays):
                if (keyed and src & 0xFFFFFF == w.key) continue;
                d.* = if (pixel) over(d.*, src, whole) else gdi.mix(d.*, src & 0xFFFFFF, @intCast(whole));
            }
        }
    }
}

// Premultiplied src (0xAARRGGBB) over d, all of it scaled by k/255
fn over(d: u32, src: u32, k: u32) u32 {
    const sa = (src >> 24) * k / 255;
    var out: u32 = 0;
    var shift: u5 = 0;
    while (shift < 24) : (shift += 8) {
        const sc = ((src >> shift) & 0xFF) * k / 255;
        const dc = (d >> shift) & 0xFF;
        out |= @as(u32, @min(255, sc + dc * (255 - sa) / 255)) << shift;
    }
    return out;
}

// What the pointer covers put back
fn liftPointer() void {
    const r = pointer_at orelse return;
    pointer_at = null;
    const w: usize = @intCast(r.width());
    for (0..@intCast(r.height())) |k| {
        const left: usize = @intCast(r.left);
        @memcpy(screen.row(r.top + @as(i32, @intCast(k)))[left .. left + w], behind.items[k * w ..][0..w]);
    }
    flush.add(r) catch {};
}

// The pointer drawn where it is now, what it covers kept first
fn dropPointer() void {
    if (pointerHidden()) return;
    const r = pointerRect().intersect(screen.bounds());
    if (r.isEmpty()) return;
    const w: usize = @intCast(r.width());
    const h: usize = @intCast(r.height());
    behind.resize(a, w * h) catch return;
    for (0..h) |k| {
        const left: usize = @intCast(r.left);
        @memcpy(behind.items[k * w ..][0..w], screen.row(r.top + @as(i32, @intCast(k)))[left .. left + w]);
    }
    drawPointer();
    pointer_at = r;
    flush.add(r) catch {};
}

fn drawWindow(w: *Win, c: *gdi.Canvas) void {
    const th = w.look orelse t;
    if (w.framed()) {
        var look = lookOf(w);
        if (hover) |h| if (h.win == w) {
            look.hover = h.kind;
            look.pressed = drag == .button and drag.button.win == w and drag.button.kind == h.kind;
        };
        var tb: [zwin.max_title + 20]u8 = undefined;
        const title = if (notResponding(w)) std.fmt.bufPrint(&tb, "{s} (not responding)", .{w.title[0..w.title_len]}) catch w.title[0..w.title_len] else w.title[0..w.title_len];
        frame.draw(c, s, th, &fonts, w.frame, title, look);
    }
    const cr = clientOf(w);
    // a see-through one's picture is blended after (blendClient):
    if (w.seeThrough() or leaveDirect(w, c)) return;
    if (w.num() != 96) {
        c.stretch(&w.surface, w.surface.bounds(), Rect.xywh(cr.left, cr.top, w.up(w.surface.width), w.up(w.surface.height)));
    } else c.copy(&w.surface, 0, 0, cr);
    if (notResponding(w)) c.blend(cr, th.background, 110);
    if (notResponding(w)) drawDisk(cr, c.clips());
    // a picture smaller than the area (being resized):
    if (w.up(w.surface.width) < cr.width()) c.fill(.{ .left = cr.left + w.up(w.surface.width), .top = cr.top, .right = cr.right, .bottom = cr.bottom }, th.background);
    if (w.up(w.surface.height) < cr.height()) c.fill(.{ .left = cr.left, .top = cr.top + w.up(w.surface.height), .right = cr.right, .bottom = cr.bottom }, th.background);
}

// Two lines on the empty screen, above the pointer in its middle,
// once the programs of the command line have ended
fn hintShown() bool {
    return wins.items.len == 0 and loading_until == 0 and started_len == 0 and ended_len > 0;
}

fn hintRect() Rect {
    const middle = @divFloor(screen.height, 2);
    return .{ .top = middle - s.px(80), .right = screen.width, .bottom = middle - s.px(16) };
}

fn drawHint(c: *gdi.Canvas) void {
    const f = fonts.get(.{ .size = Theme.text_size, .weight = t.text_weight }, s.dpi) catch return;
    const r = hintRect();
    for ([_][]const u8{ ended_text[0..ended_len], "Ctrl+Alt+End closes ZWIN" }, 0..) |line, i| {
        const x = @max(0, @divFloor(screen.width - f.measure(line), 2));
        f.draw(c, x, r.top + f.ascent + @as(i32, @intCast(i)) * s.px(28), line, if (i == 0) t.text else t.text_dim);
    }
}

fn lookOf(w: *const Win) frame.Look {
    return .{
        .active = w == active,
        .maximized = w.maximized,
        .minimize = w.flags & zwin.Flag.no_minimize == 0,
        .maximize = w.flags & zwin.Flag.no_maximize == 0,
    };
}

// The pointer's images for the scale and screen (gfx.pointerSize)
fn pointerLook() gfx.PointerLook {
    return gfx.pointerSize(s.dpi, screen.height);
}

// The arrow's side in pixels (Op.info's)
fn pointerHeight() i32 {
    const l = pointerLook();
    return @as(i32, @intCast(gfx.arrowOf(l.size).len)) * l.k;
}

// A drag's badge: under the arrow's middle, right of its tail
fn badgeAt() [2]i32 {
    const n = pointerHeight();
    return .{ px + @divFloor(n * 7, 16), py + @divFloor(n * 10, 16) };
}

// Room for every shape: the arrow below right of the point (a
// drag's badge under it) or mirrored below left, the resizing ones
// around it (so a change of shape needs no more)
fn pointerRect() Rect {
    const l = pointerLook();
    const half: i32 = @intCast(gfx.resizeSide(l.size) / 2 + 1);
    const n = pointerHeight();
    const b = badgeAt();
    const r: Rect = .{ .left = @min(px - half * l.k, px - n), .top = py - half * l.k, .right = @max(px + n, b[0] + 17 * l.k), .bottom = @max(py + n, b[1] + 17 * l.k) };
    // a program's picture may be bigger, its point anywhere:
    const p = clientPicture() orelse return r;
    const pr = Rect.xywh(px - p.hot_x, py - p.hot_y, p.w, p.h);
    return .{ .left = @min(r.left, pr.left), .top = @min(r.top, pr.top), .right = @max(r.right, pr.right), .bottom = @max(r.bottom, pr.bottom) };
}

// The shape a client asked for over its client areas (Op.pointer)
fn clientShape(w: *const Win) ?gfx.ResizeShape {
    return switch (pointer_shape[w.slot]) {
        2 => .horizontal,
        3 => .vertical,
        4 => .diagonal,
        5 => .antidiagonal,
        else => null,
    };
}

// Resizing's shape while a frame is sized or over its edge
fn resizeShape() ?gfx.ResizeShape {
    if (switching or dnd != null) return null;
    const edges: u4 = switch (drag) {
        .size => |d| d.edges,
        .client => |w| return clientShape(w),
        .none => switch (hitTest(px, py)) {
            .edge => |e| e.edges,
            .client => |w| return clientShape(w),
            else => return null,
        },
        else => return null,
    };
    const h = edges & (edge_left | edge_right);
    const v = edges & (edge_top | edge_bottom);
    if (h == 0) return .vertical;
    if (v == 0) return .horizontal;
    return if ((h == edge_left) == (v == edge_top)) .diagonal else .antidiagonal;
}

// The hand or I-beam a client asked for over its client area
fn clientArt(l: gfx.PointerLook) ?gfx.Art {
    if (switching or dnd != null) return null;
    const w = switch (drag) {
        .client => |w| w,
        .none => switch (hitTest(px, py)) {
            .client => |w| w,
            else => return null,
        },
        else => return null,
    };
    return switch (pointer_shape[w.slot]) {
        6 => gfx.handOf(l.size),
        7 => gfx.ibeamOf(l.size),
        else => null,
    };
}

// The picture a client gave for its client areas, while over one
fn clientPicture() ?*const Picture {
    if (switching or dnd != null) return null;
    const w = switch (drag) {
        .client => |w| w,
        .none => switch (hitTest(px, py)) {
            .client => |w| w,
            else => return null,
        },
        else => return null,
    };
    if (pointer_shape[w.slot] != 8) return null;
    return if (pointer_picture[w.slot]) |*p| p else null;
}

// Over a client area whose client asked for the mirrored arrow
fn arrowMirrored() bool {
    if (switching or dnd != null) return false;
    const w = switch (drag) {
        .client => |w| w,
        .none => switch (hitTest(px, py)) {
            .client => |w| w,
            else => return false,
        },
        else => return false,
    };
    return pointer_shape[w.slot] == 9;
}

fn dropPicture(i: usize) void {
    if (pointer_picture[i]) |p| a.free(p.px);
    pointer_picture[i] = null;
}

// Over a client area of a client that draws its own, while no
// frame is dragged and the switcher is closed
fn pointerHidden() bool {
    if (switching or dnd != null) return false;
    return switch (drag) {
        .client => |w| pointer_shape[w.slot] == 0,
        .none => switch (hitTest(px, py)) {
            .client => |w| pointer_shape[w.slot] == 0,
            else => false,
        },
        else => false,
    };
}

fn drawPointer() void {
    const l = pointerLook();
    const k = l.k;
    // a program's picture, blended by its alpha:
    if (clientPicture()) |p| {
        for (0..@intCast(p.h)) |dy| for (0..@intCast(p.w)) |dx| {
            const c = p.px[dy * @as(usize, @intCast(p.w)) + dx];
            const x = px + @as(i32, @intCast(dx)) - p.hot_x;
            const y = py + @as(i32, @intCast(dy)) - p.hot_y;
            screen.blend(Rect.xywh(x, y, 1, 1), c & 0xFFFFFF, @intCast(c >> 24), screen.bounds());
        };
        return;
    }
    if (clientArt(l)) |art| {
        for (art.rows, 0..) |row, dy| for (row, 0..) |ch, dx| {
            pointerDot(ch, px + (@as(i32, @intCast(dx)) - art.x) * k, py + (@as(i32, @intCast(dy)) - art.y) * k, k);
        };
        return;
    }
    if (resizeShape()) |shape| {
        const n = gfx.resizeSide(l.size);
        const half: i32 = @intCast(n / 2);
        for (0..n) |dy| for (0..n) |dx| {
            pointerDot(gfx.resizeAt(l.size, shape, dx, dy), px + (@as(i32, @intCast(dx)) - half) * k, py + (@as(i32, @intCast(dy)) - half) * k, k);
        };
        return;
    }
    const step: i32 = if (arrowMirrored()) -k else k;
    for (gfx.arrowOf(l.size), 0..) |row, dy| {
        for (row, 0..) |ch, dx| pointerDot(ch, px + @as(i32, @intCast(dx)) * step, py + @as(i32, @intCast(dy)) * k, k);
    }
    if (dnd) |d| drawBadge(d.effect, k);
}

fn pointerDot(ch: u8, x: i32, y: i32, k: i32) void {
    if (ch == ' ') return;
    const col: u32 = switch (ch) {
        '#' => 0x000000,
        '+' => 0x808080,
        else => 0xFFFFFF,
    };
    screen.fill(Rect.xywh(x, y, k, k), col, screen.bounds());
}

// WINDOWS

fn slotOf(w: *const Win) *zwin.Slot {
    return &shared.slots[w.slot];
}

fn send(w: *const Win, e: zwin.Event) void {
    var ev = e;
    ev.window = w.id;
    zwin.post(slotOf(w), ev);
}

// Raised in its layer, active; the one before told
fn activate(w_: ?*Win) void {
    var w = w_;
    // while a secure window is shown, it stays the active one:
    if (secureShown()) |sw| if (w != sw) {
        if (w) |x| if (x.layer() != 3) {
            w = sw;
        };
    };
    // a window with a modal one of its own shown, that one:
    if (w) |x| if (modalOf(x)) |m| {
        w = m;
    };
    if (w != active) shell_dirty = true;
    if (w == active) {
        if (w) |x| raise(x);
        return;
    }
    const was = active;
    if (active) |old| {
        send(old, .{ .kind = zwin.EventKind.activate, .a = 0 });
        damage(old.frame);
    }
    active = w;
    // a full-screen one no longer active: back among the others:
    if (was) |old| if (old.covers()) raise(old);
    if (w) |x| {
        x.minimized = false;
        raise(x);
        send(x, .{ .kind = zwin.EventKind.activate, .a = 1 });
        damage(x.frame);
    }
}

fn raise(w: *Win) void {
    const i = indexOf(w);
    _ = wins.orderedRemove(i);
    var at = wins.items.len;
    while (at > 0 and wins.items[at - 1].layer() > w.layer()) at -= 1;
    wins.insert(a, at, w) catch {};
    if (at != i) damage(w.frame);
    // the windows it owns, above it again:
    var owned: [16]*Win = undefined;
    var n: usize = 0;
    for (wins.items) |o| if (o != w and o.owner == w.id and o.slot == w.slot and n < owned.len) {
        owned[n] = o;
        n += 1;
    };
    for (owned[0..n]) |o| raise(o);
}

// The modal window w owns (or one of those owns), shown
fn modalOf(w: *const Win) ?*Win {
    for (wins.items) |o| if (o != w and o.owner == w.id and o.slot == w.slot and o.modal and o.shown()) {
        return modalOf(o) orelse o;
    };
    return null;
}

// Owner o for w (the client's), unless that makes a loop
fn setOwner(w: *Win, o: u32, modal: bool) bool {
    var id = o;
    var depth: usize = 0;
    while (id != 0) : (depth += 1) {
        if (id == w.id or depth > 16) return false;
        const up = find(id) orelse return false;
        if (up.slot != w.slot) return false;
        id = up.owner;
    }
    w.owner = o;
    w.modal = modal and o != 0;
    if (o != 0) if (find(o)) |ow| raise(ow);
    return true;
}

// The top normal window shown, for activating after another goes
fn topWindow(skip: ?*Win) ?*Win {
    var i = wins.items.len;
    while (i > 0) {
        i -= 1;
        const w = wins.items[i];
        if (w != skip and w.shown() and w.layer() == 1) return w;
    }
    // none: the desktop (bottom), so keys still go somewhere:
    for (wins.items) |w| {
        if (w != skip and w.shown() and w.layer() == 0) return w;
    }
    return null;
}

fn newSurface(w: i32, h: i32) !gdi.Surface {
    var sf = try gdi.Surface.alloc(a, @max(w, 1), @max(h, 1));
    @memset(sf.slice(), t.background);
    return sf;
}

// To a new frame; a new place gets a moved event, a new size a
// new picture (the old content kept) and a size event
fn setFrame(w: *Win, f: Rect) void {
    const was = clientOf(w);
    damage(w.frame);
    w.frame = f;
    damage(w.frame);
    const cr = clientOf(w);
    if (cr.left != was.left or cr.top != was.top) send(w, .{ .kind = zwin.EventKind.moved, .x = cr.left, .y = cr.top });
    const nw = w.down(cr.width());
    const nh = w.down(cr.height());
    if (nw == w.surface.width and nh == w.surface.height) return;
    var next = newSurface(nw, nh) catch return;
    copyTexture(w);
    w.texture = 0;
    next.copy(&w.surface, 0, 0, w.surface.bounds(), next.bounds());
    retire(w);
    w.surface = next;
    send(w, .{ .kind = zwin.EventKind.size, .x = nw, .y = nh, .a = @intFromBool(w.maximized) });
}

// The picture goes; the one the client knows only once it asks again
fn retire(w: *Win) void {
    if (@intFromPtr(w.surface.pixels) == w.known and w.retired == null) {
        w.retired = w.surface;
    } else w.surface.free(a);
}

fn given(w: *Win) void {
    if (w.retired) |*r| {
        if (@intFromPtr(r.pixels) != @intFromPtr(w.surface.pixels)) r.free(a);
        w.retired = null;
    }
    w.known = @intFromPtr(w.surface.pixels);
}

fn destroy(w: *Win) void {
    shell_dirty = true;
    damage(w.frame);
    _ = wins.orderedRemove(indexOf(w));
    if (wins.items.len == 0) damage(hintRect());
    if (under == w) under = null;
    if (hover) |h| if (h.win == w) {
        hover = null;
    };
    switch (drag) {
        .move => |d| if (d.win == w) {
            drag = .none;
        },
        .size => |d| if (d.win == w) {
            drag = .none;
        },
        .button => |d| if (d.win == w) {
            drag = .none;
        },
        .client => |c| if (c == w) {
            drag = .none;
        },
        .none => {},
    }
    if (dnd) |*d| if (d.target == w) {
        d.target = null;
        d.effect = 0;
    };
    if (active == w) {
        active = null;
        activate(topWindow(null));
    }
    if (w.retired) |*r| r.free(a);
    if (w.shape) |rects| a.free(rects);
    w.surface.free(a);
    a.destroy(w);
}

fn minimize(w: *Win) void {
    shell_dirty = true;
    w.minimized = true;
    damage(w.frame);
    if (active == w) {
        active = null;
        send(w, .{ .kind = zwin.EventKind.activate, .a = 0 });
        activate(topWindow(w));
    }
}

fn toggleMaximize(w: *Win) void {
    if (w.flags & (zwin.Flag.fixed | zwin.Flag.no_maximize) != 0 or !w.framed()) return;
    if (w.maximized) {
        w.maximized = false;
        setFrame(w, w.restore);
    } else {
        w.restore = w.frame;
        w.maximized = true;
        // the border off the screen:
        setFrame(w, workArea().inset(-frame.border(s)));
    }
}

// NEW SCREEN SIZE (gfx.setMode, by any program): the panel moves first,
// as it makes the work area, then the windows

fn newScreen() void {
    const info = gfx.screen() catch return;
    const width: i32 = @intCast(info.width);
    const height: i32 = @intCast(info.height);
    if (width == screen.width and height == screen.height) return;
    var next = gdi.Surface.alloc(a, width, height) catch return;
    gfx.beginRgb(info.width, info.height) catch return next.free(a);
    var covering: [64]*Win = undefined;
    var n: usize = 0;
    for (wins.items) |w| if (n < covering.len and (w.covers() or fills(w))) {
        covering[n] = w;
        n += 1;
    };
    const was = screen.bounds();
    screen.free(a);
    screen = next;
    pointer_at = null;
    px = @min(px, width - 1);
    py = @min(py, height - 1);
    tellPointer();
    drag = .none;
    hover = null;
    for (wins.items) |w| if (w.layer() == 2) setFrame(w, docked(w.frame, was));
    for (covering[0..n]) |w| setFrame(w, screen.bounds());
    const work = workArea();
    for (wins.items) |w| {
        w.restore = within(w.restore, work, w.flags);
        w.windowed = within(w.windowed, work, w.flags);
        if (w.maximized) setFrame(w, work.inset(-frame.border(s))) else if (w.framed()) setFrame(w, within(w.frame, work, w.flags));
    }
    dirty.set(screen.bounds()) catch {};
    shell_dirty = true;
    tellSettings();
}

// The logon and lock screens
fn fills(w: *const Win) bool {
    return w.layer() == 3 and w.frame.width() == screen.width and w.frame.height() == screen.height;
}

// A panel from an edge of the old screen to the same edge of the new
fn docked(r: Rect, was: Rect) Rect {
    var to = r;
    if (r.width() == was.width()) to.right = screen.width;
    if (r.bottom == was.bottom) {
        to.bottom = screen.height;
        to.top = to.bottom - r.height();
    }
    return to;
}

// r moved into work, smaller if it must be (a fixed size stays)
fn within(r: Rect, work: Rect, flags: u32) Rect {
    if (r.isEmpty()) return r;
    const fixed = flags & zwin.Flag.fixed != 0;
    const width = if (fixed) r.width() else @min(r.width(), work.width());
    const height = if (fixed) r.height() else @min(r.height(), work.height());
    const left = @max(work.left, @min(r.left, work.right - width));
    const top = @max(work.top, @min(r.top, work.bottom - height));
    return Rect.xywh(left, top, width, height);
}

// REQUESTS: each slot's waiting one answered; a slot given up or
// whose program ended loses its windows

fn requests() void {
    if (ending) |e| if (zdos.millis() > e.until) endDrop();
    for (&shared.slots, 0..) |*slot, i| {
        const owner = @atomicLoad(u32, &slot.owner, .seq_cst);
        if (owner != owners[i]) {
            if (owners[i] != 0) dropClient(i);
            owners[i] = owner;
            presenting[i] = false;
        }
        if (owner == 0 or presenting[i] or @atomicLoad(u32, &slot.state, .seq_cst) != zwin.State.request) continue;
        slot.reply = handle(i, &slot.request);
        if (slot.request.op == zwin.Op.present or slot.request.op == zwin.Op.picture) {
            presenting[i] = true;
            continue;
        }
        @atomicStore(u32, &slot.state, zwin.State.reply, .seq_cst);
        _ = system.futexWake(&slot.state, 1) catch {};
    }
}

// The presents held (requests) answered, the screen composed
fn answerHeld() void {
    for (&shared.slots, 0..) |*slot, i| {
        if (!presenting[i]) continue;
        presenting[i] = false;
        if (@atomicLoad(u32, &slot.owner, .seq_cst) != owners[i]) continue;
        @atomicStore(u32, &slot.state, zwin.State.reply, .seq_cst);
        _ = system.futexWake(&slot.state, 1) catch {};
    }
}

fn dropClient(i: usize) void {
    if (dnd) |d| if (d.slot == i) dndEnd(false);
    if (ending) |e| if (e.slot == i or e.target_slot == i) endDrop();
    subscribed[i] = false;
    dropMessages(i);
    if (pointer_shape[i] != 1) damage(pointerRect());
    pointer_shape[i] = 1;
    dropPicture(i);
    raw_mouse[i] = false;
    held_mouse[i] = false;
    var k = wins.items.len;
    while (k > 0) {
        k -= 1;
        if (k < wins.items.len and wins.items[k].slot == i) destroy(wins.items[k]);
    }
}

fn displayEvents() void {
    while (display.nextEvent() catch null) |e| {
        if (e.kind == display.EventKind.switch_key) {
            if (secureShown() == null) {
                openSwitcher(e.arg & (zdos.Mod.left_shift | zdos.Mod.right_shift) != 0, e.id);
                kernel_opened_at = zdos.millis();
            }
            continue;
        }
        if (e.kind == display.EventKind.start_key) {
            if (secureShown() == null) startMenu();
            continue;
        }
        switch (e.kind) {
            display.EventKind.tab_added, display.EventKind.tab_removed, display.EventKind.tab_changed, display.EventKind.front_changed => {
                shell_dirty = true;
                for (wins.items) |w| if (w.texture != 0) damage(w.frame);
                continue;
            },
            display.EventKind.screen_changed, display.EventKind.lost => {
                newScreen();
                continue;
            },
            else => {},
        }
        if (e.kind != display.EventKind.program_ended) continue;
        for (&shared.slots, 0..) |*slot, i| {
            if (slot.owner != e.id) continue;
            dropClient(i);
            slot.* = .{};
            owners[i] = 0;
        }
    }
}

// MESSAGES BETWEEN PROGRAMS (Op.listen ... message_end): a name's
// listener, the messages in flight, each its text and then its answer

const max_listeners = 8;
const max_messages = 16;
const max_message = 64 * 1024;

const Listener = struct { name: [32]u8 = undefined, len: usize = 0, slot: usize = 0 };
var listeners: [max_listeners]?Listener = @splat(null);

const Message = struct {
    id: u32,
    from: usize,
    to: usize,
    data: std.ArrayListUnmanaged(u8) = .empty, // the text, then the answer
    answered: bool = false,
};
var messages: [max_messages]?Message = @splat(null);
var next_message: u32 = 1;

fn listenerOf(name: []const u8) ?usize {
    for (listeners[0..]) |l| if (l) |x| if (std.ascii.eqlIgnoreCase(x.name[0..x.len], name)) return x.slot;
    return null;
}

fn messageOf(id: u32) ?*Message {
    for (&messages) |*m| if (m.*) |*x| if (x.id == id) return x;
    return null;
}

fn forget(m: *?Message) void {
    if (m.*) |*x| x.data.deinit(a);
    m.* = null;
}

// A client gone: its names and its messages, either end
fn dropMessages(i: usize) void {
    for (&listeners) |*l| if (l.*) |x| if (x.slot == i) {
        l.* = null;
    };
    for (&messages) |*m| if (m.*) |x| if (x.from == i or x.to == i) forget(m);
}

fn messageOp(i: usize, r: *const zwin.Request) ?zwin.Reply {
    const Op = zwin.Op;
    switch (r.op) {
        Op.listen => {
            const name = r.text[0..@min(r.text_len, 32)];
            for (&listeners) |*l| if (l.*) |x| if (x.slot == i or std.ascii.eqlIgnoreCase(x.name[0..x.len], name)) {
                // a name has one listener, a client one name:
                if (x.slot == i or r.flags != 0) l.* = null;
            };
            if (r.flags == 0 or name.len == 0) return .{};
            for (&listeners) |*l| if (l.* == null) {
                var x: Listener = .{ .slot = i, .len = name.len };
                @memcpy(x.name[0..name.len], name);
                l.* = x;
                return .{};
            };
            return .{ .status = zwin.Status.no_memory };
        },
        Op.post => {
            const to = listenerOf(r.text[0..@min(r.text_len, 32)]) orelse return .{ .status = zwin.Status.not_found };
            if (r.len > max_message) return .{ .status = zwin.Status.bad_request };
            // a free place, else the oldest's:
            var at: usize = 0;
            var oldest: u32 = std.math.maxInt(u32);
            for (messages[0..], 0..) |m, k| {
                const id = if (m) |x| x.id else 0;
                if (id < oldest) {
                    oldest = id;
                    at = k;
                }
            }
            forget(&messages[at]);
            var m: Message = .{ .id = next_message, .from = i, .to = to };
            next_message +%= 1;
            if (next_message == 0) next_message = 1;
            const text: [*]const u8 = @ptrFromInt(r.ptr);
            m.data.appendSlice(a, text[0..r.len]) catch return .{ .status = zwin.Status.no_memory };
            messages[at] = m;
            zwin.post(&shared.slots[to], .{ .kind = zwin.EventKind.message, .a = m.id, .b = @intCast(r.len) });
            return .{ .x = @intCast(m.id) };
        },
        Op.message_read => {
            const m = messageOf(r.flags) orelse return .{ .status = zwin.Status.bad_request };
            // the listener the text, the poster the answer:
            if (!((m.to == i and !m.answered) or (m.from == i and m.answered))) return .{ .status = zwin.Status.bad_request };
            const out: [*]u8 = @ptrFromInt(r.ptr);
            const n = @min(r.len, m.data.items.len);
            @memcpy(out[0..n], m.data.items[0..n]);
            return .{ .len = m.data.items.len };
        },
        Op.answer => {
            const m = messageOf(r.flags) orelse return .{ .status = zwin.Status.bad_request };
            if (m.to != i or m.answered) return .{ .status = zwin.Status.bad_request };
            if (r.len > max_message) return .{ .status = zwin.Status.bad_request };
            const text: [*]const u8 = @ptrFromInt(r.ptr);
            m.data.clearRetainingCapacity();
            m.data.appendSlice(a, text[0..r.len]) catch return .{ .status = zwin.Status.no_memory };
            m.answered = true;
            zwin.post(&shared.slots[m.from], .{ .kind = zwin.EventKind.message_answer, .a = m.id, .b = @intCast(r.len) });
            return .{};
        },
        Op.message_end => {
            for (&messages) |*m| if (m.*) |x| if (x.id == r.flags and x.from == i) forget(m);
            return .{};
        },
        else => return null,
    }
}

fn handle(i: usize, r: *const zwin.Request) zwin.Reply {
    if (r.op == zwin.Op.create) return create(i, r);
    if (shellOp(i, r)) |rep| return rep;
    if (messageOp(i, r)) |rep| return rep;
    if (dndOp(i, r)) |rep| return rep;
    if (r.op == zwin.Op.info) return .{ .dpi = s.dpi, .width = screen.width, .height = screen.height, .work = workArea(), .len = @intCast(pointerHeight()) };
    if (r.op == zwin.Op.pointer) {
        if (pointer_shape[i] != r.flags) damage(pointerRect());
        pointer_shape[i] = if (r.flags <= 7 or (r.flags == 8 and pointer_picture[i] != null) or r.flags == 9) r.flags else 1;
        damage(pointerRect());
        return .{};
    }
    if (r.op == zwin.Op.raw_input) {
        raw_mouse[i] = r.flags & 1 != 0;
        held_mouse[i] = r.flags & 2 != 0;
        return .{};
    }
    // the client's own picture (the client waits: its memory read here):
    if (r.op == zwin.Op.pointer_image) {
        damage(pointerRect());
        dropPicture(i);
        if (r.w <= 0 or r.h <= 0) {
            if (pointer_shape[i] == 8) pointer_shape[i] = 1;
            return .{};
        }
        if (r.w > 128 or r.h > 128 or r.len < @as(usize, @intCast(r.w * r.h))) return .{ .status = zwin.Status.bad_request };
        const src: [*]const u32 = @ptrFromInt(r.ptr);
        const copy = a.dupe(u32, src[0..@intCast(r.w * r.h)]) catch return .{ .status = zwin.Status.no_memory };
        pointer_picture[i] = .{ .px = copy, .w = r.w, .h = r.h, .hot_x = std.math.clamp(r.x, 0, r.w - 1), .hot_y = std.math.clamp(r.y, 0, r.h - 1) };
        pointer_shape[i] = 8;
        damage(pointerRect());
        return .{};
    }
    // the client waits meanwhile: its memory is read and written here:
    if (r.op == zwin.Op.clip_set) {
        const text: [*]const u8 = @ptrFromInt(r.ptr);
        clipboard.clearRetainingCapacity();
        clipboard.appendSlice(a, text[0..r.len]) catch return .{ .status = zwin.Status.no_memory };
        return .{};
    }
    if (r.op == zwin.Op.clip_get) {
        const out: [*]u8 = @ptrFromInt(r.ptr);
        const n = @min(r.len, clipboard.items.len);
        @memcpy(out[0..n], clipboard.items[0..n]);
        return .{ .len = clipboard.items.len };
    }
    const w = find(r.window) orelse return .{ .status = zwin.Status.bad_window };
    if (w.slot != i) return .{ .status = zwin.Status.bad_window };
    switch (r.op) {
        zwin.Op.destroy => {
            destroy(w);
            return .{};
        },
        zwin.Op.show => {
            shell_dirty = true;
            w.visible = r.flags != 0;
            damage(w.frame);
            if (w.visible and (w.layer() == 1 or w.layer() == 3)) activate(w) else if (!w.visible and active == w) {
                active = null;
                activate(topWindow(w));
            }
        },
        zwin.Op.set_title => {
            shell_dirty = true;
            w.title_len = @min(r.text_len, zwin.max_title);
            @memcpy(w.title[0..w.title_len], r.text[0..w.title_len]);
            if (w.framed()) damage(barOf(w));
        },
        zwin.Op.present => {
            w.painted = true;
            leaveTexture(w, Rect.xywh(r.x, r.y, r.w, r.h));
            if (w.shown()) {
                const pr = Rect.xywh(r.x, r.y, r.w, r.h).intersect(w.surface.bounds());
                const sr = Rect{ .left = @divFloor(pr.left * w.num(), 96), .top = @divFloor(pr.top * w.num(), 96), .right = w.up(pr.right) + 1, .bottom = w.up(pr.bottom) + 1 };
                damage(sr.offset(clientOf(w).left, clientOf(w).top));
            }
        },
        zwin.Op.picture => {
            if (!setTexture(w, @bitCast(r.x), r.w, r.h)) return .{ .status = zwin.Status.bad_request };
            w.painted = true;
            if (w.shown()) damage(clientOf(w));
        },
        zwin.Op.pointer_move => {
            // its own button held is fine (mouse look while shooting):
            const free = drag == .none or (drag == .client and drag.client == w);
            if (w != active or !w.shown() or !free or dnd != null or switching or secureShown() != null) return .{ .status = zwin.Status.bad_request };
            const in = clientOf(w);
            var x = in.left + w.up(r.x);
            var y = in.top + w.up(r.y);
            // what the client couldn't see yet, or lost to rounding:
            if (r.flags & 1 != 0) {
                x += px - in.left - w.up(w.down(r.w - in.left));
                y += py - in.top - w.up(w.down(r.h - in.top));
            }
            movePointer(x, y);
        },
        zwin.Op.surface => given(w),
        zwin.Op.move => {
            if (r.w < 1 or r.h < 1) return .{ .status = zwin.Status.bad_request };
            w.maximized = false;
            const covered = w.covers();
            setFrame(w, frameFor(Rect.xywh(r.x, r.y, w.up(r.w), w.up(r.h)), w.flags));
            // over the panel now, or under it again:
            if (w.covers() != covered) {
                shell_dirty = true;
                if (w == active) raise(w);
            }
            given(w);
        },
        zwin.Op.activate => activate(w),
        zwin.Op.set_owner => if (!setOwner(w, @intCast(r.x), r.flags & 1 != 0)) return .{ .status = zwin.Status.bad_request },
        // the client waits: its rectangles read here:
        zwin.Op.shape => {
            if (r.len > 16384) return .{ .status = zwin.Status.bad_request };
            damage(w.frame);
            if (w.shape) |old| a.free(old);
            w.shape = null;
            if (r.len > 0) {
                const src: [*]const Rect = @ptrFromInt(r.ptr);
                const rects = a.alloc(Rect, r.len) catch return .{ .status = zwin.Status.no_memory };
                for (rects, src[0..r.len]) |*d, x| {
                    d.* = .{ .left = w.up(x.left), .top = w.up(x.top), .right = w.up(x.right), .bottom = w.up(x.bottom) };
                }
                w.shape = rects;
            }
            damage(w.frame);
        },
        zwin.Op.layered => {
            w.layer_flags = r.flags & (zwin.Layer.pixel_alpha | zwin.Layer.alpha | zwin.Layer.color_key);
            w.alpha = @intCast(std.math.clamp(r.x, 0, 255));
            w.key = @as(u32, @bitCast(r.y)) & 0xFFFFFF;
            damage(w.frame);
        },
        zwin.Op.frame_look => {
            w.look = switch (r.flags) {
                1 => &gdi.light,
                2 => &gdi.dark,
                else => null,
            };
            damage(w.frame);
        },
        zwin.Op.limits => {
            w.min_w = @max(0, r.x);
            w.min_h = @max(0, r.y);
            w.max_w = @max(0, r.w);
            w.max_h = @max(0, r.h);
        },
        zwin.Op.fullscreen => {
            const on = r.flags != 0;
            if (on != w.fullscreen) {
                damage(w.frame);
                if (on) {
                    w.windowed = w.frame;
                    w.maximized = false;
                    w.fullscreen = true;
                    setFrame(w, screen.bounds());
                } else {
                    w.fullscreen = false;
                    setFrame(w, w.windowed);
                }
                shell_dirty = true;
                if (on) activate(w) else raise(w);
                damage(screen.bounds());
            }
            given(w);
        },
        else => return .{ .status = zwin.Status.bad_request },
    }
    return reply(w);
}

// The shell's requests (any client may): windows of all clients,
// the look, the session
fn shellOp(i: usize, r: *const zwin.Request) ?zwin.Reply {
    switch (r.op) {
        zwin.Op.windows => {
            const out: [*]zwin.WinInfo = @ptrFromInt(r.ptr);
            var n: usize = 0;
            for (wins.items) |w| {
                if (n < r.len) {
                    var info: zwin.WinInfo = .{ .id = w.id, .owner = owners[w.slot], .state = 0, .title_len = @intCast(@min(w.title_len, 64)), .title = undefined };
                    @memcpy(info.title[0..info.title_len], w.title[0..info.title_len]);
                    if (w == active) info.state |= zwin.WinState.active;
                    if (w.minimized) info.state |= zwin.WinState.minimized;
                    if (w.visible) info.state |= zwin.WinState.visible;
                    if (w.flags & zwin.Flag.no_panel == 0 and w.listed()) info.state |= zwin.WinState.normal;
                    out[n] = info;
                }
                n += 1;
            }
            // the spaces: other programs' full-screen tabs:
            var k: u32 = 0;
            while (k < display.tabCount()) : (k += 1) {
                const tab = display.tabInfo(k) catch continue;
                if (tab.server) continue;
                if (n < r.len) {
                    var info: zwin.WinInfo = .{ .id = zwin.tab_bit | tab.id, .owner = 0, .state = zwin.WinState.tab | zwin.WinState.visible, .title_len = @intCast(@min(tab.title().len, 64)), .title = undefined };
                    if (tab.front) info.state |= zwin.WinState.active;
                    @memcpy(info.title[0..info.title_len], tab.title()[0..info.title_len]);
                    out[n] = info;
                }
                n += 1;
            }
            return .{ .len = n };
        },
        zwin.Op.focus_window, zwin.Op.minimize_window, zwin.Op.close_window => {
            if (r.window & zwin.tab_bit != 0) {
                if (r.op == zwin.Op.focus_window) display.showTab(r.window & ~zwin.tab_bit) catch return .{ .status = zwin.Status.bad_window };
                return .{};
            }
            const w = find(r.window) orelse return .{ .status = zwin.Status.bad_window };
            switch (r.op) {
                zwin.Op.focus_window => {
                    w.minimized = false;
                    damage(w.frame);
                    activate(w);
                },
                zwin.Op.minimize_window => minimize(w),
                else => send(w, .{ .kind = zwin.EventKind.close }),
            }
            return .{};
        },
        zwin.Op.subscribe => {
            subscribed[i] = true;
            return .{};
        },
        zwin.Op.set_look => {
            setLook(r.x != 0, @intCast(r.y));
            return .{};
        },
        zwin.Op.look => return .{ .x = @intFromBool(light), .dpi = s.dpi },
        zwin.Op.session => {
            if (r.flags & 1 != 0) {
                // another user (log on, log off): nothing of the last
                // one's to paste (zeroed: it may be a password):
                const n = @min(r.text_len, session_user.len);
                if (n != session_len or !std.mem.eql(u8, session_user[0..n], r.text[0..n])) {
                    std.crypto.secureZero(u8, clipboard.items);
                    clipboard.clearRetainingCapacity();
                    std.crypto.secureZero(u8, dnd_data.items);
                    dnd_data.clearRetainingCapacity();
                }
                session_len = @min(r.text_len, session_user.len);
                @memcpy(session_user[0..session_len], r.text[0..session_len]);
                if (session_len > 0) startLoading();
                return .{};
            }
            const out: [*]u8 = @ptrFromInt(r.ptr);
            const n = @min(r.len, session_len);
            @memcpy(out[0..n], session_user[0..n]);
            return .{ .len = session_len };
        },
        zwin.Op.lock => {
            lockScreen();
            return .{};
        },
        zwin.Op.mouse_speed => return mouseSpeed(r.x),
        else => return null,
    }
}

// MOUSE SPEED: MOUSESPEED= in ZWIN's own variables, which the
// mouse's calls read (Settings)
fn mouseSpeed(percent: i32) zwin.Reply {
    if (percent != 0) {
        var b: [12]u8 = undefined;
        const v = std.fmt.bufPrint(&b, "{d}", .{std.math.clamp(percent, 10, 1000)}) catch "100";
        zdos.setVar("MOUSESPEED", v) catch return .{ .status = zwin.Status.bad_request };
    }
    var vb: [16]u8 = undefined;
    const now = zdos.getVar("MOUSESPEED", &vb) orelse "100";
    const n = std.fmt.parseInt(i32, std.mem.trim(u8, now, " %"), 10) catch 100;
    return .{ .x = std.math.clamp(n, 10, 1000) };
}

// A theme and scale for all: frames again, clients told
fn setLook(is_light: bool, dpi_in: u32) void {
    var dpi: u32 = s.dpi;
    for (gdi.dpis) |d| {
        if (d == dpi_in) dpi = d;
    }
    light = is_light;
    t = if (light) &gdi.light else &gdi.dark;
    if (dpi != s.dpi) {
        // each window keeps its client area; frames of the new size:
        var clients: [256]Rect = undefined;
        for (wins.items, 0..) |w, k| {
            if (k < clients.len) clients[k] = clientOf(w);
        }
        s.dpi = dpi;
        for (wins.items, 0..) |w, k| {
            if (k >= clients.len) break;
            if (w.maximized) {
                setFrame(w, workArea().inset(-frame.border(s)));
            } else w.frame = frameFor(clients[k], w.flags);
        }
    }
    damage(screen.bounds());
    tellSettings();
}

fn tellSettings() void {
    for (&shared.slots, 0..) |*slot, k| {
        if (owners[k] != 0) zwin.post(slot, .{ .kind = zwin.EventKind.settings, .a = @intFromBool(light), .b = s.dpi });
    }
}

fn reply(w: *const Win) zwin.Reply {
    const cr = clientOf(w);
    return .{
        .window = w.id,
        .pixels = @intFromPtr(w.surface.pixels),
        .width = w.surface.width,
        .height = w.surface.height,
        .x = cr.left,
        .y = cr.top,
        .dpi = if (w.num() != 96) 96 else s.dpi,
        .work = workArea(),
    };
}

fn create(i: usize, r: *const zwin.Request) zwin.Reply {
    const work = workArea();
    const cw = if (r.w > 0) r.w else s.px(480);
    const ch = if (r.h > 0) r.h else s.px(320);
    const unaware = r.flags & zwin.Flag.unaware != 0 and s.dpi > 96;
    const aw = if (unaware) @divFloor(cw * @as(i32, @intCast(s.dpi)) + 95, 96) else cw;
    const ah = if (unaware) @divFloor(ch * @as(i32, @intCast(s.dpi)) + 95, 96) else ch;
    var client = Rect.xywh(r.x, r.y, aw, ah);
    if (r.x < 0 or r.y < 0) {
        // cascaded from the work area's top left:
        const k: i32 = @intCast(wins.items.len % 8);
        const f = frameFor(Rect.xywh(0, 0, aw, ah), r.flags);
        client = Rect.xywh(work.left + s.px(40 + 28 * k) - f.left, work.top + s.px(24 + 28 * k) - f.top, aw, ah);
    }
    const w = a.create(Win) catch return .{ .status = zwin.Status.no_memory };
    w.* = .{
        .id = next_id,
        .slot = i,
        .flags = r.flags,
        .frame = frameFor(client, r.flags),
        .surface = newSurface(cw, ch) catch {
            a.destroy(w);
            return .{ .status = zwin.Status.no_memory };
        },
        .visible = r.flags & zwin.Flag.hidden == 0,
    };
    next_id +%= 1;
    if (next_id == 0) next_id = 1;
    w.title_len = @min(r.text_len, zwin.max_title);
    @memcpy(w.title[0..w.title_len], r.text[0..w.title_len]);
    // the hint without windows goes:
    if (wins.items.len == 0) damage(hintRect());
    wins.append(a, w) catch {
        w.surface.free(a);
        a.destroy(w);
        return .{ .status = zwin.Status.no_memory };
    };
    raise(w);
    damage(w.frame);
    if (w.visible and (w.layer() == 1 or w.layer() == 3)) activate(w);
    shell_dirty = true;
    given(w);
    return reply(w);
}

// KEYS: Alt+Tab, Alt+F4, Ctrl+Alt+End are ZWIN's; the rest
// the active window's. False: end.

// An event's mods are from before it: a modifier's own
// press or release applied (a Ctrl release left Ctrl held)
fn after(e: gfx.KeyEvent) u16 {
    const M = zdos.Mod;
    const bit: u16 = switch (e.code) {
        0x1D => M.left_ctrl,
        0xE01D => M.right_ctrl,
        0x2A => M.left_shift,
        0x36 => M.right_shift,
        0x38 => M.left_alt,
        0xE038 => M.right_alt,
        0xE05B => M.left_logo,
        0xE05C => M.right_logo,
        else => 0,
    };
    return if (e.pressed) e.mods | bit else e.mods & ~bit;
}

fn keys() bool {
    const M = zdos.Mod;
    while (nextKey()) |e| {
        const was = mods;
        mods = after(e);
        // a drag's: Esc ends it, Ctrl, Shift, Alt change it; the
        // releases still go out (no key held forever):
        if (dnd != null) {
            if (e.pressed and e.code == 0x01) dndEnd(false) else if (mods != was) dndMoved();
            if (e.pressed) continue;
        }
        const alt = e.mods & (M.left_alt | M.right_alt) != 0;
        const ctrl = e.mods & (M.left_ctrl | M.right_ctrl) != 0;
        const logo = e.mods & (M.left_logo | M.right_logo) != 0;
        const secure = secureShown();
        if (e.code == 0x0F and zdos.millis() - kernel_opened_at < 400) continue;
        // Win pressed and let go alone: the start menu, as Windows':
        const is_logo = e.code == 0xE05B or e.code == 0xE05C;
        if (e.pressed and !is_logo) logo_alone = false;
        if (e.pressed and is_logo and !e.repeat) logo_alone = true;
        if (!e.pressed and is_logo and logo_alone) {
            logo_alone = false;
            if (!switching and secure == null) startMenu();
        }
        if (switching) {
            // Alt (or Win) let go: there; Esc: nowhere:
            const held_mods = e.mods & (M.left_alt | M.right_alt | M.left_logo | M.right_logo) != 0;
            const lets_go = !e.pressed and (e.code == 0x38 or e.code == 0xE038 or e.code == 0xE05B or e.code == 0xE05C);
            if (lets_go or !held_mods) closeSwitcher(true);
            if (e.pressed and e.code == 0x01) closeSwitcher(false);
            // releases still go out, to the window chosen (no key
            // held forever); a held Tab's repeats don't step on:
            if (e.pressed and (e.code != 0x0F or e.repeat or !switching)) continue;
        }
        if (e.pressed) {
            if (e.code == 0x0F and (alt or logo)) {
                if (secure != null) continue;
                openSwitcher(e.mods & (M.left_shift | M.right_shift) != 0, 0);
                continue;
            }
            if (e.code == 0x3E and alt) {
                if (secure == null) if (active) |w| send(w, .{ .kind = zwin.EventKind.close });
                continue;
            }
            // Ctrl+Win+Left / Right: the spaces in order:
            if (ctrl and logo and (e.code == 0xE04B or e.code == 0xE04D) and secure == null) {
                stepSpace(e.code == 0xE04D);
                continue;
            }
            if (e.code == 0x26 and logo) {
                lockScreen();
                continue;
            }
            if (e.code == 0x01 and ctrl and !alt and secure == null) {
                startMenu();
                continue;
            }
            if (e.code == 0xE04F and ctrl and alt) return false;
        }
        const w = secure orelse active orelse continue;
        send(w, .{ .kind = if (e.pressed) zwin.EventKind.key_down else zwin.EventKind.key_up, .a = e.code, .b = e.mods });
    }
    var buf: [64]u8 = undefined;
    const typed = if (uefi) keys_uefi.textInput(&buf) else gfx.textInput(&buf);
    if (dnd != null) return true;
    if (secureShown() orelse active) |w| {
        var it = (std.unicode.Utf8View.init(typed) catch return true).iterator();
        while (it.nextCodepoint()) |cp| send(w, .{ .kind = zwin.EventKind.char, .a = cp });
    }
    return true;
}

fn nextKey() ?gfx.KeyEvent {
    if (uefi) return keys_uefi.next();
    return gfx.keyEvent() catch null;
}

fn startMenu() void {
    for (&shared.slots, 0..) |*slot, i| {
        if (subscribed[i] and owners[i] != 0) zwin.post(slot, .{ .kind = zwin.EventKind.start_menu });
    }
}

// The other tabs after ZWIN's own, in their order
fn stepSpace(next: bool) void {
    var ids: [16]u32 = undefined;
    var n: usize = 0;
    var k: u32 = 0;
    while (k < display.tabCount() and n < ids.len) : (k += 1) {
        const tab = display.tabInfo(k) catch continue;
        if (tab.server) continue;
        ids[n] = tab.id;
        n += 1;
    }
    if (n == 0) return;
    display.showTab(if (next) ids[0] else ids[n - 1]) catch {};
}

// THE SWITCHER: Alt+Tab (Win+Tab) shows the windows, most recent
// first, then the spaces (full-screen programs), with pictures;
// Tab steps on, releasing Alt goes there, Esc stays. From a space:
// the desktop too, after the windows (with none, the one chosen),
// so another program can be started without leaving the space's.

const thumb_w = 168;
const thumb_h = 106;

const Choice = struct {
    win: ?*Win = null,
    tab: u32 = 0,
    title: [64]u8 = undefined,
    title_len: usize = 0,
    picture: ?gdi.Surface = null, // a space's
    desktop: bool = false, // ZWIN's screen as it is, no window raised
};

var choices: [24]Choice = undefined;
var choice_count: usize = 0;
var chosen: usize = 0;
var switching = false;
// The kernel opened it (Alt+Tab in a space): the Tab's own key
// events follow, for a moment ignored
var kernel_opened_at: u64 = 0;

fn openSwitcher(back: bool, from_tab: u32) void {
    if (switching) {
        const n = choice_count;
        chosen = if (back) (chosen + n - 1) % n else (chosen + 1) % n;
        damage(switcherRect());
        return;
    }
    choice_count = 0;
    // from a space: it first, so the next is the last window:
    if (from_tab != 0) addTabChoice(from_tab);
    var i = wins.items.len;
    while (i > 0 and choice_count < choices.len) {
        i -= 1;
        const w = wins.items[i];
        if (!w.listed() or !w.visible) continue;
        var c: Choice = .{ .win = w };
        c.title_len = @min(w.title_len, c.title.len);
        @memcpy(c.title[0..c.title_len], w.title[0..c.title_len]);
        choices[choice_count] = c;
        choice_count += 1;
    }
    if (from_tab != 0 and choice_count < choices.len) {
        var c: Choice = .{ .desktop = true };
        const name = "Desktop";
        @memcpy(c.title[0..name.len], name);
        c.title_len = name.len;
        choices[choice_count] = c;
        choice_count += 1;
    }
    var k: u32 = 0;
    while (k < display.tabCount() and choice_count < choices.len) : (k += 1) {
        const tab = display.tabInfo(k) catch continue;
        if (tab.server or tab.id == from_tab) continue;
        addTabChoice(tab.id);
    }
    if (choice_count == 0) return;
    switching = true;
    // the active window is first: the next one is chosen:
    chosen = if (back) choice_count - 1 else @min(1, choice_count - 1);
    damage(switcherRect());
}

fn addTabChoice(id: u32) void {
    if (choice_count == choices.len) return;
    var k: u32 = 0;
    while (k < display.tabCount()) : (k += 1) {
        const tab = display.tabInfo(k) catch continue;
        if (tab.id != id) continue;
        var c: Choice = .{ .tab = tab.id };
        c.title_len = @min(tab.title().len, c.title.len);
        @memcpy(c.title[0..c.title_len], tab.title()[0..c.title_len]);
        if (gdi.Surface.alloc(a, s.px(thumb_w), s.px(thumb_h))) |pic| {
            var p = pic;
            display.tabPicture(tab.id, p.slice(), @intCast(p.width), @intCast(p.height)) catch @memset(p.slice(), 0);
            c.picture = p;
        } else |_| {}
        choices[choice_count] = c;
        choice_count += 1;
        return;
    }
}

fn closeSwitcher(go: bool) void {
    if (!switching) return;
    damage(switcherRect());
    switching = false;
    const c = choices[chosen];
    for (choices[0..choice_count]) |*x| if (x.picture) |*p| p.free(a);
    if (!go or c.desktop) return;
    if (c.win) |w| {
        // still there:
        for (wins.items) |x| if (x == w) {
            if (w.minimized) {
                w.minimized = false;
                damage(w.frame);
            }
            activate(w);
            return;
        };
        return;
    }
    // an open menu closes:
    if (active) |w| if (w.layer() == 2 and !w.covers()) activate(topWindow(w));
    display.showTab(c.tab) catch {};
}

// The window under all others (the desktop's), if any
fn desktopWin() ?*Win {
    for (wins.items) |w| if (w.flags & zwin.Flag.bottom != 0 and w.visible) return w;
    return null;
}

fn switcherRect() Rect {
    const n: i32 = @intCast(@max(choice_count, 1));
    const gap = s.px(12);
    const per = s.px(thumb_w) + gap;
    const most = @max(1, @divFloor(screen.width - s.px(64), per));
    const cols = @min(n, most);
    const rows = @divFloor(n + most - 1, most);
    const w = cols * per + gap;
    const h = rows * (s.px(thumb_h) + s.px(36)) + gap;
    return Rect.xywh(@divFloor(screen.width - w, 2), @divFloor(screen.height - h, 2), w, h);
}

fn drawSwitcher(c: *gdi.Canvas) void {
    const r = switcherRect();
    c.fillRound(r, @floatFromInt(s.px(gdi.Theme.radius)), t.panel);
    c.frameRound(r, @floatFromInt(s.px(gdi.Theme.radius)), @floatFromInt(s.line(1)), t.border);
    const gap = s.px(12);
    const per = s.px(thumb_w) + gap;
    const most = @max(1, @divFloor(r.width() - gap, per));
    const f = fonts.get(.{ .size = Theme.small_size, .weight = t.text_weight }, s.dpi) catch null;
    for (choices[0..choice_count], 0..) |*ch, i_| {
        const i: i32 = @intCast(i_);
        const x = r.left + gap + @mod(i, most) * per;
        const y = r.top + gap + @divFloor(i, most) * (s.px(thumb_h) + s.px(36));
        const box = Rect.xywh(x, y, s.px(thumb_w), s.px(thumb_h));
        if (i_ == chosen) c.fillRound(box.inset(-s.px(6)), @floatFromInt(s.px(gdi.Theme.radius)), t.selection);
        c.fill(box, t.background);
        // the desktop: its own window's picture (EXPLORER's):
        const shown_win = ch.win orelse if (ch.desktop) desktopWin() else null;
        if (shown_win) |w| {
            copyTexture(w);
            // the window's picture, its aspect kept:
            const sw = w.surface.width;
            const sh = w.surface.height;
            if (sw > 0 and sh > 0) {
                const fit = if (@as(i64, sw) * box.height() > @as(i64, sh) * box.width())
                    Rect.xywh(box.left, box.top, box.width(), @intCast(@divFloor(@as(i64, sh) * box.width(), sw)))
                else
                    Rect.xywh(box.left, box.top, @intCast(@divFloor(@as(i64, sw) * box.height(), sh)), box.height());
                c.stretch(&w.surface, w.surface.bounds(), fit.offset(@divFloor(box.width() - fit.width(), 2), @divFloor(box.height() - fit.height(), 2)));
            }
        } else if (ch.picture) |*p| c.copy(p, 0, 0, box);
        c.frame(box, s.line(1), t.border);
        if (f) |font| {
            var clip = gdi.Region.init(a);
            defer clip.deinit();
            const tr = Rect.xywh(x, box.bottom + s.px(6), box.width(), s.px(22));
            for (c.clips()) |q| clip.add(q.intersect(tr)) catch {};
            var sub = gdi.Canvas.init(c.surface, &clip);
            const title = ch.title[0..ch.title_len];
            const tw = font.measure(title);
            font.draw(&sub, x + @max(0, @divFloor(box.width() - tw, 2)), tr.top + font.ascent, title, if (i_ == chosen) t.text else t.text_dim);
        }
    }
}

// THE MOUSE

const Hit = union(enum) {
    none,
    client: *Win,
    caption: *Win,
    button: struct { win: *Win, kind: frame.Caption },
    edge: struct { win: *Win, edges: u4 },
};

fn hitTest(x: i32, y: i32) Hit {
    const only_secure = secureShown() != null;
    const grip = s.px(4);
    const corner = s.px(12);
    var i = wins.items.len;
    while (i > 0) {
        i -= 1;
        const w = wins.items[i];
        if (!w.shown() or (only_secure and w.layer() != 3)) continue;
        const resizable = w.framed() and w.flags & zwin.Flag.fixed == 0 and !w.maximized;
        const f = w.frame;
        // shaped or see-through: only where it shows:
        if ((w.shape != null or w.seeThrough()) and !(f.contains(x, y) and w.holds(x, y))) continue;
        if (resizable and f.inset(-grip).contains(x, y)) {
            const b = frame.border(s);
            var e: u4 = 0;
            if (x < f.left + b) e |= edge_left;
            if (x >= f.right - b) e |= edge_right;
            if (y < f.top + b) e |= edge_top;
            if (y >= f.bottom - b) e |= edge_bottom;
            if (e & (edge_left | edge_right) != 0) {
                if (y < f.top + corner) e |= edge_top;
                if (y >= f.bottom - corner) e |= edge_bottom;
            }
            if (e & (edge_top | edge_bottom) != 0) {
                if (x < f.left + corner) e |= edge_left;
                if (x >= f.right - corner) e |= edge_right;
            }
            if (e != 0) return .{ .edge = .{ .win = w, .edges = e } };
        }
        if (!f.contains(x, y)) continue;
        if (clientOf(w).contains(x, y)) return .{ .client = w };
        if (!w.framed()) return .{ .client = w };
        const bar = barOf(w);
        if (bar.contains(x, y)) {
            var kinds: [3]frame.Caption = undefined;
            const n = frame.buttons(lookOf(w), &kinds);
            for (kinds[0..n], 0..) |kind, k| {
                if (frame.captionBox(s, bar.left, bar.top, k).contains(x, y)) {
                    return .{ .button = .{ .win = w, .kind = if (kind == .restore) .maximize else kind } };
                }
            }
            return .{ .caption = w };
        }
        return .{ .caption = w }; // the border without resizing
    }
    return .none;
}

fn mouse() void {
    const m = gfx.mouse() catch return;
    // the mouse's own movement to the active window's client, if it
    // asked (a game's mouse look: on past the screen's edges):
    if (m.dx != 0 or m.dy != 0 or m.wheel != 0 or m.buttons != buttons) if (active) |w| {
        if (raw_mouse[w.slot] and !switching and secureShown() == null)
            send(w, .{ .kind = zwin.EventKind.raw_mouse, .x = m.dx, .y = m.dy, .a = m.buttons, .b = @bitCast(-m.wheel) });
    };
    if (m.dx != 0 or m.dy != 0) {
        // the pointer alone moves: no window composed for it:
        movePointer(px + m.dx, py + m.dy);
    }
    if (m.wheel != 0) {
        const w = if (drag == .client) drag.client else switch (hitTest(px, py)) {
            .client => |c| c,
            else => null,
        };
        // ZDOS's wheel: positive toward the user; clients get Windows'
        // sense, positive away from the user (up):
        if (w) |x| send(x, .{ .kind = zwin.EventKind.wheel, .a = @bitCast(-m.wheel), .b = mods, .x = x.down(px - clientOf(x).left), .y = x.down(py - clientOf(x).top) });
    }
    const changed = m.buttons ^ buttons;
    buttons = m.buttons;
    for ([_]u32{ 1, 2, 4 }) |bit| {
        if (changed & bit == 0) continue;
        if (buttons & bit != 0) press(bit) else release(bit);
    }
}

fn tellPointer() void {
    @atomicStore(u32, &shared.pointer, @as(u32, @intCast(px)) | @as(u32, @intCast(py)) << 16, .release);
}

fn movePointer(x: i32, y: i32) void {
    const was = .{ px, py };
    px = std.math.clamp(x, 0, screen.width - 1);
    py = std.math.clamp(y, 0, screen.height - 1);
    // held_mouse: the pointer stays in the client area:
    if (active) |w| if (held_mouse[w.slot] and !switching and secureShown() == null) {
        const in = clientOf(w);
        px = std.math.clamp(px, in.left, @max(in.left, in.right - 1));
        py = std.math.clamp(py, in.top, @max(in.top, in.bottom - 1));
    };
    if (px == was[0] and py == was[1]) return;
    tellPointer();
    pointer_moved = true;
    moved();
}

fn setHover(h: @TypeOf(hover)) void {
    const same = if (h) |x| (if (hover) |y| x.win == y.win and x.kind == y.kind else false) else hover == null;
    if (same) return;
    if (hover) |old| damage(barOf(old.win));
    hover = h;
    if (h) |x| damage(barOf(x.win));
}

fn moved() void {
    if (dnd != null) return dndMoved();
    switch (drag) {
        .move => |d| {
            const f = d.win.frame;
            setFrame(d.win, f.offset(px - d.dx - f.left, py - d.dy - f.top));
            return;
        },
        .size => |d| {
            setFrame(d.win, resized(d.win, d.start, d.edges, px - d.x, py - d.y));
            return;
        },
        .button => |d| {
            const hit = hitTest(px, py);
            const on = hit == .button and hit.button.win == d.win and hit.button.kind == d.kind;
            setHover(if (on) .{ .win = d.win, .kind = d.kind } else null);
            return;
        },
        .client => |w| {
            sendMouse(w, zwin.EventKind.mouse_move, 0);
            return;
        },
        .none => {},
    }
    const hit = hitTest(px, py);
    setHover(if (hit == .button) .{ .win = hit.button.win, .kind = hit.button.kind } else null);
    const now: ?*Win = if (hit == .client) hit.client else null;
    if (under != now) {
        if (under) |old| send(old, .{ .kind = zwin.EventKind.mouse_leave });
        under = now;
    }
    if (now) |w| sendMouse(w, zwin.EventKind.mouse_move, 0);
}

// The frame dragged by dx, dy at edges, within ZWIN's least and
// the window's own limits (Op.limits)
fn resized(w: *const Win, start: Rect, edges: u4, dx: i32, dy: i32) Rect {
    var f = start;
    const extra = frameFor(.{}, w.flags); // the frame around a client
    var min_w = s.px(160);
    var min_h = frame.titleHeight(s) + s.px(48);
    if (w.min_w > 0) min_w = @max(min_w, w.up(w.min_w) + extra.right - extra.left);
    if (w.min_h > 0) min_h = @max(min_h, w.up(w.min_h) + extra.bottom - extra.top);
    const max_w: i32 = if (w.max_w > 0) @max(min_w, w.up(w.max_w) + extra.right - extra.left) else std.math.maxInt(i32);
    const max_h: i32 = if (w.max_h > 0) @max(min_h, w.up(w.max_h) + extra.bottom - extra.top) else std.math.maxInt(i32);
    if (edges & edge_left != 0) f.left = std.math.clamp(start.left + dx, start.right -| max_w, start.right - min_w);
    if (edges & edge_right != 0) f.right = std.math.clamp(start.right + dx, start.left + min_w, start.left +| max_w);
    if (edges & edge_top != 0) f.top = std.math.clamp(start.top + dy, start.bottom -| max_h, start.bottom - min_h);
    if (edges & edge_bottom != 0) f.bottom = std.math.clamp(start.bottom + dy, start.top + min_h, start.top +| max_h);
    return f;
}

fn sendMouse(w: *Win, kind: u32, button: u32) void {
    const cr = clientOf(w);
    send(w, .{ .kind = kind, .x = w.down(px - cr.left), .y = w.down(py - cr.top), .a = button, .b = mods });
}

fn press(bit: u32) void {
    if (switching) {
        // a card clicked: there; elsewhere: nowhere:
        const r = switcherRect();
        if (r.contains(px, py)) {
            const gap = s.px(12);
            const per = s.px(thumb_w) + gap;
            const most = @max(1, @divFloor(r.width() - gap, per));
            const col = @divFloor(px - r.left - gap, per);
            const row = @divFloor(py - r.top - gap, s.px(thumb_h) + s.px(36));
            const i = row * most + col;
            if (col >= 0 and col < most and i >= 0 and i < choice_count) {
                chosen = @intCast(i);
                return closeSwitcher(true);
            }
        }
        return closeSwitcher(false);
    }
    // another button in a drag ends it:
    if (dnd != null) return dndEnd(false);
    if (drag == .client) return sendMouse(drag.client, zwin.EventKind.button_down, bit);
    if (drag != .none) return;
    const hit = hitTest(px, py);
    const w: *Win = switch (hit) {
        .none => return,
        .client => |c| c,
        .caption => |c| c,
        .button => |b| b.win,
        .edge => |e| e.win,
    };
    // a window with a modal one of its own: that one,
    // the click not given:
    if (modalOf(w)) |m| return activate(m);
    if (w.layer() != 2) activate(w); // the panel's clicks: not
    if (bit != 1) {
        if (hit == .client) sendMouse(w, zwin.EventKind.button_down, bit);
        return;
    }
    switch (hit) {
        .client => {
            drag = .{ .client = w };
            sendMouse(w, zwin.EventKind.button_down, bit);
        },
        .caption => {
            const now = zdos.millis();
            if (last_click.win == w and now - last_click.at < 500) {
                last_click = .{};
                toggleMaximize(w);
                return;
            }
            last_click = .{ .win = w, .at = now };
            if (!w.maximized) drag = .{ .move = .{ .win = w, .dx = px - w.frame.left, .dy = py - w.frame.top } };
        },
        .button => |b| {
            drag = .{ .button = .{ .win = w, .kind = b.kind } };
            hover = null;
            setHover(.{ .win = w, .kind = b.kind });
        },
        .edge => |e| drag = .{ .size = .{ .win = w, .edges = e.edges, .start = w.frame, .x = px, .y = py } },
        .none => {},
    }
}

fn release(bit: u32) void {
    if (dnd != null) {
        if (bit == 1) dndEnd(true);
        return;
    }
    switch (drag) {
        .client => |w| {
            sendMouse(w, zwin.EventKind.button_up, bit);
            if (buttons == 0) drag = .none;
            return;
        },
        .button => |d| {
            if (bit != 1) return;
            drag = .none;
            const on = if (hover) |h| h.win == d.win and h.kind == d.kind else false;
            damage(barOf(d.win));
            if (on) switch (d.kind) {
                .close => send(d.win, .{ .kind = zwin.EventKind.close }),
                .minimize => minimize(d.win),
                .maximize, .restore => toggleMaximize(d.win),
            };
            moved();
        },
        .move, .size => if (bit == 1) {
            drag = .none;
        },
        .none => {
            const hit = hitTest(px, py);
            if (hit == .client) sendMouse(hit.client, zwin.EventKind.button_up, bit);
        },
    }
}

// DRAG AND DROP (zwin.Op.drag_start): the data kept, the window
// under the pointer told as it goes, the source told the target's
// answers and the end. The data stays till the next drag.

const Dnd = struct {
    slot: usize, // the source's
    source: u32, // its window
    allowed: u32,
    format: u32,
    target: ?*Win = null,
    effect: u32 = 0, // the target's answer
};
var dnd: ?Dnd = null;
var dnd_data: std.ArrayListUnmanaged(u8) = .empty;
var dnd_format: u32 = 0;

// A drop's end: the source's drag_end held till the target answers
// Drop.done (its data taken), its program ends, or 2 minutes pass
const Ending = struct { slot: usize, source: u32, effect: u32, target_slot: usize, target: u32, until: u64 };
var ending: ?Ending = null;

fn endDrop() void {
    const e = ending orelse return;
    ending = null;
    zwin.post(&shared.slots[e.slot], .{ .kind = zwin.EventKind.drag_end, .window = e.source, .a = e.effect });
}

fn dndOp(i: usize, r: *const zwin.Request) ?zwin.Reply {
    switch (r.op) {
        zwin.Op.drag_start => {
            // an earlier drop's end, if still held:
            endDrop();
            // only while the left button is held on the window:
            const held_on = drag == .client and drag.client.id == r.window and drag.client.slot == i and buttons & 1 != 0;
            if (!held_on or dnd != null or switching) return .{ .status = zwin.Status.bad_request };
            const data: [*]const u8 = @ptrFromInt(r.ptr);
            dnd_data.clearRetainingCapacity();
            dnd_data.appendSlice(a, data[0..r.len]) catch return .{ .status = zwin.Status.no_memory };
            dnd_format = r.flags >> 8 & 0xFF;
            const allowed = r.flags & (zwin.Drop.copy | zwin.Drop.move | zwin.Drop.link);
            dnd = .{ .slot = i, .source = r.window, .allowed = allowed, .format = dnd_format };
            drag = .none; // the button's up is the drag's now
            damage(pointerRect());
            dndMoved();
            return .{};
        },
        zwin.Op.drag_answer => {
            if (r.flags & zwin.Drop.done != 0) {
                if (ending) |e| if (e.target_slot == i and e.target == r.window) endDrop();
                return .{};
            }
            const d = if (dnd) |*x| x else return .{};
            const to = d.target orelse return .{};
            if (to.id != r.window or to.slot != i) return .{};
            const effect = r.flags & d.allowed;
            if (effect != d.effect) {
                d.effect = effect;
                damage(pointerRect());
                dndToSource(.{ .kind = zwin.EventKind.drag_effect, .a = effect, .b = mods });
            }
            return .{};
        },
        zwin.Op.drag_data => {
            const out: [*]u8 = @ptrFromInt(r.ptr);
            const n = @min(r.len, dnd_data.items.len);
            @memcpy(out[0..n], dnd_data.items[0..n]);
            return .{ .len = dnd_data.items.len, .x = @intCast(dnd_format) };
        },
        zwin.Op.drag_cancel => {
            if (dnd) |d| if (d.slot == i) dndEnd(false);
            return .{};
        },
        else => return null,
    }
}

fn dndToSource(e: zwin.Event) void {
    const d = dnd orelse return;
    var ev = e;
    ev.window = d.source;
    zwin.post(&shared.slots[d.slot], ev);
}

fn dndEvent(w: *Win, kind: u32) void {
    const d = dnd orelse return;
    const cr = clientOf(w);
    send(w, .{ .kind = kind, .x = w.down(px - cr.left), .y = w.down(py - cr.top), .a = d.allowed | d.format << 8, .b = mods });
}

// The pointer moved (or the mods changed): the window under it told
fn dndMoved() void {
    const d = if (dnd) |*x| x else return;
    const now: ?*Win = switch (hitTest(px, py)) {
        .client => |c| c,
        else => null,
    };
    if (now != d.target) {
        if (d.target) |old| send(old, .{ .kind = zwin.EventKind.drag_leave });
        d.target = now;
        if (d.effect != 0) {
            d.effect = 0;
            damage(pointerRect());
            dndToSource(.{ .kind = zwin.EventKind.drag_effect, .a = 0, .b = mods });
        }
        if (now) |w| dndEvent(w, zwin.EventKind.drag_enter);
        return;
    }
    if (now) |w| dndEvent(w, zwin.EventKind.drag_over);
}

// Dropped (the button let go) or not: target and source told
fn dndEnd(dropped: bool) void {
    const d = dnd orelse return;
    var effect: u32 = 0;
    var waits = false;
    if (d.target) |to| {
        if (dropped and d.effect != 0) {
            effect = d.effect;
            dndEvent(to, zwin.EventKind.drag_drop);
            // the source told once the target has the data:
            endDrop();
            ending = .{ .slot = d.slot, .source = d.source, .effect = effect, .target_slot = to.slot, .target = to.id, .until = zdos.millis() + 120_000 };
            waits = true;
        } else send(to, .{ .kind = zwin.EventKind.drag_leave });
    }
    if (!waits) dndToSource(.{ .kind = zwin.EventKind.drag_end, .a = effect });
    dnd = null;
    damage(pointerRect());
    moved();
}

// Under the arrow: a page with + (copy), a page (move), a page
// with an arrow (link); a barred circle where nothing is taken
fn drawBadge(effect: u32, k: i32) void {
    const at = badgeAt();
    const x0 = at[0];
    const y0 = at[1];
    const n = 16;
    if (effect == 0) {
        // a circle and its bar, red on white:
        const c: f32 = 7.5;
        for (0..n) |yy| for (0..n) |xx| {
            const fx = @as(f32, @floatFromInt(xx)) - c;
            const fy = @as(f32, @floatFromInt(yy)) - c;
            const r = @sqrt(fx * fx + fy * fy);
            const bar = @abs(fx - fy) < 1.6 and r < 6.5;
            const col: ?u32 = if ((r > 4.6 and r < 7.0) or bar) 0xD01818 else if (r <= 4.6) 0xFFFFFF else if (r < 8.0) 0xFFFFFF else null;
            if (col) |v| screen.fill(Rect.xywh(x0 + @as(i32, @intCast(xx)) * k, y0 + @as(i32, @intCast(yy)) * k, k, k), v, screen.bounds());
        };
        return;
    }
    screen.fill(Rect.xywh(x0, y0, n * k, n * k), 0x000000, screen.bounds());
    screen.fill(Rect.xywh(x0 + k, y0 + k, (n - 2) * k, (n - 2) * k), 0xFFFFFF, screen.bounds());
    const mid = x0 + 7 * k;
    const midy = y0 + 7 * k;
    if (effect & zwin.Drop.copy != 0 and effect & zwin.Drop.move == 0) {
        screen.fill(Rect.xywh(x0 + 4 * k, midy, 8 * k, 2 * k), 0x000000, screen.bounds());
        screen.fill(Rect.xywh(mid, y0 + 4 * k, 2 * k, 8 * k), 0x000000, screen.bounds());
    } else if (effect & zwin.Drop.link != 0 and effect & zwin.Drop.move == 0) {
        // an arrow up and right:
        for (0..6) |j| {
            const jj: i32 = @intCast(j);
            screen.fill(Rect.xywh(x0 + (4 + jj) * k, y0 + (11 - jj) * k, 2 * k, 2 * k), 0x000000, screen.bounds());
        }
        screen.fill(Rect.xywh(x0 + 7 * k, y0 + 4 * k, 5 * k, 2 * k), 0x000000, screen.bounds());
        screen.fill(Rect.xywh(x0 + 10 * k, y0 + 4 * k, 2 * k, 5 * k), 0x000000, screen.bounds());
    }
}
