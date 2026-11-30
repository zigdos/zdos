// Copying, moving and deleting, a little at a time between events;
// packing and unpacking by ZIP and TAR -P, their progress lines
// read from a pipe. One operation at a time.
const std = @import("std");
const ex = @import("../explorer.zig");
const dialog = @import("dialog.zig");
const zdos = @import("../zdos/zdos.zig");
const sys = @import("../zdos/system.zig");

const a = ex.a;

pub const Kind = enum { copy, move, delete, pack, unpack };

const Item = struct {
    from: []u8, // a path
    to: []u8, // copy, move: where; delete: unused
    is_dir: bool,
    size: u64,
};

pub const Progress = struct {
    kind: Kind,
    done: u64,
    total: u64,
    index: usize,
    count: usize,
    name: []const u8,
};

var active = false;
var kind: Kind = .copy;
var items: std.ArrayListUnmanaged(Item) = .empty;
var later: std.ArrayListUnmanaged([]u8) = .empty; // a move's sources, deleted after copying
var index: usize = 0;
var done: u64 = 0;
var total: u64 = 0;
var in: ?zdos.File = null;
var out: ?zdos.File = null;
var owner: u32 = 0; // the file manager's window; 0: the dialog
var window: ?*dialog.Dialog = null;
var failure: ?zdos.Error = null;
var cancelled = false;
var finished_cb: ?*const fn (owner: u32) void = null;
var buf: [128 * 1024]u8 = undefined;
// a program's operation: its task, its output's pipe and the line in
// hand, what it makes (a file or a folder, gone if cancelled or
// failed), the file in hand, its error line
var task: ?u32 = null;
var pipe_in: ?zdos.File = null;
var line: [600]u8 = undefined;
var line_len: usize = 0;
var made: [600]u8 = undefined;
var made_len: usize = 0;
var shown: [200]u8 = undefined;
var shown_len: usize = 0;
var task_failed = false;
var task_error: [200]u8 = undefined;
var task_error_len: usize = 0;

pub fn busy() bool {
    return active;
}

pub fn ownerWindow() u32 {
    return owner;
}

pub fn progress() ?Progress {
    if (!active) return null;
    if (task != null) return .{ .kind = kind, .done = done, .total = total, .index = 1, .count = 1, .name = shown[0..shown_len] };
    const name = if (index < items.items.len) std.fs.path.basenameWindows(items.items[index].from) else "";
    return .{ .kind = kind, .done = done, .total = total, .index = @min(index + 1, items.items.len), .count = items.items.len, .name = name };
}

pub fn lastError() ?zdos.Error {
    return failure;
}

// What went wrong, as words (the program's own when it said)
pub fn failureText() ?[]const u8 {
    if (task_failed) {
        if (task_error_len > 0) return task_error[0..task_error_len];
        return if (kind == .pack) "The archive wasn't made" else "The archive wasn't unpacked";
    }
    return if (failure) |err| zdos.message(err) else null;
}

// prog ARGS (with -P) run in cwd (pack, unpack); output: the archive
// or folder it makes, name: shown until its first file
pub fn startTask(k: Kind, prog: []const u8, args: []const u8, cwd: []const u8, output: []const u8, name: []const u8, owner_window: u32, finished: *const fn (owner: u32) void) void {
    if (active or output.len > made.len) return;
    reset();
    kind = k;
    owner = owner_window;
    finished_cb = finished;
    @memcpy(made[0..output.len], output);
    made_len = output.len;
    setShown(name);
    total = 1;
    line_len = 0;
    task_error_len = 0;
    const p = sys.pipe() catch |err| {
        failure = err;
        finished(owner);
        return;
    };
    var old_buf: [300]u8 = undefined;
    const old = zdos.getCwd(&old_buf);
    zdos.setCwd(cwd) catch {};
    task = sys.taskSpawnWith(prog, args, .{ .output = p.write, .err = p.write }) catch |err| blk: {
        failure = err;
        break :blk null;
    };
    zdos.setCwd(old) catch {};
    // the program's copy is its own: the pipe ends with it:
    (zdos.File{ .handle = p.write }).close();
    if (task == null) {
        (zdos.File{ .handle = p.read }).close();
        finished(owner);
        return;
    }
    pipe_in = .{ .handle = p.read };
    active = true;
    if (owner == 0) window = dialog.progress(if (k == .pack) "Packing" else "Unpacking", cancelFromDialog);
}

fn setShown(name: []const u8) void {
    shown_len = @min(name.len, shown.len);
    @memcpy(shown[0..shown_len], name[0..shown_len]);
}

// A file's size, a folder's files' together
pub fn sizeOf(path: []const u8) u64 {
    const st = zdos.stat(path) catch return 0;
    if (!st.is_dir) return st.size;
    var n: u64 = 0;
    const d = zdos.openDir(path) catch return 0;
    defer d.close();
    var e: zdos.DirEntry = undefined;
    while (d.next(&e) catch false) {
        const name = e.name();
        if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
        var pb: [800]u8 = undefined;
        n += sizeOf(ex.join(&pb, path, name));
    }
    return n;
}

// One progress line: T total, F file, B done, E error
fn progressLine(text: []const u8) void {
    if (text.len < 2 or text[1] != ' ') return;
    const v = text[2..];
    switch (text[0]) {
        'T' => {
            const sp = std.mem.indexOfScalar(u8, v, ' ') orelse v.len;
            total = @max(1, std.fmt.parseInt(u64, v[0..sp], 10) catch 1);
        },
        'F' => setShown(std.fs.path.basenameWindows(v)),
        'B' => done = @min(total, std.fmt.parseInt(u64, v, 10) catch done),
        'E' => {
            task_error_len = @min(v.len, task_error.len);
            @memcpy(task_error[0..task_error_len], v[0..task_error_len]);
        },
        else => {},
    }
}

// What the pipe holds now, line by line (wait: until its end)
fn readPipe(wait: bool) void {
    const f = pipe_in orelse return;
    while (true) {
        if (!wait) {
            var fds = [1]zdos.PollFd{.{ .handle = f.handle, .events = zdos.Poll.in }};
            if (zdos.table().files.poll(&fds, 1, 0) <= 0) return;
        }
        var b: [512]u8 = undefined;
        const n = f.read(&b) catch 0;
        if (n == 0) return;
        for (b[0..n]) |c| {
            if (c == '\n') {
                progressLine(std.mem.trimRight(u8, line[0..line_len], "\r"));
                line_len = 0;
            } else if (line_len < line.len) {
                line[line_len] = c;
                line_len += 1;
            }
        }
    }
}

fn stepTask() bool {
    const id = task.?;
    if (cancelled) sys.signalSend(id, zdos.Signal.kill) catch {};
    readPipe(false);
    if (sys.taskEnded(id)) |code| {
        readPipe(true);
        if (pipe_in) |f| f.close();
        pipe_in = null;
        task = null;
        task_failed = code != 0 and !cancelled;
        // nothing half made left behind:
        if (cancelled or task_failed) {
            const p = made[0..made_len];
            const st = zdos.stat(p) catch return finish();
            (if (st.is_dir) zdos.deleteTree(p) else zdos.delete(p)) catch {};
        }
        return finish();
    }
    report();
    return true;
}

// "name", "name - Copy", "name - Copy (2)" ...: one not in dir
pub fn freeName(dir: []const u8, name: []const u8, buf_out: []u8) []const u8 {
    var p: [800]u8 = undefined;
    if (zdos.stat(ex.join(&p, dir, name))) |_| {} else |_| return std.fmt.bufPrint(buf_out, "{s}", .{name}) catch name;
    const ext = std.fs.path.extension(name);
    const stem = name[0 .. name.len - ext.len];
    var n: u32 = 1;
    while (n < 1000) : (n += 1) {
        const cand = if (n == 1) std.fmt.bufPrint(buf_out, "{s} - Copy{s}", .{ stem, ext }) catch return name else std.fmt.bufPrint(buf_out, "{s} - Copy ({d}){s}", .{ stem, n, ext }) catch return name;
        if (zdos.stat(ex.join(&p, dir, cand))) |_| {} else |_| return cand;
    }
    return name;
}

fn add(from: []const u8, to: []const u8, is_dir: bool, size: u64) void {
    const f = a.dupe(u8, from) catch return;
    const t = a.dupe(u8, to) catch {
        a.free(f);
        return;
    };
    items.append(a, .{ .from = f, .to = t, .is_dir = is_dir, .size = size }) catch {
        a.free(f);
        a.free(t);
        return;
    };
    total += if (kind == .delete) 1 else size;
}

// A tree's entries: folders before their contents (copying),
// after them (deleting)
fn walk(from: []const u8, to: []const u8) void {
    const st = zdos.stat(from) catch return;
    if (!st.is_dir) return add(from, to, false, st.size);
    if (kind != .delete) add(from, to, true, 0);
    if (zdos.openDir(from)) |d| {
        defer d.close();
        var e: zdos.DirEntry = undefined;
        while (d.next(&e) catch false) {
            const n = e.name();
            if (std.mem.eql(u8, n, ".") or std.mem.eql(u8, n, "..")) continue;
            var fb: [800]u8 = undefined;
            var tb: [800]u8 = undefined;
            const cf = ex.join(&fb, from, n);
            const ct = ex.join(&tb, to, n);
            var fcopy: [800]u8 = undefined;
            var tcopy: [800]u8 = undefined;
            @memcpy(fcopy[0..cf.len], cf);
            @memcpy(tcopy[0..ct.len], ct);
            walk(fcopy[0..cf.len], tcopy[0..ct.len]);
        }
    } else |_| {}
    if (kind == .delete) add(from, to, true, 0);
}

fn reset() void {
    for (items.items) |it| {
        a.free(it.from);
        a.free(it.to);
    }
    items.clearRetainingCapacity();
    for (later.items) |l| a.free(l);
    later.clearRetainingCapacity();
    index = 0;
    done = 0;
    total = 0;
    failure = null;
    cancelled = false;
    task_failed = false;
}

// sources into the folder dest (copy, move) or away (delete);
// the progress shown by the window owner (0: a dialog);
// finished: owner told
pub fn start(k: Kind, sources: []const []const u8, dest: []const u8, owner_window: u32, finished: *const fn (owner: u32) void) void {
    if (active) return;
    reset();
    kind = k;
    owner = owner_window;
    finished_cb = finished;
    for (sources) |src| {
        if (k == .delete) {
            walk(src, "");
            continue;
        }
        var nb: [400]u8 = undefined;
        const base = std.fs.path.basenameWindows(src);
        var tb: [800]u8 = undefined;
        // into the folder it is in: a copy of a new name; a move: nothing:
        const parent = std.fs.path.dirnameWindows(src) orelse "";
        if (std.ascii.eqlIgnoreCase(parent, std.mem.trimRight(u8, dest, "\\")) or (parent.len == 3 and std.ascii.eqlIgnoreCase(parent, dest))) {
            if (k == .move) continue;
        }
        const to = ex.join(&tb, dest, freeName(dest, base, &nb));
        // a folder into itself:
        if (std.ascii.startsWithIgnoreCase(dest, src) and (dest.len == src.len or dest[src.len] == '\\')) {
            failure = error.InvalidArgument;
            continue;
        }
        if (k == .move) {
            // the same drive: renamed at once:
            if (zdos.move(src, to)) |_| continue else |_| {}
            const copy = a.dupe(u8, src) catch continue;
            later.append(a, copy) catch a.free(copy);
        }
        var tcopy: [800]u8 = undefined;
        @memcpy(tcopy[0..to.len], to);
        walk(src, tcopy[0..to.len]);
    }
    if (items.items.len == 0 and later.items.len == 0) {
        finished(owner);
        return;
    }
    active = true;
    if (owner == 0) window = dialog.progress(switch (k) {
        .copy => "Copying",
        .move => "Moving",
        .delete => "Deleting",
        .pack => "Packing",
        .unpack => "Unpacking",
    }, cancelFromDialog);
}

fn cancelFromDialog(_: *dialog.Dialog) void {
    window = null;
    cancel();
}

pub fn cancel() void {
    cancelled = true;
}

fn closeFiles() void {
    if (in) |f| f.close();
    if (out) |f| f.close();
    in = null;
    out = null;
}

fn fail(err: zdos.Error) void {
    failure = err;
    closeFiles();
    index += 1;
}

// About ms of work; false: nothing to do
pub fn step(ms: u32) bool {
    if (!active) return false;
    if (task != null) return stepTask();
    const until = zdos.millis() + ms;
    while (zdos.millis() < until) {
        if (cancelled or index >= items.items.len) return finish();
        const it = items.items[index];
        switch (kind) {
            .delete => {
                const r = if (it.is_dir) zdos.deleteTree(it.from) else zdos.delete(it.from);
                r catch |err| {
                    fail(err);
                    continue;
                };
                done += 1;
                index += 1;
            },
            .copy, .move, .pack, .unpack => {
                if (it.is_dir) {
                    zdos.makeDir(it.to) catch |err| if (err != error.AlreadyExists) {
                        fail(err);
                        continue;
                    };
                    index += 1;
                    continue;
                }
                if (in == null) {
                    in = zdos.open(it.from, .read) catch |err| {
                        fail(err);
                        continue;
                    };
                    out = zdos.open(it.to, .write) catch |err| {
                        fail(err);
                        continue;
                    };
                }
                const n = in.?.read(&buf) catch |err| {
                    fail(err);
                    continue;
                };
                if (n == 0) {
                    closeFiles();
                    zdos.copyMode(it.from, it.to);
                    index += 1;
                    continue;
                }
                out.?.writeAll(buf[0..n]) catch |err| {
                    fail(err);
                    continue;
                };
                done += n;
            },
        }
    }
    report();
    return true;
}

fn report() void {
    const w = window orelse return;
    const p = progress() orelse return;
    var lb: [200]u8 = undefined;
    const label = if (task != null) p.name else std.fmt.bufPrint(&lb, "{d} of {d}: {s}", .{ p.index, p.count, p.name }) catch "";
    dialog.setProgress(w, label, if (total == 0) 1 else @as(f32, @floatFromInt(done)) / @as(f32, @floatFromInt(total)));
}

fn finish() bool {
    closeFiles();
    // a move across drives: the sources go once copied:
    if (!cancelled and failure == null) {
        for (later.items) |src| {
            const st = zdos.stat(src) catch continue;
            (if (st.is_dir) zdos.deleteTree(src) else zdos.delete(src)) catch |err| {
                failure = err;
            };
        }
    }
    active = false;
    if (window) |w| dialog.close(w);
    window = null;
    if (finished_cb) |f| f(owner);
    return false;
}
