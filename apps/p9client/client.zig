// The client of a P9SRV (9P2000.L.zdos): its shared folders are
// those of "/"
const std = @import("std");
const wire = @import("../p9srv/wire.zig");
const types = @import("../remote/types.zig");
const socket = @import("socket.zig");
const Op = wire.Op;

pub const Attrs = types.Attrs;
pub const Pflag = types.Flag;
pub const Reply = types.Reply;

pub const Error = error{
    // of one request:
    NoSuchFile,
    PermissionDenied,
    Failure, // serverMessage tells more
    Unsupported,
    // of the connection:
    NoAnswer,
    NotP9,
    NotP9srv, // a 9P2000.L server of another kind
    WrongKey,
    NeedsKey,
    Lost,
    OutOfMemory,
};

pub fn errorText(err: anyerror) []const u8 {
    return switch (err) {
        error.NoSuchFile => "No such file or folder",
        error.PermissionDenied => "Permission denied",
        error.Failure => "The server refused it",
        error.Unsupported => "The server can't do that",
        error.NoAnswer => "No answer",
        error.NotP9 => "Not a 9P server",
        error.NotP9srv => "Not a P9SRV",
        error.WrongKey => "Wrong key",
        error.NeedsKey => "It needs a key",
        error.Lost => "The server closed it",
        error.Canceled => "Canceled",
        error.OutOfMemory => "Out of memory",
        else => @errorName(err),
    };
}

pub const piece = 128 << 10;
const most = piece + wire.io_bytes;
const list_bytes = 64 << 10;
const connect_ms = 5_000;
const answer_ms = 60_000;

const auth_fid = 1;
const change_fid = 2;
const first_share = 16;

pub const ok_status = 0;
pub const eof_status = 0xFFFF_FFFF;

pub const Handle = struct { fid: u32 };
const top: Handle = .{ .fid = wire.no_fid };

pub const Share = struct {
    name_buf: [255]u8 = undefined,
    len: u8,
    writable: bool,
    attached: bool = false,

    pub fn name(s: *const Share) []const u8 {
        return s.name_buf[0..s.len];
    }
};

pub const Client = struct {
    a: std.mem.Allocator,
    s: socket.Socket,
    in: []u8,
    out: []u8,
    w: wire.Writer = undefined,
    key_buf: [256]u8 = undefined,
    key: []const u8 = "",
    shares: std.ArrayListUnmanaged(Share) = .empty,
    tag: u16 = 0,
    sent: [16]u32 = undefined, // bytes of the writes sent ahead
    fid: u32 = 0,
    dir_at: u64 = 0, // of the listing being read
    message: []const u8 = "",
    number: u32 = 0, // of the last error (errno)

    pub fn open(a: std.mem.Allocator, host: []const u8, port: u16, key: []const u8) Error!*Client {
        const s = try socket.Socket.connect(host, port, connect_ms);
        errdefer s.close();
        s.setTimeout(connect_ms);
        const c = try a.create(Client);
        errdefer a.destroy(c);
        const in = try a.alloc(u8, most);
        errdefer a.free(in);
        c.* = .{ .a = a, .s = s, .in = in, .out = try a.alloc(u8, most) };
        errdefer {
            a.free(c.out);
            c.shares.deinit(a);
        }
        if (key.len > c.key_buf.len) return error.WrongKey;
        @memcpy(c.key_buf[0..key.len], key);
        c.key = c.key_buf[0..key.len];
        c.start() catch |err| return switch (err) {
            error.NoSuchFile, error.PermissionDenied, error.Failure, error.Unsupported, error.Lost => error.NotP9,
            else => |e| e,
        };
        s.setTimeout(answer_ms);
        // the server drops clients that attach nothing:
        if (c.shares.items.len > 0) _ = c.attached(0) catch {};
        return c;
    }

    pub fn close(c: *Client) void {
        c.s.close();
        std.crypto.secureZero(u8, &c.key_buf);
        c.shares.deinit(c.a);
        c.a.free(c.in);
        c.a.free(c.out);
        c.a.destroy(c);
    }

    pub fn serverMessage(c: *const Client) []const u8 {
        return c.message;
    }

    // MESSAGES

    pub fn begin(c: *Client, op: u8) void {
        c.tag = if (c.tag >= 0xFFF0) 1 else c.tag + 1;
        c.w = .{ .buf = c.out, .at = 4 };
        c.w.int(u8, op);
        c.w.int(u16, if (op == Op.version) wire.no_tag else c.tag);
    }

    pub fn send(c: *Client) Error!u16 {
        std.mem.writeInt(u32, c.out[0..4], @intCast(c.w.at), .little);
        try c.s.send(c.out[0..c.w.at]);
        return std.mem.readInt(u16, c.out[5..7], .little);
    }

    pub fn text(c: *Client, s: []const u8) Error!void {
        if (s.len > 4096) return error.NoSuchFile;
        c.w.text(s);
    }

    pub const Answer = struct { op: u8, tag: u16, r: wire.Reader };

    pub fn receive(c: *Client) Error!Answer {
        try c.s.receive(c.in[0..wire.head_bytes]);
        const size = std.mem.readInt(u32, c.in[0..4], .little);
        if (size < wire.head_bytes or size > c.in.len) return error.NotP9;
        try c.s.receive(c.in[wire.head_bytes..size]);
        return .{ .op = c.in[4], .tag = std.mem.readInt(u16, c.in[5..7], .little), .r = .{ .data = c.in[wire.head_bytes..size] } };
    }

    // The fields of the answer to the message begun
    pub fn call(c: *Client) Error!wire.Reader {
        const op = c.out[4];
        const tag = try c.send();
        while (true) {
            var x = try c.receive();
            if (x.tag != tag) continue;
            if (x.op == op + 1) return x.r;
            if (x.op != Op.error_ + 1) return error.NotP9;
            const number = x.r.int(u32) catch return error.NotP9;
            c.keepMessage(number);
            return codeError(number);
        }
    }

    pub fn keepMessage(c: *Client, number: u32) void {
        c.number = number;
        c.message = switch (number) {
            16 => "In use",
            17 => "It exists already",
            18 => "Not within one shared folder",
            20 => "Not a folder",
            21 => "It is a folder",
            22 => "Not a usable name",
            24 => "Too many files are open",
            27 => "Too big",
            28 => "The disk is full",
            30 => "The folder is read-only",
            36 => "The name is too long",
            39 => "The folder is not empty",
            40 => "Links are not followed",
            else => "",
        };
    }

    fn refuse(c: *Client, message: []const u8) Error {
        c.message = message;
        return error.Failure;
    }

    // STARTING

    fn start(c: *Client) Error!void {
        if (!try c.agree(wire.zdos_version)) return if (try c.agree(wire.std_version)) error.NotP9srv else error.NotP9;
        const afid = try c.prove("");
        c.begin(Op.shares);
        c.w.int(u32, afid);
        var r = try c.call();
        const n = r.int(u16) catch return error.NotP9;
        for (0..n) |_| {
            const x = r.text() catch return error.NotP9;
            const writable = (r.int(u8) catch return error.NotP9) != 0;
            if (x.len == 0 or x.len > 255) continue;
            var s: Share = .{ .len = @intCast(x.len), .writable = writable };
            @memcpy(s.name_buf[0..x.len], x);
            try c.shares.append(c.a, s);
        }
        if (afid != wire.no_fid) try c.clunk(afid);
    }

    fn agree(c: *Client, version: []const u8) Error!bool {
        c.begin(Op.version);
        c.w.int(u32, most);
        c.w.text(version);
        var r = try c.call();
        _ = r.int(u32) catch return error.NotP9;
        return std.mem.eql(u8, r.text() catch return error.NotP9, version);
    }

    // The fid that proves the key for a folder; none if it needs none
    fn prove(c: *Client, folder: []const u8) Error!u32 {
        c.begin(Op.auth);
        c.w.int(u32, auth_fid);
        c.w.text("");
        try c.text(folder);
        c.w.int(u32, 0);
        _ = c.call() catch |err| return if (err == error.Lost or err == error.NotP9) err else wire.no_fid;
        if (c.key.len == 0) return error.NeedsKey;
        const theirs = try c.read32();
        var own: [wire.nonce_bytes]u8 = undefined;
        socket.random(&own);
        c.begin(Op.write);
        c.w.int(u32, auth_fid);
        c.w.int(u64, 0);
        c.w.int(u32, wire.proof_bytes);
        c.w.bytes(&own);
        c.w.bytes(&wire.proof(c.key, "client", &theirs, &own, folder));
        // for a wrong key it hangs up:
        _ = c.call() catch return error.WrongKey;
        const answer = try c.read32();
        if (!std.mem.eql(u8, &answer, &wire.proof(c.key, "server", &theirs, &own, folder))) return error.WrongKey;
        return auth_fid;
    }

    fn read32(c: *Client) Error![32]u8 {
        c.begin(Op.read);
        c.w.int(u32, auth_fid);
        c.w.int(u64, 0);
        c.w.int(u32, 32);
        var r = try c.call();
        if ((r.int(u32) catch 0) != 32) return error.NotP9;
        return (r.bytes(32) catch return error.NotP9)[0..32].*;
    }

    fn clunk(c: *Client, fid: u32) Error!void {
        c.begin(Op.clunk);
        c.w.int(u32, fid);
        _ = try c.call();
    }

    // PATHS: "/SHARE/names"

    pub const Place = struct { fid: u32, rest: []const u8 };

    // Null: "/"
    pub fn place(c: *Client, path: []const u8) Error!?Place {
        const p = std.mem.trim(u8, path, "/");
        if (p.len == 0) return null;
        const k = std.mem.indexOfScalar(u8, p, '/') orelse p.len;
        for (c.shares.items, 0..) |*s, i| if (std.mem.eql(u8, s.name(), p[0..k])) {
            return .{ .fid = try c.attached(i), .rest = std.mem.trimLeft(u8, p[k..], "/") };
        };
        return error.NoSuchFile;
    }

    // One to change: not a shared folder itself
    fn within(c: *Client, path: []const u8) Error!Place {
        const p = c.place(path) catch |err| return if (err == error.NoSuchFile) c.refuse(fixed) else err;
        if (p == null or p.?.rest.len == 0) return c.refuse(fixed);
        return p.?;
    }

    const fixed = "The server decides which folders are shared";

    fn attached(c: *Client, i: usize) Error!u32 {
        const s = &c.shares.items[i];
        const fid: u32 = @intCast(first_share + i);
        if (s.attached) return fid;
        const afid = try c.prove(s.name());
        c.begin(Op.attach);
        c.w.int(u32, fid);
        c.w.int(u32, afid);
        c.w.text("");
        c.w.text(s.name());
        c.w.int(u32, 0);
        const r = c.call();
        if (afid != wire.no_fid) try c.clunk(afid);
        _ = try r;
        s.attached = true;
        return fid;
    }

    // Names, "." and ".." made an absolute path, into buf
    pub fn realpath(c: *Client, path: []const u8, buf: []u8) Error![]const u8 {
        var n: usize = 0;
        var it = std.mem.tokenizeScalar(u8, path, '/');
        while (it.next()) |x| {
            if (std.mem.eql(u8, x, ".")) continue;
            if (std.mem.eql(u8, x, "..")) {
                n = std.mem.lastIndexOfScalar(u8, buf[0..n], '/') orelse 0;
                continue;
            }
            if (n + 1 + x.len > buf.len) return error.NoSuchFile;
            buf[n] = '/';
            @memcpy(buf[n + 1 ..][0..x.len], x);
            n += 1 + x.len;
        }
        if (n == 0) return "/";
        _ = try c.stat(buf[0..n]);
        return buf[0..n];
    }

    fn shareAttrs(s: *const Share) Attrs {
        return .{ .size = 0, .mode = types.Mode.dir | @as(u32, if (s.writable) 0o755 else 0o555) };
    }

    // Links are told, not followed
    pub fn stat(c: *Client, path: []const u8) Error!Attrs {
        const p = try c.place(path) orelse return .{ .size = 0, .mode = types.Mode.dir | 0o555 };
        c.begin(Op.look);
        c.w.int(u32, p.fid);
        try c.text(p.rest);
        var r = try c.call();
        return readAttrs(&r) catch error.NotP9;
    }

    pub const lstat = stat;

    // FILES AND FOLDERS

    pub fn openDir(c: *Client, path: []const u8) Error!Handle {
        c.dir_at = 0;
        const p = try c.place(path) orelse return top;
        return c.openAt(p, 0, 0);
    }

    fn openAt(c: *Client, p: Place, flags: u32, mode: u32) Error!Handle {
        return (try c.openWith(p, flags, mode))[0];
    }

    // Also its attributes
    pub fn openWith(c: *Client, p: Place, flags: u32, mode: u32) Error!struct { Handle, wire.Reader } {
        c.fid = if (c.fid >= 0x7FFF_0000) 0 else c.fid + 1;
        const fid = first_share + @as(u32, @intCast(c.shares.items.len)) + c.fid;
        c.begin(Op.open);
        c.w.int(u32, p.fid);
        c.w.int(u32, fid);
        c.w.int(u32, flags);
        c.w.int(u32, mode);
        try c.text(p.rest);
        const r = try c.call();
        return .{ .{ .fid = fid }, r };
    }

    // Calls each(name, attrs) for the next names; false at the end
    pub fn readDir(c: *Client, h: *const Handle, ctx: anytype, comptime each: fn (@TypeOf(ctx), []const u8, Attrs) void) Error!bool {
        if (h.fid == top.fid) {
            for (c.shares.items) |*s| each(ctx, s.name(), shareAttrs(s));
            return false;
        }
        c.begin(Op.list);
        c.w.int(u32, h.fid);
        c.w.int(u64, c.dir_at);
        c.w.int(u32, list_bytes);
        var r = try c.call();
        const n = r.int(u32) catch return error.NotP9;
        if (n == 0) return false;
        while (r.at < r.data.len) {
            entry(c, &r, ctx, each) catch return error.NotP9;
        }
        return true;
    }

    fn entry(c: *Client, r: *wire.Reader, ctx: anytype, comptime each: fn (@TypeOf(ctx), []const u8, Attrs) void) error{Malformed}!void {
        _ = try r.bytes(13);
        c.dir_at = try r.int(u64);
        _ = try r.int(u8);
        const name = try r.text();
        each(ctx, name, try readAttrs(r));
    }

    pub fn closeHandle(c: *Client, h: *const Handle) Error!void {
        if (h.fid != top.fid) try c.clunk(h.fid);
    }

    pub fn openFile(c: *Client, path: []const u8, how: u32, x: Attrs) Error!Handle {
        const F = wire.Flag;
        if (how & Pflag.write == 0) return c.openAt(try c.place(path) orelse return c.refuse("It is a folder"), 0, 0);
        var flags: u32 = F.write_only;
        if (how & Pflag.creat != 0) flags |= F.create;
        if (how & Pflag.trunc != 0) flags |= F.truncate;
        if (how & Pflag.excl != 0) flags |= F.exclusive;
        return c.openAt(try c.within(path), flags, x.mode orelse 0o644);
    }

    pub fn mkdir(c: *Client, path: []const u8) Error!void {
        const p = try c.within(path);
        c.begin(Op.mkdir);
        c.w.int(u32, p.fid);
        try c.text(p.rest);
        c.w.int(u32, 0o755);
        c.w.int(u32, 0);
        _ = try c.call();
    }

    pub fn remove(c: *Client, path: []const u8) Error!void {
        return c.unlink(path, 0);
    }

    pub fn rmdir(c: *Client, path: []const u8) Error!void {
        return c.unlink(path, wire.Flag.remove_dir);
    }

    fn unlink(c: *Client, path: []const u8, flags: u32) Error!void {
        const p = try c.within(path);
        c.begin(Op.unlinkat);
        c.w.int(u32, p.fid);
        try c.text(p.rest);
        c.w.int(u32, flags);
        _ = try c.call();
    }

    // Replaces nothing (the server would)
    pub fn rename(c: *Client, from: []const u8, to: []const u8) Error!void {
        const p = try c.within(from);
        const q = try c.within(to);
        if (!std.ascii.eqlIgnoreCase(from, to)) {
            if (c.stat(to)) |_| return c.refuse("It exists already") else |err| if (err != error.NoSuchFile) return err;
        }
        c.begin(Op.renameat);
        c.w.int(u32, p.fid);
        try c.text(p.rest);
        c.w.int(u32, q.fid);
        try c.text(q.rest);
        _ = try c.call();
    }

    pub fn setstat(c: *Client, path: []const u8, x: Attrs) Error!void {
        const p = try c.within(path);
        c.begin(Op.walk);
        c.w.int(u32, p.fid);
        c.w.int(u32, change_fid);
        c.w.int(u16, 1);
        try c.text(p.rest);
        _ = try c.call();
        const S = wire.Set;
        var valid: u32 = 0;
        if (x.mode != null) valid |= S.mode;
        if (x.size != null) valid |= S.size;
        if (x.mtime != null) valid |= S.mtime | S.mtime_given;
        if (x.atime != null) valid |= S.atime | S.atime_given;
        c.begin(Op.setattr);
        c.w.int(u32, change_fid);
        c.w.int(u32, valid);
        c.w.int(u32, x.mode orelse 0);
        c.w.int(u64, 0);
        for ([_]u64{ x.size orelse 0, x.atime orelse 0, 0, x.mtime orelse 0, 0 }) |v| c.w.int(u64, v);
        const r = c.call();
        try c.clunk(change_fid);
        _ = try r;
    }

    // REQUESTS SENT AHEAD: their replies taken by next in order

    pub fn sendRead(c: *Client, h: *const Handle, offset: u64, len: u32) Error!u32 {
        c.begin(Op.read);
        c.w.int(u32, h.fid);
        c.w.int(u64, offset);
        c.w.int(u32, len);
        return try c.send();
    }

    pub fn sendWrite(c: *Client, h: *const Handle, offset: u64, data: []const u8) Error!u32 {
        c.begin(Op.write);
        c.w.int(u32, h.fid);
        c.w.int(u64, offset);
        c.w.int(u32, @intCast(data.len));
        c.w.bytes(data);
        c.sent[c.tag % c.sent.len] = @intCast(data.len);
        return try c.send();
    }

    pub fn next(c: *Client) Error!Reply {
        var x = try c.receive();
        const n = x.r.int(u32) catch return error.NotP9;
        switch (x.op) {
            Op.read + 1 => {
                if (n == 0) return .{ .id = x.tag, .status = eof_status };
                return .{ .id = x.tag, .data = x.r.bytes(n) catch return error.NotP9 };
            },
            Op.write + 1 => {
                const all = n == c.sent[x.tag % c.sent.len];
                if (!all) c.message = "Not all of it was written";
                return .{ .id = x.tag, .status = if (all) ok_status else io_error };
            },
            Op.error_ + 1 => {
                c.keepMessage(n);
                return .{ .id = x.tag, .status = n };
            },
            else => return error.NotP9,
        }
    }
};

const io_error = 5;

pub fn codeError(number: u32) Error {
    return switch (number) {
        2, 1002 => error.NoSuchFile,
        1, 13 => error.PermissionDenied,
        95 => error.Unsupported,
        else => error.Failure,
    };
}

fn readAttrs(r: *wire.Reader) error{Malformed}!Attrs {
    _ = try r.bytes(8 + 13);
    var x: Attrs = .{};
    x.mode = try r.int(u32);
    x.uid = try r.int(u32);
    x.gid = try r.int(u32);
    _ = try r.bytes(16);
    x.size = try r.int(u64);
    _ = try r.bytes(16);
    x.atime = try seconds(r);
    x.mtime = try seconds(r);
    _ = try r.bytes(2 * 16 + 16);
    return x;
}

fn seconds(r: *wire.Reader) error{Malformed}!u32 {
    const s: i64 = @bitCast(try r.int(u64));
    _ = try r.int(u64);
    return @intCast(std.math.clamp(s, 0, std.math.maxInt(u32)));
}
