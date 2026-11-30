// The menu: every user's Menu\Programs (\SYSTEM) and the user's
// together, subfolders opened in place
const std = @import("std");
const ex = @import("../explorer.zig");
const panel = @import("panel.zig");
const files = @import("files.zig");
const dialog = @import("dialog.zig");
const popup = @import("popup.zig");
const actions = @import("actions.zig");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;

const Action = enum { open, folder, back, files, console, settings, lock, logoff, shutdown, restart, separator };

const Row = struct {
    action: Action,
    label: [128]u8 = undefined,
    label_len: usize = 0,
    path: [400]u8 = undefined, // open: what; folder: its name
    path_len: usize = 0,
    kind: ex.IconKind = .file,
    link: bool = false,
    icon: [300]u8 = undefined, // a shortcut's Icon=
    icon_len: usize = 0,

    fn text(r: *const Row) []const u8 {
        return r.label[0..r.label_len];
    }
};

var win: ?zwin.Window = null;
var rows: std.ArrayListUnmanaged(Row) = .empty;
var sub_buf: [300]u8 = undefined; // the folder shown, under Programs
var sub_len: usize = 0;
var hot: ?usize = null;
var opened_at: u64 = 0;
// The row chosen on the screen: the next folder's first row there
// when it fits, so the pointer need not chase a shorter menu
var anchor: ?i32 = null;
var menu_y: i32 = 0;

pub fn owns(id: u32) bool {
    return if (win) |w| w.id == id else false;
}

pub fn isOpen() bool {
    return win != null;
}

pub fn toggle() void {
    if (win != null) return close();
    sub_len = 0;
    anchor = null;
    openMenu();
}

pub fn close() void {
    if (win) |*w| ex.client.destroy(w);
    win = null;
    hot = null;
    panel.paintMenu();
}

// Another window active: the menu closes (not just after opening)
pub fn windowsChanged() void {
    if (win == null or zdos.millis() - opened_at < 300 or popup.isOpen()) return;
    var all: [96]zwin.WinInfo = undefined;
    const got = ex.client.windows(&all) catch return;
    for (got) |w| {
        if (w.state & zwin.WinState.active != 0 and owns(w.id)) return;
    }
    close();
}

fn add(action: Action, label: []const u8, path: []const u8) *Row {
    rows.append(ex.a, .{ .action = action }) catch return &rows.items[rows.items.len - 1];
    const r = &rows.items[rows.items.len - 1];
    r.label_len = @min(label.len, r.label.len);
    @memcpy(r.label[0..r.label_len], label[0..r.label_len]);
    r.path_len = @min(path.len, r.path.len);
    @memcpy(r.path[0..r.path_len], path[0..r.path_len]);
    return r;
}

fn rowsFor() void {
    rows.clearRetainingCapacity();
    const sub = sub_buf[0..sub_len];
    if (sub_len > 0) _ = add(.back, std.fs.path.basenameWindows(sub), "");
    var sys_buf: [64]u8 = undefined;
    var user_buf: [400]u8 = undefined;
    const roots = [_][]const u8{
        std.fmt.bufPrint(&sys_buf, "{c}:\\SYSTEM\\Menu\\Programs", .{ex.drive}) catch "",
        ex.join(&user_buf, ex.home, "Menu\\Programs"),
    };
    const first = rows.items.len;
    for (roots) |root| {
        var db: [700]u8 = undefined;
        const dir = if (sub_len > 0) ex.join(&db, root, sub) else root;
        var dcopy: [700]u8 = undefined;
        @memcpy(dcopy[0..dir.len], dir);
        const d = zdos.openDir(dcopy[0..dir.len]) catch continue;
        defer d.close();
        var e: zdos.DirEntry = undefined;
        while (d.next(&e) catch false) {
            const n = e.name();
            if (std.mem.eql(u8, n, ".") or std.mem.eql(u8, n, "..")) continue;
            var pb: [800]u8 = undefined;
            const full = ex.join(&pb, dcopy[0..dir.len], n);
            if (e.is_dir) {
                // a folder in both: once:
                const dup = for (rows.items[first..]) |r| {
                    if (r.action == .folder and std.ascii.eqlIgnoreCase(r.text(), n)) break true;
                } else false;
                if (!dup) add(.folder, n, n).kind = .folder;
                continue;
            }
            var label = std.fs.path.stem(n);
            var sc: ex.Shortcut = undefined;
            sc.icon_len = 0;
            var kind = ex.kindOf(n, false);
            const link = std.ascii.endsWithIgnoreCase(n, ".LNT");
            if (link and ex.readShortcut(full, &sc)) {
                label = sc.label();
                kind = ex.kindOf(sc.targetPath(), false);
            }
            // the user's wins over every user's of the same name:
            for (rows.items[first..], 0..) |*r, k| {
                if (r.action == .open and std.ascii.eqlIgnoreCase(r.text(), label)) {
                    _ = rows.orderedRemove(first + k);
                    break;
                }
            }
            const r = add(.open, label, full);
            r.kind = kind;
            r.link = link;
            r.icon_len = if (link) sc.icon_len else 0;
            @memcpy(r.icon[0..r.icon_len], sc.icon[0..r.icon_len]);
        }
    }
    std.mem.sort(Row, rows.items[first..], {}, struct {
        fn lt(_: void, x: Row, y: Row) bool {
            if ((x.action == .folder) != (y.action == .folder)) return x.action == .folder;
            return std.ascii.lessThanIgnoreCase(x.text(), y.text());
        }
    }.lt);
    if (sub_len > 0) return;
    _ = add(.separator, "", "");
    add(.files, "Files", "").kind = .folder;
    add(.console, "Console", "").kind = .program;
    _ = add(.separator, "", "");
    _ = add(.settings, "Settings...", "");
    _ = add(.separator, "", "");
    if (isSession()) {
        _ = add(.lock, "Lock\tWin+L", "");
        _ = add(.logoff, "Log off", "");
    }
    _ = add(.restart, "Restart", "");
    _ = add(.shutdown, "Shut down", "");
}

fn isSession() bool {
    var buf: [64]u8 = undefined;
    return (ex.client.getSession(&buf) catch &.{}).len > 0;
}

fn rowH(r: *const Row) i32 {
    return if (r.action == .separator) ex.s.px(9) else ex.s.px(Theme.row_height + 4);
}

fn openMenu() void {
    rowsFor();
    const s = ex.s;
    const f = ex.ui() orelse return;
    var w: i32 = s.px(190);
    var h: i32 = s.px(8);
    for (rows.items) |*r| {
        h += rowH(r);
        w = @max(w, f.measure(r.text()) + s.px(80));
    }
    const top = if (ex.config.panel_top) s.px(panel.height) else 0;
    const bottom = if (ex.config.panel_top) ex.info.height else ex.info.height - s.px(panel.height);
    // panel below: taller, the rows from the top; above: lower down
    const below = !ex.config.panel_top;
    if (anchor) |a| {
        if (below) h = @max(h, bottom - a + s.px(4));
    }
    h = @min(h, ex.info.height - s.px(panel.height + 8));
    // from the panel's left end, toward the screen's middle:
    const mb = panel.menuButton();
    var y = if (below) bottom - h else top;
    if (anchor) |a| {
        if (!below) y = std.math.clamp(a - s.px(4), top, @max(top, bottom - h));
    }
    menu_y = y;
    win = ex.client.create("", mb.left, y, w, h, zwin.Flag.popup | zwin.Flag.top) catch return;
    opened_at = zdos.millis();
    ex.client.activate(&win.?) catch {};
    paint();
}

fn reopen() void {
    if (win) |*w| ex.client.destroy(w);
    win = null;
    openMenu();
    panel.paintMenu();
}

fn rowRect(i: usize) Rect {
    const s = ex.s;
    var y = s.px(4);
    for (rows.items[0..i]) |*r| y += rowH(r);
    return Rect.xywh(s.px(4), y, win.?.surface.width - s.px(8), rowH(&rows.items[i]));
}

fn paint() void {
    const w = &(win orelse return);
    const t = ex.t;
    const s = ex.s;
    var c = gdi.Canvas.init(&w.surface, null);
    const all = w.surface.bounds();
    c.fill(all, t.field);
    c.frame(all, s.line(1), t.border);
    const f = ex.ui() orelse return;
    for (rows.items, 0..) |*r, i| {
        const rr = rowRect(i);
        if (r.action == .separator) {
            c.fill(.{ .left = rr.left + s.px(4), .top = rr.top + s.px(4), .right = rr.right - s.px(4), .bottom = rr.top + s.px(4) + s.line(1) }, t.border);
            continue;
        }
        const is_hot = hot == i;
        if (is_hot) c.fillRound(rr, @floatFromInt(s.px(Theme.radius)), t.selection);
        const ink = if (is_hot) t.selection_text else t.text;
        var x = rr.left + s.px(10);
        if (r.action == .open or r.action == .folder or r.action == .files or r.action == .console) {
            const isz = s.px(18);
            ex.iconOr(&c, r.icon[0..r.icon_len], r.kind, Rect.xywh(x, rr.top + @divFloor(rr.height() - isz, 2), isz, isz), false);
            x += isz + s.px(10);
        }
        if (r.action == .back) {
            chevron(&c, x + s.px(4), rr.top + @divFloor(rr.height(), 2), ink, true);
            x += s.px(16);
        }
        const tab = std.mem.indexOfScalar(u8, r.text(), '\t');
        ex.textIn(&c, f, rr, x, if (tab) |k| r.text()[0..k] else r.text(), ink);
        if (tab) |k| {
            const keys = r.text()[k + 1 ..];
            ex.textIn(&c, f, rr, rr.right - s.px(10) - f.measure(keys), keys, if (is_hot) ink else t.text_dim);
        }
        if (r.action == .folder) chevron(&c, rr.right - s.px(14), rr.top + @divFloor(rr.height(), 2), ink, false);
    }
    ex.client.present(w, all) catch {};
}

fn chevron(c: *gdi.Canvas, x: i32, y: i32, color: u32, left: bool) void {
    const h: f32 = @floatFromInt(ex.s.px(4));
    const fx: f32 = @as(f32, @floatFromInt(x)) + 0.5;
    const fy: f32 = @as(f32, @floatFromInt(y)) + 0.5;
    const d: f32 = if (left) -h / 2 else h / 2;
    c.polyline(&.{ .{ fx - d, fy - h }, .{ fx + d, fy }, .{ fx - d, fy + h } }, @round(@max(1, ex.s.size(1.25))), color);
}

fn at(y: i32) ?usize {
    for (rows.items, 0..) |r, i| {
        if (r.action == .separator) continue;
        const rr = rowRect(i);
        if (y >= rr.top and y < rr.bottom) return i;
    }
    return null;
}

pub fn event(e: zwin.Event) void {
    const K = zwin.EventKind;
    switch (e.kind) {
        K.mouse_move => {
            const h = at(e.y);
            if (h != hot) {
                hot = h;
                paint();
            }
        },
        K.mouse_leave => {
            hot = null;
            paint();
        },
        K.button_up => if (at(e.y)) |i| {
            if (e.a == 1) choose(i);
            if (e.a == 2) contextMenu(i, e.x, e.y);
        },
        K.key_down => switch (e.a) {
            0x01 => close(),
            0xE048, 0xE050 => {
                const n = rows.items.len;
                var i: usize = hot orelse (if (e.a == 0xE048) 0 else n - 1);
                for (0..n) |_| {
                    i = if (e.a == 0xE048) (if (i == 0) n - 1 else i - 1) else (i + 1) % n;
                    if (rows.items[i].action != .separator) break;
                }
                hot = i;
                paint();
            },
            0x1C, 0xE01C => if (hot) |i| choose(i),
            0x0E => if (sub_len > 0) choose(0),
            // the menu key, Shift+F10, the row's menu:
            0xE05D, 0x44 => if (hot) |i| {
                if (e.a == 0x44 and e.b & (zdos.Mod.left_shift | zdos.Mod.right_shift) == 0) return;
                const rr = rowRect(i);
                contextMenu(i, rr.left + ex.s.px(24), rr.bottom);
            },
            else => {},
        },
        K.activate => if (e.a == 0 and zdos.millis() - opened_at > 300 and !popup.isOpen()) close(),
        else => {},
    }
}

// THE RIGHT BUTTON on a program or shortcut: Open, Edit (a
// shortcut or script, in the text editor), Properties (a
// shortcut's with its target's)
var picked: [400]u8 = undefined;
var picked_len: usize = 0;

fn contextMenu(i: usize, x: i32, y: i32) void {
    const r = &rows.items[i];
    const w = win orelse return;
    if (r.action != .open) return;
    picked_len = r.path_len;
    @memcpy(picked[0..picked_len], r.path[0..r.path_len]);
    hot = i;
    paint();
    const Cmd = actions.Cmd;
    var list = [_]popup.Item{
        .{ .label = "Open", .id = Cmd.open, .bold = true },
        .{ .label = "Edit", .id = Cmd.edit },
        .{ .separator = true },
        .{ .label = "Properties", .id = Cmd.properties },
    };
    const p = picked[0..picked_len];
    popup.open(if (actions.editable(p)) &list else actions.without(&list, 1), w.x + x, w.y + y, command);
}

fn command(id: u32) void {
    const p = picked[0..picked_len];
    close();
    const Cmd = actions.Cmd;
    switch (id) {
        Cmd.open => ex.open(p),
        Cmd.edit => actions.editFile(p),
        Cmd.properties => actions.properties(&.{p}),
        else => {},
    }
}

fn choose(i: usize) void {
    const r = rows.items[i];
    switch (r.action) {
        .folder => {
            const name = r.path[0..r.path_len];
            const sep: []const u8 = if (sub_len > 0) "\\" else "";
            const next = std.fmt.bufPrint(sub_buf[sub_len..], "{s}{s}", .{ sep, name }) catch return;
            sub_len += next.len;
            hot = null;
            anchor = menu_y + rowRect(i).top;
            return reopen();
        },
        .back => {
            sub_len = if (std.mem.lastIndexOfScalar(u8, sub_buf[0..sub_len], '\\')) |k| k else 0;
            hot = null;
            anchor = menu_y + rowRect(i).top;
            return reopen();
        },
        .separator => return,
        else => {},
    }
    close();
    switch (r.action) {
        .open => ex.open(r.path[0..r.path_len]),
        .files => files.openWindow(ex.home),
        .console => {
            var cb: [40]u8 = undefined;
            ex.run(std.fmt.bufPrint(&cb, "{c}:\\APPS\\CONSOLE.APP", .{ex.drive}) catch return, "", ex.home);
        },
        .settings => dialog.settings(),
        .lock => ex.client.lockScreen() catch {},
        .logoff => ex.quit = true,
        .shutdown => zdos.table().system.shutdown(),
        .restart => zdos.table().system.restart(),
        else => {},
    }
}
