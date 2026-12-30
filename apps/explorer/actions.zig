// What the context menus do
const std = @import("std");
const ex = @import("../explorer.zig");
const dialog = @import("dialog.zig");
const ops = @import("ops.zig");
const desktop = @import("desktop.zig");
const files = @import("files.zig");
const popup = @import("popup.zig");
const zdos = @import("../zdos/zdos.zig");
const zwin = @import("../zdos/zwin.zig");

const a = ex.a;

// The menus' ids
pub const Cmd = struct {
    pub const open: u32 = 1;
    pub const cut: u32 = 2;
    pub const copy: u32 = 3;
    pub const paste: u32 = 4;
    pub const delete: u32 = 5;
    pub const rename: u32 = 6;
    pub const properties: u32 = 7;
    pub const new_folder: u32 = 8;
    pub const new_file: u32 = 9;
    pub const refresh: u32 = 10;
    pub const settings: u32 = 11;
    pub const select_all: u32 = 12;
    pub const open_window: u32 = 13; // a folder in a new file manager
    pub const pack_zip: u32 = 14;
    pub const pack_tar: u32 = 15;
    pub const pack_tgz: u32 = 16;
    pub const unpack: u32 = 17;
    pub const console: u32 = 18; // a console in the folder
    pub const edit: u32 = 19; // a shortcut or script in the text editor
};

// Files whose Open runs them, opened as text by Edit; pictures, whose
// Open shows them, edited in Paintz
pub fn editable(name: []const u8) bool {
    return std.ascii.endsWithIgnoreCase(name, ".LNT") or std.ascii.endsWithIgnoreCase(name, ".CMD") or picture(name);
}

fn picture(name: []const u8) bool {
    for ([_][]const u8{ ".BMP", ".GIF", ".PNG", ".JPG", ".JPEG" }) |x| {
        if (std.ascii.endsWithIgnoreCase(name, x)) return true;
    }
    return false;
}

// A file in the text editor: .txt's program (the registry), else KILO;
// a picture in Paintz
pub fn editFile(path: []const u8) void {
    if (picture(path)) {
        var zb: [300]u8 = undefined;
        const paint = ex.findProgram("PAINTZ", &zb) orelse return;
        var pb: [700]u8 = undefined;
        return ex.run(paint, std.fmt.bufPrint(&pb, "\"{s}\"", .{path}) catch return, null);
    }
    var rb: [600]u8 = undefined;
    if (zdos.assoc.command("txt", &rb)) |cmd| {
        var pb: [300]u8 = undefined;
        var ab: [700]u8 = undefined;
        if (zdos.assoc.split(cmd, path, &pb, &ab)) |line| {
            if (zdos.stat(line.program)) |_| return ex.run(line.program, line.args, null) else |_| {}
        }
    }
    var kb: [300]u8 = undefined;
    const kilo = ex.findProgram("KILO", &kb) orelse return;
    var qb: [700]u8 = undefined;
    ex.run(kilo, std.fmt.bufPrint(&qb, "\"{s}\"", .{path}) catch return, null);
}

// scheme://...: by the program of its scheme; false: not one
pub fn openAddress(text: []const u8) bool {
    const k = std.mem.indexOf(u8, text, "://") orelse return false;
    var rb: [600]u8 = undefined;
    const cmd = zdos.assoc.protocolCommand(text[0..k], &rb) orelse return false;
    var pb: [300]u8 = undefined;
    var ab: [900]u8 = undefined;
    const line = zdos.assoc.split(cmd, text, &pb, &ab) orelse return false;
    ex.run(line.program, line.args, null);
    return true;
}

// A menu's list without its item i (one that doesn't apply)
pub fn without(list: []popup.Item, i: usize) []popup.Item {
    std.mem.copyForwards(popup.Item, list[i .. list.len - 1], list[i + 1 ..]);
    return list[0 .. list.len - 1];
}

// PACKING AND UNPACKING by ZIP and TAR (-P: their progress lines),
// as operations (ops): the items into one archive beside them (one's
// name, several the folder's); an archive into a new folder of its
// name (nothing there to ask about)

const Packer = struct { prog: []const u8, args: []const u8, ext: []const u8 };

fn packer(id: u32) Packer {
    return switch (id) {
        Cmd.pack_tar => .{ .prog = "TAR", .args = "C", .ext = ".tar" },
        Cmd.pack_tgz => .{ .prog = "TAR", .args = "C -gz", .ext = ".tgz" },
        else => .{ .prog = "ZIP", .args = "C", .ext = ".zip" },
    };
}

pub fn pack(paths: []const []const u8, id: u32, owner: u32) void {
    if (paths.len == 0) return;
    if (ops.busy()) return files.setStatusOf(owner, "Another operation runs");
    const p = packer(id);
    var pb: [300]u8 = undefined;
    const prog = ex.findProgram(p.prog, &pb) orelse return files.setStatusOf(owner, "No packing program");
    const first = std.mem.trimRight(u8, paths[0], "\\");
    const dir = std.fs.path.dirnameWindows(first) orelse return;
    // one item's name, else the folder's (a drive's root: Archive):
    const base = if (paths.len == 1) std.fs.path.basenameWindows(first) else blk: {
        const b = std.fs.path.basenameWindows(dir);
        break :blk if (b.len == 0 or b[b.len - 1] == ':' or b[b.len - 1] == '\\') "Archive" else b;
    };
    var nb: [300]u8 = undefined;
    var wb: [300]u8 = undefined;
    const name = ops.freeName(dir, std.fmt.bufPrint(&wb, "{s}{s}", .{ base, p.ext }) catch return, &nb);
    var ob: [700]u8 = undefined;
    const out = ex.join(&ob, dir, name);
    var args: std.ArrayListUnmanaged(u8) = .empty;
    defer args.deinit(a);
    args.writer(a).print("{s} -P -y -o \"{s}\"", .{ p.args, out }) catch return;
    for (paths) |item| args.writer(a).print(" \"{s}\"", .{std.mem.trimRight(u8, item, "\\")}) catch return;
    ops.startTask(.pack, prog, args.items, dir, out, name, owner, finished);
}

// The archives unpacked: their endings, longest first, and how
const archives = [_]struct { ext: []const u8, prog: []const u8, args: []const u8 }{
    .{ .ext = ".tar.gz", .prog = "TAR", .args = "X -gz" },
    .{ .ext = ".tar.xz", .prog = "TAR", .args = "X -xz" },
    .{ .ext = ".tgz", .prog = "TAR", .args = "X -gz" },
    .{ .ext = ".txz", .prog = "TAR", .args = "X -xz" },
    .{ .ext = ".tar", .prog = "TAR", .args = "X" },
    .{ .ext = ".zip", .prog = "ZIP", .args = "X" },
};

pub fn isArchive(path: []const u8) bool {
    for (archives) |k| if (std.ascii.endsWithIgnoreCase(path, k.ext)) return true;
    return false;
}

pub fn unpack(path: []const u8, owner: u32) void {
    if (ops.busy()) return files.setStatusOf(owner, "Another operation runs");
    const k = for (archives) |k| {
        if (std.ascii.endsWithIgnoreCase(path, k.ext)) break k;
    } else return;
    var pb: [300]u8 = undefined;
    const prog = ex.findProgram(k.prog, &pb) orelse return files.setStatusOf(owner, "No unpacking program");
    const parent = std.fs.path.dirnameWindows(path) orelse return;
    const base = std.fs.path.basenameWindows(path);
    var nb: [300]u8 = undefined;
    const name = ops.freeName(parent, base[0 .. base.len - k.ext.len], &nb);
    var db: [800]u8 = undefined;
    const dest = ex.join(&db, parent, name);
    var ab: [1700]u8 = undefined;
    const args = std.fmt.bufPrint(&ab, "{s} -P -y -d \"{s}\" \"{s}\"", .{ k.args, dest, path }) catch return;
    ops.startTask(.unpack, prog, args, parent, dest, base, owner, finished);
}

// A console window in dir (its command prompt there)
pub fn consoleHere(dir: []const u8) void {
    var cb: [40]u8 = undefined;
    const console = std.fmt.bufPrint(&cb, "{c}:\\APPS\\CONSOLE.APP", .{ex.drive}) catch return;
    ex.run(console, "", dir);
}

// Copied or cut paths, for Paste
var held: std.ArrayListUnmanaged([]const u8) = .empty;
var held_cut = false;

pub fn freeList(list: [][]const u8) void {
    for (list) |p| a.free(p);
    if (list.len > 0) a.free(list);
}

pub fn canPaste() bool {
    return held.items.len > 0;
}

pub fn hold(paths: []const []const u8, cut: bool) void {
    for (held.items) |p| a.free(p);
    held.clearRetainingCapacity();
    for (paths) |p| {
        const c = a.dupe(u8, p) catch continue;
        held.append(a, c) catch a.free(c);
    }
    held_cut = cut;
    // the paths as text, for other programs:
    var text: std.ArrayListUnmanaged(u8) = .empty;
    defer text.deinit(a);
    for (paths, 0..) |p, i| {
        if (i > 0) text.append(a, '\n') catch {};
        text.appendSlice(a, p) catch {};
    }
    ex.client.setClipboard(text.items) catch {};
}

pub fn paste(dir: []const u8, owner: u32) void {
    if (held.items.len == 0 or ops.busy()) return;
    ops.start(if (held_cut) .move else .copy, held.items, dir, owner, finished);
    if (held_cut) {
        for (held.items) |p| a.free(p);
        held.clearRetainingCapacity();
    }
}

pub fn delete(paths: []const []const u8, owner: u32) void {
    if (paths.len == 0 or ops.busy()) return;
    pending_owner = owner;
    pending.clearRetainingCapacity();
    for (paths) |p| {
        const c = a.dupe(u8, p) catch continue;
        pending.append(a, c) catch a.free(c);
    }
    var mb: [300]u8 = undefined;
    const msg = if (paths.len == 1)
        std.fmt.bufPrint(&mb, "Delete {s}?", .{std.fs.path.basenameWindows(paths[0])}) catch "Delete?"
    else
        std.fmt.bufPrint(&mb, "Delete these {d} items?", .{paths.len}) catch "Delete?";
    dialog.confirm("Delete", msg, "", "Delete", deleteConfirmed);
}

var pending: std.ArrayListUnmanaged([]const u8) = .empty;
var pending_owner: u32 = 0;

fn deleteConfirmed(_: *dialog.Dialog) void {
    ops.start(.delete, pending.items, "", pending_owner, finished);
}

// After an operation: the folders shown again, errors told
fn finished(owner: u32) void {
    // a drop's operation over: its source told (Drop.done):
    if (drop_target != 0) dropDone(drop_target);
    drop_target = 0;
    for (pending.items) |p| a.free(p);
    pending.clearRetainingCapacity();
    desktop.reload();
    files.reloadAll();
    if (ops.failureText()) |m| files.setStatusOf(owner, m);
}

pub fn newFolder(dir: []const u8) void {
    var nb: [200]u8 = undefined;
    dialog.prompt("New folder", "Folder name:", ops.freeName(dir, "New folder", &nb), dir, "Make", newFolderOk);
}

fn newFolderOk(d: *dialog.Dialog) void {
    var pb: [800]u8 = undefined;
    const name = std.mem.trim(u8, d.text(), " ");
    if (name.len == 0) return;
    zdos.makeDir(ex.join(&pb, d.context(), name)) catch |err| return files.setStatusOf(0, zdos.message(err));
    desktop.reload();
    files.reloadAll();
}

pub fn newFile(dir: []const u8) void {
    var nb: [200]u8 = undefined;
    dialog.prompt("New file", "File name:", ops.freeName(dir, "New file.txt", &nb), dir, "Make", newFileOk);
}

fn newFileOk(d: *dialog.Dialog) void {
    var pb: [800]u8 = undefined;
    const name = std.mem.trim(u8, d.text(), " ");
    if (name.len == 0) return;
    const path = ex.join(&pb, d.context(), name);
    if (zdos.stat(path)) |_| return files.setStatusOf(0, "That name is taken") else |_| {}
    const f = zdos.open(path, .write) catch |err| return files.setStatusOf(0, zdos.message(err));
    f.close();
    desktop.reload();
    files.reloadAll();
}

pub fn rename(path: []const u8) void {
    dialog.prompt("Rename", "The new name:", std.fs.path.basenameWindows(path), path, "Rename", renameOk);
}

fn renameOk(d: *dialog.Dialog) void {
    const from = d.context();
    const name = std.mem.trim(u8, d.text(), " ");
    if (name.len == 0 or std.mem.eql(u8, name, std.fs.path.basenameWindows(from))) return;
    var pb: [800]u8 = undefined;
    const to = ex.join(&pb, std.fs.path.dirnameWindows(from) orelse "", name);
    zdos.move(from, to) catch |err| return files.setStatusOf(0, zdos.message(err));
    desktop.reload();
    files.reloadAll();
}

// PROPERTIES

fn sizeText(buf: []u8, n: u64) []const u8 {
    const units = [_][]const u8{ "bytes", "KB", "MB", "GB" };
    var v: f64 = @floatFromInt(n);
    var u: usize = 0;
    while (v >= 1024 and u < units.len - 1) : (u += 1) v /= 1024;
    if (u == 0) return std.fmt.bufPrint(buf, "{d} bytes", .{n}) catch "";
    return std.fmt.bufPrint(buf, "{d:.1} {s} ({d} bytes)", .{ v, units[u], n }) catch "";
}

fn timeText(buf: []u8, t: zdos.Time) []const u8 {
    return std.fmt.bufPrint(buf, "{d}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}", .{ t.year, t.month, t.day, t.hour, t.minute, t.second }) catch "";
}

const Count = struct { bytes: u64 = 0, files: u64 = 0, folders: u64 = 0 };

fn count(path: []const u8, c: *Count, depth: u32) void {
    const st = zdos.stat(path) catch return;
    if (!st.is_dir) {
        c.bytes += st.size;
        c.files += 1;
        return;
    }
    if (depth > 0) c.folders += 1;
    if (depth > 32) return;
    const d = zdos.openDir(path) catch return;
    defer d.close();
    var e: zdos.DirEntry = undefined;
    while (d.next(&e) catch false) {
        const n = e.name();
        if (std.mem.eql(u8, n, ".") or std.mem.eql(u8, n, "..")) continue;
        var pb: [800]u8 = undefined;
        const p = ex.join(&pb, path, n);
        var copy: [800]u8 = undefined;
        @memcpy(copy[0..p.len], p);
        count(copy[0..p.len], c, depth + 1);
    }
}

pub fn properties(paths: []const []const u8) void {
    if (paths.len == 0) return;
    if (paths.len == 1 and paths[0].len == 3 and paths[0][1] == ':') return driveProperties(paths[0][0]);
    const d = dialog.info("Properties") orelse return;
    var b1: [200]u8 = undefined;
    var b2: [200]u8 = undefined;
    if (paths.len > 1) {
        var c: Count = .{};
        for (paths) |p| count(p, &c, 0);
        d.addLine("Items", std.fmt.bufPrint(&b1, "{d} selected", .{paths.len}) catch "");
        d.addLine("Location", std.fs.path.dirnameWindows(paths[0]) orelse "");
        d.addLine("Size", sizeText(&b2, c.bytes));
        d.addLine("Contains", std.fmt.bufPrint(&b1, "{d} files, {d} folders", .{ c.files, c.folders }) catch "");
        return dialog.showInfo(d);
    }
    const path = paths[0];
    // a shortcut, its own page, then its target's:
    if (std.ascii.endsWithIgnoreCase(path, ".LNT")) {
        var sc: ex.Shortcut = undefined;
        if (ex.readShortcut(path, &sc)) {
            d.addTab("Shortcut");
            fileLines(d, path);
            d.addLine("Label", sc.label());
            d.addLine("Target", sc.targetPath());
            if (sc.args_len > 0) d.addLine("Arguments", sc.args[0..sc.args_len]);
            const start = if (sc.dir_len > 0) sc.dir[0..sc.dir_len] else std.fs.path.dirnameWindows(sc.targetPath()) orelse "";
            d.addLine("Start in", start);
            if (sc.icon_len > 0) d.addLine("Icon", sc.iconPath());
            if (!sc.close_on_exit) d.addLine("On exit", "the window stays open");
            d.addTab("Target");
            fileLines(d, sc.targetPath());
            return dialog.showInfo(d);
        }
    }
    fileLines(d, path);
    dialog.showInfo(d);
}

// One file's or folder's lines
fn fileLines(d: *dialog.Dialog, path: []const u8) void {
    var b1: [200]u8 = undefined;
    var b2: [200]u8 = undefined;
    const st = zdos.stat(path) catch {
        d.addLine("Name", path);
        d.addLine("Type", "not found");
        return;
    };
    const name = std.fs.path.basenameWindows(path);
    d.addLine("Name", if (name.len > 0) name else path);
    const ext = std.fs.path.extension(name);
    const kind: []const u8 = if (st.is_dir)
        (if (path.len == 3) "Drive" else "Folder")
    else if (std.ascii.eqlIgnoreCase(ext, ".APP")) switch (ex.programKind(path)) {
        .gui => "Program (windows)",
        .fullscreen => "Program (full screen)",
        else => "Program (text, in a console)",
    } else if (std.ascii.eqlIgnoreCase(ext, ".LNT"))
        "Shortcut"
    else
        std.fmt.bufPrint(&b2, "{s} file", .{if (ext.len > 1) ext[1..] else "A"}) catch "File";
    d.addLine("Type", kind);
    d.addLine("Location", std.fs.path.dirnameWindows(path) orelse path);
    if (st.is_dir) {
        var c: Count = .{};
        count(path, &c, 0);
        d.addLine("Size", sizeText(&b1, c.bytes));
        d.addLine("Contains", std.fmt.bufPrint(&b2, "{d} files, {d} folders", .{ c.files, c.folders }) catch "");
    } else d.addLine("Size", sizeText(&b1, st.size));
    d.addLine("Modified", timeText(&b1, st.modified));
    d.addLine("Created", timeText(&b2, st.created));
    var attrs: [64]u8 = undefined;
    var n: usize = 0;
    const A = zdos.Attr;
    for ([_]struct { u8, []const u8 }{ .{ A.read_only, "read only" }, .{ A.hidden, "hidden" }, .{ A.system, "system" } }) |x| {
        if (st.attrs & x[0] == 0) continue;
        const sep: []const u8 = if (n > 0) ", " else "";
        const part = std.fmt.bufPrint(attrs[n..], "{s}{s}", .{ sep, x[1] }) catch break;
        n += part.len;
    }
    if (n > 0) d.addLine("Attributes", attrs[0..n]);
}

// A drive's: its label, kind, file system, room
pub fn driveProperties(letter: u8) void {
    const info = zdos.driveInfo(letter) catch return;
    const d = dialog.info("Properties") orelse return;
    var b1: [200]u8 = undefined;
    var b2: [64]u8 = undefined;
    const label = info.label();
    d.addLine("Name", std.fmt.bufPrint(&b1, "{s} ({c}:)", .{ if (label.len > 0) label else "Drive", std.ascii.toUpper(letter) }) catch "");
    const kind: []const u8 = if (info.floppy) "Floppy disk" else if (info.removable) "Removable disk" else "Local disk";
    const role: []const u8 = if (info.boot) ", the boot drive" else if (info.system) ", the system drive" else "";
    d.addLine("Type", std.fmt.bufPrint(&b1, "{s}{s}", .{ kind, role }) catch kind);
    if (!info.ready) {
        d.addLine("State", "Not ready (no disk)");
        return dialog.showInfo(d);
    }
    const fs = zdos.fileSystemName(info.file_system);
    d.addLine("File system", if (fs.len > 0) fs else "Unknown");
    d.addLine("Capacity", sizeText(&b1, info.size));
    d.addLine("Used", sizeText(&b1, info.size -| info.free));
    var pct: u64 = 0;
    if (info.size > 0) pct = info.free * 100 / info.size;
    var b3: [200]u8 = undefined;
    d.addLine("Free", std.fmt.bufPrint(&b3, "{s}, {d} %", .{ sizeText(&b2, info.free), pct }) catch "");
    if (info.block_size > 0) d.addLine("Cluster size", sizeText(&b1, info.block_size));
    if (info.has_serial) d.addLine("Serial number", std.fmt.bufPrint(&b1, "{X:0>4}-{X:0>4}", .{ info.serial >> 16, info.serial & 0xFFFF }) catch "");
    dialog.showInfo(d);
}

// DRAG AND DROP: what a drop of paths into dir does, as Windows:
// Ctrl copies, Shift moves, Ctrl+Shift makes shortcuts; else a
// move on the same drive, a copy to another. Nothing into the
// folder they are in (but a copy), nor a folder into itself.
pub fn dropEffect(paths: []const []const u8, dir: []const u8, allowed: u32, mods: u32) u32 {
    const M = zdos.Mod;
    if (paths.len == 0 or dir.len < 2 or ops.busy()) return 0;
    const ctrl = mods & (M.left_ctrl | M.right_ctrl) != 0;
    const shift = mods & (M.left_shift | M.right_shift) != 0;
    const D = zwin.Drop;
    var want: u32 = if (ctrl and shift) D.link else if (ctrl) D.copy else if (shift) D.move else blk: {
        const same = paths[0].len > 1 and std.ascii.toUpper(paths[0][0]) == std.ascii.toUpper(dir[0]);
        break :blk if (same) D.move else D.copy;
    };
    if (allowed & want == 0) want = if (allowed & D.copy != 0) D.copy else if (allowed & D.move != 0) D.move else 0;
    const here = std.mem.trimRight(u8, dir, "\\");
    for (paths) |p| {
        // into itself or below it:
        const src = std.mem.trimRight(u8, p, "\\");
        if (std.ascii.startsWithIgnoreCase(here, src) and (here.len == src.len or here[src.len] == '\\')) return 0;
        const parent = std.mem.trimRight(u8, std.fs.path.dirnameWindows(p) orelse "", "\\");
        if (want == D.move and std.ascii.eqlIgnoreCase(parent, here)) return 0;
    }
    return want;
}

// The paths of a drag's data (paths, one per line), allocated
pub fn dropPaths(data: []const u8) [][]const u8 {
    var list: std.ArrayListUnmanaged([]const u8) = .empty;
    var it = std.mem.tokenizeAny(u8, data, "\r\n");
    while (it.next()) |line| {
        const c = a.dupe(u8, line) catch continue;
        list.append(a, c) catch a.free(c);
    }
    return list.toOwnedSlice(a) catch &.{};
}

// A drop on window target: its operation; the source told the data
// was taken (Drop.done: its temporary files may go) once it ends
var drop_target: u32 = 0;

// Dropped: copied, moved (the progress in the owner window's
// status bar, 0: a dialog), or shortcuts made
pub fn drop(paths: []const []const u8, dir: []const u8, effect: u32, owner: u32, target: u32) void {
    if (paths.len == 0 or effect == 0) return dropDone(target);
    if (effect == zwin.Drop.link) {
        for (paths) |p| shortcut(p, dir);
        desktop.reload();
        files.reloadAll();
        return dropDone(target);
    }
    if (ops.busy()) {
        files.setStatusOf(owner, "Another operation runs");
        return dropDone(target);
    }
    drop_target = target;
    ops.start(if (effect == zwin.Drop.move) .move else .copy, paths, dir, owner, finished);
}

pub fn dropDone(target: u32) void {
    ex.client.dragDone(target);
}

// "name.LNT" in dir, its target path
fn shortcut(path: []const u8, dir: []const u8) void {
    var nb: [300]u8 = undefined;
    const base = std.fs.path.basenameWindows(path);
    const stem = if (base.len > 0) std.fs.path.stem(base) else path[0..1];
    var lb: [300]u8 = undefined;
    const want = std.fmt.bufPrint(&lb, "{s}.LNT", .{stem}) catch return;
    var pb: [800]u8 = undefined;
    const to = ex.join(&pb, dir, ops.freeName(dir, want, &nb));
    const f = zdos.open(to, .write) catch |err| return files.setStatusOf(0, zdos.message(err));
    defer f.close();
    var tb: [600]u8 = undefined;
    f.writeAll(std.fmt.bufPrint(&tb, "[Shortcut]\r\nTarget={s}\r\n", .{path}) catch return) catch {};
}

// The drag's paths, asked of ZWIN on its enter, kept while it is
// over our windows; none for text
var drag_paths: [][]const u8 = &.{};
var drag_known = false;

pub fn dragPaths(fresh: bool) []const []const u8 {
    if (fresh or !drag_known) {
        freeList(drag_paths);
        drag_paths = &.{};
        drag_known = true;
        const got = ex.client.dragData(a) orelse return drag_paths;
        defer a.free(got.data);
        if (got.format == zwin.Drop.files) drag_paths = dropPaths(got.data);
    }
    return drag_paths;
}

// The drag left or was dropped: asked again next time
pub fn dragDone() void {
    drag_known = false;
}
