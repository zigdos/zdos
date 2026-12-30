// File manager windows; the path "" is the drives' list, up from
// a drive's root
const std = @import("std");
const ex = @import("../explorer.zig");
const actions = @import("actions.zig");
const popup = @import("popup.zig");
const ops = @import("ops.zig");
const dialog = @import("dialog.zig");
const zdos = @import("../zdos/zdos.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");
const uikit = @import("../zdos/ui.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const a = ex.a;
const Cmd = actions.Cmd;

const Entry = struct {
    name: [256]u8 = undefined,
    len: usize = 0,
    is_dir: bool = false,
    size: u64 = 0,
    time: zdos.Time = undefined,
    selected: bool = false,
    drive: u8 = 0, // the drives' list: its letter
    free: u64 = 0, // a drive's room

    fn text(e: *const Entry) []const u8 {
        return e.name[0..e.len];
    }
};

// By what the entries go, folders first; the same: by name
const Sort = enum { name, size, date };
// the folder menu's Sort by items: sort_id + @intFromEnum
const sort_id: u32 = 100;

fn timeKey(t: zdos.Time) u64 {
    return @as(u64, t.year) << 40 | @as(u64, t.month) << 32 | @as(u64, t.day) << 24 | @as(u64, t.hour) << 16 | @as(u64, t.minute) << 8 | t.second;
}

fn sortEntries(fm: *Fm) void {
    const Ctx = struct {
        by: Sort,
        desc: bool,
        fn lt(c: @This(), x: Entry, y: Entry) bool {
            if (x.is_dir != y.is_dir) return x.is_dir;
            const order: std.math.Order = switch (c.by) {
                .name => .eq,
                .size => std.math.order(x.size, y.size),
                .date => if (x.drive != 0) std.math.order(x.free, y.free) else std.math.order(timeKey(x.time), timeKey(y.time)),
            };
            // drives by their letter (their label only shown with it):
            const by_name = if (x.drive != 0 and y.drive != 0) std.math.order(x.drive, y.drive) else orderNames(x.text(), y.text());
            const o = if (order != .eq) order else by_name;
            return if (c.desc) o == .gt else o == .lt;
        }
        fn orderNames(x: []const u8, y: []const u8) std.math.Order {
            if (std.ascii.lessThanIgnoreCase(x, y)) return .lt;
            if (std.ascii.lessThanIgnoreCase(y, x)) return .gt;
            return .eq;
        }
    };
    std.mem.sort(Entry, fm.entries.items, Ctx{ .by = fm.sort, .desc = fm.descending }, Ctx.lt);
}

// By another key (dates: newest first), the same one reversed
fn sortBy(fm: *Fm, by: Sort) void {
    if (fm.sort == by) fm.descending = !fm.descending else {
        fm.sort = by;
        fm.descending = by == .date;
    }
    sortEntries(fm);
    fm.cursor = null;
    paint(fm);
}

// The details' header: the column under x
fn columnAt(fm: *Fm, x: i32) Sort {
    const e = edges(fm);
    if (x >= e[1]) return .date;
    if (x >= e[0]) return .size;
    return .name;
}

// The columns' right edges: name, size, date
fn edges(fm: *Fm) [3]i32 {
    const s = ex.s;
    const lr = listRect(fm);
    const right = contentRight(fm);
    const size_w = s.px(fm.size_w);
    const date_w = s.px(fm.date_w);
    const name_w = if (fm.name_w > 0) s.px(fm.name_w) else @max(s.px(120), right - lr.left - size_w - date_w);
    const e0 = lr.left + name_w;
    return .{ e0, e0 + size_w, e0 + size_w + date_w };
}

// The header's column edge near x (dragged to resize)
fn edgeAt(fm: *Fm, x: i32) ?usize {
    const grip = ex.s.px(5);
    for (edges(fm), 0..) |e, i| {
        if (x >= e - grip and x <= e + grip) return i;
    }
    return null;
}

fn resizeColumn(fm: *Fm, k: usize, x: i32) void {
    const s = ex.s;
    const e = edges(fm);
    // the name keeps its width from now on (else it would take what
    // the others give up, their edges staying put):
    if (fm.name_w == 0) fm.name_w = @divTrunc((e[0] - listRect(fm).left) * 96, @as(i32, @intCast(@max(1, s.dpi))));
    const left = if (k == 0) listRect(fm).left else e[k - 1];
    const px96 = @divTrunc((x - left) * 96, @as(i32, @intCast(@max(1, s.dpi))));
    switch (k) {
        0 => fm.name_w = @max(80, px96),
        1 => fm.size_w = @max(40, px96),
        else => fm.date_w = @max(60, px96),
    }
}

fn headRect(fm: *Fm) ?Rect {
    if (fm.icons) return null;
    const lr = listRect(fm);
    return Rect.xywh(lr.left, lr.top, lr.width(), headH());
}

// A drag in the list: the scroll bar's thumb (grabbed this far below
// its top), or a column's right edge (0 name, 1 size, 2 date)
const Drag = union(enum) { none, thumb: i32, column: usize };

// A press on an entry, until it moves far enough to drag it (or
// is let go: a selected one pressed alone then selected alone)
const Press = struct { x: i32, y: i32, i: usize, alone: bool };

const Place = struct { label: [64]u8 = undefined, len: usize = 0, path: [300]u8 = undefined, path_len: usize = 0, kind: ex.IconKind };

const Fm = struct {
    win: zwin.Window,
    ui: uikit.Ui,
    path: [400]u8 = undefined,
    path_len: usize = 0,
    back: std.ArrayListUnmanaged([]u8) = .empty,
    entries: std.ArrayListUnmanaged(Entry) = .empty,
    cursor: ?usize = null, // the focused entry
    anchor: usize = 0, // Shift's other end
    top: usize = 0, // the first row (or icon row) shown
    icons: bool = false,
    sort: Sort = .name,
    descending: bool = false,
    status: [160]u8 = undefined,
    status_len: usize = 0,
    places: [32]Place = undefined,
    place_count: usize = 0,
    last_click: struct { i: ?usize = null, at: u64 = 0 } = .{},
    // the details' columns (px at 96 DPI); name 0: what is left
    name_w: i32 = 0,
    size_w: i32 = 100,
    date_w: i32 = 150,
    drag: Drag = .none,
    press: ?Press = null,
    opened: bool = false, // a folder (or the drives) shown
    // a drag over this window: the entry or place it would go into
    drop_entry: ?usize = null,
    drop_place: ?usize = null,
    hot_place: ?usize = null, // under the pointer
    // the keys' part when no widget has them: the places, else
    // the list; the place there
    on_places: bool = false,
    place_cursor: usize = 0,
    b_back: usize = 0,
    b_up: usize = 0,
    f_path: usize = 0,
    b_view: usize = 0,
    b_cancel: usize = 0,
    print: u64 = 0, // the listing as last read (fingerprint)

    fn dir(fm: *const Fm) []const u8 {
        return fm.path[0..fm.path_len];
    }

    // The drives' list
    fn atDrives(fm: *const Fm) bool {
        return fm.path_len == 0;
    }
};

var windows: std.ArrayListUnmanaged(*Fm) = .empty;
var resize_pointer = false; // ZWIN shows resizing's pointer (a column edge)

// Resizing's pointer over a column's edge or while one is dragged
fn pointerFor(fm: *Fm, x: i32, y: i32) void {
    const want = fm.drag == .column or (if (headRect(fm)) |hr| hr.contains(x, y) and edgeAt(fm, x) != null else false);
    if (want == resize_pointer) return;
    resize_pointer = want;
    ex.client.setPointer(if (want) .horizontal else .arrow) catch {};
}
var menu_for: ?*Fm = null; // whose context menu is open

pub fn openWindow(path: []const u8) void {
    openWindowAt(path, null);
}

pub fn count() usize {
    return windows.items.len;
}

// A Files window at path, the entry named select picked out
pub fn openWindowAt(path: []const u8, select: ?[]const u8) void {
    const fm = a.create(Fm) catch return;
    const s = ex.s;
    fm.* = .{ .win = undefined, .ui = .{ .fonts = &ex.fonts, .t = ex.t, .s = s, .clipboard = &ex.client } };
    fm.win = ex.client.create("Files", -1, -1, s.px(680), s.px(420), 0) catch {
        a.destroy(fm);
        return;
    };
    fm.ui.window = &fm.win;
    windows.append(a, fm) catch {};
    fm.b_back = tool(fm, "Back", .back);
    fm.b_up = tool(fm, "Up", .up);
    fm.f_path = fm.ui.add(.{ .kind = .field });
    fm.b_view = tool(fm, "Icons", .none);
    fm.b_cancel = button(fm, "Cancel");
    fm.icons = ex.config.icons; // the last chosen view
    places(fm);
    go(fm, path, false);
    const name = select orelse return;
    for (fm.entries.items, 0..) |*e, i| {
        if (!std.ascii.eqlIgnoreCase(e.text(), name)) continue;
        clickSelect(fm, i, false, false);
        scrollTo(fm, i);
        paint(fm);
        break;
    }
}

fn find(id: u32) ?*Fm {
    for (windows.items) |fm| {
        if (fm.win.id == id) return fm;
    }
    return null;
}

fn button(fm: *Fm, label: []const u8) usize {
    var w: uikit.Widget = .{ .kind = .button };
    w.set(label);
    return fm.ui.add(w);
}

// The toolbar's: flat, an arrow drawn
fn tool(fm: *Fm, name: []const u8, glyph: uikit.Glyph) usize {
    var w: uikit.Widget = .{ .kind = .button, .flat = true, .glyph = glyph };
    w.set(name);
    return fm.ui.add(w);
}

fn places(fm: *Fm) void {
    fm.place_count = 0;
    addPlace(fm, "Home", ex.home, .folder);
    addPlace(fm, "Drives", "", .drive);
    var drives: [26]u8 = undefined;
    for (zdos.getDrives(&drives)) |d| {
        var lb: [16]u8 = undefined;
        var pb: [4]u8 = undefined;
        addPlace(fm, std.fmt.bufPrint(&lb, "Drive {c}:", .{d}) catch continue, std.fmt.bufPrint(&pb, "{c}:\\", .{d}) catch continue, .drive);
    }
}

// NETWORK DRIVES that didn't answer when last used

var away: u32 = 0; // a bit for each letter

fn bitOf(letter: u8) u32 {
    const c = std.ascii.toUpper(letter);
    return if (c >= 'A' and c <= 'Z') @as(u32, 1) << @intCast(c - 'A') else 0;
}

fn isAway(path: []const u8) bool {
    return path.len > 1 and path[1] == ':' and away & bitOf(path[0]) != 0;
}

fn noteDrive(info: *const zdos.DriveInfo) void {
    const bit = bitOf(info.letter);
    const was = away;
    if (info.file_system == .p9 and !info.ready) away |= bit else away &= ~bit;
    if (was != away) for (windows.items) |fm| paint(fm);
}

// Whether path failed because its drive is away
fn lostDrive(path: []const u8) bool {
    if (path.len < 2 or path[1] != ':') return false;
    const info = zdos.driveInfo(path[0]) catch return false;
    noteDrive(&info);
    return isAway(path);
}

fn tellAway(path: []const u8, err: zdos.Error) void {
    const d = dialog.info("Files") orelse return;
    var b: [160]u8 = undefined;
    d.addLine(std.fmt.bufPrint(&b, "Drive {c}: can't be opened.", .{std.ascii.toUpper(path[0])}) catch "", "");
    d.addLine(if (err == error.DeviceError) "Its server doesn't answer, or no longer shares the folder." else zdos.message(err), "");
    dialog.showInfo(d);
}

// Drives that came or went while windows are open
var letters_seen: u32 = 0;

fn refreshDrives() void {
    var now: u32 = 0;
    var buf: [26]u8 = undefined;
    for (zdos.getDrives(&buf)) |d| now |= bitOf(d);
    if (now == letters_seen) return;
    letters_seen = now;
    away &= now;
    for (windows.items) |fm| {
        fm.hot_place = null;
        fm.drop_place = null;
        places(fm);
        fm.place_cursor = @min(fm.place_cursor, fm.place_count -| 1);
        if (!fm.opened) continue;
        if (fm.atDrives()) reload(fm, {}) else if (now & bitOf(fm.dir()[0]) == 0) goDrives(fm, true) else paint(fm);
    }
}

fn addPlace(fm: *Fm, label: []const u8, path: []const u8, kind: ex.IconKind) void {
    if (fm.place_count == fm.places.len) return;
    var p: Place = .{ .kind = kind };
    p.len = @min(label.len, p.label.len);
    @memcpy(p.label[0..p.len], label[0..p.len]);
    p.path_len = @min(path.len, p.path.len);
    @memcpy(p.path[0..p.path_len], path[0..p.path_len]);
    fm.places[fm.place_count] = p;
    fm.place_count += 1;
}

fn go(fm: *Fm, path: []const u8, is_back: bool) void {
    goTo(fm, path, is_back, true);
}

// tell: a drive that is away gets a message box
fn goTo(fm: *Fm, path_in: []const u8, is_back: bool, tell: bool) void {
    if (path_in.len == 0 or std.ascii.eqlIgnoreCase(path_in, "Drives")) return goDrives(fm, is_back);
    var full_buf: [400]u8 = undefined;
    const full = zdos.fullPath(path_in, &full_buf) catch path_in;
    const st = statFolder(full) catch |err| {
        if (!lostDrive(full)) {
            setStatus(fm, "No such folder: {s}", .{full});
            return paint(fm);
        }
        if (!fm.opened) goDrives(fm, is_back);
        setStatus(fm, "{c}: {s}", .{ full[0], zdos.message(err) });
        paint(fm);
        if (tell) tellAway(full, err);
        return;
    };
    if (isAway(full)) _ = lostDrive(full);
    if (!st.is_dir and !(full.len == 3 and full[1] == ':')) {
        ex.open(full);
        return;
    }
    remember(fm, is_back);
    fm.opened = true;
    fm.path_len = @min(full.len, fm.path.len);
    @memcpy(fm.path[0..fm.path_len], full[0..fm.path_len]);
    fm.ui.get(fm.f_path).set(fm.dir());
    fm.ui.focus = null;
    ex.client.setTitle(&fm.win, if (std.fs.path.basenameWindows(fm.dir()).len > 0) std.fs.path.basenameWindows(fm.dir()) else fm.dir()) catch {};
    reload(fm, null);
}

// A drive's root is there without asking its server
fn statFolder(path: []const u8) zdos.Error!zdos.DirEntry {
    if (path.len == 3) (try zdos.openDir(path)).close();
    return zdos.stat(path);
}

// The folder left, for Back (a new window has none)
fn remember(fm: *Fm, is_back: bool) void {
    if (is_back or !fm.opened) return;
    const copy = a.dupe(u8, fm.dir()) catch return;
    fm.back.append(a, copy) catch a.free(copy);
}

fn goDrives(fm: *Fm, is_back: bool) void {
    remember(fm, is_back);
    fm.opened = true;
    fm.path_len = 0;
    fm.ui.get(fm.f_path).set("Drives");
    fm.ui.focus = null;
    ex.client.setTitle(&fm.win, "Drives") catch {};
    reload(fm, null);
}

// The drives as entries: "Label (C:)", their size and room
fn loadDrives(fm: *Fm, was: *const std.StringHashMapUnmanaged(void)) void {
    var letters: [26]u8 = undefined;
    for (zdos.getDrives(&letters)) |d| {
        const info = zdos.driveInfo(d) catch continue;
        noteDrive(&info);
        var en: Entry = .{ .is_dir = true, .drive = std.ascii.toUpper(d), .size = info.size, .free = info.free };
        const label = info.label();
        const n = (std.fmt.bufPrint(&en.name, "{s} ({c}:)", .{ if (label.len > 0) label else if (info.floppy) "Floppy" else "Drive", en.drive }) catch "").len;
        en.len = n;
        en.selected = was.contains(en.text());
        fm.entries.append(a, en) catch break;
    }
}

// The folder again; keep: the names selected before, kept selected,
// and the focused one
fn reload(fm: *Fm, keep: ?void) void {
    var was: std.StringHashMapUnmanaged(void) = .empty;
    defer {
        var it = was.keyIterator();
        while (it.next()) |k| a.free(k.*);
        was.deinit(a);
    }
    var cb: [256]u8 = undefined;
    var focused: ?[]const u8 = null;
    if (keep != null) {
        for (fm.entries.items) |*e| {
            if (e.selected) was.put(a, a.dupe(u8, e.text()) catch continue, {}) catch {};
        }
        if (fm.cursor) |c| if (c < fm.entries.items.len) {
            const n = fm.entries.items[c].text();
            const len = @min(n.len, cb.len);
            @memcpy(cb[0..len], n[0..len]);
            focused = cb[0..len];
        };
    }
    fm.entries.clearRetainingCapacity();
    fm.cursor = null;
    if (keep == null) fm.top = 0;
    fm.status_len = 0;
    fm.drop_entry = null;
    fm.press = null;
    if (fm.atDrives()) {
        loadDrives(fm, &was);
        sortEntries(fm);
        fm.top = @min(fm.top, fm.entries.items.len);
        setStatus(fm, "{d} drives", .{fm.entries.items.len});
        return paint(fm);
    }
    const d = zdos.openDir(fm.dir()) catch |err| {
        _ = lostDrive(fm.dir());
        setStatus(fm, "{s}", .{zdos.message(err)});
        return paint(fm);
    };
    defer d.close();
    var h = std.hash.Wyhash.init(0);
    var e: zdos.DirEntry = undefined;
    while (d.next(&e) catch false) {
        const n = e.name();
        if (std.mem.eql(u8, n, ".") or std.mem.eql(u8, n, "..")) continue;
        hashEntry(&h, &e);
        var en: Entry = .{ .is_dir = e.is_dir, .size = e.size, .time = e.modified };
        en.len = @min(n.len, en.name.len);
        @memcpy(en.name[0..en.len], n[0..en.len]);
        en.selected = was.contains(en.text());
        fm.entries.append(a, en) catch break;
    }
    fm.print = h.final();
    sortEntries(fm);
    fm.top = @min(fm.top, fm.entries.items.len);
    if (focused) |n| for (fm.entries.items, 0..) |*en, i| {
        if (std.mem.eql(u8, en.text(), n)) fm.cursor = i;
    };
    countStatus(fm);
    paint(fm);
}

// FOLDERS WATCHED: once ZDOS counted a change to files
// (files.changes), each folder shown is listed again; one that
// differs is read again, its selection kept

var changes_seen: u32 = 0;

// Whether ZDOS counted a change since the last look
pub fn changesMoved() bool {
    const p = zdos.table().files.changes() orelse return false;
    const now = @atomicLoad(u32, p, .acquire);
    if (now == changes_seen) return false;
    changes_seen = now;
    return true;
}

pub fn hashEntry(h: *std.hash.Wyhash, e: *const zdos.DirEntry) void {
    h.update(e.name());
    h.update(std.mem.asBytes(&e.size));
    h.update(std.mem.asBytes(&e.modified));
    h.update(&.{@intFromBool(e.is_dir)});
}

// The listing of a folder as reloads see it (0: not readable)
pub fn fingerprint(path: []const u8) u64 {
    const d = zdos.openDir(path) catch return 0;
    defer d.close();
    var h = std.hash.Wyhash.init(0);
    var e: zdos.DirEntry = undefined;
    while (d.next(&e) catch false) {
        const n = e.name();
        if (std.mem.eql(u8, n, ".") or std.mem.eql(u8, n, "..")) continue;
        hashEntry(&h, &e);
    }
    return h.final();
}

var due = false; // a change not looked at yet (a window was busy)

// The windows whose folder changed, read again; moved: from
// changesMoved
pub fn refresh(moved: bool) void {
    refreshDrives();
    if (moved) due = true;
    if (!due) return;
    due = false;
    for (windows.items) |fm| {
        if (!fm.opened or fm.atDrives()) continue;
        // not under a press or a drag (a later look does it):
        if (fm.press != null or fm.drag != .none or fm.drop_entry != null) {
            due = true;
            continue;
        }
        if (fingerprint(fm.dir()) != fm.print) reload(fm, {});
    }
}

fn countStatus(fm: *Fm) void {
    setStatus(fm, "{d} {s}", .{ fm.entries.items.len, if (fm.atDrives()) "drives" else "items" });
}

// The status bar's second part: what is selected
fn selectionText(fm: *Fm, buf: []u8) []const u8 {
    var n: usize = 0;
    var bytes: u64 = 0;
    for (fm.entries.items) |e| {
        if (!e.selected) continue;
        n += 1;
        bytes += e.size;
    }
    if (n == 0) return "";
    var sb: [32]u8 = undefined;
    return std.fmt.bufPrint(buf, "{d} selected, {s}", .{ n, bytesText(&sb, bytes) }) catch "";
}

fn setStatus(fm: *Fm, comptime fmt: []const u8, args: anytype) void {
    fm.status_len = (std.fmt.bufPrint(&fm.status, fmt, args) catch "").len;
}

// An error for a window's status (0: every window's)
pub fn setStatusOf(owner: u32, text: []const u8) void {
    for (windows.items) |fm| {
        if (owner != 0 and fm.win.id != owner) continue;
        setStatus(fm, "{s}", .{text});
        paint(fm);
    }
}

pub fn reloadAll() void {
    for (windows.items) |fm| reload(fm, {});
}

// LAYOUT, in pixels

const bar_h = 40;
const foot_h = uikit.status_height; // the status bar, the window's width
const side_w = 150;

fn listRect(fm: *Fm) Rect {
    const s = ex.s;
    return .{ .left = s.px(side_w), .top = s.px(bar_h), .right = fm.win.surface.width, .bottom = fm.win.surface.height - s.px(foot_h) };
}

fn footRect(fm: *Fm) Rect {
    const s = ex.s;
    return .{ .top = fm.win.surface.height - s.px(foot_h), .right = fm.win.surface.width, .bottom = fm.win.surface.height };
}

fn mine(fm: *Fm) bool {
    return ops.busy() and ops.ownerWindow() == fm.win.id;
}

fn layout(fm: *Fm) void {
    const s = ex.s;
    fm.ui.s = s;
    fm.ui.t = ex.t;
    const W = fm.win.surface.width;
    const bh = s.px(Theme.button_height);
    const y = s.px(6);
    var x = s.px(8);
    const f = ex.ui();
    fm.ui.get(fm.b_back).enabled = fm.back.items.len > 0;
    fm.ui.get(fm.b_up).enabled = !fm.atDrives();
    for ([_]usize{ fm.b_back, fm.b_up }) |i| {
        const w = fm.ui.get(i);
        w.rect = Rect.xywh(x, y, bh + s.px(4), bh);
        x = w.rect.right + s.px(2);
    }
    const view = fm.ui.get(fm.b_view);
    view.set(if (fm.icons) "Details" else "Icons");
    const vw = (if (f) |ff| ff.measure(view.value()) else 40) + s.px(2 * Theme.button_padding);
    view.rect = Rect.xywh(W - s.px(8) - vw, y, vw, bh);
    fm.ui.get(fm.f_path).rect = .{ .left = x + s.px(4), .top = y, .right = view.rect.left - s.px(8), .bottom = y + bh };
    const foot = footRect(fm);
    const cancel = fm.ui.get(fm.b_cancel);
    cancel.visible = mine(fm);
    cancel.rect = Rect.xywh(foot.right - s.px(8 + 75), foot.top + s.px(3), s.px(75), foot.height() - s.px(5));
}

// THE SCROLL BAR: at the list's right while not all rows fit

fn barW() i32 {
    return ex.s.px(10);
}

fn rowsTotal(fm: *Fm) usize {
    const n = fm.entries.items.len;
    return if (fm.icons) (n + perRow(fm) - 1) / perRow(fm) else n;
}

fn hasBar(fm: *Fm) bool {
    return rowsTotal(fm) > visibleRows(fm);
}

// Where the rows end on the right (the bar's left, if shown)
fn contentRight(fm: *Fm) i32 {
    const r = listRect(fm);
    return if (hasBar(fm)) r.right - barW() else r.right;
}

fn barRect(fm: *Fm) ?Rect {
    if (!hasBar(fm)) return null;
    const r = listRect(fm);
    const head: i32 = if (fm.icons) 0 else headH();
    return .{ .left = r.right - barW(), .top = r.top + head, .right = r.right, .bottom = r.bottom };
}

fn maxTop(fm: *Fm) usize {
    return rowsTotal(fm) -| visibleRows(fm);
}

fn setTop(fm: *Fm, top: isize) void {
    fm.top = @intCast(std.math.clamp(top, 0, @as(isize, @intCast(maxTop(fm)))));
}

fn thumbRect(fm: *Fm) ?Rect {
    const b = barRect(fm) orelse return null;
    const total: i32 = @intCast(rowsTotal(fm));
    const vis: i32 = @intCast(visibleRows(fm));
    const track = b.height();
    const len = @max(ex.s.px(24), @divFloor(track * vis, @max(1, total)));
    const most: i32 = @intCast(@max(1, maxTop(fm)));
    const y = b.top + @divFloor((track - len) * @as(i32, @intCast(fm.top)), most);
    return .{ .left = b.left + ex.s.px(2), .top = y, .right = b.right - ex.s.px(2), .bottom = y + len };
}

// The thumb's top at y: the first row there
fn dragThumb(fm: *Fm, y: i32) void {
    const b = barRect(fm) orelse return;
    const th = thumbRect(fm) orelse return;
    const room = b.height() - th.height();
    if (room <= 0) return;
    const at = std.math.clamp(y - b.top, 0, room);
    setTop(fm, @divFloor(at * @as(i32, @intCast(maxTop(fm))) + @divFloor(room, 2), room));
}

fn rowH() i32 {
    return ex.s.px(Theme.row_height);
}

// The details' header: as Win32 list views' (USER.ZDL), the font's
// height and 8
fn headH() i32 {
    const f = ex.ui() orelse return ex.s.px(Theme.row_height + 3);
    return f.height() + ex.s.px(8);
}

fn cell() [2]i32 {
    return .{ ex.s.px(96), ex.s.px(88) };
}

fn perRow(fm: *Fm) usize {
    const r = listRect(fm);
    return @intCast(@max(1, @divFloor(r.width() - ex.s.px(8) - barW(), cell()[0])));
}

fn visibleRows(fm: *Fm) usize {
    const r = listRect(fm);
    const h = if (fm.icons) cell()[1] else rowH();
    const head: i32 = if (fm.icons) 0 else headH();
    return @intCast(@max(1, @divFloor(r.height() - head - ex.s.px(4), h)));
}

fn itemRect(fm: *Fm, i: usize) ?Rect {
    const r = listRect(fm);
    const s = ex.s;
    if (fm.icons) {
        const per = perRow(fm);
        const row = i / per;
        if (row < fm.top or row >= fm.top + visibleRows(fm)) return null;
        const c = cell();
        return Rect.xywh(r.left + s.px(4) + @as(i32, @intCast(i % per)) * c[0], r.top + s.px(4) + @as(i32, @intCast(row - fm.top)) * c[1], c[0], c[1]);
    }
    if (i < fm.top or i >= fm.top + visibleRows(fm)) return null;
    return Rect.xywh(r.left, r.top + headH() + @as(i32, @intCast(i - fm.top)) * rowH(), contentRight(fm) - r.left, rowH());
}

fn sizeText(buf: []u8, e: *const Entry) []const u8 {
    if (e.drive != 0) return if (e.size > 0) bytesText(buf, e.size) else "";
    if (e.is_dir) return "";
    return bytesText(buf, e.size);
}

fn bytesText(buf: []u8, size: u64) []const u8 {
    const units = [_][]const u8{ "B", "KB", "MB", "GB", "TB" };
    var v: f64 = @floatFromInt(size);
    var u: usize = 0;
    while (v >= 1024 and u < units.len - 1) : (u += 1) v /= 1024;
    if (u == 0) return std.fmt.bufPrint(buf, "{d} B", .{size}) catch "";
    return std.fmt.bufPrint(buf, "{d:.1} {s}", .{ v, units[u] }) catch "";
}

fn paint(fm: *Fm) void {
    paintIn(fm, null);
}

// The window, or only part of it (a caret, the footer's
// progress, a hover: drawn and shown alone)
fn paintIn(fm: *Fm, part: ?Rect) void {
    layout(fm);
    const t = ex.t;
    const s = ex.s;
    var only = gdi.Region.init(a);
    defer only.deinit();
    if (part) |r| only.set(r) catch return;
    var c = gdi.Canvas.init(&fm.win.surface, if (part != null) &only else null);
    const all = fm.win.surface.bounds();
    c.fill(all, t.background);
    const f = ex.ui() orelse return;
    // places:
    const side = Rect{ .top = s.px(bar_h), .right = s.px(side_w), .bottom = footRect(fm).top };
    c.fill(side, t.panel);
    var y = side.top + s.px(6);
    for (fm.places[0..fm.place_count]) |*p| {
        const r = Rect.xywh(s.px(6), y, side.width() - s.px(12), rowH());
        // as Settings' pages: the shown one selected, the hot one grey:
        const here = std.ascii.eqlIgnoreCase(p.path[0..p.path_len], fm.dir());
        const hot = if (fm.hot_place) |k| &fm.places[k] == p else false;
        if (here) c.fillRound(r, @floatFromInt(s.px(Theme.radius)), t.selection) else if (hot) c.fillRound(r, @floatFromInt(s.px(Theme.radius)), uikit.flatHover(t));
        if (fm.drop_place) |k| if (&fm.places[k] == p) c.frameRound(r, @floatFromInt(s.px(Theme.radius)), @floatFromInt(s.line(2)), t.focus);
        // the keys' place (after Tab):
        if (fm.on_places and fm.ui.focus == null and fm.ui.cues and &fm.places[fm.place_cursor] == p) c.frameRound(r, @floatFromInt(s.px(Theme.radius)), @floatFromInt(s.line(1)), t.focus);
        const isz = s.px(16);
        const ir = Rect.xywh(r.left + s.px(6), r.top + @divFloor(r.height() - isz, 2), isz, isz);
        ex.icon(&c, p.kind, ir, false);
        if (isAway(p.path[0..p.path_len])) gdi.icons.cross(&c, ir, t.error_);
        ex.textIn(&c, f, r, r.left + s.px(30), p.label[0..p.len], if (here) t.selection_text else t.text);
        y += rowH() + s.px(2);
    }
    c.fill(.{ .top = s.px(bar_h) - s.line(1), .right = all.right, .bottom = s.px(bar_h) }, t.border);
    c.fill(.{ .left = side.right, .top = s.px(bar_h), .right = side.right + s.line(1), .bottom = side.bottom }, t.border);
    // the entries:
    const lr = listRect(fm);
    c.fill(lr, t.list);
    const has_focus = fm.ui.focus == null and !fm.on_places;
    if (!fm.icons) {
        // as Win32 list views' (USER.ZDL): the window's background,
        // the list's font, full ink, edges 5 px short of top and bottom:
        const head = Rect.xywh(lr.left, lr.top, lr.width(), headH());
        c.fill(head, t.background);
        c.fill(.{ .left = head.left, .top = head.bottom - s.line(1), .right = head.right, .bottom = head.bottom }, t.border);
        const e = edges(fm);
        const drives = fm.atDrives();
        const cols = [_]struct { x: i32, right: i32, name: []const u8, by: Sort }{
            .{ .x = head.left + s.px(34), .right = e[0], .name = "Name", .by = .name },
            .{ .x = e[0] + s.px(8), .right = e[1], .name = if (drives) "Total" else "Size", .by = .size },
            .{ .x = e[1] + s.px(8), .right = e[2], .name = if (drives) "Free" else "Modified", .by = .date },
        };
        for (cols) |col| {
            const on = fm.sort == col.by;
            // its right edge, dragged to resize:
            c.fill(.{ .left = col.right - s.line(1), .top = head.top + s.px(5), .right = col.right, .bottom = head.bottom - s.px(5) }, t.border);
            const cr = Rect{ .left = head.left, .top = head.top, .right = col.right - s.px(4), .bottom = head.bottom };
            ex.textIn(&c, f, cr, col.x, col.name, t.text);
            if (!on) continue;
            // the order's arrow: up ascending, down descending:
            const ax: f32 = @floatFromInt(col.x + f.measure(col.name) + s.px(9));
            const ay = @as(f32, @floatFromInt(head.top + @divFloor(head.height(), 2))) + 0.5;
            const k: f32 = @floatFromInt(s.px(3));
            const d: f32 = if (fm.descending) 1 else -1;
            c.polyline(&.{ .{ ax - k, ay - d * k / 2 }, .{ ax, ay + d * k / 2 }, .{ ax + k, ay - d * k / 2 } }, @max(1.25, s.size(1.25)), t.text_dim);
        }
    }
    for (fm.entries.items, 0..) |*e, i| {
        const r = itemRect(fm, i) orelse continue;
        const sel = e.selected;
        const ink = if (sel) t.selection_text else t.text;
        if (sel) c.fillRound(r.inset(s.px(1)), @floatFromInt(s.px(Theme.radius)), t.selection);
        // a drag's folder under the pointer:
        if (fm.drop_entry == i) c.frameRound(r.inset(s.px(1)), @floatFromInt(s.px(Theme.radius)), @floatFromInt(s.line(2)), t.focus);
        if (fm.cursor == i and has_focus and fm.ui.cues) c.frameRound(r.inset(s.px(1)), @floatFromInt(s.px(Theme.radius)), @floatFromInt(s.line(1)), t.focus);
        const kind: ex.IconKind = if (e.drive != 0) .drive else ex.kindOf(e.text(), e.is_dir);
        const lost = e.drive != 0 and away & bitOf(e.drive) != 0;
        const link = e.drive == 0 and std.ascii.endsWithIgnoreCase(e.text(), ".LNT");
        if (fm.icons) {
            const isz = s.px(44);
            const ir = Rect.xywh(r.left + @divFloor(r.width() - isz, 2), r.top + s.px(6), isz, isz);
            ex.icon(&c, kind, ir, link);
            if (lost) gdi.icons.cross(&c, ir, t.error_);
            const lab = Rect{ .left = r.left + s.px(2), .top = r.top + s.px(54), .right = r.right - s.px(2), .bottom = r.bottom - s.px(4) };
            const sf = ex.font(Theme.small_size, t.text_weight) orelse f;
            ex.textIn(&c, sf, lab, lab.left + @max(0, @divFloor(lab.width() - sf.measure(e.text()), 2)), e.text(), ink);
        } else {
            const isz = s.px(18);
            const ir = Rect.xywh(r.left + s.px(8), r.top + @divFloor(r.height() - isz, 2), isz, isz);
            ex.icon(&c, kind, ir, link);
            if (lost) gdi.icons.cross(&c, ir, t.error_);
            const ed = edges(fm);
            const clip = struct {
                fn to(rr: Rect, left: i32, right: i32) Rect {
                    return .{ .left = @max(rr.left, left), .top = rr.top, .right = @min(rr.right, right), .bottom = rr.bottom };
                }
            }.to;
            ex.textIn(&c, f, clip(r, r.left, ed[0] - s.px(8)), r.left + s.px(34), e.text(), ink);
            var sb: [32]u8 = undefined;
            ex.textIn(&c, f, clip(r, ed[0], ed[1] - s.px(8)), ed[0] + s.px(8), sizeText(&sb, e), if (sel) ink else t.text_dim);
            var tb: [32]u8 = undefined;
            const tm = e.time;
            const when = if (e.drive != 0)
                (if (e.size > 0) bytesText(&tb, e.free) else "")
            else
                std.fmt.bufPrint(&tb, "{d}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}", .{ tm.year, tm.month, tm.day, tm.hour, tm.minute }) catch "";
            ex.textIn(&c, f, clip(r, ed[1], ed[2] - s.px(8)), ed[1] + s.px(8), when, if (sel) ink else t.text_dim);
        }
    }
    // the scroll bar: a track, its thumb:
    if (barRect(fm)) |b| {
        c.fill(b, t.list);
        if (thumbRect(fm)) |th| c.fillRound(th, @floatFromInt(@divFloor(th.width(), 2)), if (fm.drag == .thumb) t.text_dim else t.border);
    }
    // the status bar: an operation's progress, else the status:
    const foot = footRect(fm);
    if (mine(fm)) {
        fm.ui.statusBar(&c, foot, &.{});
        const p = ops.progress().?;
        var lb: [200]u8 = undefined;
        const verb = switch (p.kind) {
            .copy => "Copying",
            .move => "Moving",
            .delete => "Deleting",
            .pack => "Packing",
            .unpack => "Unpacking",
        };
        const label = if (p.kind == .pack or p.kind == .unpack)
            std.fmt.bufPrint(&lb, "{s} {s}", .{ verb, p.name }) catch ""
        else
            std.fmt.bufPrint(&lb, "{s} {d} of {d}: {s}", .{ verb, p.index, p.count, p.name }) catch "";
        const text_r = Rect{ .left = foot.left + s.px(10), .top = foot.top, .right = foot.left + @divFloor(foot.width(), 2), .bottom = foot.bottom };
        ex.textIn(&c, f, text_r, text_r.left, label, t.text);
        const cancel = fm.ui.get(fm.b_cancel).rect;
        const br = Rect{ .left = text_r.right + s.px(8), .top = foot.top + @divFloor(foot.height() - s.px(8), 2), .right = cancel.left - s.px(12), .bottom = foot.top + @divFloor(foot.height() - s.px(8), 2) + s.px(8) };
        dialog.bar(&c, br, if (p.total == 0) 1 else @as(f32, @floatFromInt(p.done)) / @as(f32, @floatFromInt(p.total)));
    } else {
        var sb: [64]u8 = undefined;
        const sel = selectionText(fm, &sb);
        const status = fm.status[0..fm.status_len];
        if (sel.len == 0) fm.ui.statusBar(&c, foot, &.{.{ .text = status }}) else fm.ui.statusBar(&c, foot, &.{ .{ .text = status }, .{ .text = sel, .width = 200 } });
    }
    fm.ui.draw(&c);
    ex.client.present(&fm.win, if (part) |r| r.intersect(all) else all) catch {};
}

// EVENTS

pub fn relayoutAll() void {
    for (windows.items) |fm| {
        ex.client.refresh(&fm.win) catch {};
        paint(fm);
    }
}

// The path bar's caret blinks; an operation's progress shows
pub fn tick() void {
    const now = zdos.millis();
    for (windows.items) |fm| {
        // a tooltip due (the toolbar's arrows):
        if (fm.ui.tick(now)) {
            paint(fm);
            continue;
        }
        // an operation's progress: the footer only:
        if (mine(fm)) {
            paintIn(fm, footRect(fm));
            continue;
        }
        const fi = fm.ui.focus orelse continue;
        if (fm.ui.get(fi).kind != .field) continue;
        fm.ui.blink = !fm.ui.blink;
        paintIn(fm, fm.ui.caretArea());
    }
}

fn close(fm: *Fm) void {
    if (mine(fm)) ops.cancel();
    if (menu_for == fm) {
        popup.close();
        menu_for = null;
    }
    ex.client.destroy(&fm.win);
    for (windows.items, 0..) |x, i| if (x == fm) {
        _ = windows.swapRemove(i);
        break;
    };
    for (fm.back.items) |b| a.free(b);
    fm.back.deinit(a);
    fm.entries.deinit(a);
    fm.ui.deinit();
    a.destroy(fm);
}

fn hitEntry(fm: *Fm, x: i32, y: i32) ?usize {
    for (fm.entries.items, 0..) |_, i| {
        if (itemRect(fm, i)) |r| if (r.contains(x, y)) return i;
    }
    return null;
}

fn selectOnly(fm: *Fm, i: ?usize) void {
    for (fm.entries.items) |*e| e.selected = false;
    if (i) |k| fm.entries.items[k].selected = true;
}

// To entry i: alone, or with Ctrl toggled, or with Shift the range
// from the anchor
fn clickSelect(fm: *Fm, i: usize, ctrl: bool, shift: bool) void {
    if (shift) {
        if (!ctrl) selectOnly(fm, null);
        const lo = @min(fm.anchor, i);
        const hi = @max(fm.anchor, i);
        for (fm.entries.items[lo .. hi + 1]) |*e| e.selected = true;
    } else if (ctrl) {
        fm.entries.items[i].selected = !fm.entries.items[i].selected;
        fm.anchor = i;
    } else {
        selectOnly(fm, i);
        fm.anchor = i;
    }
    fm.cursor = i;
    scrollTo(fm, i);
    countStatus(fm);
}

fn scrollTo(fm: *Fm, k: usize) void {
    const unit = if (fm.icons) perRow(fm) else 1;
    const row = k / unit;
    if (row < fm.top) fm.top = row;
    if (row >= fm.top + visibleRows(fm)) fm.top = row + 1 - visibleRows(fm);
}

// The selected entries' paths (freeList after); drives: their roots
fn selection(fm: *Fm) [][]const u8 {
    var list: std.ArrayListUnmanaged([]const u8) = .empty;
    for (fm.entries.items) |*e| {
        if (!e.selected) continue;
        var pb: [700]u8 = undefined;
        const path = if (e.drive != 0) std.fmt.bufPrint(&pb, "{c}:\\", .{e.drive}) catch continue else ex.join(&pb, fm.dir(), e.text());
        const p = a.dupe(u8, path) catch continue;
        list.append(a, p) catch a.free(p);
    }
    return list.toOwnedSlice(a) catch &.{};
}

fn openEntry(fm: *Fm, i: usize) void {
    var pb: [700]u8 = undefined;
    if (fm.entries.items[i].drive != 0) {
        const root = std.fmt.bufPrint(&pb, "{c}:\\", .{fm.entries.items[i].drive}) catch return;
        return go(fm, root, false);
    }
    const p = ex.join(&pb, fm.dir(), fm.entries.items[i].text());
    var copy: [700]u8 = undefined;
    @memcpy(copy[0..p.len], p);
    if (fm.entries.items[i].is_dir) return go(fm, copy[0..p.len], false);
    if (zdos.stat(copy[0..p.len])) |_| {} else |err| {
        if (lostDrive(copy[0..p.len])) return tellAway(copy[0..p.len], err);
    }
    ex.open(copy[0..p.len]);
}

// Up from a drive's root: the drives
fn up(fm: *Fm) void {
    if (fm.atDrives()) return;
    const parent = std.fs.path.dirnameWindows(fm.dir()) orelse return goDrives(fm, false);
    var copy: [400]u8 = undefined;
    @memcpy(copy[0..parent.len], parent);
    go(fm, copy[0..parent.len], false);
}

// THE CONTEXT MENU: for the selection, or the folder

fn contextMenu(fm: *Fm, hit: ?usize, x: i32, y: i32) void {
    if (hit) |i| {
        if (!fm.entries.items[i].selected) clickSelect(fm, i, false, false);
    } else selectOnly(fm, null);
    paint(fm);
    var n: usize = 0;
    for (fm.entries.items) |e| n += @intFromBool(e.selected);
    menu_for = fm;
    menu_place = null;
    const sx = fm.win.x + x;
    const sy = fm.win.y + y;
    if (fm.atDrives()) {
        if (n == 0) return popup.open(&.{
            .{ .label = "Refresh\tF5", .id = Cmd.refresh },
            .{ .separator = true },
            .{ .label = "Sort by", .sub = &.{
                .{ .label = "Name", .id = sort_id, .checked = fm.sort == .name },
                .{ .label = "Size", .id = sort_id + 1, .checked = fm.sort == .size },
                .{ .label = "Free space", .id = sort_id + 2, .checked = fm.sort == .date },
            } },
        }, sx, sy, command);
        return popup.open(&.{
            .{ .label = "Open\tEnter", .id = Cmd.open, .bold = true, .enabled = n == 1 },
            .{ .label = "Open in a new window", .id = Cmd.open_window, .enabled = n == 1 },
            .{ .separator = true },
            .{ .label = "Properties\tAlt+Enter", .id = Cmd.properties, .enabled = n == 1 },
        }, sx, sy, command);
    }
    if (n > 0) {
        const one_dir = n == 1 and fm.entries.items[fm.cursor.?].is_dir;
        const one = n == 1 and fm.cursor != null;
        const archive = one and !one_dir and actions.isArchive(fm.entries.items[fm.cursor.?].text());
        const free = !ops.busy();
        const can_edit = one and !one_dir and actions.editable(fm.entries.items[fm.cursor.?].text());
        var list = [_]popup.Item{
            .{ .label = "Open\tEnter", .id = Cmd.open, .bold = true, .enabled = n == 1 },
            .{ .label = "Edit", .id = Cmd.edit },
            .{ .label = "Open in a new window", .id = Cmd.open_window, .enabled = one_dir },
            .{ .separator = true },
            .{ .label = "Cut\tCtrl+X", .id = Cmd.cut },
            .{ .label = "Copy\tCtrl+C", .id = Cmd.copy },
            .{ .separator = true },
            .{ .label = "Delete\tDelete", .id = Cmd.delete },
            .{ .label = "Rename\tF2", .id = Cmd.rename, .enabled = n == 1 },
            .{ .separator = true },
            .{ .label = "Compress", .enabled = free, .sub = &.{
                .{ .label = "Zip (.zip)", .id = Cmd.pack_zip },
                .{ .label = "Tar (.tar)", .id = Cmd.pack_tar },
                .{ .label = "Gzipped tar (.tgz)", .id = Cmd.pack_tgz },
            } },
            .{ .label = "Extract here", .id = Cmd.unpack, .enabled = archive and free },
            .{ .separator = true },
            .{ .label = "Properties\tAlt+Enter", .id = Cmd.properties },
        };
        // Edit: a shortcut's or script's only:
        popup.open(if (can_edit) &list else actions.without(&list, 1), sx, sy, command);
    } else {
        popup.open(&.{
            .{ .label = "New", .sub = &.{
                .{ .label = "Folder\tCtrl+Shift+N", .id = Cmd.new_folder },
                .{ .label = "Text file", .id = Cmd.new_file },
            } },
            .{ .separator = true },
            .{ .label = "Paste\tCtrl+V", .id = Cmd.paste, .enabled = actions.canPaste() and !ops.busy() },
            .{ .label = "Select all\tCtrl+A", .id = Cmd.select_all },
            .{ .label = "Refresh\tF5", .id = Cmd.refresh },
            .{ .separator = true },
            .{ .label = "Sort by", .sub = &.{
                .{ .label = "Name", .id = sort_id, .checked = fm.sort == .name },
                .{ .label = "Size", .id = sort_id + 1, .checked = fm.sort == .size },
                .{ .label = "Date", .id = sort_id + 2, .checked = fm.sort == .date },
            } },
            .{ .separator = true },
            .{ .label = "Console here", .id = Cmd.console },
            .{ .label = "Properties", .id = Cmd.properties },
        }, sx, sy, command);
    }
}

fn command(id: u32) void {
    const fm = menu_for orelse return;
    menu_for = null;
    if (menu_place) |k| {
        menu_place = null;
        return placeCommand(fm, k, id);
    }
    run(fm, id);
}

// A place's menu (right click): open it here or anew, properties
var menu_place: ?usize = null;

fn placeMenu(fm: *Fm, k: usize, x: i32, y: i32) void {
    menu_for = fm;
    menu_place = k;
    const has_props = fm.places[k].path_len > 0;
    popup.open(&.{
        .{ .label = "Open", .id = Cmd.open, .bold = true },
        .{ .label = "Open in a new window", .id = Cmd.open_window },
        .{ .separator = true },
        .{ .label = "Properties", .id = Cmd.properties, .enabled = has_props },
    }, fm.win.x + x, fm.win.y + y, command);
}

fn placeCommand(fm: *Fm, k: usize, id: u32) void {
    if (k >= fm.place_count) return;
    var copy: [300]u8 = undefined;
    const p = fm.places[k];
    @memcpy(copy[0..p.path_len], p.path[0..p.path_len]);
    const path = copy[0..p.path_len];
    switch (id) {
        Cmd.open => go(fm, path, false),
        Cmd.open_window => openWindow(path),
        Cmd.properties => if (path.len > 0) {
            const one = [_][]const u8{path};
            actions.properties(&one);
        },
        else => {},
    }
}

// The side bar's place under the pointer: only the side bar again
fn hotPlace(fm: *Fm, k: ?usize) void {
    if (k == fm.hot_place) return;
    fm.hot_place = k;
    const s = ex.s;
    paintIn(fm, .{ .top = s.px(bar_h), .right = s.px(side_w), .bottom = footRect(fm).top });
}

// The place at y of the side bar
fn placeAt(fm: *Fm, x: i32, y: i32) ?usize {
    if (x >= ex.s.px(side_w) or y <= ex.s.px(bar_h) or y >= footRect(fm).top) return null;
    const k = @divFloor(y - ex.s.px(bar_h) - ex.s.px(6), rowH() + ex.s.px(2));
    if (k < 0 or k >= fm.place_count) return null;
    return @intCast(k);
}

// The drives' list: what a drive has
fn driveCommand(id: u32) bool {
    return switch (id) {
        Cmd.open, Cmd.open_window, Cmd.properties, Cmd.refresh, Cmd.select_all, sort_id...sort_id + 2 => true,
        else => false,
    };
}

fn run(fm: *Fm, id: u32) void {
    if (fm.atDrives() and !driveCommand(id)) return;
    const sel = selection(fm);
    defer actions.freeList(sel);
    switch (id) {
        Cmd.open => if (fm.cursor) |i| openEntry(fm, i),
        Cmd.open_window => if (sel.len == 1) openWindow(sel[0]),
        Cmd.cut, Cmd.copy => if (sel.len > 0) {
            actions.hold(sel, id == Cmd.cut);
            setStatus(fm, "{s} {d} items", .{ if (id == Cmd.cut) "Cut" else "Copied", sel.len });
            paint(fm);
        },
        Cmd.paste => actions.paste(fm.dir(), fm.win.id),
        Cmd.delete => actions.delete(sel, fm.win.id),
        Cmd.rename => if (sel.len == 1) actions.rename(sel[0]),
        Cmd.properties => if (sel.len > 0) actions.properties(sel) else {
            const here = [_][]const u8{fm.dir()};
            actions.properties(&here);
        },
        Cmd.pack_zip, Cmd.pack_tar, Cmd.pack_tgz => actions.pack(sel, id, fm.win.id),
        Cmd.unpack => if (sel.len == 1) actions.unpack(sel[0], fm.win.id),
        Cmd.console => actions.consoleHere(fm.dir()),
        Cmd.edit => if (sel.len == 1) actions.editFile(sel[0]),
        Cmd.new_folder => actions.newFolder(fm.dir()),
        Cmd.new_file => actions.newFile(fm.dir()),
        Cmd.refresh => reload(fm, {}),
        Cmd.select_all => {
            for (fm.entries.items) |*e| e.selected = true;
            countStatus(fm);
            paint(fm);
        },
        sort_id...sort_id + 2 => sortBy(fm, @enumFromInt(id - sort_id)),
        else => {},
    }
}

pub fn event(e: zwin.Event) void {
    const fm = find(e.window) orelse return;
    const K = zwin.EventKind;
    const M = zdos.Mod;
    switch (e.kind) {
        K.close => return close(fm),
        K.size => {
            ex.client.refresh(&fm.win) catch {};
            return paint(fm);
        },
        K.moved => {
            fm.win.x = e.x;
            fm.win.y = e.y;
            return;
        },
        K.button_down => if (listRect(fm).contains(e.x, e.y)) {
            fm.ui.focus = null;
            fm.ui.cues = false;
            fm.on_places = false;
            if (headRect(fm)) |hr| if (hr.contains(e.x, e.y)) {
                if (e.a != 1) return;
                if (edgeAt(fm, e.x)) |k| {
                    fm.drag = .{ .column = k };
                    return;
                }
                if (e.x < contentRight(fm)) sortBy(fm, columnAt(fm, e.x));
                return;
            };
            if (barRect(fm)) |b| if (b.contains(e.x, e.y)) {
                if (e.a != 1) return;
                const th = thumbRect(fm).?;
                if (th.contains(e.x, e.y)) {
                    fm.drag = .{ .thumb = e.y - th.top };
                } else {
                    // a page up or down:
                    const page: isize = @intCast(@max(1, visibleRows(fm) -| 1));
                    setTop(fm, @as(isize, @intCast(fm.top)) + if (e.y < th.top) -page else page);
                }
                return paint(fm);
            };
            const hit = hitEntry(fm, e.x, e.y);
            if (e.a == 2) return contextMenu(fm, hit, e.x, e.y);
            if (e.a != 1) return;
            const ctrl = e.b & (M.left_ctrl | M.right_ctrl) != 0;
            const shift = e.b & (M.left_shift | M.right_shift) != 0;
            // a selected one pressed alone: the selection kept for
            // a drag, made alone when let go:
            const alone = hit != null and !ctrl and !shift and fm.entries.items[hit.?].selected;
            if (hit) |i| {
                if (alone) {
                    fm.cursor = i;
                    fm.anchor = i;
                } else clickSelect(fm, i, ctrl, shift);
                fm.press = .{ .x = e.x, .y = e.y, .i = i, .alone = alone };
            } else if (!ctrl and !shift) {
                selectOnly(fm, null);
                countStatus(fm);
            }
            const now = zdos.millis();
            if (hit != null and !ctrl and !shift and fm.last_click.i == hit and now - fm.last_click.at < 500) {
                fm.last_click = .{};
                fm.press = null;
                return openEntry(fm, hit.?);
            }
            fm.last_click = .{ .i = hit, .at = now };
            return paint(fm);
        } else if (placeAt(fm, e.x, e.y)) |k| {
            if (e.a == 2) return placeMenu(fm, k, e.x, e.y);
            if (e.a != 1) return;
            fm.ui.focus = null;
            fm.ui.cues = false;
            fm.on_places = true;
            fm.place_cursor = k;
            var copy: [300]u8 = undefined;
            const p = fm.places[k];
            @memcpy(copy[0..p.path_len], p.path[0..p.path_len]);
            return go(fm, copy[0..p.path_len], false);
        },
        K.wheel => if (listRect(fm).contains(e.x, e.y)) {
            // positive: away from the user, up:
            const d: i32 = @bitCast(e.a);
            setTop(fm, @as(isize, @intCast(fm.top)) - 3 * @as(isize, d));
            return paint(fm);
        },
        K.mouse_move => switch (fm.drag) {
            .none => {
                if (fm.press) |p| if (@abs(e.x - p.x) > ex.s.px(4) or @abs(e.y - p.y) > ex.s.px(4)) return startDrag(fm);
                pointerFor(fm, e.x, e.y);
                hotPlace(fm, placeAt(fm, e.x, e.y));
            },
            .thumb => |grab| {
                dragThumb(fm, e.y - grab);
                return paint(fm);
            },
            .column => |k| {
                resizeColumn(fm, k, e.x);
                return paint(fm);
            },
        },
        K.button_up => if (e.a == 1) {
            if (fm.press) |p| {
                fm.press = null;
                if (p.alone and p.i < fm.entries.items.len) {
                    clickSelect(fm, p.i, false, false);
                    return paint(fm);
                }
            }
            if (fm.drag != .none) {
                fm.drag = .none;
                pointerFor(fm, e.x, e.y);
                return paint(fm);
            }
        },
        K.drag_enter, K.drag_over => return dragOver(fm, e),
        K.drag_leave => return dragLeave(fm),
        K.drag_drop => return dropHere(fm, e),
        K.drag_end, K.drag_effect => return,
        K.mouse_leave => {
            hotPlace(fm, null);
            if (resize_pointer and fm.drag == .none) {
                resize_pointer = false;
                ex.client.setPointer(.arrow) catch {};
            }
        },
        K.key_down => if (keys(fm, e.a, e.b)) return,
        else => {},
    }
    switch (fm.ui.event(e)) {
        .none, .activate, .header => {},
        .redraw => if (fm.ui.takeHover()) |r| paintIn(fm, r) else paint(fm),
        .changed => paint(fm),
        .enter => if (fm.ui.focus == fm.f_path) {
            const typed = std.mem.trim(u8, fm.ui.get(fm.f_path).value(), " ");
            if (!actions.openAddress(typed)) go(fm, typed, false);
        },
        .escape => {
            fm.ui.get(fm.f_path).set(fm.dir());
            fm.ui.focus = null;
            paint(fm);
        },
        .pressed => |i| pressed(fm, i),
    }
}

// DRAG AND DROP: the selection dragged (its paths, ZWIN's drag);
// a drag over the list goes into the folder under the pointer, else
// the one shown; over the places into theirs

fn startDrag(fm: *Fm) void {
    fm.press = null;
    if (fm.atDrives()) return;
    const sel = selection(fm);
    defer actions.freeList(sel);
    if (sel.len == 0) return;
    var data: std.ArrayListUnmanaged(u8) = .empty;
    defer data.deinit(a);
    for (sel, 0..) |p, i| {
        if (i > 0) data.append(a, '\n') catch return;
        data.appendSlice(a, p) catch return;
    }
    const D = zwin.Drop;
    ex.client.dragStart(fm.win.id, data.items, D.copy | D.move | D.link, D.files) catch {};
}

// The folder a drop at x, y goes into (the entry or place marked)
fn dropDir(fm: *Fm, x: i32, y: i32, buf: []u8) ?[]const u8 {
    fm.drop_entry = null;
    fm.drop_place = null;
    if (listRect(fm).contains(x, y)) {
        if (headRect(fm)) |hr| if (hr.contains(x, y)) return null;
        if (hitEntry(fm, x, y)) |i| {
            const en = &fm.entries.items[i];
            if (en.drive != 0) {
                fm.drop_entry = i;
                return std.fmt.bufPrint(buf, "{c}:\\", .{en.drive}) catch null;
            }
            if (en.is_dir) {
                fm.drop_entry = i;
                return ex.join(buf, fm.dir(), en.text());
            }
        }
        if (fm.atDrives()) return null;
        return fm.dir();
    }
    const k = placeAt(fm, x, y) orelse return null;
    const p = &fm.places[k];
    if (p.path_len == 0) return null;
    fm.drop_place = k;
    const n = @min(p.path_len, buf.len);
    @memcpy(buf[0..n], p.path[0..n]);
    return buf[0..n];
}

fn dropEffectAt(fm: *Fm, e: zwin.Event, fresh: bool, buf: []u8) struct { dir: ?[]const u8, effect: u32 } {
    const paths = actions.dragPaths(fresh);
    const dir = dropDir(fm, e.x, e.y, buf) orelse return .{ .dir = null, .effect = 0 };
    return .{ .dir = dir, .effect = actions.dropEffect(paths, dir, e.a & 7, e.b) };
}

fn dragOver(fm: *Fm, e: zwin.Event) void {
    const was = .{ fm.drop_entry, fm.drop_place };
    var buf: [700]u8 = undefined;
    const r = dropEffectAt(fm, e, e.kind == zwin.EventKind.drag_enter, &buf);
    ex.client.dragAnswer(fm.win.id, r.effect);
    // marked only where it would go:
    if (r.effect == 0) {
        fm.drop_entry = null;
        fm.drop_place = null;
    }
    if (was[0] != fm.drop_entry or was[1] != fm.drop_place) paint(fm);
}

fn dragLeave(fm: *Fm) void {
    actions.dragDone();
    if (fm.drop_entry == null and fm.drop_place == null) return;
    fm.drop_entry = null;
    fm.drop_place = null;
    paint(fm);
}

fn dropHere(fm: *Fm, e: zwin.Event) void {
    var buf: [700]u8 = undefined;
    const r = dropEffectAt(fm, e, false, &buf);
    fm.drop_entry = null;
    fm.drop_place = null;
    paint(fm);
    if (r.dir) |dir| {
        var copy: [700]u8 = undefined;
        @memcpy(copy[0..dir.len], dir);
        actions.drop(actions.dragPaths(false), copy[0..dir.len], r.effect, fm.win.id, fm.win.id);
    } else actions.dropDone(fm.win.id);
    actions.dragDone();
}

fn pressed(fm: *Fm, i: usize) void {
    if (i == fm.b_back) {
        const prev = fm.back.pop() orelse return paint(fm);
        defer a.free(prev);
        return go(fm, prev, true);
    }
    if (i == fm.b_up) return up(fm);
    if (i == fm.b_view) {
        fm.icons = !fm.icons;
        fm.top = 0;
        ex.config.icons = fm.icons;
        ex.config.save();
        return paint(fm);
    }
    if (i == fm.b_cancel) ops.cancel();
    paint(fm);
}

// Tab, as Windows' Explorer: the bar's widgets, the places, the
// list, round again (Shift: back)
fn tabParts(fm: *Fm, back: bool) void {
    fm.ui.cues = true;
    if (fm.ui.focus != null) {
        if (fm.ui.tabWithin(back)) return;
        fm.ui.setFocus(null);
        fm.on_places = !back;
        if (fm.on_places) toPlaces(fm);
        return;
    }
    if (fm.on_places == back) {
        // on to the widgets: from the list, from the places back
        if (fm.ui.tabWithin(back)) return;
    }
    fm.on_places = !fm.on_places;
    if (fm.on_places) toPlaces(fm);
}

// The places entered: at the one shown
fn toPlaces(fm: *Fm) void {
    fm.place_cursor = 0;
    for (fm.places[0..fm.place_count], 0..) |p, k| {
        if (std.ascii.eqlIgnoreCase(p.path[0..p.path_len], fm.dir())) fm.place_cursor = k;
    }
}

// The places' keys: arrows go there, as Windows' navigation pane
fn placeKeys(fm: *Fm, code: u32) bool {
    if (fm.place_count == 0) return false;
    const last = fm.place_count - 1;
    fm.place_cursor = switch (code) {
        0xE048 => fm.place_cursor -| 1,
        0xE050 => @min(fm.place_cursor + 1, last),
        0xE047 => 0,
        0xE04F => last,
        0x1C, 0xE01C, 0x39 => fm.place_cursor,
        else => return false,
    };
    var copy: [300]u8 = undefined;
    const p = fm.places[fm.place_cursor];
    @memcpy(copy[0..p.path_len], p.path[0..p.path_len]);
    // the arrows only pass by:
    goTo(fm, copy[0..p.path_len], false, code == 0x1C or code == 0xE01C or code == 0x39);
    return true;
}

// The list's keys, unless the path bar has the focus; true: taken
fn keys(fm: *Fm, code: u32, mods: u32) bool {
    const M = zdos.Mod;
    if (code == 0x0F and mods & (M.left_ctrl | M.right_ctrl | M.left_alt | M.right_alt) == 0) {
        tabParts(fm, mods & (M.left_shift | M.right_shift) != 0);
        paint(fm);
        return true;
    }
    if (fm.ui.focus) |f| if (fm.ui.get(f).kind == .field) return false;
    if (fm.on_places and fm.ui.focus == null and placeKeys(fm, code)) return true;
    const ctrl = mods & (M.left_ctrl | M.right_ctrl) != 0;
    const shift = mods & (M.left_shift | M.right_shift) != 0;
    const alt = mods & (M.left_alt | M.right_alt) != 0;
    const n = fm.entries.items.len;
    const unit: usize = if (fm.icons) perRow(fm) else 1;
    const cur = fm.cursor;
    const move = struct {
        fn to(f: *Fm, k: usize, sh: bool, ct: bool) void {
            if (f.entries.items.len == 0) return;
            const i = @min(k, f.entries.items.len - 1);
            f.ui.cues = true;
            if (ct and !sh) {
                f.cursor = i;
                scrollTo(f, i);
                return;
            }
            clickSelect(f, i, false, sh);
        }
    }.to;
    switch (code) {
        0xE048 => move(fm, if (cur) |c| c -| unit else 0, shift, ctrl),
        0xE050 => move(fm, if (cur) |c| c + unit else 0, shift, ctrl),
        0xE04B => if (fm.icons) move(fm, if (cur) |c| c -| 1 else 0, shift, ctrl) else return true,
        0xE04D => if (fm.icons) move(fm, if (cur) |c| c + 1 else 0, shift, ctrl) else return true,
        0xE047 => move(fm, 0, shift, ctrl),
        0xE04F => move(fm, n, shift, ctrl),
        0x39 => if (ctrl) if (cur) |c| { // Ctrl+Space: toggles
            fm.entries.items[c].selected = !fm.entries.items[c].selected;
            countStatus(fm);
        },
        0x1C, 0xE01C => if (alt) run(fm, Cmd.properties) else if (cur) |c| openEntry(fm, c),
        0x0E => up(fm),
        0xE053 => run(fm, Cmd.delete),
        0x3C => run(fm, Cmd.rename), // F2
        0x3F => reload(fm, {}), // F5
        0xE05D => contextMenu(fm, cur, @divFloor(fm.win.surface.width, 2), @divFloor(fm.win.surface.height, 2)), // the menu key
        else => {
            if (!ctrl) return false;
            switch (zdos.win32.virtualKey(@truncate(code))) {
                'A' => run(fm, Cmd.select_all),
                'C' => run(fm, Cmd.copy),
                'X' => run(fm, Cmd.cut),
                'V' => run(fm, Cmd.paste),
                'N' => if (shift) run(fm, Cmd.new_folder),
                'L' => {
                    fm.ui.setFocus(fm.f_path);
                    fm.ui.get(fm.f_path).selectAll();
                },
                else => return false,
            }
        },
    }
    paint(fm);
    return true;
}
