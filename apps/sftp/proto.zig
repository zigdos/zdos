// SFTP version 3 (draft-ietf-secsh-filexfer-02), the client's side,
// over the session's channel
const std = @import("std");
const wire = @import("../ssh/wire.zig");
const session = @import("session.zig");

pub const Error = error{ NoSuchFile, PermissionDenied, Failure, BadMessage, Unsupported, Eof, BadReply } || session.Error;

const Fxp = struct {
    const init = 1;
    const version = 2;
    const open = 3;
    const close = 4;
    const read = 5;
    const write = 6;
    const lstat = 7;
    const fstat = 8;
    const setstat = 9;
    const fsetstat = 10;
    const opendir = 11;
    const readdir = 12;
    const remove = 13;
    const mkdir = 14;
    const rmdir = 15;
    const realpath = 16;
    const stat = 17;
    const rename = 18;
    const status = 101;
    const handle = 102;
    const data = 103;
    const name = 104;
    const attrs = 105;
};

const Status = struct {
    const ok = 0;
    const eof = 1;
    const no_such_file = 2;
    const permission_denied = 3;
    const failure = 4;
    const bad_message = 5;
    const op_unsupported = 8;
};

const Flag = struct {
    const size: u32 = 0x1;
    const uidgid: u32 = 0x2;
    const permissions: u32 = 0x4;
    const acmodtime: u32 = 0x8;
    const extended: u32 = 0x80000000;
};

pub const Pflag = struct {
    pub const read: u32 = 0x1;
    pub const write: u32 = 0x2;
    pub const creat: u32 = 0x8;
    pub const trunc: u32 = 0x10;
    pub const excl: u32 = 0x20;
};

// The mode's kinds (S_IFMT)
pub const Mode = struct {
    pub const kind: u32 = 0o170000;
    pub const dir: u32 = 0o040000;
    pub const link: u32 = 0o120000;
    pub const file: u32 = 0o100000;
};

pub const Attrs = struct {
    size: ?u64 = null,
    uid: ?u32 = null,
    gid: ?u32 = null,
    mode: ?u32 = null,
    atime: ?u32 = null,
    mtime: ?u32 = null,

    pub fn isDir(x: Attrs) bool {
        return if (x.mode) |m| m & Mode.kind == Mode.dir else false;
    }

    pub fn isLink(x: Attrs) bool {
        return if (x.mode) |m| m & Mode.kind == Mode.link else false;
    }
};

pub const Handle = struct {
    bytes: [256]u8 = undefined,
    len: usize = 0,

    pub fn slice(h: *const Handle) []const u8 {
        return h.bytes[0..h.len];
    }
};

// A reply to a request sent ahead (read, write): its id and what
pub const Reply = struct {
    id: u32,
    status: ?u32 = null, // a STATUS's code
    data: []const u8 = "", // a DATA's, valid until the next reply
};

pub const Sftp = struct {
    s: *session.Session,
    next_id: u32 = 1,
    out: [34 * 1024]u8 = undefined,
    // the server's words with its last error
    message: [200]u8 = undefined,
    message_len: usize = 0,

    pub fn serverMessage(self: *const Sftp) []const u8 {
        return self.message[0..self.message_len];
    }

    // INIT and VERSION
    pub fn start(self: *Sftp) Error!void {
        var w = wire.Writer.init(&self.out);
        try w.int(5);
        try w.byte(Fxp.init);
        try w.int(3);
        try self.s.write(w.slice());
        const p = try self.s.packet();
        if (p.len < 5 or p[0] != Fxp.version) return error.BadReply;
    }

    // A request's start: its length, kind and id written; the id
    fn begin(self: *Sftp, w: *wire.Writer, kind: u8) Error!u32 {
        w.* = wire.Writer.init(&self.out);
        try w.int(0);
        try w.byte(kind);
        const id = self.next_id;
        self.next_id +%= 1;
        try w.int(id);
        return id;
    }

    fn send(self: *Sftp, w: *wire.Writer) Error!void {
        std.mem.writeInt(u32, self.out[0..4], @intCast(w.len - 4), .big);
        try self.s.write(w.slice());
    }

    // The reply to id (the others before it dropped)
    fn wait(self: *Sftp, id: u32) Error!struct { kind: u8, r: wire.Reader } {
        while (true) {
            const p = try self.s.packet();
            if (p.len < 5) return error.BadReply;
            var r = wire.Reader.init(p[1..]);
            if (try r.int() != id) continue;
            return .{ .kind = p[0], .r = r };
        }
    }

    fn statusError(self: *Sftp, r: *wire.Reader) Error {
        const code = r.int() catch return error.BadReply;
        self.keepMessage(r);
        return codeError(code);
    }

    // A STATUS's words, after its code
    fn keepMessage(self: *Sftp, r: *wire.Reader) void {
        const text = r.string() catch "";
        self.message_len = @min(text.len, self.message.len);
        @memcpy(self.message[0..self.message_len], text[0..self.message_len]);
    }

    // A request answered by STATUS: ok or its error
    fn simple(self: *Sftp, id: u32) Error!void {
        var got = try self.wait(id);
        if (got.kind != Fxp.status) return error.BadReply;
        var copy = got.r;
        const code = try copy.int();
        if (code == Status.ok) return;
        return self.statusError(&got.r);
    }

    fn pathRequest(self: *Sftp, kind: u8, path: []const u8) Error!u32 {
        var w: wire.Writer = undefined;
        const id = try self.begin(&w, kind);
        try w.string(path);
        try self.send(&w);
        return id;
    }

    // The server's absolute form of path, into buf
    pub fn realpath(self: *Sftp, path: []const u8, buf: []u8) Error![]const u8 {
        const id = try self.pathRequest(Fxp.realpath, path);
        var got = try self.wait(id);
        if (got.kind == Fxp.status) return self.statusError(&got.r);
        if (got.kind != Fxp.name or try got.r.int() < 1) return error.BadReply;
        const name = try got.r.string();
        if (name.len > buf.len) return error.BadReply;
        @memcpy(buf[0..name.len], name);
        return buf[0..name.len];
    }

    fn attrsReply(self: *Sftp, id: u32) Error!Attrs {
        var got = try self.wait(id);
        if (got.kind == Fxp.status) return self.statusError(&got.r);
        if (got.kind != Fxp.attrs) return error.BadReply;
        return readAttrs(&got.r);
    }

    pub fn stat(self: *Sftp, path: []const u8) Error!Attrs {
        return self.attrsReply(try self.pathRequest(Fxp.stat, path));
    }

    pub fn lstat(self: *Sftp, path: []const u8) Error!Attrs {
        return self.attrsReply(try self.pathRequest(Fxp.lstat, path));
    }

    fn handleReply(self: *Sftp, id: u32) Error!Handle {
        var got = try self.wait(id);
        if (got.kind == Fxp.status) return self.statusError(&got.r);
        if (got.kind != Fxp.handle) return error.BadReply;
        const b = try got.r.string();
        if (b.len > 256) return error.BadReply;
        var h: Handle = .{ .len = b.len };
        @memcpy(h.bytes[0..b.len], b);
        return h;
    }

    pub fn openDir(self: *Sftp, path: []const u8) Error!Handle {
        return self.handleReply(try self.pathRequest(Fxp.opendir, path));
    }

    // A directory's next names, each to each (name, attrs); false
    // when there are no more
    pub fn readDir(self: *Sftp, h: *const Handle, ctx: anytype, comptime each: fn (@TypeOf(ctx), []const u8, Attrs) void) Error!bool {
        var w: wire.Writer = undefined;
        const id = try self.begin(&w, Fxp.readdir);
        try w.string(h.slice());
        try self.send(&w);
        var got = try self.wait(id);
        if (got.kind == Fxp.status) {
            var copy = got.r;
            if (try copy.int() == Status.eof) return false;
            return self.statusError(&got.r);
        }
        if (got.kind != Fxp.name) return error.BadReply;
        const n = try got.r.int();
        var i: u32 = 0;
        while (i < n) : (i += 1) {
            const name = try got.r.string();
            _ = try got.r.string();
            const x = try readAttrs(&got.r);
            each(ctx, name, x);
        }
        return true;
    }

    pub fn closeHandle(self: *Sftp, h: *const Handle) Error!void {
        var w: wire.Writer = undefined;
        const id = try self.begin(&w, Fxp.close);
        try w.string(h.slice());
        try self.send(&w);
        try self.simple(id);
    }

    pub fn open(self: *Sftp, path: []const u8, pflags: u32, x: Attrs) Error!Handle {
        var w: wire.Writer = undefined;
        const id = try self.begin(&w, Fxp.open);
        try w.string(path);
        try w.int(pflags);
        try writeAttrs(&w, x);
        try self.send(&w);
        return self.handleReply(id);
    }

    pub fn mkdir(self: *Sftp, path: []const u8) Error!void {
        var w: wire.Writer = undefined;
        const id = try self.begin(&w, Fxp.mkdir);
        try w.string(path);
        try writeAttrs(&w, .{});
        try self.send(&w);
        try self.simple(id);
    }

    pub fn rmdir(self: *Sftp, path: []const u8) Error!void {
        try self.simple(try self.pathRequest(Fxp.rmdir, path));
    }

    pub fn remove(self: *Sftp, path: []const u8) Error!void {
        try self.simple(try self.pathRequest(Fxp.remove, path));
    }

    pub fn rename(self: *Sftp, from: []const u8, to: []const u8) Error!void {
        var w: wire.Writer = undefined;
        const id = try self.begin(&w, Fxp.rename);
        try w.string(from);
        try w.string(to);
        try self.send(&w);
        try self.simple(id);
    }

    pub fn setstat(self: *Sftp, path: []const u8, x: Attrs) Error!void {
        var w: wire.Writer = undefined;
        const id = try self.begin(&w, Fxp.setstat);
        try w.string(path);
        try writeAttrs(&w, x);
        try self.send(&w);
        try self.simple(id);
    }

    // REQUESTS SENT AHEAD: their replies taken by next in order

    pub fn sendRead(self: *Sftp, h: *const Handle, offset: u64, len: u32) Error!u32 {
        var w: wire.Writer = undefined;
        const id = try self.begin(&w, Fxp.read);
        try w.string(h.slice());
        try writeLong(&w, offset);
        try w.int(len);
        try self.send(&w);
        return id;
    }

    pub fn sendWrite(self: *Sftp, h: *const Handle, offset: u64, data: []const u8) Error!u32 {
        var w: wire.Writer = undefined;
        const id = try self.begin(&w, Fxp.write);
        try w.string(h.slice());
        try writeLong(&w, offset);
        try w.string(data);
        try self.send(&w);
        return id;
    }

    // The next reply: a STATUS's code (its words kept) or a DATA's
    // bytes (valid until the next call)
    pub fn next(self: *Sftp) Error!Reply {
        const p = try self.s.packet();
        if (p.len < 5) return error.BadReply;
        var r = wire.Reader.init(p[1..]);
        const id = try r.int();
        switch (p[0]) {
            Fxp.status => {
                const code = try r.int();
                if (code != Status.ok and code != Status.eof) self.keepMessage(&r);
                return .{ .id = id, .status = code };
            },
            Fxp.data => return .{ .id = id, .data = try r.string() },
            else => return error.BadReply,
        }
    }
};

pub fn codeError(code: u32) Error {
    return switch (code) {
        Status.eof => error.Eof,
        Status.no_such_file => error.NoSuchFile,
        Status.permission_denied => error.PermissionDenied,
        Status.bad_message => error.BadMessage,
        Status.op_unsupported => error.Unsupported,
        else => error.Failure,
    };
}

pub const ok_status = Status.ok;
pub const eof_status = Status.eof;

pub fn errorText(err: anyerror) []const u8 {
    return switch (err) {
        error.NoSuchFile => "No such file or folder",
        error.PermissionDenied => "Permission denied",
        error.Failure => "The server refused it",
        error.BadMessage, error.BadReply => "The server's answer makes no sense",
        error.Unsupported => "The server can't do that",
        error.Eof => "The file ended early",
        else => session.errorText(err),
    };
}

fn writeLong(w: *wire.Writer, v: u64) wire.Error!void {
    try w.int(@intCast(v >> 32));
    try w.int(@truncate(v));
}

fn readLong(r: *wire.Reader) wire.Error!u64 {
    const hi: u64 = try r.int();
    return hi << 32 | try r.int();
}

fn readAttrs(r: *wire.Reader) wire.Error!Attrs {
    const flags = try r.int();
    var x: Attrs = .{};
    if (flags & Flag.size != 0) x.size = try readLong(r);
    if (flags & Flag.uidgid != 0) {
        x.uid = try r.int();
        x.gid = try r.int();
    }
    if (flags & Flag.permissions != 0) x.mode = try r.int();
    if (flags & Flag.acmodtime != 0) {
        x.atime = try r.int();
        x.mtime = try r.int();
    }
    if (flags & Flag.extended != 0) {
        const n = try r.int();
        var i: u32 = 0;
        while (i < n) : (i += 1) {
            _ = try r.string();
            _ = try r.string();
        }
    }
    return x;
}

fn writeAttrs(w: *wire.Writer, x: Attrs) wire.Error!void {
    var flags: u32 = 0;
    if (x.size != null) flags |= Flag.size;
    if (x.mode != null) flags |= Flag.permissions;
    if (x.mtime != null) flags |= Flag.acmodtime;
    try w.int(flags);
    if (x.size) |v| try writeLong(w, v);
    if (x.mode) |v| try w.int(v);
    if (x.mtime) |v| {
        try w.int(x.atime orelse v);
        try w.int(v);
    }
}
