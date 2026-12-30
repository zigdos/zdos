// OPEN WITH: asks for an app when a file type has none or lost it
const std = @import("std");
const ex = @import("../explorer.zig");
const files = @import("files.zig");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");
const uikit = @import("../zdos/ui.zig");
const filedialog = @import("../zdos/filedialog.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const assoc = zdos.assoc;
const a = ex.a;

const width = 400; // logical
const height = 336;
const pad = 18;
const max_apps = 64;
const max_types = 256; // associations read for their apps

const App = struct {
    cmd: [400]u8 = undefined, // as in the registry: "C:\APPS\KILO.APP" "%1"
    cmd_len: usize = 0,
    program: [300]u8 = undefined,
    program_len: usize = 0,

    fn path(p: *const App) []const u8 {
        return p.program[0..p.program_len];
    }

    fn label(p: *const App) []const u8 {
        return std.fs.path.stem(std.fs.path.basenameWindows(p.path()));
    }
};

const State = struct {
    win: zwin.Window,
    ui: uikit.Ui,
    file: [700]u8 = undefined,
    file_len: usize = 0,
    apps: [max_apps]App = undefined,
    count: usize = 0,
    list: usize = 0,
    always: usize = 0,
    browse: usize = 0,
    ok: usize = 0,
    cancel: usize = 0,

    fn path(st: *const State) []const u8 {
        return st.file[0..st.file_len];
    }

    // "txt"; null: none, or too long for the registry list
    fn extension(st: *const State) ?[]const u8 {
        const ext = std.fs.path.extension(std.fs.path.basenameWindows(st.path()));
        return if (ext.len > 1 and ext.len <= 33) ext[1..] else null;
    }
};

var state: ?*State = null;

pub fn isOpen() bool {
    return state != null;
}

pub fn owns(id: u32) bool {
    const st = state orelse return false;
    return st.win.id == id;
}

pub fn open(file: []const u8) void {
    close();
    const st = a.create(State) catch return;
    st.* = .{ .win = undefined, .ui = ex.host().newUi() };
    if (file.len > st.file.len) return a.destroy(st);
    st.file_len = file.len;
    @memcpy(st.file[0..file.len], file);
    st.win = ex.host().window("Open with", width, height) orelse return a.destroy(st);
    st.ui.window = &st.win;
    state = st;
    findApps(st);
    st.list = st.ui.add(.{ .kind = .list, .source = .{ .ctx = st, .count = appCount, .cell = appCell, .icon = appIcon } });
    var w: uikit.Widget = .{ .kind = .check, .enabled = st.extension() != null };
    w.set("Open this file type with this app");
    st.always = st.ui.add(w);
    st.browse = button(st, "Browse...", false);
    st.ok = button(st, "Open", true);
    st.cancel = button(st, "Cancel", false);
    st.ui.get(st.ok).enabled = false;
    st.ui.setFocus(st.list);
    layout(st);
    ex.client.show(&st.win, true) catch {};
    paint(st);
}

pub fn close() void {
    const st = state orelse return;
    // its Browse too:
    filedialog.close();
    ex.client.destroy(&st.win);
    st.ui.deinit();
    a.destroy(st);
    state = null;
}

fn button(st: *State, label: []const u8, default: bool) usize {
    var w: uikit.Widget = .{ .kind = .button, .default = default };
    w.set(label);
    return st.ui.add(w);
}

// THE APPS: those of registered file types, and the text editors

fn findApps(st: *State) void {
    if (a.alloc(assoc.Entry, max_types)) |list| {
        defer a.free(list);
        for (list[0..assoc.list(list, false)]) |*e| _ = addApp(st, e.cmd());
    } else |_| {}
    for ([_][]const u8{ "LITE", "KILO" }) |name| {
        var pb: [300]u8 = undefined;
        if (ex.findProgram(name, &pb)) |p| _ = addProgram(st, p);
    }
    std.sort.insertion(App, st.apps[0..st.count], {}, struct {
        fn lt(_: void, x: App, y: App) bool {
            return std.ascii.lessThanIgnoreCase(x.label(), y.label());
        }
    }.lt);
}

// Its row (the one it has, if listed); null: missing, or no room
fn addApp(st: *State, cmd: []const u8) ?usize {
    var p: App = .{};
    if (cmd.len > p.cmd.len) return null;
    p.program_len = assoc.programOf(cmd, &p.program).len;
    for (st.apps[0..st.count], 0..) |*x, i| {
        if (std.ascii.eqlIgnoreCase(x.path(), p.path())) return i;
    }
    if (p.program_len == 0 or st.count == max_apps) return null;
    const info = zdos.stat(p.path()) catch return null;
    if (info.is_dir) return null;
    p.cmd_len = cmd.len;
    @memcpy(p.cmd[0..cmd.len], cmd);
    st.apps[st.count] = p;
    st.count += 1;
    return st.count - 1;
}

fn addProgram(st: *State, program: []const u8) ?usize {
    var b: [400]u8 = undefined;
    return addApp(st, std.fmt.bufPrint(&b, "\"{s}\" \"%1\"", .{program}) catch return null);
}

fn appCount(ctx: *anyopaque) usize {
    const st: *State = @ptrCast(@alignCast(ctx));
    return st.count;
}

fn appCell(ctx: *anyopaque, row: usize, _: usize, _: []u8) []const u8 {
    const st: *State = @ptrCast(@alignCast(ctx));
    return st.apps[row].label();
}

fn appIcon(_: *anyopaque, _: usize) ?gdi.icons.Kind {
    return .program;
}

// Chosen by Browse: listed and selected
fn browsed(program: []const u8) void {
    const st = state orelse return;
    if (addProgram(st, program)) |row| {
        st.ui.select(st.list, row);
        st.ui.get(st.ok).enabled = true;
        st.ui.setFocus(st.ok);
    }
    paint(st);
}

fn accept(st: *State) void {
    const row = st.ui.get(st.list).sel orelse return;
    const p = st.apps[row];
    const cmd = p.cmd[0..p.cmd_len];
    if (st.ui.get(st.always).checked) if (st.extension()) |ext| {
        if (!assoc.setExtension(ext, cmd)) files.setStatusOf(0, "Cannot save the file type");
    };
    var pb: [300]u8 = undefined;
    var ab: [900]u8 = undefined;
    const line = assoc.split(cmd, st.path(), &pb, &ab);
    close();
    if (line) |l| ex.run(l.program, l.args, null);
}

// LAYOUT

fn layout(st: *State) void {
    const s = ex.s;
    ex.host().resize(&st.win, width, height);
    const W = s.px(width);
    const H = s.px(height);
    const m = s.px(pad);
    const bw = s.px(75);
    const bh = s.px(Theme.button_height);
    const rh = s.px(Theme.row_height + 4);
    const by = H - m - bh;
    const cy = by - s.px(12) - rh;
    st.ui.get(st.list).rect = .{ .left = m, .top = m + rh + s.px(4), .right = W - m, .bottom = cy - s.px(8) };
    st.ui.get(st.always).rect = Rect.xywh(m, cy, W - 2 * m, rh);
    st.ui.get(st.browse).rect = Rect.xywh(m, by, s.px(90), bh);
    st.ui.get(st.cancel).rect = Rect.xywh(W - m - bw, by, bw, bh);
    st.ui.get(st.ok).rect = Rect.xywh(W - m - 2 * bw - s.px(8), by, bw, bh);
}

pub fn relayout() void {
    const st = state orelse return;
    layout(st);
    paint(st);
}

fn paint(st: *State) void {
    paintIn(st, null);
}

// The window, or only what a hover changed
fn paintIn(st: *State, part: ?Rect) void {
    const s = ex.s;
    st.ui.t = ex.t;
    st.ui.s = s;
    var only = gdi.Region.init(a);
    defer only.deinit();
    if (part) |r| only.set(r) catch return;
    var c = gdi.Canvas.init(&st.win.surface, if (part != null) &only else null);
    const all = st.win.surface.bounds();
    c.fill(all, ex.t.background);
    const f = ex.ui() orelse return;
    const m = s.px(pad);
    var b: [800]u8 = undefined;
    const text = std.fmt.bufPrint(&b, "Choose an app to open {s}", .{std.fs.path.basenameWindows(st.path())}) catch "Choose an app";
    ex.textIn(&c, f, Rect.xywh(m, m, all.width() - 2 * m, s.px(Theme.row_height)), m, text, ex.t.text);
    st.ui.draw(&c);
    ex.client.present(&st.win, if (part) |r| r.intersect(all) else all) catch {};
}

pub fn event(e: zwin.Event) void {
    const st = state orelse return;
    const K = zwin.EventKind;
    switch (e.kind) {
        K.close => return close(),
        K.size => {
            ex.client.refresh(&st.win) catch {};
            return paint(st);
        },
        else => {},
    }
    switch (st.ui.event(e)) {
        .none, .header => {},
        .redraw => if (st.ui.takeHover()) |r| paintIn(st, r) else paint(st),
        .changed => {
            st.ui.get(st.ok).enabled = st.ui.get(st.list).sel != null;
            paint(st);
        },
        .enter, .activate => accept(st),
        .escape => close(),
        .pressed => |i| {
            if (i == st.ok) return accept(st);
            if (i == st.cancel) return close();
            if (i == st.browse) {
                var b: [16]u8 = undefined;
                const start = std.fmt.bufPrint(&b, "{c}:\\APPS", .{ex.drive}) catch "";
                filedialog.open(ex.host(), .{ .title = "Choose an app", .filters = &.{.{ .label = "Programs", .exts = "APP,EXE" }}, .start = start }, &browsed);
            }
            paint(st);
        },
    }
}
