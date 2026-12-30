// A connection: its requests, one after another
const std = @import("std");
const wire = @import("wire.zig");
const files = @import("files.zig");
const auth = @import("auth.zig");
const system = @import("system.zig");
const Op = wire.Op;
const Flag = wire.Flag;

pub const Share = struct { name: []const u8, root: files.Root, write: bool };

pub const Options = struct {
    shares: []const Share,
    key: ?[]const u8,
};

const first_buffer = 64 << 10; // until the client is let in
const small_answer = 16 << 10;
const attach_ms = 10_000; // for a client to be let in
const no_parent = 1002; // only with zdos_version

const Error = files.Error || error{ Malformed, Refused };

const Fid = struct {
    share: usize = 0,
    owner: files.Owner = .{},
    path: []u8 = &.{},
    file: ?files.File = null,
    writable: bool = false,
    list: ?*files.List = null,
    auth: ?*auth.Auth = null,
};

pub const Session = struct {
    a: std.mem.Allocator,
    socket: system.Socket,
    options: *const Options,
    in: []u8,
    out: []u8,
    out_len: usize = 0,
    msize: u32 = 8192,
    zdos: bool = false,
    attached: bool = false,
    fids: std.AutoHashMapUnmanaged(u32, Fid) = .{},

    pub fn run(a: std.mem.Allocator, socket: system.Socket, options: *const Options) !void {
        var s: Session = .{ .a = a, .socket = socket, .options = options, .in = &.{}, .out = &.{} };
        defer s.end();
        s.in = try a.alloc(u8, first_buffer);
        s.out = try a.alloc(u8, first_buffer);
        const start = system.millis();
        system.setTimeouts(socket, attach_ms);
        var from: usize = 0;
        var to: usize = 0;
        while (true) {
            while (to - from >= 4) {
                const size = std.mem.readInt(u32, s.in[from..][0..4], .little);
                if (size < wire.head_bytes or size > s.msize) return error.Malformed;
                if (to - from < size) break;
                try s.answer(s.in[from..][0..size]);
                from += size;
            }
            try s.flush();
            if (from == to) {
                from = 0;
                to = 0;
                try s.grow();
            } else if (s.in.len - from < s.msize) {
                std.mem.copyForwards(u8, s.in, s.in[from..to]);
                to -= from;
                from = 0;
            }
            if (!s.attached and system.millis() -% start > attach_ms) return error.Refused;
            const n = try system.receive(s.socket, s.in[to..]);
            if (n == 0) return;
            to += n;
        }
    }

    fn end(s: *Session) void {
        s.clear();
        s.fids.deinit(s.a);
        s.a.free(s.in);
        s.a.free(s.out);
    }

    fn clear(s: *Session) void {
        var it = s.fids.valueIterator();
        while (it.next()) |f| s.release(f.*);
        s.fids.clearRetainingCapacity();
    }

    fn release(s: *Session, f: Fid) void {
        if (f.file) |x| x.close();
        if (f.list) |l| {
            l.close(s.a);
            s.a.destroy(l);
        }
        if (f.auth) |x| s.a.destroy(x);
        s.a.free(f.path);
    }

    // Full-size buffers once the client is let in
    fn grow(s: *Session) !void {
        const want = @max(first_buffer, s.msize + small_answer);
        if (!s.attached or s.in.len >= want) return;
        s.a.free(s.in);
        s.in = &.{};
        s.in = try s.a.alloc(u8, want);
        s.a.free(s.out);
        s.out = &.{};
        s.out = try s.a.alloc(u8, want);
    }

    fn flush(s: *Session) !void {
        var done: usize = 0;
        while (done < s.out_len) done += try system.transmit(s.socket, s.out[done..s.out_len]);
        s.out_len = 0;
    }

    fn answer(s: *Session, message: []const u8) !void {
        const op = message[4];
        const tag = std.mem.readInt(u16, message[5..7], .little);
        var r: wire.Reader = .{ .data = message[wire.head_bytes..] };
        const room = small_answer + switch (op) {
            Op.read, Op.readdir, Op.list => blk: {
                var peek = r;
                _ = try peek.int(u32);
                _ = try peek.int(u64);
                break :blk @min(try peek.int(u32), s.mostData());
            },
            else => 0,
        };
        if (s.out.len - s.out_len < room) try s.flush();
        var w: wire.Writer = .{ .buf = s.out[s.out_len..], .at = wire.head_bytes };
        var kind = op +% 1;
        s.handle(op, &r, &w) catch |err| switch (err) {
            error.Malformed, error.Refused => return err,
            else => |e| {
                w.at = wire.head_bytes;
                kind = Op.error_ + 1;
                w.int(u32, if (s.zdos and e == error.NoParent) no_parent else files.number(e));
            },
        };
        std.mem.writeInt(u32, w.buf[0..4], @intCast(w.at), .little);
        w.buf[4] = kind;
        std.mem.writeInt(u16, w.buf[5..7], tag, .little);
        s.out_len += w.at;
    }

    fn mostData(s: *const Session) u32 {
        return @intCast(@min(s.msize - wire.io_bytes, s.out.len - small_answer));
    }

    fn handle(s: *Session, op: u8, r: *wire.Reader, w: *wire.Writer) Error!void {
        switch (op) {
            Op.version => return s.version(r, w),
            Op.auth => return s.startAuth(r, w),
            Op.attach => return s.attach(r, w),
            Op.flush => return, // requests are answered in order
            Op.clunk => return s.clunk(try r.int(u32)),
            Op.read => return s.read(r, w),
            Op.write => return s.write(r, w),
            Op.shares => return s.listShares(r, w),
            else => {},
        }
        if (!s.attached) return error.Refused;
        switch (op) {
            Op.walk => try s.walk(r, w),
            Op.getattr => {
                const f = try s.fid(try r.int(u32));
                putAttr(w, &(if (f.file) |x| try x.attr() else try s.root(f).attr(f.path)));
            },
            Op.setattr => try s.setAttr(r),
            Op.statfs => {
                const f = try s.fid(try r.int(u32));
                const x = try s.root(f).space();
                w.int(u32, 0x01021997);
                w.int(u32, x.block);
                for ([_]u64{ x.blocks, x.free, x.available, x.files, x.files_free, 0 }) |v| w.int(u64, v);
                w.int(u32, 255);
            },
            Op.lopen => {
                const id = try r.int(u32);
                const q = (try s.open(id, try r.int(u32), 0)).qid();
                w.qid(q);
                w.int(u32, 0);
            },
            Op.lcreate => try s.create(r, w),
            Op.readdir => try s.readDir(r, w, false),
            Op.readlink => {
                const f = try s.fid(try r.int(u32));
                var buf: [4096]u8 = undefined;
                w.text(buf[0..try s.root(f).readLink(f.path, &buf)]);
            },
            Op.fsync => {
                const f = try s.fid(try r.int(u32));
                if (f.file) |x| try x.sync();
            },
            Op.mkdir => {
                const f = try s.fid(try r.int(u32));
                const path = try s.join(f.path, try r.text(), true);
                defer s.a.free(path);
                try s.mayWrite(f);
                try s.root(f).makeDir(path, try r.int(u32));
                w.qid((try s.root(f).attr(path)).qid());
            },
            Op.renameat => try s.rename(r),
            Op.unlinkat => {
                const f = try s.fid(try r.int(u32));
                const path = try s.join(f.path, try r.text(), false);
                defer s.a.free(path);
                const flags = try r.int(u32);
                try s.mayWrite(f);
                const any = flags & Flag.remove_any != 0;
                s.root(f).remove(path, !any and flags & Flag.remove_dir != 0) catch |err| {
                    if (!any or err != error.IsDir) return err;
                    try s.root(f).remove(path, true);
                };
            },
            Op.remove => {
                const id = try r.int(u32);
                const f = try s.fid(id);
                defer s.clunk(id) catch {};
                try s.mayWrite(f);
                const dir = (try s.root(f).attr(f.path)).kind == .dir;
                try s.root(f).remove(f.path, dir);
            },
            Op.look, Op.list, Op.open => {
                if (!s.zdos) return error.NotSupported;
                switch (op) {
                    Op.look => {
                        const f = try s.fid(try r.int(u32));
                        const path = try s.join(f.path, try r.text(), false);
                        defer s.a.free(path);
                        putAttr(w, &try s.root(f).attr(path));
                    },
                    Op.list => try s.readDir(r, w, true),
                    else => try s.openPath(r, w),
                }
            },
            else => return error.NotSupported,
        }
    }

    // FIDS

    // From here on as the owner of its shared folder
    fn fid(s: *Session, id: u32) Error!*Fid {
        const f = s.fids.getPtr(id) orelse return error.Invalid;
        if (f.auth != null) return error.Invalid;
        try system.become(f.owner);
        return f;
    }

    fn root(s: *const Session, f: *const Fid) files.Root {
        return s.options.shares[f.share].root;
    }

    fn add(s: *Session, id: u32, f: Fid) Error!void {
        if (id == wire.no_fid or s.fids.contains(id)) return error.Invalid;
        if (s.fids.count() >= system.most_fids) return error.TooManyOpen;
        try s.fids.put(s.a, id, f);
    }

    fn clunk(s: *Session, id: u32) Error!void {
        const f = s.fids.fetchRemove(id) orelse return error.Invalid;
        s.release(f.value);
    }

    fn mayWrite(s: *const Session, f: *const Fid) Error!void {
        if (!s.options.shares[f.share].write) return error.ReadOnly;
    }

    // A name, or with zdos_version a path, under path
    fn join(s: *Session, path: []const u8, name: []const u8, new: bool) Error![]u8 {
        if (path.len + name.len + 1 > system.most_path) return error.NameTooLong;
        const out = try s.a.alloc(u8, path.len + name.len + 1);
        errdefer s.a.free(out);
        @memcpy(out[0..path.len], path);
        var n = path.len;
        if (!s.zdos and !files.validName(name)) return if (new) error.Invalid else error.NotFound;
        var names = std.mem.tokenizeScalar(u8, name, '/');
        while (names.next()) |x| {
            if (!files.validName(x)) return if (x.len > 255) error.NameTooLong else if (new) error.Invalid else error.NotFound;
            if (n > 0) {
                out[n] = '/';
                n += 1;
            }
            @memcpy(out[n..][0..x.len], x);
            n += x.len;
        }
        return s.a.realloc(out, n);
    }

    // STARTING

    fn version(s: *Session, r: *wire.Reader, w: *wire.Writer) Error!void {
        const size = try r.int(u32);
        const name = try r.text();
        if (size < 4096) return error.Malformed;
        s.clear();
        s.attached = false;
        s.msize = @min(size, system.most_data + wire.io_bytes);
        s.zdos = std.mem.eql(u8, name, wire.zdos_version);
        w.int(u32, s.msize);
        w.text(if (s.zdos) wire.zdos_version else if (std.mem.startsWith(u8, name, wire.std_version)) wire.std_version else "unknown");
    }

    fn shareNamed(s: *const Session, name: []const u8) Error!usize {
        const plain = std.mem.trim(u8, name, "/");
        if (plain.len == 0) return 0;
        for (s.options.shares, 0..) |x, i| {
            if (std.ascii.eqlIgnoreCase(x.name, plain)) return i;
        }
        return error.NotFound;
    }

    fn startAuth(s: *Session, r: *wire.Reader, w: *wire.Writer) Error!void {
        const id = try r.int(u32);
        _ = try r.text();
        const name = try r.text();
        if (s.options.key == null) return error.NotSupported;
        if (s.fids.count() >= 4 and !s.attached) return error.Refused;
        const x = try s.a.create(auth.Auth);
        errdefer s.a.destroy(x);
        x.* = try auth.Auth.start(name);
        try s.add(id, .{ .auth = x });
        w.qid(.{ .type = wire.qid_auth, .version = 0, .path = 0 });
    }

    fn checkKey(s: *Session, afid: u32, name: []const u8) Error!void {
        if (s.options.key == null) return;
        const x = (s.fids.get(afid) orelse return error.Denied).auth orelse return error.Denied;
        if (!x.isFor(name)) return error.Denied;
    }

    // To choose from, with the key proved for ""
    fn listShares(s: *Session, r: *wire.Reader, w: *wire.Writer) Error!void {
        if (!s.zdos) return error.NotSupported;
        try s.checkKey(try r.int(u32), "");
        const count_at = w.at;
        w.int(u16, 0);
        var n: u16 = 0;
        for (s.options.shares) |x| {
            if (x.name.len + 3 > w.room()) break;
            w.text(x.name);
            w.int(u8, @intFromBool(x.write));
            n += 1;
        }
        std.mem.writeInt(u16, w.buf[count_at..][0..2], n, .little);
    }

    fn attach(s: *Session, r: *wire.Reader, w: *wire.Writer) Error!void {
        const id = try r.int(u32);
        const afid = try r.int(u32);
        _ = try r.text();
        const name = try r.text();
        try s.checkKey(afid, name);
        const share = try s.shareNamed(name);
        try system.become(.{});
        const x = try s.options.shares[share].root.attr("");
        try s.add(id, .{ .share = share, .owner = .{ .uid = x.uid, .gid = x.gid } });
        if (!s.attached) {
            s.attached = true;
            system.setTimeouts(s.socket, 0);
            var buf: [64]u8 = undefined;
            system.log("{s}: {s}", .{ system.peer(s.socket, &buf), s.options.shares[share].name });
        }
        w.qid(x.qid());
    }

    fn walk(s: *Session, r: *wire.Reader, w: *wire.Writer) Error!void {
        const from = try r.int(u32);
        const to = try r.int(u32);
        const count = try r.int(u16);
        if (count > 16) return error.Malformed;
        const f = (try s.fid(from)).*;
        if (from != to and s.fids.contains(to)) return error.Invalid;
        if (from == to and f.file != null) return error.Invalid;
        var path = try s.a.dupe(u8, f.path);
        errdefer s.a.free(path);
        const count_at = w.at;
        w.int(u16, 0);
        var done: u16 = 0;
        while (done < count) : (done += 1) {
            const name = try r.text();
            if (std.mem.eql(u8, name, "..")) {
                const up = try s.a.dupe(u8, files.split(path)[0]);
                s.a.free(path);
                path = up;
            } else {
                const next = s.join(path, name, false) catch |err| if (done == 0) return err else break;
                s.a.free(path);
                path = next;
            }
            const x = s.root(&f).attr(path) catch |err| if (done == 0) return err else break;
            w.qid(x.qid());
        }
        std.mem.writeInt(u16, w.buf[count_at..][0..2], done, .little);
        if (done < count) return s.a.free(path);
        if (from == to) {
            const kept = s.fids.getPtr(from).?;
            s.a.free(kept.path);
            kept.path = path;
        } else try s.add(to, .{ .share = f.share, .owner = f.owner, .path = path });
    }

    // FILES

    fn howOf(s: *const Session, f: *const Fid, flags: u32, mode: u32) Error!files.How {
        const access = flags & Flag.access;
        const how: files.How = .{
            .read = access != Flag.write_only,
            .write = access == Flag.write_only or access == Flag.read_write,
            .append = flags & Flag.append != 0,
            .truncate = flags & Flag.truncate != 0,
            .create = flags & Flag.create != 0,
            .exclusive = flags & Flag.exclusive != 0,
            .mode = mode,
        };
        if (access == Flag.access or how.truncate and !how.write) return error.Invalid;
        if (how.write or how.create) try s.mayWrite(f);
        return how;
    }

    // An existing file or folder
    fn open(s: *Session, id: u32, flags: u32, mode: u32) Error!files.Attr {
        const f = try s.fid(id);
        if (f.file != null or f.list != null) return error.Invalid;
        const x = try s.root(f).attr(f.path);
        if (x.kind == .dir) {
            if (flags & Flag.access != 0) return error.IsDir;
            const l = try s.a.create(files.List);
            errdefer s.a.destroy(l);
            l.* = try s.root(f).list(s.a, f.path);
            f.list = l;
            return x;
        }
        var how = try s.howOf(f, flags, mode);
        how.create = false;
        f.file = try s.root(f).openFile(f.path, how);
        f.writable = how.write;
        return f.file.?.attr();
    }

    fn create(s: *Session, r: *wire.Reader, w: *wire.Writer) Error!void {
        const f = try s.fid(try r.int(u32));
        const name = try r.text();
        const flags = try r.int(u32);
        const mode = try r.int(u32);
        if (f.file != null) return error.Invalid;
        var how = try s.howOf(f, flags | Flag.create, mode);
        how.create = true;
        const path = try s.join(f.path, name, true);
        errdefer s.a.free(path);
        const file = try s.root(f).openFile(path, how);
        errdefer file.close();
        w.qid((try file.attr()).qid());
        w.int(u32, 0);
        s.a.free(f.path);
        f.path = path;
        f.file = file;
        f.writable = how.write;
    }

    fn openPath(s: *Session, r: *wire.Reader, w: *wire.Writer) Error!void {
        const from = (try s.fid(try r.int(u32))).*;
        const id = try r.int(u32);
        const flags = try r.int(u32);
        const mode = try r.int(u32);
        const path = try s.join(from.path, try r.text(), flags & Flag.create != 0);
        s.add(id, .{ .share = from.share, .owner = from.owner, .path = path }) catch |err| {
            s.a.free(path);
            return err;
        };
        errdefer s.clunk(id) catch {};
        if (flags & Flag.create == 0) return putAttr(w, &try s.open(id, flags, mode));
        const f = s.fids.getPtr(id).?;
        const how = try s.howOf(f, flags, mode);
        f.file = try s.root(f).openFile(path, how);
        f.writable = how.write;
        putAttr(w, &try f.file.?.attr());
    }

    fn read(s: *Session, r: *wire.Reader, w: *wire.Writer) Error!void {
        const f = s.fids.getPtr(try r.int(u32)) orelse return error.Invalid;
        const at = try r.int(u64);
        const count = @min(try r.int(u32), s.mostData());
        const count_at = w.at;
        w.int(u32, 0);
        const buf = w.buf[w.at..][0..count];
        const n = if (f.auth) |x| blk: {
            const t = x.text();
            const n = @min(t.len, count);
            @memcpy(buf[0..n], t[0..n]);
            break :blk n;
        } else blk: {
            const file = f.file orelse return if (f.list != null) error.IsDir else error.Invalid;
            if (at > std.math.maxInt(i64) - @as(u64, count)) break :blk 0;
            break :blk try file.read(buf, at);
        };
        std.mem.writeInt(u32, w.buf[count_at..][0..4], @intCast(n), .little);
        w.at += n;
    }

    fn write(s: *Session, r: *wire.Reader, w: *wire.Writer) Error!void {
        const f = s.fids.getPtr(try r.int(u32)) orelse return error.Invalid;
        const at = try r.int(u64);
        const data = try r.bytes(try r.int(u32));
        if (f.auth) |x| {
            if (x.answer != null or data.len != auth.proof_bytes or !x.prove(s.options.key.?, data[0..auth.proof_bytes])) {
                var buf: [64]u8 = undefined;
                system.log("{s}: wrong key", .{system.peer(s.socket, &buf)});
                system.sleep(1000);
                return error.Refused;
            }
            return w.int(u32, @intCast(data.len));
        }
        const file = f.file orelse return error.Invalid;
        if (!f.writable) return error.Invalid;
        if (at > @as(u64, std.math.maxInt(i64)) - data.len) return error.TooBig;
        w.int(u32, @intCast(try file.write(data, at)));
    }

    fn setAttr(s: *Session, r: *wire.Reader) Error!void {
        const f = try s.fid(try r.int(u32));
        const valid = try r.int(u32);
        const mode = try r.int(u32);
        _ = try r.int(u64);
        const size = try r.int(u64);
        var times: [2]files.Time = undefined;
        for (&times) |*t| t.* = .{ .sec = @bitCast(try r.int(u64)), .nsec = @truncate(try r.int(u64)) };
        try s.mayWrite(f);
        if (valid & (wire.Set.uid | wire.Set.gid) != 0) return error.Denied;
        if (size > std.math.maxInt(i64)) return error.TooBig;
        const c: files.Change = .{
            .mode = if (valid & wire.Set.mode != 0) mode else null,
            .size = if (valid & wire.Set.size != 0) size else null,
            .accessed = when(valid, wire.Set.atime, wire.Set.atime_given, times[0]),
            .modified = when(valid, wire.Set.mtime, wire.Set.mtime_given, times[1]),
        };
        // Only a writable handle can change the size:
        if (f.file) |x| if (f.writable and (c.mode == null or system.mode_by_handle)) return x.change(c);
        try s.root(f).change(f.path, c);
    }

    fn rename(s: *Session, r: *wire.Reader) Error!void {
        const fa = try s.fid(try r.int(u32));
        const from = try s.join(fa.path, try r.text(), false);
        defer s.a.free(from);
        const fb = try s.fid(try r.int(u32));
        const to = try s.join(fb.path, try r.text(), true);
        defer s.a.free(to);
        if (fa.share != fb.share) return error.OtherDisk;
        const share = fa.share;
        try s.mayWrite(fa);
        try s.root(fa).rename(from, to);
        // Fids of the old name:
        var it = s.fids.valueIterator();
        while (it.next()) |f| {
            if (f.share != share or !std.mem.startsWith(u8, f.path, from)) continue;
            const rest = f.path[from.len..];
            if (rest.len > 0 and rest[0] != '/') continue;
            const path = try std.mem.concat(s.a, u8, &.{ to, rest });
            s.a.free(f.path);
            f.path = path;
        }
    }

    // Offsets are the numbers of the next entries
    fn readDir(s: *Session, r: *wire.Reader, w: *wire.Writer, attrs: bool) Error!void {
        const f = try s.fid(try r.int(u32));
        const from = try r.int(u64);
        const count = @min(try r.int(u32), s.mostData());
        const l = f.list orelse return error.NotDir;
        const count_at = w.at;
        w.int(u32, 0);
        const first = w.at;
        var i = std.math.cast(usize, from) orelse l.count();
        while (i < l.count()) : (i += 1) {
            const name = l.name(i);
            if (w.at - first + 24 + name.len + (if (attrs) @as(usize, attr_bytes) else 0) > count) {
                if (w.at == first) return error.Invalid;
                break;
            }
            // Deleted meanwhile:
            const x = l.attr(i) catch continue;
            w.qid(x.qid());
            w.int(u64, i + 1);
            w.int(u8, switch (x.kind) {
                .dir => 4,
                .file => 8,
                .link => 10,
                .other => 0,
            });
            w.text(name);
            if (attrs) putAttr(w, &x);
        }
        std.mem.writeInt(u32, w.buf[count_at..][0..4], @intCast(w.at - first), .little);
    }
};

fn when(valid: u32, set: u32, given: u32, t: files.Time) ?files.Change.When {
    if (valid & set == 0) return null;
    return if (valid & given != 0) .{ .at = t } else .now;
}

const attr_bytes = 153;

fn putAttr(w: *wire.Writer, a: *const files.Attr) void {
    w.int(u64, 0xFFF); // basic, and the creation time
    w.qid(a.qid());
    w.int(u32, a.mode);
    w.int(u32, a.uid);
    w.int(u32, a.gid);
    for ([_]u64{ a.links, 0, a.size, 4096, a.blocks }) |v| w.int(u64, v);
    for ([_]files.Time{ a.accessed, a.modified, a.changed, a.created }) |t| {
        w.int(u64, @bitCast(t.sec));
        w.int(u64, t.nsec);
    }
    w.int(u64, 0);
    w.int(u64, 0);
}
