// The desktop: the Desktop folder's icons in a bottom window
const std = @import("std");
const ex = @import("../explorer.zig");
const panel = @import("panel.zig");
const files = @import("files.zig");
const menu = @import("menu.zig");
const popup = @import("popup.zig");
const actions = @import("actions.zig");
const dialog = @import("dialog.zig");
const ops = @import("ops.zig");
const wallpaper = @import("wallpaper.zig");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;

const Item = struct {
    name: [128]u8 = undefined,
    name_len: usize = 0,
    file: [128]u8 = undefined, // in the folder
    file_len: usize = 0,
    kind: ex.IconKind = .file,
    link: bool = false,
    icon: [300]u8 = undefined, // a shortcut's Icon=
    icon_len: usize = 0,
    rect: Rect = .{},
    selected: bool = false,
    shown: u2 = 0, // as last drawn: selected 1, drop target 2
};

var win: zwin.Window = undefined;
var items: [96]Item = undefined;
var count: usize = 0;
var anchor: usize = 0;
var cursor: usize = 0; // the keys' place
const Cmd = actions.Cmd;
var last_click: struct { i: ?usize = null, at: u64 = 0 } = .{};
var dir_buf: [400]u8 = undefined;
var dir: []const u8 = "";
var print: u64 = 0; // the folder as last read (files.fingerprint)
var due = false; // a change not looked at yet (a drag was on)

pub fn owns(id: u32) bool {
    return id == win.id;
}

pub fn create() !void {
    dir = ex.join(&dir_buf, ex.home, "Desktop");
    const h = ex.info.height - ex.s.px(panel.height); // beside the panel
    win = try ex.client.create("", 0, deskTop(), ex.info.width, h, zwin.Flag.popup | zwin.Flag.bottom);
    reload();
    // the keys' window while no other is open:
    ex.client.activate(&win) catch {};
}

// Tab from the panel: the desktop's icons, one selected
pub fn focusIn() void {
    ex.client.activate(&win) catch {};
    if (count == 0) return;
    for (items[0..count]) |it| if (it.selected) return;
    cursor = @min(cursor, count - 1);
    anchor = cursor;
    items[cursor].selected = true;
    update();
}

fn deskTop() i32 {
    return if (ex.config.panel_top) ex.s.px(panel.height) else 0;
}

pub fn relayout() void {
    const h = ex.info.height - ex.s.px(panel.height);
    ex.client.move(&win, 0, deskTop(), ex.info.width, h) catch {};
    paint();
}

// The folder's entries; shortcuts by their Name=. The names
// selected before stay selected
pub fn reload() void {
    if (ex.only_files) return; // no desktop in this EXPLORER
    const S = struct {
        var was: [items.len][128]u8 = undefined;
        var was_len: [items.len]usize = undefined;
    };
    const was = &S.was;
    const was_len = &S.was_len;
    var kept: usize = 0;
    for (items[0..count]) |*it| if (it.selected) {
        @memcpy(was[kept][0..it.file_len], it.file[0..it.file_len]);
        was_len[kept] = it.file_len;
        kept += 1;
    };
    count = 0;
    const d = zdos.openDir(dir) catch return paint();
    defer d.close();
    var h = std.hash.Wyhash.init(0);
    var e: zdos.DirEntry = undefined;
    while (d.next(&e) catch false) {
        const n = e.name();
        if (std.mem.eql(u8, n, ".") or std.mem.eql(u8, n, "..")) continue;
        files.hashEntry(&h, &e);
        if (count == items.len) continue;
        var it: Item = .{ .kind = ex.kindOf(n, e.is_dir) };
        it.file_len = @min(n.len, it.file.len);
        @memcpy(it.file[0..it.file_len], n[0..it.file_len]);
        var label = n;
        var sc: ex.Shortcut = undefined;
        if (std.ascii.endsWithIgnoreCase(n, ".LNT")) {
            var pb: [500]u8 = undefined;
            if (ex.readShortcut(ex.join(&pb, dir, n), &sc)) {
                label = sc.label();
                it.link = true;
                it.icon_len = sc.icon_len;
                @memcpy(it.icon[0..it.icon_len], sc.icon[0..it.icon_len]);
                const target = sc.targetPath();
                const st = zdos.stat(target) catch null;
                it.kind = ex.kindOf(target, if (st) |x| x.is_dir else false);
            }
        }
        it.name_len = @min(label.len, it.name.len);
        @memcpy(it.name[0..it.name_len], label[0..it.name_len]);
        for (0..kept) |k| {
            if (std.mem.eql(u8, was[k][0..was_len[k]], it.file[0..it.file_len])) it.selected = true;
        }
        items[count] = it;
        count += 1;
    }
    std.mem.sort(Item, items[0..count], {}, struct {
        fn lt(_: void, x: Item, y: Item) bool {
            if ((x.kind == .folder) != (y.kind == .folder)) return x.kind == .folder;
            return std.ascii.lessThanIgnoreCase(x.name[0..x.name_len], y.name[0..y.name_len]);
        }
    }.lt);
    print = h.final();
    if (cursor >= count) cursor = if (count > 0) count - 1 else 0;
    paint();
}

// Read again if the folder changed (moved: files.changesMoved)
pub fn refresh(moved: bool) void {
    if (ex.only_files) return;
    if (moved) due = true;
    if (!due) return;
    due = false;
    if (press != null or drop_item != null) {
        due = true;
        return;
    }
    if (files.fingerprint(dir) != print) reload();
}

fn layout() void {
    const s = ex.s;
    const cw = s.px(88);
    const ch = s.px(84);
    var x = s.px(8);
    var y = s.px(12);
    for (items[0..count]) |*it| {
        if (y + ch > win.surface.height) {
            y = s.px(12);
            x += cw + s.px(8);
        }
        it.rect = Rect.xywh(x, y, cw, ch);
        y += ch + s.px(4);
    }
}

pub fn paint() void {
    layout();
    paintIn(null);
}

// The icons whose look changed since drawn, over their wallpaper
fn update() void {
    var only = gdi.Region.init(ex.a);
    defer only.deinit();
    for (items[0..count], 0..) |it, i| {
        if (look(i) != it.shown) only.add(it.rect) catch return paint();
    }
    if (only.rects.items.len > 0) paintIn(&only);
}

fn look(i: usize) u2 {
    return @as(u2, @intFromBool(items[i].selected)) | @as(u2, if (drop_item == i) 2 else 0);
}

// part: those icons only (null: all)
fn paintIn(part: ?*const gdi.Region) void {
    const t = ex.t;
    const s = ex.s;
    const all = win.surface.bounds();
    var c = gdi.Canvas.init(&win.surface, part);
    const f = ex.font(Theme.small_size, t.text_weight) orelse return;
    if (part) |p| {
        for (p.rects.items) |r| wallpaper.draw(&c, r, win.x, win.y);
    } else wallpaper.draw(&c, all, win.x, win.y);
    for (items[0..count], 0..) |*it, i| {
        const r = it.rect;
        if (part) |p| if (!touches(p, r)) continue;
        it.shown = look(i);
        const sel = it.selected;
        if (sel) c.fillRound(r, @floatFromInt(s.px(gdi.Theme.radius)), t.selection);
        if (drop_item == i) c.frameRound(r, @floatFromInt(s.px(gdi.Theme.radius)), @floatFromInt(s.line(2)), t.focus);
        const isz = s.px(48);
        ex.iconOr(&c, it.icon[0..it.icon_len], it.kind, Rect.xywh(r.left + @divFloor(r.width() - isz, 2), r.top + s.px(6), isz, isz), it.link);
        const label = it.name[0..it.name_len];
        const lr = Rect{ .left = r.left + s.px(2), .top = r.top + s.px(56), .right = r.right - s.px(2), .bottom = r.bottom - s.px(4) };
        const lw = f.measure(label);
        ex.textIn(&c, f, lr, lr.left + @max(0, @divFloor(lr.width() - lw, 2)), label, if (sel) t.selection_text else t.text);
    }
    if (part) |p| {
        for (p.rects.items) |r| ex.client.present(&win, r.intersect(all)) catch {};
    } else ex.client.present(&win, all) catch {};
}

fn touches(p: *const gdi.Region, r: Rect) bool {
    for (p.rects.items) |q| if (!q.intersect(r).isEmpty()) return true;
    return false;
}

fn path(i: usize, buf: []u8) []const u8 {
    const it = &items[i];
    return ex.join(buf, dir, it.file[0..it.file_len]);
}

fn selection() [][]const u8 {
    var list: std.ArrayListUnmanaged([]const u8) = .empty;
    for (items[0..count], 0..) |it, i| {
        if (!it.selected) continue;
        var pb: [700]u8 = undefined;
        const p = ex.a.dupe(u8, path(i, &pb)) catch continue;
        list.append(ex.a, p) catch ex.a.free(p);
    }
    return list.toOwnedSlice(ex.a) catch &.{};
}

fn contextMenu(hit: ?usize, x: i32, y: i32) void {
    if (hit) |i| if (!items[i].selected) {
        for (items[0..count]) |*it| it.selected = false;
        items[i].selected = true;
    };
    if (hit == null) for (items[0..count]) |*it| {
        it.selected = false;
    };
    update();
    const sx = win.x + x;
    const sy = win.y + y;
    var n: usize = 0;
    for (items[0..count]) |it| n += @intFromBool(it.selected);
    if (n > 0) {
        var one: ?usize = null;
        for (items[0..count], 0..) |it, i| {
            if (it.selected) one = i;
        }
        const can_edit = n == 1 and actions.editable(items[one.?].file[0..items[one.?].file_len]);
        var list = [_]popup.Item{
            .{ .label = "Open", .id = Cmd.open, .bold = true, .enabled = n == 1 },
            .{ .label = "Edit", .id = Cmd.edit },
            .{ .separator = true },
            .{ .label = "Cut", .id = Cmd.cut },
            .{ .label = "Copy", .id = Cmd.copy },
            .{ .separator = true },
            .{ .label = "Delete", .id = Cmd.delete },
            .{ .label = "Rename", .id = Cmd.rename, .enabled = n == 1 },
            .{ .separator = true },
            .{ .label = "Properties", .id = Cmd.properties },
        };
        popup.open(if (can_edit) &list else actions.without(&list, 1), sx, sy, command);
    } else {
        popup.open(&.{
            .{ .label = "New folder", .id = Cmd.new_folder },
            .{ .label = "New text file", .id = Cmd.new_file },
            .{ .separator = true },
            .{ .label = "Paste", .id = Cmd.paste, .enabled = actions.canPaste() and !ops.busy() },
            .{ .label = "Refresh", .id = Cmd.refresh },
            .{ .separator = true },
            .{ .label = "Open the folder", .id = Cmd.open_window },
            .{ .label = "Settings...", .id = Cmd.settings },
        }, sx, sy, command);
    }
}

fn command(id: u32) void {
    const sel = selection();
    defer actions.freeList(sel);
    switch (id) {
        Cmd.open => if (sel.len == 1) ex.open(sel[0]),
        Cmd.cut, Cmd.copy => actions.hold(sel, id == Cmd.cut),
        Cmd.paste => actions.paste(dir, 0),
        Cmd.delete => actions.delete(sel, 0),
        Cmd.rename => if (sel.len == 1) actions.rename(sel[0]),
        Cmd.properties => actions.properties(sel),
        Cmd.edit => if (sel.len == 1) actions.editFile(sel[0]),
        Cmd.new_folder => actions.newFolder(dir),
        Cmd.new_file => actions.newFile(dir),
        Cmd.refresh => reload(),
        Cmd.open_window => files.openWindow(dir),
        Cmd.settings => dialog.settings("wallpaper"),
        else => {},
    }
}

pub fn event(e: zwin.Event) void {
    const K = zwin.EventKind;
    const M = zdos.Mod;
    switch (e.kind) {
        K.button_down => {
            menu.close();
            popup.close();
            var hit: ?usize = null;
            for (items[0..count], 0..) |it, i| {
                if (it.rect.contains(e.x, e.y)) hit = i;
            }
            if (e.a == 2) return contextMenu(hit, e.x, e.y);
            if (e.a != 1) return;
            const ctrl = e.b & (M.left_ctrl | M.right_ctrl) != 0;
            const shift = e.b & (M.left_shift | M.right_shift) != 0;
            if (hit) |i| {
                cursor = i;
                if (shift) {
                    if (!ctrl) for (items[0..count]) |*it| {
                        it.selected = false;
                    };
                    for (items[@min(anchor, i) .. @max(anchor, i) + 1]) |*it| it.selected = true;
                } else if (ctrl) {
                    items[i].selected = !items[i].selected;
                    anchor = i;
                } else if (!items[i].selected) {
                    for (items[0..count]) |*it| it.selected = false;
                    items[i].selected = true;
                    anchor = i;
                }
                press = .{ .x = e.x, .y = e.y, .i = i, .alone = !ctrl and !shift };
            } else if (!ctrl) for (items[0..count]) |*it| {
                it.selected = false;
            };
            update();
            const now = zdos.millis();
            if (hit != null and !ctrl and !shift and last_click.i == hit and now - last_click.at < 500) {
                last_click = .{};
                press = null;
                var pb: [700]u8 = undefined;
                ex.open(path(hit.?, &pb));
                return;
            }
            last_click = .{ .i = hit, .at = now };
        },
        K.mouse_move => if (press) |p| {
            if (@abs(e.x - p.x) > ex.s.px(4) or @abs(e.y - p.y) > ex.s.px(4)) startDrag();
        },
        K.button_up => if (e.a == 1) if (press) |p| {
            // a selected one pressed alone: alone now:
            press = null;
            if (p.alone and p.i < count) {
                for (items[0..count]) |*it| it.selected = false;
                items[p.i].selected = true;
                anchor = p.i;
                update();
            }
        },
        K.drag_enter, K.drag_over => {
            const was = drop_item;
            var buf: [700]u8 = undefined;
            const effect = dropAt(e, e.kind == K.drag_enter, &buf).effect;
            ex.client.dragAnswer(win.id, effect);
            if (effect == 0) drop_item = null;
            if (was != drop_item) update();
        },
        K.drag_leave => {
            actions.dragDone();
            if (drop_item != null) {
                drop_item = null;
                update();
            }
        },
        K.drag_drop => {
            var buf: [700]u8 = undefined;
            const r = dropAt(e, false, &buf);
            drop_item = null;
            update();
            actions.drop(actions.dragPaths(false), r.dir, r.effect, 0, win.id);
            actions.dragDone();
        },
        K.key_down => keys(e.a, e.b),
        else => {},
    }
}

// DRAG AND DROP: the selection dragged as its paths; a drop goes
// into the folder under the pointer, else the desktop's

const Press = struct { x: i32, y: i32, i: usize, alone: bool };
var press: ?Press = null;
var drop_item: ?usize = null;

fn startDrag() void {
    press = null;
    const sel = selection();
    defer actions.freeList(sel);
    if (sel.len == 0) return;
    var data: std.ArrayListUnmanaged(u8) = .empty;
    defer data.deinit(ex.a);
    for (sel, 0..) |p, i| {
        if (i > 0) data.append(ex.a, '\n') catch return;
        data.appendSlice(ex.a, p) catch return;
    }
    const D = zwin.Drop;
    ex.client.dragStart(win.id, data.items, D.copy | D.move | D.link, D.files) catch {};
}

fn dropAt(e: zwin.Event, fresh: bool, buf: []u8) struct { dir: []const u8, effect: u32 } {
    const paths = actions.dragPaths(fresh);
    drop_item = null;
    var to: []const u8 = dir;
    for (items[0..count], 0..) |it, i| {
        if (!it.rect.contains(e.x, e.y) or it.kind != .folder or it.link) continue;
        drop_item = i;
        to = path(i, buf);
    }
    return .{ .dir = to, .effect = actions.dropEffect(paths, to, e.a & 7, e.b) };
}

// Clicked, it's the active window: the selection's keys
fn keys(code: u32, mods: u32) void {
    const M = zdos.Mod;
    const ctrl = mods & (M.left_ctrl | M.right_ctrl) != 0;
    const shift = mods & (M.left_shift | M.right_shift) != 0;
    const alt = mods & (M.left_alt | M.right_alt) != 0;
    switch (code) {
        0xE048 => step(-1, shift),
        0xE050 => step(1, shift),
        0xE04B => step(-perColumn(), shift),
        0xE04D => step(perColumn(), shift),
        0x1C, 0xE01C => command(if (alt) Cmd.properties else Cmd.open),
        0xE053 => command(Cmd.delete),
        0x3C => command(Cmd.rename), // F2
        0x3F => reload(), // F5
        0xE05D => menuKey(),
        // on to the panel: Menu, Shift: the tray
        0x0F => panel.focusPart(if (shift) .tray else .menu),
        0x44 => if (shift) menuKey(), // Shift+F10
        else => {
            if (!ctrl) return;
            switch (zdos.win32.virtualKey(@truncate(code))) {
                'A' => {
                    for (items[0..count]) |*it| it.selected = true;
                    update();
                },
                'C' => command(Cmd.copy),
                'X' => command(Cmd.cut),
                'V' => command(Cmd.paste),
                else => {},
            }
        },
    }
}

fn perColumn() isize {
    if (count == 0) return 1;
    var n: isize = 0;
    for (items[0..count]) |it| {
        if (it.rect.left != items[0].rect.left) break;
        n += 1;
    }
    return n;
}

// The selection by d from the anchor; Shift: a range
fn step(d: isize, shift: bool) void {
    if (count == 0) return;
    const any = for (items[0..count]) |it| {
        if (it.selected) break true;
    } else false;
    const last: isize = @intCast(count - 1);
    const from: isize = @intCast(@min(cursor, count - 1));
    const to: usize = @intCast(if (any) std.math.clamp(from + d, 0, last) else 0);
    for (items[0..count]) |*it| it.selected = false;
    if (shift and any) {
        const lo = @min(anchor, to);
        const hi = @max(anchor, to);
        for (items[lo .. hi + 1]) |*it| it.selected = true;
    } else anchor = to;
    cursor = to;
    items[to].selected = true;
    update();
}

fn menuKey() void {
    var at: ?usize = null;
    for (items[0..count], 0..) |it, i| {
        if (it.selected) at = i;
    }
    const r = if (at) |i| items[i].rect else Rect.xywh(@divFloor(win.surface.width, 2), @divFloor(win.surface.height, 2), 0, 0);
    contextMenu(at, r.left + @divFloor(r.width(), 2), r.top + @divFloor(r.height(), 2));
}
