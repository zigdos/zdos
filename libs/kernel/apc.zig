// APCS AND FOLDER WATCHES: QueueUserAPC and I/O completion routines,
// run in alertable waits (WAIT_IO_COMPLETION); ReadDirectoryChangesW,
// the folder compared when ZDOS counted a change (fschanges.zig),
// nothing missed between calls; CancelIo.
const std = @import("std");
const zdos = @import("zdos");
const kern = @import("../kernel.zig");
const files = @import("files.zig");
const threads = @import("threads.zig");
const sync = @import("sync.zig");
const fschanges = @import("fschanges.zig");
const k = zdos.kernel_api;
const cc = kern.cc;
const a = kern.a;
const E = kern.E;
const HANDLE = kern.HANDLE;
const BOOL = kern.BOOL;
const DWORD = kern.DWORD;

pub const WAIT_IO_COMPLETION: DWORD = 0xC0;
const ERROR_OPERATION_ABORTED: DWORD = 995;
const ERROR_NOTIFY_ENUM_DIR: DWORD = 1022;

const APCFUNC = *const fn (usize) callconv(cc) void;
pub const COMPLETION = *const fn (DWORD, DWORD, ?*k.OVERLAPPED) callconv(cc) void;
pub const TIMERAPC = *const fn (?*anyopaque, DWORD, DWORD) callconv(cc) void;

const Apc = struct {
    tid: u32,
    call: union(enum) {
        user: struct { f: APCFUNC, data: usize },
        io: struct { f: COMPLETION, err: DWORD, bytes: DWORD, ov: ?*k.OVERLAPPED },
        timer: struct { f: TIMERAPC, arg: ?*anyopaque, lo: DWORD, hi: DWORD },
    },
};

var lock: kern.Lock = .{};
var queue: std.ArrayListUnmanaged(Apc) = .empty;

fn me() u32 {
    return kern.api().tasks.id();
}

fn push(x: Apc) bool {
    lock.take();
    queue.append(a, x) catch {
        lock.give();
        return false;
    };
    lock.give();
    sync.changed(); // its waits look again
    return true;
}

pub fn QueueUserAPC(f: ?APCFUNC, h: HANDLE, data: usize) callconv(cc) DWORD {
    const func = f orelse return @intCast(kern.failWith(E.INVALID_PARAMETER));
    const tid = threads.GetThreadId(h);
    if (tid == 0) return @intCast(kern.failWith(E.INVALID_HANDLE));
    return @intFromBool(push(.{ .tid = tid, .call = .{ .user = .{ .f = func, .data = data } } }));
}

// A waitable timer's completion routine for thread tid, with the
// time it went off (FILETIME's halves)
pub fn queueTimer(tid: u32, f: TIMERAPC, arg: ?*anyopaque, lo: DWORD, hi: DWORD) bool {
    return push(.{ .tid = tid, .call = .{ .timer = .{ .f = f, .arg = arg, .lo = lo, .hi = hi } } });
}

// An I/O completion routine for the calling thread (ReadFileEx's)
pub fn queueIo(f: COMPLETION, err: DWORD, bytes: DWORD, ov: ?*k.OVERLAPPED) bool {
    return push(.{ .tid = me(), .call = .{ .io = .{ .f = f, .err = err, .bytes = bytes, .ov = ov } } });
}

// The calling thread's queued calls, run (outside every lock): any?
pub fn run() bool {
    const tid = me();
    var ran = false;
    while (true) {
        lock.take();
        const i = for (queue.items, 0..) |x, n| {
            if (x.tid == tid) break n;
        } else {
            lock.give();
            return ran;
        };
        const x = queue.orderedRemove(i);
        lock.give();
        switch (x.call) {
            .user => |u| u.f(u.data),
            .io => |o| o.f(o.err, o.bytes, o.ov),
            .timer => |t| t.f(t.arg, t.lo, t.hi),
        }
        ran = true;
    }
}

// FOLDERS' STATES: relative name -> size, time, kind

const Item = struct { size: u64, modified: u64, is_dir: bool, attrs: u8 };
const Snap = std.StringHashMapUnmanaged(Item);

fn freeSnap(s: *Snap) void {
    var it = s.keyIterator();
    while (it.next()) |key| a.free(key.*);
    s.deinit(a);
}

const max_items = 20000;

fn take(root: []const u8, rel: []const u8, depth: u32, out: *Snap) void {
    var pb: [kern.max_path]u8 = undefined;
    const path = if (rel.len == 0) root else std.fmt.bufPrint(&pb, "{s}{s}{s}", .{ root, if (std.mem.endsWith(u8, root, "\\")) "" else "\\", rel }) catch return;
    const d = zdos.openDir(path) catch return;
    defer d.close();
    var e: zdos.DirEntry = undefined;
    while (d.next(&e) catch false) {
        if (out.count() >= max_items) return;
        const n = e.name();
        if (std.mem.eql(u8, n, ".") or std.mem.eql(u8, n, "..")) continue;
        const name = (if (rel.len == 0) a.dupe(u8, n) else std.fmt.allocPrint(a, "{s}\\{s}", .{ rel, n })) catch return;
        out.put(a, name, .{ .size = e.size, .modified = std.hash.Wyhash.hash(0, std.mem.asBytes(&e.modified)), .is_dir = e.is_dir, .attrs = e.attrs }) catch {
            a.free(name);
            return;
        };
        if (e.is_dir and depth > 0) take(root, name, depth - 1, out);
    }
}

fn snapshot(root: []const u8, subtree: bool) Snap {
    var s: Snap = .empty;
    take(root, "", if (subtree) 8 else 0, &s);
    return s;
}

// THE WATCHES

const Watch = struct {
    tid: u32,
    h: HANDLE,
    path: []u8, // the handle's folder (a copy)
    subtree: bool,
    filter: DWORD,
    buf: [*]u8,
    len: DWORD,
    ov: ?*k.OVERLAPPED,
    routine: ?COMPLETION,
    checked: u64 = 0,
    count: u32 = 0, // ZDOS's change count at the last look
};

var watches: std.ArrayListUnmanaged(*Watch) = .empty;
// each handle's last state (what a new watch compares with)
const Last = struct { h: HANDLE, subtree: bool, snap: Snap };
var lasts: std.ArrayListUnmanaged(Last) = .empty;

fn lastOf(h: HANDLE) ?*Last {
    for (lasts.items) |*l| if (l.h == h) return l;
    return null;
}

// Watches to poll for the calling thread (its own, or by event)
pub fn polling() bool {
    const tid = me();
    lock.take();
    defer lock.give();
    for (watches.items) |w| if (w.tid == tid or w.routine == null) return true;
    return false;
}

const FILE_NOTIFY_CHANGE_FILE_NAME = 0x1;
const FILE_NOTIFY_CHANGE_DIR_NAME = 0x2;
const FILE_NOTIFY_CHANGE_ATTRIBUTES = 0x4;
const FILE_NOTIFY_CHANGE_SIZE = 0x8;
const FILE_NOTIFY_CHANGE_LAST_WRITE = 0x10;
const FILE_NOTIFY_CHANGE_CREATION = 0x40;

// One record: false when the buffer is full
fn record(w: *Watch, at: *usize, prev: *?usize, action: DWORD, name: []const u8) bool {
    var wide: [kern.max_path]u16 = undefined;
    const n = zdos.win32.toWide(name, &wide);
    const size = std.mem.alignForward(usize, 12 + 2 * n, 4);
    if (at.* + size > w.len) return false;
    const r = w.buf + at.*;
    std.mem.writeInt(u32, r[0..4], 0, .little);
    std.mem.writeInt(u32, r[4..8], action, .little);
    std.mem.writeInt(u32, r[8..12], @intCast(2 * n), .little);
    for (wide[0..n], 0..) |c, i| std.mem.writeInt(u16, r[12 + 2 * i ..][0..2], c, .little);
    if (prev.*) |p| std.mem.writeInt(u32, (w.buf + p)[0..4], @intCast(at.* - p), .little);
    prev.* = at.*;
    at.* += size;
    return true;
}

fn wanted(w: *const Watch, it: Item) bool {
    return if (it.is_dir) w.filter & FILE_NOTIFY_CHANGE_DIR_NAME != 0 else w.filter & FILE_NOTIFY_CHANGE_FILE_NAME != 0;
}

// The differences as records, and whether any; their bytes (0: none, or
// too many for the buffer: the program looks at the folder again)
fn diff(w: *Watch, old: *const Snap, now: *const Snap, bytes: *DWORD) bool {
    var at: usize = 0;
    var prev: ?usize = null;
    var any = false;
    var full = false;
    var it = now.iterator();
    while (it.next()) |e| {
        const name = e.key_ptr.*;
        const v = e.value_ptr.*;
        if (old.get(name)) |o| {
            const changed = (w.filter & FILE_NOTIFY_CHANGE_SIZE != 0 and o.size != v.size) or
                (w.filter & (FILE_NOTIFY_CHANGE_LAST_WRITE | FILE_NOTIFY_CHANGE_CREATION) != 0 and o.modified != v.modified) or
                (w.filter & FILE_NOTIFY_CHANGE_ATTRIBUTES != 0 and o.attrs != v.attrs);
            if (changed and !v.is_dir) {
                any = true;
                // FILE_ACTION_MODIFIED:
                if (!full and !record(w, &at, &prev, 3, name)) full = true;
            }
        } else if (wanted(w, v)) {
            any = true;
            // FILE_ACTION_ADDED:
            if (!full and !record(w, &at, &prev, 1, name)) full = true;
        }
    }
    var ot = old.iterator();
    while (ot.next()) |e| {
        if (now.contains(e.key_ptr.*) or !wanted(w, e.value_ptr.*)) continue;
        any = true;
        // FILE_ACTION_REMOVED:
        if (!full and !record(w, &at, &prev, 2, e.key_ptr.*)) full = true;
    }
    bytes.* = if (full) 0 else @intCast(at);
    return any;
}

// A watch done: its routine queued, or its OVERLAPPED's event set
fn complete(w: *Watch, err: DWORD, bytes: DWORD) void {
    if (w.ov) |ov| {
        ov.Internal = if (err == 0) 0 else 0xC0000120; // STATUS_CANCELLED
        ov.InternalHigh = bytes;
    }
    if (w.routine) |f| {
        _ = push(.{ .tid = w.tid, .call = .{ .io = .{ .f = f, .err = err, .bytes = bytes, .ov = w.ov } } });
    } else if (w.ov) |ov| {
        if (ov.hEvent != 0) _ = sync.SetEvent(ov.hEvent);
    }
    drop(w);
}

fn drop(w: *Watch) void {
    a.free(w.path);
    a.destroy(w);
}

// The calling thread's watches (and any by event) looked at
pub fn poll() void {
    const tid = me();
    const t = kern.api().time.millis();
    var i: usize = 0;
    while (true) {
        lock.take();
        if (i >= watches.items.len) {
            lock.give();
            return;
        }
        const w = watches.items[i];
        const look = if (fschanges.available()) fschanges.moved(w.count) else t -% w.checked >= 500;
        if ((w.tid != tid and w.routine != null) or !look) {
            i += 1;
            lock.give();
            continue;
        }
        w.checked = t;
        w.count = fschanges.now();
        lock.give();
        var now = snapshot(w.path, w.subtree);
        lock.take();
        const last = lastOf(w.h);
        var bytes: DWORD = 0;
        const any = if (last) |l| diff(w, &l.snap, &now, &bytes) else false;
        if (last) |l| {
            freeSnap(&l.snap);
            l.snap = now;
        } else freeSnap(&now);
        if (!any) {
            i += 1;
            lock.give();
            continue;
        }
        _ = watches.orderedRemove(i);
        lock.give();
        complete(w, if (bytes == 0) ERROR_NOTIFY_ENUM_DIR else 0, bytes);
    }
}

pub fn ReadDirectoryChangesW(h: HANDLE, buf: ?*anyopaque, len: DWORD, subtree: BOOL, filter: DWORD, got: ?*DWORD, ov: ?*k.OVERLAPPED, routine: ?COMPLETION) callconv(cc) BOOL {
    const f = files.fileOf(h) orelse return kern.failWith(E.INVALID_HANDLE);
    if (f.fd != -1 or f.path.len == 0) return kern.failWith(E.INVALID_PARAMETER);
    const b: [*]u8 = @ptrCast(buf orelse return kern.failWith(E.INVALID_PARAMETER));
    const w = a.create(Watch) catch return kern.failWith(E.NOT_ENOUGH_MEMORY);
    const path = a.dupe(u8, f.path) catch {
        a.destroy(w);
        return kern.failWith(E.NOT_ENOUGH_MEMORY);
    };
    w.* = .{ .tid = me(), .h = h, .path = path, .subtree = subtree != 0, .filter = filter, .buf = b, .len = len, .ov = ov, .routine = routine, .checked = kern.api().time.millis(), .count = fschanges.now() };
    fschanges.start();
    lock.take();
    if (lastOf(h) == null) {
        lock.give();
        var s = snapshot(f.path, subtree != 0);
        lock.take();
        lasts.append(a, .{ .h = h, .subtree = subtree != 0, .snap = s }) catch freeSnap(&s);
    }
    if (ov == null) {
        // at once: the caller waits here for a change:
        lock.give();
        while (true) {
            fschanges.waitChange(w.count, -1);
            w.count = fschanges.now();
            var now = snapshot(w.path, w.subtree);
            lock.take();
            var bytes: DWORD = 0;
            const l = lastOf(h).?;
            const any = diff(w, &l.snap, &now, &bytes);
            freeSnap(&l.snap);
            l.snap = now;
            lock.give();
            if (any) {
                if (got) |g| g.* = bytes;
                drop(w);
                if (bytes == 0) return kern.failWith(ERROR_NOTIFY_ENUM_DIR);
                return 1;
            }
        }
    }
    watches.append(a, w) catch {
        lock.give();
        drop(w);
        return kern.failWith(E.NOT_ENOUGH_MEMORY);
    };
    lock.give();
    if (got) |g| g.* = 0;
    sync.changed(); // waits start polling it
    return 1;
}

// The handle's watches (the calling thread's; Ex: any, or that
// OVERLAPPED's) completed as aborted
fn cancel(h: HANDLE, any_thread: bool, ov: ?*k.OVERLAPPED) BOOL {
    const tid = me();
    var found = false;
    while (true) {
        lock.take();
        const i = for (watches.items, 0..) |w, n| {
            if (w.h == h and (any_thread or w.tid == tid) and (ov == null or w.ov == ov)) break n;
        } else {
            lock.give();
            break;
        };
        const w = watches.orderedRemove(i);
        lock.give();
        complete(w, ERROR_OPERATION_ABORTED, 0);
        found = true;
    }
    return @intFromBool(found or !any_thread);
}

pub fn CancelIo(h: HANDLE) callconv(cc) BOOL {
    return cancel(h, false, null);
}

pub fn CancelIoEx(h: HANDLE, ov: ?*k.OVERLAPPED) callconv(cc) BOOL {
    if (cancel(h, true, ov) == 0) return kern.failWith(1168); // ERROR_NOT_FOUND
    return 1;
}

// A folder handle closed: its watches aborted, its last state gone
pub fn closing(h: HANDLE) void {
    _ = cancel(h, true, null);
    lock.take();
    defer lock.give();
    for (lasts.items, 0..) |*l, i| if (l.h == h) {
        freeSnap(&l.snap);
        _ = lasts.swapRemove(i);
        return;
    };
}
