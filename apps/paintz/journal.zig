// THE HISTORY'S FILE: %TEMP%\PAINTZ\ZP<task>.ZPJ. Records gather in
// memory and go to the disk together, once the picture has been left
// alone a moment, before saving and at the end (or when many wait):
// strokes never mean a write each. Each write ends with a commit:
// the volume clean again while the file stays open, so a machine
// turned off meanwhile leaves no check to do (a "not clean" volume
// is read only at the next start). A file whose program is gone is
// a crash's, offered for recovery at the next start.
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const sys = @import("../zdos/system.zig");
const history = @import("history.zig");

const a = zdos.allocator;
const quiet_ms = 2000; // left alone this long: written
const most_waiting = 16 << 20; // bytes held before writing anyway

pub const FileStore = struct {
    file: ?zdos.File = null, // null: all of it in memory
    path_buf: [260]u8 = undefined,
    path_len: usize = 0,
    flushed: u64 = 0, // on the disk
    buf: std.ArrayListUnmanaged(u8) = .empty,
    last: u64 = 0, // the last record's time
    failed: bool = false,

    pub fn path(f: *const FileStore) []const u8 {
        return f.path_buf[0..f.path_len];
    }

    pub fn store(f: *FileStore) history.Store {
        return .{ .ctx = f, .append = append, .read_at = readAt, .size = size };
    }

    // A new journal for this program (one before it replaced); false:
    // no file, the history kept in memory alone
    pub fn create(f: *FileStore) bool {
        f.file = null;
        f.flushed = 0;
        f.buf.clearRetainingCapacity();
        f.failed = false;
        var tb: [200]u8 = undefined;
        const temp = std.mem.trimRight(u8, zdos.getVar("TEMP", &tb) orelse "C:\\TEMP", "\\");
        var dir: [230]u8 = undefined;
        const d = std.fmt.bufPrint(&dir, "{s}\\PAINTZ", .{temp}) catch return false;
        // TEMP itself may not be there yet:
        zdos.makeDir(temp) catch {};
        zdos.makeDir(d) catch {};
        const p = std.fmt.bufPrint(&f.path_buf, "{s}\\ZP{d}.ZPJ", .{ d, sys.taskId() }) catch return false;
        f.path_len = p.len;
        const w = zdos.open(p, .write) catch return false;
        w.close();
        f.file = zdos.open(p, .update) catch return false;
        return true;
    }

    // Gone, with its file (the picture is safe, or thrown away)
    pub fn remove(f: *FileStore) void {
        const h = f.file orelse return;
        h.close();
        f.file = null;
        if (f.path_len > 0) zdos.delete(f.path()) catch {};
        f.buf.clearRetainingCapacity();
        f.flushed = 0;
    }

    pub fn deinit(f: *FileStore) void {
        f.remove();
        f.buf.deinit(a);
    }

    fn append(ctx: *anyopaque, data: []const u8) bool {
        const f: *FileStore = @ptrCast(@alignCast(ctx));
        if (f.failed) return false;
        f.buf.appendSlice(a, data) catch return false;
        f.last = zdos.millis();
        if (f.buf.items.len >= most_waiting) f.flush();
        return !f.failed;
    }

    fn readAt(ctx: *anyopaque, at: u64, out: []u8) bool {
        const f: *FileStore = @ptrCast(@alignCast(ctx));
        var done: usize = 0;
        // the part on the disk:
        if (at < f.flushed) {
            const h = f.file orelse return false;
            const n: usize = @intCast(@min(out.len, f.flushed - at));
            h.seek(at) catch return false;
            var got: usize = 0;
            while (got < n) {
                const k = h.read(out[got..n]) catch return false;
                if (k == 0) return false;
                got += k;
            }
            done = n;
        }
        // the rest, still in memory:
        if (done < out.len) {
            const from: usize = @intCast(at + done - f.flushed);
            if (from + (out.len - done) > f.buf.items.len) return false;
            @memcpy(out[done..], f.buf.items[from .. from + out.len - done]);
        }
        return true;
    }

    fn size(ctx: *anyopaque) u64 {
        const f: *FileStore = @ptrCast(@alignCast(ctx));
        return f.flushed + f.buf.items.len;
    }

    // What waits written, in one go
    pub fn flush(f: *FileStore) void {
        if (f.buf.items.len == 0 or f.failed) return;
        // no file: all of it stays in memory
        const h = f.file orelse return;
        h.seek(f.flushed) catch {
            f.failed = true;
            return;
        };
        h.writeAll(f.buf.items) catch {
            f.failed = true;
            return;
        };
        f.flushed += f.buf.items.len;
        f.buf.clearRetainingCapacity();
        // on the disk, the volume clean again (the file kept open):
        h.commit() catch {};
    }

    // The main loop's: written once the picture is left alone
    pub fn tick(f: *FileStore, now: u64) void {
        if (f.buf.items.len > 0 and now -% f.last >= quiet_ms) f.flush();
    }
};

// A journal left by a program that ended without removing it
pub const Orphan = struct {
    path_buf: [260]u8 = undefined,
    path_len: usize = 0,

    pub fn path(o: *const Orphan) []const u8 {
        return o.path_buf[0..o.path_len];
    }
};

pub fn findOrphan() ?Orphan {
    var tb: [200]u8 = undefined;
    const temp = zdos.getVar("TEMP", &tb) orelse "C:\\TEMP";
    var dir: [230]u8 = undefined;
    const d = std.fmt.bufPrint(&dir, "{s}\\PAINTZ", .{std.mem.trimRight(u8, temp, "\\")}) catch return null;
    const it = zdos.openDir(d) catch return null;
    defer it.close();
    var e: zdos.DirEntry = undefined;
    while (it.next(&e) catch false) {
        const name = e.name();
        if (name.len < 7 or !std.ascii.startsWithIgnoreCase(name, "ZP") or !std.ascii.endsWithIgnoreCase(name, ".ZPJ")) continue;
        const id = std.fmt.parseInt(u32, name[2 .. name.len - 4], 10) catch continue;
        // its program still running (another PAINTZ): not ours:
        if (id == sys.taskId() or sys.taskEnded(id) == null) continue;
        var o: Orphan = .{};
        const p = std.fmt.bufPrint(&o.path_buf, "{s}\\{s}", .{ d, name }) catch continue;
        o.path_len = p.len;
        return o;
    }
    return null;
}

// A store reading a whole journal file (recovery)
pub const ReadStore = struct {
    data: []u8,

    pub fn load(p: []const u8) ?ReadStore {
        const f = zdos.open(p, .read) catch return null;
        defer f.close();
        const n = f.size() catch return null;
        const data = a.alloc(u8, @intCast(n)) catch return null;
        var got: usize = 0;
        while (got < data.len) {
            const k = f.read(data[got..]) catch break;
            if (k == 0) break;
            got += k;
        }
        return .{ .data = data[0..got] };
    }

    pub fn store(r: *ReadStore) history.Store {
        return .{ .ctx = r, .append = noAppend, .read_at = readAt, .size = size };
    }

    fn noAppend(_: *anyopaque, _: []const u8) bool {
        return false;
    }

    fn readAt(ctx: *anyopaque, at: u64, out: []u8) bool {
        const r: *ReadStore = @ptrCast(@alignCast(ctx));
        if (at + out.len > r.data.len) return false;
        @memcpy(out, r.data[@intCast(at)..][0..out.len]);
        return true;
    }

    fn size(ctx: *anyopaque) u64 {
        const r: *ReadStore = @ptrCast(@alignCast(ctx));
        return r.data.len;
    }

    pub fn free(r: *ReadStore) void {
        a.free(r.data);
    }
};
