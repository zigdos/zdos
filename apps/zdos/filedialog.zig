// OPEN AND SAVE AS for ZDOS's programs, modal to the host's window,
// one at a time. The host passes the events of its window (owns) to
// event and its timer to tick.
const std = @import("std");
const zdos = @import("zdos.zig");
const sys = @import("system.zig");
const gdi = @import("gdi/gdi.zig");
const zwin = @import("zwin.zig");
const uikit = @import("ui.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const a = zdos.allocator;

pub const Mode = enum { open, save, folder };

// A type in the dropdown: "Pictures", "PNG,JPG" ("" every file)
pub const Filter = struct {
    label: []const u8,
    exts: []const u8 = "",
};

pub const Options = struct {
    title: []const u8 = "",
    mode: Mode = .open,
    filters: []const Filter = &.{},
    start: []const u8 = "", // a file or folder to begin at
    name: []const u8 = "", // save: the name offered
    many: bool = false, // open: several files, done gets a path per line
};

pub const Done = *const fn (path: []const u8) void;

const width = 600;
const height = 440;
const places_width = 120;
const max_entries = 4096;
const max_filters = 8;

const Entry = struct {
    name: [128]u8 = undefined,
    len: usize = 0,
    dir: bool = false,
    size: u64 = 0,
    modified: @import("abi").Time = undefined,
    marked: bool = false,

    fn label(e: *const Entry) []const u8 {
        return e.name[0..e.len];
    }
};

const Place = struct { label: [40]u8 = undefined, label_len: usize = 0, path: [300]u8 = undefined, path_len: usize = 0 };

const TypeOf = struct {
    label: [48]u8 = undefined,
    label_len: usize = 0,
    exts: [8][8]u8 = undefined, // ".PNG" ...
    ext_len: [8]usize = undefined,
    ext_count: usize = 0,
};

const columns = [_]uikit.Column{
    .{ .title = "Name" },
    .{ .title = "Size", .width = 80, .right = true },
    .{ .title = "Modified", .width = 130 },
};

const State = struct {
    win: zwin.Window,
    ui: uikit.Ui,
    host: uikit.Host,
    done: Done,
    mode: Mode,
    types: [max_filters]TypeOf = undefined,
    type_labels: [max_filters][]const u8 = undefined,
    type_count: usize = 0,
    dir: [300]u8 = undefined,
    dir_len: usize = 0,
    entries: std.ArrayListUnmanaged(Entry) = .empty,
    places: [16]Place = undefined,
    place_count: usize = 0,
    note: [160]u8 = undefined,
    note_len: usize = 0,
    note_bad: bool = false,
    confirm: bool = false, // save: a file there, Replace asked
    making: bool = false, // the name a new folder's
    many: bool = false,
    anchor: usize = 0, // start of a Shift+click range
    // the widgets:
    up: usize = 0,
    new_dir: usize = 0,
    path: usize = 0,
    place_list: usize = 0,
    list: usize = 0,
    name: usize = 0,
    kind: usize = 0,
    ok: usize = 0,
    cancel: usize = 0,

    fn folder(st: *const State) []const u8 {
        return st.dir[0..st.dir_len];
    }

    fn sel(st: *State) ?usize {
        return st.ui.get(st.list).sel;
    }

    fn typeOf(st: *State) ?*const TypeOf {
        if (st.type_count == 0) return null;
        return &st.types[@min(st.ui.get(st.kind).sel orelse 0, st.type_count - 1)];
    }
};

var state: ?*State = null;

// THE LISTS' ROWS (uikit.Source)

fn of(ctx: *anyopaque) *State {
    return @ptrCast(@alignCast(ctx));
}

fn entryCount(ctx: *anyopaque) usize {
    return of(ctx).entries.items.len;
}

fn entryCell(ctx: *anyopaque, row: usize, col: usize, buf: []u8) []const u8 {
    const e = &of(ctx).entries.items[row];
    return switch (col) {
        0 => e.label(),
        1 => if (e.dir) "" else sizeText(buf, e.size),
        else => std.fmt.bufPrint(buf, "{d}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}", .{ e.modified.year, e.modified.month, e.modified.day, e.modified.hour, e.modified.minute }) catch "",
    };
}

fn entryIcon(ctx: *anyopaque, row: usize) ?gdi.icons.Kind {
    const e = &of(ctx).entries.items[row];
    return if (e.dir) .folder else gdi.icons.kindOf(e.label());
}

fn entryMarked(ctx: *anyopaque, row: usize) bool {
    return of(ctx).entries.items[row].marked;
}

fn placeCount(ctx: *anyopaque) usize {
    return of(ctx).place_count;
}

fn placeCell(ctx: *anyopaque, row: usize, _: usize, _: []u8) []const u8 {
    const p = &of(ctx).places[row];
    return p.label[0..p.label_len];
}

fn placeIcon(ctx: *anyopaque, row: usize) ?gdi.icons.Kind {
    const p = &of(ctx).places[row];
    return if (p.path_len == 3 and p.path[1] == ':') .drive else .folder;
}

fn sizeText(buf: []u8, n: u64) []const u8 {
    if (n < 1024) return std.fmt.bufPrint(buf, "{d} B", .{n}) catch "";
    const units = [_][]const u8{ "KB", "MB", "GB", "TB" };
    var v: f64 = @floatFromInt(n);
    var k: usize = 0;
    v /= 1024;
    while (v >= 1024 and k + 1 < units.len) : (k += 1) v /= 1024;
    return std.fmt.bufPrint(buf, "{d:.1} {s}", .{ v, units[k] }) catch "";
}

fn join(buf: []u8, dir: []const u8, name: []const u8) []const u8 {
    const sep = if (dir.len > 0 and dir[dir.len - 1] == '\\') "" else "\\";
    return std.fmt.bufPrint(buf, "{s}{s}{s}", .{ dir, sep, name }) catch dir;
}

fn copyTo(dst: []u8, src: []const u8) usize {
    const n = @min(src.len, dst.len);
    @memcpy(dst[0..n], src[0..n]);
    return n;
}

// OPENING AND CLOSING

pub fn owns(id: u32) bool {
    const st = state orelse return false;
    return st.win.id == id;
}

pub fn isOpen() bool {
    return state != null;
}

pub fn open(host: uikit.Host, opts: Options, done: Done) void {
    // one at a time, the new question in the old one's place:
    close();
    const st = a.create(State) catch return;
    st.* = .{ .win = undefined, .ui = host.newUi(), .host = host, .done = done, .mode = opts.mode, .many = opts.many and opts.mode == .open };
    const title = if (opts.title.len > 0) opts.title else switch (opts.mode) {
        .open => "Open",
        .save => "Save as",
        .folder => "Choose a folder",
    };
    st.win = host.window(title, width, height) orelse {
        a.destroy(st);
        return;
    };
    st.ui.window = &st.win;
    state = st;
    for (opts.filters) |f| addType(st, f.label, f.exts);
    if (st.type_count == 0) addType(st, if (opts.mode == .folder) "Folders" else "All files", "");
    var w: uikit.Widget = .{ .kind = .button, .glyph = .up, .flat = true };
    w.set("Up");
    st.up = st.ui.add(w);
    w = .{ .kind = .button, .flat = true };
    w.set("New folder");
    st.new_dir = st.ui.add(w);
    st.path = st.ui.add(.{ .kind = .field });
    st.place_list = st.ui.add(.{ .kind = .list, .flat = true, .source = .{ .ctx = st, .count = placeCount, .cell = placeCell, .icon = placeIcon } });
    st.list = st.ui.add(.{ .kind = .list, .columns = &columns, .source = .{ .ctx = st, .count = entryCount, .cell = entryCell, .icon = entryIcon, .marked = if (st.many) entryMarked else null } });
    st.name = st.ui.add(.{ .kind = .field });
    st.kind = st.ui.add(.{ .kind = .dropdown, .items = st.type_labels[0..st.type_count], .sel = 0 });
    w = .{ .kind = .button, .default = true };
    st.ok = st.ui.add(w);
    w = .{ .kind = .button };
    w.set("Cancel");
    st.cancel = st.ui.add(w);
    okLabel(st);
    findPlaces(st);
    // the start's folder, else HOME:
    var hb: [300]u8 = undefined;
    const home = zdos.getVar("HOME", &hb) orelse "C:\\";
    var first: []const u8 = home;
    if (opts.start.len > 0) {
        if (zdos.stat(opts.start)) |info| {
            first = if (info.is_dir) opts.start else std.fs.path.dirnameWindows(opts.start) orelse home;
        } else |_| {
            // a file gone: its folder, if that is there
            if (std.fs.path.dirnameWindows(opts.start)) |d| {
                if (zdos.stat(d)) |_| first = d else |_| {}
            }
        }
    }
    var copy: [300]u8 = undefined;
    go(st, copy[0..copyTo(&copy, first)]);
    // the name: the one offered, else the start's file
    const start_file = if (opts.start.len > 0 and !std.mem.endsWith(u8, opts.start, "\\")) std.fs.path.basenameWindows(opts.start) else "";
    if (opts.name.len > 0) setName(st, opts.name) else if (start_file.len > 0) selectName(st, start_file);
    st.ui.setFocus(if (opts.mode == .save) st.name else st.list);
    if (opts.mode == .save) st.ui.get(st.name).selectAll();
    layout(st);
    host.client.show(&st.win, true) catch {};
    paint(st);
}

pub fn close() void {
    const st = state orelse return;
    st.host.client.destroy(&st.win);
    st.entries.deinit(a);
    st.ui.deinit();
    a.destroy(st);
    state = null;
}

fn addType(st: *State, label: []const u8, exts: []const u8) void {
    if (st.type_count == max_filters) return;
    var t: TypeOf = .{};
    var it = std.mem.tokenizeAny(u8, exts, ",; *.");
    while (it.next()) |x| {
        if (t.ext_count == t.exts.len or x.len > 7) continue;
        t.exts[t.ext_count][0] = '.';
        @memcpy(t.exts[t.ext_count][1..][0..x.len], x);
        t.ext_len[t.ext_count] = x.len + 1;
        t.ext_count += 1;
    }
    t.label_len = copyTo(&t.label, label);
    st.types[st.type_count] = t;
    st.type_labels[st.type_count] = st.types[st.type_count].label[0..t.label_len];
    st.type_count += 1;
}

fn addPlace(st: *State, label: []const u8, path: []const u8) void {
    if (st.place_count == st.places.len) return;
    var p: Place = .{};
    p.label_len = copyTo(&p.label, label);
    p.path_len = copyTo(&p.path, path);
    st.places[st.place_count] = p;
    st.place_count += 1;
}

fn findPlaces(st: *State) void {
    var hb: [300]u8 = undefined;
    if (zdos.getVar("HOME", &hb)) |home| {
        addPlace(st, "Home", home);
        var b: [400]u8 = undefined;
        const desk = join(&b, home, "Desktop");
        if (zdos.stat(desk)) |_| addPlace(st, "Desktop", desk) else |_| {}
    }
    var i: u32 = 0;
    while (sys.driveAt(i)) |d| : (i += 1) {
        if (d.letter == 0 or d.hidden) continue;
        // a server that was away may be back:
        const is_net = @hasField(@TypeOf(d), "file_system") and d.file_system == .p9;
        if (!d.ready and !is_net) continue;
        var lb: [40]u8 = undefined;
        var pb: [4]u8 = undefined;
        const label = std.fmt.bufPrint(&lb, "{c}: {s}", .{ d.letter, d.label() }) catch continue;
        addPlace(st, label, std.fmt.bufPrint(&pb, "{c}:\\", .{d.letter}) catch continue);
    }
}

fn wanted(st: *State, name: []const u8) bool {
    const t = st.typeOf() orelse return true;
    if (t.ext_count == 0) return true;
    for (0..t.ext_count) |k| {
        if (std.ascii.endsWithIgnoreCase(name, t.exts[k][0..t.ext_len[k]])) return true;
    }
    return false;
}

// THE FOLDER: its entries, folders first; unchanged if unreadable

fn go(st: *State, path: []const u8) void {
    const d = zdos.openDir(path) catch {
        setNote(st, true, "Can't open {s}", .{path});
        return;
    };
    defer d.close();
    st.dir_len = copyTo(&st.dir, path);
    list(st, d);
    st.anchor = 0;
    if (st.many) tellMarked(st);
    st.ui.get(st.list).top = 0;
    st.ui.select(st.list, null);
    st.ui.get(st.path).set(st.folder());
    // the place it is, exactly, marked:
    st.ui.get(st.place_list).sel = null;
    for (st.places[0..st.place_count], 0..) |*p, k| {
        if (std.ascii.eqlIgnoreCase(std.mem.trimRight(u8, p.path[0..p.path_len], "\\"), std.mem.trimRight(u8, st.folder(), "\\"))) st.ui.get(st.place_list).sel = k;
    }
}

fn list(st: *State, d: zdos.Dir) void {
    st.entries.clearRetainingCapacity();
    var e: zdos.DirEntry = undefined;
    while (d.next(&e) catch false) {
        const n = e.name();
        if (n.len == 0 or n[0] == '.' or n.len > 128) continue;
        if (!e.is_dir and (st.mode == .folder or !wanted(st, n))) continue;
        if (st.entries.items.len == max_entries) break;
        var en: Entry = .{ .dir = e.is_dir, .len = n.len, .size = e.size, .modified = e.modified };
        @memcpy(en.name[0..n.len], n);
        st.entries.append(a, en) catch break;
    }
    std.mem.sort(Entry, st.entries.items, {}, struct {
        fn lt(_: void, x: Entry, y: Entry) bool {
            if (x.dir != y.dir) return x.dir;
            return std.ascii.lessThanIgnoreCase(x.label(), y.label());
        }
    }.lt);
}

// The same folder again (the type changed, a folder made)
fn reread(st: *State) void {
    var copy: [300]u8 = undefined;
    go(st, copy[0..copyTo(&copy, st.folder())]);
}

fn selectName(st: *State, name: []const u8) void {
    for (st.entries.items, 0..) |*en, i| {
        if (!std.ascii.eqlIgnoreCase(en.label(), name)) continue;
        st.ui.select(st.list, i);
        if (!en.dir) setName(st, name);
        return;
    }
}

fn setName(st: *State, name: []const u8) void {
    st.ui.get(st.name).set(name);
    unconfirm(st);
}

fn upward(st: *State) void {
    const parent = std.fs.path.dirnameWindows(st.folder()) orelse return;
    var copy: [300]u8 = undefined;
    const pn = copyTo(&copy, parent);
    var wb: [128]u8 = undefined;
    const wn = copyTo(&wb, std.fs.path.basenameWindows(st.folder()));
    go(st, copy[0..pn]);
    selectName(st, wb[0..wn]);
}

// SEVERAL FILES: Ctrl adds or removes one, Shift marks a range

fn mark(st: *State, i: usize, mods: u32) void {
    const M = zdos.Mod;
    const shift = mods & (M.left_shift | M.right_shift) != 0;
    const ctrl = mods & (M.left_ctrl | M.right_ctrl) != 0;
    const l = st.entries.items;
    if (ctrl and !shift) {
        l[i].marked = !l[i].marked and !l[i].dir;
        if (!l[i].marked) st.ui.get(st.list).sel = null;
    } else {
        if (!ctrl) unmark(st);
        const from = if (shift) @min(st.anchor, l.len - 1) else i;
        for (l[@min(from, i) .. @max(from, i) + 1]) |*en| en.marked = !en.dir;
    }
    if (!shift) st.anchor = i;
    tellMarked(st);
}

fn unmark(st: *State) void {
    for (st.entries.items) |*en| en.marked = false;
}

fn tellMarked(st: *State) void {
    var n: usize = 0;
    var one: usize = 0;
    for (st.entries.items, 0..) |*en, i| if (en.marked) {
        n += 1;
        one = i;
    };
    if (!st.making) if (n < 2) setName(st, if (n == 1) st.entries.items[one].label() else "") else nameMarked(st);
    if (n > 1) setNote(st, false, "{d} files", .{n}) else setNote(st, false, "Ctrl or Shift and a click: several files, Ctrl+A: all", .{});
}

// "A.TXT" "B.TXT", as many as the field holds
fn nameMarked(st: *State) void {
    const w = st.ui.get(st.name);
    var b: [w.text.len]u8 = undefined;
    var n: usize = 0;
    for (st.entries.items) |*en| if (en.marked) {
        const room = b.len - "...".len;
        const part = std.fmt.bufPrint(b[n..@max(n, room)], "\"{s}\" ", .{en.label()}) catch {
            @memcpy(b[n..][0..3], "...");
            n += 3;
            break;
        };
        n += part.len;
    };
    setName(st, std.mem.trimRight(u8, b[0..n], " "));
    w.caret = 0;
    w.anchor = 0;
}

// Typed names, each in quotes
fn finishNames(st: *State, names: []const u8) void {
    var all: std.ArrayListUnmanaged(u8) = .empty;
    defer all.deinit(a);
    var parts = std.mem.splitScalar(u8, names, '"');
    while (parts.next()) |part| {
        const typed = std.mem.trim(u8, part, " ");
        if (typed.len == 0) continue;
        var b: [500]u8 = undefined;
        const full = if (std.mem.indexOfScalar(u8, typed, ':') != null) typed else join(&b, st.folder(), typed);
        const there = if (zdos.stat(full)) |x| !x.is_dir else |_| false;
        if (!there) return setNote(st, true, "No such file: {s}", .{typed});
        all.appendSlice(a, full) catch return;
        all.append(a, '\n') catch return;
    }
    if (all.items.len == 0) return;
    const done = st.done;
    close();
    done(all.items);
}

fn countMarked(st: *const State) usize {
    var n: usize = 0;
    for (st.entries.items) |*en| n += @intFromBool(en.marked);
    return n;
}

// Answers with the marked paths, one per line; false: none marked
fn finishMarked(st: *State) bool {
    var all: std.ArrayListUnmanaged(u8) = .empty;
    defer all.deinit(a);
    for (st.entries.items) |*en| if (en.marked) {
        var b: [500]u8 = undefined;
        all.appendSlice(a, join(&b, st.folder(), en.label())) catch return false;
        all.append(a, '\n') catch return false;
    };
    if (all.items.len == 0) return false;
    const done = st.done;
    close();
    done(all.items);
    return true;
}

// THE ANSWER

fn setNote(st: *State, bad: bool, comptime fmt: []const u8, args: anytype) void {
    st.note_len = (std.fmt.bufPrint(&st.note, fmt, args) catch st.note[0..0]).len;
    st.note_bad = bad;
}

fn okLabel(st: *State) void {
    st.ui.get(st.ok).set(if (st.making) "Create" else if (st.confirm) "Replace" else switch (st.mode) {
        .open => "Open",
        .save => "Save",
        .folder => "Choose",
    });
}

fn unconfirm(st: *State) void {
    if (!st.confirm) return;
    st.confirm = false;
    st.note_len = 0;
    okLabel(st);
}

fn finish(st: *State, path: []const u8) void {
    const done = st.done;
    var copy: [500]u8 = undefined;
    const n = copyTo(&copy, path);
    close();
    done(copy[0..n]);
}

fn hasExt(name: []const u8) bool {
    return std.mem.indexOfScalar(u8, std.fs.path.basenameWindows(name), '.') != null;
}

// OK or Enter: a folder's name entered, a file's taken (save: with
// the type's extension; one there replaced when asked again)
fn accept(st: *State) void {
    const typed = std.mem.trim(u8, st.ui.get(st.name).value(), " \"");
    if (st.making) return makeFolder(st, typed);
    if (countMarked(st) > 1 and finishMarked(st)) return;
    if (st.many and std.mem.indexOfScalar(u8, typed, '"') != null) return finishNames(st, typed);
    if (typed.len == 0) {
        if (st.mode == .folder) return finishFolder(st);
        if (st.sel()) |i| if (st.entries.items[i].dir) return take(st, i);
        return;
    }
    var b: [500]u8 = undefined;
    var full = if (std.mem.indexOfScalar(u8, typed, ':') != null) typed else join(&b, st.folder(), typed);
    if (zdos.stat(full)) |info| {
        if (info.is_dir) {
            if (st.mode == .folder) return finish(st, full);
            var copy: [300]u8 = undefined;
            go(st, copy[0..copyTo(&copy, full)]);
            st.ui.get(st.name).set("");
            return;
        }
    } else |_| {}
    if (st.mode == .folder) return setNote(st, true, "No such folder: {s}", .{full});
    if (st.mode == .open) {
        if (zdos.stat(full)) |_| return finish(st, full) else |_| {}
        return setNote(st, true, "No such file: {s}", .{std.fs.path.basenameWindows(full)});
    }
    // save: the type's extension when it has none
    var xb: [510]u8 = undefined;
    if (!hasExt(full)) if (st.typeOf()) |t| if (t.ext_count > 0) {
        full = std.fmt.bufPrint(&xb, "{s}{s}", .{ full, t.exts[0][0..t.ext_len[0]] }) catch full;
    };
    const parent = std.fs.path.dirnameWindows(full) orelse "";
    if (parent.len > 0) {
        if (zdos.stat(parent)) |_| {} else |_| return setNote(st, true, "No such folder: {s}", .{parent});
    }
    if (zdos.stat(full)) |info| {
        if (info.is_dir) return setNote(st, true, "{s} is a folder", .{std.fs.path.basenameWindows(full)});
        if (!st.confirm) {
            st.confirm = true;
            okLabel(st);
            return setNote(st, false, "{s} is there already. Replace it?", .{std.fs.path.basenameWindows(full)});
        }
    } else |_| {}
    finish(st, full);
}

// The one selected in the list, else the one it shows
fn finishFolder(st: *State) void {
    var b: [500]u8 = undefined;
    finish(st, if (st.sel()) |i| join(&b, st.folder(), st.entries.items[i].label()) else st.folder());
}

// Entry i chosen: a folder opened, a file given
fn take(st: *State, i: usize) void {
    const en = st.entries.items[i];
    if (en.dir) {
        var b: [500]u8 = undefined;
        const p = join(&b, st.folder(), en.label());
        var copy: [300]u8 = undefined;
        return go(st, copy[0..copyTo(&copy, p)]);
    }
    setName(st, en.label());
    accept(st);
}

// NEW FOLDER: the name field asks its name, Create makes it

fn startFolder(st: *State) void {
    st.making = true;
    st.confirm = false;
    st.ui.get(st.name).set("New folder");
    st.ui.setFocus(st.name);
    st.ui.get(st.name).selectAll();
    setNote(st, false, "The new folder's name, then Create", .{});
    okLabel(st);
}

fn stopFolder(st: *State) void {
    st.making = false;
    st.note_len = 0;
    st.ui.get(st.name).set("");
    okLabel(st);
}

fn makeFolder(st: *State, name: []const u8) void {
    if (name.len == 0) return;
    var b: [500]u8 = undefined;
    const p = join(&b, st.folder(), name);
    zdos.makeDir(p) catch |err| return setNote(st, true, "Can't make {s}: {s}", .{ name, zdos.message(err) });
    var nb: [128]u8 = undefined;
    const n = copyTo(&nb, name);
    stopFolder(st);
    reread(st);
    selectName(st, nb[0..n]);
}

// The type changed: the list again; save: the name's extension too
fn typeChanged(st: *State) void {
    if (st.mode == .save) if (st.typeOf()) |t| if (t.ext_count > 0) {
        const cur = st.ui.get(st.name).value();
        const dot = std.mem.lastIndexOfScalar(u8, cur, '.');
        var b: [256]u8 = undefined;
        const stem = if (dot) |k| cur[0..k] else cur;
        if (stem.len > 0) setName(st, std.fmt.bufPrint(&b, "{s}{s}", .{ stem, t.exts[0][0..t.ext_len[0]] }) catch cur);
    };
    reread(st);
}

// LAYOUT: the path bar, places and list, the name, type and buttons

fn layout(st: *State) void {
    const s = st.host.scale;
    st.host.resize(&st.win, width, height);
    const W = s.px(width);
    const H = s.px(height);
    const fh = s.px(Theme.field_height);
    const bh = s.px(Theme.button_height);
    const bw = s.px(80);
    const label_w = s.px(78);
    st.ui.get(st.up).rect = Rect.xywh(s.px(12), s.px(12), s.px(32), fh);
    st.ui.get(st.new_dir).rect = Rect.xywh(W - s.px(12 + 100), s.px(12), s.px(100), fh);
    st.ui.get(st.path).rect = .{ .left = s.px(52), .top = s.px(12), .right = W - s.px(12 + 100 + 8), .bottom = s.px(12) + fh };
    const lists_bottom = H - s.px(128);
    st.ui.get(st.place_list).rect = .{ .left = s.px(8), .top = s.px(52), .right = s.px(places_width + 4), .bottom = lists_bottom };
    st.ui.get(st.list).rect = .{ .left = s.px(places_width + 12), .top = s.px(52), .right = W - s.px(12), .bottom = lists_bottom };
    const name_y = H - s.px(92);
    st.ui.get(st.name).rect = .{ .left = s.px(12) + label_w, .top = name_y, .right = W - s.px(12), .bottom = name_y + fh };
    const row_y = H - s.px(12) - bh;
    st.ui.get(st.cancel).rect = Rect.xywh(W - s.px(12) - bw, row_y, bw, bh);
    st.ui.get(st.ok).rect = Rect.xywh(W - s.px(20) - 2 * bw, row_y, bw, bh);
    st.ui.get(st.kind).rect = .{ .left = s.px(12) + label_w, .top = row_y + @divFloor(bh - fh, 2), .right = W - s.px(36) - 2 * bw, .bottom = row_y + @divFloor(bh - fh, 2) + fh };
}

fn paint(st: *State) void {
    paintIn(st, null);
}

// The window, or only what a hover changed
fn paintIn(st: *State, part: ?Rect) void {
    const t = st.host.theme;
    const s = st.host.scale;
    st.ui.t = t;
    st.ui.s = s;
    var only = gdi.Region.init(a);
    defer only.deinit();
    if (part) |r| only.set(r) catch return;
    var c = gdi.Canvas.init(&st.win.surface, if (part != null) &only else null);
    const all = st.win.surface.bounds();
    c.fill(all, t.background);
    st.ui.drawRange(&c, 0, st.ui.widgets.items.len);
    const f = st.host.font() orelse return;
    const nr = st.ui.get(st.name).rect;
    st.ui.textMid(&c, f, .{ .left = s.px(12), .top = nr.top, .right = nr.left, .bottom = nr.bottom }, s.px(12), if (st.making) "Folder:" else "Name:", t.text);
    const kr = st.ui.get(st.kind).rect;
    st.ui.textMid(&c, f, .{ .left = s.px(12), .top = kr.top, .right = kr.left, .bottom = kr.bottom }, s.px(12), "Type:", t.text);
    const lr = st.ui.get(st.list).rect;
    if (st.entries.items.len == 0) {
        const er = Rect.xywh(lr.left, lr.top + s.px(Theme.row_height + 4), lr.width(), s.px(Theme.row_height));
        st.ui.textMid(&c, f, er, lr.left + s.px(8), if (st.mode == .folder) "No folders here" else "Nothing of this type here", t.text_dim);
    }
    if (st.note_len > 0) {
        const r = Rect{ .left = s.px(12), .top = lr.bottom + s.px(6), .right = all.right - s.px(12), .bottom = nr.top - s.px(4) };
        st.ui.textMid(&c, f, r, r.left, st.note[0..st.note_len], if (st.note_bad) t.error_ else t.text);
    }
    st.ui.drawOverlays(&c);
    st.host.client.present(&st.win, if (part) |r| r.intersect(all) else all) catch {};
}

// The host's timer: a tooltip due
pub fn tick() void {
    const st = state orelse return;
    if (st.ui.tick(zdos.millis())) paint(st);
}

// The host's look changed (theme, scale)
pub fn relayout(host: uikit.Host) void {
    const st = state orelse return;
    st.host = host;
    layout(st);
    paint(st);
}

// EVENTS

pub fn event(e: zwin.Event) void {
    const st = state orelse return;
    const K = zwin.EventKind;
    switch (e.kind) {
        K.close => return close(),
        K.size => {
            st.host.client.refresh(&st.win) catch {};
            return paint(st);
        },
        K.key_down => {
            // Enter in the path: that folder
            if ((e.a == 0x1C or e.a == 0xE01C) and st.ui.focus == st.path) {
                const typed = std.mem.trim(u8, st.ui.get(st.path).value(), " \"");
                var copy: [300]u8 = undefined;
                if (zdos.stat(typed)) |info| {
                    if (info.is_dir) go(st, copy[0..copyTo(&copy, typed)]) else setNote(st, true, "{s} is not a folder", .{typed});
                } else |_| setNote(st, true, "No such folder: {s}", .{typed});
                return paint(st);
            }
            // Backspace in the list: up a folder
            if (e.a == 0x0E and st.ui.focus == st.list) {
                upward(st);
                return paint(st);
            }
            // Ctrl+A in the list marks every file:
            if (e.a == 0x1E and e.b & (zdos.Mod.left_ctrl | zdos.Mod.right_ctrl) != 0 and st.many and st.ui.focus == st.list) {
                for (st.entries.items) |*en| en.marked = !en.dir;
                tellMarked(st);
                return paint(st);
            }
            // Esc while naming a folder: not made
            if (e.a == 0x01 and st.making) {
                stopFolder(st);
                return paint(st);
            }
        },
        else => {},
    }
    switch (st.ui.event(e)) {
        .none, .header => {},
        .redraw => if (st.ui.takeHover()) |r| paintIn(st, r) else paint(st),
        .enter => accept(st),
        .escape => return close(),
        .changed => |i| {
            if (i == st.list and st.many) {
                if (st.sel()) |k| mark(st, k, if (e.kind == K.button_down or e.kind == K.key_down) e.b else 0);
            } else if (i == st.list) {
                if (st.sel()) |k| if (!st.entries.items[k].dir and !st.making) setName(st, st.entries.items[k].label());
            } else if (i == st.place_list) {
                if (st.ui.get(st.place_list).sel) |k| {
                    const p = &st.places[k];
                    var copy: [300]u8 = undefined;
                    go(st, copy[0..copyTo(&copy, p.path[0..p.path_len])]);
                }
            } else if (i == st.name) {
                unconfirm(st);
                unmark(st);
            } else if (i == st.kind) {
                typeChanged(st);
            }
            paint(st);
        },
        .activate => |i| {
            if (i == st.list) if (st.sel()) |k| {
                take(st, k);
                if (state == null) return;
            };
            paint(st);
        },
        .pressed => |i| {
            if (i == st.cancel) return close();
            if (i == st.ok) {
                accept(st);
                if (state == null) return;
            } else if (i == st.up) {
                upward(st);
            } else if (i == st.new_dir) {
                startFolder(st);
            }
            paint(st);
        },
    }
}
