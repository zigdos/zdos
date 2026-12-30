// What differs by system: files, the socket, the log.
// One client per task.
const std = @import("std");
const zdos = @import("../zdos/zdos.zig");
const net = @import("../zdos/net.zig");
const service = @import("../zdos/service.zig");
const files = @import("files.zig");

const Error = files.Error;
const Attr = files.Attr;
const a = zdos.allocator;

pub const most_data = 512 << 10; // of a message
pub const most_fids = 1024;
pub const most_path = 1000;
pub const mode_by_handle = false;
const most_open = 200; // of the 256 handles of a program
const most_listed = 16 << 20; // bytes of open listings

fn failure(err: zdos.Error) Error {
    return switch (err) {
        error.NotFound => error.NotFound,
        error.PathNotFound => error.NoParent,
        error.AlreadyExists => error.Exists,
        error.AccessDenied => error.Denied,
        error.WriteProtected => error.ReadOnly,
        error.DiskFull => error.Full,
        error.TooManyOpen => error.TooManyOpen,
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidName, error.InvalidArgument, error.InvalidHandle => error.Invalid,
        error.NameTooLong => error.NameTooLong,
        error.NotADirectory => error.NotDir,
        error.IsADirectory => error.IsDir,
        error.DirNotEmpty => error.NotEmpty,
        error.NotSupported => error.NotSupported,
        else => error.Io,
    };
}

// ':' would name a device or a drive
pub fn validName(name: []const u8) bool {
    return std.mem.indexOfAny(u8, name, "\\:\"") == null;
}

// PATHS

const Path = struct {
    buf: [1100]u8 = undefined,
    len: usize = 0,

    fn of(root: *const Root, path: []const u8) Error!Path {
        var p: Path = .{ .len = root.len };
        @memcpy(p.buf[0..root.len], root.buf[0..root.len]);
        if (path.len == 0) return p;
        if (p.buf[p.len - 1] != '\\') {
            p.buf[p.len] = '\\';
            p.len += 1;
        }
        if (p.len + path.len > p.buf.len) return error.NameTooLong;
        const to = p.buf[p.len..][0..path.len];
        @memcpy(to, path);
        std.mem.replaceScalar(u8, to, '/', '\\');
        p.len += path.len;
        return p;
    }

    fn text(p: *const Path) []const u8 {
        return p.buf[0..p.len];
    }
};

fn idOf(path: []const u8) u64 {
    var h = std.hash.Fnv1a_64.init();
    for (path) |c| h.update(&.{std.ascii.toLower(c)});
    return h.final();
}

fn attrOf(x: *const zdos.StatEx, id: u64) Attr {
    const kind: files.Kind = if (x.is_dir) .dir else switch (x.mode & 0o170000) {
        0, 0o100000 => .file,
        0o120000 => .link,
        else => .other,
    };
    const kind_bits: u32 = switch (kind) {
        .dir => 0o040000,
        .file => 0o100000,
        else => x.mode & 0o170000,
    };
    const modified = unixTime(x.modified);
    return .{
        .kind = kind,
        .id = if (x.valid & zdos.StatValid.ino != 0) x.ino else id,
        .mode = kind_bits | (x.mode & 0o7777),
        .uid = x.uid,
        .gid = x.gid,
        .links = @max(1, x.links),
        .size = x.file_size,
        .blocks = if (x.valid & zdos.StatValid.blocks != 0) x.blocks else (x.file_size + 511) / 512,
        .accessed = if (x.accessed.year != 0) unixTime(x.accessed) else modified,
        .modified = modified,
        .changed = if (x.changed.year != 0) unixTime(x.changed) else modified,
        .created = if (x.created.year != 0) unixTime(x.created) else modified,
    };
}

fn unixTime(t: zdos.Time) files.Time {
    if (t.year < 1970 or t.month == 0) return .{};
    var days: i64 = @as(i64, t.day) - 1;
    var year: u16 = 1970;
    while (year < t.year) : (year += 1) days += std.time.epoch.getDaysInYear(year);
    const leap: std.time.epoch.YearLeapKind = if (std.time.epoch.isLeapYear(year)) .leap else .not_leap;
    var month: u4 = 1;
    while (month < t.month and month < 12) : (month += 1) days += std.time.epoch.getDaysInMonth(leap, @enumFromInt(month));
    return .{ .sec = days * 86400 + @as(i64, t.hour) * 3600 + @as(i64, t.minute) * 60 + t.second };
}

fn timeOf(w: files.Change.When) zdos.Time {
    const sec = switch (w) {
        .now => return zdos.getTime(),
        .at => |t| std.math.clamp(t.sec, 0, 4_000_000_000),
    };
    const e: std.time.epoch.EpochSeconds = .{ .secs = @intCast(sec) };
    const year = e.getEpochDay().calculateYearDay();
    const month = year.calculateMonthDay();
    const day = e.getDaySeconds();
    return .{
        .year = year.year,
        .month = month.month.numeric(),
        .day = @as(u8, month.day_index) + 1,
        .hour = day.getHoursIntoDay(),
        .minute = day.getMinutesIntoHour(),
        .second = day.getSecondsIntoMinute(),
    };
}

// THE USER

var user: files.Owner = .{};

// With root as the saved user, to come back
pub fn become(owner: files.Owner) Error!void {
    if (std.meta.eql(user, owner)) return;
    var ids: zdos.Ids = .{ .real = zdos.keep_id, .uid = 0, .saved = 0, .gid = zdos.keep_id, .group_count = zdos.keep_groups, .groups = undefined };
    // Only root may change the group:
    zdos.setIds(ids) catch |err| return failure(err);
    user = .{ .uid = 0, .gid = std.math.maxInt(u32) };
    ids.uid = owner.uid;
    ids.gid = owner.gid;
    ids.group_count = 0;
    zdos.setIds(ids) catch |err| return failure(err);
    user = owner;
}

// FILES

var open_files: u32 = 0;

pub const File = struct {
    f: zdos.File,
    id: u64, // where the file system has none
    writable: bool,
    append: bool,

    pub fn close(f: File) void {
        f.f.close();
        open_files -= 1;
    }

    pub fn read(f: File, buf: []u8, at: u64) Error!usize {
        // Past the end the position could not be set:
        if (at >= f.f.size() catch |err| return failure(err)) return 0;
        f.f.seek(at) catch |err| return failure(err);
        var got: usize = 0;
        while (got < buf.len) {
            const n = f.f.read(buf[got..]) catch |err| return if (got > 0) got else failure(err);
            if (n == 0) break;
            got += n;
        }
        return got;
    }

    pub fn write(f: File, data: []const u8, at: u64) Error!usize {
        const size = f.f.size() catch |err| return failure(err);
        const to = if (f.append) size else at;
        if (to > size) f.f.setSize(to) catch |err| return failure(err);
        f.f.seek(to) catch |err| return failure(err);
        f.f.writeAll(data) catch |err| return failure(err);
        return data.len;
    }

    pub fn sync(f: File) Error!void {
        if (f.writable) f.f.commit() catch |err| return failure(err);
    }

    pub fn attr(f: File) Error!Attr {
        const x = f.f.statEx() catch |err| return failure(err);
        return attrOf(&x, f.id);
    }

    pub fn change(f: File, c: files.Change) Error!void {
        if (c.size) |s| f.f.setSize(s) catch |err| return failure(err);
        if (c.modified) |t| f.f.setTime(timeOf(t)) catch |err| return failure(err);
    }
};

var listed: usize = 0;

// The entries of a folder when it was opened
pub const List = struct {
    names: std.ArrayListUnmanaged(u8) = .{},
    entries: std.ArrayListUnmanaged(Entry) = .{},

    const Entry = struct { start: u32, info: zdos.StatEx, id: u64 };

    pub fn close(l: *List, _: std.mem.Allocator) void {
        listed -= l.bytes();
        l.names.deinit(a);
        l.entries.deinit(a);
    }

    fn bytes(l: *const List) usize {
        return l.names.items.len + l.entries.items.len * @sizeOf(Entry);
    }

    pub fn count(l: *const List) usize {
        return l.entries.items.len;
    }

    pub fn name(l: *const List, i: usize) []const u8 {
        const end = if (i + 1 < l.count()) l.entries.items[i + 1].start else l.names.items.len;
        return l.names.items[l.entries.items[i].start..end];
    }

    pub fn attr(l: *const List, i: usize) Error!Attr {
        const e = &l.entries.items[i];
        return attrOf(&e.info, e.id);
    }
};

pub const Root = struct {
    buf: [260]u8 = undefined,
    len: usize = 0,

    pub fn open(path: []const u8) zdos.Error!Root {
        var r: Root = .{};
        r.len = (try zdos.fullPath(path, &r.buf)).len;
        return r;
    }

    pub fn attr(r: Root, path: []const u8) Error!Attr {
        const p = try Path.of(&r, path);
        const x = zdos.statEx(p.text()) catch |err| return failure(err);
        return attrOf(&x, idOf(p.text()));
    }

    pub fn openFile(r: Root, path: []const u8, how: files.How) Error!File {
        const p = try Path.of(&r, path);
        const there: ?Attr = r.attr(path) catch |err| if (err == error.NotFound and how.create) null else return err;
        if (there) |x| {
            if (how.exclusive and how.create) return error.Exists;
            switch (x.kind) {
                .file => {},
                .dir => return error.IsDir,
                .link => return error.IsLink,
                .other => return error.NotSupported,
            }
        }
        if (open_files == most_open) return error.TooManyOpen;
        const mode: zdos.OpenMode = if (there == null) .write else if (!how.write) .read else if (how.truncate) .write else .update;
        const f = zdos.open(p.text(), mode) catch |err| return failure(err);
        open_files += 1;
        if (there == null) zdos.setMode(p.text(), how.mode & 0o777) catch {};
        return .{ .f = f, .id = idOf(p.text()), .writable = mode != .read, .append = how.append };
    }

    pub fn list(r: Root, _: std.mem.Allocator, path: []const u8) Error!List {
        const p = try Path.of(&r, path);
        const d = zdos.openDir(p.text()) catch |err| return failure(err);
        defer d.close();
        var l: List = .{};
        errdefer {
            l.names.deinit(a);
            l.entries.deinit(a);
        }
        var info: zdos.StatEx = undefined;
        var name: [768]u8 = undefined;
        while (d.nextEx(&info, &name) catch |err| return failure(err)) |n| {
            if (std.mem.eql(u8, n, ".") or std.mem.eql(u8, n, "..")) continue;
            if (listed + l.bytes() > most_listed) return error.OutOfMemory;
            var q = p;
            const id = if (info.valid & zdos.StatValid.ino != 0) 0 else blk: {
                if (q.len + 1 + n.len > q.buf.len) continue;
                if (q.buf[q.len - 1] != '\\') {
                    q.buf[q.len] = '\\';
                    q.len += 1;
                }
                @memcpy(q.buf[q.len..][0..n.len], n);
                q.len += n.len;
                break :blk idOf(q.text());
            };
            try l.entries.append(a, .{ .start = @intCast(l.names.items.len), .info = info, .id = id });
            try l.names.appendSlice(a, n);
        }
        listed += l.bytes();
        return l;
    }

    pub fn makeDir(r: Root, path: []const u8, mode: u32) Error!void {
        const p = try Path.of(&r, path);
        zdos.makeDir(p.text()) catch |err| return failure(err);
        zdos.setMode(p.text(), mode & 0o777) catch {};
    }

    pub fn remove(r: Root, path: []const u8, dir: bool) Error!void {
        if (path.len == 0) return error.Busy;
        const p = try Path.of(&r, path);
        const x = try r.attr(path);
        if (dir and x.kind != .dir) return error.NotDir;
        if (!dir) {
            if (x.kind == .dir) return error.IsDir;
            return zdos.delete(p.text()) catch |err| failure(err);
        }
        var l = try r.list(a, path);
        const empty = l.count() == 0;
        l.close(a);
        if (!empty) return error.NotEmpty;
        zdos.deleteTree(p.text()) catch |err| return failure(err);
    }

    // Replaces a file, as on Unix
    pub fn rename(r: Root, from: []const u8, to: []const u8) Error!void {
        if (from.len == 0 or to.len == 0) return error.Busy;
        const pf = try Path.of(&r, from);
        const pt = try Path.of(&r, to);
        const err = if (zdos.move(pf.text(), pt.text())) |_| return else |err| err;
        if (err != error.AlreadyExists) return failure(err);
        if (std.mem.eql(u8, from, to)) return;
        const old = try r.attr(from);
        const new = try r.attr(to);
        if (new.kind == .dir) return if (old.kind == .dir) error.NotEmpty else error.IsDir;
        if (old.kind == .dir) return error.NotDir;
        // The old file comes back if this fails:
        var aside = pt;
        const end = std.fmt.bufPrint(aside.buf[aside.len..], ".{x}~", .{@as(u32, @truncate(zdos.nanos()))}) catch return error.NameTooLong;
        aside.len += end.len;
        zdos.move(pt.text(), aside.text()) catch |e| return failure(e);
        zdos.move(pf.text(), pt.text()) catch |e| {
            zdos.move(aside.text(), pt.text()) catch {};
            return failure(e);
        };
        zdos.delete(aside.text()) catch {};
    }

    pub fn change(r: Root, path: []const u8, c: files.Change) Error!void {
        const p = try Path.of(&r, path);
        if (c.size) |s| {
            const f = try r.openFile(path, .{ .write = true });
            defer f.close();
            f.f.setSize(s) catch |err| return failure(err);
        }
        if (c.modified) |t| zdos.setFileTime(p.text(), timeOf(t)) catch |err| return failure(err);
        if (c.mode) |m| zdos.setMode(p.text(), m & 0o777) catch |err| return failure(err);
    }

    pub fn readLink(_: Root, _: []const u8, _: []u8) Error!usize {
        return error.NotSupported;
    }

    pub fn space(r: Root) Error!files.Space {
        const d = zdos.driveInfo(r.buf[0]) catch |err| return failure(err);
        const block = if (d.block_size > 0) d.block_size else 4096;
        return .{ .block = block, .blocks = d.size / block, .free = d.free / block, .available = d.free / block };
    }
};

// THE SOCKET

pub const Socket = net.Socket;

pub fn receive(s: Socket, buf: []u8) !usize {
    return s.recv(buf);
}

pub fn transmit(s: Socket, data: []const u8) !usize {
    return s.send(data);
}

// How long a client may stay silent (0: any time)
pub fn setTimeouts(s: Socket, silent_ms: u32) void {
    s.setOption(net.SocketOption.recv_timeout, silent_ms) catch {};
    s.setOption(net.SocketOption.send_timeout, 60_000) catch {};
}

// A client that is gone without a word is noticed in 2 minutes
pub fn prepare(s: Socket) void {
    s.setOption(net.SocketOption.nonblocking, 0) catch {};
    s.setOption(net.SocketOption.no_delay, 1) catch {};
    s.setOption(net.SocketOption.keepalive, 1) catch {};
    s.setOption(net.SocketOption.keep_idle, 60) catch {};
}

pub fn peer(s: Socket, buf: []u8) []const u8 {
    const x = s.address(true) catch return "";
    var text: [16]u8 = undefined;
    return std.fmt.bufPrint(buf, "{s}:{d}", .{ net.addressText(x.addr, &text), x.port }) catch "";
}

// THE REST

pub const random = zdos.randomBytes;
pub const millis = zdos.millis;
pub const sleep = zdos.sleep;

pub var log_file: service.Log = .{};

pub fn log(comptime format: []const u8, args: anytype) void {
    become(.{}) catch {};
    log_file.line(format, args);
}
